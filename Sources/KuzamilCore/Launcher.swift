import Foundation
import Observation

/// A Result as the Launcher shows it: tagged with the Plugin that contributed it. At the Root a
/// Plugin's Commands are shown as Results too, carrying the Command they stand for.
public struct LauncherResult: Hashable, Sendable, Identifiable {
    public var pluginID: String
    public var result: Result
    /// The Command this Result stands for, or nil for a Result the Plugin answered with.
    public var command: Command?

    init(pluginID: String, result: Result) {
        self.pluginID = pluginID
        self.result = result
    }

    init(pluginID: String, command: Command) {
        self.pluginID = pluginID
        self.command = command
        let action = switch command.kind {
        case .runsAtOnce: Action(id: "run", label: "Run")
        case .entersScope: Action(id: "enter", label: "Open")
        }
        self.result = Result(
            id: command.id, title: command.name, icon: command.icon,
            extraMatchFields: command.extraMatchFields, actions: .available(primary: action)
        )
    }

    public struct ID: Hashable, Sendable {
        public var pluginID: String
        public var resultID: String
        /// Keeps a Command apart from a Result of the same Plugin that happens to share its id.
        public var isCommand: Bool
    }

    public var id: ID { ID(pluginID: pluginID, resultID: result.id, isCommand: command != nil) }
}

/// A Scope the Launcher is in: a Command's Scope, set up with its parameter values.
public struct Scope: Hashable, Sendable {
    public var target: ScopeTarget
    /// The Command's name, shown in the breadcrumb.
    public var title: String
    public var icon: Icon?
    public var placeholder: String?
}

/// The headless Launcher engine. The view layer renders its state and feeds it events; it knows
/// nothing about windows, SwiftUI or AppKit.
@MainActor
@Observable
public final class Launcher {
    public private(set) var isOpen = false
    public private(set) var query = ""
    /// The ranked Results for the current query.
    public private(set) var results: [LauncherResult] = []
    /// The selected Result, if any. Never an informational Result.
    public private(set) var selection: LauncherResult.ID?

    /// The Scopes entered, outermost first. Empty at the Root.
    public private(set) var scopes: [Scope] = []

    /// The breadcrumb under the field: the title of each Scope entered, outermost first, followed by
    /// its parameter text if it was entered with some ("Run in Rex · ~/Documents/Work").
    public var breadcrumb: [String] {
        scopes.map { scope in
            [scope.title, scope.target.parameterText].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// The icon at the start of the search field: the current Scope's, or a magnifying glass at the Root.
    public var fieldIcon: Icon { scopes.last?.icon ?? .symbol(name: "magnifyingglass") }

    /// The search field's placeholder: the current Scope's own, or "Search" at the Root.
    public var placeholder: String { scopes.last?.placeholder ?? "Search" }

    public var selectedResult: LauncherResult? {
        results.first { $0.id == selection }
    }

    /// The modifier the user is holding, which picks the Action ↩ (or a click) runs.
    public private(set) var heldModifier: Modifier?

    /// Counts beeps: bumped each time the user asks for an Action that isn't there. The view
    /// layer plays the system beep when it changes.
    public private(set) var beeps = 0

    /// The ⌘-number keycaps (1–9) on the first nine selectable Results, shown only while ⌘ is held.
    public var keycaps: [LauncherResult.ID: Int] {
        guard heldModifier == .command else { return [:] }
        return Dictionary(uniqueKeysWithValues: selectable.prefix(9).enumerated().map { ($1.id, $0 + 1) })
    }

    /// What the selected row says ↩ would do with the held modifier. Nil with nothing selected.
    public var actionHint: ActionHint? {
        selectedResult?.result.actionHint(holding: heldModifier)
    }

    /// The display name of the Plugin that contributed `result`, shown faintly on its row.
    public func pluginName(of result: LauncherResult) -> String? {
        plugin(result.pluginID)?.displayName
    }

    /// The keys the Launcher handles.
    public enum Key: Hashable, Sendable {
        case up
        case down
        /// ↩, with the modifier held (if any) choosing a secondary Action.
        case enter(Modifier? = nil)
        /// ⌘1–9: runs the primary Action of the nth selectable Result.
        case number(Int)
        /// Esc: clears the query, else backs out of the Scope, else dismisses.
        case escape
        /// Tab: enters the selected Command's Scope.
        case tab
        /// ⌫: backs out of the Scope when the query is empty.
        case deleteBackward
    }

    @ObservationIgnored private let registry: PluginRegistry
    @ObservationIgnored private let history: PickHistory
    @ObservationIgnored private var plugins: [any Plugin] = []
    /// Each Plugin's latest batch for the current query.
    @ObservationIgnored private var batches: [String: ResultBatch] = [:]
    @ObservationIgnored private var queryTasks: [Task<Void, Never>] = []
    /// Whether the user moved the selection since the query last changed.
    @ObservationIgnored private var selectionMoved = false
    @ObservationIgnored private var hooks: Task<Void, Never>?
    /// Counts summons, so an Action still running from an earlier one can't act on this one.
    @ObservationIgnored private var summonCount = 0
    /// What each level under the current Scope looked like when the next Scope was entered, innermost
    /// last, so backing out restores it.
    @ObservationIgnored private var savedLevels: [SavedLevel] = []

    private struct SavedLevel {
        var query: String
        var batches: [String: ResultBatch]
        var selection: LauncherResult.ID?
    }

    /// - Parameter history: what the Launcher learns picks into; in memory only unless given.
    public init(registry: PluginRegistry, history: PickHistory = PickHistory()) {
        self.registry = registry
        self.history = history
    }

    /// Opens the Launcher with an empty query. Settings (which Plugins are on) are re-read here.
    public func summon() {
        guard !isOpen else { return }
        plugins = registry.turnedOnPlugins()
        summonCount += 1
        isOpen = true
        backToEmptyRoot()
        runHooks { await $0.summoned() }
    }

    public func dismiss() {
        guard isOpen else { return }
        isOpen = false
        backToEmptyRoot()
        heldModifier = nil // its release may come while the Launcher is hidden
        runHooks { await $0.dismissed() }
    }

    /// The Root with an empty query and nothing shown, as each summon starts.
    private func backToEmptyRoot() {
        query = ""
        scopes = []
        savedLevels = []
        clearResults()
    }

    /// The turned-on Plugin with id `pluginID`.
    private func plugin(_ pluginID: String) -> (any Plugin)? {
        plugins.first { $0.id == pluginID }
    }

    /// Calls `hook` on every turned-on Plugin, after any earlier hooks have finished, so a Plugin always
    /// sees summoned and dismissed in order.
    private func runHooks(_ hook: @escaping @Sendable (any Plugin) async -> Void) {
        let previous = hooks
        let plugins = plugins
        hooks = Task {
            await previous?.value
            await withTaskGroup(of: Void.self) { group in
                for plugin in plugins {
                    group.addTask { await hook(plugin) }
                }
            }
        }
    }

    /// What the summon hotkey does.
    public func toggle() {
        isOpen ? dismiss() : summon()
    }

    public func setQuery(_ text: String) {
        guard isOpen, text != query else { return }
        query = text
        clearResults()
        startQuery()
    }

    /// Asks the current Scope's Plugin, or every Root-answering Plugin at the Root, about the query.
    private func startQuery() {
        let scope = scopes.last?.target
        guard scope != nil || !query.isEmpty else { return } // an empty Root query shows nothing
        let query = Query(text: query, scope: scope)
        let asked = plugins.filter { plugin in
            if let scope { plugin.id == scope.pluginID } else { plugin.answersAtRoot }
        }
        for plugin in asked {
            let stream = plugin.results(for: query)
            let pluginID = plugin.id
            queryTasks.append(Task { [weak self] in
                for await batch in stream {
                    guard !Task.isCancelled else { return }
                    self?.receive(batch, from: pluginID)
                }
            })
        }
        rank() // Commands match by name straight away, without waiting on any Plugin
    }

    /// Enters `target`'s Scope with an empty query, remembering the current level to come back to.
    /// Does nothing if its Plugin isn't on or has no such Command.
    private func enter(_ target: ScopeTarget) {
        guard let command = plugin(target.pluginID)?
            .commands.first(where: { $0.id == target.commandID })
        else { return }
        savedLevels.append(SavedLevel(query: query, batches: batches, selection: selection))
        scopes.append(Scope(target: target, title: command.name, icon: command.icon, placeholder: command.placeholder))
        query = ""
        clearResults()
        startQuery()
    }

    /// Backs out of the current Scope, restoring the previous level's query, Results and selection.
    private func popScope() {
        guard !scopes.isEmpty, let saved = savedLevels.popLast() else { return }
        scopes.removeLast()
        clearResults()
        query = saved.query
        batches = saved.batches
        selection = saved.selection
        // The user left from this Result, so it stays selected while it's there, even if the
        // refreshed Results would put another on top.
        selectionMoved = saved.selection != nil
        rank()
        startQuery() // refreshes the restored Results
    }

    /// Feeds a key to the Launcher. Returns false for a key it leaves to the search field (⌫ when
    /// the query isn't empty).
    @discardableResult
    public func handle(_ key: Key) -> Bool {
        guard isOpen else { return false }
        switch key {
        case .up: moveSelection(by: -1)
        case .down: moveSelection(by: 1)
        case let .enter(modifier): runSelected(modifier)
        case let .number(n): runNumbered(n)
        case .tab: enterSelectedScope()
        case .escape:
            if !query.isEmpty { setQuery("") } else if !scopes.isEmpty { popScope() } else { dismiss() }
        case .deleteBackward:
            guard query.isEmpty else { return false } // the field deletes the character
            popScope()
        }
        return true
    }

    /// Tab: enters the selected Command's Scope, if it's a Command that enters one.
    private func enterSelectedScope() {
        guard let selected = selectedResult, let command = selected.command, command.kind == .entersScope else { return }
        history.record(selected.id, for: query)
        enter(ScopeTarget(pluginID: selected.pluginID, commandID: command.id))
    }

    /// The Results that can be selected, in displayed order.
    private var selectable: [LauncherResult] {
        results.filter { !$0.result.isInformational }
    }

    /// ⌘`n`: selects the nth selectable Result and runs its primary Action.
    private func runNumbered(_ n: Int) {
        guard (1...9).contains(n), n <= selectable.count else { return }
        let target = selectable[n - 1]
        selection = target.id
        selectionMoved = true
        run(target, nil)
    }

    /// The user pressed or released modifiers: `modifier` is the one now held (nil for none).
    public func hold(_ modifier: Modifier?) {
        heldModifier = modifier
    }

    /// A click on a row: selects it and runs its primary Action, or the Action of the `modifier`
    /// held during the click. Informational rows ignore clicks.
    public func click(_ id: LauncherResult.ID, modifier: Modifier? = nil) {
        guard isOpen, let clicked = results.first(where: { $0.id == id }), !clicked.result.isInformational else { return }
        selection = id
        selectionMoved = true
        run(clicked, modifier)
    }

    private func runSelected(_ modifier: Modifier?) {
        guard let selected = selectedResult else { return }
        run(selected, modifier)
    }

    private func run(_ selected: LauncherResult, _ modifier: Modifier?) {
        guard let plugin = plugin(selected.pluginID) else { return }
        guard let action = selected.result.action(for: modifier) else {
            beeps += 1
            return
        }
        history.record(selected.id, for: query)
        let summon = summonCount
        Task { [weak self] in
            let outcome: Outcome = switch selected.command {
            case nil: await plugin.perform(selected.result, action: action)
            case let command? where command.kind == .runsAtOnce: await plugin.run(command)
            case let command?: .enterScope(ScopeTarget(pluginID: plugin.id, commandID: command.id))
            }
            self?.apply(outcome, from: plugin.id, summon: summon)
        }
    }

    private func apply(_ outcome: Outcome, from pluginID: String, summon: Int) {
        guard isOpen, summon == summonCount else { return }
        switch outcome {
        case .dismiss: dismiss()
        case let .dismissRemembering(resultIDs):
            for resultID in resultIDs {
                history.record(LauncherResult.ID(pluginID: pluginID, resultID: resultID, isCommand: false), for: "")
            }
            dismiss()
        case .stayOpen: break
        case .failed:
            beeps += 1
            refresh()
        case let .enterScope(target): enter(target)
        }
    }

    /// Asks again for the current query's Results, keeping those shown (and the selection, while it's
    /// there) until the new batches replace them.
    private func refresh() {
        queryTasks.forEach { $0.cancel() }
        queryTasks = []
        selectionMoved = selection != nil
        startQuery()
    }

    private func moveSelection(by step: Int) {
        let selectable = selectable
        guard !selectable.isEmpty else { return }
        let count = selectable.count
        let current = selectable.firstIndex { $0.id == selection } ?? (step > 0 ? -1 : count)
        selection = selectable[((current + step) % count + count) % count].id
        selectionMoved = true
    }

    private func receive(_ batch: ResultBatch, from pluginID: String) {
        // A Plugin may only order its own Results inside a Scope; at the Root they're ranked together.
        guard !batch.isPreOrdered || !scopes.isEmpty else { return }
        var batch = batch
        batch.results = batch.results.compactMap(withoutDeadEndHandoffs)
        batch.leading = batch.leading.compactMap(withoutDeadEndHandoffs)
        batches[pluginID] = batch
        rank()
    }

    /// `result` without the Actions that hand off to a Plugin that's missing or turned off, or nil if
    /// its primary Action is one of them (picking it would lead nowhere).
    private func withoutDeadEndHandoffs(_ result: Result) -> Result? {
        guard case let .available(primary, secondary) = result.actions else { return result }
        let onIDs = Set(plugins.map(\.id))
        func isOffered(_ action: Action) -> Bool { action.handsOffTo.map(onIDs.contains) ?? true }
        guard isOffered(primary) else { return nil }
        var result = result
        result.actions = .available(primary: primary, secondary: secondary.filter { isOffered($0.value) })
        return result
    }

    private func rank() {
        if let scope = scopes.last {
            // Only the Scope's Plugin answers. Its informational Results always show, first, then its leading
            // ones. A pre-ordered batch, or any batch for an empty query, keeps the Plugin's own order.
            let batch = batches[scope.target.pluginID]
            let answered = (batch?.results ?? []).map { LauncherResult(pluginID: scope.target.pluginID, result: $0) }
            let leading = (batch?.leading ?? []).map { LauncherResult(pluginID: scope.target.pluginID, result: $0) }
            let informational = (answered + leading).filter(\.result.isInformational)
            let selectable = answered.filter { !$0.result.isInformational }
            let keepsOrder = query.isEmpty || batch?.isPreOrdered == true
            let ordered = keepsOrder ? selectable : KuzamilCore.rank(selectable, for: query, history: history)
            results = Array((informational + leading.filter { !$0.result.isInformational } + ordered).prefix(maxResults))
        } else {
            // Informational Results aren't ranked: each Plugin's go directly below the first of its
            // Commands that matches, and don't show if none does.
            var informational: [String: [LauncherResult]] = [:]
            let candidates = plugins.flatMap { plugin in
                let batch = batches[plugin.id]
                let answered = ((batch?.results ?? []) + (batch?.leading ?? [])).map { LauncherResult(pluginID: plugin.id, result: $0) }
                informational[plugin.id] = answered.filter(\.result.isInformational)
                return plugin.commands.filter(\.appearsAtRoot).map { LauncherResult(pluginID: plugin.id, command: $0) }
                    + answered.filter { !$0.result.isInformational }
            }
            results = Array(KuzamilCore.rank(candidates, for: query, history: history).flatMap { ranked -> [LauncherResult] in
                guard ranked.command != nil, let notes = informational.removeValue(forKey: ranked.pluginID) else {
                    return [ranked]
                }
                return [ranked] + notes
            }.prefix(maxResults))
        }
        // Keep a selection the user moved to while it's still there; otherwise follow the top.
        if !(selectionMoved && selectedResult != nil) {
            selection = results.first { !$0.result.isInformational }?.id
            selectionMoved = false
        }
    }

    private func clearResults() {
        queryTasks.forEach { $0.cancel() }
        queryTasks = []
        batches = [:]
        results = []
        selection = nil
        selectionMoved = false
    }
}

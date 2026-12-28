/// An add-on that contributes Commands or Results to the Launcher. Plugins run in-process and
/// answer queries asynchronously; the Launcher cancels a query's stream when it's superseded
/// (ADR 0001).
public protocol Plugin: AnyObject, Sendable {
    /// Stable identifier, used for settings and pick history.
    var id: String { get }
    var displayName: String { get }
    /// One line, shown next to the Plugin's on/off switch.
    var description: String { get }
    /// Every Plugin can be turned off except the built-in Kuzamil Plugin.
    var canBeTurnedOff: Bool { get }
    var commands: [Command] { get }
    /// Whether the Plugin contributes Results at the Root (as opposed to only inside its Scopes).
    var answersAtRoot: Bool { get }

    /// Answers `query` with a stream of Result batches. Each batch replaces the Plugin's earlier
    /// batch for the same query. The Launcher stops consuming (and the stream terminates) when
    /// the query is superseded or the Launcher is dismissed.
    func results(for query: Query) -> AsyncStream<ResultBatch>

    /// Called on every turned-on Plugin when the Launcher is summoned.
    func summoned() async
    /// Called on every turned-on Plugin as the Launcher's dismiss Reveal starts, before it finishes. To
    /// act once the Launcher is off screen, wait `LauncherWindowController.closeDuration` (in the app).
    func dismissed() async

    /// Runs `action` on `result` (a Result this Plugin produced) and says what the Launcher does next.
    func perform(_ result: Result, action: Action) async -> Outcome

    /// Runs one of this Plugin's run-at-once Commands, picked by the user, and says what the Launcher
    /// does next. (Picking a Command that enters a Scope enters it without asking the Plugin.)
    func run(_ command: Command) async -> Outcome
}

extension Plugin {
    public var canBeTurnedOff: Bool { true }
    public var commands: [Command] { [] }
    public func run(_ command: Command) async -> Outcome { .stayOpen }
    public func summoned() async {}
    public func dismissed() async {}
}

/// What the user typed, and where: at the Root or inside one of the Plugin's Scopes.
public struct Query: Hashable, Sendable {
    public var text: String
    /// Nil at the Root.
    public var scope: ScopeTarget?

    public init(text: String, scope: ScopeTarget? = nil) {
        self.text = text
        self.scope = scope
    }
}

/// A Plugin's answer to a query, or part of it.
public struct ResultBatch: Hashable, Sendable {
    public var results: [Result]
    /// The Plugin has already ordered these, so the Launcher keeps that order. Only honoured inside a Scope.
    public var isPreOrdered: Bool
    /// Results shown first inside a Scope, in this order and whatever the query (such as one that says
    /// why the rest are missing and fixes it). At the Root they're ranked with `results`.
    public var leading: [Result]

    public init(_ results: [Result], isPreOrdered: Bool = false, leading: [Result] = []) {
        self.results = results
        self.isPreOrdered = isPreOrdered
        self.leading = leading
    }
}

/// A named entry a Plugin declares, picked either to run at once or to enter a Scope.
public struct Command: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case runsAtOnce
        case entersScope
    }

    public var id: String
    public var name: String
    public var icon: Icon?
    /// Other words the Command can be found by besides its name ("reboot" for Restart).
    public var extraMatchFields: [String]
    /// The search field's placeholder inside this Command's Scope ("Search files…").
    public var placeholder: String?
    /// Names of the parameters another Plugin's Action may pass when entering this Command's Scope.
    public var parameters: [String]
    /// Whether the Command is matched at the Root. One that doesn't is only reached by an Action that
    /// enters its Scope (such as Rex's session picker inside Run in Rex).
    public var appearsAtRoot: Bool
    public var kind: Kind

    public init(
        id: String,
        name: String,
        icon: Icon? = nil,
        extraMatchFields: [String] = [],
        placeholder: String? = nil,
        parameters: [String] = [],
        appearsAtRoot: Bool = true,
        kind: Kind
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.extraMatchFields = extraMatchFields
        self.placeholder = placeholder
        self.parameters = parameters
        self.appearsAtRoot = appearsAtRoot
        self.kind = kind
    }
}

/// A Command's Scope, possibly of another Plugin, already set up with parameter values.
public struct ScopeTarget: Hashable, Sendable {
    public var pluginID: String
    public var commandID: String
    public var parameters: [String: String]
    /// The parameter values as the user reads them, shown after the Command's name in the breadcrumb
    /// ("Run in Rex · ~/Documents/Work").
    public var parameterText: String?

    public init(pluginID: String, commandID: String, parameters: [String: String] = [:], parameterText: String? = nil) {
        self.pluginID = pluginID
        self.commandID = commandID
        self.parameters = parameters
        self.parameterText = parameterText
    }
}

/// What the Launcher does after a Plugin performs an Action.
public enum Outcome: Hashable, Sendable {
    case dismiss
    /// Dismisses, and counts these Results of the same Plugin as picked, so they rank higher next
    /// time (such as a Rex tab the Action just opened).
    case dismissRemembering([String])
    case stayOpen
    /// The Action couldn't be done. The Launcher stays open, beeps, and asks again for the current
    /// query's Results, so a problem the Plugin just learnt shows as an informational Result wherever
    /// informational Results show.
    case failed
    case enterScope(ScopeTarget)
}

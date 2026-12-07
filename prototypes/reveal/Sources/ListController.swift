// PROTOTYPE — throwaway. The keyboard model, Scope stack, late batches and selection policy (kuzamil #11).
import AppKit
import SwiftUI

enum RefreshReason { case newQuery, batch, settings }

extension Controller {
    var currentKey: String { s.stack.map(\.kind.title).joined(separator: "/") + "|" + s.query }

    // MARK: Keys

    func installKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [unowned self] e in
            guard s.isOpen, e.window === panel else { return e }
            if e.type == .flagsChanged {
                s.heldMod = Mod.from(e.modifierFlags)
                return e
            }
            return handleKey(e) ? nil : e
        }
    }

    /// Returns true when the key is consumed.
    func handleKey(_ e: NSEvent) -> Bool {
        let m = Mod.from(e.modifierFlags)
        switch e.keyCode {
        case 125: move(1); return true // ↓
        case 126: move(-1); return true // ↑
        case 45 where m == .ctrl: move(1); return true // ⌃N
        case 35 where m == .ctrl: move(-1); return true // ⌃P
        case 36, 76: // ↩ / enter
            guard let r = s.selected else { s.log("↩ with nothing selected"); return true }
            if s.actionPanel {
                let a = r.actions[min(s.panelSel, r.actions.count - 1)]
                run(a, on: r)
            } else {
                perform(r, m)
            }
            return true
        case 53: escape(); return true
        case 51 where s.query.isEmpty: // ⌫ on an empty query
            if s.actionPanel { closePanel(); return true }
            if !s.stack.isEmpty { pop(via: "⌫"); return true }
            return false
        case 48: // Tab: enter the selected Command's Scope
            if let r = s.selected, r.isScopeCommand { perform(r, .none) }
            return true
        case 40 where m == .cmd: // ⌘K
            guard s.listVariant == .c, let r = s.selected, !r.info else { return s.listVariant == .c }
            s.actionPanel.toggle()
            s.panelSel = 0
            s.log("⌘K → action panel \(s.actionPanel ? "open" : "closed") for \(r.title)")
            relayout()
            return true
        default:
            let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
            if m == .cmd, s.numberKeys, let n = digits[e.keyCode] {
                let sel = s.list.filter { !$0.info }
                if n <= sel.count { s.selID = sel[n - 1].id; perform(sel[n - 1], .none) }
                return true
            }
            return false
        }
    }

    func move(_ d: Int) {
        if s.actionPanel, let r = s.selected {
            let n = r.actions.count
            s.panelSel = s.wrap ? (s.panelSel + d + n) % n : max(0, min(n - 1, s.panelSel + d))
            return
        }
        let sel = s.list.filter { !$0.info }
        guard !sel.isEmpty else { return }
        let n = sel.count
        let i = sel.firstIndex { $0.id == s.selID } ?? (d > 0 ? -1 : n)
        let j = s.wrap ? ((i + d) % n + n) % n : max(0, min(n - 1, i + d))
        s.selID = sel[j].id
        s.userMoved = true
    }

    func escape() {
        if s.actionPanel { closePanel(); return }
        switch s.escMode {
        case .layered:
            if !s.query.isEmpty { s.log("esc → clear query"); s.query = ""; return }
            if !s.stack.isEmpty { pop(via: "esc"); return }
            dismiss("esc")
        case .back:
            if !s.stack.isEmpty { pop(via: "esc"); return }
            dismiss("esc")
        case .dismiss:
            dismiss("esc")
        }
    }

    func closePanel() {
        s.actionPanel = false
        relayout()
    }

    // MARK: Actions and Scopes

    func perform(_ r: LResult, _ m: Mod) {
        guard !r.info else { return }
        guard let a = r.action(m) else {
            s.log("no \(m.keyLabel) Action on “\(r.title)”")
            NSSound.beep()
            return
        }
        run(a, on: r)
    }

    func run(_ a: ResultAction, on r: LResult) {
        if !s.query.isEmpty { lastPick[currentKey] = r.id }
        picks[r.id, default: 0] += 1
        s.log("\(a.mod.keyLabel) \(a.title) → \(r.title)")
        s.actionPanel = false
        switch a.outcome {
        case .dismiss: dismiss("Action “\(a.title)”")
        case .stayOpen: relayout()
        case let .enter(k): push(k)
        }
    }

    func push(_ k: ScopeKind) {
        s.stack.append(ScopeFrame(kind: k, parentQuery: s.query, parentSel: s.selID))
        s.query = ""
        onQuery()
    }

    func pop(via how: String) {
        guard let f = s.stack.popLast() else { return }
        s.log("\(how) → back out of \(f.kind.title), restoring “\(f.parentQuery)”")
        pendingRestore = f.parentSel
        s.query = f.parentQuery
        for p in ["rex", "files1", "files2"] { arrived.insert(currentKey + "#" + p) } // already shown before; no wait
        onQuery()
    }

    // MARK: Queries, batches, selection

    func onQuery() {
        guard s.isOpen else { return }
        let key = currentKey
        if key == lastHandled { return }
        lastHandled = key
        queryGen += 1
        s.actionPanel = false
        scheduleBatches(key)
        refresh(.newQuery)
    }

    func scheduleBatches(_ key: String) {
        let providers: [(String, Double)]
        switch s.scope {
        case nil: providers = s.query.isEmpty ? [] : [("rex", 1)]
        case .files: providers = [("files1", 1), ("files2", 2)]
        default: providers = []
        }
        let g = queryGen
        for (p, mult) in providers where !arrived.contains(key + "#" + p) {
            let t = s.lateDelay / 1000 * mult
            if t == 0 { arrived.insert(key + "#" + p); continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self, g == queryGen, s.isOpen else { return }
                arrived.insert(key + "#" + p)
                s.log("late batch from \(p) for “\(s.query)”")
                refresh(.batch)
            }
        }
    }

    func pickFor() -> String? {
        guard !s.query.isEmpty else { return nil }
        let scopePath = s.stack.map(\.kind.title).joined(separator: "/") + "|"
        let q = s.query
        return lastPick.keys
            .filter { $0.hasPrefix(scopePath) && q.hasPrefix(String($0.dropFirst(scopePath.count))) }
            .max { $0.count < $1.count }
            .flatMap { lastPick[$0] }
    }

    func refresh(_ reason: RefreshReason) {
        guard s.isOpen else { return }
        let key = currentKey
        var list = Catalog.compute(scope: s.scope, q: s.query, has: { self.arrived.contains(key + "#" + $0) },
                                   remoteOff: s.rexRemoteOff, pick: pickFor(), boost: picks)
        list = Array(list.prefix(Int(s.cap)))
        let old = s.selID
        s.list = list
        let selectable = list.filter { !$0.info }
        let first = selectable.first?.id
        let present = old.map { id in selectable.contains { $0.id == id } } ?? false
        switch reason {
        case .newQuery:
            if let p = pendingRestore {
                s.selID = p
                s.userMoved = true
                pendingRestore = nil
            } else {
                s.selID = first
                s.userMoved = false
            }
        case .batch:
            switch s.stickiness {
            case .top: s.selID = first
            case .keepAlways: s.selID = present ? old : first
            case .keepIfMoved: s.selID = (s.userMoved && present) ? old : first
            }
            if s.selID != old { s.log("selection moved by the late batch: \(list.first { $0.id == old }?.title ?? "-") → \(s.selected?.title ?? "-")") }
        case .settings:
            s.selID = present ? old : first
        }
        relayout()
    }

    func relayout() {
        guard s.isOpen else { return }
        if s.windowMode == .snap { panel.setFrame(bigFrame(currentOrigin()), display: true) }
        withAnimation(.spring(response: 0.3 * s.k, dampingFraction: 0.85)) { s.height = s.expandedHeight }
        after(0.35 * s.k, gen) { self.snapIfNeeded() }
    }
}

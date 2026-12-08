/// What the selected row says ↩ would do right now, given the modifier held.
public enum ActionHint: Hashable, Sendable {
    /// ↩ (with the held modifier, if any) runs an Action: its label ("Reveal in Finder") and key ("⌘↩").
    /// With no modifier held, `modifiersWithActions` lists the modifiers that have Actions, shown as
    /// faint glyphs; it's empty while a modifier is held.
    case action(label: String, key: String, modifiersWithActions: [Modifier])
    /// The held modifier has no Action on the selected Result ("no ⌥ Action").
    case noAction(Modifier)
}

extension Modifier {
    /// The key's glyph: ⌘, ⌥, ⌃ or ⇧.
    public var symbol: String {
        switch self {
        case .command: "⌘"
        case .option: "⌥"
        case .control: "⌃"
        case .shift: "⇧"
        }
    }
}

extension Result {
    /// The hint for this Result with `modifier` held, or nil for an informational Result.
    func actionHint(holding modifier: Modifier?) -> ActionHint? {
        guard case let .available(_, secondary) = actions else { return nil }
        guard let action = action(for: modifier) else { return modifier.map(ActionHint.noAction) }
        let key = (modifier?.symbol ?? "") + "↩"
        let others = modifier == nil ? Modifier.allCases.filter { secondary[$0] != nil } : []
        return .action(label: action.label, key: key, modifiersWithActions: others)
    }
}

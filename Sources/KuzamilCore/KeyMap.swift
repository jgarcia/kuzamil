extension Launcher.Key {
    /// The Launcher key a key press means, given its macOS virtual key code and the modifiers held,
    /// or nil for a key the Launcher leaves to the search field.
    public init?(keyCode: UInt16, modifiers: Set<Modifier>) {
        switch keyCode {
        case 126: self = .up
        case 125: self = .down
        case 45 where modifiers == [.control]: self = .down // ⌃N
        case 35 where modifiers == [.control]: self = .up // ⌃P
        case 53: self = .escape
        case 48 where modifiers.isEmpty: self = .tab
        case 51 where modifiers.isEmpty: self = .deleteBackward
        case 36, 76: self = .enter(Modifier.allCases.first { modifiers.contains($0) })
        default: return nil
        }
    }
}

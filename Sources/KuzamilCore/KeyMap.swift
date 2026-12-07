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
        case 36, 76: self = .enter(Modifier.held(in: modifiers))
        default:
            guard modifiers == [.command], let n = Self.digits[keyCode] else { return nil }
            self = .number(n) // ⌘1–9
        }
    }

    /// The virtual key codes of the 1–9 keys on the main keyboard.
    private static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
}

extension Modifier {
    /// The one modifier that counts when several are held (⌘, then ⌥, ⌃, ⇧), or nil for none.
    public static func held(in modifiers: Set<Modifier>) -> Modifier? {
        allCases.first { modifiers.contains($0) }
    }
}

import Foundation

/// Writing values into AppleScript source and reading them out of a script's answer, shared by the
/// browser scripting dialects.
enum AppleScriptValues {
    /// `text` as an AppleScript string literal.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static let missingValue: FourCharCode = 0x6D73_6E67 // 'msng'

    /// A text (or number) answer as a string; `missing value` reads as empty.
    static func text(_ descriptor: NSAppleEventDescriptor) -> String {
        if descriptor.descriptorType == typeType, descriptor.typeCodeValue == missingValue { return "" }
        return descriptor.stringValue ?? ""
    }

    static func items(of list: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0) }
    }
}

import Foundation

/// Writing values into the scripts the browser dialects send.
public enum AppleScriptValues {
    /// `text` as an AppleScript string literal.
    public static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `text` as a JavaScript string literal (a JSON string is one).
    static func javaScriptQuoted(_ text: String) -> String {
        String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }
}

/// What a dialect's read script prints: per window, frontmost first, its id, its mode (Chromium only),
/// its current tab's number counted from 1, and every tab's title and URL (null when the tab has none).
struct ReadWindowsAnswer: Decodable {
    var id: String
    var mode: String?
    var current: Int?
    var titles: [String?]
    var urls: [String?]

    static func decode(_ data: Data) throws -> [ReadWindowsAnswer] {
        try JSONDecoder().decode([ReadWindowsAnswer].self, from: data)
    }

    func window(isPrivate: Bool, url: (String) -> String = { $0 }) -> BrowserWindow {
        BrowserWindow(
            id: id,
            isPrivate: isPrivate,
            tabs: zip(titles, urls).map { BrowserWindow.Tab(title: $0 ?? "", url: url($1 ?? "")) },
            currentTab: current.map { $0 - 1 }
        )
    }
}

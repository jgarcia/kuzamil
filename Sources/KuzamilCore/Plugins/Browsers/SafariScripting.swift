import Foundation

/// The AppleScript the Safari adapter sends, and how it reads Safari's answer. The adapter only runs
/// the scripts.
public enum SafariScripting {
    /// Per window, frontmost first: its id, its current tab's number, and every tab's name and URL.
    /// Windows without tabs (such as Settings) fail the `try` and are skipped. Read with `windows(from:)`.
    public static func readWindows(_ browser: Browser) -> String {
        """
        tell application id \(quoted(browser.bundleID))
            with timeout of 2 seconds
                set out to {}
                repeat with w in windows
                    try
                        set end of out to {id of w, index of current tab of w, name of every tab of w, URL of every tab of w}
                    end try
                end repeat
                return out
            end timeout
        end tell
        """
    }

    /// Finds the tab where it was read, or else the first tab anywhere still on its page (whatever its
    /// `#fragment` now); selects it, un-minimizes and raises its window, and activates Safari. Answers
    /// false if no tab is on the page. Nil if the window id isn't Safari's.
    public static func focus(_ tab: BrowserTabAddress, in browser: Browser) -> String? {
        guard let windowID = Int(tab.windowID) else { return nil }
        let number = tab.tabIndex + 1 // AppleScript counts from 1
        return """
        tell application id \(quoted(browser.bundleID))
            with timeout of 2 seconds
                set page to \(quoted(tab.pageURL))
                set anchored to page & "#"
                set target to missing value
                try
                    set w to window id \(windowID)
                    set u to URL of tab \(number) of w
                    if u is page or u starts with anchored then set target to tab \(number) of w
                end try
                if target is missing value then
                    repeat with candidate in windows
                        try
                            set found to (tabs of candidate whose URL is page or URL starts with anchored)
                            if found is not {} then
                                set w to contents of candidate
                                set target to item 1 of found
                                exit repeat
                            end if
                        end try
                    end repeat
                end if
                if target is missing value then return false
                set current tab of w to target
                set miniaturized of w to false
                set index of w to 1
                activate
                return true
            end timeout
        end tell
        """
    }

    /// Safari's answer to `readWindows`. Safari's scripting can't tell a private window apart, so none is
    /// marked private. A blank tab's missing title and URL read as empty.
    public static func windows(from answer: NSAppleEventDescriptor) -> [BrowserWindow] {
        items(of: answer).compactMap { window in
            let fields = items(of: window)
            guard fields.count == 4 else { return nil }
            let names = items(of: fields[2]).map(text)
            let urls = items(of: fields[3]).map(text)
            return BrowserWindow(
                id: String(fields[0].int32Value),
                isPrivate: false,
                tabs: zip(names, urls).map { BrowserWindow.Tab(title: $0, url: $1) },
                currentTab: Int(fields[1].int32Value) - 1
            )
        }
    }

    /// `text` as an AppleScript string literal.
    public static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static let missingValue: FourCharCode = 0x6D73_6E67 // 'msng'

    private static func text(_ descriptor: NSAppleEventDescriptor) -> String {
        if descriptor.descriptorType == typeType, descriptor.typeCodeValue == missingValue { return "" }
        return descriptor.stringValue ?? ""
    }

    private static func items(of list: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0) }
    }
}

import Foundation

/// The scripts the Safari adapter runs, and how it reads Safari's answer. The adapter only runs the
/// scripts.
public enum SafariScripting {
    /// JavaScript for Automation, run in its own `osascript` process, that prints Safari's windows as
    /// JSON (see `ReadWindowsAnswer`). Windows without tabs (such as Settings) throw and are skipped.
    /// Read with `windows(from:)`.
    public static func readWindows(_ browser: Browser) -> String {
        """
        const app = Application(\(AppleScriptValues.javaScriptQuoted(browser.bundleID)));
        JSON.stringify(app.windows().flatMap(w => {
            try {
                return [{id: String(w.id()), current: w.currentTab.index(), titles: w.tabs.name(), urls: w.tabs.url()}];
            } catch (e) {
                return [];
            }
        }));
        """
    }

    /// Finds the tab where it was read, or else the first tab anywhere still on its page (whatever its
    /// `#fragment` now); selects it, un-minimizes and raises its window, and activates Safari. Answers
    /// false if no tab is on the page. Nil if the window id isn't Safari's.
    public static func focus(_ tab: BrowserTabAddress, in browser: Browser) -> String? {
        guard let windowID = Int(tab.windowID) else { return nil }
        let number = tab.tabIndex + 1 // AppleScript counts from 1
        return """
        tell application id \(AppleScriptValues.quoted(browser.bundleID))
            with timeout of 2 seconds
                set page to \(AppleScriptValues.quoted(tab.pageURL))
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
    /// marked private. A blank tab's missing title and URL read as empty. Throws if the answer isn't the
    /// script's.
    public static func windows(from answer: Data) throws -> [BrowserWindow] {
        try ReadWindowsAnswer.decode(answer).map { $0.window(isPrivate: false) }
    }
}

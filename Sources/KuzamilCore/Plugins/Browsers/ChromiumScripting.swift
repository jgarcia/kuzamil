import Foundation

/// The AppleScript the adapter sends a Chromium browser (Google Chrome, and forks scripted the same
/// way), and how it reads the answer. The adapter only runs the scripts.
public enum ChromiumScripting {
    /// Per window, frontmost first: its id, its mode ("normal" or "incognito"), its active tab's number,
    /// and every tab's title and URL. Windows without tabs fail the `try` and are skipped. Read with
    /// `windows(from:)`.
    public static func readWindows(_ browser: Browser) -> String {
        """
        tell application id \(quoted(browser.bundleID))
            with timeout of 2 seconds
                set out to {}
                repeat with w in windows
                    try
                        set end of out to {id of w, mode of w, active tab index of w, title of every tab of w, URL of every tab of w}
                    end try
                end repeat
                return out
            end timeout
        end tell
        """
    }

    /// Finds the tab where it was read, or else the first tab in a normal (never incognito) window still
    /// on its page (whatever its `#fragment` now); makes it the active tab, un-minimizes and raises its
    /// window, and activates the browser. Answers false if no tab is on the page.
    public static func focus(_ tab: BrowserTabAddress, in browser: Browser) -> String {
        let number = tab.tabIndex + 1 // AppleScript counts from 1
        return """
        tell application id \(quoted(browser.bundleID))
            with timeout of 2 seconds
                set page to \(quoted(tab.pageURL))
                set anchored to page & "#"
                set w to missing value
                set target to 0
                repeat with candidate in windows
                    if (id of candidate as text) is \(quoted(tab.windowID)) then set w to contents of candidate
                end repeat
                try
                    set u to URL of tab \(number) of w
                    if u is page or u starts with anchored then set target to \(number)
                end try
                if target is 0 then
                    repeat with candidate in windows
                        try
                            if mode of candidate is "normal" then
                                set urls to URL of every tab of candidate
                                repeat with i from 1 to count of urls
                                    set u to item i of urls
                                    if u is page or u starts with anchored then
                                        set w to contents of candidate
                                        set target to i
                                        exit repeat
                                    end if
                                end repeat
                            end if
                        end try
                        if target is not 0 then exit repeat
                    end repeat
                end if
                if target is 0 then return false
                set active tab index of w to target
                set minimized of w to false
                set index of w to 1
                activate
                return true
            end timeout
        end tell
        """
    }

    /// The browser's answer to `readWindows`. Any window not in "normal" mode (incognito, or a mode it
    /// couldn't report) is marked private, so an incognito tab never slips through.
    public static func windows(from answer: NSAppleEventDescriptor) -> [BrowserWindow] {
        AppleScriptValues.items(of: answer).compactMap { window in
            let fields = AppleScriptValues.items(of: window)
            guard fields.count == 5 else { return nil }
            let titles = AppleScriptValues.items(of: fields[3]).map(AppleScriptValues.text)
            let urls = AppleScriptValues.items(of: fields[4]).map(AppleScriptValues.text)
            return BrowserWindow(
                id: AppleScriptValues.text(fields[0]),
                isPrivate: AppleScriptValues.text(fields[1]) != "normal",
                tabs: zip(titles, urls).map { BrowserWindow.Tab(title: $0, url: $1) },
                currentTab: Int(fields[2].int32Value) - 1
            )
        }
    }

    private static func quoted(_ text: String) -> String { AppleScriptValues.quoted(text) }
}

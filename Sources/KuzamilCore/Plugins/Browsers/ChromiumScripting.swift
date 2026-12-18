import Foundation

/// The scripts the adapter runs for a Chromium browser (Google Chrome, and forks scripted the same way),
/// and how it reads the answer. The adapter only runs the scripts.
public enum ChromiumScripting {
    /// JavaScript for Automation, run in its own `osascript` process, that prints the browser's windows
    /// as JSON (see `ReadWindowsAnswer`). Windows without tabs throw and are skipped. Read with
    /// `windows(from:)`.
    public static func readWindows(_ browser: Browser) -> String {
        """
        const app = Application(\(AppleScriptValues.javaScriptQuoted(browser.bundleID)));
        JSON.stringify(app.windows().flatMap(w => {
            try {
                return [{id: String(w.id()), mode: w.mode(), current: w.activeTabIndex(), titles: w.tabs.title(), urls: w.tabs.url()}];
            } catch (e) {
                return [];
            }
        }));
        """
    }

    /// Finds the tab where it was read, or else the first tab in a normal (never incognito) window still
    /// on its page (whatever its `#fragment` now); makes it the active tab, un-minimizes and raises its
    /// window, and activates the browser. Answers false if no tab is on the page.
    public static func focus(_ tab: BrowserTabAddress, in browser: Browser) -> String {
        let number = tab.tabIndex + 1 // AppleScript counts from 1
        return """
        tell application id \(AppleScriptValues.quoted(browser.bundleID))
            with timeout of 2 seconds
                set page to \(AppleScriptValues.quoted(tab.pageURL))
                set anchored to page & "#"
                set w to missing value
                set target to 0
                repeat with candidate in windows
                    if (id of candidate as text) is \(AppleScriptValues.quoted(tab.windowID)) then set w to contents of candidate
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
    /// couldn't report) is marked private, so an incognito tab never slips through. A New Tab page reads as a
    /// blank tab, on no page. Throws if the answer isn't the script's.
    public static func windows(from answer: Data) throws -> [BrowserWindow] {
        try ReadWindowsAnswer.decode(answer).map { window in
            window.window(isPrivate: window.mode != "normal") { newTabURLs.contains($0) ? "" : $0 }
        }
    }

    /// The URLs a Chromium browser reports for a tab on no page.
    private static let newTabURLs: Set<String> = ["chrome://newtab/", "chrome://new-tab-page/"]
}

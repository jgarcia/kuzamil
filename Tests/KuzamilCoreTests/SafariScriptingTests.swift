import Foundation
import KuzamilCore
import Testing

struct SafariScriptingTests {
    func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, item) in items.enumerated() { list.insert(item, at: index + 1) }
        return list
    }

    func text(_ value: String) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: value) }
    func number(_ value: Int32) -> NSAppleEventDescriptor { NSAppleEventDescriptor(int32: value) }
    /// AppleScript's `missing value`, as Safari answers for a blank tab's URL.
    let missingValue = NSAppleEventDescriptor(typeCode: 0x6D73_6E67) // 'msng'

    @Test func theReadScriptsAnswerBecomesSafarisWindowsFrontmostFirstWithTheCurrentTabCountedFromZero() {
        let answer = list([
            list([number(2317), number(2), list([text("Issues"), text("Docs")]), list([text("https://a.com/"), text("https://b.com/")])]),
            list([number(15935), number(1), list([text("Google")]), list([text("https://google.com/")])]),
        ])

        let windows = SafariScripting.windows(from: answer)

        #expect(windows == [
            BrowserWindow(id: "2317", isPrivate: false, tabs: [
                BrowserWindow.Tab(title: "Issues", url: "https://a.com/"), BrowserWindow.Tab(title: "Docs", url: "https://b.com/"),
            ], currentTab: 1),
            BrowserWindow(id: "15935", isPrivate: false, tabs: [BrowserWindow.Tab(title: "Google", url: "https://google.com/")], currentTab: 0),
        ])
    }

    @Test func aBlankTabsMissingTitleAndURLAreReadAsEmpty() {
        let answer = list([list([number(1), number(1), list([missingValue]), list([missingValue])])])

        #expect(SafariScripting.windows(from: answer).first?.tabs == [BrowserWindow.Tab(title: "", url: "")])
    }

    @Test func aURLIsQuotedSoItCantBreakOutOfTheScriptsString() {
        #expect(SafariScripting.quoted(#"https://a.com/?q="x"\y"#) == #""https://a.com/?q=\"x\"\\y""#)
    }
}

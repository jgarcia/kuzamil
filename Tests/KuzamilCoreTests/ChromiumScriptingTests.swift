import Foundation
import KuzamilCore
import Testing

struct ChromiumScriptingTests {
    func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, item) in items.enumerated() { list.insert(item, at: index + 1) }
        return list
    }

    func text(_ value: String) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: value) }
    func number(_ value: Int32) -> NSAppleEventDescriptor { NSAppleEventDescriptor(int32: value) }

    @Test func theReadScriptsAnswerBecomesChromesWindowsFrontmostFirstWithTheActiveTabCountedFromZero() {
        let answer = list([
            list([text("1052"), text("normal"), number(2), list([text("Issues"), text("Docs")]), list([text("https://a.com/"), text("https://b.com/")])]),
            list([number(1077), text("normal"), number(1), list([text("Google")]), list([text("https://google.com/")])]),
        ])

        let windows = ChromiumScripting.windows(from: answer)

        #expect(windows == [
            BrowserWindow(id: "1052", isPrivate: false, tabs: [
                BrowserWindow.Tab(title: "Issues", url: "https://a.com/"), BrowserWindow.Tab(title: "Docs", url: "https://b.com/"),
            ], currentTab: 1),
            BrowserWindow(id: "1077", isPrivate: false, tabs: [BrowserWindow.Tab(title: "Google", url: "https://google.com/")], currentTab: 0),
        ])
    }

    @Test func anIncognitoWindowIsReadAsPrivate() {
        let answer = list([list([text("9"), text("incognito"), number(1), list([text("Secret")]), list([text("https://s.com/")])])])

        #expect(ChromiumScripting.windows(from: answer).map(\.isPrivate) == [true])
    }

    @Test func aWindowWhoseModeIsntNormalIsReadAsPrivateSoAnUnknownModeNeverLeaksIncognitoTabs() {
        let missingValue = NSAppleEventDescriptor(typeCode: 0x6D73_6E67) // 'msng'
        let answer = list([list([text("9"), missingValue, number(1), list([text("Secret")]), list([text("https://s.com/")])])])

        #expect(ChromiumScripting.windows(from: answer).map(\.isPrivate) == [true])
    }
}

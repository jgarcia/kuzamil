import Foundation
import KuzamilCore
import Testing

struct ChromiumScriptingTests {
    func windows(_ answer: String) throws -> [BrowserWindow] {
        try ChromiumScripting.windows(from: Data(answer.utf8))
    }

    @Test func theReadScriptsAnswerBecomesChromesWindowsFrontmostFirstWithTheActiveTabCountedFromZero() throws {
        let answer = """
        [{"id":"1052","mode":"normal","current":2,"titles":["Issues","Docs"],"urls":["https://a.com/","https://b.com/"]},
         {"id":"1077","mode":"normal","current":1,"titles":["Google"],"urls":["https://google.com/"]}]
        """

        #expect(try windows(answer) == [
            BrowserWindow(id: "1052", isPrivate: false, tabs: [
                BrowserWindow.Tab(title: "Issues", url: "https://a.com/"), BrowserWindow.Tab(title: "Docs", url: "https://b.com/"),
            ], currentTab: 1),
            BrowserWindow(id: "1077", isPrivate: false, tabs: [BrowserWindow.Tab(title: "Google", url: "https://google.com/")], currentTab: 0),
        ])
    }

    @Test func anIncognitoWindowIsReadAsPrivate() throws {
        let answer = #"[{"id":"9","mode":"incognito","current":1,"titles":["Secret"],"urls":["https://s.com/"]}]"#

        #expect(try windows(answer).map(\.isPrivate) == [true])
    }

    @Test(arguments: [#""mode":null,"#, ""])
    func aWindowWhoseModeIsntNormalIsReadAsPrivateSoAnUnknownModeNeverLeaksIncognitoTabs(mode: String) throws {
        let answer = #"[{"id":"9",\#(mode)"current":1,"titles":["Secret"],"urls":["https://s.com/"]}]"#

        #expect(try windows(answer).map(\.isPrivate) == [true])
    }

    @Test func aNewTabPageIsReadAsABlankTabSoItIsNoBrowserTab() throws {
        let answer = #"[{"id":"9","mode":"normal","current":1,"titles":["New Tab"],"urls":["chrome://newtab/"]}]"#

        #expect(try windows(answer).first?.tabs == [BrowserWindow.Tab(title: "New Tab", url: "")])
    }
}

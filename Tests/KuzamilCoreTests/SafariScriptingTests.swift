import Foundation
import KuzamilCore
import Testing

struct SafariScriptingTests {
    @Test func theReadScriptsAnswerBecomesSafarisWindowsFrontmostFirstWithTheCurrentTabCountedFromZero() throws {
        let answer = """
        [{"id":"2317","current":2,"titles":["Issues","Docs"],"urls":["https://a.com/","https://b.com/"]},
         {"id":"15935","current":1,"titles":["Google"],"urls":["https://google.com/"]}]
        """

        let windows = try SafariScripting.windows(from: Data(answer.utf8))

        #expect(windows == [
            BrowserWindow(id: "2317", isPrivate: false, tabs: [
                BrowserWindow.Tab(title: "Issues", url: "https://a.com/"), BrowserWindow.Tab(title: "Docs", url: "https://b.com/"),
            ], currentTab: 1),
            BrowserWindow(id: "15935", isPrivate: false, tabs: [BrowserWindow.Tab(title: "Google", url: "https://google.com/")], currentTab: 0),
        ])
    }

    @Test func aBlankTabsMissingTitleAndURLAreReadAsEmpty() throws {
        let answer = #"[{"id":"1","current":1,"titles":[null],"urls":[null]}]"#

        #expect(try SafariScripting.windows(from: Data(answer.utf8)).first?.tabs == [BrowserWindow.Tab(title: "", url: "")])
    }

    @Test func anAnswerThatIsntTheReadScriptsCantBeRead() {
        #expect(throws: (any Error).self) { try SafariScripting.windows(from: Data("execution error: Not authorized".utf8)) }
    }

    @Test func aURLIsQuotedSoItCantBreakOutOfTheScriptsString() {
        #expect(AppleScriptValues.quoted(#"https://a.com/?q="x"\y"#) == #""https://a.com/?q=\"x\"\\y""#)
    }
}

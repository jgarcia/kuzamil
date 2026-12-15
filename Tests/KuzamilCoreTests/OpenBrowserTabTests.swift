import KuzamilCore
import Testing

struct OpenBrowserTabTests {
    @Test func aBrowserTabsIdIsTheBrowsersBundleIDPlusItsURLWithoutTheFragment() {
        let tabs = OpenBrowserTab.list(in: [browserWindow("w1", [("Docs", "https://example.com/guide?page=2#install")])], of: .safari)

        #expect(tabs.map(\.id) == ["com.apple.Safari https://example.com/guide?page=2"])
        #expect(tabs.map(\.url) == ["https://example.com/guide?page=2#install"])
    }

    @Test func tabsInAPrivateWindowAreDroppedBeforeAnythingElse() {
        let tabs = OpenBrowserTab.list(in: [
            browserWindow("private", private: true, [("Secret", "https://example.com/a"), ("Other secret", "https://example.com/b")]),
            browserWindow("w2", [("A", "https://example.com/a")]),
        ], of: .safari)

        #expect(tabs.map(\.title) == ["A"])
        #expect(tabs.map(\.address) == [BrowserTabAddress(windowID: "w2", tabIndex: 0, url: "https://example.com/a")])
    }

    @Test func tabsSharingAnIdCollapseToTheCopyInTheFrontmostWindow() {
        let tabs = OpenBrowserTab.list(in: [
            browserWindow("front", [("Home", "https://example.com/"), ("Guide", "https://example.com/guide#top")]),
            browserWindow("back", current: 1, [("Other", "https://other.com/"), ("Guide again", "https://example.com/guide")]),
        ], of: .safari)

        #expect(tabs.map(\.title) == ["Home", "Guide", "Other"])
        #expect(tabs[1].address == BrowserTabAddress(windowID: "front", tabIndex: 1, url: "https://example.com/guide#top"))
    }

    @Test func withinOneWindowTheCurrentTabIsTheCopyKept() {
        let tabs = OpenBrowserTab.list(in: [
            browserWindow("w1", current: 2, [("A", "https://example.com/"), ("B", "https://b.com/"), ("A again", "https://example.com/")]),
        ], of: .safari)

        #expect(tabs.map(\.title) == ["A again", "B"])
        #expect(tabs.first?.address.tabIndex == 2)
    }

    @Test func theAddressKnowsItsPageURLWithoutTheFragment() {
        let address = BrowserTabAddress(windowID: "w1", tabIndex: 0, url: "https://example.com/a?b=1#c")

        #expect(address.pageURL == "https://example.com/a?b=1")
    }

    @Test func urlsDifferingByQueryStringStaySeparateBrowserTabs() {
        let tabs = OpenBrowserTab.list(in: [
            browserWindow("w1", [("Search 1", "https://example.com/search?q=one"), ("Search 2", "https://example.com/search?q=two")]),
        ], of: .safari)

        #expect(tabs.count == 2)
    }
}

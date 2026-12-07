import KuzamilCore
import Testing

struct RexLocatorTests {
    let home = "/Users/me"
    let appSupport = "/Users/me/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"

    func locate(_ present: Set<String>) -> String? {
        RexLocator.find(homeDirectory: home, isExecutableFile: { present.contains($0) })
    }

    @Test func rexIsFoundInRexsInstallLocationInApplicationSupportFirst() {
        #expect(locate([appSupport, "/opt/homebrew/bin/rex", "/usr/local/bin/rex"]) == appSupport)
    }

    @Test func thenInHomebrewsBin() {
        #expect(locate(["/opt/homebrew/bin/rex", "/usr/local/bin/rex"]) == "/opt/homebrew/bin/rex")
    }

    @Test func thenInUsrLocalBin() {
        #expect(locate(["/usr/local/bin/rex"]) == "/usr/local/bin/rex")
    }

    @Test func otherwiseRexIsNotFound() {
        #expect(locate(["/usr/bin/rex"]) == nil)
    }
}

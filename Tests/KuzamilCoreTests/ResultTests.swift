import Foundation
import KuzamilCore
import Testing

struct ResultTests {
    @Test func aResultSurvivesAJSONRoundTrip() throws {
        let original = Result(
            id: "/Users/me/q3-report.pdf",
            title: "q3-report.pdf",
            subtitle: "~/Documents",
            icon: .fileIcon(path: "/Users/me/q3-report.pdf"),
            extraMatchFields: ["report"],
            badge: StateBadge(label: "working", tone: .working),
            actions: .available(
                primary: Action(id: "open", label: "Open"),
                secondary: [.command: Action(id: "reveal", label: "Reveal in Finder")]
            )
        )
        let info = Result(id: "no-match", title: "No files match", actions: .informational)

        let decoded = try JSONDecoder().decode([Result].self, from: JSONEncoder().encode([original, info]))

        #expect(decoded == [original, info])
    }
}

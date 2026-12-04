// PROTOTYPE — throwaway. All state lives in memory.
import AppKit
import SwiftUI

enum Variant: Int, CaseIterable {
    case springGrow, sidewaysThenDown, contentDriven

    var key: String { ["A", "B", "C"][rawValue] }
    var name: String {
        switch self {
        case .springGrow: "Spring grow: one springy motion, Notch → full panel"
        case .sidewaysThenDown: "Sideways then down: a bar extends from the Notch, then drops"
        case .contentDriven: "Content-driven: only a search bar; grows as results arrive"
        }
    }
}

enum NotchMode: String, CaseIterable { case click = "Click", hover = "Hover" }
enum WindowMode: String, CaseIterable { case fixedLarge = "Fixed large", snap = "Snap to shape" }

final class AppState: ObservableObject {
    // Settings (HUD)
    @Published var variant: Variant = .contentDriven
    @Published var hotKeyIndex = 0
    @Published var hotKeyStatus = ""
    @Published var notchMode: NotchMode = .click
    @Published var windowMode: WindowMode = .fixedLarge
    @Published var slowMo = false
    @Published var hideFromRecording = false
    @Published var showHotZone = false
    @Published var dismissOnResignKey = true

    // Shape (Launcher)
    @Published var width: CGFloat = 200 // body width, excluding the top flares
    @Published var height: CGFloat = 32
    @Published var topR: CGFloat = 0
    @Published var bottomR: CGFloat = 10
    @Published var contentVisible = false
    @Published var notchWidth: CGFloat = 200
    @Published var notchHeight: CGFloat = 32
    @Published var query = ""
    @Published var focusToken = 0
    @Published var isOpen = false

    // Diagnostics
    @Published var stateLines: [String] = []
    @Published var logLines: [String] = []

    var k: Double { slowMo ? 4 : 1 }

    static let apps = ["Safari", "Slack", "Spotify", "System Settings", "Rex", "Xcode", "Notes", "Calendar",
                       "Finder", "Mail", "Music", "Messages", "Preview", "Photos", "Terminal", "Activity Monitor"]

    var results: [String] {
        let q = query.lowercased()
        if q.isEmpty { return variant == .contentDriven ? [] : Array(Self.apps.prefix(5)) }
        let hits = Self.apps.filter { fuzzy(q, $0.lowercased()) }
        return Array(hits.prefix(variant == .contentDriven ? 6 : 5))
    }

    let barHeight: CGFloat = 52
    let rowHeight: CGFloat = 40

    var expandedWidth: CGFloat { variant == .contentDriven ? 560 : 640 }

    var expandedHeight: CGFloat {
        switch variant {
        case .springGrow, .sidewaysThenDown: notchHeight + barHeight + 5 * rowHeight + 12
        case .contentDriven:
            notchHeight + barHeight + CGFloat(results.count) * rowHeight + (results.isEmpty ? 0 : 12)
        }
    }

    func collapse() {
        width = notchWidth
        height = notchHeight
        topR = 0
        bottomR = 10
        contentVisible = false
    }

    func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        logLines.insert("\(f.string(from: Date()))  \(s)", at: 0)
        if logLines.count > 10 { logLines.removeLast() }
        print(s); fflush(stdout)
    }
}

private func fuzzy(_ needle: String, _ hay: String) -> Bool {
    var idx = hay.startIndex
    for c in needle {
        guard let r = hay[idx...].firstIndex(of: c) else { return false }
        idx = hay.index(after: r)
    }
    return true
}

// PROTOTYPE — throwaway. All state lives in memory. Reveal variant C is fixed; the HUD now switches result-list variants.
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

/// Three structurally different result lists (kuzamil #11).
enum ListVariant: Int, CaseIterable {
    case a, b, c
    var key: String { ["A", "B", "C"][rawValue] }
    var name: String {
        switch self {
        case .a: "Compact rows · action bar footer · Scope chips in the field"
        case .b: "Two-line rows · held modifier swaps the row's Action · Scope header line"
        case .c: "Dense rows · ⌘K action panel · Scope pill in the field"
        }
    }
    var defaultRowHeight: CGFloat { [40, 52, 32][rawValue] }
}

enum Stickiness: String, CaseIterable { case keepIfMoved = "Stay if I moved", keepAlways = "Always stay", top = "Jump to top" }
enum EscMode: String, CaseIterable { case layered = "Clear → back → dismiss", back = "Back → dismiss", dismiss = "Always dismiss (⌫ backs out)" }

enum NotchMode: String, CaseIterable { case click = "Click", hover = "Hover", off = "Off" }

/// What the Reveal grows from on a screen without a Notch (kuzamil #8).
enum OriginStyle: Int, CaseIterable {
    case pill, nothing, lip, belowMenuBar

    var key: String { ["1", "2", "3", "4"][rawValue] }
    var name: String {
        switch self {
        case .pill: "Synthetic Notch: a black shape always at rest in the menu bar"
        case .nothing: "Nothing at rest: grows out of the top edge when summoned"
        case .lip: "Lip: a thin black sliver on the top edge at rest"
        case .belowMenuBar: "Below the menu bar: drops from its bottom edge, menu bar uncovered"
        }
    }
}

enum ClickZone: String, CaseIterable { case edge = "Top edge 2 pt", menuBar = "Menu-bar height" }
enum WindowMode: String, CaseIterable { case fixedLarge = "Fixed large", snap = "Snap to shape" }

final class AppState: ObservableObject {
    // Settings (HUD)
    @Published var variant: Variant = .contentDriven
    @Published var hotKeyIndex = 0
    @Published var hotKeyStatus = ""
    @Published var notchMode: NotchMode = .off // clicking the Notch was dropped (#8)
    @Published var windowMode: WindowMode = .snap // #5: clear pixels block clicks
    @Published var slowMo = false
    @Published var hideFromRecording = false
    @Published var showHotZone = false
    @Published var dismissOnResignKey = true

    // Non-notched Origin (HUD)
    @Published var originStyle: OriginStyle = .nothing // decided in #8
    @Published var restWidth: CGFloat = 200
    @Published var restHeight: CGFloat = 30
    @Published var clickZone: ClickZone = .menuBar
    @Published var bandWhenOpen = true // blank black band over the menu bar above the search field
    @Published var flares = true // outward-curving top corners when open
    var openTopR: CGFloat { flares ? 10 : 0 }

    // Shape (Launcher)
    @Published var width: CGFloat = 200 // body width, excluding the top flares
    @Published var height: CGFloat = 32
    @Published var topR: CGFloat = 0
    @Published var bottomR: CGFloat = 10
    @Published var contentVisible = false
    @Published var notchWidth: CGFloat = 200
    @Published var notchHeight: CGFloat = 32
    @Published var topInset: CGFloat = 32 // empty space above the search field when open (the Notch's height on a notched screen)
    @Published var query = ""
    @Published var focusToken = 0
    @Published var isOpen = false

    // Diagnostics
    @Published var stateLines: [String] = []
    @Published var logLines: [String] = []

    var k: Double { slowMo ? 4 : 1 }

    // Result list and keyboard model (kuzamil #11)
    @Published var listVariant: ListVariant = .b // chosen in #11
    @Published var rowHeight: CGFloat = ListVariant.b.defaultRowHeight
    @Published var maxVisible: Double = 7
    @Published var cap: Double = 30
    @Published var stickiness: Stickiness = .keepIfMoved
    @Published var lateDelay: Double = 350 // ms before the slow providers' batches (Rex, Spotlight) arrive
    @Published var escMode: EscMode = .layered
    @Published var wrap = true
    @Published var numberKeys = true
    @Published var rexRemoteOff = false

    @Published var list: [LResult] = []
    @Published var selID: String?
    @Published var userMoved = false
    @Published var heldMod: Mod = .none
    @Published var stack: [ScopeFrame] = []
    @Published var actionPanel = false
    @Published var panelSel = 0

    var selected: LResult? { list.first { $0.id == selID } }
    var scope: ScopeKind? { stack.last?.kind }
    var placeholder: String { scope?.placeholder ?? "Search apps, Rex, commands…" }

    let barHeight: CGFloat = 52
    let panelRowHeight: CGFloat = 30
    let panelHeaderHeight: CGFloat = 28

    var expandedWidth: CGFloat { variant == .contentDriven ? 560 : 640 }

    var scopeHeaderHeight: CGFloat { listVariant == .b && !stack.isEmpty ? 26 : 0 }
    var footerHeight: CGFloat { listVariant == .a && selected != nil ? 30 : 0 }
    var listAreaHeight: CGFloat {
        if actionPanel, let r = selected { return panelHeaderHeight + CGFloat(r.actions.count) * panelRowHeight }
        return CGFloat(min(list.count, Int(maxVisible))) * rowHeight
    }

    var expandedHeight: CGFloat {
        let below = scopeHeaderHeight + listAreaHeight + footerHeight
        return topInset + barHeight + below + (listAreaHeight > 0 ? 8 : 0)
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


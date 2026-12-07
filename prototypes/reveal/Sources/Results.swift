// PROTOTYPE — throwaway. Fake Plugins, Results, Scopes and the ranking from kuzamil #10, all in memory.
// Answers "Prototype: the result list and keyboard model" (jgarcia/kuzamil#11).
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum PluginID: String { case apps = "Apps", rex = "Rex", files = "Files" }

/// The single modifier held with ↩ (combinations aren't modelled).
enum Mod: String, CaseIterable {
    case none = "", cmd = "⌘", opt = "⌥", ctrl = "⌃", shift = "⇧"
    static func from(_ flags: NSEvent.ModifierFlags) -> Mod {
        let f = flags.intersection(.deviceIndependentFlagsMask)
        if f.contains(.command) { return .cmd }
        if f.contains(.option) { return .opt }
        if f.contains(.control) { return .ctrl }
        if f.contains(.shift) { return .shift }
        return .none
    }
    var keyLabel: String { rawValue + "↩" }
}

enum ScopeKind: Equatable {
    case files
    case runInRex(cwd: String?, target: String?)
    case askClaude
    case panes(tab: String)
    case tabs(session: String)
    case pickSession(command: String, cwd: String?)

    var title: String {
        switch self {
        case .files: "Files"
        case let .runInRex(cwd, target):
            "Run in Rex" + (target.map { " → \($0)" } ?? "") + (cwd.map { " · \($0)" } ?? "")
        case .askClaude: "Ask Claude"
        case let .panes(tab): "Panes · \(tab)"
        case let .tabs(session): "Tabs · \(session)"
        case .pickSession: "Pick a session"
        }
    }
    var placeholder: String {
        switch self {
        case .files: "Search files…"
        case .runInRex: "Shell command…"
        case .askClaude: "Ask Claude…"
        case .panes: "Filter panes…"
        case .tabs: "Filter tabs…"
        case .pickSession: "Filter sessions…"
        }
    }
    var icon: IconSpec {
        switch self {
        case .files: .symbol("doc.text.magnifyingglass", .blue)
        case .askClaude: .symbol("sparkle", .orange)
        default: .symbol("terminal", .gray)
        }
    }
}

struct ScopeFrame {
    let kind: ScopeKind
    let parentQuery: String
    let parentSel: String?
}

enum Outcome { case dismiss, stayOpen, enter(ScopeKind) }

struct ResultAction {
    let mod: Mod
    let title: String
    let outcome: Outcome
    init(_ mod: Mod, _ title: String, _ outcome: Outcome = .dismiss) { self.mod = mod; self.title = title; self.outcome = outcome }
}

enum ClaudeState: String {
    case working, blocked, done
    var color: Color { switch self { case .working: .orange; case .blocked: .yellow; case .done: .green } }
    var symbol: String { switch self { case .working: "ellipsis.circle.fill"; case .blocked: "exclamationmark.circle.fill"; case .done: "checkmark.circle.fill" } }
}

enum IconSpec { case app(String), file(String), folder, symbol(String, Color) }

struct LResult: Identifiable {
    let id: String
    let plugin: PluginID
    let kind: String
    let icon: IconSpec
    let title: String
    var subtitle = ""
    var extra: [String] = [] // extra match fields, ranked one tier below a title hit
    var claude: ClaudeState? = nil
    var actions: [ResultAction] = []
    var info = false
    var frecency: Double = 0

    var primary: ResultAction? { action(.none) }
    func action(_ m: Mod) -> ResultAction? { actions.first { $0.mod == m } }
    var isScopeCommand: Bool {
        if kind == "Command", case .enter = primary?.outcome { return true }
        return false
    }
}

// MARK: Icons

enum IconCache {
    static var cache: [String: NSImage] = [:]
    static func image(_ spec: IconSpec) -> NSImage? {
        switch spec {
        case let .app(b):
            return cached("app:" + b) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: b).map { NSWorkspace.shared.icon(forFile: $0.path) } }
        case let .file(ext):
            return cached("ext:" + ext) { NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data) }
        case .folder:
            return cached("folder") { NSWorkspace.shared.icon(for: .folder) }
        case .symbol:
            return nil
        }
    }
    private static func cached(_ k: String, _ make: () -> NSImage?) -> NSImage? {
        if let i = cache[k] { return i }
        let i = make()
        if let i { cache[k] = i }
        return i
    }
}

struct IconView: View {
    let spec: IconSpec
    let size: CGFloat
    var body: some View {
        switch spec {
        case let .symbol(name, color):
            RoundedRectangle(cornerRadius: size * 0.24).fill(color.opacity(0.85))
                .frame(width: size, height: size)
                .overlay(Image(systemName: name).font(.system(size: size * 0.55, weight: .semibold)).foregroundStyle(.white))
        default:
            if let img = IconCache.image(spec) {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
            } else {
                RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.15)).frame(width: size, height: size)
            }
        }
    }
}

// MARK: Fake catalogue

struct RexTab { let session: String; let label: String; let pane: String; let claude: ClaudeState?; let panes: [String] }

enum Catalog {
    static let apps: [(String, String, Double)] = [
        ("Safari", "com.apple.Safari", 9), ("Slack", "com.tinyspeck.slackmacgap", 7), ("Spotify", "com.spotify.client", 4),
        ("System Settings", "com.apple.systempreferences", 3), ("Xcode", "com.apple.dt.Xcode", 6), ("Notes", "com.apple.Notes", 5),
        ("Calendar", "com.apple.iCal", 5), ("Finder", "com.apple.finder", 6), ("Mail", "com.apple.mail", 4),
        ("Music", "com.apple.Music", 2), ("Messages", "com.apple.MobileSMS", 6), ("Preview", "com.apple.Preview", 3),
        ("Photos", "com.apple.Photos", 1), ("Terminal", "com.apple.Terminal", 1), ("Activity Monitor", "com.apple.ActivityMonitor", 2),
        ("Visual Studio Code", "com.microsoft.VSCode", 3), ("Simulator", "com.apple.iphonesimulator", 1), ("Script Editor", "com.apple.ScriptEditor2", 0.5),
        ("Reminders", "com.apple.reminders", 2), ("Keynote", "com.apple.iWork.Keynote", 1), ("TextEdit", "com.apple.TextEdit", 2),
    ]

    static let sessions = ["kuzamil", "dotfiles", "rex-dev"]
    static let tabs: [RexTab] = [
        .init(session: "kuzamil", label: "claude · wayfinder", pane: "claude", claude: .working, panes: ["claude", "zsh — ~/Code/personal/kuzamil"]),
        .init(session: "kuzamil", label: "swift run", pane: "swift run --package-path prototypes/reveal", claude: nil, panes: ["swift run", "zsh — prototypes/reveal"]),
        .init(session: "dotfiles", label: "nvim init.lua", pane: "nvim", claude: nil, panes: ["nvim"]),
        .init(session: "dotfiles", label: "claude · refactor", pane: "claude", claude: .blocked, panes: ["claude", "git diff"]),
        .init(session: "rex-dev", label: "cargo watch", pane: "cargo watch -x test", claude: nil, panes: ["cargo watch -x test", "zsh — ~/Code/rex"]),
        .init(session: "rex-dev", label: "claude · tests", pane: "claude", claude: .done, panes: ["claude"]),
        .init(session: "rex-dev", label: "server logs", pane: "tail -f server.log", claude: nil, panes: ["tail -f server.log"]),
    ]

    /// (name, parent folder). Names without an extension are folders. The first 12 are the "recently used" list.
    static let files: [(String, String)] = [
        ("q3-report.pdf", "~/Documents/Work"), ("GLOSSARY.md", "~/Code/personal/kuzamil"), ("kuzamil", "~/Code/personal"),
        ("Screenshot 2026-12-06 at 10.14.22.png", "~/Desktop"), ("invoice-november.pdf", "~/Downloads"), ("notes.txt", "~/Documents"),
        ("Package.swift", "~/Code/personal/kuzamil/prototypes/reveal"), ("trip-itinerary.numbers", "~/Documents/Travel"),
        ("Résumé 2026.pages", "~/Documents"), ("rex", "~/Code"), ("budget-2027.xlsx", "~/Documents/Finance"), ("README.md", "~/Code/rex"),
        ("init.lua", "~/.config/nvim"), ("Reports", "~/Documents/Work"), ("report-template.docx", "~/Documents/Work/Templates"),
        ("q2-report.pdf", "~/Documents/Work/Archive"), ("Repos", "~/Code"), ("reveal-demo.mov", "~/Movies"),
        ("Rex Keynote.key", "~/Documents/Talks"), ("receipt-apple.pdf", "~/Downloads"), ("Recipes", "~/Documents"),
        ("swift-notes.md", "~/Documents/Notes"), ("Swift Playgrounds", "~/Documents"), ("photo-001.heic", "~/Pictures/Imports"),
        ("photo-002.heic", "~/Pictures/Imports"), ("Projects", "~/Documents"), ("project-plan.md", "~/Documents/Work"),
        ("prototype-ideas.md", "~/Documents/Notes"), ("ADR template.md", "~/Code/personal/kuzamil/docs"), ("0001-in-process-plugins.md", "~/Code/personal/kuzamil/docs/adr"),
        ("tax-2025.pdf", "~/Documents/Finance"), ("taxes", "~/Documents/Finance"), ("tasks.taskpaper", "~/Documents"),
        ("Café menu.pdf", "~/Downloads"), ("cv-short.pdf", "~/Documents"), ("config.toml", "~/.config/rex"),
    ]
    static let recentCount = 12

    // MARK: Result builders

    static func app(_ a: (String, String, Double)) -> LResult {
        LResult(id: "app:\(a.1)", plugin: .apps, kind: "Application", icon: .app(a.1), title: a.0,
                actions: [.init(.none, "Open"), .init(.cmd, "Show in Finder")], frecency: a.2)
    }

    static let commands: [LResult] = [
        LResult(id: "cmd:files", plugin: .files, kind: "Command", icon: .symbol("doc.text.magnifyingglass", .blue), title: "Files",
                subtitle: "Search your home folder by name", actions: [.init(.none, "Search files", .enter(.files))], frecency: 5),
        LResult(id: "cmd:run", plugin: .rex, kind: "Command", icon: .symbol("terminal", .gray), title: "Run in Rex",
                subtitle: "Run a shell command in a new tab", actions: [.init(.none, "Enter a command", .enter(.runInRex(cwd: nil, target: nil)))], frecency: 4),
        LResult(id: "cmd:claude", plugin: .rex, kind: "Command", icon: .symbol("sparkle", .orange), title: "Ask Claude",
                subtitle: "Start Claude in a new Rex tab", actions: [.init(.none, "Write a prompt", .enter(.askClaude))], frecency: 3),
    ]

    static func session(_ name: String, pick: Bool = false, command: String = "", cwd: String? = nil) -> LResult {
        let n = tabs.filter { $0.session == name }.count
        let actions: [ResultAction] = pick
            ? [.init(.none, "Run in \(name)")]
            : [.init(.none, "Go to session"), .init(.cmd, "Show tabs", .enter(.tabs(session: name))),
               .init(.opt, "Run here", .enter(.runInRex(cwd: nil, target: name)))]
        return LResult(id: "rex:s:\(name)", plugin: .rex, kind: "Rex session", icon: .symbol("rectangle.stack", .indigo), title: name,
                       subtitle: "\(n) tabs", actions: actions, frecency: name == "kuzamil" ? 6 : 2)
    }

    static func tab(_ t: RexTab) -> LResult {
        LResult(id: "rex:t:\(t.session)/\(t.label)", plugin: .rex, kind: "Rex tab", icon: .symbol("terminal", .gray), title: t.label,
                subtitle: "\(t.session) · \(t.pane)", extra: [t.session, t.pane], claude: t.claude,
                actions: [.init(.none, "Go to tab"), .init(.cmd, "Show panes", .enter(.panes(tab: t.label))),
                          .init(.opt, "Run here", .enter(.runInRex(cwd: nil, target: "\(t.session) › \(t.label)")))],
                frecency: t.claude == nil ? 1.5 : 4)
    }

    static func file(_ f: (String, String)) -> LResult {
        let isFolder = !f.0.contains(".") || f.0.hasPrefix(".")
        let ext = (f.0 as NSString).pathExtension
        let path = "\(f.1)/\(f.0)"
        return LResult(id: "file:\(path)", plugin: .files, kind: isFolder ? "Folder" : "File", icon: isFolder ? .folder : .file(ext),
                       title: f.0, subtitle: f.1,
                       actions: [.init(.none, "Open"), .init(.cmd, "Reveal in Finder"), .init(.opt, "Copy path"),
                                 .init(.ctrl, "Run in Rex here", .enter(.runInRex(cwd: isFolder ? path : f.1, target: nil)))])
    }

    static func info(_ id: String, _ plugin: PluginID, _ text: String) -> LResult {
        LResult(id: "info:\(id)", plugin: plugin, kind: "", icon: .symbol("info.circle", .gray), title: text, info: true)
    }

    // MARK: Compute

    /// `has(provider)` says whether that provider's late batch has arrived for the current Scope and query.
    static func compute(scope: ScopeKind?, q: String, has: (String) -> Bool, remoteOff: Bool, pick: String?, boost: [String: Double]) -> [LResult] {
        func boosted(_ rs: [LResult]) -> [LResult] { rs.map { var r = $0; r.frecency += boost[r.id, default: 0]; return r } }
        switch scope {
        case nil:
            if q.isEmpty { return [] }
            var pool = apps.map(app) + commands
            if has("rex"), !remoteOff { pool += sessions.map { session($0) } + tabs.map(tab) }
            var ranked = rank(boosted(pool), q, pick: pick)
            if remoteOff, has("rex"), let i = ranked.lastIndex(where: { $0.plugin == .rex && $0.kind == "Command" }) {
                ranked.insert(info("rex-remote", .rex, "Rex's Remote Control is off: turn it on in Rex › Settings to see sessions and tabs"), at: i + 1)
            }
            return ranked
        case .files:
            let all = files.map(file)
            if q.isEmpty { // pre-ordered batch: recently used, no ranking
                if has("files2") { return Array(all.prefix(recentCount)) }
                if has("files1") { return Array(all.prefix(5)) }
                return []
            }
            var pool: [LResult] = []
            if has("files1") { pool += all.prefix(all.count / 2) }
            if has("files2") { pool += all.suffix(from: all.count / 2) }
            let ranked = rank(boosted(pool), q, pick: pick)
            if ranked.isEmpty, has("files2") { return [info("nofiles", .files, "No files match “\(q)”")] }
            return ranked
        case let .runInRex(cwd, target):
            if q.isEmpty { return [info("type-cmd", .rex, "Type a shell command to run")] }
            return [LResult(id: "run:cmd", plugin: .rex, kind: "Shell command", icon: .symbol("terminal", .gray), title: "Run  \(q)",
                            subtitle: "New tab in \(target ?? "kuzamil") · \(cwd ?? "~/Code/personal/kuzamil")",
                            actions: [.init(.none, "Run in new tab"), .init(.cmd, "Run in split right"),
                                      .init(.opt, "Pick session…", .enter(.pickSession(command: q, cwd: cwd)))])]
        case .askClaude:
            if q.isEmpty { return [info("type-prompt", .rex, "Type a prompt; Claude starts in a new Rex tab")] }
            return [LResult(id: "claude:ask", plugin: .rex, kind: "Prompt", icon: .symbol("sparkle", .orange), title: "Ask Claude  “\(q)”",
                            subtitle: "New tab in kuzamil · claude '…'", actions: [.init(.none, "Ask in new tab")])]
        case let .panes(tabLabel):
            let panes = tabs.first { $0.label == tabLabel }?.panes ?? []
            let rs = panes.map { LResult(id: "rex:p:\(tabLabel)/\($0)", plugin: .rex, kind: "Rex pane", icon: .symbol("rectangle.split.2x1", .gray),
                                         title: $0, actions: [.init(.none, "Focus pane")]) }
            return q.isEmpty ? rs : rank(rs, q, pick: pick)
        case let .tabs(sessionName):
            let rs = tabs.filter { $0.session == sessionName }.map(tab)
            return q.isEmpty ? rs : rank(rs, q, pick: pick)
        case let .pickSession(command, cwd):
            let rs = sessions.map { session($0, pick: true, command: command, cwd: cwd) }
            return q.isEmpty ? rs : rank(rs, q, pick: pick)
        }
    }

    static func rank(_ pool: [LResult], _ q: String, pick: String?) -> [LResult] {
        let scored: [(LResult, Int)] = pool.compactMap { r in
            var best = tier(q, r.title)
            for e in r.extra { if let t = tier(q, e) { best = min(best ?? 9, t + 1) } }
            return best.map { (r, $0) }
        }
        return scored.sorted { a, b in
            if (a.0.id == pick) != (b.0.id == pick) { return a.0.id == pick }
            if a.1 != b.1 { return a.1 < b.1 }
            if a.0.frecency != b.0.frecency { return a.0.frecency > b.0.frecency }
            if a.0.title.count != b.0.title.count { return a.0.title.count < b.0.title.count }
            return a.0.title < b.0.title
        }.map(\.0)
    }

    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// exact 0 > prefix 1 > word start or initials 2 > substring 3.
    static func tier(_ q: String, _ t: String) -> Int? {
        let q = fold(q), t = fold(t)
        guard !q.isEmpty else { return nil }
        if t == q { return 0 }
        if t.hasPrefix(q) { return 1 }
        let words = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.contains(where: { $0.hasPrefix(q) }) { return 2 }
        if q.count > 1, String(words.compactMap(\.first)).hasPrefix(q) { return 2 }
        if t.contains(q) { return 3 }
        return nil
    }
}

// PROTOTYPE — throwaway. Summon / dismiss, the Reveal timings, and diagnostics. Keyboard model in ListController.swift.
import AppKit
import Carbon
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller!
    func applicationDidFinishLaunching(_ n: Notification) {
        installHiddenMenu()
        controller = Controller()
    }
}

final class Controller {
    let s = AppState()
    let panel = LauncherPanel()
    let hud = PassivePanel(level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2))
    var hotZones: [(PassivePanel, HotZoneView)] = []
    let hotKey = HotKey()
    var gen = 0 // invalidates scheduled steps when the user re-summons mid-animation
    var animating = false
    var previousApp: NSRunningApplication?
    var hoverWork: DispatchWorkItem?
    var bag = Set<AnyCancellable>()
    var spaceChanges = 0
    var lastShowSource = ""

    // Result list (kuzamil #11)
    var lastHandled = ""            // "<scope path>|<query>" last refreshed for a new query
    var queryGen = 0                // invalidates late batches for an older query
    var arrived = Set<String>()     // "<scope path>|<query>#<provider>"
    var lastPick: [String: String] = [:] // "<scope path>|<query>" → Result id (most recent pick only)
    var picks: [String: Double] = [:]    // in-memory frecency bump per Result id
    var pendingRestore: String?

    let bigSize = NSSize(width: 760, height: LauncherView.layoutHeight)

    init() {
        panel.contentView = FirstMouseHostingView(rootView: LauncherView(
            s: s,
            onQueryChange: { [unowned self] in onQuery() },
            onClickRow: { [unowned self] r in
                guard !r.info else { return }
                s.selID = r.id
                perform(r, s.heldMod)
            }
        ))
        panel.onCancel = { [unowned self] in dismiss("escape (cancelOperation)") }

        let hv = FirstMouseHostingView(rootView: HUDView(
            s: s,
            cycleList: { [unowned self] d in
                let n = ListVariant.allCases.count
                s.listVariant = ListVariant(rawValue: (s.listVariant.rawValue + d + n) % n)!
                s.rowHeight = s.listVariant.defaultRowHeight
                s.actionPanel = false
                refresh(.settings)
            },
            cycleHotKey: { [unowned self] d in
                s.hotKeyIndex = (s.hotKeyIndex + d + hotKeyChoices.count) % hotKeyChoices.count
                registerHotKey()
            },
            summon: { [unowned self] in show(source: "HUD timer") }
        ))
        hud.contentView = hv
        placeHUD()
        hud.orderFrontRegardless()

        HotKey.onPress = { [unowned self] in toggle(source: "hotkey \(hotKeyChoices[s.hotKeyIndex].label)") }
        registerHotKey()
        buildHotZones()

        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [unowned self] _ in
            s.log("Launcher lost key (frontmost: \(frontName()))")
            if s.isOpen && s.dismissOnResignKey { dismiss("lost key") }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main) { [unowned self] _ in
            s.log("Launcher became key; NSApp.isActive=\(NSApp.isActive)")
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [unowned self] _ in
            spaceChanges += 1
            s.log("space changed → panel visible=\(panel.isVisible) onActiveSpace=\(panel.isOnActiveSpace) key=\(panel.isKeyWindow)")
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [unowned self] n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            s.log("app activated: \(a?.localizedName ?? "?")")
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [unowned self] _ in
            s.log("screen parameters changed → rebuilding hot zones")
            buildHotZones()
            placeHUD()
        }

        let rebuild: () -> Void = { [unowned self] in DispatchQueue.main.async { self.buildHotZones() } }
        s.$originStyle.dropFirst().sink { _ in rebuild() }.store(in: &bag)
        s.$restWidth.dropFirst().sink { _ in rebuild() }.store(in: &bag)
        s.$restHeight.dropFirst().sink { _ in rebuild() }.store(in: &bag)
        s.$clickZone.dropFirst().sink { _ in rebuild() }.store(in: &bag)
        s.$notchMode.dropFirst().sink { _ in rebuild() }.store(in: &bag)
        s.$showHotZone.sink { [unowned self] v in hotZones.forEach { $0.1.outline = v } }.store(in: &bag)
        s.$hideFromRecording.sink { [unowned self] v in panel.sharingType = v ? .none : .readOnly }.store(in: &bag)

        for p in [s.$maxVisible.map { _ in () }.eraseToAnyPublisher(), s.$cap.map { _ in () }.eraseToAnyPublisher(),
                  s.$rowHeight.map { _ in () }.eraseToAnyPublisher(), s.$rexRemoteOff.map { _ in () }.eraseToAnyPublisher()] {
            p.dropFirst().sink { [unowned self] in DispatchQueue.main.async { self.refresh(.settings) } }.store(in: &bag)
        }
        installKeyMonitor()

        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [unowned self] _ in refreshState() }
        s.restHeight = max(menuBarHeight(Geometry.screenUnderMouse()), 24)
        s.log("ready. Summon with \(hotKeyChoices[s.hotKeyIndex].label) or by clicking the Origin.")
    }

    // MARK: Summon

    func registerHotKey() {
        let c = hotKeyChoices[s.hotKeyIndex]
        let st = hotKey.register(c)
        s.hotKeyStatus = st == noErr ? "✓ registered" : "✗ OSStatus \(st)"
        s.log("hotkey \(c.label): \(s.hotKeyStatus)")
    }

    func buildHotZones() {
        hotZones.forEach { $0.0.orderOut(nil) }
        hotZones = []
        for screen in NSScreen.screens {
            let o = origin(for: screen)
            var zone = o.rect
            let p = PassivePanel(level: launcherLevel)
            let v = HotZoneView()
            if o.hasNotch && s.notchMode == .off { continue } // hotkey only (#8)
            if !o.hasNotch {
                // Synthetic rest shape (pill / lip) plus a click zone that may be taller than it. Always at the screen's top edge.
                let restH = o.rect.height
                let zh = s.notchMode == .off ? restH : max(restH, s.clickZone == .edge ? 2 : max(o.menuBar, 24))
                guard zh >= 1 else { continue }
                zone = NSRect(x: o.rect.minX, y: screen.frame.maxY - zh, width: o.rect.width, height: zh)
                v.restHeight = restH
                p.ignoresMouseEvents = s.notchMode == .off
            }
            v.outline = s.showHotZone
            v.onClick = { [unowned self] in
                s.log("Notch click (mode \(s.notchMode.rawValue))")
                if s.notchMode == .click { toggle(source: "Notch click") }
            }
            v.onEnter = { [unowned self] in
                guard s.notchMode == .hover, !s.isOpen else { return }
                let w = DispatchWorkItem { [unowned self] in show(source: "Notch hover (150 ms dwell)") }
                hoverWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
            }
            v.onExit = { [unowned self] in hoverWork?.cancel() }
            p.contentView = v
            p.setFrame(zone, display: true)
            p.orderFrontRegardless()
            hotZones.append((p, v))
        }
    }

    func toggle(source: String) {
        s.isOpen ? dismiss(source) : show(source: source)
    }

    func show(source: String) {
        guard !s.isOpen else { return }
        gen += 1
        lastShowSource = source
        previousApp = NSWorkspace.shared.frontmostApplication
        let o = origin(for: Geometry.screenUnderMouse())
        s.notchWidth = o.rect.width
        s.notchHeight = o.rect.height
        s.topInset = o.topInset
        s.query = ""
        s.stack = []
        s.list = []
        s.selID = nil
        s.actionPanel = false
        s.heldMod = .none
        lastHandled = ""
        arrived.removeAll()
        withTransaction(Transaction(animation: nil)) { s.collapse() }

        panel.setFrame(bigFrame(o), display: true)
        panel.orderFrontRegardless()
        panel.makeKey() // never NSApp.activate
        s.isOpen = true
        s.log("show via \(source); previous app: \(previousApp?.localizedName ?? "?"), notch \(fmt(o.rect))")

        let g = gen
        DispatchQueue.main.async { [unowned self] in
            guard g == gen else { return }
            animateOpen(g, o)
        }
    }

    func animateOpen(_ g: Int, _ o: OriginInfo) {
        let k = s.k
        animating = true
        var total = 0.0
        switch s.variant {
        case .springGrow:
            withAnimation(.spring(response: 0.38 * k, dampingFraction: 0.78)) {
                s.width = s.expandedWidth; s.height = s.expandedHeight; s.topR = s.openTopR; s.bottomR = 22
            }
            after(0.08 * k, g) { withAnimation(.easeOut(duration: 0.2 * k)) { self.s.contentVisible = true } }
            total = 0.5 * k
        case .sidewaysThenDown:
            withAnimation(.easeOut(duration: 0.16 * k)) {
                s.width = s.expandedWidth; s.height = s.topInset + s.barHeight; s.topR = s.openTopR; s.bottomR = 16
            }
            after(0.1 * k, g) { withAnimation(.easeOut(duration: 0.15 * k)) { self.s.contentVisible = true } }
            after(0.16 * k, g) {
                withAnimation(.spring(response: 0.32 * k, dampingFraction: 0.85)) {
                    self.s.height = self.s.expandedHeight; self.s.bottomR = 22
                }
            }
            total = 0.6 * k
        case .contentDriven:
            withAnimation(.spring(response: 0.34 * k, dampingFraction: 0.8)) {
                s.width = s.expandedWidth; s.height = s.expandedHeight; s.topR = s.openTopR; s.bottomR = 20
            }
            after(0.08 * k, g) { withAnimation(.easeOut(duration: 0.18 * k)) { self.s.contentVisible = true } }
            total = 0.45 * k
        }
        s.focusToken += 1
        after(total, g) {
            self.animating = false
            self.snapIfNeeded()
        }
    }

    // MARK: Dismiss

    func dismiss(_ reason: String) {
        guard s.isOpen else { return }
        gen += 1
        let g = gen
        s.isOpen = false
        hoverWork?.cancel()
        let k = s.k
        if s.windowMode == .snap { panel.setFrame(bigFrame(currentOrigin()), display: true) }
        withAnimation(.easeOut(duration: 0.08 * k)) { s.contentVisible = false }
        var total = 0.0
        switch s.variant {
        case .springGrow, .contentDriven:
            withAnimation(.spring(response: 0.28 * k, dampingFraction: 1.0)) { collapseShape() }
            total = 0.32 * k
        case .sidewaysThenDown:
            withAnimation(.easeIn(duration: 0.14 * k)) { s.height = s.topInset + s.barHeight; s.bottomR = 16 }
            after(0.14 * k, g) { withAnimation(.easeIn(duration: 0.14 * k)) { self.collapseShape() } }
            total = 0.3 * k
        }
        s.log("dismiss via \(reason)")
        after(total, g) {
            self.panel.orderOut(nil)
            let now = NSWorkspace.shared.frontmostApplication
            let same = now?.processIdentifier == self.previousApp?.processIdentifier
            self.s.log("ordered out; frontmost now \(now?.localizedName ?? "?") (\(same ? "same as before ✓" : "CHANGED ✗"))")
        }
    }

    private func collapseShape() {
        s.width = s.notchWidth; s.height = s.notchHeight; s.topR = 0; s.bottomR = 10
    }

    // MARK: Window strategy

    func currentOrigin() -> OriginInfo {
        let screen = panel.screen ?? Geometry.screenUnderMouse()
        return origin(for: screen)
    }

    func menuBarHeight(_ screen: NSScreen) -> CGFloat { screen.frame.maxY - screen.visibleFrame.maxY } // 0 when the menu bar auto-hides

    /// The Origin for a screen: the Notch if it has one, otherwise a top-center rect built from the HUD settings.
    func origin(for screen: NSScreen) -> OriginInfo {
        var o = Geometry.origin(for: screen)
        if o.hasNotch { o.topInset = o.rect.height; return o }
        let f = screen.frame
        let mb = menuBarHeight(screen)
        let style = s.originStyle
        let h: CGFloat = (style == .pill || style == .lip) ? s.restHeight : 0
        let drop: CGFloat = style == .belowMenuBar ? mb : 0
        o.rect = NSRect(x: f.midX - s.restWidth / 2, y: f.maxY - drop - h, width: s.restWidth, height: h)
        o.topInset = style == .belowMenuBar ? 0 : (s.bandWhenOpen ? max(mb, style == .pill ? h : 0) : 0)
        o.menuBar = mb
        return o
    }

    func bigFrame(_ o: OriginInfo) -> NSRect {
        NSRect(x: o.rect.midX - bigSize.width / 2, y: o.rect.maxY - bigSize.height, width: bigSize.width, height: bigSize.height)
    }

    func snapIfNeeded() {
        guard s.windowMode == .snap, s.isOpen, !animating else { return }
        let o = currentOrigin()
        let w = s.width + 2 * s.topR, h = s.height
        panel.setFrame(NSRect(x: o.rect.midX - w / 2, y: o.rect.maxY - h, width: w, height: h), display: true)
    }

    // MARK: Diagnostics

    func refreshState() {
        let fr = panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        let mouseScreen = Geometry.screenUnderMouse()
        let o = origin(for: mouseScreen)
        s.stateLines = [
            "launcher: open=\(s.isOpen) visible=\(panel.isVisible) key=\(panel.isKeyWindow) onActiveSpace=\(panel.isOnActiveSpace) firstResponder=\(fr)",
            "window: \(fmt(panel.frame)) (\(s.windowMode.rawValue))  sharingType=\(panel.sharingType == .none ? "none" : "readOnly")",
            "NSApp.isActive=\(NSApp.isActive)  frontmost=\(frontName())  previous=\(previousApp?.localizedName ?? "-")",
            "mouse screen: \(mouseScreen.localizedName)  notch=\(o.hasNotch) rest \(fmt(o.rect))  menu bar=\(Int(o.menuBar)) pt  top inset=\(Int(o.topInset)) pt",
            "scope stack: " + (s.stack.isEmpty ? "Root" : "Root › " + s.stack.map(\.kind.title).joined(separator: " › ")) + "   query: “\(s.query)”",
            "results: \(s.list.count) (cap \(Int(s.cap)), visible \(Int(s.maxVisible)))  selected: \(s.selected?.title ?? "-") (moved by me=\(s.userMoved))",
            "held modifier: \(s.heldMod == .none ? "none" : s.heldMod.rawValue)  action panel=\(s.actionPanel)  launcher height \(Int(s.expandedHeight)) pt",
            "batches arrived: " + arrived.filter { $0.hasPrefix(currentKey + "#") }.map { String($0.split(separator: "#").last ?? "") }.sorted().joined(separator: ", "),
        ]
    }

    func frontName() -> String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "?" }

    func placeHUD() {
        let screen = NSScreen.screens.first { Geometry.origin(for: $0).hasNotch } ?? NSScreen.main!
        hud.contentView?.layoutSubtreeIfNeeded()
        let size = hud.contentView?.fittingSize ?? NSSize(width: 640, height: 380)
        let vf = screen.visibleFrame
        hud.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.minY + 16, width: size.width, height: size.height), display: true)
    }

    func after(_ t: Double, _ g: Int, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [unowned self] in
            guard g == gen else { return }
            f()
        }
    }
}

func fmt(_ r: NSRect) -> String {
    String(format: "(%.0f,%.0f %.0f×%.0f)", r.minX, r.minY, r.width, r.height)
}

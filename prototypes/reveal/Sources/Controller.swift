// PROTOTYPE — throwaway. Summon / dismiss, the three Reveal timings, and diagnostics.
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

    let bigSize = NSSize(width: 760, height: 520)

    init() {
        panel.contentView = FirstMouseHostingView(rootView: LauncherView(
            s: s,
            onSubmit: { [unowned self] in s.log("submit “\(s.query)” → \(s.results.first ?? "nothing")"); dismiss("return") },
            onEscape: { [unowned self] in dismiss("escape (onExitCommand)") },
            onQueryChange: { [unowned self] in queryChanged() }
        ))
        panel.onCancel = { [unowned self] in dismiss("escape (cancelOperation)") }

        let hv = FirstMouseHostingView(rootView: HUDView(
            s: s,
            cycleVariant: { [unowned self] d in
                if s.isOpen { dismiss("variant change") }
                s.variant = Variant(rawValue: (s.variant.rawValue + d + 3) % 3)!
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

        s.$showHotZone.sink { [unowned self] v in hotZones.forEach { $0.1.outline = v } }.store(in: &bag)
        s.$hideFromRecording.sink { [unowned self] v in panel.sharingType = v ? .none : .readOnly }.store(in: &bag)

        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [unowned self] _ in refreshState() }
        s.log("ready. Summon with \(hotKeyChoices[s.hotKeyIndex].label) or by clicking the Notch.")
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
            let o = Geometry.origin(for: screen)
            guard o.hasNotch else { continue }
            let p = PassivePanel(level: launcherLevel)
            let v = HotZoneView()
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
            p.setFrame(o.rect, display: true)
            p.orderFrontRegardless()
            hotZones.append((p, v))
            s.log("hot zone on \(screen.localizedName): \(fmt(o.rect))")
        }
        if hotZones.isEmpty { s.log("no notched screen found") }
    }

    func toggle(source: String) {
        s.isOpen ? dismiss(source) : show(source: source)
    }

    func show(source: String) {
        guard !s.isOpen else { return }
        gen += 1
        lastShowSource = source
        previousApp = NSWorkspace.shared.frontmostApplication
        let o = Geometry.origin(for: Geometry.screenUnderMouse())
        s.notchWidth = o.rect.width
        s.notchHeight = o.rect.height
        s.query = ""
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
                s.width = s.expandedWidth; s.height = s.expandedHeight; s.topR = 10; s.bottomR = 22
            }
            after(0.08 * k, g) { withAnimation(.easeOut(duration: 0.2 * k)) { self.s.contentVisible = true } }
            total = 0.5 * k
        case .sidewaysThenDown:
            withAnimation(.easeOut(duration: 0.16 * k)) {
                s.width = s.expandedWidth; s.height = s.notchHeight + s.barHeight; s.topR = 10; s.bottomR = 16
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
                s.width = s.expandedWidth; s.height = s.expandedHeight; s.topR = 10; s.bottomR = 20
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

    func queryChanged() {
        guard s.isOpen, s.variant == .contentDriven else { return }
        if s.windowMode == .snap { panel.setFrame(bigFrame(currentOrigin()), display: true) }
        withAnimation(.spring(response: 0.3 * s.k, dampingFraction: 0.85)) { s.height = s.expandedHeight }
        let g = gen
        after(0.35 * s.k, g) { self.snapIfNeeded() }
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
            withAnimation(.easeIn(duration: 0.14 * k)) { s.height = s.notchHeight + s.barHeight; s.bottomR = 16 }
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
        return Geometry.origin(for: screen)
    }

    func bigFrame(_ o: OriginInfo) -> NSRect {
        NSRect(x: o.rect.midX - bigSize.width / 2, y: o.screen.frame.maxY - bigSize.height, width: bigSize.width, height: bigSize.height)
    }

    func snapIfNeeded() {
        guard s.windowMode == .snap, s.isOpen, !animating else { return }
        let o = currentOrigin()
        let w = s.width + 2 * s.topR, h = s.height
        panel.setFrame(NSRect(x: o.rect.midX - w / 2, y: o.screen.frame.maxY - h, width: w, height: h), display: true)
    }

    // MARK: Diagnostics

    func refreshState() {
        let fr = panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        let mouseScreen = Geometry.screenUnderMouse()
        let o = Geometry.origin(for: mouseScreen)
        s.stateLines = [
            "launcher: open=\(s.isOpen) visible=\(panel.isVisible) key=\(panel.isKeyWindow) onActiveSpace=\(panel.isOnActiveSpace) firstResponder=\(fr)",
            "window: \(fmt(panel.frame)) (\(s.windowMode.rawValue))  sharingType=\(panel.sharingType == .none ? "none" : "readOnly")",
            "NSApp.isActive=\(NSApp.isActive)  frontmost=\(frontName())  previous=\(previousApp?.localizedName ?? "-")",
            "Secure Input on=\(IsSecureEventInputEnabled())  space changes=\(spaceChanges)  last summon: \(lastShowSource)",
            "mouse screen: \(mouseScreen.localizedName)  notch=\(o.hasNotch) \(fmt(o.rect))",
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

    private func after(_ t: Double, _ g: Int, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [unowned self] in
            guard g == gen else { return }
            f()
        }
    }
}

func fmt(_ r: NSRect) -> String {
    String(format: "(%.0f,%.0f %.0f×%.0f)", r.minX, r.minY, r.width, r.height)
}

import AppKit
import KuzamilCore
import os
import SwiftUI

private let log = Logger(subsystem: "kuzamil", category: "launcher")

/// Shows the Launcher engine in a panel at the top center of the screen under the mouse pointer,
/// and feeds it key events. All behaviour lives in the engine; this only renders and forwards.
@MainActor
final class LauncherWindowController {
    private let launcher: Launcher
    private let panel = LauncherPanel()
    private let focus = FocusRequest()
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?

    init(launcher: Launcher) {
        self.launcher = launcher
        panel.contentView = NSHostingView(rootView: LauncherView(launcher: launcher, focus: focus))
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, let key = Self.key(for: event) else { return event }
            self.launcher.handle(key)
            return nil
        }
        observe()
    }

    func toggle() {
        launcher.isOpen ? launcher.dismiss() : launcher.summon()
    }

    // MARK: Following the engine

    /// Re-runs whenever the engine's open state or Result count changes.
    private func observe() {
        let (isOpen, rows) = withObservationTracking {
            (launcher.isOpen, launcher.results.count)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if isOpen, !panel.isVisible {
            show()
        } else if !isOpen, panel.isVisible {
            hide()
        }
        if isOpen { resize(rows: rows) }
    }

    private func show() {
        previousApp = NSWorkspace.shared.frontmostApplication
        let screen = Self.screenUnderMouse()
        panel.setFrame(frame(on: screen, rows: 0), display: true)
        panel.orderFrontRegardless()
        panel.makeKey() // never NSApp.activate: the previous app stays frontmost
        focus.token += 1
        log.info("summoned; NSApp.isActive=\(NSApp.isActive), frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?", privacy: .public)")
    }

    private func hide() {
        panel.orderOut(nil)
        let now = NSWorkspace.shared.frontmostApplication
        let same = now?.processIdentifier == previousApp?.processIdentifier
        log.info("dismissed; frontmost=\(now?.localizedName ?? "?", privacy: .public) (\(same ? "unchanged" : "changed", privacy: .public))")
    }

    private func resize(rows: Int) {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        panel.setFrame(frame(on: screen, rows: rows), display: true)
    }

    /// Top center of `screen`, just below the Notch or menu bar, sized to the visible content so
    /// clear pixels never block clicks.
    private func frame(on screen: NSScreen, rows: Int) -> NSRect {
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        let height = LauncherView.height(rows: rows)
        return NSRect(x: screen.frame.midX - LauncherView.width / 2, y: top - height, width: LauncherView.width, height: height)
    }

    private static func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    // MARK: Keys

    private static func key(for event: NSEvent) -> Launcher.Key? {
        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 53: return .escape
        case 36, 76: return .enter(modifier(event.modifierFlags))
        default: return nil
        }
    }

    private static func modifier(_ flags: NSEvent.ModifierFlags) -> Modifier? {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) { return .command }
        if flags.contains(.option) { return .option }
        if flags.contains(.control) { return .control }
        if flags.contains(.shift) { return .shift }
        return nil
    }
}

/// Bumped on every summon so the view can put the text field in focus.
@MainActor
@Observable
final class FocusRequest {
    var token = 0
}

/// Borderless and non-activating, but able to become key so the text field takes typing.
final class LauncherPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

import AppKit
import KuzamilCore
import os
import SwiftUI

private let log = Logger(subsystem: "kuzamil", category: "launcher")

/// Shows the Launcher engine on the screen under the mouse pointer, growing it out of that
/// screen's Origin (the Reveal), and feeds it key events. All behaviour lives in the engine; this
/// only renders and forwards.
@MainActor
final class LauncherWindowController {
    private static let openSpring = Animation.spring(response: 0.34, dampingFraction: 0.8)
    /// How long the dismiss Reveal takes, in seconds.
    nonisolated static let closeDuration = 0.3
    private static let closeMotion = Animation.spring(duration: closeDuration, bounce: 0)
    private static let contentDelay: Duration = .milliseconds(80)

    private let launcher: Launcher
    private let panel = LauncherPanel()
    private let focus = FocusRequest()
    private let reveal = RevealState()
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?

    /// The screen the Launcher is on while shown. Its Origin is recomputed from it every time and
    /// never kept.
    private var screen: NSScreen?
    /// True from the start of the Reveal until the start of its reverse.
    private var isShown = false
    private var layout = LauncherView.Layout()
    /// Bumped on every summon, dismissal, resize and screen change so motion finishing late from
    /// an earlier one never moves or hides the window.
    private var generation = 0
    private var summons = 0
    /// The engine's beep count last seen, so each new beep plays once.
    private var beeps = 0

    init(launcher: Launcher) {
        self.launcher = launcher
        let hosting = RevealHostingView(reveal: reveal, rootView: RevealView(reveal: reveal) {
            LauncherView(launcher: launcher, focus: focus)
        })
        hosting.sizingOptions = [] // the controller sizes the window, never SwiftUI
        panel.contentView = hosting
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if event.type == .flagsChanged {
                self.launcher.hold(Modifier.held(in: Self.modifiers(event.modifierFlags)))
                return event
            }
            guard let key = Self.key(for: event) else { return event }
            // Keys the engine leaves alone (⌫ with text in the field) go on to the field.
            return self.launcher.handle(key) ? nil : event
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersChanged() }
        }
        observe()
    }

    // MARK: Following the engine

    /// Re-runs whenever the engine's open state, Result count, Scope depth or beep count changes.
    private func observe() {
        let (isOpen, layout, beeps) = withObservationTracking {
            (
                launcher.isOpen,
                LauncherView.Layout(rows: launcher.results.count, hasBreadcrumb: !launcher.scopes.isEmpty),
                launcher.beeps
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if beeps > self.beeps { NSSound.beep() }
        self.beeps = beeps
        if isOpen, !isShown {
            show(layout)
        } else if !isOpen, isShown {
            hide()
        } else if isOpen, layout != self.layout {
            resize(layout)
        }
    }

    // MARK: The Reveal

    private func show(_ layout: LauncherView.Layout) {
        generation += 1
        summons += 1
        let token = generation
        let summon = summons
        isShown = true
        self.layout = layout
        previousApp = NSWorkspace.shared.frontmostApplication
        let screen = Self.screenUnderMouse()
        self.screen = screen
        let origin = Origin(for: ScreenGeometry(screen))
        let contentHeight = LauncherView.height(layout)

        withTransaction(Transaction(animation: nil)) {
            reveal.collapse(to: origin)
            reveal.contentVisible = false
            reveal.bandHeight = origin.bandHeight
            reveal.contentHeight = contentHeight
        }
        panel.setFrame(origin.windowFrame(contentHeight: contentHeight, settled: false), display: true)
        panel.orderFrontRegardless()
        panel.makeKey() // never NSApp.activate: the previous app stays frontmost
        focus.token += 1
        log.debug("summon: panel.frame=\(NSStringFromRect(self.panel.frame), privacy: .public)")
        log.info("summoned; NSApp.isActive=\(NSApp.isActive), frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?", privacy: .public), notch=\(origin.hasNotch)")

        // Let the collapsed shape reach the screen before springing out of it.
        Task { @MainActor in
            guard token == self.generation else { return }
            withAnimation(Self.openSpring, completionCriteria: .removed) {
                self.reveal.open(on: origin, contentHeight: contentHeight)
            } completion: {
                self.snapWindow(ifStill: token)
            }
            try? await Task.sleep(for: Self.contentDelay)
            // Results arriving meanwhile bump the generation, so check the summon instead.
            guard summon == self.summons, self.isShown else { return }
            withAnimation(.easeOut(duration: 0.18)) { self.reveal.contentVisible = true }
        }
    }

    private func hide() {
        generation += 1
        let token = generation
        isShown = false
        guard let screen = currentScreen() else { return finishHiding() }
        let origin = Origin(for: ScreenGeometry(screen))
        withAnimation(.easeOut(duration: 0.08)) { reveal.contentVisible = false }
        withAnimation(Self.closeMotion, completionCriteria: .logicallyComplete) {
            reveal.collapse(to: origin)
        } completion: {
            guard token == self.generation else { return }
            self.finishHiding()
        }
    }

    private func finishHiding() {
        panel.orderOut(nil)
        let now = NSWorkspace.shared.frontmostApplication
        let same = now?.processIdentifier == previousApp?.processIdentifier
        log.info("dismissed; frontmost=\(now?.localizedName ?? "?", privacy: .public) (\(same ? "unchanged" : "changed", privacy: .public))")
    }

    /// Grows or shrinks the shape with the Result count and breadcrumb. The window grows before the shape does
    /// and shrinks after it has settled, so the shape is never cut off. Only its height and bottom edge
    /// change: moving its sides would shift the centred shape sideways for a frame.
    private func resize(_ layout: LauncherView.Layout) {
        guard let screen = currentScreen() else { return }
        generation += 1
        let token = generation
        self.layout = layout
        let origin = Origin(for: ScreenGeometry(screen))
        let contentHeight = LauncherView.height(layout)
        let frame = origin.windowFrame(contentHeight: contentHeight, settled: false)
        panel.setFrame(frame.union(panel.frame), display: true)
        log.debug("resize: panel.frame=\(NSStringFromRect(self.panel.frame), privacy: .public)")
        reveal.contentHeight = max(reveal.contentHeight, contentHeight)
        withAnimation(Self.openSpring, completionCriteria: .removed) {
            reveal.open(on: origin, contentHeight: contentHeight)
        } completion: {
            self.snapWindow(ifStill: token)
        }
    }

    /// Fits the window's height to the open shape at rest. Its sides keep their overshoot room;
    /// `RevealHostingView` lets clicks there through.
    private func snapWindow(ifStill token: Int) {
        guard token == generation, isShown, let screen = currentScreen() else { return }
        let origin = Origin(for: ScreenGeometry(screen))
        let contentHeight = LauncherView.height(layout)
        reveal.contentHeight = contentHeight
        panel.setFrame(origin.windowFrame(contentHeight: contentHeight, settled: true), display: true)
        log.debug("settled: panel.frame=\(NSStringFromRect(self.panel.frame), privacy: .public)")
    }

    /// Resolution, display arrangement or menu bar height changed: recompute the Origin and put
    /// the open Launcher where it now belongs.
    private func screenParametersChanged() {
        guard isShown else { return }
        if let screen, !NSScreen.screens.contains(screen) { self.screen = Self.screenUnderMouse() }
        guard let screen = currentScreen() else { return }
        generation += 1
        let origin = Origin(for: ScreenGeometry(screen))
        let contentHeight = LauncherView.height(layout)
        withTransaction(Transaction(animation: nil)) {
            reveal.bandHeight = origin.bandHeight
            reveal.contentHeight = contentHeight
            reveal.contentVisible = true
            reveal.open(on: origin, contentHeight: contentHeight)
        }
        panel.setFrame(origin.windowFrame(contentHeight: contentHeight, settled: true), display: true)
    }

    private func currentScreen() -> NSScreen? {
        screen ?? panel.screen ?? NSScreen.main
    }

    private static func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    // MARK: Keys

    private static func key(for event: NSEvent) -> Launcher.Key? {
        Launcher.Key(keyCode: event.keyCode, modifiers: modifiers(event.modifierFlags))
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> Set<Modifier> {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var modifiers: Set<Modifier> = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        return modifiers
    }
}

/// Bumped on every summon so the view can put the text field in focus.
@MainActor
@Observable
final class FocusRequest {
    var token = 0
}

/// Borderless and non-activating, but able to become key so the text field takes typing. Clear
/// everywhere the Reveal's shape isn't drawn; `RevealHostingView` lets clicks there through.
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
        sharingType = .readOnly // stays visible in screen recordings
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// PROTOTYPE — throwaway. Geometry, Carbon hotkey, and window subclasses.
import AppKit
import Carbon
import SwiftUI

// MARK: Notch geometry

struct OriginInfo {
    let screen: NSScreen
    var rect: NSRect // the shape at rest; global coordinates, bottom-left origin
    let hasNotch: Bool
    var topInset: CGFloat = 0
    var menuBar: CGFloat = 0
}

enum Geometry {
    static func origin(for screen: NSScreen) -> OriginInfo {
        let f = screen.frame
        if screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            let h = screen.safeAreaInsets.top
            // Width derived from the two widths so it works whether the aux rects are global or screen-local.
            let w = f.width - l.width - r.width
            return OriginInfo(screen: screen, rect: NSRect(x: f.minX + l.width, y: f.maxY - h, width: w, height: h), hasNotch: true)
        }
        let mb = max(f.maxY - screen.visibleFrame.maxY, 24)
        let w: CGFloat = 200
        return OriginInfo(screen: screen, rect: NSRect(x: f.midX - w / 2, y: f.maxY - mb, width: w, height: mb), hasNotch: false)
    }

    static func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

// MARK: Carbon global hotkey (what KeyboardShortcuts wraps; no permissions needed)

struct HotKeyChoice {
    let label: String
    let keyCode: UInt32
    let modifiers: UInt32
}

let hotKeyChoices: [HotKeyChoice] = [
    .init(label: "⌥Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)),
    .init(label: "⌃⌥Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
    .init(label: "⌘⇧Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey)),
    .init(label: "⌃Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey)),
    .init(label: "⌥⌘K", keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(optionKey | cmdKey)),
]

final class HotKey {
    static var onPress: (() -> Void)?
    private static var handlerInstalled = false
    private var ref: EventHotKeyRef?

    func register(_ c: HotKeyChoice) -> OSStatus {
        unregister()
        if !Self.handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.onPress?() }
                return noErr
            }, 1, &spec, nil, nil)
            Self.handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x4B5A_4D4C), id: 1)
        return RegisterEventHotKey(c.keyCode, c.modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
}

// MARK: Windows

let launcherLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
let allSpaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

/// The Launcher window: non-activating, but can become key so the text field takes typing.
final class LauncherPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = launcherLevel
        collectionBehavior = allSpaces
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// A panel that never takes key status (HUD, notch hot zone).
final class PassivePanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        self.level = level
        collectionBehavior = allSpaces
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Covers the Notch rect. Opaque black is invisible over the physical cutout; fully clear pixels would pass clicks through.
final class HotZoneView: NSView {
    var onClick: (() -> Void)?
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var outline = false { didSet { needsDisplay = true } }
    var restHeight: CGFloat = 0 // > 0: draw a synthetic black rest shape this tall at the top (non-notched screens)

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.01).setFill() // near-invisible: keeps the hardware corners, still catches clicks
        bounds.fill()
        if restHeight > 0 {
            let r = NSRect(x: bounds.minX, y: bounds.maxY - restHeight, width: bounds.width, height: restHeight)
            let br = min(10, restHeight / 2)
            let p = NSBezierPath()
            p.move(to: NSPoint(x: r.minX, y: r.maxY))
            p.line(to: NSPoint(x: r.minX, y: r.minY + br))
            p.curve(to: NSPoint(x: r.minX + br, y: r.minY), controlPoint1: NSPoint(x: r.minX, y: r.minY), controlPoint2: NSPoint(x: r.minX, y: r.minY))
            p.line(to: NSPoint(x: r.maxX - br, y: r.minY))
            p.curve(to: NSPoint(x: r.maxX, y: r.minY + br), controlPoint1: NSPoint(x: r.maxX, y: r.minY), controlPoint2: NSPoint(x: r.maxX, y: r.minY))
            p.line(to: NSPoint(x: r.maxX, y: r.maxY))
            p.close()
            NSColor.black.setFill()
            p.fill()
        }
        if outline {
            NSColor.systemRed.setStroke()
            let p = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
            p.lineWidth = 2
            p.stroke()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

func installHiddenMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem()
    main.addItem(appItem)
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu

    let editItem = NSMenuItem()
    main.addItem(editItem)
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    NSApp.mainMenu = main
}

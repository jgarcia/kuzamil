# Notch window APIs for a macOS launcher (research)

Researched 2026-12-04. Sources: Apple's developer docs (read through the JSON docs endpoint), the macOS SDK headers in Xcode, and source code from four projects pinned to specific commits:

| Repo | Commit used |
|---|---|
| Lakr233/NotchDrop | `e70b3d715a99e47de6eb823540282eafc7401a3a` |
| TheBoredTeam/boring.notch | `b7611bbf32c627a3427408fc142486900d71a23f` |
| MrKai77/DynamicNotchKit | `cd0b3e52d537db115ad3a9d89601f20e0bee8d27` |
| sindresorhus/KeyboardShortcuts | `772133d9dbe800fdac0473226822994c5c162c58` |

Labels used below: **[Apple]** means Apple's docs or SDK header say this. **[OSS]** means it was read in the cited source file. **[Inference]** is my reasoning or general knowledge that I did not check against a primary source. Anything marked [Inference] should be prototyped before we rely on it.

## Summary of recommendations

1. **Notch detection.** A screen has a notch when `safeAreaInsets.top > 0` and both `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` are non-nil (macOS 12+). The notch rect is the gap between the two auxiliary rects (left.maxX to right.minX). Its height is `safeAreaInsets.top`. Re-read everything on `NSApplication.didChangeScreenParametersNotification`, and never cache `NSScreen` values. On a screen without a notch, use a synthetic rect at top-center that is as tall as the menu bar (`frame.maxY - visibleFrame.maxY`).
2. **Window.** Use one `NSPanel` subclass with style mask `[.borderless, .nonactivatingPanel]`. Set `backgroundColor = .clear`, `isOpaque = false`, `hasShadow = false`, `level = .mainMenu + 3` (boring.notch's choice) or `.statusBar + n`, and `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`. Set `hidesOnDeactivate = false`. Show it with `orderFrontRegardless()`. Draw the black notch shape in SwiftUI inside an `NSHostingView`. Do not use private CGS/SkyLight APIs. boring.notch uses them, but only to show on the lock screen and to be extra robust in full-screen spaces.
3. **Keyboard without stealing activation.** Make the app an agent (`LSUIElement = YES` or `.accessory`). Use a `.nonactivatingPanel` that overrides `canBecomeKey` to return `true`. Show it with `makeKeyAndOrderFront` / `orderFrontRegardless` and **never** call `NSApp.activate`. Add a hidden main menu with an Edit menu so ⌘C/⌘V/⌘A work in the text field (see gotchas).
4. **Global hotkey.** Use `sindresorhus/KeyboardShortcuts`. It wraps Carbon `RegisterEventHotKey`, needs no permission prompt, and works in the sandbox. boring.notch uses it too. Avoid `NSEvent.addGlobalMonitorForEvents` for keys, because key events need Accessibility trust and the monitor cannot consume the event.
5. **Clicking the notch.** Keep a small collapsed panel exactly over the notch rect, always ordered front. Detect hover and click in that view with SwiftUI `.onHover` / `.onTapGesture` (or an `NSTrackingArea` with `.activeAlways`), and override `acceptsFirstMouse` to return `true`. This needs no permissions. NotchDrop's approach also needs no permission: a global plus local `.leftMouseDown` monitor that hit-tests `NSEvent.mouseLocation` against the notch rect. But that can only observe the click, never consume it.

---

## 1. Detecting the notch and its exact rect

### Apple API facts
- `NSScreen.safeAreaInsets` (macOS 12.0+) gives "the distances from the screen's edges at which content isn't obscured". "On some Macs, the insets reflect the portion of the screen covered by the camera housing." [Apple: appkit/nsscreen/safeareainsets]
- `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` (macOS 12.0+) [Apple: appkit/nsscreen/auxiliarytopleftarea-uglc, …toprightarea-gr2n]:
  - When the top inset is non-zero, each is "the visible top-left [right] portion of the screen".
  - The rectangle "is specified in **global screen coordinates** and lies outside the safe area".
  - "If the top portion of the screen isn't obscured, the value of this property is `nil` in Swift."
- `visibleFrame` excludes the Dock and the menu bar. On Macs with a camera housing it also excludes "the bezel or the visible areas on either side". Apple says "Don't cache the rectangle in this property." [Apple: appkit/nsscreen/visibleframe]
- `NSScreen.screens`: "The array should not be cached. Screens can be added, removed, or dynamically reconfigured at any time. When the display configuration is changed, the default notification center sends a `didChangeScreenParametersNotification`." [Apple: appkit/nsscreen/screens]
- `NSApplication.didChangeScreenParametersNotification` is posted when the display configuration changes, either programmatically or in the Displays settings. It is posted on the main actor and has no `userInfo`. [Apple: appkit/nsapplication/didchangescreenparametersnotification]
- `NSWorkspace.activeSpaceDidChangeNotification` must be observed on `NSWorkspace.shared.notificationCenter`, not the default center. [Apple: appkit/nsworkspace/activespacedidchangenotification]

### How the OSS apps do it
- **NotchDrop** ([Ext+NSScreen.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/Ext+NSScreen.swift)):
  ```swift
  guard safeAreaInsets.top > 0 else { return .zero }
  let notchHeight = safeAreaInsets.top
  let leftPadding = auxiliaryTopLeftArea?.width ?? 0
  let rightPadding = auxiliaryTopRightArea?.width ?? 0
  guard leftPadding > 0, rightPadding > 0 else { return .zero }
  let notchWidth = fullWidth - leftPadding - rightPadding
  ```
  - It prefers the built-in display, found with `CGDisplayIsBuiltin` on `deviceDescription["NSScreenNumber"]`, when that display has a notch. Otherwise it uses `.main` ([AppDelegate.swift `findScreenFitsOurNeeds`](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/AppDelegate.swift)).
  - On `didChangeScreenParametersNotification` it destroys and rebuilds the window.
  - The fallback when there is no notch is a hard-coded 150×28 ([NotchWindowController.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/NotchWindowController.swift)).
- **boring.notch** ([sizing/matters.swift `getClosedNotchSize`](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/sizing/matters.swift)):
  - Width is `screen.frame.width - topLeft - topRight + 4`.
  - Height is either `safeAreaInsets.top` or `frame.maxY - visibleFrame.maxY` ("match menu bar"), depending on a user setting.
  - Fallback width is 185.
  - It supports one window per screen, keyed by display UUID. `screenConfigurationDidChange` compares screen count, UUIDs and frames before rebuilding ([boringNotchApp.swift L456-470](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/boringNotchApp.swift#L456-L470)).
  - `deviceHasNotch()` loops over `NSScreen.screens` checking `safeAreaInsets.top > 0` (L446-455).
- **DynamicNotchKit** ([Utility/NSScreen+Extensions.swift](https://github.com/MrKai77/DynamicNotchKit/blob/cd0b3e52d537db115ad3a9d89601f20e0bee8d27/Sources/DynamicNotchKit/Utility/NSScreen+Extensions.swift)):
  - `hasNotch` checks that both auxiliary areas are non-nil.
  - `notchFrame` is centred at `frame.midX`, sitting at `frame.maxY - height`.
  - `notchFrameWithMenubarAsBackup` falls back to 300 pt × `menubarHeight`.
  - It re-initialises the window on every `didChangeScreenParametersNotification` ([DynamicNotch.swift L143-153](https://github.com/MrKai77/DynamicNotchKit/blob/cd0b3e52d537db115ad3a9d89601f20e0bee8d27/Sources/DynamicNotchKit/DynamicNotch/DynamicNotch.swift#L143-L153)).
  - It defaults to `NSScreen.screens[0]` and also provides `screenWithMouse`.

All three apps assume the notch is horizontally centred and compute its width by subtraction. Because Apple documents the auxiliary rects in global coordinates, the gap between them can be used directly, with no centring assumption. That last point is [Inference], but it follows from the [Apple] doc.

### Sketch
```swift
extension NSScreen {
    /// Exact notch rect in global (bottom-left origin) coordinates, or nil.
    var notchRect: NSRect? {
        guard safeAreaInsets.top > 0,
              let l = auxiliaryTopLeftArea, let r = auxiliaryTopRightArea else { return nil }
        return NSRect(x: l.maxX, y: frame.maxY - safeAreaInsets.top,
                      width: r.minX - l.maxX, height: safeAreaInsets.top)
    }
    var menuBarHeight: CGFloat { frame.maxY - visibleFrame.maxY }
    /// Rect the reveal animation grows out of.
    var revealAnchorRect: NSRect {
        notchRect ?? NSRect(x: frame.midX - 100, y: frame.maxY - max(menuBarHeight, 24),
                            width: 200, height: max(menuBarHeight, 24))
    }
    var isBuiltIn: Bool {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return false }
        return CGDisplayIsBuiltin(n.uint32Value) != 0
    }
}
// Pick target: screen under the mouse (launcher UX) or the notched screen.
let target = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
           ?? NSScreen.main!
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                       object: nil, queue: .main) { _ in /* rebuild/reposition */ }
```

### Gotchas
- `menuBarHeight` from `visibleFrame` is probably 0 when the menu bar auto-hides, or in a full-screen space. Use a minimum value. [Inference]
- The notch's size in points changes with the display scaling mode, so recompute it on the screen-parameters notification. Clamshell mode removes the notched screen entirely. [Inference, consistent with Apple's "don't cache"]
- NotchDrop delays reading `screen.frame` by 0.1 s after creating the window (`asyncAfter(.now() + 0.1)`), which suggests the values can lag right after a change. [OSS; the reason is inference]

## 2. A borderless black window above the menu bar and notch

### Apple API facts
- **Window levels.** These are the values from `CGWindowLevel.h` in the macOS SDK [Apple SDK header]:

  | Level | Value |
  |---|---|
  | `kCGNormalWindowLevel` | 0 |
  | `Floating` | 3 |
  | `Dock` | 20 |
  | `MainMenu` | 24 |
  | `Status` | 25 |
  | `PopUpMenu` | 101 |
  | `Overlay` | 102 |
  | `Help` | 200 |
  | `Dragging` | 500 |
  | `ScreenSaver` | 1000 |
  | `AssistiveTechHigh` | 1500 |

  "Even the bottom window in a level will obscure the top window of the next level down." [Apple: appkit/nswindow/level-swift.struct]
- **Collection behaviours** [Apple, each on its own doc page]:
  - `canJoinAllSpaces`: "The window can appear in all spaces. The menu bar behaves this way."
  - `stationary`: "Mission Control doesn't affect the window, so it stays visible and stationary."
  - `fullScreenAuxiliary`: "The window displays on the same space as the full screen window."
  - `ignoresCycle`: not part of the Cycle Through Windows cycle.
- `hidesOnDeactivate` defaults to `false` for `NSWindow` and **`true` for `NSPanel`**. [Apple: appkit/nswindow/hidesondeactivate]
- `isFloatingPanel`: "By default, panels do not float above other windows." [Apple: appkit/nspanel/isfloatingpanel]
- `orderFrontRegardless()` "moves the window to the front of its level, even if its application isn't active, without changing either the key window or the main window". [Apple]
- `.fullSizeContentView` "is respected only for windows with a title bar", so it does nothing on a borderless window. [Apple: …/stylemask-swift.struct/fullsizecontentview]

### How the OSS apps do it

| App | Class | Style mask | Level | Collection behavior | Other |
|---|---|---|---|---|---|
| NotchDrop ([NotchWindow.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/NotchWindow.swift), [NotchWindowController.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/NotchWindowController.swift)) | `NSWindow` | `[.borderless, .fullSizeContentView]` | `.statusBar + 8` ("kills ibar lol") | `[.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]` | clear bg, `isOpaque=false`, no shadow; window is full screen width × 200 pt at the top; `canBecomeKey/Main = true`; `makeKeyAndOrderFront` |
| boring.notch ([BoringNotchSkyLightWindow.swift](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/components/Notch/BoringNotchSkyLightWindow.swift), [boringNotchApp.swift L234-280](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/boringNotchApp.swift#L234-L280)) | `NSPanel` | `[.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow]` | `.mainMenu + 3` | same four | `isFloatingPanel = true`; fixed 640×210 window centred at the top; `canBecomeKey/Main = false`; `orderFrontRegardless()`; forced `.darkAqua`; optional `sharingType = .none`; adds the window to a private `CGSSpace` at level `Int32.max` ([NotchSpaceManager.swift](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/managers/NotchSpaceManager.swift), [private/CGSSpace.swift](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/private/CGSSpace.swift)); uses SkyLight `SLS*` calls to show on the lock screen |
| DynamicNotchKit ([DynamicNotchPanel.swift](https://github.com/MrKai77/DynamicNotchKit/blob/cd0b3e52d537db115ad3a9d89601f20e0bee8d27/Sources/DynamicNotchKit/Utility/DynamicNotchPanel.swift), [DynamicNotch.swift L350-390](https://github.com/MrKai77/DynamicNotchKit/blob/cd0b3e52d537db115ad3a9d89601f20e0bee8d27/Sources/DynamicNotchKit/DynamicNotch/DynamicNotch.swift#L350-L390)) | `NSPanel` | `[.borderless, .nonactivatingPanel]` | `.screenSaver` | `[.canJoinAllSpaces, .stationary]` | panel is half the screen width × half the screen height, anchored at the top; `canBecomeKey = true`; `orderFrontRegardless()`; content is an `NSHostingView` |

The pattern they share:
- The window is transparent and larger than the notch.
- The black notch shape is drawn by SwiftUI at the top edge (`NotchShape.swift` in boring.notch and DynamicNotchKit).
- The "reveal" is a SwiftUI animation of that shape's size. The window frame itself is not animated.

### Sketch
```swift
final class NotchPanel: NSPanel {
    init(screen: NSScreen, size: NSSize) {
        let f = screen.frame
        super.init(contentRect: NSRect(x: f.midX - size.width/2, y: f.maxY - size.height,
                                       width: size.width, height: size.height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .mainMenu + 3            // above menu bar (24) and status items (25)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear; isOpaque = false; hasShadow = false
        isMovable = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }
    override var canBecomeKey: Bool { true }   // needed for keyboard (section 3)
    override var canBecomeMain: Bool { false }
}
// panel.contentView = NSHostingView(rootView: NotchRevealView(anchor: screen.revealAnchorRect))
// panel.orderFrontRegardless()
```

### Gotchas
- **Level choice.**
  - Anything at or above `.mainMenu + 1` (25) is enough to cover the menu bar.
  - `.screenSaver` (1000), as in DynamicNotchKit, also covers pop-up menus (101) and dragging images (500). That is probably undesirable for a launcher. [Inference from the header values]
  - `.mainMenu + 3` (27) is the middle ground used by boring.notch.
- **Full-screen spaces.** `.fullScreenAuxiliary` together with `.canJoinAllSpaces` is the documented, public way to appear over full-screen apps. boring.notch additionally uses a private CGS space. That suggests the public flags alone may not always be enough, for example during space-switch animations, but I did not verify this. [Inference] Prototype this.
- **`hidesOnDeactivate`.** None of the three apps set it. With a non-activating agent app the app is rarely "active", so the panel rarely sees a deactivate event. But once the app activates (a Settings window, an alert), a panel with the default `true` would vanish when the user switches away. Set it to `false` explicitly. [Inference from the Apple default]
- **Window shape.** A full-width window, as in NotchDrop, depends on clicks passing through its transparent pixels (section 5). Sizing the window to its content or toggling `ignoresMouseEvents` is more predictable.

## 3. Keyboard input without activating the app

### Apple API facts
- `.nonactivatingPanel`: "The window is a panel or a subclass of `NSPanel` that does not activate the owning app." [Apple: …/stylemask-swift.struct/nonactivatingpanel]
- `canBecomeKey` is `true` only when the style mask includes `.titled`. "To make a window key without including the `titled` flag … override this property … to return `true`." [Apple: appkit/nswindow/canbecomekey] So a borderless panel *must* override it to accept typing.
- `becomesKeyOnlyIfNeeded` (default `false`): when it is `true`, the panel becomes key only when keyboard input is required. Apple advises it "only if most user interface elements in the panel aren't text fields". [Apple: appkit/nspanel/becomeskeyonlyifneeded] A launcher's main element is a text field, so leave it `false`.
- `.accessory` activation policy: "doesn't appear in the Dock and doesn't have a menu bar, but it may be activated programmatically or by clicking on one of its windows". It is equivalent to `LSUIElement = 1`. [Apple: …/activationpolicy-swift.enum/accessory, bundleresources/…/lsuielement]
- `NSApplication.activate()` (macOS 14+) is a *request*: "calling this method doesn't guarantee app activation" (cooperative activation). [Apple: appkit/nsapplication/activate()]
- `acceptsFirstMouse(for:)` enables click-through, so a click in an inactive window acts on the view immediately. [Apple]

### How the OSS apps do it
- **DynamicNotchKit**: `[.borderless, .nonactivatingPanel]` with `canBecomeKey { true }`. This is the closest to what a launcher needs.
- **boring.notch**:
  - `.nonactivatingPanel` with `canBecomeKey { false }`, so the panel never takes keyboard focus. Its UI is mouse-only.
  - The app is an agent via `INFOPLIST_KEY_LSUIElement = YES` in `project.pbxproj`.
  - When it does need focus, for alerts and onboarding, it switches temporarily with `NSApp.setActivationPolicy(.regular)` and `NSApp.activate(ignoringOtherApps: true)`, then goes back to `.accessory` and `NSApp.deactivate()` ([BoringViewModel.swift L145-165](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/models/BoringViewModel.swift#L145-L165)).
- **NotchDrop**:
  - A plain `NSWindow` (not non-activating) with `canBecomeKey = true`.
  - Calls `NSApp.setActivationPolicy(.accessory)` at launch.
  - Calls `window.makeKeyAndOrderFront(nil)` once a second while the notch is open, from a `Timer` ([AppDelegate.swift `makeKeyAndVisibleIfNeeded`](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/AppDelegate.swift)). This is a workaround, not a model to copy.

### Sketch
```swift
// Info.plist: LSUIElement = YES   (or NSApp.setActivationPolicy(.accessory) at launch)
func showLauncher() {
    panel.orderFrontRegardless()
    panel.makeKey()                        // NOT NSApp.activate(...)
    // SwiftUI: @FocusState var focused: Bool; .focused($focused) then focused = true onAppear
}
func hideLauncher() { panel.orderOut(nil) }  // previous app's window regains key [Inference]
// Close on focus loss:
NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                       object: panel, queue: .main) { _ in hideLauncher() }
// Give the agent app standard edit shortcuts (no menu bar is shown, but key equivalents work):
let main = NSMenu(); let editItem = NSMenuItem(); let edit = NSMenu(title: "Edit")
edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
editItem.submenu = edit; main.addItem(editItem); NSApp.mainMenu = main
```

### Gotchas (to prototype)
- **Edit shortcuts in an agent app.** An agent app has no menu bar. Without an Edit menu in `NSApp.mainMenu`, ⌘C/⌘V/⌘X/⌘A/⌘Z in an `NSTextField` / SwiftUI `TextField` probably do nothing. The alternative is to override `performKeyEquivalent`. [Inference]
- **What the other app sees.** While our non-activating panel is key, the frontmost app stays active and keeps the menu bar. The menu bar items shown are therefore *the other app's*, and its windows may draw as inactive. [Inference]
- **Escape and Return.** Handle Escape via `cancelOperation(_:)` or SwiftUI `.onKeyPress(.escape)` / `.onExitCommand`. Handle Return via `.onSubmit`.
- **Toggling the style mask.** Changing `.nonactivatingPanel` on an already-created panel is reported to be unreliable, so set it at init time. [Inference, not verified]
- **IME and Secure Input.** Behaviour of input methods (marked text) and Secure Input in a non-key-app panel is untested. Prototype it with a Japanese/Chinese IME if that matters.

## 4. Global hotkey

### Apple API facts
- **Carbon `RegisterEventHotKey`** (`CarbonEvents.h` in the SDK) [Apple SDK header]:
  - "Registers a global hot key based on the virtual key code and modifiers you pass in."
  - "The same hot key can, however, be registered by multiple applications." Since 10.5, `kEventHotKeyExclusive` can be passed; it returns `eventHotKeyExistsErr` if another process already registered that key exclusively.
  - Since 10.3, the modifiers argument may be zero.
  - The header marks it "Not thread safe", so call it on the main thread.
  - It needs no permission.
- **`NSEvent.addGlobalMonitorForEvents`** [Apple]:
  - It receives *copies* of events sent to other apps. "You can only observe the event; you cannot modify or otherwise prevent the event from being delivered."
  - "Key-related events may only be monitored if accessibility is enabled or if your application is trusted for accessibility access" (`AXIsProcessTrusted`).
  - "Your handler will not be called for events that are sent to your own application." Pair it with `addLocalMonitorForEvents`.
  - So for hotkeys it needs a permission prompt and leaks the keystroke to the frontmost app.
- `CGPreflightListenEventAccess()` / `CGRequestListenEventAccess()` (10.15+) cover Input Monitoring, which is what `CGEventTap` key listening needs. Apple's doc pages have empty abstracts. [Apple]
- Apple ships no non-Carbon public API for registering a global hotkey. KeyboardShortcuts' readme says the same: "there are some left that Apple never shipped modern replacements for. This includes registering global keyboard shortcuts." [OSS, readme]

### How the OSS apps do it
- **KeyboardShortcuts** ([HotKey.swift L269-287](https://github.com/sindresorhus/KeyboardShortcuts/blob/772133d9dbe800fdac0473226822994c5c162c58/Sources/KeyboardShortcuts/HotKey.swift#L269-L287)):
  - It calls `RegisterEventHotKey(keyCode, carbonModifiers, EventHotKeyID(...), GetEventDispatcherTarget(), 0, &ref)`, with `InstallEventHandler` on the dispatcher target for `kEventHotKeyPressed` / `kEventHotKeyReleased` (L109-110, L313).
  - Readme: "fully sandboxed and Mac App Store compatible"; macOS 10.15+; "Does this package cause any permission dialogs? No."
  - It provides a SwiftUI `Recorder` and `onKeyDown` / `onKeyUp` / `events(for:)`.
  - **Restriction:** `Shortcut.isDisallowed` ([Shortcut.swift L125-143](https://github.com/sindresorhus/KeyboardShortcuts/blob/772133d9dbe800fdac0473226822994c5c162c58/Sources/KeyboardShortcuts/Shortcut.swift#L125-L143)) blocks Option-only or Option+Shift shortcuts **only on macOS 15.0/15.1 and only for sandboxed apps**. It cites an Apple forum answer (thread 763878, which I could not fetch because of a bot check).
- **boring.notch** uses KeyboardShortcuts:
  - Declared as `static let toggleNotchOpen = Self("toggleNotchOpen", default: .init(.i, modifiers: [.command, .shift]))` ([Shortcuts/ShortcutConstants.swift](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/Shortcuts/ShortcutConstants.swift)).
  - Handled by `KeyboardShortcuts.onKeyDown(for: .toggleNotchOpen)`. The handler picks the screen containing `NSEvent.mouseLocation` ([boringNotchApp.swift L354-380](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/boringNotchApp.swift#L354-L380)).
  - The current KeyboardShortcuts readme uses `initial:` rather than `default:`, so the API was renamed at some point; check the version you pin.
- **NotchDrop and DynamicNotchKit** have no hotkey. NotchDrop's dependencies in `Package.resolved` do not include a hotkey library.

### Sketch
```swift
import KeyboardShortcuts
extension KeyboardShortcuts.Name {
    static let toggleLauncher = Self("toggleLauncher", initial: .init(.space, modifiers: [.option, .command]))
}
KeyboardShortcuts.onKeyDown(for: .toggleLauncher) { LauncherController.shared.toggle() }
// Settings UI: KeyboardShortcuts.Recorder("Toggle launcher:", name: .toggleLauncher)
```

### Gotchas
- ⌘Space / ⌥⌘Space belong to Spotlight / Finder search by default. Carbon registration will fail or conflict there; check `onRegistrationFailed`. Pick a default that does not clash.
- If we register with Carbon directly instead of using the package, note that the same combination can be registered by several apps unless `kEventHotKeyExclusive` is used. [Apple header]

## 5. Detecting a click or hover on the notch

### Apple API facts
- `NSTrackingArea` scopes [Apple: appkit/nstrackingarea]:
  - It can be active only when the view is first responder, when it is in the key window, when the app is active, or "always (even when the application is inactive)".
  - `.activeAlways` delivers events "regardless of first-responder status, window status, or application status".
  - Tracking areas are rectangles only.
- `ignoresMouseEvents`: "whether the window is transparent to mouse events". [Apple]
- Global monitors can observe `.leftMouseDown`, `.mouseMoved` and similar events from other apps. The Accessibility requirement is stated **only for key-related events**. They cannot consume the event, and they do not fire for events sent to your own app. [Apple: addGlobalMonitorForEvents]
- `acceptsFirstMouse(for:)` is needed so the first click in an inactive window acts rather than only activating the window. [Apple]

### How the OSS apps do it
- **NotchDrop** uses global monitors ([EventMonitor.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/EventMonitor.swift), [EventMonitors.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/EventMonitors.swift), [NotchViewModel+Events.swift](https://github.com/Lakr233/NotchDrop/blob/e70b3d715a99e47de6eb823540282eafc7401a3a/NotchDrop/NotchViewModel+Events.swift)):
  - Each `EventMonitor` installs **both** `addGlobalMonitorForEvents` and `addLocalMonitorForEvents` for `.mouseMoved`, `.leftMouseDown`, `.leftMouseDragged` and `.flagsChanged`.
  - The view model hit-tests `NSEvent.mouseLocation` against `deviceNotchRect`:
    ```swift
    case .closed, .popping:
        if deviceNotchRect.insetBy(dx: inset, dy: inset).contains(mouseLocation) { notchOpen(.click) }
    ```
    Hovering moves the state to `.popping`, with haptic feedback via `NSHapticFeedbackManager`. A click outside `notchOpenedRect` closes it.
- **boring.notch** uses in-window SwiftUI hit-testing:
  - `.contentShape(Rectangle()).onHover { handleHover($0) }.onTapGesture { doOpen() }` on the notch view, plus pan gestures ([ContentView.swift L130-136](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/ContentView.swift#L130-L136)).
  - Content is `.allowsHitTesting(vm.notchState == .open)` in places (L360).
  - It uses global mouse monitors only to detect file drags ([observers/DragDetector.swift L55-92](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/observers/DragDetector.swift#L55-L92)).
- **DynamicNotchKit** uses `.onHover(perform: dynamicNotch.updateHoverState)` in [Views/NotchView.swift L100](https://github.com/MrKai77/DynamicNotchKit/blob/cd0b3e52d537db115ad3a9d89601f20e0bee8d27/Sources/DynamicNotchKit/Views/NotchView.swift#L100).

None of these apps prompt for Accessibility or Input Monitoring to get notch clicks. [OSS: no AX calls in the files read]

### Sketch
```swift
// Collapsed state: panel sized exactly to screen.revealAnchorRect, always ordered front.
struct NotchHitView: View {
    @State var hovering = false
    var body: some View {
        NotchShape().fill(.black)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }           // works in non-key, inactive window [OSS-observed]
            .onTapGesture { LauncherController.shared.open() }
    }
}
// If AppKit instead: NSView subclass with
//   override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
//   addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
// For a larger transparent window, toggle panel.ignoresMouseEvents when collapsed vs expanded.
```

### Gotchas
- NotchDrop's window is full width and 200 pt tall with a clear background, yet it does not block the menu bar. That implies clicks on fully transparent regions pass through to the windows below. This is widely relied on but not something I found in Apple's docs. Size the window to its content, or toggle `ignoresMouseEvents`, rather than depending on it. [Inference]
- With the global-monitor approach, the click also goes to whatever is under it. Over the notch that is just the menu bar window, which is harmless. Over the expanded area it would leak clicks. [Inference]
- Hovering over the physical notch is awkward because the cursor is hidden behind the camera housing. Both NotchDrop and boring.notch use hover-to-"pop" anyway. [OSS]

---

## Open questions / risks worth prototyping
1. **Full-screen spaces:** do `.canJoinAllSpaces + .fullScreenAuxiliary` at `.mainMenu + 3` reliably keep the panel visible over full-screen apps and during space-swipe animations, or do we need boring.notch's private `CGSSpace` hack? A private API is a maintenance and update risk.
2. **Typing in a non-activating panel from an agent app:**
   - Text field focus, ⌘C/⌘V via a hidden Edit menu, IME, Escape.
   - Whether `orderOut` returns key focus cleanly to the previously focused window.
   - Behaviour when the frontmost app has Secure Input enabled (password fields).
3. **Click-through of transparent pixels** in a large clear `NSPanel` with an `NSHostingView`, compared with resizing the window or toggling `ignoresMouseEvents` per state.
4. **Multi-display policy:** show on the screen under the mouse (as boring.notch does for its hotkey) or always on the notched built-in screen (as NotchDrop does)? Decide the non-notch fallback size; the apps use 150, 185 and 300 pt wide.
5. **Hotkey default and macOS 15.0/15.1 Option-only restriction:** only relevant if the app is sandboxed; confirm whether we sandbox.
6. **Reveal animation:** animate the SwiftUI shape inside a fixed-size window (all three OSS apps do this) rather than animating `NSWindow.setFrame`.
7. **Screen recording:** decide whether to set `sharingType = .none`, as boring.notch does optionally.

## Sources
Apple docs (via `https://developer.apple.com/tutorials/data/documentation/<path>.json`; the human-readable page is `https://developer.apple.com/documentation/<path>`):
- `appkit/nsscreen/safeareainsets`, `appkit/nsscreen/auxiliarytopleftarea-uglc`, `appkit/nsscreen/auxiliarytoprightarea-gr2n`, `appkit/nsscreen/visibleframe`, `appkit/nsscreen/screens`
- `appkit/nsapplication/didchangescreenparametersnotification`, `appkit/nsworkspace/activespacedidchangenotification`
- `appkit/nswindow/level-swift.struct` (+ `/statusbar`, `/mainmenu`, `/screensaver`, `/popupmenu`)
- `appkit/nswindow/collectionbehavior-swift.struct/{canjoinallspaces,stationary,fullscreenauxiliary,ignorescycle,auxiliary}`
- `appkit/nswindow/stylemask-swift.struct/{nonactivatingpanel,fullsizecontentview}`, `appkit/nswindow/canbecomekey`, `appkit/nswindow/hidesondeactivate`, `appkit/nswindow/ignoresmouseevents`, `appkit/nswindow/orderfrontregardless()`, `appkit/nswindow/makekey()`
- `appkit/nspanel`, `appkit/nspanel/becomeskeyonlyifneeded`, `appkit/nspanel/isfloatingpanel`
- `appkit/nsapplication/activationpolicy-swift.enum/accessory`, `appkit/nsapplication/activate()`, `bundleresources/information-property-list/lsuielement`
- `appkit/nsevent/addglobalmonitorforevents(matching:handler:)`, `appkit/nsevent/addlocalmonitorforevents(matching:handler:)`, `appkit/nsevent/mouselocation`
- `appkit/nstrackingarea`, `appkit/nstrackingarea/options-swift.struct/activealways`, `appkit/nsview/acceptsfirstmouse(for:)`
- `applicationservices/1460720-axisprocesstrusted`, `coregraphics/cgpreflightlisteneventaccess()`, `coregraphics/cgrequestlisteneventaccess()`

macOS SDK headers (Xcode): `CoreGraphics.framework/Headers/CGWindowLevel.h` (level values); `Carbon.framework/.../HIToolbox.framework/Headers/CarbonEvents.h` (`RegisterEventHotKey` docs).

Source code (pinned commits above):
- NotchDrop: `NotchDrop/NotchWindow.swift`, `NotchWindowController.swift`, `Ext+NSScreen.swift`, `AppDelegate.swift`, `EventMonitor.swift`, `EventMonitors.swift`, `NotchViewModel+Events.swift`, `NotchDrop.xcodeproj/.../Package.resolved`
- boring.notch: `boringNotch/components/Notch/BoringNotchWindow.swift`, `BoringNotchSkyLightWindow.swift`, `boringNotchApp.swift`, `sizing/matters.swift`, `ContentView.swift`, `managers/NotchSpaceManager.swift`, `private/CGSSpace.swift`, `Shortcuts/ShortcutConstants.swift`, `observers/DragDetector.swift`, `models/BoringViewModel.swift`, `boringNotch.xcodeproj/project.pbxproj` (`INFOPLIST_KEY_LSUIElement = YES`)
- DynamicNotchKit: `Sources/DynamicNotchKit/Utility/DynamicNotchPanel.swift`, `Utility/NSScreen+Extensions.swift`, `DynamicNotch/DynamicNotch.swift`, `Views/NotchView.swift`
- KeyboardShortcuts: `readme.md`, `Sources/KeyboardShortcuts/HotKey.swift`, `Sources/KeyboardShortcuts/Shortcut.swift`

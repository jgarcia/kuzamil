import CoreGraphics
import KuzamilCore
import Testing

/// A 14" MacBook Pro screen at its default scaled resolution: 1512 × 982 pt, a 32 pt Notch
/// 185 pt wide between two auxiliary top areas.
private let notchedMacBookPro = ScreenGeometry(
    frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
    safeAreaTopInset: 32,
    auxiliaryTopLeftArea: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRightArea: CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
)

/// An external display to the right of the main one, with a 25 pt menu bar.
private let externalDisplay = ScreenGeometry(
    frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
    visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415),
    safeAreaTopInset: 0,
    auxiliaryTopLeftArea: nil,
    auxiliaryTopRightArea: nil
)

struct OriginTests {
    @Test func aNotchedScreenGrowsFromTheNotch() {
        let origin = Origin(for: notchedMacBookPro)

        #expect(origin.hasNotch)
        #expect(origin.rect == CGRect(x: 663.5, y: 950, width: 185, height: 32))
    }

    @Test func aScreenWithoutANotchGrowsFromA200By0RectAtTheTopCenter() {
        let origin = Origin(for: externalDisplay)

        #expect(!origin.hasNotch)
        #expect(origin.rect == CGRect(x: 2692, y: 1440, width: 200, height: 0))
    }

    @Test func aScreenWithAnInsetButOnlyOneAuxiliaryAreaHasNoNotch() {
        var screen = notchedMacBookPro
        screen.auxiliaryTopRightArea = nil

        #expect(!Origin(for: screen).hasNotch)
    }

    @Test func theBandAboveTheFieldIsAsTallAsTheNotch() {
        #expect(Origin(for: notchedMacBookPro).bandHeight == 32)
    }

    @Test func withoutANotchTheBandIsAsTallAsTheMenuBar() {
        #expect(Origin(for: externalDisplay).bandHeight == 25)
    }

    @Test func anAutoHidingMenuBarShrinksTheBandToNothing() {
        var screen = externalDisplay
        screen.visibleFrame = screen.frame

        #expect(Origin(for: screen).bandHeight == 0)
    }

    @Test func theOpenLauncherHangsFromTheTopEdgeCentredOnTheNotchWithRoomForItsFlares() {
        // 560 pt bar plus a 10 pt outward curve on each side; 32 pt band plus 52 pt of content.
        let frame = Origin(for: notchedMacBookPro).openFrame(contentHeight: 52)

        #expect(frame == CGRect(x: 466, y: 898, width: 580, height: 84))
    }

    @Test func withAnAutoHidingMenuBarTheOpenLauncherIsJustItsContent() {
        var screen = externalDisplay
        screen.visibleFrame = screen.frame

        let frame = Origin(for: screen).openFrame(contentHeight: 52)

        #expect(frame == CGRect(x: 2502, y: 1388, width: 580, height: 52))
    }

    @Test func theLauncherWindowKeepsItsLeftAndRightEdgesWhileTheLauncherIsShown() {
        // 580 pt open frame plus 16 pt of overshoot room on each side, whatever the height and
        // whether or not the spring has settled.
        let origin = Origin(for: notchedMacBookPro)
        let frames = [
            origin.windowFrame(contentHeight: 52, settled: false),
            origin.windowFrame(contentHeight: 52, settled: true),
            origin.windowFrame(contentHeight: 400, settled: false),
            origin.windowFrame(contentHeight: 400, settled: true),
        ]

        for frame in frames {
            #expect(frame.minX == 450)
            #expect(frame.width == 612)
        }
    }

    @Test func whileTheRevealSpringsTheLauncherWindowLeavesRoomBelowForTheOvershoot() {
        // 32 pt band plus 52 pt of content is 84 pt hung from the top edge, plus 16 pt below.
        let frame = Origin(for: notchedMacBookPro).windowFrame(contentHeight: 52, settled: false)

        #expect(frame == CGRect(x: 450, y: 882, width: 612, height: 100))
    }

    @Test func onceTheRevealSettlesTheLauncherWindowIsExactlyAsTallAsTheLauncher() {
        let frame = Origin(for: notchedMacBookPro).windowFrame(contentHeight: 52, settled: true)

        #expect(frame == CGRect(x: 450, y: 898, width: 612, height: 84))
    }
}

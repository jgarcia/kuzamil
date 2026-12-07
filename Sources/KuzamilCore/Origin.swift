import CoreGraphics

/// What the Origin needs to know about a screen, copied out of `NSScreen` so the geometry can be
/// tested without AppKit. Rects are in global screen coordinates with the y axis pointing up.
public struct ScreenGeometry: Sendable, Equatable {
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var safeAreaTopInset: CGFloat
    public var auxiliaryTopLeftArea: CGRect?
    public var auxiliaryTopRightArea: CGRect?

    public init(
        frame: CGRect,
        visibleFrame: CGRect,
        safeAreaTopInset: CGFloat,
        auxiliaryTopLeftArea: CGRect?,
        auxiliaryTopRightArea: CGRect?
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTopInset = safeAreaTopInset
        self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = auxiliaryTopRightArea
    }
}

/// The rect on a screen the Reveal grows from and collapses back into.
public struct Origin: Sendable, Equatable {
    /// Width of the open bar, not counting the outward curves at the top edge.
    public static let openWidth: CGFloat = 560
    /// Radius of the bottom corners and of the outward curves where the shape meets the top edge.
    public static let cornerRadius: CGFloat = 10

    /// The shape at rest, in global screen coordinates (y up).
    public let rect: CGRect
    public let hasNotch: Bool
    /// How tall the black band above the field is once open: the Notch's height, or the menu
    /// bar's on a screen without one (0 when the menu bar auto-hides).
    public let bandHeight: CGFloat

    public init(for screen: ScreenGeometry) {
        let frame = screen.frame
        if screen.safeAreaTopInset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            // The Notch is the gap between the two auxiliary areas. Measured from their widths so it
            // holds whether AppKit reports them in global or screen-local coordinates.
            let height = screen.safeAreaTopInset
            rect = CGRect(
                x: frame.minX + left.width,
                y: frame.maxY - height,
                width: frame.width - left.width - right.width,
                height: height
            )
            hasNotch = true
            bandHeight = height
        } else {
            let width: CGFloat = 200
            rect = CGRect(x: frame.midX - width / 2, y: frame.maxY, width: width, height: 0)
            hasNotch = false
            bandHeight = max(0, frame.maxY - screen.visibleFrame.maxY)
        }
    }

    /// The window frame that exactly encloses the open shape: the bar plus its outward curves,
    /// hung from the top of the screen and centred on the Origin. `contentHeight` is everything
    /// below the band (the field and the Results).
    public func openFrame(contentHeight: CGFloat) -> CGRect {
        let width = Self.openWidth + 2 * Self.cornerRadius
        let height = bandHeight + contentHeight
        return CGRect(x: rect.midX - width / 2, y: rect.maxY - height, width: width, height: height)
    }
}

import AppKit
import KuzamilCore
import SwiftUI

extension ScreenGeometry {
    @MainActor
    init(_ screen: NSScreen) {
        self.init(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaTopInset: screen.safeAreaInsets.top,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea
        )
    }
}

/// The animatable size of the Reveal's black shape. The window controller sets it; `RevealView`
/// draws it.
@MainActor
@Observable
final class RevealState {
    /// Width of the bar, not counting the outward curves.
    var width: CGFloat = 0
    var height: CGFloat = 0
    /// Radius of the outward curves at the top edge: 0 at rest, 10 pt once open.
    var flare: CGFloat = 0
    var contentVisible = false
    /// Not animated: the content is laid out at its final size and the shape uncovers it.
    var bandHeight: CGFloat = 0
    var contentHeight: CGFloat = 0

    /// The shape at rest: exactly the Origin's rect, nothing visible above it.
    func collapse(to origin: Origin) {
        width = origin.rect.width
        height = origin.rect.height
        flare = 0
    }

    func open(on origin: Origin, contentHeight: CGFloat) {
        width = Origin.openWidth
        height = origin.bandHeight + contentHeight
        flare = Origin.cornerRadius
    }

    var shape: RevealShape { RevealShape(flare: flare, bottomRadius: Origin.cornerRadius) }

    /// The shape's bounding box: the bar plus its outward curves.
    var shapeSize: CGSize { CGSize(width: width + 2 * flare, height: height) }
}

/// The black shape growing out of the Origin, with the Launcher's content pinned to its top.
struct RevealView<Content: View>: View {
    let reveal: RevealState
    @ViewBuilder let content: Content

    var body: some View {
        let shape = reveal.shape
        ZStack(alignment: .top) {
            shape.fill(Color.black)
            content
                .frame(width: Origin.openWidth, height: reveal.contentHeight, alignment: .top)
                .padding(.top, reveal.bandHeight)
                .opacity(reveal.contentVisible ? 1 : 0)
        }
        .frame(width: reveal.shapeSize.width, height: reveal.shapeSize.height, alignment: .top)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }
}

/// Outward curves where the shape meets the top edge, rounded corners at the bottom.
struct RevealShape: Shape {
    var flare: CGFloat
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { flare }
        set { flare = newValue }
    }

    func path(in r: CGRect) -> Path {
        let f = max(0, min(flare, r.width / 2, r.height))
        let br = max(0, min(bottomRadius, r.height / 2, (r.width - 2 * f) / 2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + f, y: r.minY + f), control: CGPoint(x: r.minX + f, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + f, y: r.maxY - br))
        p.addQuadCurve(to: CGPoint(x: r.minX + f + br, y: r.maxY), control: CGPoint(x: r.minX + f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f - br, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - f, y: r.maxY - br), control: CGPoint(x: r.maxX - f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - f, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Hosts the Reveal and takes only the clicks that land on its black shape. Elsewhere in the
/// window (the overshoot room at the sides and below) clicks reach whatever is behind it.
final class RevealHostingView<Content: View>: NSHostingView<Content> {
    private let reveal: RevealState

    init(reveal: RevealState, rootView: Content) {
        self.reveal = reveal
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init(rootView: Content) { fatalError("use init(reveal:rootView:)") }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview's coordinates; RevealView centres the shape at the top.
        // Uses the shape's target size, not the in-flight one, so mid-spring the hit area runs ahead.
        let local = convert(point, from: superview)
        let top = isFlipped ? local.y : bounds.height - local.y
        let size = reveal.shapeSize
        let rect = CGRect(origin: CGPoint(x: (bounds.width - size.width) / 2, y: 0), size: size)
        guard reveal.shape.path(in: rect).contains(CGPoint(x: local.x, y: top)) else { return nil }
        return super.hitTest(point)
    }
}

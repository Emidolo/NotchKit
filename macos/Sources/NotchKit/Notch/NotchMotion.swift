import SwiftUI

/// How the notch moves. It swells as soon as the cursor touches it, stretches along the edge, then drops; black turns
/// to glass on the way, and the content comes into focus piece by piece.
enum NotchMotion {
    case swell, open, close, page, notice

    /// How far the closed notch swells: at each end along its edge, and into the screen.
    static let swelling = CGSize(width: 10, height: 6)
    /// The same curves, while the notch only says something.
    static let noticeShoulder: CGFloat = 8
    /// How long a notice stays.
    static let noticed = Duration.seconds(3)
    /// Radius of the curves where the open notch meets the screen's edge.
    static let shoulder: CGFloat = 20
    /// Transparent room in the window for the spring to go past its target.
    static let overshoot: CGFloat = 10
    /// By then the closing notch is still, and the window can shrink.
    static let closed = Duration.seconds(0.6)
    /// By then all the content is in.
    static let entered = Duration.seconds(1.6)

    /// Along the screen's edge.
    var along: Animation {
        switch self {
        case .swell: .spring(response: 0.22, dampingFraction: 0.7)
        case .open: .spring(response: 0.55, dampingFraction: 0.8)
        case .close: .spring(response: 0.36, dampingFraction: 1).delay(0.05)
        case .page: .smooth(duration: 0.25)
        case .notice: .spring(response: 0.45, dampingFraction: 0.8)
        }
    }

    /// Into the screen: opening, it follows a moment later.
    var depth: Animation {
        switch self {
        case .open: .spring(response: 0.6, dampingFraction: 0.8).delay(0.08)
        case .close: .spring(response: 0.36, dampingFraction: 1).delay(0.03)
        default: along
        }
    }

    /// From black to glass and back.
    var glass: Animation {
        self == .open ? .spring(response: 0.45, dampingFraction: 1).delay(0.14) : .spring(response: 0.22, dampingFraction: 1)
    }
}

/// The notch: round on the side facing into the screen, and curving out into the edge it hangs from.
/// The rect it is drawn in includes `NotchMotion.shoulder` of room at each end.
struct NotchShape: Shape {
    let edge: NotchGeometry.Edge
    var radius: CGFloat
    var shoulder: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, shoulder) }
        set { (radius, shoulder) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        // Drawn hanging from the top, then turned to its edge.
        let length = edge.isHorizontal ? rect.width : rect.height, depth = edge.isHorizontal ? rect.height : rect.width
        let left = NotchMotion.shoulder, right = max(length - NotchMotion.shoulder, left)
        let s = max(0, min(shoulder, depth / 2)), r = max(0, min(radius, depth / 2, (right - left) / 2))
        // Control points nearer the corner than a circle's, for the softer curve Apple's corners have.
        let k = 0.4
        var path = Path()
        path.move(to: CGPoint(x: left - s, y: 0))
        path.addCurve(to: CGPoint(x: left, y: s), control1: CGPoint(x: left - s * k, y: 0), control2: CGPoint(x: left, y: s * k))
        path.addLine(to: CGPoint(x: left, y: depth - r))
        path.addCurve(to: CGPoint(x: left + r, y: depth), control1: CGPoint(x: left, y: depth - r * k), control2: CGPoint(x: left + r * k, y: depth))
        path.addLine(to: CGPoint(x: right - r, y: depth))
        path.addCurve(to: CGPoint(x: right, y: depth - r), control1: CGPoint(x: right - r * k, y: depth), control2: CGPoint(x: right, y: depth - r * k))
        path.addLine(to: CGPoint(x: right, y: s))
        path.addCurve(to: CGPoint(x: right + s, y: 0), control1: CGPoint(x: right, y: s * k), control2: CGPoint(x: right + s * k, y: 0))
        path.closeSubpath()
        let turn = switch edge {
        case .top: CGAffineTransform.identity
        case .bottom: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: depth)
        case .left: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .right: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: depth, ty: 0)
        }
        return path.applying(turn.concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

/// One side of a frame, with a spring of its own. A plain `frame` jumps to its new size and leaves it to each view inside
/// to animate there, all with one animation.
struct Side: ViewModifier, Animatable {
    let axis: Axis
    var length: CGFloat
    var animatableData: CGFloat {
        get { length }
        set { length = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(width: axis == .horizontal ? max(length, 0) : nil, height: axis == .vertical ? max(length, 0) : nil)
    }
}

extension View {
    /// Comes into focus as the notch opens, `order` steps after the first piece. Going from page to page it is just there.
    func focuses(_ order: Int, in notch: NotchController, blurred: Bool = true) -> some View {
        modifier(Focus(order: order, notch: notch, blurred: blurred))
    }
}

private struct Focus: ViewModifier {
    let order: Int
    let notch: NotchController
    let blurred: Bool
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = appeared || !notch.entering
        // The very first time, slower, so there is time to read each thing you can do.
        let step = UserDefaults.standard.bool(forKey: "seenHome") ? 0.08 : 0.16
        content
            // As one picture: faded and blurred piece by piece, some symbols turn black until they are in.
            .compositingGroup()
            .opacity(shown ? 1 : 0)
            .blur(radius: shown || !blurred || reduceMotion ? 0 : 8)
            .scaleEffect(shown || reduceMotion ? 1 : 0.95, anchor: .top)
            .offset(y: shown || reduceMotion ? 0 : -7)
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 1).delay(0.11 + step * Double(order)), value: shown)
            .onAppear { appeared = true }
    }
}

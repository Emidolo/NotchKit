import AppKit
import SwiftUI

/// What the open notch is made of: smoked glass over whatever is behind it, tinted by the song's cover.
/// Black at the top, where it meets the camera notch, and clearer toward the bottom.
struct GlassBackground: View {
    /// Behind the strip the glass is solid, so the camera notch doesn't show as a hole in it.
    let strip: CGFloat
    private let look = MusicLook.shared
    private let music = MusicModel.shared
    let tinted: Bool

    var body: some View {
        ZStack {
            BehindWindowBlur()
            if tinted, look.glow != .off {
                let color = look.glow == .color ? look.glowColor : music.coverColors[0].color
                // A cover without color leaves the glass clear instead of turning it milky.
                let colorless = look.glow == .cover && music.coverColors[0] == CoverColors.grey
                color.opacity(colorless ? 0 : 0.6 * look.glowStrength).animation(.easeInOut(duration: 0.8), value: music.coverColors)
                GlowView().opacity(colorless ? 0.35 : 1)
            }
            // The smoke goes over the color, which keeps it deep, and white text readable on a white wallpaper.
            Color.black.opacity(0.46)
            GeometryReader { space in
                // Eased by hand: a plain two-stop fade shows a band where it ends.
                let start = min(strip * 0.6 / space.size.height, 1), length = 1 - start
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: start),
                                       .init(color: .black.opacity(0.62), location: start + length * 0.18),
                                       .init(color: .black.opacity(0.3), location: start + length * 0.4),
                                       .init(color: .black.opacity(0.08), location: start + length * 0.7),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    .opacity(strip > 0 ? 1 : 0)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Blurs the desktop and windows behind the notch. Turns solid by itself when Reduce Transparency is on.
private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        // The notch never becomes the active window, which would otherwise dull the glass.
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

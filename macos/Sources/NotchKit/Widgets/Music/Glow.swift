import AppKit
import SwiftUI

struct RGB: Equatable, Sendable {
    let r: Double, g: Double, b: Double

    var color: Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255) }
}

/// The two main colors of an album cover, for the glow behind the Music tab.
enum CoverColors {
    static let grey = RGB(r: 150, g: 150, b: 150)

    /// `rgba`: four bytes a pixel. A cover without color (or no cover) gives grey.
    static func pick(_ rgba: [UInt8]) -> [RGB] {
        // Colorful pixels vote for one of 12 hues; the winner and the best one that isn't its neighbour are used.
        var votes = [(weight: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        for i in stride(from: 0, to: rgba.count - 3, by: 4) {
            let r = Double(rgba[i]), g = Double(rgba[i + 1]), b = Double(rgba[i + 2])
            let top = max(r, g, b), range = top - min(r, g, b)
            guard top >= 30, range / top >= 0.2 else { continue }
            let hue = top == r ? (g - b) / range + 6 : top == g ? (b - r) / range + 2 : (r - g) / range + 4
            let weight = range / 255, bucket = Int(hue * 2) % 12
            votes[bucket].weight += weight
            votes[bucket].r += r * weight
            votes[bucket].g += g * weight
            votes[bucket].b += b * weight
        }
        let ranked = votes.indices.sorted { votes[$0].weight > votes[$1].weight }
        let first = ranked[0]
        guard votes[first].weight > 0, votes[first].weight >= Double(rgba.count / 4) * 0.01 else { return [grey, grey] }
        let apart = ranked.first { min(abs($0 - first), 12 - abs($0 - first)) >= 2 } ?? first
        let second = votes[apart].weight < votes[first].weight * 0.08 ? first : apart
        // Every cover glows equally bright, and never so bright that white text is hard to read on it.
        return [first, second].map { index in
            let vote = votes[index], scale = 170 / max(vote.r, vote.g, vote.b)
            return RGB(r: vote.r * scale, g: vote.g * scale, b: vote.b * scale)
        }
    }

    /// A thumbnail is plenty to find the main colors.
    static func pick(from image: NSImage?) -> [RGB] {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [grey, grey] }
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pick(pixels)
    }
}

/// How the glass takes the song's colors, from Settings → Glow.
@MainActor @Observable
final class MusicLook {
    static let shared = MusicLook()
    private static let defaults = UserDefaults.standard

    enum Glow: String { case cover, color, off }

    var glow = Glow(rawValue: defaults.string(forKey: "glow") ?? "") ?? .cover {
        didSet { MusicLook.defaults.set(glow.rawValue, forKey: "glow") }
    }
    /// Used when `glow` is `.color`.
    var glowColor: Color {
        didSet {
            guard let c = NSColor(glowColor).usingColorSpace(.sRGB) else { return }
            MusicLook.defaults.set([c.redComponent, c.greenComponent, c.blueComponent].map { Double($0) }, forKey: "glowColor")
        }
    }
    var glowStrength = defaults.object(forKey: "glowStrength") as? Double ?? 0.75 {
        didSet { MusicLook.defaults.set(glowStrength, forKey: "glowStrength") }
    }
    var glowMoves = defaults.object(forKey: "glowMoves") as? Bool ?? true {
        didSet { MusicLook.defaults.set(glowMoves, forKey: "glowMoves") }
    }
    var blurLyrics = defaults.object(forKey: "blurLyrics") as? Bool ?? true {
        didSet { MusicLook.defaults.set(blurLyrics, forKey: "blurLyrics") }
    }
    var lyricsSize = defaults.object(forKey: "lyricsSize") as? Double ?? 17 {
        didSet { MusicLook.defaults.set(lyricsSize, forKey: "lyricsSize") }
    }

    private init() {
        let saved = MusicLook.defaults.array(forKey: "glowColor") as? [Double] ?? []
        glowColor = saved.count == 3 ? Color(.sRGB, red: saved[0], green: saved[1], blue: saved[2]) : Color(.sRGB, red: 0.49, green: 0.36, blue: 1)
    }
}

/// Two soft lights drifting behind the Music tab.
struct GlowView: View {
    private let look = MusicLook.shared
    private let music = MusicModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifted = false

    var body: some View {
        if look.glow != .off, music.player != nil {
            let colors = look.glow == .color ? [look.glowColor, look.glowColor] : music.coverColors.map(\.color)
            GeometryReader { space in
                let w = space.size.width, h = space.size.height
                light(colors[0], size: w).position(x: w * (drifted ? 0.42 : 0.22), y: h * (drifted ? 0.65 : 0.85))
                    .animation(drift(6), value: drifted)
                light(colors[1], size: w).position(x: w * (drifted ? 0.58 : 0.8), y: h * (drifted ? 1.05 : 0.95))
                    .animation(drift(7), value: drifted)
            }
            .animation(.easeInOut(duration: 0.8), value: music.coverColors)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { drifted = moves }
            .onChange(of: moves) { _, moves in drifted = moves }
        }
    }

    private var moves: Bool { look.glowMoves && !reduceMotion }

    private func drift(_ seconds: Double) -> Animation {
        moves ? .easeInOut(duration: seconds).repeatForever(autoreverses: true) : .easeInOut(duration: 0.5)
    }

    private func light(_ color: Color, size: CGFloat) -> some View {
        let strength = look.glowStrength
        return Ellipse()
            .fill(EllipticalGradient(stops: [.init(color: color.opacity(0.75 * strength), location: 0),
                                             .init(color: color.opacity(0.3 * strength), location: 0.5),
                                             .init(color: color.opacity(0), location: 1)]))
            .frame(width: size * 1.1, height: size * 0.77)
    }
}

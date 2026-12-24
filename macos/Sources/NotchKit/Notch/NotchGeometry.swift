import CoreGraphics

/// Pure layout maths, kept free of AppKit so it can be tested.
enum NotchGeometry {
    /// How large Home is drawn: 1 on a 1920-point-wide screen, smaller on small ones and a little larger on big displays,
    /// but never so small that its text drops under the system's 13 points.
    static func homeScale(screen: CGSize) -> CGFloat {
        min(max(min(screen.width / 1920, screen.height / 1200), 0.88), 1.15)
    }

    /// Home is long and low: the strip beside the notch, 24 points of padding, then four rows. Narrow screens cap its width.
    static func homeSize(screen: CGSize, strip: CGFloat) -> CGSize {
        let scale = homeScale(screen: screen)
        return CGSize(width: min(620 * scale, screen.width * 0.45).rounded(.down), height: (strip + 24 + 144 * scale).rounded(.up))
    }

    /// The tools use standard controls, which don't scale, so they have a width they need.
    static let toolWidth: CGFloat = 540
    static func toolSize(screen: CGSize, strip: CGFloat, chosenHeight: CGFloat) -> CGSize {
        let home = homeSize(screen: screen, strip: strip)
        return CGSize(width: max(home.width, toolWidth), height: min(max(chosenHeight, home.height), screen.height * 0.6))
    }

    /// The line a notice adds under the camera notch.
    static let noticeHeight: CGFloat = 40
    /// The closed notch while it says something: it drops one line below the camera, or is a pill where there is none.
    static func noticeSize(closed: CGSize, underCamera: Bool) -> CGSize {
        CGSize(width: max(320, underCamera ? closed.width : 0), height: noticeHeight + (underCamera ? closed.height : 0))
    }

    /// Room for the sentence above the drop tiles.
    static let dropTitleHeight: CGFloat = 36
    /// Equal tiles filling the open panel under its strip and title, in the panel's coordinates (origin top-left).
    static func dropTiles(_ count: Int, in panel: CGSize, strip: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let margin: CGFloat = 16, gap: CGFloat = 10, top = strip + dropTitleHeight
        let width = (panel.width - 2 * margin - gap * CGFloat(count - 1)) / CGFloat(count)
        return (0..<count).map {
            CGRect(x: margin + CGFloat($0) * (width + gap), y: top, width: width, height: panel.height - top - margin)
        }
    }

    /// Width of the strip added on each side of the collapsed notch while a widget shows an indicator.
    static let earWidth: CGFloat = 64

    /// Screen edge the notch sits on. Only `top` uses the camera notch; the others get a drawn tab.
    enum Edge: String, CaseIterable {
        case top, bottom, left, right
        var isHorizontal: Bool { self == .top || self == .bottom }
    }

    /// The drawn tab, idle or widened for indicators, as width × height on that edge.
    static func tabSize(edge: Edge, ears: Bool) -> CGSize {
        switch (edge.isHorizontal, ears) {
        case (true, false): CGSize(width: 180, height: 7)
        case (true, true): CGSize(width: 240, height: 26)
        case (false, false): CGSize(width: 7, height: 180)
        case (false, true): CGSize(width: 34, height: 120)
        }
    }

    /// A rect of `size` flush against `edge` of `screen`, centred along it.
    static func rect(on edge: Edge, of screen: CGRect, size: CGSize) -> CGRect {
        let x = switch edge {
        case .left: screen.minX
        case .right: screen.maxX - size.width
        default: screen.midX - size.width / 2
        }
        let y = switch edge {
        case .top: screen.maxY - size.height
        case .bottom: screen.minY
        default: screen.midY - size.height / 2
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// `rect` grown at both ends along `edge` and into the screen, never past the edge itself.
    static func outset(_ rect: CGRect, on edge: Edge, along: CGFloat, depth: CGFloat) -> CGRect {
        switch edge {
        case .top: CGRect(x: rect.minX - along, y: rect.minY - depth, width: rect.width + 2 * along, height: rect.height + depth)
        case .bottom: CGRect(x: rect.minX - along, y: rect.minY, width: rect.width + 2 * along, height: rect.height + depth)
        case .left: CGRect(x: rect.minX, y: rect.minY - along, width: rect.width + depth, height: rect.height + 2 * along)
        case .right: CGRect(x: rect.minX - depth, y: rect.minY - along, width: rect.width + depth, height: rect.height + 2 * along)
        }
    }

    /// The notch in global screen coordinates (origin bottom-left), or nil when the screen has none.
    /// `leftAux` / `rightAux` are the widths of NSScreen.auxiliaryTopLeftArea / auxiliaryTopRightArea.
    static func notchRect(screen: CGRect, safeTop: CGFloat, leftAux: CGFloat?, rightAux: CGFloat?) -> CGRect? {
        guard safeTop > 0, let leftAux, let rightAux else { return nil }
        let width = screen.width - leftAux - rightAux
        guard width > 0 else { return nil }
        return CGRect(x: screen.minX + leftAux, y: screen.maxY - safeTop, width: width, height: safeTop)
    }

    /// The expanded panel hangs from the top edge of the notch, centred on it.
    static func expandedRect(around notch: CGRect, size: CGSize) -> CGRect {
        CGRect(x: notch.midX - size.width / 2, y: notch.maxY - size.height, width: size.width, height: size.height)
    }

    /// Both rects in CoreGraphics display coordinates (origin top-left).
    /// A fullscreen window spans the display and starts at or above the bottom of the notch;
    /// a zoomed window starts below the menu bar, which is taller than the notch.
    // ponytail: bounds heuristic, relies on menu bar height > safeTop (38 vs 37 here). If it
    // misfires on another Mac, switch to checking for the Window Server's layer-24 menu bar window.
    static func isFullscreen(window: CGRect, display: CGRect, safeTop: CGFloat) -> Bool {
        window.intersection(display).width >= display.width
            && window.minY - display.minY <= safeTop
            && window.maxY >= display.maxY
    }
}

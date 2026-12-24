import CoreGraphics

/// Pure layout maths, kept free of AppKit so it can be tested.
enum NotchGeometry {
    static let expandedWidth: CGFloat = 600
    /// The least the open panel needs: the tab strip and four rows of Home.
    static let homeHeight: CGFloat = 240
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

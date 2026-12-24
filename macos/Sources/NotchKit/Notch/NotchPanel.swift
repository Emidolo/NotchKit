import AppKit
import SwiftUI

/// Borderless overlay that sits above the menu bar and never activates the app.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        // Key only when a text field asks for it, so the frontmost app keeps focus.
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { true }
    // AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor @Observable
final class NotchController {
    static let shared = NotchController()

    private(set) var expanded = false
    /// Id of the widget on show; empty for Home.
    var selected = "" { didSet { if expanded, selected != oldValue { place(expanded: true) } } }
    /// The widget on show; nil on Home, which is also where a switched-off widget leads.
    var current: Widget? { WidgetStore.shared.visible.first { $0.id == selected } }
    /// Height of the expanded panel, from Settings.
    var panelHeight = UserDefaults.standard.object(forKey: "panelHeight") as? Double ?? 160 {
        didSet {
            UserDefaults.standard.set(panelHeight, forKey: "panelHeight")
            place(expanded: expanded)
        }
    }
    var expandedSize: CGSize { size(of: current) }
    private func size(of widget: Widget?) -> CGSize {
        widget == nil ? NotchGeometry.homeSize(screen: screenFrame.size, strip: stripHeight)
            : NotchGeometry.toolSize(screen: screenFrame.size, strip: stripHeight, chosenHeight: panelHeight)
    }
    var homeScale: CGFloat { NotchGeometry.homeScale(screen: screenFrame.size) }
    /// Screen edge the notch sits on, from Settings.
    var edge = NotchGeometry.Edge(rawValue: UserDefaults.standard.string(forKey: "notchEdge") ?? "") ?? .top {
        didSet {
            UserDefaults.standard.set(edge.rawValue, forKey: "notchEdge")
            refresh()
        }
    }
    /// Off the top edge there is no camera notch to wrap, so a tab is drawn instead.
    var drawn: Bool { edge != .top }
    /// Notch in screen coordinates. Zero-sized (anchored under the menu bar) on Macs without one.
    private(set) var notch = CGRect.zero
    /// The collapsed notch is widened to make room for widget indicators.
    private(set) var ears = false
    /// Over a fullscreen app the closed notch shows no indicators; it still opens under the cursor.
    private(set) var overFullscreen = false
    /// Files held over the notch right now.
    var drag: FileDrag?
    /// Height of the tab strip that flanks the notch.
    var stripHeight: CGFloat { max(notch.height, 32) }

    @ObservationIgnored private let panel = NotchPanel()
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// The window's size during a change of page.
    @ObservationIgnored private var room: CGSize?
    @ObservationIgnored private var goHome: Task<Void, Never>?
    @ObservationIgnored private var endDrag: Task<Void, Never>?
    @ObservationIgnored private var displayID: CGDirectDisplayID = 0
    @ObservationIgnored private var safeTop: CGFloat = 0
    private var screenFrame = CGRect.zero
    private let spring = Animation.spring(response: 0.38, dampingFraction: 0.8)

    private init() {
        let host = NSHostingView(rootView: NotchView(notch: self))
        host.sizingOptions = []
        panel.contentView = host
    }

    /// Re-reads the screen layout. Call at launch and whenever displays change.
    func refresh() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        safeTop = screen.safeAreaInsets.top
        screenFrame = screen.frame
        notch = NotchGeometry.notchRect(screen: screen.frame, safeTop: safeTop,
                                        leftAux: screen.auxiliaryTopLeftArea?.width,
                                        rightAux: screen.auxiliaryTopRightArea?.width)
            ?? CGRect(x: screen.frame.midX, y: screen.visibleFrame.maxY, width: 0, height: 0)
        place(expanded: expanded)
    }

    /// The collapsed shape: the camera notch (widened by the ears) or the drawn tab.
    func collapsedSize(ears: Bool) -> CGSize {
        drawn ? NotchGeometry.tabSize(edge: edge, ears: ears)
            : CGSize(width: notch.width + (ears ? 2 * NotchGeometry.earWidth : 0), height: notch.height)
    }

    /// Goes to a widget, or to Home with nil.
    func show(_ widget: Widget?) {
        // Like opening: the window takes the larger of the two sizes while the shape moves between them.
        let next = size(of: widget), now = expandedSize
        room = expanded ? CGSize(width: max(next.width, now.width), height: max(next.height, now.height)) : nil
        withAnimation(.smooth(duration: 0.25)) { selected = widget?.id ?? "" } completion: {
            self.room = nil
            self.place(expanded: self.expanded)
        }
    }

    func toggle() { expanded ? collapse() : expand() }

    func expand() {
        pending?.cancel()
        goHome?.cancel()
        guard !expanded else { return }
        // Grow the window first so the animation has room; shrink it only once the collapse has finished.
        // The window never covers more than the visible shape, so clicks beside it reach other apps.
        place(expanded: true)
        withAnimation(spring) { expanded = true }
    }

    /// Opens without a hover (a link was copied) and closes again if the cursor never comes over.
    func peek() {
        expand()
        pending = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) { collapse() }
        }
    }

    func setEars(_ on: Bool) {
        ears = on
        if !expanded { place(expanded: false) }
    }

    func collapse() {
        guard expanded else { return }
        withAnimation(spring) { expanded = false } completion: {
            if !self.expanded { self.place(expanded: false) }
        }
        // Coming straight back finds the widget you were in; later, the notch opens on Home again.
        goHome = Task {
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { selected = "" }
        }
    }

    /// Hover (or a drag) entered or left the notch. Opens after the hover delay, closes shortly after leaving.
    func hover(_ inside: Bool) {
        pending?.cancel()
        let delay = inside ? UserDefaults.standard.double(forKey: "hoverDelay") : 0.2
        pending = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if inside {
                expand()
            } else if RunLoop.main.currentMode == .eventTracking {
                // A menu opened from the panel (or a slider drag) is in progress; look again once it ends.
                hover(false)
            } else if !panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) {
                // Exit events also fire when the window resizes under a still cursor; only close if it really left.
                collapse()
            }
        }
    }

    func dragEntered(_ urls: [URL]) {
        endDrag?.cancel()
        drag = FileDrag(urls)
        hover(true)
    }

    func dragExited() {
        drag?.target = nil
        hover(false)
        // The tiles stay until the notch has closed, so the page behind them doesn't flash by.
        endDrag = Task {
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { drag = nil }
        }
    }

    /// Files dropped on a format are converted right away; anywhere else they wait in the Converter.
    func drop(on format: Format?) -> Bool {
        guard let urls = drag?.urls else { return false }
        drag = nil
        guard !urls.isEmpty else { return false }
        if let format { ConverterModel.shared.convert(urls, to: format) } else { ConverterModel.shared.add(urls) }
        show(.converter)
        return true
    }

    /// Shows or hides the panel. Call when the active Space or the fullscreen setting changes.
    func updateVisibility() {
        overFullscreen = inFullscreen
        place(expanded: expanded)
    }

    private func place(expanded: Bool) {
        let hidden = (!expanded && !drawn && notch.isEmpty)
            || (UserDefaults.standard.bool(forKey: "hideInFullscreen") && inFullscreen)
        guard !hidden else { return panel.orderOut(nil) }
        let frame = if drawn {
            NotchGeometry.rect(on: edge, of: screenFrame, size: expanded ? room ?? expandedSize : collapsedSize(ears: ears))
        } else if expanded {
            NotchGeometry.expandedRect(around: notch, size: room ?? expandedSize)
        } else {
            notch.insetBy(dx: ears ? -NotchGeometry.earWidth : 0, dy: 0)
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private var inFullscreen: Bool {
        let display = CGDisplayBounds(displayID)
        let me = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains { w in
            guard w[kCGWindowLayer as String] as? Int == 0,
                  w[kCGWindowOwnerPID as String] as? pid_t != me,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return NotchGeometry.isFullscreen(window: rect, display: display, safeTop: safeTop)
        }
    }
}

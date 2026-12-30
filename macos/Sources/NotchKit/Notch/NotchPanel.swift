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
    /// The cursor is on the closed notch, which swells until it opens.
    private(set) var touched = false
    /// Which way the notch is moving, or moved last.
    private(set) var motion = NotchMotion.page
    /// The notch is opening and its content still coming in.
    private(set) var entering = false
    /// From the moment it opens until it has finished closing.
    private(set) var hasGlass = false
    /// What the closed notch is saying.
    private(set) var notice: Notice?
    /// The page with every tool on it, where a widget's id would be in `selected`.
    static let allTools = "all-tools"
    var showsAllTools: Bool { selected == Self.allTools }
    /// Id of the widget on show; empty for Home.
    var selected = "" { didSet { if expanded, selected != oldValue { place(expanded: true) } } }
    /// The widget on show; nil on Home.
    var current: Widget? { WidgetStore.shared.all.first { $0.id == selected } }
    /// Height of the expanded panel, from Settings.
    var panelHeight = UserDefaults.standard.object(forKey: "panelHeight") as? Double ?? 160 {
        didSet {
            UserDefaults.standard.set(panelHeight, forKey: "panelHeight")
            place(expanded: expanded)
        }
    }
    /// The Settings page on show. Its name in `selected` starts with "settings-".
    var settingsPage: SettingsPage? { Self.settingsPage(selected) }
    private static func settingsPage(_ page: String) -> SettingsPage? {
        page.hasPrefix("settings-") ? SettingsPage(rawValue: String(page.dropFirst(9))) : nil
    }
    var expandedSize: CGSize { size(of: selected) }
    private func size(of page: String) -> CGSize {
        let screen = screenFrame.size
        // The one page that is a list, not tiles.
        if Self.settingsPage(page) == .keepAwakeAdvanced {
            return NotchGeometry.toolSize(screen: screen, strip: stripHeight, chosenHeight: stripHeight + 380)
        }
        // These are lists too, with a line to type in above them.
        if [Widget.study.id, Widget.dictation.id, Widget.monitor.id].contains(page) {
            return NotchGeometry.toolSize(screen: screen, strip: stripHeight, chosenHeight: stripHeight + 250)
        }
        return WidgetStore.shared.all.contains { $0.id == page }
            ? NotchGeometry.toolSize(screen: screen, strip: stripHeight, chosenHeight: panelHeight)
            : NotchGeometry.homeSize(screen: screen, strip: stripHeight)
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
    /// Height of the row that flanks the notch.
    var stripHeight: CGFloat { max(notch.height, 32) }

    @ObservationIgnored private let panel = NotchPanel()
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Open without the cursor, so the cursor leaving means nothing yet.
    @ObservationIgnored private var peeking = false
    /// The window's size during a change of page.
    @ObservationIgnored private var room: CGSize?
    @ObservationIgnored private var goHome: Task<Void, Never>?
    @ObservationIgnored private var endNotice: Task<Void, Never>?
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var endDrag: Task<Void, Never>?
    @ObservationIgnored private var displayID: CGDirectDisplayID = 0
    @ObservationIgnored private var safeTop: CGFloat = 0
    private var screenFrame = CGRect.zero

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
    func show(_ widget: Widget?) { go(to: widget?.id ?? "") }
    func showAllTools() { go(to: Self.allTools) }
    func show(_ page: SettingsPage) { go(to: "settings-" + page.rawValue) }

    /// From a menu, perhaps with no mouse at all: it stays open and hears the keyboard.
    func openSettings(_ page: SettingsPage = .main) {
        show(page)
        expand()
        takeKeys()
    }

    /// Runs a dialog. The notch closes when the cursor leaves for it, so afterwards it comes back to the same page.
    func during<T>(_ dialog: () -> T) -> T {
        let page = selected
        NSApp.activate(ignoringOtherApps: true)
        let answer = dialog()
        go(to: page)
        peek()
        return answer
    }

    /// Lets a page hear the keyboard without a text field. Closing gives it back.
    func takeKeys() { panel.makeKey() }

    private func go(to page: String) {
        let next = size(of: page)
        // Like opening: the window takes the larger of the two sizes while the shape moves between them.
        let now = expandedSize
        motion = .page
        entering = false
        // This page was asked for, not the one a notice would open.
        notice = nil
        room = expanded ? CGSize(width: max(next.width, now.width), height: max(next.height, now.height)) : nil
        withAnimation(.smooth(duration: 0.25)) { selected = page } completion: {
            self.room = nil
            self.place(expanded: self.expanded)
        }
    }

    func toggle() { expanded ? collapse() : expand() }

    func expand() {
        pending?.cancel()
        peeking = false
        goHome?.cancel()
        guard !expanded else { return }
        // Grow the window first so the animation has room; shrink it only once the collapse has finished.
        // Coming over to a notice opens what it is about.
        if let page = notice?.page { selected = page }
        endNotice?.cancel()
        place(expanded: true)
        motion = .open
        touched = false
        hasGlass = true
        entering = true
        withAnimation(.smooth(duration: 0.15)) {
            expanded = true
            notice = nil
        }
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: NotchMotion.entered)
            if !Task.isCancelled { entering = false }
        }
    }

    /// Opens without a hover (a link was copied) and closes again if the cursor never comes over.
    func peek() {
        expand()
        peeking = true
        pending = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            peeking = false
            if !openFrame.contains(NSEvent.mouseLocation) { collapse() }
        }
    }

    func setEars(_ on: Bool) {
        ears = on
        if !expanded { place(expanded: false) }
    }

    func collapse() {
        guard expanded else { return }
        motion = .close
        entering = false
        withAnimation(.smooth(duration: 0.18)) { expanded = false }
        settle?.cancel()
        settleClosed()
        // Coming straight back finds the widget you were in; later, the notch opens on Home again.
        goHome = Task {
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { selected = "" }
        }
    }

    private func settleClosed() {
        settle = Task {
            try? await Task.sleep(for: NotchMotion.closed)
            guard !Task.isCancelled else { return }
            hasGlass = false
            // Off the screen for an instant: the only way for the app underneath to get the keyboard back.
            if panel.isKeyWindow { panel.orderOut(nil) }
            place(expanded: false)
        }
    }

    /// Says something for a moment. Not while the notch is in use, nor over a fullscreen app.
    // ponytail: a newer notice replaces the one on show; queue them if two worth reading ever come together.
    func announce(_ notice: Notice) {
        guard Preferences.shared.notices, !expanded, !hasGlass, !touched, drag == nil, !inFullscreen else { return }
        endNotice?.cancel()
        settle?.cancel()
        motion = .notice
        withAnimation(.smooth(duration: 0.2)) { self.notice = notice }
        place(expanded: false)
        AccessibilityNotification.Announcement([notice.title, notice.detail].filter { !$0.isEmpty }.joined(separator: ", ")).post()
        endNotice = Task {
            try? await Task.sleep(for: NotchMotion.noticed)
            guard !Task.isCancelled else { return }
            motion = .close
            withAnimation(.smooth(duration: 0.12)) { self.notice = nil }
            settle?.cancel()
            settleClosed()
        }
    }

    /// The closed notch, larger while it says something.
    func closedSize(ears: Bool) -> CGSize {
        let closed = collapsedSize(ears: ears)
        return notice == nil ? closed : NotchGeometry.noticeSize(closed: closed, underCamera: !drawn && !notch.isEmpty)
    }

    /// Hover (or a drag) entered or left the notch. Opens after the hover delay, closes shortly after leaving.
    func hover(_ inside: Bool) {
        // Moving the notch, or a dialog closing over it, also counts as the cursor leaving.
        if inside { peeking = false } else if peeking { return }
        pending?.cancel()
        // It answers at once; the delay is only for opening, so passing by doesn't open it.
        if !expanded, touched != inside {
            motion = .swell
            touched = inside
        }
        let delay = inside ? UserDefaults.standard.double(forKey: "hoverDelay") : 0.2
        pending = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if inside {
                expand()
            } else if RunLoop.main.currentMode == .eventTracking {
                // A menu opened from the panel (or a slider drag) is in progress; look again once it ends.
                hover(false)
            } else if !openFrame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) {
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

    /// The open notch on screen, without the room its window has around it.
    private var openFrame: CGRect {
        drawn ? NotchGeometry.rect(on: edge, of: screenFrame, size: room ?? expandedSize)
            : NotchGeometry.expandedRect(around: notch, size: room ?? expandedSize)
    }

    private func place(expanded: Bool) {
        let hidden = (!expanded && notice == nil && !drawn && notch.isEmpty)
            || (UserDefaults.standard.bool(forKey: "hideInFullscreen") && inFullscreen)
        guard !hidden else { return panel.orderOut(nil) }
        // Clicks go through the transparent room around the shape.
        let frame = if expanded {
            NotchGeometry.outset(openFrame, on: edge, along: NotchMotion.shoulder, depth: NotchMotion.overshoot)
        } else {
            NotchGeometry.outset(drawn ? NotchGeometry.rect(on: edge, of: screenFrame, size: closedSize(ears: ears))
                                    : NotchGeometry.expandedRect(around: notch, size: closedSize(ears: ears)),
                                 on: edge, along: NotchMotion.shoulder, depth: NotchMotion.overshoot)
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

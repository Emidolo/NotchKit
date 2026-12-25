import AppKit

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["hoverDelay": 0.15])
        // Two copies (a build and the one in Applications) would draw two notches. The one just opened stays.
        if let id = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
            others.forEach { $0.terminate() }
            // On its way out it lets the Mac sleep again and frees Voice's port, which must not happen after we start.
            for _ in 0..<40 where others.contains(where: { kill($0.processIdentifier, 0) == 0 }) { usleep(50_000) }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        showMicrophone()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // An accessory app has no menu bar, but ⌘X/⌘C/⌘V/⌘A/⌘W in its text fields and windows are routed through this menu.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu?.addItem(editItem)

        NotchController.shared.refresh()
        Clipboard.refresh()
        KeepAwake.shared.start()
        if VoiceModel.available { VoiceModel.shared.start() }
        Preferences.shared.applyShortcut()
        Notices.start()
        CalendarModel.shared.start()
        StudyModel.shared.start()
        MonitorModel.shared.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        // For checking layouts without a mouse:
        //   open NotchKit.app --args --open [widget id]     starts expanded
        //   open NotchKit.app --args --open study --study-page notes|classes|timetable
        //   open NotchKit.app --args --first-open --open    plays Home's first appearance again
        //   open NotchKit.app --args --settings [page]      opens Settings
        //   open NotchKit.app --args --launch-at-login      same as switching it on in Settings
        let arguments = CommandLine.arguments
        if arguments.contains("--first-open") { UserDefaults.standard.removeObject(forKey: "seenHome") }
        if let flag = arguments.firstIndex(of: "--study-page"), let page = arguments.dropFirst(flag + 1).first {
            StudyModel.shared.editingTimetable = page == "timetable"
            StudyModel.shared.page = StudyModel.Page(rawValue: page) ?? .classes
        }
        if let flag = arguments.firstIndex(of: "--open") {
            if let id = arguments.dropFirst(flag + 1).first, !id.hasPrefix("--") { NotchController.shared.selected = id }
            NotchController.shared.expand()
        }
        if arguments.contains("--launch-at-login") { Preferences.shared.setLaunchAtLogin(true) }
        if let flag = arguments.firstIndex(of: "--settings") {
            NotchController.shared.openSettings(arguments.dropFirst(flag + 1).first.flatMap(SettingsPage.init) ?? .main)
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        NotchController.shared.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        KeepAwake.shared.closedLid.revertNow()
        VoiceModel.shared.terminate()
        DictationModel.shared.terminate()
    }

    /// `notchkit://` URLs come from the Claude Code hooks. Files opened with the app
    /// (`open -a NotchKit photo.png`, or dropped on its icon) go to the Converter.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.compactMap(ClaudeEvent.init(url:)).forEach(KeepAwake.shared.claudeEvent)
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        ConverterModel.shared.add(files)
        NotchController.shared.selected = Widget.converter.id
        NotchController.shared.expand()
    }

    /// The menu bar icon is a red microphone while it is open: a Mac without a notch has nowhere else to show it.
    private func showMicrophone() {
        let open = withObservationTracking { DictationModel.shared.recording } onChange: { [weak self] in
            Task { @MainActor in self?.showMicrophone() }
        }
        statusItem.button?.image = open
            ? NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "NotchKit, the microphone is on")?.withSymbolConfiguration(.init(paletteColors: [.systemRed]))
            : NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NotchKit")
    }

    @objc private func spaceChanged() {
        NotchController.shared.updateVisibility()
    }

    // MARK: Status menu (the way in on Macs without a notch)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = item(NotchController.shared.expanded ? "Close Notch" : "Open Notch", #selector(toggleNotch))
        if Preferences.shared.shortcutEnabled, !Preferences.shared.shortcutRefused { open.title += "   " + Preferences.shared.shortcut.label }
        menu.addItem(open)
        let school = item("School Mode", #selector(toggleSchool))
        school.state = WidgetStore.shared.schoolMode ? .on : .off
        menu.addItem(school)
        menu.addItem(item("Settings…", #selector(showSettings)))
        menu.addItem(.separator())
        menu.addItem(item("Quit NotchKit", #selector(NSApplication.terminate(_:)), target: NSApp))
    }

    private func item(_ title: String, _ action: Selector, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target ?? self
        return item
    }

    @objc private func toggleNotch() {
        NotchController.shared.toggle()
    }

    @objc private func toggleSchool() {
        WidgetStore.shared.schoolMode.toggle()
    }

    @objc private func showSettings() {
        NotchController.shared.openSettings()
    }
}

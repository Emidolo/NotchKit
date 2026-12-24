import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor extension Widget {
    static let typer = Widget(id: "typer", title: "Typer", icon: "keyboard", needs: "Needs Accessibility permission", indicator: {
        let typer = TyperModel.shared
        guard typer.armed else { return nil }
        if let progress = typer.progress { return AnyView(ProgressRing(fraction: progress)) }
        if let countdown = typer.countdown {
            return AnyView(Text("\(countdown)").font(.system(size: 10, weight: .medium)).monospacedDigit()
                .accessibilityLabel("Typing starts in \(countdown) seconds"))
        }
        return AnyView(Image(systemName: "keyboard.fill").font(.system(size: 10, weight: .medium))
            .accessibilityLabel("Typer is on"))
    }) {
        AnyView(TyperView())
    }
}

/// Pure helpers: turning text into key presses.
enum Typer {
    enum Keystroke: Equatable {
        /// A real key, for the characters apps only understand as keys.
        case key(Int)
        /// Any other character, sent as text so the keyboard layout doesn't matter.
        case text(String)
    }

    static func keystrokes(_ text: String) -> [Keystroke] {
        text.map { character in
            switch character {
            case "\n", "\r", "\r\n": .key(kVK_Return)
            case "\t": .key(kVK_Tab)
            default: .text(String(character))
            }
        }
    }
}

/// Types copied text into whatever app has the cursor.
@MainActor @Observable
final class TyperModel {
    static let shared = TyperModel()
    /// Seconds between the copy and the first key, to get the cursor where the text should go.
    static let delay = 3

    /// Never saved: a relaunch must not come back typing.
    private(set) var armed = false
    /// Seconds left before typing starts; nil when nothing is waiting.
    private(set) var countdown: Int?
    /// How much of the text has been typed; nil when not typing.
    private(set) var progress: Double?
    private(set) var note: String?
    var charactersPerSecond = UserDefaults.standard.object(forKey: "typerSpeed") as? Double ?? 40 {
        didSet { UserDefaults.standard.set(charactersPerSecond, forKey: "typerSpeed") }
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var escapeMonitor: Any?

    func setArmed(_ on: Bool) {
        stop()
        note = nil
        // Posting keys to other apps needs the Accessibility permission; this shows the system prompt the first time.
        if on, !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) {
            note = "Allow NotchKit in System Settings → Accessibility, then turn this on again"
            return
        }
        armed = on
        Clipboard.refresh()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = !on ? nil : NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == UInt16(kVK_Escape) else { return }
            MainActor.assumeIsolated { TyperModel.shared.stop() }
        }
    }

    /// Stops the countdown or the typing; Typer stays on for the next copy.
    func stop() {
        task?.cancel()
        task = nil
        countdown = nil
        progress = nil
    }

    /// Text landed on the clipboard.
    func copied(_ text: String) {
        guard armed, WidgetStore.shared.isEnabled(Widget.typer.id), !text.isEmpty else { return }
        stop()
        let keystrokes = Typer.keystrokes(text)
        task = Task {
            for second in stride(from: TyperModel.delay, to: 0, by: -1) {
                countdown = second
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            for (index, keystroke) in keystrokes.enumerated() {
                progress = Double(index) / Double(keystrokes.count)
                TyperModel.post(keystroke)
                try? await Task.sleep(for: .seconds(1 / charactersPerSecond))
                if Task.isCancelled { return }
            }
            progress = nil
        }
    }

    private static func post(_ keystroke: Typer.Keystroke) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event: CGEvent?
            switch keystroke {
            case .key(let code):
                event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            case .text(let text):
                event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                let units = Array(text.utf16)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            // Without this a modifier still held from ⌘C would turn the text into shortcuts.
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
    }
}

/// On or off, and how fast. While it types, the first tile stops it.
struct TyperView: View {
    private let typer = TyperModel.shared
    static let speeds: [(title: String, icon: String, rate: Double)] = [("Slow", "tortoise", 15), ("Normal", "figure.walk", 40), ("Fast", "hare", 120)]

    /// The speed used to be a slider, so a saved one can be anything.
    static func nearest(_ rate: Double) -> Double {
        speeds.map(\.rate).min { abs($0 - rate) < abs($1 - rate) }!
    }

    var body: some View {
        let busy = typer.countdown != nil || typer.progress != nil
        TileGrid(tiles: [
            busy ? Tile(title: "Stop", icon: "stop.fill", on: true, hint: "Esc does the same") { typer.stop() }
                : Tile(title: "Type copies", icon: "keyboard", on: typer.armed) { typer.setArmed(!typer.armed) },
        ] + Self.speeds.map { speed in
            Tile(title: speed.title, icon: speed.icon, on: Self.nearest(typer.charactersPerSecond) == speed.rate,
                 hint: "\(Int(speed.rate)) characters a second") { typer.charactersPerSecond = speed.rate }
        }, scale: NotchController.shared.homeScale, note: status, problem: typer.note, oneRow: true)
    }

    private var status: String {
        if let countdown = typer.countdown { return "Click where it should go. Typing in \(countdown)…" }
        if let progress = typer.progress { return "Typing, \(Int(progress * 100))%" }
        return typer.armed ? "Copy some text, then click where it should go" : "Types what you copy wherever pasting doesn’t work"
    }
}

import SwiftUI

@MainActor extension Widget {
    static let voice = Widget(id: "voice", title: "Voice", icon: "speaker.wave.2", indicator: {
        guard VoiceModel.shared.on else { return nil }
        return AnyView(Image(systemName: "speaker.wave.2.fill").font(.system(size: 10, weight: .medium))
            .accessibilityLabel("Voice is on"))
    }) {
        AnyView(VoiceView())
    }
}

/// Runs voz.py, a local Kokoro text-to-speech server that reads Claude Code's replies (its Stop hook)
/// and Google's AI Overview (its browser extension) aloud. Server running = on; stopped = silence.
@MainActor @Observable
final class VoiceModel {
    static let shared = VoiceModel()

    private(set) var on = false
    private(set) var note: String?
    /// The voz checkout: voz.py plus its .venv. `defaults write dev.emidolo.NotchKit voiceFolder <path>` to move it.
    static let folder = UserDefaults.standard.string(forKey: "voiceFolder") ?? NSHomeDirectory() + "/Desktop/flojitomaxing"
    /// Without the checkout there is nothing to run, so the widget isn't listed at all.
    static let available = FileManager.default.fileExists(atPath: folder + "/voz.py")

    @ObservationIgnored private var process: Process?

    /// Comes back on after a relaunch if it was on.
    func start() {
        if UserDefaults.standard.bool(forKey: "voiceOn") { setOn(true) }
    }

    func setOn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "voiceOn")
        terminate()
        note = nil
        guard on else { return }
        let folder = VoiceModel.folder
        let python = folder + "/.venv/bin/python"
        guard FileManager.default.isExecutableFile(atPath: python) else {
            note = "voz.py and its .venv aren't in \(folder)."
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [folder + "/voz.py"]
        process.standardOutput = FileHandle.nullDevice
        let log = folder + "/voz.log"
        if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }
        let handle = FileHandle(forWritingAtPath: log)
        handle?.seekToEndOfFile()
        process.standardError = handle ?? FileHandle.nullDevice
        process.terminationHandler = { ended in
            let status = ended.terminationStatus
            Task { @MainActor in
                let model = VoiceModel.shared
                guard model.process === ended else { return }
                model.process = nil
                model.on = false
                model.note = "voz.py stopped (exit \(status)). Another copy may already be using port 5123; see voz.log."
            }
        }
        do {
            try process.run()
            self.process = process
            self.on = true
        } catch {
            note = error.localizedDescription
        }
    }

    /// Stops the server without changing the saved on/off (for quitting).
    func terminate() {
        let running = process
        process = nil
        on = false
        running?.terminate()
    }

    /// Cuts off whatever is being read; stays on for the next reply.
    func silence() {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:5123/")!)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Voz")
        URLSession.shared.dataTask(with: request).resume()
    }
}

struct VoiceView: View {
    private let voice = VoiceModel.shared

    var body: some View {
        HStack(spacing: 14) {
            Button { voice.setOn(!voice.on) } label: {
                Image(systemName: voice.on ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.system(size: 24))
                    .frame(width: 60, height: 60)
                    .background(voice.on ? Color.green.opacity(0.75) : Color.white.opacity(0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(voice.on ? "Stop reading replies aloud" : "Read Claude's replies and Google's AI Overview aloud")
            .accessibilityLabel(voice.on ? "Turn Voice off" : "Turn Voice on")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(voice.on ? "Reading aloud" : "Off").font(.headline)
                    if voice.on {
                        Button("Silence") { voice.silence() }.help("Stop the current reply. The next one is still read.")
                    }
                }
                Text(voice.note ?? detail).font(.caption).foregroundStyle(voice.note == nil ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
    }

    private var detail: String {
        voice.on
            ? "Claude Code's replies and Google's AI Overview are read with a local voice."
            : "Turn on to hear Claude Code's replies and Google's AI Overview."
    }
}

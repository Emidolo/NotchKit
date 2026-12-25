import AVFoundation
import Carbon.HIToolbox
import CryptoKit
import SwiftUI

@MainActor extension Widget {
    static let dictation = Widget(id: "dictation", title: "Dictation", icon: "mic", needs: "Asks to use the microphone", indicator: {
        let model = DictationModel.shared
        if model.step == .writing { return AnyView(ProgressView().controlSize(.mini).accessibilityLabel("Writing down what you said")) }
        guard model.recording else { return model.progress.map { AnyView(ProgressRing(fraction: $0)) } }
        return AnyView(HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 7, height: 7)
            if let started = model.started { Text(started, style: .timer).monospacedDigit() }
        }
        .font(.system(size: 10, weight: .medium))
        .accessibilityElement(children: .ignore).accessibilityLabel("The microphone is on"))
    }) {
        AnyView(DictationView())
    }
}

/// The text field with the keyboard, as the app in front describes it.
struct Cursor {
    let element: AXUIElement
    let password: Bool
    let text: Bool

    /// nil when nobody knows: no permission, no answer in time, or it is in NotchKit itself.
    static func now() -> Cursor? {
        // The notch takes the keyboard without coming to the front.
        guard AXIsProcessTrusted(), NSApplication.shared.keyWindow == nil else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        func child(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(parent, name as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
        // Asked of the app in front: the system as a whole often doesn't know its own focused element.
        let front = child(system, kAXFocusedApplicationAttribute) ?? NSWorkspace.shared.frontmostApplication.map { AXUIElementCreateApplication($0.processIdentifier) }
        var owner: pid_t = 0
        guard let front, AXUIElementGetPid(front, &owner) == .success, owner != getpid() else { return nil }
        AXUIElementSetMessagingTimeout(front, 0.5)
        guard let element = child(front, kAXFocusedUIElementAttribute) else { return nil }
        func attribute(_ name: String) -> String {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value as? String ?? "" : ""
        }
        return Cursor(element: element, password: attribute(kAXSubroleAttribute) == kAXSecureTextFieldSubrole || IsSecureEventInputEnabled(),
                      text: [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(attribute(kAXRoleAttribute)))
    }

    /// Why text must not be typed now, for a dictation that started at `start`.
    static func whyNotType(from start: Cursor?) -> String? {
        let now = Cursor.now()
        return Dictation.whyNotType(password: start?.password == true || now?.password == true || IsSecureEventInputEnabled(), text: start?.text == true && now?.text == true,
                                    sameField: start.flatMap { a in now.map { CFEqual(a.element, $0.element) } } ?? false)
    }
}

/// Records the microphone and turns it into text with whisper.cpp, all on this Mac.
@MainActor @Observable
final class DictationModel {
    static let shared = DictationModel()
    enum Step { case idle, starting, recording, writing }

    static let models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchKit/Models")
    private static let recordings = FileManager.default.temporaryDirectory.appendingPathComponent("NotchKit-dictation")

    private(set) var step = Step.idle
    /// The microphone is, or is about to be, open.
    var recording: Bool { step == .starting || step == .recording }
    private(set) var started: Date?
    /// The last dictation, with the user's edits.
    var text = ""
    private(set) var message: String?
    private(set) var failed = false

    var language = UserDefaults.standard.string(forKey: "dictationLanguage") ?? "auto" {
        didSet { UserDefaults.standard.set(language, forKey: "dictationLanguage") }
    }
    var modelID = UserDefaults.standard.string(forKey: "dictationModel") ?? "base" {
        didSet { UserDefaults.standard.set(modelID, forKey: "dictationModel") }
    }
    private(set) var typesAtCursor = UserDefaults.standard.bool(forKey: "dictationTypes")

    /// Of a download; nil when there is none.
    private(set) var progress: Double?
    private(set) var downloadError: String?
    /// Goes up when a model comes or goes, so views look at the disk again.
    private(set) var revision = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var download: Task<Void, Never>?
    @ObservationIgnored private var cursor: Cursor?
    @ObservationIgnored private var typing = false

    var model: Dictation.Model { Dictation.models.first { $0.id == modelID } ?? Dictation.models[0] }
    private var modelFile: URL { Self.models.appendingPathComponent(model.file) }
    var hasModel: Bool {
        _ = revision
        return (try? modelFile.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) == model.bytes } ?? false
    }
    var hasWhisper: Bool {
        _ = ToolInstaller.shared.revision
        return Tool.find("whisper-cli") != nil
    }
    var ready: Bool { hasWhisper && hasModel }

    private init() {
        // Left behind only if NotchKit was killed.
        try? FileManager.default.removeItem(at: Self.recordings)
    }

    // MARK: Dictating

    /// The microphone button, and ⌃⌥D. While the last dictation is being written down it does nothing, so an impatient
    /// second press doesn't lose it; once the text is being typed, it stops that.
    func toggle() {
        switch step {
        case .idle: start()
        case .starting: cancel()
        case .recording: finish()
        case .writing: if typing { cancel() }
        }
    }

    private func start() {
        (message, failed) = (nil, false)
        guard ready else {
            // The page says what is missing.
            NotchController.shared.show(.dictation)
            if !NotchController.shared.expanded { NotchController.shared.peek() }
            return
        }
        cursor = typesAtCursor ? Cursor.now() : nil
        step = .starting
        work = Task {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                return end("Allow the microphone in System Settings → Privacy & Security")
            }
            guard !Task.isCancelled else { return }
            do {
                try FileManager.default.createDirectory(at: Self.recordings, withIntermediateDirectories: true)
                let recorder = try AVAudioRecorder(url: Self.recordings.appendingPathComponent(UUID().uuidString + ".wav"), settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                ])
                self.recorder = recorder
                guard recorder.record() else { return end("The microphone couldn’t be opened. Is one connected?") }
            } catch { return end("The microphone couldn’t be opened: \(error.localizedDescription)") }
            step = .recording
            started = Date()
            limit = Task {
                try? await Task.sleep(for: .seconds(Dictation.limit))
                if !Task.isCancelled { finish() }
            }
        }
    }

    /// Closes the microphone and writes down what it heard.
    private func finish() {
        guard step == .recording, let recorder else { return }
        limit?.cancel()
        recorder.stop()
        step = .writing
        started = nil
        let (wav, model, language) = (recorder.url, modelFile, language)
        work = Task {
            switch await Task.detached(operation: { Dictation.listen((try? Data(contentsOf: wav)) ?? Data()) }).value {
            case .tooShort: return end("That was too short")
            case .silent: return end("The microphone gave only silence. Is it muted?")
            case .fine: break
            }
            guard let whisper = Tool.find("whisper-cli") else { return end("whisper-cli is gone. Install it again") }
            let result = await runTool(whisper, Dictation.arguments(wav: wav, model: model, language: language))
            guard !Task.isCancelled else { return }
            guard result.status == 0 else { return end(Tool.lastError(result, fallback: "whisper-cli couldn’t write this down")) }
            let text = Dictation.clean(result.output)
            guard !text.isEmpty else { return end("No speech heard") }
            self.text = text
            await deliver(text)
        }
    }

    /// Throws away the recording, or stops writing it down.
    func cancel() {
        work?.cancel()
        close()
    }

    private func close() {
        limit?.cancel()
        recorder?.stop()
        if let url = recorder?.url { try? FileManager.default.removeItem(at: url) }
        (recorder, started, cursor, typing, step) = (nil, nil, nil, false, .idle)
    }

    private func end(_ problem: String) {
        guard !Task.isCancelled else { return }
        close()
        (message, failed) = (problem, true)
        Notices.post(Notice(icon: "mic.slash.fill", title: "Dictation", detail: problem, page: Widget.dictation.id))
    }

    /// Quitting: closes the microphone and deletes the audio.
    func terminate() {
        cancel()
        download?.cancel()
    }

    // MARK: Handing over the text

    private func deliver(_ text: String) async {
        var why: String?
        if typesAtCursor {
            typing = true
            why = await Self.type(text, from: cursor)
            guard !Task.isCancelled else { return }
            if why == nil {
                close()
                message = "Typed at the cursor"
                return
            }
        }
        close()
        copy()
        // Typer would type it out, maybe into the very password field it was just kept out of.
        Clipboard.ignoreChange()
        if let why { message = "Copied, not typed: \(why)" }
        Notices.post(Notice(icon: "doc.on.doc", title: why == nil ? "Copied" : "Copied, not typed", detail: why ?? text, page: Widget.dictation.id))
    }

    /// Types at `cursor`, where the dictation started. Unlike a paste, this leaves what is copied alone. Returns why it didn't, or nil.
    static func type(_ text: String, from cursor: Cursor?) async -> String? {
        for (index, character) in text.enumerated() {
            // Looked at again on the way: the cursor may move to another field, or to a password.
            if index % 10 == 0 || IsSecureEventInputEnabled(), let why = Cursor.whyNotType(from: cursor) { return index == 0 ? why : why + " (some of it was typed)" }
            TyperModel.post(.text(String(character)))
            try? await Task.sleep(for: .milliseconds(8))
            if Task.isCancelled { return nil }
        }
        return nil
    }

    /// Typing into other apps needs the Accessibility permission; this shows the system prompt the first time.
    func setTypesAtCursor(_ on: Bool) {
        let allowed = !on || AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        (message, failed) = allowed ? (nil, false) : ("Allow NotchKit in System Settings → Accessibility, then turn this on again", true)
        typesAtCursor = on && allowed
        UserDefaults.standard.set(typesAtCursor, forKey: "dictationTypes")
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        (message, failed) = ("Copied", false)
    }

    func saveNote() async {
        let error = await StudyNotes.append(text)
        (message, failed) = (error ?? "Saved to today’s notes", error != nil)
    }

    // MARK: The speech model

    /// Knows the task of an async download, whose progress is otherwise out of reach.
    private final class Follower: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { lock.withLock { self.task = task } }
        var received: Int64 { lock.withLock { task?.countOfBytesReceived ?? 0 } }
    }

    func downloadModel() {
        guard progress == nil else { return }
        let model = model, file = modelFile, follower = Follower()
        (progress, downloadError) = (0, nil)
        let follow = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { progress = Double(follower.received) / Double(model.bytes) }
            }
        }
        download = Task {
            do {
                let (temporary, response) = try await URLSession.shared.download(from: model.url, delegate: follower)
                defer { try? FileManager.default.removeItem(at: temporary) }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status != 200 {
                    downloadError = "Hugging Face answered with status \(status)"
                } else if try await Self.sha256(temporary) != model.sha256 {
                    downloadError = "The download arrived damaged. Try again"
                } else if !Task.isCancelled {
                    try FileManager.default.createDirectory(at: Self.models, withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: file)
                    try FileManager.default.moveItem(at: temporary, to: file)
                }
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch { downloadError = error.localizedDescription }
            follow.cancel()
            progress = nil
            revision += 1
            Preferences.shared.applyShortcut()
        }
    }

    func cancelDownload() { download?.cancel() }

    func deleteModel() {
        try? FileManager.default.removeItem(at: modelFile)
        revision += 1
    }

    nonisolated static func sha256(_ url: URL) async throws -> String {
        try await Task.detached {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var hash = SHA256()
            while let data = try file.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// Its line on Home.
    var phrase: String {
        switch step {
        case .idle: "Dictate some text"
        case .starting, .recording: "Listening. Click to stop"
        case .writing: "Writing down what you said"
        }
    }
}

struct DictationView: View {
    @Bindable private var model = DictationModel.shared
    @Bindable private var preferences = Preferences.shared
    @State private var settingUp = false
    @State private var saving = false

    var body: some View {
        HStack(spacing: 14) {
            microphone.frame(width: 130)
            VStack(alignment: .leading, spacing: 8) {
                if settingUp { options } else if !model.hasWhisper { missingWhisper } else if !model.hasModel { missingModel } else { result }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Text(status).font(.system(size: 11.5)).foregroundStyle(model.failed ? .orange : .white.opacity(0.65)).lineLimit(2).help(status)
                    Spacer(minLength: 0)
                    iconButton(settingUp ? "gearshape.fill" : "gearshape", "Language, model and typing") { settingUp.toggle() }.foregroundStyle(.secondary)
                }
            }
        }
        .controlSize(.small)
        .onChange(of: model.ready, initial: true) { preferences.applyShortcut() }
    }

    private var status: String {
        if let message = model.message { return message }
        if preferences.dictationShortcutRefused { return "⌃⌥D is taken, so start from here" }
        if !model.ready || !preferences.dictationShortcut { return "The audio never leaves this Mac" }
        return "⌃⌥D starts and stops it in any app. The audio never leaves this Mac"
    }

    private var microphone: some View {
        Button { if model.step == .writing { model.cancel() } else { model.toggle() } } label: {
            VStack(spacing: 6) {
                if model.step == .writing { ProgressView() } else {
                    Image(systemName: model.recording ? "stop.fill" : "mic.fill").font(.system(size: 26, weight: .medium)).frame(height: 32)
                }
                Group {
                    if model.step == .recording, let started = model.started { Text(started, style: .timer).monospacedDigit() } else {
                        Text(model.step == .writing ? "Writing… Stop" : model.step == .starting ? "Starting…" : "Dictate")
                    }
                }
                .font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(model.recording ? .red : .white)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.ready && model.step == .idle)
        .opacity(model.ready || model.step != .idle ? 1 : 0.45)
        .accessibilityLabel(model.recording ? "Stop and write it down" : model.step == .writing ? "Stop writing it down" : "Dictate")
    }

    @ViewBuilder private var result: some View {
        TextEditor(text: $model.text).font(.system(size: 14)).scrollContentBackground(.hidden)
            .padding(6).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if model.text.isEmpty { Text("What you say shows up here").font(.callout).foregroundStyle(.secondary).allowsHitTesting(false) }
            }
            .accessibilityLabel("What you said")
        if !model.text.isEmpty {
            HStack(spacing: 8) {
                Button("Copy") { model.copy() }
                Button("Save as note") {
                    saving = true
                    Task { await model.saveNote(); saving = false }
                }
                .disabled(saving)
                Button("Clear") { model.text = "" }
            }
        }
    }

    private var missingWhisper: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dictation uses whisper.cpp, which runs on this Mac.").font(.callout)
            InstallButton(package: "whisper-cpp")
        }
    }

    private var missingModel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress = model.progress {
                ProgressView(value: min(progress, 1)) { Text("Downloading the speech model, \(Int(min(progress, 1) * 100))%").font(.callout) }
                Button("Cancel") { model.cancelDownload() }
            } else {
                Text("It needs a speech model, once.").font(.callout)
                Button("Download \(model.model.title) (\(model.model.size))") { model.downloadModel() }
                if let error = model.downloadError { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2) }
            }
        }
    }

    @ViewBuilder private var options: some View {
        Picker("Language", selection: $model.language) { ForEach(Dictation.languages, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.segmented)
        HStack(spacing: 8) {
            Picker("Model", selection: $model.modelID) { ForEach(Dictation.models) { Text("\($0.title), \($0.size)").tag($0.id) } }.pickerStyle(.segmented)
                .help("Small understands more and takes longer")
            if model.hasModel { iconButton("trash", "Delete this model") { model.deleteModel() }.foregroundStyle(.secondary) }
        }
        .disabled(model.progress != nil || model.step != .idle)
        HStack(spacing: 16) {
            Toggle("Type it where the cursor is", isOn: Binding(get: { model.typesAtCursor }, set: { model.setTypesAtCursor($0) }))
                .help("Only into the text field where you started, and never into a password. Otherwise it is copied.")
            Toggle("⌃⌥D", isOn: $preferences.dictationShortcut)
                .help("Starts and stops dictation in any app. Turn it off if another app, such as Rectangle, uses these keys.")
        }
    }
}

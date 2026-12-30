import AppKit
import Testing
@testable import NotchKit

/// A recording as the Mac writes it, with padding before the sound.
private func wav(_ bytes: Int, _ sample: Int16) -> Data {
    var data = Data("RIFF".utf8)
    func append(_ count: Int) { withUnsafeBytes(of: UInt32(count).littleEndian) { data.append(contentsOf: $0) } }
    append(0)
    data.append(contentsOf: "WAVEfmt ".utf8)
    append(16)
    data.append(Data(count: 16))
    data.append(contentsOf: "FLLR".utf8)
    append(4008)
    data.append(Data(repeating: 9, count: 4008))
    data.append(contentsOf: "data".utf8)
    append(bytes)
    for _ in 0..<bytes / 2 { withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) } }
    return data
}

@Test func silenceAndStrayClicksArentTranscribed() {
    #expect(Dictation.listen(Data()) == .tooShort && Dictation.listen(wav(8000, 5000)) == .tooShort)
    #expect(Dictation.listen(wav(32000, 3)) == .silent && Dictation.listen(wav(32000, .min)) == .fine && Dictation.listen(wav(32000, 101)) == .fine)
    #expect(Dictation.listen(Data("RIFF".utf8)) == .tooShort)
}

@Test func whisperOutputIsCleaned() {
    #expect(Dictation.clean("Hola,  Juan.\r\n [Música]\n¿Vienes (o no)?\n\n") == "Hola, Juan. ¿Vienes (o no)?")
    #expect(Dictation.clean("[BLANK_AUDIO]\n(applause)\n*laughs*\n♪ ♪\n[Música].") == "")
    #expect(Dictation.clean("(yes) and (no)\n[1] is a citation") == "(yes) and (no) [1] is a citation")
}

@Test func dictationIsOnlyTypedWhereItStarted() {
    #expect(Dictation.whyNotType(password: false, text: true, sameField: true) == nil)
    #expect(Dictation.whyNotType(password: true, text: true, sameField: true) != nil)
    #expect(Dictation.whyNotType(password: false, text: false, sameField: true) != nil)
    #expect(Dictation.whyNotType(password: false, text: true, sameField: false) != nil)
}

@Test func dictationModels() {
    #expect(Dictation.models.map(\.size) == ["148 MB", "488 MB"] && Dictation.models.allSatisfy { $0.sha256.count == 64 })
    #expect(Dictation.models[0].url.lastPathComponent == "ggml-base.bin" && [0, 65.9, 300].map(Dictation.time) == ["0:00", "1:05", "5:00"])
}

private let onNetwork = ProcessInfo.processInfo.environment["NOTCHKIT_NETWORK_TESTS"] != nil

/// The Mac's own voice, written down by whisper.cpp with the model the app downloads (148 MB, kept). Needs `brew install whisper-cpp`.
@MainActor @Test(.enabled(if: onNetwork)) func aVoiceIsWrittenDown() async throws {
    let model = DictationModel.shared
    if !model.hasModel {
        model.downloadModel()
        while model.progress != nil { try await Task.sleep(for: .milliseconds(200)) }
    }
    #expect(model.downloadError == nil && model.hasModel)
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: wav) }
    let said = await runTool(URL(fileURLWithPath: "/usr/bin/say"), ["-o", wav.path, "--data-format=LEI16@16000", "The essay is due on Monday morning."])
    let sound = Dictation.listen(try Data(contentsOf: wav))
    #expect(said.status == 0 && sound == .fine)
    let whisper = try #require(Tool.find("whisper-cli")), file = DictationModel.models.appendingPathComponent(model.model.file)
    let result = await runTool(whisper, Dictation.arguments(wav: wav, model: file, language: "auto"))
    #expect(Dictation.clean(result.output).lowercased().contains("monday morning"), "\(result)")
}

/// Types into TextEdit for real, so it only runs where nobody is using the Mac and the terminal has the Accessibility permission.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] != nil && onNetwork && AXIsProcessTrusted())) func dictationIsTypedIntoAnotherApp() async throws {
    func open(_ name: String) async throws -> Cursor {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data().write(to: file)
        _ = await runTool(URL(fileURLWithPath: "/usr/bin/open"), ["-e", file.path])
        // The first one also has to start TextEdit.
        for _ in 0..<20 where Cursor.now()?.text != true { try await Task.sleep(for: .seconds(1)) }
        try await Task.sleep(for: .seconds(2))
        return try #require(Cursor.now(), "In front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nobody")")
    }
    func value(_ cursor: Cursor) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(cursor.element, kAXValueAttribute as CFString, &value)
        return value as? String
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString("mine", forType: .string)
    let first = try await open("one.txt")
    #expect(first.text && !first.password)
    let text = "¿Mañana hay examen? Sí, a las 7:30 — trae lápiz."
    let problem = await DictationModel.type(text, from: first)
    try await Task.sleep(for: .seconds(1))
    #expect(problem == nil && value(first) == text)
    #expect(NSPasteboard.general.string(forType: .string) == "mine")
    // The cursor went to another document meanwhile.
    let second = try await open("two.txt")
    let refused = await DictationModel.type("no", from: first)
    #expect(refused != nil && value(second) == "")
}

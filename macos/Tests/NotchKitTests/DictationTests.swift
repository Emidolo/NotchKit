import Foundation
import Testing
@testable import NotchKit

/// A recording as the Mac writes it, with padding before the sound.
private func wav(_ bytes: Int, _ sample: Int16) -> Data {
    func length(_ count: Int) -> Data { withUnsafeBytes(of: UInt32(count).littleEndian) { Data($0) } }
    var data = Data("RIFF".utf8) + length(0) + Data("WAVEfmt ".utf8) + length(16) + Data(count: 16) + Data("FLLR".utf8) + length(4008) + Data(repeating: 9, count: 4008)
    data += Data("data".utf8) + length(bytes)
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
    #expect(said.status == 0 && Dictation.listen(try Data(contentsOf: wav)) == .fine)
    let whisper = try #require(Tool.find("whisper-cli")), file = DictationModel.models.appendingPathComponent(model.model.file)
    let result = await runTool(whisper, Dictation.arguments(wav: wav, model: file, language: "auto"))
    #expect(Dictation.clean(result.output).lowercased().contains("monday morning"), "\(result)")
}

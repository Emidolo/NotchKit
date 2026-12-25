import Foundation

// Pure logic, free of AppKit, so it can be tested. The Windows app has the same rules in DictationCore.cs.

enum Dictation {
    static let limit: TimeInterval = 300

    /// A whisper.cpp speech model. The hash is Hugging Face's own (Git LFS) for the pinned revision.
    struct Model: Equatable, Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let sha256: String
        var file: String { "ggml-\(id).bin" }
        var size: String { "\(Int((Double(bytes) / 1e6).rounded())) MB" }
        var url: URL { URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/\(file)")! }
    }
    static let models = [
        Model(id: "base", title: "Base", bytes: 147_951_465, sha256: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"),
        Model(id: "small", title: "Small", bytes: 487_601_967, sha256: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"),
    ]
    static let languages = [("Auto", "auto"), ("Español", "es"), ("English", "en")]

    /// For whisper.cpp's `whisper-cli`: only the text, on stdout.
    static func arguments(wav: URL, model: URL, language: String) -> [String] {
        ["--model", model.path, "--language", language, "--no-timestamps", "--no-prints", "--file", wav.path]
    }

    enum Sound: Equatable { case tooShort, silent, fine }

    /// Checks the 16 kHz mono 16-bit recording first: from silence or a stray click, whisper makes words up.
    static func listen(_ wav: Data) -> Sound {
        let bytes = [UInt8](wav)
        // Chunks of a name, a length and the content; the Mac puts padding before the sound.
        var at = 12
        while at + 8 <= bytes.count {
            let length = (0..<4).reduce(0) { $0 | Int(bytes[at + 4 + $1]) << (8 * $1) }
            guard bytes[at..<at + 4].elementsEqual("data".utf8) else { at += 8 + length + length % 2; continue }
            let start = at + 8, end = min(bytes.count, start + length)
            guard end - start >= 16_000 else { return .tooShort }
            let loud = stride(from: start, to: end - 1, by: 2).contains { abs(Int(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8))) > 100 }
            return loud ? .fine : .silent
        }
        return .tooShort
    }

    /// Whisper prints one segment per line, and describes sounds that aren't speech: [Música], (applause), *laughs*, ♪.
    static func clean(_ output: String) -> String {
        output.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty && $0.range(of: #"^(\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|[♪♫ ]+)\.?$"#, options: .regularExpression) == nil }
            .joined(separator: " ")
    }

    /// Why the text must not be typed, given what is known of the cursor now; nil when it may be.
    static func whyNotType(password: Bool, text: Bool, sameField: Bool) -> String? {
        if password { return "that is a password field" }
        if !text { return "it isn’t clear where the cursor is" }
        return sameField ? nil : "the cursor is somewhere else now"
    }

    static func time(_ seconds: TimeInterval) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

import Foundation
import Testing
@testable import NotchKit

@Test func cleansUpTheLyricsQuery() {
    #expect(Lyrics.query(title: "Song (feat. X) [Live]", artist: "A, B") == "Song A")
    #expect(Lyrics.query(title: "Song - Remastered 2011", artist: "A") == "Song A")
    #expect(Lyrics.query(title: "(What)", artist: "A") == "(What) A")
    #expect(Lyrics.url(title: "A+B", artist: "C").absoluteString.hasSuffix("q=A%2BB%20C"))
}

@Test func picksCoverColors() {
    func cover(_ parts: (r: UInt8, g: UInt8, b: UInt8, count: Int)...) -> [UInt8] {
        parts.flatMap { part in (0..<part.count).flatMap { _ in [part.r, part.g, part.b, 255] } }
    }
    let red = RGB(r: 170, g: 0, b: 0), blue = RGB(r: 0, g: 0, b: 170)
    #expect(CoverColors.pick(cover((255, 0, 0, 60), (0, 0, 255, 30), (255, 255, 255, 200))) == [red, blue])
    #expect(CoverColors.pick(cover((100, 0, 0, 1))) == [red, red])
    #expect(CoverColors.pick(cover((255, 255, 255, 60), (0, 0, 0, 60))) == [CoverColors.grey, CoverColors.grey])
    #expect(CoverColors.pick([]) == [CoverColors.grey, CoverColors.grey])
}

@Test func readsTimedLyrics() {
    let lines = Lyrics.parse("[ar:x]\n[00:10.50] one\n[01:00.00][00:20] two\n[00:15.00]\n")
    #expect(lines == [LyricLine(time: 10.5, text: "one"), LyricLine(time: 15, text: "♪"),
                      LyricLine(time: 20, text: "two"), LyricLine(time: 60, text: "two")])
    #expect(Lyrics.index(lines, at: 0) == nil)
    #expect(Lyrics.index(lines, at: 10.5) == 0)
    #expect(Lyrics.index(lines, at: 999) == 3)
}

@Test func picksTheClosestLyrics() {
    let found = Data(#"[{"duration":100,"plainLyrics":"p"},{"duration":130,"syncedLyrics":"[00:01.00] far"},{"duration":102,"syncedLyrics":"[00:01.00] near"}]"#.utf8)
    #expect(Lyrics.pick(found, duration: 100) == SongLyrics(lines: [LyricLine(time: 1, text: "near")], synced: true))
    #expect(Lyrics.pick(found, duration: 131)?.lines.first?.text == "far")
    // The wrong length loses its timing.
    #expect(Lyrics.pick(Data(#"[{"duration":130,"syncedLyrics":"[00:01.00] far"}]"#.utf8), duration: 100)
        == SongLyrics(lines: [LyricLine(time: 0, text: "far")], synced: false))
    #expect(Lyrics.pick(Data("[]".utf8), duration: 1) == nil)
    #expect(Lyrics.pick(Data("<html>".utf8), duration: 1) == nil)
}

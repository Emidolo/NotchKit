import CoreAudio
import Foundation
import Testing
@testable import NotchKit

@Test func batterySpeaksUpOnlyWhenItMatters() {
    func title(_ old: (Bool, Int?), _ new: (Bool, Int?)) -> String? {
        Notice.battery(from: (onAC: old.0, battery: old.1), to: (onAC: new.0, battery: new.1))?.title
    }
    #expect(title((false, 50), (true, 50)) == "Plugged in")
    #expect(title((true, 50), (true, 51)) == nil)
    #expect(title((true, 50), (false, 50)) == nil)
    #expect(title((false, 21), (false, 20)) == "Battery low")
    #expect(title((false, 20), (false, 19)) == nil)
    #expect(title((false, 11), (false, 9)) == "Battery low")
    // A Mac mini has no battery to talk about.
    #expect(title((false, nil), (true, nil)) == nil)
}

@Test func soundSpeaksUpForWhatYouConnect() {
    func icon(_ name: String, _ transport: UInt32, wired: Bool = false) -> String? {
        Notice.sound(name, transport: transport, wiredHeadphones: wired)?.icon
    }
    #expect(icon("Ana’s AirPods Pro", kAudioDeviceTransportTypeBluetooth) == "airpodspro")
    #expect(icon("WH-1000XM5", kAudioDeviceTransportTypeBluetooth) == "headphones")
    #expect(icon("External Headphones", kAudioDeviceTransportTypeBuiltIn, wired: true) == "headphones")
    #expect(icon("MacBook Air Speakers", kAudioDeviceTransportTypeBuiltIn) == nil)
    #expect(icon("Loopback", kAudioDeviceTransportTypeVirtual) == nil)
}

@Test func convertingEndsInOneLine() {
    let a = URL(fileURLWithPath: "/tmp/a.png"), b = URL(fileURLWithPath: "/tmp/b.png")
    #expect(Notice.converted([a], failed: 0)?.detail == "a.png")
    #expect(Notice.converted([a, b], failed: 0)?.detail == "2 files")
    #expect(Notice.converted([a], failed: 1)?.title == "Couldn’t convert")
    #expect(Notice.converted([], failed: 0) == nil)
}

@Test func noticesHangUnderTheCameraOrStandAlone() {
    #expect(NotchGeometry.noticeSize(closed: CGSize(width: 208, height: 37), underCamera: true) == CGSize(width: 320, height: 77))
    #expect(NotchGeometry.noticeSize(closed: CGSize(width: 336, height: 37), underCamera: true).width == 336)
    #expect(NotchGeometry.noticeSize(closed: .zero, underCamera: false) == CGSize(width: 320, height: 40))
}

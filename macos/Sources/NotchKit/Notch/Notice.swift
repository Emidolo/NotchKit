import CoreAudio
import IOKit.ps
import SwiftUI

/// Something that just happened, said in one line by the closed notch.
struct Notice: Equatable {
    let icon: String
    let title: String
    var detail = ""
    /// The song's cover goes in place of the icon.
    var showsCover = false
    /// Where the notch opens if the cursor comes over: a widget's id, or nil for wherever it was.
    var page: String?

    static func song(_ title: String, by artist: String) -> Notice {
        Notice(icon: "music.note", title: title, detail: artist, showsCover: true)
    }

    /// Plugging in, and running low: once at 20% and once more at 10%.
    static func battery(from old: (onAC: Bool, battery: Int?), to new: (onAC: Bool, battery: Int?)) -> Notice? {
        guard let level = new.battery else { return nil }
        if new.onAC { return old.onAC ? nil : Notice(icon: "bolt.fill", title: "Plugged in", detail: "\(level)%") }
        guard let before = old.battery, [20, 10].contains(where: { before > $0 && level <= $0 }) else { return nil }
        return Notice(icon: "battery.25percent", title: "Battery low", detail: "\(level)%")
    }

    /// Sound moved to something you put on or connected. Going back to the Mac's own speakers says nothing.
    static func sound(_ name: String, transport: UInt32, wiredHeadphones: Bool) -> Notice? {
        let connected = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB,
                         kAudioDeviceTransportTypeAirPlay].contains(transport)
        guard !name.isEmpty, connected || wiredHeadphones else { return nil }
        let lower = name.lowercased()
        let icon = if lower.contains("airpods max") { "airpodsmax" } else if lower.contains("airpods pro") { "airpodspro" }
            else if lower.contains("airpods") { "airpods" } else if transport == kAudioDeviceTransportTypeAirPlay { "airplayaudio" } else { "headphones" }
        return Notice(icon: icon, title: name, detail: "Connected")
    }

    static func converted(_ outputs: Set<URL>, failed: Int) -> Notice? {
        guard failed > 0 || !outputs.isEmpty else { return nil }
        let what = failed > 0 ? (failed == 1 ? "1 file" : "\(failed) files") : outputs.count == 1 ? outputs.first!.lastPathComponent : "\(outputs.count) files"
        return Notice(icon: failed > 0 ? "exclamationmark.triangle.fill" : "checkmark", title: failed > 0 ? "Couldn’t convert" : "Converted",
                      detail: what, page: "converter")
    }
}

/// Where notices go, and the watchers for those no widget sends.
@MainActor
enum Notices {
    /// The notch, once the app runs. Tests leave it empty, so they never draw on the screen.
    static var show: ((Notice) -> Void)?

    static func post(_ notice: Notice?) {
        if let notice { show?(notice) }
    }

    private static var power = powerState()
    private static var output = AudioDeviceID(0)
    private static var defaultOutput = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    static func start() {
        show = { NotchController.shared.announce($0) }
        // Reading the player takes a permission, which should be asked for in the open notch. Once it is given, songs are heard from launch.
        if UserDefaults.standard.bool(forKey: "playerAnswered") { _ = MusicModel.shared }
        power = powerState()
        let source = IOPSNotificationCreateRunLoopSource({ _ in Task { @MainActor in Notices.powerChanged() } }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        output = currentOutput()
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultOutput, .main) { _, _ in
            MainActor.assumeIsolated { Notices.outputChanged() }
        }
    }

    private static func powerChanged() {
        let now = powerState()
        post(Notice.battery(from: power, to: now))
        power = now
    }

    private static func outputChanged() {
        let device = currentOutput()
        guard device != output else { return }
        output = device
        post(sound(of: device))
    }

    private static func currentOutput() -> AudioDeviceID {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, 0) ?? 0
    }

    static func sound(of device: AudioDeviceID) -> Notice? {
        let transport: UInt32 = read(device, kAudioDevicePropertyTransportType, 0) ?? 0
        let source: UInt32 = read(device, kAudioDevicePropertyDataSource, 0, scope: kAudioObjectPropertyScopeOutput) ?? 0
        let name: CFString = read(device, kAudioObjectPropertyName, "" as CFString) ?? "" as CFString
        // 'hdpn': what built-in outputs call the headphone jack, whatever the system's language.
        return Notice.sound(name as String, transport: transport, wiredHeadphones: source == 0x6864_706E)
    }

    private static func read<T>(_ object: AudioObjectID, _ property: AudioObjectPropertySelector, _ initial: T,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: property, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value = initial, size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) } == noErr ? value : nil
    }
}

struct NoticeView: View {
    let notice: Notice
    private let music = MusicModel.shared

    var body: some View {
        HStack(spacing: 10) {
            if notice.showsCover, let cover = music.artwork {
                Image(nsImage: cover).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 24, height: 24).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: notice.icon).font(.system(size: 14, weight: .semibold)).frame(width: 24, height: 24)
            }
            Text(notice.title).font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
            Text(notice.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).truncationMode(.middle)
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: NotchGeometry.noticeHeight)
        .accessibilityElement(children: .combine)
    }
}

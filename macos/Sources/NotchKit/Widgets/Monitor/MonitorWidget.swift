import AppKit
import SwiftUI

@MainActor extension Widget {
    static let monitor = Widget(id: "monitor", title: "Monitor", icon: "waveform.path.ecg", needs: "Needs a Vigía server", indicator: {
        let model = MonitorModel.shared
        guard model.available else { return nil }
        let down = model.state.last?.down.count ?? 0
        guard model.state.silent || down > 0 else { return nil }
        return AnyView(HStack(spacing: 3) {
            Image(systemName: "exclamationmark.triangle.fill")
            if !model.state.silent { Text("\(down)") }
        }
        .font(.system(size: 10, weight: .semibold)).foregroundStyle(model.state.silent ? .gray : .red)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.state.silent ? "Vigía isn’t answering" : model.state.last?.headline ?? ""))
    }) {
        AnyView(MonitorView())
    }
}

/// Follows a Vigía server, the self-hosted monitor, and says when something goes down.
@MainActor @Observable
final class MonitorModel {
    static let shared = MonitorModel()

    /// Empty for the default one.
    private(set) var saved = UserDefaults.standard.string(forKey: "monitorAddress") ?? ""
    var address: String { MonitorState.address(saved) ?? MonitorState.defaultAddress }
    var notices = UserDefaults.standard.object(forKey: "monitorNotices") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notices, forKey: "monitorNotices") }
    }

    private(set) var state = MonitorState()
    private(set) var answered: Date?
    /// Why the last poll failed, when there is something to do about it.
    private(set) var advice: String?
    /// Every monitor, read only while the page is on show.
    private(set) var rows: [MonitorRow]?
    private(set) var checking = false
    /// Vigía was found or an address was set. Until then the widget stays out of the way.
    var available: Bool { state.last != nil || !saved.isEmpty }

    @ObservationIgnored private var watching = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    func start() { refresh() }

    /// The page came on show or went away.
    func watch(_ on: Bool) {
        watching = on
        if on { refresh() }
    }

    /// Empty goes back to the default address. False when the text isn't one.
    func setAddress(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let address = text.isEmpty ? "" : MonitorState.address(text) else { return false }
        guard address != saved, address != self.address || !saved.isEmpty else { return true }
        saved = address
        UserDefaults.standard.set(address, forKey: "monitorAddress")
        (state, rows, answered, advice) = (MonitorState(), nil, nil, nil)
        refresh()
        return true
    }

    /// Asks now, and then every so often. A poll under way may be for another address, so it is dropped.
    func refresh() {
        loop?.cancel()
        loop = Task {
            while !Task.isCancelled {
                checking = true
                await poll()
                guard !Task.isCancelled else { return }
                checking = false
                try? await Task.sleep(for: .seconds(MonitorState.pollDelay(available: available, failures: state.failures)))
            }
        }
    }

    private func poll() async {
        let address = address, list = watching
        let (data, problem) = await Self.get(address + "/api/summary")
        let summary = MonitorSummary.parse(data)
        let all = summary != nil && list ? MonitorRow.parse(await Self.get(address + "/api/monitors").data) : nil
        guard !Task.isCancelled else { return }
        let news = state.apply(summary)
        advice = summary != nil ? nil : problem ?? "Something answers there, but it isn’t Vigía."
        guard summary != nil else { return }
        answered = Date()
        if list { rows = all }
        guard let first = news.first, notices, !WidgetStore.shared.schoolMode else { return }
        Notices.post(news.count == 1 ? Notice(icon: "exclamationmark.triangle.fill", title: "\(first.name) is down", detail: first.message ?? "", page: Widget.monitor.id)
            : Notice(icon: "exclamationmark.triangle.fill", title: "\(news.count) went down", detail: news.map(\.name).joined(separator: ", "), page: Widget.monitor.id))
    }

    private static func get(_ address: String) async -> (data: Data?, problem: String?) {
        guard let url = URL(string: address) else { return (nil, "That address can’t be used.") }
        do {
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return status == 200 ? (data, nil) : (nil, "It answered with status \(status).")
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            return (nil, "macOS only allows http:// inside your own network. Use an https:// address.")
        } catch {
            return (nil, "Nothing answers at \(address).")
        }
    }

    /// Its line on Home.
    var phrase: String {
        guard available else { return "See if your sites are up" }
        return state.failures > 0 ? "Vigía isn’t answering" : state.last?.headline ?? "Checking your sites…"
    }
}

struct MonitorView: View {
    private let model = MonitorModel.shared
    @State private var settingUp = false
    @State private var draft = MonitorModel.shared.address
    @State private var wrong = false

    var body: some View {
        let last = model.state.last, failing = model.state.failures > 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(failing ? "Vigía isn’t answering" : last?.headline ?? "Checking…").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(failing ? .orange : last?.down.isEmpty == false ? .red : (last?.unknown ?? 0) > 0 ? .yellow : .white)
                Spacer(minLength: 0)
                if last != nil { Button("Open Vigía") { URL(string: model.address).map { _ = NSWorkspace.shared.open($0) } } }
                iconButton("arrow.clockwise", "Check now") { model.refresh() }.disabled(model.checking)
                iconButton(settingUp ? "gearshape.fill" : "gearshape", "Address and notices") { settingUp.toggle() }.foregroundStyle(.secondary)
            }
            if settingUp || (last == nil && failing) { setup }
            if failing { note([model.advice, model.answered.map { "Last answer at \($0.formatted(date: .omitted, time: .shortened))." }].compactMap { $0 }.joined(separator: " ")) }
            if let last {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(last.down) { row($0) }
                        if let rows = model.rows {
                            let down = Set(last.down.map(\.id)), rest = rows.filter { !down.contains($0.id) }
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 4) {
                                ForEach(rest.filter(\.enabled) + rest.filter { !$0.enabled }) { cell($0) }
                            }
                        } else if !failing {
                            note(model.checking ? "Loading the rest…" : "Couldn’t load the rest.")
                        }
                    }
                }
                // What was last seen stays, faded, so it isn't taken for the present.
                .opacity(failing ? 0.5 : 1)
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .onAppear { model.watch(true) }
        .onDisappear { model.watch(false) }
    }

    @ViewBuilder private var setup: some View {
        HStack(spacing: 8) {
            TextField("Address of Vigía", text: $draft, prompt: Text(MonitorState.defaultAddress)).textFieldStyle(.roundedBorder).onSubmit(connect)
            Button("Connect", action: connect)
            Toggle("Notices", isOn: Binding(get: { model.notices }, set: { model.notices = $0 })).fixedSize().help("Say it when something goes down")
        }
        if wrong { note("Use an address that starts with http:// or https://.") }
    }

    private func connect() {
        wrong = !model.setAddress(draft)
        if !wrong { model.refresh() }
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private func row(_ down: MonitorSummary.Down) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 7, height: 7)
                Text(down.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(down.since.map { "down for \(MonitorState.duration(Date().timeIntervalSince1970 * 1000 - $0))" } ?? "down").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            }
            if let message = down.message, !message.isEmpty { Text(message).font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 15) }
        }
        .accessibilityElement(children: .combine)
    }

    private func cell(_ row: MonitorRow) -> some View {
        let color: Color = !row.enabled ? .white.opacity(0.3) : row.stale == true ? .yellow : row.status == "up" ? .green : row.status == "down" ? .red : .gray
        let details = ["\(row.name): \(row.word)", row.message ?? "", row.lastMs.map { "\(Int($0)) ms" } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(row.name).font(.system(size: 12))
            Spacer(minLength: 0)
            Text(row.enabled && row.stale != true ? row.message.flatMap { $0.isEmpty ? nil : $0 } ?? row.word : row.word).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .lineLimit(1).frame(height: 18).contentShape(Rectangle())
        .help(details)
        .accessibilityElement(children: .ignore).accessibilityLabel(details)
    }
}

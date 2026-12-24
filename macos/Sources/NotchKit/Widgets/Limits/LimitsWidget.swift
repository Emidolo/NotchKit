import SwiftUI

@MainActor extension Widget {
    static let limits = Widget(id: "limits", title: "Limits", icon: "gauge.with.dots.needle.33percent", needs: "Needs Claude Code or Codex") { AnyView(LimitsView()) }
}

/// How much of the Claude and Codex subscriptions is used up. Each CLI is asked for its own numbers, so NotchKit
/// never reads their logins, and asking uses none of the limits.
@MainActor @Observable
final class LimitsModel {
    static let shared = LimitsModel()

    private(set) var claude = LimitsAnswer()
    private(set) var codex = LimitsAnswer()
    private(set) var isRunning = false
    private(set) var updated: Date?

    /// Starts a check that outlives the view, so closing the notch doesn't cut it short.
    func refresh() {
        guard !isRunning else { return }
        isRunning = true
        Task {
            async let claude = askClaude()
            async let codex = askCodex()
            let answers = await (claude, codex)
            self.claude = merge(answers.0, into: self.claude)
            self.codex = merge(answers.1, into: self.codex)
            updated = Date()
            isRunning = false
        }
    }

    /// Runs while the numbers are on show: checks at once (at most once a minute), then every minute until cancelled.
    func watch() async {
        while !Task.isCancelled {
            let age = updated.map { -$0.timeIntervalSinceNow } ?? .infinity
            if age >= 60 { refresh() }
            try? await Task.sleep(for: .seconds(age >= 60 ? 60 : 60 - age))
        }
    }

    /// The last good numbers stay on show when a later check fails.
    private func merge(_ answer: LimitsAnswer, into old: LimitsAnswer) -> LimitsAnswer {
        answer.error == nil ? answer : LimitsAnswer(limits: old.limits, error: answer.error, outdated: answer.outdated)
    }

    private func askClaude() async -> LimitsAnswer {
        if claude.outdated { return claude }
        guard let tool = Tool.find("claude") else { return LimitsAnswer(error: "Claude Code isn't installed.") }
        let result = await withTimeout { await runTool(tool, LimitsAPI.claudeArguments) }
        return LimitsAPI.claude(result.output) ?? LimitsAnswer(error: Tool.lastError(result, fallback: "Claude Code didn't answer."))
    }

    private func askCodex() async -> LimitsAnswer {
        guard let tool = Tool.find("codex") else { return LimitsAnswer(error: "Codex isn't installed.") }
        let result = await withTimeout {
            await runTool(tool, ["app-server"], input: LimitsAPI.codexRequest, answered: { LimitsAPI.codex($0) != nil })
        }
        return result.output.components(separatedBy: "\n").compactMap { LimitsAPI.codex($0) }.first
            ?? LimitsAnswer(error: Tool.lastError(result, fallback: "Codex didn't answer."))
    }

    /// Cancelling the task terminates the tool.
    private func withTimeout(_ work: @escaping @Sendable () async -> ToolResult) async -> ToolResult {
        let task = Task { await work() }
        let timer = Task {
            try await Task.sleep(for: .seconds(30))
            task.cancel()
        }
        defer { timer.cancel() }
        return await task.value
    }
}

private struct LimitsView: View {
    private let model = LimitsModel.shared

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            column("Claude", model.claude)
            column("Codex", model.codex)
        }
        .overlay(alignment: .topTrailing) {
            iconButton("arrow.clockwise", refreshLabel) { model.refresh() }
                .font(.caption).foregroundStyle(.secondary).disabled(model.isRunning)
        }
        .task { await model.watch() }
    }

    private var refreshLabel: String {
        guard let updated = model.updated else { return "Refresh" }
        return "Refresh (updated \(updated.formatted(date: .omitted, time: .shortened)))"
    }

    private func column(_ name: String, _ answer: LimitsAnswer) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text(name).font(.system(size: 15, weight: .semibold))
                ForEach(answer.limits, id: \.name) { row($0) }
                if let error = answer.error {
                    Text(error).font(.caption).foregroundStyle(.orange)
                } else if answer.limits.isEmpty {
                    Text("Checking…").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private func row(_ limit: Limit) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(limit.name).font(.system(size: 13, weight: .medium))
                Spacer()
                Text("\(Int(limit.used.rounded()))% used" + (limit.resets.isEmpty ? "" : " · resets \(limit.resets)"))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            LimitBar(limit: limit)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Fills up as the limit is used, and warns by color near the end.
struct LimitBar: View {
    let limit: Limit

    var body: some View {
        let fraction = min(max(limit.used / 100, 0), 1)
        GeometryReader { space in
            Capsule().fill(.white.opacity(0.2))
            Capsule().fill(fraction >= 0.9 ? .red : fraction >= 0.75 ? .orange : .white).frame(width: space.size.width * fraction)
        }
        .frame(height: 4)
    }
}

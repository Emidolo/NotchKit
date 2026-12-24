import Foundation

/// One usage window of a subscription. `resets` is ready to show, or empty when there's nothing to reset.
struct Limit: Equatable, Sendable {
    let name: String
    let used: Double
    let resets: String
}

struct LimitsAnswer: Equatable, Sendable {
    var limits: [Limit] = []
    var error: String?
    /// This version of the CLI can't be asked without spending tokens, so don't ask again.
    var outdated = false
    /// The one for Home: the session, or the window closest to running out where there is none.
    var main: Limit? { limits.first { $0.name == "Session" } ?? limits.max { $0.used < $1.used } }
}

/// What the claude and codex command-line tools are asked, and how their answers read.
enum LimitsAPI {
    /// `/usage` is answered by Claude Code itself, without a model call. Hooks and MCP servers are left out: they would
    /// only slow it down, and the hooks would report a Claude session that isn't one.
    static let claudeArguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence", "--strict-mcp-config",
                                  "--settings", #"{"disableAllHooks":true}"#]

    /// Reads the "Current week (all models): 27% used · … · resets Dec 22, 5am (America/Mexico_City)" lines out of the
    /// JSON result. nil when the output isn't a result at all.
    static func claude(_ output: String) -> LimitsAnswer? {
        guard let json = object(output), let text = json["result"] as? String else { return nil }
        // Turns mean a model answered, which costs usage.
        if let turns = json["num_turns"] as? Int, turns > 0 {
            return LimitsAnswer(error: "Update Claude Code: this version can't report its limits.", outdated: true)
        }
        let lines = text.components(separatedBy: "\n")
        let pattern = #/^Current (session|week)(?: \((.+?)\))?: ([\d.]+)% used(?:.*?resets (.+?)(?: \([^)]*\))?)?\s*$/#
        let limits = lines.compactMap { line -> Limit? in
            guard let match = line.firstMatch(of: pattern), let used = Double(match.output.3) else { return nil }
            let model = match.output.2.map { String($0) } ?? "all models"
            let name = match.output.1 == "session" ? "Session" : model == "all models" ? "Week" : "Week · \(model)"
            return Limit(name: name, used: used, resets: match.output.4.map { String($0) } ?? "")
        }
        if !limits.isEmpty { return LimitsAnswer(limits: limits) }
        // Without limits (signed out, API key) the first line says why.
        let reason = lines[0].trimmingCharacters(in: .whitespaces)
        return LimitsAnswer(error: reason.isEmpty ? "Claude Code reported no limits." : reason)
    }

    /// What `codex app-server` is sent, one JSON-RPC message per line.
    static let codexRequest = [
        #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"notchkit","title":"NotchKit","version":"1"}}}"#,
        #"{"method":"initialized"}"#,
        #"{"id":2,"method":"account/rateLimits/read"}"#,
    ].map { $0 + "\n" }.joined()

    /// nil for every line that isn't the answer to the limits request.
    static func codex(_ line: String) -> LimitsAnswer? {
        guard let message = object(line), message["id"] as? Int == 2 else { return nil }
        if let error = message["error"] as? [String: Any] {
            return LimitsAnswer(error: error["message"] as? String ?? "Codex couldn't read its limits.")
        }
        let result = message["result"] as? [String: Any] ?? [:]
        // One entry per metered model family; older versions send only `rateLimits`.
        let families = (result["rateLimitsByLimitId"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }
            .compactMap { $0.value as? [String: Any] }
        let entries = families.isEmpty ? [result["rateLimits"] as? [String: Any] ?? [:]] : families
        var limits: [Limit] = []
        for entry in entries {
            for key in ["primary", "secondary"] {
                guard let window = entry[key] as? [String: Any], let used = window["usedPercent"] as? Double else { continue }
                var name = windowName(window["windowDurationMins"] as? Int)
                if let model = entry["limitName"] as? String { name += " · \(model)" }
                let resets = window["resetsAt"] as? Double
                limits.append(Limit(name: name, used: used, resets: resets.map { resetTime($0) } ?? ""))
            }
        }
        return limits.isEmpty ? LimitsAnswer(error: "Codex reported no limits.") : LimitsAnswer(limits: limits)
    }

    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    /// Written like Claude's: "Dec 22, 5:30am", in local time.
    private static func resetTime(_ seconds: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, h:mma"
        formatter.amSymbol = "am"
        formatter.pmSymbol = "pm"
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    private static func windowName(_ minutes: Int?) -> String {
        guard let minutes else { return "Limit" }
        if minutes == 300 { return "Session" }
        if minutes == 10080 { return "Week" }
        if minutes >= 1440 { return "\(minutes / 1440) days" }
        return minutes >= 60 ? "\(minutes / 60) hours" : "\(minutes) minutes"
    }
}

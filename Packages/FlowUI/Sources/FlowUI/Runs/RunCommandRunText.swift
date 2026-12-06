// RunCommandRunText — a Run Command step in run history and in the inspector's test result (D-167, ADR 0042 §2):
// the summary line ("ookla_speedtest · exit 0 · 31.2 s"), the "Ran:" line on the Input tab and the stderr tail
// under "Error output". Pure and UIKit-free. The messages by error code are FlowEngine's (`RunCommandFailure`).

import FlowEngine
import Foundation

public enum RunCommandRunText {
    public static let errorOutputTitle = "Error output"

    /// The summary line, or `nil` when no run happened (a refusal before the script started has no duration).
    /// `output` is the emitted event on success; `error` the step error, whose `details` carry the run facts.
    public static func summary(slug: String, output: JSONValue?, error: RunError?) -> String? {
        if let error {
            guard let details = error.details, let duration = details["duration_ms"]?.doubleValue else { return nil }
            let exit = details["exit_code"]?.doubleValue.map { "exit \(Int($0))" } ?? "exit status unknown"
            return "\(slug) · failed · \(exit) · \(seconds(duration))"
        }
        guard let object = output?.objectValue, let duration = object["duration_ms"]?.doubleValue else { return nil }
        let command = object["command"]?.stringValue ?? slug
        let exit = object["exit_code"]?.doubleValue.map { "exit \(Int($0))" } ?? "exit status unknown"
        return "\(command) · \(exit) · \(seconds(duration))"
    }

    /// `31.2 s`, `0.4 s`: seconds with one decimal.
    public static func seconds(_ milliseconds: Double) -> String {
        String(format: "%.1f s", max(0, milliseconds) / 1000)
    }

    /// The stderr tail under its disclosure title.
    public struct ErrorOutput: Sendable, Hashable {
        public var title: String
        public var text: String
    }

    /// The stderr tail and its disclosure title ("Error output", "Error output (last 8 KB)"); `nil` when empty.
    public static func errorOutput(output: JSONValue?, error: RunError?) -> ErrorOutput? {
        let source = error?.details ?? output?.objectValue ?? [:]
        guard let text = source["stderr"]?.stringValue, !text.isEmpty else { return nil }
        let truncated = source["stderr_truncated"]?.boolValue ?? false
        return ErrorOutput(title: truncated ? errorOutputTitle + " (last 8 KB)" : errorOutputTitle, text: text)
    }

    /// The typed values passed, from the emitted event (`params`); `nil` when the step did not run.
    public static func params(output: JSONValue?) -> JSONValue? {
        guard let params = output?.objectValue?["params"], params.objectValue != nil else { return nil }
        return params
    }

    /// "Ran: ookla_speedtest --server-id=1234": the argv the header maps `params` to, joined by spaces, an entry with
    /// a space in single quotes. `nil` without the header (the command left the folder or its header is invalid).
    public static func ranLine(slug: String, params: JSONValue?, spec: CommandSpec?) -> String? {
        guard let spec, let values = params?.objectValue,
              let built = try? CommandArguments.build(spec: spec, values: values) else { return nil }
        return "Ran: " + ([slug] + built.argv).map(quoted).joined(separator: " ")
    }

    static func quoted(_ entry: String) -> String {
        entry.contains(" ") ? "'\(entry)'" : entry
    }
}

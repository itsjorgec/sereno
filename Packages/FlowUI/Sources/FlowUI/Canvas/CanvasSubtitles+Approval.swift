// CanvasSubtitles+Approval — the Approval node's second line (D-142): "<channel> · <wait>, then <outcome>",
// "This Mac · 10 min, then denied", "Home alerts · 2 h, then approved"; a slug no channel on this Mac has leads with
// "Unknown channel" in `warning` (D-93's "Missing device" rule). UIKit-free; the canvas never imports FlowServices,
// so the channel names arrive as ``ApprovalChannelNames`` built by the shell.

import CoreGraphics
import FlowEngine
import Foundation

/// The approval channels on this Mac as node text needs them: name by slug, and whether the list has arrived (an
/// unknown slug is only a warning once it has).
public struct ApprovalChannelNames: Sendable, Hashable {
    private var names: [String: String]
    /// The channel list has been read; before that no slug is called unknown.
    public let isLoaded: Bool

    /// Before the list is read: `mac` reads "This Mac", any other slug as written, no warning.
    public static let notLoaded = ApprovalChannelNames(names: [:], isLoaded: false)

    /// The built-in channel's name when the list does not name it.
    public static let macName = "This Mac"

    /// `channels` as (slug, name) pairs; the list has been read.
    public init(_ channels: [(slug: String, name: String)]) {
        self.init(
            names: Dictionary(channels.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first }),
            isLoaded: true
        )
    }

    private init(names: [String: String], isLoaded: Bool) {
        self.names = names
        self.isLoaded = isLoaded
    }

    /// The channel's name, "This Mac" for `mac`; `nil` for a slug the loaded list does not have (or any other slug
    /// before the list is read).
    public func name(for slug: String) -> String? {
        names[slug] ?? (slug == ApprovalConfig.macChannel ? Self.macName : nil)
    }

    /// Whether `slug` names no channel on this Mac (only once the list is read).
    public func isUnknown(_ slug: String) -> Bool {
        isLoaded && name(for: slug) == nil
    }
}

/// Wait words for node text and VoiceOver (D-142, D-136's words plus days): "30 s", "10 min", "1 h 30 min",
/// "7 d"; spoken "10 minutes". At most two units, largest first.
public enum ApprovalWaitWords {
    public static func short(_ seconds: Double) -> String {
        parts(seconds).map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }

    public static func spoken(_ seconds: Double) -> String {
        let words = ["d": "day", "h": "hour", "min": "minute", "s": "second"]
        return parts(seconds).map { value, unit in
            "\(value) \(words[unit] ?? unit)\(value == 1 ? "" : "s")"
        }.joined(separator: " ")
    }

    private static func parts(_ seconds: Double) -> [(Int, String)] {
        var rest = max(0, Int(seconds.rounded()))
        var result: [(Int, String)] = []
        for (size, unit) in [(86400, "d"), (3600, "h"), (60, "min"), (1, "s")] where rest >= size {
            result.append((rest / size, unit))
            rest %= size
            if result.count == 2 {
                break
            }
        }
        return result.isEmpty ? [(0, "s")] : result
    }
}

extension CanvasSubtitles {
    /// D-142: what leads the line of an Approval that names a channel this Mac does not have.
    public static let unknownChannel = "Unknown channel"

    /// The Approval node's line, fitted by the layer (cut at the end).
    static func approval(
        _ config: [String: JSONValue], channels: ApprovalChannelNames, measure: CanvasTextMeasure
    ) -> CanvasSubtitle {
        var line = approvalLine(config, channels: channels)
        line.isShortened = !measure.fits(line.text)
        return line
    }

    /// The line, its warning and its spoken form: "This Mac · 10 min, then denied" / "asks This Mac, waits 10
    /// minutes, then denied". A templated wait reads "waits {{ … }}" as written.
    static func approvalLine(_ config: [String: JSONValue], channels: ApprovalChannelNames) -> CanvasSubtitle {
        let raw = string(config["channel"]) ?? ApprovalConfig.macChannel
        let slug = raw.allSatisfy(\.isWhitespace) ? ApprovalConfig.macChannel : raw
        let unknown = channels.isUnknown(slug)
        let channel = unknown ? unknownChannel : (channels.name(for: slug) ?? slug)
        let outcome = ApprovalConfig.onTimeout(in: config).rawValue
        let wait: (short: String, spoken: String)
        if let timeout = config["timeout"], !timeout.isNull {
            if let text = timeout.stringValue, Template.containsExpression(text) {
                wait = ("waits " + text, "waits " + text)
            } else if let literal = try? DurationLiteral(timeout) {
                wait = (ApprovalWaitWords.short(literal.seconds), ApprovalWaitWords.spoken(literal.seconds))
            } else {
                wait = (timeout.stringValue ?? "", timeout.stringValue ?? "")
            }
        } else {
            let seconds = ApprovalConfig.defaultTimeoutSeconds
            wait = (ApprovalWaitWords.short(seconds), ApprovalWaitWords.spoken(seconds))
        }
        let text = "\(channel) \u{00B7} \(wait.short), then \(outcome)"
        let asks = unknown ? "asks a channel not on this Mac, \(slug)" : "asks \(channel)"
        let spokenWait = wait.spoken.hasPrefix("waits ") ? wait.spoken : "waits " + wait.spoken
        return CanvasSubtitle(
            text: text, warning: unknown ? .unknownChannel : nil, spoken: "\(asks), \(spokenWait), then \(outcome)"
        )
    }

    private static func string(_ value: JSONValue?) -> String? {
        guard let text = value?.stringValue else { return nil }
        return text
    }
}

// MARK: - Run Command (D-168, D-169)

extension CanvasSubtitles {
    /// The command's header name when Ready, the slug when not ("No script" with none chosen); a command that is
    /// not Ready, or whose params mismatch, draws its word in `warning` and hovers the D-166 sentence.
    static func runCommand(
        _ config: [String: JSONValue], commands: CommandCatalogSnapshot?, measure: CanvasTextMeasure
    ) -> CanvasSubtitle {
        let line = RunCommandForm.nodeLine(config: config, catalog: commands)
        guard let warning = line.warning else {
            return CanvasSubtitle(text: line.text, isShortened: !measure.fits(line.text))
        }
        return CanvasSubtitle(
            text: line.text, fullText: warning, warning: .command(word: line.text, line: warning), isShortened: true,
            spoken: "\(line.text), \(warning)"
        )
    }
}

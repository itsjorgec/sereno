// WebhookListenText — every word of the Webhook trigger's "Test requests" section (D-180, ADR 0046 §4, §5, §8):
// verdict words and lines, stop and refusal lines, the countdown, the canvas footer, sizes and times. Pure, so each
// string is tested; the views only lay them out. Captured content is never logged here or anywhere else.

import FlowEngine
import FlowServices
import Foundation

/// The colour a verdict word or line takes (D-180): `success` "Captured", `accent` "Ran", `warning` "Rate limited",
/// `danger` for every refusal.
enum WebhookListenTone: Sendable, Hashable {
    case success
    case accent
    case warning
    case danger
}

/// Times as the section shows them, in the user's locale and time zone (tests pass fixed ones).
struct WebhookListenTimeStyle: Sendable {
    var locale: Locale = .autoupdatingCurrent
    var timeZone: TimeZone = .autoupdatingCurrent

    private var base: Date.FormatStyle {
        Date.FormatStyle(locale: locale, timeZone: timeZone)
    }

    /// "2:41:07 PM": the list's Time column and the detail line.
    func withSeconds(_ date: Date) -> String {
        date.formatted(base.hour().minute().second())
    }

    /// "2:41 PM": the toast, the SAMPLE EVENT note and the other-paths line.
    func short(_ date: Date) -> String {
        date.formatted(base.hour().minute())
    }

    /// "today at 2:41:07 PM", or "Dec 14 at 2:41:07 PM" for another day.
    func day(_ date: Date, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        let day = calendar.isDate(date, inSameDayAs: now) ? "today" : date.formatted(base.month(.abbreviated).day())
        return "\(day) at \(withSeconds(date))"
    }
}

enum WebhookListenText {
    // MARK: Idle

    static let title = "Test requests"
    static let listen = "Listen"
    static let stop = "Stop"
    static let listenAgain = "Listen again"
    static let clear = "Clear"
    static let extend = "Listen 10 more minutes"
    static let copy = "Copy"
    static let openSettings = "Open Settings \u{203A} Webhook server \u{203A}"
    static let waiting = "Waiting for a request\u{2026}"
    static let waitingHelp = "Each one shows here within a second."
    static let useHelp = "Fills SAMPLE EVENT so later steps can insert these fields."
    static let useLastRun = "Use last run"

    /// The help under Listen; an enabled Flow drops "Nothing runs and" (D-180).
    static func help(flowEnabled: Bool) -> String {
        let nothing = flowEnabled ? "Nothing is saved." : "Nothing runs and nothing is saved."
        return "Send a test from your device and see what arrives. \(nothing) Stops after 10 minutes."
    }

    /// The warning under an enabled Flow's Listen (D-180).
    static let enabledWarning = "This Flow is on: requests you send also run it."

    /// The loopback warning while listening (D-180).
    static let loopbackWarning = "Only this Mac can reach this address. A device on your network, like a UniFi "
        + "console, can't until the webhook server listens on your network."

    /// "Send the secret <name> as the X-Sereno-Secret header, or add ?secret= to the address." For a secret Sereno
    /// generated, the line points at the Secret row's Copy instead (ADR 0047, D-180 as amended 2026-12-17).
    static func secretLine(_ name: String?, generated: Bool = false) -> String? {
        if generated {
            return generatedSecretLine
        }
        guard let name else { return nil }
        return "Send the secret \(name) as the X-Sereno-Secret header, or add ?secret= to the address."
    }

    /// The line for a generated secret: it can be copied (Touch ID) but is never shown (ADR 0047).
    static let generatedSecretLine = "Copy the secret above and send it as the X-Sereno-Secret header, or add "
        + "?secret= to the address."

    /// The address a sender posts to: the server's base URL plus the path.
    static func url(port: UInt16, loopbackOnly: Bool, path: String, lanHost: String) -> String {
        let host = loopbackOnly ? "127.0.0.1" : lanHost
        return "http://\(host):\(port)/hooks/\(path)"
    }

    // MARK: Refusals and stops

    /// The `warning` line when Listen armed nothing (ADR 0046 §3).
    static func refusal(_ problem: WebhookListenProblem) -> String {
        switch problem {
        case .notRunning:
            "Sereno's runtime isn't running, so nothing can listen."
        case .invalidConfig:
            "Fix this trigger's Path and Methods first."
        case let .pathTaken(path, _, name):
            "\u{201C}\(name)\u{201D} uses /hooks/\(path). Change this Path or turn that Flow off."
        case let .secretStoreFailed(credential):
            "Sereno couldn't read or create the secret \(credential)."
        }
    }

    /// "Open “<Flow>” ›" under a path another Flow owns.
    static func openFlow(_ name: String) -> String {
        "Open \u{201C}\(name)\u{201D} \u{203A}"
    }

    /// "3 requests", "1 request".
    static func requests(_ count: Int) -> String {
        count == 1 ? "1 request" : "\(count) requests"
    }

    /// The stopped row's words and whether they are a `warning` line (D-180).
    static func stopped(_ reason: WebhookListenStop, count: Int) -> (text: String, isWarning: Bool) {
        switch reason {
        case .expired:
            ("Stopped after 10 minutes \u{00B7} \(requests(count))", false)
        case .byUser, .flowDeleted:
            ("Stopped \u{00B7} \(requests(count))", false)
        case .runtimeStopped:
            ("Stopped: Sereno's runtime stopped \u{00B7} \(requests(count))", true)
        case let .problem(.pathTaken(path, _, name)):
            ("Stopped: \u{201C}\(name)\u{201D} was turned on and uses /hooks/\(path).", true)
        case let .problem(problem):
            ("Stopped: \(refusal(problem))", true)
        }
    }

    // MARK: Listening

    /// "9:48 left": minutes and seconds until the session stops by itself.
    static func countdown(until expiresAt: Date, now: Date) -> String {
        let seconds = max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60) + " left"
    }

    /// "Listening · 9:48 left".
    static func listening(until expiresAt: Date, now: Date) -> String {
        "Listening \u{00B7} \(countdown(until: expiresAt, now: now))"
    }

    /// "Listen 10 more minutes" shows in the last minute (D-180).
    static func showsExtend(until expiresAt: Date, now: Date) -> Bool {
        expiresAt.timeIntervalSince(now) <= 60
    }

    /// The trigger node's footer while listening (D-180): "Listening · 6 min left · 4 requests".
    static func canvasFooter(until expiresAt: Date, now: Date, count: Int) -> String {
        let left = ApprovalRunText.timeLeft(until: expiresAt, now: now) ?? "less than 1 min left"
        return "Listening \u{00B7} \(left) \u{00B7} \(requests(count))"
    }

    /// "Also 2 requests to /hooks/unifi_alarm, which nothing uses (last at 2:36 PM)."
    static func otherPaths(_ other: WebhookOtherPaths, time: WebhookListenTimeStyle) -> String {
        let count = other.count == 1 ? "1 request" : "\(other.count) requests"
        return "Also \(count) to \(other.lastPath), which nothing uses (last at \(time.short(other.lastAt)))."
    }

    // MARK: A capture

    // swiftlint:disable cyclomatic_complexity
    /// The Answer column's word (D-180).
    static func word(_ verdict: WebhookCaptureVerdict) -> String {
        switch verdict {
        case .captured: "Captured"
        case .ran: "Ran"
        case .runFailed: "Run failed"
        case .noSecret: "No secret"
        case .wrongSecret: "Wrong secret"
        case .wrongMethod: "Wrong method"
        case .invalidJSON: "Not JSON"
        case .tooLarge: "Too large"
        case .headersTooLarge: "Headers too large"
        case .malformed: "Malformed"
        case .rateLimited: "Rate limited"
        case .secretStoreFailed: "Secret unreadable"
        }
    }

    static func tone(_ verdict: WebhookCaptureVerdict) -> WebhookListenTone {
        switch verdict {
        case .captured: .success
        case .ran: .accent
        case .rateLimited: .warning
        default: .danger
        }
    }

    /// The detail card's verdict line (D-180). A refusal names the answer and the true reason, which only this Mac
    /// sees (ADR 0046 §4); the body the sender got is not described (§10: the status is what counts).
    static func verdictLine(_ capture: WebhookCapture, credential: String?) -> String {
        let answered = "Answered \(capture.status)."
        let name = credential ?? "the trigger's secret"
        switch capture.verdict {
        case .captured:
            return "\(answered) The secret and method match. Nothing ran: the Flow is off."
        case .ran:
            return "\(answered) The Flow ran."
        case .runFailed:
            return "\(answered) The Flow could not run, or its run did not succeed."
        case .noSecret:
            return "\(answered) No secret was sent: no X-Sereno-Secret header and no ?secret=."
        case .wrongSecret:
            let sent = capture.headers[WebhookCaptureFields.secretHeader] != nil
                ? "The X-Sereno-Secret header doesn\u{2019}t match \(name)."
                : "The ?secret= value doesn\u{2019}t match \(name)."
            return "\(answered) \(sent) The sender sees the same answer as for a path that doesn\u{2019}t exist."
        case let .wrongMethod(allowed):
            let list = methodList(allowed)
            return "\(answered) This trigger accepts \(list) only; add \(capture.method) to Methods to accept it."
        case .invalidJSON:
            return "\(answered) The body says application/json but isn\u{2019}t valid JSON."
        case .tooLarge:
            return "\(answered) The body is over 1 MB; Sereno didn\u{2019}t read it."
        case .headersTooLarge:
            return "\(answered) The headers are over 16 KB or 100 fields; Sereno didn\u{2019}t read the body."
        case .malformed:
            return capture.status == 501
                ? "\(answered) The request uses Transfer-Encoding, which Sereno doesn\u{2019}t accept; send a "
                + "Content-Length."
                : "\(answered) Sereno couldn\u{2019}t read the request line, the headers or the framing."
        case .rateLimited:
            return "\(answered) More than 60 requests in a minute from this address."
        case .secretStoreFailed:
            return "\(answered) Sereno couldn\u{2019}t read the secret \(name) from the Keychain."
        }
    }

    // swiftlint:enable cyclomatic_complexity

    /// "POST", "POST and PUT", "GET, POST and PUT".
    static func methodList(_ methods: [HTTPMethod]) -> String {
        let names = methods.map(\.rawValue)
        guard names.count > 1, let last = names.last else { return names.first ?? "no method" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "POST /hooks/unifi-alarm".
    static func requestLine(_ capture: WebhookCapture) -> String {
        "\(capture.method) \(capture.path)"
    }

    /// "From 192.168.1.1 · 1.1 KB · today at 2:41:07 PM".
    static func meta(_ capture: WebhookCapture, now: Date, time: WebhookListenTimeStyle) -> String {
        "From \(capture.remoteAddress) \u{00B7} \(size(capture.bodySize)) \u{00B7} "
            + time.day(capture.receivedAt, now: now)
    }

    /// "0 B", "512 B", "1.1 KB", "2.4 MB".
    static func size(_ bytes: Int) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024)
        }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }

    /// VoiceOver's announcement of a new request (D-180): "POST request, answered 200, Captured".
    static func announcement(_ capture: WebhookCapture) -> String {
        "\(capture.method) request, answered \(capture.status), \(word(capture.verdict))"
    }

    /// The Body tab when there is no tree to show; `nil` when there is.
    static func bodyNote(_ capture: WebhookCapture) -> String? {
        if capture.verdict == .tooLarge {
            return "Body not read: over 1 MB."
        }
        if capture.bodySize == 0 {
            return "No body."
        }
        if capture.body == .string("") {
            return "Binary body, \(size(capture.bodySize)), not shown"
        }
        return nil
    }

    /// The note beside a header or query value (D-180): "masked", "masked · matches <name>", "masked · does not
    /// match"; `nil` for a value that is not masked. Whether the secret matched follows from the verdict: the secret is
    /// checked before anything else after the request is read (ADR 0046 §4).
    static func maskNote(name: String, value: String, verdict: WebhookCaptureVerdict, credential: String?) -> String? {
        guard value.contains(WebhookCaptureFields.mask) else { return nil }
        let isSecret = name == WebhookCaptureFields.secretHeader || name == WebhookCaptureFields.secretQueryKey
        guard isSecret else { return "masked" }
        switch verdict {
        case .wrongSecret:
            return "masked \u{00B7} does not match"
        case .captured, .ran, .runFailed, .wrongMethod, .invalidJSON:
            return credential.map { "masked \u{00B7} matches \($0)" } ?? "masked"
        default:
            return "masked"
        }
    }

    // MARK: Use as sample event

    /// The button under the tabs (ADR 0046 §8): "Use as sample event" for a request that reached the event stage,
    /// "Use body as sample event" for a refused one whose body is JSON, `nil` otherwise.
    static func useTitle(_ capture: WebhookCapture) -> String? {
        if capture.verdict.reachedEvent, capture.event != nil {
            return "Use as sample event"
        }
        switch capture.body {
        case .object, .array: return "Use body as sample event"
        default: return nil
        }
    }

    /// "Sample event set from the 2:41 PM request".
    static func sampleToast(_ receivedAt: Date, time: WebhookListenTimeStyle) -> String {
        "Sample event set from the \(time.short(receivedAt)) request"
    }

    /// SAMPLE EVENT's note while a test request is the sample (D-180).
    static func sampleNote(_ receivedAt: Date, time: WebhookListenTimeStyle) -> String {
        "From a test request at \(time.short(receivedAt)), not saved with the Flow."
    }
}

/// Names the listener uses in captures (mirrors FlowServices' `WebhookEvent`, which is internal there).
enum WebhookCaptureFields {
    static let secretHeader = "x-sereno-secret"
    static let secretQueryKey = "secret"
    /// What masking leaves in place of a value (`WebhookCaptureMasker.mask`).
    static let mask = "\u{2022}\u{2022}\u{2022}"
}

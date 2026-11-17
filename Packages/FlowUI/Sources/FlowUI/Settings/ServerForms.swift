// WebhookForm, MCPForm and RetentionForm — validation and unit conversion for the Webhook server, Claude and Advanced
// panes.

import FlowServices
import Foundation

struct WebhookForm: Sendable, Hashable {
    var alwaysOn = false
    var bindLAN = false
    var portText = String(WebhookServerConfiguration.defaultPort)

    init(_ configuration: WebhookServerConfiguration = WebhookServerConfiguration()) {
        alwaysOn = configuration.alwaysOn
        bindLAN = configuration.bindLAN
        portText = String(configuration.port)
    }

    /// 1…65535; `nil` when the text is not a port.
    var port: UInt16? {
        guard let value = UInt16(portText.trimmingCharacters(in: .whitespaces)), value >= 1 else { return nil }
        return value
    }

    var portMessage: String? {
        port == nil ? "Port must be a whole number from 1 to 65535." : nil
    }

    static let lanWarning = "Reachable by every device on your network. Keep the secret private."

    var lanWarning: String? {
        bindLAN ? Self.lanWarning : nil
    }

    var isValid: Bool {
        port != nil
    }

    /// `http://<host>:<port>/hooks/`; loopback shows `127.0.0.1`, LAN mode shows this Mac's host name.
    func baseURL(lanHost: String = ProcessInfo.processInfo.hostName) -> String {
        let shownPort = port.map(String.init) ?? portText
        return "http://\(bindLAN ? lanHost : "127.0.0.1"):\(shownPort)/hooks/"
    }

    /// The configuration to apply, keeping `base`'s request limits; `nil` while the port is invalid.
    func configuration(over base: WebhookServerConfiguration) -> WebhookServerConfiguration? {
        guard let port else { return nil }
        var result = base
        result.port = port
        result.bindLAN = bindLAN
        result.alwaysOn = alwaysOn
        return result
    }
}

/// Settings › Claude › Access (D-139, ADR 0039 §6): the switch and the port; the rest of the configuration is kept.
struct MCPForm: Sendable, Hashable {
    var enabled = false
    var portText = String(MCPServerConfiguration.defaultPort)

    init(_ configuration: MCPServerConfiguration = MCPServerConfiguration()) {
        enabled = configuration.enabled
        portText = String(configuration.port)
    }

    /// 1…65535; `nil` when the text is not a port.
    var port: UInt16? {
        guard let value = UInt16(portText.trimmingCharacters(in: .whitespaces)), value >= 1 else { return nil }
        return value
    }

    var portMessage: String? {
        port == nil ? "Port must be a whole number from 1 to 65535." : nil
    }

    var isValid: Bool {
        port != nil
    }

    /// `base` with this form's `enabled` and `port`, keeping its request limits; `nil` while the port is invalid.
    func configuration(over base: MCPServerConfiguration) -> MCPServerConfiguration? {
        guard let port else { return nil }
        var result = base
        result.enabled = enabled
        result.port = port
        return result
    }

    /// The Status row (D-139): "Off", "Listening on 127.0.0.1:8643" or "Failed: <reason>".
    static func statusText(_ state: MCPStatus.State) -> String {
        switch state {
        case .off: "Off"
        case let .listening(port): "Listening on 127.0.0.1:\(String(port))"
        case let .failed(reason): "Failed: \(reason)"
        }
    }

    /// The Activity line (D-139): "N calls since launch · last <tool> at <time>", or "No calls yet". The tool's
    /// name only, never its arguments (ADR 0039 §5).
    static func activityText(_ status: MCPStatus, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        guard status.calls > 0 else { return "No calls yet" }
        let count = status.calls == 1 ? "1 call since launch" : "\(status.calls) calls since launch"
        guard let tool = status.lastTool else { return count }
        guard let at = status.lastCallAt else { return "\(count) · last \(tool)" }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        style.locale = locale
        return "\(count) · last \(tool) at \(at.formatted(style))"
    }
}

struct RetentionForm: Sendable, Hashable {
    static let bytesPerMegabyte = 1_048_576
    static let concurrentRange = 1 ... 64

    var daysText = ""
    var megabytesText = ""
    var concurrentText = ""

    init(days: Int = 30, maxBytes: Int = 500 * bytesPerMegabyte, concurrent: Int = 4) {
        daysText = String(days)
        megabytesText = String(max(1, maxBytes / Self.bytesPerMegabyte))
        concurrentText = String(concurrent)
    }

    private static func positive(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 1 ? $0 : nil }
    }

    var days: Int? {
        Self.positive(daysText)
    }

    var maxBytes: Int? {
        guard let megabytes = Self.positive(megabytesText),
              megabytes <= Int.max / Self.bytesPerMegabyte else { return nil }
        return megabytes * Self.bytesPerMegabyte
    }

    var concurrent: Int? {
        Self.positive(concurrentText).flatMap { Self.concurrentRange.contains($0) ? $0 : nil }
    }

    var daysMessage: String? {
        days == nil ? "Enter a whole number of days, 1 or more." : nil
    }

    var megabytesMessage: String? {
        maxBytes == nil ? "Enter a whole number of megabytes, 1 or more." : nil
    }

    var concurrentMessage: String? {
        concurrent == nil ? "Enter a number from 1 to \(Self.concurrentRange.upperBound)." : nil
    }
}

enum ByteText {
    static func string(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }
}

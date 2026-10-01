// LogCollector — this launch's `sereno.*` log lines for the diagnostics report (ADR 0029 §3). Earlier launches
// need Console.app: `.currentProcessIdentifier` is the only scope a sandboxed app can read (ADR 0018).

import Foundation
import OSLog

/// Reads `OSLogStore(scope: .currentProcessIdentifier)`, keeps entries whose subsystem starts with `sereno.`,
/// oldest first, capped at ``maxEntries`` entries and ``maxMessageBytes`` bytes of message text (oldest dropped).
public struct LogCollector: Sendable {
    public typealias Entry = DiagnosticsReport.LogEntry

    public static let subsystemPrefix = "sereno."
    public static let maxEntries = 10000
    public static let maxMessageBytes = 5 * 1024 * 1024

    public var maxEntries: Int
    public var maxMessageBytes: Int

    public init(maxEntries: Int = LogCollector.maxEntries, maxMessageBytes: Int = LogCollector.maxMessageBytes) {
        self.maxEntries = maxEntries
        self.maxMessageBytes = maxMessageBytes
    }

    /// The capped entries, or an empty list and the reason when the store cannot be opened or read.
    public func collect() -> (entries: [Entry], error: String?) {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let predicate = NSPredicate(format: "subsystem BEGINSWITH %@", Self.subsystemPrefix)
            var entries: [Entry] = []
            for case let log as OSLogEntryLog in try store.getEntries(matching: predicate)
                where log.subsystem.hasPrefix(Self.subsystemPrefix)
            {
                entries.append(Entry(
                    date: log.date,
                    level: Self.label(log.level),
                    subsystem: log.subsystem,
                    category: log.category,
                    message: log.composedMessage
                ))
                // Trim in batches so a long launch never holds more than twice the cap.
                if entries.count >= maxEntries * 2 {
                    entries.removeFirst(entries.count - maxEntries)
                }
            }
            return (cap(entries), nil)
        } catch {
            return ([], String(describing: error))
        }
    }

    /// `entries` (oldest first) without the oldest ones beyond ``maxEntries`` or ``maxMessageBytes``.
    public func cap(_ entries: [Entry]) -> [Entry] {
        var kept = Array(entries.suffix(max(0, maxEntries)))
        var bytes = kept.reduce(0) { $0 + $1.message.utf8.count }
        var drop = 0
        while bytes > maxMessageBytes, drop < kept.count {
            bytes -= kept[drop].message.utf8.count
            drop += 1
        }
        kept.removeFirst(drop)
        return kept
    }

    static func label(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        case .undefined: "undefined"
        @unknown default: "undefined"
        }
    }
}

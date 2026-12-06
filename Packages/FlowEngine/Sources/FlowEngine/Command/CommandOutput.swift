// CommandOutput — output caps, stdout parsing and the exit status (ADR 0042 §2, §6, open question 1).

import Foundation

/// The output caps of one run (ADR 0042 §6). A value so tests can lower them.
public struct CommandOutputLimits: Sendable, Hashable {
    /// stdout is read up to this many bytes; one more byte closes the read end and fails the step (1 MiB).
    public var stdoutBytes: Int
    /// The stderr tail kept (8 KiB).
    public var stderrTailBytes: Int
    /// stderr reading stops after this many bytes in all and the read end is closed (4 MiB).
    public var stderrReadBytes: Int

    public init(stdoutBytes: Int = 1_048_576, stderrTailBytes: Int = 8192, stderrReadBytes: Int = 4_194_304) {
        self.stdoutBytes = stdoutBytes
        self.stderrTailBytes = stderrTailBytes
        self.stderrReadBytes = stderrReadBytes
    }

    /// The ADR 0042 §6 limits.
    public static let standard = CommandOutputLimits()
}

/// Collects stdout up to a cap (ADR 0042 §6). The host appends chunks as they arrive and closes the read end as soon
/// as ``overflowed`` turns true.
public struct CappedOutputBuffer: Sendable, Hashable {
    public let limit: Int
    /// The bytes kept, at most `limit`.
    public private(set) var data = Data()
    /// More than `limit` bytes arrived.
    public private(set) var overflowed = false

    public init(limit: Int) {
        self.limit = limit
    }

    /// Appends a chunk; returns `false` once the buffer overflowed (stop reading).
    @discardableResult
    public mutating func append(_ chunk: Data) -> Bool {
        guard !overflowed else { return false }
        let room = limit - data.count
        if chunk.count > room {
            data.append(chunk.prefix(room))
            overflowed = true
            return false
        }
        data.append(chunk)
        return true
    }
}

/// Keeps the last bytes of stderr, and stops after a total (ADR 0042 §6: the last 8 KiB, reading stops at 4 MiB).
public struct OutputTailBuffer: Sendable, Hashable {
    public let tailLimit: Int
    public let readLimit: Int
    /// The last `tailLimit` bytes seen.
    public private(set) var tail = Data()
    /// Every byte read so far.
    public private(set) var totalBytes = 0

    public init(tailLimit: Int, readLimit: Int) {
        self.tailLimit = tailLimit
        self.readLimit = readLimit
    }

    /// More came than the tail keeps.
    public var truncated: Bool {
        totalBytes > tailLimit
    }

    /// Appends a chunk; returns `false` once `readLimit` is reached (stop reading and close the read end).
    @discardableResult
    public mutating func append(_ chunk: Data) -> Bool {
        let accepted = chunk.prefix(max(0, readLimit - totalBytes))
        totalBytes += accepted.count
        tail.append(accepted)
        if tail.count > tailLimit {
            tail = Data(tail.suffix(tailLimit))
        }
        return totalBytes < readLimit
    }

    /// The tail as text (invalid UTF-8, including a sequence cut at the start, is replaced).
    public var text: String {
        // Lossy on purpose: a tail can start mid-sequence (ADR 0042 §6).
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: tail, as: UTF8.self)
    }
}

/// Turns a finished run's stdout into the emitted `output` (ADR 0042 §2, §6).
public enum CommandOutput {
    /// The `output` value for `mode`: one JSON value (whitespace trimmed) for `json`, UTF-8 text with one trailing
    /// newline removed for `text`, `null` for `none`. `nil` when `json` stdout is not exactly one JSON value
    /// (`command_output_invalid`).
    public static func value(of stdout: Data, mode: CommandOutputMode) -> JSONValue? {
        switch mode {
        case .none:
            return .null
        case .text:
            // Lossy on purpose: invalid UTF-8 is replaced, never an error (ADR 0042 §2 "text").
            // swiftlint:disable:next optional_data_string_conversion
            var text = String(decoding: stdout, as: UTF8.self)
            if text.hasSuffix("\n") {
                text.removeLast()
            }
            return .string(text)
        case .json:
            let trimmed = trimmingWhitespace(stdout)
            guard !trimmed.isEmpty else { return nil }
            return try? JSONDecoder().decode(JSONValue.self, from: trimmed)
        }
    }

    private static func trimmingWhitespace(_ data: Data) -> Data {
        let isSpace: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
        guard let start = data.firstIndex(where: { !isSpace($0) }),
              let end = data.lastIndex(where: { !isSpace($0) }) else { return Data() }
        return Data(data[start ... end])
    }
}

/// The exit status of a finished script (ADR 0042 open question 1). `NSUserUnixTask` reports only an `NSError`; the
/// spike found the status in its failure reason as "Script task exited with status N".
public enum CommandExitStatus {
    /// The status in `reason`, or `nil` when the text carries none.
    public static func parse(failureReason reason: String) -> Int? {
        let marker = "exited with status "
        guard let range = reason.range(of: marker) else { return nil }
        let digits = reason[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }
}

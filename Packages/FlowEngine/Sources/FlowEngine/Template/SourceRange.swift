// SourceRange — a span of template source in UTF-16 offsets (ADR 0022 §3).

/// A half-open span of a template's source, in UTF-16 code-unit offsets — the unit `NSRange` and the
/// TextKit-based pill editor use (ADR 0022 §3, DESIGN §8). `end` is exclusive.
public struct SourceRange: Sendable, Hashable, Codable {
    /// Offset of the first UTF-16 code unit in the span.
    public var start: Int
    /// Offset one past the last UTF-16 code unit in the span.
    public var end: Int

    /// Creates the span `start ..< end` (UTF-16 offsets, ADR 0022 §3).
    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

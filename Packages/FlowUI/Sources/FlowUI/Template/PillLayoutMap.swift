// PillLayoutMap — the exact mapping between the raw template (UTF-16) and the editor's display string, where
// every collapsed pill is one attachment character (D-14: one caret stop per pill). UIKit-free.

import FlowEngine

/// Maps offsets between a template's raw source and its display string (DESIGN §8, D-14). In the display
/// string each collapsed pill is one U+FFFC object-replacement character; text runs, and the one pill being
/// edited in place, appear verbatim. All offsets are UTF-16 code units (ADR 0022 §3), the unit of `NSRange`.
public struct PillLayoutMap: Sendable, Hashable {
    /// The character that stands for a pill in the display string (`NSTextAttachment.character`).
    public static let attachmentCharacter: Character = "\u{FFFC}"

    /// One contiguous run of the template.
    public struct Run: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            /// Verbatim text.
            case text
            /// A collapsed pill: one display unit for the whole raw range.
            case pill(Pill)
            /// The pill being edited: shown as its raw text, caret allowed inside.
            case expanded(Pill)
        }

        /// The UTF-16 range in the raw template.
        public var raw: SourceRange
        /// The UTF-16 offset of the run in the display string.
        public var displayStart: Int
        public var kind: Kind

        /// The run's length in the display string: 1 for a collapsed pill.
        public var displayLength: Int {
            if case .pill = kind {
                1
            } else {
                raw.end - raw.start
            }
        }

        public var displayEnd: Int {
            displayStart + displayLength
        }

        /// The collapsed pill of this run, if it is one.
        public var pill: Pill? {
            if case let .pill(pill) = kind {
                pill
            } else {
                nil
            }
        }
    }

    /// Whether an offset strictly inside a pill snaps to the pill's start or its end.
    public enum Bias: Sendable {
        case start
        case end
    }

    /// The runs in order; they tile both strings exactly.
    public let runs: [Run]
    /// UTF-16 length of the raw template.
    public let rawLength: Int
    /// UTF-16 length of the display string.
    public let displayLength: Int

    /// Builds the map of `segments`; the pill whose range starts at `expandedStart` is shown as text.
    public init(segments: [PillSegment], expandedStart: Int? = nil) {
        var runs: [Run] = []
        var display = 0
        for segment in segments {
            let kind: Run.Kind = switch segment {
            case .text:
                .text
            case let .pill(pill) where pill.range.start == expandedStart:
                .expanded(pill)
            case let .pill(pill):
                .pill(pill)
            }
            let run = Run(raw: segment.range, displayStart: display, kind: kind)
            runs.append(run)
            display = run.displayEnd
        }
        self.runs = runs
        rawLength = runs.last?.raw.end ?? 0
        displayLength = display
    }

    /// The collapsed pills in order.
    public var pills: [Pill] {
        runs.compactMap(\.pill)
    }

    /// The display string of `raw` under this map: pills become ``attachmentCharacter``.
    public func displayText(of raw: String) -> String {
        let units = Array(raw.utf16)
        var out = ""
        for run in runs {
            if run.pill != nil {
                out.append(Self.attachmentCharacter)
            } else {
                out += String(decoding: units[run.raw.start ..< run.raw.end], as: UTF16.self)
            }
        }
        return out
    }

    /// The raw offset of a display offset. A display offset is always at a caret stop, so this is exact.
    public func rawOffset(forDisplay offset: Int) -> Int {
        let offset = min(max(offset, 0), displayLength)
        guard let run = runs.first(where: { offset < $0.displayEnd }) else { return rawLength }
        if run.pill != nil {
            return offset == run.displayStart ? run.raw.start : run.raw.end
        }
        return run.raw.start + (offset - run.displayStart)
    }

    /// The display offset of a raw offset; an offset strictly inside a collapsed pill snaps by `bias`.
    public func displayOffset(forRaw offset: Int, bias: Bias = .end) -> Int {
        let offset = min(max(offset, 0), rawLength)
        guard let run = runs.first(where: { offset < $0.raw.end }) else { return displayLength }
        if run.pill != nil {
            if offset == run.raw.start {
                return run.displayStart
            }
            return bias == .start ? run.displayStart : run.displayEnd
        }
        return run.displayStart + (offset - run.raw.start)
    }

    /// The raw range of a display range; a pill inside it contributes its whole source.
    public func rawRange(forDisplay range: SourceRange) -> SourceRange {
        SourceRange(start: rawOffset(forDisplay: range.start), end: rawOffset(forDisplay: range.end))
    }

    /// The smallest display range covering a raw range; a partly covered pill is included whole.
    public func displayRange(forRaw range: SourceRange) -> SourceRange {
        SourceRange(
            start: displayOffset(forRaw: range.start, bias: .start),
            end: displayOffset(forRaw: range.end, bias: .end)
        )
    }

    /// The run holding the display character at `offset` (the character after a caret there).
    public func run(atDisplay offset: Int) -> Run? {
        runs.first { $0.displayStart <= offset && offset < $0.displayEnd }
    }

    /// The collapsed pill whose attachment character is at display `offset`.
    public func pill(atDisplay offset: Int) -> Pill? {
        run(atDisplay: offset)?.pill
    }

    /// The run that is being edited in place, if any.
    public var expandedRun: Run? {
        runs.first {
            if case .expanded = $0.kind {
                true
            } else {
                false
            }
        }
    }
}

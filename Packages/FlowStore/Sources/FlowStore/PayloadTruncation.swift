// PayloadTruncation — the 256 KB cap on stored event payloads (PRD §9.1; ADR 0023 §6).
import FlowEngine

/// Caps the size of an event stored in run history (PRD §9.1 "Large event payloads (>256 KB) are truncated
/// with a marker"; ADR 0023 §6).
///
/// The measure is the byte length of the payload's stored text — compact, key-sorted UTF-8 JSON, exactly
/// what the column will hold (``JSONValue/description``). A payload over the limit is replaced whole by
/// `{ "$truncated": true, "bytes": n }`, `n` being the original size. Replacing rather than cutting keeps the
/// column valid JSON and makes the loss explicit in the runs drawer instead of showing a plausible prefix.
public enum PayloadTruncation {
    /// 256 KB, the PRD §9.1 threshold.
    public static let limitBytes = 256 * 1024

    /// The marker key; `$` cannot start a slug, so it cannot collide with a template-addressable field.
    public static let markerKey = "$truncated"

    /// `value` unchanged when its JSON text is at most `limitBytes` bytes, else the truncation marker.
    public static func truncate(_ value: JSONValue, limitBytes: Int = limitBytes) -> JSONValue {
        let bytes = value.description.utf8.count
        guard bytes > limitBytes else { return value }
        return .object([markerKey: .bool(true), "bytes": .number(Double(bytes))])
    }

    /// Whether `value` is a truncation marker.
    public static func isMarker(_ value: JSONValue) -> Bool {
        value[markerKey] == .bool(true)
    }
}

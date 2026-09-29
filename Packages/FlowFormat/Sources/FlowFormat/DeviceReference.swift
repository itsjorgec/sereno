// DeviceReference — the symbolic `$device.<ref>` device reference (PRD §10).
import FlowEngine

/// The symbolic device reference syntax exports use in place of raw device ids, so a `.flow.json`
/// file never leaks one (PRD §10): a config string of the form `"$device.<slug>"`, resolved against
/// `device_refs` (schema `$defs.deviceRef`) on import via a mapping sheet.
public enum DeviceReference {
    /// The literal text before a symbolic reference's slug.
    public static let prefix = "$device."

    /// The device ref `value` names, or `nil` when it is not a string of the form `"$device.<slug>"`
    /// with a valid slug after the prefix.
    public static func ref(in value: JSONValue) -> Slug? {
        guard case let .string(text) = value, text.hasPrefix(prefix) else { return nil }
        return Slug(rawValue: String(text.dropFirst(prefix.count)))
    }

    /// Every device ref reachable from `config`, at any depth.
    ///
    /// PRD §10 says device references live in the `device_id` / `device_ids[]` config fields, but
    /// this scans every string in the config tree so a reference nested somewhere else — e.g. inside
    /// a `transform` action's `template` — is never silently missed.
    public static func referenced(in config: [String: JSONValue]) -> Set<Slug> {
        var found: Set<Slug> = []
        for value in config.values {
            collect(value, into: &found)
        }
        return found
    }

    private static func collect(_ value: JSONValue, into found: inout Set<Slug>) {
        switch value {
        case .string:
            if let slug = ref(in: value) {
                found.insert(slug)
            }
        case let .array(elements):
            for element in elements {
                collect(element, into: &found)
            }
        case let .object(members):
            for member in members.values {
                collect(member, into: &found)
            }
        case .null, .bool, .number:
            break
        }
    }
}

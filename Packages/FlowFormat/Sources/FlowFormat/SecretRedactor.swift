// SecretRedactor — masks token-shaped strings in backups and diagnostics before they leave the app
// (ADR 0029 §3, ADR 0019: secret values never leave the Keychain; this catches the ones a user typed
// into a config, a table row or a log line).
//
// Masked (→ "•••"):
//   - the token after `Bearer` / `Basic`, and after `Token` when it is 12+ characters;
//   - URL userinfo (`https://user:pw@host` → `https://•••@host`) and AWS access key ids (`AKIA…`, `ASIA…`);
//   - runs of ≥ 24 hex digits, and runs of ≥ 24 base64/base64url characters that mix upper case, lower
//     case and digits (a random key, not a word, path, slug or UUID);
//   - in a JSON object, the value of any key whose lowercased name contains `secret`, `token`, `password`,
//     `passwd`, `api_key` / `api-key` / `apikey`, `private_key`, `access_key`, `secret_key`, `credential`,
//     `cookie` (hyphen or underscore), or equals `authorization` / `x-sereno-secret`;
//   - in free text, the value after such a key and `:` or `=`.
// Never touched: `$device.<ref>` strings, `{{ … }}` template regions (`{{ credentials.name }}` is a
// reference, not a value), `$credential:<name>`, the names in `referenceNames`, slugs, ISO timestamps,
// UUIDs and URLs without credentials.
import FlowEngine

/// Masks secret-shaped values in a JSON tree or a string (ADR 0029 §3). Pure and deterministic.
public struct SecretRedactor: Sendable, Hashable {
    /// What every masked value becomes.
    public static let mask = "•••"
    /// The shortest hex or base64 run treated as a key.
    public static let minimumTokenLength = 24

    /// Strings that are references, never values — the credential names, so a Webhook trigger's
    /// `secret: "<credential name>"` survives a backup.
    public var referenceNames: Set<String>

    public init(referenceNames: Set<String> = []) {
        self.referenceNames = referenceNames
    }

    /// ``redact(_:)-(JSONValue)`` with no reference names.
    public static func redact(_ value: JSONValue) -> JSONValue {
        SecretRedactor().redact(value)
    }

    /// ``redact(_:)-(String)`` with no reference names.
    public static func redact(_ text: String) -> String {
        SecretRedactor().redact(text)
    }

    /// `value` with every sensitive key's value masked and every string passed through ``redact(_:)-(String)``.
    public func redact(_ value: JSONValue) -> JSONValue {
        switch value {
        case .null, .bool, .number:
            value
        case let .string(text):
            .string(redact(text))
        case let .array(elements):
            .array(elements.map(redact))
        case let .object(members):
            .object(Dictionary(uniqueKeysWithValues: members.map { key, member in
                (key, Self.isSensitiveKey(key) ? masked(member) : redact(member))
            }))
        }
    }

    /// `text` with auth-scheme tokens, long hex/base64 runs and `key: value` secrets masked; `{{ … }}` regions
    /// and `$device.` refs are kept as they are.
    public func redact(_ text: String) -> String {
        guard !text.isEmpty, !isReference(text) else { return text }
        var result = ""
        for segment in TemplateSegments.split(text) {
            result += segment.isTemplate ? segment.text : Self.redactLiteral(segment.text)
        }
        return result
    }

    /// Whether `key` names a secret: contains `secret`, `token`, `password`, `passwd`, `api_key`, `apikey`, or
    /// is `authorization` / `x-sereno-secret` (case-insensitive).
    public static func isSensitiveKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        if lowered == "authorization" || lowered == "x-sereno-secret" {
            return true
        }
        return sensitiveKeyFragments.contains { lowered.contains($0) }
    }

    static let sensitiveKeyFragments = [
        "secret", "token", "password", "passwd", "api_key", "apikey", "api-key", "private_key", "private-key",
        "access_key", "access-key", "secret_key", "secret-key", "credential", "cookie",
    ]

    // MARK: - Values under sensitive keys

    /// A sensitive key's value: references and templates survive (the template's literal text is still
    /// redacted), empty strings stay empty, every other scalar becomes the mask.
    private func masked(_ value: JSONValue) -> JSONValue {
        switch value {
        case .null, .bool:
            value
        case .number:
            .string(Self.mask)
        case let .string(text):
            if text.isEmpty || isReference(text) {
                value
            } else if text.contains("{{") {
                .string(redact(text))
            } else {
                .string(Self.mask)
            }
        case let .array(elements):
            .array(elements.map(masked))
        case let .object(members):
            .object(members.mapValues(masked))
        }
    }

    private func isReference(_ text: String) -> Bool {
        if text.hasPrefix(DeviceReference.prefix) || referenceNames.contains(text) {
            return !text.contains(where: \.isWhitespace)
        }
        if text.hasPrefix("$credential:") {
            return !text.contains(where: \.isWhitespace)
        }
        return false
    }

    // MARK: - Literal text

    private static func redactLiteral(_ text: String) -> String {
        var result = maskURLUserinfo(in: text)
        result = maskAuthSchemes(in: result)
        result = maskKeyValues(in: result)
        return TokenRuns.mask(in: result)
    }

    /// `https://admin:hunter2@host/` → `https://•••@host/`.
    private static func maskURLUserinfo(in text: String) -> String {
        guard let regex = try? Regex(#"([A-Za-z][A-Za-z0-9+.\-]*://)([^\s/@"']+)@"#) else { return text }
        return text.replacing(regex) { match in
            let scheme = match.output[1].substring.map(String.init) ?? ""
            return scheme + mask + "@"
        }
    }

    /// `Bearer <token>` / `Basic <b64>` / `Token <t>` → `Bearer •••`.
    private static func maskAuthSchemes(in text: String) -> String {
        guard let regex = try? Regex(#"\b(Bearer|bearer|BEARER|Basic|BASIC|Token|TOKEN)(\s+)([^\s"',;]+)"#)
        else { return text }
        return text.replacing(regex) { match in
            let scheme = match.output[1].substring.map(String.init) ?? ""
            let space = match.output[2].substring.map(String.init) ?? " "
            let token = match.output[3].substring.map(String.init) ?? ""
            // `Token` is also a plain word: only a long value after it is a credential.
            if scheme.lowercased() == "token",
               token.count < 12
            {
                return match.output[0].substring.map(String.init) ?? ""
            }
            return token == mask ? scheme + space + token : scheme + space + mask
        }
    }

    /// `password=hunter2`, `"api_key": "abc"`, `X-Sereno-Secret: abc` → the value masked.
    private static func maskKeyValues(in text: String) -> String {
        let fragments = "secret|token|password|passwd|api[_-]?key|private[_-]key|access[_-]key|credential|cookie"
        let keys = #"[A-Za-z0-9_.\-]*(?:"# + fragments + #"|authorization)[A-Za-z0-9_.\-]*"#
        guard let regex = try? Regex(#"(?i)("# + keys + #")("?\s*[:=]\s*"?)([^\s"',;&]+)"#) else { return text }
        return text.replacing(regex) { match in
            let key = match.output[1].substring.map(String.init) ?? ""
            let separator = match.output[2].substring.map(String.init) ?? ""
            let value = match.output[3].substring.map(String.init) ?? ""
            let keep = value == mask || value.hasPrefix(DeviceReference.prefix)
            return key + separator + (keep ? value : mask)
        }
    }
}

// MARK: - Template regions

/// `text` cut into literal and `{{ … }}` segments, in order; an unterminated `{{` is literal.
enum TemplateSegments {
    struct Segment: Equatable {
        var text: String
        var isTemplate: Bool
    }

    static func split(_ text: String) -> [Segment] {
        var segments: [Segment] = []
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            guard let close = rest[open.upperBound...].range(of: "}}") else { break }
            if open.lowerBound > rest.startIndex {
                segments.append(Segment(text: String(rest[..<open.lowerBound]), isTemplate: false))
            }
            segments.append(Segment(text: String(rest[open.lowerBound ..< close.upperBound]), isTemplate: true))
            rest = rest[close.upperBound...]
        }
        if !rest.isEmpty {
            segments.append(Segment(text: String(rest), isTemplate: false))
        }
        return segments
    }
}

// MARK: - Long runs

/// Finds runs of base64/base64url characters and masks the key-shaped ones.
enum TokenRuns {
    static func mask(in text: String) -> String {
        var result = ""
        var run = ""
        for character in text {
            if isRunCharacter(character) {
                run.append(character)
            } else {
                result += masked(run)
                run = ""
                result.append(character)
            }
        }
        return result + masked(run)
    }

    static func isRunCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "+/=_-".contains(character))
    }

    /// The run, the whole of it masked when it is a mixed-case base64 key, else its long hex stretches masked.
    static func masked(_ run: String) -> String {
        if isAWSKeyID(run) {
            return SecretRedactor.mask
        }
        guard run.count >= SecretRedactor.minimumTokenLength, !isUUID(run) else { return run }
        if looksLikeBase64Key(run) {
            return SecretRedactor.mask
        }
        return maskingHexStretches(in: run)
    }

    /// Upper case, lower case and digits together, and not a path: some `/`-separated piece is ≥ 20 long.
    static func looksLikeBase64Key(_ run: String) -> Bool {
        let hasUpper = run.contains { $0.isUppercase }
        let hasLower = run.contains { $0.isLowercase }
        let hasDigit = run.contains { $0.isNumber }
        guard hasUpper, hasLower, hasDigit else { return false }
        let longestPiece = run.split(separator: "/").map(\.count).max() ?? 0
        return longestPiece >= 20
    }

    static func maskingHexStretches(in run: String) -> String {
        var result = ""
        var stretch = ""
        for character in run {
            if character.isHexDigit {
                stretch.append(character)
            } else {
                result += stretch.count >= SecretRedactor.minimumTokenLength ? SecretRedactor.mask : stretch
                stretch = ""
                result.append(character)
            }
        }
        return result + (stretch.count >= SecretRedactor.minimumTokenLength ? SecretRedactor.mask : stretch)
    }

    /// An AWS access key id: `AKIA` / `ASIA` and 16 upper-case letters or digits.
    static func isAWSKeyID(_ run: String) -> Bool {
        guard run.count == 20, run.hasPrefix("AKIA") || run.hasPrefix("ASIA") else { return false }
        return run.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    /// `8-4-4-4-12` hex digits.
    static func isUUID(_ run: String) -> Bool {
        let pieces = run.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.map(\.count) == [8, 4, 4, 4, 12] else { return false }
        return pieces.allSatisfy { $0.allSatisfy(\.isHexDigit) }
    }
}

// MARK: - Documents

public extension SecretRedactor {
    /// `document` with every config redacted (sensitive keys masked) and its free text passed through
    /// ``redact(_:)-(String)``. Slugs, types, positions, edges and `device_refs` keys are structural and kept.
    func redact(_ document: FlowDocument) -> FlowDocument {
        var result = document
        result.flow.name = redact(document.flow.name)
        result.flow.description = document.flow.description.map(redact)
        result.flow.tags = document.flow.tags?.map(redact)
        result.actions = document.actions.map { action in
            var copy = action
            copy.name = redact(action.name)
            copy.notes = action.notes.map(redact)
            copy.config = redact(.object(action.config)).objectValue ?? [:]
            return copy
        }
        result.deviceRefs = document.deviceRefs?.mapValues { ref in
            var copy = ref
            copy.hint = redact(ref.hint)
            return copy
        }
        return result
    }

    /// `document` with the dashboard's name, description, panel titles, SQL and option strings passed through
    /// ``redact(_:)-(String)`` (D-127). A dashboard holds no credential by construction (`DashboardDocument`), so for
    /// one the app wrote this changes nothing; it runs so every exported document goes through the same pass. Ids,
    /// the slug, the grid, frames and the time range are structural and kept.
    func redact(_ document: DashboardDocument) -> DashboardDocument {
        var result = document
        result.dashboard.name = redact(document.dashboard.name)
        result.dashboard.description = document.dashboard.description.map(redact)
        result.dashboard.panels = document.dashboard.panels.map { panel in
            var copy = panel
            copy.title = redact(panel.title)
            copy.sql = redact(panel.sql)
            copy.options = redact(panel.options)
            return copy
        }
        return result
    }

    private func redact(_ options: PanelOptions) -> PanelOptions {
        switch options {
        case let .stat(stat):
            .stat(StatOptions(unit: stat.unit.map(redact), decimals: stat.decimals))
        case .table:
            .table
        case let .bar(bar):
            .bar(BarOptions(x: bar.x.map(redact), y: bar.y.map(redact), seriesBy: bar.seriesBy.map(redact)))
        case let .line(line):
            .line(LineOptions(
                x: line.x.map(redact), series: line.series.map(redact), seriesBy: line.seriesBy.map(redact)
            ))
        }
    }

    /// `document` with every alias name, unit and list label passed through ``redact(_:)-(String)`` (ADR 0037 §6).
    /// An alias holds the owner's labels and UUIDs only, so for one the app wrote this changes nothing; it runs so
    /// every exported document takes the same pass. Characteristic ids, kinds and numbers are structural and kept.
    func redact(_ document: CapabilityAliasesDocument) -> CapabilityAliasesDocument {
        var result = document
        result.aliases = document.aliases.map(redact)
        return result
    }

    /// `alias` with its name, unit and list labels redacted.
    func redact(_ alias: CapabilityAliasesDocument.Alias) -> CapabilityAliasesDocument.Alias {
        var copy = alias
        copy.name = redact(alias.name)
        copy.unit = alias.unit.map(redact)
        if case let .list(map) = alias.kind {
            copy.kind = .list(map.mapValues(redact))
        }
        return copy
    }

    /// `backup` with its Flows, dashboards, settings values, credential notes and table rows redacted.
    func redact(_ backup: BackupDocument) -> BackupDocument {
        var result = backup
        result.flows = backup.flows.map(redact)
        result.dashboards = backup.dashboards.map(redact)
        result.capabilityAliases = backup.capabilityAliases.map(redact)
        result.settings = redact(.object(backup.settings)).objectValue ?? [:]
        result.credentials = backup.credentials.map { entry in
            var copy = entry
            copy.note = entry.note.map(redact)
            return copy
        }
        result.tables = backup.tables.map { table in
            var copy = table
            copy.rows = table.rows.map(redact)
            return copy
        }
        return result
    }
}

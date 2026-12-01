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
        // One scan serves every pass until a pass changes the text.
        var result = text
        var scanner = LiteralScanner(text)
        for pass in [LiteralScanner.maskURLUserinfo, LiteralScanner.maskAuthSchemes, LiteralScanner.maskKeyValues] {
            if let changed = pass(scanner)() {
                result = changed
                scanner = LiteralScanner(changed)
            }
        }
        // ASCII text: the scan already found the runs long enough to matter.
        if let runs = scanner.tokenRuns {
            return TokenRuns.mask(result, bytes: scanner.codes, runs: runs)
        }
        return TokenRuns.mask(in: result)
    }

    // The three patterns, as `LiteralScanner` matches them:
    // - URL userinfo: `https://admin:hunter2@host/` → `https://•••@host/`. A scheme (a letter, then letters, digits,
    //   `+`, `.`, `-`), `://`, one or more characters other than whitespace, `/`, `@`, `"`, `'`, then `@`.
    // - Auth schemes: `Bearer <token>` / `Basic <b64>` / `Token <t>` → `Bearer •••`. The scheme at a word start (the
    //   character before it, if any, is not a letter, digit or `_`), whitespace, then a token up to whitespace, `"`,
    //   `'`, `,` or `;`. `Token` is also a plain word: only a token of 12 or more characters after it is masked.
    // - Key values: `password=hunter2`, `"api_key": "abc"`, `X-Sereno-Secret: abc` → the value masked. A run of key
    //   characters (`A-Z a-z 0-9 _ . -`) containing a sensitive fragment in any case, an optional `"`, whitespace,
    //   `:` or `=`, whitespace, an optional `"`, then the value up to whitespace, `"`, `'`, `,`, `;` or `&`.
}

// MARK: - Literal scanners

/// Text from UTF-8 bytes. The scanners cut only at character boundaries of valid text, so the bytes always validate;
/// the lossy decoding is a fallback that never drops text.
private func utf8Text(_ bytes: some Collection<UInt8>) -> String {
    // swiftlint:disable:next optional_data_string_conversion
    String(validating: bytes, as: UTF8.self) ?? String(decoding: bytes, as: UTF8.self)
}

/// Hand-written, single-pass equivalents of the redactor's three text patterns. Each character is classified once;
/// each pass walks the text once and decides at the end of every run, so the time is linear in the text's length.
/// The regular expressions they replace backtracked over every start position inside a long run: quadratic, so
/// 8,000 unbroken characters took 36 s and a long value in a backup or a run payload could stall the app.
///
/// The unit is a `Character`, as the expressions matched; ASCII-only text (the usual case) is scanned as UTF-8 bytes,
/// which are its characters one for one (`\r\n` is two whitespace bytes instead of one whitespace character, which
/// no pattern can tell apart).
private struct LiteralScanner {
    /// Each unit's ASCII code, `0` for a non-ASCII character.
    let codes: [UInt8]
    /// Each unit's ``Class`` bits.
    let classes: [UInt16]
    /// The text of a range of units.
    let slice: (Range<Int>) -> String
    /// Every ``Class`` bit some unit carries: a pass whose pattern needs a class the text lacks returns at once.
    let presence: UInt16
    /// ASCII text only: the runs of `TokenRuns` characters 20 or more long (shorter ones are never masked).
    let tokenRuns: [Range<Int>]?

    enum Class {
        static let key: UInt16 = 1 << 0 // A-Z a-z 0-9 _ . -
        static let scheme: UInt16 = 1 << 1 // A-Z a-z 0-9 + . -
        static let word: UInt16 = 1 << 2 // an ASCII letter or digit, _ (non-ASCII is never a word unit)
        static let space: UInt16 = 1 << 3 // whitespace (any script)
        static let letter: UInt16 = 1 << 4 // A-Z a-z
        static let authStart: UInt16 = 1 << 5 // B b T
        static let userinfoStop: UInt16 = 1 << 6 // / @ " '
        static let tokenStop: UInt16 = 1 << 7 // " ' , ;
        static let valueStop: UInt16 = 1 << 8 // " ' , ; &
        static let colon: UInt16 = 1 << 9 // :
        static let separator: UInt16 = 1 << 10 // : =
        static let tokenRun: UInt16 = 1 << 11 // A-Z a-z 0-9 + / = _ - (`TokenRuns.isRunCharacter`)
    }

    init(_ text: String) {
        let bytes = Array(text.utf8)
        if let scan = Self.asciiScan(bytes) {
            codes = bytes
            classes = scan.classes
            presence = scan.presence
            tokenRuns = scan.tokenRuns
            slice = { utf8Text(bytes[$0]) }
        } else {
            let characters = Array(text)
            codes = characters.map { $0.asciiValue ?? 0 }
            classes = characters.map(Self.classify)
            presence = classes.reduce(0, |)
            tokenRuns = nil
            slice = { String(characters[$0]) }
        }
    }

    /// Each byte's classes, their union and the long token runs; `nil` unless the text is ASCII apart from `•`
    /// (U+2022, the mask an earlier pass wrote), which is one class-less character either way.
    private static func asciiScan(_ bytes: [UInt8]) -> ASCIIScan? {
        let table = asciiClasses
        var classes = [UInt16](repeating: 0, count: bytes.count)
        var presence: UInt16 = 0
        var runs: [Range<Int>] = []
        let usable = bytes.withUnsafeBufferPointer { source in
            classes.withUnsafeMutableBufferPointer { target in
                var runStart = -1
                var index = 0
                while index < source.count {
                    let byte = source[index]
                    let bits: UInt16
                    let width: Int
                    if byte < 0x80 {
                        (bits, width) = (table[Int(byte)], 1)
                    } else if byte == 0xE2, index + 2 < source.count, source[index + 1] == 0x80,
                              source[index + 2] == 0xA2
                    {
                        (bits, width) = (0, 3)
                    } else {
                        return false
                    }
                    target[index] = bits
                    presence |= bits
                    if bits & Class.tokenRun != 0 {
                        if runStart < 0 {
                            runStart = index
                        }
                    } else if runStart >= 0 {
                        if index - runStart >= 20 {
                            runs.append(runStart ..< index)
                        }
                        runStart = -1
                    }
                    index += width
                }
                if runStart >= 0, source.count - runStart >= 20 {
                    runs.append(runStart ..< source.count)
                }
                return true
            }
        }
        return usable ? ASCIIScan(classes: classes, presence: presence, tokenRuns: runs) : nil
    }

    private struct ASCIIScan {
        var classes: [UInt16]
        var presence: UInt16
        var tokenRuns: [Range<Int>]
    }

    static func classify(_ character: Character) -> UInt16 {
        if let ascii = character.asciiValue {
            return asciiClasses[Int(ascii)]
        }
        // A non-ASCII character never suppresses an auth scheme: the regex `\b` broke before `Bearer` after an
        // ideograph, a kana, Thai, Hangul or `²`, and masking after `ñ` too is the safe side (ADR 0029 §3).
        return character.isWhitespace ? Class.space : 0
    }

    static let asciiClasses: [UInt16] = (0 ..< 128).map { code in
        let character = Character(Unicode.Scalar(UInt8(code)))
        let alphanumeric = character.isLetter || character.isNumber
        let table: [(Bool, UInt16)] = [
            (alphanumeric || "_.-".contains(character), Class.key),
            (alphanumeric || "+.-".contains(character), Class.scheme),
            (alphanumeric || character == "_", Class.word),
            (character.isWhitespace, Class.space),
            (character.isLetter, Class.letter),
            ("BbT".contains(character), Class.authStart),
            ("/@\"'".contains(character), Class.userinfoStop),
            ("\"',;".contains(character), Class.tokenStop),
            ("\"',;&".contains(character), Class.valueStop),
            (character == ":", Class.colon),
            (character == ":" || character == "=", Class.separator),
            (TokenRuns.isRunCharacter(character), Class.tokenRun),
        ]
        return table.reduce(0) { $0 | ($1.0 ? $1.1 : 0) }
    }

    static let keyFragments = [
        "secret", "token", "password", "passwd", "apikey", "api_key", "api-key", "private_key", "private-key",
        "access_key", "access-key", "credential", "cookie", "authorization",
    ]
    static let authSchemes = ["Bearer", "bearer", "BEARER", "Basic", "BASIC", "Token", "TOKEN"].map { Array($0.utf8) }
    static let schemeSeparator = Array("://".utf8)
    static let deviceReference = Array(DeviceReference.prefix.utf8)

    func has(_ bits: UInt16, at index: Int) -> Bool {
        classes[index] & bits != 0
    }

    /// The end (exclusive) of the run from `start` whose units all carry one of `bits`.
    func runEnd(from start: Int, with bits: UInt16) -> Int {
        runEnd(from: start, carrying: bits, inverted: false)
    }

    /// The end (exclusive) of the run from `start` of units that are neither whitespace nor carry `stops`.
    func runEnd(from start: Int, stoppingAt stops: UInt16) -> Int {
        runEnd(from: start, carrying: Class.space | stops, inverted: true)
    }

    /// Scans `classes` through a buffer pointer: this loop is where every pass spends its time.
    private func runEnd(from start: Int, carrying bits: UInt16, inverted: Bool) -> Int {
        classes.withUnsafeBufferPointer { buffer in
            var index = start
            while index < buffer.count, (buffer[index] & bits != 0) != inverted {
                index += 1
            }
            return index
        }
    }

    func maskURLUserinfo() -> String? {
        guard presence & Class.colon != 0 else { return nil }
        var result = ""
        var copied = 0
        var index = 0
        while index < codes.count {
            guard has(Class.scheme, at: index) else {
                index += 1
                continue
            }
            let schemeEnd = runEnd(from: index, with: Class.scheme)
            // The scheme starts at the run's first letter and must run up to `://`.
            guard hasPrefix(Self.schemeSeparator, at: schemeEnd),
                  let first = (index ..< schemeEnd).first(where: { has(Class.letter, at: $0) })
            else {
                index = schemeEnd
                continue
            }
            let userStart = schemeEnd + 3
            let userEnd = runEnd(from: userStart, stoppingAt: Class.userinfoStop)
            guard userEnd > userStart, userEnd < codes.count, codes[userEnd] == UInt8(ascii: "@") else {
                index = userStart
                continue
            }
            result += slice(copied ..< userStart) + SecretRedactor.mask + "@"
            copied = userEnd + 1
            index = copied
        }
        return copied == 0 ? nil : result + slice(copied ..< codes.count)
    }

    func maskAuthSchemes() -> String? {
        guard presence & Class.authStart != 0 else { return nil }
        var result = ""
        var copied = 0
        var index = 0
        while index < codes.count {
            guard has(Class.authStart, at: index), index == 0 || !has(Class.word, at: index - 1),
                  let scheme = Self.authSchemes.first(where: { hasPrefix($0, at: index) })
            else {
                index += 1
                continue
            }
            let spaceStart = index + scheme.count
            let spaceEnd = runEnd(from: spaceStart, with: Class.space)
            let tokenEnd = runEnd(from: spaceEnd, stoppingAt: Class.tokenStop)
            guard spaceEnd > spaceStart, tokenEnd > spaceEnd else {
                index += 1
                continue
            }
            // `Token` is also a plain word: only a token of 12 or more characters after it is a credential.
            let isPlainWord = scheme.first == UInt8(ascii: "T") && characterCount(spaceEnd ..< tokenEnd) < 12
            if !isPlainWord, slice(spaceEnd ..< tokenEnd) != SecretRedactor.mask {
                result += slice(copied ..< spaceEnd) + SecretRedactor.mask
                copied = tokenEnd
            }
            index = tokenEnd
        }
        return copied == 0 ? nil : result + slice(copied ..< codes.count)
    }

    func maskKeyValues() -> String? {
        guard presence & Class.separator != 0 else { return nil }
        var result = ""
        var copied = 0
        var index = 0
        while index < codes.count {
            guard has(Class.key, at: index) else {
                index += 1
                continue
            }
            let keyEnd = runEnd(from: index, with: Class.key)
            // The separator is checked first (it is one unit away), then the fragment, and only a sensitive key's
            // value is scanned: scanning the value after every `x=` is quadratic on `a=a=a=…` (no whitespace or
            // stop between), 4.7 s for 64 KB.
            guard let valueStart = valueStart(after: keyEnd),
                  Self.keyFragments.contains(where: slice(index ..< keyEnd).lowercased().contains)
            else {
                index = keyEnd
                continue
            }
            let valueEnd = runEnd(from: valueStart, stoppingAt: Class.valueStop)
            guard valueEnd > valueStart else {
                index = keyEnd
                continue
            }
            let value = valueStart ..< valueEnd
            if !hasPrefix(Self.deviceReference, at: value.lowerBound), slice(value) != SecretRedactor.mask {
                result += slice(copied ..< value.lowerBound) + SecretRedactor.mask
                copied = value.upperBound
            }
            index = value.upperBound
        }
        return copied == 0 ? nil : result + slice(copied ..< codes.count)
    }

    /// After a key ending at `keyEnd`: `"?\s*[:=]\s*"?`; the index where the value would start.
    private func valueStart(after keyEnd: Int) -> Int? {
        let quote = UInt8(ascii: "\"")
        var index = keyEnd
        if index < codes.count, codes[index] == quote {
            index += 1
        }
        index = runEnd(from: index, with: Class.space)
        guard index < codes.count, codes[index] == UInt8(ascii: ":") || codes[index] == UInt8(ascii: "=") else {
            return nil
        }
        index = runEnd(from: index + 1, with: Class.space)
        if index < codes.count, codes[index] == quote {
            index += 1
        }
        return index
    }

    /// Characters in `range`: units, except that a `•` read as bytes is three units and one character.
    private func characterCount(_ range: Range<Int>) -> Int {
        range.count(where: { codes[$0] < 0x80 || codes[$0] == 0xE2 })
    }

    private func hasPrefix(_ prefix: [UInt8], at index: Int) -> Bool {
        guard index + prefix.count <= codes.count else { return false }
        return prefix.indices.allSatisfy { codes[index + $0] == prefix[$0] }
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
        guard text.utf8.contains(UInt8(ascii: "{")) else { return [Segment(text: text, isTemplate: false)] }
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

    /// ``mask(in:)`` for ASCII-only text, whose UTF-8 bytes are its characters, given its runs 20 or more long:
    /// shorter runs are never masked (an AWS key id is 20 characters, every other rule needs 24).
    static func mask(_ text: String, bytes: [UInt8], runs: [Range<Int>]) -> String {
        var result = ""
        var copied = 0
        for run in runs {
            guard let replacement = bytes
                .withUnsafeBufferPointer({ maskedASCII(UnsafeBufferPointer(rebasing: $0[run])) })
            else { continue }
            result += utf8Text(bytes[copied ..< run.lowerBound]) + replacement
            copied = run.upperBound
        }
        return copied == 0 ? text : result + utf8Text(bytes[copied...])
    }

    /// ``masked(_:)`` for a run of ASCII bytes, `nil` when it stays as it is. Same rules, read on the bytes.
    private static func maskedASCII(_ run: UnsafeBufferPointer<UInt8>) -> String? {
        if run.count == 20, isAWSKeyID(utf8Text(run)) {
            return SecretRedactor.mask
        }
        guard run.count >= SecretRedactor.minimumTokenLength,
              !(run.count == 36 && isUUID(utf8Text(run)))
        else { return nil }
        let table = byteKinds
        var seen: UInt8 = 0
        var longestPiece = 0
        var piece = 0
        for byte in run {
            let kind = table[Int(byte)]
            seen |= kind
            if kind & ByteKind.slash != 0 {
                piece = 0
            } else {
                piece += 1
                if piece > longestPiece {
                    longestPiece = piece
                }
            }
        }
        if seen & ByteKind.base64Mix == ByteKind.base64Mix, longestPiece >= 20 {
            return SecretRedactor.mask
        }
        return seen & ByteKind.hex != 0 ? maskingHexStretches(run, kinds: table) : nil
    }

    /// Hex stretches of 24 or more become the mask; `nil` when there is none.
    private static func maskingHexStretches(_ run: UnsafeBufferPointer<UInt8>, kinds table: [UInt8]) -> String? {
        var result = ""
        var copied = 0
        var start = 0
        for index in 0 ... run.count {
            if index < run.count, table[Int(run[index])] & ByteKind.hex != 0 {
                continue
            }
            if index - start >= SecretRedactor.minimumTokenLength {
                result += utf8Text(UnsafeBufferPointer(rebasing: run[copied ..< start]))
                    + SecretRedactor.mask
                copied = index
            }
            start = index + 1
        }
        guard copied > 0 else { return nil }
        return result + utf8Text(UnsafeBufferPointer(rebasing: run[copied...]))
    }

    private enum ByteKind {
        static let upper: UInt8 = 1
        static let lower: UInt8 = 2
        static let digit: UInt8 = 4
        static let hex: UInt8 = 8
        static let slash: UInt8 = 16
        static let base64Mix = upper | lower | digit
    }

    /// Each ASCII byte's ``ByteKind`` bits (the same tests as `Character.isUppercase`, `isLowercase`, `isNumber`,
    /// `isHexDigit` on ASCII).
    private static let byteKinds: [UInt8] = (0 ..< 128).map { code in
        let character = Character(Unicode.Scalar(UInt8(code)))
        var kind: UInt8 = 0
        if character.isUppercase {
            kind |= ByteKind.upper
        }
        if character.isLowercase {
            kind |= ByteKind.lower
        }
        if character.isNumber {
            kind |= ByteKind.digit
        }
        if character.isHexDigit {
            kind |= ByteKind.hex
        }
        if character == "/" {
            kind |= ByteKind.slash
        }
        return kind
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

    /// `channel` with its name and config redacted (ADR 0040 §6, §8). Credential names survive as reference names;
    /// a `public_key` of 64 hex characters (Discord's Ed25519 application key, public by design, which a restore
    /// needs) is kept as written, though the hex-run rule would mask it.
    func redact(_ channel: BackupDocument.ApprovalChannelEntry) -> BackupDocument.ApprovalChannelEntry {
        var copy = channel
        copy.name = redact(channel.name)
        copy.config = redact(.object(channel.config)).objectValue ?? [:]
        if let key = channel.config["public_key"]?.stringValue, key.count == 64, key.allSatisfy(\.isHexDigit) {
            copy.config["public_key"] = .string(key)
        }
        return copy
    }

    /// `backup` with its Flows, dashboards, approval channels, home names, settings values, credential notes and
    /// table rows redacted. Home refs are structural and kept.
    func redact(_ backup: BackupDocument) -> BackupDocument {
        var result = backup
        result.flows = backup.flows.map(redact)
        result.dashboards = backup.dashboards.map(redact)
        result.capabilityAliases = backup.capabilityAliases.map(redact)
        result.approvalChannels = backup.approvalChannels.map(redact)
        result.homes = backup.homes.map { entry in
            var copy = entry
            copy.name = redact(entry.name)
            return copy
        }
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

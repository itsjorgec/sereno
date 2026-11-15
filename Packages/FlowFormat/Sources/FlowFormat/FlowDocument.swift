// FlowDocument — the decoded shape of a `.flow.json` export, mirroring the schema field for field
// (PRD §10, `Schema/flow.v1.schema.json`).
//
// Every nested object the schema marks `"additionalProperties": false` rejects unknown keys at
// decode time, throwing `FlowFormatError.unknownKey(path:)` (schema description: this is one of the
// invariants JSON Schema validation alone would catch, but a hand-rolled decode must reimplement
// since this codec does not run the schema through a JSON Schema validator).
//
// `encode(to:)` is left to the compiler's Encodable synthesis for every nested type below — each
// type's `CodingKeys` names match its stored properties exactly, so synthesis produces the same
// result a hand-written encoder would — except `FlowDocument` itself, which writes `deviceRefs` by
// hand (see that `encode(to:)` for why). `FlowFormat.encode(_:)` formats the result with
// `.sortedKeys` for a deterministic byte stream regardless of any dictionary's iteration order.
import FlowEngine

/// The full contents of a `.flow.json` document (PRD §10, schema top level).
public struct FlowDocument: Sendable, Hashable, Codable {
    /// Must equal `FlowFormat.formatIdentifier`; checked by `FlowFormat.decode(_:)`, not here (this
    /// initializer accepts any string so a wrong-format document can still be decoded and inspected).
    public var format: String
    /// The schema version this document conforms to; checked by `FlowFormat.decode(_:)`.
    public var formatVersion: Int
    /// The Flow's own metadata (schema `$defs.flow`).
    public var flow: FlowHeader
    /// The Flow's nodes, in declaration order (schema `$defs.action`, `minItems: 1`).
    public var actions: [ActionEntry]
    /// The Flow's connections; reuses `FlowEngine.Edge` (schema `$defs.edge`, coding keys
    /// `from`/`port`/`to`, matching `Edge.CodingKeys`).
    public var edges: [Edge]
    /// Symbolic device references keyed by ref slug (schema `device_refs`), resolved on import via a
    /// mapping sheet.
    public var deviceRefs: [Slug: DeviceRef]?
    /// Symbolic credential names referenced as `{{ credentials.<name> }}` in action configs (schema
    /// `credential_refs`).
    public var credentialRefs: [Slug]?
    /// The minimum app version and backend list the Flow needs (schema `$defs.requires`).
    public var requires: Requirements?

    /// Creates a document. `format`/`formatVersion` default to this build's own identifier and
    /// version, which is what `FlowExporter` always wants.
    public init(
        format: String = FlowFormat.formatIdentifier,
        formatVersion: Int = FlowFormat.formatVersion,
        flow: FlowHeader,
        actions: [ActionEntry],
        edges: [Edge] = [],
        deviceRefs: [Slug: DeviceRef]? = nil,
        credentialRefs: [Slug]? = nil,
        requires: Requirements? = nil
    ) {
        self.format = format
        self.formatVersion = formatVersion
        self.flow = flow
        self.actions = actions
        self.edges = edges
        self.deviceRefs = deviceRefs
        self.credentialRefs = credentialRefs
        self.requires = requires
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case format
        case formatVersion = "format_version"
        case flow, actions, edges
        case deviceRefs = "device_refs"
        case credentialRefs = "credential_refs"
        case requires
    }

    /// Decodes a document, rejecting any top-level key the schema does not list and any nested
    /// `additionalProperties: false` violation inside `actions[]`, `edges[]` or `device_refs{}`
    /// (schema top level, `$defs.action`, `$defs.edge`, `$defs.deviceRef`).
    public init(from decoder: any Decoder) throws {
        try rejectingUnknownKeys(decoder, as: CodingKeys.self)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        flow = try container.decode(FlowHeader.self, forKey: .flow)
        actions = try FlowDocument.decodeActions(container)
        edges = try FlowDocument.decodeEdges(container)
        deviceRefs = try FlowDocument.decodeDeviceRefs(container)
        credentialRefs = try container.decodeIfPresent([Slug].self, forKey: .credentialRefs)
        requires = try container.decodeIfPresent(Requirements.self, forKey: .requires)
    }

    /// Encodes a document.
    ///
    /// Every nested type but `deviceRefs` is left to the compiler's Encodable synthesis (see the file
    /// header). `deviceRefs` needs a hand-written encode because the standard library's `Dictionary`
    /// only special-cases `String` and `Int` keys as a JSON object; any other `Hashable & Encodable`
    /// key — `Slug` here — instead encodes as a flat `[key, value, key, value, …]` array, which is
    /// not what the schema's `device_refs` object requires and does not round-trip through this
    /// type's own `init(from:)`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(flow, forKey: .flow)
        try container.encode(actions, forKey: .actions)
        try container.encode(edges, forKey: .edges)
        if let deviceRefs {
            var refsContainer = container.nestedContainer(keyedBy: AnyCodingKey.self, forKey: .deviceRefs)
            for (slug, ref) in deviceRefs {
                if let key = AnyCodingKey(stringValue: slug.rawValue) {
                    try refsContainer.encode(ref, forKey: key)
                }
            }
        }
        try container.encodeIfPresent(credentialRefs, forKey: .credentialRefs)
        try container.encodeIfPresent(requires, forKey: .requires)
    }

    /// Decodes `actions[]` one element at a time so an `unknownKey` thrown by `ActionEntry` can be
    /// re-reported with its array index (schema `$defs.action`).
    private static func decodeActions(_ container: KeyedDecodingContainer<CodingKeys>) throws -> [ActionEntry] {
        var actionsContainer = try container.nestedUnkeyedContainer(forKey: .actions)
        var result: [ActionEntry] = []
        var index = 0
        while !actionsContainer.isAtEnd {
            do {
                try result.append(actionsContainer.decode(ActionEntry.self))
            } catch let FlowFormatError.unknownKey(key) {
                throw FlowFormatError.unknownKey(path: "actions[\(index)].\(key)")
            }
            index += 1
        }
        return result
    }

    /// Decodes `edges[]` one element at a time: `Edge` (from `FlowEngine`) has no unknown-key check
    /// of its own, so this checks each element's keys against `Edge.CodingKeys` before decoding it
    /// (schema `$defs.edge`).
    private static func decodeEdges(_ container: KeyedDecodingContainer<CodingKeys>) throws -> [Edge] {
        var edgesContainer = try container.nestedUnkeyedContainer(forKey: .edges)
        var result: [Edge] = []
        var index = 0
        while !edgesContainer.isAtEnd {
            let elementDecoder = try edgesContainer.superDecoder()
            do {
                // `Edge.CodingKeys` (public, from `FlowEngine`) is a plain `CodingKey` enum, not
                // `CaseIterable`, so its allowed key set is spelled out here rather than derived.
                try rejectingUnknownKeys(elementDecoder, allowing: ["from", "port", "to"])
                try result.append(Edge(from: elementDecoder))
            } catch let FlowFormatError.unknownKey(key) {
                throw FlowFormatError.unknownKey(path: "edges[\(index)].\(key)")
            }
            index += 1
        }
        return result
    }

    /// Decodes `device_refs{}`, keyed by ref slug (schema `device_refs`, `$defs.deviceRef`).
    private static func decodeDeviceRefs(_ container: KeyedDecodingContainer<CodingKeys>) throws -> [Slug: DeviceRef]? {
        guard container.contains(.deviceRefs) else { return nil }
        let refsContainer = try container.nestedContainer(keyedBy: AnyCodingKey.self, forKey: .deviceRefs)
        var result: [Slug: DeviceRef] = [:]
        for key in refsContainer.allKeys {
            guard let slug = Slug(rawValue: key.stringValue) else {
                // The coding path stops at `device_refs`: the key is the document's own text, unbounded, and the
                // error's description (path included) reaches the import alert. Only a fragment of it is quoted.
                throw DecodingError.dataCorrupted(DecodingError.Context(
                    codingPath: refsContainer.codingPath,
                    debugDescription: "Invalid device_refs key \"\(FlowFormat.displayFragment(key.stringValue))\"; "
                        + "expected [a-z][a-z0-9_]*"
                ))
            }
            let refDecoder = try refsContainer.superDecoder(forKey: key)
            do {
                result[slug] = try DeviceRef(from: refDecoder)
            } catch let FlowFormatError.unknownKey(badKey) {
                throw FlowFormatError.unknownKey(path: "device_refs.\(slug).\(badKey)")
            }
        }
        return result
    }
}

// MARK: - Nested types

public extension FlowDocument {
    /// The `flow` object: the Flow's own metadata, without its actions or edges (schema `$defs.flow`).
    struct FlowHeader: Sendable, Hashable, Codable {
        public var slug: Slug
        public var name: String
        public var description: String?
        public var tags: [String]?
        /// The action whose output is this Flow's return value (D-06). Must name an existing action;
        /// enforced by `Flow.validate()`, not by this type.
        public var returnAction: Slug?

        public init(
            slug: Slug,
            name: String,
            description: String? = nil,
            tags: [String]? = nil,
            returnAction: Slug? = nil
        ) {
            self.slug = slug
            self.name = name
            self.description = description
            self.tags = tags
            self.returnAction = returnAction
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case slug, name, description, tags
            case returnAction = "return_action"
        }

        public init(from decoder: any Decoder) throws {
            try rejectingUnknownKeys(decoder, as: CodingKeys.self, prefix: "flow.")
            let container = try decoder.container(keyedBy: CodingKeys.self)
            slug = try container.decode(Slug.self, forKey: .slug)
            name = try container.decode(String.self, forKey: .name)
            description = try container.decodeIfPresent(String.self, forKey: .description)
            tags = try container.decodeIfPresent([String].self, forKey: .tags)
            returnAction = try container.decodeIfPresent(Slug.self, forKey: .returnAction)
        }
    }

    /// One `actions[]` entry (schema `$defs.action`).
    struct ActionEntry: Sendable, Hashable, Codable {
        public var slug: Slug
        public var type: ActionType
        public var name: String
        /// Free-form, shaped per action type (PRD §7); the schema places no key restriction here.
        public var config: [String: JSONValue]
        public var position: Point
        public var notes: String?
        public var enabled: Bool?

        public init(
            slug: Slug,
            type: ActionType,
            name: String,
            config: [String: JSONValue] = [:],
            position: Point = .zero,
            notes: String? = nil,
            enabled: Bool? = nil
        ) {
            self.slug = slug
            self.type = type
            self.name = name
            self.config = config
            self.position = position
            self.notes = notes
            self.enabled = enabled
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case slug, type, name, config, position, notes, enabled
        }

        public init(from decoder: any Decoder) throws {
            try rejectingUnknownKeys(decoder, as: CodingKeys.self)
            let container = try decoder.container(keyedBy: CodingKeys.self)
            slug = try container.decode(Slug.self, forKey: .slug)
            type = try container.decode(ActionType.self, forKey: .type)
            name = try container.decode(String.self, forKey: .name)
            config = try container.decode([String: JSONValue].self, forKey: .config)
            position = try container.decode(Point.self, forKey: .position)
            notes = try container.decodeIfPresent(String.self, forKey: .notes)
            enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
        }
    }

    /// One `device_refs` entry: everything the mapping sheet needs to ask "which of your devices is
    /// this?" (schema `$defs.deviceRef`).
    struct DeviceRef: Sendable, Hashable, Codable {
        public var type: String
        public var capabilities: [String]
        public var hint: String

        public init(type: String, capabilities: [String], hint: String) {
            self.type = type
            self.capabilities = capabilities
            self.hint = hint
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case type, capabilities, hint
        }

        public init(from decoder: any Decoder) throws {
            try rejectingUnknownKeys(decoder, as: CodingKeys.self)
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            capabilities = try container.decode([String].self, forKey: .capabilities)
            hint = try container.decode(String.self, forKey: .hint)
        }
    }

    /// The `requires` object: the minimum app version and backend the Flow needs (schema
    /// `$defs.requires`).
    struct Requirements: Sendable, Hashable, Codable {
        public var appMinVersion: String
        public var backends: [String]

        public init(appMinVersion: String, backends: [String]) {
            self.appMinVersion = appMinVersion
            self.backends = backends
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case appMinVersion = "app_min_version"
            case backends
        }

        public init(from decoder: any Decoder) throws {
            try rejectingUnknownKeys(decoder, as: CodingKeys.self, prefix: "requires.")
            let container = try decoder.container(keyedBy: CodingKeys.self)
            appMinVersion = try container.decode(String.self, forKey: .appMinVersion)
            backends = try container.decode([String].self, forKey: .backends)
        }
    }
}

// MARK: - Unknown-key checking

/// A `CodingKey` that accepts any string, used to enumerate an object's actual JSON keys so they can
/// be checked against a type's declared `CodingKeys` (mirrors `FlowEngine`'s internal
/// `StringCodingKey`, which is not `public`).
private struct AnyCodingKey: CodingKey {
    let stringValue: String
    var intValue: Int? {
        nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        nil
    }
}

/// Throws `FlowFormatError.unknownKey` for the first JSON key in `decoder`'s object that `Keys`
/// cannot represent — the hand-rolled equivalent of every `"additionalProperties": false` object the
/// schema defines (PRD §10). `prefix` is prepended to the offending key when it is already known
/// (e.g. `"flow."`, `"requires."`); callers that decode a collection (`actions[]`, `edges[]`,
/// `device_refs{}`) instead catch the bare key and re-throw it qualified with the index or ref slug.
private func rejectingUnknownKeys<Keys: CodingKey & CaseIterable>(
    _ decoder: any Decoder,
    as _: Keys.Type,
    prefix: String = ""
) throws {
    try rejectingUnknownKeys(decoder, allowing: Set(Keys.allCases.map(\.stringValue)), prefix: prefix)
}

/// Throws `FlowFormatError.unknownKey` for the first JSON key in `decoder`'s object not in `allowed`.
/// Used directly for `FlowEngine.Edge`, whose public `CodingKeys` is not `CaseIterable`.
private func rejectingUnknownKeys(
    _ decoder: any Decoder,
    allowing allowed: Set<String>,
    prefix: String = ""
) throws {
    let container = try decoder.container(keyedBy: AnyCodingKey.self)
    for key in container.allKeys where !allowed.contains(key.stringValue) {
        throw FlowFormatError.unknownKey(path: prefix + key.stringValue)
    }
}

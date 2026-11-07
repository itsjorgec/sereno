// FlowExporter — turns a `Flow` into a `.flow.json` document (PRD §10).
import FlowEngine

/// Builds a `.flow.json` document from a `Flow` (PRD §10).
public enum FlowExporter {
    /// Converts `flow` to a `FlowDocument`.
    ///
    /// `deviceRefs` maps a raw device id found under a `device_id` (string) or `device_ids` (array of
    /// strings) config key to the symbolic ref and `DeviceRef` metadata the mapping sheet will show on
    /// import; every id it recognises is replaced by `"$device.<ref>"` in the exported config, and the
    /// distinct refs used are collected into `device_refs`. A string already starting with
    /// `DeviceReference.prefix` is assumed already symbolic and left untouched. Throws
    /// `FlowFormatError.unmappedDevice` for a raw id `deviceRefs` does not recognise, so an export can
    /// never carry a raw device id (PRD §10).
    ///
    /// `credential_refs` is derived independently by scanning every config string, at any depth, for
    /// `{{ credentials.<name> }}`-style references. `requires` is
    /// `{ app_min_version: FlowFormat.appMinVersion(for: [flow]), backends: FlowFormat.exportedBackends }`: the
    /// floor `exportedAppMinVersion`, raised when a Device Event or Device Action uses a capability set v2 slug
    /// (ADR 0034 §8).
    /// `flow.description` / `flow.tags` and an action's `notes` are emitted only when non-empty, and
    /// `enabled` only when `false` — the schema allows all of them to be absent. Exports carry no run
    /// history and no secrets by construction: nothing in the `Flow` model holds either.
    public static func document(
        from flow: Flow,
        deviceRefs: (String) -> (ref: Slug, device: FlowDocument.DeviceRef)?
    ) throws -> FlowDocument {
        var collectedRefs: [Slug: FlowDocument.DeviceRef] = [:]
        var actionEntries: [FlowDocument.ActionEntry] = []
        actionEntries.reserveCapacity(flow.actions.count)
        for action in flow.actions {
            let config = try exportingConfig(action.config, deviceRefs: deviceRefs, collected: &collectedRefs)
            actionEntries.append(FlowDocument.ActionEntry(
                slug: action.slug,
                type: action.type,
                name: action.name,
                config: config,
                position: action.position,
                notes: action.notes.isEmpty ? nil : action.notes,
                enabled: action.enabled ? nil : false
            ))
        }

        let header = FlowDocument.FlowHeader(
            slug: flow.slug,
            name: flow.name,
            description: flow.description.isEmpty ? nil : flow.description,
            tags: flow.tags.isEmpty ? nil : flow.tags,
            returnAction: flow.returnAction
        )

        let credentials = credentialRefs(in: flow.actions.map(\.config))

        // Belt and braces for PRD §10 "Export never includes … raw device IDs": the symbolizing pass
        // above only knows the `device_id` / `device_ids` keys, so a raw id typed anywhere else in a
        // config (a Transform template, an HTTP body) is caught here before the document leaves.
        for entry in actionEntries {
            if let rawID = firstRawDeviceID(in: .object(entry.config)) {
                throw FlowFormatError.unmappedDevice(id: rawID)
            }
        }

        return FlowDocument(
            flow: header,
            actions: actionEntries,
            edges: flow.edges,
            deviceRefs: collectedRefs.isEmpty ? nil : collectedRefs,
            credentialRefs: credentials.isEmpty ? nil : credentials,
            requires: FlowDocument.Requirements(
                appMinVersion: FlowFormat.appMinVersion(for: [flow]),
                backends: FlowFormat.exportedBackends
            )
        )
    }

    // MARK: - Device refs

    /// Symbolizes the `device_id` / `device_ids` entries of one action's config, if present
    /// (PRD §10). The Device Event sentinel `"any"` names no device and is kept as is (ADR 0032 §2).
    private static func exportingConfig(
        _ config: [String: JSONValue],
        deviceRefs: (String) -> (ref: Slug, device: FlowDocument.DeviceRef)?,
        collected: inout [Slug: FlowDocument.DeviceRef]
    ) throws -> [String: JSONValue] {
        var result = config
        if case let .string(text)? = config["device_id"], !text.hasPrefix(DeviceReference.prefix),
           text != DeviceEventConfig.anyDevice
        {
            result["device_id"] = try symbolizing(text, deviceRefs: deviceRefs, collected: &collected)
        }
        if case let .array(elements)? = config["device_ids"] {
            var symbolized: [JSONValue] = []
            symbolized.reserveCapacity(elements.count)
            for element in elements {
                guard case let .string(text) = element, !text.hasPrefix(DeviceReference.prefix) else {
                    symbolized.append(element)
                    continue
                }
                try symbolized.append(symbolizing(text, deviceRefs: deviceRefs, collected: &collected))
            }
            result["device_ids"] = .array(symbolized)
        }
        return result
    }

    /// Maps one raw device id through `deviceRefs`, recording the ref it resolves to, or throws
    /// `unmappedDevice` when the closure does not recognise it.
    private static func symbolizing(
        _ id: String,
        deviceRefs: (String) -> (ref: Slug, device: FlowDocument.DeviceRef)?,
        collected: inout [Slug: FlowDocument.DeviceRef]
    ) throws -> JSONValue {
        guard let mapped = deviceRefs(id) else {
            throw FlowFormatError.unmappedDevice(id: id)
        }
        collected[mapped.ref] = mapped.device
        return .string(DeviceReference.prefix + mapped.ref.rawValue)
    }

    // MARK: - Raw id guard

    /// The first string anywhere in `value` that is shaped like a `DeviceID`
    /// (`<backend>:<accessory>:<service>` with a known backend prefix), or `nil`.
    public static func firstRawDeviceID(in value: JSONValue) -> String? {
        switch value {
        case let .string(text):
            looksLikeRawDeviceID(text) ? text : nil
        case let .array(elements):
            elements.lazy.compactMap(firstRawDeviceID(in:)).first
        case let .object(members):
            members.values.lazy.compactMap(firstRawDeviceID(in:)).first
        case .null, .bool, .number:
            nil
        }
    }

    /// Backend prefixes whose ids must never appear in an export (PRD §10, §12).
    static let rawDeviceIDPrefixes = ["homekit:", "simulated:", "home_assistant:", "matter:"]

    private static func looksLikeRawDeviceID(_ text: String) -> Bool {
        guard rawDeviceIDPrefixes.contains(where: { text.hasPrefix($0) }) else { return false }
        return text.split(separator: ":", omittingEmptySubsequences: false).count == 3
    }

    // MARK: - Credential refs

    /// Every `{{ credentials.<name> }}`-style reference across `configs`, at any depth.
    private static func credentialRefs(in configs: [[String: JSONValue]]) -> [Slug] {
        var found: Set<Slug> = []
        for config in configs {
            for value in config.values {
                collectCredentialRefs(value, into: &found)
            }
        }
        return found.sorted()
    }

    private static func collectCredentialRefs(_ value: JSONValue, into found: inout Set<Slug>) {
        switch value {
        case let .string(text):
            found.formUnion(credentialReferences(in: text))
        case let .array(elements):
            for element in elements {
                collectCredentialRefs(element, into: &found)
            }
        case let .object(members):
            for member in members.values {
                collectCredentialRefs(member, into: &found)
            }
        case .null, .bool, .number:
            break
        }
    }

    /// Every `credentials.<name>` reference in `text` — a conservative textual scan for the literal
    /// `"credentials."` followed by a valid slug, not the template parser proper (which lands with
    /// the runner in a later slice).
    private static func credentialReferences(in text: String) -> Set<Slug> {
        let needle = Array("credentials.")
        let characters = Array(text)
        var found: Set<Slug> = []
        var index = 0
        while index < characters.count {
            let end = index + needle.count
            guard end <= characters.count, Array(characters[index ..< end]) == needle else {
                index += 1
                continue
            }
            var nameEnd = end
            while nameEnd < characters.count, isSlugContinuation(characters[nameEnd]) {
                nameEnd += 1
            }
            if let slug = Slug(rawValue: String(characters[end ..< nameEnd])) {
                found.insert(slug)
            }
            index = max(nameEnd, end + 1)
        }
        return found
    }

    private static func isSlugContinuation(_ character: Character) -> Bool {
        ("a" ... "z").contains(character) || ("0" ... "9").contains(character) || character == "_"
    }
}

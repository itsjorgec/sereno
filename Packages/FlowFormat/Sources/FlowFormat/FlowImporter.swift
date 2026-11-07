// FlowImporter — turns a decoded `.flow.json` document into a `Flow` (PRD §10).
import FlowEngine

/// The user's choice of a real device for each symbolic `$device.<ref>` in an imported document —
/// what PRD §10 calls the "mapping sheet" ("Living Room Lamp → pick one of your lights").
public struct DeviceMapping: Sendable {
    /// Symbolic device ref → the real device id `DeviceKit` addresses it by.
    public var devices: [Slug: String]

    public init(devices: [Slug: String] = [:]) {
        self.devices = devices
    }
}

/// Builds a `Flow` from an imported `.flow.json` document (PRD §10).
public enum FlowImporter {
    /// Throws `requiresNewerApp` when `document` requires a newer app than `appVersion` (ADR 0034 §8). Public so an
    /// import sheet can refuse a file before showing the mapping.
    public static func checkAppVersion(
        _ document: FlowDocument,
        appVersion: String = FlowFormat.currentAppVersion
    ) throws(FlowFormatError) {
        guard let required = document.requires?.appMinVersion,
              !FlowFormat.appVersion(appVersion, satisfies: required) else { return }
        throw .requiresNewerApp(required: FlowFormat.displayAppVersion(required))
    }

    /// Converts `document` to a `Flow`.
    ///
    /// Every `"$device.<ref>"` string in an action's config is replaced by `mapping.devices[ref]`
    /// when `mapping` has an entry for it, and left symbolic otherwise — the mapping sheet fills the
    /// rest in later. `returnAction` carries straight over.
    ///
    /// The Flow starts **disabled** (`enabled: false`) and at `version: 1`: PRD §10 does not say this
    /// — it is an orchestrator choice, flagged here and in the task report, so that nothing an
    /// imported Flow's triggers can fire before the user has reviewed it on the canvas.
    ///
    /// Validates `document` first (`FlowValidator.validate(_:)` — the same checks `Flow.validate()`
    /// runs, template syntax included) and throws `FlowFormatError.invalidDocument` with every finding
    /// when any of them is an **error**, before building anything. Warnings — off-path or unresolved
    /// template references, unreachable actions, cycles — do not block: the Flow imports disabled and
    /// the mapping sheet shows them (PRD §10, ADR 0022 §6).
    ///
    /// Before that, a document whose `requires.app_min_version` is newer than `appVersion` (default
    /// ``FlowFormat/currentAppVersion``) is refused with `FlowFormatError.requiresNewerApp` ("This Flow needs Sereno
    /// 0.2.0 or newer."), ADR 0034 §8. An unparsable version is accepted (``FlowFormat/appVersion(_:satisfies:)``).
    public static func flow(
        from document: FlowDocument,
        mapping: DeviceMapping = .init(devices: [:]),
        flowID: FlowID = FlowID(),
        appVersion: String = FlowFormat.currentAppVersion
    ) throws -> Flow {
        try checkAppVersion(document, appVersion: appVersion)
        let issues = FlowValidator.validate(document)
        guard !issues.contains(where: { $0.severity == .error }) else {
            throw FlowFormatError.invalidDocument(issues)
        }

        let actions = document.actions.map { entry in
            Action(
                slug: entry.slug,
                type: entry.type,
                name: entry.name,
                config: entry.config.mapValues { resolvingDeviceRefs($0, mapping: mapping) },
                position: entry.position,
                notes: entry.notes ?? "",
                enabled: entry.enabled ?? true
            )
        }

        return Flow(
            id: flowID,
            slug: document.flow.slug,
            name: document.flow.name,
            description: document.flow.description ?? "",
            enabled: false,
            version: 1,
            tags: document.flow.tags ?? [],
            actions: actions,
            edges: document.edges,
            returnAction: document.flow.returnAction
        )
    }

    /// Replaces every `"$device.<ref>"` string `mapping` resolves; leaves the rest symbolic
    /// (PRD §10).
    private static func resolvingDeviceRefs(_ value: JSONValue, mapping: DeviceMapping) -> JSONValue {
        switch value {
        case .string:
            guard let ref = DeviceReference.ref(in: value), let deviceID = mapping.devices[ref] else {
                return value
            }
            return .string(deviceID)
        case let .array(elements):
            return .array(elements.map { resolvingDeviceRefs($0, mapping: mapping) })
        case let .object(members):
            return .object(members.mapValues { resolvingDeviceRefs($0, mapping: mapping) })
        case .null, .bool, .number:
            return value
        }
    }
}

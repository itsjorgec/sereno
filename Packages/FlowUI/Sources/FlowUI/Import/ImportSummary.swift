// ImportSummary — the import sheet's "What it does" section (D-134, security review 2026-11-15): what a Flow
// document will do once enabled, read from `actions[].config` rather than from the document's own claims
// (`device_refs`, `credential_refs`), which a hand-written file can leave out. Pure and UIKit-free; tested in
// `ImportPlanTests`.

import DeviceKit
import FlowEngine
import FlowFormat
import Foundation

/// What a Flow document does: the devices it writes to, the hosts it calls, the credentials it sends where, its
/// webhooks and any raw device id it carries. One line per kind; a kind with nothing to say has no line.
public struct ImportSummary: Sendable, Hashable {
    /// One line of the section.
    public struct Line: Sendable, Hashable, Identifiable {
        public enum Kind: String, Sendable, Hashable, CaseIterable {
            case writes, calls, credentials, webhooks, rawDeviceID
        }

        public var kind: Kind
        public var text: String
        /// Drawn in the warning colour: a lock, garage door or security system write, an insecure TLS call, a raw
        /// device id.
        public var isWarning: Bool

        public var id: Kind {
            kind
        }
    }

    /// The most items one line names before "+N".
    static let maxItems = 6

    public let lines: [Line]
    /// One slug per Run Command step, in action order (D-168 "Runs the script ookla_speedtest").
    public let scripts: [String]

    /// "Runs the script " before each of ``scripts`` (the slug is drawn in monospace).
    public static let scriptPrefix = "Runs the script "

    public var isEmpty: Bool {
        lines.isEmpty && scripts.isEmpty
    }

    /// The line of `kind`, if there is one.
    public func line(_ kind: Line.Kind) -> Line? {
        lines.first { $0.kind == kind }
    }

    /// Reads `document`'s configs; `rows` name the devices a `$device.<ref>` is mapped to (the mapped device's name
    /// and type), falling back to the ref's hint and declared type.
    public init(document: FlowDocument, rows: [ImportDeviceRow]) {
        var writes: [Item] = []
        var calls: [Item] = []
        var sends: [Item] = []
        var hooks: [Item] = []
        var rawIn: [Item] = []
        var scripts: [String] = []
        let byRef = Dictionary(rows.map { ($0.ref, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in document.actions {
            let config = entry.config
            switch entry.type {
            case .deviceAction, .deviceEvent:
                if Self.deviceStrings(config).contains(where: FlowValidator.isRawDeviceID) {
                    rawIn.append(Item(text: Self.fragment(entry.name), warning: true))
                }
                if entry.type == .deviceAction {
                    writes += Self.writes(config, byRef)
                }
            case .httpRequest:
                let host = Self.host(ofURL: config["url"]?.stringValue ?? "")
                let insecure = config["insecure_tls"] == .bool(true)
                calls.append(Item(text: insecure ? "\(host) (insecure TLS)" : host, warning: insecure))
                for name in Self.credentialNames(in: .object(config)) {
                    sends.append(Item(text: "\(Self.fragment(name)) → \(host)", warning: false))
                }
            case .webhook:
                let path = Self.fragment(config["path"]?.stringValue ?? "")
                let secret = config["secret"]?.stringValue ?? ""
                hooks.append(Item(
                    text: secret.isEmpty ? "/hooks/\(path) (no secret: Sereno generates one)" : "/hooks/\(path)",
                    warning: false
                ))
            case .schedule, .condition, .transform, .delay, .store, .notify, .sendToFlow, .approval:
                break
            case .runCommand:
                scripts.append(Self.fragment(RunCommandForm.slug(config)))
            }
        }
        var lines: [Line] = []
        func add(_ kind: Line.Kind, _ label: String, _ items: [Item]) {
            let merged = Self.merged(items)
            guard !merged.isEmpty else { return }
            lines.append(Line(
                kind: kind,
                text: label + Self.list(merged.map(\.text)),
                isWarning: merged.contains(where: \.warning)
            ))
        }
        add(.writes, "Writes to: ", writes)
        add(.calls, "Calls: ", calls)
        add(.credentials, "Sends credentials: ", sends)
        add(.webhooks, "Webhooks: ", hooks)
        add(.rawDeviceID, "Uses a raw device id, which the mapping cannot change: ", rawIn)
        self.lines = lines
        self.scripts = scripts
    }

    // MARK: Items

    private struct Item: Hashable {
        var text: String
        var warning: Bool
    }

    /// Duplicates folded in first-seen order; a duplicate that warns makes the kept item warn.
    private static func merged(_ items: [Item]) -> [Item] {
        var result: [Item] = []
        for item in items {
            if let index = result.firstIndex(where: { $0.text == item.text }) {
                result[index].warning = result[index].warning || item.warning
            } else {
                result.append(item)
            }
        }
        return result
    }

    /// Up to ``maxItems`` items, then "+N".
    static func list(_ items: [String]) -> String {
        let shown = items.prefix(maxItems).joined(separator: ", ")
        return items.count > maxItems ? "\(shown), +\(items.count - maxItems)" : shown
    }

    private static func fragment(_ text: String) -> String {
        FlowFormat.displayFragment(text)
    }

    // MARK: Devices

    /// `device_id`, or every string of `device_ids[]`.
    static func deviceStrings(_ config: [String: JSONValue]) -> [String] {
        switch (config["device_id"], config["device_ids"]) {
        case let (.string(id)?, _): [id]
        case let (_, .array(ids)?): ids.compactMap(\.stringValue)
        default: []
        }
    }

    /// One item per device a Device Action writes to: none in `get` mode, which only reads.
    private static func writes(_ config: [String: JSONValue], _ rows: [Slug: ImportDeviceRow]) -> [Item] {
        guard config["mode"]?.stringValue != DeviceActionConfig.Mode.get.rawValue else { return [] }
        let capability = config["capability"]?.stringValue ?? ""
        return deviceStrings(config).map { target in
            let device = describe(target, rows)
            return Item(
                text: "\(device.name) (\(capabilityName(capability)))",
                warning: isSensitive(capability: capability, deviceType: device.type)
            )
        }
    }

    /// The name to show for one device field string and the device type it is known to have.
    private static func describe(_ target: String, _ rows: [Slug: ImportDeviceRow]) -> (name: String, type: String?) {
        if let ref = DeviceReference.ref(in: .string(target)) {
            guard let row = rows[ref] else { return (fragment(ref.rawValue), nil) }
            if let device = row.selectedDevice {
                return (fragment(device.name), device.type.rawValue)
            }
            return (fragment(row.hint.isEmpty ? ref.rawValue : row.hint), row.type)
        }
        if target == DeviceActionConfig.anyDevice {
            return ("any device", DeviceActionConfig.anyDevice)
        }
        if Template.containsExpression(target) {
            return ("a device chosen when it runs", nil)
        }
        return ("a raw device id", nil)
    }

    /// The capability as the app names it, in lower case ("Target position" → "target position"); a template reads
    /// "a capability chosen when it runs".
    static func capabilityName(_ slug: String) -> String {
        if Template.containsExpression(slug) {
            return "a capability chosen when it runs"
        }
        guard let capability = Capability(string: slug), Capability.standard.contains(capability) else {
            return fragment(slug)
        }
        let name = capability.displayName
        // "CO₂" keeps its capitals; "Target position" reads "target position".
        let leadingCapitals = name.prefix(2).allSatisfy(\.isUppercase)
        return leadingCapitals ? name : name.prefix(1).lowercased() + name.dropFirst()
    }

    /// ADR 0038 §1's sensitive writes: `lock` or `security_system`, or `target_position` on a garage door or on
    /// "any device"; plus any `custom(…)` capability on a lock, security system, garage door or "any device".
    static func isSensitive(capability: String, deviceType: String?) -> Bool {
        switch capability {
        case Capability.lock.stringValue, Capability.securitySystem.stringValue:
            true
        case Capability.targetPosition.stringValue:
            deviceType == DeviceType.garageDoor.rawValue || deviceType == DeviceActionConfig.anyDevice
        default:
            // A custom (vendor) characteristic on a lock, alarm or garage door, or on "any device" (ADR 0038 note).
            if case .custom = Capability(string: capability) {
                [
                    DeviceType.lock.rawValue,
                    DeviceType.securitySystem.rawValue,
                    DeviceType.garageDoor.rawValue,
                    DeviceActionConfig.anyDevice,
                ].contains(deviceType)
            } else {
                false
            }
        }
    }

    // MARK: Hosts

    /// The host (and port) of an HTTP Request's `url`, a fragment at most; "an address chosen when it runs" when a
    /// template stands anywhere in the scheme or the host.
    static func host(ofURL url: String) -> String {
        let unknown = "an address chosen when it runs"
        let literal = url.range(of: "{{").map { String(url[..<$0.lowerBound]) } ?? url
        guard let schemeEnd = literal.range(of: "://") else { return unknown }
        let rest = literal[schemeEnd.upperBound...]
        let authorityEnd = rest.firstIndex { "/?#".contains($0) }
        // A template before the authority ends could change the host.
        guard authorityEnd != nil || literal.count == url.count else { return unknown }
        let authority = rest[..<(authorityEnd ?? rest.endIndex)]
        guard let components = URLComponents(string: String(literal[..<schemeEnd.upperBound]) + authority),
              let host = components.host, !host.isEmpty
        else { return unknown }
        let shown = components.port.map { "\(host):\($0)" } ?? host
        return fragment(shown)
    }

    // MARK: Credentials

    /// Every `credentials.<name>` inside a `{{ }}` string of `value`, in first-seen order.
    static func credentialNames(in value: JSONValue) -> [String] {
        var found: [String] = []
        func visit(_ value: JSONValue) {
            switch value {
            case let .string(text) where Template.containsExpression(text):
                for name in names(in: text) where !found.contains(name) {
                    found.append(name)
                }
            case let .array(elements):
                elements.forEach(visit)
            case let .object(members):
                members.keys.sorted().forEach { visit(members[$0] ?? .null) }
            case .string, .null, .bool, .number:
                break
            }
        }
        visit(value)
        return found
    }

    private static func names(in text: String) -> [String] {
        let marker = "credentials."
        var result: [String] = []
        var searchFrom = text.startIndex
        while let hit = text.range(of: marker, range: searchFrom ..< text.endIndex) {
            let end = text[hit.upperBound...].firstIndex { !isNameCharacter($0) } ?? text.endIndex
            searchFrom = end
            let precededByName = hit.lowerBound > text.startIndex
                && isNameCharacter(text[text.index(before: hit.lowerBound)])
            if end > hit.upperBound, !precededByName {
                result.append(String(text[hit.upperBound ..< end]))
            }
        }
        return result
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character == "_" || (character.isASCII && (character.isLetter || character.isNumber))
    }
}

public extension FlowImportPlan {
    /// What the Flow does, under the current mapping (D-134).
    var summary: ImportSummary {
        ImportSummary(document: document, rows: deviceRows)
    }
}

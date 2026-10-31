// SymbolicFlowExport — `FlowDocument`s for backups and diagnostics, where a device the hub does not know must not
// fail the whole export (ADR 0029 §3): every raw device id becomes `$device.<ref>`, the unknown ones
// `$device.unknown_<n>` with an "unknown device" ref.

import DeviceKit
import FlowEngine
import FlowFormat

/// Builds symbolic Flow documents against one device list.
public struct SymbolicFlowExport: Sendable {
    public typealias Ref = (ref: Slug, device: FlowDocument.DeviceRef)

    /// Symbolic refs by raw device id — the same derivation as the Flow export (device-name slug, made unique in
    /// device-id order; type, capabilities, `room · name` hint).
    public let known: [String: FlowDocument.DeviceRef]
    private let refs: [String: Slug]

    public init(devices: [Device]) {
        var taken: Set<Slug> = []
        var refs: [String: Slug] = [:]
        var known: [String: FlowDocument.DeviceRef] = [:]
        for device in devices.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
            let ref = Slug.derive(from: device.name).uniqued(against: taken)
            taken.insert(ref)
            refs[device.id.rawValue] = ref
            known[device.id.rawValue] = FlowDocument.DeviceRef(
                type: device.type.rawValue,
                capabilities: device.capabilities.map(\.stringValue),
                hint: [device.room, device.name].compactMap(\.self).joined(separator: " · ")
            )
        }
        self.refs = refs
        self.known = known
    }

    /// `flow` as a document; never throws for an unknown device.
    public func document(from flow: Flow) throws -> FlowDocument {
        var state = Symbolizer(refs: refs, known: known)
        var symbolic = flow
        symbolic.actions = flow.actions.map { action in
            var copy = action
            copy.config = state.symbolize(config: action.config)
            return copy
        }
        var document = try FlowExporter.document(from: symbolic) { _ in nil }
        document.deviceRefs = state.used.isEmpty ? nil : state.used
        return document
    }
}

/// Walks configs in key order (deterministic `unknown_<n>` numbering) replacing raw ids.
private struct Symbolizer {
    let refs: [String: Slug]
    let known: [String: FlowDocument.DeviceRef]
    var used: [Slug: FlowDocument.DeviceRef] = [:]
    var unknown: [String: Slug] = [:]

    static let unknownRef = FlowDocument.DeviceRef(type: "unknown", capabilities: [], hint: "unknown device")

    mutating func symbolize(config: [String: JSONValue]) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for key in config.keys.sorted() {
            guard let value = config[key] else { continue }
            // The Device Event sentinel "any" names no device (ADR 0032 §2).
            let isAnyDevice = key == "device_id" && value.stringValue == DeviceEventConfig.anyDevice
            result[key] = isAnyDevice ? value : symbolize(value, deviceKey: key == "device_id" || key == "device_ids")
        }
        return result
    }

    mutating func symbolize(_ value: JSONValue, deviceKey: Bool) -> JSONValue {
        switch value {
        case let .string(text):
            let isRaw = FlowExporter.firstRawDeviceID(in: value) != nil
            guard !text.hasPrefix(DeviceReference.prefix), deviceKey || isRaw else { return value }
            return .string(DeviceReference.prefix + ref(for: text).rawValue)
        case let .array(elements):
            return .array(elements.map { symbolize($0, deviceKey: deviceKey) })
        case let .object(members):
            return .object(symbolize(config: members))
        case .null, .bool, .number:
            return value
        }
    }

    mutating func ref(for id: String) -> Slug {
        if let ref = refs[id], let device = known[id] {
            used[ref] = device
            return ref
        }
        if let ref = unknown[id] {
            return ref
        }
        let base = Slug(rawValue: "unknown_\(unknown.count + 1)") ?? "unknown"
        let ref = base.uniqued(against: Array(refs.values) + Array(used.keys))
        unknown[id] = ref
        used[ref] = Self.unknownRef
        return ref
    }
}

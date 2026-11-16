import FlowEngine
import Foundation

/// The owner's name for one vendor characteristic, keyed by its type UUID and shared by every accessory that has it
/// (ADR 0037 §1 to §3): a name, an optional display unit, a kind, an optional standard capability to treat it as, and
/// the Writable and Hidden switches. It changes what people read, never a slug: a Flow, a log row or a query keeps
/// saying `custom(<UUID>)` (§4). Values stay raw: a List label and the unit are display only.
public struct CapabilityAlias: Sendable, Hashable {
    /// How the characteristic's value reads and what a write may carry (ADR 0037 §1). The spellings of ``slug`` are
    /// the ones the `capability_aliases` table and the `sereno.capability_aliases` document store.
    public enum Kind: Sendable, Hashable {
        case toggle
        case number(min: Double?, max: Double?, step: Double?)
        case text
        /// Raw value → label, in display order. Labels may be empty (a default built from HomeKit's valid values).
        case list([ListValue])

        public var slug: String {
            switch self {
            case .toggle: "toggle"
            case .number: "number"
            case .text: "text"
            case .list: "list"
            }
        }
    }

    /// One row of a List alias: the raw value as the document's object key spells it (`"1"`), and its label.
    public struct ListValue: Sendable, Hashable {
        public var raw: String
        public var label: String

        public init(raw: String, label: String) {
            self.raw = raw
            self.label = label
        }
    }

    public static let nameMaxLength = 64
    public static let unitMaxLength = 8
    /// The longest list label, in characters, after trimming; an empty label is allowed (the raw value shows then).
    public static let listLabelMaxLength = 64
    /// The longest raw list key, in characters, after trimming.
    public static let listRawMaxLength = 64
    /// The most rows a List alias holds.
    public static let listValuesMax = 256
    /// The most aliases one document holds (the validator enforces it).
    public static let maxAliases = 1000

    /// The characteristic type UUID, upper-cased: the string inside `custom(…)`.
    public var characteristic: String
    public var name: String
    public var unit: String?
    public var kind: Kind
    /// A standard capability the device also answers to (ADR 0037 §2); `nil` for a plain alias.
    public var treatAs: Capability?
    /// Whether a Device Action may write the characteristic (ADR 0037 §3). Off wherever an alias enters.
    public var writable: Bool
    /// Whether the row is left out of the device page, the Devices table and every picker (ADR 0037 §3).
    public var hidden: Bool

    /// `characteristic` is upper-cased, `name` trimmed, and an empty or blank `unit` becomes `nil`.
    public init(
        characteristic: String,
        name: String,
        unit: String? = nil,
        kind: Kind,
        treatAs: Capability? = nil,
        writable: Bool = false,
        hidden: Bool = false
    ) {
        self.characteristic = Self.canonical(characteristic)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.unit = unit.flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        self.kind = kind
        self.treatAs = treatAs
        self.writable = writable
        self.hidden = hidden
    }

    /// The slug this alias names: `custom(<characteristic>)`.
    public var capability: Capability {
        .custom(characteristic)
    }

    /// The canonical key form of a characteristic type UUID: trimmed and upper-cased.
    public static func canonical(_ characteristic: String) -> String {
        characteristic.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// The Number kind's bounds as a ``CapabilityRange`` (display and sliders), `nil` for any other kind or no bound.
    public var range: CapabilityRange? {
        guard case let .number(min, max, step) = kind else { return nil }
        let range = CapabilityRange(min: min, max: max, step: step)
        return range.isEmpty ? nil : range
    }
}

// MARK: - Values (ADR 0037 §1, §3)

public extension CapabilityAlias {
    /// Whether `value` may be written through this alias: it matches the kind (a boolean for Toggle; a finite number
    /// inside min and max for Number; a string for Text; one of the raw values for List) and, for a treated alias,
    /// also passes the standard capability's ``Capability/validate(_:)``. The one table for custom writes.
    func validate(_ value: JSONValue) -> Bool {
        accepts(value) && (treatAs?.validate(value) ?? true)
    }

    /// The kind check of ``validate(_:)`` alone.
    func accepts(_ value: JSONValue) -> Bool {
        switch kind {
        case .toggle:
            return value.boolValue != nil
        case let .number(min, max, _):
            guard let number = value.doubleValue, number.isFinite else { return false }
            return (min.map { number >= $0 } ?? true) && (max.map { number <= $0 } ?? true)
        case .text:
            return value.stringValue != nil
        case let .list(values):
            guard let key = Self.rawKey(of: value) else { return false }
            return values.contains { $0.raw == key }
        }
    }

    /// The label a List alias gives `value`, or `nil` when it has none (another kind, an unknown or unlabelled value).
    func label(for value: JSONValue) -> String? {
        guard case let .list(values) = kind, let key = Self.rawKey(of: value),
              let label = values.first(where: { $0.raw == key })?.label, !label.isEmpty
        else { return nil }
        return label
    }

    /// `value` as people read it under this alias: "On" / "Off" for a Toggle, the number and the unit for a Number
    /// ("42.6 W"), the label for a labelled List value, the text itself for Text; a value that does not fit the kind
    /// reads as its plain text. `CapabilityValueFormatter.placeholder` for null. Only ever drawn as text (§10).
    func text(_ value: JSONValue) -> String {
        if value.isNull {
            return CapabilityValueFormatter.placeholder
        }
        switch kind {
        case .toggle:
            if let flag = value.boolValue {
                return flag ? "On" : "Off"
            }
        case .number:
            if let number = value.doubleValue {
                return CapabilityValueFormatter.numberText(number) + unitSuffix
            }
        case .text:
            if let string = value.stringValue {
                return string
            }
        case .list:
            if let label = label(for: value) {
                return label + unitSuffix
            }
        }
        return Self.plainText(of: value) + unitSuffix
    }

    /// The key a value has in a List alias: an integral number without a fraction (`1` → `"1"`), any other number as
    /// Swift prints it, a string as itself, a boolean as `true` / `false`; `nil` for null, arrays and objects.
    static func rawKey(of value: JSONValue) -> String? {
        switch value {
        case let .number(number):
            guard number.isFinite else { return nil }
            if number == number.rounded(), abs(number) < 9_007_199_254_740_992 {
                return String(Int64(number))
            }
            return String(number)
        case let .string(string):
            return string
        case let .bool(flag):
            return flag ? "true" : "false"
        case .null, .array, .object:
            return nil
        }
    }

    private var unitSuffix: String {
        guard let unit else { return "" }
        return unit == "%" ? "%" : " " + unit
    }

    private static func plainText(of value: JSONValue) -> String {
        switch value {
        case let .string(string): string
        case let .number(number): CapabilityValueFormatter.numberText(number)
        case let .bool(flag): flag ? "true" : "false"
        case .null: CapabilityValueFormatter.placeholder
        case .array, .object: (try? String(data: JSONEncoder().encode(value), encoding: .utf8))
            ?? CapabilityValueFormatter.placeholder
        }
    }
}

// MARK: - Treat as (ADR 0037 §2)

public extension CapabilityAlias {
    /// The standard capabilities an alias of `kind` with `unit` may be treated as, in ``Capability/standard`` order:
    /// a Number as a standard number capability with the same stored unit ("°C" for temperatures), a Toggle as a
    /// standard boolean one. Text and List have none in this release. Writable ones (``Capability/isWritable``) are
    /// the popup's "Controls · needs Writable" group.
    static func treatAsOptions(kind: Kind, unit: String?) -> [Capability] {
        Capability.standard.filter { agrees($0, kind: kind, unit: unit) }
    }

    /// Whether `capability` is a Treat-as target for an alias of `kind` with `unit` (see
    /// ``treatAsOptions(kind:unit:)``).
    static func agrees(_ capability: Capability, kind: Kind, unit: String?) -> Bool {
        switch (kind, capability.valueKind) {
        case (.toggle, .boolean):
            true
        case let (.number, .number(standardUnit, _, _)):
            !capability.isVendor && standardUnit == unit
        default:
            false
        }
    }

    /// Whether ``treatAs`` is set and agrees with the kind and unit.
    var hasValidTreatAs: Bool {
        guard let treatAs else { return false }
        return Self.agrees(treatAs, kind: kind, unit: unit)
    }
}

// MARK: - Validation (ADR 0037 §1, §2)

public extension CapabilityAlias {
    /// One reason an alias cannot be saved. Messages name the field, never the owner's text.
    enum Problem: Sendable, Hashable {
        case characteristicNotUUID
        case nameEmpty
        case nameTooLong
        /// The name is a standard capability's ``Capability/displayName`` and the alias is not treated as it.
        case nameIsStandard(Capability)
        /// Another alias has this name, ignoring case (``CapabilityAliasTable/problems``).
        case nameTaken
        case unitTooLong
        case numberNotFinite
        case numberRangeInverted
        case numberStepNotPositive
        case listEmpty
        case listRawEmpty
        case listRawDuplicate
        case listRawTooLong
        case listLabelTooLong
        case listTooManyValues
        case treatAsNotStandard
        case treatAsMismatch(Capability)

        public var message: String {
            switch self {
            case .characteristicNotUUID: "The characteristic is not a UUID."
            case .nameEmpty: "Enter a name."
            case .nameTooLong: "The name is longer than \(CapabilityAlias.nameMaxLength) characters."
            case let .nameIsStandard(capability):
                "\"\(capability.displayName)\" is a standard capability's name: pick another or treat it as that."
            case .nameTaken: "Another custom capability already has this name."
            case .unitTooLong: "The unit is longer than \(CapabilityAlias.unitMaxLength) characters."
            case .numberNotFinite: "Minimum, maximum and step must be numbers."
            case .numberRangeInverted: "The minimum is above the maximum."
            case .numberStepNotPositive: "The step must be above zero."
            case .listEmpty: "A list needs at least one value."
            case .listRawEmpty: "Every list value needs a raw value."
            case .listRawDuplicate: "Two list rows have the same raw value."
            case .listRawTooLong: "A raw value is longer than \(CapabilityAlias.listRawMaxLength) characters."
            case .listLabelTooLong: "A label is longer than \(CapabilityAlias.listLabelMaxLength) characters."
            case .listTooManyValues: "A list holds at most \(CapabilityAlias.listValuesMax) values."
            case .treatAsNotStandard: "Treat as must be a standard capability."
            case let .treatAsMismatch(capability):
                "This kind and unit cannot be treated as \(capability.displayName)."
            }
        }
    }

    /// Every problem with this alias on its own, in field order; empty when it can be saved. Name uniqueness needs
    /// the other aliases: ``CapabilityAliasTable/problems``.
    var problems: [Problem] {
        var problems: [Problem] = []
        if UUID(uuidString: characteristic) == nil {
            problems.append(.characteristicNotUUID)
        }
        problems += nameProblems
        if let unit, unit.count > Self.unitMaxLength {
            problems.append(.unitTooLong)
        }
        problems += kindProblems
        if let treatAs {
            if treatAs.isVendor {
                problems.append(.treatAsNotStandard)
            } else if !Self.agrees(treatAs, kind: kind, unit: unit) {
                problems.append(.treatAsMismatch(treatAs))
            }
        }
        return problems
    }

    var isValid: Bool {
        problems.isEmpty
    }

    /// Whether two names are the same name: equal ignoring case.
    static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(rhs.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive) == .orderedSame
    }

    private var nameProblems: [Problem] {
        if name.isEmpty {
            return [.nameEmpty]
        }
        if name.count > Self.nameMaxLength {
            return [.nameTooLong]
        }
        if let standard = Capability.standard.first(where: { Self.sameName($0.displayName, name) }),
           standard != treatAs
        {
            return [.nameIsStandard(standard)]
        }
        return []
    }

    private var kindProblems: [Problem] {
        switch kind {
        case .toggle, .text:
            return []
        case let .number(min, max, step):
            var problems: [Problem] = []
            if [min, max, step].contains(where: { $0.map { !$0.isFinite } ?? false }) {
                return [.numberNotFinite]
            }
            if let min, let max, min > max {
                problems.append(.numberRangeInverted)
            }
            if let step, step <= 0 {
                problems.append(.numberStepNotPositive)
            }
            return problems
        case let .list(values):
            if values.isEmpty {
                return [.listEmpty]
            }
            var problems: [Problem] = []
            let raws = values.map { $0.raw.trimmingCharacters(in: .whitespacesAndNewlines) }
            if raws.contains(where: \.isEmpty) {
                problems.append(.listRawEmpty)
            }
            if Set(raws).count != raws.count {
                problems.append(.listRawDuplicate)
            }
            if raws.contains(where: { $0.count > Self.listRawMaxLength }) {
                problems.append(.listRawTooLong)
            }
            if values.contains(where: {
                $0.label.trimmingCharacters(in: .whitespacesAndNewlines).count > Self.listLabelMaxLength
            }) {
                problems.append(.listLabelTooLong)
            }
            if values.count > Self.listValuesMax {
                problems.append(.listTooManyValues)
            }
            return problems
        }
    }
}

// MARK: - Defaults from HomeKit's metadata (ADR 0037 §1)

public extension CapabilityAlias {
    /// HomeKit's `HMCharacteristicMetadata.format` strings that hold a number.
    static let numericFormats: Set<String> = ["int", "float", "uint8", "uint16", "uint32", "uint64"]

    /// The kind a new alias starts from: a `bool` format is Toggle; a numeric format with valid values is List (one
    /// row per value, label empty); any other numeric format is Number with the metadata's range and step; anything
    /// else (`string`, `data`, `tlv8`, no metadata) is Text. The sheet shows where it started; the owner may change it.
    static func defaultKind(for metadata: HAPMetadata?) -> Kind {
        guard let format = metadata?.format?.lowercased() else { return .text }
        if format == "bool" {
            return .toggle
        }
        guard numericFormats.contains(format) else { return .text }
        if let valid = metadata?.validValues, !valid.isEmpty {
            return .list(valid.map { ListValue(raw: String($0), label: "") })
        }
        return .number(min: metadata?.minValue, max: metadata?.maxValue, step: metadata?.stepValue)
    }

    /// The display unit a new alias starts from, translated from HomeKit's `units` ("celsius" → "°C", "percentage"
    /// → "%", …); an unknown unit of up to ``unitMaxLength`` characters as it is; otherwise `nil`.
    static func defaultUnit(for metadata: HAPMetadata?) -> String? {
        guard let units = metadata?.units?.trimmingCharacters(in: .whitespacesAndNewlines), !units.isEmpty else {
            return nil
        }
        let known: [String: String] = [
            "celsius": "°C", "fahrenheit": "°F", "percentage": "%", "arcdegrees": "°", "seconds": "s",
            "lux": "lux", "ppm": "ppm", "micrograms/m^3": "µg/m³",
        ]
        if let unit = known[units.lowercased()] {
            return unit
        }
        return units.count <= unitMaxLength ? units : nil
    }
}

// MARK: - The table (ADR 0037 §7)

/// Every alias, keyed by characteristic type UUID (upper-cased). `DeviceHub.setCapabilityAliases(_:)` installs one;
/// the hub lays it over every device it hands out (``apply(to:)``).
public struct CapabilityAliasTable: Sendable, Hashable {
    public static let empty = CapabilityAliasTable()

    private var byCharacteristic: [String: CapabilityAlias]

    /// A later alias for the same characteristic replaces an earlier one.
    public init(_ aliases: [CapabilityAlias] = []) {
        var byCharacteristic: [String: CapabilityAlias] = [:]
        for alias in aliases {
            byCharacteristic[alias.characteristic] = alias
        }
        self.byCharacteristic = byCharacteristic
    }

    public var isEmpty: Bool {
        byCharacteristic.isEmpty
    }

    public var count: Int {
        byCharacteristic.count
    }

    /// Every alias, by characteristic.
    public var aliases: [CapabilityAlias] {
        byCharacteristic.values.sorted { $0.characteristic < $1.characteristic }
    }

    /// The alias for a characteristic type UUID, in any case.
    public subscript(characteristic: String) -> CapabilityAlias? {
        byCharacteristic[CapabilityAlias.canonical(characteristic)]
    }

    /// The alias a `custom(<UUID>)` capability has; `nil` for a standard capability.
    public func alias(for capability: Capability) -> CapabilityAlias? {
        guard case let .custom(id) = capability else { return nil }
        return self[id]
    }

    /// Every alias's own ``CapabilityAlias/problems`` plus ``CapabilityAlias/Problem/nameTaken`` for names shared
    /// ignoring case, by characteristic; only characteristics with a problem are listed.
    public var problems: [String: [CapabilityAlias.Problem]] {
        var problems: [String: [CapabilityAlias.Problem]] = [:]
        let all = aliases
        for alias in all {
            var own = alias.problems
            let taken = all.contains {
                $0.characteristic != alias.characteristic && CapabilityAlias.sameName($0.name, alias.name)
            }
            if taken, !alias.name.isEmpty {
                own.append(.nameTaken)
            }
            if !own.isEmpty {
                problems[alias.characteristic] = own
            }
        }
        return problems
    }

    /// `device` with this table laid over it (ADR 0037 §7): `capabilityAliases` holds the alias of every custom
    /// capability it reports; a treated alias whose kind agrees adds its standard capability to `capabilities` (at its
    /// ``Capability/standard`` rank, before the customs) and records it in `aliasedCapabilities`, unless the device
    /// already reports that capability itself or an earlier custom claimed it. Slugs, `state` and
    /// `capabilityNames` are untouched; a previous application is undone first, so applying twice is safe.
    public func apply(to device: Device) -> Device {
        var device = device
        let previous = Set(device.aliasedCapabilities.keys)
        device.capabilities.removeAll(where: previous.contains)
        device.capabilityAliases = [:]
        device.aliasedCapabilities = [:]
        guard !isEmpty else { return device }
        for capability in device.capabilities where capability.isVendor {
            guard let alias = alias(for: capability) else { continue }
            device.capabilityAliases[capability] = alias
            guard alias.hasValidTreatAs, let treated = alias.treatAs, !device.capabilities.contains(treated) else {
                continue
            }
            device.aliasedCapabilities[treated] = capability
            device.capabilities.insert(treated, at: Self.insertionIndex(of: treated, in: device.capabilities))
        }
        return device
    }

    private static func insertionIndex(of capability: Capability, in capabilities: [Capability]) -> Int {
        let rank = { (candidate: Capability) in Capability.standard.firstIndex(of: candidate) ?? Int.max }
        let own = rank(capability)
        return capabilities.firstIndex { $0.isVendor || rank($0) > own } ?? capabilities.endIndex
    }
}

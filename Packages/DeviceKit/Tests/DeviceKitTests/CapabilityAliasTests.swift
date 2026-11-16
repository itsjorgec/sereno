import DeviceKit
import FlowEngine
import Foundation
import Testing

/// ADR 0037 §1 to §3: the alias value type, its value checks, its name rules, kind and Treat-as agreement, and the
/// defaults it takes from HomeKit's metadata.
@Suite("CapabilityAlias (ADR 0037)")
struct CapabilityAliasTests {
    static let consumption = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let mode = "A1B2C3D4-0000-4000-8000-000000000001"

    static func alias(
        _ kind: CapabilityAlias.Kind,
        name: String = "Consumption",
        unit: String? = nil,
        treatAs: Capability? = nil,
        characteristic: String = consumption
    ) -> CapabilityAlias {
        CapabilityAlias(characteristic: characteristic, name: name, unit: unit, kind: kind, treatAs: treatAs)
    }

    static let modes = CapabilityAlias.Kind.list([
        .init(raw: "0", label: "Off"), .init(raw: "1", label: "Light"), .init(raw: "2", label: ""),
    ])

    // MARK: - Shape

    @Test("the key is upper-cased, the name trimmed, a blank unit dropped; Writable and Hidden start off")
    func canonicalForm() {
        let alias = CapabilityAlias(
            characteristic: " e863f10d-079e-48ff-8f27-9c2605a29f52 ",
            name: "  Power ",
            unit: "  ",
            kind: .text
        )
        #expect(alias.characteristic == Self.consumption)
        #expect(alias.capability == .custom(Self.consumption))
        #expect(alias.name == "Power")
        #expect(alias.unit == nil)
        #expect(!alias.writable)
        #expect(!alias.hidden)
    }

    @Test("kind spellings are the table's and the document's")
    func kindSlugs() {
        #expect(CapabilityAlias.Kind.toggle.slug == "toggle")
        #expect(CapabilityAlias.Kind.number(min: nil, max: nil, step: nil).slug == "number")
        #expect(CapabilityAlias.Kind.text.slug == "text")
        #expect(Self.modes.slug == "list")
    }

    // MARK: - validate

    @Test("a Toggle takes a boolean only")
    func validateToggle() {
        let alias = Self.alias(.toggle)
        #expect(alias.validate(true))
        #expect(!alias.validate(1))
        #expect(!alias.validate("on"))
    }

    @Test("a Number takes a finite number inside its range, either bound optional")
    func validateNumber() {
        let bounded = Self.alias(.number(min: 0, max: 100, step: 5))
        #expect(bounded.validate(0))
        #expect(bounded.validate(100))
        #expect(bounded.validate(42.5), "the step is not checked: the backend snaps")
        #expect(!bounded.validate(-1))
        #expect(!bounded.validate(101))
        #expect(!bounded.validate("50"))
        #expect(!bounded.validate(.number(.nan)))
        #expect(Self.alias(.number(min: nil, max: 10, step: nil)).validate(-1000))
        #expect(Self.alias(.number(min: nil, max: nil, step: nil)).validate(1e9))
    }

    @Test("a Text takes a string")
    func validateText() {
        #expect(Self.alias(.text).validate("hello"))
        #expect(!Self.alias(.text).validate(1))
    }

    @Test("a List takes one of its raw values, as a number or as the key's string")
    func validateList() {
        let alias = Self.alias(Self.modes)
        #expect(alias.validate(1))
        #expect(alias.validate(2.0))
        #expect(alias.validate("1"))
        #expect(!alias.validate(3))
        #expect(!alias.validate(1.5))
        #expect(!alias.validate(.null))
    }

    @Test("a treated alias also passes the standard capability's validate")
    func validateTreated() {
        let alias = Self.alias(.number(min: 0, max: 200, step: nil), name: "Level", unit: "%", treatAs: .brightness)
        #expect(alias.validate(80))
        #expect(!alias.validate(150), "inside the alias's range, outside brightness's 0 to 100")
    }

    // MARK: - Text

    @Test("values read with the label and the unit; values stay raw")
    func text() {
        #expect(Self.alias(.number(min: nil, max: nil, step: nil), unit: "W").text(42.64) == "42.6 W")
        #expect(Self.alias(.number(min: nil, max: nil, step: nil), unit: "%").text(40) == "40%")
        #expect(Self.alias(.toggle).text(true) == "On")
        #expect(Self.alias(.toggle).text(false) == "Off")
        #expect(Self.alias(Self.modes).text(1) == "Light")
        #expect(Self.alias(Self.modes).text(2) == "2", "an empty label reads as the raw value")
        #expect(Self.alias(Self.modes).label(for: 2) == nil)
        #expect(Self.alias(.text).text("idle") == "idle")
        #expect(Self.alias(.toggle).text(0.4) == "0.4", "a value that does not fit the kind reads as plain text")
        #expect(Self.alias(.text).text(.null) == CapabilityValueFormatter.placeholder)
    }

    @Test("raw keys: integral numbers without a fraction, strings as themselves")
    func rawKeys() {
        #expect(CapabilityAlias.rawKey(of: 1) == "1")
        #expect(CapabilityAlias.rawKey(of: -3.0) == "-3")
        #expect(CapabilityAlias.rawKey(of: 1.5) == "1.5")
        #expect(CapabilityAlias.rawKey(of: "a") == "a")
        #expect(CapabilityAlias.rawKey(of: true) == "true")
        #expect(CapabilityAlias.rawKey(of: .null) == nil)
    }

    // MARK: - Name rules

    @Test("a name is 1 to 64 characters after trimming")
    func nameLength() {
        #expect(Self.alias(.text, name: "   ").problems == [.nameEmpty])
        #expect(Self.alias(.text, name: String(repeating: "a", count: 64)).problems.isEmpty)
        #expect(Self.alias(.text, name: String(repeating: "a", count: 65)).problems == [.nameTooLong])
    }

    @Test("a standard capability's name is refused, ignoring case, unless the alias is treated as it")
    func nameIsStandard() {
        let plain = Self.alias(.number(min: nil, max: nil, step: nil), name: "temperature", unit: "°C")
        #expect(plain.problems == [.nameIsStandard(.temperature)])
        var treated = plain
        treated.treatAs = .temperature
        #expect(treated.problems.isEmpty)
        var other = plain
        other.treatAs = .heatingThreshold
        #expect(other.problems == [.nameIsStandard(.temperature)])
    }

    @Test("names are unique among aliases ignoring case")
    func nameTaken() {
        let table = CapabilityAliasTable([
            Self.alias(.text, name: "Mode", characteristic: Self.consumption),
            Self.alias(.text, name: "mode ", characteristic: Self.mode),
            Self.alias(.text, name: "Power", characteristic: "A1B2C3D4-0000-4000-8000-000000000002"),
        ])
        #expect(table.problems == [Self.consumption: [.nameTaken], Self.mode: [.nameTaken]])
    }

    @Test("a unit is at most 8 characters; the characteristic must be a UUID")
    func unitAndCharacteristic() {
        #expect(Self.alias(.text, unit: "12345678").problems.isEmpty)
        #expect(Self.alias(.text, unit: "123456789").problems == [.unitTooLong])
        #expect(Self.alias(.text, characteristic: "sentinel").problems == [.characteristicNotUUID])
    }

    @Test("a Number's bounds are ordered and its step positive; a List has unique, non-empty raw values")
    func kindRules() {
        #expect(Self.alias(.number(min: 10, max: 0, step: nil)).problems == [.numberRangeInverted])
        #expect(Self.alias(.number(min: nil, max: nil, step: 0)).problems == [.numberStepNotPositive])
        #expect(Self.alias(.number(min: .infinity, max: nil, step: nil)).problems == [.numberNotFinite])
        #expect(Self.alias(.list([])).problems == [.listEmpty])
        #expect(Self.alias(.list([.init(raw: " ", label: "x")])).problems == [.listRawEmpty])
        #expect(Self.alias(.list([.init(raw: "1", label: "a"), .init(raw: "1", label: "b")])).problems
            == [.listRawDuplicate])
        #expect(Self.alias(Self.modes).problems.isEmpty)
    }

    @Test("an empty label is fine; a label over 64 characters is not; a default list alias saves")
    func listLabels() {
        let defaultList = CapabilityAlias.defaultKind(for: HAPMetadata(validValues: [0, 1], format: "uint8"))
        #expect(Self.alias(defaultList).problems.isEmpty)
        #expect(Self.alias(.list([.init(raw: "1", label: "")])).problems.isEmpty)
        #expect(Self.alias(.list([.init(raw: "1", label: String(repeating: "a", count: 64))])).problems.isEmpty)
        #expect(
            Self.alias(.list([.init(raw: "1", label: " " + String(repeating: "a", count: 64) + " ")]))
                .problems.isEmpty,
            "trimmed first"
        )
        #expect(Self.alias(.list([.init(raw: "1", label: String(repeating: "a", count: 65))])).problems
            == [.listLabelTooLong])
    }

    @Test("a list holds at most 256 rows with raw keys of at most 64 characters")
    func listCaps() {
        let rows = (0 ..< 256).map { CapabilityAlias.ListValue(raw: String($0), label: "") }
        #expect(Self.alias(.list(rows)).problems.isEmpty)
        #expect(Self.alias(.list(rows + [.init(raw: "256", label: "")])).problems == [.listTooManyValues])
        #expect(Self.alias(.list([.init(raw: String(repeating: "1", count: 64), label: "")])).problems.isEmpty)
        #expect(Self.alias(.list([.init(raw: String(repeating: "1", count: 65), label: "")])).problems
            == [.listRawTooLong])
        #expect(CapabilityAlias.maxAliases == 1000)
    }

    @Test("every problem has a message that never repeats the owner's text")
    func messages() {
        let problems: [CapabilityAlias.Problem] = [
            .characteristicNotUUID, .nameEmpty, .nameTooLong, .nameIsStandard(.temperature), .nameTaken,
            .unitTooLong, .numberNotFinite, .numberRangeInverted, .numberStepNotPositive, .listEmpty, .listRawEmpty,
            .listRawDuplicate, .listRawTooLong, .listLabelTooLong, .listTooManyValues, .treatAsNotStandard,
            .treatAsMismatch(.humidity),
        ]
        #expect(problems.allSatisfy { !$0.message.isEmpty })
    }

    // MARK: - Kind and Treat-as agreement

    @Test("a Number is treated only as a standard number with the same stored unit")
    func treatAsNumber() {
        let celsius = CapabilityAlias.treatAsOptions(kind: .number(min: nil, max: nil, step: nil), unit: "°C")
        #expect(celsius == [.temperature, .targetTemperature, .heatingThreshold, .coolingThreshold])
        let percent = CapabilityAlias.treatAsOptions(kind: .number(min: nil, max: nil, step: nil), unit: "%")
        #expect(percent.contains(.humidity))
        #expect(percent.contains(.brightness))
        #expect(!percent.contains(.temperature))
        #expect(
            CapabilityAlias.treatAsOptions(kind: .number(min: nil, max: nil, step: nil), unit: "W").isEmpty,
            "no standard capability reads watts (ADR 0037 §2)"
        )
        #expect(CapabilityAlias.treatAsOptions(kind: .number(min: nil, max: nil, step: nil), unit: nil).isEmpty)
    }

    @Test("a Toggle is treated only as a standard boolean; Text and List have no match")
    func treatAsOthers() {
        let toggles = CapabilityAlias.treatAsOptions(kind: .toggle, unit: nil)
        #expect(toggles.first == .onOff)
        #expect(toggles.contains(.motion))
        #expect(toggles.allSatisfy { $0.valueKind == .boolean })
        #expect(CapabilityAlias.treatAsOptions(kind: .text, unit: nil).isEmpty)
        #expect(CapabilityAlias.treatAsOptions(kind: Self.modes, unit: nil).isEmpty)
    }

    @Test("a Treat as that disagrees with the kind, or names a custom, is a problem")
    func treatAsProblems() {
        #expect(Self.alias(.toggle, treatAs: .temperature).problems == [.treatAsMismatch(.temperature)])
        #expect(Self.alias(.number(min: nil, max: nil, step: nil), unit: "%", treatAs: .temperature).problems
            == [.treatAsMismatch(.temperature)])
        #expect(Self.alias(.toggle, treatAs: .custom(Self.mode)).problems == [.treatAsNotStandard])
        #expect(Self.alias(.toggle, name: "Door open", treatAs: .motion).problems.isEmpty)
    }

    // MARK: - Defaults from metadata

    @Test("the default kind follows HomeKit's format")
    func defaultKind() {
        #expect(CapabilityAlias.defaultKind(for: HAPMetadata(format: "bool")) == .toggle)
        #expect(CapabilityAlias.defaultKind(for: HAPMetadata(
            minValue: 0,
            maxValue: 2300,
            stepValue: 0.1,
            format: "float"
        ))
            == .number(min: 0, max: 2300, step: 0.1))
        #expect(CapabilityAlias.defaultKind(for: HAPMetadata(validValues: [0, 1, 2], format: "uint8"))
            == .list([.init(raw: "0", label: ""), .init(raw: "1", label: ""), .init(raw: "2", label: "")]))
        #expect(CapabilityAlias.defaultKind(for: HAPMetadata(format: "string")) == .text)
        #expect(CapabilityAlias.defaultKind(for: HAPMetadata(format: "tlv8")) == .text)
        #expect(CapabilityAlias.defaultKind(for: nil) == .text)
    }

    @Test("the default unit translates HomeKit's units")
    func defaultUnit() {
        #expect(CapabilityAlias.defaultUnit(for: HAPMetadata(units: "celsius")) == "°C")
        #expect(CapabilityAlias.defaultUnit(for: HAPMetadata(units: "percentage")) == "%")
        #expect(CapabilityAlias.defaultUnit(for: HAPMetadata(units: "W")) == "W")
        #expect(CapabilityAlias.defaultUnit(for: HAPMetadata(units: "kilowatt-hours")) == nil)
        #expect(CapabilityAlias.defaultUnit(for: nil) == nil)
    }

    // MARK: - Table

    @Test("the table looks up by characteristic in any case; a later alias replaces an earlier one")
    func table() {
        let table = CapabilityAliasTable([Self.alias(.text, name: "First"), Self.alias(.text, name: "Second")])
        #expect(table.count == 1)
        #expect(table[Self.consumption.lowercased()]?.name == "Second")
        #expect(table.alias(for: .custom(Self.consumption))?.name == "Second")
        #expect(table.alias(for: .temperature) == nil)
        #expect(CapabilityAliasTable.empty.isEmpty)
    }
}

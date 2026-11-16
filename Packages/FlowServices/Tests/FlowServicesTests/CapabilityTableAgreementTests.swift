// CapabilityTableAgreementTests — FlowFormat's `CapabilityAliasesValidator` keeps a hand-copied table of the 49
// standard capabilities (slug, display name, value shape, unit) because FlowFormat cannot import DeviceKit (ADR 0016).
// FlowServices sees both packages, so this is where the copy is checked against DeviceKit's `Capability`
// (ADR 0037 §6), as `LegacyAliasParityTests` does for the legacy alias table.

import DeviceKit
@testable import FlowFormat
import Testing

@Suite("Standard capability table agreement")
struct CapabilityTableAgreementTests {
    @Test("the validator's table has DeviceKit's 49 standard slugs in the same order")
    func slugs() {
        let copied = StandardCapabilityTable.entries.map(\.slug)
        #expect(copied.count == 49)
        #expect(copied == Capability.standard.map(\.stringValue))
        #expect(CapabilityAliasesValidator.standardSlugs == copied)
    }

    @Test("display name, value kind and unit agree for every standard capability")
    func entriesAgree() throws {
        for capability in Capability.standard {
            let entry = try #require(StandardCapabilityTable.entry(slug: capability.stringValue))
            #expect(entry.displayName == capability.displayName, "\(capability.stringValue): display name")
            switch (entry.shape, capability.valueKind) {
            case (.boolean, .boolean):
                break
            case let (.number(copiedUnit), .number(unit, _, _)):
                #expect(copiedUnit == unit, "\(capability.stringValue): unit")
            case (.other, .boolean), (.other, .number):
                Issue.record("\(capability.stringValue): DeviceKit says \(capability.valueKind), the copy other")
            case (.other, _):
                break
            default:
                Issue.record("\(capability.stringValue): copy \(entry.shape) vs DeviceKit \(capability.valueKind)")
            }
        }
    }

    @Test("a Toggle or Number alias may be treated as the same capabilities in both packages")
    func treatAsAgrees() {
        let units: [String?] = [nil, "%", "°C", "K", "ppm", "lux", "µg/m³", "W"]
        for unit in units {
            let number = CapabilityAlias.treatAsOptions(kind: .number(min: nil, max: nil, step: nil), unit: unit)
            let copied = StandardCapabilityTable.entries.filter { $0.shape == .number(unit: unit ?? "") }
            #expect(number.map(\.stringValue) == copied.map(\.slug), "Number with unit \(unit ?? "none")")
        }
        let toggle = CapabilityAlias.treatAsOptions(kind: .toggle, unit: nil)
        let booleans = StandardCapabilityTable.entries.filter { $0.shape == .boolean }
        #expect(toggle.map(\.stringValue) == booleans.map(\.slug))
    }
}

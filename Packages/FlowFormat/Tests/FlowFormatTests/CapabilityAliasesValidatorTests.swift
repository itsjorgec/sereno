// CapabilityAliasesValidatorTests — the rules of ADR 0037 §1, §2 and §6.
import FlowFormat
import Foundation
import Testing

@Suite("CapabilityAliasesValidator")
struct CapabilityAliasesValidatorTests {
    typealias Alias = CapabilityAliasesDocument.Alias

    static let id1 = "A0000001-0000-4000-8000-00000000AA01"
    static let id2 = "A0000001-0000-4000-8000-00000000AA02"

    static func issues(_ aliases: [Alias]) -> [CapabilityAliasesIssue] {
        CapabilityAliasesValidator.issues(in: CapabilityAliasesDocument(aliases: aliases))
    }

    static func paths(_ aliases: [Alias]) -> [String] {
        issues(aliases).map(\.path)
    }

    @Test func theSampleIsClean() {
        #expect(Self.issues(CapabilityAliasesDocumentTests.sample().aliases).isEmpty)
    }

    @Test func standardSlugsAreTheFortyNine() {
        let slugs = CapabilityAliasesValidator.standardSlugs
        #expect(slugs.count == 49)
        #expect(Set(slugs).count == 49)
    }

    @Test func characteristicMustBeAUUIDAndUnique() {
        #expect(Self.paths([Alias(characteristic: "nope", name: "A", kind: .text)]) == ["aliases[0].characteristic"])
        let twice = [
            Alias(characteristic: Self.id1, name: "A", kind: .text),
            Alias(characteristic: Self.id1, name: "B", kind: .text),
        ]
        #expect(Self.paths(twice) == ["aliases[1].characteristic"])
    }

    @Test func nameRules() {
        #expect(Self.paths([Alias(characteristic: Self.id1, name: "  ", kind: .text)]) == ["aliases[0].name"])
        let long = String(repeating: "x", count: 65)
        #expect(Self.paths([Alias(characteristic: Self.id1, name: long, kind: .text)]) == ["aliases[0].name"])
        let sixtyFour = String(repeating: "x", count: 64)
        #expect(Self.issues([Alias(characteristic: Self.id1, name: sixtyFour, kind: .text)]).isEmpty)
        let same = [
            Alias(characteristic: Self.id1, name: "Load", kind: .text),
            Alias(characteristic: Self.id2, name: "load", kind: .text),
        ]
        #expect(Self.paths(same) == ["aliases[1].name"])
    }

    @Test func aStandardDisplayNameNeedsTheMatchingTreatAs() {
        let clash = Alias(characteristic: Self.id1, name: "temperature", kind: .text)
        #expect(Self.paths([clash]) == ["aliases[0].name"])
        let treated = Alias(
            characteristic: Self.id1, name: "Temperature", unit: "°C",
            kind: .number(min: nil, max: nil, step: nil), treatAs: "temperature"
        )
        #expect(Self.issues([treated]).isEmpty)
    }

    @Test func unitIsAtMostEightCharacters() {
        #expect(Self.paths([Alias(characteristic: Self.id1, name: "A", unit: "123456789", kind: .text)])
            == ["aliases[0].unit"])
        #expect(Self.issues([Alias(characteristic: Self.id1, name: "A", unit: "12345678", kind: .text)]).isEmpty)
    }

    @Test func numberAndListShapes() {
        func paths(_ kind: CapabilityAliasesDocument.Kind) -> [String] {
            Self.paths([Alias(characteristic: Self.id1, name: "A", kind: kind)])
        }
        #expect(paths(.number(min: 5, max: 1, step: nil)) == ["aliases[0].kind"])
        #expect(paths(.number(min: nil, max: nil, step: 0)) == ["aliases[0].kind"])
        #expect(paths(.number(min: 0, max: 5, step: 0.5)).isEmpty)
        #expect(paths(.list([:])) == ["aliases[0].kind"])
        #expect(paths(.list(["1": " "])) == ["aliases[0].kind"])
        #expect(paths(.list(["1": "Light"])).isEmpty)
    }

    @Test func treatAsMustAgreeWithTheKind() {
        func paths(_ kind: CapabilityAliasesDocument.Kind, unit: String? = nil, treatAs: String) -> [String] {
            Self.paths([Alias(characteristic: Self.id1, name: "Aliased", unit: unit, kind: kind, treatAs: treatAs)])
        }
        let number = CapabilityAliasesDocument.Kind.number(min: nil, max: nil, step: nil)
        #expect(paths(number, unit: "°C", treatAs: "temperature").isEmpty)
        #expect(paths(number, unit: "°F", treatAs: "temperature") == ["aliases[0].treat_as"])
        #expect(paths(number, treatAs: "temperature") == ["aliases[0].treat_as"])
        #expect(paths(number, unit: "%", treatAs: "motion") == ["aliases[0].treat_as"])
        #expect(paths(.toggle, treatAs: "motion").isEmpty)
        #expect(paths(.toggle, treatAs: "temperature") == ["aliases[0].treat_as"])
        #expect(paths(.toggle, treatAs: "lock") == ["aliases[0].treat_as"])
        #expect(paths(.text, treatAs: "motion") == ["aliases[0].treat_as"])
        #expect(paths(.list(["1": "a"]), treatAs: "lock") == ["aliases[0].treat_as"])
        #expect(paths(.toggle, treatAs: "energy") == ["aliases[0].treat_as"])
    }

    @Test func validateReadsBytesAndReportsEnvelopeProblems() {
        #expect(CapabilityAliasesValidator.validate(data: Data("nope".utf8)).errors.map(\.path) == ["document"])
        let wrong = Data(#"{"format":"sereno.flow","format_version":1}"#.utf8)
        #expect(CapabilityAliasesValidator.validate(data: wrong).errors.map(\.path) == ["format"])
        let version = Data(#"{"format":"sereno.capability_aliases","format_version":9}"#.utf8)
        #expect(CapabilityAliasesValidator.validate(data: version).errors.map(\.path) == ["format_version"])
        let keys = Data("""
        {"format":"sereno.capability_aliases","format_version":1,"aliases":[
        {"characteristic":"\(Self.id1)","name":"X","kind":{"text":{}},"a":1,"b":2}]}
        """.utf8)
        #expect(CapabilityAliasesValidator.validate(data: keys).errors.map(\.path) == ["aliases[0].a", "aliases[0].b"])
    }

    @Test func validateReturnsTheDocumentWhenItDecodes() throws {
        let data = try CapabilityAliasesDocument.encode(CapabilityAliasesDocumentTests.sample())
        let result = CapabilityAliasesValidator.validate(data: data)
        #expect(result.isValid)
        #expect(result.document == CapabilityAliasesDocumentTests.sample())
    }
}

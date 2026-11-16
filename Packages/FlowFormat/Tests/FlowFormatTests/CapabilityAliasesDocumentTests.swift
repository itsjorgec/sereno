// CapabilityAliasesDocumentTests — the `sereno.capability_aliases` envelope and body (ADR 0037 §6).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("CapabilityAliasesDocument")
struct CapabilityAliasesDocumentTests {
    /// The document behind `Fixtures/samples/eve-energy.capability_aliases.json`: invented UUIDs and names.
    static func sample() -> CapabilityAliasesDocument {
        CapabilityAliasesDocument(aliases: [
            .init(
                characteristic: "A0000001-0000-4000-8000-00000000AA01", name: "Consumption", unit: "W",
                kind: .number(min: 0, max: nil, step: 0.1)
            ),
            .init(characteristic: "A0000001-0000-4000-8000-00000000AA02", name: "Status light", kind: .toggle),
            .init(
                characteristic: "A0000001-0000-4000-8000-00000000AA03", name: "Display mode",
                kind: .list(["0": "Auto", "1": "Always on", "2": "Off"])
            ),
            .init(
                characteristic: "A0000001-0000-4000-8000-00000000AA04", name: "Probe", unit: "°C",
                kind: .number(min: nil, max: nil, step: nil), treatAs: "temperature"
            ),
            .init(
                characteristic: "A0000001-0000-4000-8000-00000000AA05", name: "Firmware counter",
                kind: .text, hidden: true
            ),
        ])
    }

    @Test func roundTrips() throws {
        let original = Self.sample()
        #expect(try CapabilityAliasesDocument.decode(CapabilityAliasesDocument.encode(original)) == original)
        #expect(try CapabilityAliasesDocument.encode(original) == CapabilityAliasesDocument.encode(Self.sample()))
    }

    /// The sample file is what the app exports, byte for byte.
    @Test func fixtureIsTheAppsOwnExport() throws {
        let fixture = try Fixtures.repoData("samples/eve-energy.capability_aliases.json")
        #expect(try CapabilityAliasesDocument.encode(Self.sample()) == fixture)
        #expect(try CapabilityAliasesDocument.decode(fixture) == Self.sample())
        #expect(CapabilityAliasesValidator.validate(data: fixture).issues.isEmpty)
        #expect(SecretRedactor().redact(Self.sample()) == Self.sample())
    }

    @Test func writableIsAlwaysWrittenFalse() throws {
        let text = try #require(String(data: CapabilityAliasesDocument.encode(Self.sample()), encoding: .utf8))
        #expect(text.components(separatedBy: "\"writable\" : false").count == 6)
        #expect(!text.contains("\"writable\" : true"))
        #expect(text.contains("\"treat_as\" : null"))
        #expect(text.hasSuffix("\n"))
    }

    @Test func writableTrueIsReadAsOff() throws {
        let text = try #require(String(data: CapabilityAliasesDocument.encode(Self.sample()), encoding: .utf8))
        let tampered = text.replacingOccurrences(of: "\"writable\" : false", with: "\"writable\" : true")
        let decoded = try CapabilityAliasesDocument.decode(Data(tampered.utf8))
        #expect(decoded == Self.sample())
        #expect(try CapabilityAliasesDocument.encode(decoded) == CapabilityAliasesDocument.encode(Self.sample()))
    }

    @Test func unknownKeysAreRefused() throws {
        func document(_ alias: String) -> Data {
            Data("""
            {"format":"sereno.capability_aliases","format_version":1,"aliases":[\(alias)]}
            """.utf8)
        }
        let valid = #""characteristic":"A0000001-0000-4000-8000-00000000AA01","name":"X""#
        let cases: [(String, String)] = [
            (#"{\#(valid),"kind":{"toggle":{}},"colour":"red"}"#, "aliases[0].colour"),
            (#"{\#(valid),"kind":{"number":{"mean":1}}}"#, "aliases[0].kind.number.mean"),
            (#"{\#(valid),"kind":{"toggle":{"x":1}}}"#, "aliases[0].kind.toggle.x"),
            (#"{\#(valid),"kind":{"enum":{}}}"#, "aliases[0].kind.enum"),
        ]
        for (alias, path) in cases {
            #expect(throws: CapabilityAliasesDocumentError.unknownKey(path: path)) {
                try CapabilityAliasesDocument.decode(document(alias))
            }
        }
        let top = Data(#"{"format":"sereno.capability_aliases","format_version":1,"aliases":[],"extra":1}"#.utf8)
        #expect(throws: CapabilityAliasesDocumentError.unknownKey(path: "extra")) {
            try CapabilityAliasesDocument.decode(top)
        }
    }

    @Test func envelopeIsChecked() {
        #expect(throws: CapabilityAliasesDocumentError.wrongFormat(found: "sereno.flow")) {
            try CapabilityAliasesDocument.decode(Data(#"{"format":"sereno.flow","format_version":1}"#.utf8))
        }
        #expect(throws: CapabilityAliasesDocumentError.unsupportedVersion(found: 2)) {
            try CapabilityAliasesDocument.decode(
                Data(#"{"format":"sereno.capability_aliases","format_version":2,"aliases":[]}"#.utf8)
            )
        }
        #expect(throws: CapabilityAliasesDocumentError.malformedJSON("The file is not a JSON object.")) {
            try CapabilityAliasesDocument.decode(Data("[1]".utf8))
        }
    }

    @Test func aKindWithTwoKeysIsMalformed() {
        let data = Data("""
        {"format":"sereno.capability_aliases","format_version":1,"aliases":[
        {"characteristic":"A0000001-0000-4000-8000-00000000AA01","name":"X","kind":{"toggle":{},"text":{}}}]}
        """.utf8)
        #expect {
            try CapabilityAliasesDocument.decode(data)
        } throws: { error in
            if case CapabilityAliasesDocumentError.malformedJSON = error {
                true
            } else {
                false
            }
        }
    }

    @Test func characteristicIsUpperCasedOnRead() throws {
        let data = Data("""
        {"format":"sereno.capability_aliases","format_version":1,"aliases":[
        {"characteristic":"a0000001-0000-4000-8000-00000000aa01","name":"X","kind":{"text":{}}}]}
        """.utf8)
        #expect(try CapabilityAliasesDocument.decode(data).aliases[0].characteristic
            == "A0000001-0000-4000-8000-00000000AA01")
    }

    @Test func listEntriesAreOrderedNumericallyWhenTheyCanBe() {
        let kind = CapabilityAliasesDocument.Kind.list(["10": "ten", "2": "two", "1": "one"])
        #expect(kind.orderedList.map(\.raw) == ["1", "2", "10"])
        #expect(CapabilityAliasesDocument.Kind.list(["b": "B", "a": "A"]).orderedList.map(\.raw) == ["a", "b"])
        #expect(CapabilityAliasesDocument.Kind.toggle.orderedList.isEmpty)
    }
}

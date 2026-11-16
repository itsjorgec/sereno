// CapabilityAliasesPastePlanTests — ⌘V on Settings › Custom capabilities (D-130 under D-122's conditions, ADR 0037 §6):
// which clipboard texts count as a whole aliases document, the one-line summary, Replace / Keep mine per row already
// named (Keep mine by default), the validator's refusal and the result toast. Writable never rides along: the
// document type has no stored `writable`, and the plan says so.

import DeviceKit
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Import — capability aliases paste plan (ADR 0037 §6)")
struct CapabilityAliasesPastePlanTests {
    typealias Fixture = CapabilityFixtures

    static func data(_ document: CapabilityAliasesDocument) throws -> Data {
        try CapabilityAliasesDocument.encode(document)
    }

    static let document = CapabilityAliasesDocument(aliases: [
        .init(characteristic: Fixture.consumptionID, name: "Power draw", unit: "W", kind: .number(
            min: 0, max: nil, step: nil
        )),
        .init(characteristic: Fixture.counterID, name: "Counter", kind: .text),
        .init(characteristic: Fixture.vibrationID, name: "Shake", kind: .list(["0": "Still", "1": "Light"])),
        .init(characteristic: Fixture.orphanID, name: "Spare", kind: .toggle),
    ])

    @Test("only a JSON object whose format is sereno.capability_aliases is a document")
    func detection() {
        #expect(CapabilityAliasesPastePlan.isDocument(Data(#"{"format":"sereno.capability_aliases"}"#.utf8)))
        #expect(!CapabilityAliasesPastePlan.isDocument(Data(#"{"format":"sereno.flow"}"#.utf8)))
        #expect(!CapabilityAliasesPastePlan.isDocument(Data("[1, 2]".utf8)))
        #expect(!CapabilityAliasesPastePlan.isDocument(Data("Consumption".utf8)))
        #expect(!CapabilityAliasesPastePlan.isDocument(Data()))
    }

    @Test("“3 new, 1 already named here”, Keep mine by default, Replace per row")
    func summary() throws {
        var plan = try CapabilityAliasesPastePlan(
            data: Self.data(Self.document), existing: [Fixture.consumptionAlias]
        )
        #expect(plan.summary == "3 new, 1 already named here")
        #expect(plan.newCharacteristics == [Fixture.counterID, Fixture.vibrationID, Fixture.orphanID])
        #expect(plan.conflicts.map(\.currentName) == ["Consumption"])
        #expect(plan.conflicts.map(\.pastedName) == ["Power draw"])
        #expect(plan.keepingMine == [Fixture.consumptionID])
        plan.resolve(Fixture.consumptionID, as: .replace)
        #expect(plan.keepingMine.isEmpty)
        #expect(plan.changesAnything)
        #expect(CapabilityAliasesPastePlan.Resolution.allCases.map(\.title) == ["Replace", "Keep mine"])
    }

    @Test("one half alone when the other is zero; nothing to change disables Paste")
    func halves() throws {
        let fresh = try CapabilityAliasesPastePlan(data: Self.data(Self.document), existing: [])
        #expect(fresh.summary == "4 new")
        let only = CapabilityAliasesDocument(aliases: [Self.document.aliases[0]])
        let named = try CapabilityAliasesPastePlan(data: Self.data(only), existing: [Fixture.consumptionAlias])
        #expect(named.summary == "1 already named here")
        #expect(!named.changesAnything, "Keep mine on the only row")
    }

    @Test("a document that breaks a rule refuses with the validator's words")
    func refusal() throws {
        let bad = CapabilityAliasesDocument(aliases: [
            .init(characteristic: "not-a-uuid", name: "X", kind: .toggle),
        ])
        #expect(throws: CapabilityAliasesPasteError.self) {
            try CapabilityAliasesPastePlan(data: Self.data(bad), existing: [])
        }
        do {
            _ = try CapabilityAliasesPastePlan(
                data: Data(#"{"format":"sereno.capability_aliases"}"#.utf8),
                existing: []
            )
            Issue.record("a document without format_version must not plan")
        } catch {
            #expect(String(describing: error).contains("format_version"))
        }
    }

    @Test("data over the file cap is refused before any parse")
    func tooLarge() {
        let big = Data(repeating: UInt8(ascii: " "), count: ImportPlan.maxFileBytes + 1)
        #expect(!CapabilityAliasesPastePlan.isDocument(big + Data(#"{"format":"sereno.capability_aliases"}"#.utf8)))
        do {
            _ = try CapabilityAliasesPastePlan(data: big, existing: [])
            Issue.record("oversized data must not plan")
        } catch {
            #expect(String(describing: error) == CapabilityAliasesPastePlan.tooLargeMessage)
        }
    }

    @Test("a pasted document over 1,000 aliases or a 257-row list is refused")
    func caps() throws {
        let many = CapabilityAliasesDocument(aliases: (0 ..< 1001).map {
            .init(characteristic: String(format: "A0000001-0000-4000-8000-%012X", $0), name: "N\($0)", kind: .text)
        })
        #expect(throws: CapabilityAliasesPasteError.self) {
            try CapabilityAliasesPastePlan(data: Self.data(many), existing: [])
        }
        let rows = Dictionary(uniqueKeysWithValues: (0 ..< 257).map { (String($0), "") })
        let long = CapabilityAliasesDocument(aliases: [
            .init(characteristic: Fixture.counterID, name: "Counter", kind: .list(rows)),
        ])
        #expect(throws: CapabilityAliasesPasteError.self) {
            try CapabilityAliasesPastePlan(data: Self.data(long), existing: [])
        }
    }

    @Test("a pasted writable: true is dropped, and the plan says Writable arrives off")
    func writableOff() throws {
        let text = """
        {"format":"sereno.capability_aliases","format_version":1,"aliases":[{"characteristic":"\(Fixture.counterID)",
        "name":"Counter","kind":{"toggle":{}},"treat_as":null,"writable":true,"hidden":false}]}
        """
        let plan = try CapabilityAliasesPastePlan(data: Data(text.utf8), existing: [])
        let encoded = try String(bytes: CapabilityAliasesDocument.encode(plan.document), encoding: .utf8)
        #expect(encoded?.contains("\"writable\" : false") == true)
        #expect(CapabilityAliasesPastePlan.writableNote == "Pasted custom capabilities arrive with Writable off.")
    }

    @Test("the result toast names what was added, replaced and kept")
    func resultText() {
        #expect(CapabilityAliasesPastePlan.resultText(CapabilityAliasImportResult(
            added: ["a", "b", "c"], replaced: ["d"], kept: ["e"]
        )) == "Pasted custom capabilities: 3 new, 1 replaced, 1 kept")
        #expect(CapabilityAliasesPastePlan.resultText(CapabilityAliasImportResult()) == "Nothing to paste")
    }
}

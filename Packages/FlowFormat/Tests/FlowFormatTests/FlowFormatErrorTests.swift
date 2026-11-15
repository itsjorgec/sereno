// FlowFormatErrorTests — decode-time error paths (PRD §10, schema `additionalProperties: false`).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("FlowFormat error handling")
struct FlowFormatErrorTests {
    /// A minimal, otherwise-valid document: one trigger, no edges.
    private static func minimalDocument() -> [String: Any] {
        [
            "format": FlowFormat.formatIdentifier,
            "format_version": FlowFormat.formatVersion,
            "flow": ["slug": "test_flow", "name": "Test Flow"],
            "actions": [
                [
                    "slug": "trigger_one",
                    "type": "schedule",
                    "name": "Trigger",
                    "config": ["mode": "daily_at", "expression": "07:30"],
                    "position": ["x": 0, "y": 0],
                ],
            ],
            "edges": [],
        ]
    }

    private static func encode(_ dict: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: dict)
    }

    @Test func wrongFormatThrows() throws {
        var dict = Self.minimalDocument()
        dict["format"] = "something.else"
        #expect(throws: FlowFormatError.wrongFormat(found: "something.else")) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func unsupportedVersionThrows() throws {
        var dict = Self.minimalDocument()
        dict["format_version"] = 2
        #expect(throws: FlowFormatError.unsupportedVersion(found: 2)) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func unknownTopLevelKeyThrows() throws {
        var dict = Self.minimalDocument()
        dict["totally_extra"] = true
        #expect(throws: FlowFormatError.unknownKey(path: "totally_extra")) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func unknownActionKeyThrows() throws {
        var dict = Self.minimalDocument()
        var actions = try #require(dict["actions"] as? [[String: Any]])
        actions[0]["surprise"] = "nope"
        dict["actions"] = actions
        #expect(throws: FlowFormatError.unknownKey(path: "actions[0].surprise")) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func unknownEdgeKeyThrows() throws {
        var dict = Self.minimalDocument()
        dict["edges"] = [["from": "trigger_one", "port": "default", "to": "trigger_one", "weight": 3]]
        #expect(throws: FlowFormatError.unknownKey(path: "edges[0].weight")) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func unknownDeviceRefKeyThrows() throws {
        var dict = Self.minimalDocument()
        dict["device_refs"] = [
            "some_light": ["type": "light", "capabilities": ["on_off"], "hint": "Some Light", "extra": 1],
        ]
        #expect(throws: FlowFormatError.unknownKey(path: "device_refs.some_light.extra")) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func unknownRequiresKeyThrows() throws {
        var dict = Self.minimalDocument()
        dict["requires"] = ["app_min_version": "0.1.0", "backends": ["homekit"], "surprise": true]
        #expect(throws: FlowFormatError.unknownKey(path: "requires.surprise")) {
            _ = try FlowFormat.decode(Self.encode(dict))
        }
    }

    @Test func malformedJSONThrows() throws {
        let data = Data("{ not valid json".utf8)
        do {
            _ = try FlowFormat.decode(data)
            Issue.record("expected FlowFormatError.malformedJSON to be thrown")
        } catch FlowFormatError.malformedJSON {
            // expected
        }
    }

    @Test func edgeToUnknownActionFailsValidationAndImport() throws {
        var dict = Self.minimalDocument()
        dict["edges"] = [["from": "trigger_one", "port": "default", "to": "does_not_exist"]]
        let document = try FlowFormat.decode(Self.encode(dict))

        let issues = FlowValidator.validate(document)
        #expect(issues.contains { $0.code == .edgeToUnknownAction })

        do {
            _ = try FlowImporter.flow(from: document)
            Issue.record("expected FlowFormatError.invalidDocument to be thrown")
        } catch let FlowFormatError.invalidDocument(thrownIssues) {
            #expect(thrownIssues.contains { $0.code == .edgeToUnknownAction })
        }
    }

    /// `minimalDocument()` plus a Notify action with `config`, optionally wired from the trigger.
    private static func documentWithNotify(
        slug: String = "tell_me",
        config: [String: Any],
        wired: Bool
    ) -> [String: Any] {
        var dict = minimalDocument()
        var actions = dict["actions"] as? [[String: Any]] ?? []
        actions.append([
            "slug": slug,
            "type": "notify",
            "name": "Tell me",
            "config": config,
            "position": ["x": 0, "y": 100],
        ])
        dict["actions"] = actions
        dict["edges"] = wired ? [["from": "trigger_one", "port": "default", "to": slug]] : []
        return dict
    }

    @Test func templateSyntaxErrorFailsValidationAndImport() throws {
        let dict = Self.documentWithNotify(config: ["body": ["text": "{{ trigger.value"]], wired: true)
        let document = try FlowFormat.decode(Self.encode(dict))

        let issue = try #require(FlowValidator.validate(document).first { $0.code == .templateSyntax })
        #expect(issue.severity == .error)
        #expect(issue.field == "body.text")

        do {
            _ = try FlowImporter.flow(from: document)
            Issue.record("expected FlowFormatError.invalidDocument to be thrown")
        } catch let FlowFormatError.invalidDocument(thrownIssues) {
            #expect(thrownIssues.contains { $0.code == .templateSyntax })
        }
    }

    @Test func reservedSlugFailsImport() throws {
        let dict = Self.documentWithNotify(slug: "null", config: ["title": "Hi"], wired: true)
        let document = try FlowFormat.decode(Self.encode(dict))
        do {
            _ = try FlowImporter.flow(from: document)
            Issue.record("expected FlowFormatError.invalidDocument to be thrown")
        } catch let FlowFormatError.invalidDocument(thrownIssues) {
            #expect(thrownIssues.map(\.code) == [.reservedSlug])
        }
    }

    @Test func warningsOnlyDocumentImportsDisabled() throws {
        let dict = Self.documentWithNotify(config: ["body": "{{ ghost.x }}"], wired: false)
        let document = try FlowFormat.decode(Self.encode(dict))

        let issues = FlowValidator.validate(document)
        #expect(Set(issues.map(\.code)) == [.unresolvedReference, .unreachableAction])
        #expect(issues.allSatisfy { $0.severity == .warning })

        let flow = try FlowImporter.flow(from: document)
        #expect(flow.enabled == false, "an imported Flow must start disabled until reviewed")
        #expect(flow.validate() == issues)
    }

    // MARK: Bounded messages (security review 2026-11-15, finding 16)

    @Test func displayFragmentCutsLongTextAndBlanksControlCharacters() {
        #expect(FlowFormat.displayFragment("sereno.flow") == "sereno.flow")
        let exact = String(repeating: "a", count: FlowFormat.displayFragmentLimit)
        #expect(FlowFormat.displayFragment(exact) == exact)
        let long = String(repeating: "b", count: 10000)
        #expect(FlowFormat.displayFragment(long) == String(repeating: "b", count: 64) + "…")
        #expect(FlowFormat.displayFragment("one\ntwo\tthree") == "one two three")
    }

    @Test func wrongFormatMessageQuotesOnlyAFragment() throws {
        var dict = Self.minimalDocument()
        let long = String(repeating: "x", count: 100_000)
        dict["format"] = long
        do {
            _ = try FlowFormat.decode(Self.encode(dict))
            Issue.record("expected wrongFormat")
        } catch let error as FlowFormatError {
            #expect(error == .wrongFormat(found: long), "the error keeps the value; only the message is cut")
            #expect(error.description.count < 200)
            #expect(error.description.contains(String(repeating: "x", count: 64) + "…"))
        }
    }

    @Test func unknownKeyMessageQuotesOnlyAFragment() throws {
        var dict = Self.minimalDocument()
        dict[String(repeating: "k", count: 50000)] = true
        do {
            _ = try FlowFormat.decode(Self.encode(dict))
            Issue.record("expected unknownKey")
        } catch let error as FlowFormatError {
            #expect(error.description.count < 200)
        }
    }

    @Test func invalidDeviceRefKeyMessageQuotesOnlyAFragment() throws {
        var dict = Self.minimalDocument()
        let key = "Not A Slug " + String(repeating: "z", count: 50000)
        dict["device_refs"] = [key: ["type": "light", "capabilities": ["on_off"], "hint": "Lamp"]]
        do {
            _ = try FlowFormat.decode(Self.encode(dict))
            Issue.record("expected malformedJSON")
        } catch let FlowFormatError.malformedJSON(message) {
            #expect(message.contains("Invalid device_refs key"))
            #expect(!message.contains(String(repeating: "z", count: 65)), "neither the message nor the coding path")
            #expect(message.count < 1000)
        }
    }

    // MARK: Raw device ids (security review 2026-11-15, finding 7)

    /// `minimalDocument()` plus a Device Action with `config`, wired from the trigger.
    private static func documentWithDeviceAction(_ config: [String: Any]) -> [String: Any] {
        var dict = minimalDocument()
        var actions = dict["actions"] as? [[String: Any]] ?? []
        actions.append([
            "slug": "door", "type": "device_action", "name": "Door", "config": config,
            "position": ["x": 0, "y": 100],
        ])
        dict["actions"] = actions
        dict["edges"] = [["from": "trigger_one", "port": "default", "to": "door"]]
        return dict
    }

    @Test func rawDeviceIDIsAWarningThatDoesNotBlock() throws {
        let raw = "6F1A2B3C-0000-4000-8000-ABCDEF012345"
        let dict = Self.documentWithDeviceAction(["device_id": raw, "capability": "lock", "value": "unsecured"])
        let document = try FlowFormat.decode(Self.encode(dict))
        let issue = try #require(FlowValidator.validate(document).first { $0.field == "device_id" })
        #expect(issue.severity == .warning)
        #expect(issue.action == "door")
        #expect(issue.message.contains("names a device by its id"))
        #expect(issue.message.contains(raw))
        let flow = try FlowImporter.flow(from: document)
        #expect(flow.actions.last?.config["device_id"] == .string(raw), "kept verbatim, so the sheet must say so")

        let listed = Self.documentWithDeviceAction([
            "device_ids": ["$device.lamp", raw], "capability": "on_off", "value": true,
        ])
        #expect(try FlowValidator.validate(FlowFormat.decode(Self.encode(listed))).contains {
            $0.field == "device_ids"
        })
    }

    @Test func referencesAnyAndTemplatesAreNotRawDeviceIDs() throws {
        for deviceID in ["$device.front_door", "{{ trigger.device.id }}"] {
            let dict = Self.documentWithDeviceAction(["device_id": deviceID, "capability": "lock", "value": "secured"])
            let issues = try FlowValidator.validate(FlowFormat.decode(Self.encode(dict)))
            #expect(!issues.contains { $0.field == "device_id" }, "\(deviceID)")
        }
        let any = Self.documentWithDeviceAction(["device_id": "any", "capability": "lock", "mode": "get"])
        #expect(try !FlowValidator.validate(FlowFormat.decode(Self.encode(any))).contains {
            $0.field == "device_id"
        })
        #expect(FlowValidator.isRawDeviceID("ABC"))
        #expect(!FlowValidator.isRawDeviceID(""))
    }
}

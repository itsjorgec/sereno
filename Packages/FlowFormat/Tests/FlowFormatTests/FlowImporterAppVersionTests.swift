// FlowImporterAppVersionTests — the importer refuses a document that needs a newer app (ADR 0034 §8).
import FlowEngine
import FlowFormat
import Testing

@Suite("FlowImporter app_min_version (ADR 0034 §8)")
struct FlowImporterAppVersionTests {
    static func document(requiring version: String?) throws -> FlowDocument {
        let flow = Flow(slug: "fan", name: "Fan", actions: [
            Action(
                slug: "speed",
                type: .deviceEvent,
                name: "Speed",
                config: ["device_id": "any", "capability": "fan_speed"]
            ),
        ])
        var document = try FlowExporter.document(from: flow) { _ in nil }
        document.requires = version.map { FlowDocument.Requirements(appMinVersion: $0, backends: ["homekit"]) }
        return document
    }

    @Test("older and equal requirements import; a newer one is refused with the version named")
    func olderEqualNewer() throws {
        _ = try FlowImporter.flow(from: Self.document(requiring: "0.1.0"), appVersion: "0.2.0")
        _ = try FlowImporter.flow(from: Self.document(requiring: "0.2.0"), appVersion: "0.2.0")
        _ = try FlowImporter.flow(from: Self.document(requiring: "0.2"), appVersion: "0.2.0")
        _ = try FlowImporter.flow(from: Self.document(requiring: "0.10.0"), appVersion: "0.10.1")
        #expect(throws: FlowFormatError.requiresNewerApp(required: "0.2.0")) {
            try FlowImporter.flow(from: Self.document(requiring: "0.2.0"), appVersion: "0.1.0")
        }
        #expect(throws: FlowFormatError.requiresNewerApp(required: "0.10.0")) {
            try FlowImporter.flow(from: Self.document(requiring: "0.10.0"), appVersion: "0.9.9")
        }
        #expect(FlowFormatError.requiresNewerApp(required: "0.2.0").description
            == "This Flow needs Sereno 0.2.0 or newer.")
    }

    @Test("the refusal names the parsed version, never the document's string unbounded")
    func refusalIsBounded() throws {
        let long = "9.0.0-" + String(repeating: "x\u{7}", count: 25000)
        #expect(throws: FlowFormatError.requiresNewerApp(required: "9.0.0")) {
            try FlowImporter.flow(from: Self.document(requiring: long), appVersion: "0.2.0")
        }
        #expect(FlowFormatError.requiresNewerApp(required: long)
            .description == "This Flow needs Sereno 9.0.0 or newer.")
        #expect(FlowFormatError.requiresNewerApp(required: "1.2")
            .description == "This Flow needs Sereno 1.2.0 or newer.")
        let odd = FlowFormatError.requiresNewerApp(required: "v\u{0}" + String(repeating: "z", count: 5000)).description
        #expect(odd == "This Flow needs Sereno v" + String(repeating: "z", count: 15) + " or newer.")
        #expect(FlowFormat.displayAppVersion("1.2.3+build") == "1.2.3")
    }

    @Test("the default is this build's version, so its own exports import")
    func defaultIsCurrent() throws {
        _ = try FlowImporter.flow(from: Self.document(requiring: FlowFormat.capabilitySetV2AppMinVersion))
        #expect(throws: FlowFormatError.self) {
            try FlowImporter.flow(from: Self.document(requiring: "99.0.0"))
        }
    }

    @Test("an unparsable version, or none, is accepted (refusing would block hand-written documents)")
    func malformedAccepted() throws {
        for version in ["", "latest", "1.x", "1.2.3.4", "v1.0.0", "-1.0.0"] {
            _ = try FlowImporter.flow(from: Self.document(requiring: version), appVersion: "0.1.0")
        }
        _ = try FlowImporter.flow(from: Self.document(requiring: nil), appVersion: "0.1.0")
        _ = try FlowImporter.flow(from: Self.document(requiring: "9.0.0"), appVersion: "dev")
    }

    @Test("version parsing")
    func parsing() {
        #expect(FlowFormat.appVersion("0.2.0") == [0, 2, 0])
        #expect(FlowFormat.appVersion("1") == [1, 0, 0])
        #expect(FlowFormat.appVersion("1.2.3-beta.1+7") == [1, 2, 3])
        #expect(FlowFormat.appVersion("1..2") == nil)
        #expect(FlowFormat.appVersion("1.2.3.4") == nil)
        #expect(FlowFormat.appVersion("١.٢.٣") == nil, "ASCII digits only")
        #expect(FlowFormat.appVersion("0.2.0", satisfies: "0.1.9"))
        #expect(!FlowFormat.appVersion("0.2.0", satisfies: "0.2.1"))
    }
}

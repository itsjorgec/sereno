// SkillExamplesTests — the worked examples the sereno-flows Claude skill ships (ADR 0036) validate clean through
// the same path as `sereno-validate`, and a broken copy is reported with its path.
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("Skill examples (.claude/skills/sereno-flows)")
struct SkillExamplesTests {
    /// This file sits five levels below the repo root.
    static let examplesDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".claude/skills/sereno-flows/references/examples")

    static let examples: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: examplesDirectory.path)) ?? []
        return names.filter { $0.hasSuffix(".flow.json") }.sorted()
    }()

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: examplesDirectory.appendingPathComponent(name))
    }

    @Test func theFiveExamplesAreThere() {
        #expect(Self.examples == [
            "daily-humidity-summary.flow.json",
            "door-opened-while-away.flow.json",
            "light-on-at-sunset.flow.json",
            "log-humidity-every-10-min.flow.json",
            "webhook-movie-scene.flow.json",
        ])
    }

    @Test("validates clean, imports disabled, carries no raw device id", arguments: examples)
    func exampleIsClean(name: String) throws {
        let data = try Self.data(name)
        let report = DocumentReport(validating: data)
        #expect(report.lines.isEmpty, "\(name): \(report.text)")
        #expect(report.status == DocumentReport.cleanStatus)

        let document = try FlowFormat.decode(data)
        let flow = try FlowImporter.flow(from: document)
        #expect(!flow.enabled)
        #expect(flow.actions.contains { $0.isTrigger })
        #expect(flow.actions.allSatisfy { !$0.name.isEmpty })

        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(!text.contains("homekit:"), "device ids are symbolic $device.<ref> strings or \"any\"")
        for ref in document.deviceRefs ?? [:] {
            #expect(text.contains("$device.\(ref.key.rawValue)"), "\(name): device_refs.\(ref.key) is unused")
        }
    }

    @Test("every $device reference has a device_refs entry", arguments: examples)
    func deviceReferencesAreDeclared(name: String) throws {
        let document = try FlowFormat.decode(Self.data(name))
        let declared = Set((document.deviceRefs ?? [:]).keys)
        for action in document.actions {
            for (_, text) in Self.strings(in: .object(action.config)) {
                guard let ref = DeviceReference.ref(in: .string(text)) else { continue }
                #expect(
                    declared.contains(ref),
                    "\(name): \(action.slug) uses $device.\(ref) without a device_refs entry"
                )
            }
        }
    }

    @Test("a broken copy of an example fails with the path of the problem")
    func brokenExampleNamesThePath() throws {
        let text = try #require(String(bytes: Self.data("light-on-at-sunset.flow.json"), encoding: .utf8))
        let misspelt = text.replacingOccurrences(of: "\"capability\": \"on_off\"", with: "\"capabilty\": \"on_off\"")
        let report = DocumentReport(validating: Data(misspelt.utf8))
        #expect(report.status == DocumentReport.errorStatus)
        #expect(report.errors.map(\.path) == ["actions.porch_light_on.capability"])
        #expect(report.errors.first?.message.contains("is required") == true)

        let dangling = text.replacingOccurrences(of: "\"to\": \"porch_light_on\"", with: "\"to\": \"porch\"")
        let edges = DocumentReport(validating: Data(dangling.utf8))
        #expect(edges.status == 1)
        #expect(edges.errors.map(\.path) == ["edges.at_sunset->porch"])
    }

    /// Every string leaf under `value`.
    private static func strings(in value: JSONValue) -> [(String, String)] {
        switch value {
        case let .string(text): [("", text)]
        case let .array(elements): elements.flatMap(strings)
        case let .object(members): members.values.flatMap(strings)
        case .null, .bool, .number: []
        }
    }
}

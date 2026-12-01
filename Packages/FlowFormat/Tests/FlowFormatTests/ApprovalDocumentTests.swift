// ApprovalDocumentTests — the approval action and `ignore_flow_writes` in the document layer (ADR 0040 §2, §9).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("Approvals in documents (ADR 0040 §9)")
struct ApprovalDocumentTests {
    static func flow(slug: Slug = "ask", approval: [String: JSONValue], extra: [Action] = [], edges: [Edge] = [])
        -> Flow
    {
        let trigger = Action(slug: "start", type: .webhook, name: "Start", config: ["path": "ask"])
        let ask = Action(slug: "ask", type: .approval, name: "Ask", config: approval)
        let notify = Action(slug: "yes", type: .notify, name: "Yes", config: ["title": "ok"])
        return Flow(
            slug: slug,
            name: "Ask",
            actions: [trigger, ask, notify] + extra,
            edges: [Edge(from: "start", to: "ask"), Edge(from: "ask", port: .approved, to: "yes")] + edges
        )
    }

    static func issues(_ flow: Flow) throws -> [FlowIssue] {
        let document = try FlowExporter.document(from: flow) { _ in nil }
        return FlowValidator.validate(document)
    }

    @Test func schemaListsTheTypeAndPorts() throws {
        let text = try #require(String(bytes: FlowFormat.schemaData(), encoding: .utf8))
        #expect(text.contains("\"approval\""))
        #expect(text.contains("\"approved\"") && text.contains("\"denied\""))
    }

    @Test func aGoodApprovalIsClean() throws {
        #expect(try Self.issues(Self.flow(approval: ["title": "Was that you?"])).isEmpty)
    }

    @Test("the §2 rules are reported", arguments: [
        ([:] as [String: JSONValue], "title"),
        (["title": "x", "timeout": "5s"] as [String: JSONValue], "timeout"),
        (["title": "x", "timeout": "8d"] as [String: JSONValue], "timeout"),
        (["title": "x", "on_timeout": "maybe"] as [String: JSONValue], "on_timeout"),
        (["title": "x", "responders": [1]] as [String: JSONValue], "responders[0]"),
        (
            ["title": "x", "labels": ["approve": "This label is far too long to fit"]] as [String: JSONValue],
            "labels.approve"
        ),
    ])
    func ruleBreaks(config: [String: JSONValue], field: String) throws {
        let found = try Self.issues(Self.flow(approval: config))
        #expect(found.contains { $0.severity == .error && $0.code == .invalidConfig && $0.field == field }, "\(found)")
    }

    @Test func edgeFromAPortTheTypeLacksIsReported() throws {
        let flow = Self.flow(approval: ["title": "x"], edges: [Edge(from: "ask", port: .true, to: "yes")])
        #expect(try Self.issues(flow).contains { $0.code == .edgeFromInvalidPort })
        let reverse = Flow(slug: "c", name: "C", actions: [
            Action(slug: "start", type: .webhook, name: "S", config: ["path": "c"]),
            Action(slug: "n", type: .notify, name: "N", config: ["title": "t"]),
        ], edges: [Edge(from: "start", to: "n"), Edge(from: "n", port: .approved, to: "n")])
        #expect(try Self.issues(reverse).contains { $0.code == .edgeFromInvalidPort })
    }

    @Test func approvalInAWaitedFlowWarns() throws {
        let caller = Flow(slug: "caller", name: "Caller", actions: [
            Action(slug: "start", type: .webhook, name: "S", config: ["path": "c"]),
            Action(slug: "call", type: .sendToFlow, name: "Call", config: ["target_flow": "ask"]),
        ], edges: [Edge(from: "start", to: "call")])
        let documents = try [Self.flow(approval: ["title": "x"]), caller]
            .map { try FlowExporter.document(from: $0) { _ in nil } }
        let found = FlowValidator.waitedApprovalIssues(documents)
        #expect(found.count == 1)
        #expect(found.first?.severity == .warning)
        #expect(found.first?.action?.rawValue == "call")
        #expect(found.first?.message.hasPrefix(FlowValidator.approvalInWaitedFlowCode) == true)

        var fire = caller
        fire.actions[1].config["mode"] = "fire_and_forget"
        let quiet = try [Self.flow(approval: ["title": "x"]), fire]
            .map { try FlowExporter.document(from: $0) { _ in nil } }
        #expect(FlowValidator.waitedApprovalIssues(quiet).isEmpty)
    }

    @Test func aFlowThatWaitsOnItselfWarnsInOneDocument() throws {
        let waitsOnItself = Self.flow(approval: ["title": "x"], extra: [
            Action(slug: "call", type: .sendToFlow, name: "Call", config: ["target_flow": "ask"]),
        ])
        let found = try Self.issues(waitsOnItself)
        #expect(found.contains { $0.message.hasPrefix(FlowValidator.approvalInWaitedFlowCode) })
    }

    @Test func appVersionIsRaisedByApprovalsAndIgnoreFlowWrites() throws {
        #expect(FlowFormat.approvalsAppMinVersion == "0.3.0")
        #expect(FlowFormat.appVersion(FlowFormat.currentAppVersion, satisfies: FlowFormat.approvalsAppMinVersion))
        #expect(FlowFormat.appMinVersion(for: [Self.flow(approval: ["title": "x"])]) == "0.3.0")
        func event(_ ignore: Bool?) -> Flow {
            var config: [String: JSONValue] = ["device_id": "any", "capability": "on_off"]
            if let ignore {
                config["ignore_flow_writes"] = .bool(ignore)
            }
            return Flow(
                slug: "e",
                name: "E",
                actions: [Action(slug: "ev", type: .deviceEvent, name: "Ev", config: config)]
            )
        }
        #expect(FlowFormat.appMinVersion(for: [event(true)]) == "0.3.0")
        #expect(FlowFormat.appMinVersion(for: [event(false)]) == "0.1.0")
        #expect(FlowFormat.appMinVersion(for: [event(nil)]) == "0.1.0")
        let document = try FlowExporter.document(from: Self.flow(approval: ["title": "x"])) { _ in nil }
        #expect(document.requires?.appMinVersion == "0.3.0")
    }

    @Test func anOlderBuildRefusesWithTheVersion() throws {
        let document = try FlowExporter.document(from: Self.flow(approval: ["title": "x"])) { _ in nil }
        #expect(throws: FlowFormatError.requiresNewerApp(required: "0.3.0")) {
            try FlowImporter.flow(from: document, appVersion: "0.2.0")
        }
        #expect(FlowFormatError.requiresNewerApp(required: "0.3.0").description
            .hasPrefix("This Flow needs Sereno 0.3.0"))
        _ = try FlowImporter.flow(from: document, appVersion: "0.3.0")
    }
}

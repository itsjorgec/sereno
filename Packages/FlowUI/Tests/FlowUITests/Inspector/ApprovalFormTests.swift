// ApprovalFormTests — the Approval node's line (D-142), its inspector form and words (D-143), the Device Event
// switch (D-144), the palette's words for Approval and the test preview.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Approval form and node")
struct ApprovalFormTests {
    static let channels = ApprovalChannelNames([
        (slug: "mac", name: "This Mac"), (slug: "home-alerts", name: "Home alerts"),
    ])

    static func subtitle(_ config: [String: JSONValue], channels: ApprovalChannelNames = channels) -> CanvasSubtitle {
        let action = Action(slug: "ask", type: .approval, name: "Was that you?", config: config)
        return CanvasSubtitles.subtitle(
            for: action, devices: CanvasDeviceNames.notLoaded.with(approvalChannels: channels)
        )
    }

    // MARK: - Node (D-142)

    @Test("The node line names the channel, the wait and what silence means")
    func nodeLine() {
        #expect(Self.subtitle([:]).text == "This Mac · 10 min, then denied")
        #expect(Self.subtitle(["channel": "home-alerts", "timeout": "2h", "on_timeout": "approved"]).text
            == "Home alerts · 2 h, then approved")
        #expect(Self.subtitle(["timeout": "90m"]).text == "This Mac · 1 h 30 min, then denied")
        #expect(Self.subtitle(["timeout": "7d"]).text == "This Mac · 7 d, then denied")
        #expect(Self.subtitle(["timeout": "30s"]).text == "This Mac · 30 s, then denied")
        #expect(Self.subtitle(["timeout": "{{ trigger.wait }}"]).text
            == "This Mac · waits {{ trigger.wait }}, then denied")
        #expect(Self.subtitle([:]).spokenText == "asks This Mac, waits 10 minutes, then denied")
    }

    @Test("A slug no channel on this Mac has leads with Unknown channel in warning, once the list is read")
    func unknownChannel() {
        let line = Self.subtitle(["channel": "slack-home"])
        #expect(line.text == "Unknown channel · 10 min, then denied")
        #expect(line.warning == .unknownChannel && line.warningLength == "Unknown channel".utf16.count)
        let early = Self.subtitle(["channel": "slack-home"], channels: .notLoaded)
        #expect(early.text == "slack-home · 10 min, then denied" && early.warning == nil)
        #expect(Self.subtitle([:], channels: .notLoaded).text == "This Mac · 10 min, then denied")
    }

    @Test("A waiting Approval draws the hollow badge and its footer words in the footer")
    func waitingBadge() {
        let overlay = CanvasRunOverlay(
            runID: RunID(), nodes: ["ask": .init(status: .waiting, note: "Waiting for This Mac · 8 min left")],
            edges: [:], isLive: false
        )
        let style = CanvasRunStyle.node("ask", in: overlay)
        #expect(style.badge == .waiting && !style.pulses && style.note == "Waiting for This Mac · 8 min left")
        let flow = Flow(slug: "f", name: "F", actions: [Action(slug: "ask", type: .approval, name: "Ask")])
        let scene = CanvasScene(flow: flow, overlay: overlay)
        #expect(scene.nodes.first?.footer == "Waiting for This Mac · 8 min left")
        #expect(CanvasSubtitles.footer(notes: "n", isReturn: true, errorMessage: "e", runNote: "w")
            == "e · w · n · Flow return")
    }

    @Test("The palette finds Approval by its other words; the tray lists it after Send to Flow")
    func palette() {
        for word in ["approve", "deny", "ask", "confirm", "permission"] {
            #expect(PaletteSearch.actions(word).contains { $0.type == .approval }, "\(word)")
        }
        let logic = ActionType.allCases.filter { $0.category == .logic }
        #expect(logic == [.condition, .delay, .sendToFlow, .approval])
    }

    // MARK: - Inspector (D-143)

    @Test("The schema's labels, help and placeholders are D-143's")
    func schema() {
        let fields = ActionSchemas.fields(for: .approval)
        #expect(fields.map(\.label) == [
            "Channel",
            "Title",
            "Body",
            "Wait for",
            "If no answer",
            "Who can answer",
            "Buttons",
        ])
        let byKey = Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0) })
        #expect(byKey["title"]?.placeholder == "Was that you?")
        #expect(byKey["body"]?.placeholder == "The {{ trigger.device.name }} just came on.")
        #expect(byKey["body"]?.help
            == "Sent as written to the people who answer. Name a device with {{ trigger.device.name }}.")
        #expect(byKey["timeout"]?.help == "30 seconds to 7 days." && byKey["timeout"]?.placeholder == "10m")
        #expect(byKey["on_timeout"]?.kind.options.map(\.title) == ["Deny", "Approve"])
        #expect(byKey["on_timeout"]?.prefersSegments == true)
    }

    @Test("The channel popup lists This Mac, the channels that are on by name, then those that are off")
    func choices() {
        let records = [
            ApprovalChannelRecord(slug: "old", kind: .slack, name: "Old workspace", enabled: false),
            ApprovalChannelRecord(slug: "family", kind: .discord, name: "Family"),
            ApprovalChannelRecord(slug: "mac", kind: .mac, name: "This Mac"),
            ApprovalChannelRecord(
                slug: "home-alerts", kind: .slack, name: "Home alerts", config: ["responders": ["U1", "U2"]]
            ),
        ]
        let choices = ApprovalForm.choices(records)
        #expect(choices.map(\.name) == ["This Mac", "Family", "Home alerts", "Old workspace"])
        #expect(choices.map(\.secondary) == ["Notifications", "Discord", "Slack", "Slack · off"])
        #expect(ApprovalForm.choices(nil).map(\.slug) == ["mac"])
        #expect(choices[2].responders == ["U1", "U2"])
    }

    @Test("The channel line: off, not ready with Set it up, unknown")
    func channelLine() {
        let choices = [
            ApprovalChannelChoice(slug: "mac", name: "This Mac", kind: .mac, isEnabled: true, responders: []),
            ApprovalChannelChoice(slug: "home", name: "Home alerts", kind: .slack, isEnabled: true, responders: []),
            ApprovalChannelChoice(slug: "old", name: "Old", kind: .slack, isEnabled: false, responders: []),
        ]
        #expect(ApprovalForm.channelLine(slug: "old", choices: choices, loaded: true, readiness: nil)?.text
            == "This channel is off. Questions fail until you turn it on in Settings › Approval channels.")
        let notReady = ApprovalForm.channelLine(
            slug: "home", choices: choices, loaded: true, readiness: .needsPublicURL
        )
        #expect(notReady?.text == "Home alerts needs a public URL." && notReady?.offersSetUp == true)
        #expect(ApprovalForm.channelLine(slug: "home", choices: choices, loaded: true, readiness: .ready) == nil)
        #expect(ApprovalForm.channelLine(slug: "slack-home", choices: choices, loaded: true, readiness: nil)?.text
            == "No channel “slack-home” on this Mac. Choose one, or add it in Settings › Approval channels.")
        #expect(ApprovalForm.channelLine(slug: "slack-home", choices: choices, loaded: false, readiness: nil) == nil)
        #expect(ApprovalForm.readinessWords(.needsCredential(field: "signing_secret")) == "needs a signing secret")
        #expect(ApprovalForm.readinessWords(.needsConfig(field: "public_key")) == "needs a public key")
    }

    @Test("Who can answer: help, placeholders and id shapes")
    func responders() {
        #expect(ApprovalForm.respondersHelp(own: [], channel: ["U1", "U2"])
            == "Empty: the channel’s list answers (2 people).")
        #expect(ApprovalForm
            .respondersHelp(own: ["U1"], channel: []) == "Only these people. The channel’s list is not used.")
        #expect(ApprovalForm.respondersHelp(own: [], channel: []) == nil)
        #expect(ApprovalForm.responderPlaceholder(.slack) == "Slack member ID, like U0123ABCD")
        #expect(ApprovalForm.responderPlaceholder(.discord) == "Discord user ID, like 80351110224678912")
        #expect(ApprovalForm.responderShapeWarning(["U0123ABCD", "W9"], kind: .slack) == nil)
        #expect(ApprovalForm.responderShapeWarning(["ana"], kind: .slack) == "Slack member IDs start with U or W.")
        #expect(ApprovalForm.responderShapeWarning(["80351110224678912"], kind: .discord) == nil)
        #expect(ApprovalForm.responderShapeWarning(["123"], kind: .discord) == "A Discord user ID is 17 to 20 digits.")
    }

    @Test("Credential references and long text are caught in the question")
    func textChecks() {
        #expect(ApprovalForm.namesCredential("Token {{ credentials.slack_token }}"))
        #expect(ApprovalForm.namesCredential("$credential:abc"))
        #expect(!ApprovalForm.namesCredential("credentials.x without braces"))
        #expect(!ApprovalForm.namesCredential("{{ mycredentials.x }}"))
        #expect(ApprovalForm.isTooLong(String(repeating: "a", count: 2001)))
        #expect(!ApprovalForm.isTooLong(String(repeating: "a", count: 2000)))
    }

    @Test("The engine's Approval findings read in D-143's words")
    func engineWords() {
        func problems(_ config: [String: JSONValue]) -> [String] {
            let flow = Flow(
                slug: "f", name: "F",
                actions: [
                    Action(slug: "go", type: .webhook, name: "Go", config: ["path": "go"]),
                    Action(slug: "ask", type: .approval, name: "Ask", config: config),
                ],
                edges: [Edge(from: "go", to: "ask")]
            )
            return InspectorProblems(issues: flow.validate(), action: "ask", type: .approval, config: config)
                .problems.map(\.text)
        }
        #expect(problems([:]).contains("Write a title or a body."))
        #expect(problems(["title": "Hi", "timeout": "10s"]).contains("Choose a wait between 30 seconds and 7 days."))
        #expect(problems(["title": "Hi", "labels": ["approve": .string(String(repeating: "y", count: 25))]])
            .contains("Keep each button to 24 characters."))
    }

    @Test("A Flow that runs this one and waits for it puts the warning on top")
    func waitedFlow() throws {
        let target = Flow(slug: "guard", name: "Porch light guard")
        func caller(_ name: String, mode: String?, timeout: Double? = nil) throws -> Flow {
            var config: [String: JSONValue] = ["target_flow": "guard"]
            if let mode {
                config["mode"] = .string(mode)
            }
            if let timeout {
                config["timeout_seconds"] = .number(timeout)
            }
            return try Flow(
                slug: #require(Slug(rawValue: name.lowercased())), name: name,
                actions: [Action(slug: "send", type: .sendToFlow, name: "Send", config: config)]
            )
        }
        let one = try ApprovalForm.waitingCallers(
            of: target, among: [target, caller("Bedtime", mode: nil), caller("Later", mode: "fire_and_forget")]
        )
        #expect(one.map(\.name) == ["Bedtime"])
        #expect(ApprovalForm.waitedFlowLine(one)
            == "“Bedtime” runs this Flow and waits 30 s for it. While this question is open, that wait fails.")
        #expect(try ApprovalForm.openCaller(#require(one.first)) == "Open “Bedtime” ›")
        let three = try ApprovalForm.waitingCallers(
            of: target,
            among: [caller("Bedtime", mode: "wait"), caller("Alarm", mode: nil, timeout: 60), caller("Dusk", mode: nil)]
        )
        #expect(ApprovalForm.waitedFlowLine(three)
            ==
            "“Alarm” and 2 other Flows run this Flow and wait for it. While this question is open, those waits fail.")
        #expect(ApprovalForm.waitedFlowLine([]) == nil)
    }

    @Test("Test this action for an Approval is a preview: headline, the question, the emitted shape")
    func preview() throws {
        let output: JSONValue = [
            "decision": "approved", "decided_by": ["channel": "mac", "id": .null, "name": "This Mac"],
            "decided_at": "2026-11-30T15:42:07Z", "waited_ms": 0, "comment": .null, "channel": "mac",
            "preview": [
                "title": "Was that you?", "body": "The Porch Light just came on.",
                "labels": ["approve": "Yes, it was me", "deny": "Deny"], "flow_name": "Porch light guard",
                "channel": "This Mac", "footer": "Sereno · Porch light guard · answer within 10 minutes",
            ],
        ]
        let presentation = TestResultPresentation(
            output: output, error: nil, durationMilliseconds: 3, type: .approval
        )
        #expect(presentation.headline == "Preview · not sent · This Mac")
        let preview = try #require(presentation.approvalPreview)
        #expect(preview.title == "Was that you?" && preview.approve == "Yes, it was me" && preview.deny == "Deny")
        #expect(preview.footer == "Sereno · Porch light guard · answer within 10 minutes")
        #expect(presentation.payload["preview"] == nil && presentation.payload["decision"] == "approved")
        let other = TestResultPresentation(output: output, error: nil, durationMilliseconds: 3, type: .transform)
        #expect(other.approvalPreview == nil && other.headline.hasPrefix("Succeeded"))
    }

    // MARK: - Device Event (D-144)

    @Test("Device Event ends with the Ignore changes made by Flows switch and its two help lines")
    func ignoreFlowWrites() throws {
        let rows = ActionSchemas.deviceEventFields(for: ["capability": "on"])
        let last = try #require(rows.last)
        #expect(last.key == "ignore_flow_writes" && last.label == "Ignore changes made by Flows")
        #expect(last.kind == .boolean && last.defaultValue == false && last.switchLabelAfter)
        #expect(last.help == "A change this Mac’s Flows wrote does not start this Flow. A person flipping the same "
            + "switch still does.")
        #expect(last.secondaryHelp?.hasPrefix("One miss: if a person sets the same value within 5 seconds") == true)
        #expect(ActionSchemas.fields(for: .deviceEvent).last?.key == "ignore_flow_writes")
    }
}

import FlowEngine
import Foundation
import Testing

@Suite("Flow validation")
struct FlowValidationTests {
    private let flow = SampleFlow.eveningMotionLights

    private func codes(_ flow: Flow) -> [FlowIssue.Code] {
        flow.validate().map(\.code)
    }

    @Test("The sample Flow has only its deliberate off-path warning (DESIGN §8)")
    func sampleIsValid() {
        let issues = flow.validate()
        #expect(issues.map(\.code) == SampleFlow.expectedIssueCodes)
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(issues.first?.action == "notify_arrival")
        #expect(issues.first?.field == "body")
    }

    @Test("duplicateSlug: two actions share one slug (PRD §9.1)")
    func duplicateSlug() {
        var broken = flow
        broken.actions.append(Action(slug: "lamp_on", type: .notify, name: "Clash"))
        let issue = broken.validate().first { $0.code == .duplicateSlug }
        #expect(issue?.severity == .error)
        #expect(issue?.action == "lamp_on")
    }

    @Test("edgeFromUnknownAction: the source is not in the Flow")
    func edgeFromUnknownAction() {
        let broken = flow.addingEdge(Edge(from: "ghost", port: .default, to: "lamp_off"))
        let issue = broken.validate().first { $0.code == .edgeFromUnknownAction }
        #expect(issue?.severity == .error)
        #expect(issue?.edge?.from == "ghost")
    }

    @Test("edgeToUnknownAction: the target is not in the Flow")
    func edgeToUnknownAction() {
        let broken = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "ghost"))
        let issue = broken.validate().first { $0.code == .edgeToUnknownAction }
        #expect(issue?.severity == .error)
        #expect(issue?.edge?.to == "ghost")
    }

    @Test("edgeIntoTrigger: triggers have no input port (D-02)")
    func edgeIntoTrigger() {
        let broken = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "motion_detected"))
        let issue = broken.validate().first { $0.code == .edgeIntoTrigger }
        #expect(issue?.severity == .error)
        #expect(issue?.action == "motion_detected")
    }

    @Test("edgeFromInvalidPort: the source type does not offer that port")
    func edgeFromInvalidPort() {
        let broken = flow.addingEdge(Edge(from: "lamp_on", port: .true, to: "lamp_off"))
        let issue = broken.validate().first { $0.code == .edgeFromInvalidPort }
        #expect(issue?.severity == .error)
        #expect(issue?.action == "lamp_on")
        #expect(issue?.edge?.port == .true)
        // The condition's true/false ports and every non-trigger error port are legal.
        #expect(!codes(flow.addingEdge(Edge(from: "lamp_on", port: .error, to: "lamp_off")))
            .contains(.edgeFromInvalidPort))
    }

    @Test("selfEdge: a node cannot connect to itself (DESIGN §5)")
    func selfEdge() {
        let broken = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "lamp_off"))
        let issue = broken.validate().first { $0.code == .selfEdge }
        #expect(issue?.severity == .error)
        #expect(issue?.action == "lamp_off")
    }

    @Test("returnActionUnknown: the Flow return points nowhere (D-06)")
    func returnActionUnknown() {
        var broken = flow
        broken.returnAction = "ghost"
        let issue = broken.validate().first { $0.code == .returnActionUnknown }
        #expect(issue?.severity == .error)
        #expect(issue?.action == "ghost")
    }

    @Test("emptyName: for the Flow and for an action")
    func emptyName() {
        var namelessFlow = flow
        namelessFlow.name = "   "
        let flowIssue = namelessFlow.validate().first { $0.code == .emptyName }
        #expect(flowIssue?.severity == .error)
        #expect(flowIssue?.action == nil)

        var namelessAction = flow
        namelessAction.actions[2].name = ""
        let actionIssue = namelessAction.validate().first { $0.code == .emptyName }
        #expect(actionIssue?.action == "lamp_on")
    }

    @Test("duplicateEdge: the same triple twice is a warning (DESIGN §5)")
    func duplicateEdge() {
        var broken = flow
        broken.edges.append(Edge(from: "lamp_on", port: .default, to: "wait_10m"))
        let issue = broken.validate().first { $0.code == .duplicateEdge }
        #expect(issue?.severity == .warning)
        #expect(issue?.edge == Edge(from: "lamp_on", port: .default, to: "wait_10m"))
        #expect(broken.normalized().validate() == flow.validate())
    }

    @Test("noTrigger: nothing can start a Run (PRD §7.1)")
    func noTrigger() {
        var broken = flow
        broken.actions.removeAll(where: \.isTrigger)
        broken.edges.removeAll { $0.from == "motion_detected" }
        let issue = broken.validate().first { $0.code == .noTrigger }
        #expect(issue?.severity == .warning)
        #expect(!codes(broken).contains(.unreachableAction), "noTrigger already covers every action")
    }

    @Test("unreachableAction: no path from a trigger (PRD §6.1)")
    func unreachableAction() {
        var broken = flow
        broken.actions.append(Action(slug: "stray", type: .notify, name: "Stray"))
        let issue = broken.validate().first { $0.code == .unreachableAction }
        #expect(issue?.severity == .warning)
        #expect(issue?.action == "stray")
        #expect(broken.validate().filter { $0.code == .unreachableAction }.count == 1)
    }

    @Test("cycle: a warning at save time (PRD §7.2 A8)")
    func cycle() {
        let broken = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "lamp_on"))
        let issue = broken.validate().first { $0.code == .cycle }
        #expect(issue?.severity == .warning)
        #expect(issue?.message.contains("lamp_off → lamp_on → wait_10m") == true)
    }

    @Test("disabledTrigger: the trigger is off (PRD §6)")
    func disabledTrigger() {
        var broken = flow
        broken.actions[0].enabled = false
        let issue = broken.validate().first { $0.code == .disabledTrigger }
        #expect(issue?.severity == .warning)
        #expect(issue?.action == "motion_detected")
    }

    @Test("Every code has a message and a stable raw value")
    func codesAreComplete() {
        #expect(FlowIssue.Code.allCases.count == 21)
        #expect(FlowIssue.Code.templateSyntax.rawValue == "template_syntax")
        #expect(FlowIssue.Code.reservedSlug.rawValue == "reserved_slug")
        #expect(FlowIssue.Code.cycle.rawValue == "cycle")
        #expect(FlowIssue.Code.duplicateSlug.rawValue == "duplicate_slug")
        #expect(FlowIssue.Severity.allCases.map(\.rawValue) == ["error", "warning"])
    }
}

import FlowEngine
import FlowUI
import Testing

@Suite("Template validation summary")
struct TemplateValidationSummaryTests {
    let context = TemplateFixtures.context

    @Test func emptyWhenEverythingResolves() {
        let summary = TemplateValidationSummary(
            templateIssues: PillSegmenter.issues(in: "{{ trigger.value }}", context: context)
        )
        #expect(summary.isEmpty)
        #expect(summary.title == nil)
        #expect(summary.secondaryLines.isEmpty)
        #expect(summary.jumpTarget == nil)
    }

    @Test func countsUnresolvedAndOffPath() {
        let source = "{{ lamp_off.verified }} {{ nobody }} {{ trigger.nope }} {{ check.result }}"
        let summary = TemplateValidationSummary(
            templateIssues: PillSegmenter.issues(in: source, context: context),
            field: "body"
        )
        #expect(summary.unresolvedCount == 2)
        #expect(summary.offPathCount == 2)
        #expect(summary.title == "2 unresolved references")
        #expect(summary.secondaryLines == ["2 references to branches that may not run"])
        #expect(summary.jumpTarget == TemplateValidationSummary.Target(
            field: "body",
            range: SourceRange(start: 27, end: 33)
        ))
    }

    @Test func singularWording() {
        let summary = TemplateValidationSummary(
            templateIssues: PillSegmenter.issues(in: "{{ nobody }} {{ lamp_off.verified }}", context: context)
        )
        #expect(summary.title == "1 unresolved reference")
        #expect(summary.offPathLine == "1 reference to a branch that may not run")
    }

    @Test func offPathOnlyLeadsWithTheMutedLine() {
        let summary = TemplateValidationSummary(
            templateIssues: PillSegmenter.issues(in: "{{ lamp_off.verified }}", context: context)
        )
        #expect(summary.unresolvedLine == nil)
        #expect(summary.title == "1 reference to a branch that may not run")
        #expect(summary.jumpTarget?.range.start == 3)
    }

    @Test func syntaxErrorsComeFirst() {
        let summary = TemplateValidationSummary(
            templateIssues: PillSegmenter.issues(in: "{{ nobody }} {{ x | nope }}", context: context)
        )
        #expect(summary.syntaxErrorCount == 1)
        #expect(summary.title == "1 template syntax error")
        #expect(summary.secondaryLines == ["1 unresolved reference"])
        #expect(summary.jumpTarget?.range.start == 3)
    }

    @Test func fromFlowIssuesOfOneAction() {
        var flow = TemplateFixtures.flow
        if let index = flow.actions.firstIndex(where: { $0.slug == "notify_me" }) {
            flow.actions[index].config = [
                "title": "{{ lamp_off.verified }}",
                "body": "{{ nobody.x }} and {{ trigger.value }}",
            ]
        }
        let summary = TemplateValidationSummary(flowIssues: flow.validate(), action: "notify_me")
        #expect(summary.unresolvedCount == 1)
        #expect(summary.offPathCount == 1)
        #expect(summary.jumpTarget?.field == "body")
        #expect(summary.jumpTarget?.range == SourceRange(start: 3, end: 11))
        #expect(TemplateValidationSummary(flowIssues: flow.validate(), action: "weather").isEmpty)
    }
}

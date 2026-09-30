// FlowTemplateValidationTests — `Flow.validate()` over template strings and reserved slugs
// (ADR 0022 §6, DESIGN §8, PRD §10).
import FlowEngine
import Testing

@Suite("Flow template validation")
struct FlowTemplateValidationTests {
    private let flow = SampleFlow.eveningMotionLights

    /// The sample Flow with `config[key] = value` set on `slug`.
    private func setting(_ key: String, _ value: JSONValue, on slug: Slug) -> Flow {
        Self.set(key, value, on: slug, in: flow)
    }

    /// The template issues only — everything the sample Flow does not already report, minus the typed-config
    /// findings the partial configs below also raise (`invalid_config`, tested in `Config/`).
    private func templateIssues(_ flow: Flow) -> [FlowIssue] {
        let baseline = SampleFlow.eveningMotionLights.validate()
        return flow.validate().filter { !baseline.contains($0) && $0.code != .invalidConfig }
    }

    @Test("templateSyntax: an unterminated expression is an error with field and range")
    func syntaxError() throws {
        let broken = setting("label", "{{ trigger.value", on: "lamp_on")
        let issue = try #require(templateIssues(broken).first)
        #expect(templateIssues(broken).count == 1)
        #expect(issue.code == .templateSyntax)
        #expect(issue.severity == .error)
        #expect(issue.action == "lamp_on")
        #expect(issue.field == "label")
        #expect(issue.range != nil)
        #expect(issue.message.hasPrefix("Action \"lamp_on\", field label: "))
    }

    @Test("unresolvedReference: a root that is neither a built-in nor a slug is a warning")
    func unresolvedReference() throws {
        let broken = setting("label", "Hi {{ ghost.x }}", on: "lamp_on")
        let issue = try #require(templateIssues(broken).first)
        #expect(issue.code == .unresolvedReference)
        #expect(issue.severity == .warning)
        #expect(issue.range == SourceRange(start: 6, end: 13))
        #expect(issue.message.contains("'ghost'"))
    }

    @Test("offPathReference: a slug on the other Condition branch is a warning (DESIGN §8)")
    func offPathReference() throws {
        // lamp_off is downstream of lamp_on; build_reading is on the fetch_weather branch.
        let broken = setting("label", "{{ build_reading.room }} {{ lamp_on.confirmed_value }}", on: "lamp_off")
        let issues = templateIssues(broken)
        #expect(issues.count == 1)
        let issue = try #require(issues.first)
        #expect(issue.code == .offPathReference)
        #expect(issue.severity == .warning)
        #expect(issue.action == "lamp_off")
        #expect(issue.range == SourceRange(start: 3, end: 21))
    }

    @Test("An action referencing itself is off its own upstream path")
    func selfReference() {
        let broken = setting("label", "{{ lamp_off.value }}", on: "lamp_off")
        #expect(templateIssues(broken).map(\.code) == [.offPathReference])
    }

    @Test("Upstream slugs and built-ins resolve; plain strings are never parsed")
    func cleanReferences() {
        let clean = setting(
            "label",
            ["a": "{{ lamp_on.value }} {{ after_sunset }} {{ now }} {{ env.x }} {{ flow.slug }}", "b": "} { }}"],
            on: "lamp_off"
        )
        #expect(templateIssues(clean).isEmpty)
        let plain = setting("label", "no braces } here {", on: "lamp_off")
        #expect(templateIssues(plain).isEmpty)
    }

    @Test("Field paths: dotted keys, array indexes and quoted non-identifier keys")
    func fieldPaths() {
        var broken = setting("payload", ["row": "{{ ghost }}", "source": "{{ flow.slug }}"], on: "log_to_sheet")
        broken = Self.set(
            "headers", ["X-Api-Key": "{{ ghost }}", "Accept": "application/json"], on: "fetch_weather", in: broken
        )
        broken = Self.set(
            "rules",
            [["left": "{{ trigger.value }}"], ["left": "{{ ghost }}", "right": ["{{ ghost }}"]]],
            on: "after_sunset",
            in: broken
        )
        broken = Self.set("on-top", "{{ ghost }}", on: "wait_10m", in: broken)
        let fields = templateIssues(broken).map { "\($0.action?.rawValue ?? "")/\($0.field ?? "")" }
        #expect(fields == [
            "after_sunset/rules[1].left",
            "after_sunset/rules[1].right[0]",
            "fetch_weather/headers[\"X-Api-Key\"]",
            "wait_10m/[\"on-top\"]",
            "log_to_sheet/payload.row",
        ])
    }

    @Test("reservedSlug: an action slugged null is an error (ADR 0022 §6)")
    func reservedSlug() throws {
        var broken = flow
        try broken.actions.append(Action(slug: #require(Slug(rawValue: "null")), type: .notify, name: "Null"))
        broken.edges.append(Edge(from: "lamp_off", port: .default, to: "null"))
        let issue = try #require(broken.validate().first { $0.code == .reservedSlug })
        #expect(issue.severity == .error)
        #expect(issue.action == "null")
        #expect(broken.validate().count { $0.code == .reservedSlug } == 1)
    }

    @Test("Template issues come after action issues and before edge issues")
    func ordering() {
        var broken = setting("label", "{{ ghost }}", on: "lamp_on")
        broken.actions[2].name = " "
        broken = broken.addingEdge(Edge(from: "lamp_on", port: .default, to: "nowhere"))
        let codes = broken.validate().map(\.code)
        #expect(codes == [.emptyName, .unresolvedReference, .offPathReference, .edgeToUnknownAction])
    }

    private static func set(_ key: String, _ value: JSONValue, on slug: Slug, in flow: Flow) -> Flow {
        var result = flow
        if let index = result.actions.firstIndex(where: { $0.slug == slug }) {
            result.actions[index].config[key] = value
        }
        return result
    }
}

// InspectorLogicTests — field coding, slugs and renames, the banner, test-result text and samples (DESIGN §8,
// D-12, D-17, D-20).

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Inspector — field coding")
struct InspectorFieldCodingTests {
    @Test("typed literals follow D-17; JSON arrays parse; templates stay strings")
    func typedValues() {
        #expect(InspectorFieldCoding.typedValue("72") == 72)
        #expect(InspectorFieldCoding.typedValue("true") == true)
        #expect(InspectorFieldCoding.typedValue("null") == .null)
        #expect(InspectorFieldCoding.typedValue("[10, 20]") == [10, 20])
        #expect(InspectorFieldCoding.typedValue("\"72\"") == "72")
        #expect(InspectorFieldCoding.typedValue("on") == "on")
        #expect(InspectorFieldCoding.typedValue("{{ trigger.value }}") == "{{ trigger.value }}")
    }

    @Test("literal text maps back to the same stored value")
    func literalRoundTrip() {
        let values: [JSONValue] = [72, 2.5, true, .null, [10, 20], "on", "72", "a, b", ["k": "v, w"]]
        for value in values {
            #expect(InspectorFieldCoding.typedValue(InspectorFieldCoding.literalText(value)) == value, "\(value)")
        }
    }

    @Test("blank text removes the key; text is stored per the coding")
    func textEdits() throws {
        let url = try #require(ActionSchemas.fields(for: .httpRequest).first { $0.key == "url" })
        let value = try #require(ActionSchemas.fields(for: .deviceAction).first { $0.key == "value" })
        #expect(InspectorFieldCoding.edits(forText: "", field: url) == ["url": InspectorFieldCoding.removal])
        #expect(InspectorFieldCoding.edits(forText: "https://x", field: url) == ["url": "https://x"])
        #expect(InspectorFieldCoding.edits(forText: "50", field: value) == ["value": 50])
    }

    @Test("one device writes device_id, several write device_ids[], none removes both (PRD §7.2 A2)")
    func deviceEdits() throws {
        let field = try #require(ActionSchemas.fields(for: .deviceAction).first { $0.key == "device_id" })
        var config: [String: JSONValue] = [:]
        InspectorFieldCoding.apply(InspectorFieldCoding.edits(forDevices: ["a"], field: field), to: &config)
        #expect(config == ["device_id": "a"])
        InspectorFieldCoding.apply(InspectorFieldCoding.edits(forDevices: ["a", "b"], field: field), to: &config)
        #expect(config == ["device_ids": ["a", "b"]])
        #expect(InspectorFieldCoding.deviceIDs(in: config) == ["a", "b"])
        InspectorFieldCoding.apply(InspectorFieldCoding.edits(forDevices: [], field: field), to: &config)
        #expect(config.isEmpty)
    }

    @Test("issue paths reduce to their top-level key")
    func topLevelKeys() {
        #expect(InspectorFieldCoding.topLevelKey(of: "rules[0].left") == "rules")
        #expect(InspectorFieldCoding.topLevelKey(of: "headers[\"X-Key\"]") == "headers")
        #expect(InspectorFieldCoding.topLevelKey(of: "payload.row") == "payload")
        #expect(InspectorFieldCoding.topLevelKey(of: "url") == "url")
    }

    @Test("the stored value wins over the default; absent reads the default")
    func effectiveValues() throws {
        let method = try #require(ActionSchemas.fields(for: .httpRequest).first { $0.key == "method" })
        #expect(InspectorFieldCoding.text(method, in: [:]) == "GET")
        #expect(InspectorFieldCoding.text(method, in: ["method": "POST"]) == "POST")
        #expect(InspectorFieldCoding.text(method, in: ["method": .null]) == "GET")
    }
}

@Suite("Inspector — slug row (D-12)")
@MainActor
struct SlugEditingTests {
    @Test("checks: unchanged, invalid, reserved, duplicate, valid")
    func checks() throws {
        let flow = UITest.chain()
        let lamp = try #require(flow.action("lamp"))
        #expect(SlugEditing.check("lamp", for: lamp, in: flow) == .unchanged)
        #expect(SlugEditing.check("Bad Slug", for: lamp, in: flow) == .invalidFormat)
        #expect(SlugEditing.check("1lamp", for: lamp, in: flow) == .invalidFormat)
        #expect(SlugEditing.check("true", for: lamp, in: flow) == .reserved)
        #expect(SlugEditing.check("notify", for: lamp, in: flow) == .duplicate)
        #expect(SlugEditing.check(" porch ", for: lamp, in: flow) == .valid("porch"))
    }

    @Test("references are counted over every action's templates")
    func referenceCounts() {
        let flow = UITest.chain()
        #expect(SlugEditing.referenceCount(to: "start", in: flow) == 2)
        #expect(SlugEditing.referenceCount(to: "lamp", in: flow) == 1)
        #expect(SlugEditing.referenceCount(to: "notify", in: flow) == 0)
    }

    @Test("the note says how many references will be updated")
    func notes() throws {
        let flow = UITest.chain()
        let start = try #require(flow.action("start"))
        let note = SlugEditing.note(for: .valid("begin"), text: "begin", in: flow, renaming: start.slug)
        #expect(note?.text == "2 references will be updated")
        #expect(note?.isError == false)
        #expect(SlugEditing.referenceNote(1) == "1 reference will be updated")
        #expect(SlugEditing.referenceNote(0) == "No action references this slug")
        #expect(SlugEditing.note(for: .duplicate, text: "lamp", in: flow, renaming: start.slug)?.isError == true)
        #expect(SlugEditing
            .renamedMessage("begin", references: 2) == "Renamed to \u{201C}begin\u{201D} · 2 references updated")
    }

    @Test("renaming rewrites references, keeps the selection and is one undo entry")
    func renameThroughDocument() throws {
        let document = try UITest.document()
        let start = try #require(document.flow.action("start"))
        document.setSelection(["start"])
        #expect(document.renameSlug(start.id, to: "begin"))
        #expect(document.flow.action("begin") != nil)
        #expect(document.flow.action("notify")?.config["body"] == "{{ begin.fired_at }}")
        #expect(document.flow.edges.contains(Edge(from: "begin", to: "lamp")))
        #expect(document.selection == ["begin"])
        #expect(!document.renameSlug(start.id, to: "lamp"))
        document.undo()
        #expect(document.flow.action("start") != nil)
    }

    @Test("the slug follows the name until edited by hand")
    func slugFollowsName() throws {
        let document = try UITest.document()
        let lamp = try #require(document.flow.action("lamp"))
        #expect(SlugEditing.followsName(lamp))
        document.setName(lamp.id, to: "Porch Lamp")
        #expect(document.flow.actions.first { $0.id == lamp.id }?.slug == "porch_lamp")
        document.renameSlug(lamp.id, to: "custom")
        let edited = try #require(document.action(id: lamp.id))
        #expect(!SlugEditing.followsName(edited))
        document.setName(lamp.id, to: "Hall Lamp")
        #expect(document.action(id: lamp.id)?.slug == "custom")
    }

    @Test("config edits in one field coalesce into one undo entry")
    func configCoalesces() throws {
        let clock = UITest.Clock()
        let document = try UITest.document(clock: clock)
        let notify = try #require(document.flow.action("notify"))
        for title in ["H", "Hi", "Hi!"] {
            document.setConfig(notify.id, key: "title", .string(title))
            clock.advance(0.1)
        }
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.flow.action("notify")?.config["title"] == "{{ lamp.on }}")
    }
}

@Suite("Inspector — problems (D-137)")
struct InspectorProblemsLogicTests {
    static func problems(_ flow: Flow, _ slug: Slug) -> InspectorProblems {
        let action = flow.actions.first { $0.slug == slug }
        return InspectorProblems(
            issues: flow.validate(), action: slug, type: action?.type ?? .notify, config: action?.config ?? [:]
        )
    }

    @Test("a clean action has no problem")
    func clean() {
        #expect(Self.problems(UITest.chain(), "notify").isEmpty)
    }

    @Test("an unresolved reference is one warning on its field")
    func unresolved() throws {
        var flow = UITest.chain()
        flow.actions[2].config["title"] = "{{ nope.value }}"
        let problems = Self.problems(flow, "notify")
        let problem = try #require(problems.problems.first)
        #expect(problem.text == "1 unresolved reference")
        #expect(problem.severity == .warning)
        #expect(problem.fieldKey == "title")
        #expect(problems.messages(forKeys: ["title"]) == [problem])
        #expect(problems.fieldless.isEmpty)
        #expect(problems.firstFieldKey == "title")
    }

    @Test("a config error reads as its field's sentence; several stay on their own fields")
    func configErrors() throws {
        let one = Flow(slug: "f", name: "F", actions: [Action(slug: "web", type: .httpRequest, name: "Web")])
        let problems = Self.problems(one, "web")
        let first = try #require(problems.problems.first)
        #expect(first.text == "Request URL is required.")
        #expect(first.severity == .error)
        #expect(first.fieldKey == "url")
        #expect(problems.firstFieldKey == "url")
        let two = Flow(slug: "f", name: "F", actions: [Action(slug: "row", type: .store, name: "Row")])
        let store = Self.problems(two, "row")
        #expect(store.count == 2)
        #expect(store.problems.allSatisfy { $0.fieldKey != nil })
    }

    @Test("an off-path reference is a note")
    func offPath() {
        var flow = UITest.chain()
        flow.actions.append(Action(slug: "side", type: .transform, name: "Side", config: ["template": ["a": 1]]))
        flow.edges.append(Edge(from: "start", to: "side"))
        flow.actions[2].config["title"] = "{{ side.a }}"
        #expect(Self.problems(flow, "notify").problems.last?.severity == .note)
    }
}

@Suite("Inspector — test result and samples")
struct TestResultTests {
    static func result(output: JSONValue?, error: RunError? = nil, ms: Double = 212.4) -> TestResultPresentation {
        TestResultPresentation(output: output, error: error, durationMilliseconds: ms)
    }

    @Test("a success reads \"Succeeded · 212 ms\" and shows the output")
    func success() {
        let presentation = Self.result(output: ["status": 200])
        #expect(presentation.succeeded)
        #expect(presentation.headline == "Succeeded · 212 ms")
        #expect(presentation.payload == ["status": 200])
    }

    @Test("a failure reads \"Failed · <code>\" and shows the error event")
    func failure() {
        let error = RunError(code: "http_status", message: "500", action: "web")
        let presentation = Self.result(output: nil, error: error)
        #expect(!presentation.succeeded)
        #expect(presentation.headline == "Failed · http_status")
        #expect(presentation.payload == error.event)
    }

    @Test("durations: under a millisecond, milliseconds, then seconds")
    func durations() {
        #expect(TestResultPresentation.duration(0.2) == "<1 ms")
        #expect(TestResultPresentation.duration(999.6) == "1000 ms")
        #expect(TestResultPresentation.duration(12400) == "12.4 s")
    }

    @Test("the Test sheet names the run and trigger, or a live sample")
    func sheetText() {
        #expect(TestInputDescription.text(for: nil) == "No run yet \u{2014} uses a live sample of the trigger")
        let run = SampleRunInfo(runID: RunID(), startedAt: UITest.t0, triggerName: "Motion")
        let text = TestInputDescription.text(for: run, now: UITest.t0)
        #expect(text.hasPrefix("Uses the input of run "))
        #expect(text.hasSuffix(" · Motion"))
    }

    @Test("the Test sheet flags a synthetic Run now run")
    func sheetTextSynthetic() {
        let run = SampleRunInfo(runID: RunID(), startedAt: UITest.t0, triggerName: "Motion", isSynthetic: true)
        let text = TestInputDescription.text(for: run, now: UITest.t0)
        #expect(text.hasSuffix(" (synthetic Run now event)"))
        #expect(!text.contains("Motion"))
    }

    @Test("a run's executions become samples by slug, with flow, now and the trigger's name")
    func samplesFromRun() throws {
        let flow = UITest.chain()
        let run = Run(flowID: flow.id, flowVersion: 1, startedAt: UITest.t0)
        let start = try #require(flow.action("start"))
        let lamp = try #require(flow.action("lamp"))
        let executions = [
            ActionExecution(
                runID: run.id, actionID: start.id, actionSlug: "start", actionType: .schedule, status: .succeeded,
                input: ["fired_at": "x"], output: ["fired_at": "x"], startedAt: UITest.t0
            ),
            ActionExecution(
                runID: run.id, actionID: lamp.id, actionSlug: "lamp", actionType: .transform, status: .succeeded,
                input: ["fired_at": "x"], output: ["on": "x"], startedAt: UITest.t0.addingTimeInterval(1)
            ),
        ]
        let samples = InspectorSamples.make(run: run, executions: executions, flow: flow)
        #expect(samples.samples["lamp"] == ["on": "x"])
        #expect(samples.inputs["lamp"] == ["fired_at": "x"])
        #expect(samples.samples["flow"]?["slug"] == "evening")
        #expect(samples.samples["now"] != nil)
        #expect(samples.run?.triggerName == "Start")
    }

    @Test("sample selection takes the newest real run over newer synthetic ones, else the newest synthetic")
    func preferredSampleRun() throws {
        let flow = UITest.chain()
        let start = try #require(flow.action("start"))
        func recorded(_ event: JSONValue, at offset: TimeInterval) -> (run: Run, executions: [ActionExecution]) {
            let run = Run(flowID: flow.id, flowVersion: 1, startedAt: UITest.t0.addingTimeInterval(offset))
            let trigger = ActionExecution(
                runID: run.id, actionID: start.id, actionSlug: "start", actionType: .schedule, status: .succeeded,
                input: event, output: event, startedAt: run.startedAt
            )
            return (run, [trigger])
        }
        let synthetic2 = recorded(["synthetic": true], at: 30)
        let synthetic1 = recorded(["synthetic": true], at: 20)
        let real = recorded(["capability": "on_off"], at: 10)
        let older = recorded(["capability": "off"], at: 0)
        // Newest first, as RunRepository.runs(flowID:limit:) returns them.
        let chosen = InspectorSamples.preferredRun(in: [synthetic2, synthetic1, real, older])
        #expect(chosen?.run.id == real.run.id)
        let made = InspectorSamples.make(run: real.run, executions: real.executions, flow: flow)
        #expect(made.inputs["start"] == ["capability": "on_off"])
        #expect(made.run?.isSynthetic == false)
        #expect(InspectorSamples.preferredRun(in: [synthetic2, synthetic1])?.run.id == synthetic2.run.id)
        #expect(InspectorSamples.preferredRun(in: []).map(\.run.id) == nil)
    }

    @Test("the sample event lists the context roots that have samples, in autocomplete order")
    func sampleEvent() {
        let context = TemplateContext.make(
            flow: UITest.chain(), action: "notify", samples: ["start": ["fired_at": "x"], "lamp": ["on": 1]],
            credentialNames: ["key"]
        )
        let event = InspectorSamples.sampleEvent(of: context)
        #expect(event["trigger"] == ["fired_at": "x"])
        #expect(event["lamp"] == ["on": 1])
        #expect(event["credentials"] == ["key": "•••"])
        let empty = TemplateContext.make(flow: UITest.chain(), action: "notify", samples: [:], credentialNames: ["key"])
        #expect(InspectorSamples.sampleEvent(of: empty) == [:])
    }

    @Test("a sample-tree reference strips its braces before insertion")
    func sampleReference() {
        #expect(SampleReference.path(of: "{{ weather.body.main }}") == "weather.body.main")
        #expect(SampleReference.path(of: "trigger.value") == "trigger.value")
    }

    @Test("timeout text shows stored seconds; retry writes count and backoff")
    @MainActor
    func footerValues() {
        #expect(TimeoutRow
            .text(for: Action(slug: "a", type: .delay, name: "A", config: ["timeout_seconds": 90])) == "90")
        #expect(TimeoutRow.text(for: Action(slug: "a", type: .delay, name: "A")) == "")
        #expect(OnErrorRow.retryValue(count: 2, .fixed) == ["count": 2, "backoff": "fixed"])
        let action = Action(slug: "a", type: .delay, name: "A", config: [
            "on_error": "retry", "retry": OnErrorRow.retryValue(count: 2, .fixed),
        ])
        #expect(action.onError == .retry(count: 2, backoff: .fixed))
    }
}

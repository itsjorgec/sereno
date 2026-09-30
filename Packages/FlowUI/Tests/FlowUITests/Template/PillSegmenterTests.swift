import FlowEngine
import FlowUI
import Testing

@Suite("Pill segmenter")
struct PillSegmenterTests {
    let context = TemplateFixtures.context

    private func segments(_ source: String) -> [PillSegment] {
        PillSegmenter.segments(of: source, context: context)
    }

    private func pills(_ source: String) -> [Pill] {
        segments(source).compactMap(\.pill)
    }

    /// The source text of each run, for readable expectations.
    private func texts(_ source: String) -> [String] {
        let units = Array(source.utf16)
        return segments(source).map { String(decoding: units[$0.range.start ..< $0.range.end], as: UTF16.self) }
    }

    @Test func plainTextIsOneRun() {
        #expect(segments("hello") == [.text(SourceRange(start: 0, end: 5))])
        #expect(segments("").isEmpty)
        #expect(segments("a }} b").count == 1)
    }

    @Test func textAroundAPill() {
        #expect(texts("Brightness {{ trigger.value }}%") == ["Brightness ", "{{ trigger.value }}", "%"])
        let pill = pills("Brightness {{ trigger.value }}%")[0]
        #expect(pill.range == SourceRange(start: 11, end: 30))
        #expect(pill.expression == "trigger.value")
        #expect(pill.state == .resolved)
        #expect(pill.isTerminated)
    }

    @Test func adjacentPills() {
        #expect(texts("{{ trigger.value }}{{ now }}") == ["{{ trigger.value }}", "{{ now }}"])
        #expect(pills("{{a}}{{b}}").map(\.expression) == ["a", "b"])
    }

    @Test func runsTileTheSourceExactly() {
        let source = "x {{ a }} y {{ b | upper }}{{ 'z}}' }} tail {{ oops"
        let runs = segments(source)
        var cursor = 0
        for run in runs {
            #expect(run.range.start == cursor)
            cursor = run.range.end
        }
        #expect(cursor == source.utf16.count)
    }

    @Test func closingBracesInsideStringsDoNotEndThePill() {
        let source = "{{ trigger.state == '}}' }} after"
        #expect(texts(source) == ["{{ trigger.state == '}}' }}", " after"])
        #expect(pills(source)[0].expression == "trigger.state == '}}'")
        #expect(pills(source)[0].state == .resolved)
    }

    @Test func nestedBracesInStringsAndLiterals() {
        let source = "{{ '{{' }} and {{ \"{ }\" }}"
        #expect(texts(source) == ["{{ '{{' }}", " and ", "{{ \"{ }\" }}"])
        #expect(pills(source).allSatisfy { $0.state == .resolved })
    }

    @Test func unterminatedOpenRunsToTheEnd() {
        let source = "Hi {{ trigger.val"
        #expect(texts(source) == ["Hi ", "{{ trigger.val"])
        let pill = pills(source)[0]
        #expect(pill.state == .unknown)
        #expect(!pill.isTerminated)
        #expect(pill.isSyntaxError)
        #expect(pill.expression == "trigger.val")
    }

    @Test func syntaxErrorStopsAtTheNextClose() {
        let source = "{{ trigger. }} ok {{ now }}"
        #expect(texts(source) == ["{{ trigger. }}", " ok ", "{{ now }}"])
        let broken = pills(source)[0]
        #expect(broken.state == .unknown)
        #expect(broken.isSyntaxError)
        #expect(pills(source)[1].state == .resolved)
    }

    @Test func unknownFilterIsAnUnknownPill() {
        let pill = pills("{{ trigger.value | nope }}")[0]
        #expect(pill.state == .unknown)
        guard case let .syntax(error)? = pill.issues.first?.kind else {
            Issue.record("expected a syntax issue")
            return
        }
        #expect(error.code == .unknownFilter)
        // The issue range is absolute in the template source.
        #expect(pill.issues[0].range.start >= pill.range.start)
    }

    @Test func emojiBeforeAPillKeepsUTF16Offsets() {
        let source = "🌡️ {{ weather.body.main.temp }}"
        let prefix = "🌡️ ".utf16.count
        let pill = pills(source)[0]
        #expect(pill.range.start == prefix)
        #expect(pill.range.end == source.utf16.count)
        #expect(pill.issues.isEmpty)
        let units = Array(source.utf16)
        #expect(String(decoding: units[pill.range.start ..< pill.range.end], as: UTF16.self)
            == "{{ weather.body.main.temp }}")
    }

    @Test func emojiInsideAStringLiteral() {
        let source = "{{ trigger.state == '🔥' }}x"
        #expect(texts(source) == ["{{ trigger.state == '🔥' }}", "x"])
    }

    @Test(arguments: [
        ("{{ trigger.value }}", PillState.resolved),
        ("{{ weather.body.main.temp | round: 1 }}", .resolved),
        ("{{ build.anything.at.all }}", .resolved),
        ("{{ save_row.row_id }}", .resolved),
        ("{{ credentials.openweather_key }}", .resolved),
        ("{{ 1 + 2 }}", .resolved),
        ("{{ lamp_off.verified }}", .offPath),
        ("{{ check.result }}", .offPath),
        ("{{ nobody.x }}", .unknown),
        ("{{ trigger.nope }}", .unknown),
        ("{{ weather.body.main.pressure }}", .unknown),
        ("{{ save_row.nope }}", .unknown),
        ("{{ credentials.unknown_key }}", .unknown),
        ("{{ lamp_off.verified && nobody }}", .unknown),
        ("{{ }}", .unknown),
    ])
    func stateFollowsTheScope(source: String, expected: PillState) {
        #expect(pills(source).first?.state == expected, "\(source)")
    }

    @Test func pillTooltips() {
        #expect(pills("{{ lamp_off.verified }}")[0].tooltip == PillSegmenter.offPathTooltip)
        #expect(pills("{{ trigger.value }}")[0].tooltip == nil)
        #expect(pills("{{ nobody }}")[0].tooltip?.contains("nobody") == true)
    }

    @Test func hoverShowsSampleValueAndType() {
        let info = PillSegmenter.hoverInfo(for: pills("{{ trigger.value }}")[0], context: context)
        #expect(info.valueText == "72")
        #expect(info.typeName == "number")
        #expect(!info.isDeclared)

        let object = PillSegmenter.hoverInfo(for: pills("{{ trigger.device }}")[0], context: context)
        #expect(object.typeName == "object")
        #expect(object.valueText == "{\n  \"name\": \"Desk lamp\",\n  \"room\": \"Office\"\n}")

        let string = PillSegmenter.hoverInfo(for: pills("{{ trigger.state }}")[0], context: context)
        #expect(string.valueText == "on")
    }

    @Test func hoverRendersExpressions() {
        let info = PillSegmenter.hoverInfo(for: pills("{{ weather.body.main.temp | round: 1 }}")[0], context: context)
        #expect(info.valueText == "18.4")
        #expect(info.typeName == "number")

        let failing = PillSegmenter.hoverInfo(for: pills("{{ trigger.state + 1 }}")[0], context: context)
        #expect(failing.valueText == TemplateValueText.unavailable)
        #expect(failing.typeName == TemplateValueText.unavailable)
    }

    @Test func hoverForDeclaredOffPathAndUnknown() {
        let declared = PillSegmenter.hoverInfo(for: pills("{{ save_row.row_id }}")[0], context: context)
        #expect(declared.isDeclared)
        #expect(declared.typeName == "number")

        let off = PillSegmenter.hoverInfo(for: pills("{{ lamp_off.verified }}")[0], context: context)
        #expect(off.valueText == "null")
        #expect(off.note == PillSegmenter.offPathTooltip)

        let unknown = PillSegmenter.hoverInfo(for: pills("{{ nobody }}")[0], context: context)
        #expect(unknown.valueText == TemplateValueText.unavailable)
        #expect(unknown.typeName == "unresolved")
    }

    @Test func hoverNeverShowsCredentialValues() {
        let info = PillSegmenter.hoverInfo(for: pills("{{ credentials.openweather_key }}")[0], context: context)
        #expect(info.valueText == TemplateContext.credentialPlaceholder)
    }

    @Test func issuesCollectsEveryPill() {
        let issues = PillSegmenter.issues(in: TemplateFixtures.mixedTemplate, context: context)
        #expect(issues.count == 2)
        #expect(issues.map(\.severity) == [.warning, .warning])
    }

    @Test func valueTextTruncates() {
        #expect(TemplateValueText.preview(.string(String(repeating: "x", count: 60))).count == 40)
        #expect(TemplateValueText.preview(.string(String(repeating: "x", count: 60))).hasSuffix("…"))
        #expect(TemplateValueText.preview(["b": 1, "a": [true, .null]]) == #"{"a":[true,null],"b":1}"#)
        #expect(TemplateValueText.hover([]) == "[]")
    }
}

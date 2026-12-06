@testable import FlowEngine
import Foundation
import Testing

@Suite("Template edit-time API (ADR 0022 §2, §6)")
struct TemplateEditTimeTests {
    typealias Fixture = TemplateFixture

    private func references(_ source: String) throws -> [TemplateReference] {
        try Template.references(in: Template.parse(source))
    }

    @Test("renderValue renders every '{{' string in nested config and leaves the rest alone")
    func renderValue() throws {
        let config: JSONValue = [
            "temperature": "{{ weather.body.main.temp | round: 0 }}",
            "label": "Temp {{ weather.body.main.temp }}°",
            "plain": "no braces { }",
            "literal": "just text",
            "count": 3,
            "flag": true,
            "none": nil,
            "list": ["{{ nums | first }}", 1, ["{{ trigger.state }}"]],
            "{{ keys stay }}": ["nested": "{{ lamps | map: 'name' }}"],
        ]
        let rendered = try Template.renderValue(config, context: Fixture.context)
        #expect(rendered == [
            "temperature": 18,
            "label": "Temp 18.4°",
            "plain": "no braces { }",
            "literal": "just text",
            "count": 3,
            "flag": true,
            "none": nil,
            "list": [3, 1, ["on"]],
            "{{ keys stay }}": ["nested": ["a", "b"]],
        ])
    }

    @Test("renderValue keeps the JSON type of a field that is one lone expression (ADR 0022 §2)")
    func renderValueLoneExpressionTypes() throws {
        let config: JSONValue = [
            "number": "{{ trigger.value | round: 1 }}",
            "flag": "{{ trigger.value > 10 }}",
            "missing": "{{ trigger.missing }}",
            "object": "{{ trigger.device }}",
            "array": "{{ nums }}",
            "string": "{{ trigger.state }}",
            "text_filter": "{{ trigger.value | to_string }}",
            "with_text": "{{ trigger.value }} %",
            "leading_space": " {{ trigger.value }}",
            "trailing_space": "{{ trigger.value }} ",
            "two_expressions": "{{ trigger.value }}{{ trigger.value }}",
            "rows": [["value": "{{ trigger.value }}", "room": "{{ trigger.device.room }}"], "{{ trigger.value > 99 }}"],
        ]
        let rendered = try Template.renderValue(config, context: Fixture.context)
        #expect(rendered == [
            "number": 18.4,
            "flag": true,
            "missing": nil,
            "object": ["room": "Living room"],
            "array": [3, 1, 2],
            "string": "on",
            "text_filter": "18.44",
            "with_text": "18.44 %",
            "leading_space": " 18.44",
            "trailing_space": "18.44 ",
            "two_expressions": "18.4418.44",
            "rows": [["value": 18.44, "room": "Living room"], false],
        ])
    }

    @Test("renderValue propagates the first error")
    func renderValueErrors() {
        #expect(throws: TemplateError.self) {
            try Template.renderValue(["a": ["{{ 1 / 0 }}"]], context: [:])
        }
        #expect(throws: TemplateError.self) {
            try Template.renderValue(["a": "{{ oops"], context: [:])
        }
    }

    @Test("A parsed program renders the same as its source, repeatedly")
    func renderProgram() throws {
        let program = try Template.parse("{{ trigger.value | round: 1 }}°")
        #expect(try Template.render(program, context: Fixture.context) == "18.4°")
        #expect(try Template.render(program, context: ["trigger": ["value": 1]]) == "1°")
    }

    @Test("references: root, static prefix, whole-path range, in source order")
    func referencesInSourceOrder() throws {
        #expect(try references("{{ weather.body.main.temp | round: 1 }}") == [
            TemplateReference(
                root: "weather",
                path: [.key("body"), .key("main"), .key("temp")],
                range: Fixture.range(3, 25)
            ),
        ])
        #expect(try references("{{ a[0][\"x\"][i].y }}") == [
            TemplateReference(root: "a", path: [.index(0), .key("x")], range: Fixture.range(3, 17)),
            TemplateReference(root: "i", path: [], range: Fixture.range(13, 14)),
        ])
        #expect(try references("{{ a[true].b }}").map(\.path) == [[]])
        #expect(try references("{{ a[-1].b }}").map(\.path) == [[]])
        #expect(try references("{{ a[1.5] }}").map(\.path) == [[]])
        #expect(try references("{{ (a).b[c] }}").map(\.root) == ["a", "c"])
        #expect(try references("{{ 'lit'.x }}").isEmpty)
        #expect(try references("{{ items | filter: \"weather.x == 1\" }}").map(\.root) == ["items"])
        #expect(try references("{{ x | default: y.z }} and {{ !a + -b }}").map(\.root) == ["x", "y", "a", "b"])
        #expect(try references("{{ (p == q) || r }}").map(\.root) == ["p", "q", "r"])
        #expect(try references("text only").isEmpty)
        #expect(try references("😀{{ a.b }}") == [
            TemplateReference(root: "a", path: [.key("b")], range: Fixture.range(5, 8)),
        ])
    }

    private let scope = TemplateScope(
        upstream: ["weather"],
        otherSlugs: ["lamp"],
        shapes: [
            "weather": [
                "body": [
                    "main": ["temp": 1],
                    "list": [1, 2],
                    "empty": [],
                    "nothing": nil,
                    "n": 5,
                    "content-type": ["x": 1],
                ],
            ],
            "trigger": ["value": 1],
        ]
    )

    private func kinds(_ source: String) -> [TemplateIssue.Kind] {
        Template.validate(source, scope: scope).map(\.kind)
    }

    @Test("validate: built-ins and upstream slugs resolve; off-path and unknown roots warn")
    func validateRoots() {
        #expect(kinds("{{ trigger.value }} {{ now }} {{ env.x }} {{ flow.name }} {{ credentials.k }}").isEmpty)
        #expect(kinds("{{ weather.body.main.temp }}").isEmpty)
        #expect(kinds("{{ lamp.x }}") == [.offPathReference("lamp")])
        #expect(kinds("{{ ghost }}") == [.unresolvedRoot("ghost")])
        let issues = Template.validate("x {{ ghost.a }}", scope: scope)
        #expect(issues.map(\.severity) == [.warning])
        #expect(issues.map(\.range) == [Fixture.range(5, 12)])
        #expect(issues.first?.message.contains("ghost") == true)
        #expect(Template.validate("{{ lamp }}", scope: scope).first?.message.contains("upstream") == true)
        #expect(TemplateScope(upstream: []).builtins == TemplateScope.defaultBuiltins)
    }

    @Test("validate: unknown paths against the last-known shape")
    func validatePaths() {
        let unknown: [String] = [
            "{{ weather.body.nope }}",
            "{{ weather.body.list[5] }}",
            "{{ weather.body.list.x }}",
            "{{ weather.body.n.x }}",
            "{{ weather.body.main[0] }}",
            "{{ trigger.nope }}",
        ]
        for source in unknown {
            #expect(kinds(source).count == 1, "\(source)")
            guard case .unknownPath? = kinds(source).first else {
                Issue.record("\(source) should be an unknown path")
                continue
            }
        }
        let resolved = [
            "{{ weather.body.list[1] }}",
            "{{ weather.body.empty[3] }}",
            "{{ weather.body.nothing.deep }}",
            "{{ weather.body[\"content-type\"].x }}",
            "{{ weather.body.main[trigger] }}",
            "{{ weather.body.list[-1] }}",
            "{{ weather }}",
        ]
        for source in resolved {
            #expect(kinds(source).isEmpty, "\(source)")
        }
        #expect(kinds("{{ weather.body.main.x }}") == [
            .unknownPath(root: "weather", path: [.key("body"), .key("main"), .key("x")]),
        ])
        let message = Template.validate("{{ weather.body[\"content-type\"].y }}", scope: scope).first?.message
        #expect(message == #"'weather.body["content-type"].y' is not in the last known output of 'weather'"#)
        let indexMessage = Template.validate("{{ weather.body.list[5] }}", scope: scope).first?.message
        #expect(indexMessage == "'weather.body.list[5]' is not in the last known output of 'weather'")
    }

    @Test("validate: declared shapes — an \"any\" leaf admits any sub-path; a one-element array is every element")
    func validateDeclaredShapes() {
        let declared = TemplateScope(upstream: ["check", "fetch", "shaped"], shapes: [
            "check": ConditionConfig.declaredOutputShape,
            "fetch": HTTPRequestConfig.declaredOutputShape,
            "shaped": ["pair": [["a": 1], ["b": 2]], "label": "text"],
        ])
        func kinds(_ source: String) -> [TemplateIssue.Kind] {
            Template.validate(source, scope: declared).map(\.kind)
        }
        let resolved = [
            "{{ check.result }}",
            "{{ check.rules[0].passed }}",
            "{{ check.rules[3].left_value.deep[2].x }}",
            "{{ fetch.body.main.temp }}",
            "{{ fetch.headers[\"content-type\"] }}",
            "{{ fetch.status }}",
            "{{ shaped.pair[1].b }}",
        ]
        for source in resolved {
            #expect(kinds(source).isEmpty, "\(source)")
        }
        #expect(kinds("{{ check.rules[3].nope }}") == [
            .unknownPath(root: "check", path: [.key("rules"), .index(3), .key("nope")]),
        ])
        #expect(kinds("{{ fetch.status.x }}").count == 1, "a type-name leaf other than any is a leaf")
        #expect(kinds("{{ shaped.pair[2] }}").count == 1, "arrays of two or more keep index checking")
        #expect(kinds("{{ shaped.pair[1].a }}").count == 1)
        #expect(kinds("{{ shaped.label.x }}").count == 1, "only the exact string any is a wildcard")
    }

    @Test("validate: an off-path root with a shape gets both warnings; syntax errors are one error issue")
    func validateCombinations() throws {
        var shaped = scope
        shaped.shapes["lamp"] = ["on": true]
        #expect(Template.validate("{{ lamp.off }}", scope: shaped).map(\.kind) == [
            .offPathReference("lamp"),
            .unknownPath(root: "lamp", path: [.key("off")]),
        ])
        let syntax = Template.validate("ok {{ a +", scope: scope)
        #expect(syntax.count == 1)
        #expect(syntax.first?.severity == .error)
        guard case let .syntax(error)? = syntax.first?.kind else {
            Issue.record("expected a syntax issue")
            return
        }
        #expect(error.code == .unterminatedExpression)
        #expect(syntax.first?.range == error.range)
        #expect(syntax.first?.message == error.message)
        #expect(try Template.validate(Template.parse("{{ ghost }}"), scope: scope).count == 1)
    }

    @Test("renaming rewrites only root identifiers (D-12, FlowEditingTests.renameIsConservative)")
    func renaming() {
        let cases: [(String, String)] = [
            ("{{ weather }}", "{{ forecast }}"),
            ("{{   weather.body }}", "{{   forecast.body }}"),
            ("{{weather|json}}", "{{forecast|json}}"),
            ("{{ weather[0] }}", "{{ forecast[0] }}"),
            ("{{ weather_2.x }}", "{{ weather_2.x }}"),
            ("{{ my_weather.x }}", "{{ my_weather.x }}"),
            ("weather is nice", "weather is nice"),
            ("{{ items | filter: \"weather.x == 1\" }}", "{{ items | filter: \"weather.x == 1\" }}"),
            ("{{ a.weather }}", "{{ a.weather }}"),
            ("{{ x[weather] }}", "{{ x[forecast] }}"),
            ("{{ 'weather' }}", "{{ 'weather' }}"),
            ("weather {{ weather.a + weather.b }} weather", "weather {{ forecast.a + forecast.b }} weather"),
            ("😀 {{ weather }} é {{ weather }}", "😀 {{ forecast }} é {{ forecast }}"),
            ("{{ weather.body.main.temp | round: 1 }}", "{{ forecast.body.main.temp | round: 1 }}"),
            ("{{ weather + 1", "{{ weather + 1"),
            ("{{ weather | nope }}", "{{ weather | nope }}"),
        ]
        for (source, expected) in cases {
            #expect(Template.renaming(source, root: "weather", to: "forecast") == expected, "\(source)")
        }
        #expect(Template.renaming("{{ weather }}", root: "weather", to: "weather") == "{{ weather }}")
        #expect(Template.renaming("{{ a }}", root: "weather", to: "forecast") == "{{ a }}")
        #expect(Template.renaming("{{ w }}", root: "w", to: "longer_name") == "{{ longer_name }}")
    }

    @Test("renaming handles the sample Flow's templates (FlowEditingTests.rename)")
    func renamingSampleFlow() {
        let old = "fetch_weather"
        let cases: [(String, String)] = [
            ("{{ fetch_weather.body.main.temp | round: 1 }}", "{{ weather.body.main.temp | round: 1 }}"),
            ("{{ fetch_weather.body.weather[0].description }}", "{{ weather.body.weather[0].description }}"),
            ("{{ trigger.device.room }}", "{{ trigger.device.room }}"),
            (
                "Living room at {{ lamp_on.confirmed_value }}% · {{ fetch_weather.body.main.temp | round: 0 }}°C",
                "Living room at {{ lamp_on.confirmed_value }}% · {{ weather.body.main.temp | round: 0 }}°C"
            ),
        ]
        for (source, expected) in cases {
            #expect(Template.renaming(source, root: old, to: "weather") == expected, "\(source)")
        }
    }

    @Test("10 000 parse + render passes finish in under 2 s")
    func performance() throws {
        let source = "Hello {{ trigger.value | round: 1 }} at {{ now | format_date: 'HH:mm' }}"
        let context: [String: JSONValue] = ["trigger": ["value": 18.44], "now": "2026-09-30T18:51:00Z"]
        let clock = ContinuousClock()
        var last: JSONValue = nil
        let elapsed = try clock.measure {
            for _ in 0 ..< 10000 {
                last = try Template.render(source, context: context)
            }
        }
        #expect(last.stringValue?.hasPrefix("Hello 18.4 at ") == true)
        #expect(elapsed < PerfBudget.scaled(.seconds(2)), "took \(elapsed)")
    }
}

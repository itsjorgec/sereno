@testable import FlowEngine
import Testing

@Suite("Template evaluation (ADR 0022 §2–§3)")
struct TemplateEvaluationTests {
    typealias Fixture = TemplateFixture

    private func expectValues(_ cases: [(String, JSONValue)], sourceLocation: SourceLocation = #_sourceLocation) {
        for (source, expected) in cases {
            switch Fixture.run(source) {
            case let .success(value):
                #expect(value == expected, "\(source)", sourceLocation: sourceLocation)
            case let .failure(error):
                Issue.record("\(source) failed: \(error.message)", sourceLocation: sourceLocation)
            }
        }
    }

    private func expectErrors(
        _ cases: [(String, TemplateError.Code)],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        for (source, code) in cases {
            switch Fixture.run(source) {
            case let .success(value):
                Issue.record("\(source) rendered \(value) instead of failing", sourceLocation: sourceLocation)
            case let .failure(error):
                #expect(error.code == code, "\(source): \(error.message)", sourceLocation: sourceLocation)
                #expect(!error.isSyntaxError, "\(source)", sourceLocation: sourceLocation)
            }
        }
    }

    @Test("Paths: unknown roots, keys, indexes and keys on non-objects are null (PRD §8)")
    func paths() {
        expectValues([
            ("{{ weather.body.main.temp }}", 18.4),
            ("{{ weather.body.weather[0].description }}", "clear"),
            ("{{ weather.body[\"content-type\"] }}", "json"),
            ("{{ weather['body'].main.humidity }}", 60),
            ("{{ nums[0] }}", 3),
            ("{{ nums[i] }}", 1),
            ("{{ nums[2.0] }}", 2),
            ("{{ weather[key | lower].main.temp }}", 18.4),
            ("{{ lamps[1].name }}", "b"),
            ("{{ ghost }}", nil),
            ("{{ ghost.deeper.still }}", nil),
            ("{{ weather.nope }}", nil),
            ("{{ nums[3] }}", nil),
            ("{{ nums[-1] }}", nil),
            ("{{ nums.x }}", nil),
            ("{{ nums['0'] }}", nil),
            ("{{ weather[0] }}", nil),
            ("{{ trigger.value.x }}", nil),
            ("{{ (weather).body.main.humidity }}", 60),
            ("{{ 'abc'.length }}", nil),
        ])
        expectErrors([
            ("{{ nums[1.5] }}", .typeMismatch),
            ("{{ nums[true] }}", .typeMismatch),
            ("{{ nums[ghost] }}", .typeMismatch),
            ("{{ nums[nums] }}", .typeMismatch),
        ])
    }

    @Test("A whole-field template keeps its type; anything else renders to text (ADR 0022 §2)")
    func rendering() {
        expectValues([
            ("{{ weather.body.main }}", ["temp": 18.4, "humidity": 60]),
            ("{{ nums }}", [3, 1, 2]),
            ("{{ true }}", true),
            ("{{ 60 }}", 60),
            ("{{ null }}", nil),
            ("x{{ weather.body.main }}", #"x{"humidity":60,"temp":18.4}"#),
            ("{{ nums }} ", "[3,1,2] "),
            (" {{ 60 }}", " 60"),
            ("{{ 18.4 }}!", "18.4!"),
            ("[{{ null }}]", "[]"),
            ("{{ true }}/{{ false }}", "true/false"),
            ("{{ 'text' }}.", "text."),
            ("Room: {{ trigger.device.room }}", "Room: Living room"),
            ("plain", "plain"),
            ("", ""),
        ])
    }

    @Test("Only null and false are falsy (ADR 0022 §3)")
    func truthiness() {
        expectValues([
            ("{{ !0 }}", false),
            ("{{ !'' }}", false),
            ("{{ !empty_list }}", false),
            ("{{ !empty_object }}", false),
            ("{{ !null }}", true),
            ("{{ !ghost }}", true),
            ("{{ !false }}", true),
            ("{{ !true }}", false),
            ("{{ true && 1 }}", true),
            ("{{ true && null }}", false),
            ("{{ null && true }}", false),
            ("{{ null || 0 }}", true),
            ("{{ false || false }}", false),
            ("{{ 'a' || false }}", true),
            ("{{ false && 1 / 0 }}", false),
            ("{{ true || 1 / 0 }}", true),
        ])
        expectErrors([
            ("{{ true && 1 / 0 }}", .divisionByZero),
            ("{{ false || 1 / 0 }}", .divisionByZero),
        ])
    }

    @Test("== and != are loose across numbers and numeric strings, deep otherwise (D-17)")
    func equality() {
        expectValues([
            ("{{ 60 == '60' }}", true),
            ("{{ '60' == 60.0 }}", true),
            ("{{ ' 60 ' == 60 }}", true),
            ("{{ '1e2' == 100 }}", true),
            ("{{ '-0.5' == -0.5 }}", true),
            ("{{ '60' == '60.0' }}", true),
            ("{{ 60 != '60' }}", false),
            ("{{ 'on' == 'on' }}", true),
            ("{{ 'on' == 'off' }}", false),
            ("{{ 'on' != 'off' }}", true),
            ("{{ null == null }}", true),
            ("{{ ghost == null }}", true),
            ("{{ null == 0 }}", false),
            ("{{ null != 0 }}", true),
            ("{{ true == 1 }}", false),
            ("{{ true == true }}", true),
            ("{{ nums == nums_copy }}", true),
            ("{{ nums == lamps }}", false),
            ("{{ weather.body.main == weather.body.main }}", true),
            ("{{ '01' == 1 }}", false),
            ("{{ '.5' == 0.5 }}", false),
            ("{{ '1.' == 1 }}", false),
            ("{{ '1e' == 1 }}", false),
            ("{{ '' == 0 }}", false),
            ("{{ 'abc' == 0 }}", false),
        ])
    }

    @Test("The JSON number grammar used by loose comparisons (D-17)")
    func jsonNumberGrammar() {
        for valid in ["0", "-0", "7", "-12", "1.5", "0.25", "1e2", "1E+2", "2.5e-3", "10"] {
            #expect(Operators.isJSONNumber(Array(valid.utf8)), "\(valid)")
        }
        for invalid in ["", "-", "01", ".5", "1.", "1e", "1e+", "+1", "1x", "0x10", "inf", "NaN", "1 2", "--1"] {
            #expect(!Operators.isJSONNumber(Array(invalid.utf8)), "\(invalid)")
        }
        #expect(Operators.numeric("\n 42\t") == 42)
        #expect(Operators.numeric("18:51") == nil)
    }

    @Test("Ordering: numeric, then Unicode scalar order for strings, false with null (D-17)")
    func ordering() {
        expectValues([
            ("{{ '18:51' >= '18:49' }}", true),
            ("{{ '18:51' < '18:49' }}", false),
            ("{{ '10' > '9' }}", true),
            ("{{ '10' > 9 }}", true),
            ("{{ 2 < 10 }}", true),
            ("{{ 1 >= 1 }}", true),
            ("{{ 1 <= 0 }}", false),
            ("{{ 1 > 1 }}", false),
            ("{{ 'b' > 'a' }}", true),
            ("{{ 'a' < 'a' }}", false),
            ("{{ 'a' <= 'a' }}", true),
            ("{{ 'a' < 'ab' }}", true),
            ("{{ 'é' > 'e' }}", true),
            ("{{ 'Z' < 'a' }}", true),
            ("{{ null < 1 }}", false),
            ("{{ 1 > null }}", false),
            ("{{ null >= null }}", false),
            ("{{ ghost <= 'a' }}", false),
            ("{{ nums > null }}", false),
        ])
        expectErrors([
            ("{{ true > false }}", .incomparable),
            ("{{ nums > 1 }}", .incomparable),
            ("{{ 'abc' < 5 }}", .incomparable),
            ("{{ weather >= weather }}", .incomparable),
        ])
    }

    @Test("Arithmetic: numbers, string concatenation, errors (ADR 0022 §3)")
    func arithmetic() {
        expectValues([
            ("{{ 1 + 2 }}", 3),
            ("{{ 'a' + 'b' }}", "ab"),
            ("{{ 5 - 2 }}", 3),
            ("{{ 2 * 3 }}", 6),
            ("{{ 7 / 2 }}", 3.5),
            ("{{ 1 + 2 * 3 }}", 7),
            ("{{ (1 + 2) * 3 }}", 9),
            ("{{ 10 - 2 - 3 }}", 5),
            ("{{ -(2) }}", -2),
            ("{{ --2 }}", 2),
            ("{{ -trigger.value }}", -18.44),
            ("{{ nums | count > 2 }}", true),
            ("{{ 0 / 5 }}", 0),
        ])
        expectErrors([
            ("{{ '1' + 1 }}", .typeMismatch),
            ("{{ 1 + true }}", .typeMismatch),
            ("{{ null + 1 }}", .typeMismatch),
            ("{{ 'a' - 'b' }}", .typeMismatch),
            ("{{ nums * 2 }}", .typeMismatch),
            ("{{ -'x' }}", .typeMismatch),
            ("{{ -null }}", .typeMismatch),
            ("{{ 1 / 0 }}", .divisionByZero),
            ("{{ 0 / 0 }}", .divisionByZero),
            ("{{ 1e308 * 10 }}", .notFinite),
            ("{{ 1e308 + 1e308 }}", .notFinite),
            ("{{ -1e308 - 1e308 }}", .notFinite),
        ])
    }

    @Test("Run-time errors carry the operator's range")
    func runtimeRanges() {
        guard case let .failure(error) = Fixture.run("x {{ 1 / 0 }}") else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.range == Fixture.range(5, 10))
        guard case let .failure(keyError) = Fixture.run("{{ nums[true] }}") else {
            Issue.record("expected a failure")
            return
        }
        #expect(keyError.range == Fixture.range(8, 12))
        #expect(keyError.message == "a bracket key must be a string or a whole number, got boolean")
    }

    @Test("Error messages never contain context values (ADR 0022 §7)")
    func messagesNeverEchoValues() {
        let sources = [
            "{{ credentials.token + 1 }}",
            "{{ credentials.token - 1 }}",
            "{{ credentials.token < true }}",
            "{{ -credentials.token }}",
            "{{ nums[credentials] }}",
            "{{ credentials.token | round }}",
            "{{ credentials.token | parse_json }}",
            "{{ credentials.token | format_date: 'HH' }}",
            "{{ credentials.token | to_number }}",
            "{{ credentials | upper }}",
            "{{ nums | join: credentials }}",
            "{{ credentials.token | join: ',' }}",
        ]
        for source in sources {
            guard case let .failure(error) = Fixture.run(source) else {
                Issue.record("\(source) should fail")
                continue
            }
            #expect(!error.message.contains("hunter2"), "\(source): \(error.message)")
        }
    }
}

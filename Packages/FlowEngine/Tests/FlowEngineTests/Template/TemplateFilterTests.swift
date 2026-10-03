@testable import FlowEngine
import Foundation
import Testing

@Suite("Template filters (ADR 0022 §4–§5)")
struct TemplateFilterTests {
    typealias Fixture = TemplateFixture

    private func expectValues(
        _ cases: [(String, JSONValue)],
        context: [String: JSONValue] = TemplateFixture.context,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        for (source, expected) in cases {
            switch Fixture.run(source, context) {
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
            }
        }
    }

    @Test("The table holds exactly the PRD §8 filters")
    func table() {
        #expect(Set(Filters.table.keys) == [
            "default", "round", "format_date", "to_number", "to_string", "upper", "lower", "trim", "json",
            "parse_json", "count", "first", "last", "join", "map", "filter", "sum", "avg", "min", "max", "keys",
            "values",
        ])
    }

    @Test("filterSignatures mirrors the table: same names, same arity, insertion adds a colon for arguments")
    func signatures() {
        let signatures = Template.filterSignatures
        #expect(Set(signatures.map(\.name)) == Set(Filters.table.keys))
        #expect(signatures.count == Filters.table.count)
        for signature in signatures {
            #expect(signature.arity == Filters.table[signature.name]?.arity, Comment(rawValue: signature.name))
            #expect(!signature.summary.isEmpty, Comment(rawValue: signature.name))
            #expect(signature.insertion == (signature.arity.lowerBound == 0 ? signature.name : "\(signature.name): "))
        }
        #expect(signatures.first?.name == "default")
        #expect(signatures.first?.insertion == "default: ")
        #expect(signatures.first(where: { $0.name == "round" })?.insertion == "round")
    }

    @Test("Every filter except default, json and to_string passes null through")
    func nullInput() {
        let nullPassing = Filters.table.keys.filter { !["default", "json", "to_string"].contains($0) }
        for name in nullPassing {
            let spec = Filters.table[name]
            let arguments: String = switch spec?.arity.lowerBound {
            case 1: name == "map" || name == "filter" ? ": 'item'" : ": 'x'"
            default: ""
            }
            #expect(Fixture.run("{{ ghost | \(name)\(arguments) }}") == .success(nil), "\(name)")
        }
        expectValues([
            ("{{ ghost | default: 'x' }}", "x"),
            ("{{ ghost | json }}", "null"),
            ("{{ ghost | to_string }}", ""),
        ])
    }

    @Test("default: replaces null, empty string, empty array and empty object")
    func defaultFilter() {
        expectValues([
            ("{{ '' | default: 'x' }}", "x"),
            ("{{ empty_list | default: 1 }}", 1),
            ("{{ empty_object | default: 1 }}", 1),
            ("{{ 0 | default: 1 }}", 0),
            ("{{ false | default: 1 }}", false),
            ("{{ 'a' | default: 'x' }}", "a"),
            ("{{ ghost | default: trigger.state | upper }}", "ON"),
        ])
    }

    @Test("round: half away from zero, in decimal")
    func round() {
        expectValues([
            ("{{ trigger.value | round: 1 }}", 18.4),
            ("{{ 2.675 | round: 2 }}", 2.68),
            ("{{ 2.5 | round }}", 3),
            ("{{ -2.5 | round }}", -3),
            ("{{ 1.25 | round: 1 }}", 1.3),
            ("{{ 18.44 | round: 0 }}", 18),
            ("{{ 0.000001234 | round: 8 }}", 0.00000123),
            ("{{ 1.23456 | round: 20 }}", 1.23456),
            ("{{ 1e17 | round }}", 1e17),
            ("{{ 4.4e15 | round }}", 4.4e15),
            ("{{ 7 | round: 2.0 }}", 7),
        ])
        expectErrors([
            ("{{ 'x' | round }}", .typeMismatch),
            ("{{ 1 | round: -1 }}", .typeMismatch),
            ("{{ 1 | round: 1.5 }}", .typeMismatch),
            ("{{ 1 | round: 'a' }}", .typeMismatch),
        ])
    }

    @Test("format_date: ISO-8601 variants and Unix seconds, in env.timezone")
    func formatDate() {
        expectValues([
            ("{{ now | format_date: 'HH:mm' }}", "20:51"),
            ("{{ '2026-09-30T18:51:00.123Z' | format_date: 'HH:mm:ss.SSS' }}", "20:51:00.123"),
            ("{{ '2026-09-30T20:51:00+02:00' | format_date: 'yyyy-MM-dd HH:mm' }}", "2026-09-30 20:51"),
            ("{{ '2026-09-30T20:51:00.5+02:00' | format_date: 'HH:mm:ss.S' }}", "20:51:00.5"),
            ("{{ 1790794260 | format_date: 'yyyy-MM-dd HH:mm' }}", "2026-09-30 20:51"),
            ("{{ 0 | format_date: 'yyyy-MM-dd' }}", "1970-01-01"),
            ("{{ stamps | map: \"item | format_date: 'HH:mm'\" }}", ["20:51"]),
        ])
        expectValues(
            [("{{ 0 | format_date: 'yyyy-MM-dd HH:mm' }}", "1970-01-01 00:00")],
            context: ["env": ["timezone": "UTC"]]
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = .current
        let local = JSONValue.string(formatter.string(from: Date(timeIntervalSince1970: 0)))
        expectValues([("{{ 0 | format_date: 'yyyy-MM-dd HH:mm' }}", local)], context: [:])
        expectValues(
            [("{{ 0 | format_date: 'yyyy-MM-dd HH:mm' }}", local)],
            context: ["env": ["timezone": "Nowhere/Nope"]]
        )
        expectErrors([
            ("{{ 'yesterday' | format_date: 'HH' }}", .invalidDate),
            ("{{ '2026-09-30T18:51:00' | format_date: 'HH' }}", .invalidDate),
            ("{{ '2026-09-30' | format_date: 'HH' }}", .invalidDate),
            ("{{ true | format_date: 'HH' }}", .typeMismatch),
            ("{{ nums | format_date: 'HH' }}", .typeMismatch),
            ("{{ now | format_date: 1 }}", .typeMismatch),
        ])
    }

    @Test("format_date without a pattern: the current locale's month, day and time, in env.timezone")
    func formatDateDefault() throws {
        func expected(_ seconds: Double, _ zone: TimeZone) -> JSONValue {
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
            style.timeZone = zone
            return .string(Date(timeIntervalSince1970: seconds).formatted(style))
        }
        let utc = try #require(TimeZone(identifier: "UTC"))
        let madrid = try #require(TimeZone(identifier: "Europe/Madrid"))
        expectValues([
            ("{{ now | format_date }}", expected(1_790_794_260, madrid)),
            ("{{ 1790794260 | format_date }}", expected(1_790_794_260, madrid)),
            ("{{ stamps | map: 'item | format_date' }}", [expected(1_790_794_260, madrid)]),
        ])
        expectValues([("{{ 0 | format_date }}", expected(0, utc))], context: ["env": ["timezone": "UTC"]])
        expectValues([("{{ 0 | format_date }}", expected(0, .current))], context: [:])
        // `Filters` reads `Locale.current` (no injection point), so the en_US wording is checked by shape:
        // abbreviated month and day, no year, then the time in the user's 12- or 24-hour preference.
        guard case let .success(.string(text)) = Fixture.run("{{ 0 | format_date }}", ["env": ["timezone": "UTC"]])
        else {
            Issue.record("format_date rendered no text")
            return
        }
        if Locale.current.identifier.hasPrefix("en_US") {
            #expect(text.contains(/^Jan 1(,| at) (12:00\h?AM|00:00)$/), "\(text)")
        }
        expectErrors([
            ("{{ 'yesterday' | format_date }}", .invalidDate),
            ("{{ true | format_date }}", .typeMismatch),
        ])
    }

    @Test("to_number and to_string")
    func conversions() {
        expectValues([
            ("{{ 5 | to_number }}", 5),
            ("{{ '5.5' | to_number }}", 5.5),
            ("{{ ' 7 ' | to_number }}", 7),
            ("{{ true | to_number }}", 1),
            ("{{ false | to_number }}", 0),
            ("{{ 60 | to_string }}", "60"),
            ("{{ 1.5 | to_string }}", "1.5"),
            ("{{ true | to_string }}", "true"),
            ("{{ 's' | to_string }}", "s"),
            ("{{ weather.body.main | to_string }}", #"{"humidity":60,"temp":18.4}"#),
            ("{{ nums | to_string }}", "[3,1,2]"),
        ])
        expectErrors([
            ("{{ 'abc' | to_number }}", .typeMismatch),
            ("{{ nums | to_number }}", .typeMismatch),
            ("{{ weather | to_number }}", .typeMismatch),
        ])
    }

    @Test("upper, lower, trim")
    func strings() {
        expectValues([
            ("{{ 'Héllo' | upper }}", "HÉLLO"),
            ("{{ 'Héllo' | lower }}", "héllo"),
            ("{{ text | trim }}", "Hello"),
            ("{{ '\\n x \\t' | trim }}", "x"),
        ])
        expectErrors([
            ("{{ 1 | upper }}", .typeMismatch),
            ("{{ nums | lower }}", .typeMismatch),
            ("{{ true | trim }}", .typeMismatch),
        ])
    }

    @Test("json and parse_json")
    func json() {
        expectValues([
            ("{{ weather.body.main | json }}", #"{"humidity":60,"temp":18.4}"#),
            ("{{ 'x' | json }}", #""x""#),
            ("{{ 60 | json }}", "60"),
            ("{{ '{\"a\":[1,2]}' | parse_json }}", ["a": [1, 2]]),
            ("{{ '3' | parse_json }}", 3),
            ("{{ 'null' | parse_json }}", nil),
            ("{{ weather.body.main | json | parse_json }}", ["temp": 18.4, "humidity": 60]),
        ])
        expectErrors([
            ("{{ 'nope' | parse_json }}", .invalidJSON),
            ("{{ '{' | parse_json }}", .invalidJSON),
            ("{{ 1 | parse_json }}", .typeMismatch),
        ])
    }

    @Test("count, first, last")
    func collections() {
        expectValues([
            ("{{ nums | count }}", 3),
            ("{{ weather.body.main | count }}", 2),
            ("{{ 'héllo😀' | count }}", 6),
            ("{{ empty_list | count }}", 0),
            ("{{ nums | first }}", 3),
            ("{{ nums | last }}", 2),
            ("{{ empty_list | first }}", nil),
            ("{{ empty_list | last }}", nil),
        ])
        expectErrors([
            ("{{ true | count }}", .typeMismatch),
            ("{{ 1 | count }}", .typeMismatch),
            ("{{ 'abc' | first }}", .typeMismatch),
            ("{{ weather | last }}", .typeMismatch),
        ])
    }

    @Test("join: scalars rendered as text")
    func join() {
        expectValues([
            ("{{ nums | join: ', ' }}", "3, 1, 2"),
            ("{{ mixed | join: ',' }}", ",true,a,1.5"),
            ("{{ empty_list | join: ',' }}", ""),
        ])
        expectErrors([
            ("{{ nested | join: ',' }}", .typeMismatch),
            ("{{ lamps | join: ',' }}", .typeMismatch),
            ("{{ nums | join: 1 }}", .typeMismatch),
            ("{{ 'abc' | join: ',' }}", .typeMismatch),
        ])
    }

    @Test("map: and filter: evaluate per element; item is the element; the outer context is hidden (§5)")
    func mapAndFilter() {
        expectValues([
            ("{{ lamps | map: 'name' }}", ["a", "b"]),
            ("{{ lamps | map: 'item.level' }}", [10, 60]),
            ("{{ nums | map: 'item * 2' }}", [6, 2, 4]),
            ("{{ nums | map: 'nums' }}", [nil, nil, nil]),
            ("{{ lamps | map: 'trigger' }}", [nil, nil]),
            ("{{ flags | map: 'item' }}", [["item": 5]]),
            ("{{ lamps | filter: \"state == 'on'\" | map: 'name' }}", ["a"]),
            ("{{ nums | filter: 'item > 1' }}", [3, 2]),
            ("{{ nums | filter: 'item > 1' | count }}", 2),
            ("{{ lamps | filter: 'level' | count }}", 2),
            ("{{ lamps | filter: 'missing' }}", []),
            ("{{ empty_list | map: 'item' }}", []),
            ("{{ nested | map: 'item | map: \"item + 1\"' }}", [[2], [3]]),
        ])
        expectErrors([
            ("{{ 'abc' | map: 'item' }}", .typeMismatch),
            ("{{ weather | filter: 'item' }}", .typeMismatch),
            ("{{ nums | filter: 'item / 0' }}", .divisionByZero),
        ])
        guard case let .failure(error) = Fixture.run("{{ nums | map: 'item / 0' }}") else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .divisionByZero)
        #expect(error.range == Fixture.range(15, 25))
    }

    @Test("sum, avg, min, max")
    func aggregates() {
        expectValues([
            ("{{ nums | sum }}", 6),
            ("{{ empty_list | sum }}", 0),
            ("{{ nums | avg }}", 2),
            ("{{ empty_list | avg }}", nil),
            ("{{ nums | min }}", 1),
            ("{{ nums | max }}", 3),
            ("{{ empty_list | min }}", nil),
            ("{{ empty_list | max }}", nil),
        ])
        expectErrors([
            ("{{ words | sum }}", .typeMismatch),
            ("{{ mixed | avg }}", .typeMismatch),
            ("{{ 'abc' | min }}", .typeMismatch),
            ("{{ weather | max }}", .typeMismatch),
            ("{{ huge | sum }}", .notFinite),
            ("{{ huge | avg }}", .notFinite),
        ])
    }

    @Test("keys and values in sorted-key order")
    func keysAndValues() {
        expectValues([
            ("{{ weather.body.main | keys }}", ["humidity", "temp"]),
            ("{{ weather.body.main | values }}", [60, 18.4]),
            ("{{ empty_object | keys }}", []),
        ])
        expectErrors([
            ("{{ nums | keys }}", .typeMismatch),
            ("{{ 'a' | values }}", .typeMismatch),
        ])
    }

    @Test("Filter errors point from the filter name to the end of its arguments and name the types")
    func filterErrorShape() {
        guard case let .failure(error) = Fixture.run("{{ 'x' | round: 1 }}") else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.range == Fixture.range(9, 17))
        #expect(error.message == "filter 'round' expects a number, got string")
        guard case let .failure(joinError) = Fixture.run("{{ nested | join: ',' }}") else {
            Issue.record("expected a failure")
            return
        }
        #expect(joinError.message == "filter 'join' expects an array of scalars, got array")
    }
}

@testable import FlowEngine
import Testing

@Suite("Template syntax (ADR 0022 §1)")
struct TemplateSyntaxTests {
    typealias Fixture = TemplateFixture

    @Test("Precedence and associativity follow the §1 grammar")
    func precedence() throws {
        let cases: [(String, String)] = [
            ("{{ a || b && c }}", "(|| a (&& b c))"),
            ("{{ a && b == c }}", "(&& a (== b c))"),
            ("{{ a == b < c }}", "(== a (< b c))"),
            ("{{ a != b >= c }}", "(!= a (>= b c))"),
            ("{{ a > b + c }}", "(> a (+ b c))"),
            ("{{ a <= b - c * d }}", "(<= a (- b (* c d)))"),
            ("{{ a - b - c }}", "(- (- a b) c)"),
            ("{{ a / b * c }}", "(* (/ a b) c)"),
            ("{{ !a == -b }}", "(== (! a) (- b))"),
            ("{{ !!a }}", "(! (! a))"),
            ("{{ -a | round }}", "(- (| a round))"),
            ("{{ items | count > 3 }}", "(> (| items count) 3)"),
            ("{{ x | default: a | upper }}", "(| (| x default a) upper)"),
            ("{{ x | round: -1 }}", "(| x round -1)"),
            ("{{ x | round: (1 + 2) }}", "(| x round (() (+ 1 2)))"),
            ("{{ x | default: a.b[0], }}", "<error>"),
            ("{{ (a + b) * c }}", "(* (() (+ a b)) c)"),
            ("{{ a.b[0].c }}", "(. ([] (. a b) 0) c)"),
            ("{{ slug[\"content-type\"] }}", "([] slug \"content-type\")"),
            ("{{ obj[key | lower] }}", "([] obj (| key lower))"),
            ("{{ list[i] }}", "([] list i)"),
            ("{{ a.true.null }}", "(. (. a true) null)"),
            ("{{ true }}", "true"),
            ("{{ false }}", "false"),
            ("{{ null }}", "null"),
            ("{{ 'x' }}", "\"x\""),
            ("{{ 1.5e3 }}", "1500"),
            ("{{ 2E-2 }}", "0.02"),
            ("{{ 3e+1 }}", "30"),
            ("{{ 1.x }}", "(. 1 x)"),
            ("{{\ta\n.\r\nb }}", "(. a b)"),
            ("{{a|json}}", "(| a json)"),
            ("{{ _a1 }}", "_a1"),
        ]
        for (source, expected) in cases {
            if expected == "<error>" {
                #expect(Fixture.parseError(source) != nil, "\(source)")
            } else {
                #expect(try Fixture.tree(source) == expected, "\(source)")
            }
        }
    }

    @Test("String literals and escapes")
    func strings() throws {
        let cases: [(String, String)] = [
            (#"{{ 'a\\b' }}"#, #"a\b"#),
            (#"{{ 'it\'s' }}"#, "it's"),
            (#"{{ "say \"hi\"" }}"#, #"say "hi""#),
            (#"{{ 'a\nb\rc\td' }}"#, "a\nb\rc\td"),
            (#"{{ "it's" }}"#, "it's"),
            ("{{ '{{' }}", "{{"),
            ("{{ '}}' }}", "}}"),
            ("{{ 'héllo 😀' }}", "héllo 😀"),
        ]
        for (source, expected) in cases {
            #expect(try Template.render(source, context: [:]) == .string(expected), "\(source)")
        }
    }

    @Test("Text outside delimiters is verbatim, including a lone '}}'")
    func segments() throws {
        let program = try Template.parse("Hi {{ a }}! }} {")
        #expect(program.segments == [
            .text("Hi ", Fixture.range(0, 3)),
            .expression(.identifier("a", Fixture.range(6, 7)), Fixture.range(3, 10)),
            .text("! }} {", Fixture.range(10, 16)),
        ])
        #expect(program.source == "Hi {{ a }}! }} {")
        #expect(try Template.parse("").segments.isEmpty)
        #expect(try Template.parse("{{a}}{{b}}").segments.count == 2)
    }

    @Test("isSingleExpression is exact (PRD §8)")
    func singleExpression() throws {
        #expect(try Template.parse("{{ a }}").isSingleExpression)
        #expect(try !Template.parse(" {{ a }}").isSingleExpression)
        #expect(try !Template.parse("{{ a }} ").isSingleExpression)
        #expect(try !Template.parse("").isSingleExpression)
        #expect(try !Template.parse("abc").isSingleExpression)
        #expect(try !Template.parse("{{ a }}{{ b }}").isSingleExpression)
    }

    @Test("containsExpression looks for '{{'")
    func containsExpression() {
        #expect(Template.containsExpression("a {{ b }}"))
        #expect(!Template.containsExpression("a { b }"))
    }

    @Test("Node ranges are UTF-16 offsets")
    func ranges() throws {
        let program = try Template.parse("{{ a.b[0] | round: 1 }}")
        guard case let .expression(expression, whole)? = program.segments.first,
              case let .filter(base, application, range) = expression
        else {
            Issue.record("expected a filter")
            return
        }
        #expect(whole == Fixture.range(0, 23))
        #expect(range == Fixture.range(3, 20))
        #expect(base.range == Fixture.range(3, 9))
        #expect(application.nameRange == Fixture.range(12, 17))
        #expect(application.arguments.map(\.range) == [Fixture.range(19, 20)])
        #expect(application.inner == nil)

        let unary = try Template.parse("{{ !(a) }}")
        guard case let .expression(.unary(.not, .parenthesized(inner, parenRange), unaryRange), _)? =
            unary.segments.first
        else {
            Issue.record("expected a unary")
            return
        }
        #expect(unaryRange == Fixture.range(3, 7))
        #expect(parenRange == Fixture.range(4, 7))
        #expect(inner.range == Fixture.range(5, 6))
        #expect(try Template.parse("{{ 'x' }}").segments.first == .expression(
            .literal("x", Fixture.range(3, 6)),
            Fixture.range(0, 9)
        ))
    }

    @Test("A non-BMP character before '{{' shifts every range by 2")
    func utf16Ranges() throws {
        let program = try Template.parse("😀{{ a }}")
        #expect(program.segments == [
            .text("😀", Fixture.range(0, 2)),
            .expression(.identifier("a", Fixture.range(5, 6)), Fixture.range(2, 9)),
        ])
        #expect(Fixture.parseError("😀{{ @ }}")?.range == Fixture.range(5, 6))
        #expect(Fixture.parseError("é{{ 😀 }}")?.range == Fixture.range(4, 6))
    }

    @Test("map: and filter: parse their string argument; ranges point at the literal")
    func innerExpressions() throws {
        let program = try Template.parse("{{ xs | map: 'item.a + 1' }}")
        guard case let .expression(.filter(_, application, _), _)? = program.segments.first else {
            Issue.record("expected a filter")
            return
        }
        let inner = try #require(application.inner)
        #expect(Fixture.sexp(inner) == "(+ (. item a) 1)")
        #expect(inner.range == Fixture.range(13, 25))
    }

    @Test("Every syntax error has its code and range", arguments: [
        ("{{ a", TemplateError.Code.unterminatedExpression, 0, 4),
        ("x {{", .unterminatedExpression, 2, 4),
        ("{{ 'abc }}", .unterminatedString, 3, 10),
        (#"{{ "a\"#, .unterminatedString, 3, 6),
        (#"{{ 'a\x' }}"#, .unexpectedCharacter, 5, 7),
        ("{{ '\\😀' }}", .unexpectedCharacter, 4, 7),
        ("{{ a @ b }}", .unexpectedCharacter, 5, 6),
        ("{{ a = b }}", .unexpectedCharacter, 5, 6),
        ("{{ a & b }}", .unexpectedCharacter, 5, 6),
        ("{{ a } }}", .unexpectedCharacter, 5, 6),
        ("{{{ a }}", .unexpectedCharacter, 2, 3),
        ("{{ }}", .unexpectedEnd, 3, 5),
        ("{{ a + }}", .unexpectedEnd, 7, 9),
        ("{{ a. }}", .unexpectedEnd, 6, 8),
        ("{{ a[0 }}", .unexpectedEnd, 7, 9),
        ("{{ (a }}", .unexpectedEnd, 6, 8),
        ("{{ a | }}", .unexpectedEnd, 7, 9),
        ("{{ a | round: - }}", .unexpectedEnd, 16, 18),
        ("{{ a b }}", .unexpectedToken, 5, 6),
        ("{{ a ) }}", .unexpectedToken, 5, 6),
        ("{{ ) }}", .unexpectedToken, 3, 4),
        ("{{ a.1 }}", .unexpectedToken, 5, 6),
        ("{{ a | 'x' }}", .unexpectedToken, 7, 10),
        ("{{ a | round: -x }}", .unexpectedToken, 15, 16),
        ("{{ 1e }}", .unexpectedToken, 4, 5),
        ("{{ a[0) }}", .unexpectedToken, 6, 7),
        ("{{ a | nope }}", .unknownFilter, 7, 11),
        ("{{ a | upper: 1 }}", .filterArity, 7, 15),
        ("{{ a | default }}", .filterArity, 7, 14),
        ("{{ a | round: 1, 2 }}", .filterArity, 7, 18),
        ("{{ a | map: item }}", .unexpectedToken, 12, 16),
        ("{{ a | map: 'b +' }}", .unexpectedEnd, 12, 17),
        ("{{ a | map: 'b }} c' }}", .unexpectedCharacter, 12, 20),
        ("{{ a | filter: '' }}", .unexpectedEnd, 15, 17),
        ("{{ a | map: 'x y' }}", .unexpectedToken, 12, 17),
        ("{{ a | map: 'x | nope' }}", .unknownFilter, 12, 22),
    ])
    func syntaxErrors(source: String, code: TemplateError.Code, start: Int, end: Int) throws {
        let error = try #require(Fixture.parseError(source), "\(source) should not parse")
        #expect(error.code == code, "\(source): \(error.message)")
        #expect(error.range == Fixture.range(start, end), "\(source)")
        #expect(error.isSyntaxError)
        #expect(!error.message.isEmpty)
    }

    @Test("Arity messages name the expected count")
    func arityMessages() {
        #expect(Fixture.parseError("{{ a | upper: 1 }}")?.message == "filter 'upper' takes 0 arguments, got 1")
        #expect(Fixture.parseError("{{ a | default }}")?.message == "filter 'default' takes 1 argument, got 0")
        #expect(Fixture.parseError("{{ a | round: 1, 2 }}")?.message == "filter 'round' takes 0 to 1 arguments, got 2")
        #expect(Fixture.parseError("{{ a b }}")?.message == "unexpected identifier 'b'")
        #expect(Fixture.parseError("{{ a 1 }}")?.message == "unexpected number")
        #expect(Fixture.parseError("{{ a ) }}")?.message == "unexpected ')'")
    }

    @Test("Parentheses, brackets and inner expressions nest at most 32 deep (ADR 0022 §1)")
    func nestingCap() throws {
        let deepParens = String(repeating: "(", count: 32) + "a" + String(repeating: ")", count: 32)
        #expect(Fixture.parseError("{{ \(deepParens) }}") == nil)
        let tooDeepParens = String(repeating: "(", count: 33) + "a" + String(repeating: ")", count: 33)
        let parenError = try #require(Fixture.parseError("{{ \(tooDeepParens) }}"))
        #expect(parenError.code == .nestingTooDeep)
        #expect(parenError.range == Fixture.range(35, 36))

        let deepBrackets = String(repeating: "a[", count: 32) + "0" + String(repeating: "]", count: 32)
        #expect(Fixture.parseError("{{ \(deepBrackets) }}") == nil)
        let tooDeepBrackets = String(repeating: "a[", count: 33) + "0" + String(repeating: "]", count: 33)
        #expect(Fixture.parseError("{{ \(tooDeepBrackets) }}")?.code == .nestingTooDeep)

        let parens = String(repeating: "(", count: 32)
        let closing = String(repeating: ")", count: 32)
        let innerTooDeep = try #require(Fixture.parseError("{{ \(parens)x | map: 'item'\(closing) }}"))
        #expect(innerTooDeep.code == .nestingTooDeep)
        #expect(innerTooDeep.range == Fixture.range(44, 50))
        #expect(Fixture.parseError("{{ \(String(parens.dropFirst()))x | map: 'item'\(closing.dropFirst()) }}") == nil)
    }

    @Test("Long chains are capped at an AST depth of 128 (ADR 0022 §7)")
    func depthCap() {
        let sum = Array(repeating: "1", count: 128).joined(separator: " + ")
        #expect(Fixture.parseError("{{ \(sum) }}") == nil)
        let longSum = Array(repeating: "1", count: 129).joined(separator: " + ")
        #expect(Fixture.parseError("{{ \(longSum) }}")?.code == .nestingTooDeep)
        #expect(Fixture.parseError("{{ \(String(repeating: "!", count: 10000))a }}")?.code == .nestingTooDeep)
        let chain = "a" + String(repeating: " | upper", count: 200)
        #expect(Fixture.parseError("{{ \(chain) }}")?.code == .nestingTooDeep)
        #expect(Fixture.parseError("{{ a\(String(repeating: ".b", count: 200)) }}")?.code == .nestingTooDeep)
    }

    @Test("Codes: snake_case raw values, syntax vs run-time split")
    func codes() {
        #expect(TemplateError.Code.allCases.count == 14)
        #expect(TemplateError.Code.divisionByZero.rawValue == "division_by_zero")
        #expect(TemplateError.Code.invalidJSON.rawValue == "invalid_json")
        let syntax = TemplateError.Code.allCases.filter(\.isSyntaxError)
        #expect(syntax == [
            .unexpectedCharacter, .unterminatedString, .unterminatedExpression, .unexpectedToken, .unexpectedEnd,
            .unknownFilter, .filterArity, .nestingTooDeep,
        ])
        let error = TemplateError(code: .typeMismatch, message: "m", range: Fixture.range(0, 1))
        #expect(!error.isSyntaxError)
    }

    @Test("Unary and binary operators round-trip their source text")
    func operatorRawValues() {
        #expect(UnaryOperator.allCases.map(\.rawValue) == ["!", "-"])
        #expect(BinaryOperator.allCases.count == 12)
    }
}

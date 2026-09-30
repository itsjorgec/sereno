// DurationLiteralTests — the Delay / Schedule interval duration grammar (PRD §7.2 A5, ADR 0024, DESIGN §8).

import FlowEngine
import Testing

@Suite("DurationLiteral")
struct DurationLiteralTests {
    @Test("Valid text forms", arguments: [
        ("30s", 30.0), ("5m", 300), ("2h", 7200), ("1d", 86400), ("1h30m", 5400), ("1d2h3m4s", 93784),
        ("90", 90), ("1.5", 1.5), (" 10m ", 600), ("0.25", 0.25), ("1h0m", 3600), ("45s", 45),
    ])
    func validText(text: String, seconds: Double) throws {
        #expect(try DurationLiteral(text).seconds == seconds)
    }

    @Test("Invalid text forms", arguments: [
        "", "   ", "0", "0s", "-5", "-5m", "5x", "m", "5 m", "30m1h", "1h1h", "1.5h", "5ms", "abc", "1h30", "0x10",
        "s5", "1e999",
    ])
    func invalidText(text: String) {
        #expect(throws: DurationLiteral.ParseError.self) { try DurationLiteral(text) }
    }

    @Test("JSON values: numbers are seconds, strings parse, anything else is rejected")
    func jsonValues() throws {
        #expect(try DurationLiteral(JSONValue.number(12)).seconds == 12)
        #expect(try DurationLiteral(JSONValue.string("2m")).seconds == 120)
        for bad: JSONValue in [0, -1, true, .null, [1], ["s": 1]] {
            #expect(throws: DurationLiteral.ParseError.self) { try DurationLiteral(bad) }
        }
        #expect(throws: DurationLiteral.ParseError.self) { try DurationLiteral(seconds: .infinity) }
    }

    @Test("Messages name the grammar or the zero rule")
    func messages() {
        do {
            _ = try DurationLiteral("soon")
            Issue.record("expected a parse error")
        } catch {
            #expect(error.message.contains("30s, 5m, 2h"))
            #expect(error.message.contains("\"soon\""))
        }
        do {
            _ = try DurationLiteral("0s")
            Issue.record("expected a parse error")
        } catch {
            #expect(error.message == "must be greater than zero.")
        }
        do {
            _ = try DurationLiteral(JSONValue.bool(true))
            Issue.record("expected a parse error")
        } catch {
            #expect(error.message.hasSuffix("got boolean."))
        }
        do {
            _ = try DurationLiteral("")
            Issue.record("expected a parse error")
        } catch {
            #expect(error.message.hasSuffix("got an empty string."))
        }
    }
}

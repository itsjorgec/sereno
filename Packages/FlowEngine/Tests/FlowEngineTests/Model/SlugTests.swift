import FlowEngine
import Foundation
import Testing

@Suite("Slug")
struct SlugTests {
    @Test("The grammar is [a-z][a-z0-9_]* (DESIGN §8)")
    func validation() {
        for valid in ["a", "ab", "a_1", "motion_detected", "wait_10m", "a_", "store_reading_2"] {
            #expect(Slug.isValid(valid), "\(valid) should be valid")
            #expect(Slug(rawValue: valid)?.rawValue == valid)
        }
        for invalid in ["", "_a", "1a", "A", "Ab", "a-b", "a b", "a.b", "évent", "a\n"] {
            #expect(!Slug.isValid(invalid), "\(invalid) should be invalid")
            #expect(Slug(rawValue: invalid) == nil)
        }
    }

    @Test("derive(from:) matches the mockup slugify, plus the a_ prefix")
    func derivation() {
        #expect(Slug.derive(from: "Motion detected") == "motion_detected")
        #expect(Slug.derive(from: "After sunset?") == "after_sunset")
        #expect(Slug.derive(from: "HTTP Request") == "http_request")
        #expect(Slug.derive(from: "  Lamp  on!! ") == "lamp_on")
        #expect(Slug.derive(from: "__weird__name__") == "weird_name")
        #expect(Slug.derive(from: "Send to Flow") == "send_to_flow")
        #expect(Slug.derive(from: "123 go") == "a_123_go")
        #expect(Slug.derive(from: "_9") == "a_9")
        #expect(Slug.derive(from: "Truest") == "truest")
        #expect(Slug.derive(from: "") == Slug.fallback)
        #expect(Slug.derive(from: "—·—") == Slug.fallback)
        #expect(Slug.fallback.rawValue == "action")
    }

    @Test("Every derived slug is a legal slug")
    func derivationAlwaysValid() {
        for name in ["", "!!!", "9 lives", "Ünïcodé", "a", "  ", "__", "42"] {
            #expect(Slug.isValid(Slug.derive(from: name).rawValue))
        }
    }

    @Test("uniqued(against:) appends _2, _3, … (mockup uniqueSlug)")
    func uniquing() {
        let base: Slug = "lamp_on"
        #expect(base.uniqued(against: [] as [Slug]) == "lamp_on")
        #expect(base.uniqued(against: ["other"]) == "lamp_on")
        #expect(base.uniqued(against: ["lamp_on"]) == "lamp_on_2")
        #expect(base.uniqued(against: ["lamp_on", "lamp_on_2"]) == "lamp_on_3")
        #expect(base.uniqued(against: ["lamp_on", "lamp_on_3"]) == "lamp_on_2")
    }

    @Test("Slugs sort by their raw value")
    func ordering() {
        let sorted: [Slug] = ["lamp_on", "after_sunset", "wait_10m"].sorted()
        #expect(sorted == ["after_sunset", "lamp_on", "wait_10m"])
    }

    @Test("Encodes as a plain string")
    func encoding() throws {
        let payload: [String: Slug] = ["slug": "motion_detected"]
        let data = try JSONEncoder().encode(payload)
        #expect(try #require(String(bytes: data, encoding: .utf8)) == #"{"slug":"motion_detected"}"#)
    }

    @Test("Decoding an invalid slug throws a DecodingError")
    func decodingRejectsInvalidSlugs() throws {
        let decoder = JSONDecoder()
        let good = try decoder.decode([String: Slug].self, from: Data(#"{"slug":"motion_detected"}"#.utf8))
        #expect(good["slug"] == "motion_detected")
        for bad in [#"{"slug":"Motion-Detected"}"#, #"{"slug":""}"#, #"{"slug":"9lives"}"#] {
            #expect(throws: DecodingError.self) {
                try decoder.decode([String: Slug].self, from: Data(bad.utf8))
            }
        }
    }

    @Test("Reserved slugs: derive avoids them, the grammar still accepts them (ADR 0022 §6)")
    func reservedSlugs() {
        #expect(Slug.reserved == ["true", "false", "null", "item"])
        #expect(Slug.derive(from: "True") == "true_action")
        #expect(Slug.derive(from: "Item") == "item_action")
        #expect(Slug.derive(from: "  null ") == "null_action")
        #expect(Slug.derive(from: "False!") == "false_action")
        #expect(Slug(rawValue: "null") != nil, "old documents with a reserved slug must still decode")
        #expect(Slug("item").uniqued(against: ["item"]) == "item_2")
    }
}

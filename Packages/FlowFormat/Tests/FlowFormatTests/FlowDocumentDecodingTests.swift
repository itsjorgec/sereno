// FlowDocumentDecodingTests — decoding, round-tripping and perf for `.flow.json` documents.
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("FlowDocument decoding")
struct FlowDocumentDecodingTests {
    @Test func decodesSampleFlow() throws {
        let document = try FlowFormat.decode(Fixtures.data("sample-flow.flow.json"))

        #expect(document.actions.count == 10)
        #expect(document.edges.count == 9)
        #expect(document.flow.slug == "evening_motion_lights")
        #expect(document.flow.returnAction == "store_reading")

        let deviceRefs = try #require(document.deviceRefs)
        #expect(Set(deviceRefs.keys) == ["living_room_motion", "living_room_lamp"])
        #expect(document.credentialRefs == ["openweather_key"])

        // One warning, deliberate in the fixture (see notify_arrival's notes): its body reads
        // fetch_weather, which sits on the sibling branch (DESIGN §8 grey pill, ADR 0022 §6).
        let issues = FlowValidator.validate(document)
        #expect(issues.map(\.code) == [.offPathReference])
        #expect(issues.first?.action == "notify_arrival")
        #expect(issues.first?.field == "body")
        #expect(issues.allSatisfy { $0.severity == .warning })
    }

    @Test func decodesPerfFixtureWithinABudget() throws {
        let data = try Fixtures.data("perf-500x800.flow.json")

        let clock = ContinuousClock()
        let start = clock.now
        let document = try FlowFormat.decode(data)
        let elapsed = clock.now - start
        print("perf-500x800.flow.json decode: \(elapsed)")

        #expect(document.actions.count == 500)
        #expect(document.edges.count == 800)
        #expect(FlowValidator.validate(document).isEmpty)
        #expect(elapsed < PerfBudget.scaled(.seconds(1)), "decode took \(elapsed), expected well under a second")
    }

    @Test func encodeIsDeterministicAndRoundTrips() throws {
        let original = try FlowFormat.decode(Fixtures.data("sample-flow.flow.json"))

        let encodedOnce = try FlowFormat.encode(original)
        let encodedTwice = try FlowFormat.encode(original)
        #expect(encodedOnce == encodedTwice, "encode(_:) must be byte-for-byte deterministic")

        let text = try #require(String(data: encodedOnce, encoding: .utf8))
        #expect(text.hasSuffix("\n"))
        #expect(!text.contains("homekit:"), "an export must never carry a raw device id")

        let decodedBack = try FlowFormat.decode(encodedOnce)
        #expect(decodedBack == original)
    }

    /// The fixture this test target bundles must be byte-identical to the repo's own copy under
    /// `Fixtures/` (which this package may not edit) — otherwise every other test here would be
    /// validating a stale, hand-copied file instead of the real committed fixture.
    @Test func bundledFixturesMatchRepoFixtures() throws {
        for filename in ["sample-flow.flow.json", "perf-500x800.flow.json"] {
            let bundled = try Fixtures.data(filename)
            let repo = try Fixtures.repoData(filename)
            #expect(bundled == repo, "Tests/FlowFormatTests/Fixtures/\(filename) has drifted from Fixtures/\(filename)")
        }
    }
}

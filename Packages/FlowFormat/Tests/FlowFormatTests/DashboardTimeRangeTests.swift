// DashboardTimeRangeTests — the stored `time_range` shapes of D-119: preset and custom round trips through the
// `sereno.dashboard` document, the default, and what the validator rejects.
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("DashboardTimeRange")
struct DashboardTimeRangeTests {
    /// 2026-09-30T18:04:05.250Z and an hour later.
    static let from = Date(timeIntervalSince1970: 1_790_791_445.25)
    static let to = from.addingTimeInterval(3600)

    static func document(timeRange: JSONValue?) -> DashboardDocument {
        var document = DashboardDocumentTests.sample()
        document.dashboard.timeRange = timeRange
        return document
    }

    @Test(
        "every preset reads and writes {\"preset\": raw}, in menu order",
        arguments: DashboardTimeRange.Preset.allCases
    )
    func presetRoundTrip(preset: DashboardTimeRange.Preset) throws {
        let range = DashboardTimeRange.preset(preset)
        #expect(range.json == .object(["preset": .string(preset.rawValue)]))
        #expect(DashboardTimeRange(json: range.json) == range)
        let data = try DashboardDocument.encode(Self.document(timeRange: range.json))
        let decoded = try DashboardDocument.decode(data)
        #expect(DashboardTimeRange.resolved(decoded.dashboard.timeRange) == range)
        #expect(DashboardValidator.validate(data: data).isValid)
    }

    @Test("the presets are the D-119 list and spans")
    func presetList() {
        #expect(DashboardTimeRange.Preset.allCases.map(\.rawValue) == [
            "15m", "30m", "1h", "24h", "7d", "30d", "60d", "90d",
        ])
        #expect(DashboardTimeRange.Preset.allCases.map(\.seconds) == [
            900, 1800, 3600, 86400, 604_800, 2_592_000, 5_184_000, 7_776_000,
        ])
    }

    @Test("a custom range writes StoreTimestamp text and reads back the same instants")
    func customRoundTrip() throws {
        let range = try #require(DashboardTimeRange.custom(between: Self.from, and: Self.to))
        #expect(range.json == .object([
            "from": .string("2026-09-30T18:04:05.250Z"), "to": .string("2026-09-30T19:04:05.250Z"),
        ]))
        let data = try DashboardDocument.encode(Self.document(timeRange: range.json))
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"from\" : \"2026-09-30T18:04:05.250Z\""))
        let decoded = try DashboardDocument.decode(data)
        #expect(DashboardTimeRange.resolved(decoded.dashboard.timeRange) == range)
        #expect(DashboardValidator.validate(data: data).isValid)
        // Whole seconds and other zones are ISO-8601 too.
        #expect(DashboardTimeRange(json: .object([
            "from": .string("2026-09-30T18:00:00Z"), "to": .string("2026-09-30T20:00:00+01:00"),
        ])) == DashboardTimeRange.custom(
            between: Date(timeIntervalSince1970: 1_790_791_200), and: Date(timeIntervalSince1970: 1_790_794_800)
        ))
    }

    @Test("absent, null and unreadable ranges resolve to Last 24 h")
    func defaults() {
        #expect(DashboardTimeRange.defaultRange == .preset(.last24Hours))
        #expect(DashboardTimeRange.resolved(nil) == .preset(.last24Hours))
        #expect(DashboardTimeRange.resolved(.object(["preset": .string("6h")])) == .preset(.last24Hours))
        #expect(DashboardTimeRange.custom(between: Self.to, and: Self.from) == nil)
        #expect(DashboardTimeRange.custom(between: Self.from, and: Self.from) == nil)
    }

    @Test("absent and null time_range validate")
    func absentValidates() throws {
        let data = try DashboardDocument.encode(Self.document(timeRange: nil))
        #expect(DashboardValidator.validate(data: data).isValid)
        let null = DashboardValidatorTests
            .validate(DashboardValidatorTests.document(dashboardExtra: #""time_range":null,"#))
        #expect(null.isValid)
    }

    @Test("the validator rejects any other shape", arguments: [
        #"{"preset":"6h"}"#, #"{"preset":"24h","from":"2026-09-30T18:00:00Z"}"#, #"{"preset":24}"#,
        #"{"from":"2026-09-30T18:00:00Z"}"#, #"{"from":"yesterday","to":"2026-09-30T18:00:00Z"}"#,
        #"{"from":"2026-09-30T19:00:00Z","to":"2026-09-30T18:00:00Z"}"#,
        #"{"from":"2026-09-30T18:00:00Z","to":"2026-09-30T18:00:00Z"}"#,
        #"{"from":"2026-09-30T18:00:00","to":"2026-09-30T19:00:00"}"#,
        #"{"from":"now-7d","to":"now"}"#, #""24h""#, #"[]"#, #"{}"#,
    ])
    func rejects(json: String) {
        let result = DashboardValidatorTests.validate(
            DashboardValidatorTests.document(dashboardExtra: "\"time_range\":\(json),")
        )
        #expect(!result.isValid)
        #expect(result.errors.map(\.code) == [.invalidTimeRange])
        #expect(result.errors.first?.message.hasPrefix("time_range must be") == true)
    }
}

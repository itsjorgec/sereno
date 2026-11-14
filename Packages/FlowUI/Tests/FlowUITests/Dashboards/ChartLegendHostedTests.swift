// ChartLegendHostedTests — a line card hosted offscreen (`SectionTableHost`) draws our legend with one item per
// series when there are two or more, and no legend with one (D-120). `ChartLegendProbe` (DEBUG) records what drew.
// Hover cannot be delivered to a hosted chart; `ChartHoverTests` covers the callout from the pointer's x onward.

#if canImport(AppKit) && DEBUG
    import FlowEngine
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized hosted suite (one offscreen window at a time).
    extension SectionGridInvalidationTests {
        private func hostLine(_ options: LineOptions, _ result: QueryResult) async -> SectionTableHost {
            ChartLegendProbe.reset()
            let data = PanelData.make(result, options: .line(options))
            let body = PanelBody(state: .loaded(data, updatedAt: .now, isTruncated: false), sql: "")
            let hosted = SectionTableHost(body, size: CGSize(width: 600, height: 300))
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { ChartLegendProbe.counts.count }
            return hosted
        }

        @Test("Line card: two series host a legend with two items; one series hosts none")
        func lineLegend() async {
            let rows: [[JSONValue]] = [[1, "Bath", 60], [1, "Bed", 45], [2, "Bath", 62]]
            let split = QueryResult(
                columns: [
                    .init(name: "x", type: .number),
                    .init(name: "room", type: .text),
                    .init(name: "v", type: .number),
                ],
                rows: rows, isTruncated: false, duration: .zero
            )
            var hosted = await hostLine(LineOptions(x: "x", seriesBy: "room"), split)
            #expect(ChartLegendProbe.counts.last == 2)
            hosted.close()

            let single = QueryResult(
                columns: [.init(name: "x", type: .number), .init(name: "v", type: .number)],
                rows: [[1, 2], [2, 3]], isTruncated: false, duration: .zero
            )
            hosted = await hostLine(LineOptions(x: "x"), single)
            #expect(ChartLegendProbe.counts.isEmpty)
            hosted.close()
        }
    }
#endif

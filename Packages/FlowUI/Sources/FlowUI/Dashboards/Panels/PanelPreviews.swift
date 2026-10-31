// PanelPreviews — sample data and a fake runner for the panel previews (no runtime, no database).

import FlowEngine
import FlowStore
import Foundation
import SwiftUI

enum PanelPreviewData {
    static let anchor = Date(timeIntervalSince1970: 1_793_400_000)

    static let byRoom = QueryResult(
        columns: [.init(name: "room", type: .text), .init(name: "humidity", type: .number)],
        rows: [["Bathroom", 61.4], ["Bedroom", 47.9], ["Kitchen", 52.3], ["Living room", 44.8]],
        isTruncated: false, duration: .milliseconds(3), tablesRead: ["user_humidity"]
    )

    static let hourly: QueryResult = {
        let rooms: [(String, Double)] = [("Bathroom", 58), ("Bedroom", 46), ("Kitchen", 51)]
        var rows: [[JSONValue]] = []
        for hour in 0 ..< 24 {
            let stamp = StoreTimestamp.string(from: anchor.addingTimeInterval(Double(hour) * 3600))
            for (room, base) in rooms {
                rows.append([.string(stamp), .string(room), .number(base + Double((hour * 7) % 9))])
            }
        }
        return QueryResult(
            columns: [
                .init(name: "hour", type: .datetime), .init(name: "room", type: .text),
                .init(name: "humidity", type: .number),
            ],
            rows: rows, isTruncated: false, duration: .milliseconds(5), tablesRead: ["builtin_device_events"]
        )
    }()

    static let average = QueryResult(
        columns: [.init(name: "round(avg(value), 1)", type: .number)], rows: [[48.2]],
        isTruncated: false, duration: .milliseconds(2)
    )

    static var bar: PanelData.Bar {
        guard case let .bar(bar) = PanelData.make(byRoom, options: .bar(BarOptions())).content else {
            return PanelData.Bar(categoryColumn: nil, valueColumn: "", points: [])
        }
        return bar
    }

    static var line: PanelData.Line {
        guard case let .line(line) = PanelData.make(hourly, options: .line(LineOptions(x: "hour"))).content else {
            return PanelData.Line(xColumn: nil, xKind: .number, series: [])
        }
        return line
    }

    static var table: PanelData.Table {
        PanelData.Table(columns: byRoom.columns, rows: byRoom.rows)
    }

    static func panel(_ title: String, _ options: PanelOptions, sql: String = "SELECT 1") -> Panel {
        Panel(title: title, frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: options, sql: sql)
    }

    /// A runner whose panels never run: each one is set straight to `state`.
    @MainActor
    static func runner(_ states: [(Panel, PanelState)]) -> PanelRunner {
        let runner = PanelRunner(query: { _ in throw CancellationError() }, signals: nil)
        runner.update(panels: states.map(\.0))
        for (panel, state) in states {
            runner.setPreviewState(state, for: panel.id)
        }
        return runner
    }
}

@MainActor
private struct PanelCardPreview: View {
    let cases: [(Panel, PanelState)]

    var body: some View {
        let runner = PanelPreviewData.runner(cases)
        VStack(spacing: DesignTokens.Spacing.sp3) {
            ForEach(Array(cases.enumerated()), id: \.offset) { index, item in
                PanelCardView(
                    panel: item.0, runner: runner, isEditingLayout: index == 0, isSelected: index == 0,
                    onEdit: {}, onDuplicate: {}, onDelete: {},
                    dragGrip: AnyView(Image(systemName: "line.3.horizontal")
                        .foregroundStyle(DesignTokens.Colors.textTertiary))
                )
                .frame(height: 220)
            }
        }
    }
}

private let previewNow = Date()

#Preview("Panel card — visualizations") {
    ScrollView {
        ControlPreviewPair {
            PanelCardPreview(cases: [
                (
                    PanelPreviewData.panel("Average humidity", .stat(StatOptions(unit: "%", decimals: 1))),
                    .loaded(
                        PanelData.make(PanelPreviewData.average, options: .stat(StatOptions(unit: "%", decimals: 1))),
                        updatedAt: previewNow.addingTimeInterval(-12), isTruncated: false
                    )
                ),
                (
                    PanelPreviewData.panel("Rooms", .table),
                    .loaded(
                        PanelData.make(PanelPreviewData.byRoom, options: .table),
                        updatedAt: previewNow.addingTimeInterval(-90), isTruncated: true
                    )
                ),
                (
                    PanelPreviewData.panel("Humidity by room", .bar(BarOptions())),
                    .loaded(
                        PanelData.make(PanelPreviewData.byRoom, options: .bar(BarOptions())),
                        updatedAt: previewNow, isTruncated: false
                    )
                ),
                (
                    PanelPreviewData.panel("Hourly humidity", .line(LineOptions(x: "hour"))),
                    .loaded(
                        PanelData.make(PanelPreviewData.hourly, options: .line(LineOptions(x: "hour"))),
                        updatedAt: previewNow.addingTimeInterval(-3600), isTruncated: false
                    )
                ),
            ])
        }
    }
}

#Preview("Panel card — states") {
    ScrollView {
        ControlPreviewPair {
            PanelCardPreview(cases: [
                (PanelPreviewData.panel("", .stat(StatOptions())), .loading),
                (PanelPreviewData.panel("Idle", .bar(BarOptions())), .idle),
                (
                    PanelPreviewData.panel("Empty", .bar(BarOptions())),
                    .loaded(
                        PanelData(content: .problem(.noRows), rowCount: 0),
                        updatedAt: previewNow,
                        isTruncated: false
                    )
                ),
                (
                    PanelPreviewData.panel("Broken", .table, sql: "SELECT * FORM user_humidity"),
                    .failed(message: "near \"FORM\": syntax error", offset: 9)
                ),
                (PanelPreviewData.panel("Slow", .line(LineOptions())), .timedOut(.seconds(2))),
            ])
        }
    }
}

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

    /// Nine columns like the built-in device events table, enough rows to scroll vertically in a short card.
    static let allEvents: QueryResult = {
        let devices = ["Porch light", "Hall sensor", "Kitchen plug", "Bedroom fan"]
        var rows: [[JSONValue]] = []
        for index in 0 ..< 40 {
            let stamp = StoreTimestamp.string(from: anchor.addingTimeInterval(Double(-index) * 60))
            let device: JSONValue = .string(devices[index % devices.count])
            let id: JSONValue = .number(Double(1000 - index))
            let value: JSONValue = .number(Double(index % 2))
            let fixed: [JSONValue] = [.string("Home"), .string("power")]
            let tail: [JSONValue] = [.string("homekit"), .string("event"), .string("{}"), .string(stamp)]
            rows.append([id, device] + fixed + [value] + tail)
        }
        return QueryResult(
            columns: [
                .init(name: "id", type: .number), .init(name: "device", type: .text), .init(name: "home", type: .text),
                .init(name: "characteristic", type: .text), .init(name: "value", type: .number),
                .init(name: "source", type: .text), .init(name: "kind", type: .text),
                .init(name: "data", type: .json), .init(name: "created_at", type: .datetime),
            ],
            rows: rows, isTruncated: false, duration: .milliseconds(4), tablesRead: ["builtin_device_events"]
        )
    }()

    static func panel(_ title: String, _ options: PanelOptions, sql: String = "SELECT 1") -> Panel {
        Panel(title: title, frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: options, sql: sql)
    }

    /// A runner whose panels never run: each one is set straight to `state`.
    @MainActor
    static func runner(_ states: [(Panel, PanelState)]) -> PanelRunner {
        let runner = PanelRunner(query: { _, _, _ in throw CancellationError() }, signals: nil)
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
                    panel: item.0, runner: runner, isSelected: index == 0,
                    onEdit: {}, onDuplicate: {}, onDelete: {},
                    // The selected card shows its grip (D-125); the grid hides the others' until hovered.
                    dragGrip: index == 0
                        ? AnyView(Image(systemName: "line.3.horizontal")
                            .foregroundStyle(DesignTokens.Colors.textTertiary))
                        : nil
                )
                .frame(height: 220)
            }
        }
    }
}

private let previewNow = Date()

/// One table card at a fixed size, for the top-leading pinning previews (UI pass 2026-11-04).
@MainActor
private struct TableCardPreview: View {
    let title: String
    let result: QueryResult
    let size: CGSize

    var body: some View {
        let panel = PanelPreviewData.panel(title, .table)
        let runner = PanelPreviewData.runner([(
            panel,
            .loaded(
                PanelData.make(result, options: .table), updatedAt: previewNow.addingTimeInterval(-30),
                isTruncated: false
            )
        )])
        PanelCardView(
            panel: panel, runner: runner, isSelected: false,
            onEdit: {}, onDuplicate: {}, onDelete: {}
        )
        .frame(width: size.width, height: size.height)
    }
}

#Preview("Table card — narrow and tall") {
    ControlPreviewPair {
        TableCardPreview(title: "Humidity", result: PanelPreviewData.byRoom, size: CGSize(width: 215, height: 330))
    }
}

#Preview("Table card — wide, nine columns") {
    ScrollView(.horizontal) {
        ControlPreviewPair {
            TableCardPreview(
                title: "All Events", result: PanelPreviewData.allEvents, size: CGSize(width: 1345, height: 330)
            )
        }
    }
}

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

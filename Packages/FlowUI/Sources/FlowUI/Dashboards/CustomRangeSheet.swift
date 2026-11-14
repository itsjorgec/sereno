// CustomRangeSheet — the time range picker's Custom… (D-119, D-121): "Custom time range" in the Data tab's sheet
// chrome (`DataSheetFrame`, `dashboard.customRangeW`), From and To as the app's own `DateTimeField`s on labelled rows,
// a `textTertiary` line saying times are the Mac's, Cancel / Apply; Apply is off unless From is before To, and a
// `danger` line says so. It opens on the custom range in use, else on the range the dashboard shows now. The
// dashboard view keeps Back / Forward down while it is up (`.blocksNavigation(while:)` in `DashboardsView`).

import FlowFormat
import SwiftUI

struct CustomRangeSheet: View {
    let model: DashboardModel
    @State private var from: Date
    @State private var to: Date
    @Environment(\.dismiss) private var dismiss

    /// `ends` overrides the pre-fill (previews and tests); otherwise the dashboard's range at `now`.
    init(model: DashboardModel, now: Date = Date(), ends: (from: Date, to: Date)? = nil) {
        self.model = model
        let (start, end) = ends ?? model.timeRange.interval(now: now)
        _from = State(initialValue: start)
        _to = State(initialValue: end)
    }

    nonisolated static let title = "Custom time range"
    nonisolated static let help = "Times are in the Mac's time zone"
    nonisolated static let orderProblem = "From must be before To"

    /// Apply's gate and value: `nil` unless `from` is before `to`.
    nonisolated static func range(from: Date, to: Date) -> DashboardTimeRange? {
        DashboardTimeRange.custom(between: from, and: to)
    }

    var body: some View {
        let range = Self.range(from: from, to: to)
        #if DEBUG
            let _ = CalendarProbe.sheet(canApply: range != nil) // swiftlint:disable:this redundant_discardable_let
        #endif
        DataSheetFrame(
            title: Self.title, confirmTitle: "Apply", canConfirm: range != nil,
            width: DesignTokens.Metrics.dashboardCustomRangeWidth
        ) {
            if let range {
                model.setTimeRange(range)
            }
            dismiss()
        } content: {
            LabeledRow("From") { DateTimeField(date: $from, accessibilityName: "From") }
            LabeledRow("To") { DateTimeField(date: $to, accessibilityName: "To") }
            Text(Self.help)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            if range == nil {
                FieldMessageText(text: Self.orderProblem)
            }
        }
        .background(DesignTokens.Colors.surface)
        .presentationSizing(.fitted)
    }
}

#Preview("Custom time range") {
    let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
    ControlPreviewPair {
        CustomRangeSheet(model: model)
    }
    .task { await model.load() }
}

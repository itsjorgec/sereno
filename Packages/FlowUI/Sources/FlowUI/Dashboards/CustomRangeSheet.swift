// CustomRangeSheet — the time range picker's Custom… (D-119): From and To date-and-time pickers in the Data tab's
// sheet chrome (`DataSheetFrame`, `sheet.w`), Cancel / Apply; Apply is off unless From is before To. It opens on
// the custom range in use, else on the range the dashboard shows now.

import FlowFormat
import SwiftUI

struct CustomRangeSheet: View {
    let model: DashboardModel
    @State private var from: Date
    @State private var to: Date
    @Environment(\.dismiss) private var dismiss

    init(model: DashboardModel, now: Date = Date()) {
        self.model = model
        let (start, end) = model.timeRange.interval(now: now)
        _from = State(initialValue: start)
        _to = State(initialValue: end)
    }

    /// Apply's gate and value: `nil` unless `from` is before `to`.
    nonisolated static func range(from: Date, to: Date) -> DashboardTimeRange? {
        DashboardTimeRange.custom(between: from, and: to)
    }

    var body: some View {
        let range = Self.range(from: from, to: to)
        DataSheetFrame(title: "Custom time range", confirmTitle: "Apply", canConfirm: range != nil) {
            if let range {
                model.setTimeRange(range)
            }
            dismiss()
        } content: {
            LabeledRow("From") {
                DatePicker("From", selection: $from, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            LabeledRow("To") {
                DatePicker("To", selection: $to, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            if range == nil {
                FieldMessageText(text: "From must be before To.")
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

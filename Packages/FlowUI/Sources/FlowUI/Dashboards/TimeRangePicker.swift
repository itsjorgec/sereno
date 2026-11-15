// TimeRangePicker — the open dashboard's time range popup (D-119), left of "Add panel" in `DashboardToolbar`:
// Last 15 min · Last 30 min · Last 1h · Last 24h · Last 7d · Last 30d · Last 60d · Last 90d, then Custom…,
// which opens `CustomRangeSheet`. A custom range in use shows as its own checked row with its two ends. Picking
// saves the dashboard at once and re-runs every panel (`DashboardModel.setTimeRange`).

import FlowFormat
import SwiftUI

/// What a picker row stands for.
enum TimeRangeChoice: Hashable, Sendable {
    case preset(DashboardTimeRange.Preset)
    /// The custom range in use (shown only while one is).
    case custom
}

struct TimeRangePicker: View {
    let model: DashboardModel

    var body: some View {
        let current = model.timeRange
        PopupButton(
            selection: Binding(
                get: { Self.choice(for: current) },
                set: { choice in
                    if case let .preset(preset)? = choice {
                        model.setTimeRange(.preset(preset))
                    }
                }
            ),
            items: Self.items(for: current),
            actions: [PopupAction(Self.customTitle) { model.isEditingCustomRange = true }],
            accessibilityLabel: "Time range",
            density: DashboardToolbar.controlDensity
        )
        .fixedSize()
        .disabled(model.document == nil)
        .help(Self.help)
    }

    nonisolated static let customTitle = "Custom…"
    nonisolated static let help = "The time range of the panels whose SQL uses :from and :to"

    /// The checked row for `range`.
    nonisolated static func choice(for range: DashboardTimeRange) -> TimeRangeChoice {
        switch range {
        case let .preset(preset): .preset(preset)
        case .custom: .custom
        }
    }

    /// The presets in D-119 order, then the custom range in use, if any (Custom… itself is an action row).
    nonisolated static func items(
        for current: DashboardTimeRange, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [PopupItem<TimeRangeChoice>] {
        var items = DashboardTimeRange.Preset.allCases.map { PopupItem(TimeRangeChoice.preset($0), title: $0.title) }
        if case .custom = current {
            items.append(PopupItem(.custom, title: current.title(locale: locale, timeZone: timeZone)))
        }
        return items
    }
}

#Preview("Time range picker") {
    let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
    ControlPreviewPair {
        TimeRangePicker(model: model)
    }
    .task { await model.load() }
}

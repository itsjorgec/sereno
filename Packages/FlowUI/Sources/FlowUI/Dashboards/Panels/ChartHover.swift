// ChartHover — the hover callout of line and bar panels (D-120): the x (a date-time in the Mac's locale and zone,
// else the number or text) on the first line, then one row per shown series (swatch, name, value formatted like the
// axis), sorted by value descending when there are several. `ChartCallout` is the pure content, tested by swift
// test; `ChartCalloutView` draws it (`surfaceRaised`, `r.control`, `border` hairline, the popover shadow).

import SwiftUI

struct ChartCallout: Equatable {
    struct Row: Equatable, Identifiable {
        /// The series slot for a line, the bar's point id for a bar.
        var id: Int
        /// The palette slot (``PanelPalette/color(for:)``).
        var colorIndex: Int
        var name: String
        var value: Double
        var valueText: String
    }

    /// Which side of the guide the callout sits on.
    enum Side: Equatable {
        case leading
        case trailing
    }

    var title: String
    var rows: [Row]

    /// Right of the guide while the pointer is in the plot's left half, left of it in the right half, so the
    /// callout does not run off the plot's trailing edge (it is also kept inside the plot, `fit(to: .plot)`).
    static func side(forX x: CGFloat, plotWidth: CGFloat) -> Side {
        x > plotWidth / 2 ? .leading : .trailing
    }

    /// The callout's leading x: `spacing` right of the guide on the trailing side, `spacing` left of it on the
    /// leading side, then moved inside `plot` when it would cross an edge (a callout wider than the plot starts at
    /// its leading edge), as Swift Charts' `fit(to: .plot)` placed it.
    static func calloutX(guideX: CGFloat, width: CGFloat, side: Side, spacing: CGFloat, plot: CGRect) -> CGFloat {
        let x = side == .trailing ? guideX + spacing : guideX - spacing - width
        return max(plot.minX, min(x, plot.maxX - width))
    }

    /// Places its one subview (the callout) at its ideal size beside the guide and at the plot's top
    /// (``calloutX(guideX:width:side:spacing:plot:)``).
    struct Placement: Layout {
        var guideX: CGFloat
        var side: Side
        var plot: CGRect
        var spacing: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
            for subview in subviews {
                let size = subview.sizeThatFits(.unspecified)
                let x = ChartCallout.calloutX(
                    guideX: guideX,
                    width: size.width,
                    side: side,
                    spacing: spacing,
                    plot: plot
                )
                subview.place(
                    at: CGPoint(x: bounds.minX + x, y: bounds.minY + plot.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
            }
        }
    }

    /// The callout at `line`'s hover entry `entry`, leaving out hidden series and series without a point there;
    /// `nil` when nothing is left.
    static func line(
        _ line: PanelData.Line, entry: Int, hidden: Set<String> = [], locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> ChartCallout? {
        let entries = line.hoverIndex.entries
        guard entries.indices.contains(entry) else { return nil }
        let values = entries[entry].values
        let rows = line.series.enumerated().compactMap { slot, series -> Row? in
            guard !hidden.contains(series.name), values.indices.contains(slot), let value = values[slot] else {
                return nil
            }
            return Row(
                id: slot, colorIndex: slot, name: series.name, value: value,
                valueText: PanelData.format(value, decimals: nil, locale: locale)
            )
        }
        guard !rows.isEmpty else { return nil }
        return ChartCallout(
            title: xText(entries[entry].x, locale: locale, timeZone: timeZone), rows: sorted(rows)
        )
    }

    /// The callout over `bar`'s `category`: one row per shown bar there.
    static func bar(
        _ bar: PanelData.Bar, category: String, hidden: Set<String> = [], locale: Locale = .autoupdatingCurrent
    ) -> ChartCallout? {
        let rows = bar.hoverIndex.points(in: category).compactMap { offset -> Row? in
            let point = bar.points[offset]
            guard !hidden.contains(point.series) else { return nil }
            let name = bar.seriesColumn == nil ? bar.valueColumn : point.series
            return Row(
                id: point.id, colorIndex: bar.series.firstIndex(of: point.series) ?? 0, name: name,
                value: point.value, valueText: PanelData.format(point.value, decimals: nil, locale: locale)
            )
        }
        guard !rows.isEmpty else { return nil }
        return ChartCallout(title: category, rows: sorted(rows))
    }

    /// "Nov 12, 2026, 3:40 PM" for a date (the Mac's locale and zone), a number as the axis formats it, text as is.
    static func xText(
        _ x: PanelData.XValue, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        switch x {
        case let .date(date):
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year().hour().minute()
            style.locale = locale
            style.timeZone = timeZone
            return date.formatted(style)
        case let .number(number):
            return PanelData.format(number, decimals: nil, locale: locale)
        case let .text(text):
            return text
        }
    }

    /// Highest value first when there are several rows; equal values keep series order.
    private static func sorted(_ rows: [Row]) -> [Row] {
        guard rows.count > 1 else { return rows }
        return rows.enumerated()
            .sorted {
                $0.element.value == $1.element.value ? $0.offset < $1.offset : $0.element.value > $1.element.value
            }
            .map(\.element)
    }
}

/// The hovered entry of a line chart and the callout's side: the chart's hover state.
@MainActor
@Observable
final class LineHoverModel {
    var entry: Int?
    var side: ChartCallout.Side = .trailing
}

struct ChartCalloutView: View {
    let callout: ChartCallout

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(callout.title)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightMedium
                ))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
            ForEach(callout.rows) { row in
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    ChartSwatch(colorIndex: row.colorIndex, isDimmed: false)
                    Text(row.name)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: DesignTokens.Spacing.sp2)
                    Text(row.valueText)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .monospacedDigit()
                }
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        }
        .tokenShadow(.popover)
        .fixedSize()
        .accessibilityHidden(true)
    }
}

/// A series' colour dot (legend and callout), `chartSwatch` across; dimmed for a hidden series.
struct ChartSwatch: View {
    let colorIndex: Int
    let isDimmed: Bool

    var body: some View {
        Circle()
            .fill(PanelPalette.color(for: colorIndex))
            .frame(width: DesignTokens.Metrics.chartSwatch, height: DesignTokens.Metrics.chartSwatch)
            .opacity(isDimmed ? DesignTokens.Metrics.chartHiddenSeriesOpacity : 1)
    }
}

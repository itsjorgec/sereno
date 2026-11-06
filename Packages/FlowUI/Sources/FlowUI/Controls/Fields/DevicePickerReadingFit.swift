// DevicePickerReadingFit — a picker row's readings line: whole readings only, as many as fit, then "+N" (D-81, D-88),
// the same choice the Devices table makes with `ViewThatFits` over `ReadingFitPlan.candidates`, but measured once.
// `ViewThatFits` builds a full line for every candidate count (n + 1 lines, n(n+1)/2 readings for n readings) and
// lays them out widest first until one fits, each time a row is created; while the wheel scrolls a lazy list that is
// every row coming into view. Here each reading and each possible "+N" is built once, measured once (the layout's
// cache), and `ReadingFitLayout` picks the count from the widths with the same rule. The pure rule is
// `DevicePickerReadingFit.visibleCount`, tested directly. The Devices table keeps its own view (unchanged).

import DeviceKit
import SwiftUI

enum DevicePickerReadingFit {
    /// The width of the line showing the first `visible` readings and, when some are folded, the "+N" item for that
    /// count: the items' widths plus `spacing` between neighbours (an `HStack` under `.fixedSize()`).
    static func width(
        visible: Int, readingWidths: [CGFloat], overflowWidths: [Int: CGFloat], spacing: CGFloat
    ) -> CGFloat {
        var widths = Array(readingWidths.prefix(visible))
        if let overflow = overflowWidths[visible] {
            widths.append(overflow)
        }
        guard !widths.isEmpty else { return 0 }
        return widths.reduce(0, +) + spacing * CGFloat(widths.count - 1)
    }

    /// How many readings show in `available` points: the most, trying every count from all to none (the order of
    /// `ReadingFitPlan.candidates`), whose line fits; none when even that does not fit (`ViewThatFits` then shows
    /// its last candidate too).
    static func visibleCount(
        readingWidths: [CGFloat], overflowWidths: [Int: CGFloat], spacing: CGFloat, available: CGFloat
    ) -> Int {
        for visible in (0 ... readingWidths.count).reversed() {
            let needed = width(
                visible: visible, readingWidths: readingWidths, overflowWidths: overflowWidths, spacing: spacing
            )
            if needed <= available {
                return visible
            }
        }
        return 0
    }

    /// The "+N" item for each count that folds something, keyed by that count.
    static func overflows(for cell: DeviceReadingCell) -> [(visible: Int, overflow: ReadingFitPlan.Overflow)] {
        ReadingFitPlan.candidates(for: cell).reversed().compactMap { visible in
            ReadingFitPlan.plan(cell, visible: visible).overflow.map { (visible, $0) }
        }
    }
}

/// What a subview of `ReadingFitLayout` is.
enum ReadingFitRole: Hashable, Sendable {
    /// The reading at this index.
    case reading(Int)
    /// The "+N" item shown when this many readings show.
    case overflow(Int)
}

private struct ReadingFitRoleKey: LayoutValueKey {
    static let defaultValue: ReadingFitRole? = nil
}

private extension View {
    func readingFitRole(_ role: ReadingFitRole) -> some View {
        layoutValue(key: ReadingFitRoleKey.self, value: role)
    }
}

/// Lays out the readings that fit and the matching "+N" in one row; the others are placed past the trailing edge of
/// the proposed width, where the line's clip hides them.
struct ReadingFitLayout: Layout {
    let spacing: CGFloat

    struct Cache {
        var sizes: [CGSize]
        var roles: [ReadingFitRole?]
        var readingWidths: [CGFloat]
        var overflowWidths: [Int: CGFloat]
    }

    func makeCache(subviews: Subviews) -> Cache {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let roles = subviews.map { $0[ReadingFitRoleKey.self] }
        var readings: [Int: CGFloat] = [:]
        var overflows: [Int: CGFloat] = [:]
        for (role, size) in zip(roles, sizes) {
            switch role {
            case let .reading(index): readings[index] = size.width
            case let .overflow(visible): overflows[visible] = size.width
            case nil: break
            }
        }
        let widths = (0 ..< readings.count).map { readings[$0] ?? 0 }
        return Cache(sizes: sizes, roles: roles, readingWidths: widths, overflowWidths: overflows)
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    private func visible(in width: CGFloat?, cache: Cache) -> Int {
        DevicePickerReadingFit.visibleCount(
            readingWidths: cache.readingWidths, overflowWidths: cache.overflowWidths, spacing: spacing,
            available: width ?? .infinity
        )
    }

    private func isShown(_ role: ReadingFitRole?, visible: Int) -> Bool {
        switch role {
        case let .reading(index): index < visible
        case let .overflow(count): count == visible
        case nil: false
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache: inout Cache) -> CGSize {
        let visible = visible(in: proposal.width, cache: cache)
        let width = DevicePickerReadingFit.width(
            visible: visible, readingWidths: cache.readingWidths, overflowWidths: cache.overflowWidths,
            spacing: spacing
        )
        let height = zip(cache.roles, cache.sizes)
            .filter { isShown($0.0, visible: visible) }
            .map(\.1.height)
            .max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let visible = visible(in: proposal.width ?? bounds.width, cache: cache)
        // Shown items in order: readings by index, then the "+N".
        let order = subviews.indices.sorted { lhs, rhs in
            Self.rank(cache.roles[lhs]) < Self.rank(cache.roles[rhs])
        }
        var x = bounds.minX
        let hiddenX = bounds.minX + max(bounds.width, proposal.width ?? 0) + spacing
        for index in order {
            let size = cache.sizes[index]
            if isShown(cache.roles[index], visible: visible) {
                subviews[index].place(
                    at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            } else {
                subviews[index].place(
                    at: CGPoint(x: hiddenX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size)
                )
            }
        }
    }

    private static func rank(_ role: ReadingFitRole?) -> Int {
        switch role {
        case let .reading(index): index
        case .overflow: Int.max - 1
        case nil: Int.max
        }
    }
}

/// A picker row's readings line: the Devices table's readings (`ReadingView`, `ReadingFitPlan`), whole ones only,
/// as many as fit, then "+N"; some in quieter text.
struct PickerReadingLine: View {
    let cell: DeviceReadingCell
    let dimmed: Set<String>

    var body: some View {
        Group {
            if cell.isEmpty {
                Text("Reports nothing yet")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            } else {
                ReadingFitLayout(spacing: DesignTokens.Spacing.sp3) {
                    ForEach(Array(cell.readings.enumerated()), id: \.element.id) { index, reading in
                        ReadingView(reading: reading, dimmed: dimmed.contains(reading.id))
                            .readingFitRole(.reading(index))
                    }
                    ForEach(DevicePickerReadingFit.overflows(for: cell), id: \.visible) { item in
                        overflowView(item.overflow)
                            .readingFitRole(.overflow(item.visible))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityHidden(true)
    }

    private func overflowView(_ overflow: ReadingFitPlan.Overflow) -> some View {
        Group {
            if overflow.isOtherOnly {
                Text(overflow.label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                Chip(overflow.label)
            }
        }
        .fixedSize()
        .help(cell.tooltip)
    }
}

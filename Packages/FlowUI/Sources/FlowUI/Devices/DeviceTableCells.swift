// DeviceTableCells — the rows and cells of the Devices table: `DeviceTableRow` (the row value `SectionGrid` compares,
// one device), the Name cell (type glyph, then name, D-80), the Last seen cell (D-82, live through
// `LiveLastSeenCell`) and the cells of the closing "Other accessories" group's header (D-84). Every cell switches to
// `textOnAccent` in a selected row (`\.sectionGridRowIsSelected`).

import DeviceKit
import SwiftUI

/// One row of the Devices table: a device as last reported. `SectionGrid` skips a row while its value is equal, so a
/// reading, a reachability change or a rename of one device redraws that row only. What every row shares (the lead
/// capability, the narrow layout) is the grid's `context`; the clock is read by `LiveLastSeenCell` alone.
struct DeviceTableRow: Identifiable, Equatable {
    let device: Device

    init(_ device: Device) {
        self.device = device
    }

    var id: DeviceID {
        device.id
    }

    /// The table's body rows and the closing group's rows, in the listing's order (D-84).
    static func rows(_ groups: (main: [Device], other: [Device])) -> (main: [DeviceTableRow], other: [DeviceTableRow]) {
        (groups.main.map(DeviceTableRow.init), groups.other.map(DeviceTableRow.init))
    }
}

/// What every Devices row depends on besides its device: the grid's `context`, so a change redraws the visible rows.
struct DeviceTableContext: Hashable {
    /// The capability the Controls and Readings cells lead with (D-104).
    var lead: Capability?
    /// The narrow layout (D-82): no Type column, the short Last seen, the type spoken with the name.
    var isNarrow: Bool
}

/// The header row of the closing group (D-84): "Other accessories" and its count in the Name column (after the grid's
/// disclosure chevron), the reason in the Readings column.
enum OtherAccessoriesHeader {
    static let title = "Other accessories"
    static let hint = "HomeKit lists these, but they report nothing Sereno has a standard capability for. "
        + "A Flow can still start when one changes."

    struct Name: View {
        let count: Int
        @Environment(\.sectionGridRowIsSelected) private var isSelected

        var body: some View {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(OtherAccessoriesHeader.title)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textPrimary)
                Text("\(count)")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .help(OtherAccessoriesHeader.hint)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(OtherAccessoriesHeader.title), \(count)")
        }
    }

    struct Hint: View {
        @Environment(\.sectionGridRowIsSelected) private var isSelected

        var body: some View {
            Text(OtherAccessoriesHeader.hint)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                .lineLimit(1)
                .help(OtherAccessoriesHeader.hint)
        }
    }
}

/// The Last seen cell (D-82): the relative time; an unreachable device shows a warning glyph and
/// "Unreachable · 2 d ago" in `danger`. Reachability is never a bare dot.
struct LastSeenCell: View {
    let device: Device
    let now: Date
    var short = false
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        let text = DeviceValueFormatter.lastSeen(of: device, now: now, short: short)
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if !device.reachable {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(DesignTokens.Typography.subtitle)
                    .accessibilityHidden(true)
            }
            Text(text).lineLimit(1)
        }
        .font(DesignTokens.Typography.body)
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(device.reachable ? "Reachable, last seen \(text)" : text)
    }

    private var color: Color {
        if isSelected {
            return DesignTokens.Colors.textOnAccent
        }
        return device.reachable ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.danger
    }
}

/// The Last seen cell in the table: it reads the model's clock in its own body, so the 30 s tick redraws these cells
/// and no row (`SectionGrid` rows are skipped while their device is unchanged).
struct LiveLastSeenCell: View {
    let device: Device
    let devices: DevicesModel
    let short: Bool

    var body: some View {
        #if DEBUG
            let _ = DevicesTableProbe.lastSeen() // swiftlint:disable:this redundant_discardable_let
        #endif
        LastSeenCell(device: device, now: devices.now, short: short)
    }
}

/// The Name cell: the type's glyph (named in the tooltip), then the device's name (D-80). While the Type column is
/// gone (narrow, D-82) the glyph speaks the type, so the row's spoken label still has it.
struct NameCell: View {
    let device: Device
    var speaksType = false
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: DeviceLabels.symbol(for: device.type))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp4)
                .help(DeviceLabels.typeName(device.type))
                .accessibilityHidden(true)
            Text(device.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(speaksType ? "\(device.name), \(DeviceLabels.typeName(device.type))" : device.name)
    }
}

#if DEBUG
    /// Counts `LiveLastSeenCell` bodies for `DevicesTableHostedTests` (the clock tick's cost). Debug builds only.
    @MainActor
    enum DevicesTableProbe {
        static var lastSeenCells = 0

        static func reset() {
            lastSeenCells = 0
        }

        static func lastSeen() -> Bool {
            lastSeenCells += 1
            return true
        }
    }
#endif

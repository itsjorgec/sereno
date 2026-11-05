// DeviceTableCells — the rows and cells of the Devices table: `DeviceRow` (a device, or the header of the closing
// "Other accessories" group, D-84), the Name cell (type glyph, then name, D-80), the Last seen cell (D-82) and the
// group's header cells.

import DeviceKit
import SwiftUI

/// A row's identity: a device, or the "Other accessories" group header (D-84).
enum DeviceRowID: Hashable {
    case device(DeviceID)
    case otherAccessories
}

/// One table row. `Table` only reports which column header was clicked; `DeviceTableListing` does the sorting, so
/// the Controls and Readings keys are column markers, not values.
struct DeviceRow: Identifiable, Hashable {
    enum Kind: Hashable {
        case device(Device)
        /// The header of the closing group, with its device count.
        case otherAccessories(count: Int)
    }

    let kind: Kind

    init(_ device: Device) {
        kind = .device(device)
    }

    init(otherAccessories count: Int) {
        kind = .otherAccessories(count: count)
    }

    var device: Device? {
        if case let .device(device) = kind {
            return device
        }
        return nil
    }

    var id: DeviceRowID {
        device.map { .device($0.id) } ?? .otherAccessories
    }

    var name: String {
        device?.name ?? OtherAccessoriesHeader.title
    }

    var room: String {
        device.map(DeviceTableListing.roomName) ?? ""
    }

    var typeName: String {
        device.map { DeviceLabels.typeName($0.type) } ?? ""
    }

    var controlsKey: Int {
        0
    }

    var readingsKey: Int {
        0
    }

    var seenKey: Double {
        device?.lastSeen?.timeIntervalSince1970 ?? 0
    }
}

/// The header row of the closing group (D-84): "Other accessories" and its count in the Name column, the reason in
/// the Readings column. The disclosure triangle before it is the table's own.
enum OtherAccessoriesHeader {
    static let title = "Other accessories"
    static let hint = "HomeKit lists these, but they report nothing Sereno has a standard capability for. "
        + "A Flow can still start when one changes."

    struct Name: View {
        let count: Int

        var body: some View {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(OtherAccessoriesHeader.title)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text("\(count)")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .help(OtherAccessoriesHeader.hint)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(OtherAccessoriesHeader.title), \(count)")
        }
    }

    struct Hint: View {
        var body: some View {
            Text(OtherAccessoriesHeader.hint)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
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
        .foregroundStyle(device.reachable ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.danger)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(device.reachable ? "Reachable, last seen \(text)" : text)
    }
}

/// The Name cell: the type's glyph (named in the tooltip), then the device's name (D-80).
struct NameCell: View {
    let device: Device

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: DeviceLabels.symbol(for: device.type))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp4)
                .help(DeviceLabels.typeName(device.type))
                .accessibilityHidden(true)
            Text(device.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
        }
    }
}

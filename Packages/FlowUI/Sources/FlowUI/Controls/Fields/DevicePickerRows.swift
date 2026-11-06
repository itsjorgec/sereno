// DevicePickerRows — the device picker's rows as small views of their own, so a highlight change or a live reading
// redraws only the rows it touches (2026-11-05): each row reads its own hot flag (`PickerHotFlag`) and its own live
// device (`DevicePickerLiveDevice`); what the list passes in (the row, selected or not, the mode) is compared with
// `Equatable`, so a redraw of the list skips every row whose inputs did not change. `DevicePickerRowModel` is the
// pure part of a row (readings line, quieter readings, spoken label), computed once per row redraw.

import DeviceKit
import SwiftUI

/// One device row's content, from the listing's row and the device's live values.
struct DevicePickerRowModel: Equatable {
    /// The listing's row with the live device in it.
    let row: DevicePickerRow
    let cell: DeviceReadingCell
    let dimmed: Set<String>
    let spoken: String

    static func make(row: DevicePickerRow, device: Device, mode: DevicePickerMode, now: Date) -> Self {
        var row = row
        row.device = device
        let cell = cell(row)
        return Self(
            row: row, cell: cell, dimmed: dimmed(row, cell: cell, mode: mode),
            spoken: spoken(row, cell: cell, now: now)
        )
    }

    /// Controls then Readings in one line (whole readings, then "+N"); a capability the search named leads.
    static func cell(_ row: DevicePickerRow) -> DeviceReadingCell {
        let controls = DeviceReadings.controls(of: row.device)
        let readings = DeviceReadings.readings(of: row.device)
        var all = controls.readings + readings.readings
        if let lead = row.lead, let index = all.firstIndex(where: { $0.capability == lead }) {
            all.insert(all.remove(at: index), at: 0)
        }
        return DeviceReadingCell(readings: all, unnamedOthers: readings.unnamedOthers)
    }

    /// The readings shown in quieter text: all of them on an unreachable or dimmed device (last known values),
    /// the read-only ones in a Device Action (only Controls can be set there).
    static func dimmed(_ row: DevicePickerRow, cell: DeviceReadingCell, mode: DevicePickerMode) -> Set<String> {
        if !row.device.reachable || !row.isChoosable {
            return Set(cell.readings.map(\.id))
        }
        guard mode == .action else { return [] }
        return Set(cell.readings.filter { !$0.capability.isWritable }.map(\.id))
    }

    /// What VoiceOver reads: "Back Door, Lock, Kitchen. Lock Secured, Battery 28%. Reachable."
    static func spoken(_ row: DevicePickerRow, cell: DeviceReadingCell, now: Date) -> String {
        let device = row.device
        let head = [device.name, DeviceLabels.typeName(device.type), device.room].compactMap(\.self)
            .joined(separator: ", ")
        let readings = (cell.readings.map(\.label) + cell.unnamedOthers).joined(separator: ", ")
        var parts = [head]
        if !readings.isEmpty {
            parts.append(readings)
        }
        parts.append(device.reachable ? "Reachable" : DeviceValueFormatter.lastSeen(of: device, now: now))
        if let reason = row.reason {
            parts.append(reason)
        }
        return parts.joined(separator: ". ") + "."
    }
}

/// The hover fill and the keyboard ring of a picker row.
struct PickerRowChrome: ViewModifier {
    let isSelected: Bool
    let isHot: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(fill)
            .overlay {
                if isHot {
                    Rectangle().strokeBorder(DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.hairline)
                }
            }
    }

    private var fill: Color {
        if isHot {
            return DesignTokens.Colors.surfaceHover
        }
        return isSelected ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear
    }
}

/// One device row as a button. Its own body reads the hot flag and the live device.
struct DevicePickerDeviceRow: View, Equatable {
    let row: DevicePickerRow
    let live: DevicePickerLiveDevice
    let hot: PickerHotFlag
    let mode: DevicePickerMode
    let isSelected: Bool
    let choose: () -> Void
    /// The pointer is over the row, at this global location (``DevicePickerModel/hover(_:at:)``).
    let hover: (CGPoint) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.live === rhs.live && lhs.hot === rhs.hot && lhs.mode == rhs.mode
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        let model = DevicePickerRowModel.make(row: row, device: live.device, mode: mode, now: Date())
        let isHot = hot.isHot
        Button(action: choose) {
            DevicePickerRowView(model: model, mode: mode, isSelected: isSelected)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .frame(height: DesignTokens.Metrics.DevicePicker.rowTall)
                .modifier(PickerRowChrome(isSelected: isSelected, isHot: isHot))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.isChoosable)
        .onContinuousHover(coordinateSpace: .global) { phase in
            if case let .active(location) = phase, row.isChoosable {
                hover(location)
            }
        }
        .pickerRowAccessibility(label: model.spoken, isSelected: isSelected, isChoosable: row.isChoosable) {
            choose()
        }
    }
}

/// The "Any device" row.
struct DevicePickerAnyRow: View, Equatable {
    let hot: PickerHotFlag
    let isSelected: Bool
    let choose: () -> Void
    /// The pointer is over the row, at this global location (``DevicePickerModel/hover(_:at:)``).
    let hover: (CGPoint) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hot === rhs.hot && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        let isHot = hot.isHot
        Button(action: choose) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PickerCheckmark(isSelected: isSelected)
                Image(systemName: DeviceFieldDisplay.anyGlyph)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: DesignTokens.Metrics.DevicePicker.glyphColumn)
                Text(AnyDeviceChoice.title)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(DeviceFieldText.anyRowDetail)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .modifier(PickerRowChrome(isSelected: isSelected, isHot: isHot))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover(coordinateSpace: .global) { phase in
            if case let .active(location) = phase {
                hover(location)
            }
        }
        .accessibilityLabel("\(AnyDeviceChoice.title), \(DeviceFieldText.anyRowDetail)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The "Other accessories (N)" header: a disclosure button, and a keyboard target (→ opens, ← closes).
struct DevicePickerOtherHeader: View, Equatable {
    let section: DevicePickerSection
    let hot: PickerHotFlag
    let toggle: () -> Void
    /// The pointer is over the row, at this global location (``DevicePickerModel/hover(_:at:)``).
    let hover: (CGPoint) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.section == rhs.section && lhs.hot === rhs.hot
    }

    var body: some View {
        let isHot = hot.isHot
        Button(action: toggle) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: section.isOpen ? "chevron.down" : "chevron.right")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsXS, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .frame(width: DesignTokens.Metrics.DevicePicker.glyphColumn)
                Text(section.title.uppercased())
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold
                    ))
                Text("\(section.count)")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                if let help = section.help {
                    Text(help)
                        .font(DesignTokens.Typography.subtitle)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .background(DesignTokens.Colors.surfaceRaised)
            .modifier(PickerRowChrome(isSelected: false, isHot: isHot))
            .overlay(alignment: .top) {
                DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover(coordinateSpace: .global) { phase in
            if case let .active(location) = phase {
                hover(location)
            }
        }
        .accessibilityLabel("\(section.title), \(section.count)")
        .accessibilityValue(section.isOpen ? "Expanded" : "Collapsed")
        .accessibilityHint(section.help ?? "")
    }
}

/// One device row: tick, type glyph, the name line (name, type on a clash, room in Suggested, then unreachable or
/// "Nothing to set" on the right), then the readings line.
struct DevicePickerRowView: View {
    let model: DevicePickerRowModel
    let mode: DevicePickerMode
    let isSelected: Bool

    private var row: DevicePickerRow {
        model.row
    }

    private var device: Device {
        model.row.device
    }

    private var isDim: Bool {
        !row.isChoosable
    }

    var body: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
            PickerCheckmark(isSelected: isSelected)
            Image(systemName: DeviceLabels.symbol(for: device.type))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isDim ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Metrics.DevicePicker.glyphColumn)
                .help(DeviceLabels.typeName(device.type))
            VStack(alignment: .leading, spacing: 0) {
                nameLine
                PickerReadingLine(cell: model.cell, dimmed: model.dimmed)
            }
        }
    }

    private var nameLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
            Text(device.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isDim || DeviceTableListing.isOtherAccessory(device)
                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            if row.showsType {
                Text(DeviceLabels.typeName(device.type))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
            if row.showsRoom, let room = device.room {
                Text(room)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DesignTokens.Spacing.sp1)
            trailing
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if !device.reachable {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: DeviceFieldDisplay.warningGlyph)
                Text(DeviceValueFormatter.lastSeen(of: device, now: Date(), short: true))
            }
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.danger)
            .lineLimit(1)
            .fixedSize()
        } else if let reason = row.reason {
            Text(reason)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// See ``DevicePickerRowModel/cell(_:)``.
    static func cell(_ row: DevicePickerRow) -> DeviceReadingCell {
        DevicePickerRowModel.cell(row)
    }

    /// See ``DevicePickerRowModel/dimmed(_:cell:mode:)``.
    static func dimmedReadings(_ row: DevicePickerRow, mode: DevicePickerMode) -> Set<String> {
        DevicePickerRowModel.dimmed(row, cell: cell(row), mode: mode)
    }

    /// See ``DevicePickerRowModel/spoken(_:cell:now:)``.
    static func spoken(_ row: DevicePickerRow, mode _: DevicePickerMode) -> String {
        DevicePickerRowModel.spoken(row, cell: cell(row), now: Date())
    }
}

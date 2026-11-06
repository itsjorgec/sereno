// DevicePickerPopover — the device picker opened from the Device field (D-88, mockup 06 "The device picker", rows
// with readings): a 360 pt popover with the search field focused, "Any device" first where the step allows it, a
// Suggested group for an import's open device (D-94), rooms as headings, one two-line row per device (name, then its
// readings: whole ones only, then "+N"), unreachable as the warning glyph and the word, "Other accessories (N)" last
// and closed unless opened or matched (D-84). In a Device Action a device with nothing to set is dimmed, says so and
// cannot be chosen. Keyboard per `DevicePickerKeys`. Read-only: nothing here writes to a device.

import DeviceKit
import SwiftUI

struct DevicePickerPopover: View {
    @Binding var selection: [String]
    /// The Home's devices as the form knows them; the feed's live copy wins while it has one.
    let devices: [Device]
    let feed: InspectorDeviceFeed?
    let mode: DevicePickerMode
    let allowsAny: Bool
    let allowsMultiple: Bool
    let suggest: Capability?
    /// The Home has answered (HomeKit connected, an empty Home, or access denied), so an empty list is the Home's,
    /// not "Loading devices…" (D-94).
    var homeLoaded = false
    let dismiss: () -> Void

    @State private var query = ""
    @State private var otherExpanded = false
    @State private var highlight: String?
    @State private var searchFocused = true
    @Environment(\.colorScheme) private var colorScheme

    private typealias Size = DesignTokens.Metrics.DevicePicker

    private var home: [Device] {
        if let feed, !feed.devices.isEmpty {
            return feed.devices
        }
        return devices
    }

    private var listing: DevicePickerListing {
        DeviceListing.picker(
            devices: home, query: query, mode: mode, allowsAny: allowsAny, suggest: suggestion,
            otherExpanded: otherExpanded, homeLoaded: homeLoaded
        )
    }

    /// The Suggested group is for an import's open device only (D-94).
    private var suggestion: Capability? {
        selection.contains { UnmappedRef.ref(in: $0) != nil } ? suggest : nil
    }

    var body: some View {
        let listing = listing
        VStack(spacing: 0) {
            searchStrip(listing)
            DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            if let empty = listing.empty {
                emptyView(empty)
                    .frame(height: Self.emptyHeight, alignment: .topLeading)
            } else {
                list(listing)
                    .frame(height: Self.listHeight(listing))
            }
            DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            footer(listing)
        }
        .frame(width: Size.width)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { dismiss() }
        .submitAction(nil)
        .onAppear {
            feed?.watch()
            highlight = DevicePickerKeys.initial(listing, selection: selection)
        }
        .onDisappear { feed?.unwatch() }
        .onChange(of: listing) { _, next in
            highlight = DevicePickerKeys.keep(highlight, in: next)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Devices")
    }

    // MARK: - Layout

    /// The list's height from its content (a hosted popover's `ScrollView` needs an explicit one), capped so the
    /// popover is at most `devicePickerHeight`.
    static func listHeight(_ listing: DevicePickerListing) -> CGFloat {
        let row = DesignTokens.Metrics.rowHeight
        var height: CGFloat = listing.showsAny ? row : 0
        for section in listing.sections {
            height += row
            if section.isOpen {
                height += CGFloat(section.rows.count) * Size.rowTall
            }
        }
        let cap = Size.height - Size.searchHeight - Size.footerHeight - 2 * DesignTokens.Metrics.hairline
        return min(cap, height + DesignTokens.Spacing.sp1)
    }

    static let emptyHeight = Size.rowTall * 2

    // MARK: - Search

    private var queryBinding: Binding<String> {
        Binding(
            get: { query },
            set: { new in
                if DevicePickerKeys.isTickPress(old: query, new: new, allowsMultiple: allowsMultiple) {
                    selection = DevicePickerKeys.tick(highlight, in: listing, selection: selection)
                } else {
                    query = new
                }
            }
        )
    }

    private func searchStrip(_ listing: DevicePickerListing) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            EscapeAwareTextField(
                placeholder: "Search by name, room or capability",
                text: queryBinding,
                accessibilityName: "Search devices",
                focused: $searchFocused,
                focusOnAppear: true,
                onEscape: dismiss,
                onMove: { delta in highlight = DevicePickerKeys.move(highlight, by: delta, in: listing) },
                onSubmit: submit
            )
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: Size.searchHeight)
    }

    private func submit() {
        let result = DevicePickerKeys.submit(
            highlight, in: listing, selection: selection, allowsMultiple: allowsMultiple
        )
        selection = result.selection
        if result.dismiss {
            dismiss()
        }
    }

    // MARK: - List

    private func list(_ listing: DevicePickerListing) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if listing.showsAny {
                        anyRow
                    }
                    ForEach(listing.sections) { section in
                        Section {
                            if section.isOpen {
                                ForEach(section.rows) { row in
                                    rowView(row)
                                }
                            }
                        } header: {
                            header(section)
                        }
                    }
                }
                .padding(.bottom, DesignTokens.Spacing.sp1)
            }
            .onChange(of: highlight) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    @ViewBuilder
    private func header(_ section: DevicePickerSection) -> some View {
        switch section.kind {
        case .suggested, .room:
            SectionHeader(section.title) {
                if let help = section.help {
                    Text(help)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .background(DesignTokens.Colors.surfaceRaised)
        case .otherAccessories:
            Button {
                otherExpanded.toggle()
            } label: {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: section.isOpen ? "chevron.down" : "chevron.right")
                        .font(DesignTokens.Typography.ui(
                            DesignTokens.Typography.fsXS, weight: DesignTokens.Typography.weightSemibold
                        ))
                        .frame(width: Size.glyphColumn)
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
                .overlay(alignment: .top) {
                    DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(section.title), \(section.count)")
            .accessibilityValue(section.isOpen ? "Expanded" : "Collapsed")
            .accessibilityHint(section.help ?? "")
        }
    }

    private var anyRow: some View {
        let isSelected = AnyDeviceChoice.isAny(selection)
        let isHot = highlight == DevicePickerKeys.anyID
        return Button { choose(AnyDeviceChoice.value) } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PickerCheckmark(isSelected: isSelected)
                Image(systemName: DeviceFieldDisplay.anyGlyph)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: Size.glyphColumn)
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
            .background(rowFill(isSelected: isSelected, isHot: isHot))
            .overlay {
                if isHot {
                    keyboardRing
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover {
            if $0 {
                highlight = DevicePickerKeys.anyID
            }
        }
        .id(DevicePickerKeys.anyID)
        .accessibilityLabel("\(AnyDeviceChoice.title), \(DeviceFieldText.anyRowDetail)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func rowView(_ row: DevicePickerRow) -> some View {
        let id = row.device.id.rawValue
        let isSelected = selection.contains(id)
        let isHot = highlight == row.id
        return Button { choose(id) } label: {
            DevicePickerRowView(row: row, mode: mode, isSelected: isSelected)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .frame(height: Size.rowTall)
                .background(rowFill(isSelected: isSelected, isHot: isHot))
                .overlay {
                    if isHot {
                        keyboardRing
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.isChoosable)
        .onHover {
            if $0, row.isChoosable {
                highlight = row.id
            }
        }
        .id(row.id)
        .pickerRowAccessibility(
            label: DevicePickerRowView.spoken(row, mode: mode), isSelected: isSelected, isChoosable: row.isChoosable
        ) { choose(id) }
    }

    private func rowFill(isSelected: Bool, isHot: Bool) -> Color {
        if isHot {
            return DesignTokens.Colors.surfaceHover
        }
        return isSelected ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear
    }

    private var keyboardRing: some View {
        Rectangle().strokeBorder(DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.hairline)
    }

    private func choose(_ value: String) {
        if !allowsMultiple, selection == [value] {
            dismiss()
            return
        }
        let result = UnmappedRef.choosing(value, in: selection, allowsMultiple: allowsMultiple)
        selection = result.selection
        if result.dismiss {
            dismiss()
        }
    }

    // MARK: - Empty and footer

    private func emptyView(_ empty: DevicePickerEmpty) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(empty.title)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(empty.detail)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func footer(_ listing: DevicePickerListing) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(keyHint(listing))
            Spacer(minLength: 0)
            Text(listing.footer)
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .lineLimit(1)
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: Size.footerHeight)
        .accessibilityElement(children: .combine)
    }

    private func keyHint(_ listing: DevicePickerListing) -> String {
        if listing.empty != nil {
            return "esc close"
        }
        return allowsMultiple ? "↑↓ move  space tick  ↩ done  esc close" : "↑↓ move  ↩ choose  esc close"
    }
}

/// A device or capability picker row read as one element: its full spoken label, selected when chosen, and, when
/// it can be chosen, a button whose accessibility action does what a click does. A dimmed row is neither a button
/// nor pressable; its label already says why ("Nothing to set", "read only, cannot be set").
struct PickerRowAccessibility: ViewModifier {
    let label: String
    let isSelected: Bool
    let isChoosable: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        let element = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        if isChoosable {
            element
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, action)
        } else {
            element
        }
    }
}

extension View {
    /// See ``PickerRowAccessibility``.
    func pickerRowAccessibility(
        label: String, isSelected: Bool, isChoosable: Bool, action: @escaping () -> Void
    ) -> some View {
        modifier(PickerRowAccessibility(label: label, isSelected: isSelected, isChoosable: isChoosable, action: action))
    }
}

/// The tick column of a picker row.
struct PickerCheckmark: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold
            ))
            .foregroundStyle(DesignTokens.Colors.accent)
            .opacity(isSelected ? 1 : 0)
            .frame(width: DesignTokens.Metrics.DevicePicker.glyphColumn)
            .accessibilityHidden(true)
    }
}

/// One device row: tick, type glyph, the name line (name, type on a clash, room in Suggested, then unreachable or
/// "Nothing to set" on the right), then the readings line.
struct DevicePickerRowView: View {
    let row: DevicePickerRow
    let mode: DevicePickerMode
    let isSelected: Bool

    private var device: Device {
        row.device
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
                PickerReadingLine(
                    cell: Self.cell(row), dimmed: Self.dimmedReadings(row, mode: mode)
                )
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
    static func dimmedReadings(_ row: DevicePickerRow, mode: DevicePickerMode) -> Set<String> {
        let all = cell(row).readings
        if !row.device.reachable || !row.isChoosable {
            return Set(all.map(\.id))
        }
        guard mode == .action else { return [] }
        return Set(all.filter { !$0.capability.isWritable }.map(\.id))
    }

    /// What VoiceOver reads: "Back Door, Lock, Kitchen. Lock Secured, Battery 28%. Reachable."
    static func spoken(_ row: DevicePickerRow, mode _: DevicePickerMode) -> String {
        let device = row.device
        let head = [device.name, DeviceLabels.typeName(device.type), device.room].compactMap(\.self)
            .joined(separator: ", ")
        let cell = cell(row)
        let readings = (cell.readings.map(\.label) + cell.unnamedOthers).joined(separator: ", ")
        var parts = [head]
        if !readings.isEmpty {
            parts.append(readings)
        }
        parts.append(device.reachable ? "Reachable" : DeviceValueFormatter.lastSeen(of: device, now: Date()))
        if let reason = row.reason {
            parts.append(reason)
        }
        return parts.joined(separator: ". ") + "."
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
                ViewThatFits(in: .horizontal) {
                    ForEach(ReadingFitPlan.candidates(for: cell), id: \.self) { visible in
                        line(ReadingFitPlan.plan(cell, visible: visible))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func line(_ plan: (shown: [DeviceReading], overflow: ReadingFitPlan.Overflow?)) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            ForEach(plan.shown) { reading in
                ReadingView(reading: reading, dimmed: dimmed.contains(reading.id))
            }
            if let overflow = plan.overflow {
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
        .fixedSize()
    }
}

#Preview("Device picker") {
    struct Demo: View {
        @State private var trigger: [String] = [PickerPreviewData.devices[0].id.rawValue]
        @State private var action: [String] = ["$device.porch_lamp"]
        var body: some View {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp4) {
                DevicePickerPopover(
                    selection: $trigger, devices: PickerPreviewData.devices, feed: nil, mode: .trigger,
                    allowsAny: true, allowsMultiple: false, suggest: nil, dismiss: {}
                )
                DevicePickerPopover(
                    selection: $action, devices: PickerPreviewData.devices, feed: nil, mode: .action,
                    allowsAny: false, allowsMultiple: true, suggest: .onOff, dismiss: {}
                )
                DevicePickerPopover(
                    selection: $trigger, devices: [], feed: nil, mode: .trigger,
                    allowsAny: true, allowsMultiple: false, suggest: nil, dismiss: {}
                )
                DevicePickerPopover(
                    selection: $trigger, devices: [], feed: nil, mode: .trigger,
                    allowsAny: true, allowsMultiple: false, suggest: nil, homeLoaded: true, dismiss: {}
                )
            }
        }
    }
    return ControlPreviewPair { Demo() }
}

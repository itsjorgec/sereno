// CapabilityPickerPopover — the capability list opened from the Capability field (D-89, mockup 06 "Choosing the
// capability", recommended variants): a 300 pt popover in the device picker's family. Groups Controls, Readings,
// Other; each row is the tick, the capability's glyph, its name and its live value on the chosen device (the Devices
// table's wording); in a Device Action what cannot be set is listed dimmed under a heading that says why, and the
// arrow keys skip it. Several devices and "Any device" show counts and spreads. A search field appears when the list is
// long. The footer gives the highlighted row's identifier and kind of value, and when the chosen capability last
// changed. Keyboard per `CapabilityListKeys`; one ⎋ closes. Read-only: nothing here writes to a device. The highlight
// is a `PickerHighlight` (as in the device picker): a hover redraws the two rows it touches and the footer, never the
// list, and only the keyboard scrolls the list. Aliases (D-132): a named custom reads "name · unit · Custom", an
// unnamed one its name in `textSecondary` with "not named", and the last row, "Name custom capabilities…", opens
// Settings › Custom capabilities through `\.openCustomCapabilities`.
//
// `CapabilityNowLineView` is the "Now" line under the closed field (D-90). Both get the inspector's devices and live
// feeds through the `CapabilityFieldContext` the inspector row passes to `CapabilityPickerControl`.

import DeviceKit
import FlowEngine
import SwiftUI

struct CapabilityPickerPopover: View {
    let selection: String
    /// The stored device ids; the scope is rebuilt from the live list while the feed has one.
    let deviceSelection: [String]
    let devices: [Device]
    let offered: [Capability]?
    let feed: InspectorDeviceFeed?
    let mode: DevicePickerMode
    /// The "Now" line's feed and key: the footer repeats when the chosen capability last changed.
    var nowFeed: InspectorNowFeed?
    var nowKey: CapabilityNowKey?
    let choose: (String) -> Void
    let dismiss: () -> Void

    @State private var query = ""
    @State private var highlight = PickerHighlight()
    @State private var searchFocused = true
    @FocusState private var listFocused: Bool
    @Environment(\.openCustomCapabilities) private var openCustomCapabilities

    private typealias Size = DesignTokens.Metrics.CapabilityPicker

    private var home: [Device] {
        if let feed, !feed.devices.isEmpty {
            return feed.devices
        }
        return devices
    }

    private var scope: CapabilityListScope {
        if let offered {
            return .offered(offered)
        }
        return .make(selection: deviceSelection, devices: home)
    }

    private var listing: CapabilityListing {
        CapabilityListing.make(scope: scope, mode: mode, selection: selection, query: query)
    }

    var body: some View {
        let listing = listing
        VStack(spacing: 0) {
            if listing.showsSearch {
                searchStrip(listing)
                DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            }
            if let empty = listing.empty {
                Text(empty)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .padding(DesignTokens.Spacing.sp3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                list(listing)
                    .frame(height: Self.listHeight(listing, nameCustomRow: nameCustomAction(listing) != nil))
            }
            if let open = nameCustomAction(listing) {
                DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
                NameCustomCapabilitiesRow {
                    dismiss()
                    open()
                }
            }
            DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            footer
        }
        .frame(width: Size.width)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { dismiss() }
        .submitAction(nil)
        .focusable(!listing.showsSearch)
        .focused($listFocused)
        // With the search field shown it takes ↑ ↓ ↩ ⎋ itself (`EscapeAwareTextField`); the list's own keys only
        // act without it, so one press is never handled twice.
        .onKeyPress(.upArrow) { listing.showsSearch ? .ignored : move(-1, listing) }
        .onKeyPress(.downArrow) { listing.showsSearch ? .ignored : move(1, listing) }
        .onKeyPress(.return) {
            guard !listing.showsSearch else { return .ignored }
            submit(listing)
            return .handled
        }
        .onKeyPress(.escape) {
            guard !listing.showsSearch else { return .ignored }
            dismiss()
            return .handled
        }
        .onAppear {
            feed?.watch()
            highlight.set(CapabilityListKeys.initial(listing, selection: selection), from: .list)
            listFocused = !listing.showsSearch
        }
        .onDisappear { feed?.unwatch() }
        .onChange(of: listing) { _, next in
            highlight.set(CapabilityListKeys.keep(highlight.current, in: next), from: .list)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
    }

    private var accessibilityTitle: String {
        if case let .device(device) = scope {
            return "Capabilities of \(device.name)"
        }
        return "Capabilities"
    }

    private func move(_ delta: Int, _ listing: CapabilityListing) -> KeyPress.Result {
        highlight.set(CapabilityListKeys.move(highlight.current, by: delta, in: listing), from: .keyboard)
        return .handled
    }

    private func submit(_ listing: CapabilityListing) {
        if let value = CapabilityListKeys.submit(highlight.current, in: listing) {
            choose(value)
        }
        dismiss()
    }

    // MARK: - Layout

    /// The last row's action (D-132): only when the list offers it and the host can open Settings.
    private func nameCustomAction(_ listing: CapabilityListing) -> (@MainActor () -> Void)? {
        listing.showsNameCustom ? openCustomCapabilities : nil
    }

    /// The list's height from its content (a hosted popover's `ScrollView` needs an explicit one), capped so the
    /// popover is at most `CapabilityPicker.height` (with "Name custom capabilities…" below it when shown).
    static func listHeight(_ listing: CapabilityListing, nameCustomRow: Bool = false) -> CGFloat {
        let row = DesignTokens.Metrics.rowHeight
        var height: CGFloat = listing.note == nil ? 0 : row
        for section in listing.sections {
            height += (section.kind == .gone ? 0 : row) + CGFloat(section.rows.count) * row
        }
        let search = listing.showsSearch ? DesignTokens.Metrics.DevicePicker.searchHeight : 0
        let trailing = nameCustomRow ? row + DesignTokens.Metrics.hairline : 0
        let cap = Size.height - search - trailing - DesignTokens.Metrics.DevicePicker.footerHeight
            - 2 * DesignTokens.Metrics.hairline
        return min(cap, height + DesignTokens.Spacing.sp1)
    }

    // MARK: - Search

    private func searchStrip(_ listing: CapabilityListing) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            EscapeAwareTextField(
                placeholder: CapabilityListText.searchPlaceholder,
                text: $query,
                accessibilityName: CapabilityListText.searchPlaceholder,
                focused: $searchFocused,
                focusOnAppear: true,
                onEscape: dismiss,
                onMove: { delta in _ = move(delta, listing) },
                onSubmit: { submit(listing) }
            )
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.DevicePicker.searchHeight)
    }

    // MARK: - List

    private func list(_ listing: CapabilityListing) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if let note = listing.note {
                        Text(note)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .padding(.horizontal, DesignTokens.Spacing.sp3)
                            .frame(height: DesignTokens.Metrics.rowHeight)
                    }
                    ForEach(listing.sections) { section in
                        Section {
                            ForEach(section.rows) { row in
                                rowView(row)
                            }
                        } header: {
                            if section.kind != .gone {
                                header(section)
                            }
                        }
                    }
                }
                .padding(.bottom, DesignTokens.Spacing.sp1)
            }
            .onChange(of: highlight.scrollRequest) { _, request in
                guard let request else { return }
                proxy.scrollTo(request.id)
            }
        }
    }

    private func header(_ section: CapabilityListSection) -> some View {
        SectionHeader(section.title) {
            if let help = section.help {
                Text(help)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.rowHeight)
        .background(DesignTokens.Colors.surfaceRaised)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func rowView(_ row: CapabilityListRow) -> some View {
        let id = row.id
        return CapabilityRowCell(
            row: row, hot: highlight.flag(id), isSelected: id == selection,
            choose: {
                choose(id)
                dismiss()
            },
            hover: { [highlight] in highlight.set(id, from: .pointer) }
        )
        .equatable()
        .id(id)
    }

    // MARK: - Footer

    private var footer: some View {
        CapabilityPickerFooter(highlight: highlight, selection: selection, nowFeed: nowFeed, nowKey: nowKey)
    }
}

/// The footer: the highlighted row's identifier and kind of value, and when the chosen capability last changed. It
/// reads the highlight itself, so a hover redraws the footer and two rows, not the list.
private struct CapabilityPickerFooter: View {
    let highlight: PickerHighlight
    let selection: String
    let nowFeed: InspectorNowFeed?
    let nowKey: CapabilityNowKey?

    private var footerCapability: Capability? {
        (highlight.shown ?? (selection.isEmpty ? nil : selection)).flatMap(Capability.init(string:))
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if let capability = footerCapability {
                let footer = CapabilityListing.footer(for: capability)
                Text(footer.identifier)
                    .font(DesignTokens.Typography.template)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\u{00B7} " + footer.kind)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Spacer(minLength: 0)
            if let nowKey, let changed = nowFeed?.line(for: nowKey, now: Date())?.changed {
                Text(changed)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.DevicePicker.footerHeight)
        .accessibilityElement(children: .combine)
    }
}

/// One capability row as a button; its own body reads its hot flag, and the list compares the rest.
private struct CapabilityRowCell: View, Equatable {
    let row: CapabilityListRow
    let hot: PickerHotFlag
    let isSelected: Bool
    let choose: () -> Void
    let hover: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.hot === rhs.hot && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        let isHot = hot.isHot
        Button(action: choose) {
            CapabilityRowView(row: row, isSelected: isSelected)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .frame(height: DesignTokens.Metrics.rowHeight)
                .modifier(PickerRowChrome(isSelected: isSelected, isHot: isHot))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.isChoosable)
        .onHover { inside in
            if inside, row.isChoosable {
                hover()
            }
        }
        .pickerRowAccessibility(label: row.spoken, isSelected: isSelected, isChoosable: row.isChoosable, action: choose)
    }
}

/// One row: tick, glyph, name, value (a swatch before a colour; an Other characteristic's value in monospace).
struct CapabilityRowView: View {
    let row: CapabilityListRow
    let isSelected: Bool

    private var isDim: Bool {
        !row.isChoosable
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            PickerCheckmark(isSelected: isSelected)
            Image(systemName: row.value == .gone
                ? DeviceFieldDisplay.warningGlyph
                : CapabilityListing.glyph(for: row.capability, value: raw))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isDim ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Metrics.DevicePicker.glyphColumn)
            Text(row.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isDim || row.isUnnamed ? DesignTokens.Colors.textSecondary : DesignTokens.Colors
                    .textPrimary)
                .strikethrough(row.value == .gone)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            marks
            Spacer(minLength: DesignTokens.Spacing.sp1)
            value
        }
    }

    /// "· W" and the "Custom" pill of a named alias, "not named" beside an unnamed custom (D-132).
    @ViewBuilder
    private var marks: some View {
        if let unit = row.unit {
            Text(unit)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
                .fixedSize()
        }
        if row.isCustom {
            BadgePill(DeviceLabels.customPill)
                .accessibilityHidden(true)
        } else if row.isUnnamed {
            Text(CapabilityListText.notNamed)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var raw: JSONValue? {
        if case let .reading(_, raw) = row.value {
            return raw
        }
        return nil
    }

    @ViewBuilder
    private var value: some View {
        let quiet = isDim || row.isQuiet
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if row.capability == .colorHSB, let color = HSBColor(raw) {
                Circle()
                    .fill(color.color)
                    .overlay(Circle().strokeBorder(
                        DesignTokens.Colors.border,
                        lineWidth: DesignTokens.Metrics.hairline
                    ))
                    .frame(
                        width: DesignTokens.Metrics.readingSwatchSize,
                        height: DesignTokens.Metrics.readingSwatchSize
                    )
            }
            Text(row.valueText)
                .font(row.capability.isVendor && raw != nil ? DesignTokens.Typography.template : DesignTokens.Typography
                    .body)
                .foregroundStyle(quiet ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// The list's last row, "Name custom capabilities…" in `accent` (D-132): closes the list and opens Settings › Custom
/// capabilities. Not a keyboard target: ↑ ↓ walk the capabilities only.
private struct NameCustomCapabilitiesRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PickerCheckmark(isSelected: false)
                Text(CapabilityListText.nameCustom)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CapabilityListText.nameCustom)
        .accessibilityHint("Opens Settings, Custom capabilities")
    }
}

extension EnvironmentValues {
    /// Opens Settings › Custom capabilities (D-132): the capability list's last row. `nil` (the default) leaves the
    /// row out, so a host that cannot open Settings (previews, tests) shows no dead row; the app shell sets it.
    @Entry var openCustomCapabilities: (@MainActor () -> Void)?
}

/// The "Now" line under the Capability field (D-90): it follows its key through the feed while it shows, and
/// re-reads "changed … ago" every `nowRefresh`.
struct CapabilityNowLineView: View {
    let key: CapabilityNowKey
    let feed: InspectorNowFeed

    var body: some View {
        TimelineView(.periodic(from: .now, by: DesignTokens.Metrics.CapabilityPicker.nowRefresh)) { context in
            if let line = feed.line(for: key, now: context.date) {
                Text(Self.attributed(line))
                    .font(DesignTokens.Typography.subtitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(line.text)
            }
        }
        .onAppear { feed.watch(key) }
        .onDisappear { feed.unwatch(key) }
        .onChange(of: key) { old, new in
            feed.unwatch(old)
            feed.watch(new)
        }
    }

    /// The value parts in primary text and medium weight, the rest in secondary text.
    static func attributed(_ line: CapabilityNowLine) -> AttributedString {
        var result = AttributedString()
        for (index, part) in line.parts.enumerated() {
            var piece = AttributedString((index == 0 ? "" : " ") + part.text)
            piece.foregroundColor = part.isEmphasised ? DesignTokens.Colors.textPrimary : DesignTokens.Colors
                .textSecondary
            if part.isEmphasised {
                piece.font = DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightMedium
                )
            }
            result += piece
        }
        if let changed = line.changed {
            var piece = AttributedString(" \u{00B7} " + changed)
            piece.foregroundColor = DesignTokens.Colors.textSecondary
            result += piece
        }
        return result
    }
}

#Preview("Capability list (D-89)") {
    let devices = PickerPreviewData.devices
    return ControlPreviewPair { HStack(alignment: .top, spacing: DesignTokens.Spacing.sp4) {
        CapabilityPickerPopover(
            selection: "brightness", deviceSelection: [devices[0].id.rawValue], devices: devices, offered: nil,
            feed: nil, mode: .trigger, choose: { _ in }, dismiss: {}
        )
        CapabilityPickerPopover(
            selection: "lock", deviceSelection: [devices[2].id.rawValue], devices: devices, offered: nil,
            feed: nil, mode: .action, choose: { _ in }, dismiss: {}
        )
        CapabilityPickerPopover(
            selection: "battery", deviceSelection: [AnyDeviceChoice.value], devices: devices, offered: nil,
            feed: nil, mode: .trigger, choose: { _ in }, dismiss: {}
        )
    }
    .environment(\.openCustomCapabilities) {}
    }
}

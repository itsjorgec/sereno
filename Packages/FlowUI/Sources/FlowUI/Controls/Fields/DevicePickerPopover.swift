// DevicePickerPopover — the device picker opened from the Device field (D-88, mockup 06 "The device picker", rows
// with readings): a 360 pt popover with the search field focused, "Any device" first where the step allows it, a
// Suggested group for an import's open device (D-94), rooms as headings, one two-line row per device (name, then its
// readings: whole ones only, then "+N"), unreachable as the warning glyph and the word, "Other accessories (N)" last
// and closed unless opened or matched (D-84). In a Device Action a device with nothing to set is dimmed, says so and
// cannot be chosen. Keyboard per `DevicePickerKeys`. Read-only: nothing here writes to a device.
//
// What the list shows and the highlight live in `DevicePickerModel`, not in this view's state: a hover, a keyboard
// move or a live reading redraws only the rows it touches (`DevicePickerRows`), and only the keyboard scrolls the list.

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

    @State private var model: DevicePickerModel
    @State private var searchFocused = true

    private typealias Size = DesignTokens.Metrics.DevicePicker

    init(
        selection: Binding<[String]>, devices: [Device], feed: InspectorDeviceFeed?, mode: DevicePickerMode,
        allowsAny: Bool, allowsMultiple: Bool, suggest: Capability?, homeLoaded: Bool = false,
        dismiss: @escaping () -> Void
    ) {
        _selection = selection
        self.devices = devices
        self.feed = feed
        self.mode = mode
        self.allowsAny = allowsAny
        self.allowsMultiple = allowsMultiple
        self.suggest = suggest
        self.homeLoaded = homeLoaded
        self.dismiss = dismiss
        // Cheap: the listing is computed on first read, not here (the parent may rebuild this view).
        _model = State(initialValue: DevicePickerModel(
            devices: devices, mode: mode, allowsAny: allowsAny,
            suggestion: Self.suggestion(selection.wrappedValue, suggest: suggest), homeLoaded: homeLoaded
        ))
    }

    /// The Suggested group is for an import's open device only (D-94).
    static func suggestion(_ selection: [String], suggest: Capability?) -> Capability? {
        selection.contains { UnmappedRef.ref(in: $0) != nil } ? suggest : nil
    }

    var body: some View {
        let listing = model.listing
        VStack(spacing: 0) {
            searchStrip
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
        .background {
            DevicePickerFeedRelay(feed: feed, devices: devices, model: model)
        }
        .escapeAction { dismiss() }
        .submitAction(nil)
        .onAppear {
            feed?.watch()
            model.start(selection: selection)
        }
        .onDisappear { feed?.unwatch() }
        .onChange(of: Self.suggestion(selection, suggest: suggest)) { _, next in model.setSuggestion(next) }
        .onChange(of: homeLoaded) { _, next in model.setHomeLoaded(next) }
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
        let model = model
        return Binding(get: { model.query }, set: { model.setQuery($0) })
    }

    private var searchStrip: some View {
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
                onMove: { [model] delta in model.move(by: delta) },
                onSubmit: submit,
                onSpace: space,
                claimsHorizontal: { [model] delta in model.horizontal(delta) != nil },
                onHorizontal: { [model] delta in model.performHorizontal(delta) }
            )
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: Size.searchHeight)
    }

    private func submit() {
        let current = model.highlight.current
        if current == DevicePickerKeys.otherHeaderID {
            model.setOtherExpanded(!model.otherExpanded)
            return
        }
        let result = DevicePickerKeys.submit(
            current, in: model.listing, selection: selection, allowsMultiple: allowsMultiple
        )
        selection = result.selection
        if result.dismiss {
            dismiss()
        }
    }

    /// Space: ticks the highlighted row (or opens and closes the header) when D-88 says so; else it is typed.
    private func space() -> Bool {
        guard model.spaceTicks(allowsMultiple: allowsMultiple) else { return false }
        let current = model.highlight.current
        if current == DevicePickerKeys.otherHeaderID {
            model.setOtherExpanded(!model.otherExpanded)
        } else {
            selection = DevicePickerKeys.tick(current, in: model.listing, selection: selection)
        }
        return true
    }

    // MARK: - List

    private func list(_ listing: DevicePickerListing) -> some View {
        DevicePickerList(
            listing: listing, model: model, selection: selection, mode: mode,
            choose: choose, toggleOther: { [model] in model.setOtherExpanded(!model.otherExpanded) }
        )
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

/// Hands the Home to the model: the feed's live list while it has one, else the form's. Only this empty view reads
/// the feed, so a feed update does not redraw the popover; the model rewrites only the rows whose device changed.
private struct DevicePickerFeedRelay: View {
    let feed: InspectorDeviceFeed?
    let devices: [Device]
    let model: DevicePickerModel

    var body: some View {
        let live = feed?.devices ?? []
        let home = live.isEmpty ? devices : live
        Color.clear
            .onChange(of: home, initial: true) { _, next in model.update(devices: next) }
            .accessibilityHidden(true)
    }
}

/// The scrolling list. It never reads the highlight; it scrolls only on the model's scroll requests (keyboard and
/// list moves), never for the pointer.
private struct DevicePickerList: View {
    let listing: DevicePickerListing
    let model: DevicePickerModel
    let selection: [String]
    let mode: DevicePickerMode
    let choose: (String) -> Void
    let toggleOther: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if listing.showsAny {
                        DevicePickerAnyRow(
                            hot: model.highlight.flag(DevicePickerKeys.anyID),
                            isSelected: AnyDeviceChoice.isAny(selection),
                            choose: { choose(AnyDeviceChoice.value) },
                            hover: { [model] location in model.hover(DevicePickerKeys.anyID, at: location) }
                        )
                        .equatable()
                        .id(DevicePickerKeys.anyID)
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
            .onChange(of: model.highlight.scrollRequest) { _, request in
                guard let request else { return }
                proxy.scrollTo(request.id)
            }
        }
    }

    private func rowView(_ row: DevicePickerRow) -> some View {
        let id = row.device.id.rawValue
        let rowID = row.id
        return DevicePickerDeviceRow(
            row: row, live: model.liveDevice(for: row), hot: model.highlight.flag(rowID), mode: mode,
            isSelected: selection.contains(id),
            choose: { choose(id) },
            hover: { [model] location in model.hover(rowID, at: location) }
        )
        .equatable()
        .id(rowID)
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
            DevicePickerOtherHeader(
                section: section, hot: model.highlight.flag(DevicePickerKeys.otherHeaderID), toggle: toggleOther,
                hover: { [model] location in model.hover(DevicePickerKeys.otherHeaderID, at: location) }
            )
            .equatable()
            .id(DevicePickerKeys.otherHeaderID)
        }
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

// ExclusionPicker — the "Excluded capabilities" row of Settings › Advanced › Device event log and its "Add
// exclusion…" picker (DESIGN §10, D-62, D-71). The row shows state (the excluded chips); the picker shows options:
// a search field over Standard · one section per device · Seen in the device log.

import DeviceKit
import SwiftUI

/// One checklist row of the picker: a capability slug, its label (the owner's alias, else HomeKit's name, D-71, D-140)
/// and, beside a
/// HomeKit name, the short type ("Characteristic 0000000D").
struct ExclusionPickerRow: Sendable, Hashable, Identifiable {
    let slug: String
    let label: String
    var detail: String?

    var id: String {
        slug
    }
}

/// One section of the picker. Standard is expanded by default, the others start collapsed.
struct ExclusionPickerSection: Sendable, Hashable, Identifiable {
    enum Kind: Sendable, Hashable {
        case standard
        case device(id: String)
        case log
    }

    static let standardID = "standard"

    let kind: Kind
    let title: String
    let rows: [ExclusionPickerRow]

    var id: String {
        switch kind {
        case .standard: Self.standardID
        case let .device(id): "device:\(id)"
        case .log: "log"
        }
    }

    var isExpandedByDefault: Bool {
        kind == .standard
    }
}

/// Builds the picker's sections from a ``DeviceLogForm`` (pure, so it is tested without a window).
enum ExclusionPickerModel {
    static let logTitle = "Seen in the device log"

    static func sections(for form: DeviceLogForm, query: String = "") -> [ExclusionPickerSection] {
        let query = query.trimmingCharacters(in: .whitespaces)
        var sections: [ExclusionPickerSection] = []

        let standard = Capability.standard
            .map { ExclusionPickerRow(slug: $0.stringValue, label: $0.displayName) }
            .filter { matches(query, $0.label, $0.slug) }
        if !standard.isEmpty {
            sections.append(ExclusionPickerSection(kind: .standard, title: "Standard", rows: standard))
        }

        var onDevices: Set<String> = []
        let titles = ExclusionDevice.uniqueTitles(form.observedDevices)
        for device in form.observedDevices {
            onDevices.formUnion(device.slugs)
            let all = device.slugs.map { row($0, in: form) }
            let rows = matches(query, device.name, device.room ?? "", device.id)
                ? all
                : all.filter { matches(query, $0.label, $0.slug, $0.detail ?? "") }
            if !rows.isEmpty {
                sections.append(ExclusionPickerSection(
                    kind: .device(id: device.id),
                    title: titles[device.id] ?? device.title,
                    rows: rows
                ))
            }
        }

        let logged = form.observed
            .filter { !onDevices.contains($0) }
            .map { row($0, in: form) }
            .filter { matches(query, $0.label, $0.slug, $0.detail ?? "") }
        if !logged.isEmpty {
            sections.append(ExclusionPickerSection(kind: .log, title: logTitle, rows: logged))
        }
        return sections
    }

    static func row(_ slug: String, in form: DeviceLogForm) -> ExclusionPickerRow {
        ExclusionPickerRow(slug: slug, label: form.label(slug), detail: form.detail(slug))
    }

    /// Case- and diacritic-insensitive substring match of `query` against any of `fields`; an empty query matches.
    static func matches(_ query: String, _ fields: String...) -> Bool {
        guard !query.isEmpty else { return true }
        return fields.contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

// MARK: - Row

/// The "Excluded capabilities" row: the excluded chips (removable), "None" when empty, and "Add exclusion…".
struct ExcludedCapabilitiesRow: View {
    @Binding var form: DeviceLogForm
    @State private var showsPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            if form.excludedChips.isEmpty {
                Text("None")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            } else {
                ChipRow {
                    ForEach(form.excludedChips) { chip in
                        Chip(chip.label, onRemove: { form.remove(slug: chip.slug) })
                            .help(chip.help)
                    }
                }
            }
            SecondaryButton("Add exclusion…", density: .dense) { showsPicker = true }
                .popover(isPresented: $showsPicker, arrowEdge: .bottom) {
                    ExclusionPicker(form: $form)
                }
        }
    }
}

// MARK: - Picker

/// The "Add exclusion…" popover: a search field over collapsible checklist sections; one ⎋ closes it, focused
/// field or not.
struct ExclusionPicker: View {
    @Binding var form: DeviceLogForm
    @State private var query = ""
    @State private var expanded: Set<String> = [ExclusionPickerSection.standardID]
    @Environment(\.dismiss) private var dismiss

    private var sections: [ExclusionPickerSection] {
        ExclusionPickerModel.sections(for: form, query: query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            TextFieldControl("Search capabilities", text: $query, placeholder: "Search by name, device or id")
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    let sections = sections
                    ForEach(sections) { section in
                        sectionView(section)
                    }
                    if sections.isEmpty {
                        Text("No capability matches.")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(.vertical, DesignTokens.Spacing.sp2)
                    }
                }
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: DesignTokens.Metrics.detailPanelWidth, height: DesignTokens.Metrics.rowHeight * 16)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { dismiss() }
    }

    private func isExpanded(_ section: ExclusionPickerSection) -> Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || expanded.contains(section.id)
    }

    @ViewBuilder
    private func sectionView(_ section: ExclusionPickerSection) -> some View {
        let open = isExpanded(section)
        Button {
            if expanded.contains(section.id) {
                expanded.remove(section.id)
            } else {
                expanded.insert(section.id)
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: DesignTokens.Spacing.sp3)
                DataPopoverTitle(section.title).lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.sp2)
                Text("\(section.rows.count)")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            .frame(height: DesignTokens.Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(section.title), \(section.rows.count)")
        .accessibilityAddTraits(open ? .isSelected : [])
        if open {
            if section.kind == .standard {
                LazyVGrid(
                    columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                    alignment: .leading,
                    spacing: 0
                ) {
                    ForEach(section.rows) { checklistRow($0) }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(section.rows) { checklistRow($0) }
                }
            }
        }
    }

    private func checklistRow(_ row: ExclusionPickerRow) -> some View {
        ExclusionChecklistRow(
            label: row.label, detail: row.detail, slug: row.slug, isOn: form.excluded.contains(row.slug)
        ) {
            form.setExcluded(slug: row.slug, !form.excluded.contains(row.slug))
        }
    }
}

/// A checkbox-style row: a square that fills when selected, the label (then the short type, dimmed, when the label
/// is HomeKit's name), and the slug as a tooltip.
struct ExclusionChecklistRow: View {
    let label: String
    var detail: String?
    let slug: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
                Text(label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let detail {
                    Text(detail)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, DesignTokens.Spacing.sp4)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(slug)
        .accessibilityLabel([label, detail].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Preview data

extension DeviceLogForm {
    /// About forty fake non-standard characteristics across six devices, plus two log-only slugs (previews only).
    static func previewSample() -> DeviceLogForm {
        var form = DeviceLogForm(excluded: ["power_state", "custom(0000000D-0000-1000-8000-0026BB765291)"])
        let rooms = ["Living room", "Kitchen", "Bedroom", "Hall", "Office", "Porch"]
        let names = ["Eve Energy", "Eve Room", "Nanoleaf Strip", "Hue Bridge", "Aqara Hub", "Eve Door"]
        var devices: [ExclusionDevice] = []
        for index in 0 ..< 6 {
            var slugs: [String] = []
            for item in 0 ..< (index.isMultiple(of: 2) ? 8 : 5) {
                let apple = item.isMultiple(of: 3)
                let id = apple
                    ? String(format: "%08X-0000-1000-8000-0026BB765291", 0x10 + index * 8 + item)
                    : String(format: "%08X-7A2B-4C3D-9E8F-%012X", 0x1B15_15F2 + index * 97 + item, item)
                slugs.append("custom(\(id))")
            }
            devices.append(ExclusionDevice(id: "dev-\(index)", name: names[index], room: rooms[index], slugs: slugs))
        }
        let named = [
            "custom(0000000D-0000-1000-8000-0026BB765291)": "Elevation",
            "custom(00000010-0000-1000-8000-0026BB765291)": "Current Visibility",
            "custom(ABCDEF01-0000-4000-8000-000000000001)": "Eve Total Consumption",
        ]
        form.setObserved(
            logged: ["custom(ABCDEF01-0000-4000-8000-000000000001)", "custom(42)"], devices: devices, names: named
        )
        return form
    }
}

#Preview("Excluded capabilities row") {
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
            ExcludedCapabilitiesRow(form: .constant(DeviceLogForm()))
            ExcludedCapabilitiesRow(form: .constant(.previewSample()))
        }
    }
}

#Preview("Add exclusion picker") {
    ControlPreviewPair {
        ExclusionPicker(form: .constant(.previewSample()))
    }
}

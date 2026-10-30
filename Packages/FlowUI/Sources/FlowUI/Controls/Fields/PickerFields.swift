// device, capability, flow and credential pickers (DESIGN §8).

import DeviceKit
import SwiftUI

/// device → a searchable picker grouped by room that shows reachability; multi-select for `device_ids`.
public struct DevicePickerControl: View {
    @Binding private var selection: [String]
    private let devices: [Device]
    private let label: String
    private let allowsMultiple: Bool
    @State private var isPresented = false
    @State private var query = ""
    @State private var hovering = false

    public init(
        _ label: String = "Devices",
        devices: [Device],
        selection: Binding<[String]>,
        allowsMultiple: Bool = true
    ) {
        self.label = label
        self.devices = devices
        _selection = selection
        self.allowsMultiple = allowsMultiple
    }

    private var known: Set<String> {
        Set(devices.map(\.id.rawValue))
    }

    private var summaryIsPlaceholder: Bool {
        selection.isEmpty || (selection.count == 1 && UnmappedRef.ref(in: selection[0]) != nil)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Button { isPresented.toggle() } label: {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(UnmappedRef.summaryText(selection: selection, devices: devices))
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(summaryIsPlaceholder ? DesignTokens.Colors.textTertiary : DesignTokens.Colors
                            .textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DesignTokens.Typography.ui(
                            DesignTokens.Typography.fsXS,
                            weight: DesignTokens.Typography.weightSemibold
                        ))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .padding(.horizontal, DesignTokens.Spacing.sp2)
                .frame(minHeight: 24)
                .background(
                    hovering ? DesignTokens.Colors.surfaceHover : DesignTokens.Colors.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel(label)
            .accessibilityValue(UnmappedRef.summaryText(selection: selection, devices: devices))
            .popover(isPresented: $isPresented, arrowEdge: .bottom) { pickerList }

            if selection.count > 1 || selection.contains(where: { !known.contains($0) }) {
                let missing = Set(UnmappedRef.missing(selection: selection, known: known))
                ChipRow {
                    ForEach(selection, id: \.self) { id in
                        let unmapped = UnmappedRef.ref(in: id)
                        Chip(
                            UnmappedRef.chipText(for: id, devices: devices),
                            style: unmapped != nil || missing.contains(id) ? .warning : .neutral
                        ) {
                            selection.removeAll { $0 == id }
                        }
                        .help(devices.first { $0.id.rawValue == id }?.name ?? id)
                        .onTapGesture {
                            if unmapped != nil {
                                isPresented = true
                            }
                        }
                    }
                }
            }
            ForEach(UnmappedRef.messages(selection: selection, known: known), id: \.self) { text in
                FieldMessageView(message: .warning(text))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pickerList: some View {
        VStack(spacing: 0) {
            FieldTextInput(text: $query, prompt: "Search devices", accessibilityName: "Search devices")
                .padding(DesignTokens.Spacing.sp2)
            DesignTokens.Colors.border.frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    let groups = DeviceListing.groups(devices: devices, query: query)
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.devices) { device in row(device) }
                        } header: {
                            SectionHeader(group.title)
                                .padding(.horizontal, DesignTokens.Spacing.sp3)
                                .background(DesignTokens.Colors.surfaceRaised)
                        }
                    }
                    if groups.isEmpty {
                        Text("No devices match.")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(DesignTokens.Spacing.sp3)
                    }
                }
            }
        }
        .frame(width: 280, height: 320)
        .background(DesignTokens.Colors.surfaceRaised)
    }

    private func row(_ device: Device) -> some View {
        let id = device.id.rawValue
        let isSelected = selection.contains(id)
        return Button { toggle(id) } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: "checkmark")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsSM,
                        weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
                Text(device.name)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                StatusDot(device.reachable ? .ok : .error, size: 6)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(device.name)
        .accessibilityValue(device.reachable ? "Reachable" : "Unreachable")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggle(_ id: String) {
        let result = UnmappedRef.choosing(id, in: selection, allowsMultiple: allowsMultiple)
        selection = result.selection
        if result.dismiss {
            isPresented = false
        }
    }
}

/// capability → a popup filtered by the chosen device(s); only writable ones with `writableOnly` (D-31).
public struct CapabilityPickerControl: View {
    @Binding private var selection: String
    private let capabilities: [Capability]
    private let label: String

    /// Offers exactly `capabilities` (already filtered).
    public init(_ label: String = "Capability", capabilities: [Capability], selection: Binding<String>) {
        self.label = label
        self.capabilities = capabilities
        _selection = selection
    }

    /// Offers the intersection of the chosen devices' capabilities.
    public init(
        _ label: String = "Capability", chosen devices: [Device], writableOnly: Bool = false,
        selection: Binding<String>
    ) {
        self.init(
            label, capabilities: CapabilityFilter.options(chosen: devices, writableOnly: writableOnly),
            selection: selection
        )
    }

    private var unavailable: Bool {
        !selection.isEmpty && !capabilities.contains { $0.stringValue == selection }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            PopupButton(
                selection: Binding<String?>(
                    get: { selection.isEmpty ? nil : selection },
                    set: { selection = $0 ?? "" }
                ),
                items: CapabilityPickerItems.items(capabilities),
                placeholder: capabilities.isEmpty ? "No capabilities" : "Choose a capability…",
                accessibilityLabel: label
            )
            .disabled(capabilities.isEmpty && selection.isEmpty)
            if unavailable {
                FieldMessageView(message: .warning(
                    "\u{201C}\(CapabilityPickerItems.name(for: selection))\u{201D} is not offered by the chosen device."
                ))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// flow → a picker over Flows; the stored value is the Flow's slug.
public struct FlowPickerControl: View {
    @Binding private var selection: String
    private let flows: [FlowChoice]
    private let label: String

    public init(_ label: String = "Flow", flows: [FlowChoice], selection: Binding<String>) {
        self.label = label
        self.flows = flows
        _selection = selection
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            PopupButton(
                selection: Binding<String?>(
                    get: { selection.isEmpty ? nil : selection },
                    set: { selection = $0 ?? "" }
                ),
                items: flows.map { PopupItem($0.slug, title: "\($0.name) · \($0.slug)") },
                placeholder: "Choose a Flow…",
                accessibilityLabel: label
            )
            if !selection.isEmpty, !flows.contains(where: { $0.slug == selection }) {
                FieldMessageView(
                    message: .warning(
                        "No Flow with slug \u{201C}\(MiddleElision.chip(selection))\u{201D}."
                    )
                )
            }
        }
    }
}

/// credential → a popup over credential names plus "New credential…".
public struct CredentialPickerControl: View {
    @Binding private var selection: String
    private let names: [String]
    private let label: String
    private let onNew: () -> Void

    public init(
        _ label: String = "Credential",
        names: [String],
        selection: Binding<String>,
        onNew: @escaping () -> Void
    ) {
        self.label = label
        self.names = names
        _selection = selection
        self.onNew = onNew
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            PopupButton(
                selection: Binding<String?>(
                    get: { selection.isEmpty ? nil : selection },
                    set: { selection = $0 ?? "" }
                ),
                items: names.map { PopupItem($0, title: $0) },
                placeholder: "None",
                actions: [PopupAction("New credential…", systemImage: "plus", perform: onNew)],
                accessibilityLabel: label
            )
            if !selection.isEmpty, !names.contains(selection) {
                FieldMessageView(
                    message: .warning(
                        "No credential named \u{201C}\(MiddleElision.chip(selection))\u{201D}."
                    )
                )
            }
        }
    }
}

#Preview("Pickers") {
    struct Demo: View {
        @State private var ids: [String] = ["hk:1:a"]
        @State private var capability = "on_off"
        @State private var flow = "porch"
        @State private var credential = "missing"
        var body: some View {
            let devices = PickerPreviewData.devices
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                LabeledRow("Devices") { DevicePickerControl(devices: devices, selection: $ids) }
                LabeledRow("Capability") {
                    CapabilityPickerControl(chosen: devices, writableOnly: true, selection: $capability)
                }
                LabeledRow("Flow") {
                    FlowPickerControl(
                        flows: [FlowChoice(id: "1", name: "Porch light", slug: "porch")], selection: $flow
                    )
                }
                LabeledRow("Credential") {
                    CredentialPickerControl(names: ["github"], selection: $credential) {}
                }
            }
            .frame(width: 340)
        }
    }
    return ControlPreviewPair { Demo() }
}

#Preview("Long raw id (D-54)") {
    struct Demo: View {
        @State private var ids = [
            "homekit:00000000-0000-4000-8000-0000000000A1:00000000-0000-4000-8000-0000000000B2",
        ]
        var body: some View {
            LabeledRow("Device") {
                DevicePickerControl(devices: PickerPreviewData.devices, selection: $ids, allowsMultiple: false)
            }
            .frame(width: 300)
        }
    }
    return ControlPreviewPair { Demo() }
}

#Preview("Unmapped import") {
    struct Demo: View {
        @State private var ids: [String] = ["$device.lamp"]
        var body: some View {
            LabeledRow("Device") {
                DevicePickerControl(devices: PickerPreviewData.devices, selection: $ids, allowsMultiple: false)
            }
            .frame(width: 340)
        }
    }
    return ControlPreviewPair { Demo() }
}

enum PickerPreviewData {
    static var devices: [Device] {
        [
            Device(
                id: DeviceID(backend: "hk", accessory: "1", service: "a"), backend: "hk", name: "Lamp",
                room: "Living Room", type: .light, capabilities: [
                    .onOff,
                    .brightness,
                    .battery,
                    .custom("23B88013-D5E2-5300-9DF1-D51D90CADED9"),
                ],
                reachable: true, lastSeen: nil, state: [:]
            ),
            Device(
                id: DeviceID(backend: "hk", accessory: "2", service: "a"), backend: "hk", name: "Sensor",
                room: nil, type: .sensor, capabilities: [.temperature], reachable: false, lastSeen: nil, state: [:]
            ),
        ]
    }
}

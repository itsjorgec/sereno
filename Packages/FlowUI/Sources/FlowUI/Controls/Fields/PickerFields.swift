// device, capability, flow and credential pickers (DESIGN §8).

import DeviceKit
import FlowEngine
import SwiftUI

/// The "Any device" choice of a Device Event picker (ADR 0032 §2): stored as `device_id: "any"`, it watches the
/// capability on every device, so the capability popup offers the union of every device's capabilities.
public enum AnyDeviceChoice {
    /// The stored value, `DeviceEventConfig.anyDevice`.
    public static let value = DeviceEventConfig.anyDevice
    /// The row title and the collapsed summary (D-47 sentence case).
    public static let title = "Any device"

    /// Whether `selection` is the "Any device" choice.
    public static func isAny(_ selection: [String]) -> Bool {
        selection == [value]
    }

    /// Whether the row shows for the search `query`: always when empty, else when its title matches.
    public static func isOffered(query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || title.localizedCaseInsensitiveContains(needle)
    }

    /// The capabilities reported by any of `devices`, each once; `Capability.standard` before the Home loads.
    public static func capabilities(across devices: [Device], writableOnly: Bool = false) -> [Capability] {
        var seen = Set<Capability>()
        let union = devices.isEmpty ? Capability.standard : devices.flatMap(\.capabilities)
        let result = union.filter { seen.insert($0).inserted }
        return writableOnly ? result.filter(\.isWritable) : result
    }

    /// The capability popup's options for a device selection: the union for "Any device", else the chosen
    /// devices' common capabilities (``CapabilityFilter``).
    public static func capabilityOptions(
        selection: [String], devices: [Device], writableOnly: Bool = false
    ) -> [Capability] {
        if isAny(selection) {
            return capabilities(across: devices, writableOnly: writableOnly)
        }
        let chosen = devices.filter { selection.contains($0.id.rawValue) }
        return CapabilityFilter.options(chosen: chosen, writableOnly: writableOnly)
    }
}

/// device → the closed Device field and its picker (D-87, D-88, D-94). The field is one line in the label column:
/// type glyph, name, then the room in secondary text (the type added when two devices in one room share the name);
/// several devices read "3 devices" with their rooms and a chip each. The state line under it (unreachable, no
/// longer in this Home, needs a device) shows only when there is something to say; ``showsStateLine`` leaves it to
/// the inspector row, which shows it in place of the help line. The picker is ``DevicePickerPopover``. Multi-select
/// for `device_ids`; with `allowsAny`, "Any device" comes first (Device Event, ADR 0032 §2). The stored value is
/// the same list of device ids as before.
public struct DevicePickerControl: View {
    @Binding private var selection: [String]
    private let devices: [Device]
    private let label: String
    private let allowsMultiple: Bool
    private let allowsAny: Bool
    private let mode: DevicePickerMode
    private let suggest: Capability?
    private let lastKnownNames: [String: String]
    private let showsStateLine: Bool
    private let feed: InspectorDeviceFeed?
    private let homeLoaded: Bool
    @State private var isPresented = false
    @State private var hovering = false

    public init(
        _ label: String = "Devices",
        devices: [Device],
        selection: Binding<[String]>,
        allowsMultiple: Bool = true,
        allowsAny: Bool = false,
        mode: DevicePickerMode = .trigger,
        suggest: Capability? = nil,
        lastKnownNames: [String: String] = [:],
        showsStateLine: Bool = true
    ) {
        self.init(
            label, devices: devices, selection: selection, allowsMultiple: allowsMultiple, allowsAny: allowsAny,
            mode: mode, suggest: suggest, lastKnownNames: lastKnownNames, showsStateLine: showsStateLine, feed: nil,
            homeLoaded: false
        )
    }

    /// With the inspector's live feed, so the open picker's readings follow the Home, and whether the Home has
    /// answered (an empty list is then the Home's, not "Loading devices…").
    init(
        _ label: String,
        devices: [Device],
        selection: Binding<[String]>,
        allowsMultiple: Bool,
        allowsAny: Bool,
        mode: DevicePickerMode,
        suggest: Capability?,
        lastKnownNames: [String: String],
        showsStateLine: Bool,
        feed: InspectorDeviceFeed?,
        homeLoaded: Bool
    ) {
        self.label = label
        self.devices = devices
        _selection = selection
        self.allowsMultiple = allowsMultiple
        self.allowsAny = allowsAny
        self.mode = mode
        self.suggest = suggest
        self.lastKnownNames = lastKnownNames
        self.showsStateLine = showsStateLine
        self.feed = feed
        self.homeLoaded = homeLoaded
    }

    private var display: DeviceFieldDisplay {
        DeviceFieldDisplay.make(
            selection: selection, devices: devices, allowsAny: allowsAny, homeLoaded: homeLoaded, now: Date(),
            lastKnownName: { lastKnownNames[$0] }
        )
    }

    public var body: some View {
        let display = display
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Button { isPresented.toggle() } label: { DeviceFieldLabel(
                display: display,
                isOpen: isPresented,
                hovering: hovering
            ) }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel(label)
            .accessibilityValue(display.accessibilityValue)
            .accessibilityHint("Opens the device list")
            .help([display.title, display.detail].compactMap(\.self).joined(separator: " \u{00B7} "))
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                DevicePickerPopover(
                    selection: $selection, devices: devices, feed: feed, mode: mode, allowsAny: allowsAny,
                    allowsMultiple: allowsMultiple, suggest: suggest, homeLoaded: homeLoaded,
                    dismiss: { isPresented = false }
                )
            }

            if !display.chips.isEmpty {
                ChipRow {
                    ForEach(display.chips) { chip in
                        Chip(chip.text, systemImage: chip.glyph, style: chip.isWarning ? .warning : .neutral) {
                            selection.removeAll { $0 == chip.id }
                        }
                        .help(chip.help)
                        .accessibilityLabel(chip.help)
                        .onTapGesture {
                            if UnmappedRef.ref(in: chip.id) != nil {
                                isPresented = true
                            }
                        }
                    }
                }
            }
            if showsStateLine, let line = display.line {
                DeviceStateLineView(line: line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The closed field's one line: glyph, name, room (the room gives way before the name), chevron.
struct DeviceFieldLabel: View {
    let display: DeviceFieldDisplay
    let isOpen: Bool
    let hovering: Bool

    private var titleColor: Color {
        switch display.tone {
        case .placeholder: DesignTokens.Colors.textTertiary
        case .normal, .warning, .danger: DesignTokens.Colors.textPrimary
        }
    }

    private var glyphColor: Color {
        display.tone == .warning ? DesignTokens.Colors.warning : DesignTokens.Colors.textSecondary
    }

    private var stroke: Color {
        if isOpen {
            return DesignTokens.Colors.accent
        }
        switch display.tone {
        case .warning: return DesignTokens.Colors.warning
        case .danger: return DesignTokens.Colors.danger
        case .normal, .placeholder: return DesignTokens.Colors.border
        }
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if let glyph = display.glyph {
                Image(systemName: glyph)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(glyphColor)
                    .frame(width: DesignTokens.Metrics.DevicePicker.glyphColumn)
            }
            Text(display.title)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .layoutPriority(1)
            if let detail = display.detail {
                Text(detail)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsXS,
                    weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(height: DesignTokens.Metrics.DevicePicker.fieldHeight)
        .background(
            hovering ? DesignTokens.Colors.surfaceHover : DesignTokens.Colors.surfaceRaised,
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
        )
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            .strokeBorder(stroke, lineWidth: DesignTokens.Metrics.hairline))
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
    }
}

/// The line under the Device field (D-87): `warning` for what the owner has to fix, `danger` for an unreachable
/// device, each with the warning glyph.
struct DeviceStateLineView: View {
    let line: DeviceFieldDisplay.StateLine

    private var color: Color {
        switch line.tone {
        case .danger: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case .normal, .placeholder: DesignTokens.Colors.textSecondary
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
            if line.tone == .warning || line.tone == .danger {
                Image(systemName: DeviceFieldDisplay.warningGlyph)
                    .accessibilityHidden(true)
            }
            Text(line.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(line.text)
    }
}

/// capability → the closed Capability field (glyph and name) and its list (D-89), with the "Now" line under it
/// (D-90). The list is ``CapabilityPickerPopover``; given a ``CapabilityFieldContext`` (the inspector row passes
/// one) it lists every capability of the chosen device(s) with live values (dimmed with the reason where a Device
/// Action cannot set them). Without one it lists `capabilities` plainly. A choice is written through `selection`;
/// the inspector's binding adds the trigger's condition reset (``CapabilityChoice``) in the same edit. The stored
/// value is the same capability string as before. ``showsStateLine`` leaves the line under the field to the
/// inspector row, which shows it in place of the help line, as for the Device field.
public struct CapabilityPickerControl: View {
    @Binding private var selection: String
    private let capabilities: [Capability]
    private let label: String
    private let context: CapabilityFieldContext?
    private let showsStateLine: Bool
    @State private var isPresented = false
    @State private var hovering = false

    /// Offers exactly `capabilities` (already filtered).
    public init(_ label: String = "Capability", capabilities: [Capability], selection: Binding<String>) {
        self.init(label, capabilities: capabilities, selection: selection, context: nil, showsStateLine: true)
    }

    /// With the inspector's context: the Home, the step's devices and mode, the live feeds.
    init(
        _ label: String,
        capabilities: [Capability],
        selection: Binding<String>,
        context: CapabilityFieldContext?,
        showsStateLine: Bool
    ) {
        self.label = label
        self.capabilities = capabilities
        _selection = selection
        self.context = context
        self.showsStateLine = showsStateLine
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

    private var display: CapabilityFieldDisplay {
        CapabilityFieldDisplay.make(selection: selection, offered: capabilities, context: context)
    }

    private var nowKey: CapabilityNowKey? {
        context?.nowKey(selection: selection)
    }

    public var body: some View {
        let display = display
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Button { isPresented.toggle() } label: {
                DeviceFieldLabel(
                    display: DeviceFieldDisplay(glyph: display.glyph, title: display.title, tone: display.tone),
                    isOpen: isPresented, hovering: hovering
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .disabled(capabilities.isEmpty && selection.isEmpty && context == nil)
            .accessibilityLabel(label)
            .accessibilityValue(display.accessibilityValue)
            .accessibilityHint("Opens the capability list")
            .help(display.title)
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                CapabilityPickerPopover(
                    selection: selection, deviceSelection: context?.selection ?? [], devices: context?.devices ?? [],
                    offered: context == nil ? capabilities : nil, feed: context?.deviceFeed,
                    mode: context?.mode ?? .trigger, nowFeed: context?.nowFeed, nowKey: nowKey,
                    choose: { selection = $0 }, dismiss: { isPresented = false }
                )
            }
            if showsStateLine {
                CapabilityStateLine(display: display, nowKey: nowKey, feed: context?.nowFeed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The line under the Capability field: the warning when the capability cannot be used as chosen, else the "Now"
/// line (D-90); nothing when there is nothing to say.
struct CapabilityStateLine: View {
    let display: CapabilityFieldDisplay
    let nowKey: CapabilityNowKey?
    let feed: InspectorNowFeed?

    var body: some View {
        if let warning = display.warning {
            DeviceStateLineView(line: DeviceFieldDisplay.StateLine(text: warning, tone: .warning))
        } else if let nowKey, let feed {
            CapabilityNowLineView(key: nowKey, feed: feed)
        }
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

#Preview("Device field states (D-87, D-94)") {
    struct Demo: View {
        @State private var chosen = [PickerPreviewData.devices[0].id.rawValue]
        @State private var clash = [PickerPreviewData.devices[2].id.rawValue]
        @State private var unreachable = [PickerPreviewData.devices[1].id.rawValue]
        @State private var gone = ["homekit:00000000-0000-4000-8000-0000000000A1:00000000-0000-4000-8000-0000000000B2"]
        @State private var named = ["homekit:GONE:1"]
        @State private var open = ["$device.porch_lamp"]
        @State private var any = [AnyDeviceChoice.value]
        @State private var several = PickerPreviewData.devices.prefix(3).map(\.id.rawValue)
        @State private var loading = [PickerPreviewData.devices[0].id.rawValue]
        @State private var empty: [String] = []
        var body: some View {
            let devices = PickerPreviewData.devices
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                row("Device", devices, $chosen)
                row("Device", devices, $clash)
                row("Device", devices, $unreachable)
                row("Device", devices, $gone)
                LabeledRow("Device") {
                    DevicePickerControl(
                        devices: devices, selection: $named, allowsMultiple: false,
                        lastKnownNames: ["homekit:GONE:1": "Hall Lamp"]
                    )
                }
                row("Device", devices, $open)
                LabeledRow("Device") {
                    DevicePickerControl(devices: devices, selection: $any, allowsMultiple: false, allowsAny: true)
                }
                LabeledRow("Devices") { DevicePickerControl(devices: devices, selection: $several, mode: .action) }
                row("Device", [], $loading)
                row("Device", devices, $empty)
            }
            .frame(width: 340)
        }

        private func row(_ label: String, _ devices: [Device], _ ids: Binding<[String]>) -> some View {
            LabeledRow(label) { DevicePickerControl(devices: devices, selection: ids, allowsMultiple: false) }
        }
    }
    return ControlPreviewPair { Demo() }
}

#Preview("Capability field and Now line (D-89, D-90)") {
    struct Demo: View {
        @State private var brightness = "brightness"
        @State private var fan = "on_off"
        @State private var gone = "color_temperature"
        @State private var humidity = "battery"
        let data: InspectorData = {
            let data = InspectorData()
            data.replace(PickerPreviewData.devices)
            return data
        }()

        var body: some View {
            let devices = PickerPreviewData.devices
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                row([devices[0].id.rawValue], .trigger, $brightness)
                row([devices[1].id.rawValue], .action, $fan)
                row([devices[2].id.rawValue], .action, $gone)
                row([AnyDeviceChoice.value], .trigger, $humidity)
            }
            .frame(width: 340)
        }

        private func row(_ ids: [String], _ mode: DevicePickerMode, _ value: Binding<String>) -> some View {
            let devices = PickerPreviewData.devices
            return LabeledRow("Capability") {
                CapabilityPickerControl(
                    "Capability",
                    capabilities: AnyDeviceChoice.capabilityOptions(
                        selection: ids, devices: devices, writableOnly: mode == .action
                    ),
                    selection: value,
                    context: CapabilityFieldContext(
                        devices: devices, selection: ids, mode: mode, deviceFeed: data.feed, nowFeed: data.nowFeed
                    ),
                    showsStateLine: true
                )
            }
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
                reachable: true, lastSeen: nil, state: ["on_off": true, "brightness": 60, "battery": 80]
            ),
            Device(
                id: DeviceID(backend: "hk", accessory: "2", service: "a"), backend: "hk", name: "Ceiling Fan",
                room: "Office", type: .fan, capabilities: [.onOff], reachable: false,
                lastSeen: Date(timeIntervalSinceNow: -2 * 86400), state: ["on_off": false]
            ),
            Device(
                id: DeviceID(backend: "hk", accessory: "3", service: "a"), backend: "hk", name: "Back Door",
                room: "Kitchen", type: .lock, capabilities: [.lock, .battery], reachable: true, lastSeen: nil,
                state: ["lock": "secured", "battery": 28]
            ),
            Device(
                id: DeviceID(backend: "hk", accessory: "4", service: "a"), backend: "hk", name: "Back Door",
                room: "Kitchen", type: .sensor, capabilities: [.contact, .battery], reachable: true, lastSeen: nil,
                state: ["contact": "closed", "battery": 91]
            ),
            Device(
                id: DeviceID(backend: "hk", accessory: "5", service: "a"), backend: "hk", name: "Aqara Hub",
                room: "Living Room", type: .unknown, capabilities: [.custom("66")], reachable: true, lastSeen: nil,
                state: ["custom(66)": 3], capabilityNames: ["custom(66)": "Security System Current State"]
            ),
        ]
    }
}

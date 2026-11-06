// InspectorFieldRow — one generated CONFIGURATION row: a ``FieldSchema`` mapped to its DESIGN §8 control, bound
// to the raw config through the document so every keystroke is one coalescing undoable edit (ADR 0027 §5).

import DeviceKit
import FlowEngine
import SwiftUI

/// What every row of one action's form shares.
struct InspectorFormEnvironment {
    var context: TemplateContext
    var devices: [Device]
    var credentialNames: [String]
    var flows: [FlowChoice]
    var configIssues: [ConfigIssue]
    var controllers: TemplateControllers
    var onNewCredential: () -> Void
    var copyText: @MainActor (String) -> Void
    /// Live device values for an open device picker (`InspectorData.feed`); `nil` shows the values of `devices`.
    var deviceFeed: InspectorDeviceFeed?
    /// The last name of each device that left the Home, by stored id (`InspectorData.knownNames`, D-94).
    var lastKnownDeviceNames: [String: String] = [:]
}

struct InspectorFieldRow: View {
    let field: FieldSchema
    let actionID: ActionID
    let document: EditorDocument
    let environment: InspectorFormEnvironment

    private var config: [String: JSONValue] {
        document.action(id: actionID)?.config ?? [:]
    }

    /// Where the label sits (D-48): above the control for JSON, rules, every template and the Device Action's
    /// "Set to", which can become a template and always has its own line (D-91); in the 96 pt column for the
    /// plain single-line controls.
    enum Layout: Equatable {
        case inline, stacked

        static func `for`(kind: FieldKind, multiline _: Bool) -> Layout {
            switch kind {
            case .json, .rules, .template, .capabilityValue: .stacked
            default: .inline
            }
        }
    }

    /// The Device Event controls that replace a plain row (D-92): "Fires when" as segments or a popup with how
    /// often each choice fires, and "Range" as two number fields while what is stored is a pair (a template or
    /// typed text from an older Flow keeps the text field, so nothing stored is hidden).
    enum Wiring: Equatable {
        case standard, conditionChoice, numberPair
    }

    nonisolated static func wiring(of field: FieldSchema, in config: [String: JSONValue]) -> Wiring {
        switch (field.kind, field.coding) {
        case (.select, .deviceCondition): .conditionChoice
        case (.text, .numberPair):
            InspectorFieldCoding.isNumberPair(InspectorFieldCoding.stored(field, in: config)) ? .numberPair : .standard
        default: .standard
        }
    }

    private var isStacked: Bool {
        Layout.for(kind: field.kind, multiline: field.isMultiline) == .stacked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if isStacked {
                StackedRow(field.label, message: message) { control }
            } else {
                LabeledRow(field.label, message: message) { control }
            }
            summary
            if let deviceLine {
                // D-87: the Device field's state line takes the help line's place, only when there is something to say.
                DeviceStateLineView(line: deviceLine)
                    .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
            } else if let help {
                Text(help)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
            }
        }
    }

    // MARK: - Control mapping (DESIGN §8 "Field kinds → controls")

    @ViewBuilder
    private var control: some View {
        switch field.kind {
        case .text where Self.wiring(of: field, in: config) == .numberPair:
            NumberPairControl(
                label: field.label, unit: conditionForm.kind.unit, range: conditionForm.kind.range, value: valueBinding
            )
        case .text:
            TextFieldControl(
                field.label, text: textBinding, placeholder: field.placeholder ?? "",
                monospaced: Self.monospacedKeys.contains(field.key)
            )
        case .template:
            InspectorTemplateField(
                label: field.label, text: textBinding, context: environment.context, isMultiline: field.isMultiline,
                placeholder: field.placeholder, isInvalid: message != nil,
                controller: environment.controllers.controller(for: field.id)
            )
        case let .number(unit):
            NumberFieldControl(
                field.label, value: numberBinding, unit: unit, placeholder: field.placeholder ?? "",
                range: field.range
            )
        case .boolean:
            HStack(spacing: DesignTokens.Spacing.sp2) {
                SwitchControl(field.label, isOn: boolBinding)
                if field.warnsWhenOn, boolBinding.wrappedValue {
                    Chip("not recommended", style: .warning)
                }
            }
        case .select where Self.wiring(of: field, in: config) == .conditionChoice:
            DeviceConditionChoiceControl(label: field.label, form: conditionForm, selection: textBinding)
        case let .select(options):
            SelectControl(field.label, options: options, selection: textBinding)
        case .json:
            JSONEditor(
                value: jsonBinding,
                valueEditor: { text in
                    AnyView(InspectorTemplateField(
                        label: field.label, text: text, context: environment.context,
                        controller: TemplateEditorController()
                    ))
                },
                copyHandler: environment.copyText
            )
        case .device:
            DevicePickerControl(
                field.label, devices: environment.devices, selection: deviceBinding,
                allowsMultiple: field.allowsMultiple, allowsAny: field.allowsAnyDevice, mode: devicePickerMode,
                suggest: capability, lastKnownNames: environment.lastKnownDeviceNames, showsStateLine: false,
                feed: environment.deviceFeed
            )
        case .capability:
            CapabilityPickerControl(
                field.label,
                capabilities: AnyDeviceChoice.capabilityOptions(
                    selection: InspectorFieldCoding.deviceIDs(in: config), devices: environment.devices,
                    writableOnly: field.writableOnly
                ),
                selection: textBinding
            )
        case .flow:
            FlowPickerControl(field.label, flows: environment.flows, selection: textBinding)
        case .credential:
            CredentialPickerControl(
                field.label, names: environment.credentialNames, selection: textBinding,
                onNew: environment.onNewCredential
            )
        case .list:
            if field.listOptions.isEmpty {
                ChipsControl(field.label, items: listBinding, placeholder: field.placeholder ?? "Add…")
            } else {
                ToggleChips(label: field.label, options: field.listOptions, selection: listBinding)
            }
        case .rules:
            RulesEditor(document: document, actionID: actionID, environment: environment)
        case .duration:
            DurationControl(field.label, text: durationBinding, placeholder: field.placeholder ?? "30s")
        case .capabilityValue:
            LiveDeviceReading(feed: environment.deviceFeed, device: singleDevice) { device in
                CapabilityValueField(
                    label: field.label, capability: capability, value: valueBinding,
                    now: CapabilityValueModel.liveValue(of: capability, on: device),
                    samples: environment.context.samples
                ) {
                    InspectorTemplateField(
                        label: field.label, text: textBinding, context: environment.context,
                        placeholder: field.placeholder, isInvalid: message != nil,
                        controller: environment.controllers.controller(for: field.id)
                    )
                }
            }
            .id(capability?.stringValue ?? "")
        }
    }

    /// Text fields that hold identifiers or expressions read in monospace (DESIGN §2.1 `font.mono`).
    static let monospacedKeys: Set<String> = ["path", "table", "expression", "fail_on_status"]

    // MARK: - Messages

    /// The engine's first `invalid_config` finding on this row's keys (ADR 0027 §5: one validator), as a sentence.
    private var message: FieldMessage? {
        let keys = Set(field.writtenKeys)
        guard let issue = environment.configIssues.first(where: {
            keys.contains(InspectorFieldCoding.topLevelKey(of: $0.field))
        }) else { return nil }
        return .error(InspectorFieldMessages.text(path: issue.field, message: issue.message, field: field))
    }

    /// The Device field's state line (D-87): unreachable, no longer in this Home, needs a device.
    private var deviceLine: DeviceFieldDisplay.StateLine? {
        guard field.kind == .device else { return nil }
        return DeviceFieldDisplay.make(
            selection: InspectorFieldCoding.deviceIDs(in: config), devices: environment.devices,
            allowsAny: field.allowsAnyDevice, now: Date(), lastKnownName: { environment.lastKnownDeviceNames[$0] }
        ).line
    }

    /// The device picker's mode: a step whose capability must be writable (Device Action) dims the devices with
    /// nothing to set (D-88).
    private var devicePickerMode: DevicePickerMode {
        let type = document.action(id: actionID)?.type ?? .deviceEvent
        let writable = ActionSchemas.fields(for: type).first { $0.kind == .capability }?.writableOnly ?? false
        return writable ? .action : .trigger
    }

    /// The help line; "Set to" draws its own lines (help, or what a template must produce), because they follow
    /// the `{{ }}` button's state.
    private var help: String? {
        field.kind == .capabilityValue ? nil : field.help
    }

    /// The computed line under the row: the schedule summary (an invalid schedule shows none because the row
    /// already shows the engine's message), or when a Device Event starts the Flow, with the device's name and
    /// its reading now (D-92).
    @ViewBuilder
    private var summary: some View {
        switch field.summary {
        case .schedule:
            if case let .text(text)? = ScheduleSummary.make(config) {
                summaryText(text)
            }
        case .deviceCondition:
            LiveDeviceReading(feed: environment.deviceFeed, device: singleDevice) { device in
                if let text = InspectorFieldCoding.conditionSummary(config: config, device: device) {
                    summaryText(text)
                }
            }
        case nil:
            EmptyView()
        }
    }

    private func summaryText(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
            .accessibilityLabel("Summary: \(text)")
    }

    /// The one device this step names, as loaded (`nil` for none, several or Any device).
    private var singleDevice: Device? {
        InspectorFieldCoding.singleDevice(in: config, devices: environment.devices)
    }

    /// The trigger's "Fires when" group for this config, with the device's own names for Other characteristics.
    private var conditionForm: DeviceConditionForm {
        DeviceConditionForm(config: config, capabilityNames: singleDevice?.capabilityNames ?? [:])
    }

    private var isDeviceEvent: Bool {
        document.action(id: actionID)?.type == .deviceEvent
    }

    /// The capability chosen in this action's config (Device Action value control).
    private var capability: Capability? {
        CapabilityValueModel.capability(in: config)
    }

    // MARK: - Bindings

    private func write(_ edits: [String: JSONValue?]) {
        document.setConfig(actionID, field: field.key, edits)
    }

    /// A capability chosen in a Device Event also resets a condition that no longer fits it (D-92).
    private var textBinding: Binding<String> {
        Binding(
            get: { InspectorFieldCoding.text(field, in: config) },
            set: { text in
                var edits = InspectorFieldCoding.edits(forText: text, field: field)
                if field.kind == .capability, isDeviceEvent, let chosen = edits[field.key] {
                    edits.merge(InspectorFieldCoding.conditionEdits(choosing: chosen, in: config)) { own, _ in own }
                }
                write(edits)
            }
        )
    }

    private var numberBinding: Binding<Double?> {
        Binding(
            get: { InspectorFieldCoding.effective(field, in: config)?.doubleValue },
            set: { write([field.key: $0.map(JSONValue.number)]) }
        )
    }

    private var boolBinding: Binding<Bool> {
        Binding(
            get: { InspectorFieldCoding.effective(field, in: config)?.boolValue ?? false },
            set: { write([field.key: .bool($0)]) }
        )
    }

    private var valueBinding: Binding<JSONValue?> {
        Binding(
            get: { InspectorFieldCoding.stored(field, in: config) },
            set: { value in
                var edits: [String: JSONValue?] = [:]
                edits[field.key] = .some(value)
                write(edits)
            }
        )
    }

    private var jsonBinding: Binding<JSONValue> {
        Binding(
            get: { InspectorFieldCoding.effective(field, in: config) ?? [:] },
            set: { write([field.key: $0]) }
        )
    }

    private var listBinding: Binding<[String]> {
        Binding(
            get: { FieldValueCoding.strings(from: InspectorFieldCoding.effective(field, in: config)) },
            set: { write([field.key: $0.isEmpty ? nil : FieldValueCoding.json(fromStrings: $0)]) }
        )
    }

    private var durationBinding: Binding<String> {
        Binding(
            get: { FieldValueCoding.durationText(from: InspectorFieldCoding.stored(field, in: config)) },
            set: {
                let value = FieldValueCoding.json(fromDurationText: $0)
                write([field.key: value.isNull ? nil : value])
            }
        )
    }

    /// A device choice also resets a capability the new devices do not offer (mockup 02 `device` pick).
    private var deviceBinding: Binding<[String]> {
        Binding(
            get: { InspectorFieldCoding.deviceIDs(in: config) },
            set: { ids in
                var edits = InspectorFieldCoding.edits(forDevices: ids, field: field)
                let chosen = environment.devices.filter { ids.contains($0.id.rawValue) }
                let capabilityField = ActionSchemas.fields(for: document.action(id: actionID)?.type ?? .deviceEvent)
                    .first { $0.kind == .capability }
                let offered = AnyDeviceChoice.capabilityOptions(
                    selection: ids, devices: environment.devices,
                    writableOnly: capabilityField?.writableOnly ?? false
                )
                let current = config["capability"]?.stringValue ?? ""
                let resolved = !chosen.isEmpty || (AnyDeviceChoice.isAny(ids) && !environment.devices.isEmpty)
                if resolved, !offered.contains(where: { $0.stringValue == current }) {
                    let capability = offered.first.map { JSONValue.string($0.stringValue) }
                    edits["capability"] = .some(capability)
                    if isDeviceEvent {
                        edits.merge(InspectorFieldCoding.conditionEdits(choosing: capability, in: config)) { own, _ in
                            own
                        }
                    }
                }
                write(edits)
            }
        )
    }
}

/// Hands `content` the step's device as it is now: from the live feed while this view is on screen (it watches
/// the feed, so a reading reaches the "Set to" mark and the "Fires when" sentence without rebuilding the form),
/// else as loaded. Only this view reads the feed, so a sensor reading redraws the line, not the form.
struct LiveDeviceReading<Content: View>: View {
    let feed: InspectorDeviceFeed?
    let device: Device?
    @ViewBuilder let content: (Device?) -> Content

    var body: some View {
        content(live)
            .onAppear { feed?.watch() }
            .onDisappear { feed?.unwatch() }
    }

    private var live: Device? {
        guard let device else { return nil }
        return feed?.devices.first { $0.id == device.id } ?? device
    }
}

/// A `.list` field with fixed options: one toggle chip per option (mockup 02 `list` with `options`), matched
/// case-insensitively so `mon` and `Mon` are the same day.
struct ToggleChips: View {
    let label: String
    let options: [FieldKind.Option]
    @Binding var selection: [String]

    var body: some View {
        ChipRow {
            ForEach(options) { option in
                let isOn = selection.contains { $0.caseInsensitiveCompare(option.value) == .orderedSame }
                Button {
                    selection = isOn
                        ? selection.filter { $0.caseInsensitiveCompare(option.value) != .orderedSame }
                        : selection + [option.value]
                } label: {
                    Chip(option.title, style: isOn ? .accent : .neutral)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label) \(option.title)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

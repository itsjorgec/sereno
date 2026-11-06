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
    /// Live device values for an open device or capability picker (`InspectorData.feed`); `nil` shows the values
    /// of `devices`.
    var deviceFeed: InspectorDeviceFeed?
    /// The chosen capability's live value (`InspectorData.nowFeed`): the "Now" line, the "Set to" mark and the
    /// "Fires when" sentence; `nil` shows the values of `devices`.
    var nowFeed: InspectorNowFeed?
    /// The last name of each device that left the Home, by stored id (`InspectorData.knownNames`, D-94).
    var lastKnownDeviceNames: [String: String] = [:]
    /// The Home has answered, so an empty device list is the Home's (`InspectorData.isHomeLoaded`, D-94).
    var homeLoaded = false
    /// The Device Event value row is a text field, as decided when it appeared (``DeviceEventValueStyle``).
    var deviceValueAsText = false
}

struct InspectorFieldRow: View {
    let field: FieldSchema
    let actionID: ActionID
    let document: EditorDocument
    let environment: InspectorFormEnvironment
    /// The Device Event Threshold or Value is in its template field (the `{{ }}` button is on).
    @State private var prefersTemplate = false
    /// The value the Threshold held when `{{ }}` was pressed, brought back if the template is left unusable.
    @State private var valueBeforeTemplate: JSONValue?

    private var config: [String: JSONValue] {
        document.action(id: actionID)?.config ?? [:]
    }

    /// Where the label sits, the one rule for it (D-15, D-48): above the control for JSON, rules, every template
    /// (one-line or multi-line) and the Device Action's "Set to", which can become a template and always has its
    /// own line (D-91); in the 96 pt column for the plain single-line controls.
    enum Layout: Equatable {
        case inline, stacked

        static func `for`(kind: FieldKind) -> Layout {
            switch kind {
            case .json, .rules, .template, .capabilityValue: .stacked
            default: .inline
            }
        }
    }

    /// The Device Event controls that replace a plain row (D-92): "Fires when" as segments or a popup with how
    /// often each choice fires, and "Range" as two number fields while what is stored is a pair (a template or
    /// typed text from an older Flow keeps the text field, so nothing stored is hidden). `valueAsText` keeps the
    /// text field while it is edited, even once the text reads as a pair (``DeviceEventValueStyle``). Threshold and
    /// Value are a number field with the `{{ }}` button (``ThresholdValueField``).
    enum Wiring: Equatable {
        case standard, conditionChoice, numberPair, numberOrTemplate
    }

    nonisolated static func wiring(
        of field: FieldSchema, in config: [String: JSONValue], valueAsText: Bool = false
    ) -> Wiring {
        switch (field.kind, field.coding) {
        case (.select, .deviceCondition): .conditionChoice
        case (.number, .typedLiteral) where field.isTemplateCapable: .numberOrTemplate
        case (.text, .numberPair):
            !valueAsText && InspectorFieldCoding.isNumberPair(InspectorFieldCoding.stored(field, in: config))
                ? .numberPair : .standard
        default: .standard
        }
    }

    /// Stacked for the kinds of ``Layout``, and for a Threshold or Value while it is a template field (D-48).
    private var isStacked: Bool {
        Layout.for(kind: field.kind) == .stacked || showsValueTemplate
    }

    /// The Threshold or Value shows its template field: the `{{ }}` button is on, or the stored value is one only
    /// text can show.
    private var showsValueTemplate: Bool {
        Self.wiring(of: field, in: config) == .numberOrTemplate && DeviceConditionForm.showsTemplate(
            InspectorFieldCoding.stored(field, in: config), prefersTemplate: prefersTemplate
        )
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
            } else if field.kind == .capability {
                // D-90: the Capability field's warning or "Now" line sits where the Device field's state line does.
                CapabilityStateLine(
                    display: CapabilityFieldDisplay.make(
                        selection: textBinding.wrappedValue, offered: capabilityOptions, context: capabilityContext
                    ),
                    nowKey: capabilityContext.nowKey(selection: textBinding.wrappedValue),
                    feed: environment.nowFeed
                )
                .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
            } else if let help {
                Text(help)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
            }
        }
        // The "Fires when" sentence may be empty, so its reading is watched from the row, which always renders.
        .watchingNowFeed(environment.nowFeed, key: field.summary == .deviceCondition ? nowKey : nil)
        // Once the template field shows (a stored template, or one an undo brings back) it stays until `{{ }}` is
        // pressed, so typing a number into it never swaps it for the number field under the cursor (as "Set to").
        .onChange(of: showsValueTemplate, initial: true) { _, shows in
            if shows {
                prefersTemplate = true
            }
        }
    }

    // MARK: - Control mapping (DESIGN §8 "Field kinds → controls")

    @ViewBuilder
    private var control: some View {
        switch field.kind {
        case .text where Self.wiring(
            of: field, in: config, valueAsText: environment.deviceValueAsText
        ) == .numberPair:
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
                label: field.label, text: textBinding, context: fieldContext, isMultiline: field.isMultiline,
                placeholder: field.placeholder, isInvalid: message != nil,
                controller: environment.controllers.controller(for: field.id)
            )
        case .number where Self.wiring(of: field, in: config) == .numberOrTemplate:
            ThresholdValueField(
                label: field.label, form: conditionForm, showsTemplate: showsValueTemplate, number: numberBinding,
                placeholder: field.placeholder ?? "", toggle: toggleValueTemplate
            ) {
                InspectorTemplateField(
                    label: field.label, text: textBinding, context: environment.context,
                    placeholder: field.placeholder, isInvalid: message != nil,
                    controller: environment.controllers.controller(for: field.id)
                )
            }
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
        case let .select(options) where field.coding == .deviceActionMode:
            // ADR 0033 §5, D-95: Set state · Get state as segments; VoiceOver reads the row's label and the choice.
            SegmentedControl(
                selection: textBinding, options: options.map(\.value), accessibilityLabel: field.label
            ) { value in
                field.kind.title(forValue: value) ?? value
            }
            .accessibilityValue(field.kind.title(forValue: textBinding.wrappedValue) ?? "")
        case .select where Self.wiring(of: field, in: config) == .conditionChoice:
            DeviceConditionChoiceControl(label: field.label, form: conditionForm, selection: textBinding)
        case let .select(options):
            SelectControl(field.label, options: options, selection: textBinding)
        case .json:
            JSONEditor(
                value: jsonBinding,
                valueEditor: { text in
                    AnyView(InspectorTemplateField(
                        label: field.label, text: text, context: fieldContext,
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
                feed: environment.deviceFeed, homeLoaded: environment.homeLoaded
            )
        case .capability:
            CapabilityPickerControl(
                field.label, capabilities: capabilityOptions, selection: textBinding, context: capabilityContext,
                showsStateLine: false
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
            LiveCapabilityReading(feed: environment.nowFeed, device: singleDevice, capability: capability) { device in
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
            .watchingNowFeed(environment.nowFeed, key: nowKey)
            .id(capability?.stringValue ?? "")
        }
    }

    /// The template context of this row: the action's, plus `item` in a Store's Row while "For each" is set
    /// (ADR 0033 §4, ``TemplateContext/forField(_:type:config:)``).
    private var fieldContext: TemplateContext {
        environment.context.forField(field.key, type: actionType, config: config)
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
            allowsAny: field.allowsAnyDevice, homeLoaded: environment.homeLoaded, now: Date(),
            lastKnownName: { environment.lastKnownDeviceNames[$0] }
        ).line
    }

    /// The device picker's mode: a step whose capability must be writable (Device Action) dims the devices with
    /// nothing to set (D-88).
    /// A Device Action in Get state reads, so it offers every device, as a trigger does (ADR 0033 §5).
    private var devicePickerMode: DevicePickerMode {
        CapabilityChoice.writableOnly(type: actionType, config: config) ? .action : .trigger
    }

    /// The help line; "Set to" draws its own lines (help, or what a template must produce), because they follow
    /// the `{{ }}` button's state, and a Threshold or Value in its template field says what it must produce.
    private var help: String? {
        field.kind == .capabilityValue || showsValueTemplate ? nil : field.help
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
            LiveCapabilityReading(feed: environment.nowFeed, device: singleDevice, capability: capability) { device in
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

    /// The (device, capability) the "Set to" mark and the "Fires when" sentence follow, `nil` without one device.
    private var nowKey: CapabilityNowKey? {
        InspectorNowFeed.key(device: singleDevice, capability: capability)
    }

    /// The one device this step names, as loaded (`nil` for none, several or Any device).
    private var singleDevice: Device? {
        InspectorFieldCoding.singleDevice(in: config, devices: environment.devices)
    }

    /// The trigger's "Fires when" group for this config, with the device's own names for Other characteristics.
    private var conditionForm: DeviceConditionForm {
        DeviceConditionForm(config: config, capabilityNames: singleDevice?.capabilityNames ?? [:])
    }

    private var actionType: ActionType {
        document.action(id: actionID)?.type ?? .deviceEvent
    }

    /// The Capability field's options for the chosen device(s) (Controls only where the step sets a value).
    private var capabilityOptions: [Capability] {
        AnyDeviceChoice.capabilityOptions(
            selection: InspectorFieldCoding.deviceIDs(in: config), devices: environment.devices,
            writableOnly: field.writableOnly
        )
    }

    /// What the Capability field and its line need beyond the options (D-89, D-90).
    private var capabilityContext: CapabilityFieldContext {
        CapabilityFieldContext(
            devices: environment.devices, selection: InspectorFieldCoding.deviceIDs(in: config),
            mode: devicePickerMode, deviceFeed: environment.deviceFeed, nowFeed: environment.nowFeed
        )
    }

    /// The capability chosen in this action's config (Device Action value control).
    private var capability: Capability? {
        CapabilityValueModel.capability(in: config)
    }

    // MARK: - Bindings

    /// The `{{ }}` button of a Threshold or Value, by the rules of "Set to": switching to the template keeps the
    /// stored value as its text and writes nothing; switching back is one edit, keeping a number the capability
    /// accepts, else the number held before, else nothing
    /// (``DeviceConditionForm/leavingTemplate(current:remembered:)``).
    private func toggleValueTemplate() {
        let stored = InspectorFieldCoding.stored(field, in: config)
        if showsValueTemplate {
            prefersTemplate = false
            valueBinding.wrappedValue = conditionForm.leavingTemplate(current: stored, remembered: valueBeforeTemplate)
        } else {
            valueBeforeTemplate = stored
            prefersTemplate = true
        }
    }

    private func write(_ edits: [String: JSONValue?]) {
        document.setConfig(actionID, field: field.key, edits)
    }

    /// A capability chosen in a Device Event also resets a condition that no longer fits it, in the same edit
    /// (``CapabilityChoice``, D-92).
    private var textBinding: Binding<String> {
        Binding(
            get: { InspectorFieldCoding.text(field, in: config) },
            set: { text in
                if field.coding == .deviceActionMode {
                    // One switch, one undo step: never merged with a quick switch back or the next edit.
                    let edits = CapabilityChoice.edits(choosingMode: text, in: config, devices: environment.devices)
                    if !edits.isEmpty {
                        document.endCoalescing()
                        write(edits)
                        document.endCoalescing()
                    }
                } else if field.kind == .capability {
                    write(CapabilityChoice.edits(
                        choosing: text, in: config, type: actionType,
                        capabilityNames: singleDevice?.capabilityNames ?? [:]
                    ))
                } else {
                    write(InspectorFieldCoding.edits(forText: text, field: field))
                }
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

    /// A device choice also picks a capability the new devices offer when they lack the stored one, with the
    /// trigger's condition rule, in the same edit (``CapabilityChoice``, mockup 02 `device` pick).
    private var deviceBinding: Binding<[String]> {
        Binding(
            get: { InspectorFieldCoding.deviceIDs(in: config) },
            set: { ids in
                write(CapabilityChoice.edits(
                    choosingDevices: ids, field: field, in: config, type: actionType, devices: environment.devices
                ))
            }
        )
    }
}

/// Hands `content` the step's one device with the chosen capability's reading as it is now, from the "Now" feed,
/// so the "Set to" mark and the "Fires when" sentence move with a reading without the device list being
/// republished or the form rebuilt (only this view's body reads the feed). It does not watch the key itself: the
/// content can be empty, and modifiers on empty content may never appear or disappear. The row watches with
/// ``NowFeedWatchModifier`` on a view that always renders.
struct LiveCapabilityReading<Content: View>: View {
    let feed: InspectorNowFeed?
    let device: Device?
    let capability: Capability?
    @ViewBuilder let content: (Device?) -> Content

    var body: some View {
        content(feed?.reading(capability, on: device) ?? device)
    }
}

/// Watches `key` on the "Now" feed while the view is on screen, the key the Capability field's "Now" line watches
/// too; hiding the view or changing the key releases exactly the key watched (``NowFeedWatch``).
struct NowFeedWatchModifier: ViewModifier {
    let feed: InspectorNowFeed?
    let key: CapabilityNowKey?
    @State private var watch = NowFeedWatch()

    func body(content: Content) -> some View {
        content
            .onAppear { watch.show(key, on: feed) }
            .onDisappear { watch.hide(on: feed) }
            .onChange(of: key) { _, new in watch.show(new, on: feed) }
    }
}

extension View {
    /// See ``NowFeedWatchModifier``.
    func watchingNowFeed(_ feed: InspectorNowFeed?, key: CapabilityNowKey?) -> some View {
        modifier(NowFeedWatchModifier(feed: feed, key: key))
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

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
    var problems: InspectorProblems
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
    var viewState: InspectorViewState
    /// `.grid` in the HTTP Request tabs (D-138), `.compact` everywhere else (D-137).
    var keyValueStyle: KeyValueEditor.Style = .compact
}

struct InspectorFieldRow: View {
    let field: FieldSchema
    let actionID: ActionID
    let document: EditorDocument
    let environment: InspectorFormEnvironment
    /// The Device Event Threshold or Value's `{{ }}` state and the number held when it was pressed, both for the
    /// capability they were set under (``ThresholdTemplateMemory``).
    @State private var templateMemory = ThresholdTemplateMemory()

    /// The step's config as the form shows it: a legacy `custom(<UUID>)` capability reads as what it became on the
    /// chosen devices (ADR 0034 §7, ``InspectorFieldCoding/resolvingLegacyCapability(in:devices:)``).
    private var config: [String: JSONValue] {
        InspectorFieldCoding.resolvingLegacyCapability(in: storedConfig, devices: environment.devices)
    }

    private var storedConfig: [String: JSONValue] {
        document.action(id: actionID)?.config ?? [:]
    }

    /// Where the label sits, the one rule for it (D-15, D-48): above the control for JSON, rules, every template
    /// (one-line or multi-line) and the Device Action's "Set to", which can become a template and always has its
    /// own line (D-91); in the 96 pt column for the plain single-line controls.
    enum Layout: Equatable {
        /// `section`: a key/value section draws its own label line (D-137).
        case inline, stacked, section

        static func `for`(kind: FieldKind) -> Layout {
            switch kind {
            case .json: .section
            case .rules, .template, .capabilityValue: .stacked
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
    private var layout: Layout {
        showsValueTemplate ? .stacked : Layout.for(kind: field.kind)
    }

    private var isStacked: Bool {
        layout != .inline
    }

    /// The Threshold or Value shows its template field: the `{{ }}` button is on, or the stored value is one only
    /// text can show.
    private var showsValueTemplate: Bool {
        Self.wiring(of: field, in: config) == .numberOrTemplate && DeviceConditionForm.showsTemplate(
            InspectorFieldCoding.stored(field, in: config),
            prefersTemplate: templateMemory.prefersTemplate(for: templateKey)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            switch layout {
            case .section:
                control.disabled(field.isDisabled)
            case .stacked:
                StackedRow(field.label) { control.disabled(field.isDisabled) }
            case .inline where field.switchLabelAfter:
                // D-144: the label column empty, the switch, then its text on the same line.
                LabeledRow("") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        control.disabled(field.isDisabled)
                            .accessibilityHint(field.help ?? "")
                        Text(field.label)
                            .font(DesignTokens.Typography.body)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                }
            case .inline:
                LabeledRow(field.label) { outlined(control.disabled(field.isDisabled)) }
            }
            InspectorFieldProblems(problems: messages)
                .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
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
            if let secondary = field.secondaryHelp {
                Text(secondary)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, isStacked ? 0 : InspectorMetrics.controlInset)
            }
        }
        // The "Fires when" sentence may be empty, so its reading is watched from the row, which always renders.
        .watchingNowFeed(environment.nowFeed, key: field.summary == .deviceCondition ? nowKey : nil)
        // Once the template field shows (a stored template, or one an undo brings back) it stays until `{{ }}` is
        // pressed, so typing a number into it never swaps it for the number field under the cursor (as "Set to").
        // Per capability: another capability starts from its own stored value, as "Set to" does (`.id`).
        .onChange(of: showsValueTemplate, initial: true) { _, shows in
            if shows {
                templateMemory.keepTemplate(for: templateKey)
            }
        }
        // A template kept across a capability change shows all along, so the line above does not fire for it.
        .onChange(of: watchedTemplateKey) { _, key in
            if let key, showsValueTemplate {
                templateMemory.keepTemplate(for: key)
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
            FieldTextInput(
                text: textBinding, prompt: field.placeholder ?? "", accessibilityName: field.label,
                monospaced: Self.monospacedKeys.contains(field.key), severity: severity
            )
        case .template:
            InspectorTemplateField(
                label: field.label, text: textBinding, context: fieldContext, isMultiline: field.isMultiline,
                placeholder: field.placeholder, isInvalid: isInvalid,
                controller: environment.controllers.controller(for: field.id)
            )
        case .number where Self.wiring(of: field, in: config) == .numberOrTemplate:
            ThresholdValueField(
                label: field.label, form: conditionForm, showsTemplate: showsValueTemplate, number: numberBinding,
                placeholder: field.placeholder ?? "", toggle: toggleValueTemplate
            ) {
                InspectorTemplateField(
                    label: field.label, text: textBinding, context: environment.context,
                    placeholder: field.placeholder, isInvalid: isInvalid,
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
        case let .select(options) where field.prefersSegments:
            SegmentedControl(
                selection: Binding(
                    get: { InspectorFieldCoding.text(field, in: config) }, set: { textBinding.wrappedValue = $0 }
                ),
                options: options.map(\.value), accessibilityLabel: field.label, density: .dense
            ) { value in
                field.kind.title(forValue: value) ?? value
            }
            .fixedSize()
        case .select where Self.wiring(of: field, in: config) == .conditionChoice:
            DeviceConditionChoiceControl(label: field.label, form: conditionForm, selection: textBinding)
        case let .select(options):
            SelectControl(field.label, options: options, selection: textBinding)
        case .json:
            KeyValueEditor(
                field: field, style: environment.keyValueStyle, actionID: actionID, document: document,
                state: environment.viewState, context: fieldContext, controllers: environment.controllers,
                copyText: environment.copyText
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
                    label: field.label, capability: capability, value: valueBinding, deviceType: chosenDeviceType,
                    deviceRange: chosenDeviceRange,
                    now: CapabilityValueModel.liveValue(of: capability, on: device),
                    samples: environment.context.samples
                ) {
                    InspectorTemplateField(
                        label: field.label, text: textBinding, context: environment.context,
                        placeholder: field.placeholder, isInvalid: isInvalid,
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

    /// The type the chosen devices share, `nil` when they differ or none is in the Home: narrows "Set to" to the
    /// words those devices can take (ADR 0034 §5).
    private var chosenDeviceType: DeviceType? {
        let ids = InspectorFieldCoding.deviceIDs(in: config)
        return CapabilityChoice.sharedType(of: environment.devices.filter { ids.contains($0.id.rawValue) })
    }

    /// The range the chosen devices report for the capability (one device's, or the one they share), `nil` for
    /// "Any device" or when any of them reports none: "Set to"'s slider then keeps the static bounds (D-115).
    private var chosenDeviceRange: CapabilityRange? {
        CapabilityValueModel.deviceRange(
            of: capability, selection: InspectorFieldCoding.deviceIDs(in: config), devices: environment.devices
        )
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
        let key = templateKey
        if showsValueTemplate {
            let kept = templateMemory.leaving(current: stored, form: conditionForm, for: key)
            templateMemory.leaveTemplate(for: key)
            valueBinding.wrappedValue = kept
        } else {
            templateMemory.enterTemplate(remembering: stored, for: key)
        }
    }

    /// What the Threshold or Value's `{{ }}` state belongs to.
    private var templateKey: ThresholdTemplateMemory.Key {
        ThresholdTemplateMemory.Key(config: config)
    }

    /// ``templateKey`` on the Threshold or Value row only; every other row watches nothing.
    private var watchedTemplateKey: ThresholdTemplateMemory.Key? {
        Self.wiring(of: field, in: config) == .numberOrTemplate ? templateKey : nil
    }

    /// Writes `edits`; with a legacy capability still stored, the capability the form shows goes with them.
    private func write(_ edits: [String: JSONValue?]) {
        document.setConfig(actionID, field: field.key, InspectorFieldCoding.storingResolvedCapability(
            edits, in: storedConfig, devices: environment.devices
        ))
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
                        capabilityNames: singleDevice?.capabilityNames ?? [:], deviceType: chosenDeviceType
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

/// The `{{ }}` state of a Device Event's Threshold or Value row (D-92), kept for the capability it was set under,
/// as "Set to" keeps its own per capability (its control is re-identified by capability). A capability change, or a
/// condition that leaves the conditions with the button ("is between", "changes") and comes back, starts over: the
/// row shows what is stored (a template keeps the template field, a number the number field) and nothing
/// remembered under another capability is brought back (60 % never comes back as 60 °C). Between the threshold
/// conditions and "becomes exactly" the capability, and so the unit, is the same, so the state is kept. View state
/// only: what a capability change does to the stored value stays ``CapabilityChoice``'s.
/// The row's problems (D-137): its lines and the outline of its control.
extension InspectorFieldRow {
    /// The problems drawn under this row, each once (D-137).
    private var messages: [InspectorProblem] {
        environment.problems.messages(forKeys: field.writtenKeys)
    }

    private var severity: FieldMessage.Severity? {
        switch messages.map(\.severity).min() {
        case .error?: .error
        case .warning?: .warning
        default: nil
        }
    }

    private var isInvalid: Bool {
        severity != nil
    }

    /// The field outline for a problem (D-137); text fields and template editors draw their own.
    @ViewBuilder
    private func outlined(_ content: some View) -> some View {
        switch field.kind {
        case .number, .duration, .select, .device, .capability, .flow, .credential:
            if let severity {
                content.overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(
                            severity == .error ? DesignTokens.Colors.danger : DesignTokens.Colors.warning,
                            lineWidth: DesignTokens.Metrics.hairline
                        )
                        .allowsHitTesting(false)
                }
            } else {
                content
            }
        default:
            content
        }
    }

    // The Device field's state line (D-87): unreachable, no longer in this Home, needs a device.
}

struct ThresholdTemplateMemory: Equatable {
    /// The capability as stored, and whether the condition has the `{{ }}` button.
    struct Key: Equatable {
        var capability: String?
        var offersTemplate: Bool

        init(config: [String: JSONValue]) {
            capability = config["capability"]?.stringValue
            offersTemplate = DeviceConditionForm(config: config).offersTemplate
        }
    }

    private var key: Key?
    private var prefers = false
    private var remembered: JSONValue?

    /// Whether the `{{ }}` button is on for `key` (never for another key's state).
    func prefersTemplate(for key: Key) -> Bool {
        self.key == key && prefers
    }

    /// The number held when `{{ }}` was pressed under `key`, else nothing.
    func remembered(for key: Key) -> JSONValue? {
        self.key == key ? remembered : nil
    }

    /// The value the row writes when `{{ }}` brings the number field back: the stored value when the capability
    /// accepts it, else the number remembered under this key when the current capability and its range accept it,
    /// else nothing (``DeviceConditionForm/leavingTemplate(current:remembered:)``).
    func leaving(current: JSONValue?, form: DeviceConditionForm, for key: Key) -> JSONValue? {
        form.leavingTemplate(current: current, remembered: remembered(for: key))
    }

    /// `{{ }}` pressed on: remember what was stored.
    mutating func enterTemplate(remembering value: JSONValue?, for key: Key) {
        self = ThresholdTemplateMemory(key: key, prefers: true, remembered: value)
    }

    /// The template field shows (a stored template, or one an undo brought back): keep it until `{{ }}` is pressed.
    mutating func keepTemplate(for key: Key) {
        if self.key != key {
            self = ThresholdTemplateMemory(key: key)
        }
        prefers = true
    }

    /// `{{ }}` pressed off.
    mutating func leaveTemplate(for key: Key) {
        self = ThresholdTemplateMemory(key: key)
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

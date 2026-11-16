// CustomCapabilitySheet — the custom capability editor (D-131, ADR 0037 §1 to §3): 440 pt, fitted, over the scrim.
// Header "Custom capability", "On N devices" and the full UUID with a copy control (D-129). Rows with right-aligned
// 96 pt labels: Name (help "HomeKit calls it “…”."), Unit (76 pt), Kind (Toggle · Number · Text · List, pre-selected
// from HomeKit's metadata), Range and Step for a Number, the Values table for a List, Treat as (only matching
// capabilities, "Readings · …" then "Controls · needs Writable", the controls disabled until Writable is on), Writable
// (the warning line; disabled when HomeKit marks it read only) and Hidden, both switches with "On" / "Off" beside them.
// Validation shows inline in `danger`. The footer's first line names the devices ("Used by: …", "×2" for repeats) and
// "· N Flows", one line truncated, everything in its tooltip; under it Cancel · Save (↩), right-aligned. A save that
// changes Kind or Treat as while Flows rely on the treated slug first shows the D-105 confirm
// listing them. Also the Remove name confirm and the one-line paste sheet (D-130).
//
// `CustomCapabilityDraft` is the sheet's state as a pure value, so defaults, validation and Treat-as filtering are
// tested without a view (`CustomCapabilitySheetTests`).

import DeviceKit
import FlowEngine
import SwiftUI

// MARK: - Draft (pure)

struct CustomCapabilityDraft: Equatable {
    enum KindChoice: String, CaseIterable, Sendable, Hashable {
        case toggle, number, text, list

        var title: String {
            switch self {
            case .toggle: "Toggle"
            case .number: "Number"
            case .text: "Text"
            case .list: "List"
            }
        }

        init(_ kind: CapabilityAlias.Kind) {
            switch kind {
            case .toggle: self = .toggle
            case .number: self = .number
            case .text: self = .text
            case .list: self = .list
            }
        }
    }

    struct ListRow: Identifiable, Equatable {
        let id = UUID()
        var raw: String
        var label: String
    }

    /// The fields a validation line sits under.
    enum Field: Hashable {
        case name, unit, range, step, values, treatAs
    }

    let characteristic: String
    /// The stored alias, `nil` for an unnamed row.
    let original: CapabilityAlias?
    let homeKitName: String?
    let metadata: HAPMetadata?
    /// HomeKit marks it read-only on every device that reports it: Writable stays off and disabled (D-113).
    let isReadOnly: Bool

    var name: String
    var unit: String
    var kind: KindChoice
    var minimum: String
    var maximum: String
    var step: String
    var listRows: [ListRow]
    var treatAs: Capability?
    var writable: Bool
    var hidden: Bool
    /// The user has typed in Name: an empty name is reported from then on (not before, on an unnamed row).
    var nameTouched = false

    init(row: CustomCapabilityRow) {
        characteristic = row.id
        original = row.alias
        homeKitName = row.homeKitName
        metadata = row.metadata
        isReadOnly = row.isReadOnly
        let alias = row.alias
        name = alias?.name ?? row.homeKitName ?? ""
        unit = alias?.unit ?? (alias == nil ? CapabilityAlias.defaultUnit(for: row.metadata) : nil) ?? ""
        let start = alias?.kind ?? CapabilityAlias.defaultKind(for: row.metadata)
        kind = KindChoice(start)
        (minimum, maximum, step) = ("", "", "")
        listRows = []
        treatAs = alias?.treatAs
        writable = (alias?.writable ?? false) && !row.isReadOnly
        hidden = alias?.hidden ?? false
        fill(from: start)
    }

    /// The placeholder an unnamed row shows and the help line quotes: HomeKit's name, else the D-89 fallback.
    var homeKitCalls: String {
        homeKitName ?? Capability.custom(characteristic).displayName
    }

    /// "HomeKit calls it “Vibration level”." (D-131).
    var nameHelp: String {
        "HomeKit calls it “\(homeKitCalls)”."
    }

    /// "from HomeKit’s valid values: 0, 1, 2" when the metadata lists them.
    var validValuesHint: String? {
        guard let values = metadata?.validValues, !values.isEmpty else { return nil }
        return "from HomeKit’s valid values: " + values.map(String.init).joined(separator: ", ")
    }

    // MARK: Kind

    /// Picks a Kind; a Number or a List with nothing typed yet takes HomeKit's range or valid values.
    mutating func setKind(_ choice: KindChoice) {
        kind = choice
        switch choice {
        case .number where minimum.isEmpty && maximum.isEmpty && step.isEmpty:
            if let metadata {
                fill(from: .number(min: metadata.minValue, max: metadata.maxValue, step: metadata.stepValue))
            }
        case .list where listRows.isEmpty:
            if let values = metadata?.validValues, !values.isEmpty {
                listRows = values.map { ListRow(raw: String($0), label: "") }
            }
        default:
            break
        }
        dropMismatchedTreatAs()
    }

    mutating func setUnit(_ text: String) {
        unit = text
        dropMismatchedTreatAs()
    }

    mutating func addListValue() {
        listRows.append(ListRow(raw: "", label: ""))
    }

    mutating func removeListValue(_ id: UUID) {
        listRows.removeAll { $0.id == id }
    }

    /// A Treat as the new kind or unit no longer agrees with is cleared, so the popup never shows a choice it does
    /// not list.
    private mutating func dropMismatchedTreatAs() {
        if let treatAs, !CapabilityAlias.agrees(treatAs, kind: aliasKind ?? .text, unit: trimmedUnit) {
            self.treatAs = nil
        }
    }

    private mutating func fill(from kind: CapabilityAlias.Kind) {
        switch kind {
        case let .number(min, max, step):
            minimum = min.map(CapabilityValueFormatter.numberText) ?? ""
            maximum = max.map(CapabilityValueFormatter.numberText) ?? ""
            self.step = step.map(CapabilityValueFormatter.numberText) ?? ""
        case let .list(values):
            listRows = values.map { ListRow(raw: $0.raw, label: $0.label) }
        case .toggle, .text:
            break
        }
    }

    // MARK: The alias

    private var trimmedUnit: String? {
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A number field's value: empty is `nil`; text that is not a number is `.failure`.
    private static func number(_ text: String) -> Result<Double?, NumberError> {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .success(nil) }
        guard let value = Double(trimmed), value.isFinite else { return .failure(NumberError()) }
        return .success(value)
    }

    private struct NumberError: Error {}

    /// The Kind as typed; `nil` while a Range or Step field is not a number.
    var aliasKind: CapabilityAlias.Kind? {
        switch kind {
        case .toggle: return .toggle
        case .text: return .text
        case .list:
            return .list(listRows.map {
                CapabilityAlias.ListValue(
                    raw: $0.raw.trimmingCharacters(in: .whitespacesAndNewlines),
                    label: $0.label.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            })
        case .number:
            guard case let .success(min) = Self.number(minimum), case let .success(max) = Self.number(maximum),
                  case let .success(step) = Self.number(step) else { return nil }
            return .number(min: min, max: max, step: step)
        }
    }

    /// The alias Save writes; `nil` while a number field is not a number.
    var alias: CapabilityAlias? {
        guard let aliasKind else { return nil }
        return CapabilityAlias(
            characteristic: characteristic, name: name, unit: trimmedUnit, kind: aliasKind, treatAs: treatAs,
            writable: writable && !isReadOnly, hidden: hidden
        )
    }

    // MARK: Validation

    /// The lines under each field, in `danger`: the alias's own problems, the table-level name clash, numbers that do
    /// not parse, and a control chosen as Treat as with Writable off.
    func messages(otherNames: [String]) -> [Field: [String]] {
        var messages: [Field: [String]] = [:]
        func add(_ field: Field, _ text: String) {
            messages[field, default: []].append(text)
        }
        guard let alias else {
            add(.range, CapabilityAlias.Problem.numberNotFinite.message)
            return messages
        }
        for problem in CustomCapabilitiesModel.problems(of: alias, otherNames: otherNames) {
            // An unnamed row's empty name is not reported before the user types in it.
            if problem == .nameEmpty, !nameTouched, original == nil {
                continue
            }
            add(Self.field(for: problem), problem.message)
        }
        if let treatAs, treatAs.isWritable, !alias.writable {
            add(.treatAs, "Turn Writable on to treat it as a control.")
        }
        return messages
    }

    /// The field a problem's line sits under.
    static func field(for problem: CapabilityAlias.Problem) -> Field {
        switch problem {
        case .characteristicNotUUID, .nameEmpty, .nameTooLong, .nameIsStandard, .nameTaken: .name
        case .unitTooLong: .unit
        case .numberNotFinite, .numberRangeInverted: .range
        case .numberStepNotPositive: .step
        case .listEmpty, .listRawEmpty, .listRawDuplicate, .listRawTooLong, .listLabelTooLong,
             .listTooManyValues: .values
        case .treatAsNotStandard, .treatAsMismatch: .treatAs
        }
    }

    /// Save is enabled: the alias reads and nothing is wrong (an empty name counts even before it was touched).
    func canSave(otherNames: [String]) -> Bool {
        guard let alias, !alias.name.isEmpty else { return false }
        return messages(otherNames: otherNames).isEmpty
    }

    // MARK: Treat as (ADR 0037 §2)

    /// The standard capabilities whose value kind and unit match; empty for Text and List.
    var treatAsOptions: [Capability] {
        guard let aliasKind else { return [] }
        return CapabilityAlias.treatAsOptions(kind: aliasKind, unit: trimmedUnit)
    }

    /// The popup's rows: readings first, then controls, which stay disabled until Writable is on.
    struct TreatAsGroup: Equatable {
        var title: String
        var options: [Capability]
        var isEnabled: Bool
    }

    var treatAsGroups: [TreatAsGroup] {
        let options = treatAsOptions
        let readings = options.filter { !$0.isWritable }
        let controls = options.filter(\.isWritable)
        var groups: [TreatAsGroup] = []
        if !readings.isEmpty {
            groups.append(TreatAsGroup(title: "Readings · \(kindPhrase)", options: readings, isEnabled: true))
        }
        if !controls.isEmpty {
            groups.append(TreatAsGroup(
                title: "Controls · needs Writable", options: controls, isEnabled: writable && !isReadOnly
            ))
        }
        return groups
    }

    /// "number in °C", "number", "on / off".
    private var kindPhrase: String {
        switch kind {
        case .toggle: "on / off"
        case .number: trimmedUnit.map { "number in \($0)" } ?? "number"
        case .text: "text"
        case .list: "list"
        }
    }

    /// "No standard capability is a number in W." when nothing matches, else what Treat as gives (D-131).
    var treatAsHelp: String {
        guard treatAsOptions.isEmpty else {
            return "Gives the device the standard control and lets Flows written by an assistant use it by name."
        }
        return switch kind {
        case .number: "No standard capability is a " + kindPhrase + "."
        case .toggle: "No standard capability is on / off."
        case .text: "No standard capability is text."
        case .list: "No standard capability is a list."
        }
    }

    // MARK: Confirm (D-105)

    /// Kind or Treat as differ from the stored alias.
    var changesKindOrTreatAs: Bool {
        guard let original, let alias else { return false }
        return original.kind.slug != alias.kind.slug || original.treatAs != alias.treatAs
    }

    /// Save asks first: Kind or Treat as changed while Flows rely on the treated slug (`usage` from the model).
    func needsConfirm(usage: CustomCapabilityFlowUsage?) -> Bool {
        changesKindOrTreatAs && !(usage?.isEmpty ?? true)
    }
}

// MARK: - Sheet

struct CustomCapabilitySheet: View {
    let row: CustomCapabilityRow
    let otherNames: [String]
    /// The Flows relying on the stored alias's Treat as (the model computes it from the Flows list).
    let usage: CustomCapabilityFlowUsage?
    let focusWritable: Bool
    let onCancel: () -> Void
    /// Saves; returns the refusal's words, or `nil` when saved.
    let onSave: (CapabilityAlias) async -> String?

    @State private var draft: CustomCapabilityDraft
    @State private var confirming = false
    @State private var working = false
    @State private var saveError: String?
    @State private var writableHighlighted: Bool

    init(
        row: CustomCapabilityRow, otherNames: [String], usage: CustomCapabilityFlowUsage?, focusWritable: Bool,
        onCancel: @escaping () -> Void, onSave: @escaping (CapabilityAlias) async -> String?
    ) {
        self.row = row
        self.otherNames = otherNames
        self.usage = usage
        self.focusWritable = focusWritable
        self.onCancel = onCancel
        self.onSave = onSave
        _draft = State(initialValue: CustomCapabilityDraft(row: row))
        _writableHighlighted = State(initialValue: focusWritable)
    }

    private typealias Size = DesignTokens.Metrics

    private var messages: [CustomCapabilityDraft.Field: [String]] {
        draft.messages(otherNames: otherNames)
    }

    private var canSave: Bool {
        draft.canSave(otherNames: otherNames) && !working
    }

    var body: some View {
        Group {
            if confirming, let usage {
                CustomCapabilityConfirm(
                    title: "Change \(draft.name)?", text: usage.confirmText, confirmTitle: "Continue",
                    onCancel: { confirming = false }, onConfirm: { Task { await commit() } }
                )
            } else {
                form
            }
        }
        .frame(width: Size.customCapabilitySheetWidth)
        .background(DesignTokens.Colors.surface)
        .escapeAction {
            if confirming {
                confirming = false
            } else {
                onCancel()
            }
        }
        .submitAction { save() }
        // The Writable band goes with the first edit: the switch itself or any other field.
        .onChange(of: draft) {
            writableHighlighted = false
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            header
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                nameRow
                unitRow
                kindRow
                switch draft.kind {
                case .number: numberRows
                case .list: valuesRow
                case .toggle, .text: EmptyView()
                }
                treatAsRow
                writableRow
                hiddenRow
            }
            if let saveError {
                FieldMessageView(message: .error(saveError))
            }
            footer
        }
        .padding(DesignTokens.Spacing.sp4)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(CustomCapabilitySheetText.title)
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(CustomCapabilitySheetText.onDevices(row.deviceCount))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(row.id)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                CopyButton(systemImage: "doc.on.doc", label: "Copy characteristic id", density: .dense) {
                    FlowClipboards.system().string = row.id
                }
            }
        }
    }

    // MARK: Rows

    private var nameRow: some View {
        SheetRow("Name", messages: messages[.name] ?? [], help: draft.nameHelp) {
            FieldTextInput(
                text: Binding(get: { draft.name }, set: { draft.name = $0
                    draft.nameTouched = true
                }),
                prompt: draft.homeKitCalls, accessibilityName: "Name",
                severity: messages[.name] == nil ? nil : .error
            )
        }
    }

    private var unitRow: some View {
        SheetRow("Unit", messages: messages[.unit] ?? []) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                FieldTextInput(
                    text: Binding(get: { draft.unit }, set: { draft.setUnit($0) }),
                    prompt: CustomCapabilitySheetText.unitPlaceholder, accessibilityName: "Unit",
                    severity: messages[.unit] == nil ? nil : .error
                )
                .frame(width: Size.customCapabilityUnitWidth)
                hint(CustomCapabilitySheetText.unitHint)
            }
        }
    }

    private var kindRow: some View {
        SheetRow("Kind") {
            SegmentedControl(
                selection: Binding(get: { draft.kind }, set: { draft.setKind($0) }),
                options: CustomCapabilityDraft.KindChoice.allCases, accessibilityLabel: "Kind", density: .dense,
                title: \.title
            )
            .fixedSize()
        }
    }

    @ViewBuilder
    private var numberRows: some View {
        SheetRow("Range", messages: messages[.range] ?? []) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                numberField("min", text: $draft.minimum)
                numberField("max", text: $draft.maximum)
            }
        }
        SheetRow("Step", messages: messages[.step] ?? []) {
            numberField("step", text: $draft.step)
        }
    }

    private func numberField(_ prompt: String, text: Binding<String>) -> some View {
        FieldTextInput(text: text, prompt: prompt, accessibilityName: prompt, alignment: .trailing)
            .frame(width: Size.customCapabilityUnitWidth)
    }

    private var valuesRow: some View {
        SheetRow("Values", messages: messages[.values] ?? []) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Text("Value").frame(width: Size.customCapabilityUnitWidth, alignment: .leading)
                    Text("Label").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                valueRows
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    TextButton(CustomCapabilitySheetText.addValue) { draft.addListValue() }
                    if let hint = draft.validValuesHint {
                        self.hint(hint)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var valueRows: some View {
        let rows = ForEach($draft.listRows) { $value in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                FieldTextInput(text: $value.raw, prompt: "0", accessibilityName: "Value", monospaced: true)
                    .frame(width: Size.customCapabilityUnitWidth)
                FieldTextInput(text: $value.label, prompt: "Label", accessibilityName: "Label")
                IconButton(systemImage: "xmark", label: "Remove value", density: .dense) {
                    draft.removeListValue(value.id)
                }
            }
            .frame(height: Size.customCapabilityValueRowHeight)
        }
        if draft.listRows.count > Size.customCapabilityValuesMaxRows {
            // A list capped by `maxHeight` alone measures empty in a sheet (FlowUI CLAUDE.md): an explicit height.
            ScrollView {
                VStack(spacing: DesignTokens.Spacing.sp1) { rows }
            }
            .frame(height: CGFloat(Size.customCapabilityValuesMaxRows)
                * (Size.customCapabilityValueRowHeight + DesignTokens.Spacing.sp1))
        } else {
            VStack(spacing: DesignTokens.Spacing.sp1) { rows }
        }
    }

    private var treatAsRow: some View {
        SheetRow("Treat as", messages: messages[.treatAs] ?? [], help: draft.treatAsHelp) {
            TreatAsPopup(selection: $draft.treatAs, groups: draft.treatAsGroups)
                .disabled(draft.treatAsOptions.isEmpty)
        }
    }

    private var writableRow: some View {
        SheetRow(
            "Writable",
            warning: draft.isReadOnly ? nil : CustomCapabilitySheetText.writableWarning
        ) {
            SheetSwitch(
                "Writable", isOn: $draft.writable,
                text: draft.isReadOnly ? CustomCapabilitySheetText.readOnly : nil
            )
            .disabled(draft.isReadOnly)
        }
        // The band of a sheet opened from the table's Writable switch: drawn behind the row's own frame (label column
        // to the row's trailing edge), reaching only into the spacing above and below; it never moves the layout.
        .background {
            if writableHighlighted {
                AccentSoftFill()
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                    .padding(.vertical, -DesignTokens.Spacing.sp1)
            }
        }
    }

    private var hiddenRow: some View {
        SheetRow("Hidden", help: CustomCapabilitySheetText.hiddenHelp) {
            SheetSwitch("Hidden", isOn: $draft.hidden)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .lineLimit(1)
    }

    // MARK: Footer

    /// The Used-by line on its own line, one line truncated with "…" (the full list and the Flows in its tooltip), then
    /// the buttons row, right-aligned (D-131 note 2026-11-16: the two-line Used-by ran under the buttons).
    private var footer: some View {
        let names = row.devices.map(\.deviceName)
        let flowNames = usage.map { $0.isEmpty ? [] : $0.flowNames } ?? []
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(CustomCapabilitySheetText.usedBy(names))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !flowNames.isEmpty {
                    Text(CustomCapabilitySheetText.flows(flowNames.count))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .modifier(SheetRowProbeFrame(row: "Used by", part: .label))
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(CustomCapabilitySheetText.usedByTooltip(names, flowNames: flowNames))
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                PrimaryButton("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .modifier(SheetRowProbeFrame(row: "Used by", part: .control))
        }
    }

    // MARK: Saving

    /// ↩ and Save: the D-105 confirm first when Kind or Treat as change under Flows that rely on them.
    private func save() {
        guard canSave, !confirming else { return }
        if draft.needsConfirm(usage: usage) {
            confirming = true
            return
        }
        Task { await commit() }
    }

    private func commit() async {
        guard let alias = draft.alias, !working else { return }
        working = true
        defer { working = false }
        if let refusal = await onSave(alias) {
            saveError = refusal
            confirming = false
        }
    }
}

/// One row of the sheet: a right-aligned 96 pt label, the control, then the `danger` lines and a help or `warning`
/// line under the control (D-131).
private struct SheetRow<Control: View>: View {
    let label: String
    var messages: [String] = []
    var help: String?
    var warning: String?
    @ViewBuilder var control: () -> Control

    init(
        _ label: String, messages: [String] = [], help: String? = nil, warning: String? = nil,
        @ViewBuilder control: @escaping () -> Control
    ) {
        self.label = label
        self.messages = messages
        self.help = help
        self.warning = warning
        self.control = control
    }

    var body: some View {
        // The label sits on the control's first text baseline. A control with no text of its own (a bare switch) has
        // none, so the column's baseline would come from the help line under it and the label would drop to that line
        // (the Hidden row before 2026-11-16): such controls carry text beside them (`SheetSwitch`).
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
            Text(label)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Metrics.customCapabilityLabelWidth, alignment: .trailing)
                .accessibilityHidden(true)
                .modifier(SheetRowProbeFrame(row: label, part: .label))
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                control()
                    .modifier(SheetRowProbeFrame(row: label, part: .control))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(label)
                ForEach(messages, id: \.self) { message in
                    FieldMessageView(message: .error(message))
                }
                if let warning {
                    HStack(spacing: DesignTokens.Spacing.sp1) {
                        Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                        Text(warning)
                    }
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.warning)
                }
                if let help {
                    Text(help)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The Treat as popup: "— none —", then the groups; a disabled group's rows cannot be picked (D-131).
private struct TreatAsPopup: View {
    @Binding var selection: Capability?
    let groups: [CustomCapabilityDraft.TreatAsGroup]
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            Button { selection = nil } label: { row(CustomCapabilitySheetText.noneTreatAs, selected: selection == nil) }
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.options, id: \.self) { option in
                        Button { selection = option } label: {
                            row(option.displayName, selected: option == selection)
                        }
                        .disabled(!group.isEnabled)
                    }
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(selection?.displayName ?? CustomCapabilitySheetText.noneTreatAs)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(selection == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors
                        .textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.popupFieldHeight)
            .background(DesignTokens.Colors.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel("Treat as")
        .accessibilityValue(selection?.displayName ?? CustomCapabilitySheetText.noneTreatAs)
    }

    @ViewBuilder
    private func row(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }
}

// MARK: - Preview

private enum CustomCapabilitySheetPreview {
    static let number = CustomCapabilityRow(
        id: "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C", alias: nil, homeKitName: nil,
        devices: [], lastValue: .number(42.6),
        metadata: HAPMetadata(minValue: 0, maxValue: 3680, stepValue: 0.1, units: "W", format: "float"),
        isReadOnly: false
    )
    static let list = CustomCapabilityRow(
        id: "4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704", alias: nil, homeKitName: "Vibration level",
        devices: [], lastValue: .number(1), metadata: HAPMetadata(validValues: [0, 1, 2], format: "uint8"),
        isReadOnly: true
    )
}

#Preview("Custom capability, number") {
    ControlPreviewPair {
        CustomCapabilitySheet(
            row: CustomCapabilitySheetPreview.number, otherNames: [], usage: nil, focusWritable: false,
            onCancel: {}, onSave: { _ in nil }
        )
    }
}

#Preview("Custom capability, list, read only") {
    ControlPreviewPair {
        CustomCapabilitySheet(
            row: CustomCapabilitySheetPreview.list, otherNames: [], usage: nil, focusWritable: true,
            onCancel: {}, onSave: { _ in nil }
        )
    }
}

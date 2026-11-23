// CustomCapabilitiesPane — Settings › Custom capabilities (D-130, ADR 0037 §8): the title and count line, a toolbar
// (search, the D-103 Filter, the ⋯ menu), the "Where" chips, a `SectionGrid` in the D-102 look with D-106 header menus
// over seven columns (Name inline field, Characteristic copy cell, Devices, Last value, Kind, Treat as, Writable mini
// switch), the two empty states and the footer line. A click selects; ↩ or a double click opens the D-131 sheet (the
// Credentials gesture, because the Name cell takes the single click). ⌘C / ⌘V arrive through `ShellKeyCommands`.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import SwiftUI

struct CustomCapabilitiesPane: View {
    let app: AppModel
    @State private var model: CustomCapabilitiesModel
    @State private var filterPresentation = TableFilterPresentation()

    init(app: AppModel) {
        self.app = app
        _model = State(initialValue: CustomCapabilitiesModel.live(app: app))
    }

    /// Previews and hosted tests pass their own model.
    init(app: AppModel, model: CustomCapabilitiesModel) {
        self.app = app
        _model = State(initialValue: model)
    }

    var body: some View {
        CustomCapabilitiesContent(model: model, filterPresentation: $filterPresentation)
            .task { await model.start(events: app.runtime.events()) }
            // HomeKit connects ~8 s after launch: reload when the device count changes (FlowUI CLAUDE.md).
            .task(id: app.status.deviceCount) { await model.refresh() }
            .onAppear { CustomCapabilitiesKeyTarget.shared.register(model) }
            .onDisappear {
                model.stop()
                model.cancelNameEdit()
                CustomCapabilitiesKeyTarget.shared.unregister(model)
            }
    }
}

/// The pane's content over a model alone, so previews and hosted tests need no runtime.
struct CustomCapabilitiesContent: View {
    @Bindable var model: CustomCapabilitiesModel
    @Binding var filterPresentation: TableFilterPresentation
    /// The header hover state; hosted tests pass their own.
    var hover: SectionGridHeaderHover?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBlock
            toolbar
            tableFilters.bar
            CustomCapabilitiesTable(model: model, hover: hover)
            footer
        }
        // The header menus draw over the toolbar, chips and table, never clipped by its scroll view (D-106).
        .tableHeaderMenuHost(model.headerMenus)
        .background(DesignTokens.Colors.surface)
        .sheet(item: $model.sheet) { sheet in
            sheetContent(sheet)
                .presentationSizing(.fitted)
        }
        .onChange(of: model.sheet != nil) { _, presented in
            if presented {
                model.headerMenus.dismiss()
            }
        }
        .blocksNavigation(while: model.sheet != nil)
    }

    // MARK: Title and toolbar

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text("Custom capabilities")
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(model.isLoaded ? model.countLine : " ")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, DesignTokens.Spacing.sp6)
        .padding(.top, DesignTokens.Spacing.sp6)
        .padding(.bottom, DesignTokens.Spacing.sp3)
    }

    private var toolbar: some View {
        DataToolbar {
            PaneSearchField(placeholder: CustomCapabilityText.searchPlaceholder, text: $model.search)
            tableFilters.button
            Spacer(minLength: DesignTokens.Spacing.sp2)
            moreMenu
        }
    }

    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: CustomCapabilitiesListing.filterColumns, filters: $model.filters,
            presentation: $filterPresentation,
            values: { [model] in await model.headerValues($0) },
            reopen: { [model] in model.headerMenus.requestOpen($0.column) }
        )
    }

    /// The ⋯ menu (D-130): Copy as JSON, Paste, Copy selected row as JSON, Show unnamed only, and the hint.
    private var moreMenu: some View {
        Menu {
            Button("Copy as JSON") { Task { await model.copyJSON() } }
                .keyboardShortcut("c")
            Button("Paste") { model.pasteFromClipboard() }
                .keyboardShortcut("v")
            Button("Copy selected row as JSON") { Task { await model.copySelectedJSON() } }
                .disabled(model.selection.flatMap(model.row)?.isNamed != true)
            Divider()
            Toggle("Show unnamed only", isOn: $model.unnamedOnly)
            Divider()
            Text(CustomCapabilityText.menuHint)
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: DesignTokens.Metrics.rowHeight, height: DesignTokens.Metrics.rowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .accessibilityLabel("More")
        .help("Copy, paste and show unnamed only")
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if let error = model.errorMessage, model.sheet == nil {
                FieldMessageView(message: .error(error))
            }
            Text(CustomCapabilityText.footer)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: CustomCapabilitiesSheet) -> some View {
        switch sheet {
        case let .edit(id, focusWritable):
            if let row = model.row(id) {
                CustomCapabilitySheet(
                    row: row, otherNames: model.otherNames(than: id), usage: model.flowUsage(of: id),
                    focusWritable: focusWritable,
                    onCancel: { model.sheet = nil },
                    onSave: { alias in
                        if await model.save(alias) {
                            model.sheet = nil
                            return nil
                        }
                        return model.errorMessage
                    }
                )
            }
        case let .confirmRemove(id, usage):
            CustomCapabilityConfirm(
                title: "Remove the name “\(model.row(id)?.displayName ?? id)”?", text: usage.confirmText,
                confirmTitle: "Remove name",
                onCancel: { model.sheet = nil },
                onConfirm: {
                    model.sheet = nil
                    Task { await model.removeName(id) }
                }
            )
        case let .paste(plan):
            CapabilityAliasesPasteSheet(
                plan: plan, error: model.errorMessage,
                onCancel: { model.sheet = nil },
                onPaste: { chosen in Task { await model.applyPaste(chosen) } }
            )
        }
    }
}

// MARK: - Table

struct CustomCapabilitiesTable: View {
    @Bindable var model: CustomCapabilitiesModel
    var hover: SectionGridHeaderHover?

    private var sort: Binding<SectionGridSort> {
        Binding(get: { model.gridSort }, set: { model.setGridSort($0) })
    }

    var body: some View {
        let rows = model.visibleRows
        SectionGrid(
            "Custom capabilities",
            rows: rows,
            columns: columns,
            sort: sort,
            selection: $model.selection,
            activation: .doubleClick,
            onOpen: { model.open($0) },
            columnWidths: $model.columnWidths,
            headerAccessory: headerMenu,
            rowMenu: { AnyView(menu($0)) },
            emptyState: model.emptyState.map { AnyView(CustomCapabilitiesEmpty(state: $0, model: model)) },
            expansion: expansion,
            // D-141: "Filter for …" / "Exclude …" on a right-clicked cell.
            quickFilter: SectionGridQuickFilter(
                columns: CustomCapabilitiesListing.filterColumns,
                value: CustomCapabilitiesListing.filterValue(of:column:), filters: $model.filters
            ),
            hover: hover
        )
    }

    /// Every header's menu (D-106). The button reads the model in the header cell's own body, so a filter or sort
    /// change redraws no row.
    private var headerMenu: (String, Bool) -> AnyView {
        let model = model
        return { id, hovered in
            guard let column = CustomCapabilityColumn(rawValue: id),
                  let filter = CustomCapabilitiesListing.filterColumns.first(where: { $0.id == id })
            else { return AnyView(EmptyView()) }
            return AnyView(TableHeaderMenuButton(
                column: filter, isHeaderHovered: hovered,
                sort: SectionTableHeaderMenu.sort(
                    column: id, sortedColumn: model.sort?.column.rawValue ?? "",
                    ascending: model.sort?.ascending ?? true
                ),
                filters: model.filters,
                values: { [model] in await model.headerValues($0) },
                onSort: { [model] in model.sort = CustomCapabilitySort(column: column, ascending: $0) },
                onApply: { [model] in model.replaceFilters(on: id, with: $0) }
            ))
        }
    }

    private typealias Columns = DesignTokens.Metrics.CustomCapabilityColumns

    private var columns: [SectionGridColumn<CustomCapabilityRow>] {
        let model = model
        return [
            SectionGridColumn(
                "Name", id: CustomCapabilityColumn.name.rawValue, width: (Columns.nameMin, Columns.nameIdeal)
            ) { row in
                CustomCapabilityNameCell(row: row, model: model)
            },
            SectionGridColumn(
                "Characteristic", id: CustomCapabilityColumn.characteristic.rawValue,
                width: (Columns.characteristicMin, Columns.characteristicIdeal)
            ) { row in
                CharacteristicCopyCell(id: row.id) { model.copyCharacteristic(row.id) }
            },
            SectionGridColumn(
                "Devices", id: CustomCapabilityColumn.devices.rawValue,
                width: (Columns.devicesMin, Columns.devicesIdeal), alignment: .numeric
            ) { row in
                if row.deviceCount == 0 {
                    SectionGridText("none", style: .tertiary, isNumeric: true)
                } else {
                    SectionGridText("\(row.deviceCount)", style: Self.style(row), isNumeric: true)
                }
            },
            SectionGridColumn(
                "Last value", id: CustomCapabilityColumn.lastValue.rawValue,
                width: (Columns.lastValueMin, Columns.lastValueIdeal)
            ) { row in
                SectionGridText(row.lastValueText, style: Self.style(row))
            },
            SectionGridColumn(
                "Kind", id: CustomCapabilityColumn.kind.rawValue, width: (Columns.kindMin, Columns.kindIdeal)
            ) { row in
                // An unnamed row shows the kind HomeKit's metadata suggests, greyed.
                SectionGridText(row.kindText, style: row.isNamed ? Self.style(row) : .tertiary)
            },
            SectionGridColumn(
                "Treat as", id: CustomCapabilityColumn.treatAs.rawValue,
                width: (Columns.treatAsMin, Columns.treatAsIdeal)
            ) { row in
                SectionGridText(row.treatAsText, style: row.alias?.treatAs == nil ? .tertiary : Self.style(row))
            },
            SectionGridColumn(
                "Writable", id: CustomCapabilityColumn.writable.rawValue,
                width: (Columns.writableMin, Columns.writableIdeal)
            ) { row in
                WritableMiniSwitch(isOn: row.isWritable) { model.open(row.id, focusWritable: true) }
            },
        ]
    }

    /// Hidden aliases stay listed in `textTertiary` (D-130).
    private static func style(_ row: CustomCapabilityRow) -> SectionGridText.Style {
        row.isHidden ? .tertiary : .secondary
    }

    @ViewBuilder
    private func menu(_ row: CustomCapabilityRow) -> some View {
        Button("Edit…") { model.open(row.id) }
        Button("Copy characteristic id") { model.copyCharacteristic(row.id) }
        Button("Copy as JSON") {
            model.selection = row.id
            Task { await model.copySelectedJSON() }
        }
        .disabled(!row.isNamed)
        Divider()
        Button("Remove name…", role: .destructive) { Task { await model.requestRemoveName(row.id) } }
            .disabled(!row.isNamed)
    }
}

// MARK: - Cells

/// The Name cell (D-130): the alias name, or HomeKit's name / the D-89 fallback as a `textTertiary` placeholder with an
/// accent dot before it, a "Hidden" pill after a hidden alias; a click edits in place (↩ saves, ⎋ cancels, leaving the
/// field saves). Reads the edit state from the model in its own body, so starting an edit redraws this cell only.
private struct CustomCapabilityNameCell: View {
    let row: CustomCapabilityRow
    let model: CustomCapabilitiesModel
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        if model.editingID == row.id {
            InlineNameField(model: model, placeholder: row.placeholder)
                .help(model.nameDraftProblem ?? "")
        } else {
            Button { model.beginNameEdit(row.id) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(row.isNamed ? row.displayName : "\(row.placeholder), not named")
                .accessibilityHint("Edits the name")
        }
    }

    private var label: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if !row.isNamed {
                Circle()
                    .fill(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.accent)
                    .frame(
                        width: DesignTokens.Metrics.customCapabilityUnnamedDot,
                        height: DesignTokens.Metrics.customCapabilityUnnamedDot
                    )
                    .accessibilityHidden(true)
            }
            Text(row.displayName)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
            if row.isHidden {
                Text("Hidden")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, DesignTokens.Spacing.sp1)
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                            .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
                    )
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var color: Color {
        if isSelected {
            return DesignTokens.Colors.textOnAccent
        }
        return row.isNamed && !row.isHidden ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary
    }
}

/// The inline Name field: focused when it appears; ↩ saves, ⎋ cancels, losing focus saves. It holds
/// `TextEntryFocus`, so ⌘C / ⌘V and "?" stand down while it is up.
private struct InlineNameField: View {
    @Bindable var model: CustomCapabilitiesModel
    let placeholder: String
    @State private var focused = false

    var body: some View {
        field
            .holdsTextEntry(true)
            .overlay {
                if model.nameDraftProblem != nil {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(DesignTokens.Colors.danger, lineWidth: 1)
                }
            }
    }

    @ViewBuilder
    private var field: some View {
        #if canImport(UIKit)
            EscapeAwareTextField(
                placeholder: placeholder,
                text: $model.nameDraft,
                bordered: true,
                accessibilityName: "Name",
                focused: Binding(get: { focused }, set: { now in
                    let lost = focused && !now
                    focused = now
                    if lost {
                        Task { await model.commitNameEdit() }
                    }
                }),
                focusOnAppear: true,
                onEscape: { model.cancelNameEdit() },
                onSubmit: { Task { await model.commitNameEdit() } }
            )
        #else
            TextField(placeholder, text: $model.nameDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await model.commitNameEdit() } }
                .onKeyPress(.escape) {
                    model.cancelNameEdit()
                    return .handled
                }
        #endif
    }
}

/// The Characteristic cell: the full UUID in monospace, truncated in the middle; a click copies it and shows the D-129
/// confirmation (a `success` check and "Copied" for two seconds), never a toast.
private struct CharacteristicCopyCell: View {
    let id: String
    let copy: () -> Void
    @State private var confirmation = CopyConfirmation()
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        Button {
            copy()
            confirmation.confirm()
        } label: {
            ZStack(alignment: .leading) {
                Text(id)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .opacity(confirmation.isCopied ? 0 : 1)
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: "checkmark").foregroundStyle(DesignTokens.Colors.success)
                    Text("Copied")
                        .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors
                            .textSecondary)
                }
                .font(DesignTokens.Typography.body)
                .opacity(confirmation.isCopied ? 1 : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy \(id)")
        .accessibilityLabel("Characteristic \(id)")
        .accessibilityValue(confirmation.isCopied ? "Copied" : "")
        .accessibilityHint("Copies the id")
    }
}

/// The Writable cell: a read-only mini switch; a click opens the sheet at the Writable row (D-130).
private struct WritableMiniSwitch: View {
    let isOn: Bool
    let open: () -> Void
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    private typealias Size = DesignTokens.Metrics

    var body: some View {
        Button(action: open) {
            Capsule()
                .fill(isOn ? DesignTokens.Colors.accent : DesignTokens.Colors.borderStrong)
                .frame(width: Size.customCapabilityMiniSwitchWidth, height: Size.customCapabilityMiniSwitchHeight)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(DesignTokens.Colors.textOnAccent)
                        .padding(2)
                }
                .overlay {
                    if isSelected {
                        Capsule().strokeBorder(DesignTokens.Colors.textOnAccent, lineWidth: 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Change Writable in the editor")
        .accessibilityLabel("Writable")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("Opens the editor at Writable")
    }
}

// MARK: - Empty states

private struct CustomCapabilitiesEmpty: View {
    let state: CustomCapabilitiesEmptyState
    let model: CustomCapabilitiesModel

    var body: some View {
        switch state {
        case .noCustom:
            Text(CustomCapabilityText.noCustom)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(DesignTokens.Spacing.sp6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DesignTokens.Colors.surface)
        case let .allNamed(total):
            VStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: "checkmark.circle.fill")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXL * 2))
                    .foregroundStyle(DesignTokens.Colors.success)
                    .accessibilityHidden(true)
                Text(CustomCapabilityText.allNamedTitle)
                    .font(DesignTokens.Typography.flowTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(CustomCapabilityText.allNamedMessage)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                TextButton(CustomCapabilityText.showAll(total)) { model.unnamedOnly = false }
            }
            .padding(DesignTokens.Spacing.sp6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DesignTokens.Colors.surface)
        case let .noMatch(title):
            SectionPlaceholder(symbol: "magnifyingglass", title: title, message: "Clear the search or the filters.")
        }
    }
}

// MARK: - Search field

/// The toolbar's search field, in the section headers' look (D-78): magnifier, plain field, clear button, ⎋ clears.
/// It holds `TextEntryFocus` while focused, so ⌘C / ⌘V and "?" stand down.
private struct PaneSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.body)
                .focused($focused)
                .onKeyPress(.escape) {
                    text = ""
                    focused = false
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(width: DesignTokens.Metrics.sectionSearchWidth, height: DesignTokens.Metrics.rowHeight)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border, lineWidth: 1)
        )
        .holdsTextEntry(focused)
        .accessibilityLabel(placeholder)
    }
}

// MARK: - Flow usage and the confirm (ADR 0037 §2, D-105)

/// The Flows that rely on a treated alias: what the D-131 confirm sheet and footer name.
struct CustomCapabilityFlowUsage: Equatable, Sendable {
    /// The standard capability the alias is treated as.
    var treated: Capability
    /// The devices that have `treated` only through this alias, by name.
    var deviceNames: [String]
    /// The Flows that name `treated` on one of those devices, by name, sorted.
    var flowNames: [String]

    var isEmpty: Bool {
        flowNames.isEmpty
    }

    /// "3 Flows use Temperature on Eve Weather through this alias: Night heating, …".
    var confirmText: String {
        let count = flowNames.count
        let flows = count == 1 ? "1 Flow uses" : "\(count) Flows use"
        let devices = deviceNames.isEmpty ? "" : " on " + deviceNames.joined(separator: ", ")
        return "\(flows) \(treated.displayName)\(devices) through this alias: " + flowNames.joined(separator: ", ")
    }

    /// Computed from the Flows list (the runtime does not expose it): a Device Event or Device Action whose
    /// `capability` is the treated slug and whose `device_id` (or a `device_ids[]` entry, or `"any"`) is a device that
    /// has the treated capability only through the alias on `characteristic`. `nil` when the alias is not treated or no
    /// device has it through the alias.
    static func compute(
        characteristic: String, alias: CapabilityAlias?, devices: [Device], flows: [Flow]
    ) -> CustomCapabilityFlowUsage? {
        guard let alias, alias.hasValidTreatAs, let treated = alias.treatAs else { return nil }
        let custom = Capability.custom(CapabilityAlias.canonical(characteristic))
        let through = devices.filter { $0.aliasedCapabilities[treated] == custom }
        guard !through.isEmpty else { return nil }
        let ids = Set(through.map(\.id.rawValue))
        let names = flows.filter { flow in
            flow.actions.contains { action in
                guard action.type == .deviceEvent || action.type == .deviceAction,
                      action.config["capability"]?.stringValue == treated.stringValue else { return false }
                var targets = [action.config["device_id"]?.stringValue].compactMap(\.self)
                if case let .array(list)? = action.config["device_ids"] {
                    targets += list.compactMap(\.stringValue)
                }
                return targets.contains { $0 == DeviceEventConfig.anyDevice || ids.contains($0) }
            }
        }.map(\.name)
        return CustomCapabilityFlowUsage(
            treated: treated, deviceNames: Array(Set(through.map(\.name))).sorted(),
            flowNames: Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        )
    }
}

/// "3 Flows use Temperature on Eve Weather through this alias: …" with Cancel and a red confirming button (D-105).
struct CustomCapabilityConfirm: View {
    let title: String
    let text: String
    let confirmTitle: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text(title)
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(text)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Those Flows fail with “capability not supported” until it is treated as before.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: onConfirm)
                    .buttonStyle(DangerButtonStyle())
            }
        }
        .padding(DesignTokens.Spacing.sp4)
        .frame(width: DesignTokens.Metrics.customCapabilitySheetWidth)
        .background(DesignTokens.Colors.surface)
    }
}

// MARK: - Preview

@MainActor
enum CustomCapabilitiesPreview {
    static func model(empty: Bool = false) -> CustomCapabilitiesModel {
        let listings: [CapabilityAliasListing] = empty ? [] : [
            CapabilityAliasListing(
                alias: CapabilityAlias(
                    characteristic: "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C", name: "Consumption", unit: "W",
                    kind: .number(min: 0, max: 3680, step: 0.1)
                ),
                devices: [CapabilityAliasDeviceValue(
                    deviceID: DeviceID(backend: "homekit", accessory: "A", service: "1"), deviceName: "Eve Energy",
                    value: .number(42.6)
                )],
                createdAt: Date(), updatedAt: Date()
            ),
            CapabilityAliasListing(
                alias: CapabilityAlias(
                    characteristic: "4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704", name: "Firmware counter",
                    kind: .number(min: nil, max: nil, step: nil), hidden: true
                ),
                devices: [], createdAt: Date(), updatedAt: Date()
            ),
        ]
        let model = CustomCapabilitiesModel(service: CustomCapabilitiesService(
            load: { (listings, []) }, save: { _ in }, remove: { _ in },
            importDocument: { _, _ in CapabilityAliasImportResult() },
            document: { _ in CapabilityAliasesDocument(aliases: []) }
        ))
        Task { await model.refresh() }
        return model
    }
}

#Preview("Custom capabilities") {
    @Previewable @State var presentation = TableFilterPresentation()
    CustomCapabilitiesContent(model: CustomCapabilitiesPreview.model(), filterPresentation: $presentation)
        .frame(width: 820, height: 420)
}

#Preview("Custom capabilities, rows open") {
    @Previewable @State var presentation = TableFilterPresentation()
    let model = CustomCapabilitiesPreview.model()
    model.expandedIDs = ["E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C", "4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704"]
    return CustomCapabilitiesContent(model: model, filterPresentation: $presentation)
        .frame(width: 820, height: 420)
}

#Preview("Custom capabilities, none") {
    @Previewable @State var presentation = TableFilterPresentation()
    CustomCapabilitiesContent(model: CustomCapabilitiesPreview.model(empty: true), filterPresentation: $presentation)
        .frame(width: 820, height: 420)
}

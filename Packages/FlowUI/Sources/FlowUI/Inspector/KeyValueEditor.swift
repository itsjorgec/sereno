// KeyValueEditor — a JSON object field as key/value rows. `.compact` is the cleaned-up form's section (D-137): an
// empty one is one line "<Label>  none · Add  ⋯", a filled one is key · value · × rows in monospace with "+ Add key"
// under them. `.grid` is the HTTP Request tab grid (D-138): tick box · key · value · ×, a ghost "Add a header…" row,
// and a Table | Raw segment. Both keep Raw JSON / Copy JSON / Paste / Clear in the ⋯ menu. A value that is not a
// flat object keeps the structured JSON editor. Rows live in `InspectorViewState`; only ticked rows with a key are
// written (`KeyValueRows.object`), one undoable edit per change, coalesced while typing (ADR 0027 §2).

import FlowEngine
import SwiftUI

struct KeyValueEditor: View {
    enum Style: Equatable {
        case compact
        case grid
    }

    let field: FieldSchema
    let style: Style
    let actionID: ActionID
    let document: EditorDocument
    let state: InspectorViewState
    let context: TemplateContext
    let controllers: TemplateControllers
    let copyText: @MainActor (String) -> Void

    @FocusState private var focus: Focus?
    @State private var ghost = ""

    enum Focus: Hashable {
        case key(Int)
        case value(Int)
        case ghost
    }

    private var stored: JSONValue? {
        document.action(id: actionID)?.config[field.key]
    }

    private var rows: KeyValueRows {
        state.rows(for: actionID, field: field.key, stored: stored)
    }

    private var isRaw: Bool {
        state.isRaw(actionID, field: field.key)
    }

    private var isFlat: Bool {
        KeyValueRows.isFlat(stored)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            switch style {
            case .compact: compactBody
            case .grid: gridBody
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(field.label)
    }

    // MARK: Compact (D-137)

    @ViewBuilder
    private var compactBody: some View {
        if rows.isEmpty, isFlat, !isRaw {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                label
                    .frame(width: LabeledRow<EmptyView>.labelWidth, alignment: LabeledRow<EmptyView>.labelAlignment)
                    .padding(.trailing, DesignTokens.Spacing.sp1)
                Text("none")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                Text("\u{00B7}")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                TextButton("Add") { addRow() }
                    .accessibilityLabel("Add to \(field.label)")
                Spacer(minLength: 0)
                moreMenu
            }
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
        } else {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                label
                Spacer(minLength: 0)
                moreMenu
            }
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            content(addTitle: "+ Add key")
        }
    }

    private var label: some View {
        Text(field.label)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
            .accessibilityHidden(true)
    }

    // MARK: Grid (D-138)

    @ViewBuilder
    private var gridBody: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Spacer(minLength: 0)
            SegmentedControl(
                selection: Binding(get: { isRaw }, set: { setRaw($0) }), options: [false, true],
                accessibilityLabel: "\(field.label) view", density: .dense
            ) { $0 ? "Raw" : "Table" }
                .fixedSize()
            moreMenu
        }
        content(addTitle: nil)
    }

    @ViewBuilder
    private func content(addTitle: String?) -> some View {
        if isRaw {
            RawJSONEditor(label: field.label, value: stored ?? .object([:])) { write($0) }
        } else if !isFlat {
            JSONEditor(
                value: Binding(get: { stored ?? .object([:]) }, set: { write($0) }),
                valueEditor: { text in
                    AnyView(InspectorTemplateField(
                        label: field.label, text: text, context: context, controller: TemplateEditorController()
                    ))
                },
                copyHandler: copyText
            )
        } else {
            VStack(alignment: .leading, spacing: style == .grid ? 0 : DesignTokens.Spacing.sp1) {
                if style == .grid {
                    gridHeader
                }
                ForEach(rows.rows) { row in
                    rowView(row)
                }
                if let addTitle {
                    TextButton(addTitle) { addRow() }
                        .accessibilityLabel("Add a key to \(field.label)")
                } else {
                    ghostRow
                }
            }
        }
    }

    private var gridHeader: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Color.clear.frame(width: DesignTokens.Metrics.inspectorKeyValueCheckWidth, height: 1)
            Text("Key")
                .frame(maxWidth: DesignTokens.Metrics.inspectorKeyValueKeyWidth, alignment: .leading)
            Text("Value")
                .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: DesignTokens.Metrics.inspectorKeyValueRowHeight, height: 1)
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .frame(height: DesignTokens.Metrics.inspectorKeyValueRowHeight)
        .accessibilityHidden(true)
    }

    private func rowView(_ row: KeyValueRow) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if style == .grid {
                Button {
                    change { $0.setEnabled(row.id, !row.isEnabled) }
                } label: {
                    Image(systemName: row.isEnabled ? "checkmark.square.fill" : "square")
                        .foregroundStyle(row.isEnabled ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
                        .frame(width: DesignTokens.Metrics.inspectorKeyValueCheckWidth)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.isEnabled ? "Send \(row.key)" : "Not sent: \(row.key)")
                .accessibilityAddTraits(row.isEnabled ? .isSelected : [])
                .help(row.isEnabled ? "Untick to keep this row without sending it" : "Kept, not sent")
            }
            GridTextField(
                prompt: "key", text: Binding(get: { row.key }, set: { text in change { $0.setKey(row.id, text) } }),
                accessibilityName: "\(field.label) key"
            )
            .focused($focus, equals: .key(row.id))
            .frame(maxWidth: DesignTokens.Metrics.inspectorKeyValueKeyWidth)
            valueEditor(row)
                .frame(maxWidth: .infinity)
            IconButton(systemImage: "xmark", label: "Remove \(row.key.isEmpty ? "row" : row.key)", density: .dense) {
                change { $0.remove(row.id) }
            }
        }
        .opacity(row.isEnabled ? 1 : DesignTokens.Metrics.inspectorUntickedOpacity)
        .frame(minHeight: style == .grid ? DesignTokens.Metrics.inspectorKeyValueRowHeight : nil)
    }

    @ViewBuilder
    private func valueEditor(_ row: KeyValueRow) -> some View {
        let text = Binding(get: { row.text }, set: { text in change { $0.setText(row.id, text) } })
        if case .string = row.value, field.isTemplateCapable {
            InspectorTemplateField(
                label: "\(field.label) \(row.key) value", text: text, context: context,
                controller: returnAware(controllers.controller(for: "\(field.key)[\(row.id)]"), row: row.id)
            )
        } else {
            GridTextField(
                prompt: "value", text: text, accessibilityName: "\(field.label) \(row.key) value",
                onSubmit: style == .grid ? { returnInValue(of: row.id) } : nil
            )
            .focused($focus, equals: .value(row.id))
        }
    }

    private var ghostRow: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "plus")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: DesignTokens.Metrics.inspectorKeyValueCheckWidth)
                .accessibilityHidden(true)
            GridTextField(
                prompt: HTTPRequestLayout.ghostTitle(forKey: field.key), text: $ghost,
                accessibilityName: HTTPRequestLayout.ghostTitle(forKey: field.key), isGhost: true
            )
            .focused($focus, equals: .ghost)
        }
        .frame(minHeight: DesignTokens.Metrics.inspectorKeyValueRowHeight)
        .onChange(of: ghost) { _, typed in
            guard !typed.isEmpty else { return }
            ghost = ""
            addRow(key: typed)
        }
    }

    // MARK: Menu

    private var moreMenu: some View {
        Menu {
            Button(isRaw ? "Show as rows" : "Raw JSON") { setRaw(!isRaw) }
            Button("Copy JSON") { copyText(CopyJSON.prettyString(stored ?? .object([:]))) }
            Button("Paste") { paste() }
            Divider()
            Button("Clear", role: .destructive) {
                change { $0.removeAll() }
                write(JSONValue?.none)
            }
            .disabled(stored == nil && rows.isEmpty)
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Metrics.denseControlHeight, height: DesignTokens.Metrics.denseControlHeight)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(field.label) options")
        .help("Raw JSON, Copy JSON, Paste, Clear")
    }

    // MARK: Edits

    private func addRow(key: String = "") {
        var added = 0
        state.edit(actionID, field: field.key, in: document) { added = $0.add(key: key) }
        focus = .key(added)
    }

    /// The value's template controller, taking a lone ↩ in the grid (D-138); `nil` elsewhere so ↩ stays refused.
    private func returnAware(_ controller: TemplateEditorController, row id: Int) -> TemplateEditorController {
        controller.onReturn = style == .grid ? { returnInValue(of: id) } : nil
        return controller
    }

    /// ↩ in the last row's value starts a row and focuses its key (D-138); elsewhere nothing happens.
    private func returnInValue(of id: Int) {
        var added: Int?
        state.edit(actionID, field: field.key, in: document) { added = $0.returnInValue(of: id) }
        if let added {
            focus = .key(added)
        }
    }

    private func change(_ mutate: (inout KeyValueRows) -> Void) {
        state.edit(actionID, field: field.key, in: document, mutate)
    }

    private func write(_ value: JSONValue?) {
        document.setConfig(actionID, field: field.key, [field.key: value])
    }

    private func setRaw(_ raw: Bool) {
        state.setRaw(raw, for: actionID, field: field.key)
    }

    private func paste() {
        guard let text = FlowClipboards.system().string, case let .success(value) = JSONTextParser.parse(text)
        else { return }
        document.endCoalescing()
        write(value)
        document.endCoalescing()
    }
}

/// A key or value cell: a plain monospace text field with the form's 24 pt look; the ghost row has no border.
struct GridTextField: View {
    let prompt: String
    @Binding var text: String
    let accessibilityName: String
    var isGhost = false
    /// ↩ in the field; `nil` leaves ↩ to the system.
    var onSubmit: (() -> Void)?

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .onSubmit { onSubmit?() }
            .font(DesignTokens.Typography.template)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.popupFieldHeight)
            .background {
                if !isGhost {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control).fill(DesignTokens.Colors.surfaceRaised)
                }
            }
            .overlay {
                if !isGhost {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
                }
            }
            .accessibilityLabel(accessibilityName)
    }
}

/// Today's JSON text editor for one section: edits apply while the text parses; a parse error shows under it.
struct RawJSONEditor: View {
    let label: String
    let value: JSONValue
    let apply: (JSONValue) -> Void
    @State private var text = ""
    @State private var error: JSONParseError?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            TextEditor(text: Binding(get: { text }, set: { applyText($0) }))
                .font(DesignTokens.Typography.template)
                .scrollContentBackground(.hidden)
                .frame(minHeight: DesignTokens.Metrics.inspectorRawJSONMinHeight)
                .padding(DesignTokens.Spacing.sp1)
                .background(DesignTokens.Colors.surfaceSunken)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                        .strokeBorder(
                            error == nil ? DesignTokens.Colors.border : DesignTokens.Colors.danger,
                            lineWidth: 1
                        )
                )
                .accessibilityLabel("\(label) raw JSON")
            if let error {
                Text(error.description)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .accessibilityLabel("JSON error. \(error.description)")
            }
        }
        .onAppear { text = CopyJSON.prettyString(value) }
        .onChange(of: value) { _, new in
            if case let .success(parsed) = JSONTextParser.parse(text), parsed == new {
                return
            }
            text = CopyJSON.prettyString(new)
            error = nil
        }
    }

    private func applyText(_ new: String) {
        text = new
        switch JSONTextParser.parse(new) {
        case let .success(parsed):
            error = nil
            if parsed != value {
                apply(parsed)
            }
        case let .failure(failure):
            error = failure
        }
    }
}

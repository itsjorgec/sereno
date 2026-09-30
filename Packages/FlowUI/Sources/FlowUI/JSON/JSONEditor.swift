// JSONEditor (#18) — structured key/value editor over a Binding<JSONValue> with a Raw JSON escape hatch (D-15).

import FlowEngine
import SwiftUI

public struct JSONEditor: View {
    @Binding var value: JSONValue
    let valueEditor: @MainActor (Binding<String>) -> AnyView
    let onCopyJSON: (() -> Void)?
    let copyHandler: (@MainActor (String) -> Void)?

    @State private var model: JSONEditorModel
    @State private var isRaw = false
    @State private var rawText = ""
    @State private var rawError: JSONParseError?

    /// - Parameter valueEditor: renders string values; 6.5 passes its `TemplateEditor`. Default is a monospace field.
    public init(
        value: Binding<JSONValue>,
        valueEditor: @escaping @MainActor (Binding<String>) -> AnyView = JSONEditor.defaultValueEditor,
        copyHandler: (@MainActor (String) -> Void)? = nil,
        onCopyJSON: (() -> Void)? = nil
    ) {
        _value = value
        self.valueEditor = valueEditor
        self.copyHandler = copyHandler
        self.onCopyJSON = onCopyJSON
        _model = State(initialValue: JSONEditorModel(value.wrappedValue))
    }

    public static func defaultValueEditor(_ text: Binding<String>) -> AnyView {
        AnyView(
            TextField("value", text: text)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.mono(12))
                .foregroundStyle(DesignTokens.Colors.jsonString)
                .accessibilityLabel("String value")
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            header
            if isRaw {
                rawBody
            } else {
                structuredBody
            }
        }
        .onChange(of: model) { _, newModel in
            let exported = newModel.value
            if exported != value {
                value = exported
            }
        }
        .onChange(of: value) { _, newValue in
            if newValue != model.value {
                model = JSONEditorModel(newValue)
            }
        }
    }

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Spacer(minLength: 0)
            JSONTextButton(title: isRaw ? "Structured" : "Raw JSON") { toggleRaw() }
            JSONTextButton(title: "Copy JSON") {
                let text = model.prettyJSON
                if let copyHandler {
                    copyHandler(text)
                } else {
                    JSONClipboard.copy(text)
                }
                onCopyJSON?()
            }
        }
    }

    // MARK: Structured

    private var structuredBody: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            ForEach(model.rows) { row in
                switch row.kind {
                case let .node(id):
                    JSONEditorNodeRow(model: $model, id: id, depth: row.depth, valueEditor: valueEditor)
                case let .add(containerID, isArray):
                    JSONTextButton(title: isArray ? "+ Add item" : "+ Add key") {
                        if isArray {
                            model.addItem(to: containerID)
                        } else {
                            model.addMember(to: containerID)
                        }
                    }
                    .padding(.leading, CGFloat(row.depth) * DesignTokens.Spacing.sp4)
                }
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .background(DesignTokens.Colors.surfaceSunken)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
        )
    }

    // MARK: Raw

    private var rawBody: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            TextEditor(text: Binding(get: { rawText }, set: { applyRaw($0) }))
                .font(DesignTokens.Typography.mono(12))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120)
                .padding(DesignTokens.Spacing.sp1)
                .background(DesignTokens.Colors.surfaceSunken)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                        .strokeBorder(
                            rawError == nil ? DesignTokens.Colors.border : DesignTokens.Colors.danger,
                            lineWidth: 1
                        )
                )
                .accessibilityLabel("Raw JSON")
            if let rawError {
                Text(rawError.description)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .accessibilityLabel("JSON error. \(rawError.description)")
            }
        }
    }

    private func toggleRaw() {
        if isRaw {
            isRaw = false
        } else {
            rawText = model.prettyJSON
            rawError = nil
            isRaw = true
        }
    }

    private func applyRaw(_ text: String) {
        rawText = text
        switch JSONTextParser.parse(text) {
        case let .success(parsed):
            rawError = nil
            if parsed != model.value {
                model = JSONEditorModel(parsed)
            }
        case let .failure(error):
            rawError = error
        }
    }
}

private struct JSONEditorNodeRow: View {
    @Binding var model: JSONEditorModel
    let id: Int
    let depth: Int
    let valueEditor: @MainActor (Binding<String>) -> AnyView

    var body: some View {
        if let node = model.node(id) {
            let position = model.position(of: id)
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp1) {
                if position?.parentIsArray == false {
                    keyField(node)
                } else if position != nil {
                    Text("[\(position?.index ?? 0)]")
                        .font(DesignTokens.Typography.mono(12))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(minWidth: 28, alignment: .leading)
                }
                typeMenu(node)
                valueControl(node)
                Spacer(minLength: 0)
                if position != nil {
                    actionsMenu
                    JSONIconButton(systemName: "xmark", label: "Remove") { model.remove(id) }
                }
            }
            .padding(.leading, CGFloat(depth) * DesignTokens.Spacing.sp4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(rowLabel(node))
        }
    }

    private func rowLabel(_ node: JSONEditorNode) -> String {
        node.key.isEmpty ? "\(node.type.rawValue) item" : "\(node.key), \(node.type.rawValue)"
    }

    private func keyField(_ node: JSONEditorNode) -> some View {
        let duplicate = model.duplicateKeyIDs.contains(id)
        return TextField("key", text: Binding(get: { model.node(id)?.key ?? "" }, set: { model.setKey(id, to: $0) }))
            .textFieldStyle(.plain)
            .font(DesignTokens.Typography.mono(12))
            .foregroundStyle(duplicate ? DesignTokens.Colors.danger : DesignTokens.Colors.jsonKey)
            .frame(width: 110)
            .onSubmit { model.normalizeKeys() }
            .accessibilityLabel(duplicate ? "Key \(node.key), duplicate" : "Key \(node.key)")
    }

    private func typeMenu(_ node: JSONEditorNode) -> some View {
        Menu {
            ForEach(JSONEditorType.allCases, id: \.self) { type in
                Button {
                    model.changeType(id, to: type)
                } label: {
                    if type == node.type {
                        Label(type.rawValue, systemImage: "checkmark")
                    } else {
                        Text(type.rawValue)
                    }
                }
            }
        } label: {
            Text(node.type.rawValue)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Type, \(node.type.rawValue)")
    }

    private var actionsMenu: some View {
        Menu {
            Button("Move up") { model.move(id, by: -1) }.disabled(!model.canMove(id, by: -1))
            Button("Move down") { model.move(id, by: 1) }.disabled(!model.canMove(id, by: 1))
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Row actions")
    }

    @ViewBuilder
    private func valueControl(_ node: JSONEditorNode) -> some View {
        switch node.content {
        case .string:
            valueEditor(Binding(
                get: { model.node(id)?.content.stringText ?? "" },
                set: { model.setString(id, to: $0) }
            ))
        case let .number(text):
            TextField("0", text: Binding(get: { text }, set: { model.setNumber(id, text: $0) }))
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.mono(12))
                .foregroundStyle(node.isValidNumber ? DesignTokens.Colors.jsonNumber : DesignTokens.Colors.danger)
                .frame(width: 90)
                .accessibilityLabel("Number value")
        case let .bool(flag):
            Toggle("", isOn: Binding(get: { flag }, set: { model.setBool(id, to: $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel("Boolean value")
        case .null:
            Text("null")
                .font(DesignTokens.Typography.mono(12))
                .foregroundStyle(DesignTokens.Colors.jsonNull)
        case let .object(children), let .array(children):
            Text(node.type == .array ? "[\(children.count)]" : "{\(children.count)}")
                .font(DesignTokens.Typography.mono(12))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}

private extension JSONEditorNode.Content {
    var stringText: String? {
        if case let .string(text) = self {
            text
        } else {
            nil
        }
    }
}

// MARK: - Previews

private struct JSONEditorPreview: View {
    @State private var value: JSONValue = [
        "to": "{{ event.owner }}",
        "retries": 3,
        "enabled": true,
        "tags": ["a", "b"],
        "headers": ["X-Key": "abc"],
    ]

    var body: some View {
        JSONEditor(value: $value)
            .frame(width: 420)
            .padding()
            .background(DesignTokens.Colors.surface)
    }
}

#Preview("JSONEditor light") {
    JSONEditorPreview().preferredColorScheme(.light)
}

#Preview("JSONEditor dark") {
    JSONEditorPreview().preferredColorScheme(.dark)
}

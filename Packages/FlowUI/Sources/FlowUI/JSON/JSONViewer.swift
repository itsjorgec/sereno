// JSONViewer (#22) — tree/raw JSON viewer with json.* colours, per-node collapse, search, click-to-copy.

import FlowEngine
import SwiftUI

public struct JSONViewer: View {
    let value: JSONValue
    let rootSlug: String?
    let title: String?
    let isExpanded: Binding<Bool>?
    let emptyText: String
    let copyHandler: (@MainActor (String) -> Void)?
    let onCopyJSON: (() -> Void)?
    let onToast: ((String) -> Void)?
    let onKeyActivate: ((String) -> Void)?
    let onShowMore: (() -> Void)?

    @State private var model: JSONTreeModel
    @Environment(\.colorScheme) private var colorScheme

    /// - Parameters:
    ///   - rootSlug: slug used to build `{{ slug.path }}` references; nil copies the bare path.
    ///   - title: optional section header text (e.g. "SAMPLE EVENT"); with `isExpanded` the header collapses the body.
    ///   - copyHandler: replaces the system pasteboard (tests, macOS shells).
    ///   - onCopyJSON: called after the header's "Copy JSON" copied the pretty-printed value (toast "Copied JSON").
    ///   - onToast: called with a short message after a key or value copy.
    ///   - onKeyActivate: when set, clicking a key calls this with `{{ slug.path }}` instead of copying.
    ///   - onShowMore: called from a truncation marker's "Show more" button.
    public init(
        value: JSONValue,
        rootSlug: String? = nil,
        title: String? = nil,
        isExpanded: Binding<Bool>? = nil,
        emptyText: String = "No data",
        copyHandler: (@MainActor (String) -> Void)? = nil,
        onCopyJSON: (() -> Void)? = nil,
        onToast: ((String) -> Void)? = nil,
        onKeyActivate: ((String) -> Void)? = nil,
        onShowMore: (() -> Void)? = nil
    ) {
        self.value = value
        self.rootSlug = rootSlug
        self.title = title
        self.isExpanded = isExpanded
        self.emptyText = emptyText
        self.copyHandler = copyHandler
        self.onCopyJSON = onCopyJSON
        self.onToast = onToast
        self.onKeyActivate = onKeyActivate
        self.onShowMore = onShowMore
        _model = State(initialValue: JSONTreeModel(value: value))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded?.wrappedValue ?? true {
                if isEmpty {
                    Text(emptyText)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .padding(DesignTokens.Spacing.sp3)
                        .accessibilityLabel(emptyText)
                } else if model.mode == .tree {
                    searchField
                    treeBody
                } else {
                    rawBody
                }
            }
        }
        .background(DesignTokens.Colors.surfaceSunken)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
        )
        .onChange(of: value) { _, newValue in model.setValue(newValue) }
    }

    private var isEmpty: Bool {
        switch value {
        case .null: true
        case let .object(members): members.isEmpty
        case let .array(elements): elements.isEmpty
        default: false
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if let isExpanded {
                Button { isExpanded.wrappedValue.toggle() } label: {
                    HStack(spacing: DesignTokens.Spacing.sp1) {
                        Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
                        if let title {
                            headerTitle(title)
                        }
                    }
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel((title ?? "JSON") + (isExpanded.wrappedValue ? ", expanded" : ", collapsed"))
            } else if let title {
                headerTitle(title)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if isExpanded?.wrappedValue ?? true {
                if model.mode == .tree, !isEmpty {
                    JSONIconButton(systemName: "arrow.up.left.and.arrow.down.right", label: "Expand all") {
                        model.expandAll()
                    }
                    JSONIconButton(systemName: "arrow.down.right.and.arrow.up.left", label: "Collapse all") {
                        model.collapseAll()
                    }
                }
                if !isEmpty {
                    JSONSegmented(options: JSONViewerMode.allCases, title: \.rawValue, selection: $model.mode)
                        .accessibilityLabel("View mode")
                }
            }
            JSONTextButton(title: "Copy JSON") {
                copy(model.prettyJSON)
                onCopyJSON?()
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    private func headerTitle(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsXS,
                weight: DesignTokens.Typography.weightSemibold
            ))
            .tracking(0.6)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }

    private var searchField: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            TextField(
                "Filter keys and values",
                text: Binding(get: { model.searchText }, set: { model.setSearch($0) })
            )
            .textFieldStyle(.plain)
            .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
            .accessibilityLabel("Filter keys and values")
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(minHeight: 24)
        .background(DesignTokens.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.bottom, DesignTokens.Spacing.sp1)
    }

    // MARK: Bodies

    private var treeBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.rows) { row in
                    JSONRowView(
                        row: row,
                        colorScheme: colorScheme,
                        onToggle: { model.toggle(row.path) },
                        onKey: { activateKey(row) },
                        onValue: { copy(row.copyText, toast: "Copied value") },
                        onShowMore: onShowMore
                    )
                }
                if model.rows.isEmpty {
                    Text("No matches")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .padding(DesignTokens.Spacing.sp3)
                }
            }
            .padding(.vertical, DesignTokens.Spacing.sp1)
        }
    }

    private var rawBody: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(model.prettyJSON)
                .font(DesignTokens.Typography.mono(12))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .textSelection(.enabled)
                .padding(DesignTokens.Spacing.sp2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Raw JSON")
        }
    }

    // MARK: Actions

    private func copy(_ text: String, toast: String? = nil) {
        if let copyHandler {
            copyHandler(text)
        } else {
            JSONClipboard.copy(text)
        }
        if let toast {
            onToast?(toast)
        }
    }

    private func activateKey(_ row: JSONTreeRow) {
        let reference = JSONPath.template(root: rootSlug, path: row.path)
        if let onKeyActivate {
            onKeyActivate(reference)
        } else {
            copy(reference, toast: "Copied reference")
        }
    }
}

struct JSONRowView: View {
    let row: JSONTreeRow
    let colorScheme: ColorScheme
    let onToggle: () -> Void
    let onKey: () -> Void
    let onValue: () -> Void
    let onShowMore: (() -> Void)?

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            disclosure
            if let key = row.key {
                Button(action: onKey) {
                    highlighted(key, ranges: row.keyHighlights, color: DesignTokens.Colors.jsonKey)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Key \(key)")
                .accessibilityHint("Copies the reference to this value")
                Text(":").foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            valueView
            Spacer(minLength: 0)
            Text(row.typeBadge)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsXS))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
        }
        .font(DesignTokens.Typography.mono(12))
        .padding(.leading, DesignTokens.Spacing.sp2 + CGFloat(row.depth) * DesignTokens.Spacing.sp3)
        .padding(.trailing, DesignTokens.Spacing.sp2)
        .frame(minHeight: 20)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.isContainer {
            Button(action: onToggle) {
                Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 12, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isCollapsed ? "Expand \(row.key ?? "root")" : "Collapse \(row.key ?? "root")")
        } else {
            Color.clear.frame(width: 12, height: 16)
        }
    }

    @ViewBuilder
    private var valueView: some View {
        if row.kind == .truncated {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(row.valueSummary).foregroundStyle(DesignTokens.Colors.warning)
                if let onShowMore {
                    JSONTextButton(title: "Show more", action: onShowMore)
                }
            }
        } else {
            Button(action: onValue) {
                highlighted(row.valueSummary, ranges: row.valueHighlights, color: valueColor)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Value \(row.valueSummary)")
            .accessibilityHint("Copies the value")
        }
    }

    private var valueColor: Color {
        switch row.kind {
        case .string: DesignTokens.Colors.jsonString
        case .number: DesignTokens.Colors.jsonNumber
        case .bool: DesignTokens.Colors.jsonBool
        case .null: DesignTokens.Colors.jsonNull
        case .object, .array, .truncated: DesignTokens.Colors.textSecondary
        }
    }

    private func highlighted(_ text: String, ranges: [Range<Int>], color: Color) -> Text {
        var attributed = AttributedString(text)
        attributed.foregroundColor = color
        let characters = attributed.characters
        for range in ranges where range.upperBound <= characters.count {
            let lower = characters.index(characters.startIndex, offsetBy: range.lowerBound)
            let upper = characters.index(characters.startIndex, offsetBy: range.upperBound)
            attributed[lower ..< upper].backgroundColor = DesignTokens.Colors.accentSoft(for: colorScheme)
        }
        return Text(attributed)
    }
}

// MARK: - Previews

private let previewValue: JSONValue = [
    "accessory": "Living Room Lamp",
    "characteristic": "power",
    "value": true,
    "level": 62.5,
    "tags": ["hue", "kitchen"],
    "meta": ["room": "Living Room", "note key": nil, "payload": ["$truncated": true, "bytes": 312_000]],
]

#Preview("JSONViewer light") {
    JSONViewer(value: previewValue, rootSlug: "event")
        .frame(width: 380, height: 360)
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.light)
}

#Preview("JSONViewer dark") {
    JSONViewer(value: previewValue, rootSlug: "event", onShowMore: {})
        .frame(width: 380, height: 360)
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.dark)
}

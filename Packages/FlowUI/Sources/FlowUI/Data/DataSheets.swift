// DataSheets — the Data tab's sheets (DESIGN §10, §2.2 `sheet.w` 440 pt): Add table (by hand or from a CSV file,
// D-74), Import preview, Rename,
// Delete table / Delete rows confirmations, and the row-detail sheet (JSONViewer with Copy JSON).

import FlowEngine
import FlowStore
import SwiftUI
import UniformTypeIdentifiers

struct DataSheetView: View {
    @Bindable var model: DataModel
    let sheet: DataSheet

    var body: some View {
        Group {
            switch sheet {
            case .newTable: DataNewTableSheet(model: model)
            case .importPreview: DataImportSheet(model: model)
            case let .rename(name): DataRenameSheet(model: model, name: name)
            case let .retention(name): DataRetentionSheet(model: model, name: name)
            case let .deleteTable(name): DataDeleteTableSheet(model: model, name: name)
            case .deleteRows: DataDeleteRowsSheet(model: model)
            case let .rowDetail(id): DataRowDetailSheet(model: model, rowID: id)
            }
        }
        .background(DesignTokens.Colors.surface)
        .presentationSizing(.fitted)
    }
}

/// Sheet chrome: title, body, Cancel + primary/destructive action (mockup 04 `.sheet`).
struct DataSheetFrame<Content: View>: View {
    let title: String
    var confirmTitle: String
    var isDestructive = false
    var canConfirm = true
    var width: CGFloat = DesignTokens.Metrics.sheetWidth
    /// The body scrolls at its measured height, clamped to the window (Add table from CSV, Import).
    var scrollsInWindow = false
    var onConfirm: () async -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var bodyHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text(title)
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            if scrollsInWindow {
                // An explicit height, not `maxHeight` (FlowUI CLAUDE.md gotchas).
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) { content() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
                }
                .frame(height: min(
                    bodyHeight, DataSheetLayout.bodyMaxHeight(windowHeight: WindowMetrics.windowHeight)
                ))
            } else {
                content()
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer()
                SecondaryButton("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, role: isDestructive ? .destructive : nil) {
                    working = true
                    Task {
                        await onConfirm()
                        working = false
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm || working)
            }
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: width).escapeAction { dismiss() }
    }
}

// MARK: - New table

struct DataNewTableSheet: View {
    let model: DataModel
    @State private var name = ""
    @State private var columns: [DraftColumn] = []
    @State private var csv = CSVImportModel()
    @State private var pickingFile = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(ToastCenter.self) private var toasts: ToastCenter?

    struct DraftColumn: Identifiable, Hashable {
        let id = UUID()
        var name = ""
        var type: ColumnType = .text
    }

    private var nameProblem: String? {
        if name.isEmpty {
            return nil
        }
        if !SQLIdentifier.isValid(name) {
            return "Use lower-case letters, digits and _; start with a letter."
        }
        if model.summaries.contains(where: { $0.name == name }) {
            return "A table named “\(name)” already exists."
        }
        return nil
    }

    private var canCreate: Bool {
        guard !name.isEmpty, nameProblem == nil else { return false }
        switch csv.phase {
        case .idle: return columns.allSatisfy { SQLIdentifier.isValid($0.name) }
        case .loaded: return csv.canCreate
        case .loading, .failed: return false
        }
    }

    var body: some View {
        DataSheetFrame(
            title: "Add table", confirmTitle: "Create", canConfirm: canCreate,
            width: DesignTokens.Metrics.sheetWidth * (csv.phase == .idle ? 1 : 2), scrollsInWindow: true
        ) {
            await create()
        } content: {
            LabeledRow("Name") {
                TextField("readings", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
            }
            if let nameProblem {
                FieldMessageText(text: nameProblem)
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                SecondaryButton(
                    csv.phase == .idle ? "From CSV file…" : "Choose another file…",
                    systemImage: "tablecells"
                ) {
                    pickingFile = true
                }
                .disabled(csv.isLoading)
                if csv.phase != .idle, !csv.isLoading {
                    TextButton("Remove file", systemImage: "xmark") { csv.reset() }
                }
            }
            switch csv.phase {
            case .idle: manualColumns
            case .loading: loading
            case let .failed(message): FieldMessageText(
                    text: "Could not read \(csv.fileName ?? "the file"): \(message)"
                )
            case .loaded: DataCSVDraft(csv: csv)
            }
            if let error {
                FieldMessageText(text: error)
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case let .success(url): csv.load(url: url)
            case let .failure(failure): error = "Could not open the file: \(failure.localizedDescription)"
            }
        }
        .onChange(of: csv.phase) { previous, phase in
            guard phase == .loaded, previous == .loading, let suggested = csv.suggestedTableName else { return }
            if name.isEmpty || name == fileSuggestion {
                name = suggested
            }
            fileSuggestion = suggested
        }
        .onDisappear { csv.cancel() }
    }

    /// The last name taken from a file, replaced again when another file is chosen unless the user edited it.
    @State private var fileSuggestion: String?

    private var loading: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            ProgressView().controlSize(.small)
            Text("Reading \(csv.fileName ?? "the file")…")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer()
            TextButton("Cancel") { csv.cancel() }
        }
    }

    @ViewBuilder private var manualColumns: some View {
        DataPopoverTitle("Columns")
        Text("Each column is computed from a key in data and indexed. json keeps a key nested; every key can be "
            + "promoted later.")
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        ForEach($columns) { $column in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                TextField("column", text: $column.name)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                PopupButton(
                    selection: Binding(get: { column.type }, set: {
                        if let type = $0 {
                            column.type = type
                        }
                    }),
                    items: ColumnType.allCases.map { PopupItem($0, title: $0.rawValue) },
                    accessibilityLabel: "Type of \(column.name)"
                )
                .frame(width: DesignTokens.Metrics.rowHeight * 4)
                IconButton(systemImage: "minus.circle", label: "Remove \(column.name)", density: .dense) {
                    columns.removeAll { $0.id == column.id }
                }
            }
        }
        TextButton("Add column", systemImage: "plus") { columns.append(DraftColumn()) }
    }

    private func create() async {
        do {
            if csv.isLoaded {
                let count = try await csv.create(named: name, in: model)
                dismiss()
                toasts?.show("Added \(name) with \(count == 1 ? "1 row" : "\(DataFormat.count(count)) rows")")
            } else {
                try await model.createTable(name, columns: columns.map { DeclaredColumn(name: $0.name, type: $0.type) })
                dismiss()
            }
        } catch {
            self.error = String(describing: error)
        }
    }
}

/// The CSV half of Add table (D-74): row and column counts, the inferred columns with editable names and types,
/// a 20-row preview and the cells that block Create.
struct DataCSVDraft: View {
    @Bindable var csv: CSVImportModel

    var body: some View {
        Text(csv.isValidating ? "\(csv.summary) · checking…" : csv.summary)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        DataPopoverTitle("Columns")
        CSVColumnsList(csv: csv)
        DataPopoverTitle("Preview")
        DataCSVPreviewGrid(columns: csv.columns, rows: csv.previewRows)
        if csv.problemCount > 0 {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                FieldMessageText(text: csv.problemCount == 1
                    ? "1 cell does not match its column type. Change the type back, or fix the file."
                    : "\(DataFormat.count(csv.problemCount)) cells do not match their column type. Change the type "
                    + "back, or fix the file.")
                ForEach(csv.problems, id: \.self) { FieldMessageText(text: $0.description) }
                if csv.problemCount > csv.problems.count {
                    FieldMessageText(text: "…and \(DataFormat.count(csv.problemCount - csv.problems.count)) more.")
                }
            }
        }
    }
}

/// Heights of the Add table and Import sheets' lists and bodies. Every list gets an explicit height from its item
/// count: a `ScrollView` or lazy stack capped only by `maxHeight` inside a sheet measures as its padding and
/// renders empty (CSV sheet, 2026-11-04; the SQL popover's `listHeight`, 2026-10-31).
enum DataSheetLayout {
    /// Column rows shown in the CSV columns list before it scrolls.
    static let maxColumnRows = 12
    /// One preview row, header or cell: `table.dgrid th { height: 26px }`.
    static let previewRowHeight = DataMetrics.headerHeight
    /// The Import preview's header: the column name over its type popup.
    static let importHeaderHeight = DataMetrics.headerHeight + DesignTokens.Metrics.rowHeight

    /// A preview grid's height: the header plus up to ``DataMetrics/importPreviewRows`` rows; hairlines are
    /// overlays and add nothing. The grid scrolls only horizontally.
    static func previewHeight(rows: Int, headerHeight: CGFloat = previewRowHeight) -> CGFloat {
        headerHeight + CGFloat(min(max(rows, 0), DataMetrics.importPreviewRows)) * previewRowHeight
    }

    /// The tallest a sheet body may be in a window `windowHeight` tall: the window less `sp6` above and below,
    /// the sheet's padding, its title and footer rows and the gaps between them; never negative.
    static func bodyMaxHeight(windowHeight: CGFloat) -> CGFloat {
        let chrome = 2 * DesignTokens.Spacing.sp6 + 2 * DesignTokens.Spacing.sp5 + 2 * DesignTokens.Spacing.sp3
            + 2 * DesignTokens.Metrics.rowHeight
        return max(0, windowHeight - chrome)
    }
}

/// The CSV file's inferred columns: name field, type popup and examples, one fixed-height row each, with a
/// one-line row under a column whose name is unusable. Up to ``DataSheetLayout/maxColumnRows`` rows show in a
/// plain stack; past that the list scrolls inside an explicit height.
struct CSVColumnsList: View {
    @Bindable var csv: CSVImportModel

    /// The height for `count` rows (columns plus name-problem lines), `sp1` apart, at most the visible maximum.
    static func height(count: Int) -> CGFloat {
        let visible = CGFloat(min(max(count, 0), DataSheetLayout.maxColumnRows))
        return visible * DesignTokens.Metrics.rowHeight + max(visible - 1, 0) * DesignTokens.Spacing.sp1
    }

    private var rowCount: Int {
        csv.columns.count + csv.columns.count { csv.nameProblem(of: $0) != nil }
    }

    var body: some View {
        if rowCount <= DataSheetLayout.maxColumnRows {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) { rows }
                .frame(height: Self.height(count: rowCount), alignment: .top)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) { rows }
            }
            .frame(height: Self.height(count: rowCount))
        }
    }

    private var rows: some View {
        ForEach($csv.columns) { $column in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                TextField("column", text: $column.name)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                    .frame(width: DesignTokens.Metrics.sheetWidth * 0.45)
                PopupButton(
                    selection: Binding(get: { column.type }, set: {
                        if let type = $0 {
                            csv.setType(type, for: column.id)
                        }
                    }),
                    items: ColumnType.allCases.map { PopupItem($0, title: $0.rawValue) },
                    accessibilityLabel: "Type of \(column.name)"
                )
                .frame(width: DesignTokens.Metrics.rowHeight * 4)
                Text(Self.examples(column))
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: DesignTokens.Metrics.rowHeight)
            if let problem = csv.nameProblem(of: column) {
                FieldMessageText(text: problem)
                    .lineLimit(1)
                    .frame(height: DesignTokens.Metrics.rowHeight, alignment: .leading)
            }
        }
    }

    private static func examples(_ column: InferredColumn) -> String {
        var text = column.examples.isEmpty ? "all empty" : "e.g. " + column.examples.joined(separator: ", ")
        if column.nullable, !column.examples.isEmpty {
            text += " · some empty"
        }
        return text
    }
}

/// The first rows of a CSV file as written, one monospaced cell per column; empty cells read NULL.
struct DataCSVPreviewGrid: View {
    let columns: [InferredColumn]
    let rows: [[String]]

    /// The grid's height for `rows` preview rows, header included.
    static func height(rows: Int) -> CGFloat {
        DataSheetLayout.previewHeight(rows: rows)
    }

    private var cellWidth: CGFloat {
        DataMetrics.defaultWidth(for: .text, name: "")
    }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(columns) { column in
                        Text(column.name)
                            .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM).weight(.semibold))
                            .lineLimit(1)
                            .padding(DesignTokens.Spacing.sp1)
                            .frame(width: cellWidth, alignment: .leading)
                    }
                }
                .frame(height: DataSheetLayout.previewRowHeight)
                .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
                ForEach(rows.prefix(DataMetrics.importPreviewRows).indices, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(columns) { column in
                            let cell = column.index < rows[row].count ? rows[row][column.index] : ""
                            let empty = cell.trimmingCharacters(in: .whitespaces).isEmpty
                            Text(empty ? "NULL" : cell.replacingOccurrences(of: "\n", with: " "))
                                .font(DesignTokens.Typography.mono(DataMetrics.monoSize))
                                .foregroundStyle(empty ? DesignTokens.Colors.textTertiary : DesignTokens.Colors
                                    .textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, DesignTokens.Spacing.sp1)
                                .padding(.vertical, DataDensity.compact.verticalPadding)
                                .frame(width: cellWidth, alignment: .leading)
                        }
                    }
                    .frame(height: DataSheetLayout.previewRowHeight)
                    .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: Self.height(rows: rows.count))
        .background(DesignTokens.Colors.surfaceSunken, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
    }
}

// MARK: - Import

struct DataImportSheet: View {
    @Bindable var model: DataModel
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DataSheetFrame(
            title: "Import rows", confirmTitle: "Import",
            canConfirm: SQLIdentifier.isValid(model.importTableName) && model.importPreview?.sourceRows
                .isEmpty == false,
            width: DesignTokens.Metrics.sheetWidth * 2, scrollsInWindow: true
        ) {
            do {
                if let result = try await model.commitImport() {
                    model.errorMessage = nil
                    dismiss()
                    if !result.createdTable || model.openTable == nil {
                        await model.open(model.importTableName)
                    }
                }
            } catch {
                self.error = String(describing: error)
            }
        } content: {
            LabeledRow("Table") {
                TextField("table", text: $model.importTableName)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
            }
            Text(summary)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let preview = model.importPreview {
                previewGrid(preview)
            }
            if let error {
                FieldMessageText(text: error)
            }
        }
    }

    private var summary: String {
        guard let preview = model.importPreview else { return "" }
        let rows = preview.sourceRows.count == 1 ? "1 row" : "\(DataFormat.count(preview.sourceRows.count)) rows"
        var text = model.importAppends
            ? "\(rows) will be appended to “\(model.importTableName)”; its columns stay as they are."
            : "\(rows) will go into a new table with the columns below. Change a type if the guess is wrong."
        if !preview.skippedColumns.isEmpty {
            text += " Skipped: \(preview.skippedColumns.joined(separator: ", "))."
        }
        return text
    }

    private func previewGrid(_ preview: ImportPreview) -> some View {
        let rows = Array(preview.typedRows.prefix(DataMetrics.importPreviewRows))
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(preview.columns.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                            Text(preview.columns[index].name)
                                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM).weight(.semibold))
                            PopupButton(
                                selection: Binding(
                                    get: { model.importPreview?.columns[index].type },
                                    set: {
                                        if let type = $0 {
                                            model.importPreview?.columns[index].type = type
                                        }
                                    }
                                ),
                                items: ColumnType.allCases.map { PopupItem($0, title: $0.rawValue) },
                                accessibilityLabel: "Type of \(preview.columns[index].name)"
                            )
                            .disabled(model.importAppends)
                        }
                        .padding(DesignTokens.Spacing.sp1)
                        .frame(width: DataMetrics.defaultWidth(for: .text, name: ""), alignment: .leading)
                    }
                }
                .frame(height: DataSheetLayout.importHeaderHeight)
                .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
                ForEach(rows.indices, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(preview.columns) { column in
                            Text(DataFormat.cellText(rows[row][column.name] ?? .null))
                                .font(DesignTokens.Typography.mono(DataMetrics.monoSize))
                                .foregroundStyle(rows[row][column.name] == nil
                                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, DesignTokens.Spacing.sp1)
                                .padding(.vertical, DataDensity.compact.verticalPadding)
                                .frame(width: DataMetrics.defaultWidth(for: .text, name: ""), alignment: .leading)
                        }
                    }
                    .frame(height: DataSheetLayout.previewRowHeight)
                    .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: DataSheetLayout.previewHeight(
            rows: rows.count, headerHeight: DataSheetLayout.importHeaderHeight
        ))
        .background(DesignTokens.Colors.surfaceSunken, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
    }
}

// MARK: - Rename, delete

struct DataRenameSheet: View {
    let model: DataModel
    let name: String
    @State private var newName: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(model: DataModel, name: String) {
        self.model = model
        self.name = name
        _newName = State(initialValue: name)
    }

    var body: some View {
        DataSheetFrame(
            title: "Rename “\(name)”", confirmTitle: "Rename",
            canConfirm: SQLIdentifier.isValid(newName) && newName != name
        ) {
            do {
                try await model.renameTable(name, to: newName)
                dismiss()
            } catch {
                self.error = String(describing: error)
            }
        } content: {
            LabeledRow("Name") {
                TextField("name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
            }
            DataWritersWarning(
                writers: model.writers[name] ?? [],
                verb: "write",
                consequence:
                "Their next write creates a new “\(name)” table unless you change their Store action too."
            )
            if let error {
                FieldMessageText(text: error)
            }
        }
    }
}

struct DataDeleteTableSheet: View {
    let model: DataModel
    let name: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rows = model.summaries.first { $0.name == name }?.info.rowCount ?? 0
        DataSheetFrame(title: "Delete “\(name)”?", confirmTitle: "Delete", isDestructive: true) {
            do {
                try await model.dropTable(name)
                dismiss()
            } catch {
                self.error = String(describing: error)
            }
        } content: {
            Text("The table and its \(DataFormat.count(rows)) rows are removed. This cannot be undone.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            DataWritersWarning(
                writers: model.writers[name] ?? [],
                verb: "write",
                consequence:
                "Their next write creates the table again, empty."
            )
            if let error {
                FieldMessageText(text: error)
            }
        }
    }
}

struct DataDeleteRowsSheet: View {
    let model: DataModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let count = model.selection.count
        DataSheetFrame(
            title: count == 1 ? "Delete 1 row?" : "Delete \(count) rows?", confirmTitle: "Delete",
            isDestructive: true, canConfirm: count > 0
        ) {
            await model.deleteSelectedRows()
            dismiss()
        } content: {
            Text("The selected rows are removed from “\(model.openTable ?? "")”. This cannot be undone.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "N Flows write to this table" (warning tint), listing the Store actions.
struct DataWritersWarning: View {
    let writers: [String]
    let verb: String
    let consequence: String

    var body: some View {
        if !writers.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                Text(writers
                    .count == 1 ? "1 Store action \(verb)s to this table:" :
                    "\(writers.count) Store actions \(verb) to this table:")
                    .font(DesignTokens.Typography.subtitle.weight(.semibold))
                Text(writers.joined(separator: ", "))
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                Text(consequence)
                    .font(DesignTokens.Typography.subtitle)
            }
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(DesignTokens.Spacing.sp2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                DesignTokens.Colors.warningSoft,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
        }
    }
}

// MARK: - Row detail

struct DataRowDetailSheet: View {
    let model: DataModel
    let rowID: Int64
    @Environment(\.dismiss) private var dismiss
    @Environment(ToastCenter.self) private var toasts: ToastCenter?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            HStack {
                Text("Row \(rowID)")
                    .font(DesignTokens.Typography.panelTitle)
                Text(model.openTable.map(model.title(of:)) ?? "")
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer()
                IconButton(systemImage: "xmark", label: "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            JSONViewer(
                value: model.rowObject(id: rowID) ?? .null,
                emptyText: "This row is no longer on the page.",
                onCopyJSON: { toasts?.show(CopyJSON.toastMessage) }
            )
            .frame(minHeight: DesignTokens.Metrics.sheetWidth * 0.6, maxHeight: DesignTokens.Metrics.sheetWidth * 1.2)
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth * 1.4)
    }
}

// MARK: - Retention

/// The choices of the Retention sheet (D-68).
enum RetentionChoice: Hashable, CaseIterable {
    case forever, d30, d90, d365, custom

    var label: String {
        switch self {
        case .forever: "Keep forever"
        case .d30: "30 days"
        case .d90: "90 days"
        case .d365: "365 days"
        case .custom: "Custom…"
        }
    }

    var days: Int? {
        switch self {
        case .d30: 30
        case .d90: 90
        case .d365: 365
        case .forever, .custom: nil
        }
    }

    /// The choice that shows a stored value.
    static func choice(for days: Int?) -> RetentionChoice {
        guard let days else { return .forever }
        return allCases.first { $0.days == days } ?? .custom
    }

    /// The days to store, or `nil` meaning "forever"; `.failure` when a custom value is not a whole number >= 1.
    func resolve(custom: String) -> Result<Int?, RetentionInputError> {
        guard self == .custom else { return .success(days) }
        guard let value = Int(custom.trimmingCharacters(in: .whitespaces)), value >= 1 else {
            return .failure(RetentionInputError())
        }
        return .success(value)
    }
}

struct RetentionInputError: Error, Equatable {}

struct DataRetentionSheet: View {
    let model: DataModel
    let name: String
    @State private var choice: RetentionChoice
    @State private var custom: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(model: DataModel, name: String) {
        self.model = model
        self.name = name
        let current = model.retentionDays(for: name)
        let initial = RetentionChoice.choice(for: current)
        _choice = State(initialValue: initial)
        _custom = State(initialValue: initial == .custom ? current.map(String.init) ?? "" : "")
    }

    private var resolved: Result<Int?, RetentionInputError> {
        choice.resolve(custom: custom)
    }

    var body: some View {
        DataSheetFrame(
            title: "Retention for “\(name)”", confirmTitle: "Save",
            canConfirm: (try? resolved.get()) != nil || choice != .custom
        ) {
            guard case let .success(days) = resolved else { return }
            if await model.setRetention(table: name, days: days) {
                dismiss()
            } else {
                error = model.errorMessage
            }
        } content: {
            LabeledRow("Keep rows") {
                Picker("Keep rows", selection: $choice) {
                    ForEach(RetentionChoice.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if choice == .custom {
                LabeledRow("Days") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        TextFieldControl("Days", text: $custom).frame(width: 90)
                        Text("days")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
            }
            Text(
                "Rows older than this are deleted when retention runs, including Prune now. Keep forever never deletes."
            )
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            if let error {
                FieldMessageText(text: error)
            }
        }
    }
}

#Preview("Add table — from CSV") {
    let csv = CSVImportModel()
    csv.load(text: "room,humidity,open\nattic,41.5,yes\nhall,,no\ncellar,63,no\n", fileName: "Humidity Log.csv")
    return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) { DataCSVDraft(csv: csv) }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth * 2)
        .background(DesignTokens.Colors.surface)
}

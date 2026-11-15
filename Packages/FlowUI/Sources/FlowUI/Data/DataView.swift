// DataView — the Data tab (DESIGN §10, §12 #29, D-33): the overview of user tables, or one table's grid with query
// mode; sheets, file import/export and the grid's key commands live here.

import FlowEngine
import FlowStore
import SwiftUI
import UniformTypeIdentifiers

struct DataView: View {
    @Bindable var model: DataModel
    /// The Flows, for "Written by".
    var flows: [Flow] = []
    @State private var toasts = ToastCenter()

    var body: some View {
        Group {
            if model.openTable != nil {
                DataTableView(model: model)
            } else {
                DataOverviewView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
        .background { DataKeyCommands(model: model, toasts: toasts) }
        .toastHost(toasts)
        .sheet(item: $model.sheet) { sheet in
            DataSheetView(model: model, sheet: sheet)
                .environment(toasts)
        }
        .fileImporter(
            isPresented: $model.isImporting,
            allowedContentTypes: [.commaSeparatedText, .json, .plainText]
        ) { result in
            importFile(result)
        }
        .fileExporter(
            isPresented: Binding(get: { model.pendingExport != nil }, set: {
                if !$0 {
                    model.pendingExport = nil
                }
            }),
            document: model.pendingExport.map { DataExportFile(data: $0.data) },
            contentType: model.pendingExport?.format == .json ? .json : .commaSeparatedText,
            defaultFilename: model.pendingExport?.filename
        ) { result in
            if case .failure = result {
                model.errorMessage = "Could not save the export."
            }
        }
        .task { await model.start() }
        .task { await model.keepStatsFresh() }
        .onDisappear { model.stop() }
        .onChange(of: flows, initial: true) { _, flows in model.updateWriters(flows: flows) }
    }

    private func importFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            // Look at the size before reading: a huge file must not be loaded just to be refused.
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ImportPreview.maxFileBytes else {
                throw CSVFormat.ParseError.tooLarge(bytes: size, limit: ImportPreview.maxFileBytes)
            }
            try model.prepareImport(data: Data(contentsOf: url), filename: url.lastPathComponent)
            model.sheet = .importPreview
        } catch {
            model.errorMessage = "Could not read the file: \(error)"
        }
    }
}

/// The exported bytes for `.fileExporter`.
struct DataExportFile: FileDocument {
    static var readableContentTypes: [UTType] {
        [.commaSeparatedText, .json]
    }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The grid's keys as hidden shortcut buttons (DESIGN §10): ⌘C copies the selection as CSV, ↩ opens the row
/// detail, ⌫ asks to delete, ⌘A selects the page, ⌘↩ runs the query. They stand down while a field is editing,
/// a sheet is up or a header menu is open (D-106: the menu's fields own ⌫ and ↩, whichever field had focus before;
/// see `areLive`).
struct DataKeyCommands: View {
    let model: DataModel
    let toasts: ToastCenter

    /// Whether the grid's key commands are live: a table is open, no Data field is editing, no sheet is up and no
    /// header menu is open. The open menu is read from its own center, never mirrored into `isEditingText`: a field
    /// that loses focus to the menu's search clears that flag, and ⌫ typed in the menu would then ask to delete rows.
    static func areLive(
        hasOpenTable: Bool, isEditingText: Bool, hasSheet: Bool, isHeaderMenuOpen: Bool
    ) -> Bool {
        hasOpenTable && !isEditingText && !hasSheet && !isHeaderMenuOpen
    }

    /// `areLive` over `model`.
    static func areLive(_ model: DataModel) -> Bool {
        areLive(
            hasOpenTable: model.openTable != nil, isEditingText: model.isEditingText, hasSheet: model.sheet != nil,
            isHeaderMenuOpen: model.headerMenus.openColumn != nil
        )
    }

    var body: some View {
        let idle = Self.areLive(model)
        let rows = model.isQueryMode ? 0 : model.selection.count
        ZStack {
            key("Copy Rows", "c", enabled: idle && rows > 0) { copySelection() }
            key("Open Row", .return, [], enabled: idle && rows == 1) {
                if let id = model.selection.first {
                    model.sheet = .rowDetail(id)
                }
            }
            key("Delete Rows", .delete, [], enabled: idle && rows > 0 && !model.isBuiltIn) { model.sheet = .deleteRows }
            key("Select All Rows", "a", enabled: idle && !model.isQueryMode) {
                model.selection = Set(model.page?.rows.map(\.id) ?? [])
            }
            key(
                "Run Query", .return, .command,
                enabled: model.isQueryMode && model.sheet == nil && model.headerMenus.openColumn == nil
            ) {
                Task { await model.runQuery() }
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func copySelection() {
        guard let csv = model.selectionCSV() else { return }
        CopyJSON.copyToPasteboard(csv)
        let count = model.selection.count
        toasts.show(count == 1 ? "Copied 1 row as CSV" : "Copied \(count) rows as CSV")
    }

    private func key(
        _ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = .command, enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(!enabled)
    }
}

/// A Data toolbar search field (mockup 04 `.search-field`).
struct DataSearchField: View {
    let placeholder: String
    @Binding var text: String
    var onFocusChange: (Bool) -> Void = { _ in }
    var onSubmit: () -> Void = {}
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
                .onSubmit(onSubmit)
                .onKeyPress(.escape) {
                    text = ""
                    focused = false
                    return .handled
                }
            if !text.isEmpty {
                Button {
                    text = ""
                    onSubmit()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(width: DataMetrics.searchWidth, height: DesignTokens.Metrics.rowHeight)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border, lineWidth: 1)
        )
        .onChange(of: focused) { _, isFocused in onFocusChange(isFocused) }
        .holdsTextEntry(focused)
        .accessibilityLabel(placeholder)
    }
}

/// The 44 pt toolbar strip of the Data views (mockup 04 `.view-toolbar.data-toolbar`).
struct DataToolbar<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            content()
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(minHeight: DesignTokens.Metrics.toolbarHeight)
        .background(DesignTokens.Colors.surface)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
    }
}

/// An inline error line (danger), dismissable.
struct DataErrorBanner: View {
    let message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.Colors.danger)
                .accessibilityHidden(true)
            Text(message)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(3)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            IconButton(systemImage: "xmark", label: "Dismiss", density: .dense, action: onDismiss)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp1)
        .background(DesignTokens.Colors.dangerSoft)
    }
}

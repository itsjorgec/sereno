// CredentialsContentView — the Credentials toolbar, table (`CredentialsTable` on `SectionGrid`, D-102, D-106) and
// sheets (DESIGN §10, mockup 04). Takes the model and two closures so previews and tests need no AppModel.

import FlowEngine
import FlowServices
import FlowStore
import SwiftUI

enum CredentialSheet: Identifiable, Hashable {
    case create
    case edit(String)
    case replace(String)
    case delete(String)

    var id: Self {
        self
    }
}

struct CredentialsContentView: View {
    @Bindable var model: CredentialsModel
    let now: Date
    let onOpenUse: (CredentialUse) -> Void
    let announce: (String) -> Void

    @State private var sheet: CredentialSheet?
    @State private var filterPresentation = TableFilterPresentation()

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            tableFilters.bar
            CredentialsTable(
                model: model, now: now,
                onEdit: { sheet = .edit($0) }, onDelete: { sheet = .delete($0) }, onAdd: { sheet = .create },
                onOpenUse: onOpenUse
            )
            footer
        }
        // The header menus draw over the toolbar, chips and table, never clipped by its scroll view (D-106).
        .tableHeaderMenuHost(model.headerMenus)
        .background(DesignTokens.Colors.surface)
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .background(DesignTokens.Colors.surface)
                .presentationSizing(.fitted)
        }
        .onChange(of: sheet != nil, initial: true) { _, presented in
            model.isPresentingSheet = presented
            // A sheet (a row opened, ⌘N) closes the header menu (D-106).
            if presented {
                model.headerMenus.dismiss()
            }
        }
        // Leaving the section takes its sheet with it; a model kept by `AppModel` must not report one as up.
        .onDisappear { model.isPresentingSheet = false }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        SectionListHeader(
            title: "Credentials", search: $model.search, searchPlaceholder: "Search credentials",
            count: model.isLoaded ? countLabel : nil, addNoun: "credential", addHelp: "Add a credential",
            onAdd: { sheet = .create },
            filters: { tableFilters.button }
        )
    }

    /// The Filter button and the "Where" chips (D-103): the editor's "is any of" / "is none of" show the value
    /// checklist, and a chip reopens its column's header menu (D-106).
    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: CredentialTableListing.filterColumns, filters: $model.filters, presentation: $filterPresentation,
            values: { [model] in await model.headerValues($0) },
            reopen: { [model] in model.headerMenus.requestOpen($0.column) }
        )
    }

    private var countLabel: String {
        SectionCount.text(
            shown: model.visibleItems.count, total: model.items.count, singular: "credential",
            plural: "credentials", filtered: model.isNarrowed
        )
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = model.errorMessage {
                FieldMessageView(message: .error(error))
                    .padding(DesignTokens.Spacing.sp3)
            }
            Text("Secrets live in the macOS Keychain. They never appear in exports, logs or this window.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .padding(.vertical, DesignTokens.Spacing.sp2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: CredentialSheet) -> some View {
        switch sheet {
        case .create:
            CredentialFormSheet(
                model: model, mode: .create, onReplaceSecret: { _ in },
                onFinish: { finish($0.map { "Created “\($0)”" }) }
            )
        case let .edit(name):
            CredentialFormSheet(
                model: model, mode: .edit(name),
                onReplaceSecret: { self.sheet = .replace($0) },
                onFinish: { finish($0.map { "Saved “\($0)”" }) }
            )
        case let .replace(name):
            ReplaceSecretSheet(model: model, name: name) { saved in
                finish(saved.map { "Secret replaced for “\($0)”" })
            }
        case let .delete(name):
            DeleteCredentialSheet(model: model, name: name, onOpenUse: onOpenUse) { deleted in
                finish(deleted.map { "Deleted “\($0)”" })
            }
        }
    }

    private func finish(_ message: String?) {
        sheet = nil
        if let message {
            announce(message)
        }
    }
}

// MARK: - Preview

@MainActor
private enum CredentialsPreview {
    static func model(empty: Bool = false) -> CredentialsModel {
        let store = InMemorySecretStore()
        guard let database = try? AppDatabase.inMemory() else { fatalError("in-memory database") }
        let model = CredentialsModel(secretStore: store, repository: CredentialRepository(database: database))
        if !empty {
            Task {
                await model.create(name: "pushover_app", kind: .apiKey, secret: "example", note: "Used for alerts")
                await model.create(name: "webhook_secret", kind: .custom, secret: "example", note: nil)
            }
        } else {
            Task { await model.refresh() }
        }
        return model
    }
}

#Preview("Credentials") {
    CredentialsContentView(model: CredentialsPreview.model(), now: Date(), onOpenUse: { _ in }, announce: { _ in })
        .frame(width: 760, height: 360)
}

#Preview("Credentials empty") {
    CredentialsContentView(
        model: CredentialsPreview.model(empty: true), now: Date(), onOpenUse: { _ in }, announce: { _ in }
    )
    .frame(width: 760, height: 360)
}

// CredentialsContentView — the Credentials table, toolbar and sheets (DESIGN §10, mockup 04). Takes the model and
// two closures so previews and tests need no AppModel.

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

private enum Column {
    static let kind: CGFloat = 112
    static let created: CGFloat = 96
    static let lastUsed: CGFloat = 96
    static let uses: CGFloat = 100
}

struct CredentialsContentView: View {
    @Bindable var model: CredentialsModel
    let now: Date
    let onOpenUse: (CredentialUse) -> Void
    let announce: (String) -> Void

    @State private var sheet: CredentialSheet?
    @State private var usagePopover: String?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(DesignTokens.Colors.border)
            if model.items.isEmpty, model.isLoaded {
                emptyState
            } else {
                table
            }
        }
        .background(DesignTokens.Colors.surface)
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text("Credentials")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            TextFieldControl("Search credentials", text: $model.search, placeholder: "Search credentials")
                .frame(maxWidth: 220)
            Spacer(minLength: 0)
            if model.isLoaded {
                Text(countLabel)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            PrimaryAddButton(noun: "credential", help: "Add a credential") { sheet = .create }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.toolbarHeight)
    }

    private var countLabel: String {
        let total = model.items.count
        let shown = model.visibleItems.count
        if !model.search.trimmingCharacters(in: .whitespaces).isEmpty {
            return "\(shown) of \(total) credentials"
        }
        return total == 0 ? "No credentials" : total == 1 ? "1 credential" : "\(total) credentials"
    }

    // MARK: Table

    private var table: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(model.visibleItems) { item in
                        row(item)
                        Divider().overlay(DesignTokens.Colors.border)
                    }
                } header: {
                    header
                }
            }
            if let error = model.errorMessage {
                FieldMessageView(message: .error(error))
                    .padding(DesignTokens.Spacing.sp3)
            }
            Text("Secrets live in the macOS Keychain. They never appear in exports, logs or this window.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .padding(.vertical, DesignTokens.Spacing.sp2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            headerCell("Name").frame(maxWidth: .infinity, alignment: .leading)
            headerCell("Kind").frame(width: Column.kind, alignment: .leading)
            headerCell("Created").frame(width: Column.created, alignment: .leading)
            headerCell("Last used").frame(width: Column.lastUsed, alignment: .leading)
            headerCell("Referenced by").frame(width: Column.uses, alignment: .leading)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.rowHeight)
        .background(DesignTokens.Colors.surfaceSunken)
        .overlay(alignment: .bottom) { Divider().overlay(DesignTokens.Colors.border) }
    }

    private func headerCell(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsSM,
                weight: DesignTokens.Typography.weightSemibold
            ))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }

    private func row(_ item: CredentialItem) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(item.name)
                .font(DesignTokens.Typography.template)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            cell(CredentialsFormat.kindLabel(item.kind), width: Column.kind)
            cell(CredentialsFormat.created(item.createdAt), width: Column.created)
            cell(CredentialsFormat.relative(item.lastUsedAt, now: now), width: Column.lastUsed)
            usageCell(item).frame(width: Column.uses, alignment: .leading)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(minHeight: DesignTokens.Metrics.rowHeight + 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { sheet = .edit(item.name) }
        .contextMenu {
            Button("Edit…") { sheet = .edit(item.name) }
            Button("Reveal usage") { usagePopover = item.name }
                .disabled(item.uses.isEmpty)
            Divider()
            Button("Delete…", role: .destructive) { sheet = .delete(item.name) }
        }
        .accessibilityElement(children: .combine)
    }

    private func cell(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
    }

    @ViewBuilder
    private func usageCell(_ item: CredentialItem) -> some View {
        if item.uses.isEmpty {
            Text("—")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        } else {
            Button { usagePopover = item.name } label: {
                Text(CredentialsFormat.usageLabel(item.useCount))
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.accent)
            }
            .buttonStyle(.plain)
            .popover(isPresented: usageBinding(item.name), arrowEdge: .bottom) {
                usagePopoverContent(item)
            }
            .accessibilityLabel("\(CredentialsFormat.usageLabel(item.useCount)) use \(item.name)")
        }
    }

    private func usageBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { usagePopover == name },
            set: {
                if !$0, usagePopover == name {
                    usagePopover = nil
                }
            }
        )
    }

    private func usagePopoverContent(_ item: CredentialItem) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text("Used by")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.sp2)
            CredentialUseList(uses: item.uses) { use in
                usagePopover = nil
                onOpenUse(use)
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .frame(minWidth: 230, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "key")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXL * 2))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text("No credentials yet")
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text("Store API keys and tokens in the macOS Keychain, then use them in an HTTP Request as")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
            Text("{{ credentials.name }}")
                .font(DesignTokens.Typography.mono(12))
                .foregroundStyle(DesignTokens.Colors.accent)
            PrimaryAddButton(noun: "credential", help: "Add a credential") { sheet = .create }
                .padding(.top, DesignTokens.Spacing.sp2)
        }
        .padding(DesignTokens.Spacing.sp6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

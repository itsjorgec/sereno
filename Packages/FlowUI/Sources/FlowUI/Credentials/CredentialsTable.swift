// CredentialsTable — the Credentials table (DESIGN §10, D-102): Name · Kind · Created · Last used · Referenced by,
// the system table in the `DevicesTable` pattern. A click on a header sorts by it (Name ascending by default), a
// second click reverses; a row opens the way a Devices row does (its Edit sheet); the row menu is Edit… · Reveal
// usage · Delete…. Never renders a credential value (ADR 0019): rows carry names and metadata only.

import FlowStore
import SwiftUI

struct CredentialsTable: View {
    @Bindable var model: CredentialsModel
    let now: Date
    @Binding var usagePopover: String?
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void
    let onAdd: () -> Void
    let onOpenUse: (CredentialUse) -> Void

    /// The header's sort indicator follows the model, as in Devices.
    private var sortOrder: Binding<[KeyPathComparator<CredentialItem>]> {
        Binding(
            get: { [Self.comparator(for: model.sort.column, ascending: model.sort.ascending)] },
            set: { order in
                guard let first = order.first, let column = Self.column(for: first.keyPath) else { return }
                model.sort = CredentialSort(column: column, ascending: first.order == .forward)
            }
        )
    }

    var body: some View {
        let items = model.visibleItems
        Table(of: CredentialItem.self, selection: $model.selectedName, sortOrder: sortOrder) {
            columns
        } rows: {
            ForEach(items) { item in
                TableRow(item)
            }
        }
        .contextMenu(forSelectionType: String.self, menu: { names in
            if let name = names.first, let item = model.item(named: name) {
                menu(item)
            }
        }, primaryAction: { names in
            // A click (or ↩) on a row opens it, as a Devices row opens its page: here, its Edit sheet.
            if let name = names.first {
                onEdit(name)
            }
        })
        .overlay {
            if model.isLoaded, items.isEmpty {
                emptyState
            }
        }
        .accessibilityLabel("Credentials")
    }

    @TableColumnBuilder<CredentialItem, KeyPathComparator<CredentialItem>>
    private var columns: some TableColumnContent<CredentialItem, KeyPathComparator<CredentialItem>> {
        TableColumn("Name", value: \.name) { item in
            // Monospaced: the name is what the user types in `{{ credentials.name }}`.
            Text(item.name)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
        }
        .width(min: Columns.nameMin, ideal: Columns.nameIdeal)
        TableColumn("Kind", value: \.kindLabel) { item in
            cellText(item.kindLabel)
        }
        .width(min: Columns.kindMin, ideal: Columns.kindIdeal)
        TableColumn("Created", value: \.createdKey) { item in
            cellText(CredentialsFormat.created(item.createdAt))
        }
        .width(min: Columns.createdMin, ideal: Columns.createdIdeal)
        TableColumn("Last used", value: \.lastUsedKey) { item in
            cellText(CredentialsFormat.relative(item.lastUsedAt, now: now))
        }
        .width(min: Columns.lastUsedMin, ideal: Columns.lastUsedIdeal)
        TableColumn("Referenced by", value: \.useCount) { item in
            usageCell(item)
        }
        .width(min: Columns.referencedByMin, ideal: Columns.referencedByIdeal)
    }

    private typealias Columns = DesignTokens.Metrics.CredentialColumns

    private func cellText(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func menu(_ item: CredentialItem) -> some View {
        Button("Edit…") { onEdit(item.name) }
        Button("Reveal usage") { usagePopover = item.name }
            .disabled(item.uses.isEmpty)
        Divider()
        Button("Delete…", role: .destructive) { onDelete(item.name) }
    }

    // MARK: Referenced by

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

    @ViewBuilder
    private var emptyState: some View {
        if model.items.isEmpty {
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
                PrimaryAddButton(noun: "credential", help: "Add a credential", action: onAdd)
                    .padding(.top, DesignTokens.Spacing.sp2)
            }
            .padding(DesignTokens.Spacing.sp6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DesignTokens.Colors.surface)
        } else {
            SectionPlaceholder(
                symbol: "magnifyingglass", title: "No matches", message: "No credential matches the search and filters."
            )
        }
    }

    // MARK: Sort mapping

    static func column(for keyPath: PartialKeyPath<CredentialItem>) -> CredentialSortColumn? {
        switch keyPath {
        case \CredentialItem.name: .name
        case \CredentialItem.kindLabel: .kind
        case \CredentialItem.createdKey: .created
        case \CredentialItem.lastUsedKey: .lastUsed
        case \CredentialItem.useCount: .referencedBy
        default: nil
        }
    }

    static func comparator(
        for column: CredentialSortColumn, ascending: Bool
    ) -> KeyPathComparator<CredentialItem> {
        let order: SortOrder = ascending ? .forward : .reverse
        return switch column {
        case .name: KeyPathComparator(\CredentialItem.name, order: order)
        case .kind: KeyPathComparator(\CredentialItem.kindLabel, order: order)
        case .created: KeyPathComparator(\CredentialItem.createdKey, order: order)
        case .lastUsed: KeyPathComparator(\CredentialItem.lastUsedKey, order: order)
        case .referencedBy: KeyPathComparator(\CredentialItem.useCount, order: order)
        }
    }
}

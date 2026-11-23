// CredentialsTable — the Credentials table (DESIGN §10, D-102): Name · Kind · Created · Last used · Referenced by,
// drawn by `SectionGrid` (D-106) in the system table's look. A click on a header sorts by it (Name ascending by
// default), a second click reverses; a double click or ↩ on a row opens its Edit sheet, as the system table's primary
// action did; the row menu is Edit… · Reveal usage · Delete…. Never renders a credential value (ADR 0019): rows carry
// names and metadata only.

import FlowStore
import SwiftUI

struct CredentialsTable: View {
    @Bindable var model: CredentialsModel
    let now: Date
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void
    let onAdd: () -> Void
    let onOpenUse: (CredentialUse) -> Void
    /// The header hover state; hosted tests pass their own to drive it.
    var hover: SectionGridHeaderHover?

    /// The header's sort follows the model (D-102).
    private var sort: Binding<SectionGridSort> {
        Binding(
            get: { model.sort.grid },
            set: { grid in
                if let sort = CredentialSort(grid: grid) {
                    model.sort = sort
                }
            }
        )
    }

    var body: some View {
        let items = model.visibleItems
        SectionGrid(
            "Credentials",
            rows: items,
            columns: columns,
            sort: sort,
            selection: $model.selectedName,
            activation: .doubleClick,
            onOpen: onEdit,
            context: now,
            columnWidths: $model.columnWidths,
            headerAccessory: headerMenu,
            rowMenu: { AnyView(menu($0)) },
            emptyState: model.isLoaded && items.isEmpty ? AnyView(emptyState) : nil,
            // D-141: "Filter for …" / "Exclude …" on a right-clicked cell; no column holds a secret (ADR 0019).
            quickFilter: SectionGridQuickFilter(
                columns: CredentialTableListing.filterColumns, value: CredentialTableListing.filterValue(of:column:),
                filters: $model.filters
            ),
            hover: hover
        )
    }

    /// Every header's menu (D-106): sort, and filter by names, kinds, dates or use counts; never a secret (ADR 0019).
    /// The button reads the model in the header cell's own body, so a filter or sort change redraws no row.
    private var headerMenu: (String, Bool) -> AnyView {
        let model = model
        return { id, hovered in
            guard let column = CredentialSortColumn(rawValue: id),
                  let filter = CredentialTableListing.filterColumns.first(where: { $0.id == id })
            else { return AnyView(EmptyView()) }
            return AnyView(TableHeaderMenuButton(
                column: filter, isHeaderHovered: hovered,
                sort: SectionTableHeaderMenu.sort(
                    column: id, sortedColumn: model.sort.column.rawValue, ascending: model.sort.ascending
                ),
                filters: model.filters,
                values: { [model] in await model.headerValues($0) },
                onSort: { [model] in model.sort = CredentialSort(column: column, ascending: $0) },
                onApply: { [model] in model.replaceFilters(on: id, with: $0) }
            ))
        }
    }

    private typealias Columns = DesignTokens.Metrics.CredentialColumns

    private var columns: [SectionGridColumn<CredentialItem>] {
        let now = now
        let model = model
        let onOpenUse = onOpenUse
        return [
            SectionGridColumn(
                "Name", id: CredentialSortColumn.name.rawValue, width: (Columns.nameMin, Columns.nameIdeal)
            ) { item in
                // Monospaced: the name is what the user types in `{{ credentials.name }}`.
                SectionGridText(item.name, style: .primary, isMonospaced: true)
            },
            SectionGridColumn(
                "Kind", id: CredentialSortColumn.kind.rawValue, width: (Columns.kindMin, Columns.kindIdeal)
            ) { item in
                SectionGridText(item.kindLabel)
            },
            SectionGridColumn(
                "Created", id: CredentialSortColumn.created.rawValue,
                width: (Columns.createdMin, Columns.createdIdeal)
            ) { item in
                SectionGridText(CredentialsFormat.created(item.createdAt))
            },
            SectionGridColumn(
                "Last used", id: CredentialSortColumn.lastUsed.rawValue,
                width: (Columns.lastUsedMin, Columns.lastUsedIdeal)
            ) { item in
                SectionGridText(CredentialsFormat.relative(item.lastUsedAt, now: now))
            },
            SectionGridColumn(
                "Referenced by", id: CredentialSortColumn.referencedBy.rawValue,
                width: (Columns.referencedByMin, Columns.referencedByIdeal)
            ) { item in
                CredentialUsageCell(item: item, model: model, onOpenUse: onOpenUse)
            },
        ]
    }

    @ViewBuilder
    private func menu(_ item: CredentialItem) -> some View {
        Button("Edit…") { onEdit(item.name) }
        Button("Reveal usage") { model.usagePopoverName = item.name }
            .disabled(item.uses.isEmpty)
        Divider()
        Button("Delete…", role: .destructive) { onDelete(item.name) }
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
}

/// The "Referenced by" cell: "—" or the count as a link that opens the list of uses. It reads the open popover from
/// the model in its own body, so opening one redraws the usage cells, never the rows.
private struct CredentialUsageCell: View {
    let item: CredentialItem
    let model: CredentialsModel
    let onOpenUse: (CredentialUse) -> Void
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        if item.uses.isEmpty {
            SectionGridText("—", style: .tertiary)
        } else {
            Button { model.usagePopoverName = item.name } label: {
                Text(CredentialsFormat.usageLabel(item.useCount))
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.accent)
                    .underline(isSelected)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .popover(isPresented: isPresented, arrowEdge: .bottom) {
                content
            }
            .accessibilityLabel("\(CredentialsFormat.usageLabel(item.useCount)) use \(item.name)")
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(
            get: { model.usagePopoverName == item.name },
            set: { [model, name = item.name] presented in
                if !presented, model.usagePopoverName == name {
                    model.usagePopoverName = nil
                }
            }
        )
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text("Used by")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.sp2)
            CredentialUseList(uses: item.uses) { use in
                model.usagePopoverName = nil
                onOpenUse(use)
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .frame(minWidth: 230, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised)
    }
}

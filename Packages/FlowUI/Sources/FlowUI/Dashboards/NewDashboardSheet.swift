// NewDashboardSheet — the Dashboards list page's sheets (D-72), in the Data tab's sheet chrome (`DataSheetFrame`,
// `sheet.w` 440 pt): Add dashboard (Name, Description, Slug derived from the name until edited, uniqueness checked
// inline; Create opens the new dashboard), Rename… (the name only; the slug stays) and the Delete… confirmation.

import FlowEngine
import FlowServices
import SwiftUI

struct DashboardListSheetView: View {
    let model: DashboardListModel
    let sheet: DashboardListModel.Sheet
    var onOpen: (Slug) -> Void

    var body: some View {
        Group {
            switch sheet {
            case .add: NewDashboardSheet(model: model, onCreated: onOpen)
            case let .rename(summary): RenameDashboardSheet(model: model, summary: summary)
            case let .delete(summary): DeleteDashboardSheet(model: model, summary: summary)
            }
        }
        .background(DesignTokens.Colors.surface)
        .presentationSizing(.fitted)
    }
}

// MARK: - Add dashboard

struct NewDashboardSheet: View {
    let model: DashboardListModel
    var onCreated: (Slug) -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var slug = ""
    /// The user typed into Slug: it stops following the name.
    @State private var slugEdited = false
    /// The Home popup (D-160); starts at the selected home.
    @State private var home: HomeID?
    @State private var homeChosen = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var slugProblem: String? {
        slug.isEmpty ? nil : model.slugProblem(slug)
    }

    var body: some View {
        DataSheetFrame(
            title: "Add dashboard", confirmTitle: "Create",
            canConfirm: !trimmedName.isEmpty && !slug.isEmpty && slugProblem == nil
        ) {
            do {
                let created = try await model.create(
                    name: name, slug: slug, description: description,
                    home: homeChosen ? home : model.defaultHomeForNew
                )
                dismiss()
                onCreated(created)
            } catch {
                self.error = String(describing: error)
            }
        } content: {
            LabeledRow("Name") {
                RoundedTextField("Living room", text: $name)
                    .onChange(of: name) {
                        error = nil
                        if !slugEdited {
                            slug = trimmedName.isEmpty ? "" : model.suggestedSlug(for: name).rawValue
                        }
                    }
            }
            LabeledRow("Description") {
                RoundedTextField("Optional, shown in the list", text: $description)
            }
            LabeledRow("Slug") {
                RoundedTextField("living_room", text: Binding(
                    get: { slug },
                    set: {
                        slug = $0
                        slugEdited = true
                        error = nil
                    }
                ), monospaced: true)
            }
            if model.showsHomes {
                LabeledRow("Home") {
                    DashboardHomePicker(model: model, selection: Binding(
                        get: { homeChosen ? home : model.defaultHomeForNew },
                        set: {
                            home = $0
                            homeChosen = true
                        }
                    ))
                }
            }
            if let problem = slugProblem ?? error {
                FieldMessageText(text: problem)
            }
        }
    }
}

/// D-160's Home popup: each present home by name, a separator, "All homes".
struct DashboardHomePicker: View {
    let model: DashboardListModel
    @Binding var selection: HomeID?

    var body: some View {
        Picker("Home", selection: $selection) {
            ForEach(model.homes.filter { !$0.isMissing }) { home in
                Text(home.name).tag(HomeID?.some(home.id))
            }
            Divider()
            Text(DashboardListModel.allHomesTitle).tag(HomeID?.none)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}

// MARK: - Rename

struct RenameDashboardSheet: View {
    let model: DashboardListModel
    let summary: DashboardSummary
    @State private var newName: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(model: DashboardListModel, summary: DashboardSummary) {
        self.model = model
        self.summary = summary
        _newName = State(initialValue: summary.name)
    }

    private var trimmed: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        DataSheetFrame(
            title: "Rename “\(summary.name)”", confirmTitle: "Rename",
            canConfirm: !trimmed.isEmpty && trimmed != summary.name
        ) {
            do {
                try await model.rename(summary.slug, to: newName)
                dismiss()
            } catch {
                self.error = String(describing: error)
            }
        } content: {
            LabeledRow("Name") {
                RoundedTextField("Name", text: $newName)
            }
            Text("The slug “\(summary.slug)” stays the same.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            if let error {
                FieldMessageText(text: error)
            }
        }
    }
}

// MARK: - Delete

struct DeleteDashboardSheet: View {
    let model: DashboardListModel
    let summary: DashboardSummary
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DataSheetFrame(title: "Delete “\(summary.name)”?", confirmTitle: "Delete", isDestructive: true) {
            do {
                try await model.delete(summary.slug)
                dismiss()
            } catch {
                self.error = String(describing: error)
            }
        } content: {
            Text(message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                FieldMessageText(text: error)
            }
        }
    }

    private var message: String {
        let panels = summary.panelCount == 1 ? "its panel" : "its \(summary.panelCount) panels"
        return "The dashboard and \(panels) are deleted. Your tables and their rows stay. This cannot be undone."
    }
}

#Preview("Add dashboard") {
    ControlPreviewPair {
        NewDashboardSheet(model: DashboardListModel(store: InMemoryDashboardStore()), onCreated: { _ in })
    }
}

#Preview("Delete dashboard") {
    let summary = DashboardSummary(
        slug: Dashboard.homeSlug, name: Dashboard.homeName, description: nil, panelCount: 3, updatedAt: Date()
    )
    ControlPreviewPair {
        DeleteDashboardSheet(model: DashboardListModel(store: InMemoryDashboardStore()), summary: summary)
    }
}

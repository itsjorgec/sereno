// ImportSheet — the PRD §10 mapping sheet (ADR 0029 §1, D-39; DESIGN §10 sheet metrics): What it does (D-134) ·
// Mapping · Credentials ·
// Conflict (Replace / Import as copy) · Issues, Cancel · Import. A dashboard (D-127) gets name, panel count and the
// tables its SQL reads · Tables (missing user tables) · Conflict · Issues. A backup gets a one-line notice instead.

import DeviceKit
import FlowEngine
import FlowFormat
import SwiftUI

/// The import sheet for one file.
struct ImportSheet: View {
    @Bindable var model: ImportModel

    var body: some View {
        Group {
            switch model.plan {
            case let .backup(flowCount):
                backup(flowCount)
            case let .flow(plan):
                flowSheet(plan)
            case let .dashboard(plan):
                dashboardSheet(plan)
            }
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surfaceRaised)
    }

    // MARK: Backup

    private func backup(_ flowCount: Int) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Import")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(ImportText.backupMessage(flowCount: flowCount))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                PrimaryButton("Close") { model.cancel() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Flow

    private func flowSheet(_ plan: FlowImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            header(plan)
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
                    let summary = plan.summary
                    if !summary.isEmpty {
                        whatItDoes(summary)
                    }
                    let commands = plan.commands == nil
                        ? FlowCommands.uses(in: plan.document, catalog: model.app.commandCatalog)
                        : plan.commandUses
                    if !commands.isEmpty {
                        commandsSection(commands)
                    }
                    if !plan.deviceRows.isEmpty {
                        mapping(plan)
                    }
                    if let duplicate = plan.duplicate {
                        if !duplicate.paths.isEmpty {
                            webhookPaths(duplicate, replacing: plan.replacingID)
                        }
                        if !duplicate.missingTargets.isEmpty {
                            missingTargets(duplicate)
                        }
                    } else if !plan.credentialRows.isEmpty {
                        // Credentials are global, so a duplicate's are all present by construction (ADR 0041 §6).
                        credentials(plan)
                    }
                    if let conflict = plan.conflict {
                        conflictSection(conflict)
                    }
                    if !plan.issues.isEmpty {
                        issues(plan)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 16)
            .fixedSize(horizontal: false, vertical: true)
            if let error = model.error {
                FieldMessageView(message: .error(error))
            }
            footer(plan)
        }
    }

    private func header(_ plan: FlowImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(plan.duplicate.map { ImportText.duplicateTitle(home: $0.homeName) } ?? "Import “\(plan.name)”")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(2)
            Text(plan.duplicate == nil
                ? (model.isFromDocs ? ImportText.docsNote : ImportText.disabledNote)
                : "“\(plan.name)”. " + ImportText.duplicateNote)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }

    /// D-134: what the Flow does, read from its configs (writes, calls, credentials sent, webhooks, raw ids).
    private func whatItDoes(_ summary: ImportSummary) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader(ImportText.summaryTitle)
            ForEach(summary.lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                    if line.isWarning {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(DesignTokens.Colors.warning)
                            .accessibilityHidden(true)
                    }
                    Text(line.text)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(line.isWarning ? DesignTokens.Colors.warning : DesignTokens.Colors
                            .textSecondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(summary.scripts.enumerated()), id: \.offset) { _, slug in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(ImportSummary.scriptPrefix)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(slug)
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// D-168: one row per distinct slug with its status, and the parameter mismatches under it. Never blocks.
    private func commandsSection(_ commands: [FlowCommandUse]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Commands")
            ForEach(commands) { use in
                let row = ImportCommandRow(use)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                        Image(systemName: row.isReady ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(row.isReady ? DesignTokens.Colors.success : DesignTokens.Colors.warning)
                            .accessibilityHidden(true)
                        Text(row.slug)
                            .font(DesignTokens.Typography.template)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                        if !row.statusText.isEmpty {
                            Text("· " + row.statusText)
                                .font(DesignTokens.Typography.subtitle)
                                .foregroundStyle(row.isReady ? DesignTokens.Colors.success : DesignTokens.Colors
                                    .warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(row.mismatches, id: \.self) { line in
                        Text(line)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, DesignTokens.Spacing.sp5)
                    }
                }
            }
        }
    }

    private func mapping(_ plan: FlowImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            SectionHeader("Mapping")
            ForEach(plan.deviceRows) { row in
                ImportDeviceRowView(row: row, targetHome: plan.duplicate?.homeName) { model.select($0, for: row.ref) }
            }
        }
    }

    /// D-159: one field per Webhook trigger, pre-filled `<path>-<home slug>`, checked against every home's paths.
    private func webhookPaths(_ duplicate: DuplicateTarget, replacing: FlowID?) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            SectionHeader("Webhook path")
            ForEach(duplicate.paths) { row in
                let problem = duplicate.problem(for: row, replacing: replacing)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    Text(duplicate.paths.count > 1 ? "\(row.name): /hooks/" : "/hooks/")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    TextFieldControl(
                        "Webhook path for \(row.name)",
                        text: Binding(get: { row.path }, set: { model.setWebhookPath($0, for: row.action) }),
                        monospaced: true,
                        message: problem.map { .error($0) }
                    )
                }
            }
            Text("Paths are shared by every home, so the copy needs its own.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// D-159: Send to Flow targets the target home lacks; a warning each, never blocking.
    private func missingTargets(_ duplicate: DuplicateTarget) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Send to Flow")
            ForEach(duplicate.missingTargets, id: \.self) { slug in
                FieldMessageView(message: .warning(duplicate.missingTargetLine(slug)))
            }
        }
    }

    private func credentials(_ plan: FlowImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Credentials")
            ForEach(plan.credentialRows) { row in
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                    Image(systemName: row.present ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(row.present ? DesignTokens.Colors.success : DesignTokens.Colors.warning)
                        .accessibilityHidden(true)
                    Text(row.name)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(row.present ? ImportText.presentCredential : ImportText.missingCredential)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(row.present ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func conflictSection(_ conflict: FlowImportPlan.Conflict) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            SectionHeader("Conflict")
            Text(ImportText.conflictTitle(slug: conflict.existing.slug))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(ImportText.diffSummary(conflict.diff), id: \.self) { line in
                    Text(line)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SegmentedControl(
                selection: $model.resolution,
                options: FlowImportPlan.Resolution.allCases,
                accessibilityLabel: "When the slug exists"
            ) { $0.title }
        }
    }

    private func issues(_ plan: FlowImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Issues")
            if plan.blocked {
                Text("Fix these in the file before importing:")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.danger)
                ForEach(Array(plan.errors.enumerated()), id: \.offset) { _, issue in
                    FieldMessageView(message: .error(issue.message))
                }
            }
            ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, issue in
                FieldMessageView(message: .warning(issue.message))
            }
        }
    }

    private func footer(_ plan: FlowImportPlan) -> some View {
        footer(
            blocked: plan.blocked,
            action: plan.duplicate == nil ? ("Import", "Importing…") : ("Duplicate", "Duplicating…")
        )
    }

    private func footer(
        blocked: Bool,
        action: (title: String, working: String) = ("Import", "Importing…")
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Spacer(minLength: 0)
            SecondaryButton("Cancel") { model.cancel() }
                .keyboardShortcut(.cancelAction)
            PrimaryButton(model.isImporting ? action.working : action.title) {
                Task { await model.perform() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canImport)
            .help(blocked ? (action.title == "Import" ? "The file has errors; it cannot be imported."
                    : "Fix the problems above to duplicate.") : "")
        }
        .padding(.top, DesignTokens.Spacing.sp1)
    }

    // MARK: Dashboard (D-127)

    /// Name and summary · Tables (one row each, a warning for a user table that is not here) · Conflict · Issues.
    private func dashboardSheet(_ plan: DashboardImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                Text("Import “\(plan.name)”")
                    .font(DesignTokens.Typography.panelTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(2)
                Text(ImportText.dashboardSummary(plan))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ImportText.dashboardNote)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            dashboardHomeRow
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
                    if !plan.missingTables.isEmpty {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                            SectionHeader("Tables")
                            ForEach(plan.missingTables, id: \.self) { name in
                                FieldMessageView(message: .warning(ImportText.missingTable(name)))
                            }
                        }
                    }
                    if let conflict = plan.conflict {
                        dashboardConflict(conflict)
                    }
                    if !plan.issues.isEmpty {
                        dashboardIssues(plan)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 16)
            .fixedSize(horizontal: false, vertical: true)
            if let error = model.error {
                FieldMessageView(message: .error(error))
            }
            footer(blocked: plan.blocked)
        }
        .task { await model.app.dashboardListModel().refreshHomes() }
    }

    /// D-160's Home row: the same popup as Add dashboard, defaulting to the selected home for a `"home"` document
    /// and to All homes otherwise; hidden with one home.
    @ViewBuilder private var dashboardHomeRow: some View {
        let list = model.app.dashboardListModel()
        if list.showsHomes {
            LabeledRow("Home") {
                DashboardHomePicker(model: list, selection: Binding(
                    get: { model.dashboardHome },
                    set: { model.dashboardHomeChoice = .some($0) }
                ))
            }
        }
    }

    private func dashboardConflict(_ conflict: DashboardImportPlan.Conflict) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            SectionHeader("Conflict")
            Text(ImportText.dashboardConflictTitle(slug: conflict.existing.slug))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(conflict.changes, id: \.self) { line in
                    Text(line)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SegmentedControl(
                selection: $model.resolution,
                options: DashboardImportPlan.Resolution.allCases,
                accessibilityLabel: "When the slug exists"
            ) { $0.title }
        }
    }

    private func dashboardIssues(_ plan: DashboardImportPlan) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Issues")
            if plan.blocked {
                Text("Fix these in the file before importing:")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.danger)
                ForEach(Array(plan.errors.enumerated()), id: \.offset) { _, issue in
                    FieldMessageView(message: .error(issue.message))
                }
            }
            ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, issue in
                FieldMessageView(message: .warning(issue.message))
            }
        }
    }
}

/// One device ref: hint · type · capability chips, and a popup of devices ("Suggested", then by room).
struct ImportDeviceRowView: View {
    let row: ImportDeviceRow
    /// Duplicate to home (D-159): the target home, for "→ pick a light in Beach House".
    var targetHome: String?
    let onSelect: (DeviceID?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(ImportText.deviceTitle(row))
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Text(targetHome.map { "→ " + ImportText.duplicatePrompt(row, home: $0) } ?? ImportText.deviceType(row))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            if !row.capabilities.isEmpty {
                ChipRow {
                    ForEach(Array(ImportText.capabilityChips(row.capabilities).enumerated()), id: \.offset) {
                        Chip($0.element)
                    }
                }
            }
            devicePopup
            if row.selection == nil {
                FieldMessageView(message: .warning(
                    "Unmapped: the action keeps $device.\(row.ref.rawValue) and the canvas flags it."
                ))
            }
        }
        .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    private var devicePopup: some View {
        Menu {
            Button {
                onSelect(nil)
            } label: {
                if row.selection == nil {
                    Label(ImportText.leaveUnmapped, systemImage: "checkmark")
                } else {
                    Text(ImportText.leaveUnmapped)
                }
            }
            ForEach(row.menuSections) { section in
                Section(section.title) {
                    ForEach(section.devices) { device in
                        Button {
                            onSelect(device.id)
                        } label: {
                            if device.id == row.selection {
                                Label(device.name, systemImage: "checkmark")
                            } else {
                                Text(device.name)
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(row.selectedDevice?.name ?? ImportText.leaveUnmapped)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(row.selection == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors
                        .textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsXS,
                        weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(
                cornerRadius: DesignTokens.Radius.control
            ))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Device for \(ImportText.deviceTitle(row))")
        .accessibilityValue(row.selectedDevice?.name ?? ImportText.leaveUnmapped)
    }
}

#Preview("Import sheet") {
    ImportSheet(model: FlowImportPreview.model())
}

#Preview("Import sheet — dashboard") {
    let document = DashboardExportDocument.make(dashboard: Dashboard.automationHealth(), appVersion: "0.2.0")
    let plan = DashboardImportPlan(
        document: document, issues: [],
        context: DashboardImportContext(slugs: ["automation_health"], existing: Dashboard.automationHealth())
    )
    ImportSheet(model: ImportModel(plan: .dashboard(plan), app: ShellPreview.model()))
}

#Preview("Import sheet — backup") {
    ImportSheet(model: ImportModel(plan: .backup(flowCount: 12), app: ShellPreview.model()))
}

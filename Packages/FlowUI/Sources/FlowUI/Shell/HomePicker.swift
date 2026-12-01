// HomePicker — the home picker at the top of the sidebar (D-157, ADR 0041 §2), the one-time homes notice above the
// Flows list and its Review sheet (D-161, ADR 0041 §10). The picker exists only with more than one home; choosing a
// home changes what Devices, Flows, the Runs drawer and Dashboards show, never what runs.

import FlowEngine
import FlowServices
import SwiftUI

/// A popup button: the selected home's name with a `house` symbol and a chevron; the menu lists every home (the
/// selected one checked, a shared home tagged "Shared"), then "Missing homes" when any exist.
struct HomePicker: View {
    let model: AppModel

    var body: some View {
        let selected = model.selectedHome
        Menu {
            Section {
                ForEach(Array(model.liveHomes.enumerated()), id: \.element.id) { index, home in
                    item(home, index: index, selected: home.id == selected?.id)
                }
            }
            if !model.missingHomes.isEmpty {
                Section("Missing homes") {
                    ForEach(Array(model.missingHomes.enumerated()), id: \.element.id) { index, home in
                        item(home, index: model.liveHomes.count + index, selected: home.id == selected?.id)
                    }
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: "house")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: DesignTokens.Spacing.sp5)
                    .accessibilityHidden(true)
                Text(selected?.name ?? "Home")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let selected, let tag = HomePickerText.tag(selected) {
                    BadgePill(tag, accessibilityLabel: tag)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsXS, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Choose the home to show (⌘⌃1…⌘⌃9)")
        .accessibilityLabel("Home")
        .accessibilityValue(selected.map(HomePickerText.spoken) ?? "")
    }

    /// A home's row; ⌃⌘<index + 1> (registered by `ShellKeyCommands`) selects the first nine.
    private func item(_ home: HomeStatus, index _: Int, selected: Bool) -> some View {
        Button {
            model.selectHome(home.id)
        } label: {
            let title = HomePickerText.menuTitle(home)
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// The picker's words (pure, tested).
enum HomePickerText {
    /// "Shared" for a home the user does not administer (ADR 0041 open question 2), "Missing" for one HomeKit no
    /// longer reports (open question 5); `nil` otherwise.
    static func tag(_ home: HomeStatus) -> String? {
        if home.isRemoved {
            return "Missing"
        }
        return home.isAdministrator == false ? "Shared" : nil
    }

    /// A menu row: "Beach House", "Beach House — Shared".
    static func menuTitle(_ home: HomeStatus) -> String {
        guard !home.isRemoved, let tag = tag(home) else { return home.name }
        return "\(home.name) — \(tag)"
    }

    /// VoiceOver: "Beach House, shared".
    static func spoken(_ home: HomeStatus) -> String {
        tag(home).map { "\(home.name), \($0.lowercased())" } ?? home.name
    }

    /// The Flows list's empty state while a home is shown.
    static func emptyFlows(home: String?) -> String {
        guard let home else { return "No Flows yet. Press ⌘N to create one." }
        return "No Flows in \(home) yet. Press ⌘N to create one."
    }

    static let noticeText = "Sereno now shows one home at a time. Your Flows were placed in the home their devices "
        + "are in."
}

/// D-161: the dismissible banner, once, after the first home assignment on a Mac with more than one home.
struct HomeNoticeBanner: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: "house")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .accessibilityHidden(true)
                Text(HomePickerText.noticeText)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                IconButton(systemImage: "xmark", label: "Dismiss", density: .dense) {
                    Task { await model.dismissHomeNotice() }
                }
            }
            if !model.homeNoticeReview.isEmpty {
                Button("Review") { model.showsHomeNoticeReview = true }
                    .buttonStyle(TextButtonStyle())
                    .padding(.leading, DesignTokens.Spacing.sp4)
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        )
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.bottom, DesignTokens.Spacing.sp1)
        .sheet(isPresented: Bindable(model).showsHomeNoticeReview) {
            HomeNoticeReviewSheet(groups: model.homeNoticeReview) { model.showsHomeNoticeReview = false }
                .presentationSizing(.fitted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Homes notice")
    }
}

/// The notice's "Review": per home, the Flows whose devices span homes and those whose "any device" narrowed.
struct HomeNoticeReviewSheet: View {
    let groups: [HomeNoticeGroup]
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Flows placed in a home")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                            SectionHeader(group.home)
                            if !group.mixed.isEmpty {
                                list(
                                    "Use devices in more than one home. They still work; steps naming a device "
                                        + "in another home are flagged.",
                                    group.mixed
                                )
                            }
                            if !group.narrowed.isEmpty {
                                list("“Any device” now means a device in \(group.home) only.", group.narrowed)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(
                DesignTokens.Metrics.rowHeight * 14,
                DesignTokens.Metrics
                    .rowHeight * CGFloat(2 + groups.reduce(0) { $0 + 3 + $1.mixed.count + $1.narrowed.count })
            ))
            HStack {
                Spacer(minLength: 0)
                PrimaryButton("Done") { onClose() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { onClose() }
    }

    private func list(_ caption: String, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(caption)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(names, id: \.self) { name in
                Text("• " + name)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        }
    }
}

#Preview("Home picker") {
    let model = ShellPreview.model()
    HomePicker(model: model)
        .frame(width: PaneLayout.sidebarDefault)
        .padding(DesignTokens.Spacing.sp4)
}

#Preview("Homes notice review") {
    HomeNoticeReviewSheet(
        groups: [HomeNoticeGroup(home: "Beach House", mixed: ["Deck lights"], narrowed: ["Any motion alert"])],
        onClose: {}
    )
}

// FlowRow — one row of the sidebar Flows list (DESIGN §10; mockup 04 `.flow-row`): status dot, name (dimmed when
// disabled), relative time or "Running…", tag chips; inline rename (↩ commits, ⎋ cancels).

import FlowEngine
import SwiftUI

struct FlowRow: View {
    let flow: Flow
    let summary: FlowRunSummary?
    let selected: Bool
    let sidebarActive: Bool
    let now: Date
    let renaming: Bool
    /// The Flow's home has gone from HomeKit (ADR 0041 open question 5): the row reads "Home missing".
    var homeMissing = false
    @Binding var focus: SidebarView.Focus?
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onTag: (String) -> Void

    @State private var draft = ""
    @State private var session = RenameSession()
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                FlowStatusDot(dot: presentation.dot, hollow: presentation.dotIsHollow)
                    .help(presentation.dotDescription)
                if renaming {
                    renameField
                } else {
                    Text(flow.name)
                        .font(DesignTokens.Typography.ui(
                            DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightMedium
                        ))
                        .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .opacity(presentation.textOpacity)
                }
                if presentation.showsDisabledPill {
                    BadgePill(FlowRowPresentation.disabledPillText, accessibilityLabel: "Disabled", style: .outlined)
                }
                Spacer(minLength: DesignTokens.Spacing.sp1)
                Text(presentation.statusText)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .opacity(presentation.textOpacity)
            }
            if homeMissing {
                BadgePill("Home missing", accessibilityLabel: "Home missing")
                    .padding(.leading, DesignTokens.Metrics.dotSize + DesignTokens.Spacing.sp2)
            }
            if !flow.tags.isEmpty {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    ForEach(flow.tags, id: \.self) { tag in
                        Button {
                            onTag(tag)
                        } label: {
                            Chip(tag)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Filter by tag \(tag)")
                    }
                }
                .padding(.leading, DesignTokens.Metrics.dotSize + DesignTokens.Spacing.sp2)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.vertical, DesignTokens.Spacing.sp1 + DesignTokens.Metrics.hairline * 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// ↩ and leaving the field commit, ⎋ cancels; `RenameSession` lets only the first of them count, so the blur
    /// that follows ⎋ (the field leaves the hierarchy) cannot commit the draft.
    private var renameField: some View {
        EscapeAwareTextField(
            placeholder: "Flow name",
            text: $draft,
            fontWeight: DesignTokens.Typography.weightMedium,
            focused: Binding(
                get: { focus == .rename(flow.id) },
                set: { isFocused in
                    if isFocused {
                        focus = .rename(flow.id)
                    } else if focus == .rename(flow.id) {
                        focus = nil
                    }
                }
            ),
            onEscape: { end(.escape) },
            onSubmit: { end(.submit) }
        )
        .padding(.horizontal, DesignTokens.Metrics.hairline * 2)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                .strokeBorder(DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.hairline * 2)
        )
        .onAppear {
            draft = flow.name
            session = RenameSession()
        }
        .onChange(of: focus) { old, new in
            if old == .rename(flow.id), new != .rename(flow.id), renaming {
                end(.blur)
            }
        }
    }

    private func end(_ ending: RenameSession.Ending) {
        switch session.end(ending, draft: draft) {
        case let .commit(name): onCommitRename(name)
        case .cancel: onCancelRename()
        case nil: break
        }
    }

    private var background: Color {
        if selected {
            return sidebarActive ? DesignTokens.Colors.accentSoft(for: colorScheme) : DesignTokens.Colors.surfaceActive
        }
        return hovering ? DesignTokens.Colors.surfaceHover : .clear
    }

    private var presentation: FlowRowPresentation {
        FlowRowPresentation(enabled: flow.enabled, summary: summary, now: now)
    }

    private var accessibilityText: String {
        presentation.accessibilityLabel(name: flow.name, homeMissing: homeMissing)
    }
}

/// What a Flows list row shows for its state (D-179): the "Disabled" pill, the dot's look and its description.
/// Pure, so the rules are tested without a view.
struct FlowRowPresentation: Equatable {
    static let disabledPillText = "Disabled"

    let enabled: Bool
    let summary: FlowRunSummary?
    let now: Date

    /// The last run's dot; `.never` when there is no summary.
    var dot: FlowRunSummary.Dot {
        summary?.dot ?? .never
    }

    /// Only a disabled Flow gets the pill; the normal state stays quiet.
    var showsDisabledPill: Bool {
        !enabled
    }

    /// A disabled Flow's dot is the grey ring alone, so a green dot never reads as "on"; never run is hollow too.
    var dotIsHollow: Bool {
        !enabled || dot == .never
    }

    /// The name and relative time are dimmed for a disabled Flow.
    var textOpacity: Double {
        enabled ? 1 : DesignTokens.Metrics.FlowRow.disabledTextOpacity
    }

    /// The right-hand text: "Never run", "Running…" or a relative time.
    var statusText: String {
        FlowListing.statusText(summary, now: now)
    }

    /// The dot's tooltip and spoken label: "Last run succeeded 9 min ago", "Last run failed …", "Never run".
    var dotDescription: String {
        guard let summary, summary.dot != .never else { return "Never run" }
        let when = summary.at.map { " " + FlowListing.relativeTime($0, now: now) } ?? ""
        switch summary.dot {
        case .never: return "Never run"
        case .running: return "Running now"
        case .succeeded: return "Last run succeeded\(when)"
        case .failed: return "Last run failed\(when)"
        case .aborted: return "Last run was stopped\(when)"
        }
    }

    /// The row's VoiceOver label: "Porch lights, disabled, Last run succeeded 9 min ago".
    func accessibilityLabel(name: String, homeMissing: Bool) -> String {
        let state = (enabled ? "" : ", disabled") + (homeMissing ? ", home missing" : "")
        return "\(name)\(state), \(dotDescription)"
    }
}

/// The last-run dot (mockup 04 `.status-dot`): hollow when never run, `warning` for aborted — five states, one
/// more than the shared `StatusDot` (DESIGN §3 badge), which is why it stays separate.
/// One inline rename (DESIGN §5 "Rename"): ↩ and blur commit the draft, ⎋ cancels it, and only the first ending
/// counts. ⎋ removes the field, which then resigns and reports a blur; that blur must not commit.
struct RenameSession: Equatable {
    enum Ending: Equatable {
        case submit, escape, blur
    }

    enum Outcome: Equatable {
        case commit(String)
        case cancel
    }

    private(set) var isFinished = false

    mutating func end(_ ending: Ending, draft: String) -> Outcome? {
        guard !isFinished else { return nil }
        isFinished = true
        return ending == .escape ? .cancel : .commit(draft)
    }
}

struct FlowStatusDot: View {
    let dot: FlowRunSummary.Dot
    /// The grey ring alone, whatever the status (a disabled Flow's row, D-179).
    var hollow = false

    var body: some View {
        Circle()
            .fill(hollow ? .clear : fill)
            .overlay(Circle().strokeBorder(stroke, lineWidth: DesignTokens.Metrics.FlowRow.dotRing))
            .frame(width: DesignTokens.Metrics.dotSize, height: DesignTokens.Metrics.dotSize)
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch dot {
        case .never: .clear
        case .running: DesignTokens.Colors.accent
        case .succeeded: DesignTokens.Colors.success
        case .failed: DesignTokens.Colors.danger
        case .aborted: DesignTokens.Colors.warning
        }
    }

    private var stroke: Color {
        dot == .never || hollow ? DesignTokens.Colors.borderStrong : fill
    }
}

#Preview("Flow rows") {
    @Previewable @State var focus: SidebarView.Focus?
    let flow = ShellPreview.flow
    VStack(spacing: 0) {
        FlowRow(
            flow: flow, summary: FlowRunSummary(dot: .succeeded, at: .now.addingTimeInterval(-600)), selected: true,
            sidebarActive: true, now: .now, renaming: false, focus: $focus,
            onCommitRename: { _ in }, onCancelRename: {}, onTag: { _ in }
        )
        FlowRow(
            flow: Flow(slug: "off", name: "Disabled Flow", enabled: false),
            summary: FlowRunSummary(dot: .succeeded, at: .now.addingTimeInterval(-540)), selected: false,
            sidebarActive: true, now: .now, renaming: false, focus: $focus,
            onCommitRename: { _ in }, onCancelRename: {}, onTag: { _ in }
        )
        FlowRow(
            flow: Flow(slug: "busy", name: "Busy"), summary: FlowRunSummary(dot: .running, at: .now), selected: false,
            sidebarActive: true, now: .now, renaming: false, focus: $focus,
            onCommitRename: { _ in }, onCancelRename: {}, onTag: { _ in }
        )
    }
    .padding(DesignTokens.Spacing.sp2)
    .frame(width: PaneLayout.sidebarDefault)
    .background(DesignTokens.Colors.surfaceSunken)
}

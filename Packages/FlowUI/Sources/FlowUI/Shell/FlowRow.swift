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
                FlowStatusDot(dot: summary?.dot ?? .never)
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
                }
                Spacer(minLength: DesignTokens.Spacing.sp1)
                Text(FlowListing.statusText(summary, now: now))
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
            }
            .opacity(flow.enabled ? 1 : 0.5)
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

    private var accessibilityText: String {
        let state = (flow.enabled ? "" : ", disabled") + (homeMissing ? ", home missing" : "")
        return "\(flow.name)\(state), \(FlowListing.statusText(summary, now: now))"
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

    var body: some View {
        Circle()
            .fill(fill)
            .overlay(Circle().strokeBorder(stroke, lineWidth: DesignTokens.Metrics.hairline * 1.5))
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
        dot == .never ? DesignTokens.Colors.borderStrong : fill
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
            flow: Flow(slug: "off", name: "Disabled Flow", enabled: false), summary: .never, selected: false,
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

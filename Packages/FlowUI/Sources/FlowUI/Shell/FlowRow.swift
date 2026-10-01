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
    var focus: FocusState<SidebarView.Focus?>.Binding
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onTag: (String) -> Void

    @State private var draft = ""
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

    private var renameField: some View {
        TextField("Flow name", text: $draft)
            .textFieldStyle(.plain)
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsMD,
                weight: DesignTokens.Typography.weightMedium
            ))
            .padding(.horizontal, DesignTokens.Metrics.hairline * 2)
            .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                    .strokeBorder(DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.hairline * 2)
            )
            .focused(focus, equals: .rename(flow.id))
            .onAppear { draft = flow.name }
            .onSubmit { onCommitRename(draft) }
            .onKeyPress(.escape) {
                onCancelRename()
                return .handled
            }
            .onChange(of: focus.wrappedValue) { old, new in
                if old == .rename(flow.id), new != .rename(flow.id), renaming {
                    onCommitRename(draft)
                }
            }
    }

    private var background: Color {
        if selected {
            return sidebarActive ? DesignTokens.Colors.accentSoft(for: colorScheme) : DesignTokens.Colors.surfaceActive
        }
        return hovering ? DesignTokens.Colors.surfaceHover : .clear
    }

    private var accessibilityText: String {
        let state = flow.enabled ? "" : ", disabled"
        return "\(flow.name)\(state), \(FlowListing.statusText(summary, now: now))"
    }
}

/// The last-run dot (mockup 04 `.status-dot`): hollow when never run, `warning` for aborted — five states, one
/// more than the shared `StatusDot` (DESIGN §3 badge), which is why it stays separate.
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
    @Previewable @FocusState var focus: SidebarView.Focus?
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

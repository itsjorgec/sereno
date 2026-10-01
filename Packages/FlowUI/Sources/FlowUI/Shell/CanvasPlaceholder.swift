// CanvasPlaceholder — stands in for `CanvasView` (task 6.2) so the shell is usable and testable before the canvas
// merges: the Flow's actions and edges as text, selectable rows, and the zoom/viewport plumbing the toolbar drives.
// The orchestrator swaps `AppShellView.canvasContent` to `CanvasView(host: document)` when 6.2 lands.

import FlowEngine
import SwiftUI

/// A text rendering of the open Flow that drives the same `CanvasHost` calls the canvas will.
struct CanvasPlaceholder: View {
    @Bindable var document: EditorDocument
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
                    header
                    section("Actions (\(document.flow.actions.count))") {
                        ForEach(document.flow.actions) { action in
                            actionRow(action)
                        }
                    }
                    section("Edges (\(document.flow.edges.count))") {
                        ForEach(document.flow.edges, id: \.self) { edge in
                            Text("\(edge.from.rawValue) —\(edge.port.rawValue)→ \(edge.to.rawValue)")
                                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                    }
                }
                .padding(DesignTokens.Spacing.sp6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DesignTokens.Colors.surfaceSunken)
            .contentShape(Rectangle())
            .onTapGesture { document.setSelection([]) }
            .onAppear { document.viewSize = proxy.size }
            .onChange(of: proxy.size) { _, size in document.viewSize = size }
            .onChange(of: document.zoomRequest) { _, request in
                guard let request else { return }
                document.viewportChanged(request.command.apply(
                    to: document.viewport,
                    contentBounds: FlowPlacement.bounds(of: document.flow),
                    viewSize: proxy.size
                ))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Flow canvas placeholder")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text("Canvas placeholder")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(
                "The canvas arrives with task 6.2. Click an action to select it; "
                    + "double-click to add one connected after it."
            )
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Button("Add action…") { document.presentPalette() }
                    .buttonStyle(SecondaryButtonStyle(density: .dense))
                Text("zoom \(Int((document.viewport.scale * 100).rounded()))%")
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(title.uppercased())
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            content()
        }
    }

    private func actionRow(_ action: Action) -> some View {
        let selected = document.selection.contains(action.slug)
        return HStack(spacing: DesignTokens.Spacing.sp2) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                .fill(DesignTokens.Colors.category(action.category))
                .frame(width: DesignTokens.Metrics.nodeStripeWidth, height: DesignTokens.Spacing.sp5)
            Text(action.name)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(action.slug.rawValue)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(action.type.label)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            if document.flow.returnAction == action.slug {
                Chip("Flow return")
            }
            Spacer(minLength: 0)
            Text("(\(Int(action.position.x)), \(Int(action.position.y)))")
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsXS))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(height: DesignTokens.Metrics.rowHeight)
        .background(
            selected ? DesignTokens.Colors.accentSoft(for: colorScheme) : DesignTokens.Colors.surfaceRaised,
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
        )
        .opacity(action.enabled ? 1 : 0.5)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            let point = CGPoint(
                x: action.position.x + Double(DesignTokens.Metrics.nodeWidth) / 2,
                y: action.position.y + Double(DesignTokens.Metrics.nodeMinHeight) * 2.5
            )
            let port = action.type.outputPorts.first.map { CanvasPortRef(slug: action.slug, port: $0) }
            document.presentPalette(at: point, connectingFrom: port)
        }
        .onTapGesture {
            document.setSelection([action.slug])
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

#Preview("Canvas placeholder") {
    CanvasPlaceholder(document: ShellPreview.document(selecting: ["check"]))
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
}

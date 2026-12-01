// RunsDrawerView (#21) — the runs & events drawer (DESIGN §9, mockup 03): header with the scope and close, then
// three panes Runs (300 pt) · Steps (260 pt) · Event (flexible) separated by D-28 resize handles. ⌘3 and the
// drawer's own height handle belong to the shell.

import FlowEngine
import SwiftUI

/// DESIGN §9 values `DesignTokens` does not name. Every one cites its source.
enum RunsMetrics {
    /// DESIGN §9 "Runs (300 pt) · Steps (260 pt) · Event (flexible)".
    static let runsPaneDefault: CGFloat = 300
    static let stepsPaneDefault: CGFloat = 260
    /// D-19/D-28 limits for the two fixed panes (not in DESIGN; chosen so the Event pane keeps ≥ 300 pt at the
    /// 900 pt minimum window with the sidebar collapsed).
    static let runsPaneRange: ClosedRange<CGFloat> = 220 ... 420
    static let stepsPaneRange: ClosedRange<CGFloat> = 200 ... 360
    /// Mockup 03 `.pane-head`: 32 pt.
    static let paneHeadHeight = DesignTokens.Metrics.rowHeight + DesignTokens.Spacing.sp1
    /// Mockup 03 `.run-status`: 14 pt glyph box.
    static let glyphSize: CGFloat = 14
    /// Mockup 03 `.detail-icon`: the type tile in the Event header.
    static let typeTileSize = DesignTokens.Spacing.sp4
    /// Mockup 03 `.pane-head` letter spacing (0.04 em of 11 pt).
    static let headTracking: CGFloat = 0.44
    static let hairline: CGFloat = 1
    /// D-142 / D-145: a waiting step's hollow ring, 2 pt.
    static let waitingRing: CGFloat = 2

    enum Key {
        static let runsWidth = "ui.drawer.runsWidth"
        static let stepsWidth = "ui.drawer.stepsWidth"
    }
}

public struct RunsDrawerView: View {
    let model: AppModel
    @State private var runs: RunsModel
    @AppStorage(RunsMetrics.Key.runsWidth) private var runsWidth = Double(RunsMetrics.runsPaneDefault)
    @AppStorage(RunsMetrics.Key.stepsWidth) private var stepsWidth = Double(RunsMetrics.stepsPaneDefault)

    public init(model: AppModel) {
        self.model = model
        _runs = State(initialValue: RunsModel(app: model))
    }

    init(model: AppModel, runs: RunsModel) {
        self.model = model
        _runs = State(initialValue: runs)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            RunsHairline()
            HStack(spacing: 0) {
                pane(
                    width: $runsWidth,
                    range: RunsMetrics.runsPaneRange,
                    default: RunsMetrics.runsPaneDefault,
                    label: "Resize runs list"
                ) {
                    RunListPane(runs: runs)
                }
                pane(
                    width: $stepsWidth,
                    range: RunsMetrics.stepsPaneRange,
                    default: RunsMetrics.stepsPaneDefault,
                    label: "Resize steps list"
                ) {
                    RunStepsPane(runs: runs)
                }
                RunEventPane(runs: runs)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(DesignTokens.Colors.surface)
        .sheet(isPresented: Binding(get: { runs.pendingCancel != nil }, set: {
            if !$0 {
                runs.dismissCancel()
            }
        })) {
            DangerConfirmSheet(
                title: ApprovalRunText.cancelTitle, message: runs.cancelMessage,
                cancelTitle: ApprovalRunText.keepWaiting, confirmTitle: ApprovalRunText.cancelRun,
                onCancel: { runs.dismissCancel() }, onConfirm: { runs.confirmCancel() }
            )
        }
        .blocksNavigation(while: runs.pendingCancel != nil)
        .onAppear { runs.start() }
        .onDisappear { runs.stop() }
        .onChange(of: model.drawerScope) { runs.syncScope() }
        .onChange(of: model.openFlowID) { runs.syncScope() }
        .onChange(of: model.homeScope) { runs.syncScope() }
        .onChange(of: model.runSelectionRequest) { runs.takeRunSelectionRequest() }
        .onChange(of: model.document?.selection) { _, selection in
            runs.canvasSelectionChanged(selection ?? [])
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Runs and events")
    }

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text("Runs & events")
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(scopeText)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
            Spacer()
            IconButton(systemImage: "xmark", label: "Close runs drawer", density: .dense) {
                model.layout.drawerOpen = false
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: RunsMetrics.paneHeadHeight)
    }

    private var scopeText: String {
        switch model.drawerScope {
        case .allFlows: model.homeScope.flatMap(model.homeName).map { "All Flows in \($0)" } ?? "All Flows"
        case .openFlow: model.document?.flow.name ?? "No Flow open"
        }
    }

    /// A fixed-width pane with a D-28 handle on its trailing edge and a hairline between panes.
    private func pane(
        width: Binding<Double>,
        range: ClosedRange<CGFloat>,
        default defaultSize: CGFloat,
        label: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        let size = Binding<CGFloat>(
            get: { PaneLayout.clamp(CGFloat(width.wrappedValue), to: range) },
            set: { width.wrappedValue = Double($0) }
        )
        return content()
            .frame(width: size.wrappedValue)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                RunsHairline(vertical: true)
            }
            .overlay(alignment: .trailing) {
                ResizeHandle(
                    .vertical, label: label, size: size, range: range, defaultSize: defaultSize, direction: 1
                )
                .offset(x: DesignTokens.Metrics.resizeHandleHitSize / 2)
            }
            .zIndex(1)
    }
}

/// A 1 pt `border` line.
struct RunsHairline: View {
    var vertical = false

    var body: some View {
        DesignTokens.Colors.border
            .frame(
                width: vertical ? RunsMetrics.hairline : nil,
                height: vertical ? nil : RunsMetrics.hairline
            )
    }
}

/// The 32 pt uppercase pane title (mockup 03 `.pane-head`).
struct RunsPaneHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(title.uppercased())
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .tracking(RunsMetrics.headTracking)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                trailing()
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: RunsMetrics.paneHeadHeight)
            RunsHairline()
        }
    }
}

extension RunsPaneHead where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// A centred tertiary message for an empty pane (mockup 03 `.pane-empty`).
struct RunsEmptyText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .multilineTextAlignment(.center)
            .padding(DesignTokens.Spacing.sp4)
            .frame(maxWidth: .infinity)
    }
}

#Preview("Runs drawer") {
    let preview = RunsPreview.make()
    RunsDrawerView(model: preview.app, runs: preview.runs)
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width + RunsMetrics.runsPaneDefault,
            height: PaneLayout.drawerDefault
        )
}

#Preview("Runs drawer — empty") {
    RunsDrawerView(model: ShellPreview.model())
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: PaneLayout.drawerDefault)
}

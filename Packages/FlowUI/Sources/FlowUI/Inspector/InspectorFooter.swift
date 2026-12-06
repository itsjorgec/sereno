// InspectorFooter — "Test this action" (D-20), the TEST RESULT section, then the common `on_error` /
// `timeout_seconds` fields, which never appear in the generated form (D-11; DESIGN §8 "Footer").

import FlowEngine
import FlowServices
import SwiftUI

struct InspectorFooter: View {
    let document: EditorDocument
    let model: AppModel?
    let action: Action
    let lastRun: SampleRunInfo?
    let maxHeight: CGFloat
    @AppStorage(Self.heightKey) private var storedHeight = Double(InspectorMetrics.footerDefault)
    @State private var testing = false
    @State private var testStarted = Date()
    @State private var showsSheet = false

    /// With no result the footer is its natural height and has nothing to resize; with one, the stored height
    /// applies and the result takes the space the button and common fields leave.
    private var showsResult: Bool {
        result.map { $0.slug == action.slug } ?? false
    }

    static let heightKey = "ui.inspector.footerHeight"

    /// The footer's resize range: 240 pt up to 60 % of the inspector (D-50).
    static func range(maxHeight: CGFloat) -> ClosedRange<CGFloat> {
        InspectorMetrics.footerMin ... max(InspectorMetrics.footerMin, maxHeight)
    }

    /// The stored height clamped into the current range.
    static func clampedHeight(stored: Double, maxHeight: CGFloat) -> CGFloat {
        PaneLayout.clamp(CGFloat(stored), to: range(maxHeight: maxHeight))
    }

    private var height: Binding<CGFloat> {
        Binding(
            get: { Self.clampedHeight(stored: storedHeight, maxHeight: maxHeight) },
            set: { storedHeight = Double($0) }
        )
    }

    static let testTooltip = "Test this action — uses the last input event from the most recent run"

    private var result: TestResultKey? {
        model?.lastTestResult.map { TestResultKey(slug: $0.slug, result: $0.result) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                if testing, isRunCommand {
                    TimelineView(.periodic(from: testStarted, by: DesignTokens.Motion.elapsedTick)) { context in
                        PrimaryButton(
                            RunCommandForm.running(seconds: Int(context.date.timeIntervalSince(testStarted))),
                            density: .regular
                        ) {}
                            .disabled(true)
                    }
                } else {
                    PrimaryButton(testing ? "Testing…" : "Test this action", density: .regular) { testTapped() }
                        .help(testTooltip)
                        .disabled(testing || model == nil)
                }
                if testing {
                    ProgressView().controlSize(.small)
                    if isRunCommand {
                        Button(RunCommandForm.stopWaiting) {
                            model?.stopWaitingForTest()
                            testing = false
                        }
                        .buttonStyle(.plain)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.accent)
                        .help(RunCommandForm.stopWaitingHelp)
                    }
                }
            }
            if let result, showsResult {
                TestResultSection(
                    result: result.result, type: action.type, copyText: copy,
                    command: isRunCommand ? RunCommandForm.slug(action.config) : nil
                ) {
                    model?.lastTestResult = nil
                }
            }
            if action.isTrigger {
                Text("Triggers have no error policy — a failed subscription is reported in Settings › HomeKit.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if action.type != .httpRequest {
                // HTTP Request keeps these in its Settings tab (D-138).
                OnErrorRow(document: document, actionID: action.id)
                TimeoutRow(document: document, actionID: action.id)
                if let help = runCommandTimeoutHelp {
                    Text(help)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, InspectorMetrics.controlInset)
                }
                if action.type == .approval {
                    // D-143: the footer's Timeout bounds posting the question, not the wait.
                    Text(ApprovalForm.timeoutHelp)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, InspectorMetrics.controlInset)
                }
            }
        }
        .padding(DesignTokens.Spacing.sp4)
        // D-54: the footer fills the pane with leading alignment, so the button and the common rows share the
        // form's left edge in every action type (Condition was right only because its footer happened to fill).
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: showsResult ? height.wrappedValue : nil, alignment: .top)
        .overlay(alignment: .top) {
            if showsResult {
                ResizeHandle(
                    .horizontal, label: "Resize the footer", size: height, range: Self.range(maxHeight: maxHeight),
                    defaultSize: InspectorMetrics.footerDefault, direction: -1
                )
                .offset(y: -DesignTokens.Metrics.resizeHandleHitSize)
            }
        }
        .onChange(of: result) { _, new in
            if new != nil {
                testing = false
            }
        }
        .sheet(isPresented: $showsSheet) {
            TestActionSheet(actionName: action.name, run: lastRun) { run in
                showsSheet = false
                if run {
                    startTest()
                }
            }
            .presentationSizing(.fitted)
        }
        .blocksNavigation(while: showsSheet)
    }

    /// A plain click tests at once; ⌥-click, or no run yet, asks first (#24).
    private var isRunCommand: Bool {
        action.type == .runCommand
    }

    private var testTooltip: String {
        switch action.type {
        case .approval: ApprovalForm.testTooltip
        case .runCommand: RunCommandForm.testTooltip
        default: Self.testTooltip
        }
    }

    /// D-166: the script's own limit, when its header is readable.
    private var runCommandTimeoutHelp: String? {
        guard isRunCommand else { return nil }
        let slug = RunCommandForm.slug(document.action(id: action.id)?.config ?? action.config)
        return model?.commandCatalog?.command(slug)?.spec.map(RunCommandForm.timeoutHelp)
    }

    private func testTapped() {
        if ModifierKeys.isOptionDown() || lastRun == nil {
            showsSheet = true
        } else {
            startTest()
        }
    }

    private func startTest() {
        guard let model else { return }
        testing = true
        testStarted = Date()
        model.lastTestResult = nil
        model.testAction(document.flow.id, slug: action.slug)
    }

    private func copy(_ text: String) {
        CopyJSON.copyToPasteboard(text)
    }
}

/// TEST RESULT (DESIGN §8): status row with ✓ / ✕, "Succeeded · 212 ms" or "Failed · <code>", Copy JSON and
/// close, then the output or error as a JSON tree; fills the space the resizable footer gives it (D-50).
struct TestResultSection: View {
    let result: ActionTestResult
    var type: ActionType?
    /// Writes the pasteboard for the viewer's copies; its "Copy JSON" button confirms itself (D-129).
    let copyText: @MainActor (String) -> Void
    var command: String?
    let onClose: () -> Void
    var body: some View {
        let presentation = TestResultPresentation(result, type: type, command: command)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Test result")
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: presentation.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(presentation.succeeded ? DesignTokens.Colors.success : DesignTokens.Colors.danger)
                Text(presentation.headline)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightMedium
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                IconButton(systemImage: "xmark", label: "Close the test result", density: .dense, action: onClose)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .background(
                presentation.succeeded ? DesignTokens.Colors.successSoft : DesignTokens.Colors.dangerSoft,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            if let preview = presentation.approvalPreview {
                ApprovalPreviewCard(preview: preview)
            }
            if let errorOutput = presentation.errorOutput {
                RunCommandErrorOutput(title: errorOutput.title, text: errorOutput.text)
            }
            if let note = presentation.inputNote {
                Text(note)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            ScrollView {
                JSONViewer(value: presentation.payload, copyHandler: copyText)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Test result")
    }
}

/// The question as the channel would show it (D-143): title, body, the two buttons, the "Sereno · <Flow>" line.
struct ApprovalPreviewCard: View {
    let preview: ApprovalPreview

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if let title = preview.title, !title.isEmpty {
                Text(title)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            if let body = preview.body, !body.isEmpty {
                Text(body)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Chip(preview.approve, style: .accent)
                Chip(preview.deny, style: .neutral)
            }
            Text(preview.footer)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Question preview, not sent")
    }
}

/// A footer common-field row (`on_error`, `timeout_seconds`). Both fields are plain single-line controls, so D-48
/// gives them the inline layout: the shared 96 pt label column, then the control, which therefore lines up with the
/// form's controls above. Like the form's `LabeledRow` (D-60), the label is leading-aligned in that column, so "On
/// error"
/// and "Timeout" start at the footer's content edge with "Test this action" and TEST RESULT. The width is the
/// shared constant, never measured, so the footer is identical in every action type.
struct CommonFieldRow<Control: View>: View {
    static var labelWidth: CGFloat {
        LabeledRow<EmptyView>.labelWidth
    }

    static var labelAlignment: Alignment {
        .leading
    }

    private let label: String
    private let control: Control

    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
            Text(label)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.labelWidth, alignment: Self.labelAlignment)
                .accessibilityHidden(true)
            control
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
        }
        .frame(minHeight: DesignTokens.Metrics.rowHeight)
    }
}

/// `on_error`: stop / continue / retry with count and backoff (PRD §7, D-11; read by `OnErrorPolicy`).
struct OnErrorRow: View {
    let document: EditorDocument
    let actionID: ActionID

    private var policy: OnErrorPolicy {
        document.action(id: actionID)?.onError ?? .default
    }

    static let choices: [PopupItem<String>] = [
        PopupItem("stop", title: "Stop the Run"),
        PopupItem("continue", title: "Continue"),
        PopupItem("retry", title: "Retry"),
    ]

    var body: some View {
        CommonFieldRow("On error") {
            onErrorControls
        }
    }

    private var onErrorControls: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            PopupButton(
                selection: Binding<String?>(
                    get: { policy.configKeyword },
                    set: { choose($0 ?? OnErrorPolicy.default.configKeyword) }
                ),
                items: Self.choices,
                accessibilityLabel: "On error"
            )
            if case let .retry(count, backoff) = policy {
                Text("×")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                NumberFieldControl(
                    "Retry count",
                    value: Binding(
                        get: { Double(count) },
                        set: { setRetry(
                            count: $0.map { max(0, Int($0)) } ?? OnErrorPolicy.defaultRetryCount,
                            backoff
                        ) }
                    )
                )
                PopupButton(
                    selection: Binding<OnErrorPolicy.Backoff?>(
                        get: { backoff },
                        set: { setRetry(count: count, $0 ?? OnErrorPolicy.defaultRetryBackoff) }
                    ),
                    items: OnErrorPolicy.Backoff.allCases.map { PopupItem($0, title: $0.rawValue) },
                    accessibilityLabel: "Retry backoff"
                )
            }
        }
    }

    private func choose(_ keyword: String) {
        var edits: [String: JSONValue?] = ["on_error": .string(keyword)]
        if keyword == "retry", document.action(id: actionID)?.config["retry"] == nil {
            edits["retry"] = Self.retryValue(count: OnErrorPolicy.defaultRetryCount, OnErrorPolicy.defaultRetryBackoff)
        }
        document.setConfig(actionID, field: "on_error", edits)
    }

    private func setRetry(count: Int, _ backoff: OnErrorPolicy.Backoff) {
        document.setConfig(actionID, field: "retry", ["retry": Self.retryValue(count: count, backoff)])
    }

    static func retryValue(count: Int, _ backoff: OnErrorPolicy.Backoff) -> JSONValue {
        ["count": .number(Double(count)), "backoff": .string(backoff.rawValue)]
    }
}

/// `timeout_seconds` as a duration (`30s`, `5m`, seconds), stored as a number of seconds because
/// `Action.timeoutSeconds` reads a number (PRD §7, D-11).
struct TimeoutRow: View {
    let document: EditorDocument
    let actionID: ActionID
    @State private var text = ""

    var body: some View {
        CommonFieldRow("Timeout") {
            DurationControl("Timeout", text: $text, placeholder: "30s")
        }
        .onAppear { text = Self.text(for: document.action(id: actionID)) }
        .onChange(of: storedSeconds) { _, seconds in
            // Undo / redo changed the stored value under the field: show it.
            if DurationInput.evaluate(text).seconds != seconds {
                text = Self.text(for: document.action(id: actionID))
            }
        }
        .onChange(of: text) { _, newText in
            let evaluation = DurationInput.evaluate(newText)
            if newText.trimmingCharacters(in: .whitespaces).isEmpty {
                document.setConfig(actionID, key: "timeout_seconds", nil)
            } else if let seconds = evaluation.seconds {
                document.setConfig(actionID, key: "timeout_seconds", .number(seconds))
            }
        }
    }

    private var storedSeconds: Double? {
        document.action(id: actionID)?.config["timeout_seconds"]?.doubleValue
    }

    /// The stored seconds as text, `""` when absent (the control's placeholder shows the 30 s default).
    static func text(for action: Action?) -> String {
        guard let seconds = action?.config["timeout_seconds"]?.doubleValue else { return "" }
        return FieldValueCoding.numberText(seconds)
    }
}

#Preview("Footer — Device Action and Condition") {
    let document = InspectorPreviewData.document(selecting: [])
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
            ForEach(["lamp_off", "check"] as [Slug], id: \.self) { slug in
                if let action = document.flow.actions.first(where: { $0.slug == slug }) {
                    InspectorFooter(
                        document: document, model: nil, action: action, lastRun: nil,
                        maxHeight: DesignTokens.Metrics.minimumWindow.height
                    )
                    .frame(width: DesignTokens.Metrics.inspectorWidth)
                }
            }
        }
    }
}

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
    let maxResultHeight: CGFloat
    @State private var testing = false
    @State private var showsSheet = false

    static let testTooltip = "Test this action — uses the last input event from the most recent run"

    private var result: TestResultKey? {
        model?.lastTestResult.map { TestResultKey(slug: $0.slug, result: $0.result) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PrimaryButton(testing ? "Testing…" : "Test this action", density: .regular) { testTapped() }
                    .help(Self.testTooltip)
                    .disabled(testing || model == nil)
                if testing {
                    ProgressView().controlSize(.small)
                }
            }
            if let result, result.slug == action.slug {
                TestResultSection(result: result.result, maxHeight: maxResultHeight, copyText: copy) {
                    model?.lastTestResult = nil
                }
            }
            if action.isTrigger {
                Text("Triggers have no error policy — a failed subscription is reported in Settings › HomeKit.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                OnErrorRow(document: document, actionID: action.id)
                TimeoutRow(document: document, actionID: action.id)
            }
        }
        .padding(DesignTokens.Spacing.sp4)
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
        }
    }

    /// A plain click tests at once; ⌥-click, or no run yet, asks first (#24).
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
        model.lastTestResult = nil
        model.testAction(document.flow.id, slug: action.slug)
    }

    private func copy(_ text: String) {
        CopyJSON.copyToPasteboard(text)
        model?.message = CopyJSON.toastMessage
    }
}

/// TEST RESULT (DESIGN §8): status row with ✓ / ✕, "Succeeded · 212 ms" or "Failed · <code>", Copy JSON and
/// close, then the output or error as a JSON tree; resizable by its top edge (120 pt to 60 % of the inspector,
/// default 220 pt, remembered under `ui.inspector.testResultHeight`).
struct TestResultSection: View {
    let result: ActionTestResult
    let maxHeight: CGFloat
    let copyText: @MainActor (String) -> Void
    let onClose: () -> Void
    @AppStorage(Self.heightKey) private var storedHeight = Double(InspectorMetrics.testResultDefault)

    static let heightKey = "ui.inspector.testResultHeight"

    private var range: ClosedRange<CGFloat> {
        InspectorMetrics.testResultMin ... max(InspectorMetrics.testResultMin, maxHeight)
    }

    private var height: Binding<CGFloat> {
        Binding(
            get: { PaneLayout.clamp(CGFloat(storedHeight), to: range) },
            set: { storedHeight = Double($0) }
        )
    }

    var body: some View {
        let presentation = TestResultPresentation(result)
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
                CopyJSONButton(value: presentation.payload, copy: copyText)
                IconButton(systemImage: "xmark", label: "Close the test result", density: .dense, action: onClose)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .background(
                presentation.succeeded ? DesignTokens.Colors.successSoft : DesignTokens.Colors.dangerSoft,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            if let note = presentation.inputNote {
                Text(note)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            ScrollView {
                JSONViewer(value: presentation.payload, copyHandler: copyText)
            }
        }
        .frame(height: height.wrappedValue, alignment: .top)
        .overlay(alignment: .top) {
            ResizeHandle(
                .horizontal, label: "Resize the test result", size: height, range: range,
                defaultSize: InspectorMetrics.testResultDefault, direction: -1
            )
            .offset(y: -DesignTokens.Metrics.resizeHandleHitSize)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Test result")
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
        LabeledRow("On error") {
            onErrorControls.accessibilityElement(children: .contain)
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
        LabeledRow("Timeout") {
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

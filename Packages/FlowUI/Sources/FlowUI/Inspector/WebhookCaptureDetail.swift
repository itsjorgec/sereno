// WebhookCaptureDetail — the selected request in the Webhook trigger's "Test requests" group (D-180): the request
// line, where it came from, Sereno's answer and its true reason, Body · Headers · Query (the body in the Runs
// drawer's `JSONViewer`), Copy JSON and "Use as sample event". Masked values come masked from the runtime.

import FlowEngine
import FlowServices
import SwiftUI

struct WebhookCaptureDetail: View {
    let document: EditorDocument
    let model: AppModel?
    let action: Action
    let capture: WebhookCapture
    let credential: String?

    @State private var tab: CaptureTab = .body

    private typealias Metrics = DesignTokens.Metrics.WebhookListen

    enum CaptureTab: Hashable {
        case body, headers, query
    }

    /// Copy JSON and ⌘C: the request as masked JSON (D-180).
    static func copy(_ capture: WebhookCapture) {
        CopyJSON.copyToPasteboard(CopyJSON.prettyString(WebhookListenModel.copyJSON(capture)))
    }

    var body: some View {
        let tone = WebhookListenText.tone(capture.verdict)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            Text(WebhookListenText.requestLine(capture))
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(WebhookListenText.meta(capture, now: Date(), time: WebhookListenSection.time))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: tone == .success || tone == .accent ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(tone == .accent ? DesignTokens.Colors.success : WebhookListenSection.color(tone))
                    .accessibilityHidden(true)
                Text(WebhookListenText.verdictLine(capture, credential: credential))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let runID = capture.runID.flatMap(UUID.init(uuidString:)).map(RunID.init(uuid:)), let model {
                TextButton("Open run \u{203A}") { model.showRun(runID, of: document.flow.id) }
            }
            tabs
            tabBody
            if let title = WebhookListenText.useTitle(capture) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    PrimaryButton(title, density: .dense) {
                        guard let trigger = document.flow.actions.first(where: { $0.id == action.id }) else { return }
                        if let toast = document.webhookListen.useAsSample(
                            capture,
                            trigger: trigger,
                            time: WebhookListenSection.time
                        ) {
                            model?.message = toast
                        }
                    }
                    WebhookListenHelp(text: WebhookListenText.useHelp, inset: false)
                }
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        )
    }

    private var tabs: some View {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            tabButton("Body", .body)
            tabButton("Headers (\(capture.headers.count))", .headers)
            tabButton("Query (\(capture.query.count))", .query)
            Spacer(minLength: 0)
            CopyButton("Copy JSON") { Self.copy(capture) }
        }
    }

    private func tabButton(_ title: String, _ value: CaptureTab) -> some View {
        let isOn = tab == value
        return Button { tab = value } label: {
            Text(title)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM,
                    weight: isOn ? DesignTokens.Typography.weightSemibold : DesignTokens.Typography.weightRegular
                ))
                .foregroundStyle(isOn ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                .padding(.vertical, DesignTokens.Spacing.sp1)
                .overlay(alignment: .bottom) {
                    (isOn ? DesignTokens.Colors.accent : Color.clear).frame(height: DesignTokens.Metrics.edgeWidth)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private var tabBody: some View {
        switch tab {
        case .body:
            if let note = WebhookListenText.bodyNote(capture) {
                WebhookListenHelp(text: note, inset: false)
            } else {
                JSONViewer(
                    value: capture.body, copyHandler: { CopyJSON.copyToPasteboard($0) },
                    onToast: { model?.message = $0 }
                )
                .id(capture.id)
            }
        case .headers:
            fields(capture.headers, verdict: capture.verdict, credential: credential, empty: "No headers.")
        case .query:
            fields(capture.query, verdict: capture.verdict, credential: credential, empty: "No query.")
        }
    }

    @ViewBuilder
    private func fields(
        _ values: [String: String], verdict: WebhookCaptureVerdict, credential: String?, empty: String
    ) -> some View {
        if values.isEmpty {
            WebhookListenHelp(text: empty, inset: false)
        } else {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(values.keys.sorted(), id: \.self) { name in
                    let value = values[name] ?? ""
                    let note = WebhookListenText.maskNote(
                        name: name, value: value, verdict: verdict, credential: credential
                    )
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                        Text(name)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(width: Metrics.nameColumn, alignment: .leading)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(value)
                                .foregroundStyle(
                                    note == nil ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary
                                )
                                .textSelection(.enabled)
                            if let note {
                                Text(note)
                                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A help line of the section, under the control column or flush with the card.
struct WebhookListenHelp: View {
    let text: String
    var inset = true

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, inset ? InspectorMetrics.controlInset : 0)
    }
}

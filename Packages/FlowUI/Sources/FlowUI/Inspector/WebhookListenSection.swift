// WebhookListenSection — the Webhook trigger's "Test requests" group (D-180, mockup 13; ADR 0046): Listen, the
// countdown and Stop, the address with Copy, the secret and loopback lines, the requests list with Sereno's answer to
// each, the selected request's detail (Body · Headers · Query) and "Use as sample event"; then the stopped line with
// "Listen again" and "Clear". State lives in `WebhookListenModel` (one per open Flow); the words in
// `WebhookListenText`. Captured content is drawn as data only and never logged.

import FlowEngine
import FlowServices
import SwiftUI

struct WebhookListenSection: View {
    let document: EditorDocument
    let model: AppModel?
    let action: Action

    @FocusState private var listFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Metrics = DesignTokens.Metrics.WebhookListen
    static let time = WebhookListenTimeStyle()
    /// This Mac's host name for a LAN address, read once (the lookup can be slow).
    private static let lanHost = ProcessInfo.processInfo.hostName

    private var listen: WebhookListenModel {
        document.webhookListen
    }

    /// The session shown here: none when it belongs to another Webhook trigger of this Flow.
    private var session: WebhookListenSession? {
        listen.belongs(to: action.id) ? listen.session : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            topRow
            if let session {
                switch session.state {
                case .listening:
                    listeningBody(session)
                case let .refused(problem):
                    refusal(problem)
                case let .stopped(reason):
                    stoppedBody(session, reason: reason)
                }
            } else {
                idleBody
            }
        }
        .onChange(of: listen.lastArrival?.id) {
            guard let arrival = listen.lastArrival, listen.belongs(to: action.id) else { return }
            AccessibilityNotification.Announcement(WebhookListenText.announcement(arrival)).post()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WebhookListenText.title)
    }

    // MARK: - The top row

    private var topRow: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
            Text(WebhookListenText.title)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: LabeledRow<EmptyView>.labelWidth, alignment: LabeledRow<EmptyView>.labelAlignment)
                .accessibilityHidden(true)
            if let session, session.isListening {
                TimelineView(.periodic(from: .now, by: DesignTokens.Motion.elapsedTick)) { context in
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        ListeningDot(reduceMotion: reduceMotion)
                        Text(WebhookListenText.listening(until: session.expiresAt, now: context.date))
                            .font(DesignTokens.Typography.ui(
                                DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightMedium
                            ))
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.Colors.accent)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if WebhookListenText.showsExtend(until: session.expiresAt, now: context.date) {
                            TextButton(WebhookListenText.extend) { Task { await listen.extend() } }
                        }
                    }
                }
                SecondaryButton(WebhookListenText.stop, density: .dense) { Task { await listen.stop() } }
            } else if let session, case let .stopped(reason) = session.state {
                let line = WebhookListenText.stopped(reason, count: listen.requestCount)
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    if line.isWarning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DesignTokens.Colors.warning)
                            .accessibilityHidden(true)
                    } else {
                        Circle()
                            .strokeBorder(DesignTokens.Colors.borderStrong, lineWidth: Metrics.ringWidth)
                            .frame(width: DesignTokens.Metrics.dotSize, height: DesignTokens.Metrics.dotSize)
                            .accessibilityHidden(true)
                    }
                    Text(line.text)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(line.isWarning ? DesignTokens.Colors.warning : DesignTokens.Colors
                            .textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            } else {
                SecondaryButton(WebhookListenText.listen, systemImage: "ear", density: .dense) { startListening() }
                    .disabled(listen.isStarting || model == nil)
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: DesignTokens.Metrics.rowHeight)
    }

    private func startListening() {
        let flow = document.flow
        guard let current = flow.actions.first(where: { $0.id == action.id }) else { return }
        Task { await listen.listen(flowID: flow.id, action: current, flowSlug: flow.slug) }
    }

    // MARK: - Idle and refused

    private var idleBody: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            help(WebhookListenText.help(flowEnabled: document.flow.enabled))
            if document.flow.enabled {
                warningLine(WebhookListenText.enabledWarning)
            }
        }
    }

    private func refusal(_ problem: WebhookListenProblem) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            help(WebhookListenText.help(flowEnabled: document.flow.enabled))
            warningLine(WebhookListenText.refusal(problem))
            if case let .pathTaken(_, flowID, name) = problem, let model {
                TextButton(WebhookListenText.openFlow(name)) { model.open(flowID) }
                    .padding(.leading, InspectorMetrics.controlInset - DesignTokens.Spacing.sp3)
            }
        }
    }

    // MARK: - Listening

    @ViewBuilder
    private func listeningBody(_ session: WebhookListenSession) -> some View {
        let address = WebhookListenText.url(
            port: listen.port, loopbackOnly: session.bindsLoopbackOnly, path: session.path,
            lanHost: Self.lanHost
        )
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            if case .listening(watching: true) = session.state {
                warningLine(WebhookListenText.enabledWarning)
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(address)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                CopyButton(WebhookListenText.copy) { CopyJSON.copyToPasteboard(address) }
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .background(DesignTokens.Colors.surfaceSunken)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Address \(address)")
            if session.bindsLoopbackOnly {
                VStack(alignment: .leading, spacing: 0) {
                    warningLine(WebhookListenText.loopbackWarning)
                    if let model {
                        TextButton(WebhookListenText.openSettings) { model.showSettings(pane: "webhook-server") }
                    }
                }
            }
            // Full width, aligned with the address box above (no empty label column on its left).
            if let line = WebhookListenText.secretLine(
                session.credentialName, generated: session.secretIsGenerated
            ) {
                help(line, inset: false)
            }
            if listen.captures.isEmpty {
                waitingBox
            } else {
                requests
            }
        }
    }

    private var waitingBox: some View {
        VStack(spacing: DesignTokens.Spacing.sp1) {
            Text(WebhookListenText.waiting)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(WebhookListenText.waitingHelp)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(DesignTokens.Spacing.sp4)
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(
                    DesignTokens.Colors.borderStrong,
                    style: StrokeStyle(lineWidth: DesignTokens.Metrics.hairline, dash: Metrics.dash)
                )
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Stopped

    @ViewBuilder
    private func stoppedBody(_: WebhookListenSession, reason _: WebhookListenStop) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            SecondaryButton(WebhookListenText.listenAgain, systemImage: "ear", density: .dense) { startListening() }
                .disabled(listen.isStarting || model == nil)
            TextButton(WebhookListenText.clear) { listen.clear() }
            Spacer(minLength: 0)
        }
        .padding(.leading, InspectorMetrics.controlInset)
        if !listen.captures.isEmpty {
            requests
        }
    }

    // MARK: - The list and the detail

    @ViewBuilder
    private var requests: some View {
        list
        if let other = listen.otherPaths {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DesignTokens.Colors.warning)
                    .accessibilityHidden(true)
                Text(WebhookListenText.otherPaths(other, time: Self.time))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DesignTokens.Typography.subtitle)
        }
        if let capture = listen.selected {
            WebhookCaptureDetail(
                document: document, model: model, action: action, capture: capture,
                credential: listen.session?.credentialName
            )
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                columnTitle("Time").frame(width: Metrics.timeColumn, alignment: .leading)
                columnTitle("Method").frame(width: Metrics.methodColumn, alignment: .leading)
                columnTitle("From").frame(maxWidth: .infinity, alignment: .leading)
                columnTitle("Size").frame(width: Metrics.sizeColumn, alignment: .trailing)
                columnTitle("Answer").frame(width: Metrics.answerColumn, alignment: .leading)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(height: Metrics.titleHeight)
            .accessibilityHidden(true)
            DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(listen.captures) { capture in
                        row(capture)
                    }
                }
            }
            .frame(height: Metrics.listHeight(rows: listen.captures.count) - Metrics.titleHeight)
        }
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(
                    listFocused ? DesignTokens.Colors.accent : DesignTokens.Colors.border,
                    lineWidth: DesignTokens.Metrics.hairline
                )
        )
        .focusable()
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) {
            listen.moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            listen.moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(characters: ["c"]) { press in
            guard press.modifiers.contains(.command), let capture = listen.selected else { return .ignored }
            WebhookCaptureDetail.copy(capture)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Requests")
    }

    private func columnTitle(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .lineLimit(1)
    }

    private func row(_ capture: WebhookCapture) -> some View {
        let isSelected = capture.id == listen.selectedID
        return Button { listen.select(capture.id) } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(Self.time.withSeconds(capture.receivedAt))
                    .font(DesignTokens.Typography.subtitle)
                    .monospacedDigit()
                    .frame(width: Metrics.timeColumn, alignment: .leading)
                Text(capture.method)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .frame(width: Metrics.methodColumn, alignment: .leading)
                Text(capture.remoteAddress)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(WebhookListenText.size(capture.bodySize))
                    .font(DesignTokens.Typography.subtitle)
                    .monospacedDigit()
                    .frame(width: Metrics.sizeColumn, alignment: .trailing)
                answer(capture)
                    .frame(width: Metrics.answerColumn, alignment: .leading)
            }
            .lineLimit(1)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(height: Metrics.rowHeight)
            .background(isSelected ? DesignTokens.Colors.surfaceActive : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(Self.time.withSeconds(capture.receivedAt)), \(WebhookListenText.announcement(capture))"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func answer(_ capture: WebhookCapture) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text(String(capture.status))
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM).weight(.semibold))
            Text(WebhookListenText.word(capture.verdict))
                .font(DesignTokens.Typography.subtitle)
        }
        .foregroundStyle(Self.color(WebhookListenText.tone(capture.verdict)))
    }

    static func color(_ tone: WebhookListenTone) -> Color {
        switch tone {
        case .success: DesignTokens.Colors.success
        case .accent: DesignTokens.Colors.accent
        case .warning: DesignTokens.Colors.warning
        case .danger: DesignTokens.Colors.danger
        }
    }

    // MARK: - Shared

    private func help(_ text: String, inset: Bool = true) -> some View {
        WebhookListenHelp(text: text, inset: inset)
    }

    private func warningLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(DesignTokens.Colors.warning)
        .accessibilityElement(children: .combine)
    }
}

/// The pulsing `accent` dot while listening; steady under Reduce Motion (D-180).
private struct ListeningDot: View {
    let reduceMotion: Bool
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(DesignTokens.Colors.accent)
            .frame(width: DesignTokens.Metrics.dotSize, height: DesignTokens.Metrics.dotSize)
            .opacity(dim ? DesignTokens.Metrics.WebhookListen.pulseLowOpacity : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(
                    .easeInOut(duration: DesignTokens.Metrics.WebhookListen.pulsePeriod / 2)
                        .repeatForever(autoreverses: true)
                ) { dim = true }
            }
            .accessibilityHidden(true)
    }
}

/// SAMPLE EVENT's note while a test request is the sample (D-180), with "Use last run" when there is a run.
struct WebhookSampleNote: View {
    let sample: WebhookChosenSample
    let hasRun: Bool
    let onUseLastRun: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
            Text(WebhookListenText.sampleNote(sample.receivedAt, time: WebhookListenTimeStyle()))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if hasRun {
                TextButton(WebhookListenText.useLastRun, action: onUseLastRun)
            }
        }
    }
}

#Preview("WebhookListenSection") {
    let action = Action(
        slug: "alarm", type: .webhook, name: "Alarm", config: ["path": "unifi-alarm"]
    )
    let document = EditorDocument(
        flow: Flow(slug: "alarms", name: "Alarms", actions: [action]), runtime: nil
    )
    return ControlPreviewPair {
        WebhookListenSection(document: document, model: nil, action: action)
    }
}

// WebhookListenModel — the Webhook trigger's test listener as the open Flow sees it (ADR 0046 §1, §5, §8; D-180):
// one per open Flow (`EditorDocument.webhookListen`), never saved. It starts, re-arms, extends and stops the
// runtime's session, keeps the list of captured requests (also after a stop, until Clear, Listen again or the Flow
// closes), the selection, the chosen sample event and the canvas footer. Captured content lives here in memory only:
// it is never logged, stored or exported.

import FlowEngine
import FlowServices
import Foundation
import Observation

/// A test request chosen as the trigger's sample event (ADR 0046 §8): in memory, for the open Flow only.
struct WebhookChosenSample: Sendable, Hashable {
    var actionID: ActionID
    /// The trigger's slug, under which the event replaces the last run's output in the inspector's samples.
    var slug: Slug
    var event: JSONValue
    var receivedAt: Date
}

@MainActor
@Observable
final class WebhookListenModel {
    /// The newest session the runtime reported: listening, refused or stopped. `nil` before Listen and after Clear.
    private(set) var session: WebhookListenSession?
    /// Captured requests, newest first, at most twenty (ADR 0046 §5).
    private(set) var captures: [WebhookCapture] = []
    /// Requests this session to paths nothing uses (the "Also N requests to …" line).
    private(set) var otherPaths: WebhookOtherPaths?
    /// Every request the session captured, including the ones the twenty-row cap dropped.
    private(set) var requestCount = 0
    var selectedID: WebhookCapture.ID?
    /// The test request SAMPLE EVENT shows in place of the last run's trigger output; `nil` uses the last run.
    private(set) var chosenSample: WebhookChosenSample?
    /// The newest request that arrived while listening (VoiceOver announces it).
    private(set) var lastArrival: WebhookCapture?
    /// The trigger node's footer while listening, by slug; changes only when its words change (D-180).
    private(set) var canvasFooters: [Slug: String] = [:]
    /// Listen is on its way to the runtime.
    private(set) var isStarting = false
    /// The webhook server's port, read at Listen, for the address shown.
    private(set) var port: UInt16 = WebhookServerConfiguration.defaultPort

    @ObservationIgnored private let service: (any WebhookListenService)?
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let updateDelay: Duration
    @ObservationIgnored private let tick: Duration?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    /// The trigger's slug and the config the session was last armed with (Path, Methods, Secret).
    @ObservationIgnored private var armedSlug: Slug?
    @ObservationIgnored private var armedKey: ArmKey?
    @ObservationIgnored private var seen: Set<WebhookCapture.ID> = []

    /// - Parameters:
    ///   - service: the runtime; `nil` (previews) arms nothing.
    ///   - updateDelay: how long edits of Path, Methods or Secret settle before the session is re-armed.
    ///   - tick: how often the canvas footer is refreshed while listening; `nil` never (tests call
    ///     ``refreshCanvasFooter()``).
    init(
        service: (any WebhookListenService)?,
        now: @escaping @MainActor () -> Date = { Date() },
        updateDelay: Duration = .milliseconds(400),
        tick: Duration? = .seconds(1)
    ) {
        self.service = service
        self.now = now
        self.updateDelay = updateDelay
        self.tick = tick
    }

    // MARK: - State

    var isListening: Bool {
        session?.isListening ?? false
    }

    /// The trigger the section belongs to: a session (any state) or a chosen sample for another trigger is not shown
    /// in this one's inspector.
    func belongs(to actionID: ActionID) -> Bool {
        session.map { $0.actionID == actionID } ?? true
    }

    var selected: WebhookCapture? {
        captures.first { $0.id == selectedID }
    }

    // MARK: - Commands

    /// Listen (or Listen again): clears the list and arms a new session on `action` as the document holds it.
    func listen(flowID: FlowID, action: Action, flowSlug: Slug) async {
        guard let service, !isStarting else { return }
        await endSession()
        reset()
        isStarting = true
        let configuration = await service.loadWebhookConfiguration()
        port = configuration.port
        let started = await service.startWebhookListening(flowID: flowID, action: action, flowSlug: flowSlug)
        isStarting = false
        session = started
        armedSlug = action.slug
        armedKey = ArmKey(action)
        guard started.isListening else { return }
        let stream = await service.webhookCaptures(session: started.id)
        streamTask = Task { [weak self] in
            for await update in stream {
                guard !Task.isCancelled else { return }
                self?.handle(update)
            }
        }
        startTicking()
        refreshCanvasFooter()
    }

    /// Stop: the list and detail stay (D-180).
    func stop() async {
        guard let session, session.isListening else { return }
        markStopped(.byUser)
        await service?.stopWebhookListening(session: session.id)
    }

    /// "Listen 10 more minutes": the runtime restarts the clock.
    func extend() async {
        guard let session, session.isListening, let service else { return }
        if let extended = await service.extendWebhookListening(session: session.id), extended.id == self.session?.id {
            self.session = extended
            refreshCanvasFooter()
        }
    }

    /// Clear: the list, the detail and the stopped line go; the section returns to Listen.
    func clear() {
        guard !isListening else { return }
        reset()
        session = nil
    }

    /// The Flow closed (tab, window, delete, home switch): the session stops and everything is released, the chosen
    /// sample included (ADR 0046 §5, §8).
    func close() async {
        await endSession()
        reset()
        session = nil
        chosenSample = nil
    }

    /// Every edit of the open Flow: a deleted trigger stops its session (and drops its sample); a changed Path,
    /// Methods or Secret re-arms it after ``updateDelay``, keeping the list (ADR 0046 §3).
    func flowChanged(_ flow: Flow) {
        if let sample = chosenSample {
            if let trigger = flow.actions.first(where: { $0.id == sample.actionID }) {
                chosenSample?.slug = trigger.slug
            } else {
                chosenSample = nil
            }
        }
        guard let session else { return }
        guard let action = flow.actions.first(where: { $0.id == session.actionID }), action.type == .webhook else {
            Task { await close() }
            return
        }
        guard session.isListening else { return }
        let key = ArmKey(action)
        guard key != armedKey || action.slug != armedSlug else { return }
        armedKey = key
        armedSlug = action.slug
        updateTask?.cancel()
        let id = session.id
        let delay = updateDelay
        updateTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self, let service else { return }
            let updated = await service.updateWebhookListening(session: id, action: action)
            guard !Task.isCancelled, let updated, self.session?.id == id else { return }
            apply(updated)
        }
    }

    /// The trigger's generated secret was rotated (ADR 0047): a running session on `action` is re-armed at once with
    /// the trigger as it is now, keeping its list. Nothing happens when no session listens on that trigger.
    func rearm(_ action: Action) async {
        guard let session, session.isListening, session.actionID == action.id, let service else { return }
        updateTask?.cancel()
        updateTask = nil
        armedKey = ArmKey(action)
        armedSlug = action.slug
        let id = session.id
        guard let updated = await service.updateWebhookListening(session: id, action: action),
              self.session?.id == id
        else { return }
        apply(updated)
    }

    // MARK: - Selection

    func select(_ id: WebhookCapture.ID?) {
        selectedID = id
    }

    /// ↑ / ↓ in the list (D-180): `offset` -1 moves up (newer), +1 down (older).
    func moveSelection(by offset: Int) {
        guard !captures.isEmpty else { return }
        guard let current = captures.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = captures.first?.id
            return
        }
        let next = min(max(current + offset, 0), captures.count - 1)
        selectedID = captures[next].id
    }

    // MARK: - Sample event

    /// "Use as sample event" / "Use body as sample event" (ADR 0046 §8): the masked event, or one built around the
    /// body of a refused request. Returns the toast's words; `nil` when the request offers no sample.
    @discardableResult
    func useAsSample(_ capture: WebhookCapture, trigger: Action, time: WebhookListenTimeStyle = .init()) -> String? {
        guard let event = Self.sampleEvent(for: capture, path: trigger.config["path"]?.stringValue) else {
            return nil
        }
        chosenSample = WebhookChosenSample(
            actionID: trigger.id, slug: trigger.slug, event: event, receivedAt: capture.receivedAt
        )
        return WebhookListenText.sampleToast(capture.receivedAt, time: time)
    }

    /// "Use last run": SAMPLE EVENT returns to the newest run.
    func useLastRun() {
        chosenSample = nil
    }

    /// The T3 event a capture stands for: its own masked event when it reached that stage, else (a refusal with a JSON
    /// body) `{ method, path, headers, query, body, received_at }` built from the masked parts, without the secret.
    static func sampleEvent(for capture: WebhookCapture, path: String?) -> JSONValue? {
        if capture.verdict.reachedEvent, let event = capture.event {
            return event
        }
        switch capture.body {
        case .object, .array: break
        default: return nil
        }
        var headers = capture.headers
        headers[WebhookCaptureFields.secretHeader] = nil
        var query = capture.query
        query[WebhookCaptureFields.secretQueryKey] = nil
        let shownPath = path.map { "/hooks/\($0)" } ?? capture.path
        return [
            "method": .string(capture.method),
            "path": .string(shownPath),
            "headers": .object(headers.mapValues(JSONValue.string)),
            "query": .object(query.mapValues(JSONValue.string)),
            "body": capture.body,
            "received_at": .string(capture.receivedAt.formatted(Date.ISO8601FormatStyle(timeZone: .gmt))),
        ]
    }

    /// The selected request as masked JSON, for Copy JSON and ⌘C (D-180).
    static func copyJSON(_ capture: WebhookCapture) -> JSONValue {
        [
            "method": .string(capture.method),
            "path": .string(capture.path),
            "from": .string(capture.remoteAddress),
            "received_at": .string(capture.receivedAt.formatted(Date.ISO8601FormatStyle(timeZone: .gmt))),
            "status": .number(Double(capture.status)),
            "answer": .string(WebhookListenText.word(capture.verdict)),
            "headers": .object(capture.headers.mapValues(JSONValue.string)),
            "query": .object(capture.query.mapValues(JSONValue.string)),
            "body": capture.body,
        ]
    }

    // MARK: - Canvas footer

    /// Recomputes the trigger node's footer; publishes only when the words change.
    func refreshCanvasFooter() {
        var next: [Slug: String] = [:]
        if let session, session.isListening, let slug = armedSlug {
            next[slug] = WebhookListenText.canvasFooter(until: session.expiresAt, now: now(), count: requestCount)
        }
        if next != canvasFooters {
            canvasFooters = next
        }
    }

    // MARK: - Updates

    /// One update from the runtime's stream (tests feed these directly).
    func handle(_ update: WebhookCaptureUpdate) {
        switch update {
        case let .session(next):
            guard let current = session, next.id == current.id else { return }
            // A stopped session never listens again; a late replay of its first state is ignored.
            if case .stopped = current.state, next.isListening {
                return
            }
            apply(next)
        case let .capture(capture):
            guard seen.insert(capture.id).inserted else { return }
            requestCount += 1
            captures.insert(capture, at: 0)
            if captures.count > Self.maxCaptures {
                let dropped = captures.removeLast()
                if selectedID == dropped.id {
                    selectedID = captures.first?.id
                }
            }
            if selectedID == nil {
                selectedID = capture.id
            }
            lastArrival = capture
            refreshCanvasFooter()
        case let .otherPaths(other):
            otherPaths = other
        }
    }

    static let maxCaptures = 20

    private func apply(_ next: WebhookListenSession) {
        session = next
        if !next.isListening {
            stopTicking()
            streamTask = nil
        }
        refreshCanvasFooter()
    }

    private func markStopped(_ reason: WebhookListenStop) {
        guard var current = session else { return }
        current.state = .stopped(reason)
        apply(current)
        updateTask?.cancel()
        updateTask = nil
    }

    /// Stops a running session and its tasks, keeping the list.
    private func endSession() async {
        updateTask?.cancel()
        updateTask = nil
        streamTask?.cancel()
        streamTask = nil
        stopTicking()
        if let session, session.isListening {
            markStopped(.byUser)
            await service?.stopWebhookListening(session: session.id)
        }
    }

    private func reset() {
        captures = []
        otherPaths = nil
        requestCount = 0
        selectedID = nil
        lastArrival = nil
        seen = []
        armedKey = nil
        armedSlug = nil
        if !canvasFooters.isEmpty {
            canvasFooters = [:]
        }
    }

    private func startTicking() {
        stopTicking()
        guard let tick else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tick)
                guard !Task.isCancelled, let self else { return }
                refreshCanvasFooter()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    /// What an edit must change to re-arm the session (ADR 0046 §3).
    private struct ArmKey: Hashable {
        var path: JSONValue?
        var methods: JSONValue?
        var secret: JSONValue?

        init(_ action: Action) {
            path = action.config["path"]
            methods = action.config["methods"]
            secret = action.config["secret"]
        }
    }
}

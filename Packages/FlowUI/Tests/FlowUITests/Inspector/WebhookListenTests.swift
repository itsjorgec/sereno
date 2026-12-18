@testable import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

// The Webhook trigger's test listener in the inspector (D-180, ADR 0046): the model over a fake runtime stream, and
// every string the section shows.

/// A runtime stand-in: records calls and hands out one stream per session that the test feeds.
private actor FakeListenService: WebhookListenService {
    var started: [Action] = []
    var updated: [Action] = []
    var extended = 0
    var stopped: [UUID] = []
    var nextState: WebhookListenSession.State = .listening(watching: false)
    private var continuations: [UUID: AsyncStream<WebhookCaptureUpdate>.Continuation] = [:]
    private var sessions: [UUID: WebhookListenSession] = [:]
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    func setNextState(_ state: WebhookListenSession.State) {
        nextState = state
    }

    func startWebhookListening(flowID: FlowID, action: Action, flowSlug _: Slug) async -> WebhookListenSession {
        started.append(action)
        let session = WebhookListenSession(
            id: UUID(), flowID: flowID, actionID: action.id, path: action.config["path"]?.stringValue ?? "",
            methods: [.post], credentialName: "unifi_webhook_secret", secretIsGenerated: false,
            startedAt: base, expiresAt: base.addingTimeInterval(600), bindsLoopbackOnly: true, state: nextState
        )
        sessions[session.id] = session
        return session
    }

    func updateWebhookListening(session: WebhookListenSession.ID, action: Action) async -> WebhookListenSession? {
        updated.append(action)
        guard var current = sessions[session] else { return nil }
        current.path = action.config["path"]?.stringValue ?? ""
        return commit(current)
    }

    func extendWebhookListening(session: WebhookListenSession.ID) async -> WebhookListenSession? {
        extended += 1
        guard var current = sessions[session] else { return nil }
        current.expiresAt = current.expiresAt.addingTimeInterval(600)
        return commit(current)
    }

    /// As `WebhookTestListener.commit` does: every change is also published on the session's stream, after whatever
    /// the stream already holds, so a stale state buffered before the change (the stream's first snapshot) is
    /// always followed by the current one, whichever order the model sees the direct answer and the stream in.
    private func commit(_ session: WebhookListenSession) -> WebhookListenSession {
        sessions[session.id] = session
        continuations[session.id]?.yield(.session(session))
        return session
    }

    func stopWebhookListening(session: WebhookListenSession.ID) async {
        stopped.append(session)
        if var current = sessions[session] {
            current.state = .stopped(.byUser)
            continuations[session]?.yield(.session(current))
        }
        continuations[session]?.finish()
    }

    func webhookCaptures(session: WebhookListenSession.ID) async -> AsyncStream<WebhookCaptureUpdate> {
        let (stream, continuation) = AsyncStream<WebhookCaptureUpdate>.makeStream()
        continuations[session] = continuation
        if let current = sessions[session] {
            continuation.yield(.session(current))
        }
        return stream
    }

    func loadWebhookConfiguration() async -> WebhookServerConfiguration {
        var configuration = WebhookServerConfiguration()
        configuration.port = 8642
        return configuration
    }

    func send(_ update: WebhookCaptureUpdate, to session: UUID) {
        continuations[session]?.yield(update)
    }

    func expire(_ session: UUID) {
        guard var current = sessions[session] else { return }
        current.state = .stopped(.expired)
        continuations[session]?.yield(.session(current))
        continuations[session]?.finish()
    }
}

@MainActor
private func waitUntil(_ what: String, _ condition: @MainActor () async -> Bool) async throws {
    try await UITest.waitUntil(what) { await condition() }
}

private let trigger = Action(
    slug: "alarm", type: .webhook, name: "Alarm",
    config: ["path": "unifi-alarm", "methods": ["POST"], "secret": "unifi_webhook_secret"]
)

private func flow(with action: Action = trigger) -> Flow {
    let next = Action(slug: "notify", type: .notify, name: "Notify", config: ["title": "x"])
    return Flow(
        slug: "alarms", name: "Alarms", actions: [action, next],
        edges: [Edge(from: action.slug, port: .default, to: next.slug)]
    )
}

private func capture(
    _ verdict: WebhookCaptureVerdict, status: Int = 200, method: String = "POST", body: JSONValue = ["kind": "alarm"],
    headers: [String: String] = ["content-type": "application/json"], query: [String: String] = [:],
    size: Int = 1131, at seconds: TimeInterval = 0
) -> WebhookCapture {
    let received = Date(timeIntervalSince1970: 1_800_000_000 + seconds)
    let event: JSONValue? = verdict.reachedEvent
        ? [
            "method": .string(method),
            "path": "/hooks/unifi-alarm",
            "headers": .object(headers.mapValues(JSONValue.string)),
            "query": .object(query.mapValues(JSONValue.string)),
            "body": body,
            "received_at": "2027-01-15T08:00:00Z",
        ]
        : nil
    return WebhookCapture(
        id: UUID(), receivedAt: received, method: method, path: "/hooks/unifi-alarm", remoteAddress: "192.168.1.1",
        isLoopback: false, bodySize: size, status: status, verdict: verdict, headers: headers, query: query,
        body: body, event: event
    )
}

@MainActor
private func listening(_ service: FakeListenService) async throws -> WebhookListenModel {
    let model = WebhookListenModel(service: service, updateDelay: .zero, tick: nil)
    await model.listen(flowID: flow().id, action: trigger, flowSlug: "alarms")
    #expect(model.isListening)
    return model
}

@Suite("Webhook listen model")
@MainActor
struct WebhookListenModelTests {
    @Test("captures from the stream show newest first, the first one selected, and the canvas footer counts them")
    func capturesArrive() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        let id = try #require(model.session?.id)
        let first = capture(.captured, at: 0)
        let second = capture(.wrongSecret, status: 401, at: 5)
        await service.send(.capture(first), to: id)
        await service.send(.capture(second), to: id)
        await service.send(.otherPaths(WebhookOtherPaths(count: 2, lastPath: "/hooks/x", lastAt: Date())), to: id)
        try await waitUntil("two captures") { model.captures.count == 2 && model.otherPaths != nil }
        #expect(model.captures.map(\.id) == [second.id, first.id])
        #expect(model.selectedID == first.id)
        #expect(model.requestCount == 2)
        #expect(model.lastArrival?.id == second.id)
        #expect(model.port == 8642)
        #expect(model.canvasFooters[trigger.slug]?.hasSuffix("2 requests") == true)
        // A replayed capture is not counted twice.
        model.handle(.capture(first))
        #expect(model.captures.count == 2)
    }

    @Test("the list keeps the newest twenty; the count goes on")
    func rollingCap() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        for index in 0 ..< 25 {
            model.handle(.capture(capture(.captured, at: TimeInterval(index))))
        }
        #expect(model.captures.count == WebhookListenModel.maxCaptures)
        #expect(model.requestCount == 25)
        #expect(model.selected != nil)
    }

    @Test("a session that times out keeps its list; the footer goes")
    func expiredKeepsList() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        let id = try #require(model.session?.id)
        await service.send(.capture(capture(.captured)), to: id)
        try await waitUntil("a capture") { model.captures.count == 1 }
        await service.expire(id)
        try await waitUntil("stopped") { !model.isListening }
        #expect(model.session?.state == .stopped(.expired))
        #expect(model.captures.count == 1)
        #expect(model.canvasFooters.isEmpty)
    }

    @Test("Stop tells the runtime and keeps the list; Clear empties it; Listen again clears and re-arms")
    func stopClearListenAgain() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        let id = try #require(model.session?.id)
        model.handle(.capture(capture(.captured)))
        await model.stop()
        #expect(await service.stopped == [id])
        #expect(model.session?.state == .stopped(.byUser))
        #expect(model.captures.count == 1)
        model.clear()
        #expect(model.session == nil)
        #expect(model.captures.isEmpty)
        model.handle(.capture(capture(.captured)))
        try await model.listen(flowID: flow().id, action: trigger, flowSlug: #require(Slug(rawValue: "alarms")))
        #expect(model.captures.isEmpty)
        #expect(await service.started.count == 2)
    }

    @Test("a refused Listen subscribes to nothing")
    func refused() async throws {
        let service = FakeListenService()
        await service.setNextState(.refused(.pathTaken(path: "x", flowID: FlowID(), flowName: "Porch")))
        let model = WebhookListenModel(service: service, updateDelay: .zero, tick: nil)
        try await model.listen(flowID: flow().id, action: trigger, flowSlug: #require(Slug(rawValue: "alarms")))
        #expect(!model.isListening)
        if case .refused = model.session?.state {} else {
            Issue.record("expected a refusal")
        }
        #expect(model.canvasFooters.isEmpty)
    }

    @Test("an edit of Path re-arms the session with the new config; other edits do not")
    func updateOnConfigEdit() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        var edited = flow()
        edited.actions[1].name = "Notify me"
        model.flowChanged(edited)
        edited.actions[0].config["path"] = "unifi"
        model.flowChanged(edited)
        try await waitUntil("an update") { await service.updated.count == 1 }
        #expect(await service.updated.first?.config["path"] == "unifi")
        try await waitUntil("new path") { model.session?.path == "unifi" }
        model.flowChanged(edited)
        try await Task.sleep(for: .milliseconds(20))
        #expect(await service.updated.count == 1)
    }

    @Test("deleting the trigger stops its session")
    func triggerDeleted() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        var edited = flow()
        edited.actions.removeFirst()
        edited.edges = []
        model.flowChanged(edited)
        try await waitUntil("stopped") { await service.stopped.count == 1 }
        try await waitUntil("released") { model.session == nil }
    }

    @Test("closing the Flow stops the session and drops the chosen sample")
    func closeStops() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        let item = capture(.captured)
        model.handle(.capture(item))
        model.useAsSample(item, trigger: trigger)
        #expect(model.chosenSample != nil)
        await model.close()
        #expect(await service.stopped.count == 1)
        #expect(model.session == nil)
        #expect(model.captures.isEmpty)
        #expect(model.chosenSample == nil)
    }

    @Test("Listen 10 more minutes takes the runtime's new deadline")
    func extend() async throws {
        let service = FakeListenService()
        let model = try await listening(service)
        let before = try #require(model.session?.expiresAt)
        await model.extend()
        #expect(model.session?.expiresAt == before.addingTimeInterval(600))
    }

    @Test("↑ ↓ move the selection within the list")
    func moveSelection() async throws {
        let model = try await listening(FakeListenService())
        let items = (0 ..< 3).map { capture(.captured, at: TimeInterval($0)) }
        for item in items {
            model.handle(.capture(item))
        }
        #expect(model.selectedID == items[0].id)
        model.moveSelection(by: -1)
        #expect(model.selectedID == items[1].id)
        model.moveSelection(by: -5)
        #expect(model.selectedID == items[2].id)
        model.moveSelection(by: 1)
        #expect(model.selectedID == items[1].id)
    }
}

@Suite("Webhook listen sample event")
@MainActor
struct WebhookListenSampleTests {
    @Test("Use as sample event puts the masked event under the trigger's slug; Use last run returns to the run")
    func useAsSample() throws {
        let model = WebhookListenModel(service: nil, tick: nil)
        let item = capture(.captured)
        let toast = try model.useAsSample(item, trigger: trigger, time: WebhookListenTimeStyle(
            locale: Locale(identifier: "en_US_POSIX"), timeZone: #require(TimeZone(identifier: "UTC"))
        ))
        #expect(toast?.hasPrefix("Sample event set from the ") == true)
        let sample = try #require(model.chosenSample)
        #expect(sample.slug == trigger.slug)
        #expect(sample.event == item.event)

        let data = InspectorData()
        data.apply(InspectorSamples(
            samples: ["alarm": ["old": true], "flow": ["name": "Alarms"]],
            inputs: [:],
            run: nil
        ))
        data.setTestSample(sample)
        #expect(data.samples["alarm"] == item.event)
        #expect(data.samples["flow"] == ["name": "Alarms"])
        data.setTestSample(nil)
        #expect(data.samples["alarm"] == ["old": true])

        model.useLastRun()
        #expect(model.chosenSample == nil)
    }

    @Test("a rename of the trigger moves the sample to the new slug")
    func followsRename() throws {
        let model = WebhookListenModel(service: nil, tick: nil)
        model.useAsSample(capture(.captured), trigger: trigger)
        var renamed = flow()
        renamed.actions[0].slug = try #require(Slug(rawValue: "unifi"))
        model.flowChanged(renamed)
        #expect(model.chosenSample?.slug.rawValue == "unifi")
    }

    @Test("a refused request with a JSON body builds the event around it, without the secret")
    func bodyAsSample() throws {
        let item = capture(
            .wrongSecret, status: 401,
            headers: ["content-type": "application/json", "x-sereno-secret": "•••"], query: ["secret": "•••", "a": "1"]
        )
        #expect(WebhookListenText.useTitle(item) == "Use body as sample event")
        let event = try #require(WebhookListenModel.sampleEvent(for: item, path: "unifi-alarm"))
        #expect(event["body"] == ["kind": "alarm"])
        #expect(event["path"] == "/hooks/unifi-alarm")
        #expect(event["headers"]?["x-sereno-secret"] == nil)
        #expect(event["query"] == ["a": "1"])
        #expect(WebhookListenText.useTitle(capture(.wrongMethod(allowed: [.post]), status: 405, body: "")) == nil)
        #expect(WebhookListenText.useTitle(capture(.captured)) == "Use as sample event")
        #expect(WebhookListenModel.sampleEvent(for: capture(.noSecret, status: 401, body: "plain"), path: nil) == nil)
    }

    @Test("Test this action on the step after the trigger uses the chosen sample as its input")
    func actionInput() {
        let document = EditorDocument(flow: flow(), runtime: nil, autosaveDelay: nil)
        let next = document.flow.actions[1]
        #expect(AppModel.testSampleInput(for: next, in: document) == nil)
        let item = capture(.captured)
        document.webhookListen.useAsSample(item, trigger: document.flow.actions[0])
        #expect(AppModel.testSampleInput(for: next, in: document) == item.event)
        #expect(AppModel.testSampleInput(for: document.flow.actions[0], in: document) == nil)
    }
}

@Suite("Webhook listen text")
struct WebhookListenTextTests {
    private let time = WebhookListenTimeStyle(
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt
    )

    @Test("every verdict has its word and colour (D-180)")
    func words() {
        struct Row {
            var verdict: WebhookCaptureVerdict
            var word: String
            var tone: WebhookListenTone
        }
        let expected: [Row] = [
            Row(verdict: .captured, word: "Captured", tone: .success),
            Row(verdict: .ran(runID: nil), word: "Ran", tone: .accent),
            Row(verdict: .runFailed(runID: nil), word: "Run failed", tone: .danger),
            Row(verdict: .noSecret, word: "No secret", tone: .danger),
            Row(verdict: .wrongSecret, word: "Wrong secret", tone: .danger),
            Row(verdict: .wrongMethod(allowed: [.post]), word: "Wrong method", tone: .danger),
            Row(verdict: .invalidJSON, word: "Not JSON", tone: .danger),
            Row(verdict: .tooLarge, word: "Too large", tone: .danger),
            Row(verdict: .headersTooLarge, word: "Headers too large", tone: .danger),
            Row(verdict: .malformed, word: "Malformed", tone: .danger),
            Row(verdict: .rateLimited, word: "Rate limited", tone: .warning),
            Row(verdict: .secretStoreFailed, word: "Secret unreadable", tone: .danger),
        ]
        for row in expected {
            #expect(WebhookListenText.word(row.verdict) == row.word)
            #expect(WebhookListenText.tone(row.verdict) == row.tone)
        }
    }

    @Test("verdict lines name the answer and the true reason; a 401 never says “empty body”")
    func verdictLines() {
        let name = "unifi_webhook_secret"
        func line(_ item: WebhookCapture) -> String {
            WebhookListenText.verdictLine(item, credential: name)
        }
        #expect(line(capture(.captured)) == "Answered 200. The secret and method match. Nothing ran: the Flow is off.")
        #expect(line(capture(.ran(runID: nil), status: 202)) == "Answered 202. The Flow ran.")
        #expect(line(capture(.runFailed(runID: nil), status: 500)).hasPrefix("Answered 500."))
        let wrongHeader = capture(.wrongSecret, status: 401, headers: ["x-sereno-secret": "•••"])
        #expect(line(wrongHeader) == "Answered 401. The X-Sereno-Secret header doesn\u{2019}t match \(name). "
            + "The sender sees the same answer as for a path that doesn\u{2019}t exist.")
        let wrongQuery = capture(.wrongSecret, status: 401, headers: [:], query: ["secret": "•••"])
        #expect(line(wrongQuery).contains("The ?secret= value doesn\u{2019}t match \(name)."))
        #expect(line(capture(.noSecret, status: 401))
            == "Answered 401. No secret was sent: no X-Sereno-Secret header and no ?secret=.")
        #expect(line(capture(.wrongMethod(allowed: [.post]), status: 405, method: "GET"))
            == "Answered 405. This trigger accepts POST only; add GET to Methods to accept it.")
        #expect(line(capture(.wrongMethod(allowed: [.post, .put]), status: 405, method: "GET"))
            .contains("accepts POST and PUT only"))
        #expect(line(capture(.invalidJSON, status: 400))
            == "Answered 400. The body says application/json but isn\u{2019}t valid JSON.")
        #expect(line(capture(.tooLarge, status: 413)) ==
            "Answered 413. The body is over 1 MB; Sereno didn\u{2019}t read it.")
        #expect(line(capture(.headersTooLarge, status: 431)).hasPrefix("Answered 431."))
        #expect(line(capture(.malformed, status: 400)).hasPrefix("Answered 400."))
        #expect(line(capture(.malformed, status: 501)).contains("Transfer-Encoding"))
        #expect(line(capture(.rateLimited, status: 429))
            == "Answered 429. More than 60 requests in a minute from this address.")
        #expect(line(capture(.secretStoreFailed, status: 500)).contains(name))
        for verdict: WebhookCaptureVerdict in [.noSecret, .wrongSecret] {
            #expect(!line(capture(verdict, status: 401)).contains("empty"))
        }
    }

    @Test("stop and refusal lines (D-180)")
    func stopLines() {
        #expect(WebhookListenText.stopped(.expired, count: 4) == (
            "Stopped after 10 minutes \u{00B7} 4 requests",
            false
        ))
        #expect(WebhookListenText.stopped(.byUser, count: 1) == ("Stopped \u{00B7} 1 request", false))
        #expect(WebhookListenText.stopped(.flowDeleted, count: 0) == ("Stopped \u{00B7} 0 requests", false))
        #expect(WebhookListenText.stopped(.runtimeStopped, count: 2).isWarning)
        let taken = WebhookListenProblem.pathTaken(path: "unifi-alarm", flowID: FlowID(), flowName: "Porch")
        #expect(WebhookListenText.stopped(.problem(taken), count: 3)
            == ("Stopped: \u{201C}Porch\u{201D} was turned on and uses /hooks/unifi-alarm.", true))
        #expect(WebhookListenText.refusal(taken)
            == "\u{201C}Porch\u{201D} uses /hooks/unifi-alarm. Change this Path or turn that Flow off.")
        #expect(WebhookListenText.openFlow("Porch") == "Open \u{201C}Porch\u{201D} \u{203A}")
        for problem: WebhookListenProblem in [.notRunning, .invalidConfig([]), .secretStoreFailed(credential: "s")] {
            #expect(!WebhookListenText.refusal(problem).isEmpty)
            #expect(WebhookListenText.stopped(.problem(problem), count: 0).isWarning)
        }
    }

    @Test("help, countdown, extend window and canvas footer")
    func listeningWords() {
        #expect(WebhookListenText.help(flowEnabled: false) == "Send a test from your device and see what arrives. "
            + "Nothing runs and nothing is saved. Stops after 10 minutes.")
        #expect(!WebhookListenText.help(flowEnabled: true).contains("Nothing runs"))
        let now = Date(timeIntervalSince1970: 0)
        #expect(WebhookListenText
            .listening(until: now.addingTimeInterval(588), now: now) == "Listening \u{00B7} 9:48 left")
        #expect(WebhookListenText.countdown(until: now, now: now.addingTimeInterval(5)) == "0:00 left")
        #expect(!WebhookListenText.showsExtend(until: now.addingTimeInterval(61), now: now))
        #expect(WebhookListenText.showsExtend(until: now.addingTimeInterval(60), now: now))
        #expect(WebhookListenText.canvasFooter(until: now.addingTimeInterval(390), now: now, count: 4)
            == "Listening \u{00B7} 6 min left \u{00B7} 4 requests")
        #expect(WebhookListenText.url(port: 8642, loopbackOnly: true, path: "a", lanHost: "mac.local")
            == "http://127.0.0.1:8642/hooks/a")
        #expect(WebhookListenText.url(port: 8642, loopbackOnly: false, path: "a", lanHost: "mac.local")
            == "http://mac.local:8642/hooks/a")
        #expect(WebhookListenText.secretLine("s")
            == "Send the secret s as the X-Sereno-Secret header, or add ?secret= to the address.")
        #expect(WebhookListenText.secretLine(nil) == nil)
    }

    @Test("sizes, times, other paths, announcement and body notes")
    func detailWords() {
        #expect(WebhookListenText.size(0) == "0 B")
        #expect(WebhookListenText.size(1131) == "1.1 KB")
        #expect(WebhookListenText.size(2_500_000) == "2.4 MB")
        let item = capture(.captured)
        let meta = WebhookListenText.meta(item, now: item.receivedAt, time: time)
        #expect(meta.hasPrefix("From 192.168.1.1 \u{00B7} 1.1 KB \u{00B7} today at "))
        let other = WebhookOtherPaths(count: 2, lastPath: "/hooks/unifi_alarm", lastAt: item.receivedAt)
        #expect(WebhookListenText.otherPaths(other, time: time)
            .hasPrefix("Also 2 requests to /hooks/unifi_alarm, which nothing uses (last at "))
        #expect(WebhookListenText.announcement(item) == "POST request, answered 200, Captured")
        #expect(WebhookListenText.bodyNote(capture(.captured, body: "", size: 0)) == "No body.")
        #expect(WebhookListenText
            .bodyNote(capture(.captured, body: "", size: 2048)) == "Binary body, 2.0 KB, not shown")
        #expect(WebhookListenText.bodyNote(capture(.tooLarge, status: 413, body: "", size: 2_000_000))
            == "Body not read: over 1 MB.")
        #expect(WebhookListenText.bodyNote(item) == nil)
        #expect(WebhookListenText.sampleNote(item.receivedAt, time: time).hasPrefix("From a test request at "))
    }

    @Test("masked values carry their note; the secret says whether it matched")
    func maskNotes() {
        func note(_ name: String, _ value: String, _ verdict: WebhookCaptureVerdict) -> String? {
            WebhookListenText.maskNote(name: name, value: value, verdict: verdict, credential: "s")
        }
        #expect(note("content-type", "application/json", .captured) == nil)
        #expect(note("authorization", "Bearer •••", .captured) == "masked")
        #expect(note("x-sereno-secret", "•••", .captured) == "masked \u{00B7} matches s")
        #expect(note("x-sereno-secret", "•••", .wrongMethod(allowed: [.post])) == "masked \u{00B7} matches s")
        #expect(note("x-sereno-secret", "•••", .wrongSecret) == "masked \u{00B7} does not match")
        #expect(note("secret", "•••", .wrongSecret) == "masked \u{00B7} does not match")
        #expect(note("x-sereno-secret", "•••", .rateLimited) == "masked")
    }
}

@Suite("Webhook listen canvas footer")
struct WebhookListenCanvasTests {
    @Test("the listening trigger's footer is drawn in accent, after a note")
    func footer() {
        var source = flow()
        source.actions[0].notes = "UniFi"
        let names = CanvasDeviceNames.notLoaded.with(listenFooters: [trigger.slug: "Listening \u{00B7} 6 min left"])
        let scene = CanvasScene(flow: source, devices: names)
        let node = scene.nodes.first { $0.slug == trigger.slug }
        #expect(node?.footer == "Listening \u{00B7} 6 min left \u{00B7} UniFi")
        #expect(node?.isListening == true)
        #expect(scene.nodes.first { $0.slug != trigger.slug }?.isListening == false)
        #expect(CanvasScene(flow: source).nodes.first?.footer == "UniFi")
    }
}

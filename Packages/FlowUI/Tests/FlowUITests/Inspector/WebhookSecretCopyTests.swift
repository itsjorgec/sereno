@testable import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

// Copy and Rotate of a Webhook trigger's generated secret (ADR 0047, D-181 as amended 2026-12-17): Touch ID on every
// press, nothing on a refusal, only for a generated secret, the clipboard written local-only for two minutes with
// the concealed markers and cleared only while it still holds our item, and a rotation re-arms the listener.

private actor FakeSecretService: WebhookSecretService {
    var copies = 0
    var rotations = 0
    var failure: WebhookSecretError?
    private var value = "first-value"

    func fail(with error: WebhookSecretError?) {
        failure = error
    }

    func copyWebhookSecret(
        flowID _: FlowID, action _: Action, flowSlug _: Slug
    ) async throws(WebhookSecretError) -> WebhookSecretValue {
        if let failure {
            throw failure
        }
        copies += 1
        return WebhookSecretValue(value)
    }

    func rotateWebhookSecret(
        flowID _: FlowID, action _: Action, flowSlug _: Slug
    ) async throws(WebhookSecretError) -> WebhookSecretValue {
        if let failure {
            throw failure
        }
        rotations += 1
        value = "rotated-\(rotations)"
        return WebhookSecretValue(value)
    }
}

/// Records each write; `changeCount` moves on every write and clear, and `userCopied()` stands for another app.
@MainActor
private final class RecordingPasteboard: SecretPasteboard {
    private(set) var changeCount = 0
    private(set) var text: String?
    private(set) var writes: [SecretPasteboardOptions] = []
    private(set) var clears = 0

    func writeSecret(_ text: String, options: SecretPasteboardOptions) {
        self.text = text
        writes.append(options)
        changeCount += 1
    }

    func clear() {
        text = nil
        clears += 1
        changeCount += 1
    }

    func userCopied(_ other: String) {
        text = other
        changeCount += 1
    }
}

/// A sleep the test releases by hand, so the two-minute clear runs when the test says.
private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    func wait() async {
        if opened {
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters = []
    }
}

/// A listener stand-in: one listening session; records re-arms.
private actor FakeListenService: WebhookListenService {
    var updates: [Action] = []
    private var session: WebhookListenSession?

    func startWebhookListening(flowID: FlowID, action: Action, flowSlug _: Slug) async -> WebhookListenSession {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let started = WebhookListenSession(
            id: UUID(), flowID: flowID, actionID: action.id, path: action.config["path"]?.stringValue ?? "",
            methods: [.post], credentialName: "webhook.alarms.alarm", secretIsGenerated: true, startedAt: now,
            expiresAt: now.addingTimeInterval(600), bindsLoopbackOnly: true, state: .listening(watching: false)
        )
        session = started
        return started
    }

    func updateWebhookListening(session id: WebhookListenSession.ID, action: Action) async -> WebhookListenSession? {
        updates.append(action)
        return session?.id == id ? session : nil
    }

    func extendWebhookListening(session _: WebhookListenSession.ID) async -> WebhookListenSession? {
        session
    }

    func stopWebhookListening(session _: WebhookListenSession.ID) async {}

    func webhookCaptures(session _: WebhookListenSession.ID) async -> AsyncStream<WebhookCaptureUpdate> {
        AsyncStream { _ in }
    }

    func loadWebhookConfiguration() async -> WebhookServerConfiguration {
        WebhookServerConfiguration()
    }
}

private let generated = Action(slug: "alarm", type: .webhook, name: "Alarm", config: ["path": "unifi-alarm"])
private let named = Action(
    slug: "alarm", type: .webhook, name: "Alarm", config: ["path": "unifi-alarm", "secret": "unifi"]
)

private func flow(_ action: Action = generated) -> Flow {
    Flow(slug: "alarms", name: "Alarms", actions: [action])
}

@MainActor
private struct Harness {
    let service = FakeSecretService()
    let pasteboard = RecordingPasteboard()
    let gate = Gate()
    let clipboard: SecretClipboard
    let model: WebhookSecretModel
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    final class Log {
        var reasons: [String] = []
        var messages: [String] = []
    }

    let log = Log()

    init(authenticates: Bool = true) {
        let gate = gate
        let now = now
        clipboard = SecretClipboard(pasteboard: pasteboard, now: { now }, sleep: { _ in await gate.wait() })
        let log = log
        model = WebhookSecretModel(
            service: service,
            authenticate: { reason in
                log.reasons.append(reason)
                return authenticates
            },
            clipboard: clipboard,
            announce: { log.messages.append($0) }
        )
    }
}

@MainActor
@Suite("Webhook secret Copy and Rotate (ADR 0047)")
struct WebhookSecretCopyTests {
    @Test("Copy asks for Touch ID every press, then writes the value local-only for two minutes, concealed")
    func copyAsksEveryTime() async {
        let harness = Harness()
        #expect(await harness.model.copy(flow: flow(), action: generated) == .copied)
        #expect(await harness.model.copy(flow: flow(), action: generated) == .copied)
        #expect(harness.log.reasons == Array(repeating: "copy the webhook secret for /hooks/unifi-alarm", count: 2))
        #expect(harness.pasteboard.text == "first-value")
        #expect(harness.pasteboard.writes.last == SecretPasteboardOptions(
            localOnly: true, expiresAt: harness.now.addingTimeInterval(120),
            markerTypes: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
        ))
        #expect(harness.log.messages.last == "Secret copied. Clears from the clipboard in 2 minutes.")
        #expect(await harness.service.copies == 2)
    }

    @Test("A cancelled or failed Touch ID copies nothing, reads nothing and says nothing")
    func refusedCopiesNothing() async {
        let harness = Harness(authenticates: false)
        #expect(await harness.model.copy(flow: flow(), action: generated) == .notAuthenticated)
        #expect(harness.pasteboard.writes.isEmpty)
        #expect(harness.log.messages.isEmpty)
        #expect(await harness.service.copies == 0)
        harness.model.requestRotate(generated)
        #expect(await harness.model.rotate(flow: flow(), action: generated, listen: nil) == .notAuthenticated)
        #expect(await harness.service.rotations == 0)
        #expect(harness.pasteboard.writes.isEmpty)
    }

    @Test("Copy and Rotate are offered only for a generated secret")
    func onlyForGenerated() async {
        #expect(WebhookSecretModel.offersCopy(for: generated))
        #expect(!WebhookSecretModel.offersCopy(for: named))
        let notify = Action(slug: "n", type: .notify, name: "N", config: [:])
        #expect(!WebhookSecretModel.offersCopy(for: notify))
        let harness = Harness()
        #expect(await harness.model.copy(flow: flow(named), action: named) == .notGenerated)
        harness.model.requestRotate(named)
        #expect(harness.model.rotatePendingFor == nil)
        #expect(await harness.model.rotate(flow: flow(named), action: named, listen: nil) == .notGenerated)
        #expect(harness.log.reasons.isEmpty)
        #expect(harness.pasteboard.writes.isEmpty)
    }

    @Test("The clipboard is cleared after two minutes only while it still holds our item")
    func clearsOnlyOurItem() async {
        let harness = Harness()
        harness.clipboard.copy("value")
        await harness.gate.open()
        await harness.clipboard.waitForClear()
        #expect(harness.pasteboard.clears == 1)
        #expect(harness.pasteboard.text == nil)

        let other = Harness()
        other.clipboard.copy("value")
        other.pasteboard.userCopied("the user's own text")
        await other.gate.open()
        await other.clipboard.waitForClear()
        #expect(other.pasteboard.clears == 0)
        #expect(other.pasteboard.text == "the user's own text")
    }

    @Test("Rotate: confirm, Touch ID, a new value copied, and the open listener session re-armed with its list")
    func rotateRearmsTheListener() async throws {
        let harness = Harness()
        let listenService = FakeListenService()
        let listen = WebhookListenModel(service: listenService, updateDelay: .zero, tick: nil)
        let current = flow()
        await listen.listen(flowID: current.id, action: generated, flowSlug: current.slug)
        let session = try #require(listen.session)
        harness.model.requestRotate(generated)
        #expect(harness.model.rotatePendingFor == generated.id)
        #expect(await harness.model.rotate(flow: current, action: generated, listen: listen) == .rotated)
        #expect(harness.model.rotatePendingFor == nil)
        #expect(harness.log.reasons == ["rotate the webhook secret for /hooks/unifi-alarm"])
        #expect(harness.pasteboard.text == "rotated-1")
        #expect(harness.pasteboard.writes.last?.localOnly == true)
        #expect(harness.log.messages.last == "New secret copied. The old one no longer works.")
        #expect(await listenService.updates.map(\.id) == [generated.id])
        #expect(listen.session?.id == session.id)
        #expect(listen.isListening)
    }

    @Test("A runtime failure copies nothing and says so")
    func failureCopiesNothing() async {
        let harness = Harness()
        await harness.service.fail(with: .storeFailed)
        #expect(await harness.model.copy(flow: flow(), action: generated) == .failed)
        #expect(harness.log.messages == ["Couldn't read the secret. Nothing was copied."])
        #expect(await harness.model.rotate(flow: flow(), action: generated, listen: nil) == .failed)
        #expect(harness.log.messages.last == "Couldn't rotate the secret. The old one still works.")
        #expect(harness.pasteboard.writes.isEmpty)
    }

    @Test("Words: the reasons, the rotate dialog and the listener's generated-secret line")
    func words() {
        #expect(WebhookSecretText.rotateTitle(path: "unifi-alarm") == "Rotate the secret for /hooks/unifi-alarm?")
        #expect(WebhookListenText.secretLine("webhook.alarms.alarm", generated: true)
            == "Copy the secret above and send it as the X-Sereno-Secret header, or add ?secret= to the address.")
        #expect(!WebhookListenText.generatedSecretLine.contains("never shows"))
    }

    @Test("No FlowUI source logs or shows the value: the row draws only the mask (source scan)")
    func nothingShowsTheValue() throws {
        var sources = URL(filePath: #filePath)
        for _ in 0 ..< 4 {
            sources.deleteLastPathComponent()
        }
        sources = sources.appending(path: "Sources/FlowUI")
        let files = [
            "Inspector/WebhookSecretModel.swift",
            "Inspector/WebhookSecretRow.swift",
            "Controls/SecretClipboard.swift",
        ]
        for file in files {
            let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            #expect(!text.contains("Logger"), "\(file)")
            #expect(!text.contains("print("), "\(file)")
        }
        let row = try String(contentsOf: sources.appending(path: "Inspector/WebhookSecretRow.swift"), encoding: .utf8)
        #expect(!row.contains("plaintext"))
    }
}

@MainActor
@Suite("Owner authentication on every press (ADR 0047)")
struct AuthenticateOwnerEveryTimeTests {
    @Test("Asks even with the Touch ID setting off; refuses without asking when the Mac cannot ask")
    func asksEveryTime() async throws {
        let stub = StubHostServices()
        let app = try AppModel(
            runtime: UITest.runtime(), services: stub, defaults: UITest.defaults(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        stub.status.sensitiveConfirmation = .off
        #expect(await app.confirmSensitive("x"))
        #expect(stub.reasons.isEmpty)
        #expect(await app.authenticateOwnerEveryTime("copy the webhook secret for /hooks/a"))
        stub.answer = false
        #expect(await !app.authenticateOwnerEveryTime("copy the webhook secret for /hooks/a"))
        #expect(stub.ownerReasons.count == 2)
        stub.status.sensitiveConfirmation = .unavailable
        stub.answer = true
        #expect(await !app.authenticateOwnerEveryTime("copy the webhook secret for /hooks/a"))
        #expect(stub.ownerReasons.count == 2)
    }
}

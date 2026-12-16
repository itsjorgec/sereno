// WebhookListenService — what the Webhook trigger's "Test requests" section needs of the runtime (ADR 0046 §1,
// ADR 0027 §3): `AppRuntime` in the app, a fake in tests. FlowUI reaches the listener through this seam only.

import FlowEngine
import FlowServices

protocol WebhookListenService: AnyObject, Sendable {
    func startWebhookListening(flowID: FlowID, action: Action, flowSlug: Slug) async -> WebhookListenSession
    func updateWebhookListening(session: WebhookListenSession.ID, action: Action) async -> WebhookListenSession?
    func extendWebhookListening(session: WebhookListenSession.ID) async -> WebhookListenSession?
    func stopWebhookListening(session: WebhookListenSession.ID) async
    func webhookCaptures(session: WebhookListenSession.ID) async -> AsyncStream<WebhookCaptureUpdate>
    /// The port the webhook server listens on, for the address the section shows.
    func loadWebhookConfiguration() async -> WebhookServerConfiguration
}

extension AppRuntime: WebhookListenService {}

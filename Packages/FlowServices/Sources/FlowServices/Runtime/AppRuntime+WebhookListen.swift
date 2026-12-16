// AppRuntime+WebhookListen — the runtime seam of the Webhook test listener (ADR 0046 §1, ADR 0027 §3): the inspector's
// Listen, edits while listening, "Listen 10 more minutes", Stop, and the stream of captures. Nothing here is stored.

import FlowEngine
import FlowStore
import Foundation

public extension AppRuntime {
    /// Starts listening on the Webhook trigger `action` as the open document holds it (saved or not). A Flow that is
    /// off or unsaved gets a test route (a request that passes is `200 {"captured": true}` and runs nothing); an
    /// enabled Flow whose trigger owns the path is only watched, and each request runs it (ADR 0046 §2, §3). The
    /// session is ``WebhookListenSession/State/refused(_:)`` when nothing was armed: the runtime is stopped, the
    /// config does not decode, another Flow owns the path, or the generated secret could not be made.
    func startWebhookListening(flowID: FlowID, action: Action, flowSlug: Slug) async -> WebhookListenSession {
        guard let system else {
            let now = await clock.now
            return WebhookListenSession(
                id: UUID(),
                flowID: flowID,
                actionID: action.id,
                path: action.config["path"]?.stringValue ?? "",
                methods: [],
                credentialName: nil,
                secretIsGenerated: action.config["secret"]?.stringValue == nil,
                startedAt: now,
                expiresAt: now,
                bindsLoopbackOnly: true,
                state: .refused(.notRunning)
            )
        }
        let scope = await listenCredentialScope(flowID: flowID, action: action, flowSlug: flowSlug, in: system)
        return await system.webhookListener.start(
            flowID: flowID, action: action, flowSlug: flowSlug, credentialScope: scope
        )
    }

    /// Re-arms `session` after an edit of the trigger's Path, Methods or Secret, keeping its captures; a Path another
    /// Flow owns (or a config that no longer decodes) stops it with that problem (ADR 0046 §3). `nil` when the session
    /// is not running.
    func updateWebhookListening(session: WebhookListenSession.ID, action: Action) async -> WebhookListenSession? {
        guard let system, let current = await system.webhookListener.snapshot(session)?.session else { return nil }
        let flowSlug = await (try? system.flows.flow(id: current.flowID))?.slug
        let scope = await listenCredentialScope(
            flowID: current.flowID, action: action, flowSlug: flowSlug, in: system
        )
        return await system.webhookListener.update(session, action: action, credentialScope: scope)
    }

    /// "Listen 10 more minutes": the session's clock restarts from now. `nil` when the session is not running.
    func extendWebhookListening(session: WebhookListenSession.ID) async -> WebhookListenSession? {
        await system?.webhookListener.extend(session)
    }

    /// Stops `session` (Stop, the Flow closed, the trigger deleted); its captures are released here.
    func stopWebhookListening(session: WebhookListenSession.ID) async {
        await system?.webhookListener.stop(session, reason: .byUser)
    }

    /// The session's updates: its state, the other-paths line and the captures held (oldest first), then each change
    /// as it happens. The stream ends when the session stops (after a final ``WebhookCaptureUpdate/session(_:)``),
    /// at once for an unknown session or a stopped runtime.
    func webhookCaptures(session: WebhookListenSession.ID) async -> AsyncStream<WebhookCaptureUpdate> {
        guard let system else { return AsyncStream { $0.finish() } }
        return await system.webhookListener.updates(session)
    }

    /// The session and what it holds now (newest capture first); `nil` when it is not running.
    func webhookListenSnapshot(session: WebhookListenSession.ID) async -> WebhookListenSnapshot? {
        await system?.webhookListener.snapshot(session)
    }
}

extension AppRuntime {
    /// A Flow's name for "“<Flow>” uses /hooks/<path>": the registered Flow's, else the stored one's, else its id.
    func webhookListenFlowName(_ id: FlowID) async -> String {
        if let flow = registeredFlows[id] {
            return flow.name
        }
        if let flow = try? await system?.flows.flow(id: id) {
            return flow.name
        }
        return id.description
    }

    /// The generated secret's scope for a session, as ``webhookCredentialScope(for:action:in:)`` would give it, but
    /// read-only: listening never records a secret's owning home (ADR 0046 §6: nothing is written to the store).
    /// An unsaved Flow is placed in the home a new Flow would get. `flowSlug` overrides the stored slug when given.
    func listenCredentialScope(
        flowID: FlowID,
        action: Action,
        flowSlug: Slug?,
        in system: RuntimeSystem
    ) async -> String? {
        guard action.config["secret"]?.stringValue == nil else { return nil }
        let stored = try? await system.flows.flow(id: flowID)
        guard let slug = flowSlug ?? stored?.slug else { return nil }
        var flow: Flow = if let stored {
            stored
        } else {
            await Flow(id: flowID, slug: slug, name: slug.rawValue, homeID: homeForNewFlow())
        }
        flow.slug = slug
        let plain = WebhookEvent.credentialName(flowSlug: slug, slug: action.slug)
        let key = Self.homeKey(flow.homeID)
        if let owner = await (try? system.database.setting(Self.webhookSecretOwnerPrefix + plain))??.stringValue {
            return owner == key && flow.homeID != nil ? nil : key
        }
        let flows = await (try? system.flows.allFlows()) ?? []
        return Self.isOldest(flow, among: flows) ? nil : key
    }
}

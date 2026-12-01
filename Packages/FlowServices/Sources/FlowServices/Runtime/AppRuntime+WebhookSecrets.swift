// AppRuntime+WebhookSecrets — which generated secret a Webhook trigger uses when the same Flow slug exists in several
// homes (ADR 0041 §3; decisions H7, H9; QA round 2). The plain name `webhook.<flow slug>.<action slug>` belongs to one
// home, recorded once in `settings` and never handed to another home's Flow, even after the Flow that made it is gone.

import FlowEngine
import FlowStore
import Foundation

extension AppRuntime {
    /// `settings` key prefix: `webhook.secret_owner.<plain credential name>` holds ``homeKey(_:)`` of the home that
    /// owns that plain name. Not exported or backed up (`exportedSettingKeys` is an allow-list).
    static let webhookSecretOwnerPrefix = "webhook.secret_owner."

    /// The suffix of the generated secret's name for the Webhook trigger `action` of `flow`, or `nil` for the plain
    /// `webhook.<flow slug>.<action slug>` (ADR 0026 §5). A trigger that names its own `secret` gets `nil` (unused).
    ///
    /// - The plain name, once owned by a home, stays that home's: its Flows get it, every other Flow (another home's,
    ///   or one without a home) gets `.<home key>` (``homeKey(_:)``). So a Flow in Beach House never inherits a secret
    ///   a Home A Flow made, even when that Flow is deleted later.
    /// - An unowned plain name (made before homes, or not made yet) goes to the oldest Flow with this slug across the
    ///   homes (created first, then by id), so the callers of a Flow made before homes keep working; that Flow's home
    ///   then owns it. Every later Flow with the slug in another home is scoped. A Flow without a home never records
    ///   ownership (the assignment pass gives it a home, and the next registration records it).
    func webhookCredentialScope(for flow: Flow, action: Action, in system: RuntimeSystem) async -> String? {
        guard action.config["secret"]?.stringValue == nil else { return nil }
        let plain = WebhookEvent.credentialName(flowSlug: flow.slug, slug: action.slug)
        let ownerKey = Self.webhookSecretOwnerPrefix + plain
        let key = Self.homeKey(flow.homeID)
        if let owner = await (try? system.database.setting(ownerKey))??.stringValue {
            return owner == key && flow.homeID != nil ? nil : key
        }
        let flows = await (try? system.flows.allFlows()) ?? []
        guard Self.isOldest(flow, among: flows) else { return key }
        if flow.homeID != nil {
            do {
                try await system.database.setSetting(ownerKey, to: .string(key))
            } catch {
                Self.logger.error("webhook secret owner not stored: \(type(of: error), privacy: .public)")
            }
        }
        return nil
    }

    /// Records the owner of every plain Webhook secret name the stored Flows (enabled or not) would use, so a Flow
    /// that is off at launch still holds its name against another home's Flow with the same slug (run by the home
    /// sync, once homes and Flows are known).
    func claimWebhookSecrets(_ system: RuntimeSystem) async {
        guard let flows = try? await system.flows.allFlows() else { return }
        for flow in flows where flow.homeID != nil {
            for action in flow.actions where action.type == .webhook {
                _ = await webhookCredentialScope(for: flow, action: action, in: system)
            }
        }
    }

    /// Whether `flow` is the oldest of the stored Flows with its slug in other homes (or none).
    static func isOldest(_ flow: Flow, among flows: [Flow]) -> Bool {
        let order = { (flow: Flow) in (flow.createdAt ?? .distantFuture, flow.id.description) }
        let others = flows.filter { $0.slug == flow.slug && $0.id != flow.id && $0.homeID != flow.homeID }
        return others.allSatisfy { order(flow) < order($0) }
    }

    /// A short, stable key for a home that reveals nothing about it: 8 hex digits of SHA-256(id); `nohome` without one.
    static func homeKey(_ home: HomeID?) -> String {
        guard let home else { return "nohome" }
        return ApprovalToken.hash(home.rawValue).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}

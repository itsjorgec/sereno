// AppRuntime+WebhookSecretCopy — Copy and Rotate for a Webhook trigger's generated secret (ADR 0047, D-181): the
// value is read from the secret store only to hand it to the clipboard, never shown, logged, exported or offered over
// MCP. The UI asks for Touch ID (or the Mac password) before each call; this seam never prompts.

import FlowEngine
import Foundation

/// A webhook secret's value on its way to the clipboard (ADR 0047). `Sendable`, not `Codable`; its description, debug
/// description and mirror print `•••`, so it cannot slip into a log line, an interpolation or a dump. Hold it only as
/// long as the copy takes.
public struct WebhookSecretValue: Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    /// The value itself, for the pasteboard write only.
    public let plaintext: String

    public init(_ plaintext: String) {
        self.plaintext = plaintext
    }

    public var description: String {
        "•••"
    }

    public var debugDescription: String {
        "•••"
    }

    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

/// Why Copy or Rotate did nothing.
public enum WebhookSecretError: Error, Sendable, Hashable {
    /// The runtime is stopped.
    case notRunning
    /// The action is not a Webhook trigger, or its Secret names a credential the user manages in Credentials.
    case notGenerated
    /// The secret store could not be read or written; the stored value is unchanged.
    case storeFailed
}

public extension AppRuntime {
    /// The generated secret of the Webhook trigger `action` (ADR 0047 "Copy"): the value the webhook server checks,
    /// made first (as registering the trigger would) when it does not exist yet. `flowSlug` is the open document's.
    func copyWebhookSecret(
        flowID: FlowID,
        action: Action,
        flowSlug: Slug
    ) async throws(WebhookSecretError) -> WebhookSecretValue {
        let (system, name) = try await generatedSecret(flowID: flowID, action: action, flowSlug: flowSlug)
        let value: String
        do {
            if let stored = try await system.secrets.secret(named: name) {
                value = stored
            } else {
                value = WebhookEvent.generateSecret()
                try await system.secrets.setSecret(value, named: name)
            }
        } catch {
            throw .storeFailed
        }
        Self.logger.notice("webhook secret copied")
        return WebhookSecretValue(value)
    }

    /// Replaces the generated secret of the Webhook trigger `action` with a new value (ADR 0047 "Rotate") and returns
    /// it for the clipboard. The old value is refused from the next request on: the server reads the credential on
    /// every request, so nothing is re-registered. A store failure leaves the old value in place.
    func rotateWebhookSecret(
        flowID: FlowID,
        action: Action,
        flowSlug: Slug
    ) async throws(WebhookSecretError) -> WebhookSecretValue {
        let (system, name) = try await generatedSecret(flowID: flowID, action: action, flowSlug: flowSlug)
        let value = WebhookEvent.generateSecret()
        do {
            try await system.secrets.setSecret(value, named: name)
        } catch {
            throw .storeFailed
        }
        Self.logger.notice("webhook secret rotated")
        return WebhookSecretValue(value)
    }

    /// The running system and the generated credential's name for `action`, as the listener and the trigger's
    /// registration name it (``listenCredentialScope(flowID:action:flowSlug:in:)``, ADR 0041 §3).
    private func generatedSecret(
        flowID: FlowID,
        action: Action,
        flowSlug: Slug
    ) async throws(WebhookSecretError) -> (RuntimeSystem, String) {
        guard let system else { throw .notRunning }
        guard action.type == .webhook, action.config["secret"]?.stringValue == nil else { throw .notGenerated }
        let scope = await listenCredentialScope(flowID: flowID, action: action, flowSlug: flowSlug, in: system)
        return (system, WebhookEvent.credentialName(flowSlug: flowSlug, slug: action.slug, scope: scope))
    }
}

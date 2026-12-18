# 0047. Webhook secrets Sereno generates: copy any time behind Touch ID, never reveal

- Status: Accepted (2026-12-17, owner). Was: Proposed 2026-12-15 as "shown once, with Copy and Rotate".
- Date: 2026-12-15; rewritten 2026-12-17
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §5.5 (secrets), §7.1 T3; ADR 0019, 0020, 0026 §5, 0038, 0039, 0041 §3, 0042 §7, 0046; D-129, D-180, D-181
- Amends: ADR 0019 (one exception to "a value never leaves the Keychain except to be checked or sent", dated note there)

## Context

A Webhook trigger with no Secret gets a generated credential, `webhook.<flow>.<trigger>` (with a home suffix when
ADR 0041 §3 needs one), filled from `WebhookEvent.generateSecret()` (32 CSPRNG bytes, base64url) the first time the
trigger registers. ADR 0019 says a secret is never shown, so nobody learns that value and a sender (the owner's
UniFi console, ADR 0046 §1) can only be given a credential the user typed in Credentials. The owner asked on
2026-12-15 for a way to hand a generated secret to a sender, and on 2026-12-17 chose "copy any time, never reveal"
over the show-once design first proposed here.

## Decision

**The Secret row.** Under the Webhook trigger's Secret field, while Secret is empty (generated), the inspector shows
`•••••••` (a fixed mask, never the value or its length), a **Copy** button and a **Rotate** button (D-181). There is
no reveal anywhere: not in the inspector, Credentials, Runs, an export, a backup, diagnostics, a log or MCP.

**Copy.** Every press asks for Touch ID, or the Mac password where there is none, through
`HostServices.authenticateOwner` (the same `SensitiveActionConfirmer` prompt as ADR 0038, but always asked, like
ADR 0042 §7's script approval, whatever "Confirm sensitive actions with Touch ID" says;
`AppModel.authenticateOwnerEveryTime`). Cancel or failure copies nothing and reads nothing. On success
`AppRuntime.copyWebhookSecret(flowID:action:flowSlug:)` reads the credential (making it first, as registration would,
when it does not exist yet) and returns a `WebhookSecretValue`: `Sendable`, not `Codable`, whose description, debug
description and mirror print `•••`. FlowUI writes it to the clipboard and drops it; nothing keeps it.

**Clipboard.** `SecretClipboard` writes one item with `UIPasteboard.setItems(_:options:)`: `.localOnly` (no
Universal Clipboard), `.expirationDate` two minutes ahead, and the empty `org.nspasteboard.ConcealedType` and
`org.nspasteboard.TransientType` markers that clipboard history managers honour. In case Catalyst ignores the expiry,
Sereno clears the clipboard itself after two minutes only if its `changeCount` has not moved since the write, so
nothing the user copied since is erased. A toast confirms: "Secret copied. Clears from the clipboard in 2 minutes."

**Rotate.** A system alert asks first ("Rotate the secret for /hooks/<path>?", Cancel the default), then Touch ID as
for Copy, then `AppRuntime.rotateWebhookSecret` stores a new value from the same generator and returns it, and it is
copied the same way ("New secret copied. The old one no longer works."). The server reads the credential on every
request (`WebhookServer+Connection`), so the old value is refused at once with nothing re-registered. An open test
listener session on the trigger (ADR 0046) is re-armed and keeps its list (`WebhookListenModel.rearm`).

**User-chosen credentials.** A Secret naming a credential the user created gets neither button; its value is managed
in Credentials (write-only, ADR 0019). The runtime refuses both calls for it (`WebhookSecretError.notGenerated`).

**`?secret=`.** Still accepted (PRD §7.1 T3) but it lands in logs and histories; the listener's help recommends the
header. There is no "copy address with secret".

**Export, backup, redaction, MCP.** Unchanged: documents carry the `secret` name field only; `SecretRedactor` runs as
before. No MCP tool copies, rotates or reads a value; log lines are the fixed words "webhook secret copied" /
"rotated".

## Consequences

- A sender can be wired to a generated secret without inventing a credential; a leaked one has a one-click remedy
  that keeps the path.
- The value never sits on screen, so screen sharing and screenshots cannot catch it.
- Each copy reads the Keychain into memory for one write; FlowServices' "two places a value lives" becomes three.
- For two minutes the value can be pasted anywhere on this Mac; local-only and the markers limit where it spreads.

## Alternatives considered

- **Show once, then rotate to see again** (this ADR as proposed on 2026-12-15): puts the value on screen, where
  screen shares and shoulders see it, and a lost value forces a rotation that breaks every sender. Rejected by the
  owner on 2026-12-17.
- **Reveal behind Touch ID:** a value that can be displayed can leak again from any later session or screen share,
  and Copy already gives the sender what it needs. Rejected.
- **Show the value in Credentials:** the same re-leak, for secrets of every kind. Rejected.
- **Keep never handing it out** (typed credentials only): the owner rejected it on 2026-12-15.

## Related

ADR 0019 (amended), 0020, 0026 §5, 0038 (the prompt), 0039 (MCP), 0041 §3, 0042 §7 (always-ask precedent), 0046
(listener). D-129, D-180, D-181.

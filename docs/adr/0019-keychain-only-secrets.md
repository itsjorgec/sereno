# 0019. Keychain-only secrets

- Status: Accepted
- Date: 2026-09-28
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §5.5, §9.1, DESIGN §10 (Credentials view), D-18

## Context

§5.5 requires credentials for HTTP actions to live in a Keychain-backed store, referenced from actions as
`{{ credentials.name }}`, "never written to SQLite, run logs, or exports." §9.1 gives `credentials(name,
keychain_ref)` — name only, secret in Keychain. D-18 fixes the reference syntax and defers rotation, per-Flow
scoping, and import to Phase 2. DESIGN §10 specifies the Credentials view: a write-only secret field never shown
again, and delete blocked while any action references the credential.

## Decision

A credential's secret is stored only as a `kSecClassGenericPassword` item in the data-protection keychain
(`kSecUseDataProtectionKeychain = true`, needed on Catalyst to avoid legacy-keychain prompts), service
`<bundle id>.credentials`, account = the credential name. Accessibility is
`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` — the app runs headless after login and items never sync to
iCloud Keychain (orchestrator choice; PRD is silent on the accessibility class). SQLite's `credentials(name,
keychain_ref)` holds the name and the item's persistent reference only; kind/created/last-used/note metadata sit
beside it in SQLite (orchestrator choice), never the secret. Templates resolve `{{ credentials.name }}` only
inside the HTTP Request action and the Webhook trigger's secret check, at send time; the rendered request stored
in `action_executions` and shown in the inspector/runs drawer replaces each credential value with a placeholder
such as `•••• (credentials.name)`; exports carry `credential_refs` names only; diagnostics exports and logs apply
the same redaction; deleting a credential is blocked while any action references it (DESIGN §10).

*Note (2026-11-15, security review):* the context's placeholders carry a per-run 128-bit nonce
(`$credential:<nonce>:<name>`) and only the run's own placeholders resolve, so data that merely reads
`$credential:<name>` can no longer pull a secret into a request (ADR 0023 §2 note). An HTTP Request no longer follows
a redirect to another scheme, host or port, because the system forwards custom headers such as `X-Api-Key` across it
(ADR 0026 §2 note).

*Note (2026-12-17, ADR 0047 Accepted):* one exception to "a value only leaves the Keychain to be sent or checked": a
webhook secret that Sereno generates can be copied to the clipboard from the Webhook trigger's inspector, after
Touch ID (or the Mac password) on every press, local only and cleared after two minutes; "Rotate" replaces it and
copies the new one. It is still never shown: no reveal anywhere, no MCP path. Everything else here is unchanged.
(The 2026-12-15 proposal, show once, was replaced by this before any code.)

## Consequences

### Positive
- Secrets never touch the database, logs, or exports by construction, not by redaction discipline applied after
  the fact.

### Negative / risks
- Keychain access requires consistent signing; building with a different Team ID (for example a second contributor's
  account, ADR 0011) cannot read items written by the first.
- Unit tests must stub the keychain rather than exercise it directly.

## Alternatives considered

- **Encrypted SQLite column** — rejected: a key-management problem, and §5.5 mandates Keychain outright.
- **Environment variables / dotfiles** — rejected: not a consumer-app pattern, and breaks under a future
  sandboxed build (ADR 0018).
- **iCloud Keychain sync** — rejected for MVP's per-Mac hub semantics; revisit with cloud services (§17).

## Related

- 0018 (sandbox readiness; the accessibility class chosen survives a sandbox container)
- 0020 (webhook secret stored the same way)
- D-18

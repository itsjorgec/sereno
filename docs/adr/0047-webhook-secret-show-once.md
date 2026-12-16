# 0047. Webhook secrets Sereno generates are shown once, with Copy and Rotate

- Status: Proposed (2026-12-15)
- Date: 2026-12-15
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §5.5 (secrets), §7.1 T3; ADR 0019, 0020, 0026 §5, 0038, 0039, 0041 §3, 0046; D-129, D-180, D-181
- Amends: ADR 0019 (one exception to "never shown again", dated note there)

## Context

A Webhook trigger with no Secret gets a generated credential, `webhook.<flow>.<trigger>` (with a home suffix when
ADR 0041 §3 needs one), made by `WebhookServer.credentialName(for:flowSlug:slug:scope:)` from
`WebhookEvent.generateSecret()` (32 CSPRNG bytes, base64url) the first time the trigger registers. ADR 0019 says a
secret is never shown, so nobody ever learns that value: a sender (the owner's UniFi console, ADR 0046 §1) can only
be given a credential whose value the user typed in Credentials. The owner answered ADR 0046's question 5 on
2026-12-15: show a generated secret once, with Copy, and offer rotation; no reveal later.

## Decision

**Show once.** When Sereno generates a webhook secret at the user's request, the Webhook trigger's inspector shows
the value once, in monospace, with a Copy button and the line "Copy it now; Sereno won't show it again." There is
no way to see it afterwards: not in the inspector, Credentials, Runs, an export, a backup, diagnostics, a log or MCP.

**Generate and rotate.** Under the Secret field, for a trigger whose Secret is empty (the generated one), a button
reads "Generate secret" when no such credential exists yet and "Rotate secret" when one does. Rotate asks first
(D-181 has the exact text); on confirm Sereno writes a new value over the Keychain item and shows it once. The old
value stops working at once: the server reads the credential on every request (`authenticate` in
`WebhookServer+Connection`), so there is nothing to re-register. Rotation needs no Touch ID: it discloses nothing
that a future reveal could repeat, and its harm (a sender gets `401` until updated) is visible and reversible by
rotating again.

**Where the value lives.** A new runtime seam, `AppRuntime.rotateWebhookSecret(flowID:actionID:) ->
OneTimeSecret`, generates the value, stores it, and returns it to FlowUI. `OneTimeSecret` is `Sendable`, not
`Codable`, and its `description` and `debugDescription` print `•••`, so it cannot slip into a log or a JSON. FlowUI
keeps it in the inspector's view state, in memory only, and drops it on "Done", when another node is selected, when
the inspector or the Flow closes, on a home switch and on quit. It is not dropped on Copy, so a failed paste can be
retried while the card is open. It never reaches `RuntimeEvent`, SQLite, undo history or state restoration.

**Clipboard.** Copy writes one item with `UIPasteboard.general.setItems(_:options:)`, options `.localOnly: true`
(the item does not go to the user's other devices through Universal Clipboard) and `.expirationDate` two minutes
ahead (long enough to switch to the sender's console and paste, short enough not to linger). The item also carries
the `org.nspasteboard.ConcealedType` marker, which clipboard history managers on the Mac honour by not recording
it. Whether Catalyst maps both options onto the Mac pasteboard is checked in the first build; if expiration is not
honoured, FlowUI clears the pasteboard itself after two minutes when its `changeCount` has not moved (so nothing the
user copied since is erased). D-129's confirming checkmark applies; no toast repeats the value.

**Existing triggers.** A generated secret made before this (or made silently by a first enable, an import, or an
ADR 0046 test route) was never shown and never will be; the row says so and offers Rotate to get one to copy.
Senders already using it are unaffected until the user rotates. Rotation is the only path; there is no "show the
current one".

**User-typed credentials.** A trigger whose Secret names a credential the user created works exactly as today: no
Generate, no Rotate, no show-once; its value is managed in Credentials (write-only, ADR 0019).

**`?secret=`.** Senders that cannot set a header may append `?secret=<value>` (PRD §7.1 T3). A query string lands in
the sender's own logs, any proxy's logs and a browser history, and can leak in a `Referer`; Sereno itself strips it
from the event (`WebhookEvent.event`) and logs the path only. The show-once card's help recommends the
`X-Sereno-Secret` header and says rotation is the remedy if an address with `?secret=` leaked. There is no "Copy
address with secret" button: it would put the secret in a URL by default.

**Export, backup, redaction.** Unchanged (ADR 0019): a Flow document carries the trigger's `secret` field (empty for
a generated one), never a value; backups carry credential names only; `SecretRedactor` runs as before; masking in
ADR 0046 captures still covers the value. Importing a Flow on another Mac generates a new secret on first enable,
which the user rotates to see.

**MCP: never.** No tool generates, rotates, shows or copies a secret; `list_credentials` stays names only
(ADR 0039). An assistant cannot learn a value or break a sender by rotating.

## Consequences

### Positive

- A UniFi console, a script or a Shortcut can be wired to a generated secret without inventing a credential.
- A leaked secret has a one-click remedy that does not change the path.
- The rule stays simple: a value exists on screen only between Generate/Rotate and Done.

### Negative / risks

- The value is on screen while the card is open (screenshots, screen sharing); bounded by Done and node changes.
- Rotation breaks every sender of the old value at once; the confirm dialog says so.
- The clipboard copy can be pasted anywhere for two minutes; local-only and the concealed marker limit where it
  spreads, not where the user pastes it.

## Alternatives considered

- **Reveal again behind Touch ID** (ADR 0038): a secret that can be shown again can leak again, from any later
  session, screen share or shoulder; showing once and rotating keeps the window to one moment the user chose.
  Rejected.
- **Show the value in Credentials:** the same re-leak, and Credentials holds secrets of every kind. Rejected.
- **Keep never showing it** (only typed credentials for senders): the owner rejected it on 2026-12-15.
- **Copy without showing:** the user cannot check what a console accepted; the value is shown once anyway.
  Rejected.

## Related

ADR 0019 (amended), 0020 (header or `?secret=`), 0026 §5 (generated names), 0038 (Touch ID, not used here), 0039
(MCP), 0041 §3 (home-scoped names), 0046 (test listener; its help line points here). D-129, D-180, D-181.

# 0035. OAuth 2.0 credentials: sign in once, tokens refresh themselves

- Status: Accepted (Jorge, 2026-12-06; approved to build, not built yet)
- Date: 2026-11-09
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §5.4, §5.5, §6, §7.2 A1, §9.1; DESIGN §10 (Credentials view); ADR 0005, 0018, 0019, 0020, 0026, 0029;
  D-18, D-116 to D-118

## Context

Jorge wants Sereno to grow into a general-purpose automation tool with HomeKit as one backend (2026-11-09). The
first proof is a daily Flow that checks a Gmail inbox for a store's emails, filters them, and notifies. Every
action it needs exists (Schedule, HTTP Request, Condition, Store, Notify). What is missing is a credential that
can talk to Gmail: Google's APIs take OAuth 2.0 access tokens that expire after an hour and must be refreshed
with a refresh token. Today a credential is one static secret (`CredentialKind`: `api_key`, `bearer`, `basic`,
`custom`) that the user pastes once (ADR 0019). "Yes to oauth flow, let's use gmail as our test" (Jorge).

How a credential reaches a request today fixes the shape of the solution. `{{ credentials.<name> }}` renders to
the opaque placeholder `$credential:<name>` (`FlowEngine.CredentialPlaceholder`); `HTTPRequestExecutor` swaps it
for the value at send time through `SecretStore.secret(named:)` (`HTTPRequestResolution.swift`), the only other
reader being the Webhook secret check. A credential whose value changes over time therefore needs no change to
the template language, the HTTP Request action or the runner: it needs a `SecretStore` that answers with a fresh
token.

Constraints carried in: the eleven actions are closed (ADR 0005); secrets live only in the Keychain and never
reach SQLite, logs or exports (ADR 0019, `SecretRedactor`); local listeners bind loopback on fixed, documented
ports (PRD §5.4, ADR 0020); network goes through `URLSession` and `Network.framework` only (ADR 0018); FlowUI
reaches the system through SwiftUI/UIKit, never AppKit (ADR 0016, 0028). PRD §2.4 "no accounts" means no Sereno
account; signing in to a third party from a Flow's credential does not contradict it.

## Decision

### 1. A fifth credential kind, `oauth2`; no new action, no new config field

`CredentialKind.oauth2` (raw value `oauth2`) joins the four kinds. An HTTP Request uses it exactly as it uses a
bearer token: a header `Authorization: Bearer {{ credentials.<name> }}`. For an `oauth2` credential the
placeholder resolves to the **current access token**, refreshed first when it expires within 60 s. HTTP Request
gets **no** `credential` config field in this ADR: the header form already works, PRD §7.2 A1's config list stays
as written, and the right header shape differs between providers. The existing `.credential` field kind
(`FieldKind.credential`, the Webhook trigger's Secret popup) makes such a field cheap later; it would be a
D-row, not an ADR.

### 2. Grant: Authorization Code with PKCE, native-app style (RFC 8252), loopback redirect on port 8644

- `code_challenge_method=S256`; verifier 32 random bytes (`SecRandomCopyBytes`) base64url-encoded (43 chars),
  challenge `BASE64URL(SHA256(verifier))` (CryptoKit). `state` is a second 32-byte random value.
- Redirect URI `http://127.0.0.1:8644/oauth/callback`. **8644** joins the fixed, documented ports of PRD §5.4
  (8642 webhook, 8643 reserved for MCP): the listener opens for one sign-in only, accepts exactly one request on
  that path, and closes on success, failure, Cancel or after 5 minutes. A fixed port keeps ADR 0020's rule
  ("never random") and gives providers that register exact redirect URIs one stable string to register; Google's
  Desktop clients accept any loopback port, so it costs nothing there. A busy port fails the sign-in with a plain
  message; no fallback port.
- `OAuthCallbackListener` (FlowServices `OAuth/`) is a sibling of `WebhookServer`: one `NWListener` bound to
  `.ipv4(.loopback)` only, reusing the package's `HTTPRequestParser`, `HTTPResponseWriter` and `NetworkIO`. It
  answers every request with a static page ("You're signed in to Sereno. You can close this window." or "Sign-in
  failed. You can close this window.") that reflects nothing from the query, `Cache-Control: no-store`; unknown
  paths get `404`. The `state` is compared in constant time; a mismatch, a missing `code` or an `error`
  parameter ends the sign-in with a reason, never a retry.
- The authorization page opens in the user's **default browser** from FlowUI the way `SystemSettingsLink.open`
  already does (`UIApplication.shared.open`, `FirstLaunchView.swift`); no `HostServices` member is added. The
  user's existing Google session in the browser is a feature: most sign-ins are one click.
- Token exchange: `POST <token endpoint>` with `grant_type=authorization_code`, `code`, `redirect_uri`,
  `client_id`, `code_verifier` and `client_secret` when the provider issued one, over the existing `HTTPTransport`
  (`URLSessionTransport`: ephemeral session, no cookies, no credential storage), 30 s timeout, redirects off,
  `insecure_tls` **never** applies. Endpoints must be `https`; the loopback redirect is the only `http` URL.

### 3. Provider model: generic description, presets as data, the user's own client

`OAuthProvider` (FlowServices) is a value: `id`, `name`, `authorizationEndpoint`, `tokenEndpoint`, optional
`revocationEndpoint`, `defaultScopes`, `extraAuthorizeParameters`, `clientSecretRequired`. `OAuthProviderPresets`
is a table, not a plugin: **Google** first (`https://accounts.google.com/o/oauth2/v2/auth`,
`https://oauth2.googleapis.com/token`, `https://oauth2.googleapis.com/revoke`, extra `access_type=offline` and
`prompt=consent` so a refresh token is always issued, secret required), and **Custom** (the user types both
endpoints and the scopes). Every provider uses PKCE; a provider that refuses PKCE is out of scope.

The user supplies **their own client id and, where the provider issues one, client secret**. Google's "Desktop
app" clients issue a secret that is not confidential (RFC 8252 §8.5) but must still be sent; Sereno stores and
sends it. **Sereno ships no client id of its own**: Gmail's read scope is "restricted", a shipped client would
need Google's app verification, and a public open-source client id or secret cannot be kept secret. Shipping a
verified client is a future decision, not this one.

### 4. Storage (ADR 0019 applied)

The Keychain item for an `oauth2` credential keeps the same service, account (= name) and persistent reference
as every other kind (`KeychainSecretStore`), so delete, export and the usage scan are unchanged. Its data is a
JSON `OAuthTokenSet`: `client_secret?`, `refresh_token?`, `access_token?`, `expires_at?` (ISO-8601). One item,
written whole on every change, so a sign-in or a refresh is atomic.

FlowStore migration `v010_oauth_credentials` adds nullable columns to `credentials`: `oauth_provider` (preset
id: `google`, `custom`), `oauth_client_id`, `oauth_scopes` (space-separated, as OAuth sends them),
`oauth_status` (`signed_in` | `needs_sign_in`; `needs_sign_in` from creation until the first sign-in completes),
`oauth_refreshed_at` (`StoreTimestamp` text) and `oauth_endpoints` (JSON; Custom only, `null` for a preset).
`CredentialRecord` and `CredentialMetadata` carry them. No account email, no new label column: the existing
`note` is where the user may type which account it is. `CredentialRepository` gains setters for status and
refreshed-at; everything else goes through `upsert`.

Export and backup are already metadata-only: `BackupDocument.CredentialEntry` stays `{name, kind, note}`
(ADR 0029 §2), so the kind `oauth2` appears in a backup and nothing else about it does (provider, client id and
scopes are per-Google-project data the owner recreates). `SecretRedactor`'s key fragments `token` and `secret`
already mask `access_token`, `refresh_token` and `client_secret` should any of them reach a document; a test pins
it. Diagnostics (`DiagnosticsReport`) carry credential names and kinds only, as today.

### 5. Refresh: one actor, single-flight per credential, no automatic retry on 401

`OAuthTokenService` (actor, FlowServices) answers `accessToken(for name)`: read the token set from the Keychain;
if `expires_at` is more than 60 s away return the token; otherwise, if a refresh for that name is in flight,
await it; else start one (`grant_type=refresh_token`, `client_id`, `client_secret?`) and await it. A refresh
response that carries a new `refresh_token` replaces the old one (rotation); `expires_in` becomes `expires_at`
from the service's clock (`SchedulerClock`, injected). The service keeps only in-flight tasks in memory; tokens
are read from the Keychain per use, so a value exists in memory for one send, as today (ADR 0019).

Failures map to two new `ActionError` codes (`HTTPRequestExecutor.ErrorCode`):

| Situation | Credential status | Error code | Message shown in Runs |
|---|---|---|---|
| Never signed in, or already `needs_sign_in` | unchanged | `credential_needs_sign_in` | "<name> needs you to sign in again. Open Credentials and choose Sign in." |
| Token endpoint answers `invalid_grant` (revoked, expired, consent withdrawn) | → `needs_sign_in` | `credential_needs_sign_in` | same |
| Token endpoint unreachable, 5xx, or a malformed response | unchanged | `credential_refresh_failed` | "Could not refresh the sign-in for <name>; the action will try again on its next run." |

A `401` from the API the Flow calls is **not** retried and does not touch the credential: HTTP Request stays
dumb (PRD §7.2 A1 "non-2xx is not an error by default"); the user sets `fail_on_status` or `on_error: retry` as
for any API. Every refresh writes `oauth_refreshed_at`; a successful one keeps `signed_in`.

`OAuthAwareSecretStore` (FlowServices) wraps the store `AppRuntime.start` builds: `secret(named:)` consults
`CredentialRepository` and, for an `oauth2` row, returns the token service's answer (throwing the `ActionError`
above, which `HTTPRequestResolution` lets through); every other name passes to the base store. `setSecret` for
an `oauth2` name is refused (the sheet never calls it); `names()` passes through, so `{{ credentials.<name> }}`
autocompletes and `Flow.validate` recognises the name. The Webhook trigger's Secret popup does not list `oauth2`
credentials (D-118); the server's secret check never sees one.

### 6. Sign-in session, cancel, revoke

`OAuthSignIn` (FlowServices) runs one sign-in: generate `state` and verifier, start the listener, build the
authorization URL (`response_type=code`, `client_id`, `redirect_uri`, `scope`, `state`, `code_challenge`,
`code_challenge_method=S256`, the preset's extra parameters), hand the URL to FlowUI to open, await exactly one
callback or Cancel or 5 minutes, exchange the code, write the token set, set `signed_in` and `oauth_refreshed_at`.
Its outcome is an enum (`signedIn`, `cancelled`, `timedOut`, `denied`, `stateMismatch`, `portInUse`,
`tokenEndpointError`, `network`, `malformedResponse`). Deleting an `oauth2` credential whose preset has a
revocation endpoint first posts the refresh token there, best effort (10 s, failure ignored), then removes the
Keychain item and the row as today.

### 7. Logging and what never appears

Logger `sereno.flowservices` / `oauth`: `sign-in started provider=<id>`, `sign-in finished`,
`sign-in failed reason=<enum>`, `refresh finished`, `refresh failed reason=<enum>`; the credential name is
`.private`. Never logged, shown, exported or placed in an event or error message: authorization codes, `state`,
verifiers, access or refresh tokens, client secrets, token-endpoint bodies, the account. The inspector and runs
show the request with `•••• (credentials.<name>)` as for every credential (ADR 0019).

### 8. Layering (ADR 0016)

FlowServices `OAuth/`: `OAuthProvider` + presets, `PKCE`, `OAuthTokenSet`, `OAuthClient` (exchange, refresh,
revoke over `HTTPTransport`), `OAuthTokenService`, `OAuthCallbackListener`, `OAuthSignIn`,
`OAuthAwareSecretStore`; new framework use: CryptoKit (SHA-256), to be added to the package's allowed list
beside Network, UserNotifications and Security. FlowStore: the kind, the record fields, `v010`, repository
setters. FlowUI: the sheet, the table status, the Webhook popup filter; it talks to FlowServices through
`CredentialsModel` and opens the URL itself. FlowEngine and FlowFormat change nothing. `App/` changes nothing:
`AppRuntime.start` does the wrapping.

### 9. UI rules (DESIGN §10, D-116 to D-118; Proposed, accepted 2026-12-06)

Kind "OAuth 2.0" in the Credentials sheet with a Provider popup (Google, Custom), Client ID, Client secret
(write-only, optional for Custom), Scopes (preset-filled, editable), Custom's two endpoint fields, and a
**Sign in** button; while waiting, "Waiting for the browser…" with Cancel; afterwards "Signed in · the token
refreshes automatically" or "Sign in again". The table shows the kind as "OAuth 2.0 · Google" and a "Sign in
again" pill after the name while the credential needs one; the row menu gains "Sign in…". The rows state the
words; DesignTokens only.

### 10. Tests

No real provider is ever called. `OAuthClient` tests run over the in-memory `HTTPTransport` twin (exchange,
refresh, rotation, `invalid_grant` → `needs_sign_in`, 5xx → `credential_refresh_failed`, `client_secret` sent
when required and omitted otherwise, no `insecure_tls`). `PKCE` tests use RFC 7636 appendix B's verifier and
challenge. `OAuthCallbackListener` tests use a real loopback listener on an ephemeral port (the listener takes
its port as a parameter; 8644 is the app's value), as the webhook tests do: one accepted callback, `state`
mismatch rejected, second request refused, 5-minute timeout with an injected clock. `OAuthTokenService` tests
prove single-flight (ten concurrent reads, one refresh) and the 60 s skew. `OAuthAwareSecretStore` tests prove
pass-through for other kinds and the error codes. `SecretRedactor` tests pin the masking of `access_token`,
`refresh_token` and `client_secret`. FlowStore: `schema-v10.sql`, an upgrade test from v9 with rows,
`CredentialRecord` round trip. FlowUI: the sheet's state machine with a fake sign-in. The real Gmail sign-in is
done by the owner in the running app (`docs/guides/google-oauth.md`); agents never sign in and never use his
account.

## Consequences

### Positive

- The Gmail Flow is buildable with the eleven actions and one new credential kind; no template, runner or
  action change. Any OAuth 2.0 API that allows native-app loopback redirects works the same way.
- Secrets stay Keychain-only by construction: the token set is one Keychain item under the existing name, export
  and backup paths need no new redaction rule, and the access token exists in memory for one send.
- The sign-in happens in the user's own browser; Sereno never sees the Google password, and passkeys, 2FA and
  existing sessions work.

### Negative / risks

- A Google Cloud project in "Testing" publishing status issues refresh tokens that expire after seven days
  (Google's documented behaviour for external test users); the owner's daily Flow will fail with
  `credential_needs_sign_in` weekly until the project is published or set to Internal. The guide says so; this
  ADR does not test it.
- No shipped client id means every user creates a Google Cloud project; acceptable while the user is the author.
- Port 8644 can be busy; the sign-in says so and stops. A refresh that fails for network reasons fails the
  action's run; the Flow's own `on_error: retry` is the remedy.
- `OAuthAwareSecretStore` adds a database read per credential resolution on every HTTP Request that uses a
  credential (a primary-key lookup; measured in the OA.2 review).
- The eleven-action rule holds, so there is no loop over messages: the guide's Flow uses Gmail's own query
  language to filter and fetches details for the newest message only.

## Alternatives considered

- **`ASWebAuthenticationSession` (AuthenticationServices)** — rejected for v1. It needs a custom-scheme or
  universal-link callback: Google's Desktop client type only allows loopback redirects, a custom scheme would be
  per provider (Google's reversed client id) and would have to be declared in `Info.plist` per credential, and an
  ephemeral web view loses the user's browser sessions. It stays the option for a provider that forbids loopback.
- **OS-assigned (random) callback port** (the orchestrator's first design) — rejected: PRD §5.4 and ADR 0020
  fix every local listener's port, and a Custom provider that registers exact redirect URIs needs a stable one.
- **A `credential` config field on HTTP Request** — deferred (§1): no gain for the Gmail Flow and a PRD §7.2 edit.
- **Device Authorization Grant (RFC 8628)** — rejected: Google supports it only for TV/limited-input scopes, and
  Gmail's are not among them.
- **A shipped Sereno client id** — rejected here (§3): Google verification for a restricted scope, and a client
  secret in an open-source bundle is public.
- **Refreshing tokens on a timer** — rejected: refresh at send time is enough for Flows that run on schedules,
  and a timer would keep the Mac talking to Google without a Flow saying so (root `CLAUDE.md`).
- **Retrying the API call once after a 401** — rejected: HTTP Request stays dumb; the 60 s skew covers clock
  drift, and `on_error: retry` exists.
- **Tokens in SQLite, encrypted** — rejected by ADR 0019.

## Related

- 0005 (closed action set), 0016 (layering), 0018 (network and listener rules), 0019 (Keychain-only secrets),
  0020 (loopback listener, fixed ports), 0026 (`HTTPTransport`, `SecretStore`, `WebhookServer`), 0029 (backup and
  diagnostics keep metadata only)
- D-18 (credential reference syntax), D-116 to D-118 (this ADR's UI rules), `docs/guides/google-oauth.md`

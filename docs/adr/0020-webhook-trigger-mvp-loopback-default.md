# 0020. Webhook trigger ships in MVP, loopback by default

- Status: Accepted
- Date: 2026-09-28
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §5.4, §7.1 T3, §18 Q5, DESIGN §10 (Settings › Webhook server)

## Context

§18 Q5 asks whether the Webhook trigger should ship in MVP given only loopback binding, and answers yes — "useful
for local scripts/Shortcuts → Sereno bridging." §7.1 T3 specifies the trigger: path, auto-generated secret,
methods, `respond_with`, loopback/LAN binding, default port 8642, no TLS. §5.4 originally said local listeners default
to "a random port"; Jorge fixed the defaults on 2026-09-30 — every local listener gets one stable, documented
port (below) — and §5.4 was edited to match. DESIGN §10 gives the Settings pane: enabled toggle, bind address with an inline LAN
warning, port, base URL with copy.

## Decision

Ship T3. A single `NWListener` bound to `127.0.0.1:8642` by default, both configurable in Settings; `0.0.0.0`
(LAN) binding is opt-in with an inline warning; no TLS in MVP. Fixed default ports, one per listener, never random:
**8642** for the Webhook trigger and **8643** reserved for the Phase 2 MCP listener if it ever gains a socket
transport (ADR 0008 makes it stdio-only, so 8643 is a reservation, not a plan). A stable URL is the point of a
webhook. Every webhook has an auto-generated secret stored as a credential (ADR
0019), checked as the `X-Sereno-Secret` header or `?secret=` with constant-time comparison; a missing or wrong
secret returns `401` with an empty body, and so do unknown paths, so a caller cannot tell which paths exist (`405` only after a correct secret on a wrong method). Bodies over 1 MB are rejected with `413`
(orchestrator choice; PRD is silent on a body-size limit). JSON is parsed only for `application/json`, else the
body is a string. Response is `202` immediately, or the Flow result within a 30 s wait (§7.1 T3). The listener
runs only while an enabled Flow has a Webhook trigger, or the user turns the server on in Settings.

## Consequences

### Positive
- Shortcuts and local scripts can trigger Flows on day one, the exact use case Q5 names.

### Negative / risks
- Opt-in LAN binding is unauthenticated beyond the shared secret and unencrypted; the UI must say this plainly
  (DESIGN §10).

## Alternatives considered

- **No webhook in MVP** — rejected directly by Q5.
- **An embedded HTTP framework (Vapor, Hummingbird)** — rejected: too heavy for one endpoint; §7.1 asks for a
  lightweight `NWListener` server.
- **LAN by default** — rejected: needless exposure for no stated benefit.

*Note (2026-11-16):* the owner confirmed the `401` behaviour ("Keep"); the original wording said `404`. Unknown
webhook paths answer `401` with an empty body, like a wrong or missing secret (ADR 0026 "Hardening (2026-11-15)", row 3).

*Note (2026-12-15):* the owner approved a webhook response standard, ADR 0046 §10. Status codes do not change; every
error answer, the `401` included, now carries an RFC 9457 `application/problem+json` body (`type` `about:blank`,
`title` the reason phrase, `status`) instead of an empty one, byte-identical for an unknown path, a missing secret
and a wrong secret, so a caller still cannot tell which paths exist. A test listener's capture answers
`200 {"captured": true}`.

## Related

- 0008 (the future MCP listener §5.4's random-port default applies to)
- 0018 (sandbox-readiness network/listener rules this trigger follows)
- 0019 (webhook secret storage)

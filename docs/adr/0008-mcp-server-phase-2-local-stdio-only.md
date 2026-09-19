# 0008. MCP server deferred to phase 2, local stdio only

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D8, §16, §17

## Context

The TL;DR positions a post-MVP MCP server ("so Claude can build Flows from natural language") as part of the product's identity, but §2.4 lists "no MCP" as an MVP non-goal. §16 Phase 2 specifies the eventual server: local stdio (in-process or sidecar over Unix socket), tools `list_devices`, `list_flows`, `get_flow`, `create_or_update_flow`, `run_flow`, `get_run`, `query_table`, plus a Claude Code skill/plugin. §5.4 establishes a general sandbox-readiness policy — local listeners bound to loopback with a random port by default — that this server will follow. §17 places a *remote* MCP endpoint under future optional paid cloud services.

## Decision

No MCP server ships in MVP. When built in phase 2, it is local stdio only — no remote MCP endpoint.

## Consequences

### Positive
- Keeps MVP scope to the stated priority order (canvas UX, HomeKit reliability, action reliability); MCP is explicitly phase 2+.
- Avoids building authentication and network-exposure infrastructure before it's needed.
- Local stdio keeps the door open for sandboxed/App Store distribution later (§5.4), since no network-exposed listener is required.

### Negative / risks
- Defers a stated differentiator (natural-language Flow building via Claude) past MVP.
- Remote triggering (outside the local machine) isn't possible until a later phase, and depends on the export format (ADR 0009) being solid first.

## Alternatives considered

- **Remote MCP endpoint now** — rejected; remote access requires authentication and exposure surface (tunnel/relay) not designed yet, explicitly deferred to the optional paid cloud services model (§17).
- **No MCP at all** — rejected; it's a stated post-MVP goal, not a cut feature.

## Related

- 0009 (the export format `create_or_update_flow` will consume)
- §10, §17

# 0009. Versioned Flow export format ships in MVP; community sharing deferred to phase 2

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D9, §10, §16

## Context

§2.4 lists "no community library UI" as an MVP non-goal. §10 defines the `.flow.json` export format in full: `format_version`, symbolic `device_refs`/`credential_refs` resolved on import via a mapping sheet, a published JSON Schema (`FlowFormat/Schema/flow.v1.schema.json`), and an explicit guarantee that exports never include secrets, run history, or raw device IDs. §16 Phase 2 describes community sharing as a GitHub-hosted registry of `.flow.json` files first, with an in-app browser later. §5.1 notes `FlowFormat` is pure Swift and "shared by MCP later," tying this decision to ADR 0008.

## Decision

Community sharing (browsing/publishing Flows) is deferred to phase 2, but the versioned `.flow.json` export format (§10) ships in MVP as the underlying contract both sharing and MCP will build on.

## Consequences

### Positive
- Building the export format first means sharing (phase 2) and MCP (ADR 0008, phase 2) both build on one already-tested contract instead of inventing it later under time pressure.
- Symbolic device/credential references plus a mapping sheet make exported Flows portable across different users' homes without leaking secrets or raw device IDs.

### Negative / risks
- No in-app or hosted discovery mechanism ships in MVP, so early sharing is manual (file-based, e.g. via GitHub gists or issues).
- The format must be designed defensively (versioned, schema-validated) even though nothing consumes it yet in MVP — speculative design work done ahead of its first real consumer.

## Alternatives considered

- **Build the community library UI in MVP** — rejected; explicit non-goal (§2.4).
- **Skip a defined export format until sharing/MCP actually need it** — rejected; both future features need the same contract, and it's better validated once, early, than designed twice under pressure.

## Related

- 0008 (MCP's `create_or_update_flow` consumes this format)
- 0005 (the 11 action types this format serializes)
- §10

# 0012. Simple marketing site at end of MVP; open-core plus optional paid cloud services as the future business model

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D12, §16, §17

## Context

§16 Phase 1 step 9 places a marketing site (static, one page: pitch, screenshots, build-from-source instructions, GitHub link) at the end of the MVP roadmap. §17 describes the future business model as open-core: the app free and local forever, with optional paid cloud services modeled on Home Assistant Cloud (secure remote access/webhooks/MCP from anywhere, push notifications to iOS, Flow backup/sync across Macs, hosted community library with ratings, a remote MCP endpoint). §17 explicitly states "None of this is designed in MVP beyond keeping the channel/backend/format abstractions clean."

## Decision

Build one simple, static marketing site as the last MVP task. The future (not-MVP) business model is open-core: free and local forever, with optional paid cloud services layered on top — none of which is designed during MVP.

Rationale not recorded in the scoping conversation.

Inferred: a minimal marketing site is cheap and gives the open-source project a public front door without diverting effort from the priority-ordered MVP work (canvas UX, HomeKit reliability, action reliability). Open-core with optional cloud add-ons lets the local-first product stay free while leaving a path to revenue that reuses infrastructure (channels, backends, export format) already being built for other reasons (ADR 0008, 0009, 0010).

## Consequences

### Positive
- Near-zero cost to add, since it's static and scoped to a single page.
- Deferring monetization design avoids MVP scope creep, while §17 explicitly asks that the channel/backend/format abstractions stay clean enough to support it later.

### Negative / risks
- No revenue mechanism exists at MVP launch.
- Every future cloud service (remote access, push, sync, hosted library, remote MCP) is undesigned and will require its own accounts/auth/hosting work not scoped here.

## Alternatives considered

- **No marketing site at MVP** — rejected; one page is explicitly in the Phase 1 roadmap (§16).
- **Design the cloud/paid tier now** — rejected as premature; explicitly deferred past MVP (§17).

## Related

- 0008 (remote MCP endpoint is one of the future paid cloud services)
- 0010 (push notifications is another)

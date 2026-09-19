# 0010. macOS-only local notifications in MVP, channel-based for future push

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D10, §7.2 A7, §13

## Context

§7.2 A7 (Notify) specifies a `channel` config field, MVP value `macos`, with `actions[]` button-triggered responses explicitly marked phase 2. §13 specifies `UNUserNotificationCenter` local notifications, categories registered up front for future action buttons, and a `NotificationChannel` protocol with a `macos` implementation now and `push` (APNs)/`ios_companion` planned later. §2.4 lists "no iOS app," "no accounts," and "no cloud sync" as MVP non-goals.

## Decision

The Notify action ships with a single MVP channel, `macos`, via `UNUserNotificationCenter` local notifications. The underlying system is built around a `NotificationChannel` protocol so future channels (push, iOS companion) can be added without redesigning the action's config shape.

Rationale not recorded in the scoping conversation.

Inferred: push notifications require a cloud relay (APNs credentials, a companion iOS app), both explicitly out of scope for MVP (§2.4), so local-only is the natural MVP cut. The channel abstraction is built in from the start so that cut doesn't require an API change later.

## Consequences

### Positive
- Ships a working, zero-infrastructure notification path immediately.
- The protocol boundary means future push and iOS companion notifications (§16 Phase 3) slot in as a new channel implementation rather than a breaking change to the Notify action.

### Negative / risks
- MVP notifications only reach the Mac running the app — no remote/mobile alerting until a cloud service exists (§17).
- Notification action buttons (clicking a button to trigger a response) are explicitly deferred to phase 2, so Notify is one-way in MVP.

## Alternatives considered

- **Build push/APNs support now** — rejected; requires cloud infrastructure and accounts, both explicit MVP non-goals (§2.4).
- **No channel abstraction (hard-code macOS only)** — rejected in favor of the protocol design specifically to avoid rework when push ships.

## Related

- 0008, §17 (future push is part of the same optional paid cloud services model as remote MCP)

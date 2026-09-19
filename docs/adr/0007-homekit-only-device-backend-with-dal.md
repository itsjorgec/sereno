# 0007. HomeKit-only device backend, with a Device Abstraction Layer designed for more

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D7, §12, §16

## Context

§2.4 lists "no non-HomeKit backends" as an explicit MVP non-goal. §12 defines the `DeviceBackend` protocol and normalized `Capability` enum that any backend, including HomeKit, must implement; §5.1 restricts HomeKit imports to `DeviceKit/HomeKitAdapter` alone. §16 documents Home Assistant (Phase 2) and Matter (Phase 3) as future adapters, not implemented now. §3 (C1–C5) constrains how the shipped HomeKit backend must behave.

## Decision

HomeKit is the only shipped device backend for MVP. The `DeviceBackend` DAL (§12) is designed now, with a normalized `Capability` enum and stable device IDs, so Home Assistant and Matter adapters can be added later additively rather than as a rewrite.

## Consequences

### Positive
- Matches the platform reality established in ADR 0001 (C1: HomeKit is the only Apple-native device API available on Catalyst) and keeps MVP scope aligned to the stated priority order (HomeKit reliability is priority 2, ahead of action reliability).
- The abstract protocol means adding Home Assistant — explicitly the most-requested future backend — or Matter later is additive: documented adapter stubs already exist (§12).
- Unmapped HomeKit characteristics surface as `custom("<UUID>")` (§12) so nothing is inaccessible even before broader capability mapping exists.

### Negative / risks
- MVP users are limited to whatever HomeKit exposes and supports; pairing happens only in Apple Home, not in-app (C3).
- Backend reliability work (reconnect, reachability tracking, write verification, health panel) must be built against HomeKit's async, notification-based model — called out as priority 2 in the roadmap, i.e., nontrivial.

## Alternatives considered

- **Multiple backends at MVP** — rejected as scope creep against both the stated priority order and the explicit non-goal in §2.4.
- **Home Assistant as the primary/only backend** — rejected; a core part of the product thesis is a Mac-native alternative to HA, which §2.1 calls out as explicitly "not Mac-native."
- **Speaking HAP directly, bypassing Apple's framework** (§3 fallback) — rejected for now because it requires unpairing accessories from Apple Home; kept as a documented fallback adapter option if C2 becomes unacceptable.

## Related

- 0001 (the Catalyst/HomeKit platform choice this backend depends on)
- §15 (signing constraints that follow from shipping the HomeKit entitlement)

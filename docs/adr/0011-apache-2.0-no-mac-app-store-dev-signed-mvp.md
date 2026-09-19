# 0011. Apache-2.0 license; no Mac App Store for MVP; dev-signed builds

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D11, §3, §15

## Context

§3 C2 states the HomeKit entitlement is not permitted in Developer ID (notarized) builds — only development signing or Mac App Store distribution is allowed. §15 details the resulting distribution path: MVP runs a development-signed Catalyst build (Team ID in a gitignored `Local.xcconfig`); open-source users follow the same build-from-source path; Mac App Store is explicitly deferred to phase 3, with sandbox constraints tracked from day one (§5.4) so that move isn't a rewrite. The TL;DR states the project is "Open source (Apache-2.0). First user is the author."

## Decision

License the project Apache-2.0. Do not target the Mac App Store for MVP. The MVP's only user (the author) runs a development-signed build; open-source users build from source the same way.

## Consequences

### Positive
- Apache-2.0 supports the stated open-source positioning and the "easy to contribute to" goal (goal 5).
- Skipping the Mac App Store for MVP avoids sandboxing work before it's needed, consistent with the single-user MVP scope.
- Documenting the free-vs-paid Apple developer account tradeoff (§15) gives contributors a clear path, since notarized Developer ID distribution is blocked by C2 regardless.

### Negative / risks
- Per C2, there is no path to a notarized, easily-distributable build for non-developers in MVP — every open-source user must build from source with their own Team ID.
- Free developer accounts require re-signing every 7 days, a real maintenance cost the README must document (§15).
- Public non-developer distribution is deferred entirely to phase 3 via the Mac App Store (§15), which will require the sandbox work planned for, but not done, now (§5.4).

## Alternatives considered

- **Developer ID (notarized) distribution** — ruled out directly by C2; the HomeKit entitlement isn't permitted there.
- **Mac App Store at MVP** — rejected as premature; sandboxing is designed for (§5.4) but explicitly deferred to phase 3 (§15).
- **A proprietary/closed license** — rejected against the stated open-source positioning (TL;DR).

## Related

- 0001 (the Catalyst/HomeKit choice that creates the C2 signing constraint in the first place)

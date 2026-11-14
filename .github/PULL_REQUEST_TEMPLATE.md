## Summary

<!-- What does this PR do, and why? A sentence or two. -->

## PRD / DESIGN / ADR sections

<!-- Which docs/PRD.md, docs/DESIGN.md, or docs/adr/*.md sections does this
     implement, touch, or deviate from? -->

## Checklist

- [ ] `swift test` passes for every package touched (`cd Packages/<Package> && swift test`)
- [ ] `swiftformat .` and `swiftlint --strict` are clean
- [ ] No `import HomeKit` outside `Packages/DeviceKit/Sources/HomeKitAdapter/` (`scripts/check-imports.sh` passes)
- [ ] No secrets, API keys, or raw HomeKit device IDs in fixtures, logs, or screenshots
- [ ] An ADR was added under `docs/adr/` for any non-trivial architecture decision
- [ ] A `docs/DECISIONS.md` row was added for any UI/UX decision that deviates from `docs/DESIGN.md`
- [ ] A change to the Flow document, a config field, a capability slug or a template filter updates
      `.claude/skills/sereno-flows/references/` (ADR 0036)
- [ ] Commits follow [Conventional Commits](https://www.conventionalcommits.org/) (see `CONTRIBUTING.md`)

## Screenshots

<!-- Required for any UI-visible change (FlowUI). Before/after, light and dark if relevant. -->

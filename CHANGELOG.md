# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
once it has a first release.

## [Unreleased]

### Added

- Product Requirements Document (`docs/PRD.md`) covering scope, architecture,
  the 11-action specification, the template language, data model, export
  format, canvas UI/UX spec, and roadmap.
- Phase 0 design kit (`mockups/shared/`): design tokens, node styling, theme
  toggle, and sample Flow/event/device data shared across the interactive
  HTML mockups.
- Four interactive mockups (`mockups/01`–`04`): canvas editor, inspector with
  `{{ }}` autocomplete, runs and events drawer, Flows list / devices / data /
  settings.
- `docs/DESIGN.md`: the design specification derived from the mockups.
- ADRs 0001–0013 recording the PRD decision table; 0014–0015 proposed.
- `docs/research/`: HomeKit / Catalyst constraint re-verification (2026-09-19).
- `scripts/lint-mockups.py` and `scripts/screenshot-mockup.sh` for mockup review.

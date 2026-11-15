# Security Policy

## Supported versions

Sereno has not had a release yet (Phase 1: the app is built from source and
dogfooded by its author). There are no supported versions at this time. Once Phase 1 ships an initial
release, this section will list which versions receive security fixes.

## Reporting a vulnerability

Please use [GitHub private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing/privately-reporting-a-security-vulnerability)
on this repository (Security tab → "Report a vulnerability"). Do not open a
public issue for a security report. Other contact: <security contact>
(placeholder: the maintainer has not published a security email yet).

## Scope

In scope:
- The Sereno application itself (FlowEngine, FlowFormat, FlowStore, DeviceKit,
  FlowServices, FlowUI, the App target and its macOSBridge bundle).
- The Webhook trigger's local HTTP listener (`Network.framework` `NWListener`).
- The Credentials store (Keychain-backed secret storage referenced by
  `{{ credentials.name }}`).
- The Flow export format (`.flow.json`) and its parser/validator, including the
  `sereno-validate` command and Flows pasted onto the Flows list (ADR 0036).
- The backup and diagnostics documents and their secret redaction (ADR 0029).

Out of scope:
- Third-party dependencies' own upstream security issues — report those to
  the upstream project directly (we'll still take a report noting the
  version affected).
- The Apple frameworks Sereno builds on (HomeKit, HealthKit-adjacent APIs,
  etc.) — report those to Apple.

## Response time

This project does not yet have a funded, staffed security response process.
Response-time targets will be published here before the first public
release. Until then, expect best-effort review from the maintainer.

## Data handling note

Sereno never sends data off-device on its own. The only network traffic it
initiates is (a) HTTP Request actions and Webhook responses that a Flow
author explicitly configures, and (b) direct HomeKit communication with the
user's own paired accessories. There is no telemetry, no analytics, and no
cloud sync in the MVP.

# Security Policy

## Supported versions

Sereno is pre-release: version 0.5.0, built from source by each user (see
[README](README.md#why-you-must-build-from-source)). There are no binary releases. Security fixes land on `main` only; no older commit or tag gets a backport.

## Reporting a vulnerability

Use [GitHub private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing/privately-reporting-a-security-vulnerability)
on this repository (Security tab → "Report a vulnerability"). It is the only channel. Do not open a public issue,
discussion or pull request for a security report.

Include the commit you built, the steps to reproduce and what an attacker gains. Never include real credentials,
tokens, webhook secrets or HomeKit device identifiers.

## Scope

In scope:

- The Sereno application itself (FlowEngine, FlowFormat, FlowStore, DeviceKit, FlowServices, FlowUI, the App target
  and its macOSBridge bundle).
- The Webhook trigger's HTTP listener: loopback only unless the owner opts out (ADR 0020, ADR 0026).
- The MCP server (ADR 0039): Streamable HTTP on `127.0.0.1:8643`, off by default, one bearer token kept in the
  Keychain, any request carrying an `Origin` header refused, read and author tools only (a saved Flow arrives
  disabled). Turning it on, revealing or copying the token and rotating it are Touch ID gated.
- The approvals listener (ADR 0040): `127.0.0.1:8645`, loopback only with no opt-out, reached by chat buttons through
  a tunnel the owner runs. Every request must pass the vendor's check (Slack HMAC-SHA256 signing secret, Discord
  Ed25519 signature, Teams RS256 JWT) and each answer is accepted once through a one-time token.
- Run Command (ADR 0042): runs only an executable the owner placed in Sereno's Application Scripts folder, which
  Sereno never writes. A file runs only after the owner approved its exact SHA-256 with Touch ID or the account
  password; approval records are HMAC-SHA256 sealed with a Keychain key, and any change to the file needs a new
  approval. No shell: arguments come only from parameters the script's header declares, one value per argv entry,
  with no leading `-` and no credentials. Limits: 1 MiB stdout, an 8 KiB stderr tail, a timeout (default 120 s,
  at most 3,600 s), one run per command and four at once.
- The Touch ID (or account password) confirmations (ADR 0038): arming a Flow that writes to a lock, alarm or garage
  door, opening the webhook to the network, exporting everything or diagnostics, deleting a credential, the MCP
  gestures above and approving a script.
- Multi-home boundaries (ADR 0041): a Flow belongs to one HomeKit home, and Send to Flow, `"any"` and device pickers
  never cross homes. Home names and identifiers are never logged in the clear or exported.
- The Credentials store (Keychain-backed secrets referenced by `{{ credentials.name }}`; ADR 0019).
- The Flow and dashboard documents and their validator, including `sereno-validate` and Flows pasted onto the Flows
  list (ADR 0036), and the backup and diagnostics documents with their secret redaction (ADR 0029).

Out of scope, or by design:

- **A script the owner approved runs with the owner's privileges.** Run Command executes it outside any sandbox; what
  the script does, and what any program it calls does, is the owner's responsibility. A Flow calling an already
  approved script with parameters inside its header's rules is intended behaviour.
- **An attacker who can already run code as the user** (ADR 0038 §5, ADR 0042 §9). Such code can read the database,
  edit the scripts folder or the user's shell profile, and swap a file between Sereno's hash check and execution.
  The Touch ID prompts guard against a person at an unlocked Mac, not against local malware.
- Anything the owner chooses to expose: turning off the webhook's loopback binding, or running a public tunnel to the
  approvals listener (signature checks still apply).
- Third-party dependencies' own upstream issues: report those upstream (a note naming the affected version is still
  welcome here).
- The Apple frameworks Sereno builds on (HomeKit and the rest): report those to Apple.

## Response time

There is no staffed security response process. Expect best-effort review from the maintainer; fixes ship on `main`.

## Data handling note

Sereno never sends data off-device on its own. The only network traffic it initiates is (a) what a Flow explicitly
configures (HTTP Request, Approval messages to a chat channel, Webhook responses, and whatever an
approved Run Command script does) and (b) HomeKit communication with the
user's own accessories. There is no telemetry, no analytics and no cloud sync.

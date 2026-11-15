// SensitiveActionConfirmer — the Touch ID / password dialog behind `HostServices.confirmSensitiveAction` (ADR 0038
// §4). The only `import LocalAuthentication` in the repo (`scripts/check-imports.sh`). A fresh `LAContext` per prompt,
// so no earlier success is reused; `deviceOwnerAuthentication`, so a Mac without Touch ID falls back to the account
// password and an Apple Watch counts. Every error (cancel, fallback declined, lockout, no policy) is `false`. A
// refusal is logged as a count only, never with the reason (which names a Flow, device or credential).

import Foundation
import LocalAuthentication
import os

@MainActor
final class SensitiveActionConfirmer {
    private static let logger = Logger(subsystem: "sereno.app", category: "host")

    /// Refused or failed prompts since launch, for the log line.
    private var refusals = 0
    /// A prompt is up; a second request (another window) is refused without asking (ADR 0038 §2).
    private var prompting = false

    /// Whether the Mac can evaluate the device-owner policy now (Touch ID, or the account password).
    func canEvaluate() -> Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    /// Shows the system dialog with `reason` after "Sereno is trying to" and returns whether the owner confirmed.
    func confirm(reason: String) async -> Bool {
        guard !prompting else {
            refused()
            return false
        }
        prompting = true
        defer { prompting = false }
        let context = LAContext()
        let confirmed: Bool
        do {
            confirmed = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            confirmed = false
        }
        if !confirmed {
            refused()
        }
        return confirmed
    }

    private func refused() {
        refusals += 1
        let count = refusals
        Self.logger.notice("sensitive confirmation refused, \(count, privacy: .public) this launch")
    }
}

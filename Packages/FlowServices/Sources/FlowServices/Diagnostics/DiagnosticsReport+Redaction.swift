// DiagnosticsReport+Redaction — every free-text field of a report through `SecretRedactor` (ADR 0029 §3).

import FlowFormat

public extension SecretRedactor {
    /// `report` with Flows, settings, messages, run errors, log lines and section errors redacted. Ids, slugs,
    /// counts, dates and device names are kept.
    func redact(_ report: DiagnosticsReport) -> DiagnosticsReport {
        var result = report
        result.flows = report.flows.map(redact)
        result.settings = redact(.object(report.settings)).objectValue ?? [:]
        result.runtime.stateMessage = report.runtime.stateMessage.map(redact)
        result.runtime.webhook = redact(report.runtime.webhook)
        result.runtime.homeKit?.lastError = report.runtime.homeKit?.lastError.map(redact)
        result.runtime.triggerIssues = report.runtime.triggerIssues.map { issue in
            var copy = issue
            copy.message = redact(issue.message)
            return copy
        }
        result.runs = report.runs.map { run in
            var copy = run
            copy.errorMessage = run.errorMessage.map(redact)
            return copy
        }
        result.log = report.log.map { entry in
            var copy = entry
            copy.message = redact(entry.message)
            return copy
        }
        result.logCollectionError = report.logCollectionError.map(redact)
        result.errors = report.errors.map(redact)
        return result
    }
}

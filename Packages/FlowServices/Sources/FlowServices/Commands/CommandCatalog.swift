// CommandCatalog — the scripts folder joined with approvals and run states, and the one place a command is run
// (ADR 0042 §3, §6, §7, §8).
//
// One actor per `AppRuntime`, built in its `init` so the busy and abandoned sets outlive a stop/start (a timed-out
// script keeps running whatever the runtime does). The approval store is attached by `start()` and detached by
// `stop()`; while detached every read sees no approval and every write throws, so nothing runs (fail closed).
// Never logs a parameter value, argv, stdout, stderr, header text or file contents; slugs only `.private`.

import FlowEngine
import Foundation
import os

/// Scans, approves, revokes and runs commands (ADR 0042 §3).
actor CommandCatalog {
    /// At most this many commands run at once across the app; another waits for a slot within its own timeout
    /// (ADR 0042 §6). An abandoned run keeps its slot until it really exits.
    static let maxConcurrentRuns = 4
    static let logger = Logger(subsystem: "sereno.services", category: "commands")

    let host: any CommandHost
    private let approvals: CommandApprovals
    private let onChange: @Sendable () -> Void
    private var store: any CommandApprovalStore = UnavailableCommandApprovalStore()
    private var states: [String: CommandRunState] = [:]
    private var activeRuns = 0
    private var runningScan: (id: Int, task: Task<CommandCatalogSnapshot, Never>)?
    private var queuedScan: Task<CommandCatalogSnapshot, Never>?
    /// The last queued approval write (``serialized(_:)``).
    private var writeTail: Task<Void, Never> = Task {}
    private var slotWaiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []
    /// When each run of this session finished and whether it failed, pruned to 24 h (diagnostics counts).
    private var recentRuns: [(at: Date, failed: Bool)] = []

    init(
        host: any CommandHost,
        keys: any CommandApprovalKeyStore,
        onChange: @escaping @Sendable () -> Void = {}
    ) {
        self.host = host
        approvals = CommandApprovals(keys: keys)
        self.onChange = onChange
    }

    /// Uses `store` from now on; `nil` detaches (fail closed).
    func attach(_ store: (any CommandApprovalStore)?) {
        self.store = store ?? UnavailableCommandApprovalStore()
    }

    // MARK: - Reading

    /// Rescans the folder and joins approvals (MAC-checked) and run states. Coalesced (security review 2026-12-06,
    /// L2: the bridge lists and hashes on the main thread): a call made while a scan runs waits for one more scan
    /// that starts after it, shared by every call made meanwhile, so a burst costs at most two scans and nobody
    /// gets a result older than their call.
    func snapshot() async -> CommandCatalogSnapshot {
        if let queuedScan {
            waitingCallers += 1
            return await queuedScan.value
        }
        if let running = runningScan {
            waitingCallers += 1
            let next = Task {
                _ = await running.task.value
                return await self.startQueuedScan()
            }
            queuedScan = next
            return await next.value
        }
        return await startScan()
    }

    /// Number of folder scans so far, and of calls that waited for a queued scan (tests).
    private(set) var scanCount = 0
    private(set) var waitingCallers = 0

    private func startQueuedScan() async -> CommandCatalogSnapshot {
        queuedScan = nil
        return await startScan()
    }

    private func startScan() async -> CommandCatalogSnapshot {
        scanCount += 1
        let id = scanCount
        let task = Task { await self.scan() }
        runningScan = (id, task)
        let result = await task.value
        if runningScan?.id == id {
            runningScan = nil
        }
        return result
    }

    private func scan() async -> CommandCatalogSnapshot {
        guard await host.isAvailable() else { return .unavailable }
        let files = await host.listScripts()
        let records = await (try? store.commandApprovals()) ?? []
        var valid: Set<String> = []
        for record in records where await approvals.isValid(record) {
            valid.insert(record.slug)
        }
        return await CommandCatalogSnapshot.make(
            folder: host.scriptsFolder(),
            folderExists: host.scriptsFolderExists(),
            files: files,
            approvals: records,
            approvalIsValid: { valid.contains($0.slug) },
            runStates: states
        )
    }

    /// The row for `slug`, re-read through the host's `O_NOFOLLOW` descriptor; `nil` when there is no command file
    /// with that name.
    func listing(_ slug: String) async -> CommandListing? {
        guard let file = await host.readScript(name: slug), file.name == slug,
              case .command = CommandFileName.classify(name: file.name, kind: file.kind)
        else { return nil }
        let record = try? await store.commandApproval(slug: slug)
        let valid = if let record {
            await approvals.isValid(record)
        } else {
            false
        }
        return .make(file: file, approval: record, approvalIsValid: valid, runState: states[slug] ?? .idle)
    }

    /// The approved bytes of `slug` when its record verifies and the bytes hash to the approved SHA-256.
    func approvedContent(_ slug: String) async -> Data? {
        guard let record = try? await store.commandApproval(slug: slug), await approvals.isValid(record),
              CommandApprovals.sha256(record.content) == record.sha256
        else { return nil }
        return record.content
    }

    /// Diagnostics counts (ADR 0042 §6): never a slug, header, hash or output.
    func counts(now: Date = Date()) async -> DiagnosticsReport.CommandsSummary {
        let snapshot = await snapshot()
        let cutoff = now.addingTimeInterval(-86400)
        let recent = recentRuns.filter { $0.at >= cutoff }
        return DiagnosticsReport.CommandsSummary(
            available: snapshot.available,
            commands: snapshot.commands.count,
            ready: snapshot.commands.count { $0.status == .ready },
            needingApproval: snapshot.commands.count {
                $0.status == .needsApproval || $0.status == .changedSinceApproval
            },
            runs24h: recent.count,
            failures24h: recent.count(where: \.failed)
        )
    }

    // MARK: - Approval

    /// Stores an approval of `slug` at exactly `sha256` (ADR 0042 §7). Re-reads the file first.
    func approve(slug: String, sha256: String, now: Date = Date()) async throws -> CommandApprovalOutcome {
        try await serialized { catalog in try await catalog.approveNow(slug: slug, sha256: sha256, now: now) }
    }

    private func approveNow(slug: String, sha256: String, now: Date) async throws -> CommandApprovalOutcome {
        guard !(store is UnavailableCommandApprovalStore) else { throw CommandApprovalStoreError.unavailable }
        guard let current = await listing(slug) else { return .notFound }
        guard let contents = current.file.contents, current.file.sha256 == sha256 else { return .fileChanged }
        if case .invalid = current.status {
            return .notApprovable(current.status)
        }
        let record = try await approvals.seal(slug: slug, sha256: sha256, approvedAt: now, content: contents)
        try await store.saveCommandApproval(record)
        onChange()
        Self.logger.notice("command approved: \(slug, privacy: .private)")
        let row = CommandListing.make(
            file: current.file, approval: record, approvalIsValid: true, runState: states[slug] ?? .idle
        )
        return .approved(row)
    }

    /// Deletes the approval of `slug`, then rotates the MAC key and re-seals the approvals that remain (security
    /// review 2026-12-06, L1): a saved copy of the deleted row no longer verifies. If the rotation fails, every
    /// approval reads "Needs approval" (the approvals actor is poisoned and the remaining rows are deleted, best
    /// effort) and the error is thrown.
    func revoke(slug: String) async throws {
        try await serialized { catalog in try await catalog.revokeAndRotate(slug: slug) }
    }

    private func revokeAndRotate(slug: String) async throws {
        try await store.revokeCommandApproval(slug: slug)
        defer { onChange() }
        Self.logger.notice("command approval revoked: \(slug, privacy: .private)")
        let current = store
        do {
            let remaining = try await current.commandApprovals()
            let rotated = try await approvals.rotate(remaining: remaining)
            for record in rotated.resealed {
                try await current.saveCommandApproval(record)
            }
            for dropped in rotated.dropped {
                try await current.revokeCommandApproval(slug: dropped)
            }
        } catch {
            await approvals.poison()
            for record in await (try? current.commandApprovals()) ?? [] {
                try? await current.revokeCommandApproval(slug: record.slug)
            }
            Self.logger.error("command approval key rotation failed; every approval needs approval again")
            throw error
        }
    }

    /// Runs approval writes one at a time, so an approve sealed with the old key cannot land in the middle of a
    /// rotation.
    private func serialized<T: Sendable>(
        _ body: @escaping @Sendable (CommandCatalog) async throws -> T
    ) async throws -> T {
        let previous = writeTail
        let task = Task { [self] in
            await previous.value
            return try await body(self)
        }
        writeTail = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: - Running

    /// The outcome of ``invoke(slug:values:stepTimeoutSeconds:)``: the emitted event or the failure, and the argv
    /// as passed (empty when refused before building it).
    struct Invocation: Sendable {
        var result: Result<JSONValue, RunCommandFailure>
        var arguments: [String]
    }

    /// Runs `slug` with rendered `values` (ADR 0042 §2, §5, §6): catalog lookup, status, argv, busy check, slot,
    /// host run, then the emitted event or the matching failure. Logs one line, slug `.private`.
    func invoke(slug: String, values: [String: JSONValue], stepTimeoutSeconds: Double?) async -> Invocation {
        let clock = ContinuousClock()
        let started = clock.now
        let invocation = await perform(slug: slug, values: values, stepTimeoutSeconds: stepTimeoutSeconds)
        let elapsed = started.duration(to: clock.now)
        let millis = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        switch invocation.result {
        case .success:
            Self.logger.notice("command: \(slug, privacy: .private) ok \(millis, privacy: .public)")
        case let .failure(failure):
            let code = failure.code.rawValue
            Self.logger.notice(
                "command: \(slug, privacy: .private) error \(code, privacy: .public) \(millis, privacy: .public)"
            )
        }
        return invocation
    }

    private func perform(slug: String, values: [String: JSONValue], stepTimeoutSeconds: Double?) async -> Invocation {
        guard await host.isAvailable() else { return Invocation(result: .failure(.unavailable()), arguments: []) }
        guard let row = await listing(slug) else { return Invocation(result: .failure(.unknown(slug)), arguments: []) }
        if let failure = row.status.failure(slug: slug) {
            return Invocation(result: .failure(failure), arguments: [])
        }
        guard let spec = row.spec, let sha = row.file.sha256 else {
            return Invocation(result: .failure(.invalid(slug, line: nil)), arguments: [])
        }
        let built: CommandArguments.Built
        do {
            built = try CommandArguments.build(spec: spec, values: values)
        } catch {
            return Invocation(result: .failure(.parameter(error)), arguments: [])
        }
        let timeout = spec.effectiveTimeout(stepTimeoutSeconds: stepTimeoutSeconds)
        guard states[slug]?.isBusy != true else {
            return Invocation(result: .failure(.busy(slug)), arguments: built.argv)
        }
        states[slug] = .running(since: Date())
        onChange()
        let waitStart = Date()
        guard await acquireSlot(timeout: timeout) else {
            states[slug] = nil
            onChange()
            let failure = RunCommandFailure.timeout(
                slug, seconds: timeout, durationMs: Int(Date().timeIntervalSince(waitStart) * 1000),
                stderr: "", truncated: false
            )
            record(failed: true)
            return Invocation(result: .failure(failure), arguments: built.argv)
        }
        // The slot wait can last the whole timeout: a revoke, an edit or a stop in that time must win. Check again,
        // and require the same bytes the first check approved (security review 2026-12-06, M2).
        if let failure = await recheck(slug: slug, sha256: sha) {
            releaseSlot()
            states[slug] = nil
            onChange()
            return Invocation(result: .failure(failure), arguments: built.argv)
        }
        let remaining = max(0.001, timeout - Date().timeIntervalSince(waitStart))
        let request = ScriptRunRequest(
            name: slug, expectedSHA256: sha, arguments: built.argv, timeoutSeconds: remaining
        )
        let result = await host.run(request)
        if case .timedOut = result.outcome {
            states[slug] = .abandoned(timedOutAt: Date())
            let host = host
            let runID = result.runID
            Task { [weak self] in
                await host.exited(runID: runID)
                await self?.finishAbandoned(slug)
            }
        } else {
            releaseSlot()
            states[slug] = nil
        }
        onChange()
        let mapped = await map(result, request: request, mode: spec.output, built: built, timeout: timeout)
        record(failed: (try? mapped.get()) == nil)
        return Invocation(result: mapped, arguments: built.argv)
    }

    /// `nil` when `slug` is still Ready at `sha256` with a store attached; else the refusal to return.
    private func recheck(slug: String, sha256: String) async -> RunCommandFailure? {
        guard !(store is UnavailableCommandApprovalStore) else { return .notApproved(slug) }
        guard let row = await listing(slug) else { return .unknown(slug) }
        if let failure = row.status.failure(slug: slug) {
            return failure
        }
        guard row.status == .ready, row.file.sha256 == sha256 else { return .changed(slug) }
        return nil
    }

    private func map(
        _ result: ScriptRunResult,
        request: ScriptRunRequest,
        mode: CommandOutputMode,
        built: CommandArguments.Built,
        timeout: Double
    ) async -> Result<JSONValue, RunCommandFailure> {
        let slug = request.name
        let sha = request.expectedSHA256
        let stderrBuffer = result.stderrTail
        // Lossy on purpose: a tail can start mid-sequence (ADR 0042 §6).
        // swiftlint:disable:next optional_data_string_conversion
        let stderr = String(decoding: stderrBuffer, as: UTF8.self)
        let truncated = result.stderrTruncated
        let millis = result.durationMs
        switch result.outcome {
        case .unavailable:
            return .failure(.unavailable())
        case let .refused(code):
            return .failure(Self.refusal(code, slug: slug))
        case .timedOut:
            return .failure(.timeout(slug, seconds: timeout, durationMs: millis, stderr: stderr, truncated: truncated))
        case let .completed(exit):
            if exit.identityChanged {
                // The same revoke as the button's, key rotation included (security review 2026-12-06, L1).
                try? await revoke(slug: slug)
                return .failure(.changedDuringRun(slug, durationMs: millis))
            }
            let exitCode = exit.exitStatus ?? (exit.succeeded ? 0 : nil)
            if result.stdoutOverflowed {
                return .failure(.outputTooLarge(
                    slug, exitCode: exitCode, durationMs: millis, stderr: stderr, truncated: truncated
                ))
            }
            guard exit.succeeded else {
                return .failure(.failed(
                    slug,
                    exitCode: exitCode,
                    durationMs: millis,
                    stderr: stderr,
                    truncated: truncated
                ))
            }
            guard let output = CommandOutput.value(of: result.stdout, mode: mode) else {
                return .failure(.outputInvalid(
                    slug, exitCode: exitCode, durationMs: millis, stderr: stderr, truncated: truncated
                ))
            }
            var event: [String: JSONValue] = [
                "command": .string(slug),
                "params": .object(built.params),
                "exit_code": exitCode.map { .number(Double($0)) } ?? .null,
                "output": output,
                "stderr": .string(stderr),
                "stderr_truncated": .bool(truncated),
                "duration_ms": .number(Double(millis)),
                "started_at": .string(Date.ISO8601FormatStyle().format(result.startedAt)),
                "file_sha256": .string(sha),
            ]
            if !built.ignoredKeys.isEmpty {
                event["warnings"] = .array(built.ignoredKeys.map {
                    .string("The script has no parameter “\($0)”. It is ignored.")
                })
            }
            return .success(.object(event))
        }
    }

    static func refusal(_ code: RunCommandErrorCode, slug: String) -> RunCommandFailure {
        switch code {
        case .unknown: .unknown(slug)
        case .changed: .changed(slug)
        case .notExecutable: .notExecutable(slug)
        case .invalid: .invalid(slug, line: nil)
        case .unavailable: .unavailable()
        case .notApproved: .notApproved(slug)
        case .busy: .busy(slug)
        default: RunCommandFailure(code: code, message: "“\(slug)” could not be started.")
        }
    }

    /// The run state of `slug` (tests, Settings).
    func runState(_ slug: String) -> CommandRunState {
        states[slug] ?? .idle
    }

    private func record(failed: Bool) {
        let now = Date()
        recentRuns.append((now, failed))
        let cutoff = now.addingTimeInterval(-86400)
        recentRuns.removeAll { $0.at < cutoff }
    }

    private func finishAbandoned(_ slug: String) {
        releaseSlot()
        if case .abandoned = states[slug] {
            states[slug] = nil
        }
        onChange()
    }

    // MARK: - Slots

    private func acquireSlot(timeout: Double) async -> Bool {
        if activeRuns < Self.maxConcurrentRuns {
            activeRuns += 1
            return true
        }
        let id = UUID()
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            await self?.expireWaiter(id)
        }
        let granted = await withCheckedContinuation { continuation in
            slotWaiters.append((id, continuation))
        }
        timer.cancel()
        return granted
    }

    /// Hands the slot to the first waiter, else frees it.
    private func releaseSlot() {
        if slotWaiters.isEmpty {
            activeRuns = max(0, activeRuns - 1)
        } else {
            slotWaiters.removeFirst().continuation.resume(returning: true)
        }
    }

    private func expireWaiter(_ id: UUID) {
        guard let index = slotWaiters.firstIndex(where: { $0.id == id }) else { return }
        slotWaiters.remove(at: index).continuation.resume(returning: false)
    }
}

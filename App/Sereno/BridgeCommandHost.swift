// BridgeCommandHost.swift — Run Command's `CommandHost` over the macOSBridge v6 members (ADR 0042 §3, §6).
//
// The bridge (`App/macOSBridge/ScriptsFolder.swift`) lists, hashes and starts scripts; this file owns the pipes. Per
// run it makes two `Pipe`s, hands the write ends to the bridge, closes its own copies once the bridge has started
// the task, and reads both read ends WHILE the script runs (a script that prints more than a pipe buffer would
// otherwise block forever) with the ADR 0042 §6 caps: stdout up to 1 MiB (one byte more closes the read end, so the
// script gets SIGPIPE), the last 8 KiB of stderr with reading stopped at 4 MiB. On timeout both read ends are closed
// and the run is kept as abandoned until the bridge's completion finally fires; `exited(runID:)` waits for that. The
// script cannot be killed (ADR 0042 §2). Nothing here logs arguments, output, file contents or a slug.

import FlowEngine
import FlowServices
import Foundation
import os
import Synchronization

// MARK: - The bridge, on the main actor

/// The macOSBridge's v6 members. The bridge is main-actor only and its existential is not `Sendable`, so the actor
/// below reaches it through this main-actor class.
@MainActor
final class ScriptsBridgeClient {
    enum Start {
        case started
        case refused(String)
        case unavailable
    }

    private let bridge: (any MacBridgeProtocol)?

    init(bridge: (any MacBridgeProtocol)?) {
        self.bridge = bridge
    }

    /// Every v6 member is present (an older bundle lacks them: `command_unavailable`).
    var isAvailable: Bool {
        guard let bridge else { return false }
        let selectors = [
            #selector(MacBridgeProtocol.applicationScriptsDirectory),
            #selector(MacBridgeProtocol.scriptsListing),
            #selector(MacBridgeProtocol.readUserScript(_:)),
            #selector(MacBridgeProtocol
                .runUserScript(_:expectedSHA256:arguments:standardOutput:standardError:completion:)),
            #selector(MacBridgeProtocol.revealScript(_:)),
            #selector(MacBridgeProtocol.openScriptsFolder),
        ]
        return selectors.allSatisfy { bridge.responds(to: $0) }
    }

    func folder() -> URL? {
        guard isAvailable, let bridge else { return nil }
        return bridge.applicationScriptsDirectory?()
    }

    func listing() -> [ScriptFile] {
        guard isAvailable, let bridge else { return [] }
        return (bridge.scriptsListing?() ?? []).compactMap(ScriptFile.init(bridgeEntry:))
    }

    func read(name: String) -> ScriptFile? {
        guard isAvailable, let bridge, let entry = bridge.readUserScript?(name) else { return nil }
        return ScriptFile(bridgeEntry: entry)
    }

    func start(
        _ request: ScriptRunRequest,
        standardOutput: FileHandle,
        standardError: FileHandle,
        onExit: @escaping @Sendable (ScriptExit) -> Void
    ) -> Start {
        guard isAvailable, let bridge else { return .unavailable }
        let refusal = bridge.runUserScript?(
            request.name,
            expectedSHA256: request.expectedSHA256,
            arguments: request.arguments,
            standardOutput: standardOutput,
            standardError: standardError,
            completion: { result in onExit(ScriptExit(bridgeCompletion: result)) }
        )
        // Optional chaining flattens "member missing" into `nil`; `isAvailable` above already ruled that out.
        return refusal.map(Start.refused) ?? .started
    }

    func reveal(name: String) {
        guard isAvailable else { return }
        bridge?.revealScript?(name)
    }

    func openFolder() {
        guard isAvailable else { return }
        bridge?.openScriptsFolder?()
    }
}

// MARK: - The host

/// `CommandHost` for the app (ADR 0042 §3). Passed to `AppRuntime(commandHost:)` by `RuntimeHost`.
actor BridgeCommandHost: CommandHost {
    private static let logger = Logger(subsystem: "sereno.app", category: "commands")
    /// After the script exits, how long the readers may still drain what it left in the pipes. A script that
    /// leaves a background child holding stdout would otherwise keep the run open until its timeout.
    private static let drainGrace = Duration.seconds(2)

    private let client: ScriptsBridgeClient
    /// Timed-out runs whose completion has not fired yet (ADR 0042 §6 "abandoned set").
    private var abandoned: [UUID: OneShot<ScriptExit>] = [:]

    init(client: ScriptsBridgeClient) {
        self.client = client
    }

    func isAvailable() async -> Bool {
        await client.isAvailable
    }

    func scriptsFolder() async -> URL? {
        await client.folder()
    }

    func scriptsFolderExists() async -> Bool {
        guard let folder = await client.folder() else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func listScripts() async -> [ScriptFile] {
        await client.listing()
    }

    func readScript(name: String) async -> ScriptFile? {
        await client.read(name: name)
    }

    func run(_ request: ScriptRunRequest) async -> ScriptRunResult {
        let startedAt = Date()
        let clock = ContinuousClock()
        let start = clock.now
        let output = OutputCollector(limits: request.limits)
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdoutReader = PipeReader(stdoutPipe.fileHandleForReading, label: "sereno.commands.stdout") {
            output.appendStdout($0)
        }
        let stderrReader = PipeReader(stderrPipe.fileHandleForReading, label: "sereno.commands.stderr") {
            output.appendStderr($0)
        }
        let exit = OneShot<ScriptExit>()
        let started = await client.start(
            request,
            standardOutput: stdoutPipe.fileHandleForWriting,
            standardError: stderrPipe.fileHandleForWriting,
            onExit: { exit.resolve($0) }
        )
        // The task holds its own copies now; ours must close or EOF never comes.
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()

        func result(_ outcome: ScriptRunResult.Outcome) -> ScriptRunResult {
            let snapshot = output.snapshot()
            let elapsed = clock.now - start
            return ScriptRunResult(
                runID: request.runID,
                outcome: outcome,
                stdout: snapshot.stdout,
                stdoutOverflowed: snapshot.stdoutOverflowed,
                stderrTail: snapshot.stderrTail,
                stderrTruncated: snapshot.stderrTruncated,
                startedAt: startedAt,
                duration: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            )
        }

        switch started {
        case .unavailable:
            stdoutReader?.cancel()
            stderrReader?.cancel()
            return ScriptRunResult(runID: request.runID, outcome: .unavailable, startedAt: startedAt)
        case let .refused(code):
            stdoutReader?.cancel()
            stderrReader?.cancel()
            let reason = RunCommandErrorCode(rawValue: code) ?? .unknown
            return ScriptRunResult(runID: request.runID, outcome: .refused(reason), startedAt: startedAt)
        case .started:
            break
        }

        let deadline = start + .milliseconds(Int64(max(0, request.timeoutSeconds) * 1000))
        guard let finished = await exit.value(until: deadline) else {
            stdoutReader?.cancel()
            stderrReader?.cancel()
            abandoned[request.runID] = exit
            let count = abandoned.count
            Self.logger.notice("command run timed out; \(count, privacy: .public) still running")
            return result(.timedOut)
        }
        let drainDeadline = min(deadline, clock.now + Self.drainGrace)
        if let stdoutReader {
            _ = await stdoutReader.closed.value(until: drainDeadline)
        }
        if let stderrReader {
            _ = await stderrReader.closed.value(until: drainDeadline)
        }
        stdoutReader?.cancel()
        stderrReader?.cancel()
        return result(.completed(finished))
    }

    func exited(runID: UUID) async {
        guard let exit = abandoned[runID] else { return }
        _ = await exit.value()
        abandoned[runID] = nil
        let count = abandoned.count
        Self.logger.notice("abandoned command run exited; \(count, privacy: .public) still running")
    }

    func reveal(name: String) async {
        await client.reveal(name: name)
    }

    func openFolder() async {
        await client.openFolder()
    }
}

// MARK: - Plumbing

/// A value set once, awaited by any number of tasks; a waiter that is cancelled gets `nil`.
final class OneShot<Value: Sendable>: Sendable {
    private struct State {
        var value: Value?
        var waiters: [UUID: CheckedContinuation<Value?, Never>] = [:]
    }

    private let state = Mutex(State())

    /// Sets the value (only the first call counts) and wakes every waiter.
    func resolve(_ value: Value) {
        let waiters = state.withLock { state -> [CheckedContinuation<Value?, Never>] in
            guard state.value == nil else { return [] }
            state.value = value
            let waiting = Array(state.waiters.values)
            state.waiters = [:]
            return waiting
        }
        for waiter in waiters {
            waiter.resume(returning: value)
        }
    }

    /// The value once set; `nil` only when the waiting task is cancelled.
    func value() async -> Value? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let ready = state.withLock { state -> Value?? in
                    if let value = state.value {
                        return .some(value)
                    }
                    if Task.isCancelled {
                        return .some(nil)
                    }
                    state.waiters[id] = continuation
                    return nil
                }
                if let ready {
                    continuation.resume(returning: ready)
                }
            }
        } onCancel: {
            let waiter = state.withLock { $0.waiters.removeValue(forKey: id) }
            waiter?.resume(returning: nil)
        }
    }

    /// The value if it is set before `deadline`, else `nil`.
    func value(until deadline: ContinuousClock.Instant) async -> Value? {
        let first = await withTaskGroup(of: Value?.self) { group -> Value? in
            group.addTask { await self.value() }
            group.addTask {
                try? await Task.sleep(until: deadline, clock: .continuous)
                return nil
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            return first
        }
        return first ?? state.withLock { $0.value }
    }
}

/// The capped stdout and the stderr tail of one run (ADR 0042 §6), filled from two reader queues.
final class OutputCollector: Sendable {
    struct Snapshot {
        var stdout: Data
        var stdoutOverflowed: Bool
        var stderrTail: Data
        var stderrTruncated: Bool
    }

    private struct State {
        var stdout: CappedOutputBuffer
        var stderr: OutputTailBuffer
    }

    private let state: Mutex<State>

    init(limits: CommandOutputLimits) {
        state = Mutex(State(
            stdout: CappedOutputBuffer(limit: limits.stdoutBytes),
            stderr: OutputTailBuffer(tailLimit: limits.stderrTailBytes, readLimit: limits.stderrReadBytes)
        ))
    }

    /// `false` once stdout passed its cap: the reader closes the read end.
    func appendStdout(_ chunk: Data) -> Bool {
        state.withLock { $0.stdout.append(chunk) }
    }

    /// `false` once stderr reached its read limit: the reader closes the read end.
    func appendStderr(_ chunk: Data) -> Bool {
        state.withLock { $0.stderr.append(chunk) }
    }

    func snapshot() -> Snapshot {
        state.withLock {
            Snapshot(
                stdout: $0.stdout.data, stdoutOverflowed: $0.stdout.overflowed,
                stderrTail: $0.stderr.tail, stderrTruncated: $0.stderr.truncated
            )
        }
    }
}

/// Reads one pipe's read end as data arrives, on its own queue, until EOF, an error, the sink saying stop, or
/// `cancel()`. It owns a duplicate of the descriptor (the pipe's handle is closed at once), and the dispatch
/// source's cancel handler is the only place that closes it, so a cancel while a read is in flight is safe.
final class PipeReader: Sendable {
    private static let chunkBytes = 65536

    /// Resolved when the read end has been closed.
    let closed = OneShot<Bool>()
    private let descriptor: Int32
    private let sink: @Sendable (Data) -> Bool
    private let source = Mutex<(any DispatchSourceRead)?>(nil)

    init?(_ handle: FileHandle, label: String, sink: @escaping @Sendable (Data) -> Bool) {
        let descriptor = fcntl(handle.fileDescriptor, F_DUPFD_CLOEXEC, 0)
        try? handle.close()
        guard descriptor >= 0 else { return nil }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        self.descriptor = descriptor
        self.sink = sink
        let queue = DispatchQueue(label: label)
        source.withLock { slot in
            let readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            readSource.setEventHandler { [self] in drain() }
            readSource.setCancelHandler { [closed] in
                close(descriptor)
                closed.resolve(true)
            }
            slot = readSource
            readSource.activate()
        }
    }

    /// Stops reading and closes the read end (a writer then gets SIGPIPE / EPIPE).
    func cancel() {
        source.withLock { $0?.cancel() }
    }

    private func drain() {
        var buffer = [UInt8](repeating: 0, count: Self.chunkBytes)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                guard sink(Data(buffer[0 ..< count])) else {
                    cancel()
                    return
                }
            } else if count == 0 {
                cancel()
                return
            } else if errno == EAGAIN {
                return
            } else if errno != EINTR {
                cancel()
                return
            }
        }
    }
}

// MARK: - Bridge dictionaries

extension ScriptFile {
    /// One `scriptsListing()` / `readUserScript(_:)` entry (`MacBridgeScriptKey`).
    init?(bridgeEntry entry: [String: Any]) {
        guard let name = entry[MacBridgeScriptKey.name] as? String else { return nil }
        let kind = (entry[MacBridgeScriptKey.kind] as? String).flatMap(Kind.init(rawValue:)) ?? .other
        self.init(
            name: name,
            kind: kind,
            ownerExecutable: entry[MacBridgeScriptKey.ownerExecutable] as? Bool ?? false,
            size: (entry[MacBridgeScriptKey.size] as? NSNumber)?.int64Value ?? 0,
            modifiedAt: (entry[MacBridgeScriptKey.modifiedAt] as? NSNumber)
                .map { Date(timeIntervalSince1970: $0.doubleValue) },
            inode: (entry[MacBridgeScriptKey.inode] as? NSNumber)?.uint64Value ?? 0,
            device: (entry[MacBridgeScriptKey.device] as? NSNumber)?.uint64Value ?? 0,
            sha256: entry[MacBridgeScriptKey.sha256] as? String,
            contents: entry[MacBridgeScriptKey.contents] as? Data
        )
    }
}

extension ScriptExit {
    /// The `runUserScript` completion: an empty dictionary is a normal exit (status 0); an error carries its
    /// domain, code and, when derivable, the status ("Script task exited with status N").
    init(bridgeCompletion result: [String: Any]) {
        let domain = result[MacBridgeScriptKey.errorDomain] as? String
        let code = (result[MacBridgeScriptKey.errorCode] as? NSNumber)?.intValue
        let reason = result[MacBridgeScriptKey.errorReason] as? String
        let failed = domain != nil || code != nil
        let status = (result[MacBridgeScriptKey.exitCode] as? NSNumber)?.intValue
            ?? reason.flatMap(CommandExitStatus.parse(failureReason:))
        self.init(
            succeeded: !failed,
            exitStatus: failed ? status : 0,
            errorDomain: domain,
            errorCode: code,
            identityChanged: result[MacBridgeScriptKey.identityChanged] as? Bool ?? false
        )
    }
}

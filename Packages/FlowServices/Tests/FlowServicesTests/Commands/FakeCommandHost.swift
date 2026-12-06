// FakeCommandHost — a scripts folder in memory for `swift test` (ADR 0042 §3 "FakeCommandHost serves swift test").
// Runs nothing: each `run` answers from a scripted response; a timed-out run stays "running" until the test calls
// `finishAbandoned(_:)`, like a script Sereno cannot kill.

import CryptoKit
import FlowEngine
@testable import FlowServices
import Foundation
import Testing

actor FakeCommandHost: CommandHost {
    typealias Response = @Sendable (ScriptRunRequest) async -> ScriptRunResult

    var available = true
    private(set) var files: [String: ScriptFile] = [:]
    private(set) var requests: [ScriptRunRequest] = []
    private(set) var revealed: [String] = []
    private var response: Response
    private var abandoned: Set<UUID> = []
    private(set) var listCount = 0
    private var listGate: Gate?
    private var exitWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    init(_ files: [ScriptFile] = [], response: @escaping Response = FakeCommandHost.succeed()) {
        self.files = Dictionary(files.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        self.response = response
    }

    /// Makes every later `listScripts()` wait on `gate` after taking its copy of the files.
    func setListGate(_ gate: Gate?) {
        listGate = gate
    }

    func setAvailable(_ value: Bool) {
        available = value
    }

    func put(_ file: ScriptFile) {
        files[file.name] = file
    }

    func setResponse(_ response: @escaping Response) {
        self.response = response
    }

    /// The abandoned run `runID` exits now (its completion handler fired).
    func finishAbandoned(_ runID: UUID) {
        abandoned.remove(runID)
        for waiter in exitWaiters.removeValue(forKey: runID) ?? [] {
            waiter.resume()
        }
    }

    var abandonedRuns: Set<UUID> {
        abandoned
    }

    // MARK: CommandHost

    func isAvailable() -> Bool {
        available
    }

    func scriptsFolder() -> URL? {
        available ? URL(fileURLWithPath: "/Users/example/Library/Application Scripts/com.example.sereno") : nil
    }

    func scriptsFolderExists() -> Bool {
        available
    }

    func listScripts() async -> [ScriptFile] {
        listCount += 1
        let listed = available ? files.values.sorted { $0.name < $1.name } : []
        if let listGate {
            await listGate.wait()
        }
        return listed
    }

    func readScript(name: String) -> ScriptFile? {
        available ? files[name] : nil
    }

    func run(_ request: ScriptRunRequest) async -> ScriptRunResult {
        requests.append(request)
        let result = await response(request)
        if case .timedOut = result.outcome {
            abandoned.insert(request.runID)
        }
        return result
    }

    func exited(runID: UUID) async {
        guard abandoned.contains(runID) else { return }
        await withCheckedContinuation { continuation in
            exitWaiters[runID, default: []].append(continuation)
        }
    }

    func reveal(name: String) {
        revealed.append(name)
    }

    func openFolder() {}

    // MARK: Builders

    static let startedAt = Date(timeIntervalSince1970: 1_796_484_600) // 2026-12-05T15:30:00Z

    static func succeed(stdout: String = "{\"ok\":true}", stderr: String = "", exitStatus: Int? = nil) -> Response {
        { request in
            ScriptRunResult(
                runID: request.runID,
                outcome: .completed(ScriptExit(succeeded: true, exitStatus: exitStatus)),
                stdout: Data(stdout.utf8), stderrTail: Data(stderr.utf8), startedAt: startedAt, duration: 1.25
            )
        }
    }

    static func respond(
        _ outcome: ScriptRunResult.Outcome,
        stdout: String = "",
        overflowed: Bool = false,
        stderr: String = "",
        stderrTruncated: Bool = false
    ) -> Response {
        { request in
            ScriptRunResult(
                runID: request.runID, outcome: outcome, stdout: Data(stdout.utf8), stdoutOverflowed: overflowed,
                stderrTail: Data(stderr.utf8), stderrTruncated: stderrTruncated, startedAt: startedAt, duration: 0.4
            )
        }
    }

    /// A command file with `body` as its contents.
    static func script(_ name: String, _ body: String, executable: Bool = true) -> ScriptFile {
        let data = Data(body.utf8)
        return ScriptFile(
            name: name, kind: .regular, ownerExecutable: executable, size: Int64(data.count),
            inode: 42, device: 1, sha256: Data(SHA256.hash(data: data)).map { String(format: "%02x", $0) }.joined(),
            contents: data
        )
    }

    static let hello = script("hello", """
    #!/bin/zsh
    # sereno: name = Hello
    # sereno: description = Prints the time as JSON
    # sereno: output = json
    exec /bin/date -u '+{"utc":"%Y-%m-%dT%H:%M:%SZ"}'

    """)

    static let speedtest = script("ookla_speedtest", """
    #!/bin/zsh
    # sereno: name = Ookla speed test
    # sereno: output = json
    # sereno: timeout = 120
    # sereno: param server_id = integer, optional, min 1, flag --server-id=
    # sereno: help server_id = An Ookla server number.
    exec /opt/homebrew/bin/speedtest --format=json "$@"

    """)

    static let greet = script("greet", """
    #!/bin/zsh
    # sereno: name = Greet
    # sereno: output = text
    # sereno: timeout = 5
    # sereno: param room = string
    exec /bin/echo "$@"

    """)
}

/// Waits (bounded) for `condition`.
func eventually(
    _ what: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async -> Bool
) async {
    let deadline = ContinuousClock.now + testWaitLimit
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
}

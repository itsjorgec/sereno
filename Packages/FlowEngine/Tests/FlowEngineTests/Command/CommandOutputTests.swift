// CommandOutputTests — stdout parsing, the capped buffers, the exit status and the error object (ADR 0042 §2, §6).

import FlowEngine
import Foundation
import Testing

@Suite("CommandOutput")
struct CommandOutputTests {
    private static func accept(_ buffer: inout CappedOutputBuffer, _ chunk: Data) -> Bool {
        buffer.append(chunk)
    }

    private static func accept(_ buffer: inout OutputTailBuffer, _ chunk: Data) -> Bool {
        buffer.append(chunk)
    }

    @Test("json: one value, whitespace trimmed; anything else is nil (command_output_invalid)")
    func json() {
        let ookla = Data(Array(#"  {"type":"result","download":{"bandwidth":61234567}}"#.utf8) + [0x0A])
        #expect(CommandOutput.value(of: ookla, mode: .json)
            == ["type": "result", "download": ["bandwidth": 61_234_567]])
        #expect(CommandOutput.value(of: Data("42\n".utf8), mode: .json) == 42)
        #expect(CommandOutput.value(of: Data("\"hi\"".utf8), mode: .json) == "hi")
        #expect(CommandOutput.value(of: Data("{} {}".utf8), mode: .json) == nil)
        #expect(CommandOutput.value(of: Data("not json".utf8), mode: .json) == nil)
        #expect(CommandOutput.value(of: Data(" \n\t".utf8), mode: .json) == nil)
        #expect(CommandOutput.value(of: Data(), mode: .json) == nil)
        let deep = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        #expect(CommandOutput.value(of: Data(deep.utf8), mode: .json) == nil, "the JSONValue depth cap applies")
    }

    @Test("text: UTF-8 with invalid bytes replaced and one trailing newline removed; none: null")
    func textAndNone() {
        #expect(CommandOutput.value(of: Data("hello\n\n".utf8), mode: .text) == "hello\n")
        #expect(CommandOutput.value(of: Data("hello".utf8), mode: .text) == "hello")
        #expect(CommandOutput.value(of: Data([0x61, 0xFF]), mode: .text) == "a\u{FFFD}")
        #expect(CommandOutput.value(of: Data("anything".utf8), mode: .none) == .null)
    }

    @Test("CappedOutputBuffer keeps the limit and reports the byte past it")
    func cappedBuffer() {
        var buffer = CappedOutputBuffer(limit: 4)
        #expect(Self.accept(&buffer, Data("ab".utf8)) == true)
        #expect(Self.accept(&buffer, Data("cd".utf8)) == true)
        #expect(!buffer.overflowed)
        #expect(Self.accept(&buffer, Data("e".utf8)) == false)
        #expect(buffer.overflowed)
        #expect(buffer.data == Data("abcd".utf8))
        #expect(Self.accept(&buffer, Data("f".utf8)) == false)
        #expect(buffer.data.count == 4)
        let standard = CommandOutputLimits.standard
        #expect(standard.stdoutBytes == 1_048_576)
        #expect(standard.stderrTailBytes == 8192)
        #expect(standard.stderrReadBytes == 4_194_304)
    }

    @Test("OutputTailBuffer keeps the last bytes and stops at the read limit")
    func tailBuffer() {
        var tail = OutputTailBuffer(tailLimit: 4, readLimit: 10)
        #expect(Self.accept(&tail, Data("abc".utf8)) == true)
        #expect(!tail.truncated)
        #expect(Self.accept(&tail, Data("defg".utf8)) == true)
        #expect(tail.truncated)
        #expect(tail.text == "defg")
        #expect(Self.accept(&tail, Data("hijklmn".utf8)) == false)
        #expect(tail.totalBytes == 10)
        #expect(tail.text == "ghij")
        #expect(Self.accept(&tail, Data("z".utf8)) == false)
        #expect(tail.text == "ghij")
    }

    @Test("Exit status from the failure reason, nil when absent")
    func exitStatus() {
        #expect(CommandExitStatus.parse(failureReason: "Script task exited with status 2") == 2)
        #expect(CommandExitStatus.parse(failureReason: "Script task exited with status 137.") == 137)
        #expect(CommandExitStatus.parse(failureReason: "The operation couldn't be completed.") == nil)
        #expect(CommandExitStatus.parse(failureReason: "Script task exited with status ") == nil)
    }

    @Test("Every error code is in the ADR 0042 §2 table")
    func codes() {
        #expect(RunCommandErrorCode.allCases.map(\.rawValue) == [
            "command_unavailable", "command_unknown", "command_not_approved", "command_changed",
            "command_not_executable", "command_invalid", "command_param_invalid", "credential_misuse", "command_busy",
            "command_timeout", "command_failed", "command_output_invalid", "command_output_too_large",
            "command_changed_during_run",
        ])
    }

    @Test("D-167 messages")
    func messages() {
        let slug = "ookla_speedtest"
        // swiftlint:disable:next large_tuple
        let expected: [(RunCommandFailure, RunCommandErrorCode, String)] = [
            (.unavailable(), .unavailable, "Run Command needs Sereno's macOS helper, which didn't load."),
            (.unknown(slug), .unknown, "No script “ookla_speedtest” in Sereno's scripts folder."),
            (.notApproved(slug), .notApproved, "“ookla_speedtest” needs your approval in Settings › Commands."),
            (
                .changed(slug),
                .changed,
                "“ookla_speedtest” changed since you approved it. Approve it again in Settings › Commands."
            ),
            (.notExecutable(slug), .notExecutable, "“ookla_speedtest” is not executable. Run chmod +x on it."),
            (.invalid(slug, line: 5), .invalid, "“ookla_speedtest” has an invalid header (line 5)."),
            (.invalid(slug, line: nil), .invalid, "“ookla_speedtest” has an invalid header."),
            (
                .parameter(CommandArgumentError(parameter: "server_id", rule: .below(1))),
                .paramInvalid,
                "server_id: Must be 1 or more."
            ),
            (.credentialMisuse(), .credentialMisuse, "A credential can't be passed to a script."),
            (.busy(slug), .busy, "“ookla_speedtest” is still running from an earlier run."),
            (
                .timeout(slug, seconds: 120, durationMs: 120_000, stderr: "", truncated: false),
                .timeout,
                "“ookla_speedtest” didn't finish within 120 s. It may still be running."
            ),
            (
                .failed(slug, exitCode: 2, durationMs: 400, stderr: "", truncated: false),
                .failed,
                "“ookla_speedtest” exited with code 2."
            ),
            (
                .failed(slug, exitCode: nil, durationMs: 400, stderr: "", truncated: false),
                .failed,
                "“ookla_speedtest” failed."
            ),
            (
                .outputInvalid(slug, exitCode: 0, durationMs: 1, stderr: "", truncated: false),
                .outputInvalid,
                "“ookla_speedtest” printed something that isn't JSON."
            ),
            (
                .outputTooLarge(slug, exitCode: nil, durationMs: 1, stderr: "", truncated: false),
                .outputTooLarge,
                "“ookla_speedtest” printed more than 1 MB."
            ),
            (
                .changedDuringRun(slug, durationMs: 1),
                .changedDuringRun,
                "“ookla_speedtest” changed while it ran. Its output was discarded and its approval revoked."
            ),
        ]
        for (failure, code, message) in expected {
            #expect(failure.code == code)
            #expect(failure.message == message)
        }
    }

    @Test("The error object carries exit_code, stderr and duration_ms only when a run happened")
    func errorObject() {
        let notRun = RunCommandFailure.busy("x").actionError
        #expect(notRun.code == "command_busy")
        #expect(notRun.details == nil)
        let failed = RunCommandFailure.failed("x", exitCode: 2, durationMs: 400, stderr: "boom", truncated: true)
            .actionError
        #expect(failed.details == ["exit_code": 2, "duration_ms": 400, "stderr": "boom", "stderr_truncated": true])
        let unknownStatus = RunCommandFailure.changedDuringRun("x", durationMs: 9).actionError
        #expect(unknownStatus.details == ["exit_code": .null, "duration_ms": 9])
        let bare = RunCommandFailure(code: .failed, message: "m", stderr: "e", durationMs: 1).actionError
        #expect(bare.details?["stderr_truncated"] == false)
        let event = RunError(code: failed.code, message: failed.message, action: "speedtest", details: failed.details)
            .event
        #expect(event["error"]?["exit_code"] == 2)
        #expect(event["error"]?["code"] == "command_failed")
        #expect(event["error"]?["action"] == "speedtest")
    }

    @Test("RunError details never override code, message or action")
    func detailsDoNotOverride() {
        let error = RunError(code: "c", message: "m", details: ["code": "x", "message": "y", "action": "z", "n": 1])
        #expect(error.event == ["error": ["code": "c", "message": "m", "n": 1]])
        #expect(RunError(code: "c", message: "m").event == ["error": ["code": "c", "message": "m"]])
    }
}

// RunCommandConfigTests — the Run Command config's document rules (ADR 0042 §2, §10).

import FlowEngine
import Testing

@Suite("RunCommandConfig")
struct RunCommandConfigTests {
    @Test("The speed-test step decodes; params default to empty")
    func decodes() throws {
        let config = try #require(RunCommandConfig(config: ["command": "ookla_speedtest", "params": [:]]))
        #expect(config.command == "ookla_speedtest")
        #expect(config.params.isEmpty)
        let withParams = try #require(RunCommandConfig(config: [
            "command": "ping", "params": ["host": "{{ trigger.host }}", "count": 3, "verbose": true, "gone": .null],
            "timeout_seconds": 30, "on_error": "continue",
        ]))
        #expect(withParams.params == ["host": "{{ trigger.host }}", "count": 3, "verbose": true])
        #expect(ConfigCheck.isClean(RunCommandConfig.self, ["command": "hello"]))
        #expect(ActionType.runCommand.configType.actionType == .runCommand)
    }

    @Test("command is required and must be a slug")
    func command() {
        #expect(ConfigCheck.only(RunCommandConfig.self, [:]) == ConfigIssue(field: "command", message: "is required."))
        #expect(ConfigCheck.only(RunCommandConfig.self, ["command": " "])?.message == "must not be empty.")
        #expect(ConfigCheck.only(RunCommandConfig.self, ["command": 3])?.message == "expected a string, got number.")
        for bad in ["speedtest.sh", "My-Script", "{{ trigger.cmd }}", "a b"] {
            #expect(ConfigCheck.only(RunCommandConfig.self, ["command": .string(bad)])?.message
                == "must be a script name: lowercase letters, digits and _, starting with a letter, at most 48 "
                + "characters; got \"\(bad)\".")
        }
    }

    @Test("params: an object of scalars under valid ids, never a credential")
    func params() {
        #expect(ConfigCheck.only(RunCommandConfig.self, ["command": "x", "params": "a"])?.message
            == "expected an object, got string.")
        #expect(ConfigCheck.fields(RunCommandConfig.self, [
            "command": "x", "params": ["Bad": 1, "list": [1], "obj": ["a": 1], "ok": "y"],
        ]) == [#"params["Bad"]"#, #"params["list"]"#, #"params["obj"]"#])
        let credential = ConfigCheck.only(RunCommandConfig.self, [
            "command": "x", "params": ["token": "{{ credentials.api }}"],
        ])
        #expect(credential == ConfigIssue(field: #"params["token"]"#, message: RunCommandConfig.credentialMessage))
        #expect(ConfigCheck.fields(RunCommandConfig.self, ["command": "x", "params": ["t": "$credential:api"]])
            == [#"params["t"]"#])
        #expect(RunCommandConfig.credentialFields(in: [
            "command": "x", "params": ["b": "$credential:a", "a": "{{ credentials.k }}", "c": "plain", "d": 1],
        ]) == [#"params["a"]"#, #"params["b"]"#])
        #expect(RunCommandConfig.credentialFields(in: ["command": "x"]).isEmpty)
    }

    @Test("Declared output shape is the ADR 0042 §2 event")
    func shape() {
        #expect(ConfigCheck.keys(RunCommandConfig.declaredOutputShape) == [
            "command", "params", "exit_code", "output", "stderr", "stderr_truncated", "duration_ms", "started_at",
            "file_sha256",
        ])
    }
}

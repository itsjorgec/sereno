// ExecutorSupport — config decoding shared by the built-in executors (PRD §7, ADR 0023 §5).

extension ActionError {
    /// Decodes `action`'s config through its typed ``ActionConfig`` (task 3.1), or throws `invalid_config`
    /// naming every issue's field — never a value (ADR 0022 §7).
    static func decode<Config: ActionConfig>(_: Config.Type, from action: Action) throws(ActionError) -> Config {
        if let config = Config(config: action.config) {
            return config
        }
        let issues = Config.issues(in: action.config).map { "\($0.field) \($0.message)" }
        throw ActionError(
            code: RunnerCode.invalidConfig,
            message: "The \(Config.actionType.label) config is invalid: " + issues.joined(separator: "; ")
        )
    }
}

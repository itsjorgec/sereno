// ActionConfigs — the dispatch from `ActionType` to its typed config (PRD §7.3, ADR 0023 §5).

/// Entry points over every action type's ``ActionConfig`` conformer (PRD §7.3), dispatched through
/// ``ActionType/configType``.
public enum ActionConfigs {
    /// Every structural problem in `action`'s config (PRD §8 "validated at edit time"). Template syntax is
    /// checked separately by `Flow.validate()` (ADR 0022 §6).
    public static func issues(for action: Action) -> [ConfigIssue] {
        action.type.configType.issues(in: action.config)
    }

    /// The declared event shape of `type` (PRD §7 "Emits", DESIGN §8 autocomplete before any run).
    public static func declaredOutputShape(for type: ActionType) -> JSONValue {
        type.configType.declaredOutputShape
    }

    /// The declared event shape of `action` with its config (ADR 0033 §3): a Device Action in `get` mode emits
    /// readings, not the write result. For every other type it is the type's static shape.
    public static func declaredOutputShape(for action: Action) -> JSONValue {
        action.type.configType.declaredOutputShape(for: action.config)
    }
}

public extension ActionType {
    /// The typed config of this type (PRD §7.3). The switch is exhaustive, so adding a type fails to compile until
    /// its config exists.
    var configType: any ActionConfig.Type {
        switch self {
        case .deviceEvent: DeviceEventConfig.self
        case .schedule: ScheduleConfig.self
        case .webhook: WebhookConfig.self
        case .httpRequest: HTTPRequestConfig.self
        case .deviceAction: DeviceActionConfig.self
        case .condition: ConditionConfig.self
        case .transform: TransformConfig.self
        case .delay: DelayConfig.self
        case .store: StoreConfig.self
        case .notify: NotifyConfig.self
        case .sendToFlow: SendToFlowConfig.self
        case .approval: ApprovalConfig.self
        case .runCommand: RunCommandConfig.self
        }
    }
}

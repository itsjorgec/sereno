// FlowFormat — the `.flow.json` export/import contract (PRD §10, ADR 0009).
import FlowEngine

public enum FlowFormat {
    /// `format` field of every export.
    public static let formatIdentifier = "APP_NAME.flow"
    /// `format_version` produced by this build; readers accept `1...formatVersion`.
    public static let formatVersion = 1
}

// Port — the labelled output ports an edge can leave from (PRD §7, DESIGN §3, D-02).

/// An action's output port. Every action emits on `default` except `condition`, which routes to
/// `true` or `false` (PRD §7.2 A3), and `approval`, which routes to `approved` or `denied` (ADR 0040 §2);
/// `error` exists on every non-trigger action and carries the error event (PRD §7, D-02).
public enum Port: String, CaseIterable, Sendable, Codable {
    /// The single output of every type but `condition` (PRD §7).
    case `default`
    /// The `condition` pass port (PRD §7.2 A3).
    case `true`
    /// The `condition` fail port (PRD §7.2 A3).
    case `false`
    /// The error port present on every non-trigger action (PRD §7, D-02).
    case error
    /// The `approval` port taken when a person approves, or on a timeout with `on_timeout: approved`
    /// (ADR 0040 §2).
    case approved
    /// The `approval` port taken when a person denies, or on a timeout with `on_timeout: denied` (ADR 0040 §2).
    case denied
}

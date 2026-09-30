// FlowProvider — how the runner finds a Flow by slug or id (PRD §7.2 A8; ADR 0006, ADR 0023 §4).

/// The Flow library as the runner sees it: Send to Flow's `target_flow` is a slug, run records carry ids
/// (PRD §7.2 A8, §9.1). `FlowStore` implements it over SQLite; ``InMemoryFlowProvider`` serves tests.
public protocol FlowProvider: Sendable {
    /// The Flow whose slug is `slug`, or `nil` when there is none.
    func flow(slug: Slug) async throws -> Flow?
    /// The Flow whose id is `id`, or `nil` when there is none.
    func flow(id: FlowID) async throws -> Flow?
}

/// A ``FlowProvider`` over an in-memory set of Flows, for tests and previews.
public actor InMemoryFlowProvider: FlowProvider {
    private var flows: [FlowID: Flow] = [:]

    public init(_ flows: [Flow] = []) {
        for flow in flows {
            self.flows[flow.id] = flow
        }
    }

    /// Adds `flow`, replacing any Flow with the same id.
    public func add(_ flow: Flow) {
        flows[flow.id] = flow
    }

    /// Removes the Flow with `id`, if any.
    public func remove(id: FlowID) {
        flows[id] = nil
    }

    public func flow(slug: Slug) -> Flow? {
        flows.values.first { $0.slug == slug }
    }

    public func flow(id: FlowID) -> Flow? {
        flows[id]
    }
}

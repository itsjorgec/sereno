// FlowProvider — how the runner finds a Flow by slug or id (PRD §7.2 A8; ADR 0006, ADR 0023 §4).

/// The Flow library as the runner sees it: Send to Flow's `target_flow` is a slug, run records carry ids
/// (PRD §7.2 A8, §9.1). `FlowStore` implements it over SQLite; ``InMemoryFlowProvider`` serves tests.
public protocol FlowProvider: Sendable {
    /// A Flow whose slug is `slug` in any home, or `nil` when there is none. Slugs are unique per home only
    /// (ADR 0041 §3), so with several homes this may pick any of them; use ``flow(slug:in:)``.
    func flow(slug: Slug) async throws -> Flow?
    /// The Flow whose slug is `slug` in the home `home` (`nil` = the Flows with no home), or `nil` (ADR 0041 §3).
    /// What Send to Flow resolves `target_flow` with, in the caller's home.
    func flow(slug: Slug, in home: HomeID?) async throws -> Flow?
    /// The Flow whose id is `id`, or `nil` when there is none.
    func flow(id: FlowID) async throws -> Flow?
    /// The Flow `id` as it was at `version` (`flow_versions`, PRD §9.1), what a resumed run continues with
    /// (ADR 0040 §3); `nil` when that version is gone.
    func flow(id: FlowID, version: Int) async throws -> Flow?
}

public extension FlowProvider {
    /// Defaults to ``flow(slug:)`` when that Flow's home is `home`, else `nil`: exact while slugs are unique across
    /// the whole library (one home, or none), so a provider written before ADR 0041 keeps working. A provider over
    /// several homes implements it.
    func flow(slug: Slug, in home: HomeID?) async throws -> Flow? {
        guard let flow = try await flow(slug: slug), flow.homeID == home else { return nil }
        return flow
    }

    /// Defaults to the current Flow when its version is `version`, else `nil`.
    func flow(id: FlowID, version: Int) async throws -> Flow? {
        guard let flow = try await flow(id: id), flow.version == version else { return nil }
        return flow
    }
}

/// A ``FlowProvider`` over an in-memory set of Flows, for tests and previews.
public actor InMemoryFlowProvider: FlowProvider {
    private var flows: [FlowID: Flow] = [:]
    private var versions: [FlowID: [Int: Flow]] = [:]

    public init(_ flows: [Flow] = []) {
        for flow in flows {
            self.flows[flow.id] = flow
            versions[flow.id, default: [:]][flow.version] = flow
        }
    }

    /// Adds `flow`, replacing any Flow with the same id; earlier versions stay readable by version.
    public func add(_ flow: Flow) {
        flows[flow.id] = flow
        versions[flow.id, default: [:]][flow.version] = flow
    }

    /// Removes the Flow with `id` and its versions, if any.
    public func remove(id: FlowID) {
        flows[id] = nil
        versions[id] = nil
    }

    public func flow(slug: Slug) -> Flow? {
        flows.values.first { $0.slug == slug }
    }

    /// `async throws` like the requirement, so a call on the actor itself picks this, not the extension's default.
    public func flow(slug: Slug, in home: HomeID?) async throws -> Flow? {
        flows.values.first { $0.slug == slug && $0.homeID == home }
    }

    public func flow(id: FlowID) -> Flow? {
        flows[id]
    }

    public func flow(id: FlowID, version: Int) -> Flow? {
        versions[id]?[version]
    }
}

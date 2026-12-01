// AppRuntime+Triggers — registering each enabled Flow's triggers with its source, and starting runs from their
// fires (PRD §7.1 T1–T3; ADR 0023 §5, ADR 0024, ADR 0025 §3, ADR 0026 §3, §6).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowStore
import Foundation

public extension AppRuntime {
    /// Re-registers `flow`'s triggers after a save (ADR 0026 §6): its current registrations and issues are
    /// dropped, then — when the Flow is enabled — every enabled trigger is registered from `flow` as given.
    func apply(flow: Flow) async {
        let wasEnabled = known[flow.id]?.enabled == true
        known[flow.id] = KnownFlow(slug: flow.slug.rawValue, enabled: flow.enabled, home: flow.homeID)
        guard let system else { return }
        if wasEnabled, !flow.enabled {
            // Turned off (the switch, a save, an import replacing it): its open questions are withdrawn and its
            // waiting runs end `flow_disabled`, so a question never acts on the home after the owner said stop.
            await system.approvals.cancel(flowID: flow.id, reason: .flowDisabled)
        }
        await unregister(flow.id, in: system)
        if flow.enabled {
            await register(flow, in: system)
        }
        if flow.homeID == nil, flowsLoaded, await !system.hub.homes.isEmpty {
            // Saved without a home while homes are known (an editor save of a Flow made before HomeKit answered):
            // the assignment pass gives it one and applies it again (ADR 0041 §10).
            await syncHomes(system)
        }
    }

    /// Stops tracking a deleted Flow: its triggers are unregistered and it leaves the counts.
    func forget(flowID: FlowID) async {
        known[flowID] = nil
        guard let system else { return }
        await system.approvals.forget(flowID: flowID)
        await unregister(flowID, in: system)
    }

    /// Saves the Flow with `enabled` flipped and applies it (PRD §11 Flow toggle); returns the saved Flow.
    ///
    /// - Throws: ``AppRuntimeUIError/webhookPathTaken(_:)`` when turning on a Flow whose Webhook path another Flow
    ///   of any home already uses, enabled or not (ADR 0041 §3: one listener, `/hooks/<path>` carries no home).
    @discardableResult
    func setEnabled(flowID: FlowID, enabled: Bool) async throws -> Flow {
        guard let system else { throw AppRuntimeError.notRunning }
        guard var flow = try await system.flows.flow(id: flowID) else { throw AppRuntimeError.flowNotFound(flowID) }
        if enabled, let taken = try await webhookPathsTaken(by: flow, in: system).first {
            throw AppRuntimeUIError.webhookPathTaken(taken)
        }
        flow.enabled = enabled
        let saved = try await system.flows.save(flow, at: clock.now)
        await apply(flow: saved)
        return saved
    }

    /// `--run-fixture` (Debug builds only): decodes a `.flow.json`, imports it with `mapping`, saves it (replacing
    /// a stored Flow with the same slug) and applies it; returns the saved Flow (PRD §10). The Flow is saved
    /// disabled, so none of its triggers register, unless `enable` (`--enable-fixture`) asks for it.
    @discardableResult
    func runFixture(url: URL, mapping: DeviceMapping = .init(), enable: Bool) async throws -> Flow {
        guard let system else { throw AppRuntimeError.notRunning }
        let document = try FlowFormat.decode(Data(contentsOf: url))
        var flow = try FlowImporter.flow(from: document, mapping: mapping)
        flow.homeID = await homeForNewFlow()
        if let existing = try await system.flows.flow(slug: flow.slug, in: flow.homeID) {
            flow.id = existing.id
        }
        flow.enabled = enable
        let saved = try await system.flows.save(flow, at: clock.now)
        await apply(flow: saved)
        return saved
    }
}

// MARK: - Webhook paths across homes

extension AppRuntime {
    /// The Webhook paths of `flow` that another stored Flow, of any home and enabled or not, also uses (ADR 0041 §3;
    /// the edit-time twin is `webhook_path_taken` from ``validationContext(for:)``).
    func webhookPathsTaken(by flow: Flow, in system: RuntimeSystem) async throws -> [String] {
        let own = flow.webhookPaths
        guard !own.isEmpty else { return [] }
        let others = try await Set(system.flows.allFlows().filter { $0.id != flow.id }.flatMap(\.webhookPaths))
        return own.filter(others.contains)
    }
}

extension AppRuntime {
    /// The suffix of a generated Webhook secret's name (ADR 0041 §3), or `nil` for the plain
    /// `webhook.<flow slug>.<action slug>`. A Flow keeps the plain name unless another home has a Flow with the same
    /// slug and that Flow is older (created first, then by id): the first Flow keeps the secret its callers already
    /// use, every later one gets `.<home key>`, the first 8 hex digits of the SHA-256 of its home id (never the
    /// home's name). A Flow without a home is keyed `nohome`.
    func webhookCredentialScope(for flow: Flow, in system: RuntimeSystem) async -> String? {
        let flows = await (try? system.flows.allFlows()) ?? []
        let sameSlug = flows.filter { $0.slug == flow.slug && $0.homeID != flow.homeID }
        guard !sameSlug.isEmpty else { return nil }
        let order = { (flow: Flow) in (flow.createdAt ?? .distantFuture, flow.id.description) }
        let oldest = (sameSlug + [flow]).min { order($0) < order($1) }
        guard oldest?.id != flow.id else { return nil }
        Self.logger.notice("webhook secret scoped to home flow=\(flow.slug.rawValue, privacy: .public)")
        return Self.homeKey(flow.homeID)
    }

    /// A short, stable key for a home that reveals nothing about it: 8 hex digits of SHA-256(id).
    static func homeKey(_ home: HomeID?) -> String {
        guard let home else { return "nohome" }
        return ApprovalToken.hash(home.rawValue).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Registration

extension AppRuntime {
    /// A stored Flow as the counts and event lines need it.
    struct KnownFlow {
        var slug: String
        var enabled: Bool
        var home: HomeID?
    }

    /// Loads every stored Flow and registers the triggers of the enabled ones (the launch sequence's last step).
    func reloadFlows() async {
        guard let system else { return }
        let flows: [Flow]
        do {
            flows = try await system.flows.allFlows()
        } catch {
            Self.logger.error("could not load Flows: \(String(describing: error), privacy: .public)")
            return
        }
        for flow in flows {
            await apply(flow: flow)
        }
        flowsLoaded = true
        // Homes the hub already reported while the Flows loaded get their assignment pass now (ADR 0041 §10).
        await syncHomes(system)
    }

    /// The recorder's per-device legacy rewrite changed `ids` in the store (ADR 0034 §7): each is read again and
    /// applied, so its triggers watch the new slug, then ``RuntimeEvent/flowsChangedInStore(_:)`` names the ones
    /// read. Nothing happens while stopped.
    func flowsRewritten(_ ids: [FlowID]) async {
        guard let system else { return }
        var applied: [FlowID] = []
        for id in ids {
            do {
                guard let flow = try await system.flows.flow(id: id) else { continue }
                await apply(flow: flow)
                applied.append(id)
            } catch {
                Self.logger.error("rewritten Flow not reloaded: \(type(of: error), privacy: .public)")
            }
        }
        guard !applied.isEmpty else { return }
        let event = RuntimeEvent.flowsChangedInStore(applied)
        bus.publish(event)
        onEvent?(event)
    }

    func register(_ flow: Flow, in system: RuntimeSystem) async {
        registeredFlows[flow.id] = flow
        for action in flow.actions where action.isTrigger && action.enabled {
            if let message = await registerTrigger(action, of: flow, in: system) {
                issues.append(TriggerIssue(
                    flowID: flow.id,
                    flowSlug: flow.slug.rawValue,
                    actionSlug: action.slug.rawValue,
                    message: message
                ))
            } else {
                registered[flow.id, default: [:]][action.id] = action.type
            }
        }
    }

    /// Registers one trigger with its source; returns the issue message when the source refuses it.
    private func registerTrigger(_ action: Action, of flow: Flow, in system: RuntimeSystem) async -> String? {
        switch action.type {
        case .schedule:
            let now = await clock.now
            let lastFired = await lastFired(action.id, of: flow.id, in: system)
            do {
                try await system.scheduler.register(
                    action, of: flow, enabledAt: min(flow.updatedAt ?? now, now), lastFiredAt: lastFired
                )
            } catch {
                return Self.message(error.issues)
            }
        case .deviceEvent:
            do {
                try await system.deviceSource.register(
                    flowID: flow.id, actionID: action.id, slug: action.slug, config: action.config,
                    homeID: flow.homeID
                )
            } catch {
                return Self.message(error.issues)
            }
        case .webhook:
            let scope = await webhookCredentialScope(for: flow, in: system)
            do {
                try await system.webhook.register(
                    flowID: flow.id, actionID: action.id, slug: action.slug, flowSlug: flow.slug, config: action.config,
                    credentialScope: scope
                )
            } catch {
                return Self.message(error)
            }
        default:
            return nil
        }
        return nil
    }

    func unregister(_ flowID: FlowID, in system: RuntimeSystem) async {
        for (actionID, type) in registered.removeValue(forKey: flowID) ?? [:] {
            switch type {
            case .schedule: await system.scheduler.unregister(actionID: actionID)
            case .deviceEvent: await system.deviceSource.unregister(actionID: actionID)
            case .webhook: await system.webhook.unregister(actionID: actionID)
            default: continue
            }
        }
        registeredFlows[flowID] = nil
        issues.removeAll { $0.flowID == flowID }
    }

    /// When the trigger last started a run, so a `catch_up` schedule does not replay what already ran (ADR 0024).
    private func lastFired(_ actionID: ActionID, of flowID: FlowID, in system: RuntimeSystem) async -> Date? {
        let recent = await (try? system.runs.runs(flowID: flowID, limit: 50)) ?? []
        return recent.first { $0.triggerActionID == actionID }?.startedAt
    }

    static func message(_ issues: [ConfigIssue]) -> String {
        "invalid_config: " + issues.map { "\($0.field) \($0.message)" }.joined(separator: "; ")
    }

    static func message(_ error: WebhookRegistrationError) -> String {
        switch error {
        case let .invalidConfig(issues):
            message(issues)
        case let .duplicatePath(path, existing, _):
            "duplicate_path: /hooks/\(path) is already used by \(existing)"
        case let .secretStoreFailed(credential):
            "secret_store_failed: the secret \(credential) could not be stored"
        }
    }
}

// MARK: - Starting runs

extension AppRuntime {
    /// The registered, enabled Flow and its trigger action for a fire; `nil` when either is gone.
    private func target(_ flowID: FlowID, _ actionID: ActionID) -> (Flow, Action)? {
        guard let flow = registeredFlows[flowID], flow.enabled,
              let trigger = flow.actions.first(where: { $0.id == actionID && $0.enabled }) else { return nil }
        return (flow, trigger)
    }

    /// Starts a run for a Schedule or Device Event fire (ADR 0023 §5); `nil` when the Flow is gone.
    func startRun(flowID: FlowID, actionID: ActionID, event: JSONValue) async -> RunID? {
        guard let system, let (flow, trigger) = target(flowID, actionID) else { return nil }
        do {
            return try await system.coordinator.start(flow: flow, trigger: trigger, event: event)
        } catch {
            Self.logger.error("run did not start: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// PRD §7.1 T3 `respond_with`: `202 immediately` answers with the run id once it is queued; `wait for flow
    /// result` awaits the run and answers with its return value, or `.failed` when it did not succeed. A
    /// disabled or missing Flow is `.failed`.
    func handleWebhook(_ fire: WebhookFire) async -> WebhookOutcome {
        guard let system, let (flow, trigger) = target(fire.flowID, fire.actionID) else {
            return .failed("The Flow is disabled or missing.")
        }
        let id: RunID
        do {
            id = try await system.coordinator.start(flow: flow, trigger: trigger, event: fire.event)
        } catch {
            return .failed("The run could not start.")
        }
        guard fire.respondWith == .waitForResult else {
            return .accepted(runID: id.description)
        }
        guard let outcome = await system.coordinator.completion(of: id) else {
            return .failed("The run was lost.")
        }
        guard outcome.run.status == .succeeded else {
            let code = outcome.run.error.map { " (\($0.code))" } ?? ""
            return .failed("The run \(outcome.run.status.rawValue)\(code).")
        }
        return .result(outcome.returnValue)
    }
}

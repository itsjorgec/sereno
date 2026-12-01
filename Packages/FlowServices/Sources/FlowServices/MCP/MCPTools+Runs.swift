// MCPTools+Runs — `list_runs` and `get_run` (ADR 0039 §4 tools 6 and 7). Every run payload that leaves through
// this surface is redacted (`SecretRedactor` with the credential names) and capped: 64 KB per payload, 1 MB per
// result, dropping payloads from the last execution backwards.

import FlowEngine
import FlowFormat
import FlowStore
import Foundation

extension MCPTools {
    /// One payload's largest JSON text before it becomes `{ "truncated": true, "bytes": n }`.
    static let payloadLimitBytes = 64 << 10
    /// The largest `get_run` result before payloads are dropped from the last execution backwards.
    static let runResultLimitBytes = 1 << 20

    static func listRuns(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_runs",
            title: "List runs",
            description: """
            Run history of one home's Flows (home; default the home selected in the app), newest first, from the \
            builtin_flow_runs view: status, times, duration, error code and message, steps, retries, failed step, \
            home. Filter by flow_slug and status; page with before (the started_at of the last run you saw). \
            has_more says whether older runs exist.
            """,
            inputSchema: MCPTool.schema([
                "flow_slug": MCPTool.property("string", "Only runs of the Flow with this slug in the home."),
                "home": MCPTool.homeProperty,
                "status": MCPTool.property(
                    "string", "Only runs with this status.",
                    ["enum": .array(RunStatus.allCases.map { .string($0.rawValue) })]
                ),
                "limit": MCPTool.property(
                    "integer", "Runs to return, 1 to 100 (default 20).", ["minimum": 1, "maximum": 100]
                ),
                "before": MCPTool.property(
                    "string", "ISO-8601 time: only runs started strictly before it (the page cursor)."
                ),
            ]),
            handler: { arguments throws(MCPToolFailure) in
                let flowSlug = try arguments.string("flow_slug")
                let status = try arguments.string("status")
                if let status, RunStatus(rawValue: status) == nil {
                    let known = RunStatus.allCases.map(\.rawValue).joined(separator: ", ")
                    throw MCPToolFailure("Unknown status \"\(status)\"; one of: \(known).")
                }
                let limit = try arguments.integer("limit", in: 1 ... 100, default: 20)
                let before = try arguments.string("before").map { text throws(MCPToolFailure) in
                    guard let date = StoreTimestamp.date(from: text) else {
                        throw MCPToolFailure("before must be an ISO-8601 time such as 2026-11-17T09:30:00.000Z.")
                    }
                    return StoreTimestamp.string(from: date)
                }
                let scope = try await source.homeScope(arguments.string("home"))
                let homes = try await source.flowHomes()
                guard let database = try await source.require().database else { throw MCPRuntimeSource.notRunning }
                let rows: [FlowRunRow]
                do {
                    rows = try await runs(
                        RunViewsRepository(database: database),
                        RunQuery(flowSlug: flowSlug, status: status, before: before),
                        count: limit + 1, where: { scope.contains(homes[$0.flowID]) }
                    )
                } catch {
                    throw MCPToolFailure("Could not read the runs: \(error)")
                }
                return [
                    "runs": .array(rows.prefix(limit)
                        .map { runRowJSON($0, home: scope.json(homes[$0.flowID])) }),
                    "has_more": .bool(rows.count > limit), "home": scope.json,
                ]
            }
        )
    }

    /// `list_runs`' view filters: the Flow slug, the status and the `before` cursor.
    struct RunQuery {
        var flowSlug: String?
        var status: String?
        var before: String?
    }

    /// The batch `list_runs` reads at a time while it filters by home.
    static let runPageSize = 200

    /// Up to `count` rows of `builtin_flow_runs` passing `keep`, newest first: read in pages of ``runPageSize`` with
    /// the `before` cursor, so a home's runs are found however many other homes' runs are newer. The view's
    /// `flow_slug` filter is the same across homes; `keep` narrows to the home's Flows.
    static func runs(
        _ repository: RunViewsRepository, _ query: RunQuery, count: Int, pageSize: Int = runPageSize,
        where keep: (FlowRunRow) -> Bool
    ) async throws -> [FlowRunRow] {
        var kept: [FlowRunRow] = []
        var cursor = query.before
        var seen: Set<String> = []
        while kept.count < count {
            let page = try await repository.runs(
                flowSlug: query.flowSlug, status: query.status, before: cursor, limit: pageSize
            )
            for row in page where seen.insert(row.id).inserted && keep(row) {
                kept.append(row)
            }
            guard page.count == pageSize, let last = page.last else { break }
            cursor = last.startedAt
        }
        return Array(kept.prefix(count))
    }

    private static func runRowJSON(_ row: FlowRunRow, home: JSONValue) -> JSONValue {
        [
            "id": .string(row.id), "flow_id": .string(row.flowID), "home": home, "flow_slug": .optional(row.flowSlug),
            "flow_name": .optional(row.flowName), "trigger_slug": .optional(row.triggerSlug),
            "trigger_type": .optional(row.triggerType), "status": .string(row.status),
            "started_at": .string(row.startedAt), "finished_at": .optional(row.finishedAt),
            "duration_ms": .optional(row.durationMs), "error_code": .optional(row.errorCode),
            "error_message": .optional(row.errorMessage), "error_action": .optional(row.errorAction),
            "steps": .number(Double(row.steps)), "retries": .number(Double(row.retries)),
            "failed_step": .optional(row.failedStep),
        ]
    }

    static func getRun(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "get_run",
            title: "Get a run",
            description: """
            One run with its executions in order: action, type, port, status, attempt, times, input, output and \
            error. Payloads are redacted (secret-looking values masked); a payload over 64 KB is replaced by \
            { truncated: true, bytes }, and payloads are dropped from the last execution backwards to keep the \
            result under 1 MB (then truncated: true).
            """,
            inputSchema: MCPTool.schema([
                "run_id": MCPTool.property("string", "The run's id (from list_runs)."),
            ], required: ["run_id"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let text = try arguments.string("run_id") else { throw MCPToolFailure("run_id is required.") }
                let runtime = try source.require()
                guard let runs = await runtime.runRepository, let secrets = await runtime.secretStore else {
                    throw MCPRuntimeSource.notRunning
                }
                do {
                    guard let uuid = UUID(uuidString: text), let run = try await runs.run(id: RunID(uuid: uuid)) else {
                        throw MCPToolFailure("No run with id \"\(text)\".")
                    }
                    let executions = try await runs.executions(of: run.id)
                    let redactor = try await SecretRedactor(referenceNames: Set(secrets.names()))
                    return runResult(run, executions: executions, redactor: redactor)
                } catch let failure as MCPToolFailure {
                    throw failure
                } catch {
                    throw MCPToolFailure("Could not read the run: \(error)")
                }
            }
        )
    }

    /// The `get_run` result: every payload over ``payloadLimitBytes`` becomes a marker, payloads are dropped from the
    /// last execution backwards until the whole fits `limit`, and what is left is redacted (then the fit is checked
    /// again). A payload is never redacted before it is known to be kept, so no work is spent on dropped ones.
    static func runResult(
        _ run: Run,
        executions: [ActionExecution],
        redactor: SecretRedactor,
        limit: Int = runResultLimitBytes
    ) -> JSONValue {
        let header = runJSON(run)
        var entries = executions.map(executionJSON)
        var truncated = entries.contains { entry in
            payloadKeys.contains { entry[$0]?["truncated"] == .bool(true) }
        }
        truncated = dropPayloads(&entries, header: header, limit: limit) || truncated
        entries = entries.map { entry in
            guard case var .object(members) = entry else { return entry }
            for key in payloadKeys {
                if let payload = members[key], payload != .null, payload["truncated"] != .bool(true) {
                    members[key] = capped(redactor.redact(payload))
                }
            }
            return .object(members)
        }
        truncated = dropPayloads(&entries, header: header, limit: limit) || truncated
        return ["run": header, "executions": .array(entries), "truncated": .bool(truncated)]
    }

    private static let payloadKeys = ["output", "input", "error"]

    /// Replaces payloads with markers from the last execution backwards until the result fits `limit`; answers
    /// whether it replaced any.
    private static func dropPayloads(_ entries: inout [JSONValue], header: JSONValue, limit: Int) -> Bool {
        // Measured once, then adjusted per replaced entry ("false" → "true" only shortens the text).
        var size = JSONValue.object(["run": header, "executions": .array(entries), "truncated": false]).byteCount
        var dropped = false
        var index = entries.count - 1
        while size > limit, index >= 0 {
            guard case var .object(entry) = entries[index] else { break }
            let before = entries[index].byteCount
            for key in payloadKeys {
                if let payload = entry[key], payload != .null, payload["truncated"] != .bool(true) {
                    entry[key] = marker(bytes: payload.byteCount)
                    dropped = true
                }
            }
            entries[index] = .object(entry)
            size += entries[index].byteCount - before
            index -= 1
        }
        return dropped
    }

    private static func runJSON(_ run: Run) -> JSONValue {
        [
            "id": .string(run.id.description), "flow_id": .string(run.flowID.description),
            "flow_version": .number(Double(run.flowVersion)), "status": .string(run.status.rawValue),
            "started_at": MCPTime.string(run.startedAt), "finished_at": MCPTime.string(run.finishedAt),
            "error": run.error.map(errorJSON) ?? .null,
            "parent_run_id": .optional(run.parentRunID?.description), "depth": .number(Double(run.depth)),
        ]
    }

    private static func executionJSON(_ execution: ActionExecution) -> JSONValue {
        [
            "id": .string(execution.id.description), "action_id": .string(execution.actionID.description),
            "action_slug": .string(execution.actionSlug.rawValue),
            "action_type": .string(execution.actionType.rawValue),
            "parent_execution_id": .optional(execution.parentExecutionID?.description),
            "port": .optional(execution.port?.rawValue), "status": .string(execution.status.rawValue),
            "attempt": .number(Double(execution.attempt)), "started_at": MCPTime.string(execution.startedAt),
            "finished_at": MCPTime.string(execution.finishedAt),
            "input": capped(execution.input),
            "output": execution.output.map(capped) ?? .null,
            "error": execution.error.map { capped(errorJSON($0)) } ?? .null,
        ]
    }

    private static func errorJSON(_ error: RunError) -> JSONValue {
        ["code": .string(error.code), "message": .string(error.message), "action": .optional(error.action?.rawValue)]
    }

    /// `payload`, or the truncation marker when its JSON text exceeds ``payloadLimitBytes``.
    static func capped(_ payload: JSONValue) -> JSONValue {
        let bytes = payload.byteCount
        return bytes > payloadLimitBytes ? marker(bytes: bytes) : payload
    }

    static func marker(bytes: Int) -> JSONValue {
        ["truncated": true, "bytes": .number(Double(bytes))]
    }
}

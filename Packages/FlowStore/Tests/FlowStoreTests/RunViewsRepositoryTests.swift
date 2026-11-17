// RunViewsRepositoryTests — the bound-parameter reads of `builtin_flows` / `builtin_flow_runs` the MCP server's
// `list_flows` and `list_runs` use (ADR 0039 §4), and the `mcp.*` settings keys (ADR 0039 §6).

import FlowEngine
@testable import FlowStore
import Foundation
import Testing

@Suite("RunViewsRepository and the mcp settings keys", .timeLimit(.minutes(1)))
struct RunViewsRepositoryTests {
    @Test("flows(): every builtin_flows row, sorted by name, with its 24-hour health")
    func flowsSortedByName() async throws {
        let repository = try await RunViewsRepository(database: FlowRunsViewTests.database())
        let flows = try await repository.flows()
        #expect(flows.map(\.slug) == ["doorbell", "morning"])
        let morning = try #require(flows.last)
        #expect(morning.name == "Morning")
        #expect(morning.enabled)
        #expect(morning.version == 3)
        #expect(morning.triggerType == "schedule")
        #expect(morning.lastRunStatus == "succeeded")
        #expect(morning.runs24h == 2)
        #expect(morning.failures24h == 1)
        let doorbell = try #require(flows.first)
        #expect(!doorbell.enabled)
        #expect(doorbell.triggerType == "mixed")
        #expect(doorbell.lastRunStatus == "running")
    }

    @Test("runs(): newest first with every column the tool returns")
    func runsNewestFirst() async throws {
        let repository = try await RunViewsRepository(database: FlowRunsViewTests.database())
        let runs = try await repository.runs(limit: 10)
        #expect(runs.map(\.id) == ["r-3", "r-2", "r-1"])
        let failed = try #require(runs.last)
        #expect(failed.flowSlug == "morning")
        #expect(failed.flowName == "Morning")
        #expect(failed.triggerSlug == "every_morning")
        #expect(failed.triggerType == "schedule")
        #expect(failed.status == "failed")
        #expect(failed.durationMs == 1500)
        #expect(failed.errorCode == "timeout")
        #expect(failed.errorAction == "lights")
        #expect(failed.steps == 2)
        #expect(failed.retries == 2)
        #expect(failed.failedStep == "lights")
        let running = try #require(runs.first)
        #expect(running.finishedAt == nil)
        #expect(running.durationMs == nil)
        #expect(running.triggerSlug == nil)
    }

    @Test("runs(): flow slug, status, before and limit filter with bound values")
    func runsFiltered() async throws {
        let now = Date()
        let repository = try await RunViewsRepository(database: FlowRunsViewTests.database(now: now))
        #expect(try await repository.runs(flowSlug: "morning", limit: 10).map(\.id) == ["r-2", "r-1"])
        #expect(try await repository.runs(status: "failed", limit: 10).map(\.id) == ["r-1"])
        let cutoff = StoreTimestamp.string(from: now.addingTimeInterval(-3600))
        #expect(try await repository.runs(before: cutoff, limit: 10).map(\.id) == ["r-1"])
        #expect(try await repository.runs(limit: 1).map(\.id) == ["r-3"])
        #expect(try await repository.runs(limit: -5).isEmpty)
    }

    @Test("runs(): a slug that looks like SQL is a value, never SQL")
    func runsInjectionIsAValue() async throws {
        let repository = try await RunViewsRepository(database: FlowRunsViewTests.database())
        let rows = try await repository.runs(flowSlug: "x' OR '1'='1", status: "failed' --", limit: 10)
        #expect(rows.isEmpty)
        #expect(try await repository.runs(limit: 10).count == 3)
    }

    @Test("mcp.enabled and mcp.port: keys and defaults (ADR 0039 §6)")
    func mcpSettingsKeys() {
        #expect(SettingsKey.mcpEnabled == "mcp.enabled")
        #expect(SettingsKey.mcpPort == "mcp.port")
        #expect(SettingsDefault.mcpEnabled == false)
        #expect(SettingsDefault.mcpPort == 8643)
    }
}

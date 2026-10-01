// DiagnosticsTests — the diagnostics building blocks: log capping, symbolic Flow export, the status projection,
// system and app info, and report redaction (ADR 0029 §3).

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowServices
import Foundation
import os
import Testing

@Suite("Diagnostics")
struct DiagnosticsTests {
    typealias Entry = DiagnosticsReport.LogEntry

    static func entry(_ index: Int, bytes: Int = 1) -> Entry {
        Entry(
            date: Date(timeIntervalSince1970: Double(index)), level: "info", subsystem: "sereno.tests",
            category: "test", message: "\(index)" + String(repeating: "x", count: max(0, bytes - "\(index)".count))
        )
    }

    // MARK: - LogCollector

    @Test func capKeepsNewestEntries() {
        let entries = (0 ..< 25).map { Self.entry($0) }
        let kept = LogCollector(maxEntries: 10).cap(entries)
        #expect(kept.count == 10)
        #expect(kept.first == entries[15])
        #expect(kept.last == entries[24])
    }

    @Test func capDropsOldestBeyondTheByteBudget() {
        let entries = (0 ..< 10).map { Self.entry($0, bytes: 100) }
        let kept = LogCollector(maxEntries: 100, maxMessageBytes: 350).cap(entries)
        #expect(kept.map(\.message) == entries.suffix(3).map(\.message))
    }

    @Test func defaultCaps() {
        #expect(LogCollector.maxEntries == 10000)
        #expect(LogCollector.maxMessageBytes == 5 * 1024 * 1024)
        #expect(LogCollector.subsystemPrefix == "sereno.")
    }

    @Test func collectReturnsOnlySerenoSubsystemsOrAnError() {
        Logger(subsystem: "sereno.tests", category: "diagnostics").notice("diagnostics collector probe")
        Logger(subsystem: "com.example.other", category: "x").notice("not ours")
        let result = LogCollector(maxEntries: 500).collect()
        if let error = result.error {
            #expect(result.entries.isEmpty, "a failure yields no entries: \(error)")
        } else {
            #expect(result.entries.allSatisfy { $0.subsystem.hasPrefix("sereno.") })
            #expect(result.entries.count <= 500)
            #expect(zip(result.entries, result.entries.dropFirst()).allSatisfy { $0.date <= $1.date }, "oldest first")
        }
    }

    @Test func levelLabels() {
        #expect(LogCollector.label(.error) == "error")
        #expect(LogCollector.label(.fault) == "fault")
        #expect(LogCollector.label(.debug) == "debug")
    }

    // MARK: - SymbolicFlowExport

    static let lampID = DeviceID(backend: "homekit", accessory: "AAAA", service: "0001")
    static let lamp = Device(
        id: lampID, backend: "homekit", name: "Porch Lamp", room: "Porch", type: .light, capabilities: [.onOff],
        reachable: true, lastSeen: nil, state: [:]
    )

    @Test func knownDevicesBecomeNamedRefs() throws {
        let flow = Flow(slug: "porch", name: "Porch", actions: [
            Action(slug: "set", type: .deviceAction, name: "Set", config: [
                "device_id": .string(Self.lampID.rawValue), "capability": "on_off", "value": true,
            ]),
        ])
        let document = try SymbolicFlowExport(devices: [Self.lamp]).document(from: flow)
        #expect(document.actions[0].config["device_id"] == "$device.porch_lamp")
        #expect(document.deviceRefs?["porch_lamp"] == .init(
            type: "light",
            capabilities: ["on_off"],
            hint: "Porch · Porch Lamp"
        ))
    }

    @Test func unknownDevicesAreNumberedDeterministically() throws {
        let flow = Flow(slug: "ghosts", name: "Ghosts", actions: [
            Action(slug: "set", type: .deviceAction, name: "Set", config: [
                "device_ids": ["homekit:B:1", "homekit:A:1", "homekit:B:1", .string(Self.lampID.rawValue)],
                "note": "homekit:C:1",
            ]),
        ])
        let first = try SymbolicFlowExport(devices: [Self.lamp]).document(from: flow)
        let second = try SymbolicFlowExport(devices: [Self.lamp]).document(from: flow)
        #expect(first == second)
        #expect(first.actions[0].config["device_ids"] == [
            "$device.unknown_1", "$device.unknown_2", "$device.unknown_1", "$device.porch_lamp",
        ])
        #expect(first.actions[0].config["note"] == "$device.unknown_3", "a raw id anywhere is symbolised")
        #expect(Set(first.deviceRefs?.keys.map(\.rawValue) ?? []) == [
            "unknown_1",
            "unknown_2",
            "unknown_3",
            "porch_lamp",
        ])
    }

    @Test func unknownRefsNeverCollideWithADeviceNamedUnknown() throws {
        let named = Device(
            id: DeviceID(backend: "homekit", accessory: "Z", service: "1"), backend: "homekit", name: "Unknown 1",
            room: nil, type: .light, capabilities: [], reachable: true, lastSeen: nil, state: [:]
        )
        let flow = Flow(slug: "both", name: "Both", actions: [
            Action(slug: "set", type: .deviceAction, name: "Set", config: [
                "device_ids": [.string(named.id.rawValue), "homekit:Q:1"],
            ]),
        ])
        let document = try SymbolicFlowExport(devices: [named]).document(from: flow)
        #expect(document.actions[0].config["device_ids"] == ["$device.unknown_1", "$device.unknown_1_2"])
    }

    // MARK: - Projections

    @Test func runtimeStatusProjection() {
        var status = RuntimeStatus()
        status.state = .failed("database locked")
        status.backendStates = ["homekit": .connected]
        status.webhook = .listening(port: 8642)
        status.registeredTriggers = ["webhook": 1]
        status.triggerIssues = [TriggerIssue(flowID: FlowID(), flowSlug: "a", actionSlug: "b", message: "dup")]
        status.homeKitHealth = HomeKitHealth(state: .connected, authorization: .denied(restricted: true))
        let report = RuntimeStatusReport(status)
        #expect(report.state == "failed")
        #expect(report.stateMessage == "database locked")
        #expect(report.backendStates == ["homekit": "connected"])
        #expect(report.webhook == "listening on port 8642")
        #expect(report.homeKit?.authorization == "restricted")
        #expect(report.triggerIssues.first?.flowSlug == "a")
    }

    @Test func systemInfoIsFilled() {
        let info = SystemInfo.current()
        #expect(!info.machine.isEmpty)
        #expect(!info.macOSVersion.isEmpty)
        #expect(info.uptimeSeconds > 0)
        #expect(!info.timeZone.isEmpty)
    }

    @Test func appInfoFromABundleWithoutVersions() {
        let info = AppInfo(bundle: Bundle(for: BundleMarker.self), idiom: "macos", bridgeLoaded: true)
        #expect(!info.version.isEmpty)
        #expect(info.idiom == "macos")
        #expect(info.bridgeLoaded)
        #expect(info.versionLine == "\(info.version) (\(info.build))")
    }

    // MARK: - Redaction

    @Test func reportRedactionMasksFreeText() {
        var report = DiagnosticsReport(
            generatedAt: Date(timeIntervalSince1970: 0),
            app: AppInfo(name: "S", version: "1", build: "1", bundleIdentifier: "x", idiom: "mac", bridgeLoaded: false),
            system: SystemInfo(macOSVersion: "26", machine: "arm64", uptimeSeconds: 1, locale: "en", timeZone: "UTC"),
            runtime: RuntimeStatusReport(RuntimeStatus())
        )
        report.log = [Entry(
            date: .distantPast,
            level: "info",
            subsystem: "sereno.x",
            category: "c",
            message: "Bearer abc"
        )]
        report.errors = ["password=hunter2"]
        report.runs = [.init(
            id: "r", flowSlug: "f", status: "failed", startedAt: .distantPast, finishedAt: nil, durationMs: nil,
            triggerActionSlug: nil, errorCode: "http_error", errorMessage: "401 for token=abc"
        )]
        report.settings = ["webhook.port": 8642]
        let redacted = SecretRedactor().redact(report)
        #expect(redacted.log[0].message == "Bearer •••")
        #expect(redacted.errors == ["password=•••"])
        #expect(redacted.runs[0].errorMessage == "401 for token=•••")
        #expect(redacted.settings == ["webhook.port": 8642])
    }
}

/// A class in this test bundle, for `Bundle(for:)`.
private final class BundleMarker {}

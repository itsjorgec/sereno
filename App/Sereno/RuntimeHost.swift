// RuntimeHost.swift — the app's owner of AppRuntime (PRD §5.2, ADR 0026 §6): builds it with the HomeKit
// adapter, starts it at launch, forwards clock changes (and a stand-in wake when the macOSBridge is missing),
// feeds the status item (D-41), and runs the `--run-fixture` (Debug builds only) and `--runtime-console` launch
// modes.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import HomeKitAdapter
import os
import UIKit
import UserNotifications

/// The App target is the only place that sees both HomeKit and FlowServices (ADR 0016), so the adapter's
/// wake and health hooks are attached here.
extension HomeKitAdapter: @retroactive ResubscribingBackend, @retroactive HealthReporting {}

/// What the command line asks the runtime to do (`--runtime-console`; in Debug builds only `--run-fixture <path>`,
/// `--map-device <ref>=<device id>` and `--enable-fixture`; probe and perf launches keep the runtime off).
///
/// The fixture flags are compiled out of Release builds: any process running as the user can launch the app with
/// arguments, and a fixture runs under the app's HomeKit grant. Even in Debug a fixture is imported disabled
/// unless `--enable-fixture` is also given.
struct RuntimeLaunch: Equatable {
    var console = false
    var fixture: URL?
    var mapping: [String: String] = [:]
    /// `--enable-fixture`: save the fixture enabled, so its triggers register and it can run on its own.
    var enableFixture = false
    /// `--homekit-probe` or `--perf-canvas`: those modes own HomeKit or the main thread; no runtime.
    var suppressed = false

    static func parse(_ arguments: [String]) -> RuntimeLaunch {
        var launch = RuntimeLaunch()
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            #if DEBUG
                let next = arguments.index(after: index) < arguments.endIndex ? arguments[index + 1] : nil
            #endif
            switch argument {
            case "--homekit-probe", "--perf-canvas": launch.suppressed = true
            case "--runtime-console": launch.console = true
            #if DEBUG
                case "--run-fixture":
                    launch.fixture = next.map { URL(filePath: $0) }
                    launch.console = true
                case "--map-device":
                    if let pair = next?.split(separator: "=", maxSplits: 1), pair.count == 2 {
                        launch.mapping[String(pair[0])] = String(pair[1])
                    }
                case "--enable-fixture": launch.enableFixture = true
            #endif
            default: break
            }
            index += 1
        }
        return launch
    }
}

/// `runtime:` console lines on stderr, unbuffered (`open -n … --stderr <log>` captures them).
enum RuntimeConsole {
    static func write(_ line: String) {
        FileHandle.standardError.write(Data("runtime: \(line)\n".utf8))
    }
}

/// Presents Flow notifications while Sereno is frontmost (PRD §7.2 A7); without a delegate macOS drops them. Also
/// routes Approve / Deny on an approval notification to the runtime (ADR 0040 §4(a), D-148), and a plain click on an
/// approval notification opens its Flow with the waiting run selected (D-148); a plain click on any other banner only
/// brings Sereno forward. A click that launched Sereno waits in the runtime until its store is open, so it is applied
/// with the token the notification carried (before the launch re-post).
@MainActor
final class ForegroundNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    /// Set in `RuntimeHost.start()`, before the runtime starts and before any response can be delivered.
    weak var host: RuntimeHost?

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        let content = request.content
        guard MacApprovalNotification.isApprovalCategory(content.categoryIdentifier),
              let runtime = await MainActor.run(body: { self.host?.runtime })
        else { return }
        if let answer = MacApprovalNotification.answer(
            categoryIdentifier: content.categoryIdentifier,
            actionIdentifier: response.actionIdentifier,
            userInfo: content.userInfo
        ) {
            await runtime.answerApproval(fromNotification: answer)
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let approvalID = MacApprovalNotification.approvalID(fromRequestIdentifier: request.identifier),
              let target = await runtime.approvalRunTarget(approvalID: approvalID)
        else { return }
        await MainActor.run {
            SerenoHostServices.shared?.showRun(target.runID, of: target.flowID)
        }
    }
}

/// Owns the process's ``AppRuntime`` and its ``RuntimeObserver`` (ADR 0026 §6).
@MainActor
final class RuntimeHost {
    private static let logger = Logger(subsystem: "sereno.app", category: "runtime")

    /// Set at launch unless a probe or perf mode suppressed the runtime.
    private(set) static var shared: RuntimeHost?

    let runtime: AppRuntime
    let observer: RuntimeObserver
    private let launch: RuntimeLaunch
    private let notificationPresenter = ForegroundNotificationPresenter()
    private var observers: [any NSObjectProtocol] = []
    private var consoleTask: Task<Void, Never>?
    private var statusItemTask: Task<Void, Never>?
    /// The loaded macOSBridge: its did-wake replaces the `didBecomeActive` stand-in, and it shows the status item.
    private let bridge: (any MacBridgeProtocol)?

    /// Builds the host for this launch, or returns `nil` in a probe/perf mode.
    static func launch(
        arguments: [String] = CommandLine.arguments,
        bridge: (any MacBridgeProtocol)? = nil
    ) -> RuntimeHost? {
        let launch = RuntimeLaunch.parse(arguments)
        guard !launch.suppressed else { return nil }
        let host = RuntimeHost(launch: launch, bridge: bridge)
        shared = host
        host.start()
        return host
    }

    private init(launch: RuntimeLaunch, bridge: (any MacBridgeProtocol)?) {
        self.launch = launch
        self.bridge = bridge
        let service = (Bundle.main.bundleIdentifier ?? "sereno") + ".credentials"
        let makeSecrets: @Sendable (AppDatabase) -> any SecretStore = { database in
            KeychainSecretStore(service: service, database: database)
        }
        let onEvent: (@Sendable (RuntimeEvent) -> Void)? = launch.console ? Self.printEvent : nil
        let backends: [any DeviceBackend] = [HomeKitAdapter()]
        let channels: [any NotificationChannel] = [MacNotificationChannel()]
        runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: Self.databaseURL()),
            backends: backends,
            notificationChannels: channels,
            secrets: makeSecrets,
            approvalChannels: [MacApprovalChannel()],
            commandHost: BridgeCommandHost(client: ScriptsBridgeClient(bridge: bridge)),
            commandApprovals: { $0 },
            onEvent: onEvent
        )
        observer = RuntimeObserver(runtime: runtime)
    }

    /// The store under Application Support (PRD §9.4); in memory, loudly, when that directory is unavailable.
    private static func databaseURL() -> URL? {
        do {
            return try AppDatabase.defaultURL()
        } catch {
            logger.error("no Application Support directory, running in memory: \(error, privacy: .public)")
            RuntimeConsole.write("error: no Application Support directory; the database is in memory")
            return nil
        }
    }

    private func start() {
        notificationPresenter.host = self
        let center = UNUserNotificationCenter.current()
        center.delegate = notificationPresenter
        // Notify's `sereno.flow` and the default `sereno.approval` (Approve / Deny); the set replaces any earlier one.
        center.setNotificationCategories(MacApprovalChannel.categories())
        observeWakeAndClock()
        observer.start()
        feedStatusItem()
        let runtime = runtime
        let launch = launch
        let started = Task {
            await runtime.start()
            if let fixture = launch.fixture {
                await Self.runFixture(fixture, mapping: launch.mapping, enable: launch.enableFixture, on: runtime)
            }
        }
        if launch.console {
            consoleTask = Task {
                await started.value
                await Self.followStatus(of: runtime)
            }
        }
    }

    /// Stops the runtime before the process exits (ADR 0026 §6 `stop()`).
    func stop() async {
        consoleTask?.cancel()
        statusItemTask?.cancel()
        observer.stop()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        await runtime.stop()
    }

    /// A `runtime:` console line when the launch asked for the console (`--runtime-console`).
    func console(_ line: String) {
        if launch.console {
            RuntimeConsole.write(line)
        }
    }

    /// Catalyst has no `NSWorkspace.didWakeNotification`: the macOSBridge forwards the real one to
    /// `SerenoHostServices` (ADR 0028 §4), and only without the bridge does becoming active stand in for a wake.
    /// System clock and time zone changes are Foundation's.
    private func observeWakeAndClock() {
        var names: [Notification.Name] = [.NSSystemClockDidChange, .NSSystemTimeZoneDidChange]
        if bridge == nil {
            names.append(UIApplication.didBecomeActiveNotification)
        }
        console("host wake source=\(bridge == nil ? "didBecomeActive (no bridge)" : "macOSBridge didWake")")
        let runtime = runtime
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { await runtime.wake() }
            })
        }
    }

    // MARK: - Status item (D-41)

    /// Every 2 s: the summary line and icon state from the observer's snapshot, and the enabled Flows for
    /// "Run Flow ▸"; the bridge is called only when either changed.
    private func feedStatusItem() {
        guard let bridge,
              bridge.responds(to: #selector(MacBridgeProtocol.setStatusSummary(_:state:))) else { return }
        let observer = observer
        let runtime = runtime
        statusItemTask = Task {
            var lastSummary: StatusItemSummary?
            var lastFlows: [[String: String]]?
            while !Task.isCancelled {
                let summary = StatusItemSummary(status: observer.status, now: Date())
                if summary != lastSummary {
                    bridge.setStatusSummary?(summary.text, state: summary.state)
                    lastSummary = summary
                }
                if let flows = await Self.runnableFlows(of: runtime), flows != lastFlows {
                    bridge.setRunnableFlows?(flows)
                    lastFlows = flows
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// The enabled Flows by name, as the bridge's `[["id", "name"]]`; `nil` while the store is not open.
    private static func runnableFlows(of runtime: AppRuntime) async -> [[String: String]]? {
        guard let repository = await runtime.flowRepository else { return nil }
        do {
            return try await repository.allFlows()
                .filter(\.enabled)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { ["id": $0.id.description, "name": $0.name] }
        } catch {
            logger.error("status item: could not read the Flows: \(error, privacy: .public)")
            return nil
        }
    }

    // MARK: - Console

    private nonisolated static func printEvent(_ event: RuntimeEvent) {
        RuntimeConsole.write(event.consoleLine)
    }

    /// Prints the status once after `start()` (and the fixture load), then only the lines that changed
    /// (HomeKit finishes connecting after `start()` returns).
    private static func followStatus(of runtime: AppRuntime) async {
        var last: [String] = []
        while !Task.isCancelled {
            let lines = await runtime.status.consoleLines
            for line in lines where !last.contains(line) {
                RuntimeConsole.write(line)
            }
            last = lines
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private static func runFixture(
        _ url: URL,
        mapping: [String: String],
        enable: Bool,
        on runtime: AppRuntime
    ) async {
        var devices: [Slug: String] = [:]
        for (ref, id) in mapping {
            if let slug = Slug(rawValue: ref) {
                devices[slug] = id
            }
        }
        do {
            let flow = try await runtime.runFixture(url: url, mapping: DeviceMapping(devices: devices), enable: enable)
            RuntimeConsole.write("fixture loaded flow=\(flow.slug) version=\(flow.version) enabled=\(flow.enabled)")
        } catch {
            RuntimeConsole.write("error: fixture \(url.lastPathComponent) did not load: \(error)")
        }
    }
}

/// The status-item menu's first line and icon state (D-41): "Running · 5 Flows enabled · last run 2 min ago".
struct StatusItemSummary: Equatable {
    var text: String
    /// `"ok"`, `"warning"` (a backend connecting or reconnecting) or `"danger"` (failed, not authorized).
    var state: String

    init(status: RuntimeStatus, now: Date) {
        let stateText = switch status.state {
        case .starting: "Starting…"
        case .running: "Running"
        case .stopped: "Stopped"
        case .failed: "Failed"
        }
        var parts = [stateText]
        if status.state == .running {
            let count = status.enabledFlowCount
            parts.append("\(count) \(count == 1 ? "Flow" : "Flows") enabled")
            parts.append(status.lastRun.map { "last run \(Self.ago($0.at, now: now))" } ?? "no runs yet")
        }
        if status.waitingRuns > 0 {
            // D-145: "· 2 waiting" while any run waits at an Approval.
            parts.append("\(status.waitingRuns) waiting")
        }
        text = parts.joined(separator: " · ")
        state = Self.state(of: status)
    }

    private static func state(of status: RuntimeStatus) -> String {
        if case .failed = status.state {
            return "danger"
        }
        let backends = Array(status.backendStates.values) + (status.homeKitHealth.map { [$0.state] } ?? [])
        if backends.contains(.notAuthorized) {
            return "danger"
        }
        if case .denied = status.homeKitHealth?.authorization {
            return "danger"
        }
        if backends.contains(where: { $0 == .connecting || $0 == .reconnecting }) {
            return "warning"
        }
        return "ok"
    }

    /// "just now", "2 min ago", "3 h ago", "4 d ago".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }
}

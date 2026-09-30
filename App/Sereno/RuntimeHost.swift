// RuntimeHost.swift — the app's owner of AppRuntime (PRD §5.2, ADR 0026 §6): builds it with the HomeKit
// adapter, starts it at launch, forwards wake and clock changes, and runs the `--run-fixture` and
// `--runtime-console` launch modes.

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

/// What the command line asks the runtime to do (`--runtime-console`, `--run-fixture <path>`,
/// `--map-device <ref>=<device id>`; probe and perf launches keep the runtime off).
struct RuntimeLaunch: Equatable {
    var console = false
    var fixture: URL?
    var mapping: [String: String] = [:]
    /// `--homekit-probe` or `--perf-canvas`: those modes own HomeKit or the main thread; no runtime.
    var suppressed = false

    static func parse(_ arguments: [String]) -> RuntimeLaunch {
        var launch = RuntimeLaunch()
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            let next = arguments.index(after: index) < arguments.endIndex ? arguments[index + 1] : nil
            switch argument {
            case "--homekit-probe", "--perf-canvas": launch.suppressed = true
            case "--runtime-console": launch.console = true
            case "--run-fixture":
                launch.fixture = next.map { URL(filePath: $0) }
                launch.console = true
            case "--map-device":
                if let pair = next?.split(separator: "=", maxSplits: 1), pair.count == 2 {
                    launch.mapping[String(pair[0])] = String(pair[1])
                }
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

/// Presents Flow notifications while Sereno is frontmost (PRD §7.2 A7); without a delegate macOS drops them.
@MainActor
final class ForegroundNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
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

    /// Builds the host for this launch, or returns `nil` in a probe/perf mode.
    static func launch(arguments: [String] = CommandLine.arguments) -> RuntimeHost? {
        let launch = RuntimeLaunch.parse(arguments)
        guard !launch.suppressed else { return nil }
        let host = RuntimeHost(launch: launch)
        shared = host
        host.start()
        return host
    }

    private init(launch: RuntimeLaunch) {
        self.launch = launch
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
        UNUserNotificationCenter.current().delegate = notificationPresenter
        observeWakeAndClock()
        observer.start()
        let runtime = runtime
        let launch = launch
        Task {
            await runtime.start()
            if launch.console {
                await Self.printStatus(of: runtime)
            }
            if let fixture = launch.fixture {
                await Self.runFixture(fixture, mapping: launch.mapping, on: runtime)
            }
        }
        if launch.console {
            consoleTask = Task { await Self.followStatus(of: runtime) }
        }
    }

    /// Stops the runtime before the process exits (ADR 0026 §6 `stop()`).
    func stop() async {
        consoleTask?.cancel()
        observer.stop()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        await runtime.stop()
    }

    /// Catalyst has no `NSWorkspace.didWakeNotification`: becoming active stands in for a wake until the
    /// macOSBridge forwards the real one (slice 7). System clock and time zone changes are Foundation's.
    private func observeWakeAndClock() {
        let names: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
        ]
        let runtime = runtime
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { await runtime.wake() }
            })
        }
    }

    // MARK: - Console

    private nonisolated static func printEvent(_ event: RuntimeEvent) {
        RuntimeConsole.write(event.consoleLine)
    }

    private static func printStatus(of runtime: AppRuntime) async {
        for line in await runtime.status.consoleLines {
            RuntimeConsole.write(line)
        }
    }

    /// Prints the status lines again whenever they change (HomeKit finishes enumerating after `start()`).
    private static func followStatus(of runtime: AppRuntime) async {
        var last: [String] = []
        while !Task.isCancelled {
            let lines = await runtime.status.consoleLines
            if lines != last {
                for line in lines where !last.contains(line) {
                    RuntimeConsole.write(line)
                }
                last = lines
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private static func runFixture(_ url: URL, mapping: [String: String], on runtime: AppRuntime) async {
        var devices: [Slug: String] = [:]
        for (ref, id) in mapping {
            if let slug = Slug(rawValue: ref) {
                devices[slug] = id
            }
        }
        do {
            let flow = try await runtime.runFixture(url: url, mapping: DeviceMapping(devices: devices))
            RuntimeConsole.write("fixture loaded flow=\(flow.slug) version=\(flow.version) enabled=\(flow.enabled)")
            await printStatus(of: runtime)
        } catch {
            RuntimeConsole.write("error: fixture \(url.lastPathComponent) did not load: \(error)")
        }
    }
}

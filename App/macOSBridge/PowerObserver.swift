// PowerObserver.swift — sleep/wake evidence and the keep-awake assertion (ADR 0028 §4–5, D-42).
//
// `NSWorkspace` posts will-sleep/did-wake on its own notification centre (not `NotificationCenter.default`), on
// the main thread; they are forwarded to the host's delegate. The assertion is
// `kIOPMAssertionTypePreventUserIdleSystemSleep`: idle sleep is prevented, a lid close or Apple menu › Sleep still
// sleeps the Mac.
//
// D-61: the active power source's sleep timer (SleepSettingsReader.swift) is re-read when the power source
// changes (`IOPSNotificationCreateRunLoopSource`), on wake, and when the app becomes active (the user changing
// Energy settings comes back to Sereno; powerd has no public preferences-changed notification). A change is
// reported through `MacBridgeDelegate.bridgeSleepSettingsChanged`, and the host re-reads `sleepSettings()`.

import AppKit
import Foundation
import IOKit.pwr_mgt
import os

@MainActor
final class PowerObserver {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "power")
    static let assertionName = "Sereno keeps the Mac awake for Flows"

    weak var delegate: (any MacBridgeDelegate)?

    private var tokens: [any NSObjectProtocol] = []
    private var assertionID: IOPMAssertionID?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var lastSleepSettings: NSDictionary?

    /// Registers the workspace sleep/wake observers; a no-op when already registered.
    func start() {
        guard tokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        tokens.append(center.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemWillSleep() }
        })
        tokens.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        })
        tokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportSleepSettingsIfChanged() }
        })
        observePowerSource()
        lastSleepSettings = SleepSettingsReader.read() as NSDictionary?
        Self.logger.notice("workspace sleep/wake observers registered")
    }

    // MARK: Sleep settings (D-61)

    /// The active source's sleep timer; remembered so the change callbacks only report real changes.
    func sleepSettings() -> [String: Any]? {
        let settings = SleepSettingsReader.read()
        lastSleepSettings = settings as NSDictionary?
        return settings
    }

    private func reportSleepSettingsIfChanged() {
        let settings = SleepSettingsReader.read() as NSDictionary?
        guard settings != lastSleepSettings else { return }
        lastSleepSettings = settings
        Self.logger.notice("sleep settings changed")
        delegate?.bridgeSleepSettingsChanged?()
    }

    /// Power-source changes arrive on the main run loop; the context is a retained weak box that lives as long as
    /// the process (one per observer, `start()` runs once).
    private func observePowerSource() {
        let box = Unmanaged.passRetained(WeakPowerObserver(self)).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let box = Unmanaged<WeakPowerObserver>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { box.observer?.reportSleepSettingsIfChanged() }
        }, box)?.takeRetainedValue() else {
            Unmanaged<WeakPowerObserver>.fromOpaque(box).release()
            Self.logger.notice("power source notifications unavailable")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSourceRunLoopSource = source
    }

    private func systemWillSleep() {
        Self.logger.notice("system will sleep")
        delegate?.bridgeSystemWillSleep()
    }

    private func systemDidWake() {
        Self.logger.notice("system did wake")
        delegate?.bridgeSystemDidWake()
        reportSleepSettingsIfChanged()
    }

    // MARK: Keep awake

    var isHoldingAssertion: Bool {
        assertionID != nil
    }

    /// Creates or releases the one assertion; idempotent. Returns whether it is held afterwards.
    func setKeepAwake(_ on: Bool) -> Bool {
        if on {
            guard assertionID == nil else { return true }
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                Self.assertionName as CFString,
                &id
            )
            guard result == kIOReturnSuccess else {
                Self.logger.error("keep-awake assertion failed: IOReturn \(result, privacy: .public)")
                return false
            }
            assertionID = id
            Self.logger.notice("keep-awake assertion held id=\(id, privacy: .public)")
            return true
        }
        guard let id = assertionID else { return false }
        let result = IOPMAssertionRelease(id)
        assertionID = nil
        Self.logger
            .notice("keep-awake assertion released id=\(id, privacy: .public) result=\(result, privacy: .public)")
        return false
    }
}

/// The power-source callback's context: a weak reference, so the C callback never outlives what it calls.
@MainActor
private final class WeakPowerObserver {
    weak var observer: PowerObserver?

    init(_ observer: PowerObserver) {
        self.observer = observer
    }
}

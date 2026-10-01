// PowerObserver.swift — sleep/wake evidence and the keep-awake assertion (ADR 0028 §4–5, D-42).
//
// `NSWorkspace` posts will-sleep/did-wake on its own notification centre (not `NotificationCenter.default`), on
// the main thread; they are forwarded to the host's delegate. The assertion is
// `kIOPMAssertionTypePreventUserIdleSystemSleep`: idle sleep is prevented, a lid close or Apple menu › Sleep still
// sleeps the Mac.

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
        Self.logger.notice("workspace sleep/wake observers registered")
    }

    private func systemWillSleep() {
        Self.logger.notice("system will sleep")
        delegate?.bridgeSystemWillSleep()
    }

    private func systemDidWake() {
        Self.logger.notice("system did wake")
        delegate?.bridgeSystemDidWake()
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

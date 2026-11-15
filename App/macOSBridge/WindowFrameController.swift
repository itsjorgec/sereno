// WindowFrameController.swift — the main window comes back as it was (D-126, ADR 0028 §3 v5).
//
// Catalyst does not restore a window's frame across launches, and UIKit has no frame autosave; AppKit does. The
// host asks, once its window is on screen, for the frame autosave on the `NSWindow` behind that scene:
// `setFrameUsingName` puts back the frame saved at the last move or resize (nothing on the first launch, so the
// default size stays), and `setFrameAutosaveName` keeps saving it from then on. The frame autosave does not record
// full screen, so this object reports entering and leaving full screen to the host, which keeps the flag and passes
// it back on the next launch.

import AppKit
import Foundation
import os

@MainActor
final class WindowFrameController {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "window")

    weak var delegate: (any MacBridgeDelegate)?
    private weak var window: NSWindow?
    private var observers: [any NSObjectProtocol] = []

    /// Applies `name`'s saved frame to the app's document window and autosaves it; enters full screen when
    /// `fullScreen`. Returns `false` while no window can be told apart yet (the host tries again), `true` once a
    /// visible window holds the name (also when it already did).
    func restore(_ name: String, fullScreen: Bool) -> Bool {
        let app = NSApplication.shared
        if app.windows.contains(where: { $0.isVisible && $0.frameAutosaveName == name }) {
            return true
        }
        let candidates = app.windows.filter(Self.isDocumentWindow)
        guard let target = Self.pick(candidates, key: app.keyWindow, main: app.mainWindow) else {
            return false
        }
        let restored = target.setFrameUsingName(name)
        guard target.setFrameAutosaveName(name) else {
            Self.logger.error("window frame autosave refused for \(name, privacy: .public)")
            return false
        }
        adopt(target)
        if fullScreen, !target.styleMask.contains(.fullScreen) {
            // On the next turn, so the restored frame is the one full screen returns to.
            Task { @MainActor [weak target] in target?.toggleFullScreen(nil) }
        }
        let summary = "restored=\(restored) fullScreen=\(fullScreen) frame=\(NSStringFromRect(target.frame))"
        Self.logger.notice("window frame \(summary, privacy: .public)")
        return true
    }

    /// A visible, titled, top-level window that is not a panel or a sheet and has no autosave name yet: the
    /// Catalyst scene's window, not a menu, popover or the status item's.
    private static func isDocumentWindow(_ window: NSWindow) -> Bool {
        window.isVisible && window.styleMask.contains(.titled) && !(window is NSPanel) && !window.isSheet
            && window.parent == nil && window.frameAutosaveName.isEmpty
    }

    /// The key window, else the main window, else the only candidate; `nil` when two or more cannot be told apart.
    private static func pick(_ candidates: [NSWindow], key: NSWindow?, main: NSWindow?) -> NSWindow? {
        if let key, candidates.contains(key) {
            return key
        }
        if let main, candidates.contains(main) {
            return main
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    private func adopt(_ target: NSWindow) {
        stopObserving()
        window = target
        observers = [
            reportFullScreen(NSWindow.didEnterFullScreenNotification, on: target, fullScreen: true),
            reportFullScreen(NSWindow.didExitFullScreenNotification, on: target, fullScreen: false),
            // Closing is not leaving full screen: stop listening before AppKit takes the window out of it.
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: target, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopObserving() }
            },
        ]
    }

    private func reportFullScreen(
        _ name: Notification.Name, on target: NSWindow, fullScreen: Bool
    ) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: target, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.delegate?.bridgeWindowFullScreenChanged?(fullScreen) }
        }
    }

    private func stopObserving() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        window = nil
    }

    isolated deinit {
        stopObserving()
    }
}

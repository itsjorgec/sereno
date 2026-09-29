// MacBridgeProtocol.swift — the contract between the Catalyst app and the AppKit bundle.
//
// This file is compiled into BOTH targets (App/Shared is a source path of each).
// The Catalyst app never links macOSBridge: it loads the bundle from
// Contents/PlugIns at launch and talks to its principal class through this
// `@objc` protocol, because the Objective-C runtime is the only thing that can
// carry a type across a dynamically loaded bundle boundary (PRD §3 C1, ADR 0001).
//
// Everything here is main-actor isolated: the bridge exists to touch AppKit.

import Foundation

/// Implemented by `MacBridge`, the principal class of macOSBridge.bundle.
///
/// The explicit `@objc(MacBridgeProtocol)` name is load-bearing. Both targets
/// compile this file, so without it Swift would register two differently
/// mangled Objective-C protocols (`_TtP8APP_NAME17MacBridgeProtocol_` and
/// `_TtP11macOSBridge17MacBridgeProtocol_`), the runtime conformance check in
/// `AppDelegate.loadBridge` would compare those two names, and the bridge would
/// silently fail to load. Pinning one name makes both copies the same protocol.
@MainActor
@objc(MacBridgeProtocol) public protocol MacBridgeProtocol: NSObjectProtocol {
    /// Required so the host app can instantiate the bundle's principal class,
    /// which it only ever sees as `AnyClass`.
    init()

    /// Called once, immediately after the bundle loads.
    func install()

    /// Version of the loaded bundle, surfaced in the launch diagnostics panel.
    var bridgeVersion: String { get }
}

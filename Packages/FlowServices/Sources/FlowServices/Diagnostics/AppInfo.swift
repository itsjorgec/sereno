// AppInfo — who produced a diagnostics report (ADR 0029 §3). FlowUI fills it from `Bundle.main` and the host status.

import Foundation

/// The app's identity and the macOSBridge's presence, for the diagnostics `app` section.
public struct AppInfo: Sendable, Hashable, Codable {
    public var name: String
    /// `CFBundleShortVersionString`.
    public var version: String
    /// `CFBundleVersion`.
    public var build: String
    public var bundleIdentifier: String
    /// `mac`, `pad`, `phone`, … (`UIUserInterfaceIdiom`), or `macos` outside UIKit.
    public var idiom: String
    public var bridgeLoaded: Bool
    public var bridgeVersion: String?

    public init(
        name: String,
        version: String,
        build: String,
        bundleIdentifier: String,
        idiom: String,
        bridgeLoaded: Bool,
        bridgeVersion: String? = nil
    ) {
        self.name = name
        self.version = version
        self.build = build
        self.bundleIdentifier = bundleIdentifier
        self.idiom = idiom
        self.bridgeLoaded = bridgeLoaded
        self.bridgeVersion = bridgeVersion
    }

    /// Reads name, version, build and identifier from `bundle`'s Info.plist, with `"unknown"` for a missing key
    /// (`swift test` runs inside `xctest`, whose bundle has no short version).
    public init(bundle: Bundle, idiom: String, bridgeLoaded: Bool, bridgeVersion: String? = nil) {
        func string(_ key: String) -> String? {
            bundle.object(forInfoDictionaryKey: key) as? String
        }
        self.init(
            name: string("CFBundleDisplayName") ?? string("CFBundleName") ?? "Sereno",
            version: string("CFBundleShortVersionString") ?? "unknown",
            build: string("CFBundleVersion") ?? "unknown",
            bundleIdentifier: bundle.bundleIdentifier ?? "unknown",
            idiom: idiom,
            bridgeLoaded: bridgeLoaded,
            bridgeVersion: bridgeVersion
        )
    }

    /// `"0.1.0 (42)"`, the backup's `app_version`.
    public var versionLine: String {
        "\(version) (\(build))"
    }

    enum CodingKeys: String, CodingKey {
        case name, version, build, idiom
        case bundleIdentifier = "bundle_identifier"
        case bridgeLoaded = "bridge_loaded"
        case bridgeVersion = "bridge_version"
    }
}

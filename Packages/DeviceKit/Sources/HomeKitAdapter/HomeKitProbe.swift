// HomeKitProbe — the read-only HomeKit diagnostics mode behind `--homekit-probe` (PRD §3 C5, §12).
//
// Lives in the adapter target because only it may import HomeKit (ADR 0016); the app shows its fields.
// Slice 4 task 4.4 grows this into the full probe (homes, accessories, services, live values). Today it does
// the one thing that has to happen first: create an `HMHomeManager`, which asks the user for Home access
// once, and report the authorization state and home count.

#if canImport(HomeKit)
    import Foundation
    import HomeKit
    import Observation
    import os

    @Observable
    @MainActor
    public final class HomeKitProbe: NSObject, HMHomeManagerDelegate {
        private static let logger = Logger(subsystem: "sereno.app", category: "homekit-probe")

        /// `true` when the process was launched with `--homekit-probe`.
        public static let isRequested = CommandLine.arguments.contains("--homekit-probe")

        public private(set) var authorization = "waiting for HomeKit…"
        public private(set) var homeSummary = "—"

        private var manager: HMHomeManager?

        override public init() {}

        public func start() {
            guard manager == nil else { return }
            let manager = HMHomeManager()
            manager.delegate = self
            self.manager = manager
            Self.logger.notice("probe started")
        }

        public nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
            let homes = manager.homes.count
            let accessories = manager.homes.reduce(0) { $0 + $1.accessories.count }
            Task { @MainActor in
                homeSummary = "\(homes) home(s), \(accessories) accessor\(accessories == 1 ? "y" : "ies")"
                Self.logger.notice("homes=\(homes, privacy: .public) accessories=\(accessories, privacy: .public)")
                Self.emit("homes=\(homes) accessories=\(accessories)")
            }
        }

        public nonisolated func homeManager(
            _ manager: HMHomeManager,
            didUpdate status: HMHomeManagerAuthorizationStatus
        ) {
            let text = Self.describe(status)
            Task { @MainActor in
                authorization = text
                Self.logger.notice("authorization=\(text, privacy: .public)")
                Self.emit("authorization=\(text)")
            }
        }

        /// Unbuffered console line for `scripts/homekit-probe.sh` (stdout to a file is block-buffered).
        private nonisolated static func emit(_ line: String) {
            FileHandle.standardError.write(Data("homekit-probe: \(line)\n".utf8))
        }

        private nonisolated static func describe(_ status: HMHomeManagerAuthorizationStatus) -> String {
            var parts: [String] = []
            if status.contains(.determined) {
                parts.append("determined")
            }
            if status.contains(.restricted) {
                parts.append("restricted")
            }
            if status.contains(.authorized) {
                parts.append("authorized")
            }
            return parts.isEmpty ? "not determined" : parts.joined(separator: ", ")
        }
    }
#endif

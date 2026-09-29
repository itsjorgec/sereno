// HomeKitAdapter — the only module in the repository that imports HomeKit (PRD §5.1, ADR 0016).
// Every file in this target is wrapped in `#if canImport(HomeKit)` so the module compiles to nothing
// under plain `swift build` on macOS and to the real adapter under the Mac Catalyst app build.
#if canImport(HomeKit)
    import DeviceKit
    import HomeKit

    public enum HomeKitAdapterModule {
        public static let backendID = DeviceKit.homeKitBackendID
    }
#endif

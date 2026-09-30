// HomeKitSetupSpike — PRD §3 C3: does `HMAccessorySetupManager` work on Mac Catalyst 27? (ADR 0025 §5)
//
// The pairing API is iOS-only in the SDKs up to 26.4 (`API_UNAVAILABLE(macCatalyst)`); Apple's docs list Mac
// Catalyst 27.0. A direct call would not compile against an older SDK, so the spike looks the classes up by name
// and invokes `performAccessorySetupUsingRequest:completionHandler:` through the Objective-C runtime. It is only
// run by the probe's "Try accessory setup" button, never automatically, and it presents system UI.

#if canImport(HomeKit)
    import Foundation
    import HomeKit
    import ObjectiveC

    @MainActor
    public enum HomeKitSetupSpike {
        private typealias Completion = @convention(block) (AnyObject?, NSError?) -> Void
        private typealias Perform = @convention(c) (AnyObject, Selector, AnyObject, Completion) -> Void

        private static let managerName = "HMAccessorySetupManager"
        private static let requestName = "HMAccessorySetupRequest"
        private static let selector = NSSelectorFromString("performAccessorySetupUsingRequest:completionHandler:")

        /// Whether this OS exposes the pairing API to this process (macOS/Catalyst 27, or iOS).
        public static var isAvailable: Bool {
            guard #available(macCatalyst 27.0, iOS 15.4, *) else { return false }
            guard let manager = NSClassFromString(managerName) else { return false }
            return NSClassFromString(requestName) != nil && manager.instancesRespond(to: selector)
        }

        /// Calls `HMAccessorySetupManager().performAccessorySetup(using: HMAccessorySetupRequest())` and describes
        /// the outcome in one line: the result, or the error's domain, code and description.
        public static func run() async -> String {
            guard #available(macCatalyst 27.0, iOS 15.4, *) else { return "unavailable: OS older than Catalyst 27" }
            guard isAvailable,
                  let managerType = NSClassFromString(managerName) as? NSObject.Type,
                  let requestType = NSClassFromString(requestName) as? NSObject.Type
            else { return "unavailable: \(managerName) or \(requestName) is not in this runtime" }
            let manager = managerType.init()
            let request = requestType.init()
            let implementation = unsafeBitCast(manager.method(for: selector), to: Perform.self)
            return await withCheckedContinuation { continuation in
                let completion: Completion = { result, error in
                    continuation.resume(returning: describe(result: result, error: error))
                }
                implementation(manager, selector, request, completion)
            }
        }

        private nonisolated static func describe(result: AnyObject?, error: NSError?) -> String {
            if let error {
                return "error domain=\(error.domain) code=\(error.code) \(error.localizedDescription)"
            }
            if let result {
                return "result \(String(describing: result))"
            }
            return "completed with neither result nor error"
        }
    }
#endif

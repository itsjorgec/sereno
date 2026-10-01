// LocationProvider — the "Use my location" source (DESIGN §10; PLAN 6.10). A protocol so tests and previews
// never touch CoreLocation.

import Foundation

enum LocationProviderError: Error, Sendable, Hashable {
    /// Location Services refused Sereno (System Settings › Privacy & Security › Location Services).
    case denied
    case failed(String)
    case busy
    /// No answer within `SettingsModel.locationTimeout`: no prompt appeared, or Location Services never replied.
    case timedOut

    var message: String {
        switch self {
        case .denied:
            "Location access is off for Sereno. Open System Settings › Privacy & Security › Location Services and "
                + "turn on Sereno, or enter the coordinates by hand."
        case let .failed(text): "Could not get your location: \(text)"
        case .busy: "A location request is already running."
        case .timedOut:
            "Timed out waiting for your location after 20 seconds. Check System Settings › Privacy & Security › "
                + "Location Services for Sereno, or enter the coordinates by hand."
        }
    }
}

@MainActor
protocol LocationProvider: AnyObject {
    func currentLocation() async throws -> (latitude: Double, longitude: Double)
}

/// A fixed answer, for tests and previews.
@MainActor
final class StubLocationProvider: LocationProvider {
    var result: Result<(latitude: Double, longitude: Double), LocationProviderError>
    private(set) var calls = 0
    /// Simulates a request that never completes (no prompt, no delegate callback); honours cancellation.
    var neverAnswers = false

    init(result: Result<(latitude: Double, longitude: Double), LocationProviderError> = .success((41.8781, -87.6298))) {
        self.result = result
    }

    func currentLocation() async throws -> (latitude: Double, longitude: Double) {
        calls += 1
        if neverAnswers {
            try await Task.sleep(for: .seconds(3600))
        }
        return try result.get()
    }
}

#if canImport(CoreLocation)
    import CoreLocation
    import os

    /// One-shot `requestWhenInUseAuthorization` + `requestLocation` bridged to async. The manager is created lazily
    /// on the main actor and owned by this object, so its delegate callbacks arrive on the main run loop and it
    /// lives for the whole request (a local manager is released before the prompt answers).
    @MainActor
    final class CoreLocationProvider: NSObject, LocationProvider, CLLocationManagerDelegate {
        private static let log = Logger(subsystem: "dev.sereno", category: "location")

        private var manager: CLLocationManager?
        private var pending: CheckedContinuation<(latitude: Double, longitude: Double), any Error>?
        private var awaitingAuthorization = false

        private func ensureManager() -> CLLocationManager {
            if let manager {
                return manager
            }
            let created = CLLocationManager()
            created.delegate = self
            created.desiredAccuracy = kCLLocationAccuracyKilometer
            manager = created
            return created
        }

        func currentLocation() async throws -> (latitude: Double, longitude: Double) {
            guard pending == nil else { throw LocationProviderError.busy }
            let manager = ensureManager()
            let status = manager.authorizationStatus
            Self.log.notice("location request, authorization status \(status.rawValue)")
            if status == .denied || status == .restricted {
                throw LocationProviderError.denied
            }
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    pending = continuation
                    if status == .notDetermined {
                        awaitingAuthorization = true
                        manager.requestWhenInUseAuthorization()
                    } else {
                        manager.requestLocation()
                    }
                }
            } onCancel: {
                Task { @MainActor in self.finish(.failure(CancellationError())) }
            }
        }

        private func finish(_ result: Result<(latitude: Double, longitude: Double), any Error>) {
            awaitingAuthorization = false
            guard let continuation = pending else { return }
            pending = nil
            continuation.resume(with: result)
        }

        private func authorizationChanged(status: CLAuthorizationStatus) {
            Self.log.notice("authorization changed to \(status.rawValue)")
            guard pending != nil, awaitingAuthorization, status != .notDetermined else { return }
            awaitingAuthorization = false
            if status == .denied || status == .restricted {
                finish(.failure(LocationProviderError.denied))
            } else {
                ensureManager().requestLocation()
            }
        }

        nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            let status = manager.authorizationStatus
            Task { @MainActor in self.authorizationChanged(status: status) }
        }

        nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let last = locations.last else { return }
            let value = (latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
            Task { @MainActor in self.finish(.success(value)) }
        }

        nonisolated func locationManager(_: CLLocationManager, didFailWithError error: any Error) {
            let code = (error as? CLError)?.code.rawValue ?? (error as NSError).code
            let denied = (error as? CLError)?.code == .denied
            let text = error.localizedDescription
            Task { @MainActor in
                Self.log.error("location failed, CLError code \(code): \(text)")
                self
                    .finish(.failure(denied ? LocationProviderError.denied : LocationProviderError
                            .failed("\(text) (code \(code))")))
            }
        }
    }
#endif

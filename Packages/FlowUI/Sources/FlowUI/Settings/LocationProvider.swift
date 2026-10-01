// LocationProvider — the "Use my location" source (DESIGN §10; PLAN 6.10). A protocol so tests and previews
// never touch CoreLocation.

import Foundation

enum LocationProviderError: Error, Sendable, Hashable {
    /// Location Services refused Sereno (System Settings › Privacy & Security › Location Services).
    case denied
    case failed(String)
    case busy

    var message: String {
        switch self {
        case .denied:
            "Location access is off for Sereno. Open System Settings › Privacy & Security › Location Services and "
                + "turn on Sereno, or enter the coordinates by hand."
        case let .failed(text): "Could not get your location: \(text)"
        case .busy: "A location request is already running."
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

    init(result: Result<(latitude: Double, longitude: Double), LocationProviderError> = .success((41.8781, -87.6298))) {
        self.result = result
    }

    func currentLocation() async throws -> (latitude: Double, longitude: Double) {
        calls += 1
        return try result.get()
    }
}

#if canImport(CoreLocation)
    import CoreLocation

    /// One-shot `requestWhenInUseAuthorization` + `requestLocation` bridged to async.
    @MainActor
    final class CoreLocationProvider: NSObject, LocationProvider, CLLocationManagerDelegate {
        private let manager = CLLocationManager()
        private var pending: CheckedContinuation<(latitude: Double, longitude: Double), any Error>?

        override init() {
            super.init()
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
        }

        func currentLocation() async throws -> (latitude: Double, longitude: Double) {
            guard pending == nil else { throw LocationProviderError.busy }
            return try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                switch manager.authorizationStatus {
                case .denied, .restricted: finish(.failure(LocationProviderError.denied))
                case .notDetermined: manager.requestWhenInUseAuthorization()
                default: manager.requestLocation()
                }
            }
        }

        private func finish(_ result: Result<(latitude: Double, longitude: Double), any Error>) {
            guard let continuation = pending else { return }
            pending = nil
            continuation.resume(with: result)
        }

        private func authorizationChanged(denied: Bool, undetermined: Bool) {
            guard pending != nil, !undetermined else { return }
            if denied {
                finish(.failure(LocationProviderError.denied))
            } else {
                manager.requestLocation()
            }
        }

        nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            let status = manager.authorizationStatus
            let denied = status == .denied || status == .restricted
            let undetermined = status == .notDetermined
            Task { @MainActor in self.authorizationChanged(denied: denied, undetermined: undetermined) }
        }

        nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let last = locations.last else { return }
            let value = (latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
            Task { @MainActor in self.finish(.success(value)) }
        }

        nonisolated func locationManager(_: CLLocationManager, didFailWithError error: any Error) {
            let denied = (error as? CLError)?.code == .denied
            let text = error.localizedDescription
            Task { @MainActor in
                self.finish(.failure(denied ? LocationProviderError.denied : LocationProviderError.failed(text)))
            }
        }
    }
#endif

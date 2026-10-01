// SettingsModel — the state and actions behind the five panes. Everything the runtime stores goes through the
// `AppRuntime` calls 6.6 added; nothing here persists on its own.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation

@MainActor
@Observable
final class SettingsModel {
    @ObservationIgnored let runtime: AppRuntime
    @ObservationIgnored private let locationProvider: any LocationProvider
    @ObservationIgnored private let tester: any NotificationTesting
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored let timeZone: TimeZone

    // General › Location
    var location = LocationForm()
    private(set) var storedLocation: (latitude: Double, longitude: Double)?
    private(set) var locationNote: String?
    private(set) var locationBusy = false
    @ObservationIgnored var locationTimeoutDuration: Duration = SettingsModel.locationTimeout

    // Notifications
    private(set) var authorization: NotificationAuthorization?
    private(set) var testResult: String?

    // Webhook
    var webhook = WebhookForm()
    @ObservationIgnored private(set) var webhookBase = WebhookServerConfiguration()
    private(set) var webhookNote: String?
    private(set) var webhookBusy = false

    // Advanced
    var retention = RetentionForm()
    private(set) var payloadBytes: Int?
    private(set) var pruneNote: String?
    private(set) var advancedNote: String?

    init(
        runtime: AppRuntime,
        locationProvider: (any LocationProvider)? = nil,
        tester: (any NotificationTesting)? = nil,
        timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runtime = runtime
        #if canImport(CoreLocation)
            self.locationProvider = locationProvider ?? CoreLocationProvider()
        #else
            self.locationProvider = locationProvider ?? StubLocationProvider(result: .failure(.denied))
        #endif
        self.tester = tester ?? NotificationTester()
        self.timeZone = timeZone
        self.now = now
    }

    // MARK: Location

    var timeZoneCentroid: TimeZoneCentroids.Centroid? {
        TimeZoneCentroids.centroid(for: timeZone)
    }

    var solarLine: String {
        SolarPreview.line(
            latitude: storedLocation?.latitude, longitude: storedLocation?.longitude, now: now(), timeZone: timeZone
        )
    }

    func loadLocation() async {
        if let stored = try? await runtime.location() {
            storedLocation = stored
            location = LocationForm(latitude: stored.latitude, longitude: stored.longitude)
        } else {
            storedLocation = nil
        }
    }

    /// Saves valid coordinates, or clears the stored location when both fields are blank.
    func saveLocation() async {
        switch location.outcome {
        case .empty: await clearLocation()
        case .incomplete: locationNote = "Enter both latitude and longitude."
        case .invalid: locationNote = "Fix the highlighted fields first."
        case let .valid(latitude, longitude): await store(latitude: latitude, longitude: longitude, note: "Saved.")
        }
    }

    func clearLocation() async {
        do {
            try await runtime.clearLocation()
            storedLocation = nil
            location = LocationForm()
            locationNote = "Location cleared. Sunrise and sunset schedules will not fire."
        } catch {
            locationNote = "Could not clear the location."
        }
    }

    func prefillFromTimeZone() async {
        guard let centroid = timeZoneCentroid else { return }
        await store(
            latitude: centroid.latitude, longitude: centroid.longitude,
            note: "Filled in from \(centroid.city) (approximate — adjust if needed)."
        )
    }

    /// Seconds before "Use my location" gives up.
    static let locationTimeout: Duration = .seconds(20)

    func useMyLocation() async {
        guard !locationBusy else { return }
        locationBusy = true
        locationNote = nil
        defer { locationBusy = false }
        do {
            let found = try await requestLocation()
            await store(latitude: found.latitude, longitude: found.longitude, note: "Saved your current location.")
        } catch let error as LocationProviderError {
            locationNote = error.message
        } catch is CancellationError {
            locationNote = "Location request cancelled."
        } catch {
            locationNote = LocationProviderError.failed(error.localizedDescription).message
        }
    }

    /// The provider raced against the timeout: when the timer wins it cancels the request (providers honour
    /// cancellation) and the caller sees `.timedOut`.
    private func requestLocation() async throws -> (latitude: Double, longitude: Double) {
        let provider = locationProvider
        let timeout = locationTimeoutDuration
        var timedOut = false
        let work = Task { try await provider.currentLocation() }
        let timer = Task {
            try await Task.sleep(for: timeout)
            timedOut = true
            work.cancel()
        }
        defer { timer.cancel() }
        do {
            return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch is CancellationError {
            throw timedOut ? LocationProviderError.timedOut : CancellationError()
        }
    }

    private func store(latitude: Double, longitude: Double, note: String) async {
        do {
            try await runtime.setLocation(latitude: latitude, longitude: longitude)
            storedLocation = (latitude, longitude)
            location = LocationForm(latitude: latitude, longitude: longitude)
            locationNote = note
        } catch {
            locationNote = "Could not save the location."
        }
    }

    // MARK: Notifications

    func refreshAuthorization() async {
        authorization = await runtime.notificationAuthorization()
    }

    func requestAuthorization() async {
        authorization = await runtime.requestNotificationAuthorization()
    }

    func sendTestNotification() async {
        testResult = await tester.sendTest()
        await refreshAuthorization()
    }

    // MARK: Webhook

    func loadWebhook() async {
        let configuration = await runtime.loadWebhookConfiguration()
        webhookBase = configuration
        webhook = WebhookForm(configuration)
    }

    func applyWebhook() async {
        guard !webhookBusy, let configuration = webhook.configuration(over: webhookBase) else { return }
        webhookBusy = true
        webhookNote = nil
        defer { webhookBusy = false }
        await runtime.reconfigureWebhook(configuration)
        webhookBase = configuration
        webhookNote = "Applied."
    }

    // MARK: Advanced

    func loadAdvanced() async {
        let days = await (try? runtime.retentionDays()) ?? 30
        let bytes = await (try? runtime.retentionMaxBytes()) ?? 500 * RetentionForm.bytesPerMegabyte
        let concurrent = await (try? runtime.maxConcurrentRuns()) ?? 4
        retention = RetentionForm(days: days, maxBytes: bytes, concurrent: concurrent)
        payloadBytes = try? await runtime.payloadBytes()
    }

    func saveAdvanced() async {
        guard let days = retention.days, let bytes = retention.maxBytes, let concurrent = retention.concurrent else {
            advancedNote = "Fix the highlighted fields first."
            return
        }
        do {
            try await runtime.setRetentionDays(days)
            try await runtime.setRetentionMaxBytes(bytes)
            try await runtime.setMaxConcurrentRuns(concurrent)
            advancedNote = "Saved. Max concurrent runs takes effect on restart."
        } catch {
            advancedNote = "Could not save these settings."
        }
    }

    func pruneNow() async {
        do {
            let result = try await runtime.pruneNow()
            pruneNote = Self.pruneText(result)
            payloadBytes = result.remainingPayloadBytes
        } catch {
            pruneNote = "Could not prune."
        }
    }

    static func pruneText(_ result: PruneResult) -> String {
        let runs = result.runsDeleted == 1 ? "1 run" : "\(result.runsDeleted) runs"
        let left = ByteText.string(result.remainingPayloadBytes)
        return "Deleted \(runs) (\(result.executionsDeleted) executions). \(left) left."
    }
}

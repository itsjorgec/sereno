// SettingsModel — the state and actions behind the five panes. Everything the runtime stores goes through the
// `AppRuntime` calls 6.6 added; nothing here persists on its own.

import DeviceKit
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
    /// Where the device-log keys are read and written; `nil` means the runtime's open database (tests inject one).
    @ObservationIgnored private let databaseOverride: AppDatabase?
    /// Tells the recorder the device-log keys changed; the runtime's by default, a spy in tests.
    @ObservationIgnored private let deviceLogChanged: @MainActor () async -> Void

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
    var deviceLog = DeviceLogForm()
    private(set) var payloadBytes: Int?
    private(set) var pruneNote: String?
    private(set) var advancedNote: String?

    init(
        runtime: AppRuntime,
        locationProvider: (any LocationProvider)? = nil,
        tester: (any NotificationTesting)? = nil,
        timeZone: TimeZone = .current,
        database: AppDatabase? = nil,
        deviceLogChanged: (@MainActor () async -> Void)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runtime = runtime
        databaseOverride = database
        self.deviceLogChanged = deviceLogChanged ?? { await runtime.deviceLogSettingsChanged() }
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
        await loadDeviceLog()
    }

    /// The database the device-log keys live in (ADR 0030 §6); `nil` while the runtime is stopped.
    private func settingsDatabase() async -> AppDatabase? {
        if let databaseOverride {
            return databaseOverride
        }
        return await runtime.database
    }

    func loadDeviceLog() async {
        guard let database = await settingsDatabase() else { return }
        let enabled = await (try? database.deviceLogEnabled()) ?? SettingsDefault.deviceLogEnabled
        let days = await (try? database.deviceLogRetentionDays()) ?? SettingsDefault.deviceLogRetentionDays
        let bytes = await (try? database.deviceLogMaxBytes()) ?? SettingsDefault.deviceLogMaxBytes
        let excluded = await (try? database.deviceLogExcludedCapabilities()) ?? []
        var form = DeviceLogForm(enabled: enabled, days: days, maxBytes: bytes, excluded: excluded)
        // Non-standard capabilities seen on current devices (with their names) and in the log (D-62).
        var names: [String: [String]] = [:]
        for device in await runtime.deviceHub?.devices() ?? [] {
            for capability in device.capabilities where !Capability.standard.contains(capability) {
                names[capability.stringValue, default: []].append(device.name)
            }
        }
        let logged = await (try? DeviceLogRepository(database: database).distinctCapabilities()) ?? []
        form.setObserved(slugs: Array(names.keys) + logged, deviceNames: names)
        deviceLog = form
    }

    func saveDeviceLog() async throws {
        guard let database = await settingsDatabase() else { return }
        guard let days = deviceLog.days, let bytes = deviceLog.maxBytes else {
            return
        }
        try await database.setSetting(SettingsKey.deviceLogEnabled, to: .bool(deviceLog.enabled))
        try await database.setSetting(SettingsKey.deviceLogRetentionDays, to: .number(Double(days)))
        try await database.setSetting(SettingsKey.deviceLogMaxBytes, to: .number(Double(bytes)))
        try await database.setSetting(
            SettingsKey.deviceLogExcludedCapabilities,
            to: .array(deviceLog.excluded.map(JSONValue.string))
        )
        await deviceLogChanged()
    }

    func saveAdvanced() async {
        guard let days = retention.days, let bytes = retention.maxBytes, let concurrent = retention.concurrent,
              deviceLog.isValid
        else {
            advancedNote = "Fix the highlighted fields first."
            return
        }
        do {
            try await runtime.setRetentionDays(days)
            try await runtime.setRetentionMaxBytes(bytes)
            try await runtime.setMaxConcurrentRuns(concurrent)
            try await saveDeviceLog()
            advancedNote = "Saved. Max concurrent runs takes effect on restart."
        } catch {
            advancedNote = "Could not save these settings."
        }
    }

    func pruneNow() async {
        do {
            let result = try await runtime.pruneAll()
            pruneNote = Self.pruneText(result)
            payloadBytes = result.runs.remainingPayloadBytes
        } catch {
            pruneNote = "Could not prune."
        }
    }

    /// Runs, device events and user-table rows deleted by Prune now, then the run payload left (D-68).
    static func pruneText(_ result: RetentionResult) -> String {
        let runs = count(result.runs.runsDeleted, "run")
        let events = count(result.deviceLog.rowsDeleted, "device event")
        let rows = count(result.userTableRowsDeleted, "row")
        let left = ByteText.string(result.runs.remainingPayloadBytes)
        return "Deleted \(runs) (\(result.runs.executionsDeleted) executions), \(events) and \(rows) from user tables. "
            + "\(left) left."
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }
}

/// Settings › Advanced › Device event log (ADR 0030 §6, D-57): the four `device_log.*` keys; exclusions are picked from
/// capability chips (D-62).
struct DeviceLogForm: Sendable, Hashable {
    static let bytesPerMegabyte = RetentionForm.bytesPerMegabyte

    var enabled = SettingsDefault.deviceLogEnabled
    var daysText = String(SettingsDefault.deviceLogRetentionDays)
    var megabytesText = String(SettingsDefault.deviceLogMaxBytes / bytesPerMegabyte)
    /// Capability slugs never recorded: lower-cased, no duplicates, first-seen order (D-62).
    private(set) var excluded: [String] = []
    /// Non-standard slugs seen on devices or in the log and not yet excluded, by display name (D-62).
    private(set) var observedExtra: [String] = []
    /// Names of the current devices carrying each observed slug, for the chip tooltip.
    private(set) var observedDeviceNames: [String: [String]] = [:]

    init(
        enabled: Bool = SettingsDefault.deviceLogEnabled,
        days: Int = SettingsDefault.deviceLogRetentionDays,
        maxBytes: Int = SettingsDefault.deviceLogMaxBytes,
        excluded: [String] = SettingsDefault.deviceLogExcludedCapabilities
    ) {
        self.enabled = enabled
        daysText = String(days)
        megabytesText = String(max(1, maxBytes / Self.bytesPerMegabyte))
        self.excluded = []
        for slug in excluded {
            add(slug: slug)
        }
    }

    private static func positive(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 1 ? $0 : nil }
    }

    var days: Int? {
        Self.positive(daysText)
    }

    var maxBytes: Int? {
        guard let megabytes = Self.positive(megabytesText),
              megabytes <= Int.max / Self.bytesPerMegabyte else { return nil }
        return megabytes * Self.bytesPerMegabyte
    }

    private static func normalised(_ slug: String) -> String {
        let trimmed = slug.trimmingCharacters(in: .whitespaces)
        // `custom(<id>)` ids are vendor-defined and may be case-sensitive; only standard slugs are lower-cased.
        return trimmed.hasPrefix("custom(") ? trimmed : trimmed.lowercased()
    }

    mutating func add(slug: String) {
        let slug = Self.normalised(slug)
        if !slug.isEmpty, !excluded.contains(slug) {
            excluded.append(slug)
        }
    }

    mutating func setObserved(slugs: [String], deviceNames: [String: [String]]) {
        let standard = Set(Capability.standard.map(\.stringValue))
        let unique = Set(slugs.map(Self.normalised)).subtracting(standard).subtracting(excluded).subtracting([""])
        observedExtra = unique.sorted { Self.label($0) == Self.label($1) ? $0 < $1 : Self.label($0) < Self.label($1) }
        observedDeviceNames = deviceNames.mapValues { Array(Set($0)).sorted() }
    }

    /// The chip label for a slug: the capability's display name, or the raw slug when it is unknown.
    static func label(_ slug: String) -> String {
        Capability(string: slug)?.displayName ?? slug
    }

    /// The chip tooltip: the names of the current devices that carry the slug, if any.
    func deviceHelp(_ slug: String) -> String {
        observedDeviceNames[slug]?.joined(separator: ", ") ?? "Seen in the device log"
    }

    func isExcluded(_ capability: Capability) -> Bool {
        excluded.contains(capability.stringValue)
    }

    mutating func toggle(_ capability: Capability) {
        if isExcluded(capability) {
            remove(slug: capability.stringValue)
        } else {
            add(slug: capability.stringValue)
        }
    }

    mutating func remove(slug: String) {
        let slug = Self.normalised(slug)
        excluded.removeAll { $0 == slug }
    }

    /// Saved slugs that are not a standard capability (vendor `custom(…)` ids, slugs typed under the old UI).
    var extraExcluded: [String] {
        let standard = Set(Capability.standard.map(\.stringValue))
        return excluded.filter { !standard.contains($0) }
    }

    var daysMessage: String? {
        days == nil ? "Enter a whole number of days, 1 or more." : nil
    }

    var megabytesMessage: String? {
        maxBytes == nil ? "Enter a whole number of megabytes, 1 or more." : nil
    }

    var isValid: Bool {
        days != nil && maxBytes != nil
    }
}

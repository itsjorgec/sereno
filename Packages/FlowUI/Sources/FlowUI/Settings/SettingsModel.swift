// SettingsModel — the state and actions behind the Location, Notifications, Webhook, MCP and Advanced panes.
// Everything the runtime stores goes through the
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
    /// Asks for Touch ID before the webhook server leaves loopback (`AppModel.sensitiveConfirmer`, ADR 0038 §2
    /// rule 2) and before the four MCP gestures (ADR 0038 note 2026-11-17); `nil` proceeds as before (previews,
    /// tests that do not test it).
    @ObservationIgnored private let confirmSensitive: (@MainActor (String) async -> Bool)?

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

    /// MCP (D-139, ADR 0039 §6)
    var mcp = MCPForm()
    /// The configuration last loaded or applied; the first-run text, the URL and both connect copies read it.
    private(set) var mcpBase = MCPServerConfiguration()
    private(set) var mcpNote: String?
    private(set) var mcpBusy = false
    /// The token after Reveal or Rotate. It lives only here: never stored, logged, exported or put in a tooltip, and
    /// cleared when the pane disappears (``mcpPaneDisappeared()``).
    private(set) var mcpRevealedToken: String?
    /// The D-105 red confirm before Rotate is up.
    var mcpRotatePending = false
    /// The "Copied" confirmation of Copy for Claude Code, shown only after Touch ID allowed the copy (D-129).
    @ObservationIgnored let mcpCopyConfirmation = CopyConfirmation()
    /// The same for Copy JSON for other clients.
    @ObservationIgnored let mcpJSONCopyConfirmation = CopyConfirmation()
    /// Writes the pasteboard (the general pasteboard; a recorder in tests).
    @ObservationIgnored private let pasteboard: @MainActor (String) -> Void

    // Advanced
    var retention = RetentionForm()
    var deviceLog = DeviceLogForm()
    /// The exclusion list as this pane last loaded or saved it; Save applies only the difference from it.
    private var loadedExcluded = DeviceLogForm().excluded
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
        confirmSensitive: (@MainActor (String) async -> Bool)? = nil,
        pasteboard: (@MainActor (String) -> Void)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runtime = runtime
        self.confirmSensitive = confirmSensitive
        self.pasteboard = pasteboard ?? { CopyJSON.copyToPasteboard($0) }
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

    /// Applies the form. Turning `bindLAN` on over the applied configuration asks for Touch ID first (ADR 0038 §2
    /// rule 2); a refusal applies nothing and puts the Bind segment back on `127.0.0.1`. Going back to loopback does
    /// not ask.
    func applyWebhook() async {
        guard !webhookBusy, let configuration = webhook.configuration(over: webhookBase) else { return }
        webhookBusy = true
        webhookNote = nil
        defer { webhookBusy = false }
        if configuration.bindLAN, !webhookBase.bindLAN, let confirmSensitive,
           await !confirmSensitive(SensitiveReason.webhookLAN)
        {
            webhook.bindLAN = webhookBase.bindLAN
            return
        }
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
        // Other (non-standard) capabilities on current devices (per device, D-71) and in the log's state rows (D-62),
        // named by the owner's alias first (ADR 0037, D-140), else HomeKit where the accessory names them: live
        // devices first, then the cache (removed devices).
        let live = await runtime.deviceHub?.devices() ?? []
        let devices = live.map { device in
            ExclusionDevice(
                id: device.id.rawValue, name: device.name, room: device.room,
                slugs: device.capabilities.map(\.stringValue), type: DeviceLabels.typeName(device.type)
            )
        }
        let repository = DeviceLogRepository(database: database)
        let logged = await (try? repository.distinctCapabilities()) ?? []
        let cachedNames = await (try? repository.capabilityNames()) ?? [:]
        let names = DeviceLogForm.names(cached: cachedNames, devices: live)
        form.setObserved(
            logged: logged,
            devices: devices,
            names: names,
            hidden: DeviceLogForm.hiddenSlugs(devices: live)
        )
        deviceLog = form
        loadedExcluded = form.excluded
    }

    func saveDeviceLog() async throws {
        guard let database = await settingsDatabase() else { return }
        guard let days = deviceLog.days, let bytes = deviceLog.maxBytes else {
            return
        }
        try await database.setSetting(SettingsKey.deviceLogEnabled, to: .bool(deviceLog.enabled))
        try await database.setSetting(SettingsKey.deviceLogRetentionDays, to: .number(Double(days)))
        try await database.setSetting(SettingsKey.deviceLogMaxBytes, to: .number(Double(bytes)))
        try await saveExclusions(to: database)
        await deviceLogChanged()
    }

    /// Applies what the user changed in this pane since it loaded (additions, then removals) to the CURRENT stored
    /// list through the atomic accessor, so an exclusion made elsewhere meanwhile (the device page) survives. Writes
    /// nothing when nothing changed. The pane then shows the merged stored list.
    private func saveExclusions(to database: AppDatabase) async throws {
        let wanted = deviceLog.excluded
        let added = wanted.filter { !loadedExcluded.contains($0) }
        let removed = loadedExcluded.filter { !wanted.contains($0) }
        guard !added.isEmpty || !removed.isEmpty else { return }
        for slug in added {
            try await database.setDeviceLogCapability(slug, excluded: true)
        }
        for slug in removed {
            try await database.setDeviceLogCapability(slug, excluded: false)
        }
        let merged = try await database.deviceLogExcludedCapabilities()
        deviceLog.replaceExcluded(merged)
        loadedExcluded = deviceLog.excluded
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

// MARK: - MCP (D-139, ADR 0039 §6)

extension SettingsModel {
    func loadMCP() async {
        let configuration = await runtime.loadMCPConfiguration()
        mcpBase = configuration
        mcp = MCPForm(configuration)
    }

    /// Applies the form. Turning access on over the applied configuration asks for Touch ID first (`mcpEnable`); a
    /// refusal applies nothing and puts the switch back off. Turning it off never asks and stops the listener at
    /// once, with the last applied port while the typed one is invalid.
    func applyMCP() async {
        guard !mcpBusy else { return }
        var configuration = mcpBase
        if let valid = mcp.configuration(over: mcpBase) {
            configuration = valid
        } else if mcp.enabled {
            mcp.enabled = mcpBase.enabled
            mcpNote = "Fix the port first."
            return
        } else {
            configuration.enabled = false
        }
        mcpBusy = true
        mcpNote = nil
        defer { mcpBusy = false }
        if configuration.enabled, !mcpBase.enabled, await !confirmMCP(SensitiveReason.mcpEnable) {
            mcp.enabled = mcpBase.enabled
            return
        }
        do {
            try await runtime.reconfigureMCP(configuration)
            mcpBase = configuration
            mcpNote = "Applied."
        } catch {
            mcp.enabled = mcpBase.enabled
            mcpNote = "Could not apply these settings."
        }
    }

    /// Reveal: Touch ID (`mcpReveal`), then the token, shown until the pane disappears.
    func revealMCPToken() async {
        guard !mcpBusy, mcpRevealedToken == nil else { return }
        mcpBusy = true
        defer { mcpBusy = false }
        guard await confirmMCP(SensitiveReason.mcpReveal) else { return }
        do {
            mcpRevealedToken = try await runtime.mcpToken()
        } catch {
            mcpNote = "Could not read the access token."
        }
    }

    /// Hide: masks the token again; never asks.
    func hideMCPToken() {
        mcpRevealedToken = nil
    }

    /// The applied port's endpoint, `http://127.0.0.1:<port>/mcp`.
    var mcpURL: String {
        AppRuntime.mcpURL(port: mcpBase.port)
    }

    /// Copy beside the URL: the URL is not secret, so it never asks.
    func copyMCPURL() {
        pasteboard(mcpURL)
    }

    /// Copy for Claude Code: Touch ID (`mcpCopy`), then the `claude mcp add …` line for the applied port on the
    /// pasteboard. A refusal leaves the pasteboard untouched.
    func copyMCPConnectLine() async {
        await copyMCPConnect(confirmation: mcpCopyConfirmation) { AppRuntime.mcpConnectLine(port: $0, token: $1) }
    }

    /// Copy JSON for other clients: the same gate (`mcpCopy`), then the `mcpServers` snippet
    /// (`AppRuntime.mcpConnectJSON`) on the pasteboard.
    func copyMCPConnectJSON() async {
        await copyMCPConnect(confirmation: mcpJSONCopyConfirmation) { AppRuntime.mcpConnectJSON(port: $0, token: $1) }
    }

    private func copyMCPConnect(
        confirmation: CopyConfirmation,
        text: (_ port: UInt16, _ token: String) -> String
    ) async {
        guard !mcpBusy else { return }
        mcpBusy = true
        defer { mcpBusy = false }
        guard await confirmMCP(SensitiveReason.mcpCopy) else { return }
        do {
            let token = try await runtime.mcpToken()
            pasteboard(text(mcpBase.port, token))
            confirmation.confirm()
        } catch {
            mcpNote = "Could not read the access token."
        }
    }

    /// Rotate: opens the D-105 red confirm; nothing changes until its red button.
    func requestMCPRotate() {
        guard !mcpBusy else { return }
        mcpRotatePending = true
    }

    func cancelMCPRotate() {
        mcpRotatePending = false
    }

    /// The red confirm's button: Touch ID (`mcpRotate`), then a new token, shown revealed. The old token is refused
    /// from the moment this succeeds (ADR 0039 §3). Without the confirm open it does nothing.
    func rotateMCPToken() async {
        guard mcpRotatePending, !mcpBusy else { return }
        mcpRotatePending = false
        mcpBusy = true
        defer { mcpBusy = false }
        guard await confirmMCP(SensitiveReason.mcpRotate) else { return }
        do {
            mcpRevealedToken = try await runtime.rotateMCPToken()
            mcpNote = "Rotated. Copy the new token into your MCP client."
        } catch {
            mcpNote = "Could not rotate the access token."
        }
    }

    /// The pane is gone: the revealed token is forgotten and an open confirm closes.
    func mcpPaneDisappeared() {
        mcpRevealedToken = nil
        mcpRotatePending = false
    }

    private func confirmMCP(_ reason: String) async -> Bool {
        guard let confirmSensitive else { return true }
        return await confirmSensitive(reason)
    }
}

/// A live device as the exclusion picker sees it: its non-standard capability slugs (D-71).
struct ExclusionDevice: Sendable, Hashable {
    var id: String
    var name: String
    var room: String?
    var slugs: [String]
    /// The device type's display name, used only to tell apart devices that share a title.
    var type: String?

    init(id: String, name: String, room: String?, slugs: [String], type: String? = nil) {
        self.id = id
        self.name = name
        self.room = room
        self.slugs = slugs
        self.type = type
    }

    /// "Eve Energy · Living room", or the name alone.
    var title: String {
        guard let room, !room.isEmpty else { return name }
        return "\(name) · \(room)"
    }

    /// Section titles by device id. Devices that share a ``title`` get a disambiguator: the device type when the
    /// types of the group are all known and differ, else " · 2", " · 3" in id order (the first keeps its title).
    static func uniqueTitles(_ devices: [ExclusionDevice]) -> [String: String] {
        var result: [String: String] = [:]
        for group in Dictionary(grouping: devices, by: \.title).values {
            let ordered = group.sorted { $0.id < $1.id }
            let types = ordered.compactMap { $0.type.flatMap { $0.isEmpty ? nil : $0 } }
            let byType = ordered.count > 1 && types.count == ordered.count && Set(types).count == types.count
            for (index, device) in ordered.enumerated() {
                if ordered.count == 1 {
                    result[device.id] = device.title
                } else if byType {
                    result[device.id] = "\(device.title) · \(types[index])"
                } else if index == 0 {
                    result[device.id] = device.title
                } else {
                    result[device.id] = "\(device.title) · \(index + 1)"
                }
            }
        }
        return result
    }
}

/// A chip of the "Excluded capabilities" row.
struct ExclusionChip: Sendable, Hashable, Identifiable {
    let slug: String
    let label: String
    let help: String

    var id: String {
        slug
    }
}

/// Settings › Advanced › Device event log (ADR 0030 §6, D-57): the four `device_log.*` keys; exclusions are
/// picked, never typed (D-62), from the "Add exclusion…" picker (D-71).
struct DeviceLogForm: Sendable, Hashable {
    static let bytesPerMegabyte = RetentionForm.bytesPerMegabyte

    var enabled = SettingsDefault.deviceLogEnabled
    var daysText = String(SettingsDefault.deviceLogRetentionDays)
    var megabytesText = String(SettingsDefault.deviceLogMaxBytes / bytesPerMegabyte)
    /// Capability slugs never recorded: lower-cased, no duplicates, first-seen order (D-62).
    private(set) var excluded: [String] = []
    /// Non-standard slugs seen on live devices or in the log, excluded or not, sorted by label.
    private(set) var observed: [String] = []
    /// Live devices that carry non-standard slugs, sorted by name; each device's slugs sorted by label.
    private(set) var observedDevices: [ExclusionDevice] = []
    /// Names of the current devices carrying each observed slug, for the chip tooltip.
    private(set) var observedDeviceNames: [String: [String]] = [:]
    /// Characteristic names by slug: the owner's alias, else HomeKit's own name (`Device.displayName(of:)`, live
    /// devices over the cache, ADR 0037, D-71, D-140).
    private(set) var capabilityNames: [String: String] = [:]
    /// Slugs whose alias is Hidden: still offered here, marked Hidden, because the log keeps writing them (D-140).
    private(set) var hiddenSlugs: Set<String> = []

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

    /// Replaces the list with `slugs` under the same rules as `init` (normalised, no duplicates, given order).
    mutating func replaceExcluded(_ slugs: [String]) {
        excluded = []
        for slug in slugs {
            add(slug: slug)
        }
    }

    mutating func add(slug: String) {
        let slug = Self.normalised(slug)
        if !slug.isEmpty, !excluded.contains(slug) {
            excluded.append(slug)
        }
    }

    /// The capability names the log writes for reachability and added/removed rows (`DeviceLogCapability`,
    /// FlowServices/DeviceLog/DeviceLogMapping.swift). They are not capabilities and are never offered (D-71).
    static let kindMarkers: Set<String> = [DeviceLogCapability.reachable, DeviceLogCapability.device]

    private func byLabel(_ lhs: String, _ rhs: String) -> Bool {
        let left = label(lhs)
        let right = label(rhs)
        return left == right ? lhs < rhs : left < right
    }

    /// The non-standard slugs among `slugs`, normalised, without kind markers, unique and sorted by label.
    private func nonStandard(_ slugs: [String]) -> [String] {
        let skip = Set(Capability.standard.map(\.stringValue)).union(Self.kindMarkers).union([""])
        return Set(slugs.map(Self.normalised)).subtracting(skip).sorted(by: byLabel)
    }

    /// Sets what the picker offers: `logged` slugs from the log's state rows, `devices` from the hub, and
    /// `names`, the owner's alias or HomeKit's own name for custom characteristics by slug (D-71, D-140), and the
    /// `hidden` slugs.
    mutating func setObserved(
        logged: [String], devices: [ExclusionDevice], names: [String: String] = [:], hidden: Set<String> = []
    ) {
        hiddenSlugs = hidden
        capabilityNames = names.compactMapValues { name in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        observedDevices = devices
            .map {
                ExclusionDevice(id: $0.id, name: $0.name, room: $0.room, slugs: nonStandard($0.slugs), type: $0.type)
            }
            .filter { !$0.slugs.isEmpty }
            .sorted { ($0.name, $0.room ?? "", $0.id) < ($1.name, $1.room ?? "", $1.id) }
        observed = nonStandard(logged + observedDevices.flatMap(\.slugs))
        var names: [String: [String]] = [:]
        for device in observedDevices {
            for slug in device.slugs {
                names[slug, default: []].append(device.name)
            }
        }
        observedDeviceNames = names.mapValues { Array(Set($0)).sorted() }
    }

    /// Non-standard slugs seen but not excluded.
    var observedExtra: [String] {
        observed.filter { !excluded.contains($0) }
    }

    /// The names for the picker: `cached` (removed devices) under each live device's `displayName(of:)` for its
    /// custom capabilities (alias, else HomeKit's name; keyed by characteristic UUID, so one flat map is right).
    static func names(cached: [String: String], devices: [Device]) -> [String: String] {
        devices.reduce(into: cached) { names, device in
            names.merge(device.capabilityNames) { _, live in live }
            for capability in device.capabilities where capability.isVendor {
                guard device.capabilityAliases[capability] != nil else { continue }
                names[capability.stringValue] = device.displayName(of: capability)
            }
        }
    }

    /// The slugs a live device's Hidden alias covers.
    static func hiddenSlugs(devices: [Device]) -> Set<String> {
        Set(devices.flatMap { device in
            device.capabilityAliases.values.filter(\.hidden).map(\.capability.stringValue)
        })
    }

    /// A capability's label: the owner's alias, else HomeKit's own name for a non-standard characteristic when `names`
    /// has one (D-71),
    /// else ``typeLabel(_:)``. Names are never invented.
    static func label(_ slug: String, names: [String: String] = [:]) -> String {
        homeKitName(slug, names: names) ?? typeLabel(slug)
    }

    /// The label with this form's ``capabilityNames``.
    func label(_ slug: String) -> String {
        Self.label(slug, names: capabilityNames)
    }

    /// The short type shown beside a name ("Characteristic 0000000D"), then "Hidden" for a Hidden alias (D-140);
    /// `nil` when the label already is the type and nothing is hidden.
    func detail(_ slug: String) -> String? {
        let type = Self.homeKitName(slug, names: capabilityNames) == nil ? nil : Self.typeLabel(slug)
        let parts = [type, hiddenSlugs.contains(slug) ? "Hidden" : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The owner's alias or HomeKit's name for a non-standard slug, `nil` for a standard one or when none is known.
    private static func homeKitName(_ slug: String, names: [String: String]) -> String? {
        guard let capability = Capability(string: slug), capability.isVendor else { return nil }
        let label = capability.displayName(in: names)
        return label == capability.displayName ? nil : label
    }

    /// A capability's display name by type; an Other characteristic HomeKit gives no name reads
    /// "Characteristic 1B1515F2", the first 8 characters of its id (D-89).
    static func typeLabel(_ slug: String) -> String {
        guard let capability = Capability(string: slug) else { return slug }
        guard case let .custom(id) = capability else { return capability.displayName }
        return "Characteristic \(String(id.uppercased().prefix(8)))"
    }

    /// The row's chips, in exclusion order.
    var excludedChips: [ExclusionChip] {
        excluded.map { slug in
            let standard = Capability(string: slug).map { !$0.isVendor } ?? false
            guard !standard else { return ExclusionChip(slug: slug, label: label(slug), help: slug) }
            let help = [detail(slug), deviceHelp(slug)].compactMap(\.self).joined(separator: " · ")
            return ExclusionChip(slug: slug, label: label(slug), help: help)
        }
    }

    mutating func setExcluded(slug: String, _ isExcluded: Bool) {
        if isExcluded {
            add(slug: slug)
        } else {
            remove(slug: slug)
        }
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

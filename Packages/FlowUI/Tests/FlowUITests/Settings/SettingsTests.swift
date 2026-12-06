import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

struct LocationFormTests {
    @Test func validCoordinates() {
        let form = LocationForm(latitudeText: "41.8781", longitudeText: "-87.6298")
        #expect(form.outcome == .valid(latitude: 41.8781, longitude: -87.6298))
        #expect(form.latitudeMessage == nil)
    }

    @Test func boundariesAreInclusive() {
        #expect(LocationForm(latitudeText: "90", longitudeText: "180").outcome == .valid(latitude: 90, longitude: 180))
        #expect(LocationForm(latitudeText: "-90", longitudeText: "-180").outcome
            == .valid(latitude: -90, longitude: -180))
    }

    @Test func latitudeOutOfRange() {
        let form = LocationForm(latitudeText: "90.5", longitudeText: "0")
        #expect(form.outcome == .invalid)
        #expect(form.latitudeMessage == "Latitude must be between -90 and 90.")
        #expect(form.longitudeMessage == nil)
    }

    @Test func longitudeOutOfRange() {
        let form = LocationForm(latitudeText: "0", longitudeText: "-181")
        #expect(form.outcome == .invalid)
        #expect(form.longitudeMessage == "Longitude must be between -180 and 180.")
    }

    @Test func nonNumericIsInvalid() {
        let form = LocationForm(latitudeText: "abc", longitudeText: "nan")
        #expect(form.outcome == .invalid)
        #expect(form.latitudeMessage == "Latitude must be a number.")
        #expect(form.longitudeMessage == "Longitude must be a number.")
    }

    @Test func blankIsEmptyAndHalfBlankIsIncomplete() {
        #expect(LocationForm().outcome == .empty)
        #expect(LocationForm(latitudeText: "1", longitudeText: " ").outcome == .incomplete)
    }

    @Test func decimalCommaAccepted() {
        #expect(LocationForm(latitudeText: "41,5", longitudeText: "2,25").outcome == .valid(
            latitude: 41.5,
            longitude: 2.25
        ))
    }

    @Test func roundTripsToFourDecimals() {
        let form = LocationForm(latitude: 41.87811, longitude: -87.62979)
        #expect(form.latitudeText == "41.8781")
        #expect(form.longitudeText == "-87.6298")
    }
}

struct TimeZoneCentroidTests {
    @Test func knownZone() throws {
        let centroid = try #require(TimeZoneCentroids.centroid(for: "America/Chicago"))
        #expect(centroid.city == "Chicago")
        #expect(abs(centroid.latitude - 41.88) < 0.1)
    }

    @Test func unknownZone() {
        #expect(TimeZoneCentroids.centroid(for: "Mars/Olympus_Mons") == nil)
    }

    @Test func timeZoneOverload() throws {
        #expect(try TimeZoneCentroids.centroid(for: #require(TimeZone(identifier: "Asia/Tokyo")))?.city == "Tokyo")
    }

    @Test func tableIsSaneAndCoversCommonZones() {
        #expect(TimeZoneCentroids.table.count >= 60)
        for (identifier, centroid) in TimeZoneCentroids.table {
            #expect(TimeZone(identifier: identifier) != nil, "\(identifier) is not a real zone")
            #expect(CoordinateAxis.latitude.range.contains(centroid.latitude))
            #expect(CoordinateAxis.longitude.range.contains(centroid.longitude))
        }
    }
}

struct SolarPreviewTests {
    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso) ?? .distantPast
    }

    @Test func unsetLocation() {
        #expect(SolarPreview
            .line(latitude: nil, longitude: nil) == "Set a location to enable sunrise/sunset schedules.")
        #expect(SolarPreview.line(latitude: 41, longitude: nil) == SolarPreview.unset)
    }

    @Test func chicagoSolstice() throws {
        let line = try SolarPreview.line(
            latitude: 41.8781, longitude: -87.6298, now: date("2026-06-21T18:00:00Z"),
            timeZone: #require(TimeZone(identifier: "America/Chicago"))
        )
        #expect(line.hasPrefix("Today: sunrise 05:"))
        #expect(line.contains(" · sunset 20:"))
    }

    @Test func formatIsInInjectedZone() throws {
        let utc = try SolarPreview.line(
            latitude: 51.5, longitude: 0, now: date("2026-03-20T12:00:00Z"),
            timeZone: #require(TimeZone(identifier: "UTC"))
        )
        #expect(utc.hasPrefix("Today: sunrise 06:"))
    }

    @Test func polarNight() throws {
        let line = try SolarPreview.line(
            latitude: 78, longitude: 15, now: date("2026-12-21T12:00:00Z"),
            timeZone: #require(TimeZone(identifier: "UTC"))
        )
        #expect(line == "Today: the sun does not rise or set at this latitude.")
    }
}

struct WebhookFormTests {
    @Test func defaults() {
        let form = WebhookForm()
        #expect(form.port == 8642)
        #expect(form.bindLAN == false)
        #expect(form.baseURL() == "http://127.0.0.1:8642/hooks/")
        #expect(form.lanWarning == nil)
    }

    @Test(arguments: ["1", "80", "8642", "65535"])
    func validPorts(text: String) {
        var form = WebhookForm()
        form.portText = text
        #expect(form.isValid)
        #expect(form.portMessage == nil)
    }

    @Test(arguments: ["0", "65536", "-1", "", "abc", "80.5", "99999"])
    func invalidPorts(text: String) {
        var form = WebhookForm()
        form.portText = text
        #expect(!form.isValid)
        #expect(form.portMessage != nil)
        #expect(form.configuration(over: WebhookServerConfiguration()) == nil)
    }

    @Test func lanWarningAndHost() {
        var form = WebhookForm()
        form.bindLAN = true
        form.portText = "9000"
        #expect(form.lanWarning == "Reachable by every device on your network. Keep the secret private.")
        #expect(form.baseURL(lanHost: "studio.local") == "http://studio.local:9000/hooks/")
    }

    @Test func configurationKeepsLimits() throws {
        var base = WebhookServerConfiguration()
        base.maxBodyBytes = 123
        var form = WebhookForm(base)
        form.alwaysOn = true
        form.bindLAN = true
        form.portText = "9001"
        let applied = try #require(form.configuration(over: base))
        #expect(applied.port == 9001 && applied.bindLAN && applied.alwaysOn && applied.maxBodyBytes == 123)
    }
}

struct RetentionFormTests {
    @Test func conversions() {
        let form = RetentionForm(days: 30, maxBytes: 500 * 1_048_576, concurrent: 4)
        #expect(form.daysText == "30")
        #expect(form.megabytesText == "500")
        #expect(form.maxBytes == 500 * 1_048_576)
        #expect(form.concurrent == 4)
    }

    @Test func rejectsNonPositive() {
        var form = RetentionForm()
        form.daysText = "0"
        form.megabytesText = "-5"
        form.concurrentText = "65"
        #expect(form.days == nil && form.maxBytes == nil && form.concurrent == nil)
        #expect(form.daysMessage != nil && form.megabytesMessage != nil && form.concurrentMessage != nil)
    }

    @Test func tinyCapRoundsUpToOneMegabyte() {
        #expect(RetentionForm(maxBytes: 10).megabytesText == "1")
    }

    @Test func hugeMegabytesDoNotOverflow() {
        var form = RetentionForm()
        form.megabytesText = String(Int.max)
        #expect(form.maxBytes == nil)
    }
}

struct SettingsPaneTests {
    @Test func deepLinks() {
        #expect(SettingsPane(deepLink: "homekit") == .homekit)
        #expect(SettingsPane(deepLink: "HomeKit") == .homekit)
        #expect(SettingsPane(deepLink: "webhooks") == .webhook)
        #expect(SettingsPane(deepLink: "nope") == nil)
    }

    @Test func customCapabilitiesDeepLinks() {
        #expect(SettingsPane(deepLink: "custom-capabilities") == .customCapabilities)
        #expect(SettingsPane(deepLink: "custom_capabilities") == .customCapabilities)
        #expect(SettingsPane(deepLink: "Custom-Capabilities") == .customCapabilities)
    }

    @Test func resolveIgnoresUnknownAndNil() {
        #expect(SettingsPane.resolve(link: "homekit", current: .general) == .homekit)
        #expect(SettingsPane.resolve(link: "nope", current: .advanced) == .advanced)
        #expect(SettingsPane.resolve(link: nil, current: .webhook) == .webhook)
    }

    @Test func ninePanesInOrder() {
        #expect(SettingsPane.allCases.map(\.title) == [
            "General",
            "HomeKit",
            "Custom capabilities",
            "Notifications",
            "Webhook server",
            "Approval channels",
            "Commands",
            "MCP",
            "Advanced",
        ])
        #expect(SettingsPane.allCases == [
            .general, .homekit, .customCapabilities, .notifications, .webhook, .approvals, .commands, .mcp,
            .advanced,
        ])
    }
}

@MainActor
struct SettingsModelTests {
    private func make(_ result: Result<(latitude: Double, longitude: Double), LocationProviderError>? = nil)
        -> (SettingsModel, StubLocationProvider)
    {
        let stub = result.map(StubLocationProvider.init(result:)) ?? StubLocationProvider()
        let model = SettingsModel(
            runtime: ShellPreview.runtime(), locationProvider: stub,
            timeZone: TimeZone(identifier: "America/Chicago") ?? .current,
            now: { Date(timeIntervalSince1970: 1_782_000_000) }
        )
        return (model, stub)
    }

    @Test("bindLAN on asks for Touch ID before reconfiguring; a refusal applies nothing; loopback never asks")
    func webhookLANAsks() async throws {
        let host = StubHostServices()
        host.answer = false
        host.holdsPrompt = true
        let made = SettingsModel(
            runtime: ShellPreview.runtime(), confirmSensitive: { await host.confirmSensitiveAction(reason: $0) }
        )
        made.webhook.bindLAN = true
        let refused = Task { await made.applyWebhook() }
        try await UITest.waitUntil("the prompt") { host.reasons.count == 1 }
        #expect(host.reasons == ["accept webhooks from other devices on your network"])
        #expect(!made.webhookBase.bindLAN, "asked before anything was applied")
        host.release()
        await refused.value
        host.holdsPrompt = false
        #expect(!made.webhookBase.bindLAN)
        #expect(!made.webhook.bindLAN, "the Bind segment returns to 127.0.0.1")
        #expect(made.webhookNote == nil)

        host.answer = true
        made.webhook.bindLAN = true
        await made.applyWebhook()
        #expect(host.reasons.count == 2)
        #expect(made.webhookBase.bindLAN)
        #expect(made.webhookNote == "Applied.")

        made.webhook.portText = "9000"
        await made.applyWebhook()
        made.webhook.bindLAN = false
        await made.applyWebhook()
        #expect(host.reasons.count == 2, "staying on, or going back to loopback, never asks")
        #expect(!made.webhookBase.bindLAN)
    }

    @Test func useMyLocationDeniedShowsRecoveryPath() async {
        let (model, stub) = make(.failure(.denied))
        await model.useMyLocation()
        #expect(stub.calls == 1)
        #expect(model.locationNote?.contains("Privacy & Security › Location Services") == true)
    }

    @Test func useMyLocationSuccessStoresAndClearsBusy() async {
        let (model, stub) = make()
        await model.useMyLocation()
        #expect(!model.locationBusy)
        // The preview runtime cannot persist, so success is "reached the store step", not a timeout/denial note.
        #expect(stub.calls == 1)
        #expect(model.locationNote == "Saved your current location." || model
            .locationNote == "Could not save the location.")
    }

    @Test func deniedClearsBusy() async {
        let (model, _) = make(.failure(.denied))
        await model.useMyLocation()
        #expect(!model.locationBusy)
    }

    @Test func hungProviderTimesOutAndClearsBusy() async {
        let (model, stub) = make()
        stub.neverAnswers = true
        model.locationTimeoutDuration = .milliseconds(50)
        await model.useMyLocation()
        #expect(!model.locationBusy)
        #expect(model.locationNote == LocationProviderError.timedOut.message)
        // The button works again.
        stub.neverAnswers = false
        await model.useMyLocation()
        #expect(model.locationNote != LocationProviderError.timedOut.message)
        #expect(stub.calls == 2)
    }

    @Test func cancelledRequestClearsBusy() async {
        let (model, stub) = make()
        stub.neverAnswers = true
        let task = Task { await model.useMyLocation() }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await task.value
        #expect(!model.locationBusy)
    }

    @Test func centroidKnownForTimeZone() {
        let (model, _) = make()
        #expect(model.timeZoneCentroid?.city == "Chicago")
        #expect(model.solarLine == SolarPreview.unset)
    }

    @Test func pruneText() {
        let one = SettingsModel.pruneText(RetentionResult(
            runs: PruneResult(runsDeleted: 1, executionsDeleted: 4, remainingPayloadBytes: 0),
            deviceLog: DeviceLogPruneResult(rowsDeleted: 1, remainingBytes: 0),
            userTables: ["humidity": 1]
        ))
        #expect(one.hasPrefix("Deleted 1 run (4 executions), 1 device event and 1 row from user tables. "))
        let many = SettingsModel.pruneText(RetentionResult(
            runs: PruneResult(runsDeleted: 2, executionsDeleted: 9, remainingPayloadBytes: 0),
            deviceLog: DeviceLogPruneResult(rowsDeleted: 12, remainingBytes: 0),
            userTables: ["humidity": 3, "power": 4]
        ))
        #expect(many.hasPrefix("Deleted 2 runs (9 executions), 12 device events and 7 rows from user tables. "))
        #expect(many.hasSuffix(" left."))
        let none = SettingsModel.pruneText(RetentionResult(
            runs: PruneResult(runsDeleted: 0, executionsDeleted: 0, remainingPayloadBytes: 0),
            deviceLog: DeviceLogPruneResult(rowsDeleted: 0, remainingBytes: 0)
        ))
        #expect(none.hasPrefix("Deleted 0 runs (0 executions), 0 device events and 0 rows from user tables. "))
    }

    @Test func incompleteSaveExplains() async {
        let (model, _) = make()
        model.location = LocationForm(latitudeText: "10", longitudeText: "")
        await model.saveLocation()
        #expect(model.locationNote == "Enter both latitude and longitude.")
    }
}

struct HomeKitPaneTextTests {
    @Test func stateText() {
        #expect(HomeKitPaneText.stateText(.notAuthorized) == "Not authorized")
        #expect(HomeKitPaneText.stateText(.connected) == "Connected")
        #expect(HomeKitPaneText.lastEvent(nil) == "No events yet")
    }
}

struct DeviceLogFormTests {
    @Test func defaultsMatchTheSettingsDefaults() {
        let form = DeviceLogForm()
        #expect(form.enabled)
        #expect(form.days == 30)
        #expect(form.maxBytes == 512 * 1_048_576)
        #expect(form.megabytesText == "512")
        #expect(form.excluded == [])
        #expect(form.isValid)
    }

    @Test func rejectsNonPositiveAndOverflowingNumbers() {
        var form = DeviceLogForm()
        form.daysText = "0"
        form.megabytesText = String(Int.max)
        #expect(form.days == nil && form.maxBytes == nil)
        #expect(form.daysMessage != nil && form.megabytesMessage != nil)
        #expect(!form.isValid)
        form.daysText = "abc"
        #expect(form.days == nil)
    }

    @Test func togglingAddsAndRemovesInFirstSeenOrder() {
        var form = DeviceLogForm()
        form.toggle(.powerState)
        form.toggle(.onOff)
        #expect(form.excluded == ["power_state", "on_off"])
        #expect(form.isExcluded(.powerState) && form.isExcluded(.onOff) && !form.isExcluded(.battery))
        form.toggle(.powerState)
        #expect(form.excluded == ["on_off"])
    }

    @Test func initNormalisesAndDeduplicates() {
        let form = DeviceLogForm(excluded: [" Power_State ", "on_off", "power_state", ""])
        #expect(form.excluded == ["power_state", "on_off"])
    }

    @Test func nonStandardSlugsArePreservedAndRemovable() {
        var form = DeviceLogForm(excluded: ["on_off", "custom(ABC123)", "power"])
        #expect(form.extraExcluded == ["custom(ABC123)", "power"])
        form.toggle(.battery)
        form.remove(slug: "custom(ABC123)")
        #expect(form.excluded == ["on_off", "power", "battery"])
        #expect(form.extraExcluded == ["power"])
        #expect(form.isValid)
    }
}

@MainActor
struct DeviceLogSettingsRoundTripTests {
    @Test func observedExtraComesFromTheLogMinusStandardAndExcluded() async throws {
        let database = try AppDatabase.inMemory()
        try await database.setSetting(
            SettingsKey.deviceLogExcludedCapabilities, to: .array([.string("custom(ZZZ00000)")])
        )
        try await DeviceLogRepository(database: database).append([
            DeviceLogEntry(
                deviceID: "a", capability: "custom(1A2B3C4D)", value: 1, previous: nil, kind: .state,
                observedAt: Date(timeIntervalSince1970: 1)
            ),
            DeviceLogEntry(
                deviceID: "a", capability: "custom(ZZZ00000)", value: 1, previous: nil, kind: .state,
                observedAt: Date(timeIntervalSince1970: 2)
            ),
            DeviceLogEntry(
                deviceID: "a", capability: "on_off", value: true, previous: nil, kind: .state,
                observedAt: Date(timeIntervalSince1970: 3)
            ),
        ])
        let model = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        await model.loadDeviceLog()
        #expect(model.deviceLog.observedExtra == ["custom(1A2B3C4D)"])
        #expect(model.deviceLog.extraExcluded == ["custom(ZZZ00000)"])
        #expect(model.deviceLog.deviceHelp("custom(1A2B3C4D)") == "Seen in the device log")
    }

    @Test func observedSlugsSortByDisplayNameAndCarryDeviceNames() {
        var form = DeviceLogForm(excluded: ["custom(B)"])
        form.setObserved(
            logged: ["custom(B)", "on_off", "custom(2)", "custom(2)"],
            devices: [
                ExclusionDevice(id: "p", name: "Plug", room: nil, slugs: ["custom(1)", "on_off"]),
                ExclusionDevice(id: "e", name: "Eve", room: "Hall", slugs: ["custom(1)"]),
            ]
        )
        #expect(form.observedExtra == ["custom(1)", "custom(2)"])
        #expect(form.deviceHelp("custom(1)") == "Eve, Plug")
        form.add(slug: "custom(1)")
        #expect(form.extraExcluded == ["custom(B)", "custom(1)"])
    }

    @Test func fourKeysRoundTripThroughTheStore() async throws {
        let database = try AppDatabase.inMemory()
        let model = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        await model.loadDeviceLog()
        #expect(model.deviceLog == DeviceLogForm())

        model.deviceLog.enabled = false
        model.deviceLog.daysText = "14"
        model.deviceLog.megabytesText = "64"
        model.deviceLog.toggle(.powerState)
        model.deviceLog.toggle(.onOff)
        model.deviceLog.remove(slug: "on_off")
        model.deviceLog.toggle(.custom("abc"))
        try await model.saveDeviceLog()

        #expect(try await database.deviceLogEnabled() == false)
        #expect(try await database.deviceLogRetentionDays() == 14)
        #expect(try await database.deviceLogMaxBytes() == 64 * 1_048_576)
        #expect(try await database.deviceLogExcludedCapabilities() == ["power_state", "custom(abc)"])
        #expect(try await database.setting("device_log.excluded_capabilities") == .array([
            "power_state",
            "custom(abc)",
        ]))

        let reloaded = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        await reloaded.loadDeviceLog()
        #expect(reloaded.deviceLog.enabled == false)
        #expect(reloaded.deviceLog.daysText == "14")
        #expect(reloaded.deviceLog.megabytesText == "64")
        #expect(reloaded.deviceLog.excluded == ["power_state", "custom(abc)"])
    }

    @Test func saveTellsTheRecorderToReload() async throws {
        let database = try AppDatabase.inMemory()
        var calls = 0
        let model = SettingsModel(
            runtime: ShellPreview.runtime(), database: database, deviceLogChanged: { calls += 1 }
        )
        try await model.saveDeviceLog()
        #expect(calls == 1)
        model.deviceLog.daysText = "0"
        try await model.saveDeviceLog()
        #expect(calls == 1, "an invalid form writes nothing and notifies no one")
    }

    @Test func invalidFormWritesNothing() async throws {
        let database = try AppDatabase.inMemory()
        let model = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        model.deviceLog.daysText = "0"
        try await model.saveDeviceLog()
        #expect(try await database.setting("device_log.retention_days") == nil)
    }

    // MARK: Exclusions merge with changes made elsewhere

    private func model(loading stored: [String]) async throws -> (SettingsModel, AppDatabase) {
        let database = try AppDatabase.inMemory()
        try await database.setSetting(
            SettingsKey.deviceLogExcludedCapabilities, to: .array(stored.map(JSONValue.string))
        )
        let model = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        await model.loadDeviceLog()
        #expect(model.deviceLog.excluded == stored)
        return (model, database)
    }

    @Test func anExclusionAddedElsewhereSurvivesSave() async throws {
        let (model, database) = try await model(loading: ["a"])
        try await database.setDeviceLogCapability("b", excluded: true)
        model.deviceLog.add(slug: "c")
        try await model.saveDeviceLog()
        #expect(try await database.deviceLogExcludedCapabilities() == ["a", "b", "c"])
        #expect(model.deviceLog.excluded == ["a", "b", "c"], "the pane shows the merged stored list")
    }

    @Test func removingInThePaneAppliesAgainstTheCurrentList() async throws {
        let (model, database) = try await model(loading: ["a", "b"])
        try await database.setDeviceLogCapability("b", excluded: false)
        model.deviceLog.remove(slug: "a")
        try await model.saveDeviceLog()
        #expect(try await database.deviceLogExcludedCapabilities().isEmpty)
        #expect(model.deviceLog.excluded.isEmpty)
    }

    @Test func readdingWhatAnotherWriterRemovedStoresIt() async throws {
        let (model, database) = try await model(loading: ["a"])
        try await database.setDeviceLogCapability("b", excluded: true)
        try await database.setDeviceLogCapability("b", excluded: false)
        model.deviceLog.add(slug: "b")
        try await model.saveDeviceLog()
        #expect(try await database.deviceLogExcludedCapabilities() == ["a", "b"])
    }

    @Test func removingAndReaddingInThePaneIsNoChange() async throws {
        let (model, database) = try await model(loading: ["a", "b"])
        try await database.setDeviceLogCapability("b", excluded: false)
        model.deviceLog.remove(slug: "b")
        model.deviceLog.add(slug: "b")
        try await model.saveDeviceLog()
        #expect(try await database.deviceLogExcludedCapabilities() == ["a"], "the pane did not change b")
    }

    @Test func aSecondSaveOnlyAppliesWhatChangedSinceTheFirst() async throws {
        let (model, database) = try await model(loading: ["a"])
        model.deviceLog.add(slug: "b")
        try await model.saveDeviceLog()
        try await database.setDeviceLogCapability("b", excluded: false)
        try await model.saveDeviceLog()
        #expect(try await database.deviceLogExcludedCapabilities() == ["a"], "b was saved already, not re-added")
    }

    @Test func noChangeInThePaneDoesNotWriteTheList() async throws {
        let (model, database) = try await model(loading: ["a"])
        try await database.setDeviceLogCapability("b", excluded: true)
        try await model.saveDeviceLog()
        #expect(try await database.deviceLogExcludedCapabilities() == ["a", "b"])

        let empty = try AppDatabase.inMemory()
        let fresh = SettingsModel(runtime: ShellPreview.runtime(), database: empty)
        await fresh.loadDeviceLog()
        try await fresh.saveDeviceLog()
        #expect(try await empty.setting("device_log.excluded_capabilities") == nil)
    }
}

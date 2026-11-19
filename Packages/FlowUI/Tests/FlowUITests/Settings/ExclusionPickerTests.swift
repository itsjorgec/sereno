import DeviceKit
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

/// The "Add exclusion…" picker model and the exclusions row (D-71).
@Suite("Exclusion picker")
struct ExclusionPickerTests {
    static let apple0D = "custom(0000000D-0000-1000-8000-0026BB765291)"
    static let apple10D = "custom(0000010D-0000-1000-8000-0026BB765291)"
    static let vendor = "custom(1b1515f2-7a2b-4c3d-9e8f-000000000001)"
    static let vendor2 = "custom(E863F10A-079E-48FF-8F27-9C2605A29F52)"
    static let logOnly = "custom(ABCDEF01-0000-4000-8000-000000000001)"

    static func form(excluded: [String] = []) -> DeviceLogForm {
        var form = DeviceLogForm(excluded: excluded)
        form.setObserved(
            logged: [logOnly, vendor, "reachable", "device", "on_off"],
            devices: [
                ExclusionDevice(id: "z", name: "Eve Room", room: "Bedroom", slugs: [vendor2, "temperature"]),
                ExclusionDevice(id: "a", name: "Eve Energy", room: "Living room", slugs: [vendor, apple0D, "on_off"]),
                ExclusionDevice(id: "m", name: "Lamp", room: nil, slugs: ["on_off", "brightness"]),
            ]
        )
        return form
    }

    @Test("sections: Standard first, then one per device sorted by name, then the log-only section")
    func sectionsInOrder() {
        let sections = ExclusionPickerModel.sections(for: Self.form())
        #expect(sections.map(\.title) == [
            "Standard", "Eve Energy · Living room", "Eve Room · Bedroom", "Seen in the device log",
        ])
        #expect(sections[0].rows.map(\.slug) == Capability.standard.map(\.stringValue))
        #expect(sections[0].rows[0].label == "On / off")
        #expect(sections[0].isExpandedByDefault)
        #expect(sections.dropFirst().allSatisfy { !$0.isExpandedByDefault })
        #expect(sections[1].kind == .device(id: "a"))
        #expect(sections[1].rows.map(\.slug) == [Self.apple0D, Self.vendor], "only non-standard, sorted by label")
        #expect(sections[2].rows.map(\.slug) == [Self.vendor2])
        #expect(sections[3].rows.map(\.slug) == [Self.logOnly], "a slug on a live device is not repeated here")
        #expect(Set(sections.map(\.id)).count == sections.count)
    }

    @Test("a device with no non-standard capability gets no section; nothing observed leaves Standard alone")
    func emptySections() {
        #expect(ExclusionPickerModel.sections(for: DeviceLogForm()).map(\.title) == ["Standard"])
        #expect(!Self.form().observedDevices.contains { $0.name == "Lamp" })
    }

    @Test("search matches label, device name, room and slug, case-insensitively")
    func searchFilters() {
        let form = Self.form()
        let byLabel = ExclusionPickerModel.sections(for: form, query: "bright")
        #expect(byLabel.map(\.title) == ["Standard"])
        #expect(byLabel[0].rows.map(\.slug) == ["brightness"])

        let byDevice = ExclusionPickerModel.sections(for: form, query: "eve energy")
        #expect(byDevice.map(\.title) == ["Eve Energy · Living room"])
        #expect(byDevice[0].rows.count == 2, "a matching device shows all its rows")

        let byRoom = ExclusionPickerModel.sections(for: form, query: "BEDROOM")
        #expect(byRoom.map(\.title) == ["Eve Room · Bedroom"])

        let bySlug = ExclusionPickerModel.sections(for: form, query: "e863f10a")
        #expect(bySlug.map(\.title) == ["Eve Room · Bedroom"])

        let byShortType = ExclusionPickerModel.sections(for: form, query: "characteristic 0000000d")
        #expect(byShortType.map(\.title) == ["Eve Energy · Living room"])
        #expect(byShortType[0].rows.map(\.slug) == [Self.apple0D])

        let logged = ExclusionPickerModel.sections(for: form, query: "abcdef01")
        #expect(logged.map(\.title) == ["Seen in the device log"])

        #expect(ExclusionPickerModel.sections(for: form, query: "nothing like this").isEmpty)
        #expect(ExclusionPickerModel.sections(for: form, query: "  ").count == 4, "blank query shows everything")
    }

    @Test("checking a row excludes it at once and the row chips follow; unchecking removes it")
    func togglingUpdatesExcludedAndChips() {
        var form = Self.form()
        #expect(form.excludedChips.isEmpty)
        form.setExcluded(slug: "power_state", true)
        form.setExcluded(slug: Self.vendor, true)
        form.setExcluded(slug: Self.vendor, true)
        #expect(form.excluded == ["power_state", Self.vendor])
        #expect(form.excludedChips.map(\.label) == ["Power state", "Characteristic 1B1515F2"])
        #expect(form.excludedChips[0].help == "power_state")
        #expect(form.excludedChips[1].help == "Eve Energy")
        #expect(!form.observedExtra.contains(Self.vendor))
        #expect(form.observed.contains(Self.vendor), "an excluded slug stays in the picker, checked")
        #expect(ExclusionPickerModel.sections(for: form)[1].rows.contains { $0.slug == Self.vendor })
        form.setExcluded(slug: Self.vendor, false)
        #expect(form.excluded == ["power_state"])
        #expect(form.excludedChips.map(\.slug) == ["power_state"])
    }

    @Test("the log's kind markers are never offered, wherever they come from")
    func kindMarkersFiltered() {
        let form = Self.form()
        #expect(DeviceLogForm.kindMarkers == [DeviceLogCapability.reachable, DeviceLogCapability.device])
        #expect(!form.observed.contains("reachable") && !form.observed.contains("device"))
        let slugs = ExclusionPickerModel.sections(for: form).flatMap(\.rows).map(\.slug)
        #expect(!slugs.contains("reachable") && !slugs.contains("device"))
        var fromDevice = DeviceLogForm()
        fromDevice.setObserved(
            logged: [], devices: [ExclusionDevice(id: "x", name: "X", room: nil, slugs: ["device", " Reachable "])]
        )
        #expect(fromDevice.observed.isEmpty && fromDevice.observedDevices.isEmpty)
    }

    @Test("labels: an unnamed characteristic reads \"Characteristic\" plus the first 8 characters of its id (D-89)")
    func unnamedCharacteristicLabels() {
        let slugs = [
            Self.apple0D, Self.apple10D, Self.vendor, "custom(0000000d-0000-1000-8000-0026bb765291)",
            "custom(1234000D-0000-1000-8000-0026BB765291)", "custom(1A2B)",
        ]
        let labels = slugs.map { DeviceLogForm.label($0) }
        #expect(labels == [
            "Characteristic 0000000D", "Characteristic 0000010D", "Characteristic 1B1515F2",
            "Characteristic 0000000D", "Characteristic 1234000D", "Characteristic 1A2B",
        ])
        for label in labels {
            #expect(!label.contains("Vendor") && !label.contains("Apple characteristic"), "\(label)")
        }
        #expect(DeviceLogForm.label("power_state") == "Power state")
        #expect(DeviceLogForm.label("power") == "power")
    }

    @Test("HomeKit names label the rows first, the short type beside them; search finds either (D-71)")
    func homeKitNames() {
        var form = DeviceLogForm(excluded: [Self.apple0D, "power_state"])
        form.setObserved(
            logged: [Self.logOnly],
            devices: [ExclusionDevice(id: "a", name: "Eve Weather", room: nil, slugs: [Self.apple0D, Self.vendor2])],
            names: [Self.apple0D: " Elevation ", Self.vendor2: "Air Pressure", Self.logOnly: "", "power_state": "X"]
        )
        #expect(form.label(Self.apple0D) == "Elevation")
        #expect(form.detail(Self.apple0D) == "Characteristic 0000000D")
        #expect(form.label(Self.logOnly) == "Characteristic ABCDEF01", "an empty name is no name")
        #expect(form.detail(Self.logOnly) == nil)
        #expect(form.label("power_state") == "Power state", "standard capabilities keep their own names")
        #expect(DeviceLogForm.label(Self.apple0D, names: form.capabilityNames) == "Elevation")

        let sections = ExclusionPickerModel.sections(for: form)
        #expect(sections[1].rows.map(\.label) == ["Air Pressure", "Elevation"], "sorted by the label people read")
        #expect(sections[1].rows.map(\.detail) == ["Characteristic E863F10A", "Characteristic 0000000D"])
        #expect(sections.last?.rows.first?.detail == nil)
        #expect(ExclusionPickerModel.sections(for: form, query: "elev").flatMap(\.rows).map(\.slug) == [Self.apple0D])
        #expect(ExclusionPickerModel.sections(for: form, query: "characteristic 0000000D").flatMap(\.rows).map(\.slug)
            == [Self.apple0D])

        let chip = form.excludedChips[0]
        #expect(chip.label == "Elevation")
        #expect(chip.help == "Characteristic 0000000D · Eve Weather")
        #expect(form.excludedChips[1] == ExclusionChip(slug: "power_state", label: "Power state", help: "power_state"))
    }

    @Test("titles: name · room, or the name alone")
    func deviceTitles() {
        #expect(ExclusionDevice(id: "a", name: "Plug", room: "Hall", slugs: []).title == "Plug · Hall")
        #expect(ExclusionDevice(id: "a", name: "Plug", room: "", slugs: []).title == "Plug")
        #expect(ExclusionDevice(id: "a", name: "Plug", room: nil, slugs: []).title == "Plug")
    }

    @Test("unique titles: untouched when distinct, type when types differ, else numbered in id order")
    func uniqueTitles() {
        func hub(_ id: String, _ type: String?) -> ExclusionDevice {
            ExclusionDevice(id: id, name: "Aqara Hub", room: "Master Bedroom", slugs: [], type: type)
        }
        let lone = ExclusionDevice(id: "l", name: "Lamp", room: nil, slugs: [])
        #expect(ExclusionDevice.uniqueTitles([lone]) == ["l": "Lamp"])

        let typed = ExclusionDevice.uniqueTitles([hub("b", "Sensor"), hub("a", "Hub")])
        #expect(typed == ["a": "Aqara Hub · Master Bedroom · Hub", "b": "Aqara Hub · Master Bedroom · Sensor"])

        let same = ExclusionDevice.uniqueTitles([hub("c", "Hub"), hub("a", "Hub"), hub("b", nil)])
        #expect(same == [
            "a": "Aqara Hub · Master Bedroom",
            "b": "Aqara Hub · Master Bedroom · 2",
            "c": "Aqara Hub · Master Bedroom · 3",
        ])
    }

    @Test("sections: devices that share a title get distinct headers")
    func duplicateHeaders() {
        var form = DeviceLogForm()
        form.setObserved(logged: [], devices: [
            ExclusionDevice(id: "1", name: "Hub", room: "Bed", slugs: [Self.vendor]),
            ExclusionDevice(id: "2", name: "Hub", room: "Bed", slugs: [Self.vendor]),
        ])
        let titles = ExclusionPickerModel.sections(for: form).filter { $0.kind != .standard }.map(\.title)
        #expect(Set(titles).count == 2)
    }

    @Test("the preview sample spreads about forty characteristics over six devices")
    func previewSample() {
        let form = DeviceLogForm.previewSample()
        #expect(form.observedDevices.count == 6)
        #expect(form.observedDevices.flatMap(\.slugs).count == 39)
        #expect(ExclusionPickerModel.sections(for: form).last?.title == "Seen in the device log")
    }
}

@MainActor
@Suite("Exclusion picker load")
struct ExclusionPickerLoadTests {
    @Test("loadDeviceLog never offers the log's kind markers")
    func loadIgnoresKindMarkers() async throws {
        let database = try AppDatabase.inMemory()
        try await DeviceLogRepository(database: database).append([
            DeviceLogEntry(
                deviceID: "a", capability: "custom(1A2B3C4D)", value: 1, previous: nil, kind: .state,
                observedAt: Date(timeIntervalSince1970: 1)
            ),
            DeviceLogEntry(
                deviceID: "a", capability: DeviceLogCapability.reachable, value: false, previous: nil,
                kind: .reachability, observedAt: Date(timeIntervalSince1970: 2)
            ),
            DeviceLogEntry(
                deviceID: "a", capability: DeviceLogCapability.device, value: "Plug", previous: nil, kind: .added,
                observedAt: Date(timeIntervalSince1970: 3)
            ),
        ])
        let model = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        await model.loadDeviceLog()
        #expect(model.deviceLog.observed == ["custom(1A2B3C4D)"])
        #expect(ExclusionPickerModel.sections(for: model.deviceLog).last?.rows.map(\.slug) == ["custom(1A2B3C4D)"])
    }

    @Test("loadDeviceLog names a removed device's characteristic from the cache (D-71)")
    func loadNamesFromCache() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DeviceLogRepository(database: database)
        let slug = "custom(0000000D-0000-1000-8000-0026BB765291)"
        try await repository.upsertDevices([
            DeviceCacheRow(
                id: "gone",
                backend: "homekit",
                name: "Old Weather",
                type: "sensor",
                capabilityNames: [slug: "Elevation"]
            ),
        ])
        try await repository.markRemoved("gone", at: Date(timeIntervalSince1970: 5))
        try await repository.append([
            DeviceLogEntry(
                deviceID: "gone", capability: slug, value: 180, previous: nil, kind: .state,
                observedAt: Date(timeIntervalSince1970: 1)
            ),
        ])
        let model = SettingsModel(runtime: ShellPreview.runtime(), database: database)
        await model.loadDeviceLog()
        let row = try #require(ExclusionPickerModel.sections(for: model.deviceLog).last?.rows.first)
        #expect(row.slug == slug)
        #expect(row.label == "Elevation")
        #expect(row.detail == "Characteristic 0000000D")
    }

    // MARK: - The owner's alias (ADR 0037, D-140)

    private static let aliasID = "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C"
    private static let aliasSlug = "custom(\(aliasID))"

    private static func device(named name: String, capabilityNames: [String: String] = [:]) -> Device {
        Device(
            id: DeviceID(backend: "homekit", accessory: "CAFE0000-0000-4000-8000-0000000000A1", service: "1"),
            backend: "homekit", name: name, room: "Den", type: .outlet,
            capabilities: [.onOff, .custom(aliasID)], reachable: true, lastSeen: nil,
            state: [:], capabilityNames: capabilityNames
        )
    }

    private static func form(
        devices: [Device], cached: [String: String] = [:], logged: [String] = []
    ) -> DeviceLogForm {
        var form = DeviceLogForm(excluded: [aliasSlug])
        let exclusion = devices.map {
            ExclusionDevice(id: $0.id.rawValue, name: $0.name, room: $0.room, slugs: $0.capabilities.map(\.stringValue))
        }
        form.setObserved(
            logged: logged, devices: exclusion,
            names: DeviceLogForm.names(cached: cached, devices: devices),
            hidden: DeviceLogForm.hiddenSlugs(devices: devices)
        )
        return form
    }

    @Test("an alias names the picker row and the chip, over HomeKit's name")
    func aliasLabelsRowAndChip() throws {
        let alias = CapabilityAlias(
            characteristic: Self.aliasID,
            name: "Consumption",
            kind: .number(min: nil, max: nil, step: nil)
        )
        let device = CapabilityAliasTable([alias]).apply(to: Self.device(
            named: "Test Plug", capabilityNames: [Self.aliasSlug: "Eve Total"]
        ))
        let form = Self.form(devices: [device])
        let row = try #require(ExclusionPickerModel.sections(for: form).dropFirst().first?.rows.first)
        #expect(row.label == "Consumption")
        #expect(row.detail == "Characteristic E9A1C40D")
        let chip = try #require(form.excludedChips.first)
        #expect(chip.label == "Consumption")
        #expect(chip.help == "Characteristic E9A1C40D · Test Plug")
    }

    @Test("without an alias the HomeKit name still labels the row")
    func homeKitNameUnchanged() throws {
        let form = Self.form(devices: [Self.device(named: "Test Plug", capabilityNames: [Self.aliasSlug: "Eve Total"])])
        let row = try #require(ExclusionPickerModel.sections(for: form).dropFirst().first?.rows.first)
        #expect(row.label == "Eve Total")
        #expect(row.detail == "Characteristic E9A1C40D")
    }

    @Test("a Hidden alias is still offered, marked Hidden, on the row and the chip")
    func hiddenStillOffered() throws {
        let alias = CapabilityAlias(
            characteristic: Self.aliasID,
            name: "Consumption",
            kind: .number(min: nil, max: nil, step: nil),
            hidden: true
        )
        let device = CapabilityAliasTable([alias]).apply(to: Self.device(named: "Test Plug"))
        let form = Self.form(devices: [device])
        let row = try #require(ExclusionPickerModel.sections(for: form).dropFirst().first?.rows.first)
        #expect(row.slug == Self.aliasSlug)
        #expect(row.label == "Consumption")
        #expect(row.detail == "Characteristic E9A1C40D · Hidden")
        let help = try #require(form.excludedChips.first?.help)
        #expect(help.contains("Hidden"))
    }

    @Test("a removed device's cached name is used when no live device names the slug")
    func cachedNameForRemovedDevice() throws {
        let form = Self.form(devices: [], cached: [Self.aliasSlug: "Cached Name"], logged: [Self.aliasSlug])
        let row = try #require(ExclusionPickerModel.sections(for: form).last?.rows.first)
        #expect(row.label == "Cached Name")
        #expect(row.detail == "Characteristic E9A1C40D")
    }

    @Test("an alias overrides the cached name of the same characteristic")
    func aliasOverCache() {
        let alias = CapabilityAlias(
            characteristic: Self.aliasID,
            name: "Consumption",
            kind: .number(min: nil, max: nil, step: nil)
        )
        let device = CapabilityAliasTable([alias]).apply(to: Self.device(named: "Test Plug"))
        let names = DeviceLogForm.names(cached: [Self.aliasSlug: "Cached Name"], devices: [device])
        #expect(names[Self.aliasSlug] == "Consumption")
    }

    @Test("loadDeviceLog (real runtime): a name given in Custom capabilities reaches the picker and the chip")
    func loadReadsAlias() async throws {
        let runtime = try await ImportFixtures.runtime(devices: CapabilityFixtures.devices)
        let names = CustomCapabilitiesModel(
            service: .live(runtime),
            clipboard: { MemoryClipboard() },
            now: { UITest.t0 }
        )
        await names.refresh()
        names.beginNameEdit(CapabilityFixtures.consumptionID)
        names.nameDraft = "Consumption"
        await names.commitNameEdit()
        let model = SettingsModel(runtime: runtime)
        await model.loadDeviceLog()
        let slug = CapabilityFixtures.consumption.stringValue
        let rows = ExclusionPickerModel.sections(for: model.deviceLog).flatMap(\.rows).filter { $0.slug == slug }
        #expect(!rows.isEmpty)
        #expect(rows.allSatisfy { $0.label == "Consumption" })
        model.deviceLog.setExcluded(slug: slug, true)
        #expect(model.deviceLog.excludedChips.first?.label == "Consumption")
        await runtime.stop()
    }
}

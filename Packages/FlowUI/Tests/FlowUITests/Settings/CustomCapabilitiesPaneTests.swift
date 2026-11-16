// CustomCapabilitiesPaneTests — Settings › Custom capabilities (D-130, ADR 0037 §8): one row per characteristic a
// device reports or an alias names, unnamed first then by name, the count line, search over names, HomeKit's names,
// ids and device names, the D-103 filters, the inline Name edit, Remove name and its confirm, Copy as JSON (never a
// device name, checked against the real runtime), ⌘V's paste sheet and when ⌘C / ⌘V are live.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Settings — Custom capabilities pane (D-130)")
@MainActor
struct CustomCapabilitiesPaneTests {
    typealias Fixture = CapabilityFixtures

    // MARK: Listing

    @Test("one row per characteristic a device reports or an alias names; an alias no device reports stays")
    func listing() async {
        let fake = Fixture.FakeService(listings: [
            Fixture.listing(Fixture.consumptionAlias, devices: [Fixture.lamp, Fixture.plug, Fixture.plugTwo]),
            Fixture.listing(Fixture.orphanAlias),
        ])
        let model = await Fixture.model(fake)
        #expect(Set(model.rows.map(\.id)) == [
            Fixture.consumptionID, Fixture.vibrationID, Fixture.counterID, Fixture.orphanID,
        ])
        let consumption = try? #require(model.row(Fixture.consumptionID))
        #expect(consumption?.deviceCount == 3)
        #expect(consumption?.devices.map(\.deviceName) == ["Eve Energy", "Eve Energy", "Living Room Lamp"])
        #expect(consumption?.lastValueText == "118.9 W", "the most recently seen device's value, with the unit")
        #expect(model.row(Fixture.orphanID)?.deviceCount == 0)
        let vibration = model.row(Fixture.vibrationID)
        #expect(vibration?.placeholder == "Vibration level", "HomeKit's name")
        #expect(vibration?.isReadOnly == true)
        #expect(vibration?.kindText == "List", "the kind HomeKit's metadata suggests")
        #expect(model.row(Fixture.counterID)?.placeholder == "Characteristic 9A3C11F0", "the D-89 fallback")
        #expect(model.row(Fixture.counterID)?.treatAsText == "—")
    }

    @Test("default order: unnamed first, then by name; a header sort orders by its column with name ties")
    func order() async {
        let fake = Fixture.FakeService(listings: [
            Fixture.listing(Fixture.consumptionAlias), Fixture.listing(Fixture.orphanAlias),
        ])
        let model = await Fixture.model(fake)
        #expect(model.visibleRows.map(\.displayName) == [
            "Characteristic 9A3C11F0", "Vibration level", "Consumption", "Old counter",
        ])
        #expect(model.gridSort.column == "", "no chevron while the default order holds")
        model.setGridSort(SectionGridSort(column: "devices", ascending: false))
        #expect(model.visibleRows.map(\.displayName) == [
            "Consumption", "Characteristic 9A3C11F0", "Vibration level", "Old counter",
        ])
        model.setGridSort(model.gridSort.toggled(by: "name"))
        #expect(model.sort == CustomCapabilitySort(column: .name, ascending: true))
        #expect(model.visibleRows.first?.displayName == "Characteristic 9A3C11F0")
    }

    @Test("the count line: all named, unnamed, none, and M of N while a search narrows")
    func countLine() async {
        #expect(CustomCapabilitiesListing.countLine(total: 0, unnamed: 0, shown: 0, narrowed: false)
            == "No custom capabilities")
        #expect(CustomCapabilitiesListing.countLine(total: 12, unnamed: 4, shown: 12, narrowed: false)
            == "12 custom capabilities · 4 unnamed")
        #expect(CustomCapabilitiesListing.countLine(total: 12, unnamed: 0, shown: 12, narrowed: false)
            == "12 custom capabilities · all named")
        #expect(CustomCapabilitiesListing.countLine(total: 1, unnamed: 1, shown: 1, narrowed: false)
            == "1 custom capability · 1 unnamed")
        let model = await Fixture.model(Fixture.FakeService(listings: [Fixture.listing(Fixture.consumptionAlias)]))
        #expect(model.countLine == "3 custom capabilities · 2 unnamed")
        model.search = "energy"
        #expect(model.countLine == "2 of 3 custom capabilities")
        model.search = ""
        model.unnamedOnly = true
        #expect(model.countLine == "3 custom capabilities · 2 unnamed", "Show unnamed only does not narrow the count")
    }

    @Test("search matches alias names, HomeKit's names, ids and device names")
    func search() async {
        let model = await Fixture.model(Fixture.FakeService(listings: [Fixture.listing(Fixture.consumptionAlias)]))
        func ids(_ term: String) -> Set<String> {
            model.search = term
            return Set(model.visibleRows.map(\.id))
        }
        #expect(ids("consump") == [Fixture.consumptionID])
        #expect(ids("vibration") == [Fixture.vibrationID])
        #expect(ids("4c7f02b8") == [Fixture.vibrationID], "ids match ignoring case")
        #expect(ids("Living Room Lamp") == [Fixture.consumptionID])
        #expect(ids("Eve Energy") == [Fixture.consumptionID, Fixture.counterID])
        #expect(ids("nothing like it").isEmpty)
        #expect(model.emptyState == .noMatch(title: "No custom capabilities match “nothing like it”"))
    }

    @Test("filters: Kind, Writable, Devices and an empty Name (unnamed)")
    func filters() async {
        let writable = CapabilityAlias(
            characteristic: Fixture.counterID, name: "Counter", kind: .number(min: nil, max: nil, step: nil),
            writable: true
        )
        let model = await Fixture.model(Fixture.FakeService(listings: [
            Fixture.listing(Fixture.consumptionAlias), Fixture.listing(writable),
        ]))
        model.filters = [RowFilter(column: "kind", op: .equals, value: "List")]
        #expect(model.visibleRows.map(\.id) == [Fixture.vibrationID])
        #expect(model.isNarrowed)
        model.filters = [RowFilter(column: "writable", op: .isTrue)]
        #expect(model.visibleRows.map(\.id) == [Fixture.counterID])
        model.filters = [RowFilter(column: "devices", op: .ge, value: "2")]
        #expect(model.visibleRows.map(\.id) == [Fixture.consumptionID])
        model.filters = [RowFilter(column: "name", op: .isEmpty)]
        #expect(model.visibleRows.map(\.id) == [Fixture.vibrationID])
        model.replaceFilters(on: "name", with: [])
        #expect(model.filters.isEmpty)
    }

    @Test("empty states: no custom capabilities; every one named with Show unnamed only on")
    func emptyStates() async {
        let none = await Fixture.model(Fixture.FakeService(devices: []))
        #expect(none.emptyState == .noCustom)
        #expect(none.countLine == "No custom capabilities")
        let named = await Fixture.model(Fixture.FakeService(
            listings: [Fixture.listing(Fixture.consumptionAlias)], devices: [Fixture.lamp]
        ))
        named.unnamedOnly = true
        #expect(named.emptyState == .allNamed(total: 1))
        #expect(CustomCapabilityText.showAll(1) == "Show all 1")
        named.unnamedOnly = false
        #expect(named.emptyState == nil)
    }

    // MARK: Inline name

    @Test("the inline name: an unnamed row starts from HomeKit's name; ↩ saves with metadata defaults, Writable off")
    func inlineName() async {
        let fake = Fixture.FakeService()
        let model = await Fixture.model(fake)
        model.beginNameEdit(Fixture.vibrationID)
        #expect(model.editingID == Fixture.vibrationID)
        #expect(model.nameDraft == "Vibration level")
        #expect(model.selection == Fixture.vibrationID)
        model.nameDraft = "Shake"
        await model.commitNameEdit()
        #expect(model.editingID == nil)
        let saved = try? #require(fake.saved.first)
        #expect(saved?.name == "Shake")
        #expect(saved?.writable == false)
        #expect(saved?.kind == .list([
            .init(raw: "0", label: ""), .init(raw: "1", label: ""), .init(raw: "2", label: ""),
        ]))
        #expect(model.row(Fixture.vibrationID)?.isNamed == true, "the model reloaded")
    }

    @Test("the inline name: ⎋ cancels, an empty name changes nothing, a taken or standard name keeps the field open")
    func inlineNameRefusals() async {
        let fake = Fixture.FakeService(listings: [Fixture.listing(Fixture.consumptionAlias)])
        let model = await Fixture.model(fake)
        model.beginNameEdit(Fixture.counterID)
        model.nameDraft = "Counter"
        model.cancelNameEdit()
        #expect(model.editingID == nil && fake.saved.isEmpty)
        model.beginNameEdit(Fixture.counterID)
        model.nameDraft = "   "
        await model.commitNameEdit()
        #expect(model.editingID == nil && fake.saved.isEmpty)
        model.beginNameEdit(Fixture.counterID)
        model.nameDraft = "consumption"
        await model.commitNameEdit()
        #expect(model.editingID == Fixture.counterID)
        #expect(model.nameDraftProblem == CapabilityAlias.Problem.nameTaken.message)
        model.nameDraft = "Temperature"
        await model.commitNameEdit()
        #expect(model.nameDraftProblem?.contains("standard capability") == true)
        #expect(fake.saved.isEmpty)
    }

    @Test("a runtime refusal keeps the field open with its words")
    func inlineNameRuntimeRefusal() async {
        let fake = Fixture.FakeService()
        fake.refusal = CapabilityAliasRuntimeError.invalidAlias(
            characteristic: Fixture.counterID,
            problems: [.nameTaken]
        )
        let model = await Fixture.model(fake)
        model.beginNameEdit(Fixture.counterID)
        model.nameDraft = "Counter"
        await model.commitNameEdit()
        #expect(model.editingID == Fixture.counterID)
        #expect(model.nameDraftProblem?.contains("cannot be saved") == true)
    }

    // MARK: Opening, remove name

    @Test("↩ or a double click opens the sheet; the Writable switch opens it at the Writable row")
    func opening() async {
        let model = await Fixture.model(Fixture.FakeService())
        model.open(Fixture.consumptionID)
        #expect(model.sheet == .edit(id: Fixture.consumptionID, focusWritable: false))
        #expect(model.selection == Fixture.consumptionID)
        model.open(Fixture.counterID, focusWritable: true)
        #expect(model.sheet == .edit(id: Fixture.counterID, focusWritable: true))
    }

    @Test("Remove name without Flows relying on it removes at once; with them, the confirm lists the Flows")
    func removeName() async throws {
        let treated = CapabilityAlias(
            characteristic: Fixture.consumptionID, name: "Probe", unit: "°C",
            kind: .number(min: nil, max: nil, step: nil), treatAs: .temperature
        )
        let table = CapabilityAliasTable([treated])
        let devices = Fixture.devices.map(table.apply(to:))
        let flow = Flow(slug: "night_heating", name: "Night heating", actions: [
            Action(slug: "t", type: .deviceEvent, name: "T", config: [
                "device_id": .string(Fixture.lamp.id.rawValue), "capability": "temperature",
            ]),
        ])
        let fake = Fixture.FakeService(listings: [Fixture.listing(treated)], devices: devices)
        let model = await Fixture.model(fake, flows: [flow])
        await model.requestRemoveName(Fixture.consumptionID)
        let usage = try #require(model.flowUsage(of: Fixture.consumptionID))
        #expect(model.sheet == .confirmRemove(id: Fixture.consumptionID, usage: usage))
        #expect(fake.removed.isEmpty)
        #expect(usage.confirmText
            == "1 Flow uses Temperature on Eve Energy, Living Room Lamp through this alias: Night heating")
        await model.removeName(Fixture.consumptionID)
        #expect(fake.removed == [Fixture.consumptionID])

        let plain = Fixture.FakeService(listings: [Fixture.listing(Fixture.consumptionAlias)])
        let other = await Fixture.model(plain, flows: [flow])
        await other.requestRemoveName(Fixture.consumptionID)
        #expect(other.sheet == nil)
        #expect(plain.removed == [Fixture.consumptionID])
    }

    // MARK: Copy and paste

    @Test("Copy as JSON: the selected named row alone, every alias with no selection, nothing for an unnamed row")
    func copySelection() async {
        let clipboard = MemoryClipboard()
        let log = Fixture.AnnouncementLog()
        let model = await Fixture.model(
            Fixture.FakeService(listings: [
                Fixture.listing(Fixture.consumptionAlias), Fixture.listing(Fixture.orphanAlias),
            ]),
            clipboard: clipboard, announced: log
        )
        await model.copyJSON()
        let all = try? CapabilityAliasesDocument.decode(Data((clipboard.string ?? "").utf8))
        #expect(all?.aliases.count == 2)
        model.selection = Fixture.consumptionID
        await model.copyJSON()
        let one = try? CapabilityAliasesDocument.decode(Data((clipboard.string ?? "").utf8))
        #expect(one?.aliases.map(\.characteristic) == [Fixture.consumptionID])
        clipboard.string = "unchanged"
        model.selection = Fixture.counterID
        await model.copyJSON()
        #expect(clipboard.string == "unchanged")
        #expect(log.lines.last?.contains("has no name yet") == true)
    }

    @Test("the copied document carries names, units and kinds, never a device name or a value (real runtime)")
    func copyHasNoDeviceName() async throws {
        let runtime = try await ImportFixtures.runtime(devices: Fixture.devices)
        let clipboard = MemoryClipboard()
        let model = CustomCapabilitiesModel(
            service: .live(runtime), clipboard: { clipboard }, now: { UITest.t0 }
        )
        await model.refresh()
        #expect(model.rows.count == 3)
        model.beginNameEdit(Fixture.consumptionID)
        model.nameDraft = "Consumption"
        await model.commitNameEdit()
        #expect(model.row(Fixture.consumptionID)?.isNamed == true)
        #expect(model.row(Fixture.consumptionID)?.lastValueText.hasSuffix(" W") == true)
        await model.copyJSON()
        let text = try #require(clipboard.string)
        #expect(text.contains("\"Consumption\""))
        #expect(text.contains("\"writable\" : false"))
        for device in Fixture.devices {
            #expect(!text.contains(device.name), "\(device.name) leaked into the document")
            #expect(!text.contains(device.id.rawValue))
        }
        #expect(!text.contains("118.9") && !text.contains("42.6"), "no value")
        await runtime.stop()
    }

    @Test("⌘V: clipboard text over the file cap is refused with a toast, before any parse")
    func pasteTooLarge() async {
        let log = Fixture.AnnouncementLog()
        let fake = Fixture.FakeService(listings: [Fixture.listing(Fixture.consumptionAlias)])
        let model = await Fixture.model(fake, announced: log)
        #expect(!model.paste(String(repeating: " ", count: ImportPlan.maxFileBytes + 1)))
        #expect(model.sheet == nil)
        #expect(log.lines.last?.hasPrefix("Could not paste the custom capabilities:") == true)
    }

    @Test("⌘V: a whole aliases document opens the paste sheet; another format or text does nothing")
    func paste() async throws {
        let log = Fixture.AnnouncementLog()
        let fake = Fixture.FakeService(listings: [Fixture.listing(Fixture.consumptionAlias)])
        let model = await Fixture.model(fake, announced: log)
        #expect(!model.paste(nil))
        #expect(!model.paste("hello"))
        #expect(!model.paste(#"{"format":"sereno.flow","format_version":1}"#))
        #expect(model.sheet == nil && log.lines.isEmpty)
        #expect(!model.paste(#"{"format":"sereno.capability_aliases","format_version":1,"aliases":[{"bogus":1}]}"#))
        #expect(log.lines.last?.hasPrefix("Could not paste the custom capabilities:") == true)
        let document = CapabilityAliasesDocument(aliases: [
            .init(characteristic: Fixture.consumptionID, name: "Power draw", unit: "W", kind: .number(
                min: nil, max: nil, step: nil
            )),
            .init(characteristic: Fixture.counterID, name: "Counter", kind: .text),
        ])
        let text = try String(bytes: CapabilityAliasesDocument.encode(document), encoding: .utf8)
        #expect(model.paste(text))
        guard case var .paste(plan)? = model.sheet else {
            Issue.record("no paste sheet")
            return
        }
        #expect(plan.summary == "1 new, 1 already named here")
        plan.resolve(Fixture.consumptionID, as: .replace)
        #expect(await model.applyPaste(plan))
        #expect(model.sheet == nil)
        #expect(fake.imported.first?.1 == [])
        #expect(log.lines.last == "Pasted custom capabilities: 2 new")
    }

    // MARK: Keys

    @Test("⌘C / ⌘V are live only on the pane, with no field typing and nothing blocking")
    func keys() {
        let focus = TextEntryFocus()
        #expect(ShellKeyCommands.isCustomCapabilitiesKeyEnabled(
            paneShown: true, isEditingText: false, textEntry: focus, isBlocked: false
        ))
        #expect(!ShellKeyCommands.isCustomCapabilitiesKeyEnabled(
            paneShown: false, isEditingText: false, textEntry: focus, isBlocked: false
        ))
        #expect(!ShellKeyCommands.isCustomCapabilitiesKeyEnabled(
            paneShown: true, isEditingText: false, textEntry: focus, isBlocked: true
        ))
        focus.set(UUID(), holding: true)
        #expect(!ShellKeyCommands.isCustomCapabilitiesKeyEnabled(
            paneShown: true, isEditingText: false, textEntry: focus, isBlocked: false
        ))
    }

    @Test("the pane's model registers for the keys; AppModel forwards ⌘V to it while Settings shows the pane")
    func appModelForwarding() throws {
        let app = try AppModel(
            runtime: UITest.runtime(), defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil
        )
        #expect(!app.isCustomCapabilitiesPaneShown)
        app.selectedSection = .settings
        app.settingsShownPane = .customCapabilities
        #expect(app.isCustomCapabilitiesPaneShown)
        let clipboard = try MemoryClipboard(string: String(
            bytes: CapabilityAliasesDocument.encode(CapabilityAliasesDocument(aliases: [
                .init(characteristic: Fixture.counterID, name: "Counter", kind: .toggle),
            ])), encoding: .utf8
        ))
        let model = CustomCapabilitiesModel(
            service: Fixture.FakeService().service(), clipboard: { clipboard }, now: { UITest.t0 }
        )
        #expect(!app.pasteCapabilityAliases(), "nothing registered")
        CustomCapabilitiesKeyTarget.shared.register(model)
        defer { CustomCapabilitiesKeyTarget.shared.unregister(model) }
        #expect(app.pasteCapabilityAliases())
        #expect(model.sheet?.id == "paste")
    }
}

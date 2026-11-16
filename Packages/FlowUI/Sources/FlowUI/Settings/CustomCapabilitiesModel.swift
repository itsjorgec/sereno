// CustomCapabilitiesModel — the state behind Settings › Custom capabilities (D-130, ADR 0037 §8): one row per
// characteristic type UUID that any device reports or that an alias names, the search, the D-103 filters and D-106
// header menus, the sort (unnamed first, then by name, until a header is clicked), the count line, the selection, the
// inline Name edit (↩ saves, ⎋ cancels), Copy as JSON (every alias or the selected row; names, units, kinds and labels,
// never a device name), the paste plan, Remove name and "Show unnamed only". It talks to the runtime only through
// `CustomCapabilitiesService` (`AppRuntime+CapabilityAliases`), so the rules are tested without a view or a runtime.
//
// The Flow usage the D-131 confirm sheet lists is computed here from the Flows list, not by the runtime (CA.4 does not
// expose it): a Device Event or Device Action whose capability is the treated standard slug on a device (`device_id`,
// a `device_ids[]` entry, or "any") that has that capability only through this alias (ADR 0037 §2).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import Observation

// MARK: - Service

/// What the pane asks the runtime; `live(_:)` is `AppRuntime+CapabilityAliases`, tests pass closures.
struct CustomCapabilitiesService: Sendable {
    var load: @Sendable () async throws -> (listings: [CapabilityAliasListing], devices: [Device])
    var save: @Sendable (CapabilityAlias) async throws -> Void
    var remove: @Sendable (String) async throws -> Void
    var importDocument: @Sendable (CapabilityAliasesDocument, Set<String>) async throws -> CapabilityAliasImportResult
    var document: @Sendable (Set<String>?) async throws -> CapabilityAliasesDocument

    static func live(_ runtime: AppRuntime) -> CustomCapabilitiesService {
        CustomCapabilitiesService(
            load: {
                let listings = try await runtime.capabilityAliases()
                let devices = await runtime.deviceHub?.devices() ?? []
                return (listings, devices)
            },
            save: { try await runtime.saveCapabilityAlias($0) },
            remove: { try await runtime.removeCapabilityAlias(characteristic: $0) },
            importDocument: { try await runtime.importCapabilityAliases($0, keepingMine: $1) },
            document: { try await runtime.capabilityAliasesDocument(characteristics: $0) }
        )
    }
}

// MARK: - Row

/// One line of the pane: a characteristic type UUID, its alias if it has one, and what the devices report.
struct CustomCapabilityRow: Identifiable, Equatable, Sendable {
    /// The characteristic type UUID, canonical (upper-cased): the text inside `custom(…)`.
    let id: String
    var alias: CapabilityAlias?
    /// HomeKit's own name for it (D-71), from the first device that gives one.
    var homeKitName: String?
    /// The devices that report it, by name, each with its newest value.
    var devices: [CapabilityAliasDeviceValue]
    /// The newest value any device reports (the most recently seen device's), raw.
    var lastValue: JSONValue?
    /// HomeKit's metadata for it (format, unit, range, valid values), from the first device that has some.
    var metadata: HAPMetadata?
    /// Every device that reports it marks it read-only in HomeKit (D-113): Writable cannot be turned on.
    var isReadOnly: Bool

    var capability: Capability {
        .custom(id)
    }

    var isNamed: Bool {
        alias != nil
    }

    /// What an unnamed row's Name cell shows greyed: HomeKit's name, else the D-89 fallback.
    var placeholder: String {
        homeKitName ?? capability.displayName
    }

    /// The alias name, else the placeholder.
    var displayName: String {
        alias?.name ?? placeholder
    }

    var deviceCount: Int {
        devices.count
    }

    var isHidden: Bool {
        alias?.hidden == true
    }

    var isWritable: Bool {
        alias?.writable == true
    }

    /// The Kind the row has, or for an unnamed row the one HomeKit's metadata suggests.
    var kind: CapabilityAlias.Kind {
        alias?.kind ?? CapabilityAlias.defaultKind(for: metadata)
    }

    var kindText: String {
        CustomCapabilityText.kind(kind)
    }

    /// "—" when it is not treated as a standard capability.
    var treatAsText: String {
        alias?.treatAs?.displayName ?? CapabilityValueFormatter.placeholder
    }

    /// The newest value with the alias unit or List label; the raw value for an unnamed row; "—" when none.
    var lastValueText: String {
        CustomCapabilityText.value(lastValue, alias: alias)
    }
}

// MARK: - Sort, filter, search (pure)

/// The pane's columns, in display order; the raw value is the grid's column id and the filter column id.
enum CustomCapabilityColumn: String, CaseIterable, Sendable, Hashable {
    case name
    case characteristic
    case devices
    case lastValue
    case kind
    case treatAs
    case writable
}

/// A header's sort; `nil` in the model means the default order (unnamed first, then by name).
struct CustomCapabilitySort: Sendable, Hashable {
    var column: CustomCapabilityColumn
    var ascending: Bool
}

/// What shows under the header when there is no row to draw.
enum CustomCapabilitiesEmptyState: Equatable {
    /// No device reports a custom characteristic and no alias is stored.
    case noCustom
    /// "Show unnamed only" is on and every one has a name; `total` feeds "Show all N".
    case allNamed(total: Int)
    /// The search or the filters leave nothing.
    case noMatch(title: String)
}

enum CustomCapabilitiesListing {
    static let filterColumns: [TableFilterColumn] = [
        TableFilterColumn(id: CustomCapabilityColumn.name.rawValue, title: "Name", type: .text),
        TableFilterColumn(id: CustomCapabilityColumn.characteristic.rawValue, title: "Characteristic", type: .text),
        TableFilterColumn(id: CustomCapabilityColumn.devices.rawValue, title: "Devices", type: .number),
        TableFilterColumn(id: CustomCapabilityColumn.lastValue.rawValue, title: "Last value", type: .text),
        TableFilterColumn(id: CustomCapabilityColumn.kind.rawValue, title: "Kind", type: .text),
        TableFilterColumn(id: CustomCapabilityColumn.treatAs.rawValue, title: "Treat as", type: .text),
        TableFilterColumn(id: CustomCapabilityColumn.writable.rawValue, title: "Writable", type: .boolean),
    ]

    /// One row per characteristic type UUID that a device reports as `custom(…)` or that an alias names (an alias no
    /// device reports stays, with no devices), in no particular order.
    static func rows(listings: [CapabilityAliasListing], devices: [Device]) -> [CustomCapabilityRow] {
        struct Seen {
            var homeKitName: String?
            var metadata: HAPMetadata?
            var carriers: [(device: Device, value: JSONValue?)] = []
            var readOnlyCount = 0
        }
        var seen: [String: Seen] = [:]
        for device in devices {
            for capability in device.capabilities {
                guard case let .custom(raw) = capability else { continue }
                let id = CapabilityAlias.canonical(raw)
                var entry = seen[id] ?? Seen()
                if entry.homeKitName == nil, let name = device.capabilityNames[capability.stringValue]?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
                {
                    entry.homeKitName = name
                }
                if entry.metadata == nil {
                    entry.metadata = device.characteristicMetadata[capability]
                }
                if device.readOnlyCapabilities.contains(capability) {
                    entry.readOnlyCount += 1
                }
                entry.carriers.append((device, device.state[capability.stringValue]))
                seen[id] = entry
            }
        }
        let byID = Dictionary(listings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var rows: [CustomCapabilityRow] = []
        for id in Set(seen.keys).union(byID.keys) {
            let entry = seen[id] ?? Seen()
            let listing = byID[id]
            let listed = Dictionary(
                (listing?.devices ?? []).map { ($0.deviceID, $0.value) }, uniquingKeysWith: { first, _ in first }
            )
            var values: [CapabilityAliasDeviceValue] = entry.carriers.map { carrier in
                let value = listed[carrier.device.id] ?? carrier.value
                return CapabilityAliasDeviceValue(
                    deviceID: carrier.device.id, deviceName: carrier.device.name, value: value
                )
            }
            for extra in listing?.devices ?? [] where !values.contains(where: { $0.deviceID == extra.deviceID }) {
                values.append(extra)
            }
            values.sort { ($0.deviceName, $0.deviceID.rawValue) < ($1.deviceName, $1.deviceID.rawValue) }
            let newest = entry.carriers
                .compactMap { carrier -> (Date, JSONValue)? in
                    guard let value = listed[carrier.device.id] ?? carrier.value, !value.isNull else { return nil }
                    return (carrier.device.lastSeen ?? .distantPast, value)
                }
                .max { $0.0 < $1.0 }?.1
            let fallback = values.lazy.compactMap(\.value).first { !$0.isNull }
            rows.append(CustomCapabilityRow(
                id: id, alias: listing?.alias, homeKitName: entry.homeKitName, devices: values,
                lastValue: newest ?? fallback, metadata: entry.metadata,
                isReadOnly: !entry.carriers.isEmpty && entry.readOnlyCount == entry.carriers.count
            ))
        }
        return rows
    }

    /// `rows` the search leaves: the term (trimmed, case-insensitive) in the alias name, HomeKit's name, the id or the
    /// name of a device that reports it.
    static func searched(_ rows: [CustomCapabilityRow], for search: String) -> [CustomCapabilityRow] {
        let term = search.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return rows }
        func has(_ text: String?) -> Bool {
            text?.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return rows.filter { row in
            has(row.alias?.name) || has(row.homeKitName) || has(row.id) || has(row.capability.stringValue)
                || has(row.placeholder) || row.devices.contains { has($0.deviceName) }
        }
    }

    /// `row`'s value for a filter column: Name is the alias name (empty for an unnamed row), Kind and Treat as as
    /// shown.
    static func filterValue(of row: CustomCapabilityRow, column: String) -> TableFilterValue {
        switch CustomCapabilityColumn(rawValue: column) {
        case .name: .text(row.alias?.name)
        case .characteristic: .text(row.id)
        case .devices: .number(Double(row.deviceCount))
        case .lastValue: row.lastValue.map { $0.isNull ? .none : .text(row.lastValueText) } ?? .none
        case .kind: .text(row.kindText)
        case .treatAs: .text(row.alias?.treatAs?.displayName)
        case .writable: .boolean(row.isWritable)
        case nil: .none
        }
    }

    static func filtered(_ rows: [CustomCapabilityRow], by filters: [RowFilter], now: Date) -> [CustomCapabilityRow] {
        TableFilterMatcher.filter(rows, by: filters, columns: filterColumns, now: now, value: filterValue(of:column:))
    }

    static func values(_ rows: [CustomCapabilityRow], query: TableValueQuery, now: Date) async -> TableValueList {
        await SectionTableHeaderMenu.values(
            rows, query: query, now: now, columns: filterColumns, value: { filterValue(of: $0, column: $1) }
        )
    }

    /// The default order (`sort` nil): unnamed first, then by name. A header sort orders by its column; ties fall
    /// back to the name, then the id, ascending in both directions.
    static func sorted(_ rows: [CustomCapabilityRow], by sort: CustomCapabilitySort?) -> [CustomCapabilityRow] {
        rows.sorted { lhs, rhs in
            if let sort {
                let result = compare(lhs, rhs, by: sort.column)
                if result != .orderedSame {
                    return sort.ascending ? result == .orderedAscending : result == .orderedDescending
                }
            } else if lhs.isNamed != rhs.isNamed {
                return !lhs.isNamed
            }
            let name = lhs.displayName.localizedStandardCompare(rhs.displayName)
            return name == .orderedSame ? lhs.id < rhs.id : name == .orderedAscending
        }
    }

    static func compare(
        _ lhs: CustomCapabilityRow, _ rhs: CustomCapabilityRow, by column: CustomCapabilityColumn
    ) -> ComparisonResult {
        func number(_ left: Int, _ right: Int) -> ComparisonResult {
            left == right ? .orderedSame : left < right ? .orderedAscending : .orderedDescending
        }
        return switch column {
        case .name: lhs.displayName.localizedStandardCompare(rhs.displayName)
        case .characteristic: lhs.id.compare(rhs.id)
        case .devices: number(lhs.deviceCount, rhs.deviceCount)
        case .lastValue: lhs.lastValueText.localizedStandardCompare(rhs.lastValueText)
        case .kind: lhs.kindText.localizedStandardCompare(rhs.kindText)
        case .treatAs: lhs.treatAsText.localizedStandardCompare(rhs.treatAsText)
        case .writable: number(lhs.isWritable ? 1 : 0, rhs.isWritable ? 1 : 0)
        }
    }

    /// The count line of D-130: "N custom capabilities · M unnamed", "· all named" when M is 0, "No custom
    /// capabilities" when N is 0, "M of N custom capabilities" while a filter or search narrows.
    static func countLine(total: Int, unnamed: Int, shown: Int, narrowed: Bool) -> String {
        if total == 0 {
            return "No custom capabilities"
        }
        let noun = total == 1 ? "custom capability" : "custom capabilities"
        if narrowed {
            return "\(shown) of \(total) \(noun)"
        }
        return "\(total) \(noun) · " + (unnamed == 0 ? "all named" : "\(unnamed) unnamed")
    }
}

// MARK: - Text

enum CustomCapabilityText {
    static let footer =
        "Names show in place of HomeKit’s everywhere in the app; slugs in Flows and the log do not change."
    static let menuHint = "Names, units, kinds and labels are copied. Device names never are."
    static let noCustom = "No custom capabilities. Every characteristic on your devices is a standard one."
    static let allNamedTitle = "Every custom capability has a name"
    static let allNamedMessage =
        "New ones appear here, unnamed and first, when a device reports a characteristic Sereno doesn’t know."
    static let searchPlaceholder = "Search names, ids, devices"

    static func showAll(_ total: Int) -> String {
        "Show all \(total)"
    }

    static func kind(_ kind: CapabilityAlias.Kind) -> String {
        switch kind {
        case .toggle: "Toggle"
        case .number: "Number"
        case .text: "Text"
        case .list: "List"
        }
    }

    /// A value as the pane shows it, in the Last value cell and a nested device row alike: "—" when never seen (or
    /// null), the alias's rendering (unit, List label) when named, else the raw value.
    static func value(_ value: JSONValue?, alias: CapabilityAlias?) -> String {
        guard let value, !value.isNull else { return CapabilityValueFormatter.placeholder }
        return alias?.text(value) ?? plain(value)
    }

    /// A raw value as text: numbers in the app's number format, `true` / `false`, strings as they are.
    static func plain(_ value: JSONValue) -> String {
        switch value {
        case let .string(string): string
        case let .number(number): CapabilityValueFormatter.numberText(number)
        case let .bool(flag): flag ? "true" : "false"
        case .null: CapabilityValueFormatter.placeholder
        case .array, .object:
            (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? CapabilityValueFormatter.placeholder
        }
    }
}

/// The custom capability sheet's wording (D-131).
enum CustomCapabilitySheetText {
    static let title = "Custom capability"
    static let unitPlaceholder = "none"
    static let unitHint = "free text: W, ppm, kWh…"
    static let writableWarning = "Writes reach the real accessory."
    static let readOnly = "HomeKit marks it read only"
    static let hiddenHelp = "Hidden from device pages, the Devices table and pickers. The device log still records it."
    static let addValue = "+ Add value"
    static let noneTreatAs = "— none —"
    /// Every row label, in order (FormChecklistTests).
    static let labels = ["Name", "Unit", "Kind", "Range", "Step", "Values", "Treat as", "Writable", "Hidden"]

    /// "On 3 devices", "On 1 device", "On no devices".
    static func onDevices(_ count: Int) -> String {
        switch count {
        case 0: "On no devices"
        case 1: "On 1 device"
        default: "On \(count) devices"
        }
    }

    /// "Used by: Living Room Lamp, Eve Energy ×2"; the names in first-seen order.
    static func usedBy(_ names: [String]) -> String {
        guard !names.isEmpty else { return "Used by: no devices" }
        var order: [String] = []
        var counts: [String: Int] = [:]
        for name in names {
            if counts[name] == nil {
                order.append(name)
            }
            counts[name, default: 0] += 1
        }
        return "Used by: " + order.map { name in
            let count = counts[name] ?? 1
            return count > 1 ? "\(name) ×\(count)" : name
        }.joined(separator: ", ")
    }

    /// "· 1 Flow", "· 3 Flows".
    static func flows(_ count: Int) -> String {
        count == 1 ? "· 1 Flow" : "· \(count) Flows"
    }
}

// MARK: - Model

/// The sheets the pane shows; one at a time.
enum CustomCapabilitiesSheet: Identifiable, Equatable {
    /// The D-131 editor on a row, optionally drawing attention to the Writable row (a click on the table's switch).
    case edit(id: String, focusWritable: Bool)
    /// Remove name from the row menu while Flows rely on the alias's Treat as (the D-105 confirm).
    case confirmRemove(id: String, usage: CustomCapabilityFlowUsage)
    /// ⌘V with a whole `sereno.capability_aliases` document (ADR 0037 §6).
    case paste(CapabilityAliasesPastePlan)

    var id: String {
        switch self {
        case let .edit(id, _): "edit-\(id)"
        case let .confirmRemove(id, _): "remove-\(id)"
        case .paste: "paste"
        }
    }
}

@MainActor
@Observable
final class CustomCapabilitiesModel {
    private(set) var rows: [CustomCapabilityRow] = []
    private(set) var isLoaded = false
    /// The last failure, in words; cleared by the next success.
    private(set) var errorMessage: String?
    var search = ""
    var filters: [RowFilter] = []
    /// `nil`: unnamed first, then by name (D-130). A header click sets a column.
    var sort: CustomCapabilitySort?
    var selection: String?
    var columnWidths: [String: CGFloat] = [:]
    /// The ⋯ menu's "Show unnamed only".
    var unnamedOnly = false
    /// The rows open to their device table (D-135), by characteristic id: closed on first show, kept across sort,
    /// search, filters and reloads.
    var expandedIDs: Set<String> = []
    /// The row whose Name cell is an inline field, and that field's text.
    private(set) var editingID: String?
    var nameDraft = ""
    /// Why the inline name cannot be saved, shown on the cell; `nil` while it can.
    private(set) var nameDraftProblem: String?
    var sheet: CustomCapabilitiesSheet?
    @ObservationIgnored let headerMenus = TableHeaderMenuCenter()

    /// The hub's devices as last loaded (Flow usage reads which ones have a capability through an alias).
    @ObservationIgnored private(set) var devices: [Device] = []
    @ObservationIgnored private let service: CustomCapabilitiesService
    @ObservationIgnored private let flowSource: @MainActor () -> [Flow]
    @ObservationIgnored private let clipboard: @MainActor () -> any FlowClipboard
    @ObservationIgnored private let announce: @MainActor (String) -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    /// Opens a device's page (`AppModel.showDevicePage`); `CustomCapabilityDevices.swift` calls it.
    @ObservationIgnored let showDevice: @MainActor (DeviceID, String) -> Void
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    init(
        service: CustomCapabilitiesService,
        flowSource: @escaping @MainActor () -> [Flow] = { [] },
        clipboard: @escaping @MainActor () -> any FlowClipboard = { FlowClipboards.system() },
        announce: @escaping @MainActor (String) -> Void = { _ in },
        now: @escaping @MainActor () -> Date = { Date() },
        showDevice: @escaping @MainActor (DeviceID, String) -> Void = { _, _ in }
    ) {
        self.service = service
        self.flowSource = flowSource
        self.clipboard = clipboard
        self.announce = announce
        self.now = now
        self.showDevice = showDevice
    }

    /// The model the Settings window uses: the runtime's aliases and devices, the app's Flows and clipboard, its toast.
    static func live(app: AppModel) -> CustomCapabilitiesModel {
        CustomCapabilitiesModel(
            service: .live(app.runtime),
            flowSource: { [weak app] in app?.currentFlows ?? [] },
            clipboard: { [weak app] in app?.clipboard ?? FlowClipboards.system() },
            announce: { [weak app] in app?.message = $0 },
            now: { [weak app] in app?.now() ?? Date() },
            showDevice: { [weak app] id, name in app?.showDevicePage(id, name: name) }
        )
    }

    // MARK: Lifecycle

    /// Reloads now and on every `capabilityAliasesChanged` from `events`; safe to call again after `stop()`.
    func start(events: AsyncStream<RuntimeEvent>?) async {
        await refresh()
        guard let events, eventTask == nil else { return }
        eventTask = Task { [weak self] in
            for await event in events where event == .capabilityAliasesChanged {
                await self?.refresh()
            }
        }
    }

    func stop() {
        eventTask?.cancel()
        eventTask = nil
    }

    func refresh() async {
        do {
            let loaded = try await service.load()
            devices = loaded.devices
            rows = CustomCapabilitiesListing.rows(listings: loaded.listings, devices: loaded.devices)
            if let selection, !rows.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
            isLoaded = true
            errorMessage = nil
        } catch {
            errorMessage = "Could not load the custom capabilities."
        }
    }

    // MARK: Derived

    var visibleRows: [CustomCapabilityRow] {
        var shown = CustomCapabilitiesListing.searched(rows, for: search)
        shown = CustomCapabilitiesListing.filtered(shown, by: filters, now: now())
        if unnamedOnly {
            shown = shown.filter { !$0.isNamed }
        }
        return CustomCapabilitiesListing.sorted(shown, by: sort)
    }

    var unnamedCount: Int {
        rows.count { !$0.isNamed }
    }

    var namedCount: Int {
        rows.count(where: \.isNamed)
    }

    /// A search or a filter narrows the table ("M of N"); "Show unnamed only" does not change the count line.
    var isNarrowed: Bool {
        SectionCount.isSearching(search) || !filters.isEmpty
    }

    var countLine: String {
        let shown = CustomCapabilitiesListing.filtered(
            CustomCapabilitiesListing.searched(rows, for: search), by: filters, now: now()
        ).count
        return CustomCapabilitiesListing.countLine(
            total: rows.count, unnamed: unnamedCount, shown: shown, narrowed: isNarrowed
        )
    }

    /// What replaces the rows when there are none to draw; `nil` while rows show (or before the first load).
    var emptyState: CustomCapabilitiesEmptyState? {
        guard isLoaded, visibleRows.isEmpty else { return nil }
        if rows.isEmpty {
            return .noCustom
        }
        if unnamedOnly, unnamedCount == 0 {
            return .allNamed(total: rows.count)
        }
        return .noMatch(title: SectionNoMatch.title(
            plural: "custom capabilities", search: search, hasFilters: !filters.isEmpty || unnamedOnly
        ))
    }

    func row(_ id: String) -> CustomCapabilityRow? {
        rows.first { $0.id == id }
    }

    /// The grid's sort binding value: no column while the default order holds, so no chevron shows.
    var gridSort: SectionGridSort {
        sort.map { SectionGridSort(column: $0.column.rawValue, ascending: $0.ascending) } ?? SectionGridSort(column: "")
    }

    func setGridSort(_ grid: SectionGridSort) {
        guard let column = CustomCapabilityColumn(rawValue: grid.column) else { return }
        sort = CustomCapabilitySort(column: column, ascending: grid.ascending)
    }

    func headerValues(_ query: TableValueQuery) async -> TableValueList {
        await CustomCapabilitiesListing.values(
            CustomCapabilitiesListing.searched(rows, for: search), query: query, now: now()
        )
    }

    func replaceFilters(on column: String, with replacements: [RowFilter]) {
        filters = SectionTableHeaderMenu.replacing(filters, on: column, with: replacements)
    }

    /// Other aliases' names, for the sheet's "a name already used" check.
    func otherNames(than id: String) -> [String] {
        rows.compactMap { $0.id == id ? nil : $0.alias?.name }
    }

    /// The Flows relying on the saved alias of `id` through its Treat as; `nil` when none.
    func flowUsage(of id: String) -> CustomCapabilityFlowUsage? {
        guard let usage = CustomCapabilityFlowUsage.compute(
            characteristic: id, alias: row(id)?.alias, devices: devices, flows: flowSource()
        ), !usage.isEmpty else { return nil }
        return usage
    }

    // MARK: Opening

    /// ↩ or a double click on a row (the Credentials gesture).
    func open(_ id: String, focusWritable: Bool = false) {
        cancelNameEdit()
        selection = id
        headerMenus.dismiss()
        sheet = .edit(id: id, focusWritable: focusWritable)
    }

    // MARK: Inline name (D-130)

    func beginNameEdit(_ id: String) {
        guard let row = row(id) else { return }
        selection = id
        editingID = id
        nameDraft = row.alias?.name ?? row.homeKitName ?? ""
        nameDraftProblem = nil
    }

    func cancelNameEdit() {
        editingID = nil
        nameDraft = ""
        nameDraftProblem = nil
    }

    /// ↩ in the Name cell: saves the name (a new alias takes HomeKit's metadata defaults, Writable off). An empty name
    /// or an unchanged one just ends the edit; a refused one keeps the field open with the reason.
    func commitNameEdit() async {
        guard let id = editingID, let row = row(id) else {
            cancelNameEdit()
            return
        }
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != row.alias?.name else {
            cancelNameEdit()
            return
        }
        let alias = Self.named(row, name)
        if let problem = Self.problems(of: alias, otherNames: otherNames(than: id)).first {
            nameDraftProblem = problem.message
            return
        }
        if await save(alias) {
            cancelNameEdit()
        } else {
            nameDraftProblem = errorMessage
        }
    }

    /// `row`'s alias with `name`; a new alias starts from HomeKit's metadata (kind, unit), Writable off.
    nonisolated static func named(_ row: CustomCapabilityRow, _ name: String) -> CapabilityAlias {
        if var alias = row.alias {
            alias.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return alias
        }
        return CapabilityAlias(
            characteristic: row.id, name: name, unit: CapabilityAlias.defaultUnit(for: row.metadata),
            kind: CapabilityAlias.defaultKind(for: row.metadata), writable: false
        )
    }

    /// The alias's own problems plus the table-level name clash.
    nonisolated static func problems(of alias: CapabilityAlias, otherNames: [String]) -> [CapabilityAlias.Problem] {
        var problems = alias.problems
        if !alias.name.isEmpty, otherNames.contains(where: { CapabilityAlias.sameName($0, alias.name) }) {
            problems.append(.nameTaken)
        }
        return problems
    }

    // MARK: Changes

    /// Saves through the runtime; `false` (with `errorMessage`) when it refuses.
    @discardableResult
    func save(_ alias: CapabilityAlias) async -> Bool {
        do {
            try await service.save(alias)
            errorMessage = nil
            await refresh()
            return true
        } catch {
            errorMessage = Self.describe(error, doing: "save the custom capability")
            return false
        }
    }

    /// Remove name from the row menu: asks first (D-105) when Flows rely on the alias's Treat as.
    func requestRemoveName(_ id: String) async {
        guard row(id)?.isNamed == true else { return }
        if let usage = flowUsage(of: id) {
            sheet = .confirmRemove(id: id, usage: usage)
            return
        }
        await removeName(id)
    }

    func removeName(_ id: String) async {
        do {
            try await service.remove(id)
            errorMessage = nil
            await refresh()
        } catch {
            errorMessage = Self.describe(error, doing: "remove the name")
        }
    }

    // MARK: Copy and paste (ADR 0037 §6)

    /// ⌘C and "Copy as JSON": the selected row alone when it has a name, every alias with no selection. Only the
    /// runtime's document goes on the clipboard: names, units, kinds and labels, never a device name or a value.
    func copyJSON() async {
        if let selection {
            guard row(selection)?.isNamed == true else {
                announce("“\(row(selection)?.displayName ?? selection)” has no name yet: nothing to copy.")
                return
            }
            await copy(only: [selection])
        } else {
            await copy(only: nil)
        }
    }

    /// "Copy selected row as JSON".
    func copySelectedJSON() async {
        guard let selection, row(selection)?.isNamed == true else { return }
        await copy(only: [selection])
    }

    /// The document's text for `characteristics` (`nil`: every alias); `nil` when there is nothing to copy.
    func documentText(only characteristics: Set<String>?) async throws -> String? {
        let document = try await service.document(characteristics)
        guard !document.aliases.isEmpty else { return nil }
        return try String(bytes: CapabilityAliasesDocument.encode(document), encoding: .utf8)
    }

    private func copy(only characteristics: Set<String>?) async {
        do {
            guard let text = try await documentText(only: characteristics) else {
                announce("No named custom capabilities to copy.")
                return
            }
            clipboard().string = text
            let count = characteristics?.count ?? namedCount
            announce(count == 1 ? "Copied 1 custom capability" : "Copied \(count) custom capabilities")
        } catch {
            announce("Could not copy the custom capabilities.")
        }
    }

    /// The Characteristic cell's click and the row menu's "Copy characteristic id": the full UUID.
    func copyCharacteristic(_ id: String) {
        clipboard().string = id
    }

    /// ⌘V and the ⋯ menu's Paste: reads the clipboard (`paste(_:)`).
    @discardableResult
    func pasteFromClipboard() -> Bool {
        paste(clipboard().string)
    }

    /// ⌘V: a whole `sereno.capability_aliases` document opens the one-line paste sheet; anything else does nothing
    /// (D-122). A document that will not validate says why in a toast. Returns whether a sheet opens.
    @discardableResult
    func paste(_ text: String?) -> Bool {
        guard let text else { return false }
        guard text.utf8.count <= ImportPlan.maxFileBytes else {
            announce("Could not paste the custom capabilities: \(CapabilityAliasesPastePlan.tooLargeMessage)")
            return false
        }
        let data = Data(text.utf8)
        guard CapabilityAliasesPastePlan.isDocument(data) else { return false }
        do {
            let existing = rows.compactMap(\.alias)
            sheet = try .paste(CapabilityAliasesPastePlan(data: data, existing: existing))
            return true
        } catch {
            announce("Could not paste the custom capabilities: \(error)")
            return false
        }
    }

    /// The paste sheet's Paste: imports with the per-row Replace / Keep mine; pasted aliases arrive Writable off (the
    /// runtime enforces it).
    func applyPaste(_ plan: CapabilityAliasesPastePlan) async -> Bool {
        do {
            let result = try await service.importDocument(plan.document, plan.keepingMine)
            errorMessage = nil
            sheet = nil
            await refresh()
            announce(CapabilityAliasesPastePlan.resultText(result))
            return true
        } catch {
            errorMessage = Self.describe(error, doing: "paste the custom capabilities")
            return false
        }
    }

    private static func describe(_ error: any Error, doing what: String) -> String {
        if let runtime = error as? CapabilityAliasRuntimeError {
            return runtime.description
        }
        return "Could not \(what)."
    }
}

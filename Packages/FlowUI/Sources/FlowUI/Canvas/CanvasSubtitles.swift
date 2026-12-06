// CanvasSubtitles — the one-line node summary and the footer line (DESIGN §3, D-06), ported from the
// `summary` functions of `mockups/shared/sample-flow.js`.
//
// UIKit-free so `swift test` covers every type. A node that names a device reads like a sentence (D-93, PRD
// §11.2): the device's name from `CanvasDeviceNames`, the capability's name and the value formatted the way the
// Devices section formats it ("Dining Lights · Brightness → 40%"). A raw device identifier is never shown.
// Flow slugs are still shown as stored (the inspector resolves names).

import CoreGraphics
import CoreText
import DeviceKit
import FlowEngine
import FlowFormat
import Foundation

/// Per-type one-line summaries of an action's config (DESIGN §3: "derived from config per type; not
/// user-editable"). Missing fields are skipped rather than printed as "undefined", and a config that yields
/// nothing falls back to the type label. `devices` resolves device ids to names (D-93); without it, device
/// nodes show the capability part only.
public enum CanvasSubtitles {
    /// The node's second line as drawn, its full form and its warning (D-93). `measure` decides how much of a
    /// device name fits the line; the default measures the subtitle font at the node's subtitle width.
    /// `aliases` (by default the ones `devices` carry) names custom capabilities as the owner did (ADR 0037, D-132):
    /// "Eve Energy · Consumption is above 120 W"; without one a custom reads HomeKit's name or
    /// "Characteristic E9A1C40D".
    public static func subtitle(
        for action: Action,
        devices: CanvasDeviceNames = .notLoaded,
        aliases: CapabilityAliasTable? = nil,
        measure: CanvasTextMeasure = .subtitle
    ) -> CanvasSubtitle {
        let aliases = aliases ?? devices.aliases
        return switch action.type {
        case .deviceEvent:
            line(deviceEvent(action.config, devices, aliases: aliases), label: action.type.label, measure: measure)
        case .deviceAction:
            line(deviceAction(action.config, devices, aliases: aliases), label: action.type.label, measure: measure)
        case .approval:
            approval(action.config, channels: devices.approvalChannels, measure: measure)
        case .runCommand:
            runCommand(action.config, commands: devices.commands, measure: measure)
        default: plain(summaryText(for: action), measure: measure)
        }
    }

    /// The line as drawn (`subtitle(for:devices:aliases:measure:).text`).
    public static func summary(
        for action: Action, devices: CanvasDeviceNames = .notLoaded, aliases: CapabilityAliasTable? = nil
    ) -> String {
        subtitle(for: action, devices: devices, aliases: aliases).text
    }

    private static func summaryText(for action: Action) -> String {
        let config = action.config
        let text = switch action.type {
        // Drawn by `subtitle(for:devices:aliases:measure:)` with names (D-93) and channels (D-142).
        // Run Command is drawn by `subtitle(for:devices:aliases:measure:)` too.
        case .deviceEvent, .deviceAction, .approval, .runCommand: ""
        case .schedule: schedule(config)
        case .webhook: webhook(config)
        case .httpRequest: httpRequest(config)
        case .condition: condition(config)
        case .transform: transform(config)
        case .delay: delay(config)
        case .store: store(config)
        case .notify: notify(config)
        case .sendToFlow: sendToFlow(config)
        }
        return trimmed(text, label: action.type.label)
    }

    /// The footer line (DESIGN §3, §9; D-06): the run's error message first, then the note, then
    /// "Flow return", joined with " · " as the mockup does. `nil` when there is nothing to show.
    /// `runNote` is an Approval step's run words (D-142), after the error and before the note.
    public static func footer(
        notes: String, isReturn: Bool, errorMessage: String? = nil, runNote: String? = nil
    ) -> String? {
        var parts: [String] = []
        if let errorMessage, !errorMessage.isEmpty {
            parts.append(errorMessage)
        }
        if let runNote, !runNote.isEmpty {
            parts.append(runNote)
        }
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            parts.append(note.replacingOccurrences(of: "\n", with: " "))
        }
        if isReturn {
            parts.append(returnFooter)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// D-06: the Flow-return marker.
    public static let returnFooter = "Flow return"

    /// The first word of a Device Action node in Get state (ADR 0033 §5).
    public static let getWord = "Get"

    /// D-93: what stands in the device's place when there is no usable device.
    public static let chooseDevice = UnmappedRef.summary
    public static let missingDevice = "Missing device"

    /// The subtitle line's size (DESIGN §2.1 `size.xs`, §3): 11 pt text in the 218 pt between the icon tile's
    /// gap and the right padding of a 280 pt node (`NodeLayer.subtitleFrame` without a run duration). While a
    /// run shows a duration the scene narrows the measure by `CanvasGeometry.durationReserve` (146 pt).
    public static let fontSize: CGFloat = 11
    public static let lineWidth: CGFloat = CanvasGeometry.subtitleWidth(withDuration: false)
    /// The device name never shortens below this many characters, the ellipsis included: the mockup's
    /// `min-width: 3ch` (`mockups/06-flow-device-config.html`, canvas), so the capability and value stay whole.
    static let minimumNameLength = 3

    // MARK: Per type (sample-flow.js `ACTION_TYPES[*].summary`)

    /// `<device> · <Capability>[ <condition words> <value>][ for <held_for>]` (D-93, D-136): `changed` is the
    /// capability alone ("Any device · Leak"), the others read as in the trigger form's choices ("Humidity rises
    /// above 60%"), with "for 10 min" when the trigger has a `held_for`.
    static func deviceEvent(
        _ config: [String: JSONValue], _ devices: CanvasDeviceNames, aliases: CapabilityAliasTable = .empty
    ) -> DeviceLine {
        let device = devicePart(config, devices)
        let capability = string(config["capability"])
        let condition = string(config["condition"]) ?? DeviceEventConfig.Condition.changed.rawValue
        let name = capability.map { capabilityName($0, device.entry, aliases: aliases) }
        var tail = name ?? ""
        if condition != DeviceEventConfig.Condition.changed.rawValue {
            let value = config["value"].flatMap { $0.isNull ? nil : $0 }
            let words = conditionWords(condition, value: value, capability: capability, name: name, aliases: aliases)
            tail = [name, words, heldForWords(config["held_for"])].compactMap(\.self).filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        return DeviceLine(device: device, tail: tail)
    }

    /// `for 10 min` for a valid `held_for` (D-136): whole hours, minutes and seconds, largest first ("for 1 h 30 min",
    /// "for 45 s"); `nil` when absent or not a duration (the inspector's banner explains that).
    static func heldForWords(_ value: JSONValue?) -> String? {
        guard let value, !value.isNull, let held = try? DurationLiteral(value) else { return nil }
        let total = Int(held.seconds.rounded())
        let parts = [(total / 3600, "h"), (total % 3600 / 60, "min"), (total % 60, "s")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? nil : "for " + parts.joined(separator: " ")
    }

    /// Solar modes: `sunset -15m`; otherwise `<mode> · <expression>`.
    static func schedule(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) ?? "daily_at"
        if mode == "sunrise" || mode == "sunset" {
            guard let offset = config["offset_minutes"]?.doubleValue, offset != 0 else { return mode }
            return "\(mode) \(offset > 0 ? "+" : "")\(number(offset))m"
        }
        return join(mode, string(config["expression"]))
    }

    /// `POST/GET /hooks/<path>`.
    static func webhook(_ config: [String: JSONValue]) -> String {
        let methods = config["methods"]?.arrayValue?.compactMap(\.stringValue).filter { !$0.isEmpty } ?? []
        let path = string(config["path"]) ?? ""
        return "\((methods.isEmpty ? ["POST"] : methods).joined(separator: "/")) /hooks/\(path)"
    }

    /// `<METHOD> <host/path>`.
    static func httpRequest(_ config: [String: JSONValue]) -> String {
        let method = string(config["method"]) ?? "GET"
        guard let url = string(config["url"]) else { return method }
        return "\(method) \(shortURL(url))"
    }

    /// `<device> · <Capability> → <value>` (D-93): "Dining Lights · Brightness → 40%". In Get state (ADR 0033
    /// §5): `Get · <Capability> · <device>`, "Get · Humidity · Den Sensor", "Get · Humidity · 3 devices",
    /// "Get · Humidity · Any device".
    static func deviceAction(
        _ config: [String: JSONValue], _ devices: CanvasDeviceNames, aliases: CapabilityAliasTable = .empty
    ) -> DeviceLine {
        let device = devicePart(config, devices)
        let capability = string(config["capability"])
        if string(config["mode"]) == DeviceActionConfig.Mode.get.rawValue {
            let name = capability.map { capabilityName($0, device.entry, aliases: aliases) }
            return DeviceLine(device: device, tail: join(getWord, name), deviceLast: true)
        }
        var tail = capability.map { capabilityName($0, device.entry, aliases: aliases) } ?? ""
        var cuttable = 0
        if let value = config["value"], !value.isNull {
            let text = valueText(value, capability: capability, aliases: aliases)
            tail += (tail.isEmpty ? "" : " ") + "→ " + text
            // A template is the one part the layer may cut at the end (D-93), so it does not shorten the name.
            cuttable = value.stringValue.map(isTemplate) == true ? text.count : 0
        }
        return DeviceLine(device: device, tail: tail, cuttable: cuttable)
    }

    /// `N rule(s) · <match>`.
    static func condition(_ config: [String: JSONValue]) -> String {
        let count = config["rules"]?.arrayValue?.count ?? 0
        return "\(count) rule\(count == 1 ? "" : "s") · \(string(config["match"]) ?? "all")"
    }

    /// `<mode>[ · N fields]` (the field count for `build` templates that are objects).
    static func transform(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) ?? "build"
        guard mode == "build", let fields = config["template"]?.objectValue else { return mode }
        return "\(mode) · \(fields.count) field\(fields.count == 1 ? "" : "s")"
    }

    /// `until <time>` or the duration (a bare number is seconds, shown as `30s`).
    static func delay(_ config: [String: JSONValue]) -> String {
        if let until = string(config["until"]) {
            return "until \(until)"
        }
        if let seconds = config["duration"]?.doubleValue {
            return "\(number(seconds))s"
        }
        return string(config["duration"]) ?? ""
    }

    /// `<mode> → <table>`.
    static func store(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) ?? "insert"
        guard let table = string(config["table"]) else { return mode }
        return "\(mode) → \(table)"
    }

    /// `<channel> · “<title>”`.
    static func notify(_ config: [String: JSONValue]) -> String {
        let channel = string(config["channel"]) ?? "macos"
        guard let title = string(config["title"]) else { return channel }
        return "\(channel) · “\(title)”"
    }

    /// `<flow> · wait` or `<flow> · fire & forget`.
    static func sendToFlow(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) == "fire_and_forget" ? "fire & forget" : "wait"
        return join(string(config["target_flow"]) ?? "No Flow", mode)
    }

    // MARK: Helpers

    /// What a device node shows in the device's place (D-93).
    struct DevicePart {
        enum Kind: Equatable {
            /// The device's name (shortened first when the line is long).
            case name
            /// "Any device", "3 devices", "Choose a device", "Missing device" or a template: kept whole.
            case fixed
            /// The device list has not arrived: nothing, so the identifier never flashes.
            case hidden
        }

        var kind: Kind
        var text: String
        var entry: CanvasDeviceNames.Entry?
        /// "Choose a device" / "Missing device": the part drawn in `warning` (D-93).
        var warning: CanvasSubtitle.Warning?
    }

    /// A device node's parts before they are fitted to the line.
    struct DeviceLine {
        var device: DevicePart
        var tail: String
        /// The last `cuttable` characters of `tail` (a template) do not count against the line.
        var cuttable = 0
        /// The device ends the line ("Get · Humidity · Den Sensor"). A warning ("Choose a device", "Missing
        /// device") still leads it, because the node draws the warning as the line's leading run (D-93).
        var deviceLast = false

        /// The line's parts in drawing order, the device part as `device`.
        func joined(device text: String) -> String {
            deviceLast && device.warning == nil
                ? CanvasSubtitles.join(tail, text)
                : CanvasSubtitles.join(text, tail)
        }
    }

    static func devicePart(_ config: [String: JSONValue], _ devices: CanvasDeviceNames) -> DevicePart {
        let ids: [String] = if let id = string(config["device_id"]) {
            [id]
        } else {
            config["device_ids"]?.arrayValue?.compactMap { string($0) } ?? []
        }
        switch ids.count {
        case 0: return DevicePart(kind: .fixed, text: chooseDevice, warning: .needsDevice)
        case 1: break
        default: return DevicePart(kind: .fixed, text: "\(ids.count) devices")
        }
        let id = ids[0]
        if id == DeviceEventConfig.anyDevice {
            return DevicePart(kind: .fixed, text: AnyDeviceChoice.title)
        }
        if id.hasPrefix(DeviceReference.prefix) {
            return DevicePart(kind: .fixed, text: chooseDevice, warning: .needsDevice)
        }
        if isTemplate(id) {
            return DevicePart(kind: .fixed, text: id)
        }
        if let entry = devices.entry(id) {
            return DevicePart(kind: .name, text: entry.label, entry: entry)
        }
        guard devices.isLoaded else { return DevicePart(kind: .hidden, text: "") }
        return DevicePart(kind: .fixed, text: missingDevice, warning: .missingDevice)
    }

    /// The device part and the tail joined with " · " (D-93). When the line is wider than `measure` allows, a
    /// device name is shortened in the middle, never below ``minimumNameLength`` characters, so the capability
    /// and value stay whole; a template at the end does not count, the layer cuts it with an ellipsis instead.
    static func line(_ parts: DeviceLine, label: String, measure: CanvasTextMeasure) -> CanvasSubtitle {
        let device = parts.device
        let full = trimmed(device.kind == .hidden ? parts.tail : parts.joined(device: device.text), label: label)
        var text = full
        if device.kind == .name, !parts.tail.isEmpty {
            var counted = parts
            counted.tail = String(parts.tail.dropLast(parts.cuttable))
            if !measure.fits(counted.joined(device: device.text)) {
                let room = measure.availableWidth - measure.width(" · " + counted.tail)
                text = trimmed(parts.joined(device: shortName(device.text, room: room, measure: measure)), label: label)
            }
        }
        return CanvasSubtitle(
            text: text, fullText: full, warning: device.warning, isShortened: text != full || !measure.fits(text)
        )
    }

    /// A line with nothing to shorten: the layer cuts it at the end when it does not fit.
    static func plain(_ text: String, measure: CanvasTextMeasure) -> CanvasSubtitle {
        CanvasSubtitle(text: text, fullText: text, warning: nil, isShortened: !measure.fits(text))
    }

    /// The longest middle elision of `name` that fits `room` (binary search, each width cached by `measure`).
    static func shortName(_ name: String, room: CGFloat, measure: CanvasTextMeasure) -> String {
        guard name.count > minimumNameLength else { return name }
        var low = minimumNameLength
        var high = name.count - 1
        var best = minimumNameLength
        while low <= high {
            let mid = (low + high) / 2
            if measure.width(elide(name, limit: mid)) <= room {
                best = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return elide(name, limit: best)
    }

    /// `MiddleElision.text`'s head and tail around "…", without a space against it ("Back…Lock)").
    static func elide(_ name: String, limit: Int) -> String {
        guard limit > 0, name.count > limit else { return limit > 0 ? name : "" }
        let kept = limit - 1
        let head = name.prefix((kept + 1) / 2).replacing(/\s+$/, with: "")
        let tail = name.suffix(kept - (kept + 1) / 2).replacing(/^\s+/, with: "")
        return head + "\u{2026}" + tail
    }

    private static func trimmed(_ text: String, label: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? label : trimmed
    }

    /// The capability's name: the owner's alias for a custom one (ADR 0037, D-132), else the name on the device when
    /// known (HomeKit's own name for an Other one, D-71), else its standard name ("Characteristic E9A1C40D" for an
    /// unnamed custom, D-89), else the stored text.
    static func capabilityName(
        _ stored: String, _ entry: CanvasDeviceNames.Entry?, aliases: CapabilityAliasTable = .empty
    ) -> String {
        guard let capability = Capability(string: stored) else { return stored }
        if let alias = aliases.alias(for: capability) {
            return alias.name
        }
        return capability.displayName(in: entry?.capabilityNames ?? [:])
    }

    /// A value as the Devices section writes it (`DeviceValueFormatter`, D-44), a named custom's as its alias writes
    /// it ("120 W", a List label; D-132); a template as written.
    static func valueText(_ value: JSONValue, capability: String?, aliases: CapabilityAliasTable = .empty) -> String {
        if let text = value.stringValue, isTemplate(text) {
            return text
        }
        guard let capability = capability.flatMap(Capability.init(string:)) else { return format(value) }
        if let alias = aliases.alias(for: capability) {
            return alias.text(value)
        }
        return DeviceValueFormatter.format(value, for: capability)
    }

    /// The trigger's condition in words (the mockup's "Fires when" choices, from `DeviceConditionWording`, the one
    /// source the inspector shares). An `equals` whose value reads as the capability's own name ("Motion" on
    /// Motion) is just the name.
    static func conditionWords(
        _ condition: String,
        value: JSONValue?,
        capability: String?,
        name: String?,
        aliases: CapabilityAliasTable = .empty
    ) -> String? {
        let valueText = { (value: JSONValue) in Self.valueText(value, capability: capability, aliases: aliases) }
        let text = value.map(valueText)
        let words: String
        switch DeviceEventConfig.Condition(rawValue: condition) {
        case .changed: return nil
        case .equals:
            if let text, text == name {
                return nil
            }
            words = DeviceConditionWording.phrase(.equals)
        case .between:
            if let pair = value?.arrayValue, pair.count == 2 {
                return DeviceConditionWording.between(valueText(pair[0]), valueText(pair[1]))
            }
            words = DeviceConditionWording.phrase(.between)
        case let known?: words = DeviceConditionWording.phrase(known)
        case nil: words = condition
        }
        return [words, text].compactMap(\.self).joined(separator: " ")
    }

    private static func isTemplate(_ text: String) -> Bool {
        text.contains("{{")
    }

    private static func string(_ value: JSONValue?) -> String? {
        guard let text = value?.stringValue?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        return text
    }

    private static func join(_ parts: String?...) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// sample-flow.js `fmt`: strings as-is, everything else as JSON.
    static func format(_ value: JSONValue) -> String {
        switch value {
        case .null: "null"
        case let .bool(flag): flag ? "true" : "false"
        case let .number(number): self.number(number)
        case let .string(text): text
        case let .array(items): "[" + items.map(json).joined(separator: ",") + "]"
        case let .object(fields):
            "{" + fields.keys.sorted().map { "\"\($0)\":" + json(fields[$0] ?? .null) }.joined(separator: ",") + "}"
        }
    }

    private static func json(_ value: JSONValue) -> String {
        if case let .string(text) = value {
            return "\"\(text)\""
        }
        return format(value)
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    /// sample-flow.js `shortUrl`: host plus path for absolute URLs; anything else (templates) raw.
    static func shortURL(_ raw: String) -> String {
        guard let components = URLComponents(string: raw), let host = components.host, !host.isEmpty else {
            return raw
        }
        let path = components.path
        return path.count > 1 ? host + path : host
    }
}

/// A node's second line (D-93): what the layer draws, the whole line for the tooltip, and the warning part.
/// Equal values draw the same, so `CanvasSceneDiff` restyles a node only when its text or its warning changed.
public struct CanvasSubtitle: Sendable, Hashable {
    /// No usable device (D-93, D-94): the line starts with ``text`` in `warning`.
    public enum Warning: Sendable, Hashable {
        /// No device chosen, or an import left the device open: "Choose a device".
        case needsDevice
        /// The device has left the Home: "Missing device".
        case missingDevice
        /// An Approval names a channel slug no channel on this Mac has: "Unknown channel" (D-142).
        case unknownChannel
        /// A Run Command whose command is not Ready or whose params mismatch (D-168): `word` is the line as drawn
        /// (the slug, or the header name), `line` the matching D-166 sentence.
        case command(word: String, line: String)

        /// The words on the node, always at the start of the line.
        public var text: String {
            switch self {
            case .needsDevice: CanvasSubtitles.chooseDevice
            case .missingDevice: CanvasSubtitles.missingDevice
            case .unknownChannel: CanvasSubtitles.unknownChannel
            case let .command(word, _): word
            }
        }

        /// The warning in words for VoiceOver.
        public var spoken: String {
            switch self {
            case .needsDevice: "Needs a device"
            case .missingDevice: "Device is no longer in this Home"
            case .unknownChannel: "Approval channel not on this Mac"
            case let .command(_, line): line
            }
        }
    }

    /// The line as drawn: a long device name may be shortened in the middle.
    public var text: String
    /// The whole line, never shortened (the tooltip).
    public var fullText: String
    public var warning: Warning?
    /// The drawn line differs from the whole line or does not fit: hovering shows ``fullText``.
    public var isShortened: Bool
    /// What VoiceOver reads instead of the line, when the line's short words do not read well aloud (the Approval
    /// node, D-142: "asks This Mac, waits 10 minutes, then denied").
    public var spoken: String?

    public init(
        text: String, fullText: String? = nil, warning: Warning? = nil, isShortened: Bool = false,
        spoken: String? = nil
    ) {
        self.text = text
        self.fullText = fullText ?? text
        self.warning = warning
        self.isShortened = isShortened
        self.spoken = spoken
    }

    /// The hover text: the whole line, only when the node shows less of it.
    public var toolTip: String? {
        isShortened ? fullText : nil
    }

    /// How many UTF-16 units at the start of ``text`` are drawn in `warning` (0 when none).
    public var warningLength: Int {
        guard let warning, text.hasPrefix(warning.text) else { return 0 }
        return warning.text.utf16.count
    }

    /// The whole line for VoiceOver, with the warning in words instead of the node's two-word form.
    public var spokenText: String {
        if let spoken {
            return spoken
        }
        guard let warning, fullText.hasPrefix(warning.text) else { return fullText }
        return warning.spoken + fullText.dropFirst(warning.text.count)
    }
}

/// Measures node subtitle text (D-93). `.subtitle` measures the system font at ``CanvasSubtitles/fontSize``
/// with Core Text, the font `NodeLayer` draws with, and caches each string's width, so a scene rebuild measures
/// only text it has not seen; nothing is measured per frame. Tests inject their own widths.
///
/// Not `Sendable`, and there is no lock (canvas `CLAUDE.md`, ADR 0017): the cache belongs to whoever holds the
/// measure. `CanvasController` (main actor) keeps one for its lifetime and passes it to every `CanvasScene` it
/// builds; each read of `.subtitle` is a new measure with a cache of its own.
public struct CanvasTextMeasure {
    public var availableWidth: CGFloat
    private let measure: (String) -> CGFloat
    private let cache: SubtitleWidthCache?

    public init(availableWidth: CGFloat, width: @escaping (String) -> CGFloat) {
        self.availableWidth = availableWidth
        measure = width
        cache = nil
    }

    init(availableWidth: CGFloat, cache: SubtitleWidthCache) {
        self.availableWidth = availableWidth
        measure = { cache.width(of: $0) }
        self.cache = cache
    }

    public func width(_ text: String) -> CGFloat {
        measure(text)
    }

    public func fits(_ text: String) -> Bool {
        measure(text) <= availableWidth
    }

    /// The same measure for a line `amount` narrower (the run-duration label, `CanvasGeometry.durationReserve`);
    /// it shares the cache.
    public func narrowed(by amount: CGFloat) -> CanvasTextMeasure {
        var copy = self
        copy.availableWidth -= amount
        return copy
    }

    /// The subtitle font at the node's subtitle width, with a new, empty cache.
    public static var subtitle: CanvasTextMeasure {
        CanvasTextMeasure(availableWidth: CanvasSubtitles.lineWidth, cache: SubtitleWidthCache())
    }

    /// Strings measured so far (0 for an injected measure).
    var cachedCount: Int {
        cache?.count ?? 0
    }
}

/// The width cache behind `CanvasTextMeasure.subtitle`: one Core Text line per distinct string, bounded. Owned by
/// one measure and used only from its holder's isolation, so it needs no lock.
final class SubtitleWidthCache {
    /// Past this many strings the cache starts over (a Flow has a few hundred subtitles at most).
    static let capacity = 4096

    private let font = CTFontCreateUIFontForLanguage(.system, CanvasSubtitles.fontSize, nil)
    private var widths: [String: CGFloat] = [:]

    var count: Int {
        widths.count
    }

    func width(of text: String) -> CGFloat {
        if let cached = widths[text] {
            return cached
        }
        guard let font else { return 0 }
        let attributed = NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let line = CTLineCreateWithAttributedString(attributed)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)).rounded(.up)
        if widths.count >= Self.capacity {
            widths.removeAll(keepingCapacity: true)
        }
        widths[text] = width
        return width
    }
}

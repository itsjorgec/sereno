// CanvasSubtitleFitTests — the device node line fitted to the node (D-93): measured shortening of the device
// name, the warning part, the full line for the tooltip and VoiceOver, and the diff restyling only what changed.

import CoreGraphics
import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas subtitle fit, warning, tooltip and VoiceOver text (D-93)")
struct CanvasSubtitleFitTests {
    private static let longID = "homekit:A:B"
    private static let longName = "Downstairs Guest Bathroom Ceiling Lights"
    private static let goneID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000099:00000043-0000-1000-8000-0026BB765291"

    /// 6 pt per character, 12 pt for "W": predictable widths for the shortening rules.
    private static func measure(_ width: CGFloat) -> CanvasTextMeasure {
        CanvasTextMeasure(availableWidth: width) { text in
            text.reduce(0) { $0 + ($1 == "W" ? 12 : 6) }
        }
    }

    private static func names(_ name: String = longName) -> CanvasDeviceNames {
        CanvasDeviceNames(devices: [DeviceTexts.device(longID, name, room: "Guest", type: .light)])
    }

    private static func line(
        _ config: [String: JSONValue],
        _ devices: CanvasDeviceNames = names(),
        type: ActionType = .deviceAction,
        measure: CanvasTextMeasure = .subtitle
    ) -> CanvasSubtitle {
        CanvasSubtitles.subtitle(
            for: Action(slug: "a", type: type, name: "A", config: config), devices: devices, measure: measure
        )
    }

    private static let brightness: [String: JSONValue] = [
        "device_id": .string(longID), "capability": "brightness", "value": 40,
    ]

    // MARK: Warning part

    @Test("Missing device and Choose a device carry the warning; the run covers only those words")
    func warningRun() {
        let gone = Self.line(
            ["device_id": .string(Self.goneID), "capability": "on_off", "value": false], DeviceTexts.names
        )
        #expect(gone.text == "Missing device · On / off → Off")
        #expect(gone.warning == .missingDevice)
        #expect(gone.warningLength == "Missing device".utf16.count)

        let open = Self.line(["device_id": "$device.porch_lamp", "capability": "on_off", "value": true])
        #expect(open.text == "Choose a device · On / off → On")
        #expect(open.warning == .needsDevice)
        #expect(open.warningLength == "Choose a device".utf16.count)

        let none = Self.line([:])
        #expect(none.text == "Choose a device")
        #expect(none.warning == .needsDevice)
        #expect(none.warningLength == none.text.utf16.count)

        let trigger = Self.line(["capability": "motion"], .notLoaded, type: .deviceEvent)
        #expect(trigger.warning == .needsDevice)
    }

    @Test("No warning for a named device, many, any, a template device or a list still loading")
    func noWarning() {
        let actions: [([String: JSONValue], CanvasDeviceNames)] = [
            (Self.brightness, Self.names()),
            (["device_ids": ["a", "b"], "capability": "on_off", "value": true], Self.names()),
            (["device_id": "{{ event.device }}", "capability": "on_off", "value": true], Self.names()),
            (["device_id": .string(Self.goneID), "capability": "on_off", "value": true], .notLoaded),
        ]
        var lines = actions.map { Self.line($0.0, $0.1) }
        lines.append(Self.line(["device_id": "any", "capability": "leak"], type: .deviceEvent))
        for line in lines {
            #expect(line.warning == nil, "\(line.text)")
            #expect(line.warningLength == 0)
        }
        let delay = CanvasSubtitles.subtitle(for: Action(slug: "d", type: .delay, name: "D", config: ["duration": 5]))
        #expect(delay.warning == nil)
    }

    // MARK: Measured truncation

    @Test("The device name shortens to the measured width; the capability and value stay whole", arguments: [
        CGFloat(150), 190, 230, 260,
    ])
    func measuredWidths(width: CGFloat) {
        let measure = Self.measure(width)
        let line = Self.line(Self.brightness, measure: measure)
        #expect(line.text.hasSuffix(" · Brightness → 40%"))
        #expect(line.text.contains("\u{2026}"))
        #expect(measure.fits(line.text), "\(line.text) is \(measure.width(line.text)) pt in \(width)")
        #expect(line.isShortened)
        #expect(line.fullText == Self.longName + " · Brightness → 40%")
    }

    @Test("Narrower lines keep less of the name; a line that fits is left alone")
    func narrowerKeepsLess() {
        let widths: [CGFloat] = [150, 190, 230, 260]
        let lengths = widths.map { Self.line(Self.brightness, measure: Self.measure($0)).text.count }
        #expect(lengths == lengths.sorted())
        #expect(Set(lengths).count == lengths.count)
        let roomy = Self.line(Self.brightness, measure: Self.measure(400))
        #expect(roomy.text == Self.longName + " · Brightness → 40%")
        #expect(!roomy.isShortened)
        #expect(roomy.toolTip == nil)
    }

    @Test("The name stops at its minimum; what is left over is cut by the layer and the tooltip has it all")
    func minimumName() {
        let line = Self.line(Self.brightness, measure: Self.measure(60))
        #expect(line.text == "D\u{2026}s · Brightness → 40%")
        #expect(line.isShortened)
        #expect(line.toolTip == Self.longName + " · Brightness → 40%")
    }

    @Test("Wide glyphs shorten a name that narrow glyphs of the same length do not")
    func wideGlyphs() {
        let wide = String(repeating: "W", count: 20)
        let narrow = String(repeating: "i", count: 20)
        for measure in [Self.measure(240), CanvasTextMeasure.subtitle] {
            let wideLine = Self.line(Self.brightness, Self.names(wide), measure: measure)
            let narrowLine = Self.line(Self.brightness, Self.names(narrow), measure: measure)
            #expect(narrowLine.text == narrow + " · Brightness → 40%")
            #expect(wideLine.text.contains("\u{2026}"))
            #expect(wideLine.text.hasSuffix(" · Brightness → 40%"))
            #expect(measure.fits(wideLine.text))
        }
    }

    @Test("A long template value does not shorten the name; it is what the layer cuts at the end")
    func templateIsCut() {
        let template = "{{ trigger.value / 2 | round | default: 50 | clamp: 0, 100 }}"
        let config: [String: JSONValue] = [
            "device_id": .string(Self.longID), "capability": "brightness", "value": .string(template),
        ]
        let short = Self.names("Dining Lights")
        let line = Self.line(config, short, measure: Self.measure(218))
        #expect(line.text == "Dining Lights · Brightness → " + template)
        #expect(line.isShortened)
        #expect(line.toolTip == line.text)
    }

    @Test("Other node types are never rewritten, only flagged for the tooltip when they do not fit")
    func plainLines() {
        let url = "https://api.example.com/v1/a/very/long/path/that/does/not/fit/on/the/node/line"
        let action = Action(slug: "h", type: .httpRequest, name: "H", config: ["url": .string(url)])
        let line = CanvasSubtitles.subtitle(for: action, measure: Self.measure(218))
        #expect(line.text == line.fullText)
        #expect(line.isShortened)
        let fits = CanvasSubtitles.subtitle(for: action, measure: Self.measure(1000))
        #expect(!fits.isShortened)
    }

    // MARK: Tooltip and VoiceOver

    @Test("The full line is kept for the tooltip and VoiceOver, never the identifier")
    func fullLine() {
        let line = Self.line(Self.brightness, measure: Self.measure(190))
        #expect(line.text != line.fullText)
        #expect(line.toolTip == Self.longName + " · Brightness → 40%")
        #expect(line.spokenText == Self.longName + " · Brightness → 40%")

        let gone = Self.line(
            ["device_id": .string(Self.goneID), "capability": "on_off", "value": false], DeviceTexts.names
        )
        #expect(gone.spokenText == "Device is no longer in this Home · On / off → Off")
        let open = Self.line(["device_id": "$device.porch_lamp", "capability": "on_off", "value": true])
        #expect(open.spokenText == "Needs a device · On / off → On")
        #expect(Self.line([:]).spokenText == "Needs a device")
        for text in [gone.text, gone.fullText, gone.spokenText, gone.toolTip ?? "", open.spokenText] {
            #expect(!text.contains("homekit:"))
            #expect(!text.contains("$device"))
        }
    }

    @Test("The scene carries the fitted line on each node")
    func sceneCarriesLine() {
        let flow = Flow(slug: "f", name: "F", actions: [
            Action(slug: "dim", type: .deviceAction, name: "Dim", config: Self.brightness),
        ])
        let node = CanvasScene(flow: flow, devices: Self.names(), measure: Self.measure(190)).node("dim")
        #expect(node?.subtitleLine.isShortened == true)
        #expect(node?.subtitle == node?.subtitleLine.text)
        #expect(node?.subtitleLine.fullText == Self.longName + " · Brightness → 40%")
    }

    // MARK: Diff

    @Test("A style-only change restyles just that node")
    func diffStyleOnly() {
        func node(_ slug: Slug, _ line: CanvasSubtitle, y: CGFloat) -> CanvasNode {
            var node = CanvasNode(
                slug: slug, name: slug.rawValue, subtitle: line.text, type: .deviceAction,
                frame: CGRect(x: 0, y: y, width: 280, height: 56), inputPort: CGPoint(x: 140, y: y),
                outputPorts: [.default: CGPoint(x: 140, y: y + 56)]
            )
            node.subtitleLine = line
            return node
        }
        let text = "Missing device · On / off → Off"
        let warned = CanvasSubtitle(text: text, warning: .missingDevice)
        let plain = CanvasSubtitle(text: text)
        let other = CanvasSubtitle(text: "Dining Lights · On / off → On")
        let old = CanvasScene(nodes: [node("a", plain, y: 0), node("b", other, y: 100)], edges: [])
        let new = CanvasScene(nodes: [node("a", warned, y: 0), node("b", other, y: 100)], edges: [])
        let diff = CanvasSceneDiff(from: old, to: new)
        #expect(diff.updatedNodes == ["a"])
        #expect(diff.rebuiltNodes.isEmpty)
        #expect(diff.movedNodes.isEmpty)
        #expect(CanvasSceneDiff(from: new, to: new).isEmpty)

        var tooltipOnly = warned
        tooltipOnly.isShortened = true
        let flagged = CanvasScene(nodes: [node("a", tooltipOnly, y: 0), node("b", other, y: 100)], edges: [])
        #expect(CanvasSceneDiff(from: new, to: flagged).updatedNodes == ["a"])
    }

    @Test("A device leaving the Home restyles only the nodes that used it")
    func diffDeviceLeaves() {
        let flow = Flow(slug: "f", name: "F", actions: [
            Action(slug: "dim", type: .deviceAction, name: "Dim", config: [
                "device_id": .string(DeviceTexts.lightsID), "capability": "brightness", "value": 40,
            ]),
            Action(slug: "lock", type: .deviceAction, name: "Lock", config: [
                "device_id": .string(DeviceTexts.lockID), "capability": "lock", "value": "secured",
            ], position: Point(x: 0, y: 200)),
            Action(slug: "wait", type: .delay, name: "Wait", config: ["duration": 5], position: Point(x: 0, y: 400)),
        ])
        let before = CanvasScene(flow: flow, devices: DeviceTexts.names)
        let after = CanvasScene(flow: flow, devices: CanvasDeviceNames(devices: Array(DeviceTexts.all.dropFirst())))
        #expect(after.node("dim")?.subtitleLine.warning == .missingDevice)
        #expect(CanvasSceneDiff(from: before, to: after).updatedNodes == ["dim"])
    }

    // MARK: Run-duration label

    /// "Kitchen Pendant · Brightness → 40%" is 204 pt with `measure`: it fits the 218 pt line, not the 146 pt
    /// left beside the run-duration label.
    private static let pendant: [String: JSONValue] = [
        "device_id": .string(longID), "capability": "brightness", "value": 40,
    ]

    private static func runFlow() -> Flow {
        Flow(slug: "f", name: "F", actions: [
            Action(slug: "dim", type: .deviceAction, name: "Dim", config: pendant),
            Action(slug: "idle", type: .deviceAction, name: "Idle", config: pendant, position: Point(x: 0, y: 200)),
            Action(slug: "busy", type: .deviceAction, name: "Busy", config: pendant, position: Point(x: 0, y: 400)),
        ])
    }

    private static let runOverlay = CanvasRunOverlay(
        runID: RunID(),
        nodes: ["dim": .init(status: .succeeded, durationMilliseconds: 402), "busy": .init(status: .running)],
        edges: [:],
        isLive: false
    )

    @Test("The line beside a run's duration label is fitted to the narrower width, value whole, with a tooltip")
    func durationNarrowsTheLine() {
        let measure = Self.measure(218)
        let full = "Kitchen Pendant · Brightness → 40%"
        let devices = Self.names("Kitchen Pendant")
        let plain = CanvasScene(flow: Self.runFlow(), devices: devices, measure: measure)
        #expect(plain.node("dim")?.subtitleLine.text == full)
        #expect(plain.node("dim")?.subtitleLine.isShortened == false)

        let run = CanvasScene(flow: Self.runFlow(), overlay: Self.runOverlay, devices: devices, measure: measure)
        let line = run.node("dim")?.subtitleLine
        let narrow = measure.narrowed(by: CanvasGeometry.durationReserve)
        #expect(line?.text.hasSuffix(" · Brightness → 40%") == true, "\(line?.text ?? "")")
        #expect(line?.text.contains("\u{2026}") == true)
        #expect(line.map { narrow.fits($0.text) } == true, "\(line?.text ?? "") in \(narrow.availableWidth) pt")
        #expect(line?.isShortened == true)
        #expect(line?.toolTip == full)
        #expect(line?.spokenText == full)
        // No duration label, no narrowing: a dimmed node and a running node without a duration yet.
        #expect(run.node("idle")?.subtitleLine.text == full)
        #expect(run.node("busy")?.subtitleLine.text == full)
    }

    @Test("Showing and clearing a run refits the line and restyles only the node with a duration")
    func durationRefits() {
        let measure = Self.measure(218)
        let devices = Self.names("Kitchen Pendant")
        let plain = CanvasScene(flow: Self.runFlow(), devices: devices, measure: measure)
        let run = CanvasScene(flow: Self.runFlow(), overlay: Self.runOverlay, devices: devices, measure: measure)
        #expect(run.node("dim")?.subtitleLine != plain.node("dim")?.subtitleLine)
        #expect(run.node("idle")?.subtitleLine == plain.node("idle")?.subtitleLine)
        #expect(CanvasSceneDiff(from: plain, to: run).updatedNodes.contains("dim"))
        let back = CanvasSceneDiff(from: run, to: plain)
        #expect(back.updatedNodes.contains("dim"))
        #expect(!back.updatedNodes.contains("idle"))
        #expect(back.rebuiltNodes.isEmpty)
    }

    @Test("The measured widths are the node's subtitle frames: 218 pt, 146 pt beside the duration label")
    func widthsShareOneSource() {
        #expect(CanvasSubtitles.lineWidth == CanvasGeometry.subtitleWidth(withDuration: false))
        #expect(CanvasTextMeasure.subtitle.availableWidth == CanvasGeometry.subtitleWidth(withDuration: false))
        #expect(CanvasGeometry.subtitleWidth(withDuration: false) == 218)
        #expect(CanvasGeometry.subtitleWidth(withDuration: true) == 146)
        let narrow = CanvasTextMeasure.subtitle.narrowed(by: CanvasGeometry.durationReserve)
        #expect(narrow.availableWidth == CanvasGeometry.subtitleWidth(withDuration: true))
    }

    // MARK: Cache

    @Test("Subtitle widths are measured once per string, per measure, and order glyphs by width")
    func widthCache() {
        let measure = CanvasTextMeasure.subtitle
        let text = "cache probe \(Self.longName) W"
        #expect(measure.cachedCount == 0)
        let first = measure.width(text)
        #expect(first > 0)
        #expect(measure.cachedCount == 1)
        #expect(measure.width(text) == first)
        #expect(measure.cachedCount == 1)
        #expect(measure.narrowed(by: 10).width(text) == first)
        #expect(measure.cachedCount == 1, "a narrowed measure shares its cache")
        #expect(measure.width("WWWW") > measure.width("iiii"))
        #expect(CanvasTextMeasure.subtitle.cachedCount == 0, "each measure owns its own cache")
    }
}

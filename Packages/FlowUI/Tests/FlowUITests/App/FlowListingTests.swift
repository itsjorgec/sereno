// FlowListingTests — sidebar sort, search, tags, status text; pane limits; health pill (DESIGN §2.2, §10, D-19).

import CoreGraphics
import DeviceKit
import FlowEngine
import FlowServices
import FlowUI
import Foundation
import Testing

@Suite("Flow listing, panes and health")
struct FlowListingTests {
    let t0 = Date(timeIntervalSince1970: 1_790_769_600)

    func flows() -> [Flow] {
        [
            Flow(slug: "b", name: "bravo", tags: ["lights"], updatedAt: t0.addingTimeInterval(10)),
            Flow(slug: "a", name: "Alpha", tags: ["alarm"], updatedAt: t0.addingTimeInterval(30)),
            Flow(slug: "c", name: "Charlie", tags: ["lights", "night"], updatedAt: t0.addingTimeInterval(20)),
        ]
    }

    @Test("sort by name (case-insensitive), updated (newest first) and last run (never-run last)")
    func sorting() {
        let flows = flows()
        let runs: [FlowID: FlowRunSummary] = [
            flows[2].id: FlowRunSummary(dot: .succeeded, at: t0),
            flows[0].id: FlowRunSummary(dot: .failed, at: t0.addingTimeInterval(5)),
            flows[1].id: .never,
        ]
        func names(_ sort: FlowSort) -> [String] {
            FlowListing.visible(flows, search: "", sort: sort, runs: runs).map(\.name)
        }
        #expect(names(.name) == ["Alpha", "bravo", "Charlie"])
        #expect(names(.updated) == ["Alpha", "Charlie", "bravo"])
        #expect(names(.lastRun) == ["bravo", "Charlie", "Alpha"])
    }

    @Test("search matches name, slug and tags case-insensitively; a tag chip filters")
    func searching() {
        let flows = flows()
        #expect(FlowListing.visible(flows, search: " ALP ", sort: .name, runs: [:]).map(\.name) == ["Alpha"])
        #expect(FlowListing.visible(flows, search: "light", sort: .name, runs: [:]).map(\.name) == ["bravo", "Charlie"])
        #expect(FlowListing.visible(flows, search: "", tag: "night", sort: .name, runs: [:]).map(\.name) == ["Charlie"])
        #expect(FlowListing.visible(flows, search: "zzz", sort: .name, runs: [:]).isEmpty)
        #expect(FlowListing.tags(of: flows) == ["alarm", "lights", "night"])
    }

    @Test("row text: Never run, Running…, relative times")
    func statusText() {
        #expect(FlowListing.statusText(nil, now: t0) == "Never run")
        #expect(FlowListing.statusText(FlowRunSummary(dot: .running, at: t0), now: t0) == "Running…")
        #expect(FlowListing.relativeTime(t0.addingTimeInterval(-10), now: t0) == "just now")
        #expect(FlowListing.relativeTime(t0.addingTimeInterval(-600), now: t0) == "10 min ago")
        #expect(FlowListing.relativeTime(t0.addingTimeInterval(-3 * 3600), now: t0) == "3 hr ago")
        #expect(FlowListing.relativeTime(t0.addingTimeInterval(-3 * 86400), now: t0) == "3 d ago")
        #expect(FlowListing.uniqueSlug(for: "Alpha", among: flows()) == "alpha")
        #expect(FlowListing.uniqueSlug(for: "A", among: flows()) == "a_2")
    }

    @Test("pane limits (D-19): clamped drag and nudge, drawer up to 60% of the window, clamped on load")
    func paneLimits() throws {
        #expect(ResizeMath.resized(from: 240, translation: 500, direction: 1, in: PaneLayout.sidebarRange) == 360)
        #expect(ResizeMath.resized(from: 380, translation: 50, direction: -1, in: PaneLayout.inspectorRange) == 330)
        #expect(ResizeMath.nudged(300, by: -1, in: PaneLayout.inspectorRange) == 300)
        #expect(ResizeMath.nudged(300, by: 1, in: PaneLayout.inspectorRange) == 310)
        #expect(PaneLayout.drawerRange(windowHeight: 1000) == 160 ... 600)
        #expect(PaneLayout.drawerRange(windowHeight: 200) == 160 ... 160)
        let suite = "sereno.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(9000.0, forKey: "ui.sidebar.width")
        defaults.set(1.0, forKey: "ui.inspector.width")
        let layout = PaneLayout.load(from: defaults)
        #expect(layout.sidebarWidth == 360)
        #expect(layout.inspectorWidth == 300)
        #expect(layout.drawerHeight == 260)
        #expect(!layout.drawerOpen)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("health pill: connected with a device count, reconnecting, not authorized; the permission sheet trigger")
    func healthPill() {
        func summary(_ status: RuntimeStatus) -> HomeKitHealthSummary {
            HomeKitHealthSummary(status: status)
        }
        var status = RuntimeStatus()
        status.state = .running
        status.deviceCount = 14
        status.backendStates = [DeviceKit.homeKitBackendID: .connected]
        #expect(summary(status).tone == .good && summary(status).label == "Connected · 14 devices")
        status.backendStates = [DeviceKit.homeKitBackendID: .reconnecting]
        #expect(summary(status).tone == .pending && summary(status).label == "Reconnecting…")
        status.backendStates = [DeviceKit.homeKitBackendID: .notAuthorized]
        #expect(summary(status).tone == .bad && summary(status).label == "Not authorized")
        #expect(HomeKitHealthSummary.needsHomeKitPermission(status))
        status.state = .failed("disk")
        #expect(summary(status).tone == .bad)
    }

    @Test("placement: snapped node position from a centre point, cascade stops at a free spot")
    func placement() {
        #expect(FlowPlacement.position(centeredAt: CGPoint(x: 143, y: 31)) == Point(x: 0, y: 0))
        let flow = Flow(slug: "f", name: "F", actions: [Action(slug: "a", type: .delay, name: "A")])
        #expect(FlowPlacement.freePosition(near: Point(x: 0, y: 0), in: flow) == Point(x: 96, y: 96))
        #expect(FlowPlacement.freePosition(near: Point(x: 500, y: 0), in: flow) == Point(x: 500, y: 0))
        #expect(FlowPlacement.bounds(of: flow) == CGRect(x: 0, y: 0, width: 280, height: 56))
    }
}

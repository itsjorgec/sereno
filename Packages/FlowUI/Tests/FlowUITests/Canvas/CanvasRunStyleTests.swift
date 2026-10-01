// CanvasRunStyleTests — how a run overlay maps onto node and edge styles (DESIGN §9, D-23).

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas run styles")
struct CanvasRunStyleTests {
    static let overlay = CanvasRunOverlay(
        runID: RunID(),
        nodes: [
            "ok": .init(status: .succeeded, durationMilliseconds: 402),
            "bad": .init(
                status: .failed,
                durationMilliseconds: 10004,
                error: RunError(code: "http_timeout", message: "timed out")
            ),
            "busy": .init(status: .running),
            "gone": .init(status: .cancelled),
        ],
        edges: [
            Edge(from: "ok", to: "bad"): .error,
            Edge(from: "t", to: "ok"): .onPath,
            Edge(from: "ok", to: "gone"): .aborted,
            Edge(from: "ok", to: "busy"): .live,
        ],
        isLive: true
    )

    @Test("No overlay: normal styling everywhere")
    func none() {
        #expect(CanvasRunStyle.node("x", in: nil) == .normal)
        #expect(CanvasRunStyle.edge(Edge(from: "a", to: "b"), in: nil) == .normal)
    }

    @Test("Nodes absent from the overlay dim to 35%; executed nodes are on the path with badge and duration")
    func nodes() {
        let absent = CanvasRunStyle.node("other", in: Self.overlay)
        #expect(absent.isDimmed && !absent.isOnPath && absent.badge == .never)
        let ok = CanvasRunStyle.node("ok", in: Self.overlay)
        #expect(ok.isOnPath && !ok.isDimmed && ok.badge == .ok && ok.durationText == "402 ms" && ok.tooltip == nil)
        let bad = CanvasRunStyle.node("bad", in: Self.overlay)
        #expect(bad.badge == .error)
        #expect(bad.durationText == "10.0 s")
        #expect(bad.errorMessage == "timed out")
        #expect(bad.tooltip == "http_timeout: timed out")
        let busy = CanvasRunStyle.node("busy", in: Self.overlay)
        #expect(busy.badge == .running && busy.pulses && busy.durationText == nil)
        #expect(CanvasRunStyle.node("gone", in: Self.overlay).badge == .never)
        #expect(CanvasRunStyle.dimmedOpacity == 0.35)
    }

    @Test("Edges: on path accent, error danger, aborted dashed warning, live 6/6 animated")
    func edges() {
        #expect(CanvasRunStyle.edge(Edge(from: "t", to: "ok"), in: Self.overlay).color == .accent)
        #expect(CanvasRunStyle.edge(Edge(from: "ok", to: "bad"), in: Self.overlay).color == .danger)
        let aborted = CanvasRunStyle.edge(Edge(from: "ok", to: "gone"), in: Self.overlay)
        #expect(aborted.color == .warning && aborted.dashPattern == [4, 3] && !aborted.animatesDash)
        let live = CanvasRunStyle.edge(Edge(from: "ok", to: "busy"), in: Self.overlay)
        #expect(live.color == .accent && live.dashPattern == [6, 6] && live.animatesDash)
        #expect(CanvasRunStyle.edge(Edge(from: "x", to: "y"), in: Self.overlay) == .normal)
    }

    @Test("A finished run's live edge stays dashed but does not animate; 12 pt period at 20 pt/s is 0.6 s")
    func liveTiming() {
        var finished = Self.overlay
        finished.isLive = false
        #expect(!CanvasRunStyle.edge(Edge(from: "ok", to: "busy"), in: finished).animatesDash)
        #expect(abs(CanvasRunStyle.liveDashPeriod - 0.6) < 1e-9)
    }

    @Test("Duration labels: ms under a second, one decimal under a minute, then minutes")
    func durations() {
        #expect(CanvasRunStyle.durationText(2) == "2 ms")
        #expect(CanvasRunStyle.durationText(999.4) == "999 ms")
        #expect(CanvasRunStyle.durationText(4210) == "4.2 s")
        #expect(CanvasRunStyle.durationText(600_000) == "10 m")
        #expect(CanvasRunStyle.durationText(184_000) == "3 m 4 s")
        #expect(CanvasRunStyle.durationText(-1) == "")
    }
}

// CanvasHarnessTests — the pure parts of the canvas perf harness (launch parsing, scripted paths, RNG).

import CoreGraphics
import FlowUI
import Foundation
import Testing

@Suite("Canvas harness")
struct CanvasHarnessTests {
    // MARK: PerfCanvasLaunch

    @Test("No arguments yield defaults")
    func defaults() {
        let launch = PerfCanvasLaunch.parse([])
        #expect(launch == PerfCanvasLaunch(renderer: nil, fixture: nil, output: nil, seconds: 5, interactive: false))
        #expect(!launch.isScripted)
    }

    @Test("Every flag is parsed")
    func allFlags() {
        let launch = PerfCanvasLaunch.parse([
            "Sereno", "--perf-canvas", "layers", "--perf-fixture", "/tmp/f.json",
            "--perf-out", "/tmp/o.json", "--perf-seconds", "2.5", "--perf-interactive",
        ])
        #expect(launch.renderer == "layers")
        #expect(launch.fixture == URL(fileURLWithPath: "/tmp/f.json"))
        #expect(launch.output == URL(fileURLWithPath: "/tmp/o.json"))
        #expect(launch.seconds == 2.5)
        #expect(launch.interactive)
        #expect(!launch.isScripted)
    }

    @Test("A renderer without --perf-interactive is scripted")
    func scripted() {
        #expect(PerfCanvasLaunch.parse(["--perf-canvas", "drawn"]).isScripted)
    }

    @Test("SERENO_PERF_FIXTURE is the fallback, the flag wins")
    func environmentFallback() {
        let env = [PerfCanvasLaunch.fixtureEnvironmentKey: "/env/f.json"]
        #expect(PerfCanvasLaunch.parse([], environment: env).fixture == URL(fileURLWithPath: "/env/f.json"))
        let flagged = PerfCanvasLaunch.parse(["--perf-fixture", "/flag/f.json"], environment: env)
        #expect(flagged.fixture == URL(fileURLWithPath: "/flag/f.json"))
        #expect(PerfCanvasLaunch.parse([], environment: [PerfCanvasLaunch.fixtureEnvironmentKey: ""]).fixture == nil)
    }

    @Test("Junk input never crashes and falls back to defaults")
    func junk() {
        #expect(PerfCanvasLaunch.parse(["--perf-canvas"]).renderer == nil)
        #expect(PerfCanvasLaunch.parse(["--perf-canvas", "--perf-interactive"]).renderer == nil)
        #expect(PerfCanvasLaunch.parse(["--perf-canvas", "--perf-interactive"]).interactive)
        #expect(PerfCanvasLaunch.parse(["--perf-seconds", "abc"]).seconds == 5)
        #expect(PerfCanvasLaunch.parse(["--perf-seconds", "-3"]).seconds == 5)
        #expect(PerfCanvasLaunch.parse(["--perf-seconds", "nan"]).seconds == 5)
        #expect(PerfCanvasLaunch.parse(["--perf-bogus", "x", "--perf-canvas", "layers"]).renderer == "layers")
        #expect(PerfCanvasLaunch.parse(["", "-x", "--", "--perf-out"]).output == nil)
    }

    // MARK: Scripted paths

    @Test("Pan circle starts at the origin and closes after one period")
    func panCircle() {
        let start = CanvasPerfScript.panOffset(at: 0)
        #expect(abs(start.x) < 1e-9 && abs(start.y) < 1e-9)
        let end = CanvasPerfScript.panOffset(at: CanvasPerfScript.panPeriod)
        #expect(abs(end.x) < 1e-6 && abs(end.y) < 1e-6)
        let half = CanvasPerfScript.panOffset(at: CanvasPerfScript.panPeriod / 2)
        #expect(abs(half.x + 2 * CanvasPerfScript.panRadius) < 1e-6)
    }

    @Test("Zoom factor starts at 1 and stays within 0.25...2.0")
    func zoomCurve() {
        #expect(abs(CanvasPerfScript.zoomFactor(at: 0) - 1) < 1e-9)
        let samples = stride(from: 0.0, through: 4.0, by: 0.01).map { CanvasPerfScript.zoomFactor(at: $0) }
        #expect(samples.min().map { abs($0 - 0.25) < 1e-3 } == true)
        #expect(samples.max().map { abs($0 - 2.0) < 1e-3 } == true)
        #expect(abs(CanvasPerfScript.zoomFactor(at: 4) - 1) < 1e-9)
    }

    @Test("Drag circle has the configured radius")
    func dragCircle() {
        let quarter = CanvasPerfScript.dragOffset(at: CanvasPerfScript.dragPeriod / 4)
        #expect(abs(quarter.x + CanvasPerfScript.dragRadius) < 1e-6)
        #expect(abs(quarter.y - CanvasPerfScript.dragRadius) < 1e-6)
    }

    // MARK: SplitMix64

    @Test("SplitMix64 is deterministic and matches the reference vector")
    func splitMix() {
        var first = SplitMix64(seed: 1_234_567)
        var second = SplitMix64(seed: 1_234_567)
        #expect((0 ..< 100).map { _ in first.next() } == (0 ..< 100).map { _ in second.next() })
        // Reference outputs for seed 0 (Vigna's splitmix64.c).
        var reference = SplitMix64(seed: 0)
        #expect(reference.next() == 0xE220_A839_7B1D_CDAF)
        #expect(reference.next() == 0x6E78_9E6A_A1B9_65F4)
        var one = SplitMix64(seed: 1)
        var seven = SplitMix64(seed: 7)
        #expect(one.next() != seven.next())
    }
}

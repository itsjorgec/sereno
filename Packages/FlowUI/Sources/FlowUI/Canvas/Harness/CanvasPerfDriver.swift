// CanvasPerfDriver — the scripted PRD §11.11 benchmark for one renderer, run inside a `CanvasHarnessView`
// that is on screen, writing a `CanvasPerfReport` JSON and exiting the process.
//
// FIRST PAINT, defined exactly (ADR 0015, PRD §11.11 "first paint of a 100-node Flow", i.e. opening a Flow
// in an already-running app, not window or compositor start-up):
//   warm-up: before any measurement the empty container is presented in the window and two `CADisplayLink`
//   callbacks are awaited;
//   then t0 = ContinuousClock.now, immediately before `CanvasRenderers.make(identifier:scene:)`;
//   then add the renderer's view to the container, set `viewport = .fitting(scene.bounds, in: bounds.size)`,
//   `container.layoutIfNeeded()`, `CATransaction.flush()`; the first `CADisplayLink` callback that fires
//   after the flush marks the frame on screen, and `firstPaint = now - t0` (milliseconds) is taken in that
//   callback. Measured for the first 100 nodes of the fixture (torn down afterwards), then for the full
//   scene, whose renderer instance is kept for every later phase.
//
// Frame durations are deltas between consecutive `CADisplayLink.timestamp`s (the first tick is skipped).

#if canImport(UIKit)
    import Darwin
    import FlowEngine
    import Foundation
    import QuartzCore
    import UIKit

    public enum CanvasPerfError: Error, CustomStringConvertible {
        case unknownRenderer(String)
        case missingFixture
        case missingOutput
        case viewNotOnScreen

        public var description: String {
            switch self {
            case let .unknownRenderer(id): "unknown renderer '\(id)'"
            case .missingFixture: "no fixture (--perf-fixture or SERENO_PERF_FIXTURE)"
            case .missingOutput: "no output path (--perf-out)"
            case .viewNotOnScreen: "harness view never got a window and a size"
            }
        }
    }

    @MainActor
    public final class CanvasPerfDriver {
        private let container: CanvasHarnessView
        private let rendererID: String
        private let fixture: URL
        private let output: URL
        private let seconds: Double
        private var started = false

        public init(container: CanvasHarnessView, rendererID: String, fixture: URL, output: URL, seconds: Double) {
            self.container = container
            self.rendererID = rendererID
            self.fixture = fixture
            self.output = output
            self.seconds = seconds
            container.showsOverlay = false
        }

        public convenience init(container: CanvasHarnessView, launch: PerfCanvasLaunch) throws {
            guard let id = launch.renderer else { throw CanvasPerfError.unknownRenderer("") }
            guard let fixture = launch.fixture else { throw CanvasPerfError.missingFixture }
            guard let output = launch.output else { throw CanvasPerfError.missingOutput }
            self.init(container: container, rendererID: id, fixture: fixture, output: output, seconds: launch.seconds)
        }

        /// Runs the benchmark once, then exits the process (0 on success, 2 on any failure).
        public func startAndExit() {
            guard !started else { return }
            started = true
            Task { @MainActor in
                do {
                    let report = try await run()
                    try write(report)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("perf-canvas: error: \(error)\n".utf8))
                    exit(2)
                }
            }
        }

        // MARK: Benchmark

        public func run() async throws -> CanvasPerfReport {
            try await waitForWindow()
            _ = await nextFrame()
            _ = await nextFrame()
            let memoryBefore = Self.residentMemoryMB()
            let scene = try CanvasScene.load(from: fixture)
            let first100 = try await measureFirstPaint(of: scene.prefix(nodeCount: 100), keep: false)
            let (first500, kept) = try await measureFirstPaint(of: scene, keep: true)
            guard let renderer = kept else { throw CanvasPerfError.unknownRenderer(rendererID) }
            let memoryDelta = Self.residentMemoryMB() - memoryBefore

            let fit = CanvasViewport.fitting(scene.bounds, in: container.bounds.size)
            let pan = await runPan(renderer, start: fit)
            let zoom = await runZoom(renderer, start: fit)
            renderer.viewport = fit
            let drag = await runDrag(renderer)
            renderer.viewport = fit
            let hit = runHitTests(renderer)

            let machine = machineInfo()
            var notes = ["First paint excludes window warm-up (two display-link frames with the empty container)."]
            if machine.displayMaxFPS == 0 {
                notes.append("Window has no screen: display maximumFramesPerSecond unknown.")
            } else if machine.displayMaxFPS < 120 {
                notes.append("Display maximumFramesPerSecond is \(machine.displayMaxFPS): 120 Hz cannot be met.")
            }
            return CanvasPerfReport(
                renderer: rendererID,
                recordedAt: Date(),
                machine: machine,
                fixture: fixture.lastPathComponent,
                nodeCount: scene.nodes.count,
                edgeCount: scene.edges.count,
                firstPaint100: first100.0,
                firstPaint500: first500,
                pan: pan,
                zoom: zoom,
                nodeDrag: drag,
                hitTest: hit,
                residentMemoryDeltaMB: memoryDelta,
                notes: notes
            )
        }

        private func write(_ report: CanvasPerfReport) throws {
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try CanvasPerfReport.encoder.encode(report).write(to: output)
            let verdict = report.verdict
            func mark(_ pass: Bool) -> String {
                pass ? "PASS" : "FAIL"
            }
            print("perf-canvas: wrote \(output.path)")
            print(
                "perf-canvas: \(report.renderer): first paint 100 \(mark(verdict.firstPaint100Under100ms)) "
                    + "(\(Self.ms(report.firstPaint100.milliseconds)) ms), "
                    + "pan \(mark(verdict.pan120Hz)) (p99 \(Self.ms(report.pan.p99Ms)) ms), "
                    + "zoom \(mark(verdict.zoom120Hz)) (p99 \(Self.ms(report.zoom.p99Ms)) ms), "
                    + "hit-test \(mark(verdict.hitTestUnder1ms)) (p99 \(Self.ms(report.hitTest.p99Ms)) ms)"
            )
        }

        private static func ms(_ value: Double) -> String {
            String(format: "%.2f", value)
        }

        // MARK: First paint

        private func measureFirstPaint(
            of scene: CanvasScene,
            keep: Bool
        ) async throws -> (FirstPaint, (any CanvasRenderer)?) {
            let start = ContinuousClock.now
            guard let renderer = CanvasRenderers.make(identifier: rendererID, scene: scene) else {
                throw CanvasPerfError.unknownRenderer(rendererID)
            }
            container.install(renderer)
            renderer.viewport = .fitting(scene.bounds, in: container.bounds.size)
            container.layoutIfNeeded()
            CATransaction.flush()
            _ = await nextFrame()
            let elapsed = ContinuousClock.now - start
            let paint = FirstPaint(
                nodeCount: scene.nodes.count,
                edgeCount: scene.edges.count,
                milliseconds: Self.milliseconds(elapsed)
            )
            if keep {
                return (paint, renderer)
            }
            container.uninstall()
            _ = await nextFrame()
            return (paint, nil)
        }

        private static func milliseconds(_ duration: Duration) -> Double {
            let parts = duration.components
            return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        }

        // MARK: Interaction phases

        private func runPan(_ renderer: any CanvasRenderer, start: CanvasViewport) async -> FrameStats {
            var previous = CGPoint.zero
            return await runPhase(seconds: seconds) { elapsed in
                let target = CanvasPerfScript.panOffset(at: elapsed)
                let delta = CGPoint(x: target.x - previous.x, y: target.y - previous.y)
                previous = target
                renderer.viewport = renderer.viewport.panned(by: delta)
            } reset: {
                renderer.viewport = start
            }
        }

        private func runZoom(_ renderer: any CanvasRenderer, start: CanvasViewport) async -> FrameStats {
            let centre = CGPoint(x: container.bounds.midX, y: container.bounds.midY)
            return await runPhase(seconds: seconds) { elapsed in
                renderer.viewport = start.zoomed(by: CanvasPerfScript.zoomFactor(at: elapsed), around: centre)
            } reset: {
                renderer.viewport = start
            }
        }

        private func runDrag(_ renderer: any CanvasRenderer) async -> FrameStats {
            let scene = renderer.scene
            let centre = CGPoint(x: scene.bounds.midX, y: scene.bounds.midY)
            let nearest = scene.nodes.min { lhs, rhs in
                Self.distance(lhs.frame, centre) < Self.distance(rhs.frame, centre)
            }
            guard let node = nearest else { return FrameStats(frameDurationsMs: []) }
            let origin = node.frame.origin
            return await runPhase(seconds: 2) { elapsed in
                let offset = CanvasPerfScript.dragOffset(at: elapsed)
                renderer.moveNode(node.slug, to: CGPoint(x: origin.x + offset.x, y: origin.y + offset.y))
            } reset: {
                renderer.moveNode(node.slug, to: origin)
            }
        }

        private static func distance(_ rect: CGRect, _ point: CGPoint) -> CGFloat {
            hypot(rect.midX - point.x, rect.midY - point.y)
        }

        /// One display-link driven phase: `tick(elapsedSeconds)` per frame for `seconds`.
        private func runPhase(
            seconds: Double,
            tick: @escaping @MainActor (Double) -> Void,
            reset: @MainActor () -> Void
        ) async -> FrameStats {
            reset()
            _ = await nextFrame()
            let durations = await withCheckedContinuation { (continuation: CheckedContinuation<[Double], Never>) in
                let state = PhaseState()
                let ticker = DisplayTicker()
                state.ticker = ticker
                ticker.start(preferred: true) { link in
                    if let last = state.lastTimestamp {
                        state.durationsMs.append((link.timestamp - last) * 1000)
                    } else {
                        state.firstTimestamp = link.timestamp
                    }
                    state.lastTimestamp = link.timestamp
                    let elapsed = link.timestamp - state.firstTimestamp
                    tick(elapsed)
                    if elapsed >= seconds {
                        state.ticker?.stop()
                        state.ticker = nil
                        continuation.resume(returning: state.durationsMs)
                    }
                }
            }
            return FrameStats(frameDurationsMs: durations)
        }

        private func runHitTests(_ renderer: any CanvasRenderer) -> LatencyStats {
            var generator = SplitMix64(seed: 0x5E4E4F)
            let bounds = container.bounds
            var samples: [Double] = []
            samples.reserveCapacity(10000)
            var tally = (node: 0, edge: 0, port: 0, miss: 0)
            let clock = ContinuousClock()
            for _ in 0 ..< 10000 {
                let point = CGPoint(
                    x: CGFloat.random(in: 0 ..< bounds.width, using: &generator),
                    y: CGFloat.random(in: 0 ..< bounds.height, using: &generator)
                )
                var hit = CanvasHit.none
                let elapsed = clock.measure { hit = renderer.hitTest(point) }
                samples.append(Self.milliseconds(elapsed))
                switch hit {
                case .node: tally.node += 1
                case .edge: tally.edge += 1
                case .inputPort, .outputPort: tally.port += 1
                case .none: tally.miss += 1
                }
            }
            return LatencyStats(
                samplesMs: samples, nodeHits: tally.node, edgeHits: tally.edge, portHits: tally.port,
                misses: tally.miss
            )
        }

        // MARK: Helpers

        private func nextFrame() async -> CFTimeInterval {
            await withCheckedContinuation { (continuation: CheckedContinuation<CFTimeInterval, Never>) in
                let ticker = DisplayTicker()
                ticker.start(preferred: false) { link in
                    ticker.stop()
                    continuation.resume(returning: link.timestamp)
                }
            }
        }

        private func waitForWindow() async throws {
            for _ in 0 ..< 300 {
                if container.window != nil, container.bounds.width > 0, container.bounds.height > 0 {
                    return
                }
                _ = await nextFrame()
            }
            throw CanvasPerfError.viewNotOnScreen
        }

        private func machineInfo() -> MachineInfo {
            let screen = container.window?.windowScene?.screen
            #if DEBUG
                let configuration = "Debug"
            #else
                let configuration = "Release"
            #endif
            return MachineInfo(
                model: Self.sysctlString("hw.model"),
                chip: Self.sysctlString("machdep.cpu.brand_string"),
                memoryGB: Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824,
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                displayMaxFPS: screen?.maximumFramesPerSecond ?? 0,
                displayScale: Double(screen?.scale ?? container.traitCollection.displayScale),
                buildConfiguration: configuration
            )
        }

        private static func sysctlString(_ name: String) -> String {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "unknown" }
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(bytes: bytes, encoding: .utf8) ?? "unknown"
        }

        /// Resident set size of this process in MB (`mach_task_basic_info`).
        static func residentMemoryMB() -> Double {
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                }
            }
            return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
        }
    }

    /// Mutable state of one phase, owned by the main actor.
    @MainActor
    private final class PhaseState {
        var ticker: DisplayTicker?
        var durationsMs: [Double] = []
        var firstTimestamp: CFTimeInterval = 0
        var lastTimestamp: CFTimeInterval?
    }

    /// A `CADisplayLink` whose callbacks are delivered to a main-actor closure.
    @MainActor
    private final class DisplayTicker: NSObject {
        private var link: CADisplayLink?
        private var handler: (@MainActor (CADisplayLink) -> Void)?

        func start(preferred: Bool, _ handler: @escaping @MainActor (CADisplayLink) -> Void) {
            self.handler = handler
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            if preferred {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
            handler = nil
        }

        @objc private func step(_ link: CADisplayLink) {
            handler?(link)
        }
    }
#endif

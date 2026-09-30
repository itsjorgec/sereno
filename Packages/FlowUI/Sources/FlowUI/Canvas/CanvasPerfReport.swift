// CanvasPerfReport — what one prototype run against the perf fixture records (PRD §11.11, ADR 0015).
//
// Pure Foundation so the statistics are unit-tested by `swift test`; the harness (Catalyst only) fills a
// report per renderer and `scripts/perf-canvas.sh` writes it under docs/research/canvas-perf/.

import Foundation

/// The PRD §11.11 targets, in the units the report uses.
public enum CanvasPerfTargets {
    /// 120 Hz: a frame has 8.333 ms.
    public static let frameBudgetMs: Double = 1000 / 120
    /// A frame that misses the 120 Hz budget but makes 60 Hz.
    public static let frameBudget60Ms: Double = 1000 / 60
    /// Display-link timestamps are vsync-quantised, so a steady 120 Hz stream measures 8.33 ms ± jitter and a
    /// missed vsync measures ≈ 16.7 ms. A frame counts as over a budget when it exceeds 1.5× that budget
    /// (12.5 ms at 120 Hz, 25 ms at 60 Hz) — halfway to the next vsync, so jitter never counts and a real miss
    /// always does.
    public static let overBudgetFactor: Double = 1.5
    /// "hit-testing < 1 ms" — judged on p99.
    public static let hitTestP99Ms: Double = 1
    /// "first paint of a 100-node Flow < 100 ms".
    public static let firstPaint100Ms: Double = 100
    /// A pan or zoom counts as 120 Hz-smooth when at most this share of frames misses the 8.33 ms budget.
    public static let maxDroppedFrameShare: Double = 0.01
}

/// Distribution of per-frame durations during one scripted interaction.
public struct FrameStats: Codable, Sendable, Hashable {
    public var frames: Int
    public var durationSeconds: Double
    public var meanMs: Double
    public var p50Ms: Double
    public var p95Ms: Double
    public var p99Ms: Double
    public var maxMs: Double
    /// Frames that missed a 120 Hz vsync (longer than 1.5 × 8.33 ms).
    public var framesOverBudget: Int
    /// Frames that missed a 60 Hz vsync (longer than 1.5 × 16.67 ms).
    public var framesOver60Budget: Int
    public var achievedFPS: Double

    public init(frameDurationsMs: [Double]) {
        let sorted = frameDurationsMs.sorted()
        frames = sorted.count
        durationSeconds = sorted.reduce(0, +) / 1000
        meanMs = frames == 0 ? 0 : sorted.reduce(0, +) / Double(frames)
        p50Ms = FrameStats.percentile(sorted, 0.50)
        p95Ms = FrameStats.percentile(sorted, 0.95)
        p99Ms = FrameStats.percentile(sorted, 0.99)
        maxMs = sorted.last ?? 0
        let factor = CanvasPerfTargets.overBudgetFactor
        framesOverBudget = sorted.filter { $0 > CanvasPerfTargets.frameBudgetMs * factor }.count
        framesOver60Budget = sorted.filter { $0 > CanvasPerfTargets.frameBudget60Ms * factor }.count
        achievedFPS = durationSeconds == 0 ? 0 : Double(frames) / durationSeconds
    }

    /// Share of frames that missed the 120 Hz budget.
    public var droppedFrameShare: Double {
        frames == 0 ? 0 : Double(framesOverBudget) / Double(frames)
    }

    public var meetsTarget: Bool {
        frames > 0 && droppedFrameShare <= CanvasPerfTargets.maxDroppedFrameShare
    }

    /// Nearest-rank percentile over an ascending sample.
    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let rank = Int((fraction * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }
}

/// Distribution of hit-test latencies over random view points.
public struct LatencyStats: Codable, Sendable, Hashable {
    public var samples: Int
    public var meanMs: Double
    public var p50Ms: Double
    public var p95Ms: Double
    public var p99Ms: Double
    public var maxMs: Double
    public var nodeHits: Int
    public var edgeHits: Int
    public var portHits: Int
    public var misses: Int

    public init(samplesMs: [Double], nodeHits: Int, edgeHits: Int, portHits: Int, misses: Int) {
        let sorted = samplesMs.sorted()
        samples = sorted.count
        meanMs = samples == 0 ? 0 : sorted.reduce(0, +) / Double(samples)
        p50Ms = FrameStats.percentile(sorted, 0.50)
        p95Ms = FrameStats.percentile(sorted, 0.95)
        p99Ms = FrameStats.percentile(sorted, 0.99)
        maxMs = sorted.last ?? 0
        self.nodeHits = nodeHits
        self.edgeHits = edgeHits
        self.portHits = portHits
        self.misses = misses
    }

    public var meetsTarget: Bool {
        samples > 0 && p99Ms < CanvasPerfTargets.hitTestP99Ms
    }
}

/// Time from handing the scene to the renderer until its first frame is on screen.
public struct FirstPaint: Codable, Sendable, Hashable {
    public var nodeCount: Int
    public var edgeCount: Int
    public var milliseconds: Double

    public init(nodeCount: Int, edgeCount: Int, milliseconds: Double) {
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.milliseconds = milliseconds
    }
}

/// The machine a report was recorded on — every number is meaningless without it.
public struct MachineInfo: Codable, Sendable, Hashable {
    public var model: String
    public var chip: String
    public var memoryGB: Double
    public var osVersion: String
    public var displayMaxFPS: Int
    public var displayScale: Double
    public var buildConfiguration: String

    public init(
        model: String,
        chip: String,
        memoryGB: Double,
        osVersion: String,
        displayMaxFPS: Int,
        displayScale: Double,
        buildConfiguration: String
    ) {
        self.model = model
        self.chip = chip
        self.memoryGB = memoryGB
        self.osVersion = osVersion
        self.displayMaxFPS = displayMaxFPS
        self.displayScale = displayScale
        self.buildConfiguration = buildConfiguration
    }
}

/// One complete run of the harness against one renderer.
public struct CanvasPerfReport: Codable, Sendable, Hashable {
    public var renderer: String
    public var recordedAt: Date
    public var machine: MachineInfo
    public var fixture: String
    public var nodeCount: Int
    public var edgeCount: Int
    public var firstPaint100: FirstPaint
    public var firstPaint500: FirstPaint
    public var pan: FrameStats
    public var zoom: FrameStats
    public var nodeDrag: FrameStats
    public var hitTest: LatencyStats
    /// Resident memory after the 500-node scene is on screen, minus resident memory before it was created.
    public var residentMemoryDeltaMB: Double
    public var notes: [String]

    public init(
        renderer: String,
        recordedAt: Date,
        machine: MachineInfo,
        fixture: String,
        nodeCount: Int,
        edgeCount: Int,
        firstPaint100: FirstPaint,
        firstPaint500: FirstPaint,
        pan: FrameStats,
        zoom: FrameStats,
        nodeDrag: FrameStats,
        hitTest: LatencyStats,
        residentMemoryDeltaMB: Double,
        notes: [String] = []
    ) {
        self.renderer = renderer
        self.recordedAt = recordedAt
        self.machine = machine
        self.fixture = fixture
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.firstPaint100 = firstPaint100
        self.firstPaint500 = firstPaint500
        self.pan = pan
        self.zoom = zoom
        self.nodeDrag = nodeDrag
        self.hitTest = hitTest
        self.residentMemoryDeltaMB = residentMemoryDeltaMB
        self.notes = notes
    }

    /// The PRD §11.11 verdict per target.
    public var verdict: Verdict {
        Verdict(
            pan120Hz: pan.meetsTarget,
            zoom120Hz: zoom.meetsTarget,
            hitTestUnder1ms: hitTest.meetsTarget,
            firstPaint100Under100ms: firstPaint100.milliseconds < CanvasPerfTargets.firstPaint100Ms
        )
    }

    public struct Verdict: Codable, Sendable, Hashable {
        public var pan120Hz: Bool
        public var zoom120Hz: Bool
        public var hitTestUnder1ms: Bool
        public var firstPaint100Under100ms: Bool

        public var meetsAll: Bool {
            pan120Hz && zoom120Hz && hitTestUnder1ms && firstPaint100Under100ms
        }
    }

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

// CanvasPerfScript — the deterministic motion the perf driver plays back (PRD §11.11), as pure functions so
// the paths are unit-tested and both renderers see identical input.

import CoreGraphics

public enum CanvasPerfScript {
    public static let panRadius: CGFloat = 300
    public static let panPeriod: Double = 4
    public static let zoomMinScale: CGFloat = 0.25
    public static let zoomMaxScale: CGFloat = 2.0
    public static let zoomPeriod: Double = 4
    public static let dragRadius: CGFloat = 120
    public static let dragPeriod: Double = 2

    /// Cumulative pan offset at `time`: a circle through the origin (so the path starts from fit).
    public static func panOffset(at time: Double) -> CGPoint {
        let angle = 2 * Double.pi * time / panPeriod
        return CGPoint(x: panRadius * (cos(angle) - 1), y: panRadius * sin(angle))
    }

    /// Scale factor relative to the zoom phase's start viewport: sinusoidal between 0.25 and 2.0, starting
    /// at 1.0.
    public static func zoomFactor(at time: Double) -> CGFloat {
        let mid = (zoomMinScale + zoomMaxScale) / 2
        let amplitude = (zoomMaxScale - zoomMinScale) / 2
        let angle = 2 * Double.pi * time / zoomPeriod
        let phase = asin(Double((1 - mid) / amplitude))
        return mid + amplitude * CGFloat(sin(angle + phase))
    }

    /// Offset of the dragged node from its starting origin at `time`: a circle through the origin.
    public static func dragOffset(at time: Double) -> CGPoint {
        let angle = 2 * Double.pi * time / dragPeriod
        return CGPoint(x: dragRadius * (cos(angle) - 1), y: dragRadius * sin(angle))
    }
}

/// SplitMix64 — tiny seeded generator so hit-test points are identical across runs and renderers.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

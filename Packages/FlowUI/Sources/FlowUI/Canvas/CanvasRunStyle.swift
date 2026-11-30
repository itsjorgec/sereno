// CanvasRunStyle — how a `CanvasRunOverlay` restyles nodes and edges (DESIGN §3, §4, §9; D-23). Pure, so the
// mapping is tested on macOS; the layer tree applies the result.

import FlowEngine
import Foundation

/// A node's look under a run overlay.
public struct CanvasNodeRunStyle: Sendable, Hashable {
    /// Executed nodes get the `accentSoft` ring; the rest dim to 35% (D-23).
    public var isOnPath: Bool
    public var isDimmed: Bool
    /// Badge from the execution status (DESIGN §3); `running` pulses 1 s.
    public var badge: CanvasBadge
    /// The small duration label next to the badge (DESIGN §9), e.g. "402 ms", "10.0 s", "10 m".
    public var durationText: String?
    /// The error message, shown first in the footer in `danger` (DESIGN §9).
    public var errorMessage: String?
    /// The badge tooltip, `code: message` (DESIGN §9).
    public var tooltip: String?
    /// An Approval step's footer words (D-142): drawn first in the footer, in `accent` while the step waits.
    public var note: String?

    /// The style with no overlay: nothing dimmed, badge `never`.
    public static let normal = CanvasNodeRunStyle(
        isOnPath: false, isDimmed: false, badge: .never, durationText: nil, errorMessage: nil, tooltip: nil
    )

    public var pulses: Bool {
        badge == .running
    }
}

/// An edge's look under a run overlay (DESIGN §4, D-23).
public struct CanvasEdgeRunStyle: Sendable, Hashable {
    public enum Color: Sendable, Hashable {
        case normal, accent, danger, warning
    }

    public var color: Color
    /// Aborted edges are dashed (4/3), live edges 6/6.
    public var dashPattern: [Double]?
    /// The live edge's dash moves at 20 pt/s (`lineDashPhase` animation).
    public var animatesDash: Bool

    public static let normal = CanvasEdgeRunStyle(color: .normal, dashPattern: nil, animatesDash: false)
}

public enum CanvasRunStyle {
    /// 20 pt/s dash speed of the live edge (DESIGN §4).
    public static let liveDashSpeed: Double = 20
    public static let liveDashPattern: [Double] = [6, 6]
    public static let abortedDashPattern: [Double] = [4, 3]
    /// D-23 dim opacity.
    public static let dimmedOpacity: Float = 0.35

    public static func node(_ slug: Slug, in overlay: CanvasRunOverlay?) -> CanvasNodeRunStyle {
        guard let overlay else { return .normal }
        guard let run = overlay.nodes[slug] else {
            return CanvasNodeRunStyle(
                isOnPath: false, isDimmed: true, badge: .never, durationText: nil, errorMessage: nil, tooltip: nil
            )
        }
        let badge: CanvasBadge = switch run.status {
        case .running: .running
        case .waiting: .waiting
        case .succeeded: .ok
        case .failed: .error
        case .cancelled: .never
        }
        return CanvasNodeRunStyle(
            isOnPath: true,
            isDimmed: false,
            badge: badge,
            durationText: run.durationMilliseconds.map(durationText),
            errorMessage: run.error?.message,
            tooltip: run.error.map { "\($0.code): \($0.message)" },
            note: run.note
        )
    }

    public static func edge(_ edge: Edge, in overlay: CanvasRunOverlay?) -> CanvasEdgeRunStyle {
        guard let state = overlay?.edges[edge] else { return .normal }
        switch state {
        case .onPath: return CanvasEdgeRunStyle(color: .accent, dashPattern: nil, animatesDash: false)
        case .error: return CanvasEdgeRunStyle(color: .danger, dashPattern: nil, animatesDash: false)
        case .aborted: return CanvasEdgeRunStyle(color: .warning, dashPattern: abortedDashPattern, animatesDash: false)
        case .live:
            let animates = overlay?.isLive ?? false
            return CanvasEdgeRunStyle(color: .accent, dashPattern: liveDashPattern, animatesDash: animates)
        }
    }

    /// `lineDashPhase` animation: one full 12 pt pattern period at 20 pt/s.
    public static var liveDashPeriod: Double {
        liveDashPattern.reduce(0, +) / liveDashSpeed
    }

    /// "402 ms", "4.2 s", "10 m 0 s" style labels (DESIGN §9 "duration in a small label").
    public static func durationText(_ milliseconds: Double) -> String {
        guard milliseconds.isFinite, milliseconds >= 0 else { return "" }
        if milliseconds < 1000 {
            return "\(Int(milliseconds.rounded())) ms"
        }
        let seconds = milliseconds / 1000
        if seconds < 60 {
            return String(format: "%.1f s", seconds)
        }
        let minutes = Int(seconds) / 60
        let rest = Int(seconds) % 60
        return rest == 0 ? "\(minutes) m" : "\(minutes) m \(rest) s"
    }
}

// Point — a canvas coordinate (PRD §10, DESIGN §5).
//
// FlowEngine is UI-free, so it carries its own point type rather than depending on CoreGraphics.

/// A position on the canvas in points, as stored in the export format (PRD §10 `position`).
public struct Point: Sendable, Hashable, Codable {
    /// Horizontal canvas coordinate in points.
    public var x: Double
    /// Vertical canvas coordinate in points.
    public var y: Double

    /// Creates a canvas position.
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// The canvas origin.
    public static let zero = Point(x: 0, y: 0)

    /// The point moved by `dx` and `dy` — used by duplicate (⌘D, 24 pt) and nudge (DESIGN §5).
    public func offset(dx: Double, dy: Double) -> Point {
        Point(x: x + dx, y: y + dy)
    }
}

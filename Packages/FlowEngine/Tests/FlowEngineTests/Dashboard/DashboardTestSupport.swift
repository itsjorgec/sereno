import FlowEngine
import Foundation

/// A deterministic panel id: `00000000-0000-0000-0000-0000000000NN`.
func panelID(_ number: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
}

/// A table panel with id `number` at the given frame.
func gridPanel(_ number: UInt8, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Panel {
    Panel(
        id: panelID(number),
        title: "P\(number)",
        frame: GridFrame(x: x, y: y, width: width, height: height),
        visualization: .table,
        sql: "SELECT 1"
    )
}

extension [Panel] {
    /// The frames in array order.
    var frames: [GridFrame] {
        map(\.frame)
    }

    /// The frame of panel `number`.
    func frame(_ number: UInt8) -> GridFrame? {
        first { $0.id == panelID(number) }?.frame
    }
}

/// Shorthand for a frame.
func frame(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> GridFrame {
    GridFrame(x: x, y: y, width: width, height: height)
}

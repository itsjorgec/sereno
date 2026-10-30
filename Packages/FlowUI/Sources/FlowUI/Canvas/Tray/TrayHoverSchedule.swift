// TrayHoverSchedule — when the tray's hover card shows and hides (D-52, amended by D-53): entering a tile
// shows the card at once, moving to another tile switches it at once, and leaving the rail, a click, a drag
// start or ⎋ hides it. Pure: the host draws the card from the commands; there is no timer.

import CoreGraphics
import FlowEngine

struct TrayHoverSchedule: Sendable, Equatable {
    /// What the tray (and the host's ⎋) reports. `frame` is the tile's frame in the host's coordinates.
    enum Event: Sendable, Equatable {
        /// The pointer came onto the rail over a tile.
        case entered(ActionType, CGRect)
        /// The pointer moved, still on the rail, onto another tile.
        case moved(ActionType, CGRect)
        /// The pointer left the rail.
        case exited
        case clicked
        case dragStarted
        case escape
    }

    /// What the host does in reply.
    enum Command: Sendable, Equatable {
        /// Show (or switch) the card for the type, beside `frame`.
        case show(ActionType, CGRect)
        case hide
    }

    enum Phase: Sendable, Equatable {
        case idle
        case showing(ActionType, CGRect)
    }

    private(set) var phase: Phase = .idle

    mutating func handle(_ event: Event) -> [Command] {
        switch (phase, event) {
        case let (.idle, .entered(type, frame)), let (.idle, .moved(type, frame)):
            phase = .showing(type, frame)
            return [.show(type, frame)]
        case let (.showing(current, currentFrame), .entered(type, frame)),
             let (.showing(current, currentFrame), .moved(type, frame)):
            guard current != type || currentFrame != frame else { return [] }
            phase = .showing(type, frame)
            return [.show(type, frame)]
        case (.showing, .exited), (.showing, .clicked), (.showing, .dragStarted), (.showing, .escape):
            phase = .idle
            return [.hide]
        case (.idle, _):
            return []
        }
    }
}

// TrayHoverSchedule — when the tray's hover card shows and hides (D-52): entering a tile arms a 250 ms timer,
// the timer shows the card, moving to another tile while it shows switches it at once, and leaving the rail,
// a click, a drag start or ⎋ hides it. Pure: the host runs the timer and draws the card from the commands.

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
        /// The delay the host armed after `.schedule` ran out.
        case timerFired
    }

    /// What the host does in reply, in order.
    enum Command: Sendable, Equatable {
        /// Arm the one-shot timer; it reports `.timerFired`.
        case schedule(delay: Duration)
        /// Show (or switch) the card for the type, beside `frame`.
        case show(ActionType, CGRect)
        case hide
        case cancelTimer
    }

    enum Phase: Sendable, Equatable {
        case idle
        /// The timer runs; the card will show for this tile.
        case pending(ActionType, CGRect)
        case showing(ActionType, CGRect)
    }

    /// D-52's hover delay.
    static let delay: Duration = .milliseconds(250)

    private(set) var phase: Phase = .idle

    mutating func handle(_ event: Event) -> [Command] {
        switch (phase, event) {
        case let (.idle, .entered(type, frame)), let (.idle, .moved(type, frame)):
            phase = .pending(type, frame)
            return [.schedule(delay: Self.delay)]
        case let (.pending, .entered(type, frame)), let (.pending, .moved(type, frame)):
            // The running timer shows whichever tile the pointer is on when it fires.
            phase = .pending(type, frame)
            return []
        case let (.pending(type, frame), .timerFired):
            phase = .showing(type, frame)
            return [.show(type, frame)]
        case let (.showing(current, currentFrame), .entered(type, frame)),
             let (.showing(current, currentFrame), .moved(type, frame)):
            guard current != type || currentFrame != frame else { return [] }
            phase = .showing(type, frame)
            return [.show(type, frame)]
        case (.pending, .exited), (.pending, .clicked), (.pending, .dragStarted), (.pending, .escape):
            phase = .idle
            return [.cancelTimer]
        case (.showing, .exited), (.showing, .clicked), (.showing, .dragStarted), (.showing, .escape):
            phase = .idle
            return [.hide]
        case (.idle, _), (.showing, .timerFired):
            // Nothing armed or shown, or a stale timer after the card already showed.
            return []
        }
    }
}

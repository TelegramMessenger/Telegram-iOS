import Foundation
import CoreGraphics

/// What the chat's hold gesture tells the recording screen.
enum DualVideoMessageGestureCommand: Equatable {
    /// The finger's translation since the press, in points (negative: left, up).
    case translation(CGPoint)
    /// The finger is lifted: the recording it holds is sent.
    case send
    /// The chat ends the recording without sending it: it stops into the preview.
    case stop
    case lock
    /// The chat's button gave up the recording (a slide or flick to the left): it goes only while it is still held.
    case cancelHeld
}

/// The gesture as it arrives before the screen is laid out, for it to take in that order once it has a size: a lock
/// that came before the press became a recording locks it as it appears, and a release in the first frames still ends
/// it. Translations in a row keep only the last, as the screen would have shown only that one.
struct DualVideoMessageGestureQueue {
    private var commands: [DualVideoMessageGestureCommand] = []

    mutating func enqueue(_ command: DualVideoMessageGestureCommand) {
        if case .translation = command, case .translation? = self.commands.last {
            self.commands[self.commands.count - 1] = command
        } else {
            self.commands.append(command)
        }
    }

    mutating func drain() -> [DualVideoMessageGestureCommand] {
        let commands = self.commands
        self.commands = []
        return commands
    }
}

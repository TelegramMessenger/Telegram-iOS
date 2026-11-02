import Foundation
import CoreGraphics

/// The longest the loading placeholder waits for the loaded rows to be shown before it hands over anyway.
public let chatLoadingPlaceholderHandOffTimeout: Double = 1.0

/// Whether the loading placeholder may hand over to the history now.
///
/// Loaded messages (`awaitsRows`) take over from the placeholder only once a row of theirs is on screen: the load state
/// can report messages before the list shows them, and a placeholder that faded out first left the chat empty until
/// the rows arrived (a forum topic, issue #113). `displayedRowFrames` are the frames, in the history's coordinates, of
/// the rows that are shown (none while the history itself is hidden). Any other hand-off (an empty chat) happens at
/// once, and the wait never outlasts `chatLoadingPlaceholderHandOffTimeout`.
public func chatLoadingPlaceholderMayHandOff(awaitsRows: Bool, displayedRowFrames: [CGRect], historyBounds: CGRect, waitedSeconds: Double) -> Bool {
    if !awaitsRows || waitedSeconds >= chatLoadingPlaceholderHandOffTimeout {
        return true
    }
    return displayedRowFrames.contains(where: { frame in
        return !frame.isEmpty && frame.intersects(historyBounds)
    })
}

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

/// The chat's loading placeholder when loading starts (again).
public enum ChatLoadingPlaceholderState {
    case none
    case shown
    /// Fading out into the rows (`ChatLoadingPlaceholderNode.animateOut`); it is removed when the fade ends.
    case handingOver
}

public enum ChatLoadingPlaceholderLoadingAction {
    case create
    case keep
    case replace
}

/// What loading does to the placeholder. A placeholder that is handing over cannot be kept: its fade-out stays applied
/// and its end removes it, so the history would reload behind no placeholder and its rows pop in after an empty gap
/// (a forum topic whose history reloads right after its first messages, issue #113). It is replaced by a fresh one.
public func chatLoadingPlaceholderActionOnLoading(_ state: ChatLoadingPlaceholderState) -> ChatLoadingPlaceholderLoadingAction {
    switch state {
    case .none:
        return .create
    case .shown:
        return .keep
    case .handingOver:
        return .replace
    }
}

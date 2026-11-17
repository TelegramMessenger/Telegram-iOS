import Foundation
import UIKit

public extension PeerInfoPaneKey {
    /// The tabs that are an embedded chat (Saved, Polls): pinned, they show the profile chat's wallpaper.
    var isChat: Bool {
        switch self {
        case .savedMessages, .polls:
            return true
        default:
            return false
        }
    }
}

/// An interactive swipe between the profile's tabs: the tab coming in and how far it has come (0 to 1).
public struct PeerInfoTabSwipe: Equatable {
    public var neighbour: PeerInfoPaneKey
    public var fraction: CGFloat

    public init(neighbour: PeerInfoPaneKey, fraction: CGFloat) {
        self.neighbour = neighbour
        self.fraction = fraction
    }
}

/// The swipe under way, from the pane container's `transitionFraction` (its translation over its width: negative brings
/// in the next tab); nil at rest or past either end.
public func peerInfoTabSwipe(availablePanes: [PeerInfoPaneKey], currentKey: PeerInfoPaneKey?, transitionFraction: CGFloat) -> PeerInfoTabSwipe? {
    guard transitionFraction != 0.0, let currentKey, let currentIndex = availablePanes.firstIndex(of: currentKey) else {
        return nil
    }
    let neighbourIndex = transitionFraction < 0.0 ? currentIndex + 1 : currentIndex - 1
    guard neighbourIndex >= 0, neighbourIndex < availablePanes.count else {
        return nil
    }
    return PeerInfoTabSwipe(neighbour: availablePanes[neighbourIndex], fraction: min(1.0, abs(transitionFraction)))
}

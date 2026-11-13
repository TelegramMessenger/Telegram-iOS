import Foundation
import CoreGraphics

// Whether a drag in the chat history can carry out its overscroll action on release: the next unread channel or topic,
// or, with none, the "all caught up" landing. Only a pull does, a drag that brings the control to full expansion from
// below it. Content left standing past the newest edge with no finger down (a layout that opened a gap under the
// newest messages) reports the control at full as well, so a drag that begins there is not armed until the expansion
// falls below full under the finger; one that begins inside the landing of an earlier release is (a new pull restarts
// it). An unarmed drag neither fires nor holds the newest edge open at full while the finger is down: nothing would
// release that hold.
public struct ChatOverscrollActionDrag: Equatable {
    public static let fullExpansion: CGFloat = 0.99

    public private(set) var isArmed: Bool

    public init(expandProgressAtBegin: CGFloat, isLanding: Bool) {
        self.isArmed = expandProgressAtBegin < ChatOverscrollActionDrag.fullExpansion || isLanding
    }

    // Every expansion the drag produces while the finger is down.
    public mutating func observe(expandProgress: CGFloat) {
        if expandProgress < ChatOverscrollActionDrag.fullExpansion {
            self.isArmed = true
        }
    }

    public func firesOnRelease(expandProgress: CGFloat) -> Bool {
        return self.isArmed && expandProgress >= ChatOverscrollActionDrag.fullExpansion
    }
}

import Foundation
import CoreGraphics

/// Whether a touch at `point` is in the side area beside the story where it is a card (iPad, iPhone Duo's unfolded
/// screen): left or right of `storyFrame`, both in the viewer's coordinates. The backdrop takes such a touch when the
/// story's own views do not: a tap there goes to the previous or next story, and a vertical swipe drives the story's
/// dismiss pan as one on the story does (#269). On the card and above or below it the story's views take the touch.
func storyViewerCardSideAreaContains(point: CGPoint, storyFrame: CGRect) -> Bool {
    return point.x < storyFrame.minX || point.x > storyFrame.maxX
}

import Foundation
import CoreGraphics

/// Whether a touch at `point` is in the side area beside the story: left of `story` or right of it, from its right edge
/// on (which `CGRect.contains` leaves out of it), both in the viewer's coordinates. The story is a card on an iPad and
/// iPhone Duo's unfolded screen, and keeps to a band on its folded one. A view beside it takes such a touch when the
/// story's own views do not (the card's backdrop, the Duo strip): a tap there goes to the previous or next story, and a
/// vertical swipe drives the story's dismiss pan as one on the story does (#269). On the story and above or below it
/// the story's views take the touch.
func storyViewerSideAreaContains(point: CGPoint, story: CGRect) -> Bool {
    return point.x < story.minX || point.x >= story.maxX
}

/// Whether the story viewer takes a touch that its stories leave untaken, at `point` in its own `bounds`: one in a
/// side strip beside `band`, the stories' band on iPhone Duo (nil where they span the screen or sit on a card). The
/// strip shows the viewer's black backdrop, which is a layer, so such a touch reached the chat list behind the viewer
/// and opened chats (#258). Inside the band the story's own views decide, as on other phones.
func storyViewerSideStripTakesTouch(point: CGPoint, bounds: CGRect, band: CGRect?) -> Bool {
    guard let band, bounds.contains(point) else {
        return false
    }
    return storyViewerSideAreaContains(point: point, story: band)
}

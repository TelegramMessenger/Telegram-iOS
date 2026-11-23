import Foundation
import CoreGraphics
import UIKit

/// Whether a touch at `point` is in the side area beside the story: left of `story` or right of it, from its right edge
/// on (which `CGRect.contains` leaves out of it), both in the viewer's coordinates. The story is a card on an iPad and
/// iPhone Duo's unfolded screen, and keeps to a band on its folded one. A view beside it takes such a touch when the
/// story's own views do not (the card's backdrop, the Duo strip): a tap there goes to the previous or next story, and a
/// vertical swipe drives the story's dismiss pan as one on the story does (#269). On the story and above or below it
/// the story's views take the touch.
func storyViewerSideAreaContains(point: CGPoint, story: CGRect) -> Bool {
    return point.x < story.minX || point.x >= story.maxX
}

/// Whether the story's dismiss pan is being dragged through a pan recognizer on another view than `view`, so that the
/// one on `view` must not start: one finger drives the pan at a time, on the story or beside it (#269). `driverView` and
/// `driverState` are the view and state of the recognizer whose pan began last (nil: none yet). The recognizer that
/// drives is never refused: a second finger on its view gets the answer it had before #269, as a refusal fails a
/// recognizer in the middle of its drag, and one that ends without telling its target can leave the story paused. So on
/// a phone without a view beside the story, where the story's own recognizer is the only one, nothing changes. A pan
/// that has ended, or failed, refuses nothing.
func storyViewerDismissPanIsDrivenElsewhere(driverView: UIView?, driverState: UIGestureRecognizer.State, view: UIView) -> Bool {
    guard let driverView, driverView !== view else {
        return false
    }
    switch driverState {
    case .began, .changed:
        return true
    default:
        return false
    }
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

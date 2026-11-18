import Foundation
import CoreGraphics

/// Whether the story viewer takes a touch that its stories leave untaken, at `point` in its own `bounds`: one in a
/// side strip beside `band`, the stories' band on iPhone Duo (nil where they span the screen or sit on a card). The
/// strip shows the viewer's black backdrop, which is a layer, so such a touch reached the chat list behind the viewer
/// and opened chats (#258). Inside the band the story's own views decide, as on other phones.
func storyViewerSideStripTakesTouch(point: CGPoint, bounds: CGRect, band: CGRect?) -> Bool {
    guard let band, bounds.contains(point) else {
        return false
    }
    return point.x < band.minX || point.x >= band.maxX
}

import Foundation
import UIKit

/// Keeps the side list's view in the window only while some of it can be on screen. Closed, the list is laid out past
/// the chat's right edge; in the window there its rows count as visible to it, so their animated emoji, stickers and
/// avatars played for as long as the chat was open (the panel is made, closed, as soon as the chat appears). Out of
/// the window the list still loads and lays out its rows, ready to slide in.
final class ChatSideListWindowPresence {
    private let container: UIView
    private let content: UIView
    private let didEnterWindow: () -> Void
    private var isOpen = false

    /// `didEnterWindow`: the list is back in the window. Its nodes cleared what they had drawn when they left it and
    /// would draw it again asynchronously, a frame or more into the slide; the owner draws it at once.
    init(container: UIView, content: UIView, didEnterWindow: @escaping () -> Void) {
        self.container = container
        self.content = content
        self.didEnterWindow = didEnterWindow
    }

    /// Before the container moves to `openFraction`: any of the list out puts it in the window first.
    func willMove(openFraction: CGFloat) {
        self.isOpen = openFraction > 0.0
        if self.isOpen, self.content.superview !== self.container {
            self.container.addSubview(self.content)
            self.didEnterWindow()
        }
    }

    /// A move of the container completed. Closed, the list leaves the window, but not while the container still
    /// slides: a layout pass at the closed position completes at once (the frame is already there) while an earlier
    /// close is still taking the list off screen, whose own completion comes later.
    func moveCompleted() {
        if self.isOpen {
            return
        }
        let layer = self.container.layer
        if layer.animation(forKey: "position") != nil || layer.animation(forKey: "bounds") != nil {
            return
        }
        if self.content.superview === self.container {
            self.content.removeFromSuperview()
        }
    }
}

import UIKit

/// When the chat under the recording screen stands still.
///
/// The screen's blur is a backdrop: the compositor draws everything under it again for every frame it shows, and a
/// chat is a lot to draw (its pills' and bar's own blurs, masked round videos). On an iPhone XS that was 660 ms a
/// second of backboardd's GPU during a locked take, against about 100 with a still picture of the chat in its place,
/// which looks the same under the blur. So, once the blur is in, the host puts a picture of the chat in its place
/// (`ViewStandIn`) and gives the chat back before the blur clears.
///
/// Not while a finger holds the chat's own recording button (the take before it locks): the chat's view must keep
/// its touch. And not once the screen lets the chat go (a send flies into it, the screen goes), since from then on
/// the chat is seen again.
public enum DualVideoMessageChatStandIn {
    /// How long the screen has held the chat before its picture is taken: what the chat was doing as it got covered
    /// (its button locks after the screen does) is over by then.
    public static let settleDelay: Double = 0.5

    public static func holdsChat(blurIn: Bool, pressHeld: Bool, leaving: Bool) -> Bool {
        return blurIn && !pressHeld && !leaving
    }

    /// A layer kept out of screenshots (`isProtected`: a copy-protected message, paid media, a protected pinned message)
    /// is shown somewhere in the tree: no picture is taken of it, which would show it where it may not be captured, or
    /// show nothing in its place. Hidden layers and what is under them do not count.
    public static func showsProtectedLayer(in layer: CALayer, isProtected: (CALayer) -> Bool) -> Bool {
        if layer.isHidden {
            return false
        }
        if isProtected(layer) {
            return true
        }
        for sublayer in layer.sublayers ?? [] {
            if self.showsProtectedLayer(in: sublayer, isProtected: isProtected) {
                return true
            }
        }
        return false
    }
}

/// A still picture of a view in its place: the view is hidden (out of the compositor's work) and the picture stands
/// just above it among its siblings, where the view was. `remove()` gives the view back as it was; the owner calls it,
/// the stand-in never does by itself.
public final class ViewStandIn {
    private weak var view: UIView?
    private let picture: UIView
    /// The view's size when the picture was taken: a picture of another size is no longer the view's.
    public let size: CGSize
    private var isRemoved = false

    /// Nil, with the view left as it is, when the view has no superview, is hidden already (by someone else, who
    /// would not want it shown again by us) or gives no picture.
    public init?(for view: UIView, picture makePicture: (UIView) -> UIView? = { $0.snapshotView(afterScreenUpdates: false) }) {
        guard let superview = view.superview, !view.isHidden, let picture = makePicture(view) else {
            return nil
        }
        self.view = view
        self.picture = picture
        self.size = view.bounds.size

        picture.bounds = CGRect(origin: .zero, size: view.bounds.size)
        picture.center = view.center
        picture.transform = view.transform
        picture.isUserInteractionEnabled = false
        superview.insertSubview(picture, aboveSubview: view)
        view.isHidden = true
    }

    public func remove() {
        if self.isRemoved {
            return
        }
        self.isRemoved = true
        self.view?.isHidden = false
        self.picture.removeFromSuperview()
    }
}

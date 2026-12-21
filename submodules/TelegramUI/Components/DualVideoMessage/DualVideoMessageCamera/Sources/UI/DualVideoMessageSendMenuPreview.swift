import UIKit
import SwiftSignalKit
import ComponentFlow
import ChatSendMessageActionUI

/// The message in the chat's send menu, as the old recorder showed it there: the preview's own circle, playing, which the
/// screen lends as the menu opens (it moves from its place into the menu's) and takes back as the menu closes: back to its
/// place, or, for a send, where it is (a picture of it fades with the menu, over the blur).
@available(iOS 17.0, *)
final class DualVideoMessageSendMenuPreview: UIView, ChatSendMessageContextScreenMediaPreview {
    private weak var controller: DualVideoMessageCameraController?
    /// The circle's side on the screen: the menu lays out the circle, while the canvas around it (the shapes' room)
    /// reaches past this view.
    private let circleSide: CGFloat
    private weak var circle: UIView?
    private var snapshot: UIView?

    init(controller: DualVideoMessageCameraController, circleSide: CGFloat) {
        self.controller = controller
        self.circleSide = circleSide
        super.init(frame: CGRect(x: 0.0, y: 0.0, width: circleSide, height: circleSide))
        self.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        return nil
    }

    var isReady: Signal<Bool, NoError> {
        return .single(true)
    }

    var view: UIView {
        return self
    }

    var globalClippingRect: CGRect? {
        return nil
    }

    var layoutType: ChatSendMessageContextScreenMediaPreviewLayoutType {
        return .videoMessage
    }

    private var circleCenter: CGPoint {
        return CGPoint(x: self.circleSide / 2.0, y: self.circleSide / 2.0)
    }

    func animateIn(transition: ComponentTransition) {
        self.controller?.sendMenuOpened()
        guard let controller = self.controller, let circle = controller.lendCircle(to: self, at: self.circleCenter) else {
            return
        }
        self.circle = circle
        let from = controller.view.convert(controller.restingCircleCenter, to: self)
        transition.animatePosition(view: circle, from: CGPoint(x: from.x - self.circleCenter.x, y: from.y - self.circleCenter.y), to: CGPoint(), additive: true)
    }

    func animateOut(transition: ComponentTransition) {
        guard let controller = self.controller, let circle = self.circle, circle.superview === self else {
            return
        }
        let to = controller.view.convert(controller.restingCircleCenter, to: self)
        transition.setPosition(view: circle, position: to, completion: { [weak self] _ in
            self?.returnCircle(forSend: false)
        })
    }

    func animateOutOnSend(transition: ComponentTransition) {
        self.returnCircle(forSend: true)
        if let snapshot = self.snapshot {
            transition.setAlpha(view: snapshot, alpha: 0.0)
        }
    }

    /// The circle back to the screen (nothing if it has gone back already). For a send it stays where it is on screen,
    /// and a picture of it stays here, to fade with the menu.
    func returnCircle(forSend: Bool) {
        guard let controller = self.controller, let circle = self.circle, circle.superview === self else {
            return
        }
        if forSend, self.snapshot == nil, let snapshot = circle.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = circle.frame
            self.addSubview(snapshot)
            self.snapshot = snapshot
        }
        controller.takeCircleBack(holding: forSend)
    }

    func update(containerSize: CGSize, transition: ComponentTransition) -> CGSize {
        return CGSize(width: self.circleSide, height: self.circleSide)
    }
}

import Foundation
import UIKit
import Display
import TelegramCore
import ProfileModel

/// The gifts' recognizer's target (a recognizer holds its target weakly; the core keeps this one).
final class ProfileGiftsGestureTarget: NSObject {
    weak var core: ProfilePageCore?
    weak var view: UIView?

    init(core: ProfilePageCore, view: UIView) {
        self.core = core
        self.view = view
    }

    @objc func gesture(_ recognizer: ProfileGiftOrbitsGestureRecognizer) {
        guard let view = self.view, let orbits = self.core?.giftOrbits else {
            return
        }
        switch recognizer.state {
        case .began:
            orbits.beginTouch(at: view.convert(recognizer.startPoint, to: orbits.frontContainer))
            orbits.moveTouch(translation: recognizer.translation)
        case .changed:
            orbits.moveTouch(translation: recognizer.translation)
        case .ended:
            orbits.endTouch(translation: recognizer.translation, velocity: recognizer.velocity)
        case .cancelled, .failed:
            orbits.cancelTouch()
        default:
            break
        }
    }
}

extension ProfilePageCore {
    /// The gifts' gesture (slice 8a, F §4.2) on the host's view: a drop grabbed or the rings spun, after the edge's
    /// swipe-back and before the page's scroll; a horizontal drag on the music island seeks instead; the navigation's
    /// swipe-back keeps only its edge in the gifts' area. A move out of the profile's view (plan 1's final review, I-2).
    func wireGifts(on view: UIView) {
        let target = ProfileGiftsGestureTarget(core: self, view: view)
        self.giftsGestureTarget = target
        let giftsRecognizer = ProfileGiftOrbitsGestureRecognizer(target: target, action: #selector(ProfileGiftsGestureTarget.gesture(_:)))
        giftsRecognizer.canGrab = { [weak self, weak view] point in
            guard let self, let view, let orbits = self.giftOrbits else {
                return false
            }
            return orbits.canGrab(at: view.convert(point, to: orbits.frontContainer))
        }
        giftsRecognizer.isInSpinArea = { [weak self, weak view] point in
            guard let self, let view, let orbits = self.giftOrbits else {
                return false
            }
            // A horizontal drag on the music island seeks (slice 8b), it does not spin the rings.
            if let island = self.musicIslandView, !island.isHidden, island.bounds.contains(view.convert(point, to: island)) {
                return false
            }
            return orbits.isInSpinArea(view.convert(point, to: orbits.frontContainer))
        }
        view.addGestureRecognizer(giftsRecognizer)
        // Declared by the page's pan (it waits for the gifts), as CoreList's contract allows.
        self.pageScroller.panGestureRecognizer.require(toFail: giftsRecognizer)
        // A horizontal drag in the gifts' area spins the rings: the navigation's swipe-back keeps only its edge there.
        view.interactiveTransitionGestureRecognizerTest = { [weak self, weak view] point in
            guard let self, let view, let orbits = self.giftOrbits else {
                return false
            }
            let local = view.convert(point, to: orbits.frontContainer)
            return orbits.isInSpinArea(local) || orbits.canGrab(at: local)
        }
    }

    /// The pattern behind the avatar (as today's cover): only on a coloured page (a profile colour or a collectible), not
    /// on a media-only page; a suspicious peer's emoji status leaves it. A move out of the profile's layout (I-1).
    func updateHeaderPattern(peer: EnginePeer?, isSuspiciousPeer: Bool) {
        if let peer, case .colorful = self.snapshot?.look ?? .standard, self.snapshot?.isMediaOnly != true {
            self.headerPatternSpec = ProfileHeaderPatternView.pattern(peer: peer, hidesEmojiStatus: isSuspiciousPeer)
        } else {
            self.headerPatternSpec = nil
        }
    }
}

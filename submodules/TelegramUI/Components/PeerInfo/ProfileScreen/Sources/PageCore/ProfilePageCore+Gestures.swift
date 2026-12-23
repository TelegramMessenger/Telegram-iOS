import Foundation
import UIKit
import Display
import ContextUI
import ComponentFlow
import TelegramCore
import CoreList
import ProfileModel
import ProfileMotion

/// The page's gestures on CoreList's engine (plan 2): the pull as the engine's drag mapping, the release rule
/// (`profilePageRelease`), the touch that re-settles a caught page, the scroll's per-frame step, and the motion the
/// chat-title expansion's loan stopped. ProfileScreen/CLAUDE.md, "The page scrolls on CoreList's engine".
extension ProfilePageCore {
    /// Where the pull may run, and where a release snaps: not while the expansion has the header, nor in edit mode,
    /// nor while a search or a tab's navigation content owns the screen.
    var isPullAllowed: Bool {
        return !self.isLentToExpansion && !self.isEditing && self.headerView.restGeometry != nil && !self.isSearching
    }

    /// The pull as the engine's drag mapping: the live pull's offset for a proposed offset, and its inverse (a drag
    /// that begins on a stretch or an end overscroll starts from it).
    func pullDragMapping() -> ScrollDragMapping {
        return ScrollDragMapping(map: { [weak self] raw in
            guard let self, let pull = self.pull else {
                return raw
            }
            return pull.offset(forRaw: raw, isExpanded: self.isPhotoExpanded)
        }, inverse: { [weak self] offset in
            guard let self, let pull = self.pull else {
                return offset
            }
            return pull.raw(forOffset: offset)
        })
    }

    /// Without the pull (edit mode, a search, the expansion's loan) each end of the page overscrolls as the pull's end
    /// does (`profileClampedDragOffset`) or is held: the end where the page has no pin, the top in edit mode.
    func clampedDragMapping(rubberBandsAtEnd: Bool, rubberBandsAtTop: Bool) -> ScrollDragMapping {
        return ScrollDragMapping(map: { [weak self] raw in
            guard let self else {
                return raw
            }
            return profileClampedDragOffset(raw: raw, maxOffset: self.pageScroller.maxOffset, rubberBandsAtEnd: rubberBandsAtEnd, rubberBandsAtTop: rubberBandsAtTop)
        }, inverse: { [weak self] offset in
            guard let self else {
                return offset
            }
            return profileClampedDragRaw(offset: offset, maxOffset: self.pageScroller.maxOffset, rubberBandsAtTop: rubberBandsAtTop)
        })
    }

    /// A sideways drag that starts on the expanded photo pages through the photos; the page's pan does not begin.
    func beginsPhotoPan(_ pan: UIPanGestureRecognizer) -> Bool {
        guard self.isPhotoExpanded, !self.photoView.isHidden, self.photoView.width > 0.0 else {
            return false
        }
        let location = pan.location(in: self.photoView)
        guard CGRect(origin: CGPoint(), size: CGSize(width: self.photoView.width, height: self.photoView.width)).contains(location) else {
            return false
        }
        return profilePhotoGesture(velocity: pan.velocity(in: self.pageScroller), isPhotoShown: true) == .pager
    }

    /// Today's: a page drag cancels the long presses under it (the tabs' previews too), and the pull begins.
    func pageWillBeginDragging() {
        if self.pageMotion.isBaked {
            // A finger owns the page from here: the header applies per drag frame.
            self.pageMotion.endBake()
        }
        func cancelContextGestures(view: UIView) {
            if let gestureRecognizers = view.gestureRecognizers {
                for gesture in gestureRecognizers {
                    if let gesture = gesture as? ContextGesture {
                        gesture.cancel()
                    }
                }
            }
            for subview in view.subviews {
                cancelContextGestures(view: subview)
            }
        }
        cancelContextGestures(view: self.pageScroller)
        // The host's part: for the profile, its tab's previews, its hand-off flag, the late posts pin.
        self.host?.pageCoreWillBeginDragging()
        self.didDragSinceTouchDown = true
        // A page with tabs ends at their pin and neither rubber-bands nor bounces there (today's profile turns its bounce
        // off); one that ends with its own content (Settings, the edit page, a profile without tabs) does both, as a
        // `UIScrollView` does.
        let endsWithItsContent = self.host?.pageCorePinnedOffset() == nil
        self.pageScroller.bouncesAtEnd = endsWithItsContent
        // The edit page has no pull: its top overscrolls and bounces as a `UIScrollView`'s (the header rides the page in
        // its rest pose there). Elsewhere the pull's stretch owns the top, and a search or the loan holds it.
        let topOverscrolls = self.isEditing
        self.pageScroller.bouncesAtTop = topOverscrolls
        if self.isPullAllowed {
            let offset = self.pageScroller.offset
            // A pull may start on a stretch or an end overscroll still returning: it starts from where the page is.
            let startOffset = self.isPhotoExpanded ? min(offset, 0.0) : offset
            self.pullHapticPrepared = false
            // A drag down from the expanded photo opens the gallery (today's `canOpenAvatarByDragging`): armed only
            // where it began expanded and a gallery can open.
            let opensGallery = self.isPhotoExpanded && self.canOpenGalleryFromPhoto
            if opensGallery {
                let haptic = self.galleryHaptic ?? UIImpactFeedbackGenerator(style: .medium)
                self.galleryHaptic = haptic
                haptic.prepare()
            }
            self.pull = ProfilePull(startOffset: startOffset, maxOffset: self.pageScroller.maxOffset, rubberBandsAtEnd: endsWithItsContent, startsExpanded: opensGallery)
            self.lastPullRaw = self.pull?.raw(forOffset: startOffset) ?? startOffset
            self.pageScroller.dragMapping = self.pullDragMapping()
        } else {
            self.pull = nil
            self.pageScroller.dragMapping = self.clampedDragMapping(rubberBandsAtEnd: endsWithItsContent, rubberBandsAtTop: topOverscrolls)
        }
    }

    /// One drag frame of the pull: its toggles, from the proposed offset the engine mapped.
    func pullDragged() {
        guard var pull = self.pull, let raw = self.pageScroller.proposedDragOffset else {
            return
        }
        self.lastPullRaw = raw
        let step = pull.move(raw: raw, isExpanded: self.isPhotoExpanded)
        self.pull = pull
        if !self.pullHapticPrepared && step.offset <= 0.5 {
            // The impacts land with the toggle, not a beat after it (F §4.4): prepared once the drag reaches the top,
            // where a toggle can come.
            self.pullHapticPrepared = true
            self.preparedHaptic(expand: !self.isPhotoExpanded).prepare()
        }
        self.applyPhotoToggle(step.toggle)
        if step.opensGallery {
            self.openGalleryFromPull()
        }
    }

    /// Where a drag down from the expanded photo can open the gallery: photos in its list and a screen to present it.
    var canOpenGalleryFromPhoto: Bool {
        return self.peer != nil && self.avatarActions != nil && self.photoView.listContainer?.galleryEntries.isEmpty == false
    }

    /// The drag down from the expanded photo stretched it 32 pt (today's `canOpenAvatarByDragging` at `offsetY <= -32`):
    /// an impact at once; then the gallery opens on the shown photo, and the drag ends, its release returning the stretch
    /// to the top under the gallery (today's pan off and on). Both the next turn: this frame runs inside the engine's
    /// drag, which the drag's release must not re-enter.
    func openGalleryFromPull() {
        self.galleryHaptic?.impactOccurred()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isPhotoExpanded else {
                return
            }
            self.openGallery(fromExpandedPhoto: true)
            self.pageScroller.endDrag()
        }
    }

    func applyPhotoToggle(_ toggle: ProfilePhotoToggle?) {
        switch toggle {
        case .expand:
            self.expandPhoto()
        case .collapse:
            self.collapsePhoto()
        case .none:
            break
        }
    }

    /// The release (`profilePageRelease`, decided on the photo's state before the pull's last toggle, as today's
    /// `scrollViewWillEndDragging` ran before the pan's end): the pull's fling may toggle the photo, a stretch or
    /// an end overscroll returns from rest on `smooth(0.42)`, a settle springs from the release on `smooth(0.45)`,
    /// a snap above the hidden stop decelerates onto its target keeping the release velocity.
    func pageRelease(_ state: ScrollReleaseState) -> ScrollRelease {
        let wasPulling = self.pull != nil
        let release = profilePageRelease(offset: state.offset, velocity: state.velocity, projectedRest: state.projectedRest, maxOffset: self.pageScroller.maxOffset, isHeld: wasPulling, isPhotoExpanded: self.isPhotoExpanded, snaps: self.isPullAllowed, collapsedScroll: self.collapsedScroll, hiddenScroll: self.hiddenScroll, pinnedOffset: self.host?.pageCorePinnedOffset(), scrollsPastEnd: self.host?.pageCoreChainSharesDrag == true)
        if var pull = self.pull {
            let end = pull.end(raw: self.lastPullRaw, dragVelocity: state.dragVelocity, offset: state.offset, isExpanded: self.isPhotoExpanded)
            self.pull = nil
            self.applyPhotoToggle(end.toggle)
        }
        self.pull = nil
        switch release {
        case .free:
            self.host?.pageCoreReleaseDecided(handsOffAtMotionEnd: true)
            return .automatic
        case .stop:
            return .stop
        case .returnToTop:
            return .motion(.spring(target: 0.0, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
        case let .returnToEnd(maxOffset):
            return .motion(.spring(target: maxOffset, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
        case let .settle(target):
            return .motion(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: state.velocity))
        case let .decelerate(target):
            self.host?.pageCoreReleaseDecided(handsOffAtMotionEnd: true)
            return .motion(.decelerationTo(target: target, velocity: state.velocity, fallback: ScrollSpring(duration: 0.45, bounce: 0.0)))
        }
    }

    func pageDidEndDragging() {
        // A release that launches no flight (a slow lift) while the photo's spring runs: bake it from here.
        if !self.pageMotion.hasFlight, self.motion.isRunning(.expand) {
            self.pageMotion.photoMotionChanged()
        }
    }

    func pageTouchDown() {
        self.didDragSinceTouchDown = false
    }

    /// A touch that stopped the page's motion lifted without a drag: the page settles again from where it stands, so
    /// it never rests half-collapsed (today's `resumeCaughtSettle`).
    func pageTouchUp() {
        guard !self.didDragSinceTouchDown, self.pull == nil, !self.pageScroller.isDragging, !self.pageScroller.isMoving, self.isPullAllowed, self.snapshot?.isMediaOnly != true else {
            return
        }
        let offset = self.pageScroller.offset
        if case let .settle(target) = profileScrollSnap(offset: offset, velocity: 0.0, proposedTarget: offset, collapsedScroll: self.collapsedScroll, hiddenScroll: self.hiddenScroll, pinnedOffset: self.host?.pageCorePinnedOffset(), maxOffset: self.pageScroller.maxOffset), abs(target - offset) > 0.5 {
            self.pageScroller.play(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: 0.0))
        }
    }

    func pageDidScroll() {
        #if DEBUG
        self.debugStallIfAsked()
        #endif
        if self.isUpdating || self.ignoreScrolling {
            return
        }
        if self.pageScroller.isDragging, self.pull != nil {
            self.pullDragged()
        }
        // While the expansion has the header's views the page waits where it was; a drag keeps tracking and moves it
        // from there once they are back.
        if self.host?.pageCoreHoldsScroll() == true {
            return
        }
        if self.isPhotoExpanded, self.pull == nil, !self.pageScroller.isDragging, self.pageScroller.offset > 0.5 {
            // The expanded page never scrolls by the pull; any other scroll (VoiceOver's, a pointer's) closes the
            // photo (Review Focus 3).
            self.collapsePhoto()
        }
        // The host's part before the pass (for the profile, its tabs' container at the new offset).
        self.host?.pageCoreWillApplyScroll()
        self.pageMotion.apply(afterLayout: false)
    }

    /// The loan stopped a release's motion where it was (`endHeldMotion`); a swipe back that is cancelled leaves the page
    /// with the profile there, half-settled or stretched (2c's deferred minor). It goes on from where it stands: a
    /// stretch or an end overscroll back to its bound, inside the header's range to its stop.
    func resumeMotionAfterLoan(stoppedMotion: Bool) {
        // Only a motion the loan stopped; never a media-only page, which keeps its own stop; not under a finger, whose
        // drag or lift decides (the wave's review).
        guard stoppedMotion, self.snapshot?.isMediaOnly != true, !self.pageScroller.isDragging, self.pull == nil, !self.pageScroller.isMoving, !self.isEditing, self.headerView.restGeometry != nil, !self.isSearching else {
            return
        }
        let offset = self.pageScroller.offset
        let maxOffset = self.pageScroller.maxOffset
        if offset < -0.5 {
            self.pageScroller.play(.spring(target: 0.0, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
        } else if offset > maxOffset + 0.5 {
            self.pageScroller.play(.spring(target: maxOffset, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
        } else if case let .settle(target) = profileScrollSnap(offset: offset, velocity: 0.0, proposedTarget: offset, collapsedScroll: self.collapsedScroll, hiddenScroll: self.hiddenScroll, pinnedOffset: self.host?.pageCorePinnedOffset(), maxOffset: maxOffset), abs(target - offset) > 0.5 {
            self.pageScroller.play(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: 0.0))
        }
    }

    #if DEBUG
    /// The stall proof (plan 3): `TG_PROFILE_STALL_MS` blocks the main thread that many ms at every 4th tick while
    /// the page moves on its own (no finger), so a recording shows what plays on the render server.
    static let debugStallMilliseconds: Double? = ProcessInfo.processInfo.environment["TG_PROFILE_STALL_MS"].flatMap(Double.init)

    func debugStallIfAsked() {
        guard let milliseconds = Self.debugStallMilliseconds, milliseconds > 0.0, self.pageScroller.isMoving, !self.pageScroller.isDragging else {
            return
        }
        self.debugStallTick += 1
        if self.debugStallTick % 4 == 0 {
            usleep(useconds_t(milliseconds * 1000.0))
        }
    }
    #endif
}

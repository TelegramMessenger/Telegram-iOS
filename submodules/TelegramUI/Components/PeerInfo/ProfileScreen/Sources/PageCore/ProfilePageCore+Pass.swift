import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import CoreList
import ProfileModel
import ProfileMotion

/// The header's per-frame pass (slice 2a, plan 3) and what it drives: the pattern, the gifts on orbits, the content
/// shift, the pocket, the cards' backdrop sampling. Through `ProfileMotionWriter` it applies at once, records a vertex of a
/// bake, or runs its events at a tick of one (ProfileScreen/CLAUDE.md, "The header baked on the page's motion").
extension ProfilePageCore {
    /// The host's gates (`ProfilePageCoreHost`), read by the pass.
    var isLentToExpansion: Bool {
        return self.host?.pageCoreIsLent ?? false
    }

    var isEditing: Bool {
        return self.host?.pageCoreIsEditing ?? false
    }

    var isSearching: Bool {
        return self.host?.pageCoreIsSearching ?? false
    }

    var isSelecting: Bool {
        return self.host?.pageCoreIsSelecting ?? false
    }

    /// The per-scroll pass (slice 2a): the header, the photo, the dimming, the pocket, the content shift and the
    /// cards' colours at `state`, through `writer` (plan 3: at once; recorded at a vertex of a bake; or only its
    /// events, flags, latches and the deferred per-tick items, at a tick of a baked motion).
    func applyHeaderMotion(state: ProfileMotionState, writer: ProfileMotionWriter, afterLayout: Bool = false) {
        guard !self.isLentToExpansion, var input = self.headerView.restGeometry else {
            return
        }
        let pageScroll = state.offset
        // Edit mode does not collapse (slice 3a, Decision 3): the header keeps its rest pose and rides the page.
        input.scroll = self.isEditing ? 0.0 : pageScroll
        let collapse = profileCollapse(input)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let isSearching = self.isSearching
        let expand = state.expand
        let pose = profilePhoto(ProfilePhotoInput(expand: expand, scroll: input.scroll, restAvatarFrame: input.header.avatarFrame, scrolledAvatarFrame: collapse.avatarFrame, bandMinX: input.bandMinX, bandWidth: input.bandWidth, screenCornerRadius: self.screenCornerRadius, restStatusCenterY: input.header.statusCenterY, cornerFraction: self.headerView.avatarCornerFraction))
        // Edit mode shows only the avatar of the header (the fields take the name's place). A mode, not a crossing: set
        // in every mode, so a bake records the header as it is (search opened mid-flight, plan 3's review I4).
        self.headerView.hidesTitleForSearch = isSearching || self.isEditing
        // The photo closing on a page that scrolls on (one pan) becomes the avatar being drawn into the island: the
        // suction fades in as it does. Inputs of the recorded suction, so set at every step, a bake's included.
        self.headerView.suctionVisibility = profileSuctionVisibility(photoGrowth: pose.photoGrowth, isPhotoShown: pose.isShown)
        self.headerView.suctionCircle = pose.isShown && input.scroll > 0.0 ? pose.photoRect : nil
        writer.event {
            self.headerView.hidesAvatarForPhoto = pose.isShown
            self.headerView.avatarTakesTaps = self.avatarTap(scroll: input.scroll) != nil
        }
        // The expanded photo (slice 2b): the titles and everything below them move down with it.
        var titleInput = input
        titleInput.scroll = profileTitleScroll(scroll: input.scroll, photoShift: pose.contentShift)
        let titles = pose.contentShift == 0.0 ? collapse : profileCollapse(titleInput)
        let carries = self.headerCarriesScroll
        let panePinnedFraction = self.host?.pageCorePinnedFraction(offset: pageScroll) ?? self.headerView.panePinnedFraction
        self.headerView.applyCollapse(collapse, titles: titles, scroll: input.scroll, childScroll: carries ? 0.0 : input.scroll, photoShift: pose.contentShift, hidesAvatarForPhoto: pose.isShown, panePinnedFraction: panePinnedFraction, writer: writer)
        // Written at every vertex (a key recorded at some only is dropped, and the header would fly with the content).
        self.applyHeaderCarry(carries ? -input.scroll : 0.0, writer: writer)
        self.photoView.apply(pose, expand: expand, scroll: input.scroll, writer: writer)
        self.applyHeaderPattern(input: input, collapse: collapse, expand: expand, pageScroll: pageScroll, contentShift: pose.contentShift, isSearching: isSearching, writer: writer)
        self.applyGiftOrbits(input: input, collapse: collapse, expand: expand, pageScroll: pageScroll, contentShift: pose.contentShift, isSearching: isSearching, writer: writer)
        self.applyContentShift(pose.contentShift, writer: writer)
        if let headerColorView = self.headerColorView {
            writer.frame(headerColorView, headerColorView.restFrame.offsetBy(dx: 0.0, dy: pose.contentShift))
        }
        writer.frame(self.topDimmingView, CGRect(x: 0.0, y: input.scroll, width: self.pageScroller.bounds.width, height: ProfileTopDimmingView.height))
        // Over every photo, a light one's too (the user, 2026-12-08); the copy that flies with a lent photo is always shown
        // too (`ProfilePhotoView.lendTail`).
        let topDimming = pose.overPhoto
        writer.alpha(self.topDimmingView, topDimming)
        writer.hidden(self.topDimmingView, topDimming <= 0.0)
        writer.event {
            let isOverPhoto = pose.overPhoto >= 0.5
            if isOverPhoto != self.isOverPhoto {
                self.isOverPhoto = isOverPhoto
                // After this pass: it relayouts the header (the level's colours) and may run inside the page's update.
                DispatchQueue.main.async { [weak self] in
                    self?.host?.pageCoreOverPhotoChanged()
                }
            }
        }
        // In the content host: a shift down moves its bounds origin up, so the pocket stays at the screen's top. As the
        // tabs pin it moves down over them, as today's edge does (its height is constant, so its contents never relayout).
        let pocketLift = profilePocketLift(pinnedFraction: panePinnedFraction, pinnedExtension: self.pocketPinnedExtension)
        writer.frame(self.pocketView, CGRect(x: 0.0, y: pageScroll - pose.contentShift - pocketLift, width: self.pageScroller.bounds.width, height: self.pocketHeight))
        if let pocketScreenFixedView = self.pocketScreenFixedView {
            writer.frame(pocketScreenFixedView, CGRect(x: 0.0, y: pocketLift, width: self.pageScroller.bounds.width, height: self.pocketHeight))
        }
        writer.event {
            self.shownPocketLift = pocketLift
        }
        if isSearching {
            writer.alpha(self.pocketView, 0.0)
        } else if self.isEditing {
            writer.alpha(self.pocketView, profileEditPocketAlpha(scroll: pageScroll))
        } else {
            writer.alpha(self.pocketView, collapse.pocketAlpha)
        }
        // A header-only profile's colours leave on the look switch, not with the scroll (`applyHeaderColorPresence`).
        // The cards sample the backdrop where they are on screen, the shift included.
        self.resampleCardBackgrounds(scroll: pageScroll - pose.contentShift, force: afterLayout, writer: writer)
        CATransaction.commit()
    }

    /// A header-only profile's colours as `headerColorHasLeft` says: the look switch's `transition` fades them, a layout
    /// applies them at once. The pocket's tint goes with them (`pocketTintPresence`), applied by the host.
    func applyHeaderColorPresence(transition: ComponentTransition) {
        let presence: CGFloat = self.headerColorHasLeft ? 0.0 : 1.0
        if let headerColorView = self.headerColorView {
            transition.setAlpha(layer: headerColorView.colorLayer, alpha: presence)
        }
    }

    /// How much of a header-only profile's colours would be left at `offset` (`profileHeaderColorPresence`), which the
    /// look's latch reads: all of it in edit mode, where the header rests (and shows the standard look: the hosts do not
    /// read the latch there).
    func headerColorPresence(offset: CGFloat) -> CGFloat {
        guard !self.isEditing, self.collapsedScroll > 1.0 else {
            return 1.0
        }
        return profileHeaderColorPresence(collapseProgress: offset / self.collapsedScroll)
    }

    /// Screen-fixed in the content host as the gifts' containers, below the back one (the drops refract it) and the
    /// page, above the photo and the header's colours. As theirs, its placement rides the page's motion (one baked key)
    /// and its rings move per tick: thirty icon layers at every vertex would about double a bake's cost (the designer's
    /// patch wrote them in the pass directly, before the header was baked).
    func applyHeaderPattern(input: ProfileCollapseInput, collapse: ProfileCollapse, expand: CGFloat, pageScroll: CGFloat, contentShift: CGFloat, isSearching: Bool, writer: ProfileMotionWriter) {
        guard let context = self.context else {
            return
        }
        guard let spec = self.headerPatternSpec else {
            if let view = self.headerPattern, !writer.isRecording, !view.isHidden {
                view.setPattern(nil)
                view.isHidden = true
            }
            return
        }
        if self.headerPattern == nil, writer.isRecording {
            return
        }
        let view: ProfileHeaderPatternView
        if let current = self.headerPattern {
            view = current
        } else {
            view = ProfileHeaderPatternView(context: context)
            self.headerPattern = view
            let anchor: UIView = self.giftOrbits?.backContainer ?? self.pageContentView
            self.pageScroller.contentView.insertSubview(view, belowSubview: anchor)
        }
        writer.frame(view, CGRect(x: 0.0, y: pageScroll, width: self.pageScroller.bounds.width, height: self.pageScroller.bounds.height))
        guard !writer.isRecording else {
            return
        }
        view.isHidden = false
        view.setPattern(spec)
        // The colour under the pattern: the header's own, which scrolls with the page (header-only), or the backdrop's,
        // fixed to the screen.
        let gradient = self.headerColorGradient
        let pageOffset = self.headerColorFade != nil ? pageScroll - contentShift : 0.0
        view.update(inputs: ProfileHeaderPatternView.Inputs(
            center: collapse.avatarCenter,
            radius: collapse.avatarRadius,
            suction: collapse.suction,
            expand: expand,
            isHidden: self.isEditing || isSearching || self.isSelecting,
            hasButtons: !input.header.buttonFrames.isEmpty,
            background: { y in
                return gradient?.color(atY: y + pageOffset) ?? .white
            }
        ))
    }

    /// The gifts on orbits (slice 8a, F §2.8): behind the avatar under the page, in front over it; screen-fixed, so the
    /// containers ride the scroll. Fed every header pass.
    func applyGiftOrbits(input: ProfileCollapseInput, collapse: ProfileCollapse, expand: CGFloat, pageScroll: CGFloat, contentShift: CGFloat, isSearching: Bool, writer: ProfileMotionWriter) {
        guard let context = self.context, let presentationData = self.presentationData, let controller = self.controller else {
            return
        }
        if self.giftOrbits == nil, writer.isRecording {
            return
        }
        let gifts = controller.orbitGifts
        let orbits: ProfileGiftOrbitsView
        if let current = self.giftOrbits {
            orbits = current
        } else {
            // A kind that shows orbits gets its (empty) containers now, so a chat-title expansion lends them and
            // gifts that arrive while the page is lent spring in inside them.
            if gifts.isEmpty && !controller.showsOrbitGifts {
                return
            }
            orbits = ProfileGiftOrbitsView(context: context, motion: self.motion)
            orbits.isPageVisible = self.giftOrbitsVisible
            orbits.onTap = { [weak self] slug in
                self?.controller?.pageCoreRoute(.openUniqueGift(slug: slug), source: .none)
            }
            // The formation dances to this peer's music, as much as the groove (none under Reduce Motion: spec §7).
            orbits.pulseProvider = { [weak self] in
                guard let self, let pulse = self.musicPulse, !UIAccessibility.isReduceMotionEnabled else {
                    return .silence
                }
                var orbitPulse = pulse.current.orbit
                orbitPulse.on *= Double(self.musicGroove)
                return orbitPulse
            }
            self.pageScroller.contentView.insertSubview(orbits.backContainer, belowSubview: self.pageContentView)
            self.pageScroller.contentView.addSubview(orbits.frontContainer)
            self.giftOrbits = orbits
        }
        // Screen-fixed in the content host: their placement rides the page's motion (baked). The drops are baked with
        // it too: recorded at each vertex of the header's bake, ticked from it (the gifts' baked motion, 2026-11-18).
        let containerFrame = CGRect(x: 0.0, y: pageScroll, width: self.pageScroller.bounds.width, height: self.pageScroller.bounds.height)
        writer.frame(orbits.backContainer, containerFrame)
        writer.frame(orbits.frontContainer, containerFrame)
        let restAvatar = input.header.avatarFrame
        let inputs = ProfileGiftOrbitsView.Inputs(
            center: CGPoint(x: restAvatar.midX, y: restAvatar.midY),
            avatarRadius: restAvatar.width * 0.5,
            suckCenter: collapse.avatarCenter,
            bounds: CGRect(x: input.bandMinX, y: 0.0, width: input.bandWidth, height: self.pageScroller.bounds.height),
            stretch: max(0.0, -pageScroll),
            expand: expand,
            isHidden: self.isEditing || isSearching || self.isSelecting,
            suction: collapse.suction,
            scroll: input.scroll,
            avatarCircle: expand < 0.02 ? CGRect(x: collapse.avatarCenter.x - collapse.avatarRadius, y: collapse.avatarCenter.y - collapse.avatarRadius, width: collapse.avatarRadius * 2.0, height: collapse.avatarRadius * 2.0) : nil,
            // The action buttons' glass (the bar's keys are the navigation bar's: no glints there yet).
            // From the layout at the state, not through the content host's model (parked at a baked motion's
            // destination): the page's content at `(origin.x, origin.y + shift − offset)` on screen, where the
            // containers are.
            glassSpots: (self.host?.pageCoreGlassViews() ?? []).map { view in
                let inContent = view.convert(view.bounds, to: self.pageContentView)
                let origin = self.pageContentView.frame.origin
                let rect = inContent.offsetBy(dx: origin.x, dy: origin.y + contentShift - pageScroll)
                return ProfileGiftOrbitsView.GlassSpot(rect: rect, corner: min(rect.width, rect.height) * 0.5)
            }
        )
        if case let .record(recording, vertex) = writer.mode {
            orbits.recordMotion(vertex: vertex, of: recording.timeline, clock: recording.clock, inputs: inputs)
            return
        }
        if orbits.frontContainer.superview === self.pageScroller.contentView, self.pageScroller.contentView.subviews.last !== orbits.frontContainer {
            self.pageScroller.contentView.bringSubviewToFront(orbits.frontContainer)
        }
        // The header above the action buttons (the status line's bottom without them).
        let spinBottom = input.header.buttonFrames.first?.minY ?? (input.header.statusCenterY + 24.0)
        orbits.spinArea = CGRect(x: 0.0, y: 0.0, width: self.pageScroller.bounds.width, height: spinBottom)
        orbits.update(gifts: gifts, intro: controller.orbitIntro, inputs: inputs, dateTimeFormat: presentationData.dateTimeFormat)
    }

    /// Everything below the name moves by `shift` (the expanded photo's, slice 2b): the content host's bounds origin.
    func applyContentShift(_ shift: CGFloat, writer: ProfileMotionWriter = ProfileMotionWriter(.apply)) {
        let minY = -shift
        if writer.isApplying {
            if self.pageContentView.bounds.minY != minY {
                self.pageContentView.bounds.origin.y = minY
            }
        } else {
            writer.boundsOriginY(self.pageContentView, minY)
        }
    }

    /// The header carries the page's scroll for its children: its bounds origin is `minY` (−scroll), its frame stays the
    /// layout's, so hit testing and conversions are unchanged. Its children then hold screen poses, constant past the
    /// fold, and a recording keeps their keyframes only where the header changes (the header's own `bounds` key varies
    /// at every vertex instead of each child's position).
    func applyHeaderCarry(_ minY: CGFloat, writer: ProfileMotionWriter) {
        if writer.isApplying {
            if self.headerView.bounds.minY != minY {
                self.headerView.bounds.origin.y = minY
            }
        } else {
            writer.boundsOriginY(self.headerView, minY)
        }
    }

    /// A view's top in the page's content, a header child's included (the header's bounds origin carries the scroll).
    func contentShiftMinY(_ view: UIView) -> CGFloat {
        let minY = view.frame.minY
        return view.superview === self.headerView ? minY - self.headerView.bounds.minY : minY
    }

    /// The views the music island's 40 pt moves: the host's (`pageCoreContentShiftViews`: for the profile, the page content's, not the pocket, which follows the scroll), the
    /// tabs' list inside its host (the host itself stays at the origin: recorded too, it would count the scroll's
    /// change twice, 8b fix-wave 3 review N1), the header's pills under the status and the header's colours.
    var contentShiftViews: [UIView] {
        var views = self.host?.pageCoreContentShiftViews() ?? []
        views.append(contentsOf: self.headerView.pillViews.filter { !$0.isHidden })
        if let headerColorView = self.headerColorView, self.isHeaderColorShown {
            views.append(headerColorView)
        }
        return views
    }

    /// The places before a data update that brings or takes the music island (P §2.2), and the page's scroll.
    func beginContentShift() {
        self.contentShiftSnapshot = (self.contentShiftViews.map { ($0, $0.superview, self.contentShiftMinY($0)) }, self.pageScroller.offset)
    }

    /// After the update laid out at once: what was there and moved on screen slides from its old place with today's
    /// 0.3 s spring; what the update made appears in place. A pinned page's scroll moves with the content, so the
    /// scroll's own change is taken out (on screen nothing moved there).
    func commitContentShift() {
        guard let snapshot = self.contentShiftSnapshot else {
            return
        }
        self.contentShiftSnapshot = nil
        let offsetChange = self.pageScroller.offset - snapshot.offset
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)
        for (view, superview, minY) in snapshot.views where view.superview === superview && superview != nil && !view.isHidden {
            let delta = minY - self.contentShiftMinY(view) + offsetChange
            if abs(delta) > 0.5 {
                transition.animatePositionAdditive(layer: view.layer, offset: CGPoint(x: 0.0, y: delta))
            }
        }
    }

    /// The cards' colour over the screen-fixed gradient at the page's current offset. A card re-samples while any of
    /// it lies over the gradient's band, once more as it leaves it, and after every layout (`force`).
    func resampleCardBackgrounds(scroll: CGFloat, force: Bool, writer: ProfileMotionWriter = ProfileMotionWriter(.apply)) {
        // A tick of a baked motion writes no colours (the bake does).
        guard writer.isApplying || writer.isRecording else {
            return
        }
        if writer.isApplying {
            self.lastCardResampleScroll = scroll
        }
        guard let colorAtScreenY = self.cardColorAtScreenY else {
            return
        }
        // The host's cards, in its order (the profile's: leading cards, the personal channel's, the info card, the
        // stack, the edit cards).
        let cards = self.host?.pageCoreCards() ?? []
        var scrollBound: CGFloat?
        var recordingSkips: [ObjectIdentifier: Set<ObjectIdentifier>]?
        if case let .record(recording, _) = writer.mode {
            if let current = self.cardRecordingBound, current.recording === recording {
                scrollBound = current.bound
            } else {
                scrollBound = ProfileCardResampleCache.recordingScrollBound(recording.timeline)
                self.cardRecordingBound = (recording, scrollBound)
            }
            if let current = self.cardRecordingSkips, current.recording === recording {
                recordingSkips = current.skips
            } else {
                self.cardRecordingSkips = (recording, [:])
                recordingSkips = [:]
            }
        }
        #if DEBUG
        var debugRecorded = 0
        var debugSkipped = 0
        defer {
            if case .record(_, 0) = writer.mode, ProfilePageMotion.debugLogsBakes {
                NSLog("PROFILE-BAKE-CARDS recorded=%ld skipped=%ld", debugRecorded, debugSkipped)
            }
        }
        #endif
        for card in cards where !card.isHidden && card.superview != nil {
            let minY = card.frame.minY - scroll
            let key = ObjectIdentifier(card)
            let background: (CGFloat) -> UIColor = { y in
                return colorAtScreenY(minY + y)
            }
            // A card of cards (Settings' section stack: every section in one) is sampled whole, but each part on its own
            // place: a recording takes or leaves out each part as a card.
            let partsCard = card as? ProfilePageCardParts
            if writer.isApplying {
                if !self.cardResample.needsResample(key, minY: minY, force: force) {
                    continue
                }
                card.updatePageBackground(background, writer: writer)
                if let partsCard {
                    for part in partsCard.pageCardParts {
                        self.cardResample.noteSampled(part.id, minY: minY + part.minY)
                    }
                }
                continue
            }
            // A bake records every vertex (a key recorded at some only is dropped) and parks a recorded card's colours at
            // its destination: the next apply samples it again. A card below the gradient's edge at every vertex, showing
            // its below-edge colours, is left out: its colours would be the same at each.
            if let partsCard {
                // Decided at the recording's first vertex, as a single card's is (its parts are forgotten there): listing
                // the parts at every vertex was a sixth of the cards' cost.
                let skipping: Set<ObjectIdentifier>
                if let decided = recordingSkips?[key] {
                    skipping = decided
                } else {
                    let parts = partsCard.pageCardParts
                    var decided = Set<ObjectIdentifier>()
                    for part in parts {
                        if self.cardResample.skipsRecording(part.id, contentMinY: card.frame.minY + part.minY, scrollBound: scrollBound) {
                            decided.insert(part.id)
                        } else {
                            self.cardResample.forget(part.id)
                        }
                    }
                    skipping = decided
                    self.cardRecordingSkips?.skips[key] = decided
                    #if DEBUG
                    debugSkipped += decided.count
                    debugRecorded += parts.count - decided.count
                    #endif
                }
                self.cardResample.forget(key)
                partsCard.updatePageBackground(background, writer: writer, skipping: skipping)
                continue
            }
            if self.cardResample.skipsRecording(key, contentMinY: card.frame.minY, scrollBound: scrollBound) {
                #if DEBUG
                debugSkipped += 1
                #endif
                continue
            }
            #if DEBUG
            debugRecorded += 1
            #endif
            self.cardResample.forget(key)
            card.updatePageBackground(background, writer: writer)
        }
    }

    /// The gifts or their intro changed (gifts arriving, the open's start, the hand-off): only the orbits view takes
    /// them, on the inputs of the page's last pass. A full layout for it held Simulator B's main thread up to ~100 ms (debug)
    /// at each delivery and at the hand-off; while the page is lent its layout waits for the return anyway. False: no
    /// orbits view or no pass yet, the page must lay out.
    func updateGiftOrbits() -> Bool {
        guard let orbits = self.giftOrbits, let controller = self.controller else {
            return false
        }
        return orbits.update(gifts: controller.orbitGifts, intro: controller.orbitIntro)
    }
}

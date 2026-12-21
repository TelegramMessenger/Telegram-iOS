import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import ComponentFlow
import CoreList
import EdgeEffect
import ItemListUI
import PeerInfoPaneNode
import ProfileModel
import ProfileMotion
import TelegramPresentationData

/// The page every profile-like screen shares (ProfileScreen/CLAUDE.md, "The page core"; Settings v2 spec §4.2): the page
/// on CoreList's engine with its pull and release, the header and its per-frame pass baked on the page's motion, the
/// photo, the suck-in into the island, the pattern, the gifts on orbits, the music island and the club, the pocket, the
/// cards' backdrop sampling, the avatar's upload and stories, and the header's edit-mode switch. A screen's view hosts it
/// (`ProfilePageCoreHost`) and its controller serves it (`ProfilePageCoreController`); the profile's view is the first
/// host, the Settings tab the second.
final class ProfilePageCore {
    weak var host: ProfilePageCoreHost?
    weak var controller: ProfilePageCoreController?
    /// The host's account and look (`component.context`, `component.presentationData`), set at each update.
    var context: AccountContext?
    var presentationData: PresentationData?
    /// The host's peer (`component.data?.peer`): whether there is a photo to expand.
    var peer: EnginePeer?
    /// The host's peer id (`component.peerId`): the stories the avatar opens.
    var peerId: EnginePeer.Id?
    /// What the last layout drew, for the chat-title expansion's loan: the name's and status's colours, the glass's tint.
    var restColors: (name: UIColor, status: UIColor, glassTint: UIColor?)?
    #if DEBUG
    var debugStallTick = 0
    /// DEBUG: `TG_PROFILE_HEADER_CARRY=0` puts the scroll back on each header child (the comparison's control).
    static let debugHeaderCarriesScroll = ProcessInfo.processInfo.environment["TG_PROFILE_HEADER_CARRY"] != "0"
    var headerCarriesScroll = ProfilePageCore.debugHeaderCarriesScroll
    #else
    let headerCarriesScroll = true
    #endif
    var isUpdating = false

    var snapshot: ProfileSnapshot?

    /// The page's motion baked into the header (plan 3's orchestration, `ProfilePageMotion`): flights, the photo's spring,
    /// re-bakes on a layout, the drag's end of a bake.
    lazy var pageMotion: ProfilePageMotion = {
        let pageMotion = ProfilePageMotion(surface: self.pageScroller, expand: ProfileExpandChannelAdapter(motion: self.motion), pass: { [weak self] state, writer, afterLayout in
            self?.applyHeaderMotion(state: state, writer: writer, afterLayout: afterLayout)
        })
        pageMotion.isHeld = { [weak self] in
            return self?.isLentToExpansion ?? false
        }
        // The gifts' drops, recorded by the same pass, install and end with the header (the gifts' baked motion).
        pageMotion.onInstall = { [weak self] in
            self?.giftOrbits?.installMotion()
        }
        pageMotion.onRemove = { [weak self] isLeftToFinish in
            self?.giftOrbits?.endMotion(isLeftToFinish: isLeftToFinish)
        }
        // A flight that ran to its end (no catch, no halt) ends the page's motion: the host's hand-off to a pinned tab.
        pageMotion.onLanded = { [weak self] arrivalVelocity in
            self?.host?.pageCoreMotionLanded(arrivalVelocity: arrivalVelocity)
        }
        // A card a recording leaves out must show what the new pass would sample: none is, until sampled again.
        pageMotion.onPassInputsChanged = { [weak self] in
            self?.cardResample.forgetAll()
        }
        #if DEBUG
        pageMotion.onFlightStarted = { [weak self] in
            self?.controller?.debugPageFlightStarted()
        }
        pageMotion.debugExtraMilliseconds = { [weak self] in
            return self?.giftOrbits?.debugTakeMotionMilliseconds() ?? 0.0
        }
        #endif
        return pageMotion
    }()

    /// The page scrolls on CoreList's engine (render-server motion design, plan 2): `ProfilePageScroller`.
    let pageScroller: ProfilePageScroller
    /// The page's content below the header (slice 2b): the buttons, the cards and the tabs. The expanded photo
    /// moves it down through its bounds origin (`applyContentShift`), so nothing inside is re-laid out per frame.
    let pageContentView = ProfilePageContentView()
    /// The expanded photo (slice 2b), under the page's content.
    let photoView = ProfilePhotoView()
    var screenCornerRadius: CGFloat = 0.0
    /// The top's dimming over the photo (F §2.2): 150 pt, black 30 % → 12 % → clear, at `overPhoto`.
    let topDimmingView = ProfileTopDimmingView()
    /// The look over the expanded photo is on (`overPhoto` ≥ 0.5): clear glass with white keys, a light status bar,
    /// the white level (F §2.2, Decision 8).
    var isOverPhoto = false
    /// Whether the open's start on the expanded photo was decided (once, at the first layout with the peer).
    var didDecideInitialExpansion = false
    /// The peer has a photo and it fits this layout; the avatar takes taps only unscrolled (`profileAvatarTap`).
    var photoCanExpand = false
    /// The bar's glass for the look, and the one over the photo.
    var ownGlass: PeerInfoNavigationGlass = .plain
    let backdropView: ProfileBackdropView
    let headerView: ProfileHeaderView
    /// The peer's active stories (slice 2c, today's `PeerInfoScreen.swift:2657-2730`): the ring, the avatar's tap and
    /// the expanded photo's story-set indicator read them.
    var storyListContext: PeerExpiringStoryListContext?
    var storyListDisposable: Disposable?
    var storyListState: PeerExpiringStoryListContext.State?
    var storyRing: ProfileStoryRing?
    /// The stories, and (Task 4) the gallery, the avatar and the expanded photo open (slice 2c).
    var avatarActions: ProfileAvatarActions?
    /// The story viewer is preloading what it opens from the avatar: the ring spins (today's `pushLoadingStatus`).
    var isLoadingStories = false
    /// The coloured look's gradient is under the bar (`updateStatusBarStyle`).
    var hasGradient = false
    /// The soft edge under the collapsed header (F §3.7's "pocket", iOS's soft scroll edge): what passes under the
    /// title fades into the page's top colour. In the scroll view above the cards and the tabs' content, below the
    /// tab strip and the header; it moves with the scroll so it stays at the screen's top.
    let pocketView = EdgeEffectView()
    /// The band's whole height, `pocketPinnedExtension` included.
    var pocketHeight: CGFloat = 0.0
    /// How much further the band reaches once the tabs pin, over the tab strip (`profilePocketPinnedExtension`); until
    /// then it rides that much above the screen's top (`profilePocketLift`), so its clear bottom is the rest band's.
    var pocketPinnedExtension: CGFloat = 0.0
    /// A view inside the pocket kept at the screen's top whatever the lift, at the band's whole height (the chat tabs'
    /// wallpaper edge: it copies the wallpaper for the screen's top, so lifted with the pocket it showed it out of line
    /// while the reveal held on a page short of the pin).
    weak var pocketScreenFixedView: UIView?
    /// The lift of the last pass applied or played (at the model offset; the edit switch halts the page's motion
    /// before reading it): the switch slides the pocket from it.
    var shownPocketLift: CGFloat = 0.0
    /// The header's colours over a standard page (`ProfileColorExtent.header`), made by the first coloured header and
    /// kept; whether it shows now (the reveal of a chat tab's wallpaper fades it with the backdrop).
    var headerColorView: ProfileHeaderColorView?
    var isHeaderColorShown = false
    /// The same profile's colours and their edge, while it is coloured in its header only: the pattern's overlay and the
    /// bar's colour as they scroll away.
    var headerColorGradient: ProfileGradient?
    var headerColorFade: ProfileHeaderColorFade?
    /// A header-only coloured profile's colours (on the page and in the bar) have left: whole until the header's look
    /// switches to standard as it collapses (`ProfileHeaderColorLatch`), then gone, faded by the switch's 0.3 s as the
    /// title's colours are, back with the switch as it comes down. Not with the scroll (the user, 2026-12-01: "Make the
    /// colored background animate non-interactively too", reversing the earlier scroll-linked fade). Kept out of the
    /// page's pass: a bake would hold the value under the switch's fade.
    var headerColorHasLeft = false
    /// Ticks while the page flies (`updateFlightFrameLink`).
    private var flightFrameLink: SharedDisplayLinkDriver.Link?
    /// The pocket's tint (its page colour) while a header-only profile keeps its colours: none, so the soft edge lays no
    /// colour over the colours it comes in over, which scroll; it comes in on the switch that takes them away. The pocket's
    /// own alpha follows the scroll, and a release's flight crossed its 20 pt in about 25 ms: a grey band came in over
    /// the still-coloured header for the switch's 0.3 s (the user, 2026-12-01: "the edge effect color may snap").
    var pocketTintPresence: CGFloat {
        return self.headerColorFade != nil && !self.headerColorHasLeft ? 0.0 : 1.0
    }
    /// The photo opens into the standard page (a standard profile's, a header-only coloured one's): the header turns
    /// to the look over it as the photo starts to open or close, in one switch with the colours' fade.
    var photoOpensIntoStandardPage = false
    /// The scrolls at which the header is collapsed and at which the buttons are hidden too (`profileCollapse`), for
    /// the release's settle; the pin a release without velocity still owes (UIKit ignores a new target then); and the
    /// settle a release decided, which the pan's end starts.
    var collapsedScroll: CGFloat = 0.0
    var hiddenScroll: CGFloat = 0.0
    /// The coloured look's card colour at a screen y (nil on the standard look), and where each card was last
    /// re-sampled on screen.
    var cardColorAtScreenY: ((CGFloat) -> UIColor)? {
        didSet {
            self.cardResample.forgetAll()
        }
    }
    /// The club's night as the cards' and the islands' colours took it (`profileClubDimmed`), boxed for the stored
    /// sampler; the scroll their colours were last sampled at.
    let clubCardNight = ProfileClubNightBox()
    /// The cards' colours, one object per colour: each stop below the gradient's edge (and above the screen's top) asks
    /// for the same one again, at every vertex of a recording.
    let cardColorCache = ProfileCardColorCache()
    var lastCardResampleScroll: CGFloat = 0.0
    var cardResample = ProfileCardResampleCache(edgeY: ProfileGradient.edgeY)
    /// The farthest scroll of the recording the cards are recorded into, and the parts of each card of cards it leaves
    /// out, worked out at the recording's first vertex: both hold over it.
    var cardRecordingBound: (recording: MotionRecording, bound: CGFloat?)?
    var cardRecordingSkips: (recording: MotionRecording, skips: [ObjectIdentifier: Set<ObjectIdentifier>])?
    var ignoreScrolling = false
    /// The profile's motion clock (slice 2b): the photo's expansion, the pull's stretch, its overscroll past the page's
    /// end and a release's settle.
    let motion: ProfileMotion
    let motionDriver: ProfileMotionDriver
    /// The drag in progress, when it began where the pull may run (`pageWillBeginDragging`); the engine maps the drag
    /// through it (`pullDragMapping`), and its toggles come from the proposed offset of each drag frame.
    var pull: ProfilePull?
    /// The proposed offset of the pull's last drag frame (the release's `pull.end` reads it).
    var lastPullRaw: CGFloat = 0.0
    /// A drag began since the last touch landed (a lift without one re-settles the page: `pageTouchUp`).
    var didDragSinceTouchDown = false
    var pullHapticPrepared = false
    /// The one meaning of "expanded" for gestures and triggers: the target of the last `expandPhoto()` or
    /// `collapsePhoto()`. The chat's loan reads the shown value instead (`motion.value(.expand)`).
    var isPhotoExpanded = false
    /// A contact's avatar upload (slice 3b, `ProfileAvatarSetup`): it outlives edit mode (Decision 4).
    var avatarUpload: (image: UIImage, mode: ProfileAvatarEditMode, progress: ProfileAvatarUploadProgress?)?
    var musicIslandView: ProfileMusicIslandView?
    /// The wallet's balance in the music island's row, the page's (`updateBalancePill`).
    var balancePillView: ProfileHeaderPillView?
    /// The island fading out after its music left (0.2 s), until it is removed or comes back.
    var departingMusicIslandView: ProfileMusicIslandView?
    var musicIslandFadeGeneration = 0
    var contentShiftSnapshot: (views: [(view: UIView, superview: UIView?, minY: CGFloat)], offset: CGFloat)?
    var musicPulse: ProfileMusicPulseSource?
    var musicTicker: ProfileMotionTicker?
    /// The club channel (`Motion.club`): towards 1 while this peer's analysed music plays, a critically damped spring
    /// of 0.9 s in, 0.6 s out (`profileMusicClubDuration`).
    var club: (value: CGFloat, velocity: CGFloat) = (0.0, 0.0)
    /// The page's say over the dance (edit mode, search, selection fade it over 0.2 s, as the drops).
    var musicShown: CGFloat = 1.0
    /// The groove this frame: the orbits' pulse is scaled by it (`ProfileMorph.groove`).
    var musicGroove: CGFloat = 0.0
    /// The club's light over the backdrop, under the gifts and the photo (slice 8c, F §2.7).
    var clubLightView: ProfileClubLightView?
    /// Where the beat last flashed: a loan takes the avatar, and the flash fades where it was.
    var clubAvatarCenter = CGPoint()
    var clubAvatarRadius: CGFloat = 0.0
    var giftOrbits: ProfileGiftOrbitsView?
    /// The pattern behind the avatar (`ProfileHeaderPatternView`) and what it shows; nil on a standard page.
    var headerPattern: ProfileHeaderPatternView?
    var headerPatternSpec: ProfileHeaderPatternView.Pattern?
    /// The gifts' recognizer's target (`wireGifts(on:)`): a recognizer holds its target weakly.
    var giftsGestureTarget: AnyObject?
    var giftOrbitsVisible = true
    var expandHaptic: UIImpactFeedbackGenerator?
    var collapseHaptic: UIImpactFeedbackGenerator?
    /// The impact of a drag down from the expanded photo opening the gallery (today's `hapticFeedback.impact()`, medium).
    var galleryHaptic: UIImpactFeedbackGenerator?

    init() {
        self.pageScroller = ProfilePageScroller(frame: CGRect())
        // A list row's swipe options (Members' Promote, Restrict, Delete; the Saved chats' row actions; Settings v2's
        // other accounts) make a scroll view's pan wait for them; this names the page's pan as one. It drives a tab
        // linked to the page, whose own pan is then off: without the name a sideways swipe on such a row went to the page
        // at its 10 pt, before the row's 25 pt. A drag that is mostly vertical fails the row's recognizer at 10 pt, so it
        // costs the page nothing. Here, not in the scroller, whose test library has no ItemListUI.
        self.pageScroller.engine.panGestureRecognizer.name = itemListRevealListScrollPanName
        self.backdropView = ProfileBackdropView()
        self.headerView = ProfileHeaderView()
        self.motion = ProfileMotion(reduceMotion: {
            return UIAccessibility.isReduceMotionEnabled
        })
        self.motionDriver = ProfileMotionDriver(motion: self.motion)
    }

    deinit {
        self.storyListDisposable?.dispose()
    }

    /// Adds the core's views to `view` in the page's order: the backdrop behind the page, then the page; in the page's
    /// content the photo, the top dimming, the content host and, on top, the header (the scrolled header draws over the
    /// cards and the tabs; it passes the touches that are not its controls' through, `ProfileHeaderView.hitTest`); the
    /// pocket on top of the content host's views. A host adds its own content in the content host below the pocket
    /// (`pageContentView.insertSubview(_:belowSubview: pocketView)`) and its overlays above the page.
    func install(in view: UIView) {
        view.addSubview(self.pageScroller)
        // Fixed to the screen behind the scrolling page (slice 2a), as the prototype's.
        view.insertSubview(self.backdropView, belowSubview: self.pageScroller)
        self.pageScroller.contentView.addSubview(self.photoView)
        self.topDimmingView.isUserInteractionEnabled = false
        self.topDimmingView.alpha = 0.0
        self.pageScroller.contentView.addSubview(self.topDimmingView)
        self.pageScroller.contentView.addSubview(self.pageContentView)
        // On top of the page (slice 2a): the scrolled header draws over the cards and the tabs. It passes the touches that
        // are not its controls' through (`ProfileHeaderView.hitTest`).
        self.pageScroller.contentView.addSubview(self.headerView)
        self.pocketView.isUserInteractionEnabled = false
        self.pocketView.alpha = 0.0
        self.pageContentView.addSubview(self.pocketView)
        self.wirePage()
        self.wireHeader()
    }

    /// The header's and the photo's taps: the avatar (stories, the photo, the gallery), its menu, the expanded photo's
    /// middle (the gallery) and story-set indicator, VoiceOver's activate (closes the photo).
    private func wireHeader() {
        self.headerView.onAvatarTap = { [weak self] in
            self?.avatarTapped()
        }
        // The expanded photo's middle opens the gallery (slice 2c, the user's ruling); its story-set indicator, the
        // stories.
        self.photoView.onCenterTap = { [weak self] in
            self?.openGallery(fromExpandedPhoto: true)
        }
        self.photoView.onListChanged = { [weak self] in
            self?.updateAvatarHasMenu()
        }
        self.headerView.onAvatarLongPress = { [weak self] sourceView, gesture in
            guard let self, self.snapshot?.isMediaOnly != true else {
                gesture?.cancel()
                return
            }
            self.openAvatarMenu(sourceView: sourceView, gesture: gesture)
        }
        self.photoView.onOpenStories = { [weak self] in
            guard let self, let peerId = self.peerId, let list = self.photoView.listContainer else {
                return
            }
            self.avatarActions?.openStories(peerId: peerId, fromIndicatorOf: list)
        }
        self.photoView.onAccessibilityActivate = { [weak self] in
            self?.collapsePhoto()
        }
    }

    /// The page's callbacks: the scroll's step, the drag's begin and end, the release rule, the flights baked into the
    /// header, the photo's sideways pan, the touch that re-settles a caught page, the motion clock's frames.
    /// The host's frame while the page flies (`pageCoreFlightFrame`); nothing ticks on the main thread otherwise during a
    /// flight, whose motion plays on the render server.
    private func updateFlightFrameLink(isFlying: Bool) {
        if isFlying {
            if self.flightFrameLink == nil {
                self.flightFrameLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    self?.host?.pageCoreFlightFrame()
                })
            }
        } else {
            self.flightFrameLink?.invalidate()
            self.flightFrameLink = nil
        }
    }

    private func wirePage() {
        self.pageScroller.onDidScroll = { [weak self] in
            self?.pageDidScroll()
        }
        self.pageScroller.onWillBeginDragging = { [weak self] in
            self?.pageWillBeginDragging()
        }
        self.pageScroller.onDidEndDragging = { [weak self] in
            self?.pageDidEndDragging()
        }
        self.pageScroller.onMotionEnded = { [weak self] in
            self?.host?.pageCoreMotionLanded(arrivalVelocity: nil)
        }
        self.pageScroller.releaseDecision = { [weak self] state in
            return self?.pageRelease(state) ?? .automatic
        }
        self.pageScroller.onFlightChanged = { [weak self] flight in
            guard let self else {
                return
            }
            self.pageMotion.flightChanged(flight.map { ProfilePageFlight(timeline: $0.timeline, arrivalVelocity: $0.stopArrival?.velocity) })
            self.updateFlightFrameLink(isFlying: flight != nil)
        }
        self.pageScroller.onFlightBraked = { [weak self] braked in
            self?.pageMotion.flightBraked(ProfilePageFlight(timeline: braked.timeline, arrivalVelocity: braked.stopArrival?.velocity))
        }
        self.motion.onFrame = { [weak self] in
            // Only the photo's expand runs on the motion clock now; the page's offset is the engine's.
            self?.pageMotion.frame()
        }
        // A sideways drag that starts on the expanded photo pages through the photos; the page's pan does not begin.
        self.pageScroller.panShouldBegin = { [weak self] pan in
            guard let self else {
                return true
            }
            return !self.beginsPhotoPan(pan)
        }
        let touchRecognizer = ProfilePageTouchRecognizer(target: nil, action: nil)
        touchRecognizer.onTouchDown = { [weak self] in
            self?.pageTouchDown()
        }
        touchRecognizer.onTouchUp = { [weak self] in
            self?.pageTouchUp()
        }
        self.pageScroller.addGestureRecognizer(touchRecognizer)
    }

    /// The status bar's tap, when the host has no list of its own to scroll first: the page back to its top. A media-only
    /// page never leaves its stop (slice 7a review I2).
    func scrollPageToTop() {
        if self.snapshot?.isMediaOnly == true {
            return
        }
        self.pageScroller.haltMotion()
        self.pageScroller.scroll(to: 0.0)
    }
}

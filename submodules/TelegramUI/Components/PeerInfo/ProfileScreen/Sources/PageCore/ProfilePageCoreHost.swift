import Foundation
import UIKit
import Display
import TelegramCore
import ProfileModel
import PeerInfoPaneNode
import ComponentFlow

/// What a screen's view gives the page core (ProfileScreen/CLAUDE.md, "The page core"): the gates the core reads, its
/// content below the header, and the calls that must run inside the core's own order. Members are added as the core takes
/// the code that needs them (Settings v2 plan 1, Tasks 7-10).
protocol ProfilePageCoreHost: AnyObject {
    // The gates the header's pass reads (Task 7).
    /// The chat-title expansion has the header's views: nothing is laid out or baked.
    var pageCoreIsLent: Bool { get }
    var pageCoreIsEditing: Bool { get }
    /// A search, or a tab's navigation content, owns the screen.
    var pageCoreIsSearching: Bool { get }
    var pageCoreIsSelecting: Bool { get }
    /// The open tab's pinned fraction at `offset` (`headerView.panePinnedFraction` without tabs).
    func pageCorePinnedFraction(offset: CGFloat) -> CGFloat
    /// The glass views the gifts' glints light (the profile's action buttons); empty without.
    func pageCoreGlassViews() -> [UIView]
    // Called synchronously inside the pass, in its order.
    /// The cards whose background samples the backdrop where they are on screen, in the host's order.
    func pageCoreCards() -> [ProfilePageCard]
    /// The host's views the music island's content shift moves (the page content's, not the pocket).
    func pageCoreContentShiftViews() -> [UIView]
    /// After the pass, the next main-thread turn: the look over the photo changed (bar glass, status bar, relayout).
    func pageCoreOverPhotoChanged()
    /// A flight ran to its rest, or the page's motion ended: the host's hand-off (a pinned tab's velocity).
    func pageCoreMotionLanded(arrivalVelocity: CGFloat?)
    /// A display frame while the page flies on its own (a release's deceleration, a settle): the engine's model offset
    /// holds the flight's start until it ends, so what follows the content on screen reads `presentedOffset` here (the
    /// header colours' latch).
    func pageCoreFlightFrame()
    // Gestures and the photo (Task 8).
    /// A search is active (the photo does not open under it).
    var pageCoreSearchIsActive: Bool { get }
    /// The host's pin (the tabs' pinned offset); nil without tabs.
    func pageCorePinnedOffset() -> CGFloat?
    /// The page's drag goes on into a chained tab (the scroll chain's link).
    var pageCoreChainSharesDrag: Bool { get }
    /// A drag begins: the host's part (the profile's tab previews, its hand-off flag, the late posts pin).
    func pageCoreWillBeginDragging()
    /// The release decided whether the page's motion hands off at its end.
    func pageCoreReleaseDecided(handsOffAtMotionEnd: Bool)
    /// On each scroll, before the photo's check: true when the host put the page back (the loan's hold) and the step ends.
    func pageCoreHoldsScroll() -> Bool
    /// On each scroll, right before the pass (the profile's tabs' container).
    func pageCoreWillApplyScroll()
    /// The core asks for a layout (today's `state?.updated`).
    func pageCoreNeedsUpdate(transition: ComponentTransition)
    /// The photo started to open or close (`animated`) or closed at once: the host's layout for it. By default an
    /// immediate one (`pageCoreNeedsUpdate`); the profile runs its look switch where the photo opens into the standard
    /// page, so the header turns to the look over the photo in one switch with the header colours' fade.
    func pageCorePhotoNeedsUpdate(animated: Bool)
    /// The host view's bounds (where the expanded photo must fit).
    var pageCoreBoundsSize: CGSize { get }
    // Music, the avatar and stories (Task 9).
    /// In edit mode, the avatar's tap sets the host's own photo (the profile's edit session).
    var pageCoreEditSetsOwnPhoto: Bool { get }
    /// The music island and the balance pill go in the page's content above this view (the profile's action buttons).
    var pageCoreIslandAnchorView: UIView? { get }
    /// The club dimmed the backdrop: the host's islands' portal source takes the new colours (the profile's tab strip).
    func pageCoreUpdateIslandSource(look: ProfileLook, colors: [UIColor], locations: [CGFloat])
    /// The stories' state arrived: whether a relayout may run now (the profile's layout gate absorbs re-entry).
    func pageCoreShouldRelayOutNow() -> Bool
}

extension ProfilePageCoreHost {
    func pageCorePhotoNeedsUpdate(animated: Bool) {
        self.pageCoreNeedsUpdate(transition: .immediate)
    }
}

/// A card whose background is sampled from the backdrop where it is on screen (`resampleCardBackgrounds`), through the
/// pass's writer so a bake records it at every vertex.
protocol ProfilePageCard: UIView {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter)
}

extension ProfileInfoCardView: ProfilePageCard {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter) {
        self.updateBackground(background, writer: writer)
    }
}

/// A card made of cards, each sampled on its own place (Settings' section stack): a recording leaves out the parts it
/// cannot change (`resampleCardBackgrounds`).
protocol ProfilePageCardParts: ProfilePageCard {
    /// The visible parts and their tops in the card.
    var pageCardParts: [(id: ObjectIdentifier, minY: CGFloat)] { get }
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter, skipping: Set<ObjectIdentifier>)
}

extension ProfileSectionStackView: ProfilePageCardParts {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter) {
        self.updateBackground(background, writer: writer)
    }

    var pageCardParts: [(id: ObjectIdentifier, minY: CGFloat)] {
        return self.backgroundParts
    }

    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter, skipping: Set<ObjectIdentifier>) {
        self.updateBackground(background, writer: writer, skipping: skipping)
    }
}

extension ProfileLeadingCardView: ProfilePageCard {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter) {
        self.updateBackground(background, writer: writer)
    }
}

extension ProfilePersonalChannelCardView: ProfilePageCard {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter) {
        self.updateBackground(background, writer: writer)
    }
}

extension ProfileEditFieldsView: ProfilePageCard {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter) {
        self.updateBackground(background, writer: writer)
    }
}

extension ProfileEditCardView: ProfilePageCard {
    func updatePageBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter) {
        self.updateBackground(background, writer: writer)
    }
}

/// What a screen's controller gives the page core: the gifts and their intro, the music, the avatar's setup and menus,
/// the bar's appearance and the status bar, and the routing of the core's actions.
protocol ProfilePageCoreController: AnyObject {
    var musicHandler: ProfileMusicHandler? { get }
    var orbitGifts: [ProfileGiftOrbitsView.Gift] { get }
    var showsOrbitGifts: Bool { get }
    var orbitIntro: ProfileOrbitIntro { get }
    func startOrbitIntro(open: ProfileGiftIntroTiming.Open)
    func landOrbitIntro(relayout: Bool)
    var avatarSetup: ProfileAvatarSetup? { get }
    /// The avatar's menu (none on the Settings tab: no avatar long press there, as today).
    var pageMenuPresenter: ProfileMenuPresenter? { get }
    var avatarInitiallyExpanded: Bool { get }
    /// The chat the page describes when it is a thread's (`actionEnvironment.thread`).
    var pageThread: ChatReplyThreadMessage? { get }
    var isPageLayingOut: () -> Bool { get }
    func updateAppearance(glass: PeerInfoNavigationGlass, animated: Bool, duration: Double)
    func fadeAppearance(to glass: PeerInfoNavigationGlass, duration: Double, readaptsGlass: Bool)
    func updateStatusBar(isLight: Bool)
    /// The core's actions (a unique gift, the wallet, the photo's setup, a topic's pack), today's `ProfileAction` values.
    func pageCoreRoute(_ action: ProfileAction, source: ProfileActionSource)
    #if DEBUG
    /// A page flight started (`TG_PROFILE_GIFTS_CHANGE_ON_FLING`).
    func debugPageFlightStarted()
    #endif
}

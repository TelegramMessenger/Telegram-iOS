import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import AvatarComponent
import AvatarNode
import EmojiStatusComponent
import PeerInfoRatingComponent
import AvatarStoryIndicatorComponent
import ContextUI
import ProfileModel
import AppBundle
import TelegramStringFormatting
import ImageBlur
import PeerInfoPaneNode

final class ProfileHeaderView: UIView {
    struct Colors: Equatable {
        var name: UIColor
        var status: UIColor
        var premiumBadge: UIColor
        var levelBackground: UIColor
        var levelForeground: UIColor
        /// The pills ("when?" here, Balance on the page): their fill, text and the wallet icon's tint.
        var pillFill: UIColor
        var pillText: UIColor
        var pillIcon: UIColor
        /// "when?"'s glass, as the music island's and the balance's (the user, 2026-11-16: "when? тоже стеклянная
        /// кнопка"): tinted with the header's colour at its row on a coloured page, untinted on a standard one.
        var pillGlass: ProfileHeaderPillView.Background
    }

    /// The pills' content, measured by the screen for the layout.
    struct Pills {
        var statusBadge: (text: NSAttributedString, accessibilityLabel: String)?
    }

    /// The overflow's dissolve (F §2.4, Name.swift:55-56).
    static let nameFadeWidth: CGFloat = 26.0
    static let badgeGap: CGFloat = 6.0
    static let largeBadgeSize: CGFloat = 30.0
    static let emojiStatusBadgeSize: CGFloat = 24.0

    private let avatar = ComponentView<Empty>()
    /// The avatar as the chat's expansion lends it: framed to the circle on screen, the 120 pt avatar inside scaled to
    /// it (slice 2a's suction), so its bounds are always its on-screen size.
    let avatarContainer = ContextControllerSourceView()
    /// The avatar's beat (slice 8c, `Club.swift:75-104`): a scale about its centre over everything inside it (the photo,
    /// the upload, the story ring), as a sublayer transform, which neither the layout nor the scroll writes.
    func setAvatarBeat(_ scale: CGFloat) {
        let transform = scale == 1.0 ? CATransform3DIdentity : CATransform3DMakeScale(scale, scale, 1.0)
        if CATransform3DEqualToTransform(self.avatarContainer.layer.sublayerTransform, transform) {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.avatarContainer.layer.sublayerTransform = transform
        CATransaction.commit()
    }

    /// A contact's custom avatar uploading over the avatar (slice 3b), scaled with it.
    private var avatarUploadView: ProfileAvatarUploadView?
    /// The avatar's soft copy (blurred 12 pt, 45 % black; F §3.7's `Art.avatarSoft`), crossfaded in as it is drawn into
    /// the island. Rendered once per avatar, when the suction first needs it.
    private let softCopyView = UIImageView()
    /// The soft copy's fade-in when the round avatar takes over from the closing photo; its own alpha follows the scroll.
    private let softCopyRevealView = UIView()
    private var softCopyPeer: EnginePeer?
    private var softCopyIsValid = false
    /// The island's black bridge and the photo's darkening (`ProfileSuctionView`), over the avatar.
    let suctionView = ProfileSuctionView()
    /// The name's lines, in a view framed to them: the chat's expansion lends the name as one label. The lines sit in
    /// `nameContent`, which the scroll scales, so the container's bounds are the name's on-screen size.
    let nameContainer = UIView()
    private let nameContent = UIView()
    /// The one-line 17 pt title that replaces a name block that cannot scale into the bar's title (two lines, an
    /// overflow, wider than the bar's room), inside `nameContainer` so a loan carries it.
    let titleLineLabel = ProfileTintText()
    private let titleLineMask = CAGradientLayer()
    /// The status as the chat's expansion lends it, with the label scaled inside.
    let statusContainer = UIView()
    /// The open tab's status ("3 photos"), which replaces the status in the collapsed title once the tabs pin (today's
    /// panel subtitle); beside `statusLabel`, sharing its scale.
    let paneStatusLabel = ProfileTintText()
    private var paneStatusKey: PeerInfoPaneKey?
    private var paneStatusText: String?
    private var statusColor: UIColor = .white
    /// What the per-scroll pass fades the two statuses by: the snapshot's status text, the tabs' pinned fraction (0 → 1
    /// over the 32 pt before they pin).
    var statusTextForFade: String = ""
    var panePinnedFraction: CGFloat = 0.0
    /// The last layout's rest geometry, for the per-scroll pass (`scroll` is overwritten there).
    var restGeometry: ProfileCollapseInput?
    /// Where each view the scroll moves stands at rest, in the header's coordinates (the screen's at scroll 0).
    private struct Rest {
        var avatarFrame = CGRect()
        var nameFrame = CGRect()
        var statusFrame = CGRect()
        var bandMidX: CGFloat = 0.0
        var markCenters: [ObjectIdentifier: CGPoint] = [:]
        var levelCenter: CGPoint?
        var levelBaseScale: CGFloat = 1.0
        var pillCenters: [ObjectIdentifier: CGPoint] = [:]
    }
    private var rest = Rest()
    /// The last pass left every view it moves at its rest place (`profileHeaderIsAtRest`: no scroll, no stretch, no
    /// photo shift), so a layout may animate them.
    private var isAtRest = true
    /// Search owns the bar's row (either search): the scrolled title, its followers and the suction overlay are hidden,
    /// as today's search hides the title.
    var hidesTitleForSearch = false
    /// The expanded photo is drawn instead of the round avatar (slice 2b).
    var hidesAvatarForPhoto = false {
        didSet {
            if oldValue && !self.hidesAvatarForPhoto {
                // The round avatar takes over from the photo closing on a scrolled page, its soft copy already at the
                // scroll's alpha: it fades in rather than pops, as the island's suction does over the photo's last quarter
                // (2b's deferred hand-over, between 27 and 135 pt). An explicit animation: this is set inside the header's
                // pass, whose transaction disables actions, and a block animation there adds none (the wave's review).
                self.softCopyRevealView.alpha = 1.0
                self.softCopyRevealView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
        }
    }
    /// The story viewer has the avatar while it flies (slice 2c).
    var hidesAvatarForStories = false
    /// The peer's story ring (slice 2c): `AvatarStoryIndicatorComponent` inside the avatar's square, the photo shrunk
    /// inside it (`ProfileStoryRingMetrics`, `AvatarNode`'s geometry). It rides the avatar's per-tick transform.
    private var storyRingView: ComponentView<Empty>?
    private var storyRingScale: CGFloat = 1.0
    /// How much of the island's suction shows (`profileSuctionVisibility`): less while the photo closes over the avatar.
    var suctionVisibility: CGFloat = 1.0
    /// The circle the suction draws instead of the round avatar's, on screen: the photo's while it closes on a scrolled
    /// page, so the bridge and the darkening sit on the photo, not on the smaller avatar inside it.
    var suctionCircle: CGRect?
    /// A tap on the round avatar expands the photo (today's): the avatar takes taps while the page says it can.
    var onAvatarTap: (() -> Void)?
    var avatarTakesTaps = false
    /// The avatar's long press (slice 2c, today's `displayAvatarContextMenu`): its menu, with the source view and the
    /// gesture (nil from VoiceOver's More). `avatarHasMenu`: the menu has entries (a photo that is not personal).
    var onAvatarLongPress: ((UIView, ContextGesture?) -> Void)?
    var avatarHasMenu = false {
        didSet {
            if self.avatarHasMenu != oldValue {
                self.updateAvatarAccessibilityActions()
            }
        }
    }
    private var avatarMoreAction: UIAccessibilityCustomAction?
    private var avatarMoreLabel: String?
    private var nameLabels: [ProfileTintText] = []
    private var nameMasks: [CAGradientLayer] = []
    private let badge = ComponentView<Empty>()
    /// The name's emoji status, else its badge (the Premium star): Settings' Set Emoji Status row and link open the status
    /// picker there (today's anchor: the credibility icon, the status when one is set).
    var badgeView: UIView? {
        if let view = self.statusMark.view, !view.isHidden, view.superview != nil {
            return view
        }
        if let view = self.badge.view, !view.isHidden, view.superview != nil {
            return view
        }
        return nil
    }
    /// The custom-emoji marks' files the opening read (`ProfileScreenInitialData.markFiles`), by file id: a mark whose file
    /// is here draws in the header's first layout; any other is resolved by its component, a lookup and a first frame later.
    var markFiles: [Int64: TelegramMediaFile] = [:]

    /// A mark's custom emoji: its file when the opening read it, else its id.
    private func markEmoji(_ fileId: Int64) -> EmojiStatusComponent.AnimationContent {
        if let file = self.markFiles[fileId] {
            return .file(file: file)
        }
        return .customEmoji(fileId: fileId)
    }

    /// The emoji status's slot (right of the name, before `badge`) and the verifier's icon (left of the name): today's
    /// three slots.
    private let statusMark = ComponentView<Empty>()
    private let verificationMark = ComponentView<Empty>()
    let statusLabel = ProfileTintText()
    private let level = ComponentView<Empty>()
    /// The colours last applied: a change under an animated transition is a theme update (a coloured profile's look
    /// switch as its tabs pin), whose colours animate as properties.
    private var appliedColors: Colors?
    /// The transition the open tab's status takes its colour with (the update's, while it runs).
    private var statusColorTransition: ComponentTransition = .immediate
    /// The name's badge was tapped (a Premium star or an emoji status), with the badge's view.
    var onBadgeTap: ((UIView) -> Void)?
    var onLevelTap: (() -> Void)?
    var onStatusBadgeTap: (() -> Void)?
    /// A forum topic's subtitle pill (slice 5d): the group's chat.
    var onStatusTap: (() -> Void)?
    /// Settings' "+phone • @username" line (Settings v2): a long press opens its copy menu, with the line's view (today's
    /// `displayCopyContextMenu`, whose hit target is the raw subtitle container). The line takes touches only while set.
    var onStatusLongPress: ((UIView) -> Void)? {
        didSet {
            if self.onStatusLongPress != nil, self.statusLongPress == nil {
                let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.statusLongPressed(_:)))
                self.statusContainer.addGestureRecognizer(recognizer)
                self.statusLongPress = recognizer
                self.statusContainer.isUserInteractionEnabled = true
            } else if self.onStatusLongPress == nil, let recognizer = self.statusLongPress {
                self.statusContainer.removeGestureRecognizer(recognizer)
                self.statusLongPress = nil
                self.statusContainer.isUserInteractionEnabled = false
            }
        }
    }
    private var statusLongPress: UILongPressGestureRecognizer?
    /// A forum topic's icon in the avatar's place (today's `EmojiStatusComponent`, `PeerInfoAvatarTransformContainerNode
    /// .swift:366-405`).
    private var topicIcon: ComponentView<Empty>?
    /// A forum topic's subtitle as today's button (`PeerInfoHeaderNode.swift:1569-1625`): the text's frame inset 8 × 4,
    /// 12 pt wider for the arrow, fully rounded.
    private var statusPill: HighlightTrackingButton?
    private var statusPillArrow: ProfileTintImageView?
    /// The topic pill's arrow, white, to tint.
    private static let statusPillArrowImage: UIImage? = UIImage(bundleImageName: "Item List/DisclosureArrow").flatMap { generateTintedImage(image: $0, color: .white) }
    /// The pill's press (today's 0.4), and the last pass's status fade and title fraction, to re-apply it.
    private var statusPressAlpha: CGFloat = 1.0
    private var lastStatusFadeAlpha: CGFloat = 1.0
    private var lastTitleFraction: CGFloat = 0.0
    /// A forum topic's header: its icon follows the avatar's circle, and the island's suction and soft copy are off
    /// (today's turns the island effect off for a thread, `PeerInfoHeaderNode.swift:2064`).
    private var isTopic = false
    private var statusBadgeView: ProfileHeaderPillView?

    var avatarView: UIView? {
        return self.avatar.view
    }

    /// The avatar's corner radius over its side: 0.5 round, 0.25 a forum's rounded square (today's `cornerFraction`,
    /// `PeerInfoAvatarTransformContainerNode.swift:415`): the photo's expansion starts from it, the chat's expansion flies
    /// it, and the story ring and the upload's progress take its shape.
    private(set) var avatarCornerFraction: CGFloat = 0.5

    /// The views beside the name and the status that move with them (the badge, the level).
    var nameFollowers: [UIView] {
        return [self.verificationMark.view, self.statusMark.view, self.badge.view].compactMap { view in
            guard let view, !view.isHidden else {
                return nil
            }
            return view
        }
    }

    /// The room the marks take before and after the name, each with its gap: the verifier's icon and 4 pt on the left;
    /// on the right the emoji status (6 pt after the name) and the credibility mark (4 pt after the status, or 6 after
    /// the name).
    static func markRooms(_ snapshot: ProfileSnapshot) -> (left: CGFloat, right: CGFloat) {
        let left: CGFloat = snapshot.verificationIconFileId != nil ? ProfileHeaderView.emojiStatusBadgeSize + 4.0 : 0.0
        var right: CGFloat = 0.0
        if snapshot.emojiStatusFileId != nil {
            right += ProfileHeaderView.badgeGap + ProfileHeaderView.emojiStatusBadgeSize
        }
        let credibilitySize = ProfileHeaderView.badgeSize(snapshot.badge)
        if credibilitySize > 0.0 {
            right += (right > 0.0 ? 4.0 : ProfileHeaderView.badgeGap) + credibilitySize
        }
        return (left, right)
    }

    /// The level, which rides the status in the chat's expansion and cross-fades with it (the chat's status shows none),
    /// as the pills ride it fading with the list (today's `expansionStatusFollowerViews`).
    var levelViews: [UIView] {
        if let view = self.level.view, !view.isHidden {
            return [view]
        }
        return []
    }

    /// The status's pill ("when?"), which also fades with the list in the chat's expansion (today's
    /// `expansionDecorationViews`). The balance is the page's (`ProfileScreenComponent.balancePillView`): it is not the
    /// status's, and rides the page as the music island does (the user, 2026-11-16).
    var pillViews: [UIView] {
        return [self.statusBadgeView as UIView?].compactMap { $0 }
    }

    /// The docked title's place moved by `dx` (`ProfileCollapse.titleShift`, a new room beside the bar's keys): what rides
    /// it (the name and the status, their marks, the level and the pill) slides there from where it was, over `duration`.
    /// Additive, so it adds to whatever the page's pass writes or plays meanwhile.
    func animateTitleShift(by dx: CGFloat, duration: Double) {
        let views: [UIView] = [self.nameContainer, self.statusContainer] + self.nameFollowers + self.levelViews + self.pillViews
        for view in views {
            view.layer.animate(from: NSValue(cgPoint: CGPoint(x: -dx, y: 0.0)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.avatarContainer)
        let avatarTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.avatarTapGesture(_:)))
        self.avatarContainer.addGestureRecognizer(avatarTapRecognizer)
        self.avatarContainer.isGestureEnabled = false
        self.avatarContainer.activated = { [weak self, weak avatarTapRecognizer] gesture, _ in
            // The long press wins over the tap it began as (today's `PeerInfoAvatarTransformContainerNode`).
            avatarTapRecognizer?.isEnabled = false
            avatarTapRecognizer?.isEnabled = true
            guard let self, let onAvatarLongPress = self.onAvatarLongPress else {
                gesture.cancel()
                return
            }
            onAvatarLongPress(self.avatarContainer, gesture)
        }
        self.softCopyView.alpha = 0.0
        self.softCopyView.isUserInteractionEnabled = false
        // A zero frame at the container's origin: the copy keeps the container's coordinates; only the reveal's alpha is
        // added.
        self.softCopyRevealView.isUserInteractionEnabled = false
        self.softCopyRevealView.addSubview(self.softCopyView)
        self.avatarContainer.addSubview(self.softCopyRevealView)
        self.suctionView.isHidden = true
        self.addSubview(self.suctionView)
        self.nameContainer.isUserInteractionEnabled = false
        self.nameContainer.addSubview(self.nameContent)
        self.titleLineLabel.alpha = 0.0
        self.titleLineMask.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.titleLineMask.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.titleLineMask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        self.nameContainer.addSubview(self.titleLineLabel)
        self.addSubview(self.nameContainer)
        self.statusContainer.isUserInteractionEnabled = false
        self.statusContainer.addSubview(self.statusLabel)
        self.paneStatusLabel.alpha = 0.0
        self.statusContainer.addSubview(self.paneStatusLabel)
        self.addSubview(self.statusContainer)
    }

    /// The header lies over the page's buttons and cards: only its controls take touches (a pan that starts on the name
    /// still scrolls the page).
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // A topic's pill takes its whole area, beyond the status's frame (its arrow and edges; review I3).
        if self.isUserInteractionEnabled, !self.isHidden, self.alpha > 0.01, self.statusContainer.superview === self, let statusPill = self.statusPill, !statusPill.isHidden, statusPill.alpha > 0.01, statusPill.point(inside: self.convert(point, to: statusPill), with: event) {
            return statusPill
        }
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        if (result === self.avatarContainer || result === self.avatar.view || (self.topicIcon?.view.map { result.isDescendant(of: $0) } ?? false)) && self.avatarTakesTaps && self.onAvatarTap != nil {
            return self.avatarContainer
        }
        // Settings' status line takes its long press while it shows (it fades as the name becomes the bar's title).
        if self.statusLongPress != nil, (result === self.statusContainer || result.isDescendant(of: self.statusContainer)), self.statusLabel.alpha > 0.01 {
            return self.statusContainer
        }
        if result === self || result === self.avatarContainer || result === self.avatar.view || result === self.nameContainer || result === self.statusContainer {
            return nil
        }
        return result
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func statusPillTapped() {
        self.onStatusTap?()
    }

    @objc private func statusLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        if case .began = recognizer.state {
            self.onStatusLongPress?(self.statusContainer)
        }
    }

    /// The pill (fill and arrow) fades as the name becomes the bar's title, as today's button does (`PeerInfoHeaderNode
    /// .swift:1938-1945`); the text stays; a press dims both.
    private func applyStatusPillAlpha() {
        guard let pill = self.statusPill else {
            return
        }
        pill.alpha = self.lastStatusFadeAlpha * max(0.0, 1.0 - self.lastTitleFraction) * self.statusPressAlpha
        self.statusLabel.alpha = self.lastStatusFadeAlpha * self.statusPressAlpha
    }

    /// VoiceOver's More on the avatar opens its menu while the menu is available (today's custom action).
    private func updateAvatarAccessibilityActions() {
        guard let avatarView = self.avatar.view else {
            return
        }
        if self.avatarHasMenu, let label = self.avatarMoreLabel {
            let action: UIAccessibilityCustomAction
            if let current = self.avatarMoreAction, current.name == label {
                action = current
            } else {
                action = UIAccessibilityCustomAction(name: label, actionHandler: { [weak self] _ in
                    guard let self, self.avatarContainer.isGestureEnabled, let onAvatarLongPress = self.onAvatarLongPress else {
                        return false
                    }
                    onAvatarLongPress(self.avatarContainer, nil)
                    return true
                })
                self.avatarMoreAction = action
            }
            avatarView.accessibilityCustomActions = [action]
        } else {
            avatarView.accessibilityCustomActions = nil
        }
    }

    @objc private func avatarTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state, self.avatarTakesTaps {
            self.onAvatarTap?()
        }
    }

    static func nameAttributes(color: UIColor) -> [NSAttributedString.Key: Any] {
        return [.font: Font.semibold(28.0), .foregroundColor: color]
    }

    static func statusAttributes(color: UIColor, fontSize: CGFloat = 17.0) -> [NSAttributedString.Key: Any] {
        return [.font: Font.regular(fontSize), .foregroundColor: color]
    }

    static func measure(_ text: String, attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        return ceil(NSAttributedString(string: text, attributes: attributes).boundingRect(with: CGSize(width: 10000.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil).width)
    }

    static func badgeSize(_ badge: ProfileBadge?) -> CGFloat {
        switch badge {
        case .none:
            return 0.0
        case .premium, .verified:
            return largeBadgeSize
        case .emojiStatus:
            return emojiStatusBadgeSize
        case .fake, .scam:
            return largeBadgeSize
        }
    }

    /// The name's lines for `maxWidth`, for the layout's line count.
    static func nameLines(snapshot: ProfileSnapshot, maxWidth: CGFloat) -> ProfileNameLines {
        let attributes = ProfileHeaderView.nameAttributes(color: .white)
        let rooms = ProfileHeaderView.markRooms(snapshot)
        let badgeRoom = rooms.left + rooms.right
        return ProfileNameLines.make(title: snapshot.title, maxWidth: maxWidth, badgeRoom: badgeRoom, measure: { ProfileHeaderView.measure($0, attributes: attributes) })
    }

    func update(context: AccountContext, peer: EnginePeer?, snapshot: ProfileSnapshot, nameLines: ProfileNameLines, layout: ProfileHeaderLayout, bandMinX: CGFloat, bandWidth: CGFloat, titleMaxWidth: CGFloat, colors: Colors, pills: Pills, theme: PresentationTheme, strings: PresentationStrings, motionIsBaked: Bool, transition: ComponentTransition) {
        // The views the scroll moves are laid out at rest here, through bounds and centre with identity transforms; the
        // page's per-scroll pass (`applyCollapse`) runs right after. A layout animates them only while they stand at
        // rest, so an animation never runs from a scrolled, stretched or shifted pose to the rest one. Content (the
        // level's colours over the photo) takes the caller's transition.
        // Nor while the page's motion is baked (`motionIsBaked`): the bake parks every model at the motion's end, where
        // nothing shows yet, and an animation from that model, added over the bake's keyframes, played instead of them.
        // As the photo opened on a coloured profile, whose look switch lays the page out animated, the name flew from
        // its open place towards the rest and snapped back when a later layout removed that animation (2026-12-03).
        let contentTransition = transition
        let transition = self.isAtRest && !motionIsBaked ? transition : .immediate
        // An animated theme update (a coloured profile's look switch as its tabs pin) runs every colour as a property,
        // with no cross-fade and no snapshot (the user, 2026-11-14): the text's multiply colour (`ProfileTintText`), the
        // marks' tint (their custom emoji, the Premium star), the level's contents. The colours take the update's own
        // transition even while the views stand away from rest, where the geometry takes none.
        let colorsChanged = self.appliedColors.map { $0 != colors } ?? false
        let colorTransition: ComponentTransition = colorsChanged ? contentTransition : .immediate
        let markTransition: ComponentTransition = colorsChanged ? contentTransition : transition
        self.statusColorTransition = colorTransition
        self.appliedColors = colors
        self.rest = Rest()
        self.rest.bandMidX = bandMinX + bandWidth / 2.0

        // Avatar. A forum's (or a monoforum's) is a rounded square, by the peer shown, as today's
        // (`PeerInfoAvatarTransformContainerNode.swift:409`): a forum's Saved sub-chat too, whose page has no group.
        var isForumShape = false
        if case let .channel(channel) = peer, channel.isForumOrMonoForum {
            isForumShape = true
        }
        let cornerFraction: CGFloat = isForumShape ? 0.25 : 0.5
        if cornerFraction != self.avatarCornerFraction {
            // The soft copy is clipped to the avatar's shape.
            self.softCopyIsValid = false
        }
        self.avatarCornerFraction = cornerFraction
        let avatarSize = self.avatar.update(
            transition: transition,
            // A deleted account has no letters: today's ghost icon, as `PeerInfoAvatarTransformContainerNode`.
            // A forum's avatar is a rounded rect, as today's (`PeerInfoHeaderNode.swift:735-738`).
            component: AnyComponent(AvatarComponent(context: context, theme: theme, peer: peer, clipStyle: isForumShape ? .roundedRect : .round, overrideImage: ProfileHeaderView.avatarOverride(snapshot), size: layout.avatarFrame.size)),
            environment: {},
            containerSize: layout.avatarFrame.size
        )
        self.avatarContainer.transform = .identity
        transition.setBounds(view: self.avatarContainer, bounds: CGRect(origin: CGPoint(), size: layout.avatarFrame.size))
        transition.setPosition(view: self.avatarContainer, position: CGPoint(x: layout.avatarFrame.midX, y: layout.avatarFrame.midY))
        self.avatarContainer.isHidden = false
        self.rest.avatarFrame = layout.avatarFrame
        if let avatarView = self.avatar.view {
            if avatarView.superview == nil {
                self.avatarContainer.addSubview(avatarView)
            }
            // Today's label (`PeerInfoHeaderNode`); the photo's taps and menu are slice 2c's.
            avatarView.isAccessibilityElement = true
            avatarView.accessibilityLabel = strings.Privacy_ProfilePhoto
            avatarView.accessibilityTraits = .image
            if self.avatarMoreLabel != strings.Common_More {
                self.avatarMoreLabel = strings.Common_More
                self.updateAvatarAccessibilityActions()
            }
            avatarView.transform = .identity
            transition.setBounds(view: avatarView, bounds: CGRect(origin: CGPoint(), size: avatarSize))
            transition.setPosition(view: avatarView, position: CGPoint(x: avatarSize.width / 2.0, y: avatarSize.height / 2.0))
            if avatarView !== self.avatarContainer.subviews.first {
                self.avatarContainer.insertSubview(avatarView, at: 0)
            }
        }
        // A forum topic: its icon covers the avatar, which stays hidden (today's hides the avatar node).
        self.isTopic = snapshot.group?.topic != nil
        if let topic = snapshot.group?.topic {
            let iconView = self.topicIcon ?? ComponentView<Empty>()
            self.topicIcon = iconView
            let content: EmojiStatusComponent.Content
            switch topic.icon {
            case .general:
                content = .image(image: PresentationResourcesChat.chatGeneralThreadIcon(theme), tintColor: nil)
            case let .emoji(fileId):
                content = .animation(content: .customEmoji(fileId: fileId), size: layout.avatarFrame.size, placeholderColor: theme.list.mediaPlaceholderColor, themeColor: theme.list.itemAccentColor, loopMode: .forever)
            case let .letter(letter, color):
                content = .topic(title: letter, color: color, size: layout.avatarFrame.size)
            }
            let _ = iconView.update(
                transition: .immediate,
                component: AnyComponent(EmojiStatusComponent(context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer, content: content, isVisibleForAnimations: true, action: nil)),
                environment: {},
                containerSize: layout.avatarFrame.size
            )
            if let view = iconView.view {
                if view.superview == nil {
                    self.avatarContainer.addSubview(view)
                }
                view.transform = .identity
                view.bounds = CGRect(origin: CGPoint(), size: layout.avatarFrame.size)
                view.center = CGPoint(x: layout.avatarFrame.width / 2.0, y: layout.avatarFrame.height / 2.0)
                view.isAccessibilityElement = true
                view.accessibilityLabel = topic.title
                view.accessibilityTraits = .image
            }
            self.avatar.view?.isHidden = true
        } else {
            if let iconView = self.topicIcon {
                self.topicIcon = nil
                iconView.view?.removeFromSuperview()
            }
            self.avatar.view?.isHidden = false
        }
        // Another peer (or another photo) makes the soft copy stale: it is rendered again when the suction needs it.
        if peer != self.softCopyPeer {
            self.softCopyPeer = peer
            self.softCopyIsValid = false
            self.softCopyView.image = nil
        }
        self.softCopyView.transform = .identity
        self.softCopyView.alpha = 0.0
        self.softCopyView.bounds = CGRect(origin: CGPoint(), size: layout.avatarFrame.size)
        self.softCopyView.center = CGPoint(x: layout.avatarFrame.width / 2.0, y: layout.avatarFrame.height / 2.0)
        self.suctionView.isHidden = true

        // Name.
        let lineCount = nameLines.lines.count
        while self.nameLabels.count > lineCount {
            self.nameLabels.removeLast().removeFromSuperview()
            self.nameMasks.removeLast()
        }
        while self.nameLabels.count < lineCount {
            let label = ProfileTintText()
            self.nameContent.addSubview(label)
            self.nameLabels.append(label)
            let mask = CAGradientLayer()
            mask.startPoint = CGPoint(x: 0.0, y: 0.5)
            mask.endPoint = CGPoint(x: 1.0, y: 0.5)
            mask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            self.nameMasks.append(mask)
        }

        let badgeSize = ProfileHeaderView.badgeSize(snapshot.badge)
        let rooms = ProfileHeaderView.markRooms(snapshot)
        var firstLineMinX: CGFloat = 0.0
        var firstLineCenterY: CGFloat = layout.nameCenterY
        let windowMinX = bandMinX + (bandWidth - layout.nameMaxWidth) / 2.0
        let lineHeight = ProfileHeaderMetrics.nameLineHeight
        var lastLineMaxX: CGFloat = 0.0
        var lastLineCenterY: CGFloat = layout.nameCenterY
        var lineFrames: [CGRect] = []
        for (index, line) in nameLines.lines.enumerated() {
            let label = self.nameLabels[index]
            label.update(text: NSAttributedString(string: line.text, attributes: ProfileHeaderView.nameAttributes(color: colors.name)), color: colors.name, transition: colorTransition)
            let isLast = index == lineCount - 1
            let leftRoom = index == 0 ? rooms.left : 0.0
            let rightRoom = isLast ? rooms.right : 0.0
            let available = layout.nameMaxWidth - leftRoom - rightRoom
            let centerY = layout.nameCenterY - CGFloat(lineCount - 1) * lineHeight / 2.0 + CGFloat(index) * lineHeight
            let frame: CGRect
            if line.width > available {
                // Overflow: left-aligned in the window, clipped, dissolving over its last 26 pt.
                frame = CGRect(x: windowMinX + leftRoom, y: centerY - lineHeight / 2.0, width: available, height: lineHeight)
                let mask = self.nameMasks[index]
                mask.frame = CGRect(origin: CGPoint(), size: frame.size)
                let fadeStart = max(0.0, (available - ProfileHeaderView.nameFadeWidth) / max(1.0, available))
                mask.locations = [0.0, NSNumber(value: Double(fadeStart)), 1.0]
                label.layer.mask = mask
            } else {
                let minX = profileNameLineMinX(lineWidth: line.width, leftRoom: leftRoom, rightRoom: rightRoom, centerX: bandMinX + bandWidth / 2.0)
                frame = CGRect(x: minX, y: centerY - lineHeight / 2.0, width: line.width, height: lineHeight)
                label.layer.mask = nil
            }
            lineFrames.append(frame)
            if index == 0 {
                firstLineMinX = frame.minX
                firstLineCenterY = centerY
            }
            if isLast {
                lastLineMaxX = frame.maxX
                lastLineCenterY = centerY
            }
        }
        let nameFrame = lineFrames.dropFirst().reduce(lineFrames.first ?? CGRect(x: bandMinX + bandWidth / 2.0, y: layout.nameCenterY, width: 0.0, height: 0.0)) { $0.union($1) }
        self.rest.nameFrame = nameFrame
        transition.setBounds(view: self.nameContainer, bounds: CGRect(origin: CGPoint(), size: nameFrame.size))
        transition.setPosition(view: self.nameContainer, position: CGPoint(x: nameFrame.midX, y: nameFrame.midY))
        self.nameContent.transform = .identity
        self.nameContent.alpha = 1.0
        transition.setBounds(view: self.nameContent, bounds: CGRect(origin: CGPoint(), size: nameFrame.size))
        transition.setPosition(view: self.nameContent, position: CGPoint(x: nameFrame.width / 2.0, y: nameFrame.height / 2.0))
        for (index, frame) in lineFrames.enumerated() {
            transition.setFrame(view: self.nameLabels[index], frame: frame.offsetBy(dx: -nameFrame.minX, dy: -nameFrame.minY))
        }

        // VoiceOver reads the name as the screen's title, with the mark drawn beside it (today's, PeerInfoHeaderNode).
        var nameAccessibilityLabel = snapshot.title
        switch snapshot.badge {
        case .verified:
            nameAccessibilityLabel += ", \(strings.VoiceOver_Common_Verified)"
        case .premium:
            nameAccessibilityLabel += ", \(strings.Premium_Premium)"
        case .fake:
            nameAccessibilityLabel += ", \(strings.Message_FakeAccount)"
        case .scam:
            nameAccessibilityLabel += ", \(strings.Message_ScamAccount)"
        case .none, .emojiStatus:
            break
        }
        self.nameContainer.isAccessibilityElement = true
        self.nameContainer.accessibilityLabel = nameAccessibilityLabel
        self.nameContainer.accessibilityTraits = [.staticText, .header]

        // The title line: the whole title at the chat pill's 17 pt, clipped to the bar's room with the name's dissolve.
        // Hidden at rest; the per-scroll pass crossfades it in when the block cannot scale into the title.
        self.titleLineLabel.update(text: NSAttributedString(string: snapshot.title, attributes: [.font: Font.semibold(ProfileCollapseMetrics.titleNameFontSize), .foregroundColor: colors.name]), color: colors.name, transition: colorTransition)
        let titleLineWidth = ProfileHeaderView.measure(snapshot.title, attributes: [.font: Font.semibold(ProfileCollapseMetrics.titleNameFontSize)])
        let titleLineSize = CGSize(width: min(titleLineWidth, titleMaxWidth), height: 22.0)
        if titleLineWidth > titleMaxWidth {
            self.titleLineMask.frame = CGRect(origin: CGPoint(), size: titleLineSize)
            let fadeStart = max(0.0, (titleLineSize.width - ProfileHeaderView.nameFadeWidth) / max(1.0, titleLineSize.width))
            self.titleLineMask.locations = [0.0, NSNumber(value: Double(fadeStart)), 1.0]
            self.titleLineLabel.layer.mask = self.titleLineMask
        } else {
            self.titleLineLabel.layer.mask = nil
        }
        self.titleLineLabel.transform = .identity
        self.titleLineLabel.alpha = 0.0
        self.titleLineLabel.bounds = CGRect(origin: CGPoint(), size: titleLineSize)
        self.titleLineLabel.center = CGPoint(x: self.rest.bandMidX - nameFrame.minX, y: nameFrame.height / 2.0)

        // The verifier's icon, 4 pt before the first line; the emoji status, 6 pt after the last.
        let markSize = CGSize(width: ProfileHeaderView.emojiStatusBadgeSize, height: ProfileHeaderView.emojiStatusBadgeSize)
        var credibilityMinX = lastLineMaxX + ProfileHeaderView.badgeGap
        for (mark, fileId, isStatus) in [(self.verificationMark, snapshot.verificationIconFileId, false), (self.statusMark, snapshot.emojiStatusFileId, true)] {
            guard let fileId else {
                mark.view?.isHidden = true
                continue
            }
            let _ = mark.update(
                transition: markTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: context,
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    content: .animation(content: self.markEmoji(fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: colors.premiumBadge, loopMode: .forever),
                    size: markSize,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    // Today's: the emoji status opens its gift or the Premium intro; the verifier's icon opens nothing.
                    action: isStatus ? { [weak self] in
                        guard let self, let view = self.statusMark.view else {
                            return
                        }
                        self.onBadgeTap?(view)
                    } : nil
                )),
                environment: {},
                containerSize: markSize
            )
            if let view = mark.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                view.isHidden = false
                let frame: CGRect
                if isStatus {
                    frame = CGRect(x: lastLineMaxX + ProfileHeaderView.badgeGap, y: lastLineCenterY - markSize.height / 2.0, width: markSize.width, height: markSize.height)
                    credibilityMinX = frame.maxX + 4.0
                } else {
                    frame = CGRect(x: firstLineMinX - 4.0 - markSize.width, y: firstLineCenterY - markSize.height / 2.0, width: markSize.width, height: markSize.height)
                }
                view.transform = .identity
                view.alpha = 1.0
                transition.setFrame(view: view, frame: frame)
                self.rest.markCenters[ObjectIdentifier(view)] = CGPoint(x: frame.midX, y: frame.midY)
            }
        }

        // The credibility mark, after the emoji status (or 6 pt after the last line).
        if let badge = snapshot.badge {
            let content: EmojiStatusComponent.Content
            switch badge {
            case .premium:
                content = .premium(color: colors.premiumBadge)
            case .verified:
                content = .verified(fillColor: theme.list.itemCheckColors.fillColor, foregroundColor: theme.list.itemCheckColors.foregroundColor, sizeType: .large)
            case .fake:
                content = .text(color: theme.chat.message.incoming.scamColor, string: strings.Message_FakeAccount.uppercased())
            case .scam:
                content = .text(color: theme.chat.message.incoming.scamColor, string: strings.Message_ScamAccount.uppercased())
            case let .emojiStatus(fileId):
                content = .animation(content: self.markEmoji(fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: colors.premiumBadge, loopMode: .forever)
            }
            var requestedSize: CGSize?
            switch badge {
            case .fake, .scam:
                requestedSize = nil
            default:
                requestedSize = CGSize(width: badgeSize, height: badgeSize)
            }
            let size = self.badge.update(
                transition: markTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: context,
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    content: content,
                    size: requestedSize,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    // Today's: the Premium star and an emoji status open something; verified, fake and scam do not.
                    action: badge == .premium || ProfileHeaderView.isEmojiStatus(badge) ? { [weak self] in
                        guard let self, let badgeView = self.badge.view else {
                            return
                        }
                        self.onBadgeTap?(badgeView)
                    } : nil
                )),
                environment: {},
                containerSize: CGSize(width: 120.0, height: badgeSize)
            )
            if let badgeView = self.badge.view {
                if badgeView.superview == nil {
                    self.addSubview(badgeView)
                }
                badgeView.isHidden = false
                badgeView.transform = .identity
                badgeView.alpha = 1.0
                let badgeFrame = CGRect(x: credibilityMinX, y: lastLineCenterY - size.height / 2.0, width: size.width, height: size.height)
                transition.setFrame(view: badgeView, frame: badgeFrame)
                self.rest.markCenters[ObjectIdentifier(badgeView)] = CGPoint(x: badgeFrame.midX, y: badgeFrame.midY)
            }
        } else {
            self.badge.view?.isHidden = true
        }

        // Status, shifted right of the band centre when a level badge sits left of it (and left when "when?" follows it).
        let statusWidth = ProfileHeaderView.statusWidth(snapshot)
        self.statusLabel.update(text: ProfileHeaderView.statusDrawnText(snapshot, color: colors.status), color: colors.status, transition: colorTransition, accessibilityLabel: snapshot.statusText)
        let statusHeight: CGFloat = 22.0
        // A topic's pill is centred, its text 6 pt left of the pill's centre (today's, review M2).
        let statusCenterX = bandMinX + bandWidth / 2.0 + layout.statusShiftX - (snapshot.group?.topic != nil ? 6.0 : 0.0)
        let statusFrame = CGRect(x: statusCenterX - statusWidth / 2.0, y: layout.statusCenterY - statusHeight / 2.0, width: statusWidth, height: statusHeight)
        self.rest.statusFrame = statusFrame
        transition.setBounds(view: self.statusContainer, bounds: CGRect(origin: CGPoint(), size: statusFrame.size))
        transition.setPosition(view: self.statusContainer, position: CGPoint(x: statusFrame.midX, y: statusFrame.midY))
        self.statusLabel.transform = .identity
        self.statusLabel.alpha = 1.0
        self.statusColor = colors.status
        self.statusTextForFade = snapshot.statusText
        self.updatePaneStatusText(animatedFrom: nil)
        transition.setBounds(view: self.statusLabel, bounds: CGRect(origin: CGPoint(), size: statusFrame.size))
        transition.setPosition(view: self.statusLabel, position: CGPoint(x: statusFrame.width / 2.0, y: statusFrame.height / 2.0))
        if snapshot.group?.topic != nil {
            let pill: HighlightTrackingButton
            let arrow: ProfileTintImageView
            var pillTransition = colorTransition
            if let current = self.statusPill, let currentArrow = self.statusPillArrow {
                pill = current
                arrow = currentArrow
            } else {
                pill = HighlightTrackingButton()
                pill.addTarget(self, action: #selector(self.statusPillTapped), for: .touchUpInside)
                // Today's press dims the pill and its text to 0.4, and fades them back over 0.2 s.
                pill.highligthedChanged = { [weak self] highlighted in
                    guard let self else {
                        return
                    }
                    self.statusPressAlpha = highlighted ? 0.4 : 1.0
                    if highlighted {
                        self.applyStatusPillAlpha()
                    } else {
                        UIView.animate(withDuration: 0.2, animations: {
                            self.applyStatusPillAlpha()
                        })
                    }
                }
                pill.isAccessibilityElement = true
                pill.accessibilityTraits = .button
                arrow = ProfileTintImageView()
                arrow.isUserInteractionEnabled = false
                pill.addSubview(arrow)
                self.statusContainer.insertSubview(pill, at: 0)
                self.statusPill = pill
                self.statusPillArrow = arrow
                // Made now: its colours apply at once.
                pillTransition = .immediate
            }
            // One element: the pill reads the group's title (today's button, review M1).
            self.statusLabel.isAccessibilityElement = false
            self.statusContainer.isUserInteractionEnabled = true
            pillTransition.setBackgroundColor(view: pill, color: colors.pillFill)
            pill.accessibilityLabel = snapshot.statusText
            if let arrowImage = ProfileHeaderView.statusPillArrowImage {
                arrow.update(image: arrowImage, color: colors.status, overlay: nil, transition: pillTransition)
            }
            let pillSize = CGSize(width: statusFrame.width + 16.0 + 12.0, height: statusFrame.height + 8.0)
            pill.bounds = CGRect(origin: CGPoint(), size: pillSize)
            pill.layer.cornerRadius = pillSize.height / 2.0
            pill.center = CGPoint(x: statusFrame.width / 2.0 + 6.0, y: statusFrame.height / 2.0)
            pill.transform = .identity
            if let arrowImage = ProfileHeaderView.statusPillArrowImage {
                let arrowSize = CGSize(width: arrowImage.size.width * 0.7, height: arrowImage.size.height * 0.7)
                arrow.frame = CGRect(x: pillSize.width - 8.0 - arrowSize.width, y: (pillSize.height - arrowSize.height) / 2.0, width: arrowSize.width, height: arrowSize.height)
            }
        } else if let pill = self.statusPill {
            self.statusPill = nil
            self.statusPillArrow = nil
            pill.removeFromSuperview()
            self.statusContainer.isUserInteractionEnabled = false
            self.statusLabel.isAccessibilityElement = true
        }

        // Level: today's 30 pt badge drawn at the prototype's 24 pt.
        if let levelValue = snapshot.level, let levelFrame = layout.levelFrame {
            let size = self.level.update(
                transition: contentTransition,
                component: AnyComponent(PeerInfoRatingComponent(
                    backgroundColor: colors.levelBackground,
                    borderColor: .clear,
                    foregroundColor: colors.levelForeground,
                    level: levelValue,
                    action: { [weak self] in
                        self?.onLevelTap?()
                    },
                    accessibilityLabel: strings.ProfileLevelInfo_Title,
                    // Its colours animate as layer properties on the look switch, as the header's text does.
                    tintsColors: true
                )),
                environment: {},
                containerSize: CGSize(width: 30.0, height: 30.0)
            )
            if let levelView = self.level.view {
                if levelView.superview == nil {
                    self.addSubview(levelView)
                }
                levelView.isHidden = false
                levelView.alpha = 1.0
                levelView.bounds = CGRect(origin: CGPoint(), size: size)
                let scale = levelFrame.width / max(1.0, size.width)
                levelView.transform = CGAffineTransform(scaleX: scale, y: scale)
                transition.setPosition(view: levelView, position: CGPoint(x: levelFrame.midX, y: levelFrame.midY))
                self.rest.levelCenter = CGPoint(x: levelFrame.midX, y: levelFrame.midY)
                self.rest.levelBaseScale = scale
            }
        } else {
            self.level.view?.isHidden = true
        }

        // The status's pill: "when?" after the status (the balance under it is the page's).
        if let statusBadge = pills.statusBadge, let frame = layout.statusBadgeFrame {
            let view = self.statusBadgeView ?? {
                let view = ProfileHeaderPillView()
                view.action = { [weak self] in
                    self?.onStatusBadgeTap?()
                }
                self.addSubview(view)
                self.statusBadgeView = view
                return view
            }()
            view.transform = .identity
            view.alpha = 1.0
            // The frame first: the glass takes its size.
            transition.setFrame(view: view, frame: frame)
            view.update(content: ProfileHeaderPillView.Content(text: statusBadge.text), style: ProfileHeaderPillView.statusBadgeStyle, background: colors.pillGlass, accessibilityLabel: statusBadge.accessibilityLabel, transition: colorTransition)
            self.rest.pillCenters[ObjectIdentifier(view)] = CGPoint(x: frame.midX, y: frame.midY)
        } else if let view = self.statusBadgeView {
            self.statusBadgeView = nil
            view.removeFromSuperview()
        }
    }

    /// The name block's centre at rest, in the header's coordinates (the screen's at scroll 0).
    var nameRestCenter: CGPoint {
        return CGPoint(x: self.rest.nameFrame.midX, y: self.rest.nameFrame.midY)
    }

    /// Shows a custom avatar's upload over the avatar, or clears it (`ProfileAvatarUploadView` fades out by itself).
    func updateAvatarUpload(image: UIImage?, overlay: ProfileAvatarUploadOverlay?) {
        if image == nil && overlay == nil && self.avatarUploadView == nil {
            return
        }
        let view: ProfileAvatarUploadView
        if let current = self.avatarUploadView {
            view = current
        } else {
            view = ProfileAvatarUploadView()
            if let avatarView = self.avatar.view, avatarView.superview === self.avatarContainer {
                self.avatarContainer.insertSubview(view, aboveSubview: avatarView)
            } else {
                self.avatarContainer.addSubview(view)
            }
            self.avatarUploadView = view
        }
        view.update(image: image, overlay: overlay, size: self.rest.avatarFrame.size, cornerFraction: self.avatarCornerFraction)
    }

    /// The name block at rest, in the header's coordinates (edit mode's fields take its top, slice 3a).
    var nameRestFrame: CGRect {
        return self.rest.nameFrame
    }

    /// The per-scroll pass (slice 2a): every view the scroll moves, from `collapse` (screen coordinates) at the page's
    /// `scroll`. Writes only centres, transforms, alphas and the three lent containers' bounds; the caller disables
    /// implicit animations.
    /// `titles`: the name's, the status's and their followers' pose, at `profileTitleScroll` (the photo's shift included).
    /// `childScroll`: what this view's direct children add to their screen poses to ride the page. 0 while this view
    /// carries the scroll itself (its bounds origin, `ProfilePageCore.applyHeaderCarry`), so they record screen poses
    /// that hold still past the fold; `scroll` otherwise.
    func applyCollapse(_ collapse: ProfileCollapse, titles: ProfileCollapse, scroll: CGFloat, childScroll: CGFloat, photoShift: CGFloat = 0.0, hidesAvatarForPhoto: Bool? = nil, panePinnedFraction: CGFloat? = nil, writer: ProfileMotionWriter = ProfileMotionWriter(.apply)) {
        // The state's own values while a bake records this pass at a vertex (plan 3); the stored ones otherwise.
        let hidesAvatarForPhoto = hidesAvatarForPhoto ?? self.hidesAvatarForPhoto
        let panePinnedFraction = panePinnedFraction ?? self.panePinnedFraction
        writer.event {
            self.isAtRest = profileHeaderIsAtRest(scroll: scroll, photoShift: photoShift)
        }
        let rest = self.rest

        // The avatar, drawn into the island (F §3.7): the circle on screen, the 120 pt avatar scaled into it, its soft
        // copy fading in, and the overlay's bridge and darkening over it.
        let restRadius = rest.avatarFrame.width / 2.0
        let radius = max(0.0, collapse.avatarRadius)
        let avatarScale = restRadius > 0.0 ? radius / restRadius : 1.0
        let avatarTransform = CGAffineTransform(scaleX: avatarScale, y: avatarScale)
        writer.bounds(self.avatarContainer, CGRect(origin: CGPoint(), size: CGSize(width: radius * 2.0, height: radius * 2.0)))
        writer.center(self.avatarContainer, CGPoint(x: collapse.avatarCenter.x, y: collapse.avatarCenter.y + childScroll))
        writer.hidden(self.avatarContainer, radius < 0.01 || hidesAvatarForPhoto || self.hidesAvatarForStories)
        writer.event {
            // The long press only where the tap would be taken: unscrolled, the round avatar shown.
            self.avatarContainer.isGestureEnabled = self.avatarHasMenu && self.avatarTakesTaps && !hidesAvatarForPhoto && !self.hidesAvatarForStories
        }
        // With a story ring the photo sits inside it, smaller.
        let contentTransform = avatarTransform.scaledBy(x: self.storyRingScale, y: self.storyRingScale)
        if let avatarView = self.avatar.view {
            writer.center(avatarView, CGPoint(x: radius, y: radius))
            writer.transform(avatarView, contentTransform)
        }
        if let uploadView = self.avatarUploadView {
            writer.center(uploadView, CGPoint(x: radius, y: radius))
            writer.transform(uploadView, contentTransform)
        }
        if let ringView = self.storyRingView?.view {
            writer.center(ringView, CGPoint(x: radius, y: radius))
            writer.transform(ringView, avatarTransform)
        }
        // A topic's icon rides the circle as the avatar does (review I2).
        if let iconView = self.topicIcon?.view {
            writer.bounds(iconView, CGRect(origin: CGPoint(), size: rest.avatarFrame.size))
            writer.center(iconView, CGPoint(x: radius, y: radius))
            writer.transform(iconView, avatarTransform)
        }
        let softCopyAlpha = self.isTopic ? 0.0 : collapse.softCopyAlpha
        if softCopyAlpha > 0.0 && !self.softCopyIsValid {
            // Preparation, not a pose: a bake that reaches the soft copy renders it once, before it shows.
            self.renderSoftCopy()
        }
        writer.center(self.softCopyView, CGPoint(x: radius, y: radius))
        writer.transform(self.softCopyView, contentTransform)
        writer.alpha(self.softCopyView, softCopyAlpha)
        // The island suction (ProfileScreen/CLAUDE.md, "The suck-in into the island"): layers whose frame, paths and
        // opacities are written at every step, so a baked flight carries them with the avatar. Its area is one fixed,
        // pixel-aligned frame per layout that rides the scroll (`childScroll`, or the header's carry); the paths are in
        // its coordinates.
        if let island = self.restGeometry?.island {
            let area = profileSuctionArea(island: island, restAvatarFrame: rest.avatarFrame, screenScale: UIScreenScale)
            let suctionAlpha = collapse.suctionAlpha * self.suctionVisibility
            writer.hidden(self.suctionView, suctionAlpha <= 0.0 || self.isTopic || self.hidesTitleForSearch)
            writer.frame(self.suctionView, area.offsetBy(dx: 0.0, dy: childScroll))
            writer.alpha(self.suctionView, suctionAlpha)
            let suctionCenter = self.suctionCircle.map { CGPoint(x: $0.midX, y: $0.midY) } ?? collapse.avatarCenter
            let suctionRadius = self.suctionCircle.map { $0.width / 2.0 } ?? radius
            let localIsland = island.offsetBy(dx: -area.minX, dy: -area.minY)
            let paths = profileSuctionPaths(
                size: area.size,
                island: localIsland,
                islandCornerRadius: self.restGeometry?.islandCornerRadius,
                avatarCenter: CGPoint(x: suctionCenter.x - area.minX, y: suctionCenter.y - area.minY),
                avatarRadius: suctionRadius,
                // A forum's rounded square darkens as a square into the island, as today's `ForumAvatarMask`, with a
                // neck of its own that meets the square's outline (its table fitted for this corner, a quarter side).
                avatarCornerRadius: suctionRadius * 2.0 * self.avatarCornerFraction,
                neck: profileSuctionNeck(suction: collapse.suction, avatar: self.avatarCornerFraction < 0.5 ? .roundedSquare : .circle),
                screenScale: UIScreenScale
            )
            self.suctionView.apply(size: area.size, paths: paths, darkening: collapse.darkening, islandShade: collapse.islandShade, islandBottom: localIsland.maxY, writer: writer)
        } else {
            writer.hidden(self.suctionView, true)
        }
        writer.event {
            // The level badge stops taking taps once the page has scrolled 30 pt (ProfileApp.swift:587).
            self.level.view?.isUserInteractionEnabled = titles.isLevelTappable
        }

        // The name becomes the bar's title (F §3.7): it rides the page until it reaches the chat pill's name line, and
        // shrinks over the last 36 pt; its marks ride it. A block that cannot scale into the title crossfades into the
        // one-line title.
        let searchAlpha: CGFloat = self.hidesTitleForSearch ? 0.0 : 1.0
        let nameRest = rest.nameFrame
        let nameRestCenter = CGPoint(x: nameRest.midX, y: nameRest.midY)
        let nameScale = titles.nameScale
        let nameSize = CGSize(width: nameRest.width * nameScale, height: nameRest.height * nameScale)
        writer.bounds(self.nameContainer, CGRect(origin: CGPoint(), size: nameSize))
        // The expanded photo moves the titles down with the content (`ProfilePhotoPose.contentShift`).
        writer.center(self.nameContainer, CGPoint(x: titles.nameCenter.x, y: titles.nameCenter.y + childScroll))
        writer.alpha(self.nameContainer, searchAlpha)
        writer.center(self.nameContent, CGPoint(x: nameSize.width / 2.0, y: nameSize.height / 2.0))
        writer.transform(self.nameContent, CGAffineTransform(scaleX: nameScale, y: nameScale))
        writer.alpha(self.nameContent, titles.nameBlockAlpha)
        // The one-line title sits at the docked title's centre: the band's, slid into the room between the keys.
        writer.center(self.titleLineLabel, CGPoint(x: rest.bandMidX + titles.titleShift - titles.nameCenter.x + nameSize.width / 2.0, y: nameSize.height / 2.0))
        writer.transform(self.titleLineLabel, CGAffineTransform(scaleX: titles.titleLineScale, y: titles.titleLineScale))
        writer.alpha(self.titleLineLabel, titles.titleLineAlpha)
        for view in [self.verificationMark.view, self.statusMark.view, self.badge.view] {
            guard let view, let markRest = rest.markCenters[ObjectIdentifier(view)] else {
                continue
            }
            let center = profileFollowerCenter(rest: markRest, anchorRest: nameRestCenter, anchor: titles.nameCenter, scale: nameScale)
            writer.center(view, CGPoint(x: center.x, y: center.y + childScroll))
            writer.transform(view, CGAffineTransform(scaleX: nameScale, y: nameScale))
            writer.alpha(view, titles.nameBlockAlpha * searchAlpha)
        }

        // The status follows with the title's gap and shrinks to the chat pill's 11 pt; the level and the pills ride it
        // and fade, and it re-centres.
        let statusRest = rest.statusFrame
        let statusRestCenter = CGPoint(x: statusRest.midX, y: statusRest.midY)
        let statusScale = titles.statusScale
        let statusSize = CGSize(width: statusRest.width * statusScale, height: statusRest.height * statusScale)
        writer.bounds(self.statusContainer, CGRect(origin: CGPoint(), size: statusSize))
        // A topic's text sits 6 pt left of its centred pill, at rest (today's `:1843`, review I2).
        let topicShift: CGFloat = self.statusPill != nil ? -6.0 * max(0.0, 1.0 - titles.titleFraction) : 0.0
        writer.center(self.statusContainer, CGPoint(x: titles.statusCenter.x + topicShift, y: titles.statusCenter.y + childScroll))
        writer.alpha(self.statusContainer, searchAlpha)
        writer.center(self.statusLabel, CGPoint(x: statusSize.width / 2.0, y: statusSize.height / 2.0))
        writer.transform(self.statusLabel, CGAffineTransform(scaleX: statusScale, y: statusScale))
        // Once the tabs pin, the open tab's status replaces the status (today's: a different text crossfades rising 5 pt,
        // the same text swaps when pinned).
        let fade = profilePaneStatusFade(statusText: self.statusTextForFade, paneStatusText: self.paneStatusText, pinnedFraction: panePinnedFraction, isSearching: self.hidesTitleForSearch)
        writer.event {
            // A topic's pill reads the title itself: the label is not a second element (review M1).
            self.statusLabel.accessibilityElementsHidden = fade.statusAlpha < 0.5 || self.statusPill != nil
        }
        if let pill = self.statusPill {
            // The pill rides the status: its scale, its fade, the text 6 pt left of its centre.
            writer.center(pill, CGPoint(x: statusSize.width / 2.0 + 6.0 * statusScale, y: statusSize.height / 2.0))
            writer.transform(pill, CGAffineTransform(scaleX: statusScale, y: statusScale))
            writer.event {
                // Kept for the pill's press, which re-applies the fades (`applyStatusPillAlpha`).
                self.lastStatusFadeAlpha = fade.statusAlpha
                self.lastTitleFraction = titles.titleFraction
            }
            writer.alpha(pill, fade.statusAlpha * max(0.0, 1.0 - titles.titleFraction) * self.statusPressAlpha)
            writer.alpha(self.statusLabel, fade.statusAlpha * self.statusPressAlpha)
        } else {
            writer.alpha(self.statusLabel, fade.statusAlpha)
        }
        writer.center(self.paneStatusLabel, CGPoint(x: statusSize.width / 2.0, y: statusSize.height / 2.0 + fade.paneStatusOffset))
        writer.transform(self.paneStatusLabel, CGAffineTransform(scaleX: statusScale, y: statusScale))
        writer.alpha(self.paneStatusLabel, fade.paneStatusAlpha)
        writer.event {
            self.paneStatusLabel.accessibilityElementsHidden = fade.paneStatusAlpha < 0.5
        }
        if let levelView = self.level.view, let levelRest = rest.levelCenter {
            let center = profileFollowerCenter(rest: levelRest, anchorRest: statusRestCenter, anchor: titles.statusCenter, scale: statusScale)
            writer.center(levelView, CGPoint(x: center.x, y: center.y + childScroll))
            let levelScale = rest.levelBaseScale * statusScale * ProfileCurve.mix(0.5, 1.0, titles.levelFraction)
            writer.transform(levelView, CGAffineTransform(scaleX: levelScale, y: levelScale))
            writer.alpha(levelView, titles.levelFraction * searchAlpha)
            writer.event {
                levelView.accessibilityElementsHidden = titles.levelFraction < 0.5
            }
        }
        for view in self.pillViews {
            guard let pillRest = rest.pillCenters[ObjectIdentifier(view)] else {
                continue
            }
            let center = profileFollowerCenter(rest: pillRest, anchorRest: statusRestCenter, anchor: titles.statusCenter, scale: statusScale)
            writer.center(view, CGPoint(x: center.x, y: center.y + childScroll))
            writer.transform(view, CGAffineTransform(scaleX: statusScale, y: statusScale))
            writer.alpha(view, titles.pillsAlpha * searchAlpha)
            writer.event {
                view.accessibilityElementsHidden = titles.pillsAlpha < 0.5
                view.isUserInteractionEnabled = titles.pillsAlpha >= 0.5
            }
        }
    }

    /// The peer's story ring, or none (slice 2c). `isLoading`: the viewer is preloading the stories (today's indefinite
    /// ring, `AvatarNode.pushLoadingStatus`). The per-tick pass places it.
    func updateStoryRing(_ ring: ProfileStoryRing?, colors: AvatarStoryIndicatorComponent.Colors, isLoading: Bool, transition: ComponentTransition) {
        let avatarSide = self.rest.avatarFrame.width
        guard let ring, avatarSide > 0.0 else {
            self.storyRingScale = 1.0
            if let storyRingView = self.storyRingView, let view = storyRingView.view {
                self.storyRingView = nil
                transition.setAlpha(view: view, alpha: 0.0, completion: { [weak view] _ in
                    view?.removeFromSuperview()
                })
            }
            return
        }
        let side = ProfileStoryRingMetrics.indicatorSide(avatarSide: avatarSide)
        self.storyRingScale = ProfileStoryRingMetrics.avatarScale(avatarSide: avatarSide)
        let ringView: ComponentView<Empty>
        var ringTransition = transition
        if let current = self.storyRingView {
            ringView = current
        } else {
            ringTransition = transition.withAnimation(.none)
            ringView = ComponentView()
            self.storyRingView = ringView
        }
        let _ = ringView.update(
            transition: ringTransition,
            component: AnyComponent(AvatarStoryIndicatorComponent(
                hasUnseen: ring.unseenCount != 0,
                hasUnseenCloseFriendsItems: ring.hasUnseenCloseFriends,
                hasLiveItems: ring.hasLiveItems,
                colors: colors,
                activeLineWidth: ProfileStoryRingMetrics.lineWidth,
                inactiveLineWidth: ProfileStoryRingMetrics.inactiveLineWidth,
                counters: AvatarStoryIndicatorComponent.Counters(totalCount: ring.totalCount, unseenCount: ring.unseenCount),
                progress: isLoading ? .indefinite : nil,
                // A forum's ring is its avatar's rounded square (today's `forceRoundedRect`).
                isRoundedRect: self.avatarCornerFraction < 0.5
            )),
            environment: {},
            containerSize: CGSize(width: side, height: side)
        )
        if let view = ringView.view {
            if view.superview == nil {
                // Above the avatar and its soft copy.
                self.avatarContainer.addSubview(view)
            }
            view.bounds = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
        }
    }

    /// The chat's expansion takes the header as it stands (spec §4.5): the avatar from where it is, even inside the
    /// island (at least a 1 pt circle, so the renderer has a frame to fly from), without the suction's overlay and soft
    /// copy, which only the scroll draws. The page's next pass restores them.
    /// `keepsAvatarHidden`: the photo path lends the photo, and the round avatar stays hidden under it (final review I4).
    func prepareForExpansionLoan(keepsAvatarHidden: Bool = false) {
        self.suctionView.isHidden = true
        self.softCopyView.alpha = 0.0
        let restRadius = self.rest.avatarFrame.width / 2.0
        if self.avatarContainer.bounds.width < 2.0, restRadius > 0.0 {
            let center = self.avatarContainer.center
            self.avatarContainer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: 2.0, height: 2.0))
            self.avatarContainer.center = center
            if let avatarView = self.avatar.view {
                avatarView.center = CGPoint(x: 1.0, y: 1.0)
                avatarView.transform = CGAffineTransform(scaleX: 1.0 / restRadius, y: 1.0 / restRadius)
            }
        }
        self.avatarContainer.isHidden = keepsAvatarHidden
    }

    /// The open tab's status changed (the page's `paneStatus`). A new tab slides its text in from the side of the tab
    /// order, the old one out, as today's (`PeerInfoHeaderNode.swift:1650-1676`); `previousIndex` and `currentIndex` are
    /// the two tabs' places in the strip.
    func updatePaneStatus(_ status: PeerInfoStatusData?, previousIndex: Int?, currentIndex: Int?) {
        let previousKey = self.paneStatusKey
        self.paneStatusKey = status?.key
        self.paneStatusText = status?.text
        // As shown, not the model: a bake parks it at its motion's destination.
        let shownAlpha = self.paneStatusLabel.layer.presentation()?.opacity ?? Float(self.paneStatusLabel.alpha)
        if let previousKey, let currentKey = status?.key, previousKey != currentKey, shownAlpha > 0.0 {
            let direction: CGFloat
            if let previousIndex, let currentIndex {
                direction = previousIndex > currentIndex ? 1.0 : -1.0
            } else {
                direction = previousKey.rawValue > currentKey.rawValue ? 1.0 : -1.0
            }
            self.updatePaneStatusText(animatedFrom: direction)
        } else {
            self.updatePaneStatusText(animatedFrom: nil)
        }
    }

    private func updatePaneStatusText(animatedFrom direction: CGFloat?) {
        if let direction, let snapshot = self.paneStatusLabel.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = self.paneStatusLabel.frame
            self.statusContainer.addSubview(snapshot)
            snapshot.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 100.0 * direction, y: 0.0), duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, additive: true, completion: { [weak snapshot] _ in
                snapshot?.removeFromSuperview()
            })
            snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        }
        let text = NSAttributedString(string: self.paneStatusText ?? "", attributes: ProfileHeaderView.statusAttributes(color: self.statusColor))
        self.paneStatusLabel.update(text: text, color: self.statusColor, transition: direction == nil ? self.statusColorTransition : .immediate)
        let transform = self.paneStatusLabel.transform
        self.paneStatusLabel.transform = .identity
        self.paneStatusLabel.bounds = CGRect(origin: CGPoint(), size: CGSize(width: ProfileHeaderView.measure(text), height: 22.0))
        self.paneStatusLabel.transform = transform
        if let direction {
            self.paneStatusLabel.layer.animatePosition(from: CGPoint(x: -100.0 * direction, y: 0.0), to: CGPoint(), duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
            self.paneStatusLabel.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
        }
    }

    /// The soft copy: the avatar as it is drawn now, blurred 12 pt with 45 % black over it, inside its shape (a circle, or a
    /// forum's rounded square at AvatarNode's whole-point radius, as the suction darkens it).
    private func renderSoftCopy() {
        guard let avatarView = self.avatar.view else {
            return
        }
        let size = avatarView.bounds.size
        guard size.width > 0.0, size.height > 0.0 else {
            return
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        // `blurredImage` reads 8-bit ARGB: an extended-range (16-bit) image would come out as noise.
        format.preferredRange = .standard
        let photo = UIGraphicsImageRenderer(size: size, format: format).image { context in
            avatarView.layer.render(in: context.cgContext)
        }
        guard let blurred = blurredImage(photo, radius: 12.0) else {
            return
        }
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let bounds = CGRect(origin: CGPoint(), size: size)
            if self.avatarCornerFraction >= 0.5 {
                context.cgContext.addEllipse(in: bounds)
            } else {
                context.cgContext.addPath(UIBezierPath(roundedRect: bounds, cornerRadius: floor(size.width * self.avatarCornerFraction)).cgPath)
            }
            context.cgContext.clip()
            blurred.draw(in: bounds)
            context.cgContext.setFillColor(UIColor(white: 0.0, alpha: 0.45).cgColor)
            context.cgContext.fill(bounds)
        }
        self.softCopyView.image = image
        self.softCopyIsValid = true
    }

    /// The status line, after today's hidden-community icon when the user hides their membership.
    static func statusText(_ snapshot: ProfileSnapshot, color: UIColor, fontSize: CGFloat = 17.0) -> NSAttributedString {
        // A topic's subtitle pill: today's semibold 16 (`PeerInfoHeaderNode.swift:1356`).
        if snapshot.group?.topic != nil {
            return NSAttributedString(string: snapshot.statusText, attributes: [.font: Font.semibold(fontSize * 16.0 / 17.0), .foregroundColor: color])
        }
        let attributes = ProfileHeaderView.statusAttributes(color: color, fontSize: fontSize)
        guard snapshot.hasHiddenCommunityPrefix, ProfileHeaderView.hiddenCommunityIcon != nil else {
            return NSAttributedString(string: snapshot.statusText, attributes: attributes)
        }
        // Today's (`PeerInfoHeaderNode`): the icon is drawn on the "#", which keeps its advance.
        return NSAttributedString(string: " #  " + snapshot.statusText, attributes: attributes)
    }

    /// The hidden-community icon, a template: `TextNode` draws it in the text's colour.
    private static let hiddenCommunityIcon: UIImage? = UIImage(bundleImageName: "Chat List/HiddenIcon")?.withRenderingMode(.alwaysTemplate)

    /// The status as drawn: `statusText` with the hidden-community icon on its "#" raised 1 pt (today's).
    static func statusDrawnText(_ snapshot: ProfileSnapshot, color: UIColor) -> NSAttributedString {
        let text = ProfileHeaderView.statusText(snapshot, color: color)
        guard snapshot.group?.topic == nil, snapshot.hasHiddenCommunityPrefix, let icon = ProfileHeaderView.hiddenCommunityIcon else {
            return text
        }
        let result = NSMutableAttributedString(attributedString: text)
        result.addAttribute(.attachment, value: icon, range: NSRange(location: 1, length: 1))
        result.addAttribute(.baselineOffset, value: 1.0, range: NSRange(location: 1, length: 1))
        return result
    }

    static func measure(_ text: NSAttributedString) -> CGFloat {
        return ceil(text.boundingRect(with: CGSize(width: 10000.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil).width)
    }

    /// "when?": today's 11 pt text.
    static func statusBadgeText(_ title: String, color: UIColor) -> NSAttributedString {
        return NSAttributedString(string: title, attributes: [.font: Font.regular(11.0), .foregroundColor: color])
    }

    /// Balance, as today's `HStack` (`PeerInfoHeaderNode.swift:2645-2672`): "Balance:", the wallet icon (14 pt), the
    /// amount (12 pt, its fraction at 9) and an arrow, each centred on the row, 4 pt apart.
    static func balanceContent(title: String, amount: String, decimalSeparator: String, color: UIColor, iconColor: UIColor) -> ProfileHeaderPillView.Content {
        var items: [ProfileHeaderPillView.Content.Item] = [.text(NSAttributedString(string: title, attributes: [.font: Font.regular(12.0), .foregroundColor: color]))]
        if let icon = profileWalletBalanceIconImages {
            items.append(.tintedImage(icon.mark, color: iconColor, overlay: icon.highlight))
        }
        items.append(.text(tonAmountAttributedString(amount, integralFont: Font.semibold(12.0), fractionalFont: Font.semibold(9.0), color: color, decimalSeparator: decimalSeparator)))
        if let arrow = profileBalanceArrowImage {
            items.append(.tintedImage(arrow, color: color, overlay: nil))
        }
        return ProfileHeaderPillView.Content(items: items, spacing: 4.0)
    }

    private static func isEmojiStatus(_ badge: ProfileBadge) -> Bool {
        if case .emojiStatus = badge {
            return true
        }
        return false
    }

    /// The status text's width, for the layout's level placement.
    static func statusWidth(_ snapshot: ProfileSnapshot, fontSize: CGFloat = 17.0) -> CGFloat {
        return ProfileHeaderView.measure(ProfileHeaderView.statusText(snapshot, color: .white, fontSize: fontSize))
    }

    /// The name's one-line width at `fontSize` (28 at rest, 17 as the bar's title), for the per-scroll scale.
    static func titleWidth(_ snapshot: ProfileSnapshot, fontSize: CGFloat) -> CGFloat {
        return ProfileHeaderView.measure(snapshot.title, attributes: [.font: Font.semibold(fontSize)])
    }
}

extension ProfileHeaderView {
    /// A deleted account's ghost; Saved Messages' and My Notes' icons for the account's media-only pages (slice 7a).
    static func avatarOverride(_ snapshot: ProfileSnapshot) -> AvatarNodeImageOverride? {
        if snapshot.isDeleted {
            return .deletedIcon
        }
        switch snapshot.savedMessagesTitle {
        case .savedMessages:
            return .savedMessagesIcon
        case .myNotes:
            return .myNotesIcon
        default:
            return nil
        }
    }
}

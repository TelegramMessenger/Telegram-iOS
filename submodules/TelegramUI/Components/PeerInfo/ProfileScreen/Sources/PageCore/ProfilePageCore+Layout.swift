import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import CoreList
import ProfileModel
import ProfileMotion

/// The header's layout input: what `layOutPage` computed before its header steps (the band, the snapshot, the look) and
/// what only the host knows (its cards' heights, the title row's keys).
struct ProfilePageHeaderInput {
    var size: CGSize
    var rowCenterY: CGFloat
    var bandInsets: (left: CGFloat, right: CGFloat)
    var bandMinX: CGFloat
    var bandWidth: CGFloat
    var snapshot: ProfileSnapshot
    /// The info card's row heights under the header (the profile's; Settings' first card's).
    var cardRowHeights: [CGFloat]
    var leadingCardHeights: [CGFloat]
    /// Whether the header keeps the action buttons' band (none on My Profile and Settings).
    var reservesButtonsBand: Bool
    var look: ProfileLook
    var gradient: ProfileGradient?
    var theme: PresentationTheme
    var strings: PresentationStrings
    var hasPhoto: Bool
    /// The bar's keys in the title's row (the host's: the profile's from its open tab, `peerInfoNavigationButtonSets`).
    var titleRowButtonCount: Int
    /// The collapsed title's room between the keys, when the host measures its keys (`profileTitleRoomInsets`: Settings'
    /// QR on the left, Search and a text Edit key on the right); nil: centred, `titleRowButtonCount` decides.
    var titleRoomInsets: ProfileTitleRoomInsets? = nil
    var deviceMetrics: DeviceMetrics
    var statusBarHeight: CGFloat
    /// The page reaches the screen's top (not in a modal): the island's suck-in and the photo's cutout.
    var reachesScreenTop: Bool
    /// The peer the header shows (a Saved sub-chat's saved peer, else the page's).
    var headerPeer: EnginePeer?
}

/// What the host lays its content out with: the header's layout (the cards' frames, the buttons'), its colours and
/// ink, and the rest geometry and collapse stops the release rule reads.
struct ProfilePageHeaderResult {
    var layout: ProfileHeaderLayout
    var colors: ProfileHeaderView.Colors
    var ink: UIColor
    var restGeometry: ProfileCollapseInput
    var collapsedScroll: CGFloat
    var hiddenScroll: CGFloat
}

extension ProfilePageCore {
    /// Edit mode's switch: its slide and dissolve's duration.
    static let editSwitchDuration: Double = 0.3


    /// The header's layout (the rest of `layOutPage`'s header steps, in their order): the pills and the music island
    /// measured, `profileHeaderLayout`, the colours, the header's update, the upload, the story ring, the rest geometry the
    /// pass reads, the photo, the collapse stops, the music island and the balance pill. The host lays its content out
    /// with the returned layout (its cards' frames) after it.
    func layOutHeader(_ page: ProfilePageHeaderInput, transition: ComponentTransition) -> ProfilePageHeaderResult? {
        guard let context = self.context, let presentationData = self.presentationData else {
            return nil
        }
        let availableSize = page.size
        let rowCenterY = page.rowCenterY
        let bandInsets = page.bandInsets
        let bandMinX = page.bandMinX
        let bandWidth = page.bandWidth
        let snapshot = page.snapshot
        let infoRowHeights = page.cardRowHeights
        let leadingCardHeights = page.leadingCardHeights
        let look = page.look
        let gradient = page.gradient
        let theme = page.theme
        let strings = page.strings
        let hasPhoto = page.hasPhoto
        let titleRowButtonCount = page.titleRowButtonCount

        var input = ProfileHeaderLayoutInput(
            width: availableSize.width,
            rowCenterY: rowCenterY,
            sideInsetLeft: bandInsets.left,
            sideInsetRight: bandInsets.right,
            nameLineCount: 1,
            hasLevel: snapshot.level != nil,
            buttonCount: snapshot.buttons.count,
            cardRowHeights: infoRowHeights,
            statusWidth: ProfileHeaderView.statusWidth(snapshot)
        )
        input.leadingCardHeights = leadingCardHeights
        // My Profile has no buttons' band (today's, slice 7b).
        input.reservesButtonsBand = page.reservesButtonsBand
        // A topic's status is its group's pill (`ProfileHeaderView`), drawn lower than a line of text.
        input.statusIsPill = snapshot.group?.topic != nil

        // The pills: "when?" (a hidden last seen) and Balance (a wallet of at least 0.1 TON), as today's header.
        // Measured here for the layout (their colour does not change their size), drawn below in the header's.
        let dateTimeFormat = presentationData.dateTimeFormat
        var statusBadgeTitle: String?
        if profileShowsHiddenStatusBadge(isHiddenStatus: snapshot.isHiddenStatus, isPremiumDisabled: PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isPremiumDisabled) {
            let title = strings.PeerInfo_HiddenStatusBadge
            statusBadgeTitle = title
            input.statusBadgeSize = ProfileHeaderPillView.measure(ProfileHeaderView.statusBadgeText(title, color: .white), style: ProfileHeaderPillView.statusBadgeStyle)
        }
        var balanceAmount: String?
        let balanceTitle = strings.Wallet_Send_Balance("").string.trimmingCharacters(in: .whitespacesAndNewlines)
        if profileShowsWalletBalance(balanceNano: snapshot.walletBalanceNano), let balance = snapshot.walletBalanceNano {
            let amount = formatTonAmountText(balance, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 2)
            balanceAmount = amount
            input.balancePillSize = ProfileHeaderPillView.measure(ProfileHeaderView.balanceContent(title: balanceTitle, amount: amount, decimalSeparator: dateTimeFormat.decimalSeparator, color: .white, iconColor: .white), style: ProfileHeaderPillView.balanceStyle)
        }

        // The music island (slice 8b): the profile's track, measured for the header's band. None on a media-only page.
        var musicContent: ProfileMusicIslandView.Content?
        if !snapshot.isMediaOnly, self.controller?.musicHandler?.track != nil, let track = self.controller?.musicHandler?.displayTrack {
            let content = ProfilePageCore.musicContent(track, strings: strings)
            musicContent = content
            input.musicIslandWidth = ProfileMusicIslandView.measure(content)
        }

        let nameLines = ProfileHeaderView.nameLines(snapshot: snapshot, maxWidth: profileHeaderLayout(input).nameMaxWidth)
        input.nameLineCount = nameLines.lines.count
        let layout = profileHeaderLayout(input)

        var colors: ProfileHeaderView.Colors
        let ink: UIColor
        if let gradient, case let .colorful(backdrop) = look {
            let status = profileStatusColor(backdrop)
            let levelY = layout.levelFrame?.midY ?? layout.statusCenterY
            colors = ProfileHeaderView.Colors(name: .white, status: UIColor(status.color, alpha: status.alpha), premiumBadge: .white, levelBackground: .white, levelForeground: UIColor(gradient.color(atY: levelY)), pillFill: UIColor(white: 1.0, alpha: 0.2), pillText: .white, pillIcon: UIColor(white: 1.0, alpha: 0.3), pillGlass: .glass(tint: UIColor(gradient.color(atY: layout.statusBadgeFrame?.midY ?? layout.statusCenterY)).withAlphaComponent(0.55), isDark: theme.overallDarkAppearance))
            ink = .white
        } else {
            colors = ProfileHeaderView.Colors(name: theme.list.itemPrimaryTextColor, status: theme.list.itemSecondaryTextColor, premiumBadge: theme.list.itemAccentColor, levelBackground: theme.list.itemCheckColors.fillColor, levelForeground: theme.list.itemCheckColors.foregroundColor, pillFill: theme.list.itemBlocksBackgroundColor, pillText: theme.list.itemPrimaryTextColor, pillIcon: theme.list.itemAccentColor, pillGlass: .glass(tint: nil, isDark: theme.overallDarkAppearance))
            ink = theme.list.itemPrimaryTextColor
        }
        if self.photoOpensIntoStandardPage ? (self.isPhotoExpanded || self.isOverPhoto) : self.isOverPhoto {
            if case .standard = look {
                // The photo fades into the standard page under the titles (a standard profile's, or a coloured one's
                // with its colours gone): each line white or dark, whichever reads better over what lies behind it (the
                // theme's grey vanished on the photo's haze). The level keeps its own colours.
                let titles = self.titlesOverPhoto(page: theme.list.blocksBackgroundColor)
                // The name keeps its white in the dark theme; in the light theme it follows the photo. The status line
                // under it takes the name's choice, with its own alpha (the user, 2026-12-08).
                let nameIsWhite = profileNameIsWhiteOverPhoto(nameOnDark: titles.nameOnDark, isDarkTheme: theme.overallDarkAppearance, look: snapshot.look)
                colors.name = nameIsWhite ? .white : .black
                colors.status = nameIsWhite ? UIColor(white: 1.0, alpha: 0.75) : UIColor(white: 0.0, alpha: 0.6)
                colors.pillText = titles.statusOnDark ? .white : .black
                colors.pillGlass = .glass(tint: nil, isDark: titles.statusOnDark)
            } else {
                // Over the expanded photo the level is white with its number cut out (today's).
                colors.levelBackground = .white
                colors.levelForeground = .clear
            }
        }
        var pills = ProfileHeaderView.Pills()
        if let statusBadgeTitle {
            pills.statusBadge = (ProfileHeaderView.statusBadgeText(statusBadgeTitle, color: colors.pillText), statusBadgeTitle)
        }
        // The balance pill is the page's, in the music island's row (`updateBalancePill`).
        let balance = balanceAmount.map { amount in
            (content: ProfileHeaderView.balanceContent(title: balanceTitle, amount: amount, decimalSeparator: dateTimeFormat.decimalSeparator, color: colors.pillText, iconColor: colors.pillIcon), accessibilityLabel: strings.Wallet_Send_Balance(amount).string)
        }

        self.restColors = (colors.name, colors.status, gradient.flatMap { UIColor($0.top, alpha: 0.55) })
        let titleRoomWidth = page.titleRoomInsets.map { max(0.0, bandWidth - $0.left - $0.right) } ?? profileTitleRoomWidth(bandWidth: bandWidth, rowButtonCount: titleRowButtonCount)
        let titleMaxWidth = min(ProfileCollapseMetrics.titleMaxWidthLimit, titleRoomWidth)
        transition.setFrame(view: self.headerView, frame: CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: layout.contentBottom)))
        // The layout places the header's children at rest, at scroll 0, where the header carries no scroll; the pass
        // that follows carries it again (`applyHeaderCarry`). No transaction of its own: in a turn with none open yet (the
        // look switch's layout, dispatched from the scroll) an explicit one is the outermost and commits at once, so the
        // header showed uncarried until the pass's commit: the title jumped up by the scroll for two frames as a coloured
        // header turned standard under a drag (the user, 2026-12-01, @durov). A view's own layer has no implicit action.
        if self.headerView.bounds.minY != 0.0 {
            UIView.performWithoutAnimation {
                self.headerView.bounds.origin.y = 0.0
            }
        }
        // A Saved sub-chat's header shows the saved peer (today's `savedMessagesPeer ?? peer`, slice 7a).
        self.headerView.update(context: context, peer: page.headerPeer, snapshot: snapshot, nameLines: nameLines, layout: layout, bandMinX: bandMinX, bandWidth: bandWidth, titleMaxWidth: titleMaxWidth, colors: colors, pills: pills, theme: theme, strings: strings, motionIsBaked: self.pageMotion.isBaked, transition: transition)
        self.applyAvatarUpload()
        self.headerView.updateStoryRing(self.isEditing ? nil : self.storyRing, colors: profileStoryRingColors(context: context, theme: theme, peer: self.peer), isLoading: self.isLoadingStories, transition: transition)
        // The rest geometry the per-scroll pass reads (`applyHeaderMotion`). The island: the screen's cutout, else a
        // status-bar pill just above the screen's top where the page reaches it (spec §4.4).
        // The cutout of the phone itself (`DeviceMetrics.cutout`: under Display Zoom the profile matched by size can be
        // another model's), with a notch's corners for the black's outline.
        let cutout = page.deviceMetrics.cutout
        let island = profileIslandRect(cutout: cutout?.frame, statusBarHeight: page.statusBarHeight, reachesScreenTop: page.reachesScreenTop, bandMinX: bandMinX, bandWidth: bandWidth)
        let restGeometry = ProfileCollapseInput(
            scroll: 0.0,
            rowCenterY: rowCenterY,
            header: layout,
            bandMinX: bandMinX,
            bandWidth: bandWidth,
            nameLineCount: nameLines.lines.count,
            nameRestCenter: self.headerView.nameRestCenter,
            island: island,
            nameWidth: ProfileHeaderView.titleWidth(snapshot, fontSize: ProfileCollapseMetrics.nameFontSize),
            titleNameWidth: ProfileHeaderView.titleWidth(snapshot, fontSize: ProfileCollapseMetrics.titleNameFontSize),
            statusWidth: ProfileHeaderView.statusWidth(snapshot),
            titleStatusWidth: ProfileHeaderView.statusWidth(snapshot, fontSize: ProfileCollapseMetrics.titleStatusFontSize),
            titleMaxWidth: titleMaxWidth,
            titleRoomWidth: titleRoomWidth,
            titleRoomInsets: page.titleRoomInsets,
            islandCornerRadius: cutout?.bottomCornerRadius
        )
        self.headerView.restGeometry = restGeometry
        self.screenCornerRadius = page.deviceMetrics.screenCornerRadius
        self.photoCanExpand = hasPhoto && profilePhotoExpansionFits(containerSize: availableSize, bandWidth: bandWidth)
        self.photoView.accessibilityLabel = strings.Privacy_ProfilePhoto
        self.photoView.updateStories(self.photoStoryParams(peer: self.peer))
        let reachesScreenTop = page.reachesScreenTop
        self.photoView.update(context: context, peer: self.peer, width: bandWidth, statusBarHeight: page.statusBarHeight, cutoutBottom: reachesScreenTop ? cutout?.frame.maxY : nil, isExpanded: self.isPhotoExpanded)
        self.updateAvatarHasMenu()
        self.photoView.listContainer?.view.isUserInteractionEnabled = self.isPhotoExpanded
        let restCollapse = profileCollapse(restGeometry)
        let collapsedScroll = restCollapse.collapsedScroll
        let hiddenScroll = restCollapse.hiddenScroll
        self.collapsedScroll = collapsedScroll
        self.hiddenScroll = hiddenScroll

        self.updateMusicIsland(frame: layout.musicIslandFrame, content: musicContent, gradient: gradient, ink: ink, theme: theme, strings: strings, transition: transition)
        self.updateBalancePill(frame: layout.balancePillFrame, balance: balance, gradient: gradient, isDark: theme.overallDarkAppearance, transition: transition)
        return ProfilePageHeaderResult(layout: layout, colors: colors, ink: ink, restGeometry: restGeometry, collapsedScroll: collapsedScroll, hiddenScroll: hiddenScroll)
    }

    /// Whether the open photo is dark behind the name and behind the status: the photo's bottom (`currentPageTopLightness`)
    /// rows faded into the page's colour as its tail draws it, about 35 % of the page's colour behind the name and 55 %
    /// behind the status (measured on light and dark photos in both themes). Dark where white text has the higher
    /// contrast (relative luminance under 0.179). The name and the status line take their colour from `nameOnDark`
    /// (`profileNameIsWhiteOverPhoto`); the pills' text and glass from `statusOnDark`.
    func titlesOverPhoto(page: UIColor) -> (nameOnDark: Bool, statusOnDark: Bool) {
        let photo = self.photoView.currentPageTopLightness()
        var pr: CGFloat = 0.0, pg: CGFloat = 0.0, pb: CGFloat = 0.0, pa: CGFloat = 0.0
        if !page.getRed(&pr, green: &pg, blue: &pb, alpha: &pa) {
            var white: CGFloat = 0.0
            page.getWhite(&white, alpha: &pa)
            pr = white
            pg = white
            pb = white
        }
        func isDark(pageShare w: CGFloat) -> Bool {
            func linear(_ c: CGFloat) -> CGFloat {
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            let r = photo.bottomRed + (pr - photo.bottomRed) * w
            let g = photo.bottomGreen + (pg - photo.bottomGreen) * w
            let b = photo.bottomBlue + (pb - photo.bottomBlue) * w
            let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
            return luminance < 0.179
        }
        return (isDark(pageShare: 0.35), isDark(pageShare: 0.55))
    }

    /// The page's content size: the scroller's content height (a write guarded as a layout's, `isUpdating`) and the
    /// content host's frame, keeping the host's bounds origin (the expanded photo's shift).
    func setContentSize(_ contentSize: CGSize) {
        if self.pageScroller.contentHeight != contentSize.height {
            self.isUpdating = true
            self.pageScroller.contentHeight = contentSize.height
            self.isUpdating = false
        }
        self.pageContentView.center = CGPoint(x: contentSize.width / 2.0, y: contentSize.height / 2.0)
        self.pageContentView.bounds = CGRect(origin: CGPoint(x: 0.0, y: self.pageContentView.bounds.minY), size: contentSize)
    }

    /// The bar's glass for the look (`barGlass` over the photo): tinted with the gradient's top, else plain.
    func applyLookGlass(gradient: ProfileGradient?) {
        self.hasGradient = gradient != nil
        if let gradient {
            self.ownGlass = .tinted(UIColor(gradient.top, alpha: 0.55))
        } else {
            self.ownGlass = .plain
        }
    }

    /// The switch puts the page at the top: from a scrolled page the content slides there as it dissolves (each view
    /// dissolves where it is, so a jump of the scroll would move their old images at once). The pocket stays where it
    /// was on screen, sliding only by its lift's change (`previousPocketLift`, `shownPocketLift` before the switch's
    /// layout): edit mode has no pin, so a page short of it lifts the band over the tabs at once.
    func animateEditSwitchScroll(from previousOffset: CGFloat, pocketAlpha previousPocketAlpha: CGFloat, pocketLift previousPocketLift: CGFloat) {
        let duration = ProfilePageCore.editSwitchDuration
        let delta = previousOffset - self.pageScroller.offset
        if abs(delta) > 0.5 {
            self.pageScroller.contentView.layer.animate(from: NSValue(cgPoint: CGPoint(x: 0.0, y: delta)), to: NSValue(cgPoint: CGPoint()), keyPath: "bounds.origin", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
        }
        let liftChange = self.shownPocketLift - previousPocketLift
        let pocketDelta = delta + liftChange
        if abs(pocketDelta) > 0.5 {
            self.pocketView.layer.animate(from: NSValue(cgPoint: CGPoint(x: 0.0, y: pocketDelta)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
        }
        // The view kept at the screen's top took the new lift at once: it slides the other way, so it stays there.
        if abs(liftChange) > 0.5, let pocketScreenFixedView = self.pocketScreenFixedView {
            pocketScreenFixedView.layer.animate(from: NSValue(cgPoint: CGPoint(x: 0.0, y: -liftChange)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
        }
        if abs(previousPocketAlpha - self.pocketView.alpha) > 0.001 {
            self.pocketView.layer.animate(from: NSNumber(value: Float(previousPocketAlpha - self.pocketView.alpha)), to: NSNumber(value: Float(0.0)), keyPath: "opacity", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
        }
    }

    /// The header's colours over edit mode's switch: edit mode shows the standard look, so they leave as it opens and come
    /// back as it closes, in one fade of the colour view from what showed before the switch (`previousPresence`,
    /// `shownHeaderColorPresence`). Only this fade: the profile's dissolve, crossing it, showed the colours in mid-switch
    /// from the open photo (it crossed the colourless page over the photo into colours fading out), and Settings v2's
    /// does not take the colour view at all. What the switch's layout started on the colours' other parts settles at once
    /// under it: from the open photo, the photo's collapse brings them back (`fadeView`), and from a collapsed header the
    /// latch's reset does (`colorLayer`).
    func animateEditSwitchHeaderColor(from previousPresence: CGFloat?) {
        guard let view = self.headerColorView, let previousPresence else {
            return
        }
        view.fadeView.layer.removeAnimation(forKey: "opacity")
        view.colorLayer.removeAnimation(forKey: "opacity")
        let parts = view.fadeView.alpha * CGFloat(view.colorLayer.opacity)
        guard parts > 0.001 else {
            return
        }
        let from = min(1.0, previousPresence / parts)
        if abs(from - view.alpha) > 0.001 {
            view.layer.animateAlpha(from: from, to: view.alpha, duration: ProfilePageCore.editSwitchDuration)
        }
    }

    /// How much of the header's colours shows on screen now, before a switch's layout (`animateEditSwitchHeaderColor`):
    /// the colour view's alpha (a chat tab's reveal, edit mode), the photo's fade and the latch's presence.
    var shownHeaderColorPresence: CGFloat? {
        guard let view = self.headerColorView else {
            return nil
        }
        func shown(_ layer: CALayer) -> CGFloat {
            return CGFloat(layer.presentation()?.opacity ?? layer.opacity)
        }
        return shown(view.layer) * shown(view.fadeView.layer) * shown(view.colorLayer)
    }

    /// Moves the edit page to `offset` with `transition` (the keyboard's, or the field's focus). The soft edge,
    /// fixed to the screen's top, moves with the page's bounds so it stays there.
    func setEditOffset(_ offset: CGFloat, transition: ComponentTransition) {
        let previousOffset = self.pageScroller.offset
        guard abs(previousOffset - offset) > 0.5 else {
            return
        }
        self.isUpdating = true
        self.pageScroller.setOffset(offset, notifies: false)
        self.isUpdating = false
        self.pageMotion.apply(afterLayout: false)
        if !transition.animation.isImmediate {
            // Additive, so it adds to edit mode's switch slide still running (`animateEditSwitchScroll`).
            transition.animateBoundsOrigin(view: self.pageScroller.contentView, from: CGPoint(x: 0.0, y: previousOffset - offset), to: CGPoint(), additive: true)
            transition.animatePosition(view: self.pocketView, from: CGPoint(x: 0.0, y: previousOffset - offset), to: CGPoint(), additive: true)
        }
    }
}

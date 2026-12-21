import CoreGraphics
import Foundation

/// The prototype's curves (F, conventions; `Helpers.swift`'s `Curve`).
public enum ProfileCurve {
    /// clamp((x − a)/(b − a), 0, 1).
    public static func ramp(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        return min(1.0, max(0.0, (x - a) / (b - a)))
    }

    /// Smoothstep: x²(3 − 2x), on x clamped to 0…1.
    public static func smooth(_ x: CGFloat) -> CGFloat {
        let t = min(1.0, max(0.0, x))
        return t * t * (3.0 - 2.0 * t)
    }

    public static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        return a + (b - a) * t
    }

    /// Two layouts of one text trading places as `t` runs 0 (title) → 1 (block): the block is full by 0.5, the title
    /// fades only over 0.5…0.7, so the text never looks pale (`Curve.crossfade`).
    public static func crossfade(_ t: CGFloat) -> (title: CGFloat, block: CGFloat) {
        return (1.0 - smooth(ramp(t, 0.5, 0.7)), smooth(ramp(t, 0.3, 0.5)))
    }
}

/// The prototype's scroll-collapse numbers (F §3.7, `ProfileScroll.swift`, `ProfileMorph.swift:1120-1185`), as offsets
/// from the bar's button row centre (86 on 402 × 874).
public enum ProfileCollapseMetrics {
    /// The avatar is drawn into the island from the first point of scroll to 135 (the user's ruling, 2026-11-11, over the
    /// prototype's 8 pt hold: a scroll that moved the page with the avatar standing still read as travel before the
    /// collapse).
    public static let suctionStart: CGFloat = 0.0
    public static let suctionEnd: CGFloat = 135.0
    /// The circle's radius falls as (1 − p)^0.85.
    public static let radiusExponent: CGFloat = 0.85
    /// The suction's layer fades in over these scrolls (it lies over the gifts from there).
    public static let suctionFadeInStart: CGFloat = 0.5
    public static let suctionFadeInEnd: CGFloat = 8.0
    /// The collapsed title's name and status centres: the chat pill's, 79.2 and 95.9 at row 86.
    public static let titleNameOffset: CGFloat = -6.8
    public static let titleStatusOffset: CGFloat = 9.9
    /// The title morphs over the last 36 pt before it locks.
    public static let titleMorph: CGFloat = 36.0
    /// The collapsed header's bottom: 112 at row 86.
    public static let headerBottomOffset: CGFloat = 26.0
    /// The name and status at rest, and as the title (the chat pill's 17 and 11 pt).
    public static let nameFontSize: CGFloat = 28.0
    public static let statusFontSize: CGFloat = 17.0
    public static let titleNameFontSize: CGFloat = 17.0
    public static let titleStatusFontSize: CGFloat = 11.0
    /// The title is never wider than the chat pill's (212 less 16 per side).
    public static let titleMaxWidthLimit: CGFloat = 180.0
    /// A right bar key and the gap to the next (not measured on a user's profile, which shows at most one).
    public static let barKeyPitch: CGFloat = 52.0
    /// The bar's own key metrics, for a bar whose keys are measured (`profileBarKeysExtent`): an icon key's width, a
    /// text key's inset each side of its 17 pt text (`NavigationButtonComponent`), and UIKit's gap between two right
    /// pills (`navigationBarInterSectionSpacing`).
    public static let barIconKeyWidth: CGFloat = 44.0
    public static let barTextKeyInset: CGFloat = 12.0
    public static let barKeySpacing: CGFloat = 12.0
    /// The soft edge under the header fades in over 20 pt past the scroll at which the first content under the titles
    /// (the pill row, else the buttons) reaches the edge's clear bottom (`pocketBottomOffset`).
    public static let pocketFade: CGFloat = 20.0
    /// The soft edge's band below the bar's row centre: opaque to R − 14, half at R + 22, clear by R + 58 (F's 172 pt
    /// band with its erfc edge at 108 pt, σ 18, rebased on the row centre).
    public static let pocketBottomOffset: CGFloat = 58.0
    /// With the tabs pinned the soft edge reaches over the tab strip and clears at the bar's bottom + 68, as today's
    /// screen's edge does (`navigationHeight + 18`, moved down 50 pt as the tabs pin): 2 pt past the strip (10 + 40 +
    /// 10 + 6), where the tab's first row starts.
    public static let pocketPinnedBottomOffset: CGFloat = 68.0
    /// The level badge stops taking taps here.
    public static let levelTapLimit: CGFloat = 30.0
    /// Without a cutout, the stand-in pill's width (the prototype's fallback island, 126 pt).
    public static let pillWidth: CGFloat = 126.0
}

/// The collapsed title's room between the bar's keys, as insets from the band's edges, when the two sides' keys differ
/// (Settings: QR on the left, Search and a text Edit key on the right; `profileTitleRoomInsets`).
public struct ProfileTitleRoomInsets: Equatable {
    public var left: CGFloat
    public var right: CGFloat

    public init(left: CGFloat, right: CGFloat) {
        self.left = left
        self.right = right
    }
}

/// What the scrolled header depends on: the scroll and the rest layout.
public struct ProfileCollapseInput: Equatable {
    public var scroll: CGFloat
    public var rowCenterY: CGFloat
    public var header: ProfileHeaderLayout
    public var bandMinX: CGFloat
    public var bandWidth: CGFloat
    public var nameLineCount: Int
    /// The name block's centre at rest. Marks shift it off the band's middle (`profileNameLineMinX`), and an overflowing
    /// line is left-aligned.
    public var nameRestCenter: CGPoint
    /// Where the avatar goes (`profileIslandRect`); nil: it rides the page.
    public var island: CGRect?
    /// The island's bottom corners where it is a notch (larger than half its height: `DeviceMetrics.Cutout`); nil: a
    /// capsule. Only the suck-in's black outline reads it (`profileSuctionPaths`).
    public var islandCornerRadius: CGFloat?
    /// One-line widths: the name at 28 and 17 pt, the status at 17 and 11 pt.
    public var nameWidth: CGFloat
    public var titleNameWidth: CGFloat
    public var statusWidth: CGFloat
    public var titleStatusWidth: CGFloat
    /// The one-line title's width: the bar's room, never wider than the chat pill's (`profileTitleMaxWidth`).
    public var titleMaxWidth: CGFloat
    /// The bar's whole room between its keys (`profileTitleRoomWidth`), the narrowest of its key sets': a one-line name
    /// whose window, scaled to the title's size, fits it only scales, and the docked title is never wider.
    public var titleRoomWidth: CGFloat
    /// Where the room lies beside the keys the bar shows now (the profile's follow the open tab's set as the tabs pin),
    /// when the keys on the two sides differ; nil: centred on the band.
    public var titleRoomInsets: ProfileTitleRoomInsets?

    public init(scroll: CGFloat, rowCenterY: CGFloat, header: ProfileHeaderLayout, bandMinX: CGFloat, bandWidth: CGFloat, nameLineCount: Int, nameRestCenter: CGPoint, island: CGRect?, nameWidth: CGFloat, titleNameWidth: CGFloat, statusWidth: CGFloat, titleStatusWidth: CGFloat, titleMaxWidth: CGFloat, titleRoomWidth: CGFloat, titleRoomInsets: ProfileTitleRoomInsets? = nil, islandCornerRadius: CGFloat? = nil) {
        self.scroll = scroll
        self.rowCenterY = rowCenterY
        self.header = header
        self.bandMinX = bandMinX
        self.bandWidth = bandWidth
        self.nameLineCount = nameLineCount
        self.nameRestCenter = nameRestCenter
        self.island = island
        self.nameWidth = nameWidth
        self.titleNameWidth = titleNameWidth
        self.statusWidth = statusWidth
        self.titleStatusWidth = titleStatusWidth
        self.titleMaxWidth = titleMaxWidth
        self.titleRoomWidth = titleRoomWidth
        self.titleRoomInsets = titleRoomInsets
        self.islandCornerRadius = islandCornerRadius
    }
}

/// The scrolled header. Points are in screen coordinates.
public struct ProfileCollapse: Equatable {
    /// 0…1: the avatar drawn into the island.
    public let suction: CGFloat
    public let avatarCenter: CGPoint
    public let avatarRadius: CGFloat
    /// The suction's shading: the bridge's softness `k` (pt), the photo's darkening, the island's 36 pt shade, the soft
    /// copy's alpha and the layer's own alpha.
    public let bridgeSoftness: CGFloat
    public let darkening: CGFloat
    public let islandShade: CGFloat
    public let softCopyAlpha: CGFloat
    public let suctionAlpha: CGFloat
    /// 0…1: the name has become the title.
    public let titleFraction: CGFloat
    public let nameCenter: CGPoint
    public let nameScale: CGFloat
    /// The name block, and the one-line 17 pt title that replaces it when the block cannot scale into the title.
    public let nameBlockAlpha: CGFloat
    public let titleLineAlpha: CGFloat
    public let titleLineScale: CGFloat
    public let statusCenter: CGPoint
    public let statusScale: CGFloat
    /// How far the docked title (name and status) slides off the band's centre into the room between the keys: none
    /// while it fits centred, the full slide once docked (`titleFraction`). Never hidden instead (the user, 2026-11-20).
    public let titleShift: CGFloat
    /// The level badge's shown fraction (scale 0.5 → 1 and alpha).
    public let levelFraction: CGFloat
    public let pillsAlpha: CGFloat
    public let isLevelTappable: Bool
    /// The scroll at which the content's top reaches the collapsed header's bottom.
    public let collapsedScroll: CGFloat
    /// The release's hidden stop: the buttons hidden too (the user asked for the hide to cover them, 2026-11-11), where
    /// the content below them (the card's place, 99 under their top, the implementer's call) reaches the collapsed
    /// header's bottom. The collapsed scroll without buttons.
    public let hiddenScroll: CGFloat
    /// The soft edge under the header.
    public let pocketAlpha: CGFloat
}

/// The scroll the titles take their pose from: the page's, less the expanded photo's shift, which carries them down with
/// the content. A title that reaches the bar then locks there while the photo still closes on a page scrolling on; at
/// rest and in a stretch it is the same as adding the shift.
public func profileTitleScroll(scroll: CGFloat, photoShift: CGFloat) -> CGFloat {
    return scroll - photoShift
}

extension ProfileCollapse {
    /// The round avatar's circle, on screen.
    public var avatarFrame: CGRect {
        return CGRect(x: self.avatarCenter.x - self.avatarRadius, y: self.avatarCenter.y - self.avatarRadius, width: self.avatarRadius * 2.0, height: self.avatarRadius * 2.0)
    }
}

public func profileCollapse(_ input: ProfileCollapseInput) -> ProfileCollapse {
    typealias M = ProfileCollapseMetrics
    typealias C = ProfileCurve

    let scroll = input.scroll
    let header = input.header
    let rowCenterY = input.rowCenterY
    let bandMidX = input.bandMinX + input.bandWidth / 2.0

    // The avatar: from the first point of scroll it moves linearly to the island's centre as its circle melts.
    let rest = header.avatarFrame
    let restRadius = rest.width / 2.0
    var suction: CGFloat = 0.0
    var avatarCenter = CGPoint(x: rest.midX, y: rest.midY - scroll)
    var avatarRadius = restRadius
    var suctionAlpha: CGFloat = 0.0
    if let island = input.island {
        suction = C.ramp(scroll, M.suctionStart, M.suctionEnd)
        if scroll >= 0.0 {
            avatarCenter = CGPoint(x: C.mix(rest.midX, island.midX, suction), y: C.mix(rest.midY, island.midY, suction))
        }
        avatarRadius = restRadius * pow(max(0.0, 1.0 - suction), M.radiusExponent)
        suctionAlpha = C.smooth(C.ramp(scroll, M.suctionFadeInStart, M.suctionFadeInEnd)) * (1.0 - C.smooth(C.ramp(suction, 0.96, 1.0)))
    }
    if scroll < 0.0 {
        // The pull's stretch (F §3.6): the avatar follows at 0.6 and grows, as the photo's circle does (`profilePhoto`).
        let stretch = -scroll
        avatarCenter = CGPoint(x: rest.midX, y: rest.midY + ProfilePhotoMetrics.stretchFollow * stretch)
        avatarRadius = restRadius * (1.0 + stretch * ProfilePhotoMetrics.stretchGrowth)
    }
    let bridgeSoftness = C.mix(4.0, 24.0, C.smooth(C.ramp(suction, 0.05, 0.4))) * (1.0 - 0.85 * C.smooth(C.ramp(suction, 0.7, 1.0)))
    let darkening = C.smooth(C.ramp(suction, 0.35, 0.95))
    let islandShade = C.smooth(C.ramp(suction, 0.0, 0.3))
    let softCopyAlpha = C.smooth(C.ramp(suction, 0.2, 0.7))

    // The title: the name rides the page until it reaches the chat pill's name line, shrinking over the last 36 pt.
    let nameRest = input.nameRestCenter
    let lockY = rowCenterY + M.titleNameOffset
    let collapse = nameRest.y - lockY
    let titleFraction = C.smooth(C.ramp(scroll, collapse - M.titleMorph, collapse))
    let t = 1.0 - titleFraction
    let fontRatio = M.titleNameFontSize / M.nameFontSize
    // A one-line name keeps its rest layout and only scales (the prototype's: no two-layout crossfade on a slow scroll),
    // an overflowing one too, while its window at the title's size fits the bar's room. Two lines, or a room too narrow,
    // crossfade into the one-line title.
    let scaledWindow = min(input.nameWidth, header.nameMaxWidth) * fontRatio
    let usesTitleLine = input.nameLineCount > 1 || scaledWindow > input.titleRoomWidth
    let nameScale: CGFloat
    if usesTitleLine || input.nameWidth <= 0.0 {
        nameScale = C.mix(fontRatio, 1.0, t)
    } else {
        nameScale = C.mix(input.titleNameWidth, input.nameWidth, t) / input.nameWidth
    }
    var nameCenter = CGPoint(x: bandMidX + (nameRest.x - bandMidX) * nameScale, y: max(nameRest.y - scroll, lockY))
    var nameBlockAlpha: CGFloat = 1.0
    var titleLineAlpha: CGFloat = 0.0
    var titleLineScale: CGFloat = 1.0
    if usesTitleLine {
        let fade = C.crossfade(t)
        titleLineAlpha = fade.title
        nameBlockAlpha = fade.block
        titleLineScale = nameScale / fontRatio
    }

    // The docked title keeps to the room between the bar's keys: centred on the band while it fits there, else slid
    // into the room (a navigation bar's title), and a status line wider than the whole room shrinks to it.
    let roomMinX: CGFloat
    let roomMaxX: CGFloat
    if let insets = input.titleRoomInsets {
        roomMinX = input.bandMinX + insets.left
        roomMaxX = input.bandMinX + input.bandWidth - insets.right
    } else {
        roomMinX = bandMidX - input.titleRoomWidth / 2.0
        roomMaxX = bandMidX + input.titleRoomWidth / 2.0
    }
    let roomWidth = max(0.0, roomMaxX - roomMinX)
    // The name block's marks sit beside the text; at rest they shift its centre off the band's by half their width.
    let dockedMarksWidth = 2.0 * abs(bandMidX - nameRest.x) * fontRatio
    let dockedNameWidth = usesTitleLine ? min(input.titleNameWidth, input.titleMaxWidth) : input.titleNameWidth + dockedMarksWidth
    // Its size keeps to the narrowest room of the bar's key sets (`titleRoomWidth`), its place to the room the keys shown
    // leave: the keys swap as the tabs pin, and the title only moves (the user, 2026-12-04).
    let dockedStatusWidth = min(input.titleStatusWidth, min(roomWidth, input.titleRoomWidth))
    let dockedHalf = max(dockedNameWidth, dockedStatusWidth) / 2.0
    let dockedCenterX = roomWidth >= dockedHalf * 2.0 ? min(max(bandMidX, roomMinX + dockedHalf), roomMaxX - dockedHalf) : (roomMinX + roomMaxX) / 2.0
    let titleShift = (dockedCenterX - bandMidX) * titleFraction
    nameCenter.x += titleShift

    // The status follows the name with the title's gap; the level and the pills fade, and it re-centres.
    let statusScale: CGFloat
    if input.statusWidth > 0.0 {
        statusScale = C.mix(dockedStatusWidth, input.statusWidth, t) / input.statusWidth
    } else {
        statusScale = C.mix(M.titleStatusFontSize / M.statusFontSize, 1.0, t)
    }
    let hasLevel = header.levelFrame != nil
    let levelFraction = hasLevel ? C.smooth(C.ramp(t, 0.45, 0.95)) : 0.0
    let pillsAlpha = t
    let levelShift = hasLevel ? ProfileHeaderMetrics.levelShift : 0.0
    let pillShift = header.statusShiftX - levelShift
    let statusGap = C.mix(header.statusCenterY - nameRest.y, M.titleStatusOffset - M.titleNameOffset, titleFraction)
    let statusCenter = CGPoint(x: bandMidX + titleShift + levelShift * levelFraction + pillShift * pillsAlpha, y: nameCenter.y + statusGap)

    // The content's top (the buttons') reaches the collapsed header's bottom.
    // The Balance pill's row (shared with the music island) pushes the content down 40.
    let pillInset = header.balancePillFrame != nil ? ProfileMusicIslandMetrics.push : 0.0
    let contentTop = header.statusCenterY + ProfileHeaderMetrics.buttonsBelowStatus + pillInset
    let collapsedScroll = max(collapse, contentTop - (rowCenterY + M.headerBottomOffset))
    let hiddenScroll = header.buttonFrames.isEmpty ? collapsedScroll : max(collapsedScroll, contentTop + ProfileHeaderMetrics.cardBelowButtonsTop - (rowCenterY + M.headerBottomOffset))
    // The soft edge comes in as the first content under the titles (the music island and Balance pill's row when there
    // is one, 40 above the buttons, else the buttons) reaches the edge's own clear bottom, so it is whole before the
    // content reaches the collapsed header's bottom (the user, 2026-12-01: the row passed under the title with no edge,
    // then "It should start even sooner"). The edge lies under the header's views: the docking title is not under it.
    let pillRowTop = [header.musicIslandFrame, header.balancePillFrame].compactMap { $0?.minY }.min()
    let firstContentTop = min(contentTop, pillRowTop ?? contentTop)
    let pocketStart = max(0.0, firstContentTop - (rowCenterY + M.pocketBottomOffset))
    let pocketAlpha = C.smooth(C.ramp(scroll, pocketStart, pocketStart + M.pocketFade))

    return ProfileCollapse(
        suction: suction,
        avatarCenter: avatarCenter,
        avatarRadius: avatarRadius,
        bridgeSoftness: bridgeSoftness,
        darkening: darkening,
        islandShade: islandShade,
        softCopyAlpha: softCopyAlpha,
        suctionAlpha: suctionAlpha,
        titleFraction: titleFraction,
        nameCenter: nameCenter,
        nameScale: nameScale,
        nameBlockAlpha: nameBlockAlpha,
        titleLineAlpha: titleLineAlpha,
        titleLineScale: titleLineScale,
        statusCenter: statusCenter,
        statusScale: statusScale,
        titleShift: titleShift,
        levelFraction: levelFraction,
        pillsAlpha: pillsAlpha,
        isLevelTappable: scroll < M.levelTapLimit,
        collapsedScroll: collapsedScroll,
        hiddenScroll: hiddenScroll,
        pocketAlpha: pocketAlpha
    )
}

/// The suction overlay's frame for a layout: the island and the rest avatar, outset by the widest bridge (24 pt) and
/// its edge (2 pt), on whole pixels. Every pose of the scroll lies inside it, so the layer keeps one size and one
/// allocation while only its parameters change per tick.
public func profileSuctionArea(island: CGRect, restAvatarFrame: CGRect, screenScale: CGFloat) -> CGRect {
    let area = island.union(restAvatarFrame).insetBy(dx: -26.0, dy: -26.0)
    let scale = max(1.0, screenScale)
    let minX = floor(area.minX * scale) / scale
    let minY = floor(area.minY * scale) / scale
    let maxX = ceil(area.maxX * scale) / scale
    let maxY = ceil(area.maxY * scale) / scale
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}

/// Where the avatar is drawn into (spec §4.4): the screen's cutout (the Dynamic Island, or a notch), else a
/// status-bar-height pill centred in the band just above the screen's top, so the suck-in runs as over a cutout while
/// the pill never shows (the user, 2026-11-18: at the top of the screen it showed as a line, as if there were a notch);
/// nil where the page does not reach a screen top with a status bar (phone landscape, a sheet), where the avatar rides
/// the page.
public func profileIslandRect(cutout: CGRect?, statusBarHeight: CGFloat, reachesScreenTop: Bool, bandMinX: CGFloat, bandWidth: CGFloat) -> CGRect? {
    guard reachesScreenTop, statusBarHeight > 0.0 else {
        return nil
    }
    if let cutout {
        return cutout
    }
    let width = ProfileCollapseMetrics.pillWidth
    return CGRect(x: bandMinX + bandWidth / 2.0 - width / 2.0, y: -statusBarHeight, width: width, height: statusBarHeight)
}

/// The collapsed title's room between the bar's keys (J `9fb76143c7`: the wider of the bar's two key sets), centred.
public func profileTitleRoomWidth(bandWidth: CGFloat, rowButtonCount: Int) -> CGFloat {
    let keys = CGFloat(max(1, rowButtonCount))
    let reserve = 16.0 + 44.0 + ProfileCollapseMetrics.barKeyPitch * (keys - 1.0) + 8.0
    return max(0.0, bandWidth - 2.0 * reserve)
}

/// The collapsed title's room between measured keys, as insets from the band's edges: each side's keys' reach
/// (`profileBarKeysExtent`) past the bar's 16 pt edge inset, and 8 pt clear of them.
public func profileTitleRoomInsets(leftKeysExtent: CGFloat, rightKeysExtent: CGFloat) -> ProfileTitleRoomInsets {
    return ProfileTitleRoomInsets(left: 16.0 + leftKeysExtent + 8.0, right: 16.0 + rightKeysExtent + 8.0)
}

/// A text key's width on the bar: its text and the insets, never narrower than an icon key.
public func profileBarTextKeyWidth(textWidth: CGFloat) -> CGFloat {
    typealias M = ProfileCollapseMetrics
    return max(M.barIconKeyWidth, textWidth + M.barTextKeyInset * 2.0)
}

/// A key of the bar's row, for measuring the title's room: an icon key, or a text key whose 17 pt text is `textWidth`.
public enum ProfileBarKey: Equatable {
    case icon
    case text(textWidth: CGFloat)
}

/// The widths of the keys the row keeps: on iPhone Duo the bar's column takes the icons and the text keys stay
/// (`navigationBarIsColumnItem`).
public func profileBarRowKeyWidths(_ keys: [ProfileBarKey], iconsInSideColumn: Bool) -> [CGFloat] {
    return keys.compactMap { key -> CGFloat? in
        switch key {
        case .icon:
            return iconsInSideColumn ? nil : ProfileCollapseMetrics.barIconKeyWidth
        case let .text(textWidth):
            return profileBarTextKeyWidth(textWidth: textWidth)
        }
    }
}

/// How far one side's keys (separate pills, `widths`) reach in from the bar's edge inset; `trailingInset` is how much
/// further in the trailing keys stay to clear a status island beside the bar (iPhone Duo unfolded in portrait,
/// `navigationBarTrailingButtonsInset`).
public func profileBarKeysExtent(widths: [CGFloat], trailingInset: CGFloat = 0.0) -> CGFloat {
    guard !widths.isEmpty else {
        return trailingInset
    }
    return trailingInset + widths.reduce(0.0, +) + ProfileCollapseMetrics.barKeySpacing * CGFloat(widths.count - 1)
}

/// The one-line title's width: the bar's room, never wider than the chat pill's title.
public func profileTitleMaxWidth(bandWidth: CGFloat, rowButtonCount: Int) -> CGFloat {
    return min(ProfileCollapseMetrics.titleMaxWidthLimit, profileTitleRoomWidth(bandWidth: bandWidth, rowButtonCount: rowButtonCount))
}

/// A view laid out beside an anchor at rest (a mark beside the name, a pill beside the status) as the anchor moves to
/// `anchor` and scales by `scale` about its centre.
public func profileFollowerCenter(rest: CGPoint, anchorRest: CGPoint, anchor: CGPoint, scale: CGFloat) -> CGPoint {
    return CGPoint(x: anchor.x + (rest.x - anchorRest.x) * scale, y: anchor.y + (rest.y - anchorRest.y) * scale)
}

/// The status and the open tab's status in the collapsed title, as today's (`PeerInfoHeaderNode.swift:1886-1916`).
public struct ProfilePaneStatusFade: Equatable {
    public let statusAlpha: CGFloat
    public let paneStatusAlpha: CGFloat
    /// How far below its place the tab's status sits while it fades in.
    public let paneStatusOffset: CGFloat

    public init(statusAlpha: CGFloat, paneStatusAlpha: CGFloat, paneStatusOffset: CGFloat) {
        self.statusAlpha = statusAlpha
        self.paneStatusAlpha = paneStatusAlpha
        self.paneStatusOffset = paneStatusOffset
    }
}

/// `pinnedFraction` runs 0 → 1 over the 32 pt before the tabs pin. A different text crossfades with it, rising from 5 pt
/// below; the same text swaps once pinned. Search hides both.
public func profilePaneStatusFade(statusText: String, paneStatusText: String?, pinnedFraction: CGFloat, isSearching: Bool) -> ProfilePaneStatusFade {
    if isSearching {
        return ProfilePaneStatusFade(statusAlpha: 0.0, paneStatusAlpha: 0.0, paneStatusOffset: 0.0)
    }
    guard let paneStatusText else {
        return ProfilePaneStatusFade(statusAlpha: 1.0, paneStatusAlpha: 0.0, paneStatusOffset: 0.0)
    }
    let fraction = min(1.0, max(0.0, pinnedFraction))
    if paneStatusText != statusText {
        return ProfilePaneStatusFade(statusAlpha: 1.0 - fraction, paneStatusAlpha: fraction, paneStatusOffset: (1.0 - fraction) * 5.0)
    }
    if fraction >= 1.0 {
        return ProfilePaneStatusFade(statusAlpha: 0.0, paneStatusAlpha: 1.0, paneStatusOffset: 0.0)
    }
    return ProfilePaneStatusFade(statusAlpha: 1.0, paneStatusAlpha: 0.0, paneStatusOffset: 0.0)
}

/// How much taller the soft edge's band is for pinned tabs: from its rest band's clear bottom
/// (`rowCenterY + pocketBottomOffset`) to the bar's bottom + `pocketPinnedBottomOffset`, under the tab strip. None without
/// tabs, nor while a tab's own navigation content stands in for them (the Saved tab's search), whose first row starts
/// right under the bar.
public func profilePocketPinnedExtension(rowCenterY: CGFloat, navigationHeight: CGFloat, hasPinnableTabs: Bool) -> CGFloat {
    guard hasPinnableTabs else {
        return 0.0
    }
    return max(0.0, navigationHeight + ProfileCollapseMetrics.pocketPinnedBottomOffset - (rowCenterY + ProfileCollapseMetrics.pocketBottomOffset))
}

/// How far the extended band rides above the screen's top: all of the extension while the tabs are not pinned (its clear
/// bottom where the rest band's is), none once they are, moving with the pinned fraction over its 32 pt as today's edge
/// moves down.
public func profilePocketLift(pinnedFraction: CGFloat, pinnedExtension: CGFloat) -> CGFloat {
    return (1.0 - max(0.0, min(1.0, pinnedFraction))) * pinnedExtension
}

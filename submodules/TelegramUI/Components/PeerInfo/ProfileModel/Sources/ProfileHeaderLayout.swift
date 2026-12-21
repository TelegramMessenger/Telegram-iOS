import CoreGraphics

/// What the header's geometry at rest depends on.
public struct ProfileHeaderLayoutInput: Equatable {
    public var width: CGFloat
    /// The centre of the navigation bar's button row: 86 on a 402 × 874 iPhone. Every y is an offset from it.
    public var rowCenterY: CGFloat
    /// The content band's insets: iPhone Duo's side strips, iPad centring. Everything centres in the band.
    public var sideInsetLeft: CGFloat
    public var sideInsetRight: CGFloat
    /// 1 or 2: the name takes at most two lines.
    public var nameLineCount: Int
    public var hasLevel: Bool
    public var buttonCount: Int
    /// 64 each for one-line rows; empty for no card.
    public var cardRowHeights: [CGFloat]
    /// The status text's width, to place the level badge left of it. 0 until measured.
    public var statusWidth: CGFloat
    /// The cards before the info card (the unofficial warning, the calls list), in order: each one's height.
    public var leadingCardHeights: [CGFloat] = []
    /// The "when?" pill after the status (a hidden last seen); zero for none.
    public var statusBadgeSize: CGSize = .zero
    /// The Balance pill under the status; zero for none.
    public var balancePillSize: CGSize = .zero
    /// The buttons' band under the status, buttons or not (today's `+79` for every page but Settings and My Profile).
    public var reservesButtonsBand: Bool = true
    /// The music island's measured width (slice 8b, F §2.7); 0 for none.
    public var musicIslandWidth: CGFloat = 0.0
    /// The status is a pill (a topic's group, which opens it): it sits `statusPillOffset` lower, with all below it.
    public var statusIsPill: Bool = false

    public init(width: CGFloat, rowCenterY: CGFloat, sideInsetLeft: CGFloat, sideInsetRight: CGFloat, nameLineCount: Int, hasLevel: Bool, buttonCount: Int, cardRowHeights: [CGFloat], statusWidth: CGFloat = 0.0) {
        self.width = width
        self.rowCenterY = rowCenterY
        self.sideInsetLeft = sideInsetLeft
        self.sideInsetRight = sideInsetRight
        self.nameLineCount = nameLineCount
        self.hasLevel = hasLevel
        self.buttonCount = buttonCount
        self.cardRowHeights = cardRowHeights
        self.statusWidth = statusWidth
    }
}

/// The header's frames at rest, in the screen's coordinates.
public struct ProfileHeaderLayout: Equatable {
    public let avatarFrame: CGRect
    /// The centre of the name block (`nameLineCount` lines of `ProfileHeaderMetrics.nameLineHeight`).
    public let nameCenterY: CGFloat
    public let nameMaxWidth: CGFloat
    public let statusCenterY: CGFloat
    /// How far the status text sits right of the band centre: +14 when a level badge sits left of it.
    public let statusShiftX: CGFloat
    public let levelFrame: CGRect?
    /// The 54 pt circles.
    public let buttonFrames: [CGRect]
    public let buttonLabelCenterY: CGFloat
    /// Each button's column width, centred on its circle: 74 pt, or the circles' pitch when that is less, so adjacent
    /// columns never overlap on a narrow band.
    public let buttonColumnWidth: CGFloat
    /// The "when?" pill, 7 pt after the status; nil without it.
    public let statusBadgeFrame: CGRect?
    /// The Balance pill, centred under the status; nil without it.
    public let balancePillFrame: CGRect?
    /// The music island, centred under the status; nil without it.
    public let musicIslandFrame: CGRect?
    /// The leading cards' frames, in `leadingCardHeights`' order.
    public let leadingCardFrames: [CGRect]
    /// nil when there are no rows.
    public let cardFrame: CGRect?
    /// Where the tabs begin.
    public let contentBottom: CGFloat
}

/// The prototype's numbers (F §2.0-2.6), as offsets from the bar's button row centre (86 on 402 × 874).
public enum ProfileHeaderMetrics {
    /// Avatar circle diameter (ProfileMorph.swift:39).
    public static let avatarSize: CGFloat = 120.0
    /// Avatar centre: 136 on 402 × 874 (ProfileMorph.swift:40).
    public static let avatarCenterOffset: CGFloat = 50.0
    /// Name, first line centre: 221 (ProfileMorph.swift:41).
    public static let nameCenterOffset: CGFloat = 135.0
    /// The name's line height; a second line pushes everything below it down by this (Name.swift:52-56, ProfileMorph.swift:964-967).
    public static let nameLineHeight: CGFloat = 34.0
    /// The name's maximum width is the band less this: 354 at 402 (Name.swift:52-56).
    public static let nameHorizontalInset: CGFloat = 48.0
    /// "last seen" centre: 251 (ProfileMorph.swift:42).
    public static let statusCenterOffset: CGFloat = 165.0
    /// Level badge side and its gap to the status (Level.swift, ProfileMorph.swift:1089-1090).
    public static let levelSize: CGFloat = 24.0
    public static let levelGap: CGFloat = 4.0
    /// The status shifts right by half the badge and its gap, so the pair is centred: (24 + 4) / 2.
    public static let levelShift: CGFloat = (levelSize + levelGap) / 2.0
    /// Buttons' top below the status centre: 278 (Actions.swift:43).
    public static let buttonsBelowStatus: CGFloat = 27.0
    /// Glass circle diameter (Actions.swift:5-7).
    public static let buttonSize: CGFloat = 54.0
    /// Gap between circles for 3 / 4 / 5 buttons: side margins 78 / 48 / 24 at 402 (Actions.swift:32-41).
    public static let buttonGapThree: CGFloat = 42.0
    public static let buttonGapFour: CGFloat = 30.0
    public static let buttonGapFive: CGFloat = 21.0
    /// Label: 6 pt under the circle, 13 pt tall (Actions.swift:31).
    public static let buttonLabelGap: CGFloat = 6.0
    /// A button's column (its circle and label, the tap target): 74 pt, narrower when the circles are closer.
    public static let buttonColumnWidth: CGFloat = 74.0
    public static let buttonLabelHeight: CGFloat = 13.0
    /// Card top below the buttons' top: 377 (Info.swift:16-20).
    public static let cardBelowButtonsTop: CGFloat = 99.0
    /// The buttons' band today's header adds under the status on every page but Settings and My Profile (PHN:2603).
    public static let buttonsBand: CGFloat = 79.0
    /// Card side margin in the band: 370 wide at 402 (Info.swift:16-20).
    public static let cardHorizontalInset: CGFloat = 16.0
    /// Space under the card (or the buttons) before the tabs.
    public static let contentBottomSpacing: CGFloat = 24.0
    /// Between two cards.
    public static let cardSpacing: CGFloat = 16.0
    /// A status drawn as a pill (a topic's group) sits this much lower, clear of the name, and everything below it with
    /// it (today's `subtitleFrame.origin.y += 11.0` for a button subtitle, PeerInfoHeaderNode). The collapse mixes the
    /// gap to the docked one as the title docks (`profileCollapse`'s `statusGap`), as today's fades its 11 pt.
    public static let statusPillOffset: CGFloat = 11.0
    /// Between the status and the "when?" pill (today's `(badge.width + 7)` centring).
    public static let statusBadgeGap: CGFloat = 7.0
    /// Between the music island and the Balance pill in their row.
    public static let musicRowGap: CGFloat = 8.0

    /// The preferred gap for `count` buttons; more than five keep the five-button gap and shrink to fit.
    public static func buttonGap(count: Int) -> CGFloat {
        switch count {
        case ...3:
            return buttonGapThree
        case 4:
            return buttonGapFour
        default:
            return buttonGapFive
        }
    }
}

public func profileHeaderLayout(_ input: ProfileHeaderLayoutInput) -> ProfileHeaderLayout {
    typealias M = ProfileHeaderMetrics

    let bandLeft = input.sideInsetLeft
    let bandWidth = max(0.0, input.width - input.sideInsetLeft - input.sideInsetRight)
    let cx = bandLeft + bandWidth / 2.0
    let row = input.rowCenterY
    let extraLines = CGFloat(max(0, min(2, input.nameLineCount) - 1))
    let below = extraLines * M.nameLineHeight

    let avatarFrame = CGRect(x: cx - M.avatarSize / 2.0, y: row + M.avatarCenterOffset - M.avatarSize / 2.0, width: M.avatarSize, height: M.avatarSize)
    let nameCenterY = row + M.nameCenterOffset + below / 2.0
    let nameMaxWidth = max(0.0, bandWidth - M.nameHorizontalInset)

    let statusCenterY = row + M.statusCenterOffset + below + (input.statusIsPill ? M.statusPillOffset : 0.0)
    // The level, the status and the "when?" pill centre as one group in the band.
    let hasStatusBadge = input.statusBadgeSize.width > 0.0
    var statusShiftX: CGFloat = input.hasLevel ? M.levelShift : 0.0
    if hasStatusBadge {
        statusShiftX -= (input.statusBadgeSize.width + M.statusBadgeGap) / 2.0
    }
    var levelFrame: CGRect?
    if input.hasLevel {
        let statusMinX = cx + statusShiftX - input.statusWidth / 2.0
        levelFrame = CGRect(x: statusMinX - M.levelGap - M.levelSize, y: statusCenterY - M.levelSize / 2.0, width: M.levelSize, height: M.levelSize)
    }
    var statusBadgeFrame: CGRect?
    if hasStatusBadge {
        let statusMaxX = cx + statusShiftX + input.statusWidth / 2.0
        statusBadgeFrame = CGRect(x: statusMaxX + M.statusBadgeGap, y: statusCenterY - input.statusBadgeSize.height / 2.0, width: input.statusBadgeSize.width, height: input.statusBadgeSize.height)
    }
    // The music island and the Balance pill share one row 27 pt under the status's centre (the user, 2026-11-16: "Balance
    // в стекле как музыка и в один ряд с ней"): 24 pt glass capsules, the island first, `musicRowGap` apart, centred as
    // a pair; the island gives way to the pill on a narrow band. The row pushes everything below it down 40 (F §2.7).
    var musicIslandFrame: CGRect?
    var balancePillFrame: CGRect?
    var rowInset: CGFloat = 0.0
    let hasIsland = input.musicIslandWidth > 0.0
    let hasBalance = input.balancePillSize.width > 0.0
    if hasIsland || hasBalance {
        let available = max(0.0, bandWidth - 2.0 * M.cardHorizontalInset)
        let rowY = statusCenterY + ProfileMusicIslandMetrics.belowStatus
        let rowHeight = ProfileMusicIslandMetrics.height
        let balanceWidth = hasBalance ? min(input.balancePillSize.width, available) : 0.0
        let gap = hasIsland && hasBalance ? M.musicRowGap : 0.0
        let islandWidth = hasIsland ? min(input.musicIslandWidth, max(0.0, available - balanceWidth - gap)) : 0.0
        var x = cx - (islandWidth + gap + balanceWidth) / 2.0
        if hasIsland {
            musicIslandFrame = CGRect(x: x, y: rowY, width: islandWidth, height: rowHeight)
            x += islandWidth + gap
        }
        if hasBalance {
            balancePillFrame = CGRect(x: x, y: rowY, width: balanceWidth, height: rowHeight)
        }
        rowInset = ProfileMusicIslandMetrics.push
    }

    let buttonsTop = statusCenterY + M.buttonsBelowStatus + rowInset
    let count = max(0, input.buttonCount)
    var buttonFrames: [CGRect] = []
    var buttonColumnWidth = M.buttonColumnWidth
    if count > 0 {
        var gap = M.buttonGap(count: count)
        let available = bandWidth - 2.0 * M.cardHorizontalInset
        let circles = CGFloat(count) * M.buttonSize
        if count > 1, circles + CGFloat(count - 1) * gap > available {
            gap = max(0.0, (available - circles) / CGFloat(count - 1))
        }
        if count > 1 {
            buttonColumnWidth = min(M.buttonColumnWidth, M.buttonSize + gap)
        }
        let rowWidth = circles + CGFloat(count - 1) * gap
        var x = cx - rowWidth / 2.0
        for _ in 0 ..< count {
            buttonFrames.append(CGRect(x: x, y: buttonsTop, width: M.buttonSize, height: M.buttonSize))
            x += M.buttonSize + gap
        }
    }
    let buttonLabelCenterY = buttonsTop + M.buttonSize + M.buttonLabelGap + M.buttonLabelHeight / 2.0

    let cardX = bandLeft + M.cardHorizontalInset
    let cardWidth = max(0.0, bandWidth - 2.0 * M.cardHorizontalInset)
    // My Profile has no buttons' band: today's adds its 79 pt only for the other pages (PHN:2599-2608; slice 7b).
    let bandRemoval: CGFloat = input.reservesButtonsBand ? 0.0 : M.buttonsBand
    var cardTop = buttonsTop + M.cardBelowButtonsTop - bandRemoval
    var lastCardBottom: CGFloat?
    var leadingCardFrames: [CGRect] = []
    for height in input.leadingCardHeights {
        let frame = CGRect(x: cardX, y: cardTop, width: cardWidth, height: height)
        leadingCardFrames.append(frame)
        lastCardBottom = frame.maxY
        cardTop = frame.maxY + M.cardSpacing
    }

    var cardFrame: CGRect?
    if !input.cardRowHeights.isEmpty {
        let card = CGRect(x: cardX, y: cardTop, width: cardWidth, height: input.cardRowHeights.reduce(0.0, +))
        cardFrame = card
        lastCardBottom = card.maxY
    }
    let contentBottom: CGFloat
    if let lastCardBottom {
        contentBottom = lastCardBottom + M.contentBottomSpacing
    } else {
        contentBottom = buttonsTop + M.buttonSize + M.contentBottomSpacing - bandRemoval
    }

    return ProfileHeaderLayout(
        avatarFrame: avatarFrame,
        nameCenterY: nameCenterY,
        nameMaxWidth: nameMaxWidth,
        statusCenterY: statusCenterY,
        statusShiftX: statusShiftX,
        levelFrame: levelFrame,
        buttonFrames: buttonFrames,
        buttonLabelCenterY: buttonLabelCenterY,
        buttonColumnWidth: buttonColumnWidth,
        statusBadgeFrame: statusBadgeFrame,
        balancePillFrame: balancePillFrame,
        musicIslandFrame: musicIslandFrame,
        leadingCardFrames: leadingCardFrames,
        cardFrame: cardFrame,
        contentBottom: contentBottom
    )
}

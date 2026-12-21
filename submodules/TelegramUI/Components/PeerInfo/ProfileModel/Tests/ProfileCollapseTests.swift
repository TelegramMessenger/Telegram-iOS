import CoreGraphics
import XCTest
@testable import ProfileModel

/// The scroll-collapse (F §3.7, ProfileScroll.swift) on the prototype's 402 × 874 frame, row centre 86.
final class ProfileCollapseTests: XCTestCase {
    /// Simulator B's island (`_exclusionArea` on the iPhone 18 Pro simulator; the prototype logs the same).
    static let island = CGRect(x: 153.7, y: 14.0, width: 94.7, height: 36.7)

    private func header(lines: Int = 1, hasLevel: Bool = true, balance: Bool = false, buttons: Int = 4, bandMinX: CGFloat = 0.0, bandWidth: CGFloat = 402.0) -> ProfileHeaderLayout {
        var layoutInput = ProfileHeaderLayoutInput(width: 402.0, rowCenterY: 86.0, sideInsetLeft: bandMinX, sideInsetRight: 402.0 - bandMinX - bandWidth, nameLineCount: lines, hasLevel: hasLevel, buttonCount: buttons, cardRowHeights: [64.0, 64.0, 64.0, 64.0], statusWidth: 150.0)
        if balance {
            layoutInput.balancePillSize = CGSize(width: 127.0, height: 20.0)
        }
        return profileHeaderLayout(layoutInput)
    }

    private func input(
        scroll: CGFloat,
        lines: Int = 1,
        hasLevel: Bool = true,
        balance: Bool = false,
        buttons: Int = 4,
        island: CGRect? = ProfileCollapseTests.island,
        nameRestCenterX: CGFloat? = nil,
        nameWidth: CGFloat = 200.0,
        titleNameWidth: CGFloat = 120.0,
        statusWidth: CGFloat = 150.0,
        titleStatusWidth: CGFloat = 97.0,
        titleMaxWidth: CGFloat = 180.0,
        titleRoomWidth: CGFloat = 266.0,
        titleRoomInsets: ProfileTitleRoomInsets? = nil,
        bandMinX: CGFloat = 0.0,
        bandWidth: CGFloat = 402.0
    ) -> ProfileCollapseInput {
        let header = self.header(lines: lines, hasLevel: hasLevel, balance: balance, buttons: buttons, bandMinX: bandMinX, bandWidth: bandWidth)
        return ProfileCollapseInput(
            scroll: scroll,
            rowCenterY: 86.0,
            header: header,
            bandMinX: bandMinX,
            bandWidth: bandWidth,
            nameLineCount: lines,
            nameRestCenter: CGPoint(x: nameRestCenterX ?? (bandMinX + bandWidth / 2.0), y: header.nameCenterY),
            island: island,
            nameWidth: nameWidth,
            titleNameWidth: titleNameWidth,
            statusWidth: statusWidth,
            titleStatusWidth: titleStatusWidth,
            titleMaxWidth: titleMaxWidth,
            titleRoomWidth: titleRoomWidth,
            titleRoomInsets: titleRoomInsets
        )
    }

    func test_collapse_402Portrait_atZero_isRest() {
        let c = profileCollapse(input(scroll: 0.0))
        XCTAssertEqual(c.avatarCenter, CGPoint(x: 201.0, y: 136.0))
        XCTAssertEqual(c.avatarRadius, 60.0)
        XCTAssertEqual(c.nameCenter, CGPoint(x: 201.0, y: 221.0))
        XCTAssertEqual(c.statusCenter, CGPoint(x: 215.0, y: 251.0))
        XCTAssertEqual(c.nameScale, 1.0)
        XCTAssertEqual(c.statusScale, 1.0)
        XCTAssertEqual(c.levelFraction, 1.0)
        XCTAssertEqual(c.pillsAlpha, 1.0)
        XCTAssertEqual(c.nameBlockAlpha, 1.0)
        XCTAssertEqual(c.titleLineAlpha, 0.0)
        XCTAssertEqual(c.suctionAlpha, 0.0)
        XCTAssertEqual(c.pocketAlpha, 0.0)
    }

    // The avatar starts toward the island at the first point of scroll: no travel with the avatar standing still (the
    // user's ruling over the prototype's 8 pt hold).
    func test_collapse_avatarMovesFromTheFirstPoint() {
        let first = profileCollapse(input(scroll: 1.0))
        XCTAssertLessThan(first.avatarCenter.y, 136.0)
        XCTAssertLessThan(first.avatarRadius, 60.0)
        let c = profileCollapse(input(scroll: 8.0))
        XCTAssertEqual(c.suction, 8.0 / 135.0, accuracy: 0.0001)
        XCTAssertEqual(c.avatarCenter.y, 129.858, accuracy: 0.001)
        XCTAssertEqual(c.avatarRadius, 56.964, accuracy: 0.01)
        XCTAssertEqual(c.suctionAlpha, 1.0, accuracy: 0.01)
    }

    func test_collapse_halfwayIntoTheIsland() {
        // p = 67.5 / 135 = 0.5.
        let c = profileCollapse(input(scroll: 67.5))
        XCTAssertEqual(c.suction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(c.avatarCenter.x, 201.025, accuracy: 0.001)
        XCTAssertEqual(c.avatarCenter.y, 84.175, accuracy: 0.001)
        XCTAssertEqual(c.avatarRadius, 33.287, accuracy: 0.01)
        XCTAssertEqual(c.bridgeSoftness, 24.0, accuracy: 0.001)
        XCTAssertEqual(c.darkening, 0.15625, accuracy: 0.0001)
        XCTAssertEqual(c.islandShade, 1.0, accuracy: 0.0001)
        XCTAssertEqual(c.softCopyAlpha, 0.648, accuracy: 0.0001)
        XCTAssertEqual(c.suctionAlpha, 1.0, accuracy: 0.0001)
    }

    func test_collapse_inTheIsland_layerGone() {
        let c = profileCollapse(input(scroll: 135.0))
        XCTAssertEqual(c.avatarCenter.x, 201.05, accuracy: 0.001)
        XCTAssertEqual(c.avatarCenter.y, 32.35, accuracy: 0.001)
        XCTAssertEqual(c.avatarRadius, 0.0)
        XCTAssertEqual(c.bridgeSoftness, 3.6, accuracy: 0.001)
        XCTAssertEqual(c.darkening, 1.0, accuracy: 0.0001)
        XCTAssertEqual(c.suctionAlpha, 0.0)
    }

    func test_collapse_markShiftsTheName_andShrinksWithIt() {
        // A right mark (30 + 6) moves the rest name 18 pt left of the middle.
        XCTAssertEqual(profileCollapse(input(scroll: 0.0, nameRestCenterX: 183.0)).nameCenter.x, 183.0)
        XCTAssertEqual(profileCollapse(input(scroll: 166.0, nameRestCenterX: 183.0)).nameCenter.x, 201.0 - 18.0 * 0.6, accuracy: 0.001)
    }

    // The pull's stretch (F §3.6): the avatar follows at 0.6 and grows by a 300th of the stretch; the titles ride the page.
    // G's stretch-60 measures the circle at x 129…272.67, y 100…243.67.
    func test_collapse_stretch_avatarFollowsAndGrows() {
        let c = profileCollapse(input(scroll: -60.0))
        XCTAssertEqual(c.avatarCenter, CGPoint(x: 201.0, y: 172.0))
        XCTAssertEqual(c.avatarRadius, 72.0, accuracy: 0.0001)
        XCTAssertEqual(c.nameCenter.y, 281.0)
    }

    func test_collapse_titleHalfway() {
        // collapse = 221 - 79.2 = 141.8; the title morphs over 105.8 … 141.8.
        let c = profileCollapse(input(scroll: 123.8))
        XCTAssertEqual(c.titleFraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(c.nameCenter.y, 97.2, accuracy: 0.001)
        XCTAssertEqual(c.statusCenter.y, 120.55, accuracy: 0.001)
        XCTAssertEqual(c.nameScale, 0.8, accuracy: 0.0001)
        XCTAssertEqual(c.statusScale, 123.5 / 150.0, accuracy: 0.0001)
        XCTAssertEqual(c.levelFraction, 0.028, accuracy: 0.0001)
        XCTAssertEqual(c.pillsAlpha, 0.5, accuracy: 0.0001)
    }

    func test_collapse_collapsedTitle_isTheChatPills() {
        let c = profileCollapse(input(scroll: 166.0))
        XCTAssertEqual(c.titleFraction, 1.0)
        XCTAssertEqual(c.nameCenter.y, 79.2, accuracy: 0.001)
        XCTAssertEqual(c.statusCenter.y, 95.9, accuracy: 0.001)
        XCTAssertEqual(c.statusCenter.x, 201.0, accuracy: 0.001)
        XCTAssertEqual(c.nameScale, 0.6, accuracy: 0.0001)
        XCTAssertEqual(c.statusScale, 97.0 / 150.0, accuracy: 0.0001)
        XCTAssertEqual(c.levelFraction, 0.0)
        XCTAssertEqual(c.pillsAlpha, 0.0)
        XCTAssertEqual(c.collapsedScroll, 166.0, accuracy: 0.001)
    }

    func test_collapse_collapsedScroll_twoLines() {
        XCTAssertEqual(profileCollapse(input(scroll: 0.0, lines: 2)).collapsedScroll, 200.0, accuracy: 0.001)
    }

    func test_collapse_collapsedScroll_balancePill() {
        XCTAssertEqual(profileCollapse(input(scroll: 0.0, balance: true)).collapsedScroll, 206.0, accuracy: 0.001)
    }

    // The release's hidden stop is below the buttons too (the user's request, 2026-11-11): where the card's place (99
    // below the buttons' top, 377) reaches the collapsed header's bottom (112), 265. The collapsed scroll stays 166.
    func test_collapse_hiddenScroll_coversTheButtons() {
        let c = profileCollapse(input(scroll: 0.0))
        XCTAssertEqual(c.hiddenScroll, 265.0, accuracy: 0.001)
        XCTAssertEqual(c.collapsedScroll, 166.0, accuracy: 0.001)
    }

    func test_collapse_hiddenScroll_twoLinesAndBalancePill() {
        XCTAssertEqual(profileCollapse(input(scroll: 0.0, lines: 2)).hiddenScroll, 299.0, accuracy: 0.001)
        XCTAssertEqual(profileCollapse(input(scroll: 0.0, balance: true)).hiddenScroll, 305.0, accuracy: 0.001)
    }

    func test_collapse_hiddenScroll_withoutButtons_isTheCollapsedScroll() {
        let c = profileCollapse(input(scroll: 0.0, buttons: 0))
        XCTAssertEqual(c.hiddenScroll, c.collapsedScroll, accuracy: 0.001)
    }

    // The photo closing on a page that scrolls on (one pan): the titles take their pose from the scroll less the photo's
    // shift, so a title that reached the bar stays there; in a stretch they ride down with the photo as before.
    func test_titles_lockInTheBar_whileThePhotoStillShifts() {
        XCTAssertEqual(profileCollapse(input(scroll: profileTitleScroll(scroll: 200.0, photoShift: 40.0))).nameCenter.y, 79.2, accuracy: 0.001)
        XCTAssertEqual(profileCollapse(input(scroll: profileTitleScroll(scroll: -30.0, photoShift: 170.0))).nameCenter.y, 221.0 + 30.0 + 170.0, accuracy: 0.001)
    }

    func test_collapse_avatarFrame_isTheCircle() {
        XCTAssertEqual(profileCollapse(input(scroll: 0.0)).avatarFrame, CGRect(x: 141.0, y: 76.0, width: 120.0, height: 120.0))
        let c = profileCollapse(input(scroll: 67.5))
        XCTAssertEqual(c.avatarFrame.midX, c.avatarCenter.x, accuracy: 0.0001)
        XCTAssertEqual(c.avatarFrame.midY, c.avatarCenter.y, accuracy: 0.0001)
        XCTAssertEqual(c.avatarFrame.width, 2.0 * c.avatarRadius, accuracy: 0.0001)
    }

    // The soft edge comes in as the first content under the titles reaches the edge's own clear bottom (58 below the row
    // centre, 144), so it is in before the content reaches the collapsed header's bottom (112): the buttons' top (278)
    // gets there at 134, and the edge is whole at 154 (the user, 2026-12-01: "It should start even sooner").
    func test_collapse_pocket_fadesOverTwentyPoints() {
        XCTAssertEqual(profileCollapse(input(scroll: 134.0)).pocketAlpha, 0.0)
        XCTAssertEqual(profileCollapse(input(scroll: 144.0)).pocketAlpha, 0.5, accuracy: 0.0001)
        XCTAssertEqual(profileCollapse(input(scroll: 154.0)).pocketAlpha, 1.0)
    }

    // With the music island and Balance pill's row (its top 278, 40 above the buttons' 318) the row is the first content:
    // the same window, not the buttons' 174 (the user, 2026-12-01: the row passed under the title with no edge). The
    // collapsed scroll, where the buttons reach the header, stays 206.
    func test_collapse_pocket_startsAtThePillRow() {
        XCTAssertEqual(profileCollapse(input(scroll: 0.0, balance: true)).collapsedScroll, 206.0, accuracy: 0.001)
        XCTAssertEqual(profileCollapse(input(scroll: 134.0, balance: true)).pocketAlpha, 0.0)
        XCTAssertEqual(profileCollapse(input(scroll: 144.0, balance: true)).pocketAlpha, 0.5, accuracy: 0.0001)
        XCTAssertEqual(profileCollapse(input(scroll: 154.0, balance: true)).pocketAlpha, 1.0)
    }

    func test_collapse_pocket_isWholeBeforeTheContentReachesTheHeader() {
        for balance in [false, true] {
            let c = profileCollapse(input(scroll: 0.0, balance: balance))
            let firstContentTopAtRest: CGFloat = 278.0
            let reachesHeader = firstContentTopAtRest - (86.0 + ProfileCollapseMetrics.headerBottomOffset)
            XCTAssertEqual(profileCollapse(input(scroll: reachesHeader, balance: balance)).pocketAlpha, 1.0)
            XCTAssertEqual(c.pocketAlpha, 0.0)
        }
    }

    func test_collapse_levelTapLimit() {
        XCTAssertTrue(profileCollapse(input(scroll: 29.0)).isLevelTappable)
        XCTAssertFalse(profileCollapse(input(scroll: 30.0)).isLevelTappable)
    }

    func test_collapse_noIsland_avatarRidesThePage() {
        let c = profileCollapse(input(scroll: 70.0, island: nil))
        XCTAssertEqual(c.avatarCenter, CGPoint(x: 201.0, y: 66.0))
        XCTAssertEqual(c.avatarRadius, 60.0)
        XCTAssertEqual(c.suction, 0.0)
        XCTAssertEqual(c.suctionAlpha, 0.0)
    }

    func test_collapse_titleLine_twoLines() {
        // Two lines: the block centre is 238, so collapse = 158.8 and the title morphs over 122.8 … 158.8.
        let collapsed = profileCollapse(input(scroll: 170.0, lines: 2))
        XCTAssertEqual(collapsed.titleLineAlpha, 1.0)
        XCTAssertEqual(collapsed.nameBlockAlpha, 0.0)
        XCTAssertEqual(collapsed.titleLineScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(collapsed.nameScale, 17.0 / 28.0, accuracy: 0.0001)
        let rest = profileCollapse(input(scroll: 70.0, lines: 2))
        XCTAssertEqual(rest.titleLineAlpha, 0.0)
        XCTAssertEqual(rest.nameBlockAlpha, 1.0)
    }

    func test_collapse_titleLine_widerThanTheRoom() {
        // Two keys on a narrow band leave 100 pt: the 200 pt name scaled to 17 pt (121 pt) does not fit.
        let c = profileCollapse(input(scroll: 166.0, titleRoomWidth: 100.0))
        XCTAssertEqual(c.titleLineAlpha, 1.0)
        XCTAssertEqual(c.nameBlockAlpha, 0.0)
        XCTAssertEqual(c.nameScale, 17.0 / 28.0, accuracy: 0.0001)
    }

    func test_collapse_overflowingAtRest_scalesIntoTheBar() {
        // A name wider than its 354 pt window at rest (left-aligned, dissolved) keeps that layout and only scales, as the
        // prototype's one-line titles do: its window at 17 pt (215 pt) fits the bar's 266 pt room. No crossfade, which
        // would show the dissolved block and a centred line side by side.
        let c = profileCollapse(input(scroll: 166.0, nameWidth: 520.0, titleNameWidth: 316.0))
        XCTAssertEqual(c.titleLineAlpha, 0.0)
        XCTAssertEqual(c.nameBlockAlpha, 1.0)
        XCTAssertEqual(c.nameScale, 316.0 / 520.0, accuracy: 0.0001)
        let halfway = profileCollapse(input(scroll: 123.8, nameWidth: 520.0, titleNameWidth: 316.0))
        XCTAssertEqual(halfway.titleLineAlpha, 0.0)
    }

    func test_collapse_isAFunctionOfScrollAndRestLayout() {
        XCTAssertEqual(profileCollapse(input(scroll: 90.0)), profileCollapse(input(scroll: 90.0)))
        // A new status text (a narrower width) changes only the status's scale.
        let wide = profileCollapse(input(scroll: 120.0))
        let narrow = profileCollapse(input(scroll: 120.0, statusWidth: 90.0))
        XCTAssertEqual(wide.nameCenter, narrow.nameCenter)
        XCTAssertEqual(wide.statusCenter, narrow.statusCenter)
        XCTAssertEqual(wide.avatarCenter, narrow.avatarCenter)
        XCTAssertNotEqual(wide.statusScale, narrow.statusScale)
    }

    func test_collapse_bandCentred_Duo() {
        // Folded portrait: the band is 0 … 318, the island a status-bar pill above it, just off the screen.
        let island = profileIslandRect(cutout: nil, statusBarHeight: 47.0, reachesScreenTop: true, bandMinX: 0.0, bandWidth: 318.0)
        let rest = profileCollapse(input(scroll: 0.0, island: island, bandWidth: 318.0))
        XCTAssertEqual(rest.avatarCenter, CGPoint(x: 159.0, y: 136.0))
        XCTAssertEqual(rest.nameCenter.x, 159.0)
        let collapsed = profileCollapse(input(scroll: 166.0, island: island, bandWidth: 318.0))
        XCTAssertEqual(collapsed.statusCenter.x, 159.0, accuracy: 0.001)
        XCTAssertEqual(profileCollapse(input(scroll: 135.0, island: island, bandWidth: 318.0)).avatarCenter, CGPoint(x: 159.0, y: -23.5))
    }

    func test_suctionArea_coversTheWholePath_fixedAndPixelAligned() {
        // Simulator B's island and the rest avatar: the union outset by the widest bridge (24 + 2), on whole pixels at 3×.
        let island = CGRect(x: 461.0 / 3.0, y: 14.0, width: 284.0 / 3.0, height: 110.0 / 3.0)
        let area = profileSuctionArea(island: island, restAvatarFrame: CGRect(x: 141.0, y: 76.0, width: 120.0, height: 120.0), screenScale: 3.0)
        XCTAssertEqual(area, CGRect(x: 115.0, y: -12.0, width: 172.0, height: 234.0))
        // Every pose of the scroll lies inside it.
        for scroll in stride(from: 0.0, through: 135.0, by: 5.0) {
            let c = profileCollapse(input(scroll: CGFloat(scroll), island: island))
            let margin = c.bridgeSoftness + 2.0
            let needed = island.union(CGRect(x: c.avatarCenter.x - c.avatarRadius, y: c.avatarCenter.y - c.avatarRadius, width: c.avatarRadius * 2.0, height: c.avatarRadius * 2.0)).insetBy(dx: -margin, dy: -margin)
            XCTAssertTrue(area.insetBy(dx: -0.001, dy: -0.001).contains(needed), "scroll \(scroll)")
        }
    }

    func test_suctionArea_snapsFractionsOutward() {
        let area = profileSuctionArea(island: CGRect(x: 100.2, y: 10.1, width: 50.0, height: 20.0), restAvatarFrame: CGRect(x: 90.0, y: 60.0, width: 70.0, height: 70.0), screenScale: 3.0)
        XCTAssertEqual(area.minX * 3.0, (area.minX * 3.0).rounded())
        XCTAssertEqual(area.maxY * 3.0, (area.maxY * 3.0).rounded())
        XCTAssertLessThanOrEqual(area.minY, 10.1 - 26.0)
        XCTAssertGreaterThanOrEqual(area.maxX, 160.0 + 26.0)
    }

    func test_island_dynamicIsland_usesTheCutout() {
        XCTAssertEqual(profileIslandRect(cutout: ProfileCollapseTests.island, statusBarHeight: 54.0, reachesScreenTop: true, bandMinX: 0.0, bandWidth: 402.0), ProfileCollapseTests.island)
    }

    /// Without a cutout (iPad, iPhone Duo, a home-button iPhone) the avatar is drawn into a stand-in pill just above the
    /// screen's top: the suck-in runs as usual, and the pill never shows (the user, 2026-11-18: at the top of the screen
    /// it showed as a line, as if there were a notch).
    func test_island_noCutout_aPillJustAboveTheScreen() {
        XCTAssertEqual(profileIslandRect(cutout: nil, statusBarHeight: 20.0, reachesScreenTop: true, bandMinX: 0.0, bandWidth: 375.0), CGRect(x: 124.5, y: -20.0, width: 126.0, height: 20.0))
    }

    func test_island_noStatusBar_none() {
        XCTAssertNil(profileIslandRect(cutout: ProfileCollapseTests.island, statusBarHeight: 0.0, reachesScreenTop: true, bandMinX: 0.0, bandWidth: 874.0))
    }

    func test_island_notAtTheScreenTop_none() {
        XCTAssertNil(profileIslandRect(cutout: ProfileCollapseTests.island, statusBarHeight: 54.0, reachesScreenTop: false, bandMinX: 0.0, bandWidth: 402.0))
    }

    func test_titleMaxWidth_oneKey_isTheChatPills() {
        XCTAssertEqual(profileTitleMaxWidth(bandWidth: 402.0, rowButtonCount: 1), 180.0)
        XCTAssertEqual(profileTitleMaxWidth(bandWidth: 402.0, rowButtonCount: 0), 180.0)
    }

    func test_titleMaxWidth_twoKeys() {
        XCTAssertEqual(profileTitleMaxWidth(bandWidth: 402.0, rowButtonCount: 2), 162.0)
    }

    func test_titleRoomWidth_isTheBarsRoom_uncapped() {
        XCTAssertEqual(profileTitleRoomWidth(bandWidth: 402.0, rowButtonCount: 1), 266.0)
        XCTAssertEqual(profileTitleRoomWidth(bandWidth: 402.0, rowButtonCount: 2), 162.0)
    }

    func test_collapse_dockedTitleShiftsIntoTheRoomBetweenTheKeys() {
        // Settings on Simulator B: QR on the left (the room from 68), Search and a 55 pt Edit on the right (to 267). The 162 pt
        // status line cannot centre on 201, so the docked title slides left to 186; the rest pose is untouched.
        let insets = ProfileTitleRoomInsets(left: 68.0, right: 135.0)
        let docked = profileCollapse(input(scroll: 166.0, titleNameWidth: 50.0, statusWidth: 250.0, titleStatusWidth: 162.0, titleRoomWidth: 199.0, titleRoomInsets: insets))
        XCTAssertEqual(docked.titleShift, -15.0, accuracy: 0.001)
        XCTAssertEqual(docked.statusCenter.x, 186.0, accuracy: 0.001)
        XCTAssertEqual(docked.nameCenter.x, 186.0, accuracy: 0.001)
        XCTAssertEqual(docked.statusScale, 162.0 / 250.0, accuracy: 0.0001)
        let rest = profileCollapse(input(scroll: 0.0, titleNameWidth: 50.0, statusWidth: 250.0, titleStatusWidth: 162.0, titleRoomWidth: 199.0, titleRoomInsets: insets))
        XCTAssertEqual(rest.titleShift, 0.0)
        XCTAssertEqual(rest.statusCenter.x, 215.0, accuracy: 0.001)
    }

    func test_collapse_dockedTitleThatFitsCentred_staysOnTheBandCentre() {
        let insets = ProfileTitleRoomInsets(left: 68.0, right: 135.0)
        let docked = profileCollapse(input(scroll: 166.0, titleNameWidth: 50.0, titleStatusWidth: 97.0, titleRoomWidth: 199.0, titleRoomInsets: insets))
        XCTAssertEqual(docked.titleShift, 0.0)
        XCTAssertEqual(docked.statusCenter.x, 201.0, accuracy: 0.001)
    }

    func test_collapse_statusWiderThanTheRoom_shrinksIntoIt() {
        // A status line wider than the whole room (a long username): centred in the room, shrunk to its width.
        let insets = ProfileTitleRoomInsets(left: 68.0, right: 135.0)
        let docked = profileCollapse(input(scroll: 166.0, titleNameWidth: 50.0, statusWidth: 386.0, titleStatusWidth: 250.0, titleRoomWidth: 199.0, titleRoomInsets: insets))
        XCTAssertEqual(docked.statusCenter.x, 167.5, accuracy: 0.001)
        XCTAssertEqual(docked.statusScale, 199.0 / 386.0, accuracy: 0.0001)
    }

    func test_collapse_dockedTitle_placedInTheShownKeysRoom_sizedByTheNarrowest() {
        // A channel's bar: back, then Post Story and Edit (the room 68…267, 199 wide); once its tabs pin, back alone
        // (68…378). The docked title is placed in the room the keys shown leave: slid to 186 beside Post Story and Edit,
        // centred on the band once they go. Its size keeps to the narrowest room, so a status wider than that shrinks the
        // same whichever keys show (the user, 2026-12-04).
        let shown = ProfileTitleRoomInsets(left: 68.0, right: 24.0)
        let docked = profileCollapse(input(scroll: 166.0, titleNameWidth: 50.0, statusWidth: 250.0, titleStatusWidth: 162.0, titleRoomWidth: 199.0, titleRoomInsets: shown))
        XCTAssertEqual(docked.titleShift, 0.0)
        XCTAssertEqual(docked.statusCenter.x, 201.0, accuracy: 0.001)
        XCTAssertEqual(docked.statusScale, 162.0 / 250.0, accuracy: 0.0001)
        let wide = profileCollapse(input(scroll: 166.0, titleNameWidth: 50.0, statusWidth: 386.0, titleStatusWidth: 250.0, titleRoomWidth: 199.0, titleRoomInsets: shown))
        XCTAssertEqual(wide.statusScale, 199.0 / 386.0, accuracy: 0.0001)
        XCTAssertEqual(wide.statusCenter.x, 201.0, accuracy: 0.001)
    }

    func test_barTextKeyWidth_isTheTextAndItsInsets_atLeastAnIconKey() {
        // The bar's text key: its 17 pt text and 12 pt each side, never narrower than an icon key (44).
        XCTAssertEqual(profileBarTextKeyWidth(textWidth: 31.0), 55.0)
        XCTAssertEqual(profileBarTextKeyWidth(textWidth: 10.0), 44.0)
    }

    func test_barRowKeyWidths_theDuoColumnTakesTheIcons() {
        // Settings' right keys: Edit (text) and Search (icon). On iPhone Duo the bar's column takes the icons.
        XCTAssertEqual(profileBarRowKeyWidths([.text(textWidth: 31.0), .icon], iconsInSideColumn: false), [55.0, 44.0])
        XCTAssertEqual(profileBarRowKeyWidths([.text(textWidth: 31.0), .icon], iconsInSideColumn: true), [55.0])
        XCTAssertEqual(profileBarRowKeyWidths([.icon], iconsInSideColumn: true), [])
    }

    func test_barKeysExtent_besideTheDuosStatusIsland() {
        // iPhone Duo unfolded in portrait: the trailing keys stay clear of the 134 pt status island beside the bar
        // (`navigationBarTrailingButtonsInset`), so they reach 134 further in and the room's right edge moves in.
        XCTAssertEqual(profileBarKeysExtent(widths: [55.0, 44.0], trailingInset: 134.0), 245.0)
        XCTAssertEqual(profileTitleRoomInsets(leftKeysExtent: 44.0, rightKeysExtent: 245.0), ProfileTitleRoomInsets(left: 68.0, right: 269.0))
    }

    func test_titleRoomWidth_ofMeasuredKeys() {
        // Settings' right keys: Edit (55) and Search (44), 12 apart (UIKit's gap between two right pills).
        XCTAssertEqual(profileBarKeysExtent(widths: [55.0, 44.0]), 111.0)
        XCTAssertEqual(profileBarKeysExtent(widths: []), 0.0)
        XCTAssertEqual(profileTitleRoomInsets(leftKeysExtent: 44.0, rightKeysExtent: 111.0), ProfileTitleRoomInsets(left: 68.0, right: 135.0))
        XCTAssertEqual(profileTitleRoomInsets(leftKeysExtent: 0.0, rightKeysExtent: 55.0), ProfileTitleRoomInsets(left: 24.0, right: 79.0))
    }

    func test_followerCenter_scalesAboutTheAnchor() {
        let center = profileFollowerCenter(rest: CGPoint(x: 250.0, y: 221.0), anchorRest: CGPoint(x: 201.0, y: 221.0), anchor: CGPoint(x: 201.0, y: 79.2), scale: 0.6)
        XCTAssertEqual(center.x, 230.4, accuracy: 0.001)
        XCTAssertEqual(center.y, 79.2, accuracy: 0.001)
    }

    func test_paneStatus_differentText_crossfades() {
        XCTAssertEqual(profilePaneStatusFade(statusText: "online", paneStatusText: "3 photos", pinnedFraction: 0.5, isSearching: false), ProfilePaneStatusFade(statusAlpha: 0.5, paneStatusAlpha: 0.5, paneStatusOffset: 2.5))
    }

    func test_paneStatus_sameText_swapsWhenPinned() {
        XCTAssertEqual(profilePaneStatusFade(statusText: "online", paneStatusText: "online", pinnedFraction: 0.5, isSearching: false), ProfilePaneStatusFade(statusAlpha: 1.0, paneStatusAlpha: 0.0, paneStatusOffset: 0.0))
        XCTAssertEqual(profilePaneStatusFade(statusText: "online", paneStatusText: "online", pinnedFraction: 1.0, isSearching: false), ProfilePaneStatusFade(statusAlpha: 0.0, paneStatusAlpha: 1.0, paneStatusOffset: 0.0))
    }

    func test_paneStatus_noPaneStatus() {
        XCTAssertEqual(profilePaneStatusFade(statusText: "online", paneStatusText: nil, pinnedFraction: 1.0, isSearching: false), ProfilePaneStatusFade(statusAlpha: 1.0, paneStatusAlpha: 0.0, paneStatusOffset: 0.0))
    }

    func test_paneStatus_searching_hidesBoth() {
        XCTAssertEqual(profilePaneStatusFade(statusText: "online", paneStatusText: "3 photos", pinnedFraction: 1.0, isSearching: true), ProfilePaneStatusFade(statusAlpha: 0.0, paneStatusAlpha: 0.0, paneStatusOffset: 0.0))
    }

    /// The soft edge over pinned tabs (as today's screen's): on Simulator B's bar (navigation height 114, row centre 86) the rest
    /// band clears at 144 and the pinned one at 114 + 68 = 182, today's pinned edge, 2 pt past the 66 pt strip.
    func test_pocketPinnedExtension_clearsWhereTodaysPinnedEdgeDoes() {
        let pinnedExtension = profilePocketPinnedExtension(rowCenterY: 86.0, navigationHeight: 114.0, hasPinnableTabs: true)
        XCTAssertEqual(pinnedExtension, 38.0, accuracy: 0.0001)
        XCTAssertEqual(86.0 + ProfileCollapseMetrics.pocketBottomOffset + pinnedExtension, 114.0 + 68.0, accuracy: 0.0001)
    }

    func test_pocketPinnedExtension_noneWithoutTabsOrUnderATabsOwnBarContent() {
        XCTAssertEqual(profilePocketPinnedExtension(rowCenterY: 86.0, navigationHeight: 114.0, hasPinnableTabs: false), 0.0)
        // A bar so tall that the rest band already clears below the strip never shrinks it.
        XCTAssertEqual(profilePocketPinnedExtension(rowCenterY: 200.0, navigationHeight: 114.0, hasPinnableTabs: true), 0.0)
    }

    /// The band rides above the screen by the whole extension until the tabs start to pin, so its clear bottom is the
    /// rest band's; it comes down with the pinned fraction and sits at the screen's top once pinned.
    func test_pocketLift_followsThePinnedFraction() {
        XCTAssertEqual(profilePocketLift(pinnedFraction: 0.0, pinnedExtension: 38.0), 38.0)
        XCTAssertEqual(profilePocketLift(pinnedFraction: 0.5, pinnedExtension: 38.0), 19.0, accuracy: 0.0001)
        XCTAssertEqual(profilePocketLift(pinnedFraction: 1.0, pinnedExtension: 38.0), 0.0)
        XCTAssertEqual(profilePocketLift(pinnedFraction: -0.2, pinnedExtension: 38.0), 38.0)
        XCTAssertEqual(profilePocketLift(pinnedFraction: 1.3, pinnedExtension: 38.0), 0.0)
        XCTAssertEqual(profilePocketLift(pinnedFraction: 0.4, pinnedExtension: 0.0), 0.0)
    }
}

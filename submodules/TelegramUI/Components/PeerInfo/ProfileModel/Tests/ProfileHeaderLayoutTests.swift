import CoreGraphics
import XCTest
@testable import ProfileModel

final class ProfileHeaderLayoutTests: XCTestCase {
    private func input(
        width: CGFloat = 402,
        rowCenterY: CGFloat = 86,
        left: CGFloat = 0,
        right: CGFloat = 0,
        lines: Int = 1,
        hasLevel: Bool = true,
        buttons: Int = 4,
        rows: [CGFloat] = [64, 64, 64, 64],
        statusWidth: CGFloat = 0
    ) -> ProfileHeaderLayoutInput {
        return ProfileHeaderLayoutInput(width: width, rowCenterY: rowCenterY, sideInsetLeft: left, sideInsetRight: right, nameLineCount: lines, hasLevel: hasLevel, buttonCount: buttons, cardRowHeights: rows, statusWidth: statusWidth)
    }

    func test_rest_402x874_matchesPrototype() {
        let l = profileHeaderLayout(ProfileHeaderLayoutInput(width: 402, rowCenterY: 86, sideInsetLeft: 0, sideInsetRight: 0, nameLineCount: 1, hasLevel: true, buttonCount: 4, cardRowHeights: [64, 64, 64, 64]))
        XCTAssertEqual(l.avatarFrame, CGRect(x: 141, y: 76, width: 120, height: 120))
        XCTAssertEqual(l.nameCenterY, 221)
        XCTAssertEqual(l.nameMaxWidth, 354)
        XCTAssertEqual(l.statusCenterY, 251)
        XCTAssertEqual(l.statusShiftX, 14)
        XCTAssertEqual(l.buttonFrames.count, 4)
        XCTAssertEqual(l.buttonFrames.first?.minX, 48)
        XCTAssertEqual(l.buttonFrames.first?.minY, 278)
        XCTAssertEqual(l.buttonFrames.first?.size, CGSize(width: 54, height: 54))
        XCTAssertEqual(l.buttonFrames[1].minX, 48 + 54 + 30)
        XCTAssertEqual(l.buttonFrames.last?.maxX, 402 - 48)
        XCTAssertEqual(l.buttonLabelCenterY, 278 + 54 + 6 + 6.5)
        XCTAssertEqual(l.cardFrame, CGRect(x: 16, y: 377, width: 370, height: 256))
        XCTAssertEqual(l.contentBottom, 377 + 256 + 24)
    }

    /// My Profile has no buttons' band (today's `resolvedHeight += 79` is for every page but Settings and My Profile,
    /// PHN:2599-2608; slice 7b): its first card sits 79 pt higher than a page with the band, and an empty page ends
    /// 79 pt higher.
    func test_noButtonsBand_myProfile() {
        var withBand = ProfileHeaderLayoutInput(width: 402, rowCenterY: 86, sideInsetLeft: 0, sideInsetRight: 0, nameLineCount: 1, hasLevel: true, buttonCount: 0, cardRowHeights: [64])
        var without = withBand
        without.reservesButtonsBand = false
        XCTAssertEqual(profileHeaderLayout(withBand).cardFrame!.minY - profileHeaderLayout(without).cardFrame!.minY, 79.0, accuracy: 0.001)
        withBand.cardRowHeights = []
        without.cardRowHeights = []
        XCTAssertEqual(profileHeaderLayout(withBand).contentBottom - profileHeaderLayout(without).contentBottom, 79.0, accuracy: 0.001)
    }

    /// A topic's status is its group's pill: 11 pt lower than a line of text (today's button subtitle), so it clears the
    /// name, and the buttons and the card move down with it.
    func test_statusPill_sitsLowerWithEverythingBelow() {
        let text = profileHeaderLayout(input(lines: 2, buttons: 3))
        var pillInput = input(lines: 2, buttons: 3)
        pillInput.statusIsPill = true
        let pill = profileHeaderLayout(pillInput)
        XCTAssertEqual(pill.nameCenterY, text.nameCenterY)
        XCTAssertEqual(pill.statusCenterY - text.statusCenterY, 11.0, accuracy: 0.001)
        XCTAssertEqual(pill.buttonFrames.first!.minY - text.buttonFrames.first!.minY, 11.0, accuracy: 0.001)
        XCTAssertEqual(pill.cardFrame!.minY - text.cardFrame!.minY, 11.0, accuracy: 0.001)
    }

    func test_levelFrame_sitsLeftOfStatusWithGap4() {
        // Status text 120 pt wide, shifted right by 14: it spans 201 + 14 - 60 = 155 … 275. The 24 pt badge ends 4 pt before it.
        let l = profileHeaderLayout(input(statusWidth: 120))
        XCTAssertEqual(l.levelFrame, CGRect(x: 155 - 4 - 24, y: 251 - 12, width: 24, height: 24))
    }

    func test_buttonGaps_threeAndFive_matchPrototypeMargins() {
        let three = profileHeaderLayout(input(buttons: 3))
        XCTAssertEqual(three.buttonFrames.count, 3)
        XCTAssertEqual(three.buttonFrames.first?.minX, 78)
        XCTAssertEqual(three.buttonFrames.last?.maxX, 402 - 78)
        let five = profileHeaderLayout(input(buttons: 5))
        XCTAssertEqual(five.buttonFrames.count, 5)
        XCTAssertEqual(five.buttonFrames.first?.minX, 24)
        XCTAssertEqual(five.buttonFrames.last?.maxX, 402 - 24)
    }

    func test_twoLineName_movesEverythingBelowBy34() {
        let l = profileHeaderLayout(input(lines: 2))
        XCTAssertEqual(l.avatarFrame.minY, 76)
        XCTAssertEqual(l.nameCenterY, 221 + 17)
        XCTAssertEqual(l.statusCenterY, 285)
        XCTAssertEqual(l.buttonFrames.first?.minY, 312)
        XCTAssertEqual(l.cardFrame?.minY, 411)
    }

    func test_noLevel_noShift() {
        let l = profileHeaderLayout(input(hasLevel: false, statusWidth: 120))
        XCTAssertEqual(l.statusShiftX, 0)
        XCTAssertNil(l.levelFrame)
    }

    func test_rowCenterY_rebasesEveryY() {
        let l = profileHeaderLayout(input(rowCenterY: 70))
        XCTAssertEqual(l.avatarFrame.minY, 60)
        XCTAssertEqual(l.nameCenterY, 205)
        XCTAssertEqual(l.statusCenterY, 235)
        XCTAssertEqual(l.buttonFrames.first?.minY, 262)
        XCTAssertEqual(l.cardFrame?.minY, 361)
    }

    func test_sideInsets_centreInBand() {
        let l = profileHeaderLayout(input(right: 84))
        XCTAssertEqual(l.avatarFrame.midX, (402 - 84) / 2)
        XCTAssertEqual(l.nameMaxWidth, 318 - 48)
        XCTAssertEqual(l.cardFrame?.minX, 16)
        XCTAssertEqual(l.cardFrame?.width, 318 - 32)
        let left = profileHeaderLayout(input(left: 84))
        XCTAssertEqual(left.avatarFrame.midX, 84 + (402 - 84) / 2)
        XCTAssertEqual(left.cardFrame?.minX, 84 + 16)
    }

    func test_narrowBand_fiveButtonsShrinkGapToFitInsideCardMargins() {
        // Folded iPhone Duo portrait: a 318 pt band. 5 × 54 + 4 × 21 = 354 would overflow it.
        let l = profileHeaderLayout(input(right: 84, buttons: 5))
        XCTAssertEqual(l.buttonFrames.count, 5)
        XCTAssertGreaterThanOrEqual(l.buttonFrames.first!.minX, 16)
        XCTAssertLessThanOrEqual(l.buttonFrames.last!.maxX, 318 - 16)
        XCTAssertEqual(l.buttonFrames.first!.minX - 0, 318 - l.buttonFrames.last!.maxX, accuracy: 0.001)
        let gap = l.buttonFrames[1].minX - l.buttonFrames[0].maxX
        XCTAssertGreaterThanOrEqual(gap, 0)
    }

    func test_noRows_noCard() {
        let l = profileHeaderLayout(input(rows: []))
        XCTAssertNil(l.cardFrame)
        XCTAssertEqual(l.contentBottom, 278 + 54 + 24)
        XCTAssertEqual(l.leadingCardFrames, [])
    }

    /// The unofficial warning and the calls list come first, 16 pt apart, and the info card follows them.
    func test_leadingCards_stackAboveTheInfoCard() {
        var i = input(rows: [64, 64])
        i.leadingCardHeights = [50, 80]
        let l = profileHeaderLayout(i)
        XCTAssertEqual(l.leadingCardFrames, [
            CGRect(x: 16, y: 377, width: 370, height: 50),
            CGRect(x: 16, y: 377 + 50 + 16, width: 370, height: 80)
        ])
        XCTAssertEqual(l.cardFrame, CGRect(x: 16, y: 377 + 50 + 16 + 80 + 16, width: 370, height: 128))
        XCTAssertEqual(l.contentBottom, 377 + 50 + 16 + 80 + 16 + 128 + 24)
    }

    func test_leadingCards_withoutRows_endTheContent() {
        var i = input(rows: [])
        i.leadingCardHeights = [60]
        let l = profileHeaderLayout(i)
        XCTAssertNil(l.cardFrame)
        XCTAssertEqual(l.leadingCardFrames, [CGRect(x: 16, y: 377, width: 370, height: 60)])
        XCTAssertEqual(l.contentBottom, 377 + 60 + 24)
    }

    // MARK: The buttons' label columns (slice 1d)

    func test_buttonColumns_402Portrait_unchanged() {
        // Five buttons on 402: circles 54 apart by 21, a 75 pt pitch; the label column keeps its 74 pt.
        XCTAssertEqual(profileHeaderLayout(input(buttons: 5)).buttonColumnWidth, 74)
        XCTAssertEqual(profileHeaderLayout(input(buttons: 4)).buttonColumnWidth, 74)
        XCTAssertEqual(profileHeaderLayout(input(buttons: 1)).buttonColumnWidth, 74)
    }

    func test_buttonColumns_neverOverlap_onNarrowBands() {
        // An iPhone mini (375 pt) with five buttons overlapped its 74 pt columns before (1b's deferred minor).
        for width in stride(from: CGFloat(300), through: 402, by: 1) {
            for count in 3 ... 5 {
                let l = profileHeaderLayout(input(width: width, buttons: count))
                let half = l.buttonColumnWidth / 2
                for (a, b) in zip(l.buttonFrames, l.buttonFrames.dropFirst()) {
                    XCTAssertLessThanOrEqual(a.midX + half, b.midX - half + 0.001, "width \(width), \(count) buttons")
                }
                XCTAssertLessThanOrEqual(l.buttonColumnWidth, 74)
            }
        }
        XCTAssertLessThan(profileHeaderLayout(input(width: 375, buttons: 5)).buttonColumnWidth, 74)
    }

    // MARK: The header's pills (slice 1e)

    func test_statusBadge_centresTheGroup() {
        // "when?" 7 pt after the status; the status, the badge (and the level) centre as one group in the band.
        var i = input(hasLevel: false, statusWidth: 80)
        i.statusBadgeSize = CGSize(width: 44, height: 21)
        let l = profileHeaderLayout(i)
        XCTAssertEqual(l.statusShiftX, -25.5)
        // 201 - 25.5 + 40 + 7 + 22
        XCTAssertEqual(l.statusBadgeFrame?.midX, 244.5)
        XCTAssertEqual(l.statusBadgeFrame?.midY, l.statusCenterY)
        XCTAssertEqual(l.statusBadgeFrame?.size, CGSize(width: 44, height: 21))
    }

    func test_statusBadge_withLevel_keepsTheLevelLeftOfTheStatus() {
        var i = input(hasLevel: true, statusWidth: 80)
        i.statusBadgeSize = CGSize(width: 44, height: 21)
        let l = profileHeaderLayout(i)
        // level 24 + 4 + status 80 + 7 + badge 44 = 159, centred on 201: the status centre is 189.5.
        XCTAssertEqual(l.statusShiftX, -11.5)
        XCTAssertEqual(l.levelFrame?.maxX, 145.5)
        XCTAssertEqual(l.statusBadgeFrame?.minX, 236.5)
    }

    func test_balancePill_takesTheMusicRow_pushesTheContentDown40() {
        // The island's row: 27 under the status's centre, 24 tall, pushing the content down 40.
        let plain = profileHeaderLayout(input())
        var i = input()
        i.balancePillSize = CGSize(width: 150, height: 20)
        let l = profileHeaderLayout(i)
        let pillTop: CGFloat = plain.statusCenterY + 27.0
        XCTAssertEqual(l.balancePillFrame, CGRect(x: 126, y: pillTop, width: 150, height: 24))
        XCTAssertEqual(zip(l.buttonFrames, plain.buttonFrames).map { $0.minY - $1.minY }, [40, 40, 40, 40])
        XCTAssertEqual(l.cardFrame?.minY, plain.cardFrame.map { $0.minY + 40 })
        XCTAssertEqual(l.contentBottom, plain.contentBottom + 40)
    }

    func test_balancePill_andMusicIsland_shareOneRow() {
        // Island 160 + gap 8 + pill 120 = 288, centred on 201: from 57. The row pushes the content down 40 once.
        let plain = profileHeaderLayout(input())
        var i = input()
        i.musicIslandWidth = 160
        i.balancePillSize = CGSize(width: 120, height: 20)
        let l = profileHeaderLayout(i)
        let rowTop: CGFloat = plain.statusCenterY + 27.0
        XCTAssertEqual(l.musicIslandFrame, CGRect(x: 57, y: rowTop, width: 160, height: 24))
        XCTAssertEqual(l.balancePillFrame, CGRect(x: 225, y: rowTop, width: 120, height: 24))
        XCTAssertEqual(l.buttonFrames.first?.minY, plain.buttonFrames.first.map { $0.minY + 40 })
    }

    func test_balancePill_andMusicIsland_narrowBand_islandGivesWay() {
        // 370 in the row at 402: the pill keeps its 150, the island takes the rest less the gap.
        var i = input()
        i.musicIslandWidth = 300
        i.balancePillSize = CGSize(width: 150, height: 20)
        let l = profileHeaderLayout(i)
        XCTAssertEqual(l.balancePillFrame?.width, 150)
        XCTAssertEqual(l.musicIslandFrame?.width, 212)
        XCTAssertEqual(l.musicIslandFrame?.minX, 16)
        XCTAssertEqual(l.balancePillFrame?.maxX, 386)
    }

    func test_balancePill_narrowBand_clampsWidth() {
        // Folded portrait's band: 382 pt (the 84 pt strip on the right).
        var i = input(width: 466, right: 84)
        i.balancePillSize = CGSize(width: 400, height: 20)
        let l = profileHeaderLayout(i)
        XCTAssertEqual(l.balancePillFrame?.width, 350)
        XCTAssertEqual(l.balancePillFrame?.midX, 191)
    }

    func test_statusBadge_382Band_longStatus_staysInTheBand() {
        // Level 24 + 4 + status 250 ("Hidden • last seen within a week") + 7 + "when?" 44 = 329, centred on 191.
        var i = input(width: 466, right: 84, hasLevel: true, statusWidth: 250)
        i.statusBadgeSize = CGSize(width: 44, height: 21)
        let l = profileHeaderLayout(i)
        let statusMinX = 191 + l.statusShiftX - 125
        XCTAssertEqual(l.levelFrame?.minX, 26.5)
        XCTAssertEqual(l.levelFrame?.maxX, statusMinX - 4)
        XCTAssertEqual(l.statusBadgeFrame?.minX, statusMinX + 250 + 7)
        XCTAssertEqual(l.statusBadgeFrame?.maxX, 355.5)
    }

    func test_headerPills_402Portrait_unchanged() {
        // Without pills the layout is 1d's, and neither frame exists.
        let l = profileHeaderLayout(input(statusWidth: 120))
        XCTAssertNil(l.statusBadgeFrame)
        XCTAssertNil(l.balancePillFrame)
        XCTAssertEqual(l.statusShiftX, 14)
        XCTAssertEqual(l.buttonFrames.first?.minY, 278)
        XCTAssertEqual(l.cardFrame, CGRect(x: 16, y: 377, width: 370, height: 256))
    }
}

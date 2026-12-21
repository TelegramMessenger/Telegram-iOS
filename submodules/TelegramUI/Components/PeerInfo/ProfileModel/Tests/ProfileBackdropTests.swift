import CoreGraphics
import XCTest
@testable import ProfileModel

func rgb(_ hex: UInt32) -> ProfileRGB {
    return ProfileRGB(
        r: CGFloat((hex >> 16) & 0xff) / 255.0,
        g: CGFloat((hex >> 8) & 0xff) / 255.0,
        b: CGFloat(hex & 0xff) / 255.0
    )
}

func XCTAssertEqualRGB(_ a: ProfileRGB, _ b: ProfileRGB, accuracy: CGFloat = 1.0 / 255.0, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.r, b.r, accuracy: accuracy, "r", file: file, line: line)
    XCTAssertEqual(a.g, b.g, accuracy: accuracy, "g", file: file, line: line)
    XCTAssertEqual(a.b, b.b, accuracy: accuracy, "b", file: file, line: line)
}

final class ProfileBackdropTests: XCTestCase {
    private let electricPurple = ProfileBackdropColors(center: rgb(0xCA70C6), edge: rgb(0x9662D4), text: rgb(0xEBCEFF))

    func test_gradient_electricPurple_matchesFigma() {
        let g = ProfileGradient(electricPurple)
        XCTAssertEqualRGB(g.top, rgb(0xB966B6))
        XCTAssertEqualRGB(g.mid, rgb(0x9F63CD))
        XCTAssertEqualRGB(g.bottom, rgb(0x9662D4))
    }

    func test_gradient_colorAtY_isLinearBetweenStops() {
        let g = ProfileGradient(electricPurple)
        XCTAssertEqualRGB(g.color(atY: 0.0), g.top, accuracy: 1e-9)
        XCTAssertEqualRGB(g.color(atY: -50.0), g.top, accuracy: 1e-9)
        XCTAssertEqualRGB(g.color(atY: 306.0), g.mid, accuracy: 1e-9)
        XCTAssertEqualRGB(g.color(atY: 437.0), g.bottom, accuracy: 1e-9)
        XCTAssertEqualRGB(g.color(atY: 1000.0), g.bottom, accuracy: 1e-9)
        let half = ProfileRGB(r: (g.top.r + g.mid.r) * 0.5, g: (g.top.g + g.mid.g) * 0.5, b: (g.top.b + g.mid.b) * 0.5)
        XCTAssertEqualRGB(g.color(atY: 153.0), half, accuracy: 1e-9)
        let midToEdge = ProfileRGB(r: (g.mid.r + g.bottom.r) * 0.5, g: (g.mid.g + g.bottom.g) * 0.5, b: (g.mid.b + g.bottom.b) * 0.5)
        XCTAssertEqualRGB(g.color(atY: (306.0 + 437.0) * 0.5), midToEdge, accuracy: 1e-9)
    }

    func test_statusColor_collectible_isTextAt075() {
        let status = profileStatusColor(electricPurple)
        XCTAssertEqualRGB(status.color, rgb(0xEBCEFF), accuracy: 1e-9)
        XCTAssertEqual(status.alpha, 0.75, accuracy: 1e-9)
    }

    func test_statusColor_profileColor_isWhiteAt06() {
        let status = profileStatusColor(ProfileBackdropColors(center: rgb(0x58A3C8), edge: rgb(0x5379C2), text: nil))
        XCTAssertEqualRGB(status.color, ProfileRGB(r: 1.0, g: 1.0, b: 1.0), accuracy: 1e-9)
        XCTAssertEqual(status.alpha, 0.6, accuracy: 1e-9)
    }

    func test_colorLook_todaysDirection() {
        // Today's cover (`PeerInfoCoverComponent`): the profile colour's secondary on top, fading to main at the bottom.
        let look = profileColorLook(main: ProfileRGB(rgb24: 0xCC5049), secondary: ProfileRGB(rgb24: 0x3E88F7))
        XCTAssertEqual(look, .colorful(ProfileBackdropColors(center: ProfileRGB(rgb24: 0x3E88F7), edge: ProfileRGB(rgb24: 0xCC5049), text: nil)))
    }

    func test_colorLook_singleColour() {
        let look = profileColorLook(main: ProfileRGB(rgb24: 0xCC5049), secondary: nil)
        XCTAssertEqual(look, .colorful(ProfileBackdropColors(center: ProfileRGB(rgb24: 0xCC5049), edge: ProfileRGB(rgb24: 0xCC5049), text: nil)))
    }

    /// The user's decision (2026-11-16, replacing 2026-11-12's): a coloured profile keeps its look at all times, the tabs
    /// pinned too; only a standard profile's page turns plain while the tabs are pinned under the bar.
    func test_pageIsPlainOnlyForAStandardProfileWithItsTabsPinned() {
        XCTAssertFalse(profilePageIsPlain(look: .colorful(self.electricPurple), tabsPinned: true))
        XCTAssertFalse(profilePageIsPlain(look: .colorful(self.electricPurple), tabsPinned: false))
        XCTAssertFalse(profilePageIsPlain(look: .standard, tabsPinned: false))
        XCTAssertTrue(profilePageIsPlain(look: .standard, tabsPinned: true))
    }

    /// Pinning or unpinning switches the look only on a standard profile: only there does the page's layout take the
    /// switch's colour animation (a coloured profile's cards eased from the colours they had off the screen while
    /// pinned, brighter for 0.3 s as a fling carried into the page, Simulator B 2026-11-16).
    func test_pinningSwitchesTheLookOnlyOnAStandardProfile() {
        XCTAssertTrue(profilePinSwitchesLook(look: .standard, onChatTab: false))
        XCTAssertFalse(profilePinSwitchesLook(look: .colorful(self.electricPurple), onChatTab: false))
    }

    /// The user's decision (2026-11-17, the chat tabs' wallpaper): on a pinned chat tab (Saved, Polls) the page shows
    /// the standard look, a coloured profile's too, over the chat's wallpaper.
    func test_aPinnedChatTabShowsTheStandardLook() {
        let colorful: ProfileLook = .colorful(self.electricPurple)
        XCTAssertEqual(profileShownLook(colorful, tabsPinned: true, onChatTab: true), .standard)
        XCTAssertEqual(profileShownLook(colorful, tabsPinned: true, onChatTab: false), colorful)
        XCTAssertEqual(profileShownLook(colorful, tabsPinned: false, onChatTab: true), colorful)
        XCTAssertEqual(profileShownLook(.standard, tabsPinned: true, onChatTab: true), .standard)
    }

    func test_pinningSwitchesTheLookOnAColouredProfileOnlyOnAChatTab() {
        let colorful: ProfileLook = .colorful(self.electricPurple)
        XCTAssertTrue(profilePinSwitchesLook(look: .standard, onChatTab: false))
        XCTAssertTrue(profilePinSwitchesLook(look: .standard, onChatTab: true))
        XCTAssertTrue(profilePinSwitchesLook(look: colorful, onChatTab: true))
        XCTAssertFalse(profilePinSwitchesLook(look: colorful, onChatTab: false))
    }

    func test_aTabChangeWhilePinnedSwitchesTheLookWhenItCrossesTheChatTabs() {
        let colorful: ProfileLook = .colorful(self.electricPurple)
        XCTAssertTrue(profileTabChangeSwitchesLook(look: colorful, tabsPinned: true, fromChatTab: true, toChatTab: false))
        XCTAssertTrue(profileTabChangeSwitchesLook(look: colorful, tabsPinned: true, fromChatTab: false, toChatTab: true))
        XCTAssertFalse(profileTabChangeSwitchesLook(look: colorful, tabsPinned: true, fromChatTab: true, toChatTab: true))
        XCTAssertFalse(profileTabChangeSwitchesLook(look: colorful, tabsPinned: false, fromChatTab: true, toChatTab: false))
        XCTAssertFalse(profileTabChangeSwitchesLook(look: .standard, tabsPinned: true, fromChatTab: true, toChatTab: false))
    }

    func test_theWallpaperShowsOnlyOnAPinnedChatTab() {
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: false, onChatTab: true, swipeFraction: 0.0, swipeNeighbourIsChat: false), 0.0)
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: true, onChatTab: true, swipeFraction: 0.0, swipeNeighbourIsChat: false), 1.0)
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: true, onChatTab: false, swipeFraction: 0.0, swipeNeighbourIsChat: true), 0.0)
    }

    func test_theRevealFollowsASwipeAcrossTheChatTabs() {
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: true, onChatTab: true, swipeFraction: 0.25, swipeNeighbourIsChat: false), 0.75, accuracy: 0.0001)
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: true, onChatTab: false, swipeFraction: 0.4, swipeNeighbourIsChat: true), 0.4, accuracy: 0.0001)
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: true, onChatTab: true, swipeFraction: 0.6, swipeNeighbourIsChat: true), 1.0, accuracy: 0.0001)
        XCTAssertEqual(profileChatWallpaperReveal(tabsPinned: false, onChatTab: true, swipeFraction: 0.5, swipeNeighbourIsChat: false), 0.0, accuracy: 0.0001)
    }

    /// A capsule that appears with a look switch keeps the glass it adapted to the old backdrop until the bar adapts it
    /// again, once it settles (0.6 s): Search, appearing as the tabs pin on a chat tab, came in tinted over the cover and
    /// snapped to the light glass over the revealed wallpaper (the user, 2026-11-18). The glass adapts at every step of a
    /// switch to the colour (Edit over the cover) and of one that reveals or hides the wallpaper behind the bar.
    func test_theGlassAdaptsAtEveryStepWhereTheBackdropChangesUnderTheBar() {
        // To the colour: Edit appears over the cover as the tabs unpin.
        XCTAssertTrue(profileLookSwitchReadaptsGlass(pageIsPlain: false, revealFrom: 0.0, revealTo: 0.0))
        // The pin on a chat tab: Search appears as the wallpaper is revealed behind the bar.
        XCTAssertTrue(profileLookSwitchReadaptsGlass(pageIsPlain: true, revealFrom: 0.0, revealTo: 1.0))
        // A pinned tab change from a chat tab to a plain tab: the wallpaper gives way to the page.
        XCTAssertTrue(profileLookSwitchReadaptsGlass(pageIsPlain: true, revealFrom: 1.0, revealTo: 0.0))
        // To the plain page otherwise: re-adapting as Edit left flashed the back button light for two frames (Simulator B).
        XCTAssertFalse(profileLookSwitchReadaptsGlass(pageIsPlain: true, revealFrom: 0.0, revealTo: 0.0))
    }

    /// The header-only variant: only the header is coloured, the page under it keeps the standard look.
    func test_headerExtent_paintsThePageInTheStandardLook() {
        let colorful: ProfileLook = .colorful(self.electricPurple)
        XCTAssertEqual(profilePageLook(colorful, extent: .header), .standard)
        XCTAssertEqual(profilePageLook(colorful, extent: .page), colorful)
        XCTAssertEqual(profilePageLook(.standard, extent: .header), .standard)
    }

    /// Its page turns plain while pinned and pinning animates, as a standard profile's.
    func test_headerExtent_pageTurnsPlainWhenPinned() {
        let page = profilePageLook(.colorful(self.electricPurple), extent: .header)
        XCTAssertTrue(profilePageIsPlain(look: page, tabsPinned: true))
        XCTAssertFalse(profilePageIsPlain(look: page, tabsPinned: false))
        XCTAssertTrue(profilePinSwitchesLook(look: page, onChatTab: false))
    }

    func test_headerColorFade_isABlurredEdgeBehindTheFirstCard() {
        let fade = ProfileHeaderColorFade(firstCardMinY: 400.0)
        XCTAssertEqual(fade.middleY, 424.0)
        XCTAssertEqual(fade.alpha(atY: 424.0), 0.5, accuracy: 0.0001)
        // Behind the buttons' labels, 17 pt above the card: still the header's colour.
        XCTAssertGreaterThan(fade.alpha(atY: 383.0), 0.95)
        // The card's top: mostly colour; 48 pt into it: mostly page.
        XCTAssertEqual(fade.alpha(atY: 400.0), 0.8413, accuracy: 0.001)
        XCTAssertEqual(fade.alpha(atY: 448.0), 0.1587, accuracy: 0.001)
        XCTAssertEqual(fade.startY, 352.0)
        XCTAssertEqual(fade.endY, 496.0)
    }

    /// The colours are gone by the time the name is the bar's title.
    func test_headerColorPresence_fadesOverTheCollapse() {
        XCTAssertEqual(profileHeaderColorPresence(collapseProgress: -0.3), 1.0)
        XCTAssertEqual(profileHeaderColorPresence(collapseProgress: 0.4), 1.0)
        XCTAssertEqual(profileHeaderColorPresence(collapseProgress: 0.65), 0.5, accuracy: 0.0001)
        XCTAssertEqual(profileHeaderColorPresence(collapseProgress: 0.9), 0.0)
        XCTAssertEqual(profileHeaderColorPresence(collapseProgress: 1.4), 0.0)
        XCTAssertGreaterThan(profileHeaderColorPresence(collapseProgress: 0.5), profileHeaderColorPresence(collapseProgress: 0.6))
    }

    func test_headerColorLatch_leavesAtHalfTheColoursAndComesBackAbove() {
        var latch = ProfileHeaderColorLatch()
        XCTAssertFalse(latch.update(presence: 1.0))
        XCTAssertFalse(latch.update(presence: 0.51))
        XCTAssertTrue(latch.update(presence: 0.5))
        // Resting near the line keeps the standard look.
        XCTAssertTrue(latch.update(presence: 0.6))
        XCTAssertTrue(latch.update(presence: 0.62))
        XCTAssertFalse(latch.update(presence: 0.63))
        XCTAssertTrue(latch.update(presence: 0.0))
        latch.reset()
        XCTAssertFalse(latch.hasLeft)
    }

    func test_headerColorFade_stopsRunFromOpaqueToClear() {
        let stops = ProfileHeaderColorFade(firstCardMinY: 400.0).stops(count: 13)
        XCTAssertEqual(stops.count, 13)
        XCTAssertEqual(stops.first?.y, 352.0)
        XCTAssertEqual(stops.first?.alpha, 1.0)
        XCTAssertEqual(stops.last?.y, 496.0)
        XCTAssertEqual(stops.last?.alpha, 0.0)
        XCTAssertEqual(stops[6].alpha, 0.5, accuracy: 0.0001)
        for index in 1 ..< stops.count {
            XCTAssertLessThan(stops[index].alpha, stops[index - 1].alpha)
        }
    }
}

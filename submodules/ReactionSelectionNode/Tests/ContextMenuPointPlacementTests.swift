import XCTest
import CoreGraphics
import ReactionContextGeometry

// A context menu opened at a pointer location (iPad, trackpad secondary click; issue #220): the reaction bar hangs above
// the point, the menu opens below it, and the two never overlap, near any screen edge. The screen's left and right edges
// only move the bar and the menu sideways; the separation is vertical, so the cases are the top and bottom edges.
final class ContextMenuPointPlacementTests: XCTestCase {
    // An 11-inch iPad in portrait, as ContextControllerExtractedPresentationNode lays it out: a bar with a tail, so the
    // menu opens 7 + 4pt below the point.
    private let screenHeight: CGFloat = 1194.0
    private let topInset: CGFloat = 24.0 + 8.0
    private let barHeight: CGFloat = 46.0
    private let spacing: CGFloat = 7.0 + 4.0
    private var minY: CGFloat { self.minY(leftInset: 0.0) }
    private var maxY: CGFloat { self.screenHeight - 10.0 - 20.0 }

    // Where the presentation node lets the point go: below the room it reserves above (the bar and 18pt) and low enough
    // for the bar to hang at its full distance below its top clamp (ReactionContextNode.minAnchorY).
    private func minY(leftInset: CGFloat) -> CGFloat {
        let barMinY = reactionContextBarMinY(topInset: self.topInset, backgroundLeftInset: leftInset + 6.0, forceTailToRight: false)
        return max(self.topInset + self.barHeight + 18.0, reactionContextBarMinAnchorY(barMinY: barMinY, height: self.barHeight))
    }

    // ReactionContextNode's bar: its bottom 7pt above the anchor, its top no higher than its clamp (the background's left
    // inset is the layout's plus the bar's own 6pt). The tail's small circle ends 18pt below the bar's bottom
    // (ReactionContextBackgroundNode: the large circle centred on the bottom edge, the small one 2pt below it).
    private func barFrame(anchorY: CGFloat, leftInset: CGFloat = 0.0) -> (minY: CGFloat, maxY: CGFloat, tailMaxY: CGFloat) {
        let clamp = reactionContextBarMinY(topInset: self.topInset, backgroundLeftInset: leftInset + 6.0, forceTailToRight: false)
        let minY = max(clamp, anchorY - reactionContextBarAnchorSpacing - self.barHeight)
        return (minY, minY + self.barHeight, minY + self.barHeight + 8.0 + 2.0 + 8.0)
    }

    private func menuFrame(anchorY: CGFloat, menuHeight: CGFloat) -> (minY: CGFloat, maxY: CGFloat) {
        let minY = anchorY + 1.0 + self.spacing
        return (minY, minY + menuHeight)
    }

    private func anchorY(pointY: CGFloat, menuHeight: CGFloat) -> CGFloat {
        return contextMenuPointAnchorY(pointY: pointY, menuHeight: menuHeight, spacing: self.spacing, minY: self.minY, maxY: self.maxY)
    }

    private func assertSeparatedAndOnScreen(pointY: CGFloat, menuHeight: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let anchorY = self.anchorY(pointY: pointY, menuHeight: menuHeight)
        let bar = self.barFrame(anchorY: anchorY)
        let menu = self.menuFrame(anchorY: anchorY, menuHeight: menuHeight)
        XCTAssertLessThan(bar.tailMaxY, menu.minY, "the bar or its tail overlaps the menu (point \(pointY), menu \(menuHeight))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(bar.minY, self.topInset, file: file, line: line)
        XCTAssertLessThanOrEqual(menu.maxY, self.maxY, "the menu runs off the bottom (point \(pointY), menu \(menuHeight))", file: file, line: line)
    }

    // Room below: the menu opens at the pointer, as before.
    func testTheMenuOpensAtThePointerWhenItFits() {
        XCTAssertEqual(self.anchorY(pointY: 400.0, menuHeight: 380.0), 400.0)
        self.assertSeparatedAndOnScreen(pointY: 400.0, menuHeight: 380.0)
    }

    // The screenshot's case: a click near the bottom. The menu goes up to end at the bottom limit, and the bar goes up
    // with it instead of staying at the pointer over the menu's last items.
    func testNearTheBottomTheBarMovesUpWithTheMenu() {
        let anchorY = self.anchorY(pointY: 1000.0, menuHeight: 380.0)
        XCTAssertEqual(self.menuFrame(anchorY: anchorY, menuHeight: 380.0).maxY, self.maxY)
        self.assertSeparatedAndOnScreen(pointY: 1000.0, menuHeight: 380.0)
        self.assertSeparatedAndOnScreen(pointY: self.screenHeight - 1.0, menuHeight: 380.0)
    }

    // A click near the top: the bar cannot go higher than the top inset, so the menu opens below the bar.
    func testNearTheTopTheMenuMovesDownBelowTheBar() {
        XCTAssertEqual(self.anchorY(pointY: 40.0, menuHeight: 380.0), self.minY)
        self.assertSeparatedAndOnScreen(pointY: 40.0, menuHeight: 380.0)
        self.assertSeparatedAndOnScreen(pointY: 0.0, menuHeight: 380.0)
    }

    // A menu as tall as the room below the bar fills it, wherever the pointer is.
    func testATallMenuFillsTheRoomBelowTheBar() {
        let tallest = self.maxY - self.minY - 1.0 - self.spacing
        for pointY in stride(from: CGFloat(0.0), through: self.screenHeight, by: 50.0) {
            XCTAssertEqual(self.anchorY(pointY: pointY, menuHeight: tallest), self.minY)
            self.assertSeparatedAndOnScreen(pointY: pointY, menuHeight: tallest)
        }
    }

    // A screen too short for both (a menu taller than its room): the bar keeps its room at the top rather than the menu
    // moving up under it, and the menu scrolls inside that room (contextMenuPointLayout).
    func testOnAShortScreenTheBarKeepsTheTop() {
        let anchorY = contextMenuPointAnchorY(pointY: 300.0, menuHeight: 500.0, spacing: self.spacing, minY: self.minY, maxY: 400.0)
        XCTAssertEqual(anchorY, self.minY)
    }

    // A left safe inset (an iPhone in landscape) lowers the bar's top clamp by as much; the point's minimum goes down with
    // it, as ContextControllerExtractedPresentationNode adds it.
    func testALeftSafeInsetKeepsTheMenuBelowTheBar() {
        let leftInset: CGFloat = 62.0
        for pointY in stride(from: CGFloat(0.0), through: CGFloat(300.0), by: 10.0) {
            let anchorY = contextMenuPointAnchorY(pointY: pointY, menuHeight: 200.0, spacing: self.spacing, minY: self.minY(leftInset: leftInset), maxY: self.maxY)
            XCTAssertLessThan(self.barFrame(anchorY: anchorY, leftInset: leftInset).tailMaxY, self.menuFrame(anchorY: anchorY, menuHeight: 200.0).minY)
        }
    }

    // Every pointer position and menu height that fits: never an overlap, never off screen.
    func testNoPointerPositionOverlaps() {
        let tallest = self.maxY - self.minY - 1.0 - self.spacing
        for menuHeight in stride(from: CGFloat(44.0), through: tallest, by: 37.0) {
            for pointY in stride(from: CGFloat(-20.0), through: self.screenHeight + 20.0, by: 13.0) {
                self.assertSeparatedAndOnScreen(pointY: pointY, menuHeight: menuHeight)
            }
        }
    }

    // MARK: - The whole layout: the menu's frame, kept on screen

    private func layout(pointX: CGFloat = 300.0, pointY: CGFloat, menuHeight: CGFloat) -> (anchorY: CGFloat, menuFrame: CGRect) {
        return contextMenuPointLayout(pointY: pointY, menuX: pointX + 2.0, menuSize: CGSize(width: 250.0, height: menuHeight), spacing: self.spacing, minX: 12.0, maxX: 834.0 - 12.0, minY: self.minY, maxY: self.maxY)
    }

    // A menu taller than the room below the bar (large text, a short window) is no taller than that room, ends at the
    // bottom margin and scrolls inside: nothing of it runs off screen.
    func testATallMenuScrollsInsideTheRoomBelowTheBar() {
        let room = contextMenuPointMenuMaxHeight(spacing: self.spacing, minY: self.minY, maxY: self.maxY)
        XCTAssertEqual(room, self.maxY - self.minY - 1.0 - self.spacing)
        for pointY in stride(from: CGFloat(0.0), through: self.screenHeight, by: 100.0) {
            let layout = self.layout(pointY: pointY, menuHeight: 2000.0)
            XCTAssertEqual(layout.anchorY, self.minY)
            XCTAssertEqual(layout.menuFrame.height, room)
            XCTAssertEqual(layout.menuFrame.maxY, self.maxY)
        }
        XCTAssertEqual(self.layout(pointY: 400.0, menuHeight: 380.0).menuFrame.height, 380.0)
    }

    // The menu opens just right of the pointer, and keeps the margins at both sides.
    func testTheMenuKeepsTheSideMargins() {
        XCTAssertEqual(self.layout(pointX: 300.0, pointY: 400.0, menuHeight: 380.0).menuFrame.minX, 302.0)
        XCTAssertEqual(self.layout(pointX: 800.0, pointY: 400.0, menuHeight: 380.0).menuFrame.maxX, 834.0 - 12.0)
        XCTAssertEqual(self.layout(pointX: -5.0, pointY: 400.0, menuHeight: 380.0).menuFrame.minX, 12.0)
    }

    private struct Screen {
        let name: String
        let size: CGSize
        let topInset: CGFloat
        let safeLeft: CGFloat
        let safeRight: CGFloat
        let bottomInset: CGFloat
    }

    // Every pointer position and menu height (up to large text's), on iPad and iPhone screens in both orientations and a
    // short Stage Manager window, with and without the bar's title: the bar and the menu stay inside the screen's
    // margins (the safe area, the top inset, the long-press menu's 12pt at the sides and 10pt at the bottom) and the bar
    // and its tail stay clear of the menu.
    func testEverythingStaysOnScreen() {
        let screens: [Screen] = [
            Screen(name: "iPad portrait", size: CGSize(width: 834.0, height: 1194.0), topInset: 24.0 + 8.0, safeLeft: 0.0, safeRight: 0.0, bottomInset: 20.0),
            Screen(name: "iPad landscape", size: CGSize(width: 1194.0, height: 834.0), topInset: 24.0 + 8.0, safeLeft: 0.0, safeRight: 0.0, bottomInset: 20.0),
            Screen(name: "Stage Manager", size: CGSize(width: 700.0, height: 420.0), topInset: 24.0 + 8.0, safeLeft: 0.0, safeRight: 0.0, bottomInset: 0.0),
            Screen(name: "iPhone portrait", size: CGSize(width: 402.0, height: 874.0), topInset: 54.0 + 8.0, safeLeft: 0.0, safeRight: 0.0, bottomInset: 34.0),
            Screen(name: "iPhone landscape", size: CGSize(width: 874.0, height: 402.0), topInset: 0.0 + 8.0, safeLeft: 62.0, safeRight: 62.0, bottomInset: 21.0),
        ]
        let menuWidth: CGFloat = 250.0
        let barWidth: CGFloat = 330.0
        var failures: [String] = []
        func check(_ condition: Bool, _ what: @autoclosure () -> String) {
            if !condition {
                failures.append(what())
            }
        }
        for screen in screens {
            for barHeight in [CGFloat(46.0), CGFloat(66.0)] {
                let barMinY = reactionContextBarMinY(topInset: screen.topInset, backgroundLeftInset: screen.safeLeft + 6.0, forceTailToRight: false)
                let minY = max(screen.topInset + barHeight + 18.0, reactionContextBarMinAnchorY(barMinY: barMinY, height: barHeight))
                let maxY = screen.size.height - 10.0 - screen.bottomInset
                let minX = screen.safeLeft + 12.0
                let maxX = screen.size.width - screen.safeRight - 12.0
                let room = contextMenuPointMenuMaxHeight(spacing: self.spacing, minY: minY, maxY: maxY)
                check(room > 100.0 && room < screen.size.height, "\(screen.name): room \(room)")
                for menuHeight in stride(from: CGFloat(44.0), through: CGFloat(2000.0), by: 61.0) {
                    for pointY in stride(from: CGFloat(-10.0), through: screen.size.height + 10.0, by: 23.0) {
                        for pointX in stride(from: CGFloat(-10.0), through: screen.size.width + 10.0, by: 97.0) {
                            let layout = contextMenuPointLayout(pointY: pointY, menuX: pointX + 2.0, menuSize: CGSize(width: menuWidth, height: menuHeight), spacing: self.spacing, minX: minX, maxX: maxX, minY: minY, maxY: maxY)
                            let menu = layout.menuFrame
                            let what = "\(screen.name), bar \(barHeight), point (\(pointX), \(pointY)), menu \(menuHeight) -> \(menu)"
                            check(menu.height == min(menuHeight, room), "height: " + what)
                            check(menu.minX >= minX && menu.maxX <= maxX, "sides: " + what)
                            check(menu.maxY <= maxY, "bottom: " + what)

                            // ReactionContextNode's bar: hanging 7pt above the point, no higher than its clamp, beside the
                            // point and clamped between its side insets (11pt, the bar's 6pt and the safe area).
                            let barTop = max(barMinY, layout.anchorY - reactionContextBarAnchorSpacing - barHeight)
                            let tailBottom = barTop + barHeight + 8.0 + 2.0 + 8.0
                            let preferredBarX = pointX < screen.size.width - (pointX + 1.0) ? pointX + 1.0 - barWidth + 22.0 : pointX - 22.0 - 4.0
                            let barX = reactionContextClampedBarX(x: preferredBarX, width: barWidth, containerWidth: screen.size.width, leftInset: 11.0 + screen.safeLeft + 6.0, rightInset: 11.0 + screen.safeRight + 6.0)
                            check(barTop >= screen.topInset, "bar top: " + what)
                            check(barX >= screen.safeLeft + 12.0 && barX + barWidth <= screen.size.width - screen.safeRight - 12.0, "bar sides: " + what)
                            check(tailBottom < menu.minY, "bar over the menu: " + what)
                        }
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures, e.g. \(failures.prefix(4))")
    }

    // MARK: - The actions stack's part: an item no taller than the menu's room

    // A menu given a height limit shows its item at full height when it fits, and otherwise as tall as the limit leaves
    // after its tip (outside the glass, below it, for list and full-width items alike); the rest scrolls inside.
    func testTheStackKeepsAnItemAndItsTipInsideTheLimit() {
        XCTAssertEqual(contextMenuStackItemVisibleHeight(contentHeight: 300.0, maxHeight: nil, tipExtent: 60.0), 300.0)
        XCTAssertEqual(contextMenuStackItemVisibleHeight(contentHeight: 300.0, maxHeight: 400.0, tipExtent: 60.0), 300.0)
        XCTAssertEqual(contextMenuStackItemVisibleHeight(contentHeight: 300.0, maxHeight: 340.0, tipExtent: 60.0), 280.0)
        XCTAssertEqual(contextMenuStackItemVisibleHeight(contentHeight: 300.0, maxHeight: 250.0, tipExtent: 0.0), 250.0)
        XCTAssertEqual(contextMenuStackItemVisibleHeight(contentHeight: 300.0, maxHeight: 40.0, tipExtent: 60.0), 0.0)
        for maxHeight in stride(from: CGFloat(0.0), through: CGFloat(600.0), by: 7.0) {
            for contentHeight in stride(from: CGFloat(0.0), through: CGFloat(900.0), by: 11.0) {
                for tipExtent in [CGFloat(0.0), CGFloat(52.0), CGFloat(80.0)] where tipExtent <= maxHeight {
                    let visibleHeight = contextMenuStackItemVisibleHeight(contentHeight: contentHeight, maxHeight: maxHeight, tipExtent: tipExtent)
                    XCTAssertLessThanOrEqual(visibleHeight + tipExtent, maxHeight)
                    XCTAssertLessThanOrEqual(visibleHeight, contentHeight)
                }
            }
        }
    }
}

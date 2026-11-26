import XCTest
import UIKit
import PeerInfoPaneNode

final class PeerInfoUnlockPanelLayoutTests: XCTestCase {
    // An iPhone 18 Pro profile's Similar Bots pane: it starts 114pt above its container (status bar and navigation
    // bar), and its rows start 66pt below the container's top, under the tabs. "Show More Bots" is 52pt tall, its text
    // 40pt, above a 34pt home indicator.
    private let size = CGSize(width: 402.0, height: 874.0)
    private let containerTopInset: CGFloat = 114.0
    private var paneMinY: CGFloat {
        return -self.containerTopInset
    }
    private let contentTopInset: CGFloat = 180.0
    private let bottomInset: CGFloat = 34.0
    private let buttonSize = CGSize(width: 342.0, height: 52.0)
    private let textSize = CGSize(width: 260.0, height: 40.0)

    // The panel from the top of its blurred edge to the bottom: 24 + 52 + 13 + 40 + 13 + 34.
    private let panelHeight: CGFloat = 176.0

    private func layout(visibleHeight: CGFloat) -> PeerInfoUnlockPanelLayout {
        return peerInfoUnlockPanelLayout(size: self.size, paneMinY: self.paneMinY, contentTopInset: self.contentTopInset, visibleHeight: visibleHeight, bottomInset: self.bottomInset, sideInset: 0.0, buttonSize: self.buttonSize, textSize: self.textSize)
    }

    func test_expandedPane_sitsAtTheScreenBottom() {
        // The pane fills the screen under the navigation bar: its bottom is the screen's.
        let layout = self.layout(visibleHeight: 760.0)
        XCTAssertEqual(layout.backgroundFrame, CGRect(x: 0.0, y: 874.0 - self.panelHeight, width: 402.0, height: self.panelHeight))
        XCTAssertEqual(layout.edgeEffectInset, 24.0)
        XCTAssertEqual(layout.buttonFrame, CGRect(x: 30.0, y: 874.0 - 34.0 - 13.0 - 40.0 - 13.0 - 52.0, width: 342.0, height: 52.0))
        XCTAssertEqual(layout.textFrame, CGRect(x: 71.0, y: 874.0 - 34.0 - 13.0 - 40.0, width: 260.0, height: 40.0))
    }

    func test_paneExtendsBelowTheScreen_sitsAtTheScreenBottomNotThePaneBottom() {
        // The profile is scrolled halfway: 400pt of the container are on screen, the rest of the pane is below it.
        // `visibleHeight` counts from the container's top, which is 114pt below the pane's: the panel sat that much
        // above the screen bottom, over the tabs and the rows (#283).
        let layout = self.layout(visibleHeight: 400.0)
        let screenBottom = self.containerTopInset + 400.0
        XCTAssertEqual(layout.backgroundFrame.maxY, screenBottom)
        XCTAssertEqual(layout.textFrame.maxY, screenBottom - self.bottomInset - 13.0)
    }

    func test_screenBottomBelowThePane_sitsAtThePaneBottom() {
        // Overscrolled past the profile's bottom: the screen ends below the pane, the panel stays at the pane's bottom.
        let layout = self.layout(visibleHeight: 900.0)
        XCTAssertEqual(layout.backgroundFrame.maxY, self.size.height)
    }

    func test_paneBarelyOnScreen_staysBelowTheTabs() {
        // Only the tabs and a sliver of the rows are on screen: the panel rides under the tabs and goes below the
        // screen with the pane, never over the tabs or the profile's fields above them.
        let layout = self.layout(visibleHeight: 100.0)
        XCTAssertEqual(layout.backgroundFrame.minY, self.contentTopInset)
        XCTAssertEqual(layout.backgroundFrame.height, self.panelHeight)
        XCTAssertGreaterThan(layout.buttonFrame.minY, self.contentTopInset)
    }

    func test_paneBelowTheScreen_staysBelowTheTabs() {
        let layout = self.layout(visibleHeight: -50.0)
        XCTAssertEqual(layout.backgroundFrame.minY, self.contentTopInset)
    }

    func test_listKeepsThePanelClear() {
        // The last rows scroll out from under the panel: the list's bottom inset covers it, home indicator included.
        let layout = self.layout(visibleHeight: 760.0)
        XCTAssertEqual(layout.listBottomInset, self.panelHeight)
        XCTAssertEqual(self.size.height - layout.listBottomInset, layout.backgroundFrame.minY)
    }

    func test_sideInset_insetsTheButton() {
        let layout = peerInfoUnlockPanelLayout(size: self.size, paneMinY: self.paneMinY, contentTopInset: self.contentTopInset, visibleHeight: 760.0, bottomInset: self.bottomInset, sideInset: 16.0, buttonSize: CGSize(width: 310.0, height: 52.0), textSize: self.textSize)
        XCTAssertEqual(layout.buttonFrame.minX, 46.0)
        XCTAssertEqual(layout.backgroundFrame.minX, 0.0)
        XCTAssertEqual(layout.backgroundFrame.width, 402.0)
    }
}

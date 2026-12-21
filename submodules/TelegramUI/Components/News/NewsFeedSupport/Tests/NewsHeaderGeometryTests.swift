import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// The shared News header (Feed2 FeedScreen.swift:136, 203-272).
final class NewsHeaderGeometryTests: XCTestCase {
    // The reference device: 402 wide, status bar 54 (the row lands where the mockup's does: y 64).
    // The search node is 60 tall with its 44 pt field 8 pt from its top.
    private func referenceGeometry(islandFittingWidth: CGFloat = 200.0) -> NewsHeaderGeometry {
        return newsHeaderGeometry(width: 402.0, statusBarHeight: 54.0, leftInset: 0.0, rightInset: 0.0, islandFittingWidth: islandFittingWidth, moreButtonMinX: 342.0, searchNodeHeight: 60.0, searchFieldFrameInNode: CGRect(x: 16.0, y: 8.0, width: 370.0, height: 44.0))
    }

    func testHeaderMatchesTheMockupOnTheReferenceDevice() {
        let geometry = self.referenceGeometry()
        XCTAssertEqual(geometry.topRow, CGRect(x: 0.0, y: 64.0, width: 402.0, height: 44.0))
        XCTAssertEqual(geometry.island, CGRect(x: 87.0, y: 66.0, width: 228.0, height: 40.0))
        // The field's capsule spans y 114-158: 6 pt under the row, where the chat list puts its field.
        XCTAssertEqual(geometry.searchNodeAtRest.minY + 8.0, 114.0)
        XCTAssertEqual(geometry.blockHeight, 50.0)
        XCTAssertEqual(geometry.listTopInset, 158.0)
        // The edge ends at the folded header's bottom, as News search's ends where its results begin.
        XCTAssertEqual(geometry.edgeEffectHeight, 108.0)
    }

    /// The header's edge effects end where the stuck floating avatars begin (the folded header's bottom), so an avatar
    /// stuck under the header is never under its blur or gradient; the avatar sits `avatarTop` below the line.
    func testTheEdgeEndsWhereStuckAvatarsBegin() {
        for field in [CGRect(x: 16.0, y: 8.0, width: 370.0, height: 44.0), CGRect(x: 16.0, y: 6.0, width: 370.0, height: 48.0)] {
            let geometry = newsHeaderGeometry(width: 402.0, statusBarHeight: 54.0, leftInset: 0.0, rightInset: 0.0, islandFittingWidth: 200.0, moreButtonMinX: 342.0, searchNodeHeight: 60.0, searchFieldFrameInNode: field)
            XCTAssertEqual(geometry.edgeEffectHeight, newsFloatingDisplayTopMinimum(geometry: geometry))
            XCTAssertEqual(geometry.edgeEffectHeight, geometry.topRow.maxY)
        }
    }

    func testIslandWidensForLongTitles() {
        XCTAssertEqual(self.referenceGeometry(islandFittingWidth: 250.0).island.width, 250.0)
        XCTAssertEqual(self.referenceGeometry(islandFittingWidth: 250.0).island.minX, 76.0)
    }

    // Centred, it may grow until it is 10 pt from the "…" button: 2 × (342 − 10) − 402 = 262.
    func testIslandNeverReachesTheMoreButton() {
        let island = self.referenceGeometry(islandFittingWidth: 400.0).island
        XCTAssertEqual(island.width, 262.0)
        XCTAssertLessThanOrEqual(island.maxX, 332.0)
    }

    /// The settings key at the row's leading end (layer 237) is the switch's size, as far in from its edge: the island,
    /// centred on the band and kept 10 pt from the switch, is as far from the key, at least, with a status island's
    /// trailing inset or beside a side strip too.
    func testIslandClearsTheLeadingSettingsKey() {
        let field = CGRect(x: 16.0, y: 8.0, width: 370.0, height: 44.0)
        for (width, leftInset, rightInset, trailingButtonsInset) in [(402.0, 0.0, 0.0, 0.0), (402.0, 0.0, 0.0, 30.0), (486.0, 84.0, 0.0, 0.0), (486.0, 0.0, 84.0, 0.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let obstacle = newsHeaderRowTrailingObstacleX(width: width, safeRightInset: rightInset, trailingButtonsInset: trailingButtonsInset, moreButtonInSideColumn: false)
            let island = newsHeaderGeometry(width: width, statusBarHeight: 54.0, leftInset: leftInset, rightInset: rightInset, islandFittingWidth: 1000.0, moreButtonMinX: obstacle, searchNodeHeight: 60.0, searchFieldFrameInNode: field).island
            let settingsKeyMaxX = leftInset + 16.0 + 44.0
            XCTAssertGreaterThanOrEqual(island.minX, settingsKeyMaxX + NewsHeaderMetrics.islandToMoreButtonSpacing)
        }
    }

    /// iPhone Duo folded portrait: an 84 pt strip on one side. The island centres on the band between the side insets
    /// (docs/iphone-duo-layout.md, rule 2), where on the full width it sat 42 pt toward the strip; at its widest it still
    /// ends 10 pt from the "…" button. With equal insets this is the full width's centre (the reference device above).
    func testIslandCentresOnTheBandBesideASideStrip() {
        let field = CGRect(x: 16.0, y: 8.0, width: 370.0, height: 44.0)
        // The strip on the right: the band is 0-402, as the reference device's whole width.
        let right = newsHeaderGeometry(width: 486.0, statusBarHeight: 54.0, leftInset: 0.0, rightInset: 84.0, islandFittingWidth: 200.0, moreButtonMinX: 342.0, searchNodeHeight: 60.0, searchFieldFrameInNode: field)
        XCTAssertEqual(right.island, CGRect(x: 87.0, y: 66.0, width: 228.0, height: 40.0))
        let rightWide = newsHeaderGeometry(width: 486.0, statusBarHeight: 54.0, leftInset: 0.0, rightInset: 84.0, islandFittingWidth: 400.0, moreButtonMinX: 342.0, searchNodeHeight: 60.0, searchFieldFrameInNode: field)
        XCTAssertEqual(rightWide.island.width, 262.0)
        XCTAssertEqual(rightWide.island.midX, 201.0)
        XCTAssertLessThanOrEqual(rightWide.island.maxX, 332.0)
        // The strip on the left: the band is 84-486.
        let left = newsHeaderGeometry(width: 486.0, statusBarHeight: 54.0, leftInset: 84.0, rightInset: 0.0, islandFittingWidth: 200.0, moreButtonMinX: 426.0, searchNodeHeight: 60.0, searchFieldFrameInNode: field)
        XCTAssertEqual(left.island, CGRect(x: 171.0, y: 66.0, width: 228.0, height: 40.0))
        let leftWide = newsHeaderGeometry(width: 486.0, statusBarHeight: 54.0, leftInset: 84.0, rightInset: 0.0, islandFittingWidth: 400.0, moreButtonMinX: 426.0, searchNodeHeight: 60.0, searchFieldFrameInNode: field)
        XCTAssertEqual(leftWide.island.width, 262.0)
        XCTAssertEqual(leftWide.island.midX, 285.0)
    }

    /// What the header centres (the island, the New posts pills) centres on the band between the side insets.
    func testBandCenter() {
        XCTAssertEqual(newsBandCenter(width: 402.0, leftInset: 0.0, rightInset: 0.0), 201.0)
        XCTAssertEqual(newsBandCenter(width: 486.0, leftInset: 0.0, rightInset: 84.0), 201.0)
        XCTAssertEqual(newsBandCenter(width: 486.0, leftInset: 84.0, rightInset: 0.0), 285.0)
        XCTAssertEqual(newsBandCenter(width: 874.0, leftInset: 62.0, rightInset: 62.0), 437.0)
    }

    /// What the island keeps 10 pt from at the row's trailing end: the "…" button, as ChatListHeaderComponent places it
    /// (16 pt in, past an island's trailing inset), or with the button in iPhone Duo's side column the band's edge, so
    /// the island keeps the row's 16 pt margin there.
    func testRowTrailingObstacle() {
        XCTAssertEqual(newsHeaderRowTrailingObstacleX(width: 402.0, safeRightInset: 0.0, trailingButtonsInset: 0.0, moreButtonInSideColumn: false), 342.0)
        XCTAssertEqual(newsHeaderRowTrailingObstacleX(width: 466.0, safeRightInset: 84.0, trailingButtonsInset: 0.0, moreButtonInSideColumn: false), 322.0)
        XCTAssertEqual(newsHeaderRowTrailingObstacleX(width: 466.0, safeRightInset: 84.0, trailingButtonsInset: 0.0, moreButtonInSideColumn: true), 376.0)
        // Its widest the island then spans the band less the row's margins.
        let field = CGRect(x: 16.0, y: 8.0, width: 370.0, height: 44.0)
        let geometry = newsHeaderGeometry(width: 466.0, statusBarHeight: 54.0, leftInset: 0.0, rightInset: 84.0, islandFittingWidth: 600.0, moreButtonMinX: newsHeaderRowTrailingObstacleX(width: 466.0, safeRightInset: 84.0, trailingButtonsInset: 0.0, moreButtonInSideColumn: true), searchNodeHeight: 60.0, searchFieldFrameInNode: field)
        XCTAssertEqual(geometry.island.minX, 16.0)
        XCTAssertEqual(geometry.island.maxX, 366.0)
    }

    func testBlockHeightFollowsTheMeasuredField() {
        let geometry = newsHeaderGeometry(width: 402.0, statusBarHeight: 54.0, leftInset: 0.0, rightInset: 0.0, islandFittingWidth: 200.0, moreButtonMinX: 342.0, searchNodeHeight: 60.0, searchFieldFrameInNode: CGRect(x: 16.0, y: 6.0, width: 370.0, height: 48.0))
        XCTAssertEqual(geometry.blockHeight, 54.0)
        XCTAssertEqual(geometry.searchNodeAtRest.minY + 6.0, 114.0)
    }

    func testBlockMovesWithTheListUntilItIsUnderTheRow() {
        XCTAssertEqual(newsHeaderBlockOffset(listOffset: 30.0, blockHeight: 58.0), 30.0)
        XCTAssertEqual(newsHeaderBlockOffset(listOffset: 200.0, blockHeight: 58.0), 58.0)
        // An overscroll pulls it down with the list.
        XCTAssertEqual(newsHeaderBlockOffset(listOffset: -20.0, blockHeight: 58.0), -20.0)
    }

    // The top row's band (row plus the header's 6 pt bottom padding) takes its own touches: the search block
    // scrolled under it must not activate through the empty space beside the island.
    func testTopBandCoversTheRowAndItsBottomPadding() {
        let geometry = self.referenceGeometry()
        XCTAssertTrue(newsHeaderTopBandContains(y: 20.0, geometry: geometry))
        XCTAssertTrue(newsHeaderTopBandContains(y: 113.9, geometry: geometry))
        XCTAssertFalse(newsHeaderTopBandContains(y: 114.0, geometry: geometry))
        XCTAssertFalse(newsHeaderTopBandContains(y: 140.0, geometry: geometry))
    }

    // The mockup's soft scroll edge is absent at rest (its search row is untouched there) and near full once
    // content has scrolled ~12 pt under the header (measured on Simulator A).
    func testSoftEdgeAppearsOnlyOnceContentScrollsUnderTheHeader() {
        XCTAssertEqual(newsHeaderSoftEdgeAlpha(listOffset: 0.0, isSearchActive: false), 0.0)
        XCTAssertEqual(newsHeaderSoftEdgeAlpha(listOffset: -30.0, isSearchActive: false), 0.0)
        XCTAssertEqual(newsHeaderSoftEdgeAlpha(listOffset: 6.0, isSearchActive: false), 0.5, accuracy: 0.0001)
        XCTAssertEqual(newsHeaderSoftEdgeAlpha(listOffset: 12.0, isSearchActive: false), 1.0)
        XCTAssertEqual(newsHeaderSoftEdgeAlpha(listOffset: 400.0, isSearchActive: false), 1.0)
    }

    // Search results scroll under the active field, so the edge stays on (as ChatListNavigationBar's does).
    func testSoftEdgeIsOnWhileSearchIsActive() {
        XCTAssertEqual(newsHeaderSoftEdgeAlpha(listOffset: 0.0, isSearchActive: true), 1.0)
    }

    func testPartlyHiddenBlockSnapsToTheNearerEnd() {
        XCTAssertEqual(newsHeaderSnapTarget(blockOffset: 10.0, blockHeight: 58.0), 0.0)
        XCTAssertEqual(newsHeaderSnapTarget(blockOffset: 40.0, blockHeight: 58.0), 58.0)
        XCTAssertNil(newsHeaderSnapTarget(blockOffset: 0.0, blockHeight: 58.0))
        XCTAssertNil(newsHeaderSnapTarget(blockOffset: 58.0, blockHeight: 58.0))
        XCTAssertNil(newsHeaderSnapTarget(blockOffset: -5.0, blockHeight: 58.0))
    }
}

import XCTest
import CoreGraphics
@testable import ProfileModel

/// The status bar's style over the coloured look: light while the gradient is under the whole status area. iPhone Duo
/// keeps its status in a corner block that can reach below the bar (folded portrait's 84 × 170), where a pinned page
/// puts its panes, in the page colour, under the clock.
final class ProfileStatusBarTests: XCTestCase {
    /// Folded portrait (466 × 678): the status block is the top-right 84 × 170.
    private let foldedPortraitBlocks = [CGRect(x: 382.0, y: 0.0, width: 84.0, height: 170.0)]
    /// Folded landscape-left (678 × 466): the status block is the bottom-right 84 × 82.
    private let foldedLandscapeLeftBlocks = [CGRect(x: 594.0, y: 384.0, width: 84.0, height: 82.0)]

    // Over the expanded photo the status bar is light, on the standard look too (F §2.2).
    func test_statusBar_overPhoto_light() {
        XCTAssertTrue(profileStatusBarIsLight(hasGradient: false, isSearching: false, panesMinY: 500.0, statusBlocks: [], isOverPhoto: true))
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: false, isSearching: false, panesMinY: 500.0, statusBlocks: []))
    }

    func test_statusBar_foldedPortrait_pinned_isDark() {
        // Pinned: the panes start under the 62 pt bar, above the block's bottom.
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: 62.0, statusBlocks: self.foldedPortraitBlocks))
        // Short of pinned, but the panes already reach into the block.
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: 169.0, statusBlocks: self.foldedPortraitBlocks))
    }

    func test_statusBar_foldedPortrait_rest_isLight() {
        XCTAssertTrue(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: 477.0, statusBlocks: self.foldedPortraitBlocks))
        // The panes' top at the block's bottom covers none of it.
        XCTAssertTrue(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: 170.0, statusBlocks: self.foldedPortraitBlocks))
        // No tabs: the gradient's edge colour runs to the page's bottom.
        XCTAssertTrue(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: nil, statusBlocks: self.foldedPortraitBlocks))
    }

    func test_statusBar_foldedLandscapeLeft_panesOnScreen_isDark() {
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: 300.0, statusBlocks: self.foldedLandscapeLeftBlocks))
        XCTAssertTrue(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: 466.0, statusBlocks: self.foldedLandscapeLeftBlocks))
    }

    func test_statusBar_standardLook_isDark() {
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: false, isSearching: false, panesMinY: 477.0, statusBlocks: self.foldedPortraitBlocks))
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: false, isSearching: false, panesMinY: nil, statusBlocks: []))
    }

    func test_statusBar_searching_isTheThemes() {
        // Today's: while the bar's search is open the status bar takes the theme's style (`PeerInfoHeaderNode`): search
        // lays the page colour over the top, under the clock.
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: true, isSearching: true, panesMinY: nil, statusBlocks: []))
        XCTAssertFalse(profileStatusBarIsLight(hasGradient: true, isSearching: true, panesMinY: 477.0, statusBlocks: self.foldedPortraitBlocks))
    }

    func test_statusBar_402Portrait_unchanged() {
        // No corner blocks: the status bar runs across the top, over the bar, so the old rule (light over a gradient)
        // holds at every offset, pinned (114) included.
        for panesMinY: CGFloat? in [nil, 600.0, 114.0, 0.0] {
            XCTAssertTrue(profileStatusBarIsLight(hasGradient: true, isSearching: false, panesMinY: panesMinY, statusBlocks: []))
            XCTAssertFalse(profileStatusBarIsLight(hasGradient: false, isSearching: false, panesMinY: panesMinY, statusBlocks: []))
        }
    }
}

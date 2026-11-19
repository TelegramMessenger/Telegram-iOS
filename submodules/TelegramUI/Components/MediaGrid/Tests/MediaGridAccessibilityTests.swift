import XCTest
@testable import CoreList
@testable import MediaGrid

/// VoiceOver on the grid (`MediaGridView.accessibilityItem`): the cells are layers, so the grid lists an element per item
/// on screen plus one row beyond each edge, and focusing one scrolls its row in with the next row showing.
final class MediaGridAccessibilityTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        // Never shown: the grid only needs to be in a window.
        self.window = UIWindow(frame: CGRect(x: 0.0, y: 0.0, width: 393.0, height: 852.0))
    }

    override func tearDown() {
        self.window = nil
        super.tearDown()
    }

    private func makeView(count: Int, bottomInset: CGFloat = 0.0) -> MediaGridView {
        let view = MediaGridView(dataSource: TestDataSource(count: count), cellFactory: {
            return MediaGridCellLayer()
        })
        view.motionClock = { 0.0 }
        view.scaleOverride = 3.0
        view.frame = CGRect(x: 0.0, y: 0.0, width: 393.0, height: 852.0)
        self.window.addSubview(view)
        view.updateLayout(size: view.bounds.size, safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0), isLandscape: false, transition: 0.0)
        view.layoutIfNeeded()
        view.accessibilityItem = { index in
            return MediaGridView.AccessibilityItem(label: "item \(index)", activate: { return true })
        }
        return view
    }

    private func itemElements(_ view: MediaGridView) -> [UIAccessibilityElement] {
        return (view.accessibilityElements ?? []).compactMap { $0 as? UIAccessibilityElement }
    }

    func testNoItemElementsWithoutDescription() {
        let view = self.makeView(count: 100)
        view.accessibilityItem = nil
        XCTAssertTrue(self.itemElements(view).isEmpty)
    }

    func testListsOnScreenItemsPlusOneRowBeyondTheEdge() {
        let view = self.makeView(count: 100)
        let elements = self.itemElements(view)
        guard let layout = view.currentLayout else {
            XCTFail("no layout")
            return
        }
        let onScreen = layout.indexRange(intersecting: CGRect(x: 0.0, y: 0.0, width: 393.0, height: 852.0))
        let labels = elements.map { $0.accessibilityLabel ?? "" }
        XCTAssertEqual(labels.first, "item 0")
        // One more row (three items) than the screen shows, and no more.
        XCTAssertEqual(labels.count, onScreen.count + 3)
        XCTAssertEqual(labels, (0 ..< labels.count).map { "item \($0)" })
        for element in elements {
            XCTAssertEqual(element.accessibilityTraits, .button)
        }
    }

    /// VoiceOver's swipe goes from item to item; each step moves to the next element that is on screen and focuses it.
    func testFocusWalksThroughWholeGrid() {
        let view = self.makeView(count: 60, bottomInset: 80.0)
        var current = "item 0"
        var visited = [current]
        for _ in 0 ..< 100 {
            let elements = self.itemElements(view)
            guard let index = elements.firstIndex(where: { $0.accessibilityLabel == current }) else {
                break
            }
            let visible = CGRect(x: 0.0, y: 0.0, width: 393.0, height: 852.0 - 80.0)
            guard let next = elements[(index + 1)...].first(where: { $0.accessibilityFrameInContainerSpace.intersects(visible) }) else {
                break
            }
            next.accessibilityElementDidBecomeFocused()
            current = next.accessibilityLabel ?? ""
            visited.append(current)
        }
        XCTAssertEqual(visited, (0 ..< 60).map { "item \($0)" })
        XCTAssertGreaterThan(view.contentOffset, 0.0)
    }

    /// Activation picks the item, and the same element reads it as selected at once: VoiceOver re-reads the focused
    /// element, not the list.
    func testActivationUpdatesTheFocusedElement() {
        let view = self.makeView(count: 30)
        var selected = Set<Int>()
        view.accessibilityItem = { index in
            return MediaGridView.AccessibilityItem(label: "item \(index)", traits: selected.contains(index) ? [.button, .selected] : .button, activate: {
                selected.insert(index)
                return true
            })
        }
        let element = self.itemElements(view)[4]
        XCTAssertFalse(element.accessibilityTraits.contains(.selected))
        XCTAssertTrue(element.accessibilityActivate())
        XCTAssertEqual(selected, [4])
        XCTAssertTrue(element.accessibilityTraits.contains(.selected))
    }

    /// An element's frame follows its item when the grid scrolls (a focus scroll moves the item under VoiceOver's cursor).
    func testElementFrameFollowsScrolling() {
        let view = self.makeView(count: 100)
        let element = self.itemElements(view)[0]
        let before = element.accessibilityFrameInContainerSpace
        view.setContentOffset(100.0)
        XCTAssertEqual(element.accessibilityFrameInContainerSpace.minY, before.minY - 100.0, accuracy: 0.001)
    }
}

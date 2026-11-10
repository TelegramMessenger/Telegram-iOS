import XCTest
import UIKit
import GlassBackgroundComponent

/// VoiceOver lists only what a glass view that opts in shows (`listsShownContentForAccessibility`, the chat input
/// panel's): its content's hidden, transparent and scaled-out children stay out, the rest in reading order. Other glass
/// views keep UIKit's own walk.
final class GlassAccessibilityElementsTests: XCTestCase {
    private func makeElement(_ label: String, frame: CGRect) -> UIView {
        let view = UIView(frame: frame)
        view.isAccessibilityElement = true
        view.accessibilityLabel = label
        return view
    }

    private func labels(_ elements: [Any]?) -> [String] {
        return (elements ?? []).map { ($0 as? UIView)?.accessibilityLabel ?? "<container>" }
    }

    func testContainerListsOnlyShownContentInReadingOrder() {
        let container = GlassBackgroundContainerView()
        container.listsShownContentForAccessibility = true
        container.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 100.0)

        let right = self.makeElement("right", frame: CGRect(x: 300.0, y: 10.0, width: 40.0, height: 40.0))
        let left = self.makeElement("left", frame: CGRect(x: 10.0, y: 10.0, width: 40.0, height: 40.0))
        let below = self.makeElement("below", frame: CGRect(x: 10.0, y: 60.0, width: 40.0, height: 40.0))
        let hidden = self.makeElement("hidden", frame: CGRect(x: 60.0, y: 10.0, width: 40.0, height: 40.0))
        hidden.isHidden = true
        let transparent = self.makeElement("transparent", frame: CGRect(x: 110.0, y: 10.0, width: 40.0, height: 40.0))
        transparent.alpha = 0.0
        let scaledOut = self.makeElement("scaledOut", frame: CGRect(x: 160.0, y: 10.0, width: 40.0, height: 40.0))
        scaledOut.transform = CGAffineTransform(scaleX: 0.001, y: 0.001)
        let elementsHidden = self.makeElement("elementsHidden", frame: CGRect(x: 210.0, y: 10.0, width: 40.0, height: 40.0))
        elementsHidden.accessibilityElementsHidden = true

        for view in [right, hidden, transparent, below, scaledOut, elementsHidden, left] {
            container.contentView.addSubview(view)
        }

        XCTAssertEqual(self.labels(container.accessibilityElements), ["left", "right", "below"])
    }

    func testViewsOnOneLineReadLeftToRightWhateverTheirHeight() {
        let container = GlassBackgroundContainerView()
        container.listsShownContentForAccessibility = true
        container.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 200.0)

        // The input panel with a draft of three lines: the field starts higher than the buttons aligned to its last line.
        container.contentView.addSubview(self.makeElement("send", frame: CGRect(x: 336.0, y: 100.0, width: 40.0, height: 40.0)))
        container.contentView.addSubview(self.makeElement("field", frame: CGRect(x: 72.0, y: 60.0, width: 258.0, height: 80.0)))
        container.contentView.addSubview(self.makeElement("attach", frame: CGRect(x: 26.0, y: 100.0, width: 40.0, height: 40.0)))
        // A row of its own above them, overlapping the field by less than half its own height.
        container.contentView.addSubview(self.makeElement("above", frame: CGRect(x: 200.0, y: 30.0, width: 40.0, height: 40.0)))

        XCTAssertEqual(self.labels(container.accessibilityElements), ["above", "attach", "field", "send"])
    }

    func testStackedLinesInOneRowReadFromTheTop() {
        let container = GlassBackgroundContainerView()
        container.listsShownContentForAccessibility = true
        container.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 100.0)

        // An icon beside two stacked labels starting at one x, added bottom first, and a container the size of the glass
        // that puts them all in one row.
        let second = self.makeElement("second", frame: CGRect(x: 60.0, y: 30.0, width: 200.0, height: 20.0))
        container.contentView.addSubview(second)
        let first = self.makeElement("first", frame: CGRect(x: 60.0, y: 10.0, width: 200.0, height: 20.0))
        container.contentView.addSubview(first)
        let icon = self.makeElement("icon", frame: CGRect(x: 10.0, y: 10.0, width: 40.0, height: 40.0))
        container.contentView.addSubview(icon)
        let trailing = self.makeElement("trailing", frame: CGRect(x: 300.0, y: 60.0, width: 40.0, height: 40.0))
        container.contentView.addSubview(trailing)
        let panel = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 100.0))
        panel.addSubview(self.makeElement("panel", frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0)))
        container.contentView.addSubview(panel)

        XCTAssertEqual(self.labels(container.accessibilityElements), ["<container>", "icon", "first", "second", "trailing"])
    }

    func testZeroSizeContainerIsKeptForItsChildren() {
        let container = GlassBackgroundContainerView()
        container.listsShownContentForAccessibility = true
        container.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 100.0)

        // A wrapper without a size of its own that does not clip still shows its children.
        let wrapper = UIView(frame: CGRect(x: 20.0, y: 20.0, width: 0.0, height: 0.0))
        wrapper.addSubview(self.makeElement("child", frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0)))
        container.contentView.addSubview(wrapper)

        // A clipping one shows nothing.
        let clipping = UIView(frame: CGRect(x: 80.0, y: 20.0, width: 0.0, height: 0.0))
        clipping.clipsToBounds = true
        clipping.addSubview(self.makeElement("clipped", frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0)))
        container.contentView.addSubview(clipping)

        let elements = container.accessibilityElements ?? []
        XCTAssertEqual(elements.count, 1)
        XCTAssertTrue((elements.first as? UIView) === wrapper)
    }

    func testBackgroundViewListsContentAndOwnSubviewsButNotItsLayers() {
        let glass = GlassBackgroundView(frame: CGRect(x: 0.0, y: 0.0, width: 200.0, height: 50.0))
        glass.listsShownContentForAccessibility = true

        let content = self.makeElement("content", frame: CGRect(x: 10.0, y: 5.0, width: 40.0, height: 40.0))
        glass.contentView.addSubview(content)
        let transparentContent = self.makeElement("transparentContent", frame: CGRect(x: 60.0, y: 5.0, width: 40.0, height: 40.0))
        transparentContent.alpha = 0.0
        glass.contentView.addSubview(transparentContent)
        let direct = self.makeElement("direct", frame: CGRect(x: 110.0, y: 5.0, width: 40.0, height: 40.0))
        glass.addSubview(direct)

        XCTAssertEqual(self.labels(glass.accessibilityElements), ["content", "direct"])
    }

    func testGlassThatDoesNotOptInKeepsUIKitsOwnWalk() {
        let container = GlassBackgroundContainerView()
        container.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 100.0)
        let hidden = self.makeElement("hidden", frame: CGRect(x: 10.0, y: 10.0, width: 40.0, height: 40.0))
        hidden.alpha = 0.0
        container.contentView.addSubview(hidden)
        XCTAssertNil(container.accessibilityElements)

        let glass = GlassBackgroundView(frame: CGRect(x: 0.0, y: 0.0, width: 200.0, height: 50.0))
        XCTAssertNil(glass.accessibilityElements)

        // An order set from outside is kept.
        let element = self.makeElement("set", frame: CGRect(x: 10.0, y: 5.0, width: 40.0, height: 40.0))
        glass.accessibilityElements = [element]
        XCTAssertEqual(self.labels(glass.accessibilityElements), ["set"])
    }
}

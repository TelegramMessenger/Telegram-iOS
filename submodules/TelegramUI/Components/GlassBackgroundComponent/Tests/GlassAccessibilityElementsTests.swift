import XCTest
import UIKit
import GlassBackgroundComponent

/// VoiceOver lists only what a glass view shows (`glassAccessibilityElements`): its content's hidden, transparent and
/// scaled-out children stay out, the rest in reading order.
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

    func testZeroSizeContainerIsKeptForItsChildren() {
        let container = GlassBackgroundContainerView()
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

        let content = self.makeElement("content", frame: CGRect(x: 10.0, y: 5.0, width: 40.0, height: 40.0))
        glass.contentView.addSubview(content)
        let transparentContent = self.makeElement("transparentContent", frame: CGRect(x: 60.0, y: 5.0, width: 40.0, height: 40.0))
        transparentContent.alpha = 0.0
        glass.contentView.addSubview(transparentContent)
        let direct = self.makeElement("direct", frame: CGRect(x: 110.0, y: 5.0, width: 40.0, height: 40.0))
        glass.addSubview(direct)

        XCTAssertEqual(self.labels(glass.accessibilityElements), ["content", "direct"])
    }
}

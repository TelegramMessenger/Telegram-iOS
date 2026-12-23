import XCTest
import UIKit
import CoreList
import MotionBake

/// What a recording captures beyond geometry, on request: the private `cornerRadii` (native glass keeps its shape there,
/// News's refresh drop) and `contents` (a sticker's frames); and several roots (a header and views outside it).
final class MotionBakeCaptureTests: XCTestCase {
    /// `CACornerRadii`'s layout: four corner sizes.
    private struct Radii {
        var minXMaxY: CGSize
        var maxXMaxY: CGSize
        var maxXMinY: CGSize
        var minXMinY: CGSize
    }

    /// `cornerRadii` of `radius` boxed as the layer stores it (its own type, read from a layer).
    private func radiiValue(_ radius: CGFloat) -> NSValue {
        guard let template = CALayer().value(forKey: "cornerRadii") as? NSValue else {
            XCTFail("a layer has no cornerRadii")
            return NSValue()
        }
        let size = CGSize(width: radius, height: radius)
        var radii = Radii(minXMaxY: size, maxXMaxY: size, maxXMinY: size, minXMinY: size)
        return NSValue(bytes: &radii, objCType: template.objCType)
    }

    private func image(_ white: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: white, green: white, blue: white, alpha: 1.0))
        context.fill(CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
        return context.makeImage()!
    }

    private func timeline(_ offsets: [CGFloat]) -> MotionTimeline {
        return MotionTimeline(beginTime: 100.0, vertices: offsets.enumerated().map { MotionTimeline.Vertex(t: Double($0.offset) * 0.1, channels: [$0.element]) })
    }

    private func animation(_ layer: CALayer, _ keyPath: String) -> CAKeyframeAnimation? {
        return layer.animation(forKey: MotionFollowerSet.key(for: keyPath)) as? CAKeyframeAnimation
    }

    private func bake(roots: [CALayer], captures: MotionBake.Captures, pass: @escaping (CGFloat) -> Void) -> MotionBake {
        return MotionBake(roots: { roots }, captures: captures, inputKey: { $0 }, kinks: { [] }, pass: { offset, mode in
            if mode != .events {
                pass(offset)
            }
            return true
        })
    }

    func test_cornerRadii_recordedWhenOptedIn() {
        let root = CALayer()
        let small = self.radiiValue(10.0)
        let large = self.radiiValue(28.0)
        let bake = self.bake(roots: [root], captures: [.cornerRadii], pass: { offset in
            root.setValue(offset < 25.0 ? small : large, forKey: "cornerRadii")
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        guard let animation = self.animation(root, "cornerRadii") else {
            return XCTFail("no cornerRadii animation")
        }
        XCTAssertEqual(animation.calculationMode, .linear)
        XCTAssertEqual(animation.values?.count, 2)
        XCTAssertTrue((animation.values?.first as? NSValue)?.isEqual(small) == true)
        XCTAssertTrue((animation.values?.last as? NSValue)?.isEqual(large) == true)
    }

    func test_contents_recordedDiscreteWhenOptedIn() {
        let root = CALayer()
        let first = self.image(0.0)
        let second = self.image(1.0)
        let bake = self.bake(roots: [root], captures: [.contents], pass: { offset in
            root.contents = offset < 25.0 ? first : second
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        guard let animation = self.animation(root, "contents") else {
            return XCTFail("no contents animation")
        }
        XCTAssertEqual(animation.calculationMode, .discrete)
        XCTAssertEqual(animation.values?.count, 2)
        XCTAssertTrue((animation.values?.first as AnyObject?) === first)
        XCTAssertTrue((animation.values?.last as AnyObject?) === second)
    }

    func test_neitherIsRecordedByDefault() {
        let root = CALayer()
        let small = self.radiiValue(10.0)
        let large = self.radiiValue(28.0)
        let first = self.image(0.0)
        let second = self.image(1.0)
        let bake = self.bake(roots: [root], captures: [], pass: { offset in
            root.setValue(offset < 25.0 ? small : large, forKey: "cornerRadii")
            root.contents = offset < 25.0 ? first : second
            root.position = CGPoint(x: 0.0, y: offset)
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        XCTAssertNotNil(self.animation(root, "position"), "non-vacuity: the recording ran")
        XCTAssertNil(self.animation(root, "cornerRadii"))
        XCTAssertNil(self.animation(root, "contents"))
    }

    func test_unchangedCornerRadiiAddNothing() {
        let root = CALayer()
        let radii = self.radiiValue(16.0)
        let bake = self.bake(roots: [root], captures: [.cornerRadii], pass: { offset in
            root.setValue(radii, forKey: "cornerRadii")
            root.position = CGPoint(x: 0.0, y: offset)
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        XCTAssertNotNil(self.animation(root, "position"), "non-vacuity: the recording ran")
        XCTAssertNil(self.animation(root, "cornerRadii"))
    }

    /// A mask on a layer under the root, with a layer of its own: both are recorded when masks are opted in.
    private func maskedTree() -> (root: CALayer, mask: CALayer, maskChild: CALayer) {
        let root = CALayer()
        let child = CALayer()
        let mask = CALayer()
        let maskChild = CALayer()
        root.addSublayer(child)
        mask.addSublayer(maskChild)
        child.mask = mask
        return (root, mask, maskChild)
    }

    func test_masks_recordedWhenOptedIn() {
        let tree = self.maskedTree()
        let bake = self.bake(roots: [tree.root], captures: [.masks], pass: { offset in
            tree.mask.position = CGPoint(x: 0.0, y: offset)
            tree.maskChild.position = CGPoint(x: 0.0, y: -offset)
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        XCTAssertNotNil(self.animation(tree.mask, "position"))
        XCTAssertNotNil(self.animation(tree.maskChild, "position"))
    }

    func test_masksBeginInTheirOwnTime() {
        // The header 500 s ahead of media time and the content's clock 1000 s: a launch now there is 500 s earlier in
        // the header, its mask and the mask's own layers included (a mask's superlayer is the layer it masks).
        let tree = self.maskedTree()
        let headerParent = CALayer()
        headerParent.timeOffset = 500.0
        headerParent.addSublayer(tree.root)
        let contentParent = CALayer()
        contentParent.timeOffset = 1000.0
        let clock = CALayer()
        contentParent.addSublayer(clock)
        let bake = self.bake(roots: [tree.root], captures: [.masks], pass: { offset in
            tree.mask.position = CGPoint(x: 0.0, y: offset)
            tree.maskChild.position = CGPoint(x: 0.0, y: -offset)
        })
        let media = CACurrentMediaTime()
        let launch = clock.convertTime(media, from: nil)
        bake.bake(MotionTimeline(beginTime: launch, vertices: self.timeline([0.0, 50.0]).vertices), clock: clock)
        XCTAssertEqual(self.animation(tree.mask, "position")?.beginTime ?? 0.0, media + 500.0, accuracy: 1e-6)
        XCTAssertEqual(self.animation(tree.maskChild, "position")?.beginTime ?? 0.0, media + 500.0, accuracy: 1e-6)
    }

    func test_masksAreNotWalkedByDefault() {
        let tree = self.maskedTree()
        let bake = self.bake(roots: [tree.root], captures: [], pass: { offset in
            tree.root.position = CGPoint(x: 0.0, y: offset)
            tree.mask.position = CGPoint(x: 0.0, y: offset)
            tree.maskChild.position = CGPoint(x: 0.0, y: -offset)
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        XCTAssertNotNil(self.animation(tree.root, "position"), "non-vacuity: the recording ran")
        XCTAssertNil(self.animation(tree.mask, "position"))
        XCTAssertNil(self.animation(tree.maskChild, "position"))
    }

    func test_everyRootIsRecorded() {
        let header = CALayer()
        let pill = CALayer()
        let bake = self.bake(roots: [header, pill], captures: [], pass: { offset in
            header.position = CGPoint(x: 0.0, y: -offset)
            pill.position = CGPoint(x: 0.0, y: 100.0 - offset)
        })
        bake.bake(self.timeline([0.0, 50.0]), clock: nil)
        XCTAssertNotNil(self.animation(header, "position"))
        XCTAssertNotNil(self.animation(pill, "position"))
    }
}

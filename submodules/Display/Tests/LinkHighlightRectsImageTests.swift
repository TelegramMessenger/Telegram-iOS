import XCTest
import UIKit
@testable import Display

/// `generateRectsImage(useModernPathCalculation: true)` draws a run of line rects as one shape: a straight edge where
/// lines line up, rounded only at the outer corners. Text layouts (`InteractiveTextNode`, `TextNode`) report line rects
/// `ascent + descent` tall with a line-spacing gap between them (≈2.4pt at 17pt), which `inset` closes; such a stack
/// must stay one shape (the translation shimmer, link and selection highlights), while rects that stay apart once
/// inset (a block quote's gap, a separate word on the same line) must stay separate shapes.
final class LinkHighlightRectsImageTests: XCTestCase {
    private let inset: CGFloat = 2.0
    private let radius: CGFloat = 4.0

    private let lineHeight: CGFloat = 20.4
    private let lineGap: CGFloat = 2.4

    /// Alpha (0...255) of the rendered shape at `point`, given in the rects' coordinate space.
    private func alpha(at point: CGPoint, rects: [CGRect], file: StaticString = #filePath, line: UInt = #line) -> UInt8 {
        let (offset, image) = generateRectsImage(color: .white, rects: rects, inset: self.inset, outerRadius: self.radius, innerRadius: self.radius, useModernPathCalculation: true)
        guard let image, let cgImage = image.cgImage else {
            XCTFail("no image", file: file, line: line)
            return 0
        }
        let width = cgImage.width
        let height = cgImage.height
        let scale = CGFloat(width) / image.size.width
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let x = Int(((point.x - offset.x) * scale).rounded(.down))
        let y = Int(((point.y - offset.y) * scale).rounded(.down))
        guard x >= 0, x < width, y >= 0, y < height else {
            return 0
        }
        return data[y * width * 4 + x * 4 + 3]
    }

    private func lineRects(minX: CGFloat = 10.0, widths: [CGFloat], gap: CGFloat) -> [CGRect] {
        return widths.enumerated().map { index, width in
            CGRect(x: minX, y: CGFloat(index) * (self.lineHeight + gap), width: width, height: self.lineHeight)
        }
    }

    func testLinesAtLineSpacingFormOneShapeWithStraightLeftEdge() {
        let rects = self.lineRects(widths: [200.0, 200.0, 120.0], gap: self.lineGap)
        // Just inside the shape's left edge (10 - inset), level with the gap between lines 1 and 2, and 2 and 3: a
        // per-line pill is rounded away there.
        for i in 0 ..< 2 {
            let gapMidY = rects[i].maxY + self.lineGap * 0.5
            XCTAssertEqual(self.alpha(at: CGPoint(x: 9.0, y: gapMidY), rects: rects), 255, "left edge at gap \(i)")
        }
        // The right edge of the two full-width lines is straight too.
        XCTAssertEqual(self.alpha(at: CGPoint(x: 211.0, y: rects[0].maxY + self.lineGap * 0.5), rects: rects), 255)
    }

    func testOuterCornersStayRounded() {
        let rects = self.lineRects(widths: [200.0, 200.0, 120.0], gap: self.lineGap)
        let shapeTopLeft = CGPoint(x: 10.0 - self.inset, y: -self.inset)
        XCTAssertEqual(self.alpha(at: CGPoint(x: shapeTopLeft.x + 0.3, y: shapeTopLeft.y + 0.3), rects: rects), 0)
        let shapeBottomLeft = CGPoint(x: 10.0 - self.inset, y: rects[2].maxY + self.inset)
        XCTAssertEqual(self.alpha(at: CGPoint(x: shapeBottomLeft.x + 0.3, y: shapeBottomLeft.y - 0.3), rects: rects), 0)
    }

    func testLinesFurtherApartThanInsetStaySeparate() {
        let gap: CGFloat = 10.0
        let rects = self.lineRects(widths: [200.0, 200.0], gap: gap)
        XCTAssertEqual(self.alpha(at: CGPoint(x: 100.0, y: rects[0].maxY + gap * 0.5), rects: rects), 0)
    }

    func testLinesThatTouchOnceInsetFormOneShapeWithAlignedEdges() {
        // The largest gap that joins: the inset rects touch, and the snap loop still aligns near-equal edges.
        let gap = self.inset * 2.0
        let rects = self.lineRects(widths: [200.0, 199.0], gap: gap)
        XCTAssertEqual(self.alpha(at: CGPoint(x: 9.0, y: rects[0].maxY + gap * 0.5), rects: rects), 255)
        XCTAssertEqual(self.alpha(at: CGPoint(x: 211.5, y: rects[1].midY), rects: rects), 255)
    }

    func testLinesTheInsetDoesNotCloseStaySeparate() {
        // Only rects that overlap or touch once inset join: the snap loop cannot align the edges of rects still apart.
        let gap = self.inset * 2.0 + 0.9
        let rects = self.lineRects(widths: [200.0, 200.0], gap: gap)
        // Joined, the remaining gap would be filled solid; apart, it is not (the gap is under a pixel at scale 1, so it
        // shows only as antialiasing there).
        let rowAlphas = stride(from: rects[0].maxY + self.inset, through: rects[1].minY - self.inset, by: 0.1).map { y in
            self.alpha(at: CGPoint(x: 100.0, y: y), rects: rects)
        }
        XCTAssertLessThan(rowAlphas.min() ?? 255, 255)
    }

    func testLinkWrappingToTheNextLineStaysSeparate() {
        // The end of one line and the start of the next do not overlap horizontally: no bridge between them.
        let rects = [
            CGRect(x: 150.0, y: 0.0, width: 50.0, height: self.lineHeight),
            CGRect(x: 0.0, y: self.lineHeight + self.lineGap, width: 50.0, height: self.lineHeight)
        ]
        XCTAssertEqual(self.alpha(at: CGPoint(x: 100.0, y: self.lineHeight + self.lineGap * 0.5), rects: rects), 0)
        XCTAssertEqual(self.alpha(at: CGPoint(x: 100.0, y: self.lineHeight * 0.5), rects: rects), 0)
    }

    func testDisjointRectsOnOneLineStaySeparate() {
        let rects = [
            CGRect(x: 0.0, y: 0.0, width: 50.0, height: self.lineHeight),
            CGRect(x: 60.0, y: 0.0, width: 50.0, height: self.lineHeight)
        ]
        XCTAssertEqual(self.alpha(at: CGPoint(x: 55.0, y: self.lineHeight * 0.5), rects: rects), 0)
        XCTAssertEqual(self.alpha(at: CGPoint(x: 25.0, y: self.lineHeight * 0.5), rects: rects), 255)
        XCTAssertEqual(self.alpha(at: CGPoint(x: 85.0, y: self.lineHeight * 0.5), rects: rects), 255)
    }
}

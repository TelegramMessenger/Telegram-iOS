import XCTest
import CoreGraphics
@testable import StoryCaptionsModel

private func alphaAt(_ image: CGImage, x: Int, y: Int) -> UInt8 {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    // Row 0 of a bitmap context's memory is the image's top row.
    return data[(y * image.width + x) * 4 + 3]
}

final class CaptionsCanvasTests: XCTestCase {
    func testCanvasAddsMarginOnEverySide() {
        let style = CaptionsStyle(animation: .phrases, alignment: .center, background: .filled, fontName: nil, fontSize: 40, color: CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1))
        let margin = CaptionsCanvas.margin(style: style)
        XCTAssertEqual(margin, 18)
        XCTAssertEqual(CaptionsCanvas.size(boxSize: CGSize(width: 100, height: 50), style: style), CGSize(width: 136, height: 86))
    }

    func testPillAtBoxEdgeIsNotClipped() {
        let style = CaptionsStyle(animation: .phrases, alignment: .left, background: .filled, fontName: nil, fontSize: 40, color: CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1))
        let measurer = CoreTextCaptionsMeasurer()
        let layout = CaptionsLayout(words: [CaptionWord(text: "Hello", start: 0, end: 1)], style: style, width: 300, measurer: measurer)
        let state = layout.state(at: 0.5, trimRange: nil)
        XCTAssertFalse(state.isEmpty)
        XCTAssertEqual(state.runs[0].frame.minX, 0)

        let image = CaptionsCanvas.image(state, style: style, boxSize: layout.boxSize, scale: 1.0)!
        let canvas = CaptionsCanvas.size(boxSize: layout.boxSize, style: style)
        XCTAssertEqual(image.width, Int(canvas.width.rounded(.up)))
        XCTAssertEqual(image.height, Int(canvas.height.rounded(.up)))
        // The pill's padding lies left of the box (x < margin): ink there, nothing at the canvas' very edge.
        let margin = Int(CaptionsCanvas.margin(style: style))
        let midY = Int(canvas.height / 2)
        XCTAssertGreaterThan(alphaAt(image, x: margin - 4, y: midY), 200)
        XCTAssertEqual(alphaAt(image, x: 0, y: midY), 0)
    }

    func testOffsetMovesEveryRect() {
        let run = CaptionsFrameState.Run(text: "a", frame: CGRect(x: 1, y: 2, width: 3, height: 4), face: .heavy, fontSize: 10, alpha: 0.5)
        let state = CaptionsFrameState(runs: [run], cursor: CGRect(x: 0, y: 0, width: 2, height: 4), backgroundRects: [CGRect(x: 1, y: 2, width: 3, height: 4)], backgroundAlphas: [0.5])
        let moved = state.offsetBy(dx: 10, dy: 20)
        XCTAssertEqual(moved.runs[0].frame, CGRect(x: 11, y: 22, width: 3, height: 4))
        XCTAssertEqual(moved.cursor, CGRect(x: 10, y: 20, width: 2, height: 4))
        XCTAssertEqual(moved.backgroundRects, [CGRect(x: 11, y: 22, width: 3, height: 4)])
        XCTAssertEqual(moved.backgroundAlphas, [0.5])
        XCTAssertEqual(moved.runs[0].alpha, 0.5)
    }
}

final class CaptionsCanvasPixelCapTests: XCTestCase {
    func testPixelScaleKeepsBitmapUnderCap() {
        let style = CaptionsStyle(animation: .words, alignment: .center, background: .filled, fontName: nil, fontSize: 200, color: CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1))
        let box = CGSize(width: 1080, height: 1800)
        let canvas = CaptionsCanvas.size(boxSize: box, style: style)
        let scale = CaptionsCanvas.pixelScale(4.0, boxSize: box, style: style)
        XCTAssertLessThan(scale, 4.0)
        XCTAssertLessThanOrEqual((canvas.width * scale).rounded(.up) * (canvas.height * scale).rounded(.up), CaptionsCanvas.maxPixelCount)

        let measurer = CoreTextCaptionsMeasurer()
        let layout = CaptionsLayout(words: [CaptionWord(text: "Hello", start: 0, end: 1)], style: style, width: box.width, measurer: measurer)
        let state = layout.state(at: 0.5, trimRange: nil)
        let image = CaptionsCanvas.image(state, style: style, boxSize: CGSize(width: box.width, height: box.height), scale: 4.0)!
        XCTAssertLessThanOrEqual(CGFloat(image.width * image.height), CaptionsCanvas.maxPixelCount)
    }

    func testSmallCanvasKeepsRequestedScale() {
        let style = CaptionsStyle(animation: .phrases, alignment: .center, background: .filled, fontName: nil, fontSize: 40, color: CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1))
        XCTAssertEqual(CaptionsCanvas.pixelScale(3.0, boxSize: CGSize(width: 300, height: 100), style: style), 3.0)
    }
}

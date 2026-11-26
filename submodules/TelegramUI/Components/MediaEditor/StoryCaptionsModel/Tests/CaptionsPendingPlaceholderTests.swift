import XCTest
import CoreGraphics
@testable import StoryCaptionsModel

private let white = CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1)

private func style(_ animation: CaptionsAnimation = .phrases, background: CaptionsBackground = .regular, fontName: String? = nil, fontSize: CGFloat = 20) -> CaptionsStyle {
    return CaptionsStyle(animation: animation, alignment: .center, background: background, fontName: fontName, fontSize: fontSize, color: white)
}

final class CaptionsPendingPlaceholderTests: XCTestCase {
    func testOneRunInTheSystemBoldFaceFillingTheBox() {
        let measurer = FakeMeasurer()
        let result = captionsPendingPlaceholderState(text: "...", style: style(fontName: "Georgia", fontSize: 30), measurer: measurer)
        XCTAssertEqual(result.state.runs.count, 1)
        let run = result.state.runs[0]
        XCTAssertEqual(run.text, "...")
        XCTAssertEqual(run.face, .system(bold: true))
        XCTAssertEqual(run.fontSize, 30)
        XCTAssertEqual(run.alpha, 1.0)
        let size = CGSize(width: measurer.width(of: "...", face: .system(bold: true), fontSize: 30), height: measurer.lineHeight(face: .system(bold: true), fontSize: 30))
        XCTAssertEqual(run.frame, CGRect(origin: .zero, size: size))
        XCTAssertEqual(result.boxSize, size)
        XCTAssertNil(result.state.highlight)
        XCTAssertNil(result.state.cursor)
    }

    func testSameFaceForEveryAnimation() {
        for animation in CaptionsAnimation.allCases {
            let result = captionsPendingPlaceholderState(text: "...", style: style(animation), measurer: FakeMeasurer())
            XCTAssertEqual(result.state.runs.first?.face, .system(bold: true), "\(animation)")
            XCTAssertEqual(result.state.runs.first?.text, "...", "\(animation)")
            XCTAssertNil(result.state.highlight, "\(animation)")
        }
    }

    func testPillBackgroundsCoverTheRun() {
        for background in [CaptionsBackground.filled, .semi] {
            let result = captionsPendingPlaceholderState(text: "...", style: style(background: background), measurer: FakeMeasurer())
            XCTAssertEqual(result.state.backgroundRects, [result.state.runs[0].frame], "\(background)")
            XCTAssertEqual(result.state.backgroundAlphas, [1.0], "\(background)")
        }
        for background in [CaptionsBackground.regular, .stroke] {
            let result = captionsPendingPlaceholderState(text: "...", style: style(background: background), measurer: FakeMeasurer())
            XCTAssertEqual(result.state.backgroundRects, [], "\(background)")
        }
    }

    func testDrawsThroughTheCanvas() {
        let captionsStyle = style(background: .filled, fontSize: 24)
        let result = captionsPendingPlaceholderState(text: "...", style: captionsStyle, measurer: CoreTextCaptionsMeasurer())
        let image = CaptionsCanvas.image(result.state, style: captionsStyle, boxSize: result.boxSize, scale: 1.0)
        XCTAssertNotNil(image)
        let canvas = CaptionsCanvas.size(boxSize: result.boxSize, style: captionsStyle)
        XCTAssertEqual(image?.width, Int(canvas.width.rounded(.up)))
        XCTAssertEqual(image?.height, Int(canvas.height.rounded(.up)))
    }
}

import Foundation
import CoreGraphics
import XCTest
@testable import StoryCaptionsModel

final class CaptionsPayloadTests: XCTestCase {
    private func roundTrip(_ payload: CaptionsPayload) throws -> CaptionsPayload {
        let data = try JSONEncoder().encode(payload)
        return try JSONDecoder().decode(CaptionsPayload.self, from: data)
    }

    func testPayloadRoundTrip() throws {
        let animations: [CaptionsAnimation] = [.words, .typewriter, .phrases, .highlight]
        let alignments: [CaptionsAlignment] = [.left, .center, .right]
        let backgrounds: [CaptionsBackground] = [.regular, .filled, .semi, .stroke]
        let words = [
            CaptionWord(text: "سلام", start: 0.25, end: 0.75),
            CaptionWord(text: "دنیا!", start: 0.8, end: 1.4),
            CaptionWord(text: "Hello", start: 2.0, end: 2.5)
        ]
        for (index, animation) in animations.enumerated() {
            for alignment in alignments {
                for background in backgrounds {
                    let payload = CaptionsPayload(
                        words: words,
                        language: "fa",
                        animation: animation,
                        alignment: alignment,
                        background: background,
                        fontName: index % 2 == 0 ? nil : "Georgia",
                        fontSize: 0.375
                    )
                    XCTAssertEqual(try self.roundTrip(payload), payload)
                }
            }
        }
    }

    func testPayloadDecodesWithoutOptionalFont() throws {
        let json = """
        {"words":[{"text":"hi","start":1,"end":1.5}],"language":"en","animation":2,"alignment":1,"background":0,"fontSize":0.5}
        """
        let payload = try JSONDecoder().decode(CaptionsPayload.self, from: Data(json.utf8))
        XCTAssertNil(payload.fontName)
        XCTAssertEqual(payload.animation, .phrases)
        XCTAssertEqual(payload.alignment, .center)
        XCTAssertEqual(payload.background, .regular)
        XCTAssertEqual(payload.words, [CaptionWord(text: "hi", start: 1, end: 1.5)])
        XCTAssertEqual(payload.fontSize, 0.5)
    }
}

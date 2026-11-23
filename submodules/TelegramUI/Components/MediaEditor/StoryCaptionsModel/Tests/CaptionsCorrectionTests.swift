import Foundation
import XCTest
@testable import StoryCaptionsModel

final class CaptionsCorrectionTests: XCTestCase {
    private let source = words([("one", 0.5, 0.9), ("two", 1.0, 1.4), ("three", 1.5, 2.0)])

    func testCorrectionKeepsTimings() {
        let result = captionsApplyingCorrection(self.source, at: 1, text: "too")
        XCTAssertEqual(result, words([("one", 0.5, 0.9), ("too", 1.0, 1.4), ("three", 1.5, 2.0)]))
    }

    func testEmptyCorrectionRemovesWord() {
        XCTAssertEqual(captionsApplyingCorrection(self.source, at: 1, text: ""), words([("one", 0.5, 0.9), ("three", 1.5, 2.0)]))
        XCTAssertEqual(captionsApplyingCorrection(self.source, at: 0, text: " \n\t "), words([("two", 1.0, 1.4), ("three", 1.5, 2.0)]))
    }

    func testCorrectionTrimsWhitespace() {
        let result = captionsApplyingCorrection(self.source, at: 2, text: "  three!\n")
        XCTAssertEqual(result, words([("one", 0.5, 0.9), ("two", 1.0, 1.4), ("three!", 1.5, 2.0)]))
    }

    func testMultiWordCorrectionStaysOneUnit() {
        let result = captionsApplyingCorrection(self.source, at: 1, text: "Нью Йорк")
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[1], CaptionWord(text: "Нью Йорк", start: 1.0, end: 1.4))
    }

    func testOutOfRangeIndexChangesNothing() {
        XCTAssertEqual(captionsApplyingCorrection(self.source, at: 3, text: "x"), self.source)
        XCTAssertEqual(captionsApplyingCorrection(self.source, at: -1, text: "x"), self.source)
    }
}

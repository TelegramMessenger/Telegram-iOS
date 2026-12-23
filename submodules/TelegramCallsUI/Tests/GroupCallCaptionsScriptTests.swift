#if DEBUG
import Foundation
import XCTest
@testable import TelegramCallsUI

final class GroupCallCaptionsScriptTests: XCTestCase {
    func testWordsTypeInAsTheVolatileTail() {
        var script = GroupCallCaptionsScript(sentences: ["One two three.", "Four five."])
        XCTAssertEqual(script.step(), [CaptionParagraph(settled: "", volatile: "One")])
        XCTAssertEqual(script.step(), [CaptionParagraph(settled: "", volatile: "One two")])
    }

    func testASentencesLastWordSettlesIt() {
        var script = GroupCallCaptionsScript(sentences: ["One two three.", "Four five."])
        let _ = script.step()
        let _ = script.step()
        XCTAssertEqual(script.step(), [CaptionParagraph(settled: "One two three.", volatile: "")])
        XCTAssertEqual(script.step(), [CaptionParagraph(settled: "One two three.", volatile: "Four")])
    }

    func testEverySecondSentenceEndsAParagraph() {
        var script = GroupCallCaptionsScript(sentences: ["A b.", "C d.", "E f."])
        for _ in 0 ..< 4 {
            let _ = script.step()
        }
        XCTAssertEqual(script.paragraphs, [CaptionParagraph(settled: "A b. C d.", volatile: "")])
        XCTAssertEqual(script.step(), [
            CaptionParagraph(settled: "A b. C d.", volatile: ""),
            CaptionParagraph(settled: "", volatile: "E")
        ])
    }

    func testLoopsAndKeepsTheLastFourParagraphs() {
        var script = GroupCallCaptionsScript(sentences: ["A.", "B.", "C."])
        for _ in 0 ..< 20 {
            let _ = script.step()
        }
        XCTAssertEqual(script.paragraphs, [
            CaptionParagraph(settled: "A. B.", volatile: ""),
            CaptionParagraph(settled: "C. A.", volatile: ""),
            CaptionParagraph(settled: "B. C.", volatile: ""),
            CaptionParagraph(settled: "A. B.", volatile: "")
        ])
    }

    func testTheScriptFollowsTheLanguageAndFallsBackToEnglish() {
        var russian = GroupCallCaptionsScript(language: "ru-RU")
        XCTAssertEqual(russian.step(), [CaptionParagraph(settled: "", volatile: "Всем")])
        var polish = GroupCallCaptionsScript(language: "pl")
        XCTAssertEqual(polish.step(), [CaptionParagraph(settled: "", volatile: "Good")])
    }

    func testTheScriptedCaptionsAreAskedForByTheirEnvironmentVariable() {
        XCTAssertTrue(GroupCallCaptionsController.isScriptedRequested(environment: ["TG_GROUP_CALL_CAPTIONS_SCRIPTED": "1"]))
        XCTAssertFalse(GroupCallCaptionsController.isScriptedRequested(environment: [:]))
        XCTAssertFalse(GroupCallCaptionsController.isScriptedRequested(environment: ["TG_GROUP_CALL_CAPTIONS_SCRIPTED": "0"]))
        XCTAssertFalse(GroupCallCaptionsController.isScriptedRequested(environment: ["TG_GROUP_CALL_CAPTIONS_SCRIPTED": ""]))
    }

    func testNoSentencesGiveNoText() {
        var script = GroupCallCaptionsScript(sentences: [])
        XCTAssertEqual(script.step(), [])
    }
}
#endif

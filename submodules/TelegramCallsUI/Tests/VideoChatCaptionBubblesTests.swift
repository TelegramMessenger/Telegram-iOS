import Foundation
import XCTest
import SwiftSignalKit
import TelegramCore
import ChatInputDictationEngine
@testable import TelegramCallsUI

/// A caption bubble's text (spec 2026-12-07): the settled words, then the unsure tail dimmed; and the scripted driver
/// speaking as several of the call's participants.
final class VideoChatCaptionBubblesTests: XCTestCase {
    func testABubbleJoinsSettledAndVolatileWithTheTailDimmed() {
        let content = VideoChatCaptionBubblesComponent.bubbleText(settled: "How are", volatile: "you doing")
        XCTAssertEqual(content.text, "How are you doing")
        XCTAssertEqual(content.dimmedLength, ("you doing" as NSString).length)
    }

    func testAVolatileThatStartsWithASpaceGetsNoSecondSpace() {
        let content = VideoChatCaptionBubblesComponent.bubbleText(settled: "How are", volatile: " you")
        XCTAssertEqual(content.text, "How are you")
        XCTAssertEqual(content.dimmedLength, (" you" as NSString).length)
    }

    func testSettledTextAloneIsNotDimmed() {
        let content = VideoChatCaptionBubblesComponent.bubbleText(settled: "Hello there.", volatile: "")
        XCTAssertEqual(content.text, "Hello there.")
        XCTAssertEqual(content.dimmedLength, 0)
    }

    func testAVolatileOnlyBubbleIsDimmedWhole() {
        let content = VideoChatCaptionBubblesComponent.bubbleText(settled: "", volatile: "Typing")
        XCTAssertEqual(content.text, "Typing")
        XCTAssertEqual(content.dimmedLength, ("Typing" as NSString).length)
    }

    /// The dimmed tail is counted in UTF-16, as the attributed string's ranges are.
    func testTheDimmedLengthCountsUTF16() {
        let content = VideoChatCaptionBubblesComponent.bubbleText(settled: "Смотри", volatile: "👍 да")
        XCTAssertEqual(content.text, "Смотри 👍 да")
        XCTAssertEqual(content.dimmedLength, ("👍 да" as NSString).length)
    }

    /// Bubbles stack up from the stack's bottom (which the screen keeps in place) with the spacing between them: each
    /// one's bottom edge measured from there, the newest at 0, so a bubble that grows or arrives moves only the ones
    /// above it. The stack is as tall as its bubbles.
    func testBubblesStackUpFromTheStackBottom() {
        let layout = VideoChatCaptionBubblesComponent.stack(heights: [36.0, 54.0, 36.0])
        let spacing: CGFloat = VideoChatCaptionBubblesComponent.spacing
        let middle: CGFloat = -(36.0 + spacing)
        let top: CGFloat = middle - (54.0 + spacing)
        XCTAssertEqual(layout.bottoms, [top, middle, 0.0])
        let height: CGFloat = 36.0 + 54.0 + 36.0 + spacing * 2.0
        XCTAssertEqual(layout.height, height)
        XCTAssertEqual(VideoChatCaptionBubblesComponent.stack(heights: []).height, 0.0)
        XCTAssertEqual(VideoChatCaptionBubblesComponent.stack(heights: [40.0]).bottoms, [0.0])
    }

    /// The scripted driver (debug builds) speaks as the call's first participants, by turns.
    func testTheScriptedDriverSpeaksAsTwoParticipants() {
        let peerA = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        let peerB = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))
        var session: GroupCallCaptionsScriptedSession?
        let environment = GroupCallCaptionsController.Environment(start: { update, _ in
            let value = GroupCallCaptionsScriptedSession(update: update, now: { 0.0 })
            session = value
            return value
        }, speaker: { key in
            switch key {
            case 1:
                return peerA
            case 2:
                return peerB
            default:
                return nil
            }
        }, now: { 0.0 }, after: { _, _ in }, persist: { _ in }, log: { _ in })
        let controller = GroupCallCaptionsController(environment: environment, isEnabled: true, stateUpdated: {})
        controller.setIsScreenVisible(true)
        controller.setIsAppActive(true)
        guard let session else {
            XCTFail("no session")
            return
        }
        session.stop()
        let firstWords = GroupCallCaptionsScript.sentences[0].text.split(separator: " ").count
        for _ in 0 ..< firstWords + 1 {
            session.step()
        }
        guard case let .bubbles(bubbles) = controller.displayState else {
            XCTFail("no bubbles")
            return
        }
        XCTAssertEqual(bubbles.map(\.peerId), [peerA, peerB])
        XCTAssertTrue(bubbles[0].isFinished)
        XCTAssertEqual(bubbles[0].settled, GroupCallCaptionsScript.sentences[0].text)
    }
}

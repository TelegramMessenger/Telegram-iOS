import Foundation
import XCTest
import SwiftSignalKit
import TelegramCore
import ChatInputDictationEngine
@testable import TelegramCallsUI

private final class FakeSession: GroupCallCaptionsSessionHandle {
    let update: ([CallCaption]) -> Void
    let status: (CallCaptionsEngine.Status) -> Void
    var startCount = 0
    var stopCount = 0

    init(update: @escaping ([CallCaption]) -> Void, status: @escaping (CallCaptionsEngine.Status) -> Void) {
        self.update = update
        self.status = status
    }

    func start() {
        self.startCount += 1
    }

    func stop() {
        self.stopCount += 1
    }
}

/// Live captions in a group call (spec 2026-12-07): bubbles per speaker, at most 3, a finished one gone 5 s after its
/// last update; a session only while captions are on, the screen visible and the app active.
final class GroupCallCaptionsControllerTests: XCTestCase {
    private var now: Double = 0.0
    private var scheduled: [(at: Double, f: () -> Void)] = []
    private var sessions: [FakeSession] = []
    private var persisted: [Bool] = []
    private let peerA = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    private let peerB = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))

    private func makeController(isEnabled: Bool = true) -> GroupCallCaptionsController {
        let peerA = self.peerA
        let peerB = self.peerB
        let environment = GroupCallCaptionsController.Environment(start: { [unowned self] update, status in
            let session = FakeSession(update: update, status: status)
            self.sessions.append(session)
            return session
        }, speaker: { key in
            switch key {
            case 0:
                return peerA
            case 1234:
                return peerB
            default:
                return nil
            }
        }, now: { [unowned self] in
            return self.now
        }, after: { [unowned self] delay, f in
            self.scheduled.append((self.now + delay, f))
        }, persist: { [unowned self] value in
            self.persisted.append(value)
        }, log: { _ in })
        let controller = GroupCallCaptionsController(environment: environment, isEnabled: isEnabled, stateUpdated: {})
        controller.setIsScreenVisible(true)
        return controller
    }

    private func advance(to time: Double) {
        self.now = time
        let due = self.scheduled.filter { $0.at <= time }
        self.scheduled.removeAll(where: { $0.at <= time })
        for entry in due {
            entry.f()
        }
    }

    private func caption(_ id: Int64, key: UInt32, text: String, finished: Bool = false, at time: Double? = nil) -> CallCaption {
        return CallCaption(id: id, key: key, finalized: text, volatile: "", isFinished: finished, language: "en", lastUpdate: time ?? self.now)
    }

    private func bubbles(_ controller: GroupCallCaptionsController) -> [CaptionBubble] {
        if case let .bubbles(bubbles) = controller.displayState {
            return bubbles
        }
        return []
    }

    func testCaptionsBecomeBubblesOfTheirSpeakers() {
        let controller = self.makeController()
        XCTAssertEqual(self.sessions.count, 1)
        self.sessions[0].update([self.caption(1, key: 0, text: "hi"), self.caption(2, key: 1234, text: "hello")])
        XCTAssertEqual(self.bubbles(controller).map(\.peerId), [self.peerA, self.peerB])
        XCTAssertEqual(self.bubbles(controller).map(\.settled), ["hi", "hello"])
    }

    func testACaptionWithoutASpeakerShowsNothing() {
        let controller = self.makeController()
        self.sessions[0].update([self.caption(1, key: 99, text: "who")])
        XCTAssertTrue(self.bubbles(controller).isEmpty)
    }

    func testTheNewestThreeShow() {
        let controller = self.makeController()
        self.sessions[0].update((1 ... 5).map { self.caption(Int64($0), key: 0, text: "s\($0)") })
        XCTAssertEqual(self.bubbles(controller).map(\.id), [3, 4, 5])
    }

    func testAFinishedCaptionLeavesFiveSecondsAfterItsLastUpdate() {
        let controller = self.makeController()
        self.sessions[0].update([self.caption(1, key: 0, text: "done", finished: true, at: 0.0)])
        self.advance(to: 4.9)
        XCTAssertEqual(self.bubbles(controller).count, 1)
        self.advance(to: 5.0)
        XCTAssertTrue(self.bubbles(controller).isEmpty)
    }

    func testASessionRunsOnlyWhileOnVisibleAndActive() {
        let controller = self.makeController(isEnabled: false)
        XCTAssertEqual(self.sessions.count, 0)
        controller.setEnabled(true)
        XCTAssertEqual(self.sessions.count, 1)
        XCTAssertEqual(self.persisted, [true])
        controller.setIsAppActive(false)
        XCTAssertEqual(self.sessions[0].stopCount, 1)
        XCTAssertEqual(controller.displayState, .hidden)
        controller.setIsAppActive(true)
        XCTAssertEqual(self.sessions.count, 2)
        controller.setEnabled(false)
        XCTAssertEqual(self.sessions[1].stopCount, 1)
        XCTAssertEqual(controller.displayState, .hidden)
    }

    func testADownloadShowsUntilTheFirstCaption() {
        let controller = self.makeController()
        self.sessions[0].status(.downloading(percent: 40))
        XCTAssertEqual(controller.displayState, .status(.downloading(percent: 40)))
        self.sessions[0].update([self.caption(1, key: 0, text: "hi")])
        XCTAssertEqual(self.bubbles(controller).count, 1)
    }
}

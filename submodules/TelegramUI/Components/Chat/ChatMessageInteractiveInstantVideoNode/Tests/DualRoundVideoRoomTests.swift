import XCTest
import TelegramCore
import DualRoundVideoModel
@testable import ChatMessageInteractiveInstantVideoNode

/// The chat keeps room above and below a dual message's circle for the shapes it is drawn in, so they don't draw over
/// the messages around it.
final class DualRoundVideoRoomTests: XCTestCase {
    private func message(inputs: [DualRoundVideoTimedInput]?) -> EngineMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        var attributes: [EngineMessage.Attribute] = []
        if let inputs {
            let metadata = DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: inputs, reactions: [], flips: [])
            attributes.append(DerivedDataMessageAttribute(data: [DualRoundVideoMetadata.derivedDataKey: EngineCodableEntry(data: metadata.encodedData())]))
        }
        return EngineMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private let hexagon = [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.hexagon, animated: true))]

    func testAHexagonGetsItsReachAboveAndBelowTheCircle() {
        let reach = DualRoundVideoShape.hexagon.profile.verticalReach
        for diameter in [CGFloat(240.0), 212.0, 400.0] {
            let room = dualRoundVideoRoom(message: self.message(inputs: self.hexagon), diameter: diameter, isPlaybackEnabled: true)
            // In whole points, never less than the shape takes.
            XCTAssertEqual(room.top, ceil((reach.up - 1.0) * diameter / 2.0), "\(diameter)")
            XCTAssertEqual(room.bottom, ceil((reach.down - 1.0) * diameter / 2.0), "\(diameter)")
        }
        // A 240 pt circle's hexagon stands 6.3 pt past its square at both ends.
        XCTAssertEqual(dualRoundVideoRoom(message: self.message(inputs: self.hexagon), diameter: 240.0, isPlaybackEnabled: true).top, 7.0)
    }

    func testNoRoomForAPlainRoundVideoOrACircle() {
        for message in [self.message(inputs: nil), self.message(inputs: []), self.message(inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.circle, animated: true))])] {
            let room = dualRoundVideoRoom(message: message, diameter: 240.0, isPlaybackEnabled: true)
            XCTAssertEqual(room.top, 0.0)
            XCTAssertEqual(room.bottom, 0.0)
        }
    }

    func testNoRoomUnderThePlaybackKillswitch() {
        // The message plays plain, in its circle.
        let room = dualRoundVideoRoom(message: self.message(inputs: self.hexagon), diameter: 240.0, isPlaybackEnabled: false)
        XCTAssertEqual(room.top, 0.0)
        XCTAssertEqual(room.bottom, 0.0)
    }
}

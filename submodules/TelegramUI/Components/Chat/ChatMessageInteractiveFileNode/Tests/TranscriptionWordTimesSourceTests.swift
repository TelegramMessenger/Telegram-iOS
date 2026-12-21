import Foundation
import XCTest
import TelegramCore
import ChatInputDictation
import ChatInputDictationEngine
@testable import ChatMessageLocalTranscription

/// Where the words highlighted during playback get their times: the server's positions for a transcription it made, the
/// device's stored ones for its own.
final class TranscriptionWordTimesSourceTests: XCTestCase {
    private let text = "Hello there"
    private let deviceTimings = TranscriptionWordTimings(words: [TinyASRWord(text: "Hello", start: 0.0, end: 0.4), TinyASRWord(text: "there", start: 0.5, end: 0.9)])

    /// A transcription the server made has its own id; the device's has none (0).
    private func message(transcriptionId: Int64, timestamps: [AudioTranscriptionMessageAttribute.Timestamp] = [], derivedData: [String: EngineCodableEntry?] = [:]) -> EngineMessage {
        var attributes: [EngineMessage.Attribute] = [AudioTranscriptionMessageAttribute(id: transcriptionId, text: self.text, isPending: false, didRate: false, error: nil, timestamps: timestamps)]
        if !derivedData.isEmpty {
            attributes.append(DerivedDataMessageAttribute(data: derivedData.compactMapValues { $0 }))
        }
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        return EngineMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private let timestamps = [(0, 100), (5, 400), (5, 600), (11, 900)].map { AudioTranscriptionMessageAttribute.Timestamp(offset: $0.0, milliseconds: $0.1) }

    func testAServersTranscriptionTakesItsPositions() {
        let timings = LocalMessageTranscription.wordTimings(self.message(transcriptionId: 77, timestamps: self.timestamps))
        XCTAssertEqual(timings?.words, ["Hello", "there"])
        XCTAssertEqual(timings?.startMilliseconds, [100, 600])
        XCTAssertEqual(timings?.endMilliseconds, [400, 900])
    }

    func testAServersTranscriptionWithoutPositionsHasNone() {
        XCTAssertNil(LocalMessageTranscription.wordTimings(self.message(transcriptionId: 77)))
    }

    func testTheDevicesTranscriptionTakesItsStoredTimes() {
        let message = self.message(transcriptionId: 0, derivedData: [
            LocalMessageTranscription.markKey: EngineCodableEntry(LocalTranscriptionMark()),
            LocalMessageTranscription.wordTimingsKey: EngineCodableEntry(self.deviceTimings)
        ])
        XCTAssertTrue(LocalMessageTranscription.isMadeOnDevice(message))
        XCTAssertEqual(LocalMessageTranscription.wordTimings(message), self.deviceTimings)
    }

    /// Builds until 2026-12-15 couldn't clear the device's last mark, so it is still stored beside transcriptions the
    /// server made since: those are the server's.
    func testADevicesLeftoverMarkDoesntClaimTheServersTranscription() {
        let message = self.message(transcriptionId: 77, timestamps: self.timestamps, derivedData: [
            LocalMessageTranscription.markKey: EngineCodableEntry(LocalTranscriptionMark()),
            LocalMessageTranscription.wordTimingsKey: EngineCodableEntry(self.deviceTimings)
        ])
        XCTAssertFalse(LocalMessageTranscription.isMadeOnDevice(message))
        XCTAssertEqual(LocalMessageTranscription.wordTimings(message)?.startMilliseconds, [100, 600])
    }
}

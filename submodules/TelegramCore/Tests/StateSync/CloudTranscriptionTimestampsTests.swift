import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A server transcription's word positions (layer 239's `transcriptionTimestamp`: where in the text a word starts and
/// when it is said), from the request's reply and from the update that finishes a pending one, kept with the text.
/// Playback highlights the spoken word by them.
final class CloudTranscriptionTimestampsTests: StateSyncTestCase {
    private typealias Timestamp = AudioTranscriptionMessageAttribute.Timestamp

    private let transcribeAudio = "messages.transcribeAudio"
    private let timestamps = [Timestamp(offset: 0, milliseconds: 120), Timestamp(offset: 6, milliseconds: 480)]

    private func apiTimestamps(_ timestamps: [Timestamp]) -> [Api.TranscriptionTimestamp] {
        return timestamps.map { .transcriptionTimestamp(.init(offset: $0.offset, timeMs: $0.milliseconds)) }
    }

    private func reply(text: String, isPending: Bool = false, timestamps: [Timestamp]?) -> Api.messages.TranscribedAudio {
        var flags: Int32 = 0
        if isPending {
            flags |= 1 << 0
        }
        if timestamps != nil {
            flags |= 1 << 2
        }
        return .transcribedAudio(.init(flags: flags, transcriptionId: 77, text: text, trialRemainsNum: nil, trialRemainsUntilDate: nil, timestamps: timestamps.flatMap(self.apiTimestamps)))
    }

    private func update(text: String, isPending: Bool = false, timestamps: [Timestamp]?) -> Api.Update {
        var flags: Int32 = 0
        if isPending {
            flags |= 1 << 0
        }
        if timestamps != nil {
            flags |= 1 << 1
        }
        return .updateTranscribedAudio(.init(flags: flags, peer: StateSyncApi.peerUser(200), msgId: 7, transcriptionId: 77, text: text, timestamps: timestamps.flatMap(self.apiTimestamps)))
    }

    private func storeVoiceMessage() -> MessageId {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 7, timestamp: self.baseDate, authorId: user, text: "")
        return self.messageId(user, 7)
    }

    private func transcribe(_ id: MessageId, _ reply: Api.messages.TranscribedAudio) {
        self.server.on(self.transcribeAudio, .result(reply))
        let _ = self.fixture.wait(_internal_transcribeAudio(postbox: self.fixture.postbox, network: self.network, messageId: id))
    }

    private func transcription(_ id: MessageId) -> AudioTranscriptionMessageAttribute? {
        return self.fixture.message(id)?.attributes.compactMap({ $0 as? AudioTranscriptionMessageAttribute }).first
    }

    func testTheReplysPositionsAreStoredWithItsText() {
        let id = self.storeVoiceMessage()
        self.transcribe(id, self.reply(text: "Hello there", timestamps: self.timestamps))
        XCTAssertEqual(self.transcription(id)?.text, "Hello there")
        XCTAssertEqual(self.transcription(id)?.timestamps, self.timestamps)
    }

    func testAReplyWithoutPositionsStoresNone() {
        let id = self.storeVoiceMessage()
        self.transcribe(id, self.reply(text: "Hello there", timestamps: nil))
        XCTAssertEqual(self.transcription(id)?.text, "Hello there")
        XCTAssertEqual(self.transcription(id)?.timestamps, [])
    }

    /// The server answers a longer message as pending and sends its text in updates: each brings its own positions.
    func testAnUpdatesPositionsReplaceThePendingOnes() {
        let id = self.storeVoiceMessage()
        self.transcribe(id, self.reply(text: "Hel", isPending: true, timestamps: [Timestamp(offset: 0, milliseconds: 100)]))
        self.launchIdle()
        self.server.push(StateSyncApi.updateShort(self.update(text: "Hello there", timestamps: self.timestamps), date: self.baseDate + 1))
        self.fixture.eventually { self.transcription(id)?.isPending == false }
        XCTAssertEqual(self.transcription(id)?.text, "Hello there")
        XCTAssertEqual(self.transcription(id)?.timestamps, self.timestamps)
    }

    /// Positions count in their own text: another text without any must not keep them.
    func testAnUpdateWithoutPositionsDropsTheEarlierTexts() {
        let id = self.storeVoiceMessage()
        self.transcribe(id, self.reply(text: "Hello", isPending: true, timestamps: self.timestamps))
        self.launchIdle()
        self.server.push(StateSyncApi.updateShort(self.update(text: "Yellow hair", timestamps: nil), date: self.baseDate + 1))
        self.fixture.eventually { self.transcription(id)?.isPending == false }
        XCTAssertEqual(self.transcription(id)?.text, "Yellow hair")
        XCTAssertEqual(self.transcription(id)?.timestamps, [])
    }

    func testRatingATranscriptionKeepsItsPositions() {
        let rated = AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: false, error: nil, timestamps: self.timestamps).withDidRate()
        XCTAssertTrue(rated.didRate)
        XCTAssertEqual(rated.timestamps, self.timestamps)
    }

    func testAMergeTakesTheNewTextsPositions() {
        let previous = AudioTranscriptionMessageAttribute(id: 77, text: "Hello", isPending: true, didRate: true, error: nil, timestamps: [Timestamp(offset: 0, milliseconds: 1)])
        let merged = AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: false, error: nil, timestamps: self.timestamps).merge(withPrevious: previous)
        XCTAssertTrue(merged.didRate)
        XCTAssertEqual(merged.timestamps, self.timestamps)
    }

    /// The same text with other positions is another attribute: the bubble is laid out again.
    func testPositionsCountInEquality() {
        let with = AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: false, error: nil, timestamps: self.timestamps)
        let without = AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: false, error: nil)
        XCTAssertFalse(with == without)
        XCTAssertTrue(with == AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: false, error: nil, timestamps: self.timestamps))
    }

    // MARK: What the device kept of its own transcription

    private func storeDerived(_ id: MessageId, _ key: String, _ value: CodableEntry?) {
        let _ = self.fixture.wait(_internal_storeLocallyDerivedData(postbox: self.fixture.postbox, messageId: id, key: key, value: value))
    }

    private func derivedKeys(_ id: MessageId) -> Set<String> {
        return Set(self.fixture.message(id)?.derivedDataAttribute?.data.keys.map { $0 } ?? [])
    }

    /// The device's mark is cleared before the server is asked. An update without derived data keeps the stored one
    /// (`mergeMessageAttributes`), so the last key removed came back, and the server's text passed for the device's.
    func testClearingTheLastDerivedEntryStays() {
        let id = self.storeVoiceMessage()
        self.storeDerived(id, "mark", CodableEntry(data: Data([1])))
        self.storeDerived(id, "failure", CodableEntry(data: Data([2])))
        XCTAssertEqual(self.derivedKeys(id), ["mark", "failure"])
        self.storeDerived(id, "mark", nil)
        XCTAssertEqual(self.derivedKeys(id), ["failure"])
        self.storeDerived(id, "failure", nil)
        XCTAssertEqual(self.derivedKeys(id), [])
        // The server's answer after it doesn't bring them back either.
        self.transcribe(id, self.reply(text: "Hello there", timestamps: self.timestamps))
        XCTAssertEqual(self.derivedKeys(id), [])
        XCTAssertEqual(self.transcription(id)?.timestamps, self.timestamps)
    }

    // MARK: Stored form

    private func encoded(_ attribute: AudioTranscriptionMessageAttribute) -> Data {
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
        return encoder.makeData()
    }

    private func decoded(_ data: Data) -> AudioTranscriptionMessageAttribute {
        return AudioTranscriptionMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
    }

    func testPositionsSurviveTheDatabase() {
        let attribute = AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: false, error: nil, timestamps: self.timestamps)
        XCTAssertEqual(self.decoded(self.encoded(attribute)).timestamps, self.timestamps)
        XCTAssertTrue(self.decoded(self.encoded(attribute)) == attribute)
    }

    /// A transcription without positions is stored in the same bytes as before they existed.
    func testATranscriptionWithoutPositionsIsStoredAsBefore() {
        let before = PostboxEncoder()
        before.encodeInt64(77, forKey: "id")
        before.encodeString("Hello there", forKey: "text")
        before.encodeBool(false, forKey: "isPending")
        before.encodeBool(true, forKey: "didRate")
        before.encodeNil(forKey: "error")
        let attribute = AudioTranscriptionMessageAttribute(id: 77, text: "Hello there", isPending: false, didRate: true, error: nil)
        XCTAssertEqual(self.encoded(attribute), before.makeData())
        XCTAssertTrue(self.decoded(self.encoded(attribute)) == attribute)
    }
}

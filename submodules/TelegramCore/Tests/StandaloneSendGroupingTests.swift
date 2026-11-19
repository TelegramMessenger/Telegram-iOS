import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// `standaloneSendEnqueueMessages` (the share extension's send) honours `StandaloneSendEnqueueMessage.groupingKey`:
/// consecutive media messages with one key go out as one `messages.sendMultiMedia` (an album) of at most 10, and the
/// batches go out one after another, in the given order.
final class StandaloneSendBatchesTests: XCTestCase {
    func testConsecutiveEqualKeysFormOneBatch() {
        XCTAssertEqual(standaloneSendBatches(groupingKeys: [1, 1, 1]), [0 ..< 3])
    }

    func testUngroupedMessagesAreSentAlone() {
        XCTAssertEqual(standaloneSendBatches(groupingKeys: [nil, nil, nil]), [0 ..< 1, 1 ..< 2, 2 ..< 3])
        XCTAssertEqual(standaloneSendBatches(groupingKeys: []), [])
    }

    func testAKeyChangeOrAnUngroupedMessageEndsABatch() {
        XCTAssertEqual(standaloneSendBatches(groupingKeys: [nil, 7, 7, 8, nil, 9, 9]), [0 ..< 1, 1 ..< 3, 3 ..< 4, 4 ..< 5, 5 ..< 7])
    }

    func testARunLongerThanTheAlbumLimitIsSplit() {
        let keys: [Int64?] = Array(repeating: 5, count: 23)
        XCTAssertEqual(standaloneSendBatches(groupingKeys: keys), [0 ..< 10, 10 ..< 20, 20 ..< 23])
    }
}

final class StandaloneSendGroupingTests: StateSyncTestCase {
    private static let sendMedia = "messages.sendMedia"
    private static let sendMultiMedia = "messages.sendMultiMedia"
    /// `inputSingleMedia#1cc6e91f`, as serialized (little-endian).
    private static let inputSingleMediaConstructor = Data([0x1f, 0xe9, 0xc6, 0x1c])

    private func cloudImage(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id),
            representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
            immediateThumbnailData: nil,
            reference: .cloud(imageId: id, accessHash: 1, fileReference: Data([1])),
            partialReference: nil,
            flags: []
        )
    }

    private func mediaMessage(_ id: Int64, caption: String = "", groupingKey: Int64?) -> StandaloneSendEnqueueMessage {
        var message = StandaloneSendEnqueueMessage(content: .arbitraryMedia(media: .standalone(media: self.cloudImage(id)), text: StandaloneSendEnqueueMessage.Text(string: caption, entities: [])), replyToMessageId: nil)
        message.groupingKey = groupingKey
        return message
    }

    /// Sends `messages` to `peerId`, every send answered with an empty `updates`, and waits for `.done`.
    private func send(_ messages: [StandaloneSendEnqueueMessage], to peerId: PeerId) {
        self.server.always(Self.sendMedia, { _ in .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)) })
        self.server.always(Self.sendMultiMedia, { _ in .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)) })
        let done = standaloneSendEnqueueMessages(
            accountPeerId: StateSyncFixture.accountPeerId,
            postbox: self.fixture.postbox,
            network: self.network,
            stateManager: self.stateManager,
            auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(),
            peerId: peerId,
            threadId: nil,
            messages: messages
        )
        |> map { status -> Bool in
            if case .done = status {
                return true
            } else {
                return false
            }
        }
        |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
        |> filter { $0 }
        |> take(1)
        XCTAssertEqual(self.fixture.wait(done), true)
        self.drainOperationQueue()
    }

    private func offsets(of pattern: Data, in data: Data) -> [Int] {
        var result: [Int] = []
        var searchRange = data.startIndex ..< data.endIndex
        while let found = data.range(of: pattern, in: searchRange) {
            result.append(found.lowerBound - data.startIndex)
            searchRange = found.upperBound ..< data.endIndex
        }
        return result
    }

    private func photoIdBytes(_ id: Int64) -> Data {
        var value = id.littleEndian
        return Data(bytes: &value, count: 8)
    }

    /// The photo ids of `ids` that `payload` carries, in the order it carries them.
    private func photoIds(_ ids: [Int64], in payload: Data) -> [Int64] {
        return ids
        .compactMap { id -> (Int64, Int)? in
            return self.offsets(of: self.photoIdBytes(id), in: payload).first.flatMap { (id, $0) }
        }
        .sorted(by: { $0.1 < $1.1 })
        .map(\.0)
    }

    /// 12 shared photos, keyed 10 + 2 as the share extension keys them: two albums, in order, the caption on the first.
    func testGroupedMediaIsSentAsAlbumsInOrder() {
        self.launchIdle()
        let peerId = self.seedUserChat(500)

        let firstKey: Int64 = 1001
        let secondKey: Int64 = 1002
        var messages: [StandaloneSendEnqueueMessage] = []
        for id in Int64(1) ... 12 {
            messages.append(self.mediaMessage(0x5000 + id, caption: id == 1 ? "album caption" : "", groupingKey: id <= 10 ? firstKey : secondKey))
        }
        self.send(messages, to: peerId)

        let sends = self.server.requests.filter { $0.name == Self.sendMedia || $0.name == Self.sendMultiMedia }
        XCTAssertEqual(sends.map(\.name), [Self.sendMultiMedia, Self.sendMultiMedia], "arguments: \(sends.map(\.arguments))")
        guard sends.count == 2 else {
            return
        }
        let allIds = (Int64(1) ... 12).map { 0x5000 + $0 }
        XCTAssertEqual(self.offsets(of: Self.inputSingleMediaConstructor, in: sends[0].payload).count, 10)
        XCTAssertEqual(self.photoIds(allIds, in: sends[0].payload), Array(allIds[0 ..< 10]))
        let captionOffsets = self.offsets(of: Data("album caption".utf8), in: sends[0].payload)
        let singleMediaOffsets = self.offsets(of: Self.inputSingleMediaConstructor, in: sends[0].payload)
        XCTAssertEqual(captionOffsets.count, 1)
        if let captionOffset = captionOffsets.first, singleMediaOffsets.count > 1 {
            XCTAssertTrue(singleMediaOffsets[0] < captionOffset && captionOffset < singleMediaOffsets[1], "the caption is on the album's first item")
        }
        XCTAssertEqual(self.offsets(of: Self.inputSingleMediaConstructor, in: sends[1].payload).count, 2)
        XCTAssertEqual(self.photoIds(allIds, in: sends[1].payload), Array(allIds[10 ..< 12]))
    }

    /// An album of silent paid messages: the album is silent and pays the price of every message in it.
    func testAGroupedPaidSilentAlbum() {
        self.launchIdle()
        let peerId = self.seedUserChat(502)

        let messages = [Int64(0x7001), 0x7002, 0x7003].map { id -> StandaloneSendEnqueueMessage in
            var message = self.mediaMessage(id, groupingKey: 77)
            message.isSilent = true
            message.sendPaidMessageStars = StarsAmount(value: 5, nanos: 0)
            return message
        }
        self.send(messages, to: peerId)

        let sends = self.server.requests.filter { $0.name == Self.sendMedia || $0.name == Self.sendMultiMedia }
        XCTAssertEqual(sends.map(\.name), [Self.sendMultiMedia])
        guard let payload = sends.first?.payload, payload.count > 16 else {
            return
        }
        // `messages.sendMultiMedia#1bf89d74 flags:# …`: the flags follow the constructor; `allow_paid_stars:flags.21?long`
        // is the last field.
        let flags = payload.subdata(in: payload.startIndex + 4 ..< payload.startIndex + 8).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let allowPaidStars = payload.subdata(in: payload.endIndex - 8 ..< payload.endIndex).withUnsafeBytes { $0.loadUnaligned(as: Int64.self) }
        XCTAssertNotEqual(flags & (1 << 5), 0, "silent")
        XCTAssertNotEqual(flags & (1 << 21), 0, "allow_paid_stars")
        XCTAssertEqual(allowPaidStars, 15)
    }

    /// Messages without a key are sent one by one, in order.
    func testUngroupedMediaIsSentSeparatelyInOrder() {
        self.launchIdle()
        let peerId = self.seedUserChat(501)

        let ids: [Int64] = [0x6001, 0x6002, 0x6003]
        self.send(ids.map { self.mediaMessage($0, groupingKey: nil) }, to: peerId)

        let sends = self.server.requests.filter { $0.name == Self.sendMedia || $0.name == Self.sendMultiMedia }
        XCTAssertEqual(sends.map(\.name), [Self.sendMedia, Self.sendMedia, Self.sendMedia])
        XCTAssertEqual(sends.map { self.photoIds(ids, in: $0.payload) }, ids.map { [$0] })
    }
}

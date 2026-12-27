import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func fetchEdgeWireBytes(_ bytes: Data) -> Data {
    var encoded: Data
    if bytes.count < 254 {
        encoded = Data([UInt8(bytes.count)])
    } else {
        encoded = Data([254, UInt8(truncatingIfNeeded: bytes.count), UInt8(truncatingIfNeeded: bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count >> 16)])
    }
    encoded.append(bytes)
    encoded.append(Data(count: (4 - encoded.count % 4) % 4))
    return encoded
}

private func fetchEdgeWireString(_ text: String) -> Data {
    fetchEdgeWireBytes(Data(text.utf8))
}

private func fetchEdgeFile(_ contents: Data) -> Data {
    wireWords(0x096a18d5, 0xaa963b05, 7200) + fetchEdgeWireBytes(contents)
}

private func fetchEdgeDocumentLocation(_ id: Int64, hash: Int64, reference: Data = Data(), thumbnail: String = "") -> Data {
    wireWords(0xbad07584) + wireLong(id) + wireLong(hash) + fetchEdgeWireBytes(reference) + fetchEdgeWireString(thumbnail)
}

private func fetchEdgeRequest(location: Data, offset: Int64, limit: UInt32) -> Data {
    wireWords(0xbe5335be, 2) + location + wireLong(offset) + wireWords(limit)
}

private enum FetchEdgeEvent: Equatable {
    case size(Int64)
    case part(offset: Int64, bytes: Data, range: Range<Int64>, complete: Bool)
    case failure
    case other

    init(_ event: MediaResourceDataFetchResult) {
        switch event {
        case let .resourceSizeUpdated(size):
            self = .size(size)
        case let .dataPart(resourceOffset, data, range, complete):
            self = .part(offset: resourceOffset, bytes: data, range: range, complete: complete)
        default:
            self = .other
        }
    }

    static func data(_ offset: Int64, _ contents: Data) -> FetchEdgeEvent {
        .part(offset: offset, bytes: contents, range: 0 ..< Int64(contents.count), complete: false)
    }
}

final class FetchEdgesContracts: OfflineAccountCase {
    private let fileId: Int64 = 9_007_199_254_740_993
    private let accessHash: Int64 = -4_294_967_299

    private func resource(id: Int64? = nil, size: Int64? = nil, reference: Data? = nil) -> CloudDocumentMediaResource {
        CloudDocumentMediaResource(datacenterId: 2, fileId: id ?? fileId, accessHash: accessHash, size: size, fileReference: reference, fileName: "fixture")
    }

    private func documentLocation(reference: Data = Data(), id: Int64? = nil) -> Data {
        fetchEdgeDocumentLocation(id ?? fileId, hash: accessHash, reference: reference)
    }

    private func parameters(_ reference: MediaResourceReference) -> MediaResourceFetchParameters {
        MediaResourceFetchParameters(
            tag: nil, info: TelegramCloudMediaResourceFetchInfo(reference: reference, preferBackgroundReferenceRevalidation: false, continueInBackground: false),
            location: nil, contentType: 0, isRandomAccessAllowed: true
        )
    }

    private func fetch(
        _ account: Account, resource: TelegramMediaResource, size: Int64?,
        demand: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>,
        parameters: MediaResourceFetchParameters? = nil,
        revalidation: MediaReferenceRevalidationContext? = nil
    ) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
        multipartFetchV2(
            accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
            mediaReferenceRevalidationContext: revalidation, resource: resource, datacenterId: 2, size: size,
            intervals: demand, parameters: parameters, encryptionKey: nil, decryptedSize: nil,
            continueInBackground: false, useMainConnection: false
        )
    }

    private func events(_ signal: Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>, count: Int) throws -> [FetchEdgeEvent] {
        let observed = signal
            |> map(FetchEdgeEvent.init)
            |> `catch` { _ -> Signal<FetchEdgeEvent, NoError> in .single(.failure) }
            |> take(count)
            |> map { [$0] }
            |> reduceLeft(value: [FetchEdgeEvent](), f: +)
        return try first(observed)
    }

    func testSmallKnownFileEmitsSizeShortReadAndPayloadWithExplicitReference() throws {
        try withAccount { account, engine in
            let ref = Data([0, 128, 255])
            let contents = Data([10, 0, 255, 2, 45])
            let file = resource(size: 5, reference: ref)
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(contents))])

            let signal = fetch(account, resource: file, size: 5, demand: .single([(0 ..< 5, .default)]), parameters: parameters(.standalone(resource: file)))
            XCTAssertEqual(try events(signal, count: 3), [.size(5), .size(5), .data(0, contents)])
            let expected: [Data] = [fetchEdgeRequest(location: documentLocation(reference: ref), offset: 0, limit: 4096)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testUnknownSizeStartsWithOnePartAndReportsShortFinalReadAtItsOffset() throws {
        try withAccount { account, engine in
            let firstPart = Data(repeating: 0x54, count: 131_072)
            let trailingPart = Data([0, 1, 255, 7, 99])
            let file = resource(reference: Data([42]))
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(firstPart)), .value(fetchEdgeFile(trailingPart))])

            let signal = fetch(account, resource: file, size: nil, demand: .single([(0 ..< 132_000, .default)]))
            XCTAssertEqual(try events(signal, count: 4), [.data(0, firstPart), .size(131_077), .data(131_072, trailingPart), .size(131_077)])
            let expected: [Data] = [
                fetchEdgeRequest(location: documentLocation(), offset: 0, limit: 131_072),
                fetchEdgeRequest(location: documentLocation(), offset: 131_072, limit: 4096)
            ]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testEmptyUnknownFileReportsZeroTwiceWithoutEmittingData() throws {
        try withAccount { account, engine in
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(Data()))])
            let signal = fetch(account, resource: resource(), size: nil, demand: .single([(0 ..< 1, .default)]))
            XCTAssertEqual(try events(signal, count: 2), [.size(0), .size(0)])
            let expected: [Data] = [fetchEdgeRequest(location: documentLocation(), offset: 0, limit: 4096)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testSparsePrioritiesFetchAlignedPartsOnceAndClipDemandToKnownSize() throws {
        try withAccount { account, engine in
            let highPart = Data(repeating: 0x83, count: 4096)
            let lowPart = Data(repeating: 0x07, count: 4096)
            let high = fetchEdgeRequest(location: documentLocation(), offset: 8192, limit: 4096)
            let low = fetchEdgeRequest(location: documentLocation(), offset: 0, limit: 4096)
            engine.route("upload.getFile") { payload in
                if payload == high { return .value(fetchEdgeFile(highPart)) }
                if payload == low { return .value(fetchEdgeFile(lowPart)) }
                return .error("UNEXPECTED_PART")
            }

            let intervals: [(Range<Int64>, MediaBoxFetchPriority)] = [
                (1 ..< 6, .default), (8195 ..< 8200, .maximum), (8196 ..< 8206, .elevated), (16_384 ..< 16_700, .maximum)
            ]
            let signal = fetch(account, resource: resource(size: 16_384), size: 16_384, demand: .single(intervals))
            let trace = try events(signal, count: 3)
            XCTAssertEqual(trace.first, .size(16_384))
            XCTAssertEqual(trace.dropFirst().filter { $0 == .data(8192, highPart) }.count, 1)
            XCTAssertEqual(trace.dropFirst().filter { $0 == .data(0, lowPart) }.count, 1)
            let expected: [Data] = [high, low]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testChangingDemandKeepsCompletedAlignedBytesAndRequestsOnlyNewPart() throws {
        try withAccount { account, engine in
            let firstPart = Data(repeating: 0x17, count: 4096)
            let nextPart = Data(repeating: 0x80, count: 4096)
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(firstPart)), .value(fetchEdgeFile(nextPart))])
            let intervals = Promise<[(Range<Int64>, MediaBoxFetchPriority)]>([(2 ..< 4, .default)])
            let signal = fetch(account, resource: resource(size: 12_288), size: 12_288, demand: intervals.get())
            let received = Atomic<[FetchEdgeEvent]>(value: [])
            let completed = expectation(description: "Expanded demand emitted its new bytes")
            let subscription = signal.start(next: { value in
                let event = FetchEdgeEvent(value)
                _ = received.modify { $0 + [event] }
                if event == .data(0, firstPart) {
                    intervals.set(.single([(2 ..< 8, .maximum), (4098 ..< 4104, .default)]))
                } else if event == .data(4096, nextPart) {
                    completed.fulfill()
                }
            }, error: { _ in
                XCTFail("Expanded demand failed")
                completed.fulfill()
            })
            defer { subscription.dispose() }
            wait(for: [completed], timeout: 5)
            XCTAssertEqual(received.with { $0 }, [.size(12_288), .data(0, firstPart), .data(4096, nextPart)])
            let expected: [Data] = [
                fetchEdgeRequest(location: documentLocation(), offset: 0, limit: 4096),
                fetchEdgeRequest(location: documentLocation(), offset: 4096, limit: 4096)
            ]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testLargeFileOffsetIsNotTruncatedAndShortPartCorrectsTheAdvertisedSize() throws {
        try withAccount { account, engine in
            let contents = Data((0 ..< 13).map { UInt8($0) })
            let offset: Int64 = 4_294_967_296
            let advertisedSize: Int64 = 5_000_000_019
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(contents))])
            let signal = fetch(account, resource: resource(size: advertisedSize), size: advertisedSize,
                demand: .single([(offset + 2 ..< offset + 14, .maximum)]))
            XCTAssertEqual(try events(signal, count: 3), [.size(advertisedSize), .size(offset + 13), .data(offset, contents)])
            let expected: [Data] = [fetchEdgeRequest(location: documentLocation(), offset: offset, limit: 4096)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testPhotoSizeUsesPhotoIdentifierAndThumbnailSpec() throws {
        try withAccount { account, engine in
            let ref = Data([9, 11])
            let file = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: fileId, accessHash: accessHash, sizeSpec: "m", size: 4, fileReference: ref)
            let contents = Data([255, 216, 0, 128])
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(contents))])
            let signal = fetch(account, resource: file, size: 4, demand: .single([(0 ..< 4, .default)]), parameters: parameters(.standalone(resource: file)))
            XCTAssertEqual(try events(signal, count: 3), [.size(4), .size(4), .data(0, contents)])
            let location = wireWords(0x40181ffe) + wireLong(fileId) + wireLong(accessHash) + fetchEdgeWireBytes(ref) + fetchEdgeWireString("m")
            let expected: [Data] = [fetchEdgeRequest(location: location, offset: 0, limit: 4096)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testStoryReferenceUses512KiBPartsAndItsFileReference() throws {
        try withAccount { account, engine in
            let reference = Data([2, 3, 7, 8])
            let fetched = Data(repeating: 0x62, count: 512 * 1024)
            let original = resource(size: Int64(fetched.count), reference: reference)
            let media = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil, resource: original,
                previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4",
                size: Int64(fetched.count), attributes: [], alternativeRepresentations: []
            )
            let story = AnyMediaReference.story(peer: .user(id: 11, accessHash: 1011), id: 70, media: media)
            engine.enqueue("upload.getFile", [.value(fetchEdgeFile(fetched))])

            let signal = fetch(account, resource: original, size: Int64(fetched.count), demand: .single([(0 ..< Int64(fetched.count), .default)]),
                parameters: parameters(.media(media: story, resource: original)))
            XCTAssertEqual(try events(signal, count: 2), [.size(Int64(fetched.count)), .data(0, fetched)])
            let expected: [Data] = [fetchEdgeRequest(location: documentLocation(reference: reference), offset: 0, limit: 524_288)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testPermanentFailureAndBothReferenceExpiryPrefixesDoNotRetryWithoutContext() throws {
        try withAccount { account, engine in
            let method = "upload.getFile"
            engine.enqueue(method, [.error("LOCATION_INVALID"), .error("FILE_REFERENCE_EXPIRED"), .error("FILEREF_INVALID")])
            let file = resource(size: 5, reference: Data([1, 2, 3]))
            let params = parameters(.standalone(resource: file))
            for _ in 0 ..< 3 {
                let signal = fetch(account, resource: file, size: 5, demand: .single([(0 ..< 5, .maximum)]), parameters: params)
                XCTAssertEqual(try events(signal, count: 2), [.size(5), .failure])
            }
            let payload = fetchEdgeRequest(location: documentLocation(reference: Data([1, 2, 3])), offset: 0, limit: 4096)
            let expected: [Data] = Array(repeating: payload, count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("messages.getCustomEmojiDocuments").isEmpty)
        }
    }

    private func customEmoji(_ resource: CloudDocumentMediaResource) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: resource.fileId), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp",
            size: resource.size, attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "🙂", packReference: nil)],
            alternativeRepresentations: []
        )
    }

    private func refreshedDocument(_ reference: Data, size: Int64) -> Data {
        let identity = wireWords(0x8fd4c4d8, 0) + wireLong(fileId) + wireLong(accessHash)
        let metadata = fetchEdgeWireBytes(reference) + wireWords(7200) + fetchEdgeWireString("image/webp") + wireLong(size)
        let attribute = wireWords(0xfd149899, 1) + fetchEdgeWireString("🙂") + wireWords(0xffb62b95)
        return identity + metadata + wireWords(2) + wireVector([attribute])
    }

    func testExpiredCustomEmojiReferenceRefreshesStoredMediaAndRetriesWithNewBytes() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let oldRef = Data([1, 2])
            let newRef = Data([8, 0, 255])
            let file = resource(size: 5, reference: oldRef)
            let media = customEmoji(file)
            let messageId = MessageId(peerId: PeerId(11), namespace: Namespaces.Message.Cloud, id: 71)
            let message = StoreMessage(
                id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: 7000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                authorId: messageId.peerId, text: "Fixture Emoji", attributes: [], media: [media]
            )
            _ = try first(account.postbox.transaction { $0.addMessages([message], location: .Random) })
            let downloadMethod = "upload.getFile"
            let refreshMethod = "messages.getCustomEmojiDocuments"
            let contents = Data([0, 1, 2, 128, 255])
            engine.enqueue(downloadMethod, [.error("FILE_REFERENCE_EXPIRED"), .value(fetchEdgeFile(contents))])
            engine.enqueue(refreshMethod, [.value(wireVector([refreshedDocument(newRef, size: 5)]))])

            let reference = MediaResourceReference.media(media: .customEmoji(media: media), resource: file)
            let signal = fetch(account, resource: file, size: 5, demand: .single([(0 ..< 5, .default)]),
                parameters: parameters(reference), revalidation: MediaReferenceRevalidationContext())
            XCTAssertEqual(try events(signal, count: 3), [.size(5), .size(5), .data(0, contents)])

            let stored = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(messageId)?.media.first as? TelegramMediaFile }))
            XCTAssertEqual((stored.resource as? CloudDocumentMediaResource)?.fileReference, newRef)
            XCTAssertEqual(stored.fileId, media.fileId)
            XCTAssertTrue(stored.attributes.contains { attribute in
                if case .hintIsValidated = attribute {
                    return true
                }
                return false
            })
            let expectedDownload: [Data] = [
                fetchEdgeRequest(location: documentLocation(reference: oldRef), offset: 0, limit: 4096),
                fetchEdgeRequest(location: documentLocation(reference: newRef), offset: 0, limit: 4096)
            ]
            let expectedRefresh: [Data] = [wireWords(0xd9ab0f54) + wireVector([wireLong(fileId)])]
            XCTAssertEqual(engine.payloads(downloadMethod), expectedDownload)
            XCTAssertEqual(engine.payloads(refreshMethod), expectedRefresh)
        }
    }

    func testFailedReferenceRefreshReportsFailureWithoutRetryingRejectedDownload() throws {
        try withAccount { account, engine in
            let file = resource(size: 5, reference: Data([9, 8]))
            let reference = MediaResourceReference.media(media: .customEmoji(media: customEmoji(file)), resource: file)
            let downloadMethod = "upload.getFile"
            let refreshMethod = "messages.getCustomEmojiDocuments"
            engine.enqueue(downloadMethod, [.error("FILE_REFERENCE_INVALID")])
            engine.enqueue(refreshMethod, [.error("DOCUMENT_INVALID")])

            let signal = fetch(account, resource: file, size: 5, demand: .single([(0 ..< 5, .default)]),
                parameters: parameters(reference), revalidation: MediaReferenceRevalidationContext())
            XCTAssertEqual(try events(signal, count: 2), [.size(5), .failure])
            let expectedDownload: [Data] = [fetchEdgeRequest(location: documentLocation(reference: Data([9, 8])), offset: 0, limit: 4096)]
            let expectedRefresh: [Data] = [wireWords(0xd9ab0f54) + wireVector([wireLong(fileId)])]
            XCTAssertEqual(engine.payloads(downloadMethod), expectedDownload)
            XCTAssertEqual(engine.payloads(refreshMethod), expectedRefresh)
        }
    }
}

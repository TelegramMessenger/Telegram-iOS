import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class MultipartNetworkContracts: OfflineAccountCase {
    private typealias Intervals = [(Range<Int64>, MediaBoxFetchPriority)]

    private enum Event: Equatable {
        case part(Int64, Data, Range<Int64>, Bool)
        case size(Int64)
        case error
        case unexpected
    }

    func testDocumentRequestsClipOversizedBytesAndReportFinalShortPart() throws {
        try withAccount { account, engine in
            let reference = Data([7, 8, 9])
            let resource = self.document(12, size: 19000, reference: reference)
            let first = Data(repeating: 0xa3, count: 16384)
            let last = Data(repeating: 0x17, count: 2616)
            engine.route("upload.getFile") { request in
                let position = request.suffix(12).prefix(8)
                if position.elementsEqual(wireLong(0)) {
                    return .value(self.file(first + Data([0x55])))
                }
                return .value(self.file(last))
            }
            let fetch = self.fetch(account, resource, size: 19000, ranges: [(0 ..< 19000, .default)], parameters: self.parameters(resourceFetchInfo(resource: resource)))
            let events = try self.events(fetch)
            XCTAssertEqual(events, [.part(0, first, 0 ..< 16384, false), .part(16384, last, 0 ..< 2616, false), .size(19000)])
            let location = self.documentLocation(12, reference: reference)
            let expected: [Data] = [
                self.fileRequest(location, offset: 0, limit: 16384),
                self.fileRequest(location, offset: 16384, limit: 4096)
            ]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testUnknownSizePrioritizesIntervalsAndStopsAtDiscoveredEnd() throws {
        try withAccount { account, engine in
            let resource = self.document(13, reference: Data([2, 4]))
            let maximum = Data(repeating: 0x81, count: 4096)
            let elevated = Data(repeating: 0x26, count: 4096)
            let normal = Data(repeating: 0xab, count: 4096)
            let last = Data([10, 20, 30, 40])
            engine.enqueue("upload.getFile", [
                .value(self.file(maximum)), .value(self.file(elevated)), .value(self.file(normal)), .value(self.file(last))
            ])
            let intervals: Intervals = [(1 ..< 7, .default), (32769 ..< 32775, .elevated), (65537 ..< 65543, .maximum), (98304 ..< 98315, .default)]
            let events = try self.events(self.fetch(account, resource, ranges: intervals))
            XCTAssertEqual(events, [
                .part(65536, maximum, 0 ..< 4096, false),
                .part(32768, elevated, 0 ..< 4096, false),
                .part(0, normal, 0 ..< 4096, false),
                .part(98304, last, 0 ..< 4, false), .size(98308)
            ])
            let location = self.documentLocation(13)
            let expected: [Data] = [65536, 32768, 0, 98304].map { self.fileRequest(location, offset: $0, limit: 4096) }
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testPhotoRangeSplitsAtOneMegabyteAndKeepsItsLocation() throws {
        try withAccount { account, engine in
            let reference = Data([5, 3, 2, 1])
            let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 15, accessHash: 2015, sizeSpec: "x", size: 1048676, fileReference: reference)
            let prefix = Data(repeating: 0x91, count: 4096)
            let suffix = Data(repeating: 0xf1, count: 100)
            engine.route("upload.getFile") { request in
                if request.suffix(12).prefix(8).elementsEqual(wireLong(1044480)) {
                    return .value(self.file(prefix))
                }
                return .value(self.file(suffix))
            }
            let fetch = self.fetch(account, resource, size: 1048676, ranges: [(1044500 ..< 1048676, .default)], parameters: self.parameters(resourceFetchInfo(resource: resource)))
            XCTAssertEqual(try self.events(fetch), [
                .part(1044480, prefix, 0 ..< 4096, false),
                .part(1048576, suffix, 0 ..< 100, false),
                .size(1048676)
            ])
            let location = wireWords(0x40181ffe) + wireLong(15) + wireLong(2015) + self.bytes(reference) + self.string("x")
            let expected: [Data] = [
                self.fileRequest(location, offset: 1044480, limit: 4096),
                self.fileRequest(location, offset: 1048576, limit: 4096)
            ]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testAvatarAndStickerThumbnailUseTheirSuppliedReferences() throws {
        try withAccount { account, engine in
            let avatar = CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 218, sizeSpec: .fullSize, volumeId: nil, localId: nil)
            let authorAvatar = CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 219, sizeSpec: .small, volumeId: nil, localId: nil)
            let sticker = CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: 19, volumeId: nil, localId: nil)
            let author = self.fixtureUser(36)
            let messageId = MessageId(peerId: PeerId(35), namespace: Namespaces.Message.Cloud, id: 8)
            let message = MessageReference(peer: self.fixtureUser(35), author: author, id: messageId, timestamp: 42, incoming: true, secret: false, threadId: nil)
            let avatarInfo = resourceFetchInfo(reference: .avatar(peer: .user(id: 35, accessHash: 1035), resource: avatar))
            let authorInfo = resourceFetchInfo(reference: .messageAuthorAvatar(message: message, resource: authorAvatar))
            let stickerInfo = resourceFetchInfo(reference: .stickerPackThumbnail(stickerPack: .id(id: 73, accessHash: 302), resource: sticker))
            let payload = Data([1, 17, 71])
            engine.enqueue("upload.getFile", Array(repeating: .value(self.file(payload)), count: 3))
            let fixtures: [(TelegramMediaResource, MediaResourceFetchInfo?)] = [(avatar, avatarInfo), (authorAvatar, authorInfo), (sticker, stickerInfo)]
            for (resource, info) in fixtures {
                let signal = self.fetch(account, resource, ranges: [(0 ..< 12, .default)], parameters: self.parameters(info))
                XCTAssertEqual(try self.events(signal), [.part(0, payload, 0 ..< 3, false), .size(3)])
            }
            let first = wireWords(0x37257e99, 1, 0xdde8a54c) + wireLong(35) + wireLong(1035) + wireLong(218)
            let second = wireWords(0x37257e99, 0, 0xdde8a54c) + wireLong(36) + wireLong(1036) + wireLong(219)
            let third = wireWords(0x9d84f3db, 0x9de7a269) + wireLong(73) + wireLong(302) + wireWords(19)
            let expected: [Data] = [first, second, third].map { self.fileRequest($0, offset: 0, limit: 4096) }
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testStoryUsesLargePartsForTheSameSmallKnownSize() throws {
        try withAccount { account, engine in
            let resource = self.document(17, size: 37000, reference: Data([91]))
            let media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 17), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 37000, attributes: [], alternativeRepresentations: [])
            let reference = MediaResourceReference.media(media: .story(peer: .user(id: 6, accessHash: 1006), id: 71, media: media), resource: resource)
            let prefix = Data(repeating: 93, count: 32768)
            let suffix = Data(repeating: 94, count: 4232)
            engine.enqueue("upload.getFile", [.value(self.file(prefix)), .value(self.file(suffix))])
            let signal = self.fetch(account, resource, size: 37000, ranges: [(0 ..< 37000, .default)], parameters: self.parameters(resourceFetchInfo(reference: reference)))
            XCTAssertEqual(try self.events(signal), [.part(0, prefix, 0 ..< 32768, false), .part(32768, suffix, 0 ..< 4232, false), .size(37000)])
            let location = self.documentLocation(17, reference: Data([91]))
            let expected: [Data] = [
                self.fileRequest(location, offset: 0, limit: 32768),
                self.fileRequest(location, offset: 32768, limit: 8192)
            ]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testWebFileSizingUnavailableAndFatalErrors() throws {
        try withAccount { account, engine in
            let url = "https://offline.invalid/file"
            let resource = WebFileReferenceMediaResource(url: url, size: 45000, accessHash: 3400)
            let prefix = Data(repeating: 0x4d, count: 4096)
            let final = Data([1, 2, 3, 4, 5])
            engine.enqueue("upload.getWebFile", [
                .value(self.webFile(size: 45000, data: prefix + Data([0x64]))),
                .value(self.webFile(size: 45000, data: final)),
                .error("WEBFILE_NOT_AVAILABLE"),
                .error("WEBFILE_ACCESS_DENIED")
            ])
            let signal = self.fetch(account, resource, ranges: [(8194 ..< 12285, .default), (12288 ..< 12310, .default)])
            XCTAssertEqual(try self.events(signal), [.part(8192, prefix, 0 ..< 4096, false), .part(12288, final, 0 ..< 5, false), .size(12293)])
            let unavailable = self.fetch(account, resource, ranges: [(0 ..< 15, .default)])
            XCTAssertEqual(try self.events(unavailable), [.size(0)])
            XCTAssertEqual(try self.events(unavailable), [.error])
            let base = wireWords(0x24e6818d, 0xc239d686) + self.string(url) + wireLong(3400)
            let expected: [Data] = [
                base + wireWords(8192, 4096),
                base + wireWords(12288, 4096),
                base + wireWords(0, 4096),
                base + wireWords(0, 4096)
            ]
            XCTAssertEqual(engine.payloads("upload.getWebFile"), expected)
            XCTAssertTrue(engine.payloads("upload.getFile").isEmpty)
        }
    }

    func testUnavailableMasterFileAndKnownEmptyResourceAvoidNetworkRetries() throws {
        try withAccount { account, engine in
            let resource = self.document(19)
            let empty = self.fetch(account, resource, size: 0, ranges: [(0 ..< 18000, .default)])
            XCTAssertEqual(try self.events(empty), [.size(0)])
            XCTAssertTrue(engine.payloads("upload.getFile").isEmpty)
            engine.enqueue("upload.getFile", [.error("WEBFILE_NOT_AVAILABLE")])
            let unavailable = self.fetch(account, resource, ranges: [(0 ..< 18000, .default)])
            XCTAssertEqual(try self.events(unavailable), [.size(0)])
            let expected: [Data] = [self.fileRequest(self.documentLocation(19), offset: 0, limit: 16384)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testCdnRedirectUsesMasterHashesAndEmitsEndOfFileForEmptyPart() throws {
        try withAccount { account, engine in
            let resource = self.document(20)
            let fileToken = Data([0x99, 0x52, 0xa0])
            engine.enqueue("upload.getFile", [.value(self.redirect(token: fileToken, keySize: 32, ivSize: 16))])
            engine.enqueue("upload.getCdnFile", [.value(wireWords(0xa99fca4f) + self.bytes(Data()))])
            let hash = wireWords(0xf39b035c) + wireLong(0) + wireWords(131072) + self.bytes(Data(repeating: 0x7a, count: 32))
            engine.enqueue("upload.getCdnFileHashes", [.value(wireVector([hash]))])
            let signal = self.fetch(account, resource, ranges: [(0 ..< 131072, .default)])
            XCTAssertEqual(try self.events(signal), [.part(0, Data(), 0 ..< 0, false), .size(0)])
            let expectedMaster: [Data] = [self.fileRequest(self.documentLocation(20), offset: 0, limit: 131072)]
            let expectedCdn: [Data] = [wireWords(0x395f69da) + self.bytes(fileToken) + wireLong(0) + wireWords(131072)]
            let expectedHashes: [Data] = [wireWords(0x91dc3f31) + self.bytes(fileToken) + wireLong(0)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expectedMaster)
            XCTAssertEqual(engine.payloads("upload.getCdnFile"), expectedCdn)
            XCTAssertEqual(engine.payloads("upload.getCdnFileHashes"), expectedHashes)
        }
    }

    func testMalformedCdnRedirectFailsWithoutReachingCdn() throws {
        try withAccount { account, engine in
            let input = self.document(21)
            let token = Data([1, 23])
            engine.enqueue("upload.getFile", [
                .value(self.redirect(token: token, keySize: 31, ivSize: 16)),
                .value(self.redirect(token: token, keySize: 32, ivSize: 17))
            ])
            for _ in 0 ..< 2 {
                let signal = self.fetch(account, input, ranges: [(0 ..< 131072, .maximum)])
                XCTAssertEqual(try self.events(signal), [.error])
            }
            let expected: [Data] = Array(repeating: self.fileRequest(self.documentLocation(21), offset: 0, limit: 131072), count: 2)
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
            XCTAssertTrue(engine.payloads("upload.getCdnFile").isEmpty)
            XCTAssertTrue(engine.payloads("upload.getCdnFileHashes").isEmpty)
        }
    }

    func testCdnReuploadRetriesTheSamePartThroughTheMaster() throws {
        try withAccount { account, engine in
            let fileToken = Data([3, 8, 2])
            let requestToken = Data([7, 9])
            engine.enqueue("upload.getFile", [.value(self.redirect(token: fileToken, keySize: 32, ivSize: 16))])
            engine.enqueue("upload.getCdnFile", [
                .value(wireWords(0xeea8e46e) + self.bytes(requestToken)),
                .value(wireWords(0xa99fca4f) + self.bytes(Data()))
            ])
            engine.enqueue("upload.reuploadCdnFile", [.error("REUPLOAD_FIXTURE")])
            let hash = wireWords(0xf39b035c) + wireLong(0) + wireWords(131072) + self.bytes(Data(repeating: 0x21, count: 32))
            engine.route("upload.getCdnFileHashes") { _ in .value(wireVector([hash])) }

            let signal = self.fetch(account, self.document(22), ranges: [(0 ..< 131072, .default)])
            XCTAssertEqual(try self.events(signal), [.part(0, Data(), 0 ..< 0, false), .size(0)])
            let part = wireWords(0x395f69da) + self.bytes(fileToken) + wireLong(0) + wireWords(131072)
            let expectedCdn: [Data] = [part, part]
            let expectedMaster: [Data] = [self.fileRequest(self.documentLocation(22), offset: 0, limit: 131072)]
            let expectedReupload: [Data] = [wireWords(0x9b2754a8) + self.bytes(fileToken) + self.bytes(requestToken)]
            let expectedHash: [Data] = [wireWords(0x91dc3f31) + self.bytes(fileToken) + wireLong(0)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expectedMaster)
            XCTAssertEqual(engine.payloads("upload.getCdnFile"), expectedCdn)
            XCTAssertEqual(engine.payloads("upload.reuploadCdnFile"), expectedReupload)
            XCTAssertEqual(Set(engine.payloads("upload.getCdnFileHashes")), Set(expectedHash))
        }
    }

    func testUpdatingIntervalsKeepsFilledRangesAndWaitsForNewWork() throws {
        try withAccount { account, engine in
            let resource = self.document(23)
            let first = Data(repeating: 0x54, count: 4096)
            let second = Data([0x35, 0x67])
            engine.enqueue("upload.getFile", [.value(self.file(first)), .value(self.file(second))])
            let intervals = Promise<Intervals>([(0 ..< 4096, .default)])
            let signal = standaloneMultipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, resource: resource, datacenterId: 2, size: nil, intervals: intervals.get(), parameters: nil)
            let firstPart = expectation(description: "Initial interval delivered")
            let complete = expectation(description: "New interval reached EOF")
            let results = Atomic<[Event]>(value: [])
            let subscription = signal.start(next: { value in
                switch value {
                case let .dataPart(offset, data, range, complete):
                    _ = results.modify { $0 + [.part(offset, data, range, complete)] }
                    if offset == 0 { firstPart.fulfill() }
                case let .resourceSizeUpdated(size):
                    _ = results.modify { $0 + [.size(size)] }
                default:
                    _ = results.modify { $0 + [.unexpected] }
                }
            }, error: { _ in
                XCTFail("Multipart fetch unexpectedly failed")
                complete.fulfill()
            }, completed: {
                complete.fulfill()
            })
            defer { subscription.dispose() }

            wait(for: [firstPart], timeout: 5)
            let location = self.documentLocation(23)
            let initialRequest = self.fileRequest(location, offset: 0, limit: 4096)
            XCTAssertEqual(engine.payloads("upload.getFile"), [initialRequest])
            intervals.set(.single([(0 ..< 4116, .elevated)]))
            wait(for: [complete], timeout: 5)
            XCTAssertEqual(results.with { $0 }, [
                .part(0, first, 0 ..< 4096, false),
                .part(4096, second, 0 ..< 2, false),
                .size(4098)
            ])
            let expected: [Data] = [initialRequest, self.fileRequest(location, offset: 4096, limit: 4096)]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    private func fetch(_ account: Account, _ resource: TelegramMediaResource, size: Int64? = nil, ranges: Intervals, parameters: MediaResourceFetchParameters? = nil) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
        return standaloneMultipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, resource: resource, datacenterId: 2, size: size, intervals: .single(ranges), parameters: parameters)
    }

    private func events(_ signal: Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>) throws -> [Event] {
        let collected = signal
        |> map { result -> [Event] in
            switch result {
            case let .dataPart(offset, data, range, complete):
                return [.part(offset, data, range, complete)]
            case let .resourceSizeUpdated(size):
                return [.size(size)]
            default:
                return [.unexpected]
            }
        }
        |> reduceLeft(value: []) { $0 + $1 }
        |> `catch` { _ -> Signal<[Event], NoError> in .single([.error]) }
        return try self.first(collected)
    }

    private func parameters(_ info: MediaResourceFetchInfo?) -> MediaResourceFetchParameters {
        return MediaResourceFetchParameters(tag: nil, info: info, location: nil, contentType: 0, isRandomAccessAllowed: true)
    }

    private func document(_ id: Int64, size: Int64? = nil, reference: Data? = nil) -> CloudDocumentMediaResource {
        return CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2000, size: size, fileReference: reference, fileName: nil)
    }

    private func documentLocation(_ id: Int64, reference: Data = Data()) -> Data {
        return wireWords(0xbad07584) + wireLong(id) + wireLong(id + 2000) + self.bytes(reference) + self.string("")
    }

    private func fileRequest(_ location: Data, offset: Int64, limit: UInt32) -> Data {
        return wireWords(0xbe5335be, 0) + location + wireLong(offset) + wireWords(limit)
    }

    private func file(_ value: Data) -> Data {
        return wireWords(0x096a18d5, 0xaa963b05, 7200) + self.bytes(value)
    }

    private func webFile(size: UInt32, data: Data) -> Data {
        return wireWords(0x21e753bc, size) + self.string("application/octet-stream") + wireWords(0xaa963b05, 7200) + self.bytes(data)
    }

    private func redirect(token: Data, keySize: Int, ivSize: Int) -> Data {
        var result = wireWords(0xf18cda44, 4)
        result += self.bytes(token)
        result += self.bytes(Data(repeating: 0x48, count: keySize))
        result += self.bytes(Data(repeating: 0x50, count: ivSize))
        return result + wireVector([])
    }

    private func string(_ value: String) -> Data {
        return self.bytes(Data(value.utf8))
    }

    private func bytes(_ value: Data) -> Data {
        let count = value.count
        var payload: Data
        if count < 254 {
            payload = Data([UInt8(count)])
        } else {
            payload = Data([254, UInt8(truncatingIfNeeded: count), UInt8(truncatingIfNeeded: count >> 8), UInt8(truncatingIfNeeded: count >> 16)])
        }
        payload += value
        payload += Data(count: (4 - payload.count % 4) % 4)
        return payload
    }
}

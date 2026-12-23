import XCTest
import UIKit
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import UniversalMediaPlayer

// A demuxer seeks wherever the file it reads tells it to: Matroska's SeekHead entries are positions the file states,
// and FFmpeg hands each one (plus the segment start) to the AVIO seek callback unchecked. A reader that takes such a
// position and does arithmetic on it (a read or prefetch range past it) overflows Int64 and traps, crashing the app
// as soon as a chat autoplays the video. These tests build such a file and open it through the readers that parse
// remote video, and pin the bounds of the seek target every AVIO seek callback in the module goes through.
final class FFMpegSeekBoundsTests: XCTestCase {
    // MARK: - The seek target

    private let size: Int64 = 910

    func testAbsoluteTargetsWithinTheResourceAreKept() {
        XCTAssertEqual(ffmpegIOSeekTarget(offset: 0, whence: SEEK_SET, position: 100, size: self.size), 0)
        XCTAssertEqual(ffmpegIOSeekTarget(offset: 500, whence: SEEK_SET, position: 100, size: self.size), 500)
        // The end itself is a valid position (the next read is at EOF).
        XCTAssertEqual(ffmpegIOSeekTarget(offset: self.size, whence: SEEK_SET, position: 100, size: self.size), self.size)
        // AVSEEK_FORCE carries no meaning for the target.
        XCTAssertEqual(ffmpegIOSeekTarget(offset: 500, whence: SEEK_SET | 0x20000, position: 100, size: self.size), 500)
    }

    func testAbsoluteTargetsOutsideTheResourceAreRejected() {
        XCTAssertNil(ffmpegIOSeekTarget(offset: -1, whence: SEEK_SET, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.min, whence: SEEK_SET, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: self.size + 1, whence: SEEK_SET, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.max, whence: SEEK_SET, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.max - 1000, whence: SEEK_SET, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: 1 << 40, whence: SEEK_SET, position: 0, size: self.size))
    }

    func testRelativeTargetsAreBoundedWithoutOverflow() {
        XCTAssertEqual(ffmpegIOSeekTarget(offset: 10, whence: SEEK_CUR, position: 100, size: self.size), 110)
        XCTAssertEqual(ffmpegIOSeekTarget(offset: -100, whence: SEEK_CUR, position: 100, size: self.size), 0)
        XCTAssertNil(ffmpegIOSeekTarget(offset: -101, whence: SEEK_CUR, position: 100, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.max, whence: SEEK_CUR, position: 100, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.min, whence: SEEK_CUR, position: 100, size: self.size))

        // avio_size's fallback asks (-1, SEEK_END) for the last byte.
        XCTAssertEqual(ffmpegIOSeekTarget(offset: -1, whence: SEEK_END, position: 0, size: self.size), self.size - 1)
        XCTAssertEqual(ffmpegIOSeekTarget(offset: 0, whence: SEEK_END, position: 0, size: self.size), self.size)
        XCTAssertNil(ffmpegIOSeekTarget(offset: 1, whence: SEEK_END, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.max, whence: SEEK_END, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.min, whence: SEEK_END, position: 0, size: self.size))
        XCTAssertNil(ffmpegIOSeekTarget(offset: Int64.max, whence: SEEK_END, position: 0, size: Int64.max - 1))
    }

    func testUnknownWhenceIsRejected() {
        XCTAssertNil(ffmpegIOSeekTarget(offset: 0, whence: 3, position: 0, size: self.size))
    }

    // MARK: - Crafted Matroska files

    // A seek target as far out as the report's (INT64_MAX - 1000 + the segment start).
    private static let farSeekPosition: Int64 = Int64.max - 1000
    // Far beyond any real file, but no overflow even with a 2 MiB prefetch added.
    private static let controlSeekPosition: Int64 = 1 << 40

    // The inline autoplay path: ChunkMediaPlayerV2's direct fetch source parses the file on its lookahead thread.
    // The rejected SeekHead entry costs the demuxer nothing else: the track is still read.
    func testDirectFetchLookaheadSurvivesAFarSeekHeadPosition() throws {
        let state = try self.checkLookaheadStaysWithinTheResource(data: matroskaWithSeekHead(seekPosition: Self.farSeekPosition))
        XCTAssertNotNil(state.audio)
    }

    func testDirectFetchLookaheadSurvivesASeekHeadPositionBeyondTheResource() throws {
        let state = try self.checkLookaheadStaysWithinTheResource(data: matroskaWithSeekHead(seekPosition: Self.controlSeekPosition))
        XCTAssertNotNil(state.audio)
    }

    func testDirectFetchLookaheadStillReadsANormalFile() throws {
        let path = try XCTUnwrap(Bundle(for: FFMpegSeekBoundsTests.self).path(forResource: "fragment", ofType: "mp4"))
        let state = try self.checkLookaheadStaysWithinTheResource(data: try Data(contentsOf: URL(fileURLWithPath: path)))
        XCTAssertNotNil(state.video)
        XCTAssertNotNil(state.audio)
    }

    // The gallery scrubbing preview: UniversalSoftwareVideoSource parses a seekable file the same way.
    func testUniversalSoftwareVideoSourceSurvivesAFarSeekHeadPosition() throws {
        let result = try self.takeFrame(data: matroskaWithSeekHead(seekPosition: Self.farSeekPosition))
        // The file has no video stream, so there is no frame; what matters is that the process is still alive.
        XCTAssertNil(result)
    }

    func testUniversalSoftwareVideoSourceStillDecodesANormalFile() throws {
        let path = try XCTUnwrap(Bundle(for: FFMpegSeekBoundsTests.self).path(forResource: "fragment", ofType: "mp4"))
        let result = try self.takeFrame(data: try Data(contentsOf: URL(fileURLWithPath: path)))
        XCTAssertNotNil(result)
    }

    // The chunk player's part reader, on a local file and on a media box resource.
    func testFFMpegFileReaderSurvivesAFarSeekHeadPosition() throws {
        let data = matroskaWithSeekHead(seekPosition: Self.farSeekPosition)
        let directory = try self.temporaryDirectory()
        let path = directory.appendingPathComponent("crafted.mkv").path
        try data.write(to: URL(fileURLWithPath: path))

        let fileReader = try XCTUnwrap(FFMpegFileReader(source: .file(path), useHardwareAcceleration: false, selectedStream: .mediaType(.audio), seek: nil, maxReadablePts: nil, ignoreEditList: false))
        XCTAssertGreaterThan(self.readAllFrames(fileReader), 0)

        let (mediaBox, resource) = self.mediaBox(in: directory.appendingPathComponent("media"), storing: data)
        let resourceReader = try XCTUnwrap(FFMpegFileReader(source: .resource(mediaBox: mediaBox, resource: resource, resourceSize: Int64(data.count), mappedRanges: [0 ..< Int64(data.count)]), useHardwareAcceleration: false, selectedStream: .mediaType(.audio), seek: nil, maxReadablePts: nil, ignoreEditList: false))
        XCTAssertGreaterThan(self.readAllFrames(resourceReader), 0)
    }

    // MARK: - Helpers

    private func temporaryDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("FFMpegSeekBoundsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    // A media box in `directory` holding `data`. Its storage boxes open their databases asynchronously, so teardown
    // waits for them before the directory goes (teardown blocks run last-added first).
    private func mediaBox(in directory: URL, storing data: Data) -> (MediaBox, LocalFileMediaResource) {
        let mediaBox = MediaBox(basePath: directory.path, isMainProcess: true)
        let resource = LocalFileMediaResource(fileId: 1, size: Int64(data.count))
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        self.addTeardownBlock {
            mediaBox.dataQueue.sync {}
            for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
                let semaphore = DispatchSemaphore(value: 0)
                let disposable = storageBox.get(ids: []).start(completed: {
                    semaphore.signal()
                })
                let _ = semaphore.wait(timeout: .now() + 10.0)
                disposable.dispose()
            }
        }
        return (mediaBox, resource)
    }

    private func readAllFrames(_ reader: FFMpegFileReader) -> Int {
        var count = 0
        while case .frame = reader.readFrame() {
            count += 1
        }
        return count
    }

    // Opens `data` in a lookahead the way the direct fetch source does (ChunkMediaPlayerDirectFetchSourceImpl's
    // closures, over a media box holding the whole file), and waits for the state it reports after reading to the
    // end. Every range it asks the resource for must lie within the resource.
    @discardableResult
    private func checkLookaheadStaysWithinTheResource(data: Data, file: StaticString = #filePath, line: UInt = #line) throws -> FFMpegLookahead.State {
        let size = Int64(data.count)
        let (mediaBox, resource) = self.mediaBox(in: try self.temporaryDirectory(), storing: data)
        let requestedRanges = Atomic<[Range<Int64>]>(value: [])
        let endState = Atomic<FFMpegLookahead.State?>(value: nil)
        let ended = self.expectation(description: "the lookahead reads to the end")
        ended.assertForOverFulfill = false

        var lookahead: FFMpegLookahead? = FFMpegLookahead(
            seekToTimestamp: 0.0,
            lookaheadDuration: 100.0,
            updateState: { state in
                if state.isEnded {
                    let _ = endState.swap(state)
                    ended.fulfill()
                }
            },
            fetchInRange: { range in
                let _ = requestedRanges.modify { $0 + [range] }
                return EmptyDisposable
            },
            getDataInRange: { range, completion in
                let _ = requestedRanges.modify { $0 + [range] }
                return mediaBox.resourceData(resource, size: size, in: range, mode: .complete).start(next: { result, isComplete in
                    completion(isComplete ? result : nil)
                })
            },
            isDataCachedInRange: { range in
                let _ = requestedRanges.modify { $0 + [range] }
                return mediaBox.internal_resourceDataIsCached(id: resource.id, size: size, in: range)
            },
            size: size
        )
        lookahead?.updateCurrentTimestamp(timestamp: 0.0)

        self.wait(for: [ended], timeout: 10.0)
        lookahead = nil

        for range in requestedRanges.with({ $0 }) {
            XCTAssert(range.lowerBound >= 0 && range.upperBound <= size, "requested \(range) of a \(size) byte resource", file: file, line: line)
        }
        return try XCTUnwrap(endState.with({ $0 }), file: file, line: line)
    }

    // The frame the source takes at 0, once it answers.
    private func takeFrame(data: Data) throws -> UIImage? {
        let directory = try self.temporaryDirectory()
        let (mediaBox, resource) = self.mediaBox(in: directory, storing: data)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/x-matroska", size: Int64(data.count), attributes: [], alternativeRepresentations: [])

        let source = UniversalSoftwareVideoSource(mediaBox: mediaBox, source: .file(userLocation: .other, userContentType: .video, fileReference: .standalone(media: file)))
        let taken = self.expectation(description: "the source answers")
        let image = Atomic<UIImage?>(value: nil)
        let disposable = source.takeFrame(at: 0.0).start(next: { result in
            if case let .image(value) = result {
                let _ = image.swap(value)
                taken.fulfill()
            }
        })
        self.wait(for: [taken], timeout: 10.0)
        disposable.dispose()
        return image.with({ $0 })
    }
}

// MARK: - Matroska builder

private func ebmlSize(_ value: Int) -> [UInt8] {
    // Always the 8-byte form: a 0x01 marker byte and 7 bytes of length.
    var result: [UInt8] = [0x01]
    for shift in stride(from: 48, through: 0, by: -8) {
        result.append(UInt8(truncatingIfNeeded: value >> shift))
    }
    return result
}

private func ebmlElement(_ id: [UInt8], _ payload: [UInt8]) -> [UInt8] {
    return id + ebmlSize(payload.count) + payload
}

private func ebmlUInt(_ id: [UInt8], _ value: UInt64) -> [UInt8] {
    return ebmlElement(id, (0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: value >> UInt64($0 * 8)) })
}

private func ebmlString(_ id: [UInt8], _ value: String) -> [UInt8] {
    return ebmlElement(id, Array(value.utf8))
}

private func ebmlFloat(_ id: [UInt8], _ value: Double) -> [UInt8] {
    return ebmlUInt(id, value.bitPattern)
}

// A Matroska file with one 16-bit mono PCM track (ten 10 ms blocks of silence) whose SeekHead points a Tags entry at
// `seekPosition`, relative to the segment start as Matroska positions are. FFmpeg's demuxer seeks there while it
// reads the header, after the first Cluster.
private func matroskaWithSeekHead(seekPosition: Int64) -> Data {
    let header = ebmlElement([0x1A, 0x45, 0xDF, 0xA3],
        ebmlUInt([0x42, 0x86], 1) +
        ebmlUInt([0x42, 0xF7], 1) +
        ebmlUInt([0x42, 0xF2], 4) +
        ebmlUInt([0x42, 0xF3], 8) +
        ebmlString([0x42, 0x82], "matroska") +
        ebmlUInt([0x42, 0x87], 2) +
        ebmlUInt([0x42, 0x85], 2)
    )
    let seekHead = ebmlElement([0x11, 0x4D, 0x9B, 0x74],
        ebmlElement([0x4D, 0xBB],
            ebmlElement([0x53, 0xAB], [0x12, 0x54, 0xC3, 0x67]) +
            ebmlUInt([0x53, 0xAC], UInt64(seekPosition))
        )
    )
    let info = ebmlElement([0x15, 0x49, 0xA9, 0x66], ebmlUInt([0x2A, 0xD7, 0xB1], 1_000_000))
    let tracks = ebmlElement([0x16, 0x54, 0xAE, 0x6B],
        ebmlElement([0xAE],
            ebmlUInt([0xD7], 1) +
            ebmlUInt([0x73, 0xC5], 1) +
            ebmlUInt([0x83], 2) +
            ebmlString([0x86], "A_PCM/INT/LIT") +
            ebmlElement([0xE1],
                ebmlFloat([0xB5], 8000.0) +
                ebmlUInt([0x9F], 1) +
                ebmlUInt([0x62, 0x64], 16)
            )
        )
    )
    var clusterPayload = ebmlUInt([0xE7], 0)
    for index in 0 ..< 10 {
        let timecode = UInt16(index * 10)
        // Track 1, the block's timecode relative to the cluster, keyframe flag, then 80 samples.
        let block: [UInt8] = [0x81, UInt8(timecode >> 8), UInt8(timecode & 0xFF), 0x80] + [UInt8](repeating: 0, count: 160)
        clusterPayload += ebmlElement([0xA3], block)
    }
    let cluster = ebmlElement([0x1F, 0x43, 0xB6, 0x75], clusterPayload)
    let segment = ebmlElement([0x18, 0x53, 0x80, 0x67], seekHead + info + tracks + cluster)
    return Data(header + segment)
}

import XCTest
import UIKit
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import UniversalMediaPlayer

/// A player's reader of a stored file keeps it open after the first read and reads every later packet from it, as the
/// media box reads it: each read through the media box opened the file again, and an encrypted file's header and
/// keystream with it.
final class FFMpegFileReaderCompleteFileTests: XCTestCase {
    func testReadsAsTheMediaBoxReads() throws {
        let data = Data((0 ..< 300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        let (mediaBox, resource) = self.mediaBox(in: try self.temporaryDirectory(), storing: data)
        let size = Int64(data.count)
        let source = FFMpegFileReader.Source.Resource(mediaBox: mediaBox, resource: resource, resourceSize: size, mappedRanges: [0 ..< size])
        let ranges: [Range<Int64>] = [0 ..< 1_000, 65_000 ..< 131_000, 299_000 ..< 300_000, 299_500 ..< 310_000, 300_000 ..< 300_100, -10 ..< 50]
        // Twice over: the first read goes through the media box, the rest through the file kept open.
        for pass in 0 ..< 2 {
            for range in ranges {
                var ours = [UInt8](repeating: 0, count: 70_000)
                var theirs = [UInt8](repeating: 0, count: 70_000)
                let read = ours.withUnsafeMutableBytes { source.read(range: range, into: $0.baseAddress!, maxCount: 65_536) }
                let expected = theirs.withUnsafeMutableBytes { mediaBox.internal_readResourceData(id: resource.id, size: size, in: range, into: $0.baseAddress!, maxCount: 65_536) }
                XCTAssertEqual(read, expected, "pass \(pass), \(range)")
                XCTAssertEqual(ours, theirs, "pass \(pass), \(range)")
            }
        }
    }

    func testTheFileStaysOpenAfterTheFirstRead() throws {
        let data = Data(repeating: 7, count: 10_000)
        let (mediaBox, resource) = self.mediaBox(in: try self.temporaryDirectory(), storing: data)
        let source = FFMpegFileReader.Source.Resource(mediaBox: mediaBox, resource: resource, resourceSize: 10_000, mappedRanges: [0 ..< 10_000])
        var buffer = [UInt8](repeating: 0, count: 100)
        XCTAssertEqual(buffer.withUnsafeMutableBytes { source.read(range: 0 ..< 100, into: $0.baseAddress!, maxCount: 100) }, 100)

        try FileManager.default.removeItem(atPath: mediaBox.storePathsForId(resource.id).complete)
        XCTAssertNil(buffer.withUnsafeMutableBytes { mediaBox.internal_readResourceData(id: resource.id, size: 10_000, in: 100 ..< 200, into: $0.baseAddress!, maxCount: 100) }, "gone from the media box")
        buffer = [UInt8](repeating: 0, count: 100)
        XCTAssertEqual(buffer.withUnsafeMutableBytes { source.read(range: 100 ..< 200, into: $0.baseAddress!, maxCount: 100) }, 100, "still read from the open file")
        XCTAssertEqual(buffer, [UInt8](repeating: 7, count: 100))
    }

    func testAFileNotYetCompleteGoesThroughTheMediaBox() throws {
        let directory = try self.temporaryDirectory()
        let mediaBox = self.emptyMediaBox(in: directory)
        let resource = LocalFileMediaResource(fileId: 2, size: 1_000)
        let source = FFMpegFileReader.Source.Resource(mediaBox: mediaBox, resource: resource, resourceSize: 1_000, mappedRanges: [0 ..< 1_000])
        var buffer = [UInt8](repeating: 0, count: 100)
        XCTAssertNil(buffer.withUnsafeMutableBytes { source.read(range: 0 ..< 100, into: $0.baseAddress!, maxCount: 100) })

        // Stored meanwhile: read from then on.
        mediaBox.storeResourceData(resource.id, data: Data(repeating: 3, count: 1_000), synchronous: true)
        XCTAssertEqual(buffer.withUnsafeMutableBytes { source.read(range: 0 ..< 100, into: $0.baseAddress!, maxCount: 100) }, 100)
        XCTAssertEqual(buffer, [UInt8](repeating: 3, count: 100))
    }

    // MARK: - Helpers

    private func temporaryDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("FFMpegFileReaderCompleteFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    private func mediaBox(in directory: URL, storing data: Data) -> (MediaBox, LocalFileMediaResource) {
        let mediaBox = self.emptyMediaBox(in: directory)
        let resource = LocalFileMediaResource(fileId: 1, size: Int64(data.count))
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        return (mediaBox, resource)
    }

    // Its storage boxes open their databases asynchronously, so teardown waits for them before the directory goes
    // (teardown blocks run last-added first).
    private func emptyMediaBox(in directory: URL) -> MediaBox {
        let mediaBox = MediaBox(basePath: directory.path, isMainProcess: true)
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
        return mediaBox
    }
}

import XCTest
import UIKit
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import UniversalMediaPlayer

/// The player's lookahead reads a stored file through one reader kept open after the first read, with what the media
/// box's range reads give: each read through the media box opened the file again (and an encrypted file's header and
/// keystream) on the media box's own queue, and checked whether it was stored, every 256 KB of every loop.
final class MediaBoxStoredFileTests: XCTestCase {
    func testReadsAsTheMediaBoxReads() throws {
        let data = Data((0 ..< 300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        let (mediaBox, resource) = self.mediaBox(in: try self.temporaryDirectory(), storing: data)
        let size = Int64(data.count)
        let file = MediaBoxStoredFile(mediaBox: mediaBox, id: resource.id)
        let ranges: [Range<Int64>] = [0 ..< 1_000, 65_000 ..< 321_144, 299_000 ..< 300_000, 299_500 ..< 310_000, 300_000 ..< 300_100, -10 ..< 50]

        // The first read is the media box's (which marks the file as used for its cleanup); the reader is open from then.
        XCTAssertNil(file.data(in: 0 ..< 1_000))
        for range in ranges {
            XCTAssertEqual(file.data(in: range), Self.mediaBoxData(mediaBox, id: resource.id, size: size, in: range), "\(range)")
        }
    }

    func testIsStoredOnceItHasReadTheStoredFile() throws {
        let (mediaBox, resource) = self.mediaBox(in: try self.temporaryDirectory(), storing: Data(repeating: 7, count: 1_000))
        let file = MediaBoxStoredFile(mediaBox: mediaBox, id: resource.id)
        XCTAssertFalse(file.isStored)
        XCTAssertNil(file.data(in: 0 ..< 100))
        XCTAssertTrue(file.isStored)
        XCTAssertEqual(file.data(in: 0 ..< 100), Data(repeating: 7, count: 100))
    }

    func testTheFileStaysOpen() throws {
        let (mediaBox, resource) = self.mediaBox(in: try self.temporaryDirectory(), storing: Data(repeating: 7, count: 10_000))
        let file = MediaBoxStoredFile(mediaBox: mediaBox, id: resource.id)
        XCTAssertNil(file.data(in: 0 ..< 100))

        try FileManager.default.removeItem(atPath: mediaBox.storePathsForId(resource.id).complete)
        XCTAssertEqual(file.data(in: 100 ..< 200), Data(repeating: 7, count: 100), "still read from the open file")
    }

    func testAFileNotYetStoredHasNothingToRead() throws {
        let mediaBox = self.emptyMediaBox(in: try self.temporaryDirectory())
        let resource = LocalFileMediaResource(fileId: 2, size: 1_000)
        let file = MediaBoxStoredFile(mediaBox: mediaBox, id: resource.id)
        XCTAssertNil(file.data(in: 0 ..< 100))
        XCTAssertFalse(file.isStored)

        // Stored meanwhile: read from then on (after the media box's first read).
        mediaBox.storeResourceData(resource.id, data: Data(repeating: 3, count: 1_000), synchronous: true)
        XCTAssertNil(file.data(in: 0 ..< 100))
        XCTAssertTrue(file.isStored)
        XCTAssertEqual(file.data(in: 0 ..< 100), Data(repeating: 3, count: 100))
    }

    // MARK: - Helpers

    /// What the lookahead got from the media box for `range` of a stored file.
    private static func mediaBoxData(_ mediaBox: MediaBox, id: MediaResourceId, size: Int64, in range: Range<Int64>) -> Data? {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        let disposable = mediaBox.resourceData(id: id, size: size, in: range, mode: .complete).start(next: { data, isComplete in
            if isComplete {
                result = data
                semaphore.signal()
            }
        })
        let _ = semaphore.wait(timeout: .now() + 10.0)
        disposable.dispose()
        return result
    }

    private func temporaryDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MediaBoxStoredFileTests-\(UUID().uuidString)")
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

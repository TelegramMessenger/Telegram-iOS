import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A cached representation is stored as `<resource>:<representation>`. On every system the file has to be found
/// again without a second fetch, get a link with an extension, and go away together with its resource.
final class MediaBoxCacheFileNameTests: XCTestCase {
    private final class TestResource: MediaResource {
        let id: MediaResourceId

        init(_ id: String) {
            self.id = MediaResourceId(id)
        }

        var size: Int64? {
            return nil
        }

        var streamable: Bool {
            return false
        }

        var headerSize: Int32 {
            return 0
        }

        func isEqual(to: MediaResource) -> Bool {
            return (to as? TestResource)?.id == self.id
        }
    }

    private struct TestRepresentation: CachedMediaResourceRepresentation {
        let keepDuration: CachedMediaRepresentationKeepDuration
        let uniqueId: String

        func isEqual(to: CachedMediaResourceRepresentation) -> Bool {
            return self.uniqueId == to.uniqueId
        }
    }

    private static let tempBoxInitialized: Bool = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "MediaBoxCacheFileNameTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
        return true
    }()

    private let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
    private let representations = [
        TestRepresentation(keepDuration: .general, uniqueId: "cached"),
        TestRepresentation(keepDuration: .general, uniqueId: "2animated-sticker-v18-1-w:72.0-h:72.0-f1"),
        TestRepresentation(keepDuration: .shortLived, uniqueId: "slot:1")
    ]

    private var basePath: String!
    private var mediaBox: MediaBox!

    override func setUp() {
        super.setUp()
        XCTAssertTrue(MediaBoxCacheFileNameTests.tempBoxInitialized)
        self.basePath = NSTemporaryDirectory() + "MediaBoxCacheFileNameTests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
        self.mediaBox = MediaBox(basePath: self.basePath, isMainProcess: false)
        self.waitForStorage()
    }

    override func tearDown() {
        self.waitForStorage()
        self.mediaBox = nil
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private func waitForStorage() {
        for storageBox in [self.mediaBox.storageBox, self.mediaBox.cacheStorageBox] {
            let opened = self.expectation(description: "storage")
            let disposable = storageBox.get(ids: []).start(completed: {
                opened.fulfill()
            })
            self.wait(for: [opened], timeout: 10.0)
            disposable.dispose()
        }
    }

    private func store(_ resource: MediaResource, _ representation: CachedMediaResourceRepresentation) {
        let stored = self.expectation(description: "stored")
        self.mediaBox.storeCachedResourceRepresentation(resource, representationId: representation.uniqueId, keepDuration: representation.keepDuration, data: self.bytes, completion: { path in
            XCTAssertFalse(path.isEmpty)
            stored.fulfill()
        })
        self.wait(for: [stored], timeout: 10.0)
    }

    private func load(_ resource: MediaResource, _ representation: CachedMediaResourceRepresentation, pathExtension: String? = nil) -> MediaResourceData? {
        let loaded = self.expectation(description: "loaded")
        var result: MediaResourceData?
        let disposable = self.mediaBox.cachedResourceRepresentation(resource, representation: representation, pathExtension: pathExtension, complete: true).start(next: { data in
            if data.complete && result == nil {
                result = data
                loaded.fulfill()
            }
        })
        self.wait(for: [loaded], timeout: 5.0)
        disposable.dispose()
        return result
    }

    private func contents(_ data: MediaResourceData?) -> Data? {
        return data.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0.storagePath)) }
    }

    private func files() -> [String] {
        return ["cache", "short-cache"].flatMap { (try? FileManager.default.contentsOfDirectory(atPath: self.basePath + "/" + $0)) ?? [] }
    }

    func testRepresentationIsFetchedOnce() {
        let fetchCount = Atomic<Int>(value: 0)
        self.mediaBox.fetchCachedResourceRepresentation = { [bytes] _, _ in
            return Signal { subscriber in
                let _ = fetchCount.modify { $0 + 1 }
                let file = TempBox.shared.tempFile(fileName: "image.jpg")
                try? bytes.write(to: URL(fileURLWithPath: file.path))
                subscriber.putNext(.tempFile(file))
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
        for representation in self.representations {
            XCTAssertEqual(self.contents(self.load(TestResource("map"), representation)), self.bytes, representation.uniqueId)
            XCTAssertEqual(self.contents(self.load(TestResource("map"), representation)), self.bytes, representation.uniqueId)
        }
        XCTAssertEqual(fetchCount.with { $0 }, self.representations.count)
        XCTAssertEqual(self.files().count, self.representations.count)
    }

    func testRepresentationGetsALinkWithAnExtension() {
        let resource = TestResource("map")
        self.store(resource, self.representations[0])
        let linked = self.load(resource, self.representations[0], pathExtension: "jpg")
        XCTAssertEqual(linked?.storagePath.hasSuffix(".jpg"), true)
        XCTAssertEqual(self.contents(linked), self.bytes)
    }

    func testPurgeRemovesOnlyTheRepresentationsOfItsResource() {
        for name in ["first", "second"] {
            for representation in self.representations {
                self.store(TestResource(name), representation)
                XCTAssertEqual(self.contents(self.load(TestResource(name), representation)), self.bytes)
            }
        }
        let purged = self.expectation(description: "purged")
        self.mediaBox.purgeResourceStorage([MediaResourceId("first")], scanDirectories: true) {
            purged.fulfill()
        }
        self.wait(for: [purged], timeout: 10.0)
        XCTAssertEqual(self.files().count, self.representations.count)
        XCTAssertTrue(self.files().allSatisfy { $0.hasPrefix("second") })
    }

    func testNamesAreReadBack() {
        for name in ["map:cached", "map_partial:w:72.0-h:72.0", "plain"] {
            let encoded = MediaBoxCacheFileName.encoded(name)
            XCTAssertEqual(MediaBoxCacheFileName.decoded(encoded), name)
            #if os(Windows)
            XCTAssertFalse(encoded.contains(":"))
            #else
            XCTAssertEqual(encoded, name)
            #endif
        }
    }
}

import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

final class MediaBoxResourceSuspensionFileContextTests: XCTestCase {
    private var queue: Queue!
    private var basePath: String!
    private var manager: MediaBoxFileManager!

    override func setUp() {
        super.setUp()
        queue = Queue(name: "MediaBoxResourceSuspensionFileContextTests")
        basePath = NSTemporaryDirectory() + "MediaBoxResourceSuspensionFileContextTests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: basePath, withIntermediateDirectories: true)
        manager = MediaBoxFileManager(queue: queue)
    }

    override func tearDown() {
        queue.sync {}
        manager = nil
        try? FileManager.default.removeItem(atPath: basePath)
        super.tearDown()
    }

    func testReleasedContextStopsPartialRangeFetchFromWriting() throws {
        let partialPath = basePath + "/resource_partial"
        var context: MediaBoxFileContextV2Impl?
        var fetchSubscriber: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
        let started = expectation(description: "fetch started")
        let disposed = expectation(description: "fetch disposed")
        var request: Disposable?
        queue.sync {
            context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil, resourceId: Data("resource".utf8), path: basePath + "/resource", partialPath: partialPath, metaPath: partialPath + ".meta")
            request = context?.fetched(range: 0 ..< 8, priority: .default, fetch: { _ in
                return Signal { subscriber in
                    fetchSubscriber = subscriber
                    started.fulfill()
                    return ActionDisposable { disposed.fulfill() }
                }
            }, error: { _ in }, completed: {})
        }
        wait(for: [started], timeout: 5)
        fetchSubscriber?.putNext(.dataPart(resourceOffset: 0, data: Data("earl".utf8), range: 0 ..< 4, complete: false))
        queue.sync {}
        XCTAssertEqual(fileSize(partialPath), 4)
        weak var released: MediaBoxFileContextV2Impl?
        queue.sync {
            released = context
            context = nil
        }
        XCTAssertNil(released)
        wait(for: [disposed], timeout: 5)
        fetchSubscriber?.putNext(.dataPart(resourceOffset: 4, data: Data("late".utf8), range: 0 ..< 4, complete: false))
        queue.sync {}
        XCTAssertEqual(fileSize(partialPath), 4)
        request?.dispose()
    }
}

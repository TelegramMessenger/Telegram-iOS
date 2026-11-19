import XCTest
import SwiftSignalKit
@testable import Postbox

final class MediaBoxRequestReentryTests: XCTestCase {
    func testManyRangesCompletingInOnePassDoNotNestUpdates() {
        let queue = Queue(name: "reentry")
        let base = NSTemporaryDirectory() + "mediabox-reentry-" + UUID().uuidString
        try! FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        let manager = MediaBoxFileManager(queue: queue)
        let pipe = ValuePipe<MediaResourceDataFetchResult>()
        var context: MediaBoxFileContextV2Impl!
        var disposables: [Int: Disposable] = [:]
        var completed = 0
        let count = 3000
        queue.sync {
            context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil, resourceId: Data("r".utf8), path: base + "/r", partialPath: base + "/r_partial", metaPath: base + "/r_partial.meta")
            for index in 0 ..< count {
                disposables[index] = context.fetched(range: Int64(index) ..< Int64(index + 1), priority: .default, fetch: { _ in
                    pipe.signal() |> castError(MediaResourceDataFetchError.self)
                }, error: { _ in }, completed: {
                    completed += 1
                    disposables[index]?.dispose()
                })
            }
        }
        pipe.putNext(.dataPart(resourceOffset: 0, data: Data(count: count), range: 0 ..< Int64(count), complete: false))
        queue.sync {}
        queue.sync {}
        XCTAssertEqual(completed, count)
        queue.sync { context = nil }
    }
}

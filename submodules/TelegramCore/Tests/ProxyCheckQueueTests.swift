import XCTest
@testable import TelegramCore

final class ProxyCheckQueueTests: XCTestCase {
    func testStartsInListOrderUpToTheLimit() throws {
        var queue = ProxyCheckQueue<String>(limit: 2)
        let first = queue.update(keys: ["a", "b", "c", "d"]).started
        XCTAssertEqual(first.map(\.key), ["a", "b"])
        
        XCTAssertEqual(try XCTUnwrap(queue.finish(first[1])).map(\.key), ["c"])
        XCTAssertEqual(try XCTUnwrap(queue.finish(first[0])).map(\.key), ["d"])
    }
    
    func testEveryKeyIsCheckedOnce() throws {
        let keys = (0 ..< 100).map { $0 }
        var queue = ProxyCheckQueue<Int>(limit: 8)
        var running = queue.update(keys: keys + keys).started
        var checked: [Int] = []
        while !running.isEmpty {
            XCTAssertLessThanOrEqual(running.count, 8)
            let check = running.removeFirst()
            checked.append(check.key)
            running.append(contentsOf: try XCTUnwrap(queue.finish(check)))
        }
        XCTAssertEqual(checked, keys)
        XCTAssertTrue(queue.update(keys: keys).started.isEmpty)
    }
    
    func testFinishingTwiceDoesNotFreeAnotherPlace() throws {
        var queue = ProxyCheckQueue<String>(limit: 1)
        let check = queue.update(keys: ["a", "b", "c"]).started[0]
        XCTAssertEqual(try XCTUnwrap(queue.finish(check)).map(\.key), ["b"])
        XCTAssertNil(queue.finish(check))
    }
    
    func testRemovingARunningKeyFreesItsPlace() {
        var queue = ProxyCheckQueue<String>(limit: 1)
        let check = queue.update(keys: ["a", "b"]).started[0]
        let update = queue.update(keys: ["b"])
        XCTAssertEqual(update.removed, ["a"])
        XCTAssertEqual(update.started.map(\.key), ["b"])
        XCTAssertNil(queue.finish(check))
    }
    
    func testAKeyAddedBackIgnoresItsEarlierCheck() {
        var queue = ProxyCheckQueue<String>(limit: 1)
        let earlier = queue.update(keys: ["a"]).started[0]
        XCTAssertEqual(queue.update(keys: []).removed, ["a"])
        let current = queue.update(keys: ["a"]).started[0]
        XCTAssertNil(queue.finish(earlier))
        XCTAssertNotNil(queue.finish(current))
    }
    
    func testReorderingChangesOnlyWhatWaits() throws {
        var queue = ProxyCheckQueue<String>(limit: 1)
        let check = queue.update(keys: ["a", "b", "c"]).started[0]
        let update = queue.update(keys: ["c", "b", "a"])
        XCTAssertTrue(update.started.isEmpty)
        XCTAssertTrue(update.removed.isEmpty)
        XCTAssertEqual(try XCTUnwrap(queue.finish(check)).map(\.key), ["c"])
    }
}

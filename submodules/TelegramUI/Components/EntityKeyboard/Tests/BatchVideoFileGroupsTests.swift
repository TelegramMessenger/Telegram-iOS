import XCTest
import BatchVideoRendering

final class BatchVideoFileGroupsTests: XCTestCase {
    func testTwoTargetsOfOneKeyShareAGroup() {
        var groups = BatchVideoFileGroups<String>()
        XCTAssertTrue(groups.add(targetId: 1, key: "a"))
        XCTAssertFalse(groups.add(targetId: 2, key: "a"))
        XCTAssertEqual(Set(groups.targets(of: "a")), Set([1, 2]))
        XCTAssertEqual(groups.key(of: 1), "a")
        XCTAssertEqual(groups.key(of: 2), "a")
    }

    func testRemovingTheLastTargetReturnsTheKey() {
        var groups = BatchVideoFileGroups<String>()
        _ = groups.add(targetId: 1, key: "a")
        _ = groups.add(targetId: 2, key: "a")
        XCTAssertNil(groups.remove(targetId: 1))
        XCTAssertEqual(groups.targets(of: "a"), [2])
        XCTAssertNil(groups.key(of: 1))
        XCTAssertEqual(groups.remove(targetId: 2), "a")
        XCTAssertEqual(groups.targets(of: "a"), [])
        XCTAssertNil(groups.key(of: 2))
        // A group emptied and joined again is new.
        XCTAssertTrue(groups.add(targetId: 3, key: "a"))
    }

    func testRemovingAnUnknownTargetIsANoOp() {
        var groups = BatchVideoFileGroups<String>()
        XCTAssertNil(groups.remove(targetId: 7))
        _ = groups.add(targetId: 1, key: "a")
        XCTAssertEqual(groups.remove(targetId: 1), "a")
        XCTAssertNil(groups.remove(targetId: 1))
    }

    func testTargetsOfAnotherKeyAreIndependent() {
        var groups = BatchVideoFileGroups<String>()
        XCTAssertTrue(groups.add(targetId: 1, key: "a"))
        XCTAssertTrue(groups.add(targetId: 2, key: "b"))
        XCTAssertFalse(groups.add(targetId: 3, key: "a"))
        XCTAssertEqual(groups.targets(of: "b"), [2])
        XCTAssertEqual(groups.remove(targetId: 2), "b")
        XCTAssertEqual(Set(groups.targets(of: "a")), Set([1, 3]))
        XCTAssertNil(groups.remove(targetId: 1))
        XCTAssertEqual(groups.remove(targetId: 3), "a")
    }
}

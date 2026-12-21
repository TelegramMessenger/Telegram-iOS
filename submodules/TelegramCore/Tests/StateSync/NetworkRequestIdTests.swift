import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import TelegramApi
@testable import TelegramCore

/// Every request has an id (`NetworkRequestId`, on its `WrappedRequestMetadata`), and the caller learns it through
/// `Network.request(…, started:)` (launch sync time, Part 2): a session reset names the requests it leaves valid by it.
final class NetworkRequestIdTests: StateSyncTestCase {
    func testStartedReportsTheIdTheEngineGets() {
        let reported = Atomic<[NetworkRequestId]>(value: [])
        let disposable = self.network.request(Api.functions.help.test(), started: { id in
            let _ = reported.modify { $0 + [id] }
        }).start()
        defer {
            disposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))

        let sent = self.server.requests.filter { $0.name == Name.helpTest }.map { $0.metadata.requestId }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(reported.with { $0 }, sent, "started reported another id than the engine got, or not once")
    }

    func testTwoRequestsHaveDistinctIds() {
        let first = self.network.request(Api.functions.help.test()).start()
        let second = self.network.request(Api.functions.help.test()).start()
        defer {
            first.dispose()
            second.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2))

        let ids = self.server.requests.filter { $0.name == Name.helpTest }.map { $0.metadata.requestId }
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(Set(ids).count, 2, "two requests share an id: \(ids)")
    }
}

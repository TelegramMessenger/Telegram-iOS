import Foundation
import XCTest
import MtProtoKit
@testable import TelegramCore

/// MtProtoKit's adapter reports, with every session change, the ids of the requests the request service still holds
/// (`pendingRequestMetadata`): the requests the new session will answer (launch sync time, Part 2).
final class MtProtoKitEngineSessionResetTests: XCTestCase {
    private final class RecordingSink: NetworkEngineUpdateSink {
        private(set) var resets: [NetworkSessionResetValidRequests] = []

        func networkSessionDidReset(valid: NetworkSessionResetValidRequests) {
            self.resets.append(valid)
        }

        func networkSessionDidReceive(message: Any) {
        }
    }

    private let first = WrappedRequestMetadata(metadata: "updates.getDifference", tag: nil)
    private let second = WrappedRequestMetadata(metadata: "help.test", tag: nil)

    private func makeService(_ sink: RecordingSink) -> MtProtoKitUpdateSinkService {
        let pending: [Any] = [self.first, "a request made outside TelegramCore", self.second]
        return MtProtoKitUpdateSinkService(sink: sink, pendingRequestMetadata: {
            return pending
        })
    }

    func testANoticeReportsThePendingRequestsIds() {
        let sink = RecordingSink()
        let service = self.makeService(sink)

        service.mtProtoServerDidChangeSession(nil, firstValidMessageId: 4000, otherValidMessageIds: [])

        XCTAssertEqual(sink.resets, [NetworkSessionResetValidRequests(ids: Set([self.first.requestId, self.second.requestId]))])
    }

    func testAClientSideChangeReportsThePendingRequestsIds() {
        let sink = RecordingSink()
        let service = self.makeService(sink)

        service.mtProtoDidChangeSession(nil)

        XCTAssertEqual(sink.resets, [NetworkSessionResetValidRequests(ids: Set([self.first.requestId, self.second.requestId]))])
    }
}

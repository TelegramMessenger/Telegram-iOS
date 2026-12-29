import XCTest
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

final class EngineRequestResultsTests: XCTestCase {
    func testRemovalRefusalsAreScopedAndDoNotRestoreMessages() throws {
        let context = MessagesRemovedContext()
        let id = SparseFixtures.messageId(SparseFixtures.groupId, 10)
        let refusal = EngineMessageRemovalRefusal.deleteMessages(ids: [id])
        context.addIsMessagesDeletedInteractively(ids: [.global(id.id)])
        var events: [EngineMessageRemovalRefusal] = []
        let disposable = context.refusals.signal().start(next: { events.append($0) })
        let error = try XCTUnwrap(MTRpcError(errorCode: 400, errorDescription: "MESSAGE_DELETE_FORBIDDEN"))
        MessagesRemovedContext().reportRefusal(refusal, error: error)
        context.reportRefusal(refusal, error: try XCTUnwrap(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")))
        context.reportRefusal(refusal, error: try XCTUnwrap(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_1")))
        context.reportRefusal(refusal, error: try XCTUnwrap(MTRpcError(errorCode: 400, errorDescription: "TL_PARSE_ERROR")))
        XCTAssertTrue(events.isEmpty)
        context.reportRefusal(refusal, error: error)
        disposable.dispose()
        context.reportRefusal(refusal, error: error)
        XCTAssertEqual(events, [refusal])
        XCTAssertEqual(context.synchronouslyIsMessageDeletedInteractively(ids: [id]), [id])
    }
}

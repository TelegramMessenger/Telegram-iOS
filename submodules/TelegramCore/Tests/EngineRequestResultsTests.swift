import XCTest
import TelegramApi
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

final class EngineRequestResultsTests: XCTestCase {
    func testUsernameFailureIsNotAnInvalidName() {
        XCTAssertEqual(usernameAvailabilityForError("USERNAME_INVALID"), .invalid)
        XCTAssertEqual(usernameAvailabilityForError("USERNAME_OCCUPIED"), .taken)
        XCTAssertEqual(usernameAvailabilityForError("USERNAME_PURCHASE_AVAILABLE"), .purchaseAvailable)
        XCTAssertNil(usernameAvailabilityForError("FLOOD_WAIT_42"))
        XCTAssertNil(usernameAvailabilityForError("INTERNAL"))
        XCTAssertNil(usernameAvailabilityForError(nil))
    }

    func testSearchFailureIsDistinctFromAnEmptyOrSkippedPage() throws {
        let error = try XCTUnwrap(MTRpcError(errorCode: 500, errorDescription: "INTERNAL"))
        var failed: RemoteMessageSearchResult?
        var empty: RemoteMessageSearchResult?
        _ = remoteMessageSearchResult(.fail(error)).start(next: { failed = $0 })
        _ = remoteMessageSearchResult(.single(.messagesNotModified(.init(count: 0)))).start(next: { empty = $0 })
        let main = try XCTUnwrap(empty)
        let migrated = try XCTUnwrap(failed)
        XCTAssertNil(main.including(RemoteMessageSearchResult()).error)
        XCTAssertEqual(main.including(migrated).error, .requestFailed)
        XCTAssertNotNil(main.including(migrated).messages)
        XCTAssertEqual(migrated.including(main).error, .requestFailed)
        XCTAssertNotNil(migrated.including(main).additional)
    }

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

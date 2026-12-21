import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import TelegramApi
@testable import TelegramCore

/// A network whose account is gone (`Network.closeForRemovedAccount`, `NetworkRequestGate`): a request still pending fails
/// once with a definite error, a later one is refused and keeps nothing, and the account record's removal is what closes
/// it. Without it a request nobody could answer any more kept detached work, the network and the account's Postbox alive
/// for good (a history fill's follow-up after a logout).
final class NetworkRequestGateTests: StateSyncTestCase {
    private final class Token {}

    /// Starts `help.test` and records how it ended: its error, or nil while it has not.
    private func startTest(_ ended: Atomic<MTRpcError?>, keeping token: Token? = nil) -> Disposable {
        return self.network.request(Api.functions.help.test()).start(error: { error in
            withExtendedLifetime(token) {
                let _ = ended.swap(error)
            }
        })
    }

    func testAPendingRequestFailsOnceTheAccountIsGone() {
        let ended = Atomic<MTRpcError?>(value: nil)
        let disposable = self.startTest(ended)
        defer {
            disposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        XCTAssertNil(ended.with { $0 }, "the held request ended by itself")

        self.network.closeForRemovedAccount()

        self.fixture.eventually {
            return ended.with { $0 } != nil
        }
        XCTAssertEqual(ended.with { $0 }?.errorCode, 400)
        XCTAssertEqual(ended.with { $0 }?.errorDescription, "ACCOUNT_REMOVED")
        // The server's answer arriving afterwards is not delivered a second time.
        let _ = self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue()))
        self.server.flush()
        XCTAssertEqual(ended.with { $0 }?.errorDescription, "ACCOUNT_REMOVED")
    }

    /// Detached work drops the disposable `start` returns: a refused request then keeps nothing of it.
    func testARequestAfterTheCloseIsRefusedAndKeepsNothing() {
        self.network.closeForRemovedAccount()
        let ended = Atomic<MTRpcError?>(value: nil)
        var token: Token? = Token()
        weak var weakToken = token
        let _ = self.startTest(ended, keeping: token)
        token = nil

        XCTAssertNil(weakToken, "a refused request kept its subscriber")
        XCTAssertNil(ended.with { $0 }, "a refused request completed")
        XCTAssertTrue(self.server.requestNames.isEmpty, "a refused request reached the server: \(self.server.requestNames)")
    }

    /// Work that retries on every error (`retryRequest`), pending when the account goes: its request fails, the retry
    /// sends again, is refused, and the work is let go instead of retrying for good.
    func testARetryingRequestIsLetGo() {
        var token: Token? = Token()
        weak var weakToken = token
        let _ = (self.network.request(Api.functions.help.test()) |> retryRequest).startStandalone(next: { [token] _ in
            withExtendedLifetime(token) {
            }
        })
        token = nil
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        XCTAssertNotNil(weakToken, "the pending work was let go before the close")

        self.network.closeForRemovedAccount()

        self.fixture.eventually(timeout: 5.0) {
            return weakToken == nil
        }
        XCTAssertEqual(self.server.requestNames, [Name.helpTest], "the retry reached the server again")
    }

    func testAWorkersPendingRequestFailsToo() {
        let ended = Atomic<MTRpcError?>(value: nil)
        let disposable = (self.network.background()
        |> take(1)
        |> castError(MTRpcError.self)
        |> mapToSignal { download -> Signal<Api.Bool, MTRpcError> in
            return download.request(Api.functions.help.test())
        }).start(error: { error in
            let _ = ended.swap(error)
        })
        defer {
            disposable.dispose()
        }
        self.fixture.eventually {
            return self.server.workerRequests.contains(where: { $0.name == Name.helpTest })
        }

        self.network.closeForRemovedAccount()

        self.fixture.eventually {
            return ended.with { $0 } != nil
        }
        XCTAssertEqual(ended.with { $0 }?.errorDescription, "ACCOUNT_REMOVED")
    }

    /// The account record's removal closes the network; a record the network never saw (or one still there) does not.
    func testTheRecordsRemovalClosesTheNetwork() {
        guard let accountManager = self.fixture.accountManager else {
            XCTFail("no account manager")
            return
        }
        let id = self.fixture.wait(accountManager.transaction { transaction -> AccountRecordId in
            return transaction.createRecord([])
        }) ?? AccountRecordId(rawValue: 0)
        self.network.closeWhenAccountRecordIsRemoved(accountManager: accountManager, id: id)
        let ended = Atomic<MTRpcError?>(value: nil)
        let disposable = self.startTest(ended)
        defer {
            disposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        // Another record's removal leaves it alone.
        let other = self.fixture.wait(accountManager.transaction { transaction -> AccountRecordId in
            return transaction.createRecord([])
        }) ?? AccountRecordId(rawValue: 0)
        let _ = self.fixture.wait(accountManager.transaction { transaction -> Void in
            transaction.updateRecord(other, { _ in nil })
        })
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertNil(ended.with { $0 }, "another record's removal closed the network")
        XCTAssertFalse(self.network.requestGate.closed)

        let _ = self.fixture.wait(accountManager.transaction { transaction -> Void in
            transaction.updateRecord(id, { _ in nil })
        })

        self.fixture.eventually {
            return ended.with { $0 } != nil
        }
        XCTAssertEqual(ended.with { $0 }?.errorDescription, "ACCOUNT_REMOVED")
        XCTAssertTrue(self.network.requestGate.closed)
    }
}

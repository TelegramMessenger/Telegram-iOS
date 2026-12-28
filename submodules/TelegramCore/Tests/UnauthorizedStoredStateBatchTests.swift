import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramApi
@testable import TelegramCore

final class UnauthorizedStoredStateBatchTests: XCTestCase {
    private var directory: URL!
    private var postboxes: [Postbox] = []

    override func setUpWithError() throws {
        initializeAccountManagement()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("unauthorized-stored-state-" + UUID().uuidString)
    }

    override func tearDownWithError() throws {
        for postbox in postboxes {
            let _ = try value(postbox.transaction { _ in })
            let _ = try value(postbox.mediaBox.storageBox.all())
            let _ = try value(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
        }
        postboxes = []
        Postbox.sharedQueue.sync {}
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func openSharedPostbox(isMainProcess: Bool) throws -> Postbox {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let opened = try value(openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970), isMainProcess: isMainProcess, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
            |> filter { result in
                if case .upgrading = result { return false }
                return true
            })
        guard case let .postbox(postbox) = opened else {
            throw NSError(domain: "UnauthorizedStoredStateBatchTests", code: 1)
        }
        postboxes.append(postbox)
        return postbox
    }

    private func value<T>(_ signal: Signal<T, NoError>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let values = collect(signal)
        return try XCTUnwrap(values.first, file: file, line: line)
    }

    private func collect<T>(_ signal: Signal<T, NoError>) -> [T] {
        let completed = expectation(description: "signal completed")
        let result = Atomic<[T]>(value: [])
        let disposable = signal.start(next: { value in
            let _ = result.modify { $0 + [value] }
        }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [completed], timeout: 15)
        return result.with { $0 }
    }

    private let pushedBatch: [UpdateGroup] = [.withPts(updates: [], users: [], chats: [])]

    private func authorizedState(inner: AuthorizedAccountState.State?) -> AuthorizedAccountState {
        return AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1000)), state: inner, invalidatedChannels: [])
    }

    func testPushedBatchAfterAnotherPostboxStoredAnUnauthorizedStateHasNoInitialState() throws {
        let account = try openSharedPostbox(isMainProcess: true)
        let _ = try value(account.transaction { transaction in
            transaction.setState(self.authorizedState(inner: AuthorizedAccountState.State(pts: 10, qts: 0, date: 100, seq: 1)))
        })
        XCTAssertEqual(collect(initialStateWithUpdateGroups(postbox: account, groups: pushedBatch)).map { $0?.state.pts }, [10])

        let other = try openSharedPostbox(isMainProcess: false)
        let _ = try value(other.transaction { transaction in
            transaction.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, contents: .empty))
        })

        let states = collect(initialStateWithUpdateGroups(postbox: account, groups: pushedBatch))
        XCTAssertEqual(states.count, 1)
        XCTAssertNil(states.first ?? nil)
    }

    func testPushedBatchBeforeTheFirstStateIsStoredHasNoInitialState() throws {
        let account = try openSharedPostbox(isMainProcess: true)
        let _ = try value(account.transaction { transaction in
            transaction.setState(self.authorizedState(inner: nil))
        })

        let states = collect(initialStateWithUpdateGroups(postbox: account, groups: pushedBatch))
        XCTAssertEqual(states.count, 1)
        XCTAssertNil(states.first ?? nil)
    }

    func testPushedBatchWithAnAuthorizedStateBuildsItsInitialState() throws {
        let account = try openSharedPostbox(isMainProcess: true)
        let _ = try value(account.transaction { transaction in
            transaction.setState(self.authorizedState(inner: AuthorizedAccountState.State(pts: 42, qts: 3, date: 200, seq: 7)))
        })

        let states = collect(initialStateWithUpdateGroups(postbox: account, groups: pushedBatch))
        XCTAssertEqual(states.map { $0?.state.pts }, [42])
        XCTAssertEqual(states.map { $0?.state.seq }, [7])
    }
}

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias Z3eWaitFields = [String: Any]

func observeLinkedZ3eContactsWait(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Z3eWaitFields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in try XCTUnwrap(input["replies"] as? [String: [[NSNumber]]]) {
            engine.enqueue(method, replies.map { .value(Data($0.map(\.uint8Value))) })
        }
        let accountPeerId = account.peerId
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
            return true
        })
        var manager: ContactSyncManager? = ContactSyncManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager)
        defer { manager = nil }
        manager?.beginSync(importableContacts: .never())
        func wait(seconds: TimeInterval = 30, _ condition: () -> Bool) throws {
            let deadline = Date(timeIntervalSinceNow: seconds)
            while !condition() {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
        func drain() throws {
            for _ in 0 ..< 5 {
                for _ in 0 ..< 2 {
                    engine.enqueue("help.getNearestDc", [.error("PROBE")])
                    _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
                }
                _ = try host.first(account.postbox.transaction { _ in true })
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        func statuses() -> [[UInt8]] {
            engine.payloads("contacts.getStatuses").map { [UInt8]($0) }
        }
        var firstRequested: CFAbsoluteTime = 0
        var observed: [[[UInt8]]] = []
        for (index, action) in try XCTUnwrap(input["updates"] as? [Z3eWaitFields]).enumerated() {
            let after = try XCTUnwrap(action["secondsAfterFirst"] as? NSNumber).doubleValue
            if after > 0 {
                let target = firstRequested + after
                try wait(seconds: after + 30) { CFAbsoluteTimeGetCurrent() > target }
            }
            account.stateManager.reset()
            try wait { engine.payloads("updates.getDifference").count > index }
            let expected = try XCTUnwrap(action["requests"] as? NSNumber).intValue
            try wait { statuses().count >= expected }
            try drain()
            if index == 0 {
                firstRequested = CFAbsoluteTimeGetCurrent()
            }
            observed.append(statuses())
        }
        output = ["statuses": observed, "differences": engine.payloads("updates.getDifference").count]
    }
    return output
}
#endif

import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox
@testable import TelegramCore
@testable import TelegramCoreRustTests

final class StateObservations: OfflineAccountCase {
    func testSchedule() throws {
        let root = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["TELEGRAM_CORE_TEST_HOME"]))
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("input.json"))) as? [String: Any])
        var trace: [Any] = []
        try withAccount { account, engine in
            if let tag = input["tag"] as? UInt16 {
                let id = MessageId(peerId: account.peerId, namespace: Namespaces.Message.Cloud, id: try XCTUnwrap(input["id"] as? Int32))
                let timestamp = try XCTUnwrap(input["timestamp"] as? Int32)
                let sibling = try XCTUnwrap(input["sibling"] as? Int32)
                let deadline = try XCTUnwrap(input["siblingTimestamp"] as? Int32)
                let existed = try first(account.postbox.transaction { tx -> Bool? in
                    guard let storage = Mirror(reflecting: tx).descendant("postbox", "some") as? PostboxImpl else { return nil }
                    var operations: [TimestampBasedMessageAttributesOperation] = []
                    storage.timestampBasedMessageAttributesTable.set(tag: tag, id: id, timestamp: timestamp, operations: &operations)
                    storage.timestampBasedMessageAttributesTable.set(tag: tag, id: MessageId(peerId: id.peerId, namespace: id.namespace, id: sibling), timestamp: deadline, operations: &operations)
                    return tx.getMessage(id) != nil
                })
                trace.append(try XCTUnwrap(existed))
                let view = account.postbox.timestampBasedMessageAttributesView(tag: tag)
                let entry = try XCTUnwrap(first(view).head)
                trace.append([Int(entry.tag), Int(entry.messageId.id), Int(entry.timestamp)])
                let worker = managedAutoremoveMessageOperations(network: account.network, postbox: account.postbox, isRemove: tag == 0).start()
                defer { worker.dispose() }
                let next = try XCTUnwrap(first(view |> filter { $0.head?.messageId != id }).head)
                trace.append([Int(next.tag), Int(next.messageId.id), Int(next.timestamp)])
                trace.append(try first(account.postbox.transaction { $0.getMessage(id) != nil }))
            } else {
                let context = SimBindStateContext(network: account.network, postbox: account.postbox, accountPeerId: account.peerId, applicationInForeground: .single(false), timings: SimBindTimings(), now: { 1_000_000 })
                let queue = context.queueForTesting
                let reporter = SimBindReporter(queue: queue, context: context, network: account.network, postbox: account.postbox, accountPeerId: account.peerId)
                for action in try XCTUnwrap(input["actions"] as? [String]) {
                    queue.sync {
                        if action == "apply" { reporter.stateApplied() }
                        if action == "foreground" { reporter.foreground() }
                        trace.append([reporter.reportInFlight, engine.payloads("account.reportSimStatus").count] as [Any])
                    }
                }
                withExtendedLifetime(context) {}
            }
        }
        try JSONSerialization.data(withJSONObject: trace).write(to: root.appendingPathComponent("observed.json"))
    }
}

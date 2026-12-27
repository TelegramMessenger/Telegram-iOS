import XCTest
@testable import TelegramCore

final class WidgetPollingTests: XCTestCase {
    func testWidgetPublicDataPolling() throws {
        try replay("widget-polling") { input in
            func time(_ action: WidgetPublicDataPollingState.Action) -> Any {
                if case let .pollAt(timestamp) = action { return timestamp }
                return NSNull()
            }

            let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
            func messageId(_ step: [String: Any]) -> EngineMessage.Id {
                return EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: step["message"] as! Int32)
            }

            var state = WidgetPublicDataPollingState()
            var observations: [Any] = []
            for step in input["steps"] as! [[String: Any]] {
                let operation = step["op"] as! String
                if operation == "unregister" {
                    observations.append(time(state.unregister(token: Int(step["token"] as! String)!)))
                    continue
                }
                let widget = Int64(step["widget"] as! String)!
                let hash = (step["hash"] as? String).map { Int64($0)! }
                let data = (step["data"] as? String).map { Data(base64Encoded: $0)! }
                switch operation {
                case "register":
                    let result = state.register(widgetId: widget, messageId: messageId(step), messageHash: hash, messageData: data, now: step["now"] as! Double)
                    observations.append([String(result.token), time(result.action), result.writeLatest] as [Any])
                case "registerUnknown":
                    let result = state.register(widgetId: widget, messageId: messageId(step), now: step["now"] as! Double)
                    observations.append([String(result.token), time(result.action)] as [Any])
                case "start":
                    state.pollStarted(widgetId: widget)
                case "answer":
                    let result = state.answered(widgetId: widget, hash: hash, data: data, period: step["period"] as! Int32, now: step["now"] as! Double)
                    observations.append([result.write.map(\.id), time(result.next)] as [Any])
                case "fail":
                    observations.append(time(state.failed(widgetId: widget, now: step["now"] as! Double)))
                case "inspect":
                    let carrier = state.carrier(widgetId: widget).map { $0.id as Any } ?? NSNull()
                    let currentData = state.latestData(widgetId: widget).map { $0.base64EncodedString() as Any } ?? NSNull()
                    observations.append([carrier, String(state.hash(widgetId: widget)), currentData] as [Any])
                default:
                    XCTFail("Unexpected widget polling operation: \(operation)")
                }
            }
            return observations
        }
    }
}

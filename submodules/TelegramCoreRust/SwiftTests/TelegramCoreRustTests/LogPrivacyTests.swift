import Postbox
import XCTest
@testable import TelegramCore

private func appLogTime(_ value: Any) throws -> Double {
    if let time = value as? Double { return time }
    switch value as? String {
    case "nan": return .nan
    case "inf": return .infinity
    case "-inf": return -.infinity
    default: return try XCTUnwrap(value as? Double)
    }
}

private func appLogStoredResult(_ input: [String: Any]) throws -> [String: Any] {
    var stored = input
    if var content = input["c"] as? [String: Any], let peer = content["p"] as? String, let id = Int64(peer) {
        content["p"] = id
        stored["c"] = content
    }
    let data = try JSONSerialization.data(withJSONObject: stored)
    let decoded = try JSONDecoder().decode(SynchronizeAppLogEventsOperation.self, from: data)
    let encoder = PostboxEncoder()
    decoded.encode(encoder)
    let operation = SynchronizeAppLogEventsOperation(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    let encoded = try JSONEncoder().encode(operation)
    var result = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    if var content = result["c"] as? [String: Any], let peer = content["p"] as? NSNumber {
        content["p"] = String(peer.int64Value)
        result["c"] = content
    }
    return ["stored": result, "bytes": try XCTUnwrap(appLogEventSize(operation))]
}

final class LogPrivacyTests: XCTestCase {
    func testAppLogEvents() throws {
        try replay("app-log") { input in
            switch input["operation"] as? String {
            case "limits":
                return ["eventBytes": AppLogEventLimits.eventBytes, "queueCount": AppLogEventLimits.queueCount, "queueBytes": AppLogEventLimits.queueBytes, "lifetime": AppLogEventLimits.lifetime, "futureTolerance": AppLogEventLimits.futureTolerance, "requestTimeout": AppLogEventLimits.requestTimeout] as [String: Any]
            case "accepts":
                let time = try appLogTime(XCTUnwrap(input["time"]))
                let now = try appLogTime(XCTUnwrap(input["now"]))
                let bytes = try XCTUnwrap(input["bytes"] as? Int)
                return AppLogEventLimits.accepts(time: time, now: now, bytes: bytes)
            case "stored":
                let stored = try XCTUnwrap(input["stored"] as? [String: Any])
                do { return try appLogStoredResult(stored) }
                catch DecodingError.typeMismatch(_, _) { return ["error": "typeMismatch"] }
            case "payloadSize":
                let payload = String(repeating: "a", count: try XCTUnwrap(input["length"] as? Int))
                let operation = SynchronizeAppLogEventsOperation(content: .add(time: 100000, type: "app.foreground", peerId: nil, data: .string(payload)), collectionId: "session-a")
                let bytes = try XCTUnwrap(appLogEventSize(operation))
                return ["bytes": bytes, "accepted": AppLogEventLimits.accepts(time: 100000, now: 100000, bytes: bytes)] as [String: Any]
            case "unencodable":
                let time = try appLogTime(XCTUnwrap(input["time"]))
                let operation = SynchronizeAppLogEventsOperation(content: .add(time: time, type: "app.foreground", peerId: nil, data: .null))
                return appLogEventSize(operation).map { $0 as Any } ?? NSNull()
            default:
                XCTFail("Unknown app log operation")
                return NSNull()
            }
        }
    }

    func testCollectionAuthorizationIsScopedAndRevocable() {
        let owner = NSObject()
        let otherOwner = NSObject()
        var purges: [String] = []
        let first = AppLogEventCollection.makeContext(owner: owner) { purges.append("first") }
        XCTAssertEqual(AppLogEventCollection.currentIdentifier(owner: owner), first.identifier)
        XCTAssertTrue(AppLogEventCollection.allows(owner: owner, identifier: first.identifier))
        XCTAssertFalse(AppLogEventCollection.allows(owner: otherOwner, identifier: first.identifier))
        XCTAssertEqual(AppLogEventCollection.perform(owner: owner, identifiers: [first.identifier]) { 1 }, 1)
        XCTAssertNil(AppLogEventCollection.perform(owner: owner, identifiers: []) { 1 })

        let replacement = AppLogEventCollection.makeContext(owner: owner) { purges.append("replacement") }
        XCTAssertEqual(purges, ["first", "first", "replacement"])
        XCTAssertEqual(AppLogEventCollection.currentIdentifier(owner: owner), replacement.identifier)
        XCTAssertFalse(AppLogEventCollection.allows(owner: owner, identifier: first.identifier))
        XCTAssertNil(AppLogEventCollection.perform(owner: owner, identifiers: [replacement.identifier, first.identifier]) { 1 })

        first.invalidate()
        XCTAssertTrue(AppLogEventCollection.allows(owner: owner, identifier: replacement.identifier))
        replacement.invalidate()
        replacement.invalidate()
        XCTAssertNil(AppLogEventCollection.currentIdentifier(owner: owner))
        XCTAssertFalse(AppLogEventCollection.allows(owner: owner, identifier: replacement.identifier))
        XCTAssertEqual(purges, ["first", "first", "replacement", "replacement"])
    }
}

#if RUST_REFERENCE
import Foundation
import XCTest
@testable import TelegramCore

final class RustReferenceBridge: OfflineAccountCase {
    func testExchange() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["TELEGRAM_CORE_EXCHANGE"], let suite = env["TELEGRAM_CORE_SUITE"] else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let data = try Data(contentsOf: folder.appendingPathComponent("inputs.json"))
        guard let inputs = try JSONSerialization.jsonObject(with: data) as? [[String: Any]], !inputs.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let observe: ([String: Any]) throws -> Any
        switch suite {
        case "composer": observe = observeComposer
        case "reply-record": observe = observeReplyRecord
        case "secret-state": observe = observeSecretState
        case "suggested-post": observe = observeSuggestedPost
        default: throw CocoaError(.featureUnsupported)
        }
        let observations = try inputs.map(observe)
        let output = try JSONSerialization.data(withJSONObject: observations)
        try output.write(to: folder.appendingPathComponent("outputs.json"), options: .atomic)
    }
}
#endif

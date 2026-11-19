import Foundation
import XCTest
@testable import TelegramVoip

// Debug builds capture real broadcast parts (the decoders' fixtures) from a launch argument as well as from the
// environment.
final class NetworkBroadcastPartSourceTests: XCTestCase {
    #if DEBUG
    func testTheCaptureLaunchArgument() {
        XCTAssertFalse(NetworkBroadcastPartSource.capturesParts(environment: [:], arguments: ["Telegram"]))
        XCTAssertTrue(NetworkBroadcastPartSource.capturesParts(environment: ["TG_BROADCAST_PART_CAPTURE": "1"], arguments: ["Telegram"]))
        XCTAssertTrue(NetworkBroadcastPartSource.capturesParts(environment: [:], arguments: ["Telegram", "-broadcastPartCapture"]))
    }
    #endif
}

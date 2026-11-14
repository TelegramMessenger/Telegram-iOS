import Foundation
import XCTest

@testable import MessageWidget
import WidgetExtensionProtocol

/// The runtime extension's host in a process that has no extension (this test bundle's host): every request ends within
/// its timeout with the host's own error, and once the extension is known to be missing, at once.
@available(iOS 26.0, *)
final class MessageWidgetExtensionHostTests: XCTestCase {
    func testWithoutTheExtensionARequestEndsWithinItsTimeoutThenAtOnce() async throws {
        let started = Date()
        do {
            _ = try await MessageWidgetExtensionHost.shared.send(.ping, timeout: 0.3)
            XCTFail("answered without an extension")
        } catch let error as MessageWidgetExtensionError {
            XCTAssertTrue(error == .timedOut || error == .unavailable, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.8)

        // Discovery gives up after its own poll; from then on the host knows there is no extension.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let again = Date()
        do {
            _ = try await MessageWidgetExtensionHost.shared.send(.ping, timeout: 2.0)
            XCTFail("answered without an extension")
        } catch let error as MessageWidgetExtensionError {
            XCTAssertEqual(error, .unavailable)
        }
        XCTAssertLessThan(Date().timeIntervalSince(again), 0.3)
    }
}

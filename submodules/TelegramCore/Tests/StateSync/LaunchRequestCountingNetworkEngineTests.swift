import Foundation
import XCTest
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// The launch request counter (`LaunchRequestCountingNetworkEngine`, installed with `TG_LAUNCH_SYNC_REQUESTS=1`): every
/// request sent before the title clears, by method.
final class LaunchRequestCountingNetworkEngineTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // The timeline logs: the process's shared logger, as the state-sync fixture sets it.
        Logger.setSharedLogger(StateSyncFixture.logger)
    }

    private func send(_ network: Network, file: StaticString = #filePath, line: UInt = #line) {
        let answered = DispatchSemaphore(value: 0)
        let disposable = network.request(Api.functions.updates.getState()).start(next: { _ in
            answered.signal()
        }, error: { _ in
            answered.signal()
        })
        XCTAssertEqual(answered.wait(timeout: .now() + 10.0), .success, "no answer", file: file, line: line)
        disposable.dispose()
    }

    func testRequestsSentBeforeTheTitleAreCountedByMethod() {
        let server = ScriptedServer()
        let timeline = LaunchSyncTimeline(label: "test")
        timeline.startCountingRequests()
        let network = Network.makeForTesting(engine: LaunchRequestCountingNetworkEngine(engine: server, timeline: timeline), basePath: NSTemporaryDirectory() + "/launch-counter-\(UUID().uuidString)", encryptionProvider: UnusedEncryptionProvider())
        network.shouldKeepConnection.set(.single(true))
        for _ in 0 ..< 3 {
            server.on(StateSyncRequestName.getState, .result(StateSyncApi.state(pts: 1, date: 1, seq: 1)))
        }

        self.send(network)
        self.send(network)
        timeline.mark(.titleCleared)
        self.send(network)

        let record = timeline.record
        let title = Int(((record.marks[.titleCleared]! - record.processStart) * 1000.0 + 0.5).rounded(.down))
        XCTAssertEqual(record.summaryLine(), "test summary path=- polls=0 requestsBeforeTitle=2 methods=updates.getState:2 marks=titleCleared:+\(title) p=\(record.processStartMilliseconds)")
    }
}

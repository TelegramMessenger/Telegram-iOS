import XCTest
@testable import TelegramCore

/// The unread counters' machine through the bindings (unread counters plan 3, Task 7): a key coming on screen starts the
/// quiet and cap timers; the quiet timer asks it, in one confirmation.
final class LeanCountersBindingsTests: XCTestCase {
    func testArrivalsAreAskedAfterTheQuietTimer() {
        let machine = syncCoreCountersInitial()
        let key = SyncCoreCountersKey(peer: 1, thread: nil, kind: .mention)
        let arrived = syncCoreCountersStep(machine, .visible(keys: [key]))
        guard arrived.count == 2, case let .startTimer(quiet, quietMillis) = arrived[0], case let .startTimer(_, capMillis) = arrived[1] else {
            XCTFail("expected the quiet and cap timers, got \(arrived)")
            return
        }
        XCTAssertEqual(quietMillis, 300)
        XCTAssertEqual(capMillis, 1000)

        let fired = syncCoreCountersStep(machine, .timerFired(token: quiet))
        guard fired.count == 1, case let .send(_, request) = fired[0], case let .confirm(keys) = request else {
            XCTFail("expected one confirmation, got \(fired)")
            return
        }
        XCTAssertEqual(keys.count, 1)
        XCTAssertEqual(keys.first?.peer, 1)
        XCTAssertNil(keys.first?.thread)
    }
}

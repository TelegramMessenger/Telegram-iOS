import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// Turning Stealth Mode on and buying more of it, against a scripted server.
final class StoryStealthModeTests: StateSyncTestCase {
    private let method = "stories.activateStealthMode"

    private var queue: Queue!
    private var purchase: StoryStealthPurchase!
    /// The Stars taken off the shown balance, one entry per purchase.
    private let spent = Atomic<[Int64]>(value: [])

    override func tearDown() {
        self.purchase = nil
        self.queue = nil
        super.tearDown()
    }

    private func launch() {
        self.launchIdle()
        let queue = Queue(name: "StoryStealthModeTests")
        self.queue = queue
        let spent = self.spent
        self.purchase = makeStoryStealthPurchase(queue: queue, postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, starsSpent: { stars in
            _ = spent.modify { $0 + [stars] }
        })
    }

    private var now: Int32 {
        return Int32(Date().timeIntervalSince1970)
    }

    private func answer(activeUntil: Int32?, cooldownUntil: Int32?, and other: [Api.Update] = []) -> ScriptedAnswer {
        let mode: Api.StoriesStealthMode = .storiesStealthMode(.init(flags: (activeUntil != nil ? 1 << 0 : 0) | (cooldownUntil != nil ? 1 << 1 : 0), activeUntilDate: activeUntil, cooldownUntilDate: cooldownUntil))
        return .result(StateSyncApi.updates([.updateStoriesStealthMode(.init(stealthMode: mode))] + other, date: self.baseDate + 2, seq: 0))
    }

    private var state: Stories.StealthModeState {
        return self.fixture.transaction { _internal_getStoryConfigurationState(transaction: $0).stealthModeState } ?? Stories.StealthModeState(activeUntilTimestamp: -1, cooldownUntilTimestamp: -1)
    }

    private func store(activeUntil: Int32?, cooldownUntil: Int32?) {
        self.fixture.transaction { transaction -> Void in
            _internal_setStoryConfigurationState(transaction: transaction, state: Stories.ConfigurationState(stealthModeState: Stories.StealthModeState(activeUntilTimestamp: activeUntil, cooldownUntilTimestamp: cooldownUntil)))
        }
    }

    private struct Sent: Equatable {
        let flags: Int32
        let stars: Int64?
        let randomId: Int64?
    }

    private var sent: [Sent] {
        return self.server.requests.filter { $0.name == self.method }.map { request in
            func value<T: FixedWidthInteger>(at offset: Int, _ type: T.Type) -> T {
                return request.payload.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
            }
            // The constructor, the flags, then the two longs.
            let flags = value(at: 4, Int32.self)
            let isPaid = request.payload.count >= 24
            return Sent(flags: flags, stars: isPaid ? value(at: 8, Int64.self) : nil, randomId: isPaid ? value(at: 16, Int64.self) : nil)
        }
    }

    private enum Outcome: Equatable {
        case completed
        case failed(StoryStealthModeError)
    }

    private final class Recorder {
        let outcome = Atomic<Outcome?>(value: nil)
        var disposable: Disposable?
    }

    private func start(_ signal: Signal<Never, StoryStealthModeError>) -> Recorder {
        let recorder = Recorder()
        let outcome = recorder.outcome
        recorder.disposable = signal.start(error: { _ = outcome.swap(.failed($0)) }, completed: { _ = outcome.swap(.completed) })
        return recorder
    }

    private func outcome(_ signal: Signal<Never, StoryStealthModeError>, file: StaticString = #filePath, line: UInt = #line) -> Outcome? {
        let recorder = self.start(signal)
        self.fixture.eventually(file: file, line: line) { recorder.outcome.with { $0 } != nil }
        return recorder.outcome.with { $0 }
    }

    private func enable() -> Signal<Never, StoryStealthModeError> {
        return _internal_enableStoryStealthMode(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager)
    }

    private var isRunning: Bool {
        let hasEnded = Atomic<Bool>(value: false)
        let disposable = self.purchase.running().start(completed: { let _ = hasEnded.swap(true) })
        defer { disposable.dispose() }
        self.queue.sync {}
        return !hasEnded.with { $0 }
    }

    // MARK: - Free

    func testFreeActivationStoresWhatTheServerSays() {
        self.launch()
        let now = self.now
        self.server.on(self.method, self.answer(activeUntil: now + 777, cooldownUntil: now + 8888))
        XCTAssertEqual(self.outcome(self.enable()), .completed)
        XCTAssertEqual(self.sent, [Sent(flags: 3, stars: nil, randomId: nil)])
        XCTAssertEqual(self.state, Stories.StealthModeState(activeUntilTimestamp: now + 777, cooldownUntilTimestamp: now + 8888))
    }

    func testARefusalTurnsNothingOn() {
        self.launch()
        self.fixture.seedAppConfiguration(["stories_stealth_future_period": 1500.0, "stories_stealth_cooldown_period": 10800.0])
        self.server.on(self.method, .error(code: 400, text: "PREMIUM_ACCOUNT_REQUIRED"))
        XCTAssertEqual(self.outcome(self.enable()), .failed(.premiumRequired))
        XCTAssertEqual(self.state, Stories.StealthModeState(activeUntilTimestamp: nil, cooldownUntilTimestamp: nil))
        XCTAssertEqual(self.sent.count, 1)
    }

    func testStarsNeededAndTheCooldownIsKnown() {
        self.launch()
        self.server.on(self.method, .error(code: 420, text: "FLOOD_WAIT_9250_OR_STARS_100"))
        let before = self.now
        XCTAssertEqual(self.outcome(self.enable()), .failed(.starsNeeded(stars: 100, seconds: 9250)))
        XCTAssertEqual(self.sent.count, 1, "a flood wait is an answer, not something to wait out")
        let cooldown = self.state.cooldownUntilTimestamp ?? 0
        XCTAssertTrue((before + 9250 ... self.now + 9250).contains(cooldown), "\(cooldown)")
        XCTAssertNil(self.state.activeUntilTimestamp)

        self.server.on(self.method, .error(code: 420, text: "FLOOD_WAIT_60"))
        XCTAssertEqual(self.outcome(self.enable()), .failed(.wait(seconds: 60)))
    }

    func testARefusalWhileTheModeIsOnKeepsItsState() {
        self.launch()
        let now = self.now
        self.store(activeUntil: now + 500, cooldownUntil: now + 5000)
        self.server.on(self.method, .error(code: 420, text: "FLOOD_WAIT_500_OR_STARS_100"))
        XCTAssertEqual(self.outcome(self.enable()), .failed(.starsNeeded(stars: 100, seconds: 500)))
        XCTAssertEqual(self.state, Stories.StealthModeState(activeUntilTimestamp: now + 500, cooldownUntilTimestamp: now + 5000))
    }

    // MARK: - Purchase

    func testAPurchase() {
        self.launch()
        let now = self.now
        self.store(activeUntil: now + 200, cooldownUntil: now + 5000)
        self.server.on(self.method, self.answer(activeUntil: now + 1700, cooldownUntil: now + 5000))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        XCTAssertEqual(self.sent.count, 1)
        XCTAssertEqual(self.sent.first?.flags, (1 << 1) | (1 << 2) | (1 << 3), "the next views, the Stars, the id; never the past views")
        XCTAssertEqual(self.sent.first?.stars, 100)
        XCTAssertNotEqual(self.sent.first?.randomId ?? 0, 0)
        XCTAssertEqual(self.state, Stories.StealthModeState(activeUntilTimestamp: now + 1700, cooldownUntilTimestamp: now + 5000))
        XCTAssertFalse(self.isRunning)
    }

    // The server's answer names no balance today, so the app takes the price off the one it shows, once.
    func testThePriceIsTakenOffTheShownBalanceOnce() {
        self.launch()
        let now = self.now
        self.server.on(self.method, .error(code: 500, text: "INTERNAL"))
        self.server.on(self.method, self.answer(activeUntil: now + 1500, cooldownUntil: nil))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        XCTAssertEqual(self.spent.with { $0 }, [100])
    }

    func testABalanceInTheAnswerIsTheBalance() {
        self.launch()
        let now = self.now
        self.server.on(self.method, self.answer(activeUntil: now + 1500, cooldownUntil: nil, and: [.updateStarsBalance(.init(balance: .starsAmount(.init(amount: 900, nanos: 0))))]))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        XCTAssertEqual(self.spent.with { $0 }, [])
    }

    func testARefusalAndAFreeActivationCostNothing() {
        self.launch()
        let now = self.now
        self.server.on(self.method, .error(code: 400, text: "BALANCE_TOO_LOW"))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .failed(.balanceTooLow))
        self.server.on(self.method, self.answer(activeUntil: now + 1500, cooldownUntil: now + 9000))
        XCTAssertEqual(self.outcome(self.enable()), .completed)
        XCTAssertEqual(self.spent.with { $0 }, [])
    }

    // Accepted without `updateStoriesStealthMode`: the time bought is added to what is left of the old one.
    func testAPurchaseAcceptedWithoutATimeAddsItsMinutes() {
        self.launch()
        self.fixture.seedAppConfiguration(["stories_stealth_future_period": 1500.0, "stories_stealth_cooldown_period": 10800.0])
        let now = self.now
        self.store(activeUntil: now + 200, cooldownUntil: now + 5000)
        self.server.on(self.method, .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        XCTAssertEqual(self.state, Stories.StealthModeState(activeUntilTimestamp: now + 1700, cooldownUntilTimestamp: now + 5000), "the cooldown is the free activation's")
        XCTAssertEqual(self.spent.with { $0 }, [100])

        // From the cooldown it starts now, not when the last one ended.
        self.store(activeUntil: now - 1000, cooldownUntil: now + 5000)
        self.server.on(self.method, .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        let activeUntil = self.state.activeUntilTimestamp ?? 0
        XCTAssertTrue((now + 1500 ... self.now + 1500).contains(activeUntil), "\(activeUntil - now)")
    }

    func testAnotherPriceIsAnAnswerAndTheNextPurchasePaysIt() {
        self.launch()
        let now = self.now
        self.store(activeUntil: now + 200, cooldownUntil: now + 5000)
        self.server.on(self.method, .error(code: 420, text: "FLOOD_WAIT_200_OR_STARS_150"))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .failed(.starsNeeded(stars: 150, seconds: 200)))
        XCTAssertEqual(self.sent.count, 1, "a price the user has not seen is never paid")
        XCTAssertEqual(self.state, Stories.StealthModeState(activeUntilTimestamp: now + 200, cooldownUntilTimestamp: now + 5000))
        XCTAssertEqual(self.spent.with { $0 }, [])
        self.server.on(self.method, self.answer(activeUntil: now + 1700, cooldownUntil: now + 5000))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 150)), .completed)
        XCTAssertEqual(self.sent.last?.stars, 150)
        XCTAssertEqual(self.spent.with { $0 }, [150])
    }

    func testALostAnswerIsAskedAgainWithTheSameId() {
        self.launch()
        let now = self.now
        self.server.on(self.method, .error(code: 500, text: "INTERNAL"))
        self.server.on(self.method, .error(code: 400, text: "FORM_EXPIRED"))
        self.server.on(self.method, self.answer(activeUntil: now + 1500, cooldownUntil: nil))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        XCTAssertEqual(self.sent.count, 3)
        XCTAssertEqual(Set(self.sent.map { $0.randomId }).count, 1)
        XCTAssertEqual(self.state.activeUntilTimestamp, now + 1500)
    }

    func testAFormThatStaysExpiredEnds() {
        self.launch()
        self.server.always(self.method, { _ in .error(code: 400, text: "FORM_EXPIRED") })
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .failed(.generic))
        XCTAssertEqual(Set(self.sent.map { $0.randomId }).count, 1)
        XCTAssertFalse(self.isRunning, "a new purchase is possible")
    }

    func testTwoTapsAreOnePurchase() {
        self.launch()
        let now = self.now
        self.server.on(self.method, .hold)
        let first = self.start(self.purchase.buy(stars: 100))
        self.fixture.eventually { self.sent.count == 1 }
        XCTAssertTrue(self.isRunning)
        let second = self.start(self.purchase.buy(stars: 100))
        self.queue.sync {}
        self.server.release(self.method, with: self.answer(activeUntil: now + 1500, cooldownUntil: nil))
        self.fixture.eventually { first.outcome.with { $0 } != nil && second.outcome.with { $0 } != nil }
        XCTAssertEqual(first.outcome.with { $0 }, .completed)
        XCTAssertEqual(second.outcome.with { $0 }, .completed)
        XCTAssertEqual(self.sent.count, 1)
    }

    func testDroppingTheSignalKeepsThePurchase() {
        self.launch()
        let now = self.now
        self.server.on(self.method, .hold)
        let recorder = self.start(self.purchase.buy(stars: 100))
        self.fixture.eventually { self.sent.count == 1 }
        recorder.disposable?.dispose()
        self.queue.sync {}
        self.server.release(self.method, with: self.answer(activeUntil: now + 1500, cooldownUntil: nil))
        self.fixture.eventually { self.state.activeUntilTimestamp == now + 1500 }
        self.fixture.eventually { !self.isRunning }
        XCTAssertNil(recorder.outcome.with { $0 })
    }

    func testARequestThatFailsAtOnceIsNoSuccess() {
        self.launch()
        let purchase = StoryStealthPurchase(queue: self.queue, request: { _, _ in .fail(.balanceTooLow) })
        XCTAssertEqual(self.outcome(purchase.buy(stars: 100)), .failed(.balanceTooLow))
    }

    // A sheet opened again while its purchase runs waits for that one, and can never start another.
    func testTheRunningPurchaseCanBeJoined() {
        self.launch()
        let now = self.now
        let answers = Atomic<[StoryStealthModeError?]>(value: [])
        XCTAssertFalse(self.isRunning)
        XCTAssertEqual(self.sent.count, 0, "asking for a running purchase does not start one")
        self.server.on(self.method, .hold)
        let first = self.start(self.purchase.buy(stars: 100))
        self.fixture.eventually { self.sent.count == 1 }
        let disposable = self.purchase.running().start(next: { answer in let _ = answers.modify { $0 + [answer] } })
        defer { disposable.dispose() }
        self.queue.sync {}
        XCTAssertEqual(answers.with { $0 }, [])
        self.server.release(self.method, with: self.answer(activeUntil: now + 1500, cooldownUntil: nil))
        self.fixture.eventually { first.outcome.with { $0 } == .completed && answers.with { $0 }.count == 1 }
        XCTAssertEqual(answers.with { $0 }, [nil])
        XCTAssertEqual(self.sent.count, 1)
    }

    func testTheNextPurchaseHasANewId() {
        self.launch()
        let now = self.now
        self.server.on(self.method, .error(code: 400, text: "CHARGE_ALREADY_REFUNDED"))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .failed(.generic))
        self.server.on(self.method, .error(code: 400, text: "BALANCE_TOO_LOW"))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .failed(.balanceTooLow))
        XCTAssertNil(self.state.activeUntilTimestamp)
        self.server.on(self.method, self.answer(activeUntil: now + 1500, cooldownUntil: nil))
        XCTAssertEqual(self.outcome(self.purchase.buy(stars: 100)), .completed)
        XCTAssertEqual(Set(self.sent.map { $0.randomId }).count, 3)
    }

    // MARK: - Configuration

    func testConfiguration() {
        func configuration(_ data: [String: Any]) -> StoryStealthModeConfiguration {
            return StoryStealthModeConfiguration.with(appConfiguration: AppConfiguration(data: JSON(dictionary: data), hash: 0))
        }
        XCTAssertEqual(configuration(["stories_stealth_past_period": 600.0, "stories_stealth_future_period": 1800.0, "stories_stealth_stars_amount": 100.0]), StoryStealthModeConfiguration(pastPeriod: 600, futurePeriod: 1800, stars: 100))
        XCTAssertEqual(configuration([:]), StoryStealthModeConfiguration(pastPeriod: 300, futurePeriod: 1500, stars: nil))
        XCTAssertNil(configuration(["stories_stealth_stars_amount": 0.0]).stars)
    }
}

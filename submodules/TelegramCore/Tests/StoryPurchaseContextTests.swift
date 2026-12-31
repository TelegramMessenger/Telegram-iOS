import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

/// A bought story waits for its media: first for the server's update, then by asking until the story is unlocked.
final class StoryPurchaseContextTests: XCTestCase {
    private let id = StoryId(peerId: PaidStoryFixtures.peer(8), id: 1)

    /// What the context sees of the world: whether the story is unlocked, and an answer to each request.
    private final class World {
        let unlocked = ValuePromise<Bool>(ignoreRepeated: false)
        let requests = Atomic<Int>(value: 0)
        let stores = Atomic<[Set<StoryId>]>(value: [])
        let awaiting = Atomic<[Set<StoryId>]>(value: [])
        /// What a request does: nil keeps it unanswered.
        var answer: (Int) -> Signal<Never, StoryUnlockError>? = { _ in nil }
        private var disposable: Disposable?

        func makeContext(stored: Set<StoryId> = []) -> StoryPurchaseContext {
            let context = StoryPurchaseContext(stored: .single(stored), store: { [stores] ids in
                let _ = stores.modify { $0 + [ids] }
            }, delays: [0.05, 0.05], isUnlocked: { [unlocked] _ in
                return unlocked.get()
            }, request: { [weak self] _ in
                guard let self else {
                    return .never()
                }
                let index = self.requests.modify { $0 + 1 }
                return self.answer(index) ?? .never()
            })
            self.disposable = context.awaiting.start(next: { [awaiting] ids in
                let _ = awaiting.modify { $0 + [ids] }
            })
            return context
        }

        var requestCount: Int {
            return self.requests.with { $0 }
        }

        var isAwaiting: Bool {
            return !(self.awaiting.with { $0.last } ?? []).isEmpty
        }

        deinit {
            self.disposable?.dispose()
        }
    }

    private func eventually(_ message: String, timeout: Double = 5.0, file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while !predicate() {
            if CFAbsoluteTimeGetCurrent() > deadline {
                return XCTFail(message, file: file, line: line)
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
        }
    }

    /// Long enough for several of the context's delays: for what must not happen.
    private func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
    }

    func testItWaitsForTheUpdateBeforeAsking() {
        let world = World()
        world.unlocked.set(false)
        let context = world.makeContext()
        context.purchased(self.id)
        self.eventually("the bought story is not awaited") { world.isAwaiting }
        world.unlocked.set(true)
        self.eventually("the unlocked story is still awaited") { !world.isAwaiting }
        self.settle()
        XCTAssertEqual(world.requestCount, 0)
        withExtendedLifetime(context) {}
    }

    func testItAsksWhenNoUpdateComes() {
        let world = World()
        world.unlocked.set(false)
        let context = world.makeContext()
        context.purchased(self.id)
        self.eventually("no request was made") { world.requestCount == 1 }
        // The request is not answered: nothing else is asked meanwhile.
        self.settle()
        XCTAssertEqual(world.requestCount, 1)
        XCTAssertTrue(world.isAwaiting)
        withExtendedLifetime(context) {}
    }

    func testItKeepsAskingWhileTheAnswerIsStillLocked() {
        let world = World()
        world.unlocked.set(false)
        world.answer = { _ in .complete() }
        let context = world.makeContext()
        context.purchased(self.id)
        self.eventually("the asking stopped") { world.requestCount >= 3 }
        XCTAssertTrue(world.isAwaiting)
        withExtendedLifetime(context) {}
    }

    func testALockedAnswerAfterTheUnlockIsAskedAgain() {
        let world = World()
        world.unlocked.set(false)
        world.answer = { [unlocked = world.unlocked] _ in
            return Signal { subscriber in
                unlocked.set(true)
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
        let context = world.makeContext()
        context.purchased(self.id)
        world.unlocked.set(true)
        self.eventually("the update did not end the wait") { world.awaiting.with { $0.contains([self.id]) } && !world.isAwaiting }
        let before = world.requestCount

        world.unlocked.set(false)
        self.eventually("the locked copy was not asked about") { world.requestCount == before + 1 }
        self.eventually("the story is still awaited") { !world.isAwaiting }
        XCTAssertEqual(world.awaiting.with { $0.filter { !$0.isEmpty }.count }, 2)
        withExtendedLifetime(context) {}
    }

    func testAnUnavailableStoryStopsWaiting() {
        let world = World()
        world.unlocked.set(false)
        world.answer = { _ in .fail(.unavailable) }
        let context = world.makeContext()
        context.purchased(self.id)
        self.eventually("the story was not asked for") { world.requestCount == 1 }
        self.eventually("the unavailable story is still awaited") { !world.isAwaiting }
        self.settle()
        XCTAssertEqual(world.requestCount, 1)
        withExtendedLifetime(context) {}
    }

    func testPurchasedTwiceRunsOnce() {
        let world = World()
        world.unlocked.set(false)
        let context = world.makeContext()
        context.purchased(self.id)
        context.purchased(self.id)
        self.settle()
        XCTAssertEqual(world.requestCount, 1)
        withExtendedLifetime(context) {}
    }

    // The test server gave nothing for a bought story, and the app asked every half a minute for hours.
    func testAStoryThatNeverComesIsAskedAboutLessAndLess() throws {
        let delays = storyPurchaseRequestDelays
        XCTAssertEqual(delays, delays.sorted())
        XCTAssertEqual(delays.first, 2.0)
        let lastDelay = try XCTUnwrap(delays.last)
        
        func requests(within seconds: Double) -> Int {
            var time = 0.0
            var count = 0
            while true {
                time += count < delays.count ? delays[count] : lastDelay
                guard time <= seconds else {
                    return count
                }
                count += 1
            }
        }
        XCTAssertGreaterThanOrEqual(requests(within: 60.0), 5)
        XCTAssertLessThanOrEqual(requests(within: 24.0 * 60.0 * 60.0), 40)
    }

    func testWaitingSurvivesARestart() {
        let first = World()
        first.unlocked.set(false)
        var context: StoryPurchaseContext? = first.makeContext()
        context?.purchased(self.id)
        self.eventually("the bought story was not stored") { first.stores.with { $0 } == [[self.id]] }
        context = nil

        let second = World()
        second.unlocked.set(false)
        let restarted = second.makeContext(stored: [self.id])
        self.eventually("the stored story was not asked for") { second.requestCount == 1 }
        XCTAssertEqual(second.stores.with { $0 }, [], "the unchanged set was written again")
        second.unlocked.set(true)
        self.eventually("the unlocked story is still stored") { second.stores.with { $0 } == [[]] }
        withExtendedLifetime((context, restarted)) {}
    }
}

import XCTest
import Foundation
import Darwin
@testable import SwiftSignalKit2

private final class LockedState<T> {
    private var lock = os_unfair_lock()
    private var storage: T

    init(_ value: T) {
        self.storage = value
    }

    func with<R>(_ body: (inout T) -> R) -> R {
        os_unfair_lock_lock(&self.lock)
        defer {
            os_unfair_lock_unlock(&self.lock)
        }
        return body(&self.storage)
    }
}

private func processThreadCount() -> Int {
    var threads: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads = threads else {
        return -1
    }
    for index in 0 ..< Int(count) {
        mach_port_deallocate(mach_task_self_, threads[index])
    }
    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    return Int(count)
}

private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        usleep(2000)
    }
    return condition()
}

final class ThreadPoolLifecycleTests: XCTestCase {
    func testNoThreadsExistBeforeTheFirstTask() {
        let before = processThreadCount()
        let pools = [5, 4, 4, 3, 2, 1].map { ThreadPool(threadCount: $0, threadPriority: 0.5) }
        let after = processThreadCount()
        for pool in pools {
            XCTAssertEqual(pool.liveThreadCount, 0)
        }
        XCTAssertLessThan(after - before, 19)

        let done = self.expectation(description: "first task")
        pools[0].addTask(ThreadPoolTask { _ in
            done.fulfill()
        })
        self.wait(for: [done], timeout: 5.0)
        XCTAssertEqual(pools[0].liveThreadCount, 1)
        XCTAssertEqual(pools[1].liveThreadCount, 0)
    }

    func testThreadsExitAfterIdleTimeout() {
        let pool = ThreadPool(threadCount: 4, threadPriority: 0.5, idleTimeout: 0.2)
        let gate = DispatchSemaphore(value: 0)
        let running = LockedState(0)
        let done = self.expectation(description: "burst")
        done.expectedFulfillmentCount = 4
        for _ in 0 ..< 4 {
            pool.addTask(ThreadPoolTask { _ in
                running.with { $0 += 1 }
                _ = gate.wait(timeout: .now() + 5.0)
                done.fulfill()
            })
        }
        XCTAssertTrue(waitUntil(timeout: 5.0) { running.with { $0 } == 4 })
        XCTAssertEqual(pool.liveThreadCount, 4)
        for _ in 0 ..< 4 {
            gate.signal()
        }
        self.wait(for: [done], timeout: 5.0)
        XCTAssertTrue(waitUntil(timeout: 5.0) { pool.liveThreadCount == 0 })

        let again = self.expectation(description: "after idle")
        var inPool = false
        pool.addTask(ThreadPoolTask { _ in
            inPool = pool.isCurrentThreadInPool()
            again.fulfill()
        })
        self.wait(for: [again], timeout: 5.0)
        XCTAssertTrue(inPool)
        XCTAssertTrue(waitUntil(timeout: 5.0) { pool.liveThreadCount == 0 })
    }

    func testIdleThreadsKeepWaitingBeforeTheTimeout() {
        let pool = ThreadPool(threadCount: 2, threadPriority: 0.5, idleTimeout: 30.0)
        let done = self.expectation(description: "task")
        pool.addTask(ThreadPoolTask { _ in
            done.fulfill()
        })
        self.wait(for: [done], timeout: 5.0)
        usleep(300_000)
        XCTAssertEqual(pool.liveThreadCount, 1)
    }

    func testBurstUsesUpToThreadCountThreads() {
        let pool = ThreadPool(threadCount: 4, threadPriority: 0.5, idleTimeout: 5.0)
        let gate = DispatchSemaphore(value: 0)
        let state = LockedState((inFlight: 0, maxInFlight: 0, threads: Set<UInt64>()))
        let done = self.expectation(description: "burst")
        let total = 12
        done.expectedFulfillmentCount = total
        for _ in 0 ..< total {
            pool.addTask(ThreadPoolTask { _ in
                var threadId: UInt64 = 0
                pthread_threadid_np(nil, &threadId)
                state.with { value in
                    value.inFlight += 1
                    value.maxInFlight = max(value.maxInFlight, value.inFlight)
                    value.threads.insert(threadId)
                }
                _ = gate.wait(timeout: .now() + 5.0)
                state.with { $0.inFlight -= 1 }
                done.fulfill()
            })
        }
        XCTAssertTrue(waitUntil(timeout: 5.0) { state.with { $0.inFlight } == 4 })
        usleep(50_000)
        XCTAssertEqual(state.with { $0.inFlight }, 4)
        XCTAssertEqual(pool.liveThreadCount, 4)
        for _ in 0 ..< total {
            gate.signal()
        }
        self.wait(for: [done], timeout: 10.0)
        XCTAssertEqual(state.with { $0.maxInFlight }, 4)
        XCTAssertEqual(state.with { $0.threads.count }, 4)
    }

    func testSerialQueueOrderingHoldsUnderContentionAndThreadChurn() {
        let pool = ThreadPool(threadCount: 4, threadPriority: 0.5, idleTimeout: 0.001)
        let queueCount = 8
        let perQueue = 400
        let queues = (0 ..< queueCount).map { _ in pool.nextQueue() }
        let logs = (0 ..< queueCount).map { _ in LockedState([Int]()) }
        let inFlight = (0 ..< queueCount).map { _ in LockedState(0) }
        let overlaps = LockedState(0)
        let done = self.expectation(description: "all")
        done.expectedFulfillmentCount = queueCount * perQueue
        DispatchQueue.concurrentPerform(iterations: queueCount) { queueIndex in
            for taskIndex in 0 ..< perQueue {
                queues[queueIndex].addTask(ThreadPoolTask { _ in
                    if inFlight[queueIndex].with({ value -> Int in
                        value += 1
                        return value
                    }) > 1 {
                        overlaps.with { $0 += 1 }
                    }
                    if taskIndex % 37 == 0 {
                        usleep(200)
                    }
                    logs[queueIndex].with { $0.append(taskIndex) }
                    inFlight[queueIndex].with { $0 -= 1 }
                    done.fulfill()
                })
                if taskIndex % 50 == 0 {
                    usleep(3000)
                }
            }
        }
        self.wait(for: [done], timeout: 30.0)
        XCTAssertEqual(overlaps.with { $0 }, 0)
        for log in logs {
            XCTAssertEqual(log.with { $0 }, Array(0 ..< perQueue))
        }
        XCTAssertTrue(waitUntil(timeout: 5.0) { pool.liveThreadCount == 0 })
    }

    func testNoLostWakeupsWhenTasksRaceIdleExits() {
        let pool = ThreadPool(threadCount: 3, threadPriority: 0.5, idleTimeout: 0.0005)
        let producers = 6
        let perProducer = 3000
        let completed = LockedState(0)
        let finished = DispatchSemaphore(value: 0)
        let total = producers * perProducer
        DispatchQueue.concurrentPerform(iterations: producers) { producer in
            var seed = UInt32(producer + 1)
            for _ in 0 ..< perProducer {
                pool.addTask(ThreadPoolTask { _ in
                    if completed.with({ value -> Int in
                        value += 1
                        return value
                    }) == total {
                        finished.signal()
                    }
                })
                seed = seed &* 1103515245 &+ 12345
                let pause = (seed >> 16) % 5
                if pause == 0 {
                    usleep(useconds_t((seed >> 8) % 1500))
                }
            }
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 60.0), .success)
        XCTAssertEqual(completed.with { $0 }, total)
        XCTAssertTrue(waitUntil(timeout: 5.0) { pool.liveThreadCount == 0 })
    }

    func testSingleThreadPoolRunsEveryTaskAfterRepeatedIdleExits() {
        let pool = ThreadPool(threadCount: 1, threadPriority: 0.1, idleTimeout: 0.002)
        let completed = LockedState(0)
        for round in 0 ..< 200 {
            let done = DispatchSemaphore(value: 0)
            pool.addTask(ThreadPoolTask { _ in
                completed.with { $0 += 1 }
                done.signal()
            })
            XCTAssertEqual(done.wait(timeout: .now() + 5.0), .success, "round \(round)")
            if round % 3 == 0 {
                usleep(3000)
            }
            XCTAssertLessThanOrEqual(pool.liveThreadCount, 1)
        }
        XCTAssertEqual(completed.with { $0 }, 200)
    }

    func testATaskPostedAsTheIdleTimeoutExpiresStillRuns() {
        let pool = ThreadPool(threadCount: 1, threadPriority: 0.5, idleTimeout: 0.002)
        var seed: UInt32 = 7
        var stranded = 0
        for _ in 0 ..< 1500 {
            let done = DispatchSemaphore(value: 0)
            pool.addTask(ThreadPoolTask { _ in
                done.signal()
            })
            if done.wait(timeout: .now() + 0.5) == .timedOut {
                stranded += 1
                break
            }
            seed = seed &* 1103515245 &+ 12345
            usleep(useconds_t(1700 + (seed >> 16) % 600))
        }
        XCTAssertEqual(stranded, 0)
    }

    func testATaskIsReleasedOutsideThePoolLock() {
        final class PostsOnDeinit {
            let pool: ThreadPool
            let posted: DispatchSemaphore

            init(pool: ThreadPool, posted: DispatchSemaphore) {
                self.pool = pool
                self.posted = posted
            }

            deinit {
                let posted = self.posted
                self.pool.addTask(ThreadPoolTask { _ in
                    posted.signal()
                })
            }
        }
        let pool = ThreadPool(threadCount: 2, threadPriority: 0.5, idleTimeout: 1.0)
        let posted = DispatchSemaphore(value: 0)
        let go = DispatchSemaphore(value: 0)
        let ran = DispatchSemaphore(value: 0)
        do {
            let holder = PostsOnDeinit(pool: pool, posted: posted)
            pool.addTask(ThreadPoolTask { _ in
                _ = go.wait(timeout: .now() + 5.0)
                _ = holder
                ran.signal()
            })
        }
        go.signal()
        XCTAssertEqual(ran.wait(timeout: .now() + 5.0), .success)
        XCTAssertEqual(posted.wait(timeout: .now() + 5.0), .success, "the task's captures were released with the pool lock held")
    }

    func testIsCurrentThreadInPoolDistinguishesPools() {
        let first = ThreadPool(threadCount: 2, threadPriority: 0.5, idleTimeout: 0.05)
        let second = ThreadPool(threadCount: 2, threadPriority: 0.5, idleTimeout: 0.05)
        XCTAssertFalse(first.isCurrentThreadInPool())
        XCTAssertFalse(second.isCurrentThreadInPool())
        let observed = LockedState([String]())
        let done = self.expectation(description: "tasks")
        done.expectedFulfillmentCount = 2
        first.addTask(ThreadPoolTask { _ in
            observed.with { $0.append("first: \(first.isCurrentThreadInPool()) \(second.isCurrentThreadInPool())") }
            done.fulfill()
        })
        second.addTask(ThreadPoolTask { _ in
            observed.with { $0.append("second: \(second.isCurrentThreadInPool()) \(first.isCurrentThreadInPool())") }
            done.fulfill()
        })
        self.wait(for: [done], timeout: 5.0)
        XCTAssertEqual(Set(observed.with { $0 }), Set(["first: true false", "second: true false"]))
    }

    func testIdlePoolIsReleasedAfterItsThreadsExit() {
        weak var weakPool: ThreadPool?
        do {
            let pool = ThreadPool(threadCount: 2, threadPriority: 0.5, idleTimeout: 0.05)
            weakPool = pool
            let done = DispatchSemaphore(value: 0)
            pool.addTask(ThreadPoolTask { _ in
                done.signal()
            })
            XCTAssertEqual(done.wait(timeout: .now() + 5.0), .success)
        }
        XCTAssertTrue(waitUntil(timeout: 5.0) { weakPool == nil })
    }
}

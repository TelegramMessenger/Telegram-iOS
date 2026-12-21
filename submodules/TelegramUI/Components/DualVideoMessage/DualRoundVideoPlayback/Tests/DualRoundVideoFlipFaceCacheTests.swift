import XCTest
import UIKit
import QuartzCore
import CoreVideo
import DualRoundVideoModel
@testable import DualRoundVideoPlayback

/// A flip's faces, computed once per step of its progress and kept for every loop and every view of the message.
final class DualRoundVideoFlipFaceCacheTests: XCTestCase {
    private let side: CGFloat = 240.0
    private let direction = DualRoundVideoStickerFlip.defaultDirection

    func testStepsCoverTheFlip() {
        let steps = DualRoundVideoFlipFaceCache.steps
        XCTAssertEqual(steps, 32)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: 0.0), 0)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: 1.0), steps)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: 0.5), steps / 2)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: -0.2), 0)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: 1.3), steps)
        // The nearest step.
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: 0.30), 10)
        XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: 0.305), 10)
        for step in 0 ... steps {
            XCTAssertEqual(DualRoundVideoFlipFaceCache.step(of: DualRoundVideoFlipFaceCache.progress(ofStep: step)), step)
        }
        XCTAssertEqual(DualRoundVideoFlipFaceCache.progress(ofStep: steps / 2), 0.5, accuracy: 1e-9)
    }

    func testFaceIsComputedOncePerStep() {
        let cache = DualRoundVideoFlipFaceCache()
        let first = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 10)
        XCTAssertNotNil(first)
        XCTAssertEqual(cache.computedCount, 1)
        let again = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 10)
        XCTAssertEqual(cache.computedCount, 1, "the same face was computed again")
        XCTAssertTrue(first?.map.image === again?.map.image)

        _ = cache.face(front: false, side: self.side, shape: .circle, direction: self.direction, step: 10)
        XCTAssertEqual(cache.computedCount, 2, "the other face is its own entry")
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 11)
        XCTAssertEqual(cache.computedCount, 3, "the next step is its own entry")
        _ = cache.face(front: true, side: 180.0, shape: .circle, direction: self.direction, step: 10)
        XCTAssertEqual(cache.computedCount, 4, "another size is its own entry")
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: CGPoint(x: 0.0, y: 1.0), step: 10)
        XCTAssertEqual(cache.computedCount, 5, "another direction is its own entry")
    }

    func testAFaceThatShowsNowhereIsKeptToo() {
        // At the start the back face shows nowhere: nil, and not computed again.
        let cache = DualRoundVideoFlipFaceCache()
        XCTAssertNil(cache.face(front: false, side: self.side, shape: .circle, direction: self.direction, step: 0))
        XCTAssertNil(cache.face(front: false, side: self.side, shape: .circle, direction: self.direction, step: 0))
        XCTAssertEqual(cache.computedCount, 1)
    }

    func testFaceIsTheFlipLayersFaceAtTheStep() {
        let cache = DualRoundVideoFlipFaceCache()
        let size = CGSize(width: self.side * DualRoundVideoLayout.canvasScale, height: self.side * DualRoundVideoLayout.canvasScale)
        for step in [4, 10, 16, 23, 30] {
            for front in [true, false] {
                let sheet = DualRoundVideoStickerFlipGeometry.Sheet(center: CGPoint(x: size.width / 2.0, y: size.height / 2.0), radius: self.side / 2.0, shape: .circle, progress: DualRoundVideoFlipFaceCache.progress(ofStep: step), direction: self.direction)
                let direct = DualRoundVideoFlipLayers.face(front: front, size: size, sheet: sheet, lightStops: 24)
                let cached = cache.face(front: front, side: self.side, shape: .circle, direction: self.direction, step: step)
                XCTAssertEqual(direct == nil, cached == nil, "step \(step) \(front ? "front" : "back")")
                if let direct, let cached {
                    XCTAssertEqual(cached.map.amount, direct.map.amount, accuracy: 1e-6, "step \(step) \(front ? "front" : "back")")
                    XCTAssertEqual(cached.map.image.width, direct.map.image.width)
                    XCTAssertEqual(cached.light?.darkness ?? [], direct.light?.darkness ?? [])
                    XCTAssertEqual(cached.light?.gloss ?? [], direct.light?.gloss ?? [])
                }
            }
        }
    }

    func testPrepareComputesEveryStepOffTheMainThread() {
        let cache = DualRoundVideoFlipFaceCache()
        let done = self.expectation(description: "prepared")
        cache.prepare(side: self.side, shape: .circle, direction: self.direction, completion: {
            done.fulfill()
        })
        self.wait(for: [done], timeout: 30.0)
        let faces = 2 * (DualRoundVideoFlipFaceCache.steps + 1)
        XCTAssertEqual(cache.computedCount, faces)
        XCTAssertEqual(cache.computedOnMainCount, 0)

        // Played: nothing left to compute.
        for step in 0 ... DualRoundVideoFlipFaceCache.steps {
            for front in [true, false] {
                _ = cache.face(front: front, side: self.side, shape: .circle, direction: self.direction, step: step)
            }
        }
        XCTAssertEqual(cache.computedCount, faces)
        XCTAssertEqual(cache.computedOnMainCount, 0)

        // Prepared again (a second message of the same size): nothing to compute.
        let again = self.expectation(description: "prepared again")
        cache.prepare(side: self.side, shape: .circle, direction: self.direction, completion: {
            again.fulfill()
        })
        self.wait(for: [again], timeout: 30.0)
        XCTAssertEqual(cache.computedCount, faces)
    }

    func testAMissOnTheMainThreadIsCounted() {
        let cache = DualRoundVideoFlipFaceCache()
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 12)
        XCTAssertEqual(cache.computedOnMainCount, 1)
    }

    func testKeepsTheLatestFlipsNoViewHolds() {
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 1)
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 10)
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 11)
        XCTAssertEqual(cache.count, 2, "a flip's faces stay together")
        let other = CGPoint(x: 0.0, y: 1.0)
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: other, step: 10)
        XCTAssertEqual(cache.count, 1, "the flip no view holds did not go whole")
        let computed = cache.computedCount
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: other, step: 10)
        XCTAssertEqual(cache.computedCount, computed, "the latest was not kept")
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 10)
        XCTAssertEqual(cache.computedCount, computed + 1)
    }

    func testAFlipAViewHoldsStays() {
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 1)
        let done = self.expectation(description: "prepared")
        var held: DualRoundVideoFlipFaceCache.Preparation? = cache.prepare(side: self.side, shape: .circle, direction: self.direction, completion: {
            done.fulfill()
        })
        self.wait(for: [done], timeout: 30.0)
        // Other flips since, more than the cache keeps of those no view holds (a chat's other messages).
        for direction in [CGPoint(x: 0.0, y: 1.0), CGPoint(x: 0.6, y: 0.8), CGPoint(x: -0.8, y: 0.6)] {
            _ = cache.face(front: true, side: self.side, shape: .circle, direction: direction, step: 12)
        }
        let computed = cache.computedCount
        for step in 0 ... DualRoundVideoFlipFaceCache.steps {
            for front in [true, false] {
                _ = cache.face(front: front, side: self.side, shape: .circle, direction: self.direction, step: step)
            }
        }
        XCTAssertEqual(cache.computedCount, computed, "the flip held lost faces")

        // Let go, it goes once another flip is the latest.
        withExtendedLifetime(held) {
        }
        held = nil
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: CGPoint(x: 0.0, y: 1.0), step: 12)
        let before = cache.computedCount
        _ = cache.face(front: true, side: self.side, shape: .circle, direction: self.direction, step: 10)
        XCTAssertEqual(cache.computedCount, before + 1, "a flip no view holds stayed")
    }

    private static let directions = [CGPoint(x: 0.0, y: 1.0), CGPoint(x: 0.6, y: 0.8), CGPoint(x: -0.8, y: 0.6), CGPoint(x: 0.96, y: -0.28)]

    func testTheLatestPreparationGoesFirst() {
        // A scroll past several messages prepares each one's flips in turn: the message it stops on, the latest asked
        // for, must not wait behind those scrolled past.
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 8)
        var finished: [Int] = []
        var preparations: [DualRoundVideoFlipFaceCache.Preparation] = []
        let done = self.expectation(description: "prepared")
        done.expectedFulfillmentCount = Self.directions.count
        for (index, direction) in Self.directions.enumerated() {
            preparations.append(cache.prepare(side: self.side, shape: .circle, direction: direction, completion: {
                finished.append(index)
                done.fulfill()
            }))
        }
        self.wait(for: [done], timeout: 60.0)
        XCTAssertEqual(finished.first, Self.directions.count - 1, "the latest preparation waited behind the others")
        withExtendedLifetime(preparations) {
        }
    }

    func testACancelledPreparationStops() {
        // Its view went (scrolled off and released): its faces are not computed, and its completion still comes.
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 8)
        let cancelled = self.expectation(description: "cancelled")
        let gone = cache.prepare(side: self.side, shape: .circle, direction: Self.directions[0], completion: {
            cancelled.fulfill()
        })
        gone.cancel()
        let done = self.expectation(description: "prepared")
        let kept = cache.prepare(side: self.side, shape: .circle, direction: Self.directions[1], completion: {
            done.fulfill()
        })
        self.wait(for: [cancelled, done], timeout: 60.0)
        let faces = 2 * (DualRoundVideoFlipFaceCache.steps + 1)
        // (The worker may have begun the cancelled flip's first face before the cancel came.)
        XCTAssertLessThanOrEqual(cache.computedCount, faces + 1, "the cancelled flip was computed")
        withExtendedLifetime([gone, kept]) {
        }
    }

    func testACancelLeavesAnotherRequestOfTheFlipItsFaces() {
        // Two messages of the same size and flip share its faces: one going leaves the other's whole.
        let cache = DualRoundVideoFlipFaceCache(recentLimit: 8)
        let cancelled = self.expectation(description: "cancelled")
        let gone = cache.prepare(side: self.side, shape: .circle, direction: self.direction, completion: {
            cancelled.fulfill()
        })
        let done = self.expectation(description: "prepared")
        let kept = cache.prepare(side: self.side, shape: .circle, direction: self.direction, completion: {
            done.fulfill()
        })
        gone.cancel()
        self.wait(for: [cancelled, done], timeout: 60.0)
        let computed = cache.computedCount
        for step in 0 ... DualRoundVideoFlipFaceCache.steps {
            for front in [true, false] {
                _ = cache.face(front: front, side: self.side, shape: .circle, direction: self.direction, step: step)
            }
        }
        XCTAssertEqual(cache.computedCount, computed, "the other request lost faces to the cancel")
        XCTAssertEqual(cache.computedOnMainCount, 0)
        withExtendedLifetime([gone, kept]) {
        }
    }
}

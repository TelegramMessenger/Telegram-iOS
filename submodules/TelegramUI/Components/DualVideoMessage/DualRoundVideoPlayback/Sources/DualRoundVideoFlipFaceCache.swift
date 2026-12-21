import Foundation
import UIKit
import QuartzCore
import DualRoundVideoModel

/// A flip's faces (warp map and light) at `steps` steps of its progress, each computed once and kept: a message loops,
/// and every loop, every view of it (the chat's, the floating player's) and every message of the same size and flip
/// direction draws the same faces. A face takes a few milliseconds to compute; computed on every refresh of a flip, as
/// before, two faces cost the main thread most of a 120 Hz frame.
///
/// The faces are kept per flip (`Flip`: a circle size, outline and direction). `prepare` computes a flip's faces off
/// the main thread before it plays and returns the flip, which the view holds while it may play it: a flip a view
/// holds is never dropped, however many others are prepared since (a swiped flip turns its own way, so every message
/// in a chat may have flips of its own). Of those no view holds, the latest `recentLimit` stay. A lookup on the main
/// thread that misses (a flip not prepared, a shape still morphing) computes the face there, as before, and keeps it.
final class DualRoundVideoFlipFaceCache {
    typealias Face = (map: DualRoundVideoFlipLayers.Map, light: DualRoundVideoFlipLayers.Light?)

    static let shared = DualRoundVideoFlipFaceCache()

    /// Steps of a flip's progress: a flip turns in 0.36 s, so a step lasts 11 ms (a 120 Hz screen shows most).
    static let steps = 32
    /// The light's stops along the flip direction.
    static let lightStops = 24
    /// Flips kept that no view holds. A flip's faces are a map of 128² texels (64 KB) for each step and face where the
    /// face shows: about 2 MB.
    static let defaultRecentLimit = 2

    /// The step nearest to `progress`.
    static func step(of progress: CGFloat) -> Int {
        let clamped = min(max(progress, 0.0), 1.0)
        return Int((clamped * CGFloat(self.steps)).rounded())
    }

    static func progress(ofStep step: Int) -> CGFloat {
        return CGFloat(min(max(step, 0), self.steps)) / CGFloat(self.steps)
    }

    private struct FlipKey: Hashable {
        /// The side of the circle in quarter points.
        let side: Int
        let radii: [Float]
        /// The flip direction in thousandths.
        let directionX: Int
        let directionY: Int
    }

    fileprivate enum Slot {
        case missing
        case computed(Face?)
    }

    /// One flip's faces, both at every step. Its slots are read and written under the cache's lock.
    final class Flip {
        fileprivate var slots: [Slot] = Array(repeating: .missing, count: 2 * (DualRoundVideoFlipFaceCache.steps + 1))

        fileprivate init() {
        }
    }

    private final class WeakFlip {
        weak var flip: Flip?

        init(_ flip: Flip) {
            self.flip = flip
        }
    }

    private let recentLimit: Int
    private let lock = NSLock()
    /// Every flip alive: held by a view, by `recent`, or by a preparation pending.
    private var flips: [FlipKey: WeakFlip] = [:]
    /// The latest flips looked up or prepared, the latest last.
    private var recent: [Flip] = []
    /// Preparations not done or cancelled yet, the latest last: the worker computes the latest's next face first.
    private var pending: [Preparation] = []
    /// The worker runs on `queue` while anything is pending.
    private var isWorking = false
    private var _computedCount = 0
    private var _computedOnMainCount = 0
    private let queue = DispatchQueue(label: "DualRoundVideoFlipFaceCache", qos: .userInitiated)

    init(recentLimit: Int = DualRoundVideoFlipFaceCache.defaultRecentLimit) {
        self.recentLimit = max(recentLimit, 1)
    }

    /// Faces computed so far (kept or not).
    var computedCount: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._computedCount
    }

    /// Of those, computed on the main thread: a refresh waited for them.
    var computedOnMainCount: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._computedOnMainCount
    }

    /// Faces kept (in the flips alive).
    var count: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        var count = 0
        for entry in self.flips.values {
            guard let flip = entry.flip else {
                continue
            }
            for slot in flip.slots {
                if case .computed = slot {
                    count += 1
                }
            }
        }
        return count
    }

    private static func key(side: CGFloat, shape: DualRoundVideoShapeProfile, direction: CGPoint) -> FlipKey {
        return FlipKey(
            side: Int((side * 4.0).rounded()),
            radii: shape.radii,
            directionX: Int((direction.x * 1000.0).rounded()),
            directionY: Int((direction.y * 1000.0).rounded())
        )
    }

    private static func slot(front: Bool, step: Int) -> Int {
        return 2 * min(max(step, 0), self.steps) + (front ? 0 : 1)
    }

    /// The face at `step`, from the size and direction asked for (those that share a flip differ by less than a
    /// quarter point and a thousandth: the same face on screen).
    private static func compute(front: Bool, step: Int, side: CGFloat, shape: DualRoundVideoShapeProfile, direction: CGPoint) -> Face? {
        let size = CGSize(width: side * DualRoundVideoLayout.canvasScale, height: side * DualRoundVideoLayout.canvasScale)
        let sheet = DualRoundVideoStickerFlipGeometry.Sheet(center: CGPoint(x: size.width / 2.0, y: size.height / 2.0), radius: side / 2.0, shape: shape, progress: self.progress(ofStep: step), direction: direction)
        return DualRoundVideoFlipLayers.face(front: front, size: size, sheet: sheet, lightStops: self.lightStops)
    }

    /// The flip for `key` (made if none is alive), now the latest of `recent`. The lock is held.
    private func flipLocked(_ key: FlipKey) -> Flip {
        let flip: Flip
        if let alive = self.flips[key]?.flip {
            flip = alive
        } else {
            flip = Flip()
            self.flips = self.flips.filter { $0.value.flip != nil }
            self.flips[key] = WeakFlip(flip)
        }
        if self.recent.last !== flip {
            self.recent.removeAll(where: { $0 === flip })
            self.recent.append(flip)
            if self.recent.count > self.recentLimit {
                // Whole flips go, the least recent first; one a view holds stays alive and in `flips`.
                self.recent.removeFirst(self.recent.count - self.recentLimit)
            }
        }
        return flip
    }

    /// Keeps `face` in `flip`'s slot unless a face is there already (computed twice at once: a refresh and `prepare`),
    /// and returns the one kept. The lock is held.
    private func storeLocked(_ face: Face?, flip: Flip, slot: Int, onMain: Bool) -> Face? {
        self._computedCount += 1
        if onMain {
            self._computedOnMainCount += 1
        }
        if case let .computed(kept) = flip.slots[slot] {
            return kept
        }
        flip.slots[slot] = .computed(face)
        return face
    }

    /// The face (`front`: the old one) of a flip of a circle `side` points wide at `step`; nil where it shows nowhere.
    func face(front: Bool, side: CGFloat, shape: DualRoundVideoShapeProfile, direction: CGPoint, step: Int) -> Face? {
        let slot = Self.slot(front: front, step: step)
        self.lock.lock()
        let flip = self.flipLocked(Self.key(side: side, shape: shape, direction: direction))
        if case let .computed(face) = flip.slots[slot] {
            self.lock.unlock()
            return face
        }
        self.lock.unlock()
        let face = Self.compute(front: front, step: step, side: side, shape: shape, direction: direction)
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.storeLocked(face, flip: flip, slot: slot, onMain: Thread.isMainThread)
    }

    /// One request for a flip's faces (a view's): holds the flip, so its faces stay while the request is held, and is
    /// cancelled when its view no longer needs them (it went, or prepares another size). Requests that share a flip
    /// are each their own: one cancelled leaves the others computing.
    final class Preparation {
        let flip: Flip
        fileprivate weak var cache: DualRoundVideoFlipFaceCache?
        fileprivate let side: CGFloat
        fileprivate let shape: DualRoundVideoShapeProfile
        fileprivate let direction: CGPoint
        /// Under the cache's lock; taken (set to nil) once it is done or cancelled.
        fileprivate var completion: (() -> Void)?

        fileprivate init(cache: DualRoundVideoFlipFaceCache, flip: Flip, side: CGFloat, shape: DualRoundVideoShapeProfile, direction: CGPoint, completion: (() -> Void)?) {
            self.cache = cache
            self.flip = flip
            self.side = side
            self.shape = shape
            self.direction = direction
            self.completion = completion
        }

        /// Computes none of its faces from now on (one under way is kept); its completion comes at once.
        func cancel() {
            self.cache?.cancel(self)
        }

        /// Done or cancelled: no longer pending.
        var isFinished: Bool {
            return self.cache?.isFinished(self) ?? true
        }
    }

    /// Computes every step of both faces of a flip off the main thread (those not kept yet), then calls `completion`
    /// there (also when cancelled). The preparation returned keeps the flip's faces while it is held.
    ///
    /// One worker computes the pending preparations a face at a time, the latest asked for first: a scroll past
    /// several messages prepares each one's flips in turn, and the message it stops on must not wait behind those it
    /// passed (whose views, released, cancel theirs).
    @discardableResult
    func prepare(side: CGFloat, shape: DualRoundVideoShapeProfile, direction: CGPoint, completion: (() -> Void)? = nil) -> Preparation {
        return self.prepare(side: side, flips: [(shape: shape, direction: direction)], eachDone: completion)[0]
    }

    /// `prepare` for several flips of one message, given in the order they play: queued together before the worker
    /// takes any (it may be working already), the first to play last, so that it is computed first. `eachDone` comes
    /// once for each. The preparations come back in the flips' order.
    @discardableResult
    func prepare(side: CGFloat, flips: [(shape: DualRoundVideoShapeProfile, direction: CGPoint)], eachDone: (() -> Void)? = nil) -> [Preparation] {
        self.lock.lock()
        let lastToPlayFirst = flips.reversed().map { flip in
            Preparation(cache: self, flip: self.flipLocked(Self.key(side: side, shape: flip.shape, direction: flip.direction)), side: side, shape: flip.shape, direction: flip.direction, completion: eachDone)
        }
        self.pending.append(contentsOf: lastToPlayFirst)
        let starts = !self.isWorking && !lastToPlayFirst.isEmpty
        if starts {
            self.isWorking = true
        }
        self.lock.unlock()
        if starts {
            self.queue.async {
                self.work()
            }
        }
        return lastToPlayFirst.reversed()
    }

    private func cancel(_ preparation: Preparation) {
        self.lock.lock()
        guard let index = self.pending.firstIndex(where: { $0 === preparation }) else {
            self.lock.unlock()
            return
        }
        self.pending.remove(at: index)
        let completion = preparation.completion
        preparation.completion = nil
        self.lock.unlock()
        if let completion {
            DispatchQueue.main.async(execute: completion)
        }
    }

    private func isFinished(_ preparation: Preparation) -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return !self.pending.contains(where: { $0 === preparation })
    }

    /// The worker (`queue`): the latest pending preparation's next missing face, until none is pending.
    private func work() {
        while true {
            self.lock.lock()
            guard let preparation = self.pending.last else {
                self.isWorking = false
                self.lock.unlock()
                return
            }
            let missing = preparation.flip.slots.firstIndex(where: { slot in
                if case .missing = slot {
                    return true
                }
                return false
            })
            guard let slot = missing else {
                self.pending.removeLast()
                let completion = preparation.completion
                preparation.completion = nil
                self.lock.unlock()
                if let completion {
                    DispatchQueue.main.async(execute: completion)
                }
                continue
            }
            self.lock.unlock()
            let face = Self.compute(front: slot % 2 == 0, step: slot / 2, side: preparation.side, shape: preparation.shape, direction: preparation.direction)
            self.lock.lock()
            _ = self.storeLocked(face, flip: preparation.flip, slot: slot, onMain: false)
            self.lock.unlock()
        }
    }
}

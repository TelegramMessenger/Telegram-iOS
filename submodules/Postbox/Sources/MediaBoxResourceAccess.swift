import Foundation

final class MediaBoxResourceAccess {
    struct Lease {
        fileprivate let resourceId: String
        fileprivate let generation: UInt64
    }

    private struct State {
        var generation: UInt64 = 0
        var suspended = false
        var purging = 0
        var tracked = false
        var paths = Set<String>()
    }

    private struct Writer {
        let resourceId: String
        let thread: pthread_t
        let generation: UInt64
    }

    private let condition = NSCondition()
    private var states: [String: State] = [:]
    private var writers = ContiguousArray<Writer>()
    private var waiters = 0

    init() {
        self.writers.reserveCapacity(16)
    }

    func lease(_ resourceId: String) -> Lease? {
        self.condition.lock()
        defer { self.condition.unlock() }
        guard let state = self.states[resourceId] else {
            return Lease(resourceId: resourceId, generation: 0)
        }
        guard !state.suspended else { return nil }
        return Lease(resourceId: resourceId, generation: state.generation)
    }

    func isValid(_ lease: Lease?) -> Bool {
        guard let lease else { return false }
        self.condition.lock()
        defer { self.condition.unlock() }
        guard let state = self.states[lease.resourceId] else {
            return lease.generation == 0
        }
        return !state.suspended && state.generation == lease.generation
    }

    @discardableResult
    func track(_ resourceId: String) -> Bool {
        self.condition.lock()
        defer { self.condition.unlock() }
        if self.states[resourceId]?.tracked == true {
            return false
        }
        self.states[resourceId, default: State()].tracked = true
        return true
    }

    func isSuspended(_ resourceId: String) -> Bool {
        self.condition.lock()
        defer { self.condition.unlock() }
        return self.states[resourceId]?.suspended ?? false
    }

    func isPurged(_ resourceId: String, generation: UInt64) -> Bool {
        self.condition.lock()
        defer { self.condition.unlock() }
        guard let state = self.states[resourceId] else { return false }
        return state.suspended && state.generation == generation && !state.tracked
    }

    func suspend(_ resourceIds: [String]) {
        self.waitForWriters(self.invalidate(resourceIds))
    }

    @discardableResult
    func invalidate(_ resourceIds: [String]) -> [String: UInt64] {
        self.condition.lock()
        defer { self.condition.unlock() }
        var generations: [String: UInt64] = [:]
        for resourceId in resourceIds {
            var state = self.states[resourceId] ?? State()
            state.generation &+= 1
            state.suspended = true
            self.states[resourceId] = state
            generations[resourceId] = state.generation
        }
        return generations
    }

    func waitForWriters(_ generations: [String: UInt64]) {
        let thread = pthread_self()
        self.condition.lock()
        defer { self.condition.unlock() }
        while self.writers.contains(where: { writer in
            guard let generation = generations[writer.resourceId] else { return false }
            return writer.generation < generation && pthread_equal(writer.thread, thread) == 0
        }) {
            self.waiters += 1
            self.condition.wait()
            self.waiters -= 1
        }
    }

    func resume(_ resourceId: String) {
        self.condition.lock()
        defer { self.condition.unlock() }
        guard self.states[resourceId] != nil else { return }
        while let state = self.states[resourceId], state.purging != 0 {
            self.waiters += 1
            self.condition.wait()
            self.waiters -= 1
        }
        self.states[resourceId]?.suspended = false
    }

    @discardableResult
    func purge(_ resourceId: String, generation: UInt64, _ operation: (Set<String>) -> Void) -> Bool {
        self.condition.lock()
        guard let state = self.states[resourceId], state.suspended, state.generation == generation else {
            self.condition.unlock()
            return false
        }
        let paths = state.paths
        self.states[resourceId]?.paths = []
        self.states[resourceId]?.tracked = false
        self.states[resourceId]?.purging += 1
        self.condition.unlock()

        operation(paths)

        self.condition.lock()
        self.states[resourceId]?.purging -= 1
        if self.waiters != 0 {
            self.condition.broadcast()
        }
        self.condition.unlock()
        return true
    }

    @discardableResult
    func perform(_ lease: Lease?, recording path: String? = nil, and otherPath: String? = nil, _ operation: () -> Void) -> Bool {
        guard let lease else { return false }
        return self.perform(lease.resourceId, generation: lease.generation, path, otherPath, operation)
    }

    @discardableResult
    func performNow(_ resourceId: String, recording path: String? = nil, _ operation: () -> Void) -> Bool {
        return self.perform(resourceId, generation: nil, path, nil, operation)
    }

    private func perform(_ resourceId: String, generation: UInt64?, _ path: String?, _ otherPath: String?, _ operation: () -> Void) -> Bool {
        let thread = pthread_self()
        self.condition.lock()
        let admitted: UInt64
        if let state = self.states[resourceId] {
            guard !state.suspended, generation == nil || state.generation == generation else {
                self.condition.unlock()
                return false
            }
            admitted = state.generation
            if state.tracked {
                if let path {
                    self.states[resourceId]?.paths.insert(path)
                }
                if let otherPath {
                    self.states[resourceId]?.paths.insert(otherPath)
                }
            }
        } else {
            if let generation, generation != 0 {
                self.condition.unlock()
                return false
            }
            admitted = 0
        }
        self.writers.append(Writer(resourceId: resourceId, thread: thread, generation: admitted))
        self.condition.unlock()

        operation()

        self.condition.lock()
        if let index = self.writers.lastIndex(where: { pthread_equal($0.thread, thread) != 0 }) {
            self.writers.remove(at: index)
        }
        if self.waiters != 0 {
            self.condition.broadcast()
        }
        self.condition.unlock()
        return true
    }
}

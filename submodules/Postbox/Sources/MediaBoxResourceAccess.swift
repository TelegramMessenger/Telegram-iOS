import Foundation

final class MediaBoxResourceAccess {
    struct Lease {
        fileprivate let resourceId: String
        fileprivate let generation: UInt64
    }

    private struct State {
        var generation: UInt64 = 0
        var suspended = false
    }

    private let lock = NSRecursiveLock()
    private var states: [String: State] = [:]

    func lease(_ resourceId: String) -> Lease? {
        lock.lock()
        defer { lock.unlock() }
        let state = states[resourceId] ?? State()
        guard !state.suspended else { return nil }
        return Lease(resourceId: resourceId, generation: state.generation)
    }

    func suspend(_ resourceIds: [String]) {
        lock.lock()
        defer { lock.unlock() }
        for resourceId in resourceIds {
            var state = states[resourceId] ?? State()
            state.generation &+= 1
            state.suspended = true
            states[resourceId] = state
        }
    }

    func resume(_ resourceId: String) {
        lock.lock()
        defer { lock.unlock() }
        guard var state = states[resourceId] else { return }
        state.suspended = false
        states[resourceId] = state
    }

    @discardableResult
    func perform(_ lease: Lease?, _ operation: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let lease else { return false }
        let state = states[lease.resourceId] ?? State()
        guard !state.suspended, state.generation == lease.generation else { return false }
        operation()
        return true
    }
}

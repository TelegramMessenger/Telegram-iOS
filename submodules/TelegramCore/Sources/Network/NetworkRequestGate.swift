import Foundation
import SwiftSignalKit
import MtProtoKit

/// Every request a `Network` sends, its main session's and its workers' (`Download`), passes through its gate on the way to
/// the engine. The gate closes once the account is gone (`Network.closeForRemovedAccount`): each request still pending is
/// cancelled in its engine and fails once with `NetworkRequestGate.closedError`, a definite error, so work that ends on an
/// error ends; every request sent afterwards is refused, as a released session refuses one
/// (`NetworkEngineRequestService.add`): it never completes and nothing keeps it, so work that sends again (`retryRequest`)
/// lets go of it. Without it a request that could not be answered any more (the account's connection paused, a worker
/// waiting for an authorization export) kept detached work alive, and with it the `Network`, which that work captures, and
/// the account's Postbox, until the process ended.
final class NetworkRequestGate {
    /// The error a request pending when the gate closed fails with.
    static let closedError: MTRpcError = MTRpcError(errorCode: 400, errorDescription: "ACCOUNT_REMOVED")

    private final class Entry {
        private let lock = NSLock()
        private var claimed = false
        var cancel: Disposable?
        let fail: () -> Void

        init(fail: @escaping () -> Void) {
            self.fail = fail
        }

        /// True for the first of the engine's completion, the caller's cancellation and the gate's close.
        func claim() -> Bool {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if self.claimed {
                return false
            }
            self.claimed = true
            return true
        }
    }

    private let lock = NSLock()
    private var isClosed = false
    private var nextId = 0
    private var pending: [Int: Entry] = [:]

    var closed: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.isClosed
    }

    /// Hands `request` to `service`, or refuses it once the gate is closed (`EmptyDisposable`; it never completes). The
    /// engine gets a copy whose completion reaches `request` only if neither the caller nor the gate's close came first.
    func add(_ request: NetworkEngineRequest, to service: NetworkEngineRequestService) -> Disposable {
        let entry = Entry(fail: {
            request.completed(.failure(NetworkEngineRequestFailure(error: NetworkRequestGate.closedError, info: NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0))))
        })
        let id: Int
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return EmptyDisposable
        }
        id = self.nextId
        self.nextId += 1
        self.pending[id] = entry
        self.lock.unlock()

        let forwarded = NetworkEngineRequest(
            payload: request.payload,
            metadata: request.metadata,
            shortMetadata: request.shortMetadata,
            parse: request.parse,
            options: request.options,
            shouldContinueAfterError: { context in
                return request.shouldContinueAfterError(context)
            },
            dependsOn: request.dependsOn,
            acknowledged: request.acknowledged,
            progress: request.progress,
            completed: { [weak self] result in
                if entry.claim() {
                    self?.remove(id)
                    request.completed(result)
                }
            }
        )
        let cancel = service.add(forwarded)
        self.lock.lock()
        entry.cancel = cancel
        let closedMeanwhile = self.pending[id] == nil && self.isClosed
        self.lock.unlock()
        if closedMeanwhile {
            // The gate closed while the engine took the request: the close found no disposable to cancel it with.
            cancel.dispose()
        }
        return ActionDisposable { [weak self] in
            if entry.claim() {
                self?.remove(id)
                cancel.dispose()
            }
        }
    }

    /// Closes the gate: every pending request is cancelled in its engine and fails once; later ones are refused.
    func close() {
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return
        }
        self.isClosed = true
        let entries = Array(self.pending.values)
        self.pending.removeAll()
        self.lock.unlock()
        for entry in entries where entry.claim() {
            self.lock.lock()
            let cancel = entry.cancel
            self.lock.unlock()
            cancel?.dispose()
            entry.fail()
        }
    }

    private func remove(_ id: Int) {
        self.lock.lock()
        self.pending.removeValue(forKey: id)
        self.lock.unlock()
    }
}

import Foundation
import SwiftSignalKit
import NetworkPrimitives

/// Every request a `Network` sends, its main session's and its workers' (`Download`), passes through its gate on the way to
/// the engine. The gate closes once the account is gone (`Network.closeForRemovedAccount`): each request still pending is
/// cancelled in its engine and fails once with `NetworkRequestGate.closedError`, a definite error, so work that ends on an
/// error ends; every request sent afterwards is refused, as a released session refuses one
/// (`NetworkEngineRequestService.add`): it never completes and nothing keeps it, so work that sends again (`retryRequest`)
/// lets go of it. Without it a request that could not be answered any more (the account's connection paused, a worker
/// waiting for an authorization export) kept detached work alive, and with it the `Network`, which that work captures, and
/// the account's Postbox, until the process ended.
///
/// SIM binding (India) holds requests here too. A session the server froze until the account's SIM binding is renewed
/// answers every call but a few (`simBindAllowedFunctions`) with `401 SIM_BIND_REQUIRED`. Such an answer is not handed to
/// its caller: the request waits at the gate, the gate turns held, and while it is held every later call but the allowed
/// ones waits before the engine. `releaseSimBindHold` (the main app's `SimBindStateContext`, on a state without
/// `restricted`) sends them all again in the order they were first added; `close` fails them once, as it fails pending
/// ones. Nothing here decides a logout: the account stays, and without a release (an extension) the requests wait.
///
/// A `limited` session (Part 3) answers some calls `403 SIM_BIND_LIMITED`. Such a request waits too, in a second set,
/// without holding the gate: every later call still goes out, and each one refused waits after its own answer.
/// `releaseSimBindLimited` (the context, on a state with neither `limited` nor `restricted`) sends the set again in its
/// first order; the two releases leave each other's set alone. An allowed call refused so fails as usual.
///
/// A late answer (the server's note of 2026-12-20: judged against the latest state, not by when it arrives): the context
/// calls each release on every fresh state that ends it, whether anything waits or not, and each call counts. A send
/// keeps the counts it went out under. A `SIM_BIND_REQUIRED` or `SIM_BIND_LIMITED` to a send older than the latest such
/// state is older than that state: while the gate is not held the request goes again at once, holding nothing and
/// parking nothing. Its resend is newer than the state, so a refusal of it is the server's and waits as any other.
final class NetworkRequestGate {
    /// The error a request pending when the gate closed fails with.
    static let closedError: MTRpcError = MTRpcError(errorCode: 400, errorDescription: "ACCOUNT_REMOVED")

    /// The text of the `401` a frozen session answers with.
    static let simBindRequiredText = "SIM_BIND_REQUIRED"

    /// The text of the `403` a limited session answers with.
    static let simBindLimitedText = "SIM_BIND_LIMITED"

    /// A safety valve: past this many requests waiting as limited, the oldest fails to its caller with its `403`.
    static let simBindLimitedCap = 500

    #if DEBUG
    /// The calls "Simulate Limited" refuses at the gate: `messages.sendMessage`, `messages.sendMedia`,
    /// `messages.sendMultiMedia`, `messages.forwardMessages`.
    static let simBindDebugLimitedFunctions: Set<UInt32> = [0xfef48f62, 0x57af76ca, 0x1bf89d74, 0x13704a7c]
    #endif

    /// The calls a frozen session still answers, by constructor id: `account.requestSimBind`, `account.confirmSimBind`,
    /// `account.requestSimBindOutbound`, `account.confirmSimBindOutbound`, `account.getSimBindState`,
    /// `account.reportSimState`, `account.reportSimBindDiagnostics`, `account.getAuthorizations`,
    /// `account.resetAuthorization`, `auth.resetAuthorizations`, `help.getConfig`, `help.getAppConfig`, `auth.logOut`,
    /// and since the spec of 2026-12-19 `account.registerDevice`, `account.unregisterDevice`, `langpack.getLangPack`,
    /// `langpack.getDifference`, `langpack.getStrings`, `account.reportSimStatus`, `account.requestSimBindNative`,
    /// `account.confirmSimBindNative` (its `auth.bindTempAuthKey` is the engines' own and never reaches the gate).
    static let simBindAllowedFunctions: Set<UInt32> = [
        0x8fc93f87,
        0x5a552844,
        0xe4c9dede,
        0xf5e5a683,
        0x4e8a6aad,
        0x03e968b8,
        0x012573e2,
        0xe320c158,
        0xdf77f3bc,
        0x9fab0d1a,
        0xc4f9186b,
        0x61e3f854,
        0x3e72ba19,
        0xec86017a,
        0x6a0d3206,
        0xf2f2330a,
        0xcd984aa5,
        0xefea3803,
        0x22875ffe,
        0x508ffc04,
        0x7ae5536d
    ]

    /// Whether a call (its serialized function, the constructor id first, little-endian) goes out while the gate is held.
    static func isAllowedWhileSimBindHeld(payload: Data) -> Bool {
        guard let constructorId = NetworkRequestGate.constructorId(payload: payload) else {
            return false
        }
        return NetworkRequestGate.simBindAllowedFunctions.contains(constructorId)
    }

    private static func constructorId(payload: Data) -> UInt32? {
        if payload.count < 4 {
            return nil
        }
        return payload.withUnsafeBytes { bytes in
            return UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self))
        }
    }

    private final class Entry {
        private let lock = NSLock()
        private var claimed = false
        private var cancel: Disposable?
        /// The send the engine has now (0 first, one more for each send after a release), and whether the request waits
        /// for a release instead: a send's disposable or answer counts only while it is the current one.
        private var send = 0
        private var parked = false
        let fail: () -> Void

        init(fail: @escaping () -> Void) {
            self.fail = fail
        }

        /// What became of the engine's disposable for a send.
        enum Handover {
            /// The entry keeps it, for the caller's cancellation or the gate's close.
            case kept
            /// The request was claimed while the engine took it: answered, cancelled by its caller (a resend's caller
            /// holds the request's disposable already) or failed by the gate's close. Neither cancellation found a
            /// disposable to cancel it with, so whoever handed it over disposes it; an answered request's does nothing.
            case claimed
            /// The send was answered `SIM_BIND_REQUIRED` or `SIM_BIND_LIMITED` meanwhile (parked, or sent again since):
            /// nothing to cancel.
            case superseded
        }

        /// Keeps the engine's disposable for send `send`, unless the request was claimed, parked or sent again meanwhile.
        func setCancel(_ cancel: Disposable, send: Int) -> Handover {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if self.claimed {
                return .claimed
            }
            if self.parked || self.send != send {
                return .superseded
            }
            self.cancel = cancel
            return .kept
        }

        /// Send `send` was answered `SIM_BIND_REQUIRED` or `SIM_BIND_LIMITED` (or, before any send, the gate is held or a
        /// refusal is simulated): the request waits for a release, keeping nothing of the engine. False when it was claimed
        /// meanwhile.
        func park(send: Int) -> Bool {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if self.claimed || self.send != send {
                return false
            }
            self.parked = true
            self.cancel = nil
            return true
        }

        /// Send `send` was answered late (`NetworkRequestGate`'s header): the number of the send to make at once, keeping
        /// nothing of the answered one, or nil when the request was claimed, parked or sent again meanwhile.
        func resend(send: Int) -> Int? {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if self.claimed || self.parked || self.send != send {
                return nil
            }
            self.cancel = nil
            self.send += 1
            return self.send
        }

        /// Its set was released: the number of the send to make, or nil when the request was claimed meanwhile.
        func unpark() -> Int? {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if self.claimed || !self.parked {
                return nil
            }
            self.parked = false
            self.send += 1
            return self.send
        }

        /// `claimed` is true for the first of the engine's completion, the caller's cancellation and the gate's close,
        /// which also takes the engine's disposable: the entry lets go of it. That disposable holds the request the
        /// engine was handed (legacy transport's through its pending request), whose completion holds this entry, so kept
        /// after the answer the two held each other for good, and the request's payload with them: every part of an
        /// upload, until a file over 1 GB had the app killed for memory (#296).
        func claim() -> (claimed: Bool, cancel: Disposable?) {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if self.claimed {
                return (false, nil)
            }
            self.claimed = true
            let cancel = self.cancel
            self.cancel = nil
            return (true, cancel)
        }
    }

    /// A request waiting for a release, with what sends it again.
    private struct Parked {
        let entry: Entry
        let request: NetworkEngineRequest
        let service: NetworkEngineRequestService
        /// A limited one's `403`, which it fails with if the cap pushes it out.
        var refusal: NetworkEngineRequestFailure? = nil
    }

    /// The releases counted when a send went out (the header's late answer).
    private struct Releases {
        /// `releaseSimBindHold`'s count: fresh states without `restricted`.
        var hold: Int
        /// `releaseSimBindLimited`'s count: fresh states with neither `restricted` nor `limited`.
        var limited: Int
    }

    private let lock = NSLock()
    private var isClosed = false
    private var releases = Releases(hold: 0, limited: 0)
    private var nextId = 0
    private var pending: [Int: Entry] = [:]
    private var simBindHeld = false
    private var parked: [Int: Parked] = [:]
    private var simBindHoldStarted: (() -> Void)?
    private var limitedParked: [Int: Parked] = [:]
    private var simBindLimitedParked: (() -> Void)?

    var closed: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.isClosed
    }

    /// Requests answered `SIM_BIND_REQUIRED` wait here, with every later call but the allowed ones, until a release.
    var isSimBindHeld: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.simBindHeld
    }

    /// `f` runs, outside the gate's lock, each time the gate turns held. One listener: a later call replaces it.
    func setSimBindHoldStarted(_ f: @escaping () -> Void) {
        self.lock.lock()
        self.simBindHoldStarted = f
        self.lock.unlock()
    }

    /// Requests refused `SIM_BIND_LIMITED` wait for `releaseSimBindLimited`.
    var hasSimBindLimitedParked: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return !self.limitedParked.isEmpty
    }

    /// `f` runs, outside the gate's lock, each time a request parks as limited. One listener: a later call replaces it.
    func setSimBindLimitedParked(_ f: @escaping () -> Void) {
        self.lock.lock()
        self.simBindLimitedParked = f
        self.lock.unlock()
    }

    /// Hands `request` to `service`, or refuses it once the gate is closed (`EmptyDisposable`; it never completes). The
    /// engine gets a copy whose completion reaches `request` only if neither the caller nor the gate's close came first.
    /// While the gate is held, a call that is not allowed waits for the release before reaching the engine.
    func add(_ request: NetworkEngineRequest, to service: NetworkEngineRequestService) -> Disposable {
        let entry = Entry(fail: {
            request.completed(.failure(NetworkEngineRequestFailure(error: NetworkRequestGate.closedError, info: NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0))))
        })
        let id: Int
        var waits = false
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return EmptyDisposable
        }
        id = self.nextId
        self.nextId += 1
        self.pending[id] = entry
        let releases = self.releases
        // The payload is read only while held: an unfrozen request pays one Bool read for the hold.
        if self.simBindHeld && !NetworkRequestGate.isAllowedWhileSimBindHeld(payload: request.payload) && entry.park(send: 0) {
            self.parked[id] = Parked(entry: entry, request: request, service: service)
            waits = true
        }
        self.lock.unlock()

        #if DEBUG
        if NetworkSpeedLimitDebug.simulatesPremiumWait && NetworkSpeedLimitDebug.isMediaPart(payload: request.payload) {
            NetworkSpeedLimitDebug.answerPremiumWait(request)
        }
        if !waits && SimBindDebug.simulatesFreeze && !NetworkRequestGate.isAllowedWhileSimBindHeld(payload: request.payload) {
            // As if the engine had answered it 401 SIM_BIND_REQUIRED, without sending it.
            waits = self.park(id: id, entry: entry, send: 0, request: request, service: service, sentAt: nil)
        }
        if !waits && SimBindDebug.simulatesLimited, let constructorId = NetworkRequestGate.constructorId(payload: request.payload), NetworkRequestGate.simBindDebugLimitedFunctions.contains(constructorId) {
            // As if the engine had answered it 403 SIM_BIND_LIMITED, without sending it.
            let refusal = NetworkEngineRequestFailure(error: MTRpcError(errorCode: 403, errorDescription: NetworkRequestGate.simBindLimitedText), info: NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0))
            waits = self.parkLimited(id: id, entry: entry, send: 0, request: request, service: service, refusal: refusal, sentAt: nil)
        }
        #endif

        if !waits {
            self.send(id: id, entry: entry, send: 0, request: request, service: service, releases: releases)
        }
        return ActionDisposable { [weak self] in
            let (claimed, cancel) = entry.claim()
            if claimed {
                self?.remove(id)
                cancel?.dispose()
            }
        }
    }

    /// Hands send number `send` of `request` to `service`, which goes out under `releases` (read under the gate's lock by
    /// the caller, which takes it anyway).
    private func send(id: Int, entry: Entry, send: Int, request: NetworkEngineRequest, service: NetworkEngineRequestService, releases: Releases) {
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
                // An allowed call answered SIM_BIND_REQUIRED or SIM_BIND_LIMITED fails as usual: the session refused even
                // it.
                if case let .failure(failure) = result, let self {
                    if NetworkRequestGate.isSimBindRequired(failure.error) {
                        if !NetworkRequestGate.isAllowedWhileSimBindHeld(payload: request.payload) && self.park(id: id, entry: entry, send: send, request: request, service: service, sentAt: releases) {
                            return
                        }
                    } else if NetworkRequestGate.isSimBindLimited(failure.error) {
                        if !NetworkRequestGate.isAllowedWhileSimBindHeld(payload: request.payload) && self.parkLimited(id: id, entry: entry, send: send, request: request, service: service, refusal: failure, sentAt: releases) {
                            return
                        }
                    }
                }
                if entry.claim().claimed {
                    self?.remove(id)
                    request.completed(result)
                }
            }
        )
        let cancel = service.add(forwarded)
        if case .claimed = entry.setCancel(cancel, send: send) {
            // Cancelled or closed while the engine took the request, or answered (disposing does nothing then).
            cancel.dispose()
        }
    }

    private static func isSimBindRequired(_ error: MTRpcError) -> Bool {
        return error.errorCode == 401 && error.errorDescription == NetworkRequestGate.simBindRequiredText
    }

    private static func isSimBindLimited(_ error: MTRpcError) -> Bool {
        return error.errorCode == 403 && error.errorDescription == NetworkRequestGate.simBindLimitedText
    }

    /// Send `send` of the request was refused `SIM_BIND_LIMITED`: it waits for `releaseSimBindLimited`, and the gate stays
    /// as it was. Past `simBindLimitedCap` waiting, the oldest fails with its `403`. A late refusal (`sentAt` older than
    /// the latest release, the gate not held) goes again at once instead; `sentAt` is nil for a simulated one. False when
    /// the request was claimed meanwhile or the gate closed: the answer then goes where it would have.
    private func parkLimited(id: Int, entry: Entry, send: Int, request: NetworkEngineRequest, service: NetworkEngineRequestService, refusal: NetworkEngineRequestFailure, sentAt: Releases?) -> Bool {
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return false
        }
        if let sentAt, sentAt.limited < self.releases.limited && !self.simBindHeld {
            return self.resendLate(id: id, entry: entry, send: send, request: request, service: service, text: NetworkRequestGate.simBindLimitedText)
        }
        if !entry.park(send: send) {
            self.lock.unlock()
            return false
        }
        self.limitedParked[id] = Parked(entry: entry, request: request, service: service, refusal: refusal)
        var evicted: Parked?
        if self.limitedParked.count > NetworkRequestGate.simBindLimitedCap, let oldest = self.limitedParked.keys.min() {
            evicted = self.limitedParked.removeValue(forKey: oldest)
            self.pending.removeValue(forKey: oldest)
        }
        let listener = self.simBindLimitedParked
        self.lock.unlock()
        if let evicted {
            Logger.shared.log("SimBind", "limited: over \(NetworkRequestGate.simBindLimitedCap) waiting, the oldest fails")
            if evicted.entry.claim().claimed, let refusal = evicted.refusal {
                evicted.request.completed(.failure(refusal))
            }
        }
        listener?()
        return true
    }

    /// Send `send` of the request was answered `SIM_BIND_REQUIRED`: it waits for the release, and the gate turns held. A
    /// late answer (`sentAt` older than the latest release, the gate not held) goes again at once instead; `sentAt` is nil
    /// for a simulated one. False when the request was claimed meanwhile or the gate closed: the answer then goes where it
    /// would have.
    private func park(id: Int, entry: Entry, send: Int, request: NetworkEngineRequest, service: NetworkEngineRequestService, sentAt: Releases?) -> Bool {
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return false
        }
        if let sentAt, sentAt.hold < self.releases.hold && !self.simBindHeld {
            return self.resendLate(id: id, entry: entry, send: send, request: request, service: service, text: NetworkRequestGate.simBindRequiredText)
        }
        if !entry.park(send: send) {
            self.lock.unlock()
            return false
        }
        self.parked[id] = Parked(entry: entry, request: request, service: service)
        let started = !self.simBindHeld
        self.simBindHeld = true
        let listener = started ? self.simBindHoldStarted : nil
        self.lock.unlock()
        if started {
            Logger.shared.log("SimBind", "hold started")
            listener?()
        }
        return true
    }

    /// A fresh state without `restricted`: it is counted (a later `SIM_BIND_REQUIRED` to a send before it is late), and it
    /// ends the hold: every waiting request goes to its service again, in the order the requests were first added. Only the
    /// count when the gate is not held; nothing when it is closed.
    func releaseSimBindHold() {
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return
        }
        self.releases.hold += 1
        if !self.simBindHeld {
            self.lock.unlock()
            return
        }
        self.simBindHeld = false
        let released = self.parked.sorted(by: { $0.key < $1.key })
        self.parked.removeAll()
        let releases = self.releases
        self.lock.unlock()
        Logger.shared.log("SimBind", "released, resending \(released.count)")
        for (id, record) in released {
            if let send = record.entry.unpark() {
                self.send(id: id, entry: record.entry, send: send, request: record.request, service: record.service, releases: releases)
            }
        }
    }

    /// A fresh state with neither `limited` nor `restricted`: it is counted, for both refusals (it is a state without
    /// `restricted` too), and it ends `limited`: every request waiting as limited goes to its service again, in the order
    /// the requests were first added. While the gate is held they wait with the held ones instead, for the hold's release
    /// (the order kept). Only the counts when none waits; nothing when the gate is closed.
    func releaseSimBindLimited() {
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return
        }
        self.releases.limited += 1
        self.releases.hold += 1
        if self.limitedParked.isEmpty {
            self.lock.unlock()
            return
        }
        let released = self.limitedParked.sorted(by: { $0.key < $1.key })
        self.limitedParked.removeAll()
        if self.simBindHeld {
            for (id, record) in released {
                self.parked[id] = Parked(entry: record.entry, request: record.request, service: record.service)
            }
            self.lock.unlock()
            Logger.shared.log("SimBind", "limited released while held: \(released.count) wait for the hold")
            return
        }
        let releases = self.releases
        self.lock.unlock()
        Logger.shared.log("SimBind", "limited released, resending \(released.count)")
        for (id, record) in released {
            if let send = record.entry.unpark() {
                self.send(id: id, entry: record.entry, send: send, request: record.request, service: record.service, releases: releases)
            }
        }
    }

    /// Called with the gate's lock held, which it lets go: send `send`, answered `text` late, goes again at once. True,
    /// unless the request was claimed, parked or sent again meanwhile (false: its answer goes where it would have).
    private func resendLate(id: Int, entry: Entry, send: Int, request: NetworkEngineRequest, service: NetworkEngineRequestService, text: String) -> Bool {
        guard let next = entry.resend(send: send) else {
            self.lock.unlock()
            return false
        }
        let releases = self.releases
        self.lock.unlock()
        Logger.shared.log("SimBind", "a late \(text): sent again")
        self.send(id: id, entry: entry, send: next, request: request, service: service, releases: releases)
        return true
    }

    /// Closes the gate: every pending request, a waiting one too, is cancelled in its engine and fails once; later ones are
    /// refused.
    func close() {
        self.lock.lock()
        if self.isClosed {
            self.lock.unlock()
            return
        }
        self.isClosed = true
        let entries = Array(self.pending.values)
        self.pending.removeAll()
        self.parked.removeAll()
        self.limitedParked.removeAll()
        self.lock.unlock()
        for entry in entries {
            let (claimed, cancel) = entry.claim()
            if claimed {
                cancel?.dispose()
                entry.fail()
            }
        }
    }

    private func remove(_ id: Int) {
        self.lock.lock()
        self.pending.removeValue(forKey: id)
        self.parked.removeValue(forKey: id)
        self.limitedParked.removeValue(forKey: id)
        self.lock.unlock()
    }
}

#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SimBindRules
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class R8Engine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let lock = NSLock()
    private var requests: [(String, NetworkEngineRequest)] = []
    private var cancelHooks: [String: () -> Void] = [:]

    func indices(_ method: String) -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        return requests.indices.filter { requests[$0].0 == method }
    }

    func count(_ method: String) -> Int {
        indices(method).count
    }

    func onCancel(_ method: String, _ ordinal: Int, _ hook: @escaping () -> Void) {
        lock.lock()
        cancelHooks["\(method)#\(ordinal)"] = hook
        lock.unlock()
    }

    func fail(_ method: String, _ ordinal: Int) {
        let index = indices(method)[ordinal]
        lock.lock()
        let request = requests[index].1
        lock.unlock()
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "R8_FAILED"), info: info)))
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName else { return EmptyDisposable }
        lock.lock()
        let ordinal = requests.filter { $0.0 == method }.count
        requests.append((method, request))
        lock.unlock()
        return ActionDisposable { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let hook = self.cancelHooks.removeValue(forKey: "\(method)#\(ordinal)")
            self.lock.unlock()
            hook?()
        }
    }
}

private final class R8Checker: SimStatusChecking {
    private let lock = NSLock()
    private var count = 0
    var disposed: ((Subscriber<SimCheckObservation, NoError>) -> Void)?

    var isAvailable: Bool { return true }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError> {
        return Signal { subscriber in
            self.lock.lock()
            self.count += 1
            self.lock.unlock()
            return ActionDisposable {
                let hook = self.disposed
                self.disposed = nil
                hook?(subscriber)
            }
        }
    }
}

private final class R8Source<T> {
    var subscriber: Subscriber<T, NoError>?
    var disposed: ((Subscriber<T, NoError>) -> Void)?

    func signal(initial: T? = nil) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.subscriber = subscriber
            if let initial {
                subscriber.putNext(initial)
            }
            return ActionDisposable {
                let hook = self.disposed
                self.disposed = nil
                hook?(subscriber)
            }
        }
    }
}

private final class R8Box<T: AnyObject> {
    var value: T?
}

@discardableResult
private func r8Pump(_ done: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while !done() {
        if Date() > deadline { return false }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return true
}

private func r8Sleep(_ done: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while !done() {
        if Date() > deadline { return false }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return true
}

private func r8DrainMain(_ postbox: Postbox) -> Bool {
    var arrived = false
    let subscription = (postbox.transaction { _ in true } |> deliverOnMainQueue).start(next: { _ in arrived = true })
    defer { subscription.dispose() }
    return r8Pump { arrived }
}

private func r8PumpTimer(_ seconds: Double) -> Bool {
    var fired = false
    let timer = SwiftSignalKit.Timer(timeout: seconds, repeat: false, completion: { fired = true }, queue: .mainQueue())
    timer.start()
    return r8Pump { fired }
}

private func r8Postbox(host: OfflineAccountCase, path: String) throws -> Postbox {
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
    return try host.first(openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
}

private func r8Account(host: OfflineAccountCase, _ body: (Account, R8Engine) throws -> [String: Any]) throws -> [String: Any] {
    var out: [String: Any] = [:]
    try host.withAccount { harness, _ in
        let engine = R8Engine()
        let network = Network.makeForTesting(engine: engine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/r8-accounts", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 81), basePath: harness.basePath, testingEnvironment: true, postbox: harness.postbox, network: network, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            account = nil
            host.drainManager(manager)
        }
        out = try body(account!, engine)
    }
    return out
}

private func r8AddedFeed(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    let mode = input["mode"] as! String
    return try r8Account(host: host) { account, engine in
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5))
        let position = EngineFeedPosition(date: 100, peerId: channel, id: 10)
        if mode == "newer" || mode == "older" {
            let cached = CachedAddedFeed(entries: [EngineFeedEntry(position: position, messageIds: [EngineMessage.Id(peerId: channel, namespace: Namespaces.Message.Cloud, id: 10)], groupingKey: nil)], readMaxPosition: nil)
            _ = try host.first(account.postbox.transaction { transaction in
                if let entry = CodableEntry(cached) {
                    transaction.putItemCacheEntry(id: addedFeedCacheEntryId(filterId: 0), entry: entry)
                }
            })
        }
        var impl: AddedFeedContextImpl? = AddedFeedContextImpl(queue: .mainQueue(), services: AddedFeedServices(account: account), filterId: 0, requestsHeld: false)
        weak var released = impl
        var published = 0
        var completions: [Bool] = []
        let subscription = impl!.stateSignal.start(next: { _ in published += 1 })
        defer { subscription.dispose() }
        let method = "feed.getFeed"
        guard r8Pump({ engine.count(method) == 2 }) else { return ["timeout": "initial"] }
        var hooked: [Any] = []
        let complete: (Int) -> () -> Void = { ordinal in
            return {
                hooked.append(released == nil)
                engine.fail(method, ordinal)
            }
        }
        switch mode {
        case "newer", "older":
            engine.fail(method, 0)
            guard r8Pump({ impl != nil && published >= 3 }) else { return ["timeout": "failed initial"] }
            if mode == "newer" {
                impl!.loadNewer(force: true)
            } else {
                impl!.loadOlder()
            }
            engine.onCancel(method, 1, complete(2))
        case "jump":
            impl!.jumpToNewest { completions.append($0) }
            engine.onCancel(method, 0, complete(2))
        case "read":
            impl!.markRead(upTo: position)
            engine.onCancel(method, 0, {
                let fired = r8PumpTimer(1.0)
                hooked.append(released == nil && fired)
            })
        default:
            return ["timeout": "mode"]
        }
        let asked = engine.count(method)
        let before = published
        impl = nil
        guard r8DrainMain(account.postbox) else { return ["timeout": "drain"] }
        let storedRead = try host.first(account.postbox.transaction { transaction -> Bool in
            return transaction.retrieveItemCacheEntry(id: feedReadStateEntryId(filterId: 0)) != nil
        })
        return ["asked": asked, "duringRelease": hooked, "publishedAfter": published - before, "completions": completions, "readStored": storedRead, "readRequests": engine.count("feed.readFeed")]
    }
}

private func r8Sponsored(_ input: [String: Any]) -> [String: Any] {
    let mode = input["mode"] as! String
    let cache = R8Source<CachedFeedSponsoredMessages?>()
    let request = R8Source<FeedSponsoredMessagesAnswer?>()
    var stored = 0
    var asked = 0
    var impl: FeedSponsoredMessagesContextImpl? = FeedSponsoredMessagesContextImpl(queue: .mainQueue(), requestsHeld: mode == "cache", now: { 7200 }, loadCache: {
        return cache.signal()
    }, storeCache: { _ in
        stored += 1
    }, request: {
        asked += 1
        return request.signal()
    })
    weak var released = impl
    var published = 0
    let subscription = impl!.stateSignal.start(next: { _ in published += 1 })
    defer { subscription.dispose() }
    var hooked: [Any] = []
    let before = published
    if mode == "cache" {
        cache.disposed = { subscriber in
            hooked.append(released == nil)
            subscriber.putNext(CachedFeedSponsoredMessages(timestamp: 7200, firstAfterPosts: 1, postsBetween: 2, entries: []))
        }
    } else {
        request.disposed = { subscriber in
            hooked.append(released == nil)
            subscriber.putNext(FeedSponsoredMessagesAnswer(firstAfterPosts: 3, postsBetween: 4, entries: []))
        }
    }
    impl = nil
    return ["asked": asked, "duringRelease": hooked, "publishedAfter": published - before, "stored": stored]
}

private func r8ForYou(host: OfflineAccountCase) throws -> [String: Any] {
    return try r8Account(host: host) { account, engine in
        let method = "feed.getForYou"
        let box = R8Box<ForYouFeedContext>()
        box.value = TelegramEngine(account: account).feed.forYouFeedContext(requestsHeld: false)
        weak var released = box.value
        var states: [[Bool]] = []
        let subscription = box.value!.state.start(next: { state in
            states.append([state.isLoadingMore, state.isRefreshing, state.hasError])
        })
        defer { subscription.dispose() }
        guard r8Pump({ engine.count(method) == 1 }) else { return ["timeout": "load"] }
        box.value!.refresh()
        guard r8Pump({ engine.count(method) == 2 && states.last == [true, true, false] }) else { return ["timeout": "refresh"] }
        var hooked: [Any] = []
        engine.onCancel(method, 0, {
            hooked.append(released == nil)
            engine.fail(method, 1)
        })
        let before = states.count
        box.value = nil
        guard r8DrainMain(account.postbox) else { return ["timeout": "drain"] }
        return ["asked": engine.count(method), "duringRelease": hooked, "publishedAfter": states.count - before]
    }
}

private func r8StickerStates<C: AnyObject>(host: OfflineAccountCase, release: Bool, account: Account, engine: R8Engine, make: () -> C, state: (C) -> Signal<[Int], NoError>) -> [String: Any] {
    let method = "messages.searchStickers"
    let box = R8Box<C>()
    var states: [[Int]] = []
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let asked = engine.count(method)
    box.value = make()
    weak var released = box.value
    let subscription = state(box.value!).start(next: { states.append($0) })
    defer { subscription.dispose() }
    guard r8Sleep({ engine.count(method) == asked + 1 }) else { return ["timeout": "request"] }
    var hooked: [Any] = []
    if release {
        engine.onCancel(method, asked, {
            hooked.append(released == nil)
            started.signal()
            _ = resume.wait(timeout: .now() + 20)
        })
        DispatchQueue.global().async {
            box.value = nil
            finished.signal()
        }
        guard started.wait(timeout: .now() + 20) == .success else { return ["timeout": "release"] }
    }
    var drained = false
    DispatchQueue.main.async { drained = true }
    guard r8Pump({ drained }) else { return ["timeout": "drain"] }
    if release {
        resume.signal()
        guard finished.wait(timeout: .now() + 20) == .success else { return ["timeout": "finish"] }
    }
    return ["duringRelease": hooked, "states": states]
}

private func r8Stickers(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    let emoji = input["emoji"] as! Bool
    let release = input["release"] as! Bool
    return try r8Account(host: host) { account, engine in
        let stickers = TelegramEngine(account: account).stickers
        if emoji {
            return r8StickerStates(host: host, release: release, account: account, engine: engine, make: {
                stickers.emojiSearchContext(query: "cat", emoticon: ["x"], inputLanguageCode: "en")
            }, state: { context in
                context.state |> map { [$0.items.count, $0.canLoadMore ? 1 : 0, $0.isLoadingMore ? 1 : 0] }
            })
        } else {
            return r8StickerStates(host: host, release: release, account: account, engine: engine, make: {
                stickers.stickerSearchContext(query: "cat", emoticon: ["x"], inputLanguageCode: "en")
            }, state: { context in
                context.state |> map { [$0.items.count, $0.canLoadMore ? 1 : 0, $0.isLoadingMore ? 1 : 0] }
            })
        }
    }
}

private func r8SimBind(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    let mode = input["mode"] as! String
    let checker = R8Checker()
    setSimStatusChecker(checker)
    defer { setSimStatusChecker(nil) }
    let temporary = (ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()) + "/r8-sim-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: temporary) }
    return try r8Account(host: host) { account, engine in
        let other = try r8Postbox(host: host, path: temporary)
        let user = TelegramUser(id: PeerId(1000), accessHash: .personal(2000), firstName: "Me", lastName: nil, username: nil, phone: "+919900000009", photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
        })
        if mode == "probeTimer" {
            let state = SimBindState(bound: true, primary: true, weak: false, untilDate: nil, required: false, restricted: true, nextCheck: nil)
            _ = try host.terminal(saveSimBindState(postbox: other, state: state, receivedAt: 5))
        }
        var running: [Bool] = []
        let lock = NSLock()
        let context = R8Box<SimBindStateContext>()
        context.value = SimBindStateContext(network: account.network, postbox: other, accountPeerId: PeerId(1000), applicationInForeground: .single(false), timings: SimBindTimings(), now: { 1_000_000.0 }, setReportRunning: { value in
            lock.lock()
            running.append(value)
            lock.unlock()
        })
        defer { context.value = nil }
        let queue = context.value!.queueForTesting
        queue.sync {}
        var hooked: [Any] = []
        let report = "account.reportSimStatus"

        switch mode {
        case "staleCheck":
            var flows: SimBindFlows? = SimBindFlows(queue: .mainQueue(), context: context.value!, network: account.network, postbox: account.postbox, accountPeerId: PeerId(1000), timings: SimBindTimings())
            defer { flows = nil }
            flows!.startReport(allow: false)
            guard r8Pump({ checker.calls == 1 }) else { return ["timeout": "check"] }
            checker.disposed = { subscriber in
                hooked.append(true)
                subscriber.putNext(SimCheckObservation(authorization: .authorized, authorizationBefore: .authorized, hint: .availableHigh, interactive: false, checkDate: 77))
            }
            flows!.cancel()
            guard r8DrainMain(account.postbox), r8DrainMain(account.postbox) else { return ["timeout": "drain"] }
            let flow = try host.first(flows!.progress).flow
            return ["duringCancel": hooked, "idle": flow == .idle, "reports": engine.count(report)]
        case "reporter":
            let state = SimBindState(bound: true, primary: true, weak: false, untilDate: nil, required: false, restricted: false, nextCheck: 1_000_003)
            _ = try host.terminal(saveSimBindState(postbox: account.postbox, state: state, receivedAt: 5))
            var reporter: SimBindReporter? = SimBindReporter(queue: .mainQueue(), context: context.value!, network: account.network, postbox: account.postbox, accountPeerId: PeerId(1000))
            weak var released = reporter
            reporter!.start()
            guard r8Pump({ checker.calls == 1 }) else { return ["timeout": "check"] }
            checker.disposed = { subscriber in
                let fired = r8PumpTimer(3.5)
                hooked.append(released == nil && fired)
                subscriber.putNext(SimCheckObservation(authorization: nil, authorizationBefore: nil, hint: nil, interactive: false, checkDate: 77))
            }
            reporter = nil
            guard r8DrainMain(account.postbox) else { return ["timeout": "drain"] }
            lock.lock()
            defer { lock.unlock() }
            return ["duringRelease": hooked, "running": running, "checks": checker.calls, "reports": engine.count(report)]
        case "diagnosticsLoad", "diagnosticsSend":
            let sends = mode == "diagnosticsSend"
            if sends {
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: .dictionary(["sim_bind_diagnostics": .bool(true)]), hash: 0)))
                })
            }
            let foreground = R8Source<Bool?>()
            let network = R8Source<NetworkType>()
            var diagnostics: SimBindDiagnostics? = SimBindDiagnostics(queue: .mainQueue(), context: context.value!, network: account.network, postbox: account.postbox, applicationInForeground: foreground.signal(initial: false), networkType: network.signal(initial: .wifi))
            weak var released = diagnostics
            diagnostics!.start()
            if sends {
                for _ in 0 ..< 4 {
                    guard r8DrainMain(account.postbox) else { return ["timeout": "settle"] }
                }
                let event = SimDiagnosticEvent(eventId: "00000000000000aa", trigger: .bind, network: .wifi, clientDate: 1_000_000)
                _ = try host.first(updateSimBindDiagnosticsQueue(postbox: account.postbox, { _ in SimDiagnosticsQueue(events: [event]) }))
                foreground.subscriber!.putNext(true)
            }
            network.disposed = { _ in
                let drained = r8DrainMain(account.postbox)
                hooked.append(released == nil && drained)
            }
            diagnostics = nil
            guard r8DrainMain(account.postbox) else { return ["timeout": "drain"] }
            let events = try host.first(simBindDiagnosticsQueue(postbox: account.postbox)).events.map { $0.eventId }
            return ["duringRelease": hooked, "events": events, "sent": engine.count("account.reportSimBindDiagnostics")]
        case "probeTimer":
            let method = "account.getSimBindState"
            guard r8Pump({ engine.count(method) == 1 }) else { return ["timeout": "saved probe"] }
            queue.sync { engine.fail(method, 0) }
            queue.sync { context.value!.probe(reason: "again") }
            guard r8Pump({ engine.count(method) == 2 }) else { return ["timeout": "second probe"] }
            weak var released = context.value
            engine.onCancel(method, 1, {
                let passed = DispatchSemaphore(value: 0)
                queue.after(1.5) { passed.signal() }
                let fired = passed.wait(timeout: .now() + 20) == .success
                hooked.append(released == nil && fired)
            })
            context.value = nil
            queue.sync {}
            return ["duringRelease": hooked, "probes": engine.count(method)]
        default:
            return ["timeout": "mode"]
        }
    }
}

func observeLinkedR8Release(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    switch input["kind"] as! String {
    case "addedFeed":
        return try r8AddedFeed(input, host: host)
    case "sponsored":
        return r8Sponsored(input)
    case "forYou":
        return try r8ForYou(host: host)
    case "stickers":
        return try r8Stickers(input, host: host)
    case "simBind":
        return try r8SimBind(input, host: host)
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

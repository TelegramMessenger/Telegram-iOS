import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The truth server's timeline (Lean sync core M7, Task 0): how long a catch-up takes to make the chat list current, and
/// what the app asks before it. Two catch-ups are measured, from the start of their chain: a launch after the app was
/// offline (`reset()`, with the preloader and the chat list beside it, not settle-then-fill), and an `updatesTooLong`
/// the server pushes while the app runs. Every answer and push arrives `latency` seconds late, the same for each, so a
/// time is a count of round trips in order.
///
/// Milestones, each stamped with the seconds since the chain started and the requests asked by then:
/// - `chain`: the stored account pts reached the server's (the chain committed);
/// - `page`: the chain committed and the first page is current: every chat among the server's 20 newest has its newest
///   message stored as the chat list's top, and each channel among them its pts stored at the server's;
/// - `idle`: `isUpdating` went false (every channel reset committed);
/// - `firstBg`: the first background request (a preload fill, or the reset of a channel off the first page);
/// - `current`: the app's own word that the chat list is current (`isUpdatingChatList` going false: on the core path the
///   priority machine's `chatListCurrent` or `idle`, M7; on the old path `idle`), with whether the store's first page
///   was then the server's (`pageAtCurrent`; the core path's first page is the store's, decision 5).
///
/// The store is sampled, so a stamp lags by a sample; a request sent between the last sample that did not see the first
/// page current and the one that did is not counted before `page`.
struct TruthTimeline {
    /// `rt`: the milestone's round-trip depth (the primary measure; see `TruthTimelineTests`); `t`: wall time (secondary).
    struct Stamp {
        let t: Double
        let requests: Int
        var rt: Int = 0

        var description: String {
            return String(format: "rt%d(%.3f/%d)", self.rt, self.t, self.requests)
        }
    }

    let phase: String
    var chain: Stamp?
    var page: Stamp?
    var idle: Stamp?
    var firstBackground: Stamp?
    var current: Stamp?
    /// With `TRUTH_TIMELINE_REFS=1` (M7b): the chain committed and every stored message's reply target the server holds
    /// stored (`compareReferences` empty).
    var refs: Stamp?
    /// The first chat-list page's request (getDialogs), and the requests by class sent before it.
    var chatListRequest: Stamp?
    var classesBeforeChatList: [String: Int] = [:]
    /// The store's first page was the server's at the first sample after `current`.
    var pageAtCurrent: Bool?
    var backgroundBeforeCurrent = 0
    /// Requests asked between the chain's start and `page` (or the end, without one), by class.
    var classesBeforePage: [String: Int] = [:]
    var backgroundBeforePage = 0
    /// Requests asked between the chain's start and the end (`idle`, then rest), by class.
    var classes: [String: Int] = [:]
    /// The most background requests asked within 50 ms after `page` (the release's burst, decision 8).
    var burstAfterPage = 0
    /// The core path's priority machine (M7): holds its cap released during the catch-up.
    var capped = 0
    /// With `TRUTH_TIMELINE_TRACE=1`: every request since the chain's start, `class@sent-answered` in ms.
    var trace: [String] = []

    static let classNames = ["chain", "channel", "resetFirst", "resetOff", "chatList", "history", "resolve", "preload", "other"]
    static let backgroundClasses: Set<String> = ["preload", "resetOff"]

    func traceLine(seed: UInt64, path: String) -> String {
        return "TRUTH trace seed=\(seed) path=\(path) phase=\(self.phase) chain=\(self.chain?.description ?? "-") page=\(self.page?.description ?? "-") reqs=[\(self.trace.joined(separator: " "))]"
    }

    func line(seed: UInt64, path: String) -> String {
        let classes = TruthTimeline.classNames.map { "\($0)=\(self.classes[$0] ?? 0)" }.joined(separator: " ")
        let before = TruthTimeline.classNames.map { "\($0)=\(self.classesBeforePage[$0] ?? 0)" }.joined(separator: " ")
        return "TRUTH timeline seed=\(seed) path=\(path) phase=\(self.phase) chain=\(self.chain?.description ?? "-") page=\(self.page?.description ?? "-") idle=\(self.idle?.description ?? "-") firstBg=\(self.firstBackground?.description ?? "-") current=\(self.current?.description ?? "-") refs=\(self.refs?.description ?? "-") pageAtCurrent=\(self.pageAtCurrent.map { $0 ? "yes" : "no" } ?? "-") bgBeforeCurrent=\(self.backgroundBeforeCurrent) chatListRequest=\(self.chatListRequest?.description ?? "-") beforeChatList[\(TruthTimeline.classNames.map { "\($0)=\(self.classesBeforeChatList[$0] ?? 0)" }.joined(separator: " "))] bgBeforePage=\(self.backgroundBeforePage) burst=\(self.burstAfterPage) capped=\(self.capped) before[\(before)] all[\(classes)]"
    }
}

/// The preloader as the timeline's catch-ups run it beside the chain: its holes go out while its gate is open
/// (`ChatHistoryPreloadManager`: on the old path it starts each of its first three holes' fills once the network state
/// is `online`; on the core path it shows them to the history machine while its gate is open and withdraws them when it
/// closes).
private final class TruthTimelinePreloader {
    private let driver: TruthSessionDriver
    private let stateManager: AccountStateManager
    private let entries: [(chat: TruthPeer, direction: MessageHistoryViewRelativeHoleDirection)]
    private let lock = NSLock()
    private var started = false
    private var shown = false
    private let fills = DisposableSet()
    private var updating: Disposable?

    init(driver: TruthSessionDriver, stateManager: AccountStateManager, chats: [TruthPeer]) {
        self.driver = driver
        self.stateManager = stateManager
        self.entries = chats.compactMap { chat in driver.newestHoleDirection(chat).map { (chat, $0) } }
    }

    /// The gate on `isUpdating`, the app's (the session is always connected): the old path waits for `online`
    /// (connected and not updating); the core path asks `ChatHistoryPreloadManager.coreShowsHoles` (M7: connected, a
    /// catch-up's hold keeping the holes until the first page is current).
    private static func gateOpen(isUpdating: Bool, core: Bool) -> Bool {
        if core {
            return ChatHistoryPreloadManager.coreShowsHoles(isUpdating ? .updating(proxy: nil) : .online(proxy: nil))
        }
        return !isUpdating
    }

    func start() {
        let core = self.stateManager.usesLeanSyncCore
        self.updating = (self.stateManager.isUpdating |> distinctUntilChanged).start(next: { [weak self] isUpdating in
            self?.gate(TruthTimelinePreloader.gateOpen(isUpdating: isUpdating, core: core))
        })
    }

    private func gate(_ open: Bool) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if self.stateManager.usesLeanSyncCore {
            if open != self.shown {
                self.shown = open
                self.stateManager.showPreloadHoles(open ? self.entries.map { entry in
                    MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: entry.chat.peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: entry.direction, space: .everywhere, count: 60, userId: nil)
                } : [])
            }
        } else if open && !self.started {
            self.started = true
            let network: Network = self.driver.network
            let postbox: Postbox = self.driver.fixture.postbox
            for entry in self.entries {
                self.fills.add((network.download(datacenterId: network.datacenterId, isMedia: false, tag: nil)
                |> take(1)
                |> mapToSignal { download -> Signal<Void, NoError> in
                    return fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .download(download), postbox: postbox, peerInput: .direct(peerId: entry.chat.peerId, threadId: nil), namespace: Namespaces.Message.Cloud, direction: entry.direction, space: .everywhere, count: 60)
                    |> map { _ in Void() }
                }).start())
            }
        }
    }

    /// Stops gating; the core path's holes are withdrawn, the old path's fills run to their end.
    func stop() {
        self.updating?.dispose()
        self.lock.lock()
        let shown = self.shown
        self.shown = false
        self.lock.unlock()
        if shown {
            self.stateManager.showPreloadHoles([])
        }
    }
}

extension TruthSessionDriver {
    /// The server's 20 newest chats (the first page), by their newest message.
    func timelineFirstPage() -> [TruthPeer] {
        return self.withWorld {
            let ranked = self.world.chats().compactMap { chat -> (TruthPeer, TruthMessage)? in
                guard let top = self.world.existing(chat).last else {
                    return nil
                }
                return (chat, top)
            }.sorted { lhs, rhs in
                if lhs.1.date != rhs.1.date {
                    return lhs.1.date > rhs.1.date
                }
                return lhs.0.peerId > rhs.0.peerId
            }
            return Array(ranked.prefix(20).map { $0.0 })
        }
    }

    /// The milestones' facts as the store holds them now: the chain committed (`target` reached), the first page current.
    private func timelineFacts(target: Int32, page: [TruthPeer], channelPts: Bool = true) -> (chain: Bool, page: Bool) {
        let expected = self.withWorld { () -> [(TruthPeer, Int32?, Int32?)] in
            return page.map { chat in
                let channelPts: Int32? = chat.isChannel ? { if case let .channel(id) = chat { return self.world.channelPts[id] } else { return nil } }() : nil
                return (chat, self.world.existing(chat).last?.id, channelPts)
            }
        }
        let channelPtsChecked = channelPts
        return self.fixture.transaction { transaction -> (Bool, Bool) in
            guard let state = transaction.getState() as? AuthorizedAccountState, let inner = state.state else {
                return (false, false)
            }
            let chain = inner.pts >= target
            var current = chain
            for (chat, top, channelPts) in expected where current {
                let index = transaction.getPeerChatListIndex(chat.peerId)
                let storedTop = index.flatMap { transaction.getMessage($0.1.messageIndex.id) != nil ? $0.1.messageIndex.id.id : nil }
                if storedTop != top {
                    current = false
                }
                if channelPtsChecked, let channelPts, (transaction.getPeerChatState(chat.peerId) as? ChannelState)?.pts != channelPts {
                    current = false
                }
            }
            return (chain, current)
        } ?? (false, false)
    }

    /// A request's class: the chain's, a channel's difference, a channel's reset (on the first page or off it), a chat
    /// list page, a history fill, a resolve stage's, or a preload fill (the download session's). A channel the catch-up
    /// names too long (the world has posts it has not delivered) counts as on the first page, as the core path counts it
    /// (the owner's stopgap until the server sends its top message).
    private func timelineClass(_ request: ScriptedRequest, firstPage: Set<TruthPeer>) -> String {
        switch decodeTruthRequest(name: request.name, payload: request.payload) {
        case .getDifference, .getState:
            return "chain"
        case .getChannelDifference:
            return "channel"
        case let .getPeerDialogs(peers):
            if peers.count == 1, case .channel = peers[0] {
                return firstPage.contains(peers[0]) ? "resetFirst" : "resetOff"
            }
            return "resolve"
        case .getDialogs, .getPinnedDialogs:
            return "chatList"
        case .getHistory:
            return "history"
        case .getMessages, .channelsGetMessages, .getMessagesReplyTo, .channelsGetMessagesReplyTo, .getForumTopicsByID, .getSavedDialogsByID:
            return "resolve"
        default:
            return "other"
        }
    }

    /// Runs a catch-up and stamps its milestones: `begin` starts the chain (and whatever runs beside it), from `start` on
    /// the server's clock; the preloader fills `preload`'s newest holes beside it. Ends at rest.
    private func timelineMeasure(phase: String, preload: [TruthPeer], begin: (AccountStateManager) -> Void) -> TruthTimeline {
        var timeline = TruthTimeline(phase: phase)
        guard let stateManager = self.fixture.stateManager else {
            return timeline
        }
        let page = self.timelineFirstPage()
        let named = self.withWorld { () -> [TruthPeer] in
            return self.world.channels.filter { (self.world.channelPts[$0] ?? 0) > (self.world.deliveredChannelPts[$0] ?? 0) }.map { TruthPeer.channel($0) }
        }
        let pageSet = Set(page).union(named)
        let cappedBefore = stateManager.usesLeanSyncCore ? (self.fixture.wait(stateManager.priorityProbe())?.capReleases ?? 0) : 0
        let target = self.withWorld { self.world.pts }
        let mainBefore = self.server.requests.count
        let workerBefore = self.server.workerRequests.count
        // Round trips: the server answers in rounds from here on (`ScriptedServer.roundTrips`), each released once the app
        // has been quiet for `quiet` seconds after the last request or release.
        let roundsBefore = self.server.roundsReleased
        self.server.roundTrips = true
        let stopRounds = Atomic<Bool>(value: false)
        let roundsStopped = DispatchSemaphore(value: 0)
        let quiet = TruthTimelineTests.roundQuiet
        DispatchQueue.global().async {
            while !stopRounds.with({ $0 }) {
                usleep(2_000)
                self.server.releaseRoundIfQuiet(quiet: quiet, settle: {
                    // The store's queued transactions (a commit in progress) end first.
                    let _ = self.fixture.transaction { _ in }
                })
            }
            roundsStopped.signal()
        }
        let roundsNow = { () -> Int in
            return self.server.roundsReleased - roundsBefore
        }
        let start = self.server.now
        let lock = NSLock()
        var chainStamp: TruthTimeline.Stamp?
        var pageStamp: TruthTimeline.Stamp?
        var idleStamp: TruthTimeline.Stamp?
        var currentStamp: TruthTimeline.Stamp?
        var refsStamp: TruthTimeline.Stamp?
        let measuresRefs = ProcessInfo.processInfo.environment["TRUTH_TIMELINE_REFS"] == "1"
        var pageAtCurrent: Bool?
        var pageFalseAt: Double = 0.0
        var sawUpdating = false
        var sawCatchingUp = false
        let requestsNow = { () -> Int in
            return self.server.requests.count - mainBefore + self.server.workerRequests.count - workerBefore
        }
        let preloader = TruthTimelinePreloader(driver: self, stateManager: stateManager, chats: preload)
        // The chain starts first (the app calls `reset()` at once; its preloader starts a second later), then the preloader
        // starts once the chain runs (`isUpdating` true): what it asks is background work fed during the catch-up.
        begin(stateManager)
        let updating = (stateManager.isUpdating |> distinctUntilChanged).start(next: { isUpdating in
            lock.lock()
            var startPreloader = false
            if isUpdating {
                startPreloader = !sawUpdating
                sawUpdating = true
            } else if sawUpdating && idleStamp == nil {
                idleStamp = TruthTimeline.Stamp(t: self.server.now - start, requests: requestsNow(), rt: roundsNow())
            }
            lock.unlock()
            if startPreloader {
                preloader.start()
            }
        })
        let chatList = (stateManager.isUpdatingChatList |> distinctUntilChanged).start(next: { catchingUp in
            lock.lock()
            if catchingUp {
                sawCatchingUp = true
            } else if sawCatchingUp && currentStamp == nil {
                currentStamp = TruthTimeline.Stamp(t: self.server.now - start, requests: requestsNow(), rt: roundsNow())
            }
            lock.unlock()
        })
        let stop = Atomic<Bool>(value: false)
        let sampled = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            while !stop.with({ $0 }) {
                // A fresh login's milestone is the chat list's top shown: each top chat's newest message stored.
                let facts = self.timelineFacts(target: target, page: page, channelPts: phase != "freshLogin")
                let refsResolved = measuresRefs && facts.chain && self.compareReferences().isEmpty
                let now = TruthTimeline.Stamp(t: self.server.now - start, requests: requestsNow(), rt: roundsNow())
                lock.lock()
                if facts.chain && chainStamp == nil {
                    chainStamp = now
                }
                if facts.page && pageStamp == nil {
                    pageStamp = now
                } else if !facts.page && pageStamp == nil {
                    pageFalseAt = now.t
                }
                if currentStamp != nil && pageAtCurrent == nil {
                    pageAtCurrent = facts.page
                }
                if refsResolved && refsStamp == nil {
                    refsStamp = now
                }
                let done = pageStamp != nil && idleStamp != nil && (currentStamp == nil || pageAtCurrent != nil) && (!measuresRefs || refsStamp != nil)
                lock.unlock()
                if done {
                    break
                }
                usleep(500)
            }
            sampled.signal()
        }
        // Rest: idle, then every request answered and the preload fills ended.
        let deadline = Date().addingTimeInterval(60.0)
        while Date() < deadline {
            lock.lock()
            let rested = idleStamp != nil
            lock.unlock()
            if rested {
                break
            }
            usleep(5_000)
        }
        self.settle(after: "the timeline's \(phase)")
        usleep(200_000)
        self.server.flush()
        let _ = stop.swap(true)
        let _ = sampled.wait(timeout: .now() + 10.0)
        preloader.stop()
        updating.dispose()
        chatList.dispose()
        self.settle(after: "the timeline's \(phase) preload")
        let _ = stopRounds.swap(true)
        let _ = roundsStopped.wait(timeout: .now() + 10.0)
        self.server.roundTrips = false

        if stateManager.usesLeanSyncCore {
            timeline.capped = (self.fixture.wait(stateManager.priorityProbe())?.capReleases ?? 0) - cappedBefore
        }
        lock.lock()
        timeline.chain = chainStamp
        timeline.page = pageStamp
        timeline.idle = idleStamp
        timeline.current = currentStamp
        timeline.refs = refsStamp
        timeline.pageAtCurrent = pageAtCurrent
        let pageFalseTime = pageFalseAt
        lock.unlock()
        // The requests since the chain's start, by class, with the time each was sent.
        var sent: [(t: Double, cls: String, rt: Int)] = []
        let traces = ProcessInfo.processInfo.environment["TRUTH_TIMELINE_TRACE"] == "1"
        for request in self.server.requests.dropFirst(mainBefore) {
            let cls = self.timelineClass(request, firstPage: pageSet)
            sent.append((request.sentAt - start, cls, request.round - roundsBefore))
            if traces {
                timeline.trace.append(String(format: "%@:rt%d@%.1f-%@", cls, request.round - roundsBefore, (request.sentAt - start) * 1000.0, request.answeredAt.map { String(format: "%.1f", ($0 - start) * 1000.0) } ?? "-"))
            }
        }
        let workerRounds = self.server.workerRequestRounds
        for (offset, times) in self.server.workerRequestTimes.enumerated().dropFirst(workerBefore) {
            sent.append((times.sentAt - start, "preload", (offset < workerRounds.count ? workerRounds[offset] : 0) - roundsBefore))
        }
        sent.sort { $0.t < $1.t }
        if let first = sent.firstIndex(where: { $0.cls == "chatList" }) {
            timeline.chatListRequest = TruthTimeline.Stamp(t: sent[first].t, requests: first, rt: sent[first].rt)
            for request in sent.prefix(first) {
                timeline.classesBeforeChatList[request.cls, default: 0] += 1
            }
        }
        // Before a milestone of depth n: the requests answered in rounds 1…n (one answered later was at most in flight).
        let _ = pageFalseTime
        let pageRT = timeline.page?.rt ?? Int.max
        let currentRT = timeline.current?.rt ?? Int.max
        for (index, request) in sent.enumerated() {
            timeline.classes[request.cls, default: 0] += 1
            if request.rt <= currentRT && TruthTimeline.backgroundClasses.contains(request.cls) {
                timeline.backgroundBeforeCurrent += 1
            }
            if request.rt <= pageRT {
                timeline.classesBeforePage[request.cls, default: 0] += 1
                if TruthTimeline.backgroundClasses.contains(request.cls) {
                    timeline.backgroundBeforePage += 1
                }
            }
            if TruthTimeline.backgroundClasses.contains(request.cls) && timeline.firstBackground == nil {
                timeline.firstBackground = TruthTimeline.Stamp(t: request.t, requests: index + 1, rt: request.rt)
            }
        }
        if let pageTime = timeline.page?.t {
            let _ = pageTime
            timeline.burstAfterPage = sent.filter { TruthTimeline.backgroundClasses.contains($0.cls) && $0.rt == pageRT + 1 }.count
        }
        return timeline
    }

    /// The launch after the app was offline: a new manager, `reset()`, and beside it the preloader and the chat list
    /// view's first hole (as `launch()` but measured, nothing waited for in between).
    func timelineLaunch(preload: [TruthPeer], phase: String = "launch") -> TruthTimeline {
        precondition(!self.isRunning)
        self.launchCount += 1
        let _ = self.fixture.makeStateManager(network: self.network, useLeanSyncCore: StateSyncFixture.useLeanSyncCore)
        self.isRunning = true
        return self.timelineMeasure(phase: phase, preload: preload, begin: { stateManager in
            stateManager.reset()
        })
    }

    /// A fresh login (the owner: "We should display the chat list top as quick as possible. This is the absolute
    /// priority."): the store empty but an authorized record without an inner state, then a new manager, `reset()`
    /// (getState) and, at once beside it, the chat list showing its root top hole (on the core path to the chat-list
    /// machine, on the old path `fetchChatListHole`).
    func timelineFreshLogin() -> TruthTimeline {
        precondition(!self.isRunning)
        self.fixture.seedAccount(state: nil)
        self.launchCount += 1
        let stateManager = self.fixture.makeStateManager(network: self.network, useLeanSyncCore: StateSyncFixture.useLeanSyncCore)
        self.isRunning = true
        let hole = (self.fixture.transaction { transaction -> ChatListHole? in
            return transaction.allChatListHoles(groupId: .root).max(by: { $0.index < $1.index })
        }) ?? nil
        let fill = MetaDisposable()
        let timeline = self.timelineMeasure(phase: "freshLogin", preload: [], begin: { stateManager in
            stateManager.reset()
            if let hole {
                if stateManager.usesLeanSyncCore {
                    stateManager.showChatListHoles([ChatListHolesEntry(groupId: .root, hole: hole)])
                } else {
                    fill.set(fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: hole).start())
                }
            }
        })
        if stateManager.usesLeanSyncCore {
            stateManager.showChatListHoles([])
        }
        fill.dispose()
        return timeline
    }

    /// An `updatesTooLong` the server pushes while the app runs, after the world moved on unpushed.
    func timelineTooLong(preload: [TruthPeer]) -> TruthTimeline {
        precondition(self.isRunning)
        return self.timelineMeasure(phase: "tooLong", preload: preload, begin: { _ in
            self.server.push(.updatesTooLong)
        })
    }
}

/// Runs the timeline over seeds and prints one line per seed and catch-up, then medians and p95 per catch-up.
/// `TRUTH_TIMELINE_SEEDS=<first>-<last>` (default 1-3), `TRUTH_SHAPE=large` for the large world.
final class TruthTimelineTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000
    /// How long the app must be quiet before a round is released: longer than any step's processing between an answer and
    /// the request it leads to, so a dependent request is never left for a later round.
    static let roundQuiet: Double = 0.1

    private static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else {
            return .nan
        }
        let sorted = values.sorted()
        let rank = Int((p * Double(sorted.count - 1)).rounded())
        return sorted[max(0, min(sorted.count - 1, rank))]
    }

    func testCatchUpTimeline() {
        let range = ProcessInfo.processInfo.environment["TRUTH_TIMELINE_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        let first: UInt64 = range.count == 2 ? range[0] : 1
        let last: UInt64 = range.count == 2 ? range[1] : 3
        let large = ProcessInfo.processInfo.environment["TRUTH_SHAPE"] == "large"
        let shape: TruthShape = large ? .large : .small
        // The "before" measure of M7b on the core path: every commit resolves what it references first, as before.
        let inline = ProcessInfo.processInfo.environment["TRUTH_TIMELINE_INLINE"] == "1"
        SyncCoreHost.storesFirst = !inline
        defer {
            SyncCoreHost.storesFirst = true
        }
        // References (M7b): the backlog's megagroups get replies in their threads, whose tops the app has not stored.
        let withRefs = ProcessInfo.processInfo.environment["TRUTH_TIMELINE_REFS"] == "1"
        let path = StateSyncFixture.useLeanSyncCore ? (inline ? "core-inline" : "core") : "old"
        var results: [TruthTimeline] = []
        var problems: [String] = []
        for seed in first ... last {
            let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
            let driver: TruthSessionDriver
            do {
                driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed, chatList: false, latency: 0.02)
            } catch {
                problems.append("seed \(seed): the session did not start: \(error)")
                continue
            }
            var random = TruthRandom(seed: seed ^ 0x7131e)
            let chats = world.chats()
            let channels = chats.filter { $0.isChannel }
            // The chat list as the app has it after scrolling: the root list filled to its end (its first page is 50
            // dialogs since M7a, then the rest), so the catch-ups below start from the same store whatever the first
            // page's size.
            driver.fillChatListHoles(limit: 3)
            // Offline: the world moves on; a channel gets posts, then other chats get newer messages (in the large world
            // enough to push it off the first page).
            driver.kill()
            let backlog = { (lost: Bool) in
                if let channel = channels.isEmpty ? nil : channels[Int(random.next() % UInt64(channels.count))] {
                    for _ in 0 ..< 3 {
                        driver.worldEvent(lost: lost) { $0.receive(in: channel, from: nil, text: "post") }
                    }
                }
                let count = large ? 25 : 4
                for _ in 0 ..< count {
                    let chat = chats[Int(random.next() % UInt64(chats.count))]
                    driver.worldEvent(lost: lost) { $0.receive(in: chat, from: nil, text: "m") }
                }
                if withRefs {
                    for channel in channels {
                        for _ in 0 ..< 2 {
                            driver.worldEvent(lost: lost) { $0.receiveInThread(channel) }
                        }
                    }
                }
                // The account's pts moves too, so the difference names the channels (an empty difference names none).
                driver.worldEvent(lost: lost) { $0.receive(in: .user(201), from: nil, text: "m") }
            }
            backlog(false)
            let page = driver.timelineFirstPage()
            let launch = driver.timelineLaunch(preload: Array(page.prefix(3)))
            print(launch.line(seed: seed, path: path))
            results.append(launch)
            // Running: the world moves on and its pushes are lost; the server says `updatesTooLong`.
            backlog(true)
            let pageAfter = driver.timelineFirstPage()
            let tooLong = driver.timelineTooLong(preload: Array(pageAfter.dropFirst(3).prefix(3)))
            print(tooLong.line(seed: seed, path: path))
            if !tooLong.trace.isEmpty {
                print(launch.traceLine(seed: seed, path: path))
                print(tooLong.traceLine(seed: seed, path: path))
            }
            results.append(tooLong)
            for timeline in [launch, tooLong] where timeline.page == nil || timeline.idle == nil {
                problems.append("seed \(seed) \(timeline.phase): a milestone was not reached")
            }
            // The core path's priorities (M7): no background request between a chain's start and the app's word that the
            // chat list is current, unless the cap released the hold.
            if StateSyncFixture.useLeanSyncCore {
                for timeline in [launch, tooLong] where timeline.backgroundBeforeCurrent > 0 && timeline.capped == 0 {
                    problems.append("seed \(seed) \(timeline.phase): \(timeline.backgroundBeforeCurrent) background requests before chatListCurrent")
                }
            }
            problems.append(contentsOf: driver.problems.map { "seed \(seed): \($0)" })
            if !driver.close() {
                problems.append("seed \(seed): the Postbox outlived the session")
            }
        }
        // An account reset per seed (the owner: "Yes, make the reset 50 too"): a session whose `pts_total_limit` is 3, so
        // the launch after the offline backlog meets differenceTooLong and resets; measured to the server's top 20.
        for seed in first ... last {
            let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
            guard let driver = try? TruthSessionDriver(world: world, ptsTotalLimit: 3, seed: seed, chatList: false, latency: 0.02) else {
                problems.append("seed \(seed): the reset session did not start")
                continue
            }
            driver.fillChatListHoles(limit: 3)
            driver.kill()
            var random = TruthRandom(seed: seed ^ 0x7e5e7)
            let chats = world.chats()
            for _ in 0 ..< (large ? 25 : 6) {
                let chat = chats[Int(random.next() % UInt64(chats.count))]
                driver.worldEvent { $0.receive(in: chat, from: nil, text: "m") }
            }
            if withRefs {
                for channel in chats where channel.isChannel {
                    for _ in 0 ..< 2 {
                        driver.worldEvent { $0.receiveInThread(channel) }
                    }
                }
            }
            driver.worldEvent { $0.receive(in: .user(201), from: nil, text: "m") }
            let reset = driver.timelineLaunch(preload: [], phase: "reset")
            print(reset.line(seed: seed, path: path))
            results.append(reset)
            if reset.page == nil {
                problems.append("seed \(seed) reset: the server's top 20 was not stored")
            }
            problems.append(contentsOf: driver.problems.map { "seed \(seed) reset: \($0)" })
            if !driver.close() {
                problems.append("seed \(seed) reset: the Postbox outlived the session")
            }
        }
        // A fresh login per seed (an empty store), measured to the server's top 20 stored.
        for seed in first ... last {
            let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
            guard let driver = try? TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed, chatList: false, latency: 0.02, freshLogin: true) else {
                problems.append("seed \(seed): the fresh-login session did not start")
                continue
            }
            let fresh = driver.timelineFreshLogin()
            print(fresh.line(seed: seed, path: path))
            results.append(fresh)
            if fresh.page == nil {
                problems.append("seed \(seed) freshLogin: the server's top 20 was not stored")
            }
            // M8b: the first launch's batch is one round trip, and its commit writes the page with no request of its own.
            if StateSyncFixture.useLeanSyncCore, let page = fresh.page, page.rt != 1 {
                problems.append("seed \(seed) freshLogin: the top was stored after \(page.rt) round trips, not the batch's one")
            }
            if StateSyncFixture.useLeanSyncCore && fresh.backgroundBeforePage > 0 && fresh.capped == 0 {
                problems.append("seed \(seed) freshLogin: \(fresh.backgroundBeforePage) background requests before the top was stored")
            }
            problems.append(contentsOf: driver.problems.map { "seed \(seed) freshLogin: \($0)" })
            if !driver.close() {
                problems.append("seed \(seed) freshLogin: the Postbox outlived the session")
            }
        }
        for phase in ["launch", "tooLong", "freshLogin", "reset"] {
            let phaseResults = results.filter { $0.phase == phase }
            func stats(_ name: String, _ values: [Double]) -> String {
                return String(format: "%@ p50=%.3f p95=%.3f", name, TruthTimelineTests.percentile(values, 0.5), TruthTimelineTests.percentile(values, 0.95))
            }
            func rts(_ name: String, _ values: [Int]) -> String {
                let sorted = values.sorted()
                guard !sorted.isEmpty else {
                    return "\(name) -"
                }
                return "\(name) p50=\(sorted[(sorted.count - 1) / 2]) max=\(sorted.last!)"
            }
            let depth = [
                rts("chainRT", phaseResults.compactMap { $0.chain?.rt }),
                rts("pageRT", phaseResults.compactMap { $0.page?.rt }),
                rts("currentRT", phaseResults.compactMap { $0.current?.rt }),
                rts("refsRT", phaseResults.compactMap { $0.refs?.rt }),
                rts("idleRT", phaseResults.compactMap { $0.idle?.rt }),
                rts("firstBgRT", phaseResults.compactMap { $0.firstBackground?.rt }),
                rts("chatListRequestRT", phaseResults.compactMap { $0.chatListRequest?.rt }),
            ]
            print("TRUTH timeline depth path=\(path) shape=\(large ? "large" : "small") phase=\(phase) seeds=\(first)-\(last) n=\(phaseResults.count) \(depth.joined(separator: " "))")
            let parts = [
                stats("chain", phaseResults.compactMap { $0.chain?.t }),
                stats("page", phaseResults.compactMap { $0.page?.t }),
                stats("idle", phaseResults.compactMap { $0.idle?.t }),
                stats("firstBg", phaseResults.compactMap { $0.firstBackground?.t }),
                stats("reqBeforePage", phaseResults.compactMap { $0.page.map { Double($0.requests) } }),
                stats("reqBeforeIdle", phaseResults.compactMap { $0.idle.map { Double($0.requests) } }),
                stats("current", phaseResults.compactMap { $0.current?.t }),
                stats("chatListRequest", phaseResults.compactMap { $0.chatListRequest?.t }),
                stats("reqBeforeChatList", phaseResults.compactMap { $0.chatListRequest.map { Double($0.requests) } }),
                stats("bgBeforePage", phaseResults.map { Double($0.backgroundBeforePage) }),
                stats("burst", phaseResults.map { Double($0.burstAfterPage) }),
            ]
            let totalBackground = phaseResults.map { $0.backgroundBeforePage }.reduce(0, +)
            let beforeCurrent = phaseResults.map { $0.backgroundBeforeCurrent }.reduce(0, +)
            let mismatched = phaseResults.filter { $0.pageAtCurrent == false }.count
            let capped = phaseResults.filter { $0.capped > 0 }.count
            print("TRUTH timeline summary path=\(path) shape=\(large ? "large" : "small") phase=\(phase) seeds=\(first)-\(last) n=\(phaseResults.count) \(parts.joined(separator: " ")) bgBeforePageTotal=\(totalBackground) bgBeforeCurrentTotal=\(beforeCurrent) pageNotServersAtCurrent=\(mismatched) capped=\(capped)")
        }
        print("TRUTH timeline problems=\(problems.count) \(problems.prefix(5))")
        XCTAssertEqual(problems, [])
    }
}

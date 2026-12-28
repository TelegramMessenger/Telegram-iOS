#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func number(_ value: Any?) -> UInt64 {
    (value as! NSNumber).uint64Value
}

private func accountState(_ value: Any?) -> SyncCoreAccountState? {
    guard let fields = value as? [NSNumber] else {
        return nil
    }
    return SyncCoreAccountState(pts: fields[0].uint64Value, qts: fields[1].uint64Value, date: fields[2].uint64Value, seq: fields[3].uint64Value)
}

private func messageIds(_ value: Any?) -> [MessageId] {
    (value as! [NSNumber]).map { MessageId(peerId: PeerId(1), namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
}

private func eventsBox(_ value: Any?) -> SyncCoreEventsBox? {
    guard value is [NSNumber] else {
        return nil
    }
    return SyncCoreEventsBox(events: AccountFinalStateEvents(addedIncomingMessageIds: messageIds(value)))
}

private func requestError(_ value: Any?) -> SyncCoreRequestError {
    let error = value as! [String: Any]
    switch error["kind"] as! String {
    case "flood":
        return .floodWait(seconds: number(error["seconds"]))
    case "definite":
        return .definite(code: number(error["code"]), description: error["description"] as! String)
    default:
        return .transient
    }
}

private func answer(_ value: [String: Any]) -> SyncCoreAnswer {
    switch value["kind"] as! String {
    case "firstPage":
        return .firstPage(state: accountState(value["state"])!)
    case "empty":
        return .differenceEmpty(date: number(value["date"]), seq: number(value["seq"]), content: NSObject())
    case "difference":
        return .difference(messages: [], updates: [], state: accountState(value["state"])!, content: NSObject())
    case "slice":
        return .differenceSlice(messages: [], updates: [], state: accountState(value["state"])!, content: NSObject())
    case "tooLong":
        return .differenceTooLong(pts: number(value["pts"]))
    default:
        return .failed(error: requestError(value["error"]))
    }
}

private func input(_ value: [String: Any]) -> SyncCoreInput {
    var token: SyncCoreToken {
        SyncCoreToken(n: number(value["token"]))
    }
    switch value["kind"] as! String {
    case "launched":
        return .launched
    case "storeChanged":
        return .storeChanged(stored: accountState(value["state"]))
    case "pollInputs":
        return .pollInputs(token: token, inputs: SyncCorePollInputs(stored: accountState(value["state"]), ptsTotalLimit: (value["limit"] as? NSNumber)?.uint64Value))
    case "answered":
        return .answered(token: token, answer: answer(value["answer"] as! [String: Any]))
    case "applied":
        return .committed(token: token, result: .applied(events: eventsBox(value["events"]), forcesPoll: value["forcesPoll"] as? Bool ?? false))
    case "rejected":
        return .committed(token: token, result: .rejected(found: accountState(value["found"])))
    case "discarded":
        return .committed(token: token, result: .discarded)
    case "timerFired":
        return .timerFired(token: token)
    case "resetDone":
        return .resetDone(token: token, stored: accountState(value["state"]))
    case "dispatched":
        return .dispatched(token: token, incoming: (value["incoming"] as? [NSNumber]).map { _ in SyncCoreIncomingBox(messageIds: messageIds(value["incoming"])) })
    case "chainEnded":
        return .chainEnded(token: token, taken: value["taken"] as! Bool)
    case "customDone":
        return .customDone(token: token)
    default:
        return .probed(token: token)
    }
}

private func pushGroup(_ value: [String: Any]) -> UpdateGroup {
    switch value["kind"] as! String {
    case "reset":
        return .reset(.none)
    case "coveredReset":
        return .reset(NetworkSessionResetValidRequests(ids: Set((value["valid"] as! [NSNumber]).map { NetworkRequestId(value: $0.int64Value) })))
    case "pts":
        return .updatePts(pts: (value["pts"] as! NSNumber).int32Value, ptsCount: (value["count"] as! NSNumber).int32Value)
    case "channelPts":
        return .updateChannelPts(channelId: 5, pts: 10, ptsCount: 1)
    default:
        return .ensurePeerHasLocalState(id: PeerId(1))
    }
}

private func prebuilt() -> AccountFinalState {
    let state = AuthorizedAccountState.State(pts: 1, qts: 2, date: 3, seq: 4)
    let initial = AccountInitialState(state: state, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
    let mutable = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
    return AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
}

private final class HostRun {
    let queue = Queue(name: "LinkedCoreHostAccount")
    var host: SyncCoreHosting!
    let lock = NSLock()
    var events: [String] = []
    var snapshots: [[String: Any]] = []
    var customs: [Int32: () -> Void] = [:]
    var disposables: [MetaDisposable] = []
    let foreground: ValuePromise<Bool>
    let connected: ValuePromise<Bool>

    init(_ values: [String: Any]) {
        self.foreground = ValuePromise<Bool>(values["foreground"] as? Bool ?? false, ignoreRepeated: false)
        self.connected = ValuePromise<Bool>(values["connected"] as? Bool ?? true, ignoreRepeated: false)
        let kind: SyncCorePolicyKind = values["extension"] as! Bool ? .notificationExtension : .mainApp
        let gap = values["gap"] as! Double
        self.queue.sync {
            if values["single"] as! Bool {
                self.host = SyncCoreHost2(queue: self.queue, gapWaitTimeout: gap, kind: kind)
            } else {
                self.host = SyncCoreHost(queue: self.queue, gapWaitTimeout: gap, kind: kind)
            }
        }
    }

    func log(_ event: String) {
        self.lock.lock()
        self.events.append(event)
        self.lock.unlock()
    }

    func logged() -> [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.events
    }

    func await(_ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5.0)
        while !self.queueValue(condition) {
            if Date() > deadline {
                self.log("timeout")
                return
            }
            usleep(2000)
        }
    }

    func queueValue<T>(_ f: () -> T) -> T {
        var result: T!
        self.queue.sync {
            result = f()
        }
        return result
    }

    func track(_ disposable: MetaDisposable, _ name: String) {
        disposable.set(ActionDisposable { [weak self] in
            self?.log("disposed:\(name)")
        })
        self.disposables.append(disposable)
    }

    func run(_ action: [String: Any]) {
        let op = action["op"] as! String
        var id: Int32 {
            (action["id"] as! NSNumber).int32Value
        }
        var token: SyncCoreToken {
            SyncCoreToken(n: number(action["token"]))
        }
        switch op {
        case "wait":
            let count = (action["recorded"] as! NSNumber).intValue
            self.await { self.host.recorder.recordedCount >= count }
        case "waitLog":
            let event = action["event"] as! String
            let deadline = Date(timeIntervalSinceNow: 5.0)
            while !self.logged().contains(event) && Date() < deadline {
                usleep(2000)
            }
        case "chainCause":
            let groups = (action["groups"] as? [[String: Any]])?.map(pushGroup)
            let runningPoll = (action["runningPoll"] as? NSNumber).map { NetworkRequestId(value: $0.int64Value) }
            let value: SyncCoreInput = groups.map { .pushed(groups: syncCoreGroups($0, runningPoll: runningPoll), source: NSObject()) } ?? input(action["input"] as! [String: Any])
            self.log("cause:\(syncCoreChainCause(value).map { "\($0)" } ?? "none")")
        case "stillShown":
            let shown = (action["shown"] as? [NSNumber]).map { Set($0.map { $0.int32Value }) }
            self.log("shown:\(syncCoreOutboxStillShown(shown, first: number(action["first"])))")
        case "mark":
            self.log("mark:\(action["name"] as! String)")
        case "sleep":
            usleep(useconds_t((action["ms"] as! NSNumber).uint32Value * 1000))
        default:
            self.queue.sync {
                switch op {
                case "launch":
                    self.host.launch(foreground: self.foreground.get(), connected: self.connected.get())
                case "launchDefault":
                    self.host.launch(foreground: .never())
                case "foreground":
                    self.foreground.set(action["value"] as! Bool)
                case "connected":
                    self.connected.set(action["value"] as! Bool)
                case "poll":
                    let name = id
                    self.host.poll { [weak self] in
                        self?.log("polled:\(name)")
                    }
                case "startOthers":
                    self.host.startOthers()
                case "enableRefresh":
                    self.host.enableRefresh()
                case "barrier":
                    let name = id
                    self.host.addBarrierSubscriber(id: name) { [weak self] ids in
                        self?.log("barrier:\(name):\(ids.map { $0.id })")
                    }
                case "removeBarrier":
                    self.host.removeBarrierSubscriber(id: id)
                case "custom":
                    let name = id
                    self.host.addCustom(id: name, signal: Signal { [weak self] subscriber in
                        self?.log("custom:\(name)")
                        self?.customs[name] = {
                            subscriber.putNext(Void())
                            subscriber.putCompletion()
                        }
                        return EmptyDisposable
                    })
                case "complete":
                    self.customs.removeValue(forKey: id)?()
                case "prebuilt":
                    self.host.addPrebuilt(prebuilt(), completion: { [weak self] in
                        self?.log("prebuilt")
                    })
                case "resetsEnded":
                    let events = (action["events"] as? [NSNumber]).map { _ in AccountFinalStateEvents(addedIncomingMessageIds: messageIds(action["events"])) }
                    self.host.channelResetsEnded(events: events)
                case "feed":
                    self.host.feed(input(action["input"] as! [String: Any]))
                case "pushed":
                    self.host.pushed((action["groups"] as! [[String: Any]]).map(pushGroup))
                case "runningPoll":
                    self.host.runningPoll = (token: token, id: NetworkRequestId(value: (action["request"] as! NSNumber).int64Value))
                case "pollFinished":
                    self.host.pollFinished(token)
                case "inFlight":
                    let name = "\(action["domain"] as! String):\(token.n)"
                    switch action["domain"] as! String {
                    case "account":
                        self.track(self.host.inFlight(token), name)
                    case "channel":
                        self.track(self.host.channelInFlight(token), name)
                    case "chatList":
                        self.track(self.host.chatListInFlight(token), name)
                    case "topicList":
                        self.track(self.host.topicListInFlight(token), name)
                    case "readState":
                        self.track(self.host.readStateInFlight(token), name)
                    case "outbox":
                        self.track(self.host.outboxInFlight(token), name)
                    case "history":
                        self.track(self.host.historyInFlight(token), name)
                    case "refs":
                        self.track(self.host.refsInFlight(token), name)
                    case "refresh":
                        self.track(self.host.refreshInFlight(token), name)
                    default:
                        self.track(self.host.countersInFlight(token), name)
                    }
                case "refreshEnd":
                    switch action["kind"] as! String {
                    case "answered":
                        self.host.feedRefresh(.answered(token: token, next: nil))
                    case "failed":
                        self.host.feedRefresh(.failed(token: token))
                    default:
                        self.host.refreshTailEnded(token)
                    }
                case "settle":
                    let name = id
                    if let timers = action["timers"] as? Bool {
                        self.host.whenChannelWorkSettled(includingTimers: timers) { [weak self] in
                            self?.log("settled:\(name)")
                        }
                    } else {
                        self.host.whenChannelWorkSettled { [weak self] in
                            self?.log("settled:\(name)")
                        }
                    }
                case "beginRead":
                    self.host.beginChannelRead()
                case "endRead":
                    self.host.endChannelRead()
                case "counterWaiter":
                    let name = id
                    self.host.fillMessageCounter(key: MessageCounterKey(peerId: PeerId(Int64(name)), threadId: nil, kind: .mention), range: 1 ... 9, completion: { [weak self] in
                        self?.log("filled:\(name)")
                    })
                case "firstLaunchPage":
                    self.host.firstLaunchPages[number(action["token"])] = nil
                case "chainEndPts":
                    self.host.chainEndPts = id
                    self.host.resetCount = Int(id) + 1
                case "stop":
                    self.host.tearDown()
                case "snapshot":
                    var references = "inline"
                    switch self.host.referencePolicy {
                    case .inline:
                        references = "inline"
                    case .inlineOnce:
                        references = "inlineOnce"
                    case .storeFirst:
                        references = "storeFirst"
                    }
                    self.snapshots.append([
                        "recorded": self.host.recorder.recordedCount,
                        "held": self.host.priorityHeld,
                        "phase": "\(self.host.priorityPhase)",
                        "capReleases": self.host.priorityCapReleases,
                        "chainEndTaken": self.host.chainEndTaken(),
                        "references": references,
                        "runningPoll": self.host.runningPoll.map { "\($0.token.n):\($0.id.value)" } ?? "",
                        "observes": self.host.observes,
                        "chainEndPts": self.host.chainEndPts.map { Int($0) } ?? -1,
                        "resetCount": self.host.resetCount
                    ])
                default:
                    fatalError(op)
                }
            }
        }
    }
}

func observeLinkedCoreHostAccount(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let savedCap = SyncCoreHost.priorityCapMillis
    let savedStores = SyncCoreHost.storesFirst
    SyncCoreHost.priorityCapMillis = (input["cap"] as? NSNumber)?.uint64Value ?? 10000
    SyncCoreHost.storesFirst = input["storesFirst"] as? Bool ?? true
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
        SyncCoreHost.storesFirst = savedStores
    }
    let run = HostRun(input)
    defer {
        run.queue.sync {
            run.host.tearDown()
            run.host = nil
        }
    }
    for action in input["actions"] as! [[String: Any]] {
        run.run(action)
    }
    let data = run.queueValue { run.host.recorder.json() }
    guard let data, let trace = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return ["trace": trace["entries"]!, "events": run.logged(), "snapshots": run.snapshots] as [String: Any]
}
#endif

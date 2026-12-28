#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class R7Crypto: ConferenceCallE2EContextState {
    func getEmojiState() -> Data? { nil }
    func getParticipantIds() -> [Int64] { [] }
    func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] { [] }
    func getParticipantLatencies() -> [Int64: Double] { [:] }
    func applyBlock(block: Data) -> Bool { true }
    func applyBroadcastBlock(block: Data) {}
    func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? { nil }
    func takeOutgoingBroadcastBlocks() -> [Data] { [] }
    func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? { Data([1, 2, 3, 4]) }
    func decrypt(message: Data, userId: Int64) -> Data? { nil }
}

private func r7Signal(_ semaphore: DispatchSemaphore) {
    XCTAssertEqual(semaphore.wait(timeout: .now() + 25), .success)
}

private func r7Wait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    XCTAssertTrue(condition())
}

private func r7Drain(_ account: Account, host: OfflineAccountCase, engine: ScriptedEngine) throws {
    for _ in 0 ..< 4 {
        engine.enqueue("help.getNearestDc", [.error("PROBE")])
        _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
        let done = XCTestExpectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        host.wait(for: [done], timeout: 20)
    }
}

private func r7Gate(_ account: Account) -> DispatchSemaphore {
    let started = DispatchSemaphore(value: 0)
    let gate = DispatchSemaphore(value: 0)
    let _ = account.postbox.transaction { _ -> Void in
        started.signal()
        _ = gate.wait(timeout: .now() + 25)
    }.start()
    r7Signal(started)
    return gate
}

private func r7Participants(_ account: Account, host: OfflineAccountCase) -> GroupCallParticipantsContext {
    let participant = GroupCallParticipantsContext.Participant(
        id: .peer(PeerId(5)),
        peer: EnginePeer(host.fixtureUser(5)),
        ssrc: 42,
        videoDescription: nil,
        presentationDescription: nil,
        joinTimestamp: 100,
        raiseHandRating: nil,
        hasRaiseHand: false,
        activityTimestamp: nil,
        activityRank: nil,
        muteState: nil,
        volume: nil,
        about: nil,
        joinedVideo: false,
        paidStarsTotal: nil
    )
    return GroupCallParticipantsContext(
        account: account,
        peerId: PeerId(5),
        myPeerId: PeerId(1000),
        id: 900,
        reference: .id(id: 900, accessHash: 901),
        state: GroupCallParticipantsContext.State(
            participants: [participant],
            nextParticipantsFetchOffset: nil,
            adminIds: [],
            isCreator: true,
            defaultParticipantsAreMuted: .init(isMuted: false, canChange: true),
            messagesAreEnabled: .init(isEnabled: true, canChange: true, sendPaidMessagesStars: nil),
            sortAscending: true,
            recordingStartTimestamp: nil,
            title: nil,
            scheduleTimestamp: nil,
            subscribedToScheduled: false,
            totalCount: 1,
            isVideoEnabled: false,
            unmutedVideoLimit: 0,
            isStream: false,
            sendPaidMessagesStars: nil,
            defaultSendAs: nil,
            version: 1
        ),
        previousServiceState: nil,
        e2eContext: nil
    )
}

private func r7Messages(_ account: Account, isLiveStream: Bool, e2eContext: ConferenceCallE2EContext? = nil) -> GroupCallMessagesContext {
    GroupCallMessagesContext(
        account: account,
        appConfig: AppConfiguration.defaultValue,
        callId: 900,
        reference: .id(id: 900, accessHash: 901),
        e2eContext: e2eContext,
        messageLifetime: 600,
        isLiveStream: isLiveStream
    )
}

private func r7Prepare(_ account: Account, host: OfflineAccountCase) throws {
    try host.seedUsers([5, 1000], in: account)
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
        return true
    })
}

private func r7Mute(_ value: Any?) throws -> (GroupCallParticipantsContext.Participant.MuteState, Int32?) {
    let fields = try XCTUnwrap(value as? [String: Any])
    let state = GroupCallParticipantsContext.Participant.MuteState(
        canUnmute: try XCTUnwrap(fields["canUnmute"] as? Bool),
        mutedByYou: try XCTUnwrap(fields["mutedByYou"] as? Bool)
    )
    return (state, (fields["volume"] as? NSNumber)?.int32Value)
}

private func r7Rows(_ messages: [GroupCallMessagesContext.Message]) -> [[Any]] {
    messages.map { message in
        [message.id.space == .local ? "local" : "remote", message.id.id, message.author?.id.id._internalGetInt64Value() ?? 0] as [Any]
    }
}

func observeLinkedR7Calls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    var out: Any = NSNull()
    try host.withAccount { account, engine in
        try r7Prepare(account, host: host)
        switch kind {
        case "mute_reentry":
            let a = try r7Mute(input["a"])
            let b = try r7Mute(input["b"])
            let c = try r7Mute(input["c"])
            let context = r7Participants(account, host: host)
            let emissions = Atomic<[Any]>(value: [])
            var reentryArmed = false
            let subscription = context.state.start(next: { state in
                let participant = state.participants.first
                var row: Any = NSNull()
                if let muteState = participant?.muteState {
                    row = [muteState.canUnmute, muteState.mutedByYou, participant?.volume.flatMap { $0 as Any } ?? NSNull()] as [Any]
                }
                _ = emissions.modify { $0 + [row] }
                if reentryArmed {
                    reentryArmed = false
                    context.updateMuteState(peerId: PeerId(5), muteState: c.0, volume: c.1, raiseHand: nil)
                }
            })
            defer { subscription.dispose() }
            context.updateMuteState(peerId: PeerId(5), muteState: a.0, volume: a.1, raiseHand: nil)
            reentryArmed = true
            context.updateMuteState(peerId: PeerId(5), muteState: b.0, volume: b.1, raiseHand: nil)
            out = emissions.with { $0 }
            try r7Drain(account, host: host, engine: engine)
        case "released_update":
            let keep = try XCTUnwrap(input["keep"] as? Bool)
            var context: GroupCallParticipantsContext? = r7Participants(account, host: host)
            weak var weakContext = context
            let events = Atomic<[[Any]]>(value: [])
            let subscription = try XCTUnwrap(context).memberEvents.start(next: { event in
                _ = events.modify { $0 + [[event.peerId.id._internalGetInt64Value(), event.joined] as [Any]] }
            })
            defer { subscription.dispose() }
            let gate = r7Gate(account)
            context?.addUpdates(updates: [.state(update: .init(participantUpdates: [
                .init(peerId: PeerId(5), ssrc: nil, videoDescription: nil, presentationDescription: nil, joinTimestamp: 100, activityTimestamp: nil, raiseHandRating: nil, muteState: nil, participationStatusChange: .left, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil, isMin: false)
            ], version: 2, removePendingMuteStates: []))])
            if !keep {
                context = nil
            }
            gate.signal()
            _ = try host.first(account.postbox.transaction { _ -> Bool in true })
            try r7Drain(account, host: host, engine: engine)
            out = ["events": events.with { $0 }, "released": weakContext == nil]
        case "released_send", "released_delete_all":
            let keep = try XCTUnwrap(input["keep"] as? Bool)
            var context: GroupCallMessagesContext? = r7Messages(account, isLiveStream: false)
            weak var weakContext = context
            let ready = Atomic<Bool>(value: false)
            let subscription = try XCTUnwrap(context).state.start(next: { _ in
                _ = ready.swap(true)
            })
            defer { subscription.dispose() }
            r7Wait { ready.with { $0 } }
            let gate = r7Gate(account)
            let method: String
            if kind == "released_send" {
                method = "phone.sendGroupCallMessage"
                context?.send(fromId: PeerId(1000), isAdmin: false, randomId: 77, text: "kept", entities: [], paidStars: nil)
            } else {
                method = "phone.deleteGroupCallParticipantMessages"
                context?.deleteAllMessages(authorId: PeerId(5), reportSpam: false)
            }
            if !keep {
                context = nil
            }
            gate.signal()
            _ = try host.first(account.postbox.transaction { _ -> Bool in true })
            if keep {
                r7Wait { engine.payloads(method).count == 1 }
            }
            try r7Drain(account, host: host, engine: engine)
            out = ["requests": engine.payloads(method).count, "released": weakContext == nil]
        case "released_incoming":
            let keep = try XCTUnwrap(input["keep"] as? Bool)
            let bytes = try XCTUnwrap(input["updates"] as? [UInt8])
            let updates = try XCTUnwrap(Api.parse(Buffer(data: Data(bytes))) as? Api.Updates)
            guard case let .updates(data) = updates else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var context: GroupCallMessagesContext? = r7Messages(account, isLiveStream: false)
            weak var weakContext = context
            let counts = Atomic<[Int]>(value: [])
            let subscription = try XCTUnwrap(context).state.start(next: { state in
                _ = counts.modify { $0 + [state.messages.count] }
            })
            defer { subscription.dispose() }
            r7Wait { !counts.with { $0.isEmpty } }
            let dispatched = Atomic<Bool>(value: false)
            let pipeSubscription = account.stateManager.groupCallMessageUpdates.start(next: { _ in
                _ = dispatched.swap(true)
            })
            defer { pipeSubscription.dispose() }

            let firstEntered = DispatchSemaphore(value: 0)
            let firstGate = DispatchSemaphore(value: 0)
            let firstOnce = Atomic<Bool>(value: false)
            let firstBlocker = try XCTUnwrap(context).state.start(next: { _ in
                if !firstOnce.swap(true) {
                    firstEntered.signal()
                    _ = firstGate.wait(timeout: .now() + 25)
                }
            })
            defer { firstBlocker.dispose() }
            r7Signal(firstEntered)

            account.stateManager.addUpdateGroups(groupUpdates(data.updates, users: data.users, chats: data.chats, date: data.date, seqRange: nil))
            r7Wait { dispatched.with { $0 } }
            let gate = r7Gate(account)

            let secondEntered = DispatchSemaphore(value: 0)
            let secondGate = DispatchSemaphore(value: 0)
            let secondOnce = Atomic<Bool>(value: false)
            let secondBlocker = try XCTUnwrap(context).state.start(next: { _ in
                if !secondOnce.swap(true) {
                    secondEntered.signal()
                    _ = secondGate.wait(timeout: .now() + 25)
                }
            })
            defer { secondBlocker.dispose() }
            firstGate.signal()
            r7Signal(secondEntered)

            if !keep {
                context = nil
            }
            gate.signal()
            _ = try host.first(account.postbox.transaction { _ -> Bool in true })
            secondGate.signal()
            if keep {
                r7Wait { counts.with { $0.contains(1) } }
            }
            try r7Drain(account, host: host, engine: engine)
            out = ["maxMessages": counts.with { $0.max() ?? -1 }, "released": weakContext == nil]
        case "duplicate_random_id":
            let remove = try XCTUnwrap(input["remove"] as? [[String: Any]])
            let reply = try XCTUnwrap(input["reply"] as? [UInt8])
            let replyGate = DispatchGroup()
            replyGate.enter()
            engine.enqueue("phone.sendGroupCallMessage", [.after(replyGate, delay: .milliseconds(0), Data(reply))])
            let context = r7Messages(account, isLiveStream: true)
            let latest = Atomic<GroupCallMessagesContext.State?>(value: nil)
            let subscription = context.state.start(next: { state in
                _ = latest.swap(state)
            })
            defer { subscription.dispose() }
            r7Wait { latest.with { $0 != nil } }
            context.send(fromId: PeerId(1000), isAdmin: false, randomId: 5, text: "first", entities: [], paidStars: nil)
            r7Wait { engine.payloads("phone.sendGroupCallMessage").count == 1 }
            context.send(fromId: PeerId(5), isAdmin: false, randomId: 5, text: "second", entities: [], paidStars: 100)
            r7Wait { engine.payloads("phone.sendGroupCallMessage").count == 2 }
            let snapshot: () -> [String: Any] = {
                latest.with { state in
                    ["messages": r7Rows(state?.messages ?? []), "pinned": r7Rows(state?.pinnedMessages ?? [])] as [String: Any]
                }
            }
            replyGate.leave()
            r7Wait { latest.with { $0?.messages.first?.id.space == .remote } }
            var snapshots: [Any] = [snapshot()]
            for step in remove {
                let before = latest.with { ($0?.messages.count ?? 0) + ($0?.pinnedMessages.count ?? 0) }
                if let author = step["author"] as? NSNumber {
                    context.deleteAllMessages(authorId: PeerId(author.int64Value), reportSpam: false)
                } else {
                    let local = try XCTUnwrap(step["local"] as? Bool)
                    let id = try XCTUnwrap(step["id"] as? NSNumber).int64Value
                    context.deleteMessage(id: .init(space: local ? .local : .remote, id: id), reportSpam: false)
                }
                r7Wait { latest.with { ($0?.messages.count ?? 0) + ($0?.pinnedMessages.count ?? 0) } < before }
                snapshots.append(snapshot())
            }
            out = snapshots
            try r7Drain(account, host: host, engine: engine)
        case "unencodable_text":
            let units = try XCTUnwrap(input["units"] as? [NSNumber]).map { $0.uint16Value }
            let text = units.withUnsafeBufferPointer { NSString(characters: $0.baseAddress!, length: $0.count) } as String
            let e2eContext = ConferenceCallE2EContext(engine: TelegramEngine(account: account), callId: 900, accessHash: 901, userId: 1000, reference: .id(id: 900, accessHash: 901), keyPair: TelegramKeyPair(id: 1, publicKey: try XCTUnwrap(TelegramPublicKey(data: Data(count: 32)))), initializeState: { _, _, _ in nil })
            let crypto = R7Crypto()
            _ = e2eContext.state.modify { holder in
                holder.state = crypto
                return holder
            }
            let context = r7Messages(account, isLiveStream: false, e2eContext: e2eContext)
            context.send(fromId: PeerId(1000), isAdmin: false, randomId: 5, text: text, entities: [], paidStars: nil)
            r7Wait { engine.payloads("phone.sendGroupCallEncryptedMessage").count + engine.payloads("phone.sendGroupCallMessage").count == 1 }
            try r7Drain(account, host: host, engine: engine)
            let plain = engine.payloads("phone.sendGroupCallMessage")
            out = [
                "encrypted": engine.payloads("phone.sendGroupCallEncryptedMessage").count,
                "plain": plain.count,
                "plainPayload": plain.first.map { [UInt8]($0) } ?? []
            ] as [String: Any]
        case "call_log":
            let writable = try XCTUnwrap(input["writable"] as? Bool)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("r7-call-log-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let log = root.appendingPathComponent("log.txt")
            try Data("call log".utf8).write(to: log)
            let blocked = root.appendingPathComponent("blocked")
            try Data().write(to: blocked)
            TempBox.initializeShared(basePath: writable ? root.path : blocked.path, processType: "linked-r7-calls", launchSpecificId: 1)
            defer {
                TempBox.initializeShared(basePath: FileManager.default.temporaryDirectory.appendingPathComponent("r7-call-log-after").path, processType: "linked-r7-calls", launchSpecificId: 1)
            }
            let success = Data([0xb5, 0x75, 0x72, 0x99])
            engine.enqueue("upload.saveFilePart", [.value(success)])
            engine.enqueue("phone.saveCallLog", [.value(success)])
            _ = try host.terminal(TelegramEngine(account: account).calls.saveCompleteCallDebugLog(callId: CallId(id: 900, accessHash: 901), logPath: log.path))
            out = [
                "uploads": engine.payloads("upload.saveFilePart").count,
                "saves": engine.payloads("phone.saveCallLog").count
            ]
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return out
}
#endif

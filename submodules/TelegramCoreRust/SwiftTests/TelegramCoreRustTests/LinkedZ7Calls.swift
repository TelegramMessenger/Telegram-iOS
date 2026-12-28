#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func z7cInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func z7cData(_ value: Any?) throws -> Data {
    let bytes = try XCTUnwrap(value as? [UInt8])
    return Data(bytes)
}

private func z7cParse<T>(_ data: Data) throws -> T {
    try XCTUnwrap(Api.parse(Buffer(data: data)) as? T)
}

private func z7cWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
}

private func z7cMain(_ host: OfflineAccountCase) {
    let done = XCTestExpectation(description: "main")
    DispatchQueue.main.async { done.fulfill() }
    host.wait(for: [done], timeout: 20)
}

private func z7cParticipant(_ peerId: Int64, rating: Int64?, host: OfflineAccountCase) -> GroupCallParticipantsContext.Participant {
    GroupCallParticipantsContext.Participant(
        id: .peer(PeerId(peerId)),
        peer: EnginePeer(host.fixtureUser(peerId)),
        ssrc: 42,
        videoDescription: nil,
        presentationDescription: nil,
        joinTimestamp: 100,
        raiseHandRating: rating,
        hasRaiseHand: rating != nil,
        activityTimestamp: nil,
        activityRank: nil,
        muteState: nil,
        volume: nil,
        about: nil,
        joinedVideo: false,
        paidStarsTotal: nil
    )
}

private func z7cInitialState(participants: [GroupCallParticipantsContext.Participant]) -> GroupCallParticipantsContext.State {
    GroupCallParticipantsContext.State(
        participants: participants,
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
        totalCount: participants.count,
        isVideoEnabled: false,
        unmutedVideoLimit: 0,
        isStream: false,
        sendPaidMessagesStars: nil,
        defaultSendAs: nil,
        version: 1
    )
}

func observeLinkedZ7Calls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    switch kind {
    case "participant_eq":
        let a = z7cParticipant(5, rating: (input["a"] as? NSNumber)?.int64Value, host: host)
        let b = z7cParticipant(5, rating: (input["b"] as? NSNumber)?.int64Value, host: host)
        return a == b
    case "live_chat_params":
        let json: JSON = .dictionary([
            "stars_groupcall_message_limits": .array([
                .dictionary([
                    "stars": .number(10),
                    "pin_period": .number(30),
                    "text_length_max": .number(80),
                    "emoji_max": .number(2),
                    "color_bg": .string("ff00aa")
                ])
            ])
        ])
        let params = LiveChatMessageParams(appConfig: AppConfiguration(data: json, hash: 0))
        return params.paramSets.map { [$0.minStars, $0.pinPeriod as Any? ?? NSNull(), $0.maxMessageLength, $0.maxEmojiCount, $0.color as Any? ?? NSNull()] as [Any] }
    case "participants_ops":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([5, 6, 1000], in: account)
            let recordReply = try z7cData(input["recordReply"])
            let muteReply = try z7cData(input["muteReply"])
            let videoReply = try z7cData(input["videoReply"])
            engine.enqueue("phone.toggleGroupCallRecord", [.value(recordReply)])
            let muteGate = DispatchGroup()
            muteGate.enter()
            let videoGate = DispatchGroup()
            videoGate.enter()
            engine.enqueue("phone.editGroupCallParticipant", [
                .after(muteGate, delay: .milliseconds(0), muteReply),
                .after(videoGate, delay: .milliseconds(0), videoReply)
            ])
            let ref = InternalGroupCallReference.id(id: 900, accessHash: 901)
            let p5 = z7cParticipant(5, rating: nil, host: host)
            var context: GroupCallParticipantsContext? = GroupCallParticipantsContext(
                account: account,
                peerId: PeerId(5),
                myPeerId: PeerId(1000),
                id: 900,
                reference: ref,
                state: z7cInitialState(participants: [p5]),
                previousServiceState: nil,
                e2eContext: nil
            )
            let states = Atomic<[GroupCallParticipantsContext.State]>(value: [])
            let sub = context!.state.start(next: { state in
                _ = states.modify { $0 + [state] }
            })
            defer { sub.dispose() }
            z7cMain(host)

            context!.updateShouldBeRecording(true, title: "Rec", videoOrientation: true)
            z7cWait { engine.payloads("phone.toggleGroupCallRecord").count == 1 }
            z7cMain(host)
            _ = try host.first(account.stateManager.addCustomOperation(.single(true)))

            context!.updateMuteState(peerId: PeerId(5), muteState: .init(canUnmute: false, mutedByYou: true), volume: 5000, raiseHand: nil)
            z7cWait { engine.payloads("phone.editGroupCallParticipant").count == 1 }

            context!.addUpdates(updates: [
                .call(
                    isTerminated: false,
                    defaultParticipantsAreMuted: .init(isMuted: false, canChange: true),
                    messagesAreEnabled: .init(isEnabled: true, canChange: true, sendPaidMessagesStars: nil),
                    title: nil,
                    recordingStartTimestamp: nil,
                    scheduleTimestamp: nil,
                    isVideoEnabled: false,
                    participantCount: 1,
                    isMin: false
                )
            ])
            z7cMain(host)

            context!.updateVideoState(peerId: PeerId(5), isVideoMuted: true, isVideoPaused: false, isPresentationPaused: nil)
            z7cWait { engine.payloads("phone.editGroupCallParticipant").count == 2 }

            let stateCountBeforeRelease = states.with { $0.count }
            let mutedInOverlay = states.with { $0.last?.participants.first?.muteState?.mutedByYou ?? false }
            let volumeInOverlay = states.with { $0.last?.participants.first?.volume ?? 0 }

            context = nil
            muteGate.leave()
            videoGate.leave()
            for _ in 0 ..< 4 {
                engine.enqueue("help.getNearestDc", [.error("PROBE")])
                _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
                z7cMain(host)
            }
            out = [
                "recordRequests": engine.payloads("phone.toggleGroupCallRecord").map { [UInt8]($0) },
                "editCount": engine.payloads("phone.editGroupCallParticipant").count,
                "stateCountBeforeRelease": stateCountBeforeRelease,
                "mutedInOverlay": mutedInOverlay,
                "volumeInOverlay": volumeInOverlay
            ]
        }
        return out
    case "messages_ops":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([5, 1000], in: account)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
                return true
            })
            let starsReply = try z7cData(input["starsReply"])
            let sendReply = try z7cData(input["sendReply"])
            engine.enqueue("phone.getGroupCallStars", [.value(starsReply)])
            engine.enqueue("phone.sendGroupCallMessage", [.value(sendReply)])
            let ref = InternalGroupCallReference.id(id: 900, accessHash: 901)
            let context = GroupCallMessagesContext(
                account: account,
                appConfig: AppConfiguration.defaultValue,
                callId: 900,
                reference: ref,
                e2eContext: nil,
                messageLifetime: 10,
                isLiveStream: true
            )
            let latest = Atomic<GroupCallMessagesContext.State?>(value: nil)
            let sub = context.state.start(next: { state in
                _ = latest.swap(state)
            })
            defer { sub.dispose() }
            z7cWait { latest.with { $0 != nil } }

            context.updateSettings(minMessagePrice: 5)
            context.sendStars(fromId: PeerId(1000), isAdmin: false, amount: 10, delay: true)
            z7cWait { latest.with { ($0?.pinnedMessages.count ?? 0) == 1 } }
            let pinnedAfterAdd = latest.with { $0?.pinnedMessages.count ?? -1 }

            context.sendStars(fromId: PeerId(1000), isAdmin: false, amount: -6, delay: true)
            z7cWait { latest.with { ($0?.pinnedMessages.count ?? -1) == 0 && ($0?.pendingMyStars ?? -1) == 4 } }
            let pinnedAfterDrop = latest.with { $0?.pinnedMessages.count ?? -1 }
            let pendingAfterDrop = latest.with { $0?.pendingMyStars ?? -1 }

            context.commitSendStars()
            z7cWait { engine.payloads("phone.sendGroupCallMessage").count == 1 }
            for _ in 0 ..< 3 {
                engine.enqueue("help.getNearestDc", [.error("PROBE")])
                _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
                z7cMain(host)
            }
            let pendingAfterNonMatchingReply = latest.with { $0?.pendingMyStars ?? -1 }

            context.updateSettings(minMessagePrice: 1)
            var paidBytes = try z7cData(input["expiringUpdate"])
            let dateOffset = Int(try z7cInt(input["dateOffset"]))
            let ttlOffset = Int32(try z7cInt(input["ttlOffset"]))
            let now = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            let targetDate = UInt32(bitPattern: now + ttlOffset)
            paidBytes[dateOffset] = UInt8(truncatingIfNeeded: targetDate)
            paidBytes[dateOffset + 1] = UInt8(truncatingIfNeeded: targetDate >> 8)
            paidBytes[dateOffset + 2] = UInt8(truncatingIfNeeded: targetDate >> 16)
            paidBytes[dateOffset + 3] = UInt8(truncatingIfNeeded: targetDate >> 24)
            let apiUpdates: Api.Updates = try z7cParse(paidBytes)
            guard case let .updates(updatesData) = apiUpdates else {
                throw CocoaError(.fileReadCorruptFile)
            }
            account.stateManager.addUpdateGroups(groupUpdates(updatesData.updates, users: updatesData.users, chats: updatesData.chats, date: updatesData.date, seqRange: nil))
            z7cWait { latest.with { ($0?.pinnedMessages.count ?? 0) == 1 } }
            let pinnedBeforeExpiry = latest.with { $0?.pinnedMessages.count ?? -1 }

            z7cWait { latest.with { ($0?.pinnedMessages.count ?? -1) == 0 } }
            let pinnedAfterExpiry = latest.with { $0?.pinnedMessages.count ?? -1 }
            let messagesAfterExpiry = latest.with { $0?.messages.count ?? -1 }

            out = [
                "pinnedAfterAdd": pinnedAfterAdd,
                "pinnedAfterDrop": pinnedAfterDrop,
                "pendingAfterDrop": pendingAfterDrop,
                "pendingAfterNonMatchingReply": pendingAfterNonMatchingReply,
                "pinnedBeforeExpiry": pinnedBeforeExpiry,
                "pinnedAfterExpiry": pinnedAfterExpiry,
                "messagesAfterExpiry": messagesAfterExpiry,
                "sendMessageCount": engine.payloads("phone.sendGroupCallMessage").count
            ]
        }
        return out
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

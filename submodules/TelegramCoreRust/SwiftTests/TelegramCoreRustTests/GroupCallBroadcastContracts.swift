import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let broadcastCall = wireWords(0xd8aa840f) + wireLong(73) + wireLong(94)
private let broadcastSender = wireWords(0xdde8a54c) + wireLong(7) + wireLong(1007)
private let sendMethod = "phone.sendGroupCallMessage"
private let donorMethod = "phone.getGroupCallStars"

private func broadcastString(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func broadcastUpdates(_ rows: [Data]) -> Data {
    var data = wireWords(0x74ae4240) + wireVector(rows)
    data += wireVector([]) + wireVector([])
    return data + wireWords(7200, 0)
}

private func messageAck(_ id: UInt32, _ randomId: Int64) -> ScriptedEngine.Reply {
    let different = wireWords(0x4e90bfd6, 888) + wireLong(randomId &+ 1)
    let matching = wireWords(0x4e90bfd6, id) + wireLong(randomId)
    return .value(broadcastUpdates([different, matching]))
}

private func streamPartRequest(scale: Int32, video: Bool) -> Data {
    var data = wireWords(0xbe5335be, 0, 0x0598a92a, video ? 1 : 0) + broadcastCall
    data += wireLong(98765) + wireWords(UInt32(bitPattern: scale))
    if video { data += wireWords(6, 2) }
    return data + wireLong(0) + wireWords(video ? 524288 : 131072)
}

final class GroupCallBroadcastContracts: OfflineAccountCase {
    private typealias Chat = GroupCallMessagesContext

    private func chat(_ account: Account, live: Bool = true) -> Chat {
        Chat(account: account, appConfig: .defaultValue, callId: 73, reference: .id(id: 73, accessHash: 94),
             e2eContext: nil, messageLifetime: 42, isLiveStream: live)
    }

    private func stream(_ account: Account, _ engine: ScriptedEngine) throws -> AudioBroadcastDataSource {
        var page = wireWords(0x9e727aad, 0xefb2b617, 16) + wireLong(73) + wireLong(94)
        page += wireWords(3, 2, 5, 1) + wireVector([]) + broadcastString("")
        page += wireVector([]) + wireVector([])
        engine.enqueue("phone.getGroupCall", [.value(page)])
        return try XCTUnwrap(first(_internal_getAudioBroadcastDataSource(account: account, callId: 73, accessHash: 94)))
    }

    func testBroadcastPartScalesLimitsAndUnsupportedDurations() throws {
        try withAccount { account, engine in
            let source = try stream(account, engine)
            func audio(_ duration: Int64) throws -> GetAudioBroadcastPartResult {
                try first(_internal_getAudioBroadcastPart(dataSource: source, callId: 73, accessHash: 94,
                    timestampIdMilliseconds: 98765, durationMilliseconds: duration))
            }
            func video(_ duration: Int64) throws -> GetAudioBroadcastPartResult {
                try first(_internal_getVideoBroadcastPart(dataSource: source, callId: 73, accessHash: 94,
                    timestampIdMilliseconds: 98765, durationMilliseconds: duration, channelId: 6, quality: 2))
            }
            for part in [try audio(32000), try video(250)] {
                guard case .notReady = part.status else { return XCTFail() }
                XCTAssertEqual(part.responseTimestamp, 98.765, accuracy: 0.00001)
            }
            XCTAssertTrue(engine.payloads("upload.getFile").isEmpty)
            let file = wireWords(0x096a18d5, 0xaa963b05, 1) + broadcastString("chunk")
            engine.enqueue("upload.getFile", Array(repeating: .value(file), count: 5))
            for part in [try audio(1000), try audio(500), try video(1000), try video(500), try video(32000)] {
                guard case let .data(bytes) = part.status else { return XCTFail() }
                XCTAssertEqual(bytes, Data("chunk".utf8))
                XCTAssertEqual(part.responseTimestamp, 7200)
            }
            let expected: [Data] = [
                streamPartRequest(scale: 0, video: false), streamPartRequest(scale: 1, video: false),
                streamPartRequest(scale: 0, video: true), streamPartRequest(scale: 1, video: true),
                streamPartRequest(scale: -5, video: true)
            ]
            XCTAssertEqual(engine.payloads("upload.getFile"), expected)
        }
    }

    func testBroadcastPartErrorsSeparateRejoinFromClockResyncAndRetry() throws {
        try withAccount { account, engine in
            let source = try stream(account, engine)
            let redirect = wireWords(0xf18cda44, 2, 0, 0, 0) + wireVector([])
            for video in [false, true] {
                let replies: [ScriptedEngine.Reply] = [.error("GROUPCALL_JOIN_MISSING"), .error("FLOOD_WAIT_60"),
                    .error("TIME_TOO_BIG"), .value(redirect), .error("TIME_INVALID"), .error("TIME_TOO_SMALL"),
                    .error("VIDEO_CHANNEL_INVALID"), .error("OTHER")]
                engine.enqueue("upload.getFile", replies)
                for index in replies.indices {
                    let part: GetAudioBroadcastPartResult
                    if video {
                        part = try first(_internal_getVideoBroadcastPart(dataSource: source, callId: 73, accessHash: 94,
                            timestampIdMilliseconds: 98765, durationMilliseconds: 500, channelId: 6, quality: 2))
                    } else {
                        part = try first(_internal_getAudioBroadcastPart(dataSource: source, callId: 73, accessHash: 94,
                            timestampIdMilliseconds: 98765, durationMilliseconds: 500))
                    }
                    XCTAssertEqual(part.responseTimestamp, 7200)
                    switch (index, part.status) {
                    case (0, .rejoinNeeded), (1...3, .notReady), (4...7, .resyncNeeded): break
                    default: XCTFail("Unexpected status for reply \(index)")
                    }
                }
            }
            XCTAssertEqual(engine.payloads("upload.getFile").count, 16)
        }
    }

    func testDisplayAsCacheReusesPeerIdsUntilClearedAndRetriesEmptyResults() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let method = "phone.getGroupCallJoinAs"
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(54))
            var group = wireWords(0x41cbf256, 0) + wireLong(54) + broadcastString("Forum")
            group += wireWords(0x37c1011c, 23, 300, 1)
            let response = wireWords(0xafe5623f) + wireVector([]) + wireVector([group]) + wireVector([])
            engine.enqueue(method, [.value(response), .error("INVALID"), .value(response)])
            func fetch() throws -> [FoundPeer] {
                try first(_internal_cachedGroupCallDisplayAsAvailablePeers(account: account, peerId: PeerId(7)))
            }
            let fresh = try XCTUnwrap(fetch().first)
            XCTAssertEqual(fresh.peer.id, groupId)
            XCTAssertEqual(fresh.subscribers, 23)
            let cached = try XCTUnwrap(fetch().first)
            XCTAssertEqual(cached.peer.id, groupId)
            XCTAssertNil(cached.subscribers)
            XCTAssertEqual(engine.payloads(method).count, 1)
            XCTAssertTrue(try terminal(_internal_clearCachedGroupCallDisplayAsAvailablePeers(account: account, peerId: PeerId(7))))
            XCTAssertTrue(try fetch().isEmpty)
            XCTAssertEqual(try fetch().first?.subscribers, 23)
            let expected: [Data] = Array(repeating: wireWords(0xef7c213a) + broadcastSender, count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testTopDonorPollAndPaidMessageAcknowledgmentShareOneStableIdentity() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8, 1000], in: account)
            let other = wireWords(0xee430c85, 9, 0x59511722) + wireLong(8) + wireLong(40)
            let own = wireWords(0xee430c85, 8, 0x59511722) + wireLong(1000) + wireLong(20)
            let anonymous = wireWords(0xee430c85, 4) + wireLong(15)
            var poll = wireWords(0x9d1dbd26) + wireLong(75) + wireVector([other, own, anonymous])
            poll += wireVector([]) + wireVector([])
            engine.enqueue(donorMethod, [.value(poll)])
            engine.enqueue(sendMethod, [messageAck(61, 901)])
            let context = chat(account)
            let initial = try first(context.state |> filter { $0.totalStars == 75 })
            XCTAssertEqual(initial.topStars.map { $0.peerId }, [PeerId(8), account.peerId, nil])
            XCTAssertEqual(initial.topStars.map { $0.isMy }, [false, true, false])
            XCTAssertEqual(initial.topStars.map { $0.isAnonymous }, [false, false, true])
            XCTAssertEqual(initial.topStars.map { $0.isTop }, [true, false, false])
            context.updateSettings(minMessagePrice: 50)
            let entity = MessageTextEntity(range: 0..<2, type: .Bold)
            context.send(fromId: PeerId(7), isAdmin: true, randomId: 901, text: "Hi", entities: [entity], paidStars: 50)
            let remote = Chat.Message.Id(space: .remote, id: 61)
            let sent = try first(context.state |> filter { $0.messages.first?.id == remote })
            let message = try XCTUnwrap(sent.messages.first)
            XCTAssertEqual(message.stableId, 0)
            XCTAssertEqual(message.author?.id, PeerId(7))
            XCTAssertEqual(message.text, "Hi")
            XCTAssertEqual(message.entities, [entity])
            XCTAssertTrue(message.isFromAdmin)
            XCTAssertFalse(message.isIncoming)
            XCTAssertEqual(message.lifetime, 120)
            XCTAssertEqual(sent.pinnedMessages.map { $0.id }, [remote])
            XCTAssertEqual(sent.pinnedMessages.first?.stableId, message.stableId)
            XCTAssertEqual(sent.pinnedMessages.first?.paidStars, 50)
            XCTAssertEqual(sent.totalStars, 125)
            XCTAssertEqual(sent.topStars.map { $0.amount }, [70, 40, 15])
            XCTAssertEqual(sent.topStars.first?.peerId, PeerId(7))
            XCTAssertEqual(sent.topStars.first?.isMy, true)
            var request = wireWords(0xb1d11410, 3) + broadcastCall + wireLong(901)
            request += wireWords(0x751f3146) + broadcastString("Hi") + wireVector([wireWords(0xbd610bc9, 0, 2)])
            request += wireLong(50) + broadcastSender
            XCTAssertEqual(engine.payloads(sendMethod), [request])
            XCTAssertEqual(engine.payloads(donorMethod), [wireWords(0x6f636302) + broadcastCall])
            context.updateSettings(minMessagePrice: 51)
            let hidden = try first(context.state |> filter { $0.pinnedMessages.isEmpty })
            XCTAssertEqual(hidden.messages, [message])
            XCTAssertEqual(hidden.totalStars, 125)
        }
    }

    func testDelayedStarsAccumulateAcrossPinThresholdAndCancelWithoutSending() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            engine.enqueue(donorMethod, [.error("GROUPCALL_INVALID")])
            let context = chat(account)
            context.updateSettings(minMessagePrice: 50)
            context.sendStars(fromId: PeerId(7), isAdmin: false, amount: 30, delay: true)
            let below = try first(context.state |> filter { $0.pendingMyStars == 30 })
            let local = try XCTUnwrap(below.messages.first)
            XCTAssertEqual(local.id.space, .local)
            XCTAssertTrue(below.pinnedMessages.isEmpty)
            XCTAssertEqual(local.lifetime, 60)
            context.sendStars(fromId: PeerId(7), isAdmin: true, amount: 20, delay: true)
            let pinned = try first(context.state |> filter { $0.pendingMyStars == 50 })
            XCTAssertEqual(pinned.pinnedMessages.first?.id, local.id)
            XCTAssertEqual(pinned.messages.first?.stableId, local.stableId)
            XCTAssertEqual(pinned.messages.first?.isFromAdmin, true)
            context.sendStars(fromId: PeerId(7), isAdmin: true, amount: 50, delay: true)
            let combined = try first(context.state |> filter { $0.pendingMyStars == 100 })
            XCTAssertEqual(combined.messages.map { $0.id }, [local.id])
            XCTAssertEqual(combined.pinnedMessages.first?.stableId, pinned.pinnedMessages.first?.stableId)
            XCTAssertEqual(combined.pinnedMessages.first?.lifetime, 300)
            XCTAssertEqual(combined.pinnedMessages.first?.paidStars, 100)
            XCTAssertEqual(combined.totalStars, 0)
            context.cancelSendStars()
            context.commitSendStars()
            let empty = try first(context.state |> filter { $0.pendingMyStars == 0 })
            XCTAssertTrue(empty.messages.isEmpty)
            XCTAssertTrue(empty.pinnedMessages.isEmpty)
            XCTAssertTrue(empty.topStars.isEmpty)
            XCTAssertTrue(engine.payloads(sendMethod).isEmpty)
        }
    }

    func testCommittedStarsReconcileBothListsOnceAndSpamDeletionClearsBoth() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            engine.enqueue(donorMethod, [.error("GROUPCALL_INVALID")])
            let context = chat(account)
            context.sendStars(fromId: PeerId(7), isAdmin: false, amount: 64, delay: true)
            let pending = try first(context.state |> filter { $0.pendingMyStars == 64 })
            let id = try XCTUnwrap(pending.messages.first?.id.id)
            engine.enqueue(sendMethod, [messageAck(87, id)])
            context.commitSendStars()
            context.commitSendStars()
            let remote = Chat.Message.Id(space: .remote, id: 87)
            let sent = try first(context.state |> filter { $0.messages.first?.id == remote })
            XCTAssertEqual(sent.pinnedMessages.first?.id, remote)
            XCTAssertEqual(sent.pendingMyStars, 0)
            XCTAssertEqual(sent.totalStars, 64)
            XCTAssertEqual(sent.topStars.first?.amount, 64)
            XCTAssertEqual(sent.topStars.first?.isTop, true)
            var request = wireWords(0xb1d11410, 3) + broadcastCall + wireLong(id)
            request += wireWords(0x751f3146) + broadcastString("") + wireVector([])
            request += wireLong(64) + broadcastSender
            XCTAssertEqual(engine.payloads(sendMethod), [request])
            let method = "phone.deleteGroupCallMessages"
            let issued = expectation(description: "Delete message")
            engine.route(method) { _ in
                issued.fulfill()
                return .value(broadcastUpdates([]))
            }
            context.deleteMessage(id: remote, reportSpam: true)
            wait(for: [issued], timeout: 5)
            let deleted = try first(context.state |> filter { $0.messages.isEmpty })
            XCTAssertTrue(deleted.pinnedMessages.isEmpty)
            XCTAssertEqual(deleted.totalStars, 64)
            let expected: [Data] = [wireWords(0xf64f54f7, 1) + broadcastCall + wireVector([wireWords(87)])]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testDeleteAuthorRemovesOnlyTheirMessagesAndPins() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8], in: account)
            engine.enqueue(donorMethod, [.error("GROUPCALL_INVALID")])
            engine.enqueue(sendMethod, [messageAck(70, 1), messageAck(80, 2), messageAck(90, 3)])
            let context = chat(account)
            for (index, author) in [PeerId(7), PeerId(8), PeerId(7)].enumerated() {
                let random = Int64(index + 1)
                context.send(fromId: author, isAdmin: false, randomId: random, text: "post", entities: [], paidStars: 25)
                let remote = Chat.Message.Id(space: .remote, id: 70 + Int64(index * 10))
                _ = try first(context.state |> filter { $0.messages.last?.id == remote })
            }
            let method = "phone.deleteGroupCallParticipantMessages"
            let issued = expectation(description: "Remove author")
            engine.route(method) { _ in
                issued.fulfill()
                return .value(broadcastUpdates([]))
            }
            context.deleteAllMessages(authorId: PeerId(7), reportSpam: true)
            wait(for: [issued], timeout: 5)
            let state = try first(context.state |> filter { $0.messages.count == 1 })
            XCTAssertEqual(state.messages.first?.author?.id, PeerId(8))
            XCTAssertEqual(state.pinnedMessages.map { $0.id.id }, [80])
            XCTAssertEqual(state.totalStars, 75)
            let expected: [Data] = [wireWords(0x1dbfeca0, 1) + broadcastCall + broadcastSender]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testOrdinaryCallSelfMessageUsesExplicitLifetimeWithoutSendAsOrPrice() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            engine.enqueue(donorMethod, [.error("OTHER")])
            engine.enqueue(sendMethod, [messageAck(105, 43)])
            let context = chat(account, live: false)
            context.send(fromId: account.peerId, isAdmin: false, randomId: 43, text: "Hello", entities: [], paidStars: nil)
            let remote = Chat.Message.Id(space: .remote, id: 105)
            let state = try first(context.state |> filter { $0.messages.first?.id == remote })
            XCTAssertEqual(state.messages.first?.lifetime, 42)
            XCTAssertNil(state.messages.first?.paidStars)
            XCTAssertTrue(state.pinnedMessages.isEmpty)
            XCTAssertEqual(state.totalStars, 0)
            var request = wireWords(0xb1d11410, 0) + broadcastCall + wireLong(43)
            request += wireWords(0x751f3146) + broadcastString("Hello") + wireVector([])
            XCTAssertEqual(engine.payloads(sendMethod), [request])
        }
    }
}

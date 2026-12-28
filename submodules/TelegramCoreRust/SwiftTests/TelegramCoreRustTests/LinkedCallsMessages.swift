#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias ChatFields = [String: Any]

private func chatRead<T>(_ value: Any?) throws -> T {
    try XCTUnwrap(value as? T)
}

private func chatInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func chatData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try chatRead(value)
    return Data(bytes)
}

private func chatOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private let chatPlainTypes: [(String, MessageTextEntityType)] = [
    ("unknown", .Unknown), ("mention", .Mention), ("hashtag", .Hashtag), ("command", .BotCommand), ("url", .Url),
    ("email", .Email), ("bold", .Bold), ("italic", .Italic), ("code", .Code), ("phone", .PhoneNumber),
    ("strike", .Strikethrough), ("underline", .Underline), ("bankCard", .BankCard), ("ton", .TonAddress), ("spoiler", .Spoiler)
]

private func chatEntity(_ row: [Any]) throws -> MessageTextEntity {
    let offset = Int(try chatInt(row[0]))
    let length = Int(try chatInt(row[1]))
    let name: String = try chatRead(row[2])
    let type: MessageTextEntityType
    switch name {
    case "pre": type = .Pre(language: row[3] as? String)
    case "textUrl": type = .TextUrl(url: try chatRead(row[3]))
    case "mentionName": type = .TextMention(peerId: PeerId(try chatInt(row[3])))
    case "quote": type = .BlockQuote(isCollapsed: try chatRead(row[3]))
    case "emoji": type = .CustomEmoji(stickerPack: nil, fileId: try chatInt(row[3]))
    case "date": type = .FormattedDate(format: nil, date: Int32(try chatInt(row[3])))
    case "custom": type = .Custom(type: Int32(try chatInt(row[3])))
    default: type = try XCTUnwrap(chatPlainTypes.first(where: { $0.0 == name })).1
    }
    return MessageTextEntity(range: offset ..< offset + length, type: type)
}

private func chatEntityRow(_ entity: MessageTextEntity) -> [Any] {
    var row: [Any] = [entity.range.lowerBound, entity.range.upperBound - entity.range.lowerBound]
    switch entity.type {
    case let .Pre(language): row += ["pre", chatOptional(language)]
    case let .TextUrl(url): row += ["textUrl", url]
    case let .TextMention(peerId): row += ["mentionName", peerId.toInt64()]
    case let .BlockQuote(isCollapsed): row += ["quote", isCollapsed]
    case let .CustomEmoji(_, fileId): row += ["emoji", fileId]
    default: row.append(chatPlainTypes.first(where: { $0.1 == entity.type })?.0 ?? "other")
    }
    return row
}

private final class ChatCrypto: ConferenceCallE2EContextState {
    var plain: [String: Any] = [:]
    var encrypted: Data?
    let log = Atomic<[[Any]]>(value: [])

    func getEmojiState() -> Data? { nil }
    func getParticipantIds() -> [Int64] { [] }
    func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] { [] }
    func getParticipantLatencies() -> [Int64: Double] { [:] }
    func applyBlock(block: Data) -> Bool { true }
    func applyBroadcastBlock(block: Data) {}
    func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? { nil }
    func takeOutgoingBroadcastBlocks() -> [Data] { [] }

    func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? {
        let object = try? JSONSerialization.jsonObject(with: message)
        let canonical = object.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) }
        let entry: [Any] = ["encrypt", canonical.flatMap { String(data: $0, encoding: .utf8) } ?? "", channelId, plaintextPrefixLength]
        _ = log.modify { $0 + [entry] }
        return encrypted
    }

    func decrypt(message: Data, userId: Int64) -> Data? {
        let entry: [Any] = ["decrypt", [UInt8](message), userId]
        _ = log.modify { $0 + [entry] }
        return (plain[String(message.first ?? 0)] as? String).map { Data($0.utf8) }
    }
}

private func chatMain(_ host: OfflineAccountCase, context: GroupCallMessagesContext?) throws {
    let passed = XCTestExpectation(description: "Main queue passed")
    DispatchQueue.main.async { passed.fulfill() }
    host.wait(for: [passed], timeout: 30)
    if let context {
        _ = try host.first(context.state)
    }
}

private func chatDrain(_ host: OfflineAccountCase, account: Account, engine: ScriptedEngine, context: GroupCallMessagesContext?) throws {
    for _ in 0 ..< 5 {
        for _ in 0 ..< 2 {
            engine.enqueue("help.getNearestDc", [.error("PROBE")])
            _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
        }
        _ = try host.first(account.stateManager.addCustomOperation(Signal<Bool, NoError>.single(true)))
        _ = try host.first(account.postbox.transaction { _ in true })
        try chatMain(host, context: context)
    }
}

private func chatWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

private final class ChatNames {
    private var aliases: [Int64: String] = [:]

    func id(_ value: Int64) -> Any {
        if value >= Int64(Int32.min) && value <= Int64(Int32.max) { return value }
        if let alias = aliases[value] { return alias }
        let alias = "r\(aliases.count)"
        aliases[value] = alias
        return alias
    }

    func date(_ value: Int32) -> Any {
        let now = Int64(Date().timeIntervalSince1970)
        return abs(now - Int64(value)) <= 30 ? "now" as Any : value as Any
    }

    func message(_ value: GroupCallMessagesContext.Message) -> ChatFields {
        ["id": [value.id.space == .local ? "local" : "remote", id(value.id.id)] as [Any], "stableId": value.stableId,
            "incoming": value.isIncoming, "author": chatOptional(value.author?.id.toInt64()), "admin": value.isFromAdmin,
            "text": value.text, "entities": value.entities.map(chatEntityRow), "date": date(value.date),
            "lifetime": value.lifetime, "stars": chatOptional(value.paidStars)]
    }

    func state(_ value: GroupCallMessagesContext.State) -> ChatFields {
        ["messages": value.messages.map(message), "pinned": value.pinnedMessages.map(message),
            "top": value.topStars.map { item -> [Any] in [chatOptional(item.peerId?.toInt64()), item.amount, item.isTop, item.isMy, item.isAnonymous] },
            "total": value.totalStars, "pending": value.pendingMyStars]
    }
}

private func chatParams(_ json: String?) throws -> AppConfiguration {
    guard let json else { return .defaultValue }
    return AppConfiguration(data: try XCTUnwrap(JSON(string: json)), hash: 0)
}

private func chatParamSets(_ action: ChatFields) throws -> ChatFields {
    let values: [NSNumber] = try chatRead(action["values"])
    let params = LiveChatMessageParams(appConfig: try chatParams(action["config"] as? String))
    return ["sets": params.paramSets.map { set -> [Any] in
        [set.minStars, chatOptional(set.pinPeriod), set.maxMessageLength, set.maxEmojiCount, chatOptional(set.color)]
    }, "mapping": values.map { value -> [Any] in
        let item = GroupCallMessagesContext.getStarAmountParamMapping(params: params, value: value.int64Value)
        return [item.period, item.maxLength, item.emojiCount, chatOptional(item.color?.rawValue)]
    }, "equal": params == LiveChatMessageParams(paramSets: params.paramSets)]
}

private func chatComparison(_ action: ChatFields, host: OfflineAccountCase) throws -> ChatFields {
    let rows: [[Any]] = try chatRead(action["messages"])
    let messages = try rows.map { row -> GroupCallMessagesContext.Message in
        let entities: [[Any]] = try chatRead(row[6])
        return GroupCallMessagesContext.Message(
            id: .init(space: try chatRead(row[0]) as Bool ? .local : .remote, id: try chatInt(row[1])),
            stableId: Int(try chatInt(row[2])), isIncoming: try chatRead(row[3]),
            author: (row[4] as? NSNumber).map { EnginePeer(host.fixtureUser($0.int64Value)) },
            isFromAdmin: try chatRead(row[5]), text: try chatRead(row[10]), entities: try entities.map(chatEntity),
            date: Int32(try chatInt(row[7])), lifetime: Int32(try chatInt(row[8])), paidStars: (row[9] as? NSNumber)?.int64Value)
    }
    let donors: [[Any]] = try chatRead(action["donors"])
    let items = try donors.map { row in
        GroupCallMessagesContext.TopStarsItem(peerId: (row[0] as? NSNumber).map { PeerId($0.int64Value) }, amount: try chatInt(row[1]), isTop: try chatRead(row[2]), isMy: try chatRead(row[3]), isAnonymous: try chatRead(row[4]))
    }
    return ["messages": messages.map { lhs in messages.map { lhs == $0 } },
        "identical": messages.allSatisfy { $0 == $0 },
        "donors": items.map { lhs in items.map { lhs == $0 } }]
}

func observeLinkedCallsMessages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: ChatFields = [:]
    try host.withAccount { account, engine in
        let users: [NSNumber] = try chatRead(input["users"])
        try host.seedUsers(users.map { $0.int64Value }, in: account)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
            return true
        })
        let replies: [String: [Any]] = try chatRead(input["replies"])
        var holds: [String: DispatchGroup] = [:]
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String { return .error(error) }
                if let fields = value as? ChatFields {
                    let tag: String = try chatRead(fields["hold"])
                    let group = DispatchGroup()
                    group.enter()
                    holds[tag] = group
                    return try .after(group, delay: .milliseconds(0), chatData(fields["value"]))
                }
                return try .value(chatData(value))
            })
        }
        if let echo = input["echo"] as? ChatFields {
            let template = try chatData(echo["value"])
            let offset = Int(try chatInt(echo["at"]))
            let remaining = Atomic<Int>(value: Int(try chatInt(echo["count"])))
            engine.route("phone.sendGroupCallMessage") { payload in
                if remaining.modify({ $0 - 1 }) < 0 {
                    return .error("SEND_FAILED")
                }
                var reply = template
                reply.replaceSubrange(offset ..< offset + 8, with: payload.subdata(in: 28 ..< 36))
                return .value(reply)
            }
        }
        let crypto = ChatCrypto()
        var e2e: ConferenceCallE2EContext?
        var context: GroupCallMessagesContext?
        var subscription: Disposable?
        let latest = Atomic<GroupCallMessagesContext.State?>(value: nil)
        let emissions = Atomic<Int>(value: 0)
        let names = ChatNames()
        var snapshots: [Any] = []

        let actions: [ChatFields] = try chatRead(input["actions"])
        for action in actions {
            let op: String = try chatRead(action["op"])
            switch op {
            case "compare":
                snapshots.append(try chatComparison(action, host: host))
            case "params":
                snapshots.append(try chatParamSets(action))
            case "context":
                if try chatRead(action["e2e"]) as Bool {
                    let keyPair = TelegramKeyPair(id: 1, publicKey: try XCTUnwrap(TelegramPublicKey(data: Data(count: 32))))
                    e2e = ConferenceCallE2EContext(engine: TelegramEngine(account: account), callId: 900, accessHash: 901, userId: 1000, reference: .id(id: 900, accessHash: 901), keyPair: keyPair, initializeState: { _, _, _ in nil })
                    if try chatRead(action["ready"]) as Bool {
                        _ = e2e?.state.modify { holder in
                            holder.state = crypto
                            return holder
                        }
                    }
                }
                context = GroupCallMessagesContext(account: account, appConfig: try chatParams(action["config"] as? String), callId: 900, reference: .id(id: 900, accessHash: 901), e2eContext: e2e, messageLifetime: Int32(try chatInt(action["lifetime"])), isLiveStream: try chatRead(action["live"]))
                subscription = context?.state.start(next: { value in
                    _ = latest.swap(value)
                    _ = emissions.modify { $0 + 1 }
                })
                chatWait { emissions.with { $0 } > 0 }
            case "crypto":
                crypto.plain = action["plain"] as? ChatFields ?? crypto.plain
                if let bytes = action["encrypted"] as? [UInt8] {
                    crypto.encrypted = Data(bytes)
                }
                if action["encrypted"] is NSNull {
                    crypto.encrypted = nil
                }
            case "updates":
                let parsed = Api.parse(TelegramApi.Buffer(data: try chatData(action["value"])))
                let updates = try XCTUnwrap(parsed as? Api.Updates)
                guard case let .updates(data) = updates else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                account.stateManager.addUpdateGroups(groupUpdates(data.updates, users: data.users, chats: data.chats, date: data.date, seqRange: nil))
            case "send":
                let entities: [[Any]] = try chatRead(action["entities"])
                context?.send(fromId: PeerId(try chatInt(action["from"])), isAdmin: try chatRead(action["admin"]), randomId: (action["random"] as? NSNumber)?.int64Value, text: try chatRead(action["text"]), entities: try entities.map(chatEntity), paidStars: (action["stars"] as? NSNumber)?.int64Value)
            case "stars":
                context?.sendStars(fromId: PeerId(try chatInt(action["from"])), isAdmin: try chatRead(action["admin"]), amount: try chatInt(action["amount"]), delay: try chatRead(action["delay"]))
            case "commit":
                context?.commitSendStars()
            case "cancel":
                context?.cancelSendStars()
            case "delete":
                let local: Bool = try chatRead(action["local"])
                context?.deleteMessage(id: GroupCallMessagesContext.Message.Id(space: local ? .local : .remote, id: try chatInt(action["id"])), reportSpam: try chatRead(action["spam"]))
            case "deleteAll":
                context?.deleteAllMessages(authorId: PeerId(try chatInt(action["author"])), reportSpam: try chatRead(action["spam"]))
            case "minimum":
                context?.updateSettings(minMessagePrice: try chatInt(action["value"]))
            case "await":
                let messages = (action["messages"] as? NSNumber)?.intValue
                let pinned = (action["pinned"] as? NSNumber)?.intValue
                let top = (action["top"] as? NSNumber)?.intValue
                let total = (action["total"] as? NSNumber)?.int64Value
                let remote = (action["remote"] as? NSNumber)?.intValue
                chatWait {
                    latest.with { state in
                        guard let state else { return false }
                        return messages.map { state.messages.count == $0 } ?? true
                            && pinned.map { state.pinnedMessages.count == $0 } ?? true
                            && top.map { state.topStars.count == $0 } ?? true
                            && total.map { state.totalStars == $0 } ?? true
                            && remote.map { count in state.messages.filter({ $0.id.space == .remote }).count == count } ?? true
                    }
                }
            case "snapshot":
                snapshots.append(latest.with { $0 }.map { names.state($0) as Any } ?? NSNull())
            case "requests":
                let method: String = try chatRead(action["method"])
                let count = Int(try chatInt(action["count"]))
                chatWait { engine.payloads(method).count >= count }
            case "release":
                let tag: String = try chatRead(action["tag"])
                try XCTUnwrap(holds.removeValue(forKey: tag)).leave()
            case "drain":
                try chatDrain(host, account: account, engine: engine, context: context)
            case "drop":
                subscription?.dispose()
                context = nil
            default:
                XCTFail("Unknown operation \(op)")
            }
            try chatMain(host, context: context)
        }
        try chatDrain(host, account: account, engine: engine, context: context)
        let methods: [String] = try chatRead(input["methods"])
        var payloads: ChatFields = [:]
        for method in methods {
            payloads[method] = engine.payloads(method).map { [UInt8]($0) }
        }
        output = ["snapshots": snapshots, "crypto": crypto.log.with { $0 }, "payloads": payloads]
        subscription?.dispose()
        context = nil
        e2e = nil
        try chatMain(host, context: nil)
    }
    return output
}
#endif

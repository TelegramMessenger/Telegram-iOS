#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias QuickMoreFields = [String: Any]

private struct StoredSchedule: Codable {
    var discriminator: Int32
    var customBeginTimestamp: Int32?
    var customEndTimestamp: Int32?
}

private struct StoredRecipients: Codable {
    var categories: Int32
    var additionalPeers: [PeerId]
    var excludePeers: [PeerId]?
    var exclude: Bool
}

private struct StoredAway: Codable {
    var shortcutId: Int32
    var recipients: StoredRecipients
    var schedule: StoredSchedule
    var sendWhenOffline: Bool?
}

private struct StoredGreeting: Codable {
    var shortcutId: Int32
    var recipients: StoredRecipients
    var inactivityDays: Int32
}

private func quickMorePeers(_ value: Any?) -> Set<PeerId> {
    Set((value as! [NSNumber]).map { PeerId($0.int64Value) })
}

private func quickMoreInt(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func quickMoreRecipients(_ value: Any?) -> TelegramBusinessRecipients {
    let fields = value as! QuickMoreFields
    return TelegramBusinessRecipients(categories: .init(rawValue: quickMoreInt(fields["categories"])),
        additionalPeers: quickMorePeers(fields["add"]), excludePeers: quickMorePeers(fields["skip"]), exclude: fields["exclude"] as! Bool)
}

private func quickMoreSchedule(_ value: Any?) -> TelegramBusinessAwayMessage.Schedule {
    let fields = value as! [NSNumber]
    switch fields[0].int32Value {
    case 0: return .always
    case 1: return .outsideWorkingHours
    default: return .custom(beginTimestamp: fields[1].int32Value, endTimestamp: fields[2].int32Value)
    }
}

private func describeRecipients(_ value: TelegramBusinessRecipients) -> [Any] {
    [value.categories.rawValue, value.additionalPeers.map { $0.toInt64() }.sorted(), value.excludePeers.map { $0.toInt64() }.sorted(),
        value.exclude]
}

private func describeSchedule(_ value: TelegramBusinessAwayMessage.Schedule) -> [Any] {
    switch value {
    case .always: return ["always"]
    case .outsideWorkingHours: return ["outside"]
    case let .custom(beginTimestamp, endTimestamp): return ["custom", beginTimestamp, endTimestamp]
    }
}

private func describeStored(_ value: StoredRecipients) -> [Any] {
    [value.categories, value.additionalPeers.map { $0.toInt64() }, value.excludePeers.map { $0.map { $0.toInt64() } as Any } ?? NSNull(),
        value.exclude]
}

private func storedRecipients(_ value: Any?) -> StoredRecipients {
    let fields = value as! QuickMoreFields
    return StoredRecipients(categories: quickMoreInt(fields["categories"]),
        additionalPeers: (fields["add"] as! [NSNumber]).map { PeerId($0.int64Value) },
        excludePeers: (fields["skip"] as? [NSNumber]).map { $0.map { PeerId($0.int64Value) } }, exclude: fields["exclude"] as! Bool)
}

private func reencode<S: Encodable, T: Decodable>(_ value: S, as type: T.Type) throws -> T {
    try XCTUnwrapQuick(CodableEntry(value)?.get(T.self))
}

private func XCTUnwrapQuick<T>(_ value: T?) throws -> T {
    guard let value else {
        throw CocoaError(.featureUnsupported)
    }
    return value
}

private func parsed(_ value: QuickMoreFields) throws -> Any {
    let data = Data((value["bytes"] as! [NSNumber]).map { $0.uint8Value })
    let object = try XCTUnwrapQuick(Api.parse(Buffer(data: data)))
    switch value["type"] as! String {
    case "recipients":
        return describeRecipients(TelegramBusinessRecipients(apiValue: object as! Api.BusinessRecipients))
    case "botRecipients":
        return describeRecipients(TelegramBusinessRecipients(apiValue: object as! Api.BusinessBotRecipients))
    case "rights":
        return TelegramBusinessBotRights(apiValue: object as! Api.BusinessBotRights).rawValue
    case "away":
        let message = TelegramBusinessAwayMessage(apiAwayMessage: object as! Api.BusinessAwayMessage)
        return [message.shortcutId, describeRecipients(message.recipients), describeSchedule(message.schedule), message.sendWhenOffline] as [Any]
    case "greeting":
        let message = TelegramBusinessGreetingMessage(apiGreetingMessage: object as! Api.BusinessGreetingMessage)
        return [message.shortcutId, describeRecipients(message.recipients), message.inactivityDays] as [Any]
    case "intro":
        let intro = TelegramBusinessIntro(apiBusinessIntro: object as! Api.BusinessIntro)
        return [intro.title, intro.text, intro.stickerFile != nil] as [Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func stored(_ value: QuickMoreFields) throws -> Any {
    switch value["type"] as! String {
    case "schedule":
        let input = StoredSchedule(discriminator: quickMoreInt(value["discriminator"]),
            customBeginTimestamp: (value["begin"] as? NSNumber)?.int32Value, customEndTimestamp: (value["end"] as? NSNumber)?.int32Value)
        let schedule = try reencode(input, as: TelegramBusinessAwayMessage.Schedule.self)
        let output = try reencode(schedule, as: StoredSchedule.self)
        return [describeSchedule(schedule), [output.discriminator, output.customBeginTimestamp.map { $0 as Any } ?? NSNull(),
            output.customEndTimestamp.map { $0 as Any } ?? NSNull()] as [Any]] as [Any]
    case "away":
        let input = StoredAway(shortcutId: quickMoreInt(value["id"]), recipients: storedRecipients(value["recipients"]),
            schedule: StoredSchedule(discriminator: 1), sendWhenOffline: value["offline"] as? Bool)
        let message = try reencode(input, as: TelegramBusinessAwayMessage.self)
        let output = try reencode(message, as: StoredAway.self)
        return [message.sendWhenOffline, output.shortcutId, describeStored(output.recipients), output.schedule.discriminator,
            output.sendWhenOffline.map { $0 as Any } ?? NSNull()] as [Any]
    case "greeting":
        let input = StoredGreeting(shortcutId: quickMoreInt(value["id"]), recipients: storedRecipients(value["recipients"]),
            inactivityDays: quickMoreInt(value["days"]))
        let message = try reencode(input, as: TelegramBusinessGreetingMessage.self)
        let output = try reencode(message, as: StoredGreeting.self)
        return [message.inactivityDays, output.shortcutId, describeStored(output.recipients), output.inactivityDays] as [Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private struct EquatableBox: Equatable {
    let value: Any
    let equals: (Any) -> Bool

    init<T: Equatable>(_ value: T) {
        self.value = value
        self.equals = { other in (other as? T).map { value == $0 } ?? false }
    }

    static func ==(lhs: EquatableBox, rhs: EquatableBox) -> Bool {
        lhs.equals(rhs.value)
    }
}

private func quickMoreItem(_ value: QuickMoreFields, messages: [Int32: Message]) -> ShortcutMessageList.Item {
    ShortcutMessageList.Item(id: (value["id"] as? NSNumber)?.int32Value, shortcut: value["name"] as! String,
        topMessage: EngineMessage(messages[quickMoreInt(value["message"])]!), totalCount: Int(quickMoreInt(value["count"])))
}

private func quickMoreAny(_ value: QuickMoreFields, messages: [Int32: Message]) throws -> Any {
    switch value["type"] as! String {
    case "shortcut":
        return EquatableBox(QuickReplyMessageShortcut(id: quickMoreInt(value["id"]), shortcut: value["name"] as! String))
    case "recipients":
        return EquatableBox(quickMoreRecipients(value["recipients"]))
    case "greeting":
        return EquatableBox(TelegramBusinessGreetingMessage(shortcutId: quickMoreInt(value["id"]),
            recipients: quickMoreRecipients(value["recipients"]), inactivityDays: Int(quickMoreInt(value["days"]))))
    case "away":
        return EquatableBox(TelegramBusinessAwayMessage(shortcutId: quickMoreInt(value["id"]),
            recipients: quickMoreRecipients(value["recipients"]), schedule: quickMoreSchedule(value["schedule"]),
            sendWhenOffline: value["offline"] as! Bool))
    case "intro":
        let file = (value["file"] as? NSNumber).map { number in
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: number.int64Value), partialReference: nil,
                resource: LocalFileMediaResource(fileId: number.int64Value), previewRepresentations: [], videoThumbnails: [],
                immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
        }
        return EquatableBox(TelegramBusinessIntro(title: value["title"] as! String, text: value["text"] as! String, stickerFile: file))
    case "bot":
        return EquatableBox(TelegramAccountConnectedBot(id: PeerId((value["id"] as! NSNumber).int64Value),
            recipients: quickMoreRecipients(value["recipients"]), rights: TelegramBusinessBotRights(rawValue: quickMoreInt(value["rights"])),
            device: value["device"] as? String, date: (value["date"] as? NSNumber)?.int32Value, location: value["location"] as? String))
    case "item":
        return EquatableBox(quickMoreItem(value, messages: messages))
    case "list":
        return EquatableBox(ShortcutMessageList(items: (value["items"] as! [QuickMoreFields]).map { quickMoreItem($0, messages: messages) },
            isLoading: value["loading"] as! Bool))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedMsgmoreQuickReplies(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: QuickMoreFields = [:]
    result["parsed"] = try (input["parse"] as! [QuickMoreFields]).map(parsed)
    result["stored"] = try (input["store"] as! [QuickMoreFields]).map(stored)
    try host.withAccount { account, engine in
        let rows = input["messages"] as! [[Any]]
        var messages: [Int32: Message] = [:]
        if !rows.isEmpty {
            messages = try host.first(account.postbox.transaction { transaction -> [Int32: Message] in
                var ids: [MessageId] = []
                for row in rows {
                    let id = MessageId(peerId: account.peerId, namespace: (row[0] as! NSNumber).int32Value, id: (row[1] as! NSNumber).int32Value)
                    let attributes: [MessageAttribute] = (row[4] as? String).map { [OutgoingQuickReplyMessageAttribute(shortcut: $0)] } ?? []
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: (row[2] as! NSNumber).int64Value, timestamp: (row[3] as! NSNumber).int32Value, flags: [], tags: [],
                        globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: row[5] as! String,
                        attributes: attributes, media: [])], location: .Random)
                    ids.append(id)
                }
                var found: [Int32: Message] = [:]
                for id in ids {
                    found[id.id] = transaction.getMessage(id)
                }
                return found
            })
        }
        if let shortcuts = input["shortcuts"] as? [[Any]] {
            _ = try host.first(account.postbox.transaction { transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.shortcutMessages(), value: PreferencesEntry(QuickReplyMessageShortcutsState(
                    shortcuts: shortcuts.map { QuickReplyMessageShortcut(id: ($0[0] as! NSNumber).int32Value, shortcut: $0[1] as! String) })))
            })
        }
        try host.seedUsers([31, 32], in: account)
        result["bots"] = try (input["bots"] as! [[Any]]).map { row -> [Any] in
            engine.enqueue("account.updateConnectedBot", [.value(Data((input["updates"] as! [NSNumber]).map { $0.uint8Value }))])
            let bot = TelegramAccountConnectedBot(id: PeerId((row[0] as! NSNumber).int64Value),
                recipients: TelegramBusinessRecipients(categories: [], additionalPeers: [], excludePeers: [], exclude: false), rights: [],
                device: row[1] as? String, date: (row[2] as? NSNumber)?.int32Value, location: row[3] as? String)
            let completed = try host.terminal(_internal_setAccountConnectedBot(account: account, bot: bot))
            let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: account.peerId) as? CachedUserData })
            let stored = data?.connectedBot
            return [completed, stored?.id.toInt64() as Any, stored?.device.map { $0 as Any } ?? NSNull(),
                stored?.date.map { $0 as Any } ?? NSNull(), stored?.location.map { $0 as Any } ?? NSNull()]
        }
        result["sent"] = try (input["sent"] as! [[Any]]).map { row -> [[Any]] in
            try host.first(account.postbox.transaction { transaction -> [[Any]] in
                _internal_applySentQuickReplyMessage(transaction: transaction, shortcut: row[0] as! String,
                    quickReplyId: (row[1] as! NSNumber).int32Value)
                let state = transaction.getPreferencesEntry(key: PreferencesKeys.shortcutMessages())?.get(QuickReplyMessageShortcutsState.self)
                return (state?.shortcuts ?? []).map { [$0.id, $0.shortcut] as [Any] }
            })
        }
        result["equal"] = try (input["equal"] as! [[QuickMoreFields]]).map { pair -> [Bool] in
            let lhs = try quickMoreAny(pair[0], messages: messages) as! EquatableBox
            let rhs = try quickMoreAny(pair[1], messages: messages) as! EquatableBox
            return [lhs == rhs, lhs == lhs]
        }
        result["lists"] = try (input["lists"] as! [Bool]).map { onlyRemote -> [Any] in
            let list = try host.first(_internal_shortcutMessageList(account: account, onlyRemote: onlyRemote))
            let items = list.items.map { [$0.id.map { $0 as Any } ?? NSNull(), $0.shortcut, $0.topMessage.id.namespace, $0.topMessage.id.id,
                $0.topMessage.text, $0.totalCount] as [Any] }
            return [list.isLoading, items]
        }
    }
    return result
}
#endif

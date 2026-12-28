#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let msgApimiscPermissions: [TelegramChannelPermission] = [.sendText, .sendPhoto, .sendVideo, .sendSomething, .pinMessages, .manageTopics, .createTopics, .inviteMembers, .editAllMessages, .deleteAllMessages, .banMembers, .addAdmins, .changeInfo, .canBeAnonymous, .manageCalls, .postStories, .editStories, .deleteStories, .manageDirect, .editRank, .manageRanks, .manageWelcomeMessages]

private func msgApimiscParse(_ value: Any?) -> Any? {
    (value as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
}

private func msgApimiscWire(_ value: TypeConstructorDescription) -> String {
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData().map { String(format: "%02x", $0) }.joined()
}

private func msgApimiscType(_ spec: [Any]) -> MessageTextEntityType {
    let number = { (index: Int) -> Int64 in spec[index] as! Int64 }
    switch spec[0] as! String {
    case "unknown": return .Unknown
    case "mention": return .Mention
    case "hashtag": return .Hashtag
    case "botCommand": return .BotCommand
    case "url": return .Url
    case "email": return .Email
    case "bold": return .Bold
    case "italic": return .Italic
    case "code": return .Code
    case "pre": return .Pre(language: spec.count > 1 ? (spec[1] as! String) : nil)
    case "textUrl": return .TextUrl(url: spec[1] as! String)
    case "textMention": return .TextMention(peerId: PeerId(number(1)))
    case "phone": return .PhoneNumber
    case "strike": return .Strikethrough
    case "quote": return .BlockQuote(isCollapsed: number(1) != 0)
    case "underline": return .Underline
    case "bankCard": return .BankCard
    case "ton": return .TonAddress
    case "spoiler": return .Spoiler
    case "emoji": return .CustomEmoji(stickerPack: nil, fileId: number(1))
    case "date": return .FormattedDate(format: spec.count > 1 ? MessageTextEntityType.DateTimeFormat(rawValue: Int32(number(1))) : nil, date: 5)
    default: return .Custom(type: 1)
    }
}

private func msgApimiscPinned(_ update: CachedPinnedMessageIdUpdate, current: String) -> String {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(30))
    let data: CachedPeerData?
    switch current {
    case "none": data = nil
    case "empty": data = CachedChannelData()
    case "seven": data = CachedChannelData().withUpdatedPinnedMessageId(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7))
    default: data = CachedGroupData()
    }
    guard let result = cachedChannelData(applying: update, peerId: peerId, to: data) else { return "-" }
    return result.pinnedMessageId.flatMap { msgStoreDump($0) } ?? "cleared"
}

func observeLinkedMsgApimisc(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let parsed = msgApimiscParse(input["bytes"])
    switch input["op"] as! String {
    case "permissions":
        let channel = parseTelegramGroupOrChannel(chat: parsed as! Api.Chat) as! TelegramChannel
        return [false, true].map { ignore in
            msgApimiscPermissions.map { channel.hasPermission($0, ignoreDefault: ignore) ? "1" : "0" }.joined()
        }
    case "notify":
        let value = TelegramPeerNotificationSettings(apiSettings: parsed as! Api.PeerNotifySettings)
        return [String(describing: value.muteState), String(describing: value.messageSound), String(describing: value.displayPreviews), String(describing: value.storySettings.mute), String(describing: value.storySettings.hideSender), String(describing: value.storySettings.sound)]
    case "presence":
        if let status = parsed as? Api.UserStatus {
            let value = TelegramUserPresence(apiStatus: status)
            return String(describing: value.status) + " \(value.lastActivity)"
        }
        return TelegramUserPresence(apiUser: parsed as! Api.User).map { String(describing: $0.status) + " \($0.lastActivity)" } ?? "-"
    case "entities":
        let user = TelegramUser(user: msgApimiscParse(input["user"]) as! Api.User)
        let entities = (input["list"] as! [[Any]]).enumerated().map { index, spec in
            MessageTextEntity(range: index ..< index + 2, type: msgApimiscType(spec))
        }
        return apiTextAttributeEntities(TextEntitiesMessageAttribute(entities: entities), associatedPeers: SimpleDictionary([user.id: user as Peer])).map { msgApimiscWire($0) }
    case "pinned":
        guard let update = cachedPinnedMessageIdUpdate(chat: parsed as! Api.Chat) else { return "-" }
        return [String(describing: update)] + ["none", "empty", "seven", "group"].map { msgApimiscPinned(update, current: $0) }
    case "invite":
        let value = ExportedInvitation(apiExportedInvite: parsed as! Api.ExportedChatInvite)
        return [value.link ?? "-", value.date.map { "\($0)" } ?? "-", "\(value.isPermanent)", "\(value.isRevoked)", value.pricing.flatMap { msgStoreDump($0) } ?? "-"]
    case "resources":
        let file = CloudFileMediaResource(datacenterId: 2, volumeId: 3, localId: 4, secret: 5, size: nil, fileReference: nil)
        let size = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 6, accessHash: 7, sizeSpec: "m", fileReference: nil)
        return [
            [file, size, LocalFileMediaResource(fileId: 9)].map { (resource: TelegramMediaResource) in extractMediaResourceDebugInfo(resource: resource) ?? "-" },
            [file.apiInputLocation(fileReference: nil), file.apiInputLocation(fileReference: Data([1])), size.apiInputLocation(fileReference: nil), size.apiInputLocation(fileReference: Data([1]))].map { msgApimiscWire($0!) }
        ]
    case "representations":
        let first = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1, height: 2), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let second = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 3, height: 4), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let video = TelegramMediaImage.VideoRepresentation(dimensions: PixelDimensions(width: 1, height: 2), resource: LocalFileMediaResource(fileId: 1), startTimestamp: nil)
        let reference = MediaResourceReference.standalone(resource: LocalFileMediaResource(fileId: 1))
        let other = MediaResourceReference.soundList(resource: LocalFileMediaResource(fileId: 1))
        let images = [ImageRepresentationWithReference(representation: first, reference: reference), ImageRepresentationWithReference(representation: second, reference: reference), ImageRepresentationWithReference(representation: first, reference: other)]
        let videos = [VideoRepresentationWithReference(representation: video, reference: reference), VideoRepresentationWithReference(representation: video, reference: other)]
        return [images.map { $0 == images[0] }, videos.map { $0 == videos[0] }]
    case "location":
        return PeerGeoLocation(apiLocation: parsed as! Api.ChannelLocation).flatMap { msgStoreDump($0) } ?? "-"
    case "remoteStorage":
        var observed: [Int32] = []
        try host.withAccount { account, _ in
            for testing in [false, true] {
                observed.append(try host.first(currentWebDocumentsHostDatacenterId(postbox: account.postbox, isTestingEnvironment: testing)))
            }
            for datacenter: Int32 in [5, 5, 1] {
                let _ = try host.first(account.postbox.transaction { transaction -> Void in
                    updateRemoteStorageConfiguration(transaction: transaction, configuration: RemoteStorageConfiguration(webDocumentsHostDatacenterId: datacenter))
                })
                observed.append(try host.first(currentWebDocumentsHostDatacenterId(postbox: account.postbox, isTestingEnvironment: false)))
            }
        }
        return observed
    case "invert":
        let encoder = PostboxEncoder()
        InvertMediaMessageAttribute().encode(encoder)
        return [InvertMediaMessageAttribute() == InvertMediaMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))), encoder.makeData().count] as [Any]
    case "photo":
        let image = telegramMediaImageFromApiPhoto(parsed as! Api.Photo)!
        return [image.representations.count, image.videoRepresentations.count, image.immediateThumbnailData?.count ?? -1, image.emojiMarkup.flatMap { msgStoreDump($0) } ?? "-"] as [Any]
    case "pollAnswer":
        let option = TelegramMediaPollOption(apiOption: parsed as! Api.PollAnswer)
        return [option.text, msgStoreDump(option.entities) ?? "-", option.opaqueIdentifier.count, option.date == nil, option.addedBy == nil, option.media == nil] as [Any]
    case "draft":
        let groups = (input["groups"] as! [[Any]]).map { item in
            TypingDraftBlockGroup(id: item[0] as? String, noAnimate: item[1] as! Int64 != 0, blockRange: Int(item[2] as! Int64) ..< Int(item[3] as! Int64))
        }
        let attribute = TypingDraftMessageAttribute(randomId: 7, canStop: true, keepOnStop: false, isStopped: true, blockGroups: groups)
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
        let stored = input["stored"] as? [UInt8]
        let restored = TypingDraftMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: stored.map { Data($0) } ?? encoder.makeData())))
        return [
            encoder.makeData().map { String(format: "%02x", $0) }.joined(),
            "\(restored.randomId) \(restored.canStop) \(restored.keepOnStop) \(restored.isStopped)",
            restored.blockGroups.map { "\($0.id ?? "-") \($0.noAnimate) \($0.blockRange.lowerBound)..\($0.blockRange.upperBound)" },
            restored.blockGroups == groups
        ] as [Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias CachedUserFields = [String: Any]

private func cachedUserInput<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func cachedUserDecode<T: Decodable>(_ type: T.Type, _ input: Any?) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: [input ?? NSNull()])
    return try JSONDecoder().decode([T].self, from: data)[0]
}

private func cachedUserJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func cachedUserOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func cachedUserDecoder(_ data: Data) -> PostboxDecoder {
    PostboxDecoder(buffer: MemoryBuffer(data: data))
}

private func cachedUserData(_ value: any PostboxCoding) -> Data {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return encoder.makeData()
}

private struct CachedUserStatusInput: Decodable {
    let flags: Int32
    let requestChatTitle: String?
    let botInviterId: Int64?
    let botOwnerId: Int64?

    var value: PeerStatusSettings {
        PeerStatusSettings(flags: .init(rawValue: flags), requestChatTitle: requestChatTitle,
                           botInviterId: botInviterId.map { PeerId($0) }, botOwnerId: botOwnerId.map { PeerId($0) })
    }
}

private struct CachedUserMediaInput: Decodable {
    let namespace: Int32
    let id: Int64

    var image: TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: namespace, id: id), representations: [],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    func file(mimeType: String, size: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: [], alternativeRepresentations: [])
    }
}

private struct CachedUserFileInput: Decodable {
    let media: CachedUserMediaInput
    let mimeType: String
    let size: Int64

    var value: TelegramMediaFile { media.file(mimeType: mimeType, size: size) }
}

private struct CachedUserPreviewInput: Decodable {
    struct Item: Decodable {
        let file: CachedUserFileInput
        let timestamp: Int32

        var value: CachedUserData.BotPreview.Item { .init(media: file.value, timestamp: timestamp) }
    }

    let items: [Item]
    let alternativeLanguageCodes: [String]

    var value: CachedUserData.BotPreview { .init(items: items.map(\.value), alternativeLanguageCodes: alternativeLanguageCodes) }
}

private func cachedUserRecord(_ fields: CachedUserFields) throws -> PostboxDecoder {
    let encoder = PostboxEncoder()
    for (key, field) in fields.sorted(by: { $0.key < $1.key }) {
        let entry: CachedUserFields = try cachedUserInput(field)
        let kind: String = try cachedUserInput(entry["type"])
        let value = entry["value"]
        switch kind {
        case "int": encoder.encodeInt32(try cachedUserInput(value), forKey: key)
        case "long": encoder.encodeInt64(try cachedUserInput(value), forKey: key)
        case "text": encoder.encodeString(try cachedUserInput(value), forKey: key)
        case "bool": encoder.encodeBool(try cachedUserInput(value), forKey: key)
        case "null": encoder.encodeNil(forKey: key)
        case "bytes":
            let bytes: [UInt8] = try cachedUserInput(value)
            encoder.encodeData(Data(bytes), forKey: key)
        case "status": encoder.encodeObject(try cachedUserDecode(CachedUserStatusInput.self, value).value, forKey: key)
        case "theme": encoder.encodeData(try AdaptedPostboxEncoder().encode(cachedUserDecode(ChatTheme.self, value)), forKey: key)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return cachedUserDecoder(encoder.makeData())
}

private func cachedUserStorage(_ decoder: PostboxDecoder, _ schema: CachedUserFields) throws -> CachedUserFields {
    var fields: CachedUserFields = [:]
    for (key, format) in schema.sorted(by: { $0.key < $1.key }) {
        guard decoder.containsKey(key) else { continue }
        if decoder.decodeNilForKey(key) {
            fields[key] = NSNull()
        } else if let nested = format as? CachedUserFields {
            fields[key] = try decoder.decodeObjectForKeyThrowing(key) { try cachedUserStorage($0, nested) }
        } else {
            switch try cachedUserInput(format) as String {
            case "int": fields[key] = decoder.decodeOptionalInt32ForKey(key)
            case "long": fields[key] = decoder.decodeOptionalInt64ForKey(key).map { String($0) }
            case "text": fields[key] = decoder.decodeOptionalStringForKey(key)
            case "bool": fields[key] = decoder.decodeOptionalBoolForKey(key)
            case "json":
                fields[key] = try decoder.decodeDataForKey(key).map { try JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) }
            case "theme":
                fields[key] = try decoder.decodeDataForKey(key).map { try cachedUserJSON(AdaptedPostboxDecoder().decode(ChatTheme.self, from: $0)) }
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return fields
}

private func cachedUserPhoto(_ photo: CachedPeerProfilePhoto) -> [Any] {
    switch photo {
    case .unknown: return ["unknown"]
    case let .known(image): return ["known", cachedUserOptional(image.map { String($0.imageId.id) })]
    }
}

private func cachedUserPhotoInput(_ input: Any?) throws -> CachedPeerProfilePhoto {
    let value: CachedUserFields = try cachedUserInput(input)
    switch try cachedUserInput(value["state"]) as String {
    case "unknown": return .unknown
    case "known": return .known(try cachedUserDecode(CachedUserMediaInput?.self, value["image"])?.image)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func cachedUserMessageId(_ id: MessageId) -> [Any] {
    [String(id.peerId.toInt64()), id.namespace, id.id]
}

private struct CachedUserPinInput: Decodable {
    let peer: Int64
    let namespace: Int32
    let id: Int32

    var value: MessageId { .init(peerId: PeerId(peer), namespace: namespace, id: id) }
}

private func cachedUserCore(_ user: CachedUserData) throws -> CachedUserFields {
    let timeout: [Any]
    switch user.autoremoveTimeout {
    case .unknown: timeout = ["unknown"]
    case let .known(value): timeout = ["known", cachedUserOptional(value?.peerValue)]
    }
    let intro: [Any]
    switch user.businessIntro {
    case .unknown: intro = ["unknown"]
    case let .known(value): intro = ["known", try cachedUserJSON(value)]
    }
    let wallpaper: UInt32?
    if case let .color(color) = user.wallpaper { wallpaper = color } else { wallpaper = nil }
    return [
        "about": cachedUserOptional(user.about), "bot": cachedUserOptional(user.botInfo?.description),
        "editableBot": cachedUserOptional(user.editableBotInfo.map { [$0.name, $0.about, $0.description] }),
        "isBlocked": user.isBlocked, "commonGroupCount": user.commonGroupCount,
        "calls": [user.voiceCallsAvailable, user.videoCallsAvailable, user.voiceMessagesAvailable, user.callsPrivate],
        "canPin": user.canPinMessages, "scheduled": user.hasScheduledMessages,
        "flags": user.flags.rawValue, "theme": try cachedUserJSON(user.chatTheme), "wallpaper": cachedUserOptional(wallpaper),
        "timeout": timeout, "photo": cachedUserPhoto(user.photo), "personalPhoto": cachedUserPhoto(user.personalPhoto),
        "fallbackPhoto": cachedUserPhoto(user.fallbackPhoto), "businessIntro": intro,
        "personalChannel": try cachedUserJSON(user.personalChannel),
        "status": cachedUserOptional(user.peerStatusSettings.map { status in
            ["flags": status.flags.rawValue, "title": cachedUserOptional(status.requestChatTitle),
             "inviter": cachedUserOptional(status.botInviterId.map { String($0.toInt64()) }),
             "owner": cachedUserOptional(status.botOwnerId.map { String($0.toInt64()) })] as CachedUserFields
        }),
        "botManager": cachedUserOptional(user.botManagerId.map { String($0.toInt64()) }),
        "peerIds": user.peerIds.map { $0.toInt64() }.sorted().map { String($0) },
        "pin": cachedUserOptional(user.pinnedMessageId.map(cachedUserMessageId)),
        "messageIds": user.messageIds.sorted().map(cachedUserMessageId),
        "history": cachedUserOptional(user.associatedHistoryMessageId.map(cachedUserMessageId)),
        "savedMusic": cachedUserOptional(user.savedMusic.map { String($0.fileId.id) }),
        "preview": cachedUserOptional(user.botPreview.map { preview in
            ["languages": preview.alternativeLanguageCodes, "items": preview.items.map { item in
                [cachedUserOptional(item.media.id.map { String($0.id) }), item.timestamp] as [Any]
            }] as CachedUserFields
        })
    ]
}

private func cachedUserUpdate(_ user: CachedUserData, _ action: CachedUserFields) throws -> CachedUserData {
    let value = action["value"]
    switch try cachedUserInput(action["field"]) as String {
    case "about": return user.withUpdatedAbout(try cachedUserDecode(String?.self, value))
    case "botInfo": return user.withUpdatedBotInfo(try (value as? CachedUserFields).map { BotInfo(decoder: try cachedUserRecord($0)) })
    case "editableBotInfo": return user.withUpdatedEditableBotInfo(try (value as? CachedUserFields).map { EditableBotInfo(decoder: try cachedUserRecord($0)) })
    case "status": return user.withUpdatedPeerStatusSettings(try cachedUserDecode(CachedUserStatusInput.self, value).value)
    case "pin": return user.withUpdatedPinnedMessageId(try cachedUserDecode(CachedUserPinInput?.self, value)?.value)
    case "blocked": return user.withUpdatedIsBlocked(try cachedUserInput(value))
    case "groupCount": return user.withUpdatedCommonGroupCount(try cachedUserInput(value))
    case "voiceCalls": return user.withUpdatedVoiceCallsAvailable(try cachedUserInput(value))
    case "videoCalls": return user.withUpdatedVideoCallsAvailable(try cachedUserInput(value))
    case "callsPrivate": return user.withUpdatedCallsPrivate(try cachedUserInput(value))
    case "canPin": return user.withUpdatedCanPinMessages(try cachedUserInput(value))
    case "scheduled": return user.withUpdatedHasScheduledMessages(try cachedUserInput(value))
    case "voiceMessages": return user.withUpdatedVoiceMessagesAvailable(try cachedUserInput(value))
    case "autoremove":
        return user.withUpdatedAutoremoveTimeout(CachedPeerAutoremoveTimeout(decoder: try cachedUserRecord(cachedUserInput(value))))
    case "knownAutoremove":
        let timeout = try cachedUserDecode(Int32?.self, value)
        return user.withUpdatedAutoremoveTimeout(.known(timeout.map { .init(peerValue: $0) }))
    case "theme": return user.withUpdatedChatTheme(try cachedUserDecode(ChatTheme?.self, value))
    case "photo": return user.withUpdatedPhoto(try cachedUserPhotoInput(value))
    case "personalPhoto": return user.withUpdatedPersonalPhoto(try cachedUserPhotoInput(value))
    case "fallbackPhoto": return user.withUpdatedFallbackPhoto(try cachedUserPhotoInput(value))
    case "wallpaper":
        let color = try cachedUserDecode(UInt32?.self, value)
        return user.withUpdatedWallpaper(color.map { .color($0) })
    case "flags": return user.withUpdatedFlags(.init(rawValue: try cachedUserInput(value)))
    case "businessHours": return user.withUpdatedBusinessHours(try cachedUserDecode(TelegramBusinessHours?.self, value))
    case "businessLocation": return user.withUpdatedBusinessLocation(try cachedUserDecode(TelegramBusinessLocation?.self, value))
    case "greetingMessage": return user.withUpdatedGreetingMessage(try cachedUserDecode(TelegramBusinessGreetingMessage?.self, value))
    case "awayMessage": return user.withUpdatedAwayMessage(try cachedUserDecode(TelegramBusinessAwayMessage?.self, value))
    case "connectedBot": return user.withUpdatedConnectedBot(try cachedUserDecode(TelegramAccountConnectedBot?.self, value))
    case "businessIntro": return user.withUpdatedBusinessIntro(try cachedUserDecode(TelegramBusinessIntro?.self, value))
    case "birthday": return user.withUpdatedBirthday(try cachedUserDecode(TelegramBirthday?.self, value))
    case "personalChannel": return user.withUpdatedPersonalChannel(try cachedUserDecode(TelegramPersonalChannel?.self, value))
    case "botPreview": return user.withUpdatedBotPreview(try cachedUserDecode(CachedUserPreviewInput?.self, value)?.value)
    case "starGiftsCount": return user.withUpdatedStarGiftsCount(try cachedUserDecode(Int32?.self, value))
    case "starRefProgram": return user.withUpdatedStarRefProgram(try cachedUserDecode(TelegramStarRefProgram?.self, value))
    case "verification": return user.withUpdatedVerification(try cachedUserDecode(PeerVerification?.self, value))
    case "sendPaidMessageStars": return user.withUpdatedSendPaidMessageStars(try cachedUserDecode(StarsAmount?.self, value))
    case "disallowedGifts": return user.withUpdatedDisallowedGifts(.init(rawValue: try cachedUserInput(value)))
    case "botGroupAdminRights": return user.withUpdatedBotGroupAdminRights(try cachedUserDecode(TelegramChatAdminRights?.self, value))
    case "botChannelAdminRights": return user.withUpdatedBotChannelAdminRights(try cachedUserDecode(TelegramChatAdminRights?.self, value))
    case "starRating": return user.withUpdatedStarRating(try cachedUserDecode(TelegramStarRating?.self, value))
    case "pendingStarRating": return user.withUpdatedPendingStarRating(try cachedUserDecode(TelegramStarPendingRating?.self, value))
    case "mainProfileTab": return user.withUpdatedMainProfileTab(try cachedUserDecode(TelegramProfileTab?.self, value))
    case "savedMusic": return user.withUpdatedSavedMusic(try cachedUserDecode(CachedUserFileInput?.self, value)?.value)
    case "note": return user.withUpdatedNote(try cachedUserDecode(CachedUserData.Note?.self, value))
    case "myCopyProtectionEnableDate": return user.withUpdatedMyCopyProtectionEnableDate(try cachedUserDecode(Int32?.self, value))
    case "botManagerId": return user.withUpdatedBotManagerId(try cachedUserDecode(Int64?.self, value).map { PeerId($0) })
    case "gramAddress": return user.withUpdatedGramAddress(try cachedUserDecode(String?.self, value))
    case "walletCard": return user.withUpdatedWalletCard(try cachedUserDecode(WalletCard?.self, value))
    case "shareTheme": return user.withUpdatedShareTheme(try cachedUserDecode(TelegramShareTheme?.self, value))
    case "botProfileWidget": return user.withUpdatedBotProfileWidget(try cachedUserDecode(BotProfileWidget?.self, value))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func cachedUserSequence(_ input: CachedUserFields) throws -> Any {
    var user = try (input["record"] as? CachedUserFields).map { CachedUserData(decoder: try cachedUserRecord($0)) } ?? CachedUserData()
    let setup: [CachedUserFields] = try cachedUserInput(input["setup"])
    for action in setup { user = try cachedUserUpdate(user, action) }
    let original = user
    let actions: [CachedUserFields] = try cachedUserInput(input["actions"])
    var observations: [Any] = []
    for action in actions {
        switch try cachedUserInput(action["op"]) as String {
        case "set": user = try cachedUserUpdate(user, action)
        case "reset": user = original
        case "core": observations.append(try cachedUserCore(user))
        case "originalCore": observations.append(try cachedUserCore(original))
        case "storage": observations.append(try cachedUserStorage(cachedUserDecoder(cachedUserData(user)), cachedUserInput(action["fields"])))
        case "equalOriginal": observations.append([user === original, user.isEqual(to: original), original.isEqual(to: user)])
        case "equalGroup": observations.append(user.isEqual(to: CachedGroupData()))
        case "reload": user = CachedUserData(decoder: cachedUserDecoder(cachedUserData(user)))
        case "equalReload": observations.append(user.isEqual(to: CachedUserData(decoder: cachedUserDecoder(cachedUserData(user)))))
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return observations
}

func observeLinkedCachedUsers(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    switch try cachedUserInput(input["kind"]) as String {
    case "cachedUser": return try cachedUserSequence(input)
    case "personalChannel":
        let channel = try cachedUserDecode(CachedTelegramPersonalChannel.self, input["value"])
        let other = try cachedUserDecode(CachedTelegramPersonalChannel.self, input["other"])
        return ["stored": try cachedUserJSON(channel), "equal": channel == other] as CachedUserFields
    case "premiumGift":
        let value = CachedPremiumGiftOption(decoder: try cachedUserRecord(cachedUserInput(input["record"])))
        let bytes = cachedUserData(value)
        return ["stored": try cachedUserStorage(cachedUserDecoder(bytes), cachedUserInput(input["fields"])),
                "equalReload": value == CachedPremiumGiftOption(decoder: cachedUserDecoder(bytes))] as CachedUserFields
    case "editableBot":
        let original = EditableBotInfo(decoder: try cachedUserRecord(cachedUserInput(input["record"])))
        let changes: [CachedUserFields] = try cachedUserInput(input["changes"])
        var value = original
        for change in changes {
            let text: String = try cachedUserInput(change["value"])
            switch try cachedUserInput(change["field"]) as String {
            case "name": value = value.withUpdatedName(text)
            case "about": value = value.withUpdatedAbout(text)
            case "description": value = value.withUpdatedDescription(text)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        let schema: CachedUserFields = try cachedUserInput(input["fields"])
        let bytes = cachedUserData(value)
        return ["original": try cachedUserStorage(cachedUserDecoder(cachedUserData(original)), schema),
                "stored": try cachedUserStorage(cachedUserDecoder(bytes), schema),
                "equalReload": value == EditableBotInfo(decoder: cachedUserDecoder(bytes))] as CachedUserFields
    case "previewItem":
        let lhs = try cachedUserDecode(CachedUserPreviewInput.Item.self, input["value"]).value
        let rhs = try cachedUserDecode(CachedUserPreviewInput.Item.self, input["other"]).value
        let lhsJSON: CachedUserFields = try cachedUserInput(cachedUserJSON(lhs))
        let rhsJSON: CachedUserFields = try cachedUserInput(cachedUserJSON(rhs))
        let restored = try cachedUserDecode(CachedUserData.BotPreview.Item.self, lhsJSON)
        return ["equal": lhs == rhs, "storedTimestamp": cachedUserOptional(lhsJSON["t"]),
                "storedChanged": (lhsJSON as NSDictionary) != (rhsJSON as NSDictionary),
                "restored": [cachedUserOptional(restored.media.id.map { String($0.id) }), restored.timestamp] as [Any]] as CachedUserFields
    case "businessHours":
        let hours = try cachedUserDecode(TelegramBusinessHours.self, input["value"])
        let minutes = hours.weekMinuteSet()
        let samples: [Int] = try cachedUserInput(input["minutes"])
        let days = hours.splitIntoWeekDays().map { day -> CachedUserFields in
            switch day {
            case .closed: return ["kind": "closed"]
            case .open: return ["kind": "open"]
            case let .intervals(intervals): return ["kind": "intervals", "minutes": intervals.map { [$0.startMinute, $0.endMinute] }]
            }
        }
        return ["days": days, "count": minutes.count, "samples": samples.map { minutes.contains($0) },
                "stored": try cachedUserJSON(hours)] as CachedUserFields
    case "workingInterval":
        let start: Int = try cachedUserInput(input["start"])
        let end: Int = try cachedUserInput(input["end"])
        return try cachedUserJSON(TelegramBusinessHours.WorkingTimeInterval(startMinute: start, endMinute: end))
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif

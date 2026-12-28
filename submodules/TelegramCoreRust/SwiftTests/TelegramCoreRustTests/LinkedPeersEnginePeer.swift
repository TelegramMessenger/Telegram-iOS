#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedEngineNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedEngineInt(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func linkedEngineId(_ namespace: PeerId.Namespace, _ value: Any?) -> PeerId {
    PeerId(namespace: namespace, id: ._internalFromInt64Value(linkedEngineInt(value)!))
}

private func linkedEngineRef(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func linkedEnginePeer(_ fields: [String: Any]) throws -> Peer {
    let title = fields["title"] as? String ?? ""
    let username = fields["username"] as? String
    let usernames = (fields["usernames"] as? [[Any]] ?? []).map {
        TelegramPeerUsername(flags: .init(rawValue: ($0[1] as! NSNumber).int32Value), username: $0[0] as! String)
    }
    let photo = (fields["photo"] as? [[NSNumber]] ?? []).enumerated().map { index, size in
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: size[0].int32Value, height: size[1].int32Value),
            resource: LocalFileMediaResource(fileId: Int64(index + 1)), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    }
    let restriction = (fields["restriction"] as? [[String]]).map { rules in
        PeerAccessRestrictionInfo(rules: rules.map { RestrictionRule(platform: $0[0], reason: $0[1], text: $0[2]) })
    }
    let flags = Int32(linkedEngineInt(fields["flags"]) ?? 0)
    let nameColor = linkedEngineInt(fields["nameColor"]).map { PeerNameColor(rawValue: Int32($0)) }
    let profileColor = linkedEngineInt(fields["profileColor"]).map { PeerNameColor(rawValue: Int32($0)) }
    var emojiStatus: PeerEmojiStatus?
    if let file = linkedEngineInt(fields["emojiFile"]) {
        emojiStatus = PeerEmojiStatus(content: .emoji(fileId: file), expirationDate: nil)
    }
    if let gift = fields["gift"] as? [NSNumber] {
        emojiStatus = PeerEmojiStatus(content: .starGift(id: 1, fileId: 2, title: "Gift", slug: "gift", patternFileId: gift[0].int64Value,
            innerColor: 3, outerColor: gift[1].int32Value, patternColor: 4, textColor: 5), expirationDate: nil)
    }
    let background = linkedEngineInt(fields["background"])
    let profileBackground = linkedEngineInt(fields["profileBackground"])
    let verification = linkedEngineInt(fields["verification"])
    switch fields["kind"] as! String {
    case "user":
        let bot = fields["bot"] as? Bool == true ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil
        return TelegramUser(id: linkedEngineId(Namespaces.Peer.CloudUser, fields["id"]), accessHash: .personal(1), firstName: fields["first"] as? String,
            lastName: fields["last"] as? String, username: username, phone: fields["phone"] as? String, photo: photo, botInfo: bot,
            restrictionInfo: restriction, flags: UserInfoFlags(rawValue: flags), emojiStatus: emojiStatus, usernames: usernames, storiesHidden: nil,
            nameColor: nameColor.map { .preset($0) }, backgroundEmojiId: background, profileColor: profileColor,
            profileBackgroundEmojiId: profileBackground, subscriberCount: nil, verificationIconFileId: verification)
    case "group":
        return TelegramGroup(id: linkedEngineId(Namespaces.Peer.CloudGroup, fields["id"]), title: title, photo: photo, participantCount: 1,
            role: .member, membership: .Member, flags: fields["copy"] as? Bool == true ? [.copyProtectionEnabled] : [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: linkedEngineId(Namespaces.Peer.CloudChannel, fields["id"]), accessHash: .personal(1), title: title,
            username: username, photo: photo, creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])),
            flags: TelegramChannelFlags(rawValue: flags), restrictionInfo: restriction, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: usernames, storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: background,
            profileColor: profileColor, profileBackgroundEmojiId: profileBackground, emojiStatus: emojiStatus, approximateBoostLevel: nil,
            subscriptionUntilDate: linkedEngineInt(fields["subscription"]).map(Int32.init), verificationIconFileId: verification,
            sendPaidMessageStars: nil, linkedMonoforumId: fields["monoforum"].map { linkedEngineId(Namespaces.Peer.CloudChannel, $0) },
            linkedCommunityId: fields["community"].map { linkedEngineId(Namespaces.Peer.CloudChannel, $0) })
    case "community":
        return TelegramCommunity(id: linkedEngineId(Namespaces.Peer.CloudChannel, fields["id"]), accessHash: .personal(1), title: title, photo: photo,
            creationDate: 1, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
    case "secret":
        return TelegramSecretChat(id: linkedEngineId(Namespaces.Peer.SecretChat, fields["id"]), creationDate: 1,
            regularPeerId: linkedEngineId(Namespaces.Peer.CloudUser, fields["regular"]), accessHash: 1, role: .creator, embeddedState: .active,
            messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedEngineIndex(_ name: EnginePeer.IndexName) -> [Any] {
    switch name {
    case let .title(title, addressNames):
        return ["title", title, addressNames]
    case let .personName(first, last, addressNames, phoneNumber):
        return ["person", first, last, addressNames, linkedEngineNull(phoneNumber)]
    }
}

private func linkedEngineDescribe(_ peer: EnginePeer, _ settings: ContentSettings) -> [String: Any] {
    let size: (TelegramMediaImageRepresentation) -> [Int32] = { [$0.dimensions.width, $0.dimensions.height] }
    var nameColor: Any = NSNull()
    if case let .preset(color) = peer.nameColor { nameColor = color.rawValue }
    var emoji: Any = NSNull()
    if let status = peer.emojiStatus {
        switch status.content {
        case let .emoji(fileId): emoji = fileId
        case let .starGift(_, fileId, _, _, _, _, _, _, _): emoji = ["gift", fileId] as [Any]
        }
    }
    return [
        "id": linkedEngineRef(peer.id), "address": linkedEngineNull(peer.addressName),
        "usernames": peer.usernames.map { [$0.username, $0.flags.rawValue] as [Any] }, "index": linkedEngineIndex(peer.indexName),
        "title": peer.debugDisplayTitle, "restriction": linkedEngineNull(peer.restrictionText(platform: "ios", contentSettings: settings)),
        "letters": peer.displayLetters, "images": peer.profileImageRepresentations.map(size),
        "small": linkedEngineNull(peer.smallProfileImage.map(size)), "large": linkedEngineNull(peer.largeProfileImage.map(size)),
        "deleted": peer.isDeleted, "scam": peer.isScam, "fake": peer.isFake, "verified": peer.isVerified, "premium": peer.isPremium,
        "subscription": peer.isSubscription, "service": peer.isService, "nameColor": nameColor,
        "verification": linkedEngineNull(peer.verificationIconFileId), "profileColor": linkedEngineNull(peer.profileColor?.rawValue),
        "effective": linkedEngineNull(peer.effectiveProfileColor?.rawValue), "emoji": emoji,
        "background": linkedEngineNull(peer.backgroundEmojiId), "profileBackground": linkedEngineNull(peer.profileBackgroundEmojiId),
        "copy": peer.isCopyProtectionEnabled, "monoforum": peer.isMonoForum,
        "associated": linkedEngineNull(peer.associatedPeerId.map(linkedEngineRef)),
        "container": linkedEngineNull(peer.containerPeerId.map(linkedEngineRef)), "customName": peer.hasCustomNameColor,
        "sensitive": peer.hasSensitiveContent(platform: "ios", contentSettings: settings)
    ]
}

private func linkedEngineStatus(_ value: [Any]) throws -> UserPresenceStatus {
    let argument = (value[1] as! NSNumber).int32Value
    switch value[0] as! String {
    case "none": return .none
    case "present": return .present(until: argument)
    case "recently": return .recently(isHidden: argument != 0)
    case "lastWeek": return .lastWeek(isHidden: argument != 0)
    case "lastMonth": return .lastMonth(isHidden: argument != 0)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedEngineStatusName(_ status: EnginePeer.Presence.Status) -> [Any] {
    switch status {
    case .longTimeAgo: return ["longTimeAgo", 0]
    case let .present(until): return ["present", until]
    case let .recently(isHidden): return ["recently", isHidden ? 1 : 0]
    case let .lastWeek(isHidden): return ["lastWeek", isHidden ? 1 : 0]
    case let .lastMonth(isHidden): return ["lastMonth", isHidden ? 1 : 0]
    }
}

private func linkedEngineRawStatus(_ status: UserPresenceStatus) -> [Any] {
    switch status {
    case .none: return ["none", 0]
    case let .present(until): return ["present", until]
    case let .recently(isHidden): return ["recently", isHidden ? 1 : 0]
    case let .lastWeek(isHidden): return ["lastWeek", isHidden ? 1 : 0]
    case let .lastMonth(isHidden): return ["lastMonth", isHidden ? 1 : 0]
    }
}

private func linkedEngineSound(_ value: Any) -> PeerMessageSound {
    if let name = value as? String {
        return name == "none" ? .none : .default
    }
    let fields = value as! [Any]
    let id = (fields[1] as! NSNumber).int64Value
    switch fields[0] as! String {
    case "classic": return .bundledClassic(id: Int32(id))
    case "modern": return .bundledModern(id: Int32(id))
    default: return .cloud(fileId: id)
    }
}

private func linkedEngineSoundValue(_ sound: PeerMessageSound) -> Any {
    switch sound {
    case .none: return "none"
    case .default: return "default"
    case let .bundledClassic(id): return ["classic", id] as [Any]
    case let .bundledModern(id): return ["modern", id] as [Any]
    case let .cloud(fileId): return ["cloud", fileId] as [Any]
    }
}

private func linkedEngineSoundValue(_ sound: EnginePeer.NotificationSettings.MessageSound) -> Any {
    switch sound {
    case .none: return "none"
    case .default: return "default"
    case let .bundledClassic(id): return ["classic", id] as [Any]
    case let .bundledModern(id): return ["modern", id] as [Any]
    case let .cloud(fileId): return ["cloud", fileId] as [Any]
    }
}

private func linkedEngineStory(_ value: [Any]) -> PeerStoryNotificationSettings {
    PeerStoryNotificationSettings(mute: .init(rawValue: (value[0] as! NSNumber).int32Value)!,
        hideSender: .init(rawValue: (value[1] as! NSNumber).int32Value)!, sound: linkedEngineSound(value[2]))
}

private func linkedEngineStoryValue(_ value: PeerStoryNotificationSettings) -> [Any] {
    [value.mute.rawValue, value.hideSender.rawValue, linkedEngineSoundValue(value.sound)]
}

private func linkedEngineCategory(_ value: [Any]) -> MessageNotificationSettings {
    MessageNotificationSettings(enabled: value[0] as! Bool, displayPreviews: value[1] as! Bool, sound: linkedEngineSound(value[2]),
        storySettings: linkedEngineStory(value[3] as! [Any]))
}

private func linkedEngineCategoryValue(_ value: EngineGlobalNotificationSettings.CategorySettings) -> [Any] {
    [value.enabled, value.displayPreviews, linkedEngineSoundValue(value.sound), linkedEngineStoryValue(value.storySettings)]
}

func observeLinkedPeersEnginePeer(_ input: [String: Any]) throws -> Any {
    var trace: [Any] = []
    var peers: [String: Peer] = [:]
    for (name, fields) in input["peers"] as! [String: [String: Any]] {
        peers[name] = try linkedEnginePeer(fields)
    }
    func engine(_ name: Any) -> EnginePeer {
        EnginePeer(peers[name as! String]!)
    }
    for step in input["actions"] as! [[Any]] {
        switch step[0] as! String {
        case "describe":
            let settings = ContentSettings(ignoreContentRestrictionReasons: Set(step[2] as! [String]), addContentRestrictionReasons: step[3] as! [String])
            trace.append(linkedEngineDescribe(engine(step[1]), settings))
        case "equal":
            let names = step[1] as! [String]
            trace.append(names.map { left in names.map { right in engine(left) == engine(right) ? 1 : 0 } })
        case "roundTrip":
            let names = step[1] as! [String]
            trace.append(names.map { name in engine(name)._asPeer() === peers[name]! })
        case "rendered":
            let main = engine(step[1])
            let others = (step[2] as! [String]).map(engine)
            var map: [EnginePeer.Id: EnginePeer] = [main.id: main]
            others.forEach { map[$0.id] = $0 }
            let value = EngineRenderedPeer(peerId: main.id, peers: map, associatedMedia: [:])
            let single = EngineRenderedPeer(peer: main)
            var raw = SimpleDictionary<PeerId, Peer>()
            raw[main.id] = main._asPeer()
            others.forEach { raw[$0.id] = $0._asPeer() }
            let mapped = EngineRenderedPeer(RenderedPeer(peerId: main.id, peers: raw, associatedMedia: [:]))
            let ref: (EnginePeer?) -> Any = { peer in linkedEngineNull(peer.map { linkedEngineRef($0.id) }) }
            trace.append([ref(value.peer), ref(value.chatMainPeer), ref(value.chatOrMonoforumMainPeer), value == single, value == mapped,
                single == EngineRenderedPeer(peer: main)] as [Any])
        case "renderedMissing":
            let id = engine(step[1]).id
            let value = EngineRenderedPeer(peerId: id, peers: [:], associatedMedia: [:])
            let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil,
                partialReference: nil, flags: [])
            let withMedia = EngineRenderedPeer(peerId: id, peers: [:], associatedMedia: [media.imageId: media])
            trace.append([value.peer == nil, value.chatMainPeer == nil, value == withMedia, withMedia == withMedia,
                value == EngineRenderedPeer(peer: engine(step[2]))] as [Any])
        case "renderedMessage":
            let author = peers[step[1] as! String]!
            var map = SimpleDictionary<PeerId, Peer>()
            map[author.id] = author
            let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: author.id, namespace: Namespaces.Message.Cloud, id: 1),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [],
                localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [], peers: map,
                associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let value = EngineRenderedPeer(message: EngineMessage(message))
            trace.append([linkedEngineRef(value.peerId), linkedEngineNull(value.peer.map { linkedEngineRef($0.id) })] as [Any])
        case "sortStatuses":
            let statuses = (step[1] as! [[Any]]).map { value in
                EnginePeer.Presence(TelegramUserPresence(status: try! linkedEngineStatus(value), lastActivity: 0)).status
            }
            trace.append(statuses.indices.map { left in statuses.indices.filter { statuses[left] < statuses[$0] }.count })
        case "presence":
            trace.append(try (step[1] as! [[Any]]).map { value -> [Any] in
                let source = TelegramUserPresence(status: try linkedEngineStatus(value), lastActivity: (value[2] as! NSNumber).int32Value)
                let mapped = EnginePeer.Presence(source)
                let back = mapped._asPresence()
                return [linkedEngineStatusName(mapped.status), mapped.lastActivity, linkedEngineRawStatus(back.status), back.lastActivity,
                    mapped == EnginePeer.Presence(status: mapped.status, lastActivity: mapped.lastActivity)]
            })
        case "settings":
            trace.append((step[1] as! [[Any]]).map { value -> [Any] in
                let muteState: PeerMuteState
                if let until = value[0] as? NSNumber {
                    muteState = .muted(until: until.int32Value)
                } else {
                    muteState = value[0] as! String == "unmuted" ? .unmuted : .default
                }
                let previews: PeerNotificationDisplayPreviews
                switch value[2] as! String {
                case "show": previews = .show
                case "hide": previews = .hide
                default: previews = .default
                }
                let source = TelegramPeerNotificationSettings(muteState: muteState, messageSound: linkedEngineSound(value[1]), displayPreviews: previews,
                    storySettings: linkedEngineStory(value[3] as! [Any]))
                let mapped = EnginePeer.NotificationSettings(source)
                let back = mapped._asNotificationSettings()
                let mute: Any
                switch mapped.muteState {
                case .default: mute = "default"
                case .unmuted: mute = "unmuted"
                case let .muted(until): mute = until
                }
                let shown: String
                switch mapped.displayPreviews {
                case .default: shown = "default"
                case .show: shown = "show"
                case .hide: shown = "hide"
                }
                return [mute, linkedEngineSoundValue(mapped.messageSound), shown, linkedEngineStoryValue(mapped.storySettings), back == source]
            })
        case "statusSettings":
            var flags = PeerStatusSettings.Flags()
            flags.rawValue = (step[1] as! NSNumber).int32Value
            let source = PeerStatusSettings(flags: flags, requestChatTitle: step[2] as? String,
                requestChatDate: linkedEngineInt(step[3]).map(Int32.init), requestChatIsChannel: step[4] as? Bool)
            let mapped = EnginePeer.StatusSettings(source)
            trace.append([mapped.flags.rawValue, linkedEngineNull(mapped.requestChatTitle), linkedEngineNull(mapped.requestChatDate),
                linkedEngineNull(mapped.requestChatIsChannel), mapped.contains(.canReport), mapped.contains(.spam),
                mapped == EnginePeer.StatusSettings(source)] as [Any])
        case "indexName":
            let fields = step[1] as! [Any]
            let name: EnginePeer.IndexName
            if fields[0] as! String == "title" {
                name = .title(title: fields[1] as! String, addressNames: fields[2] as! [String])
            } else {
                name = .personName(first: fields[1] as! String, last: fields[2] as! String, addressNames: fields[3] as! [String], phoneNumber: fields[4] as? String)
            }
            let queries = step[2] as! [String]
            trace.append([name.isEmpty, queries.map { name.matchesByTokens($0) },
                queries.map { name.matchesByTokens(stringIndexTokens($0, transliteration: .none)) },
                name.stringRepresentation(lastNameFirst: false), name.stringRepresentation(lastNameFirst: true),
                linkedEngineIndex(EnginePeer.IndexName(name._asIndexName()))] as [Any])
        case "global":
            let categories = step[1] as! [[Any]]
            let reaction = step[2] as! [Any]
            let source = GlobalNotificationSettingsSet(privateChats: linkedEngineCategory(categories[0]), groupChats: linkedEngineCategory(categories[1]),
                channels: linkedEngineCategory(categories[2]),
                reactionSettings: PeerReactionNotificationSettings(messages: .init(rawValue: (reaction[0] as! NSNumber).int32Value)!,
                    stories: .init(rawValue: (reaction[1] as! NSNumber).int32Value)!, hideSender: .init(rawValue: (reaction[2] as! NSNumber).int32Value)!,
                    sound: linkedEngineSound(reaction[3])),
                contactsJoined: step[3] as! Bool)
            let mapped = EngineGlobalNotificationSettings(source)
            trace.append([[mapped.privateChats, mapped.groupChats, mapped.channels].map(linkedEngineCategoryValue),
                [mapped.reactionSettings.messages.rawValue, mapped.reactionSettings.stories.rawValue, mapped.reactionSettings.hideSender.rawValue,
                    linkedEngineSoundValue(mapped.reactionSettings.sound)] as [Any],
                mapped.contactsJoined, mapped._asGlobalNotificationSettings() == source] as [Any])
        case "muteStates":
            let states: [PeerMuteState] = [.default, .unmuted, .muted(until: 9)]
            trace.append(states.map { EnginePeer.NotificationSettings.MuteState($0)._asMuteState() == $0 })
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return ["trace": trace]
}
#endif

import Foundation
import Postbox
internal import TelegramApi

func parsedTelegramProfilePhoto(_ photo: Api.UserProfilePhoto) -> [TelegramMediaImageRepresentation] {
    var representations: [TelegramMediaImageRepresentation] = []
    switch photo {
        case let .userProfilePhoto(userProfilePhotoData):
            let (flags, id, strippedThumb, dcId) = (userProfilePhotoData.flags, userProfilePhotoData.photoId, userProfilePhotoData.strippedThumb, userProfilePhotoData.dcId)
            let hasVideo = (flags & (1 << 0)) != 0
            let isPersonal = (flags & (1 << 2)) != 0
            
            let smallResource: TelegramMediaResource
            let fullSizeResource: TelegramMediaResource

            smallResource = CloudPeerPhotoSizeMediaResource(datacenterId: dcId, photoId: id, sizeSpec: .small, volumeId: nil, localId: nil)
            fullSizeResource = CloudPeerPhotoSizeMediaResource(datacenterId: dcId, photoId: id, sizeSpec: .fullSize, volumeId: nil, localId: nil)

            representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 80, height: 80), resource: smallResource, progressiveSizes: [], immediateThumbnailData: strippedThumb?.makeData(), hasVideo: hasVideo, isPersonal: isPersonal))
            representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: fullSizeResource, progressiveSizes: [], immediateThumbnailData: strippedThumb?.makeData(), hasVideo: hasVideo, isPersonal: isPersonal))
        case .userProfilePhotoEmpty:
            break
    }
    return representations
}

extension TelegramPeerUsername {
    init(apiUsername: Api.Username) {
        switch apiUsername {
        case let .username(usernameData):
            let (flags, username) = (usernameData.flags, usernameData.username)
            self.init(flags: Flags(rawValue: flags), username: username)
        }
    }
}

extension PeerVerification {
    init(apiBotVerification: Api.BotVerification) {
        switch apiBotVerification {
        case let .botVerification(botVerificationData):
            let (botId, icon, description) = (botVerificationData.botId, botVerificationData.icon, botVerificationData.description)
            var text: String = ""
            var entities: [MessageTextEntity] = []
            if case let .textWithEntities(textWithEntitiesData) = description {
                text = textWithEntitiesData.text
                entities = messageTextEntitiesFromApiEntities(textWithEntitiesData.entities)
            }
            self.init(
                botId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(botId)),
                iconFileId: icon,
                description: text,
                descriptionEntities: entities
            )
        }
    }
}


private let botFlagsKeptOnMinUpdate: BotUserInfoFlags = [.canEdit, .isBusiness, .hasWebApp, .hasForum, .forumManagedByUser, .canManageBots, .isGuestChat, .isGuardBot, .displayForumAsSidebar]

extension TelegramUser {
    convenience init(user: Api.User) {
        switch user {
        case let .user(userData):
            let (flags, flags2, id, accessHash, firstName, lastName, username, phone, photo, _, _, restrictionReason, botInlinePlaceholder, _, emojiStatus, usernames, _, color, profileColor, subscriberCount, verificationIconFileId, _, linkedCommunityIdValue) = (userData.flags, userData.flags2, userData.id, userData.accessHash, userData.firstName, userData.lastName, userData.username, userData.phone, userData.photo, userData.status, userData.botInfoVersion, userData.restrictionReason, userData.botInlinePlaceholder, userData.langCode, userData.emojiStatus, userData.usernames, userData.storiesMaxId, userData.color, userData.profileColor, userData.botActiveUsers, userData.botVerificationIcon, userData.sendPaidMessagesStars, userData.linkedCommunityId)
            let representations: [TelegramMediaImageRepresentation] = photo.flatMap(parsedTelegramProfilePhoto) ?? []
            let linkedCommunityId = linkedCommunityIdValue.flatMap { PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value($0)) }

            let isMin = (flags & (1 << 20)) != 0
            let accessHashValue = accessHash.flatMap { value -> TelegramPeerAccessHash in
                if isMin {
                    return .genericPublic(value)
                } else {
                    return .personal(value)
                }
            }
            
            var userFlags: UserInfoFlags = []
            if (flags & (1 << 12)) != 0 {
                userFlags.insert(.mutualContact)
            }
            if (flags & (1 << 17)) != 0 {
                userFlags.insert(.isVerified)
            }
            if (flags & (1 << 23)) != 0 {
                userFlags.insert(.isSupport)
            }
            if (flags & (1 << 24)) != 0 {
                userFlags.insert(.isScam)
            }
            if (flags & (1 << 26)) != 0 {
                userFlags.insert(.isFake)
            }
            if (flags & (1 << 28)) != 0 {
                userFlags.insert(.isPremium)
            }
            if (flags2 & (1 << 2)) != 0 {
                userFlags.insert(.isCloseFriend)
            }
            if (flags2 & (1 << 10)) != 0 {
                userFlags.insert(.requirePremium)
            }
            if (flags2 & (1 << 15)) != 0 {
                userFlags.insert(.requireStars)
            }
            var storiesHidden: Bool?
            if !isMin {
                storiesHidden = (flags2 & (1 << 3)) != 0
            }
            
            var botInfo: BotUserInfo?
            if (flags & (1 << 14)) != 0 {
                var botFlags = BotUserInfoFlags()
                if (flags & (1 << 15)) != 0 {
                    botFlags.insert(.hasAccessToChatHistory)
                }
                if (flags & (1 << 16)) == 0 {
                    botFlags.insert(.worksWithGroups)
                }
                if (flags & (1 << 21)) != 0 {
                    botFlags.insert(.requiresGeolocationForInlineRequests)
                }
                if (flags & (1 << 27)) != 0 {
                    botFlags.insert(.canBeAddedToAttachMenu)
                }
                if (flags2 & (1 << 1)) != 0 {
                    botFlags.insert(.canEdit)
                }
                if (flags2 & (1 << 11)) != 0 {
                    botFlags.insert(.isBusiness)
                }
                if (flags2 & (1 << 13)) != 0 {
                    botFlags.insert(.hasWebApp)
                }
                if (flags2 & (1 << 16)) != 0 {
                    botFlags.insert(.hasForum)
                }
                if (flags2 & (1 << 17)) != 0 {
                    botFlags.insert(.forumManagedByUser)
                }
                if (flags2 & (1 << 18)) != 0 {
                    botFlags.insert(.canManageBots)
                }
                if (flags2 & (1 << 19)) != 0 {
                    botFlags.insert(.isGuestChat)
                }
                if (flags2 & (1 << 20)) != 0 {
                    botFlags.insert(.isGuardBot)
                }
                if (flags2 & (1 << 22)) != 0 && botFlags.contains(.hasForum) {
                    botFlags.insert(.forumSidebar)
                }
                botInfo = BotUserInfo(flags: botFlags, inlinePlaceholder: botInlinePlaceholder)
            }
            
            let restrictionInfo: PeerAccessRestrictionInfo? = restrictionReason.flatMap(PeerAccessRestrictionInfo.init(apiReasons:))
            
            var nameColor: PeerColor?
            var backgroundEmojiId: Int64?
            if let color = color {
                switch color {
                case let .peerColor(peerColorData):
                    let (_, color, backgroundEmojiIdValue) = (peerColorData.flags, peerColorData.color, peerColorData.backgroundEmojiId)
                    if let color {
                        nameColor = .preset(PeerNameColor(rawValue: color))
                    }
                    backgroundEmojiId = backgroundEmojiIdValue
                case let .peerColorCollectible(peerColorCollectibleData):
                    let (_, collectibleId, giftEmojiId, backgroundEmojiIdValue, accentColor, colors, darkAccentColor, darkColors) = (peerColorCollectibleData.flags, peerColorCollectibleData.collectibleId, peerColorCollectibleData.giftEmojiId, peerColorCollectibleData.backgroundEmojiId, peerColorCollectibleData.accentColor, peerColorCollectibleData.colors, peerColorCollectibleData.darkAccentColor, peerColorCollectibleData.darkColors)
                    nameColor = .collectible(PeerCollectibleColor(
                        collectibleId: collectibleId,
                        giftEmojiFileId: giftEmojiId,
                        backgroundEmojiId: backgroundEmojiIdValue,
                        accentColor: UInt32(bitPattern: accentColor),
                        colors: colors.map { UInt32(bitPattern: $0) },
                        darkAccentColor: darkAccentColor.flatMap { UInt32(bitPattern: $0) },
                        darkColors: darkColors.flatMap { $0.map { UInt32(bitPattern: $0) } }
                    ))
                    backgroundEmojiId = backgroundEmojiIdValue
                case .inputPeerColorCollectible:
                    break
                }
            }

            var profileColorIndex: Int32?
            var profileBackgroundEmojiId: Int64?
            if let profileColor = profileColor {
                switch profileColor {
                case let .peerColor(peerColorData):
                    let (_, color, backgroundEmojiIdValue) = (peerColorData.flags, peerColorData.color, peerColorData.backgroundEmojiId)
                    profileColorIndex = color
                    profileBackgroundEmojiId = backgroundEmojiIdValue
                default:
                    break
                }
            }
            
            self.init(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: accessHashValue, firstName: firstName, lastName: lastName, username: username, phone: phone, photo: representations, botInfo: botInfo, restrictionInfo: restrictionInfo, flags: userFlags, emojiStatus: emojiStatus.flatMap(PeerEmojiStatus.init(apiStatus:)), usernames: usernames?.map(TelegramPeerUsername.init(apiUsername:)) ?? [], storiesHidden: storiesHidden, nameColor: nameColor, backgroundEmojiId: backgroundEmojiId, profileColor: profileColorIndex.flatMap { PeerNameColor(rawValue: $0) }, profileBackgroundEmojiId: profileBackgroundEmojiId, subscriberCount: subscriberCount, verificationIconFileId: verificationIconFileId, linkedCommunityId: linkedCommunityId)
        case let .userEmpty(userEmptyData):
            let id = userEmptyData.id
            self.init(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }
    }
    
    static func merge(_ lhs: TelegramUser?, rhs: Api.User) -> TelegramUser? {
        switch rhs {
            case let .user(userData):
                let (flags, _, _, rhsAccessHash, _, _, _, _, photo, _, _, restrictionReason, botInlinePlaceholder, _, emojiStatus, _, _, color, profileColor, subscriberCount, _, _, linkedCommunityIdValue) = (userData.flags, userData.flags2, userData.id, userData.accessHash, userData.firstName, userData.lastName, userData.username, userData.phone, userData.photo, userData.status, userData.botInfoVersion, userData.restrictionReason, userData.botInlinePlaceholder, userData.langCode, userData.emojiStatus, userData.usernames, userData.storiesMaxId, userData.color, userData.profileColor, userData.botActiveUsers, userData.botVerificationIcon, userData.sendPaidMessagesStars, userData.linkedCommunityId)
                let isMin = (flags & (1 << 20)) != 0
                if !isMin {
                    return TelegramUser(user: rhs)
                } else {
                    let applyMinPhoto = (flags & (1 << 25)) != 0
                    
                    let telegramPhoto: [TelegramMediaImageRepresentation]
                    if let photo = photo, applyMinPhoto {
                        telegramPhoto = parsedTelegramProfilePhoto(photo)
                    } else if let currentPhoto = lhs?.photo {
                        telegramPhoto = currentPhoto
                    } else {
                        telegramPhoto = []
                    }

                    if let lhs = lhs {
                        var userFlags: UserInfoFlags = []
                        if (flags & (1 << 12)) != 0 {
                            userFlags.insert(.mutualContact)
                        }
                        if (flags & (1 << 17)) != 0 {
                            userFlags.insert(.isVerified)
                        }
                        if (flags & (1 << 23)) != 0 {
                            userFlags.insert(.isSupport)
                        }
                        if (flags & (1 << 24)) != 0 {
                            userFlags.insert(.isScam)
                        }
                        if (flags & Int32(1 << 26)) != 0 {
                            userFlags.insert(.isFake)
                        }
                        if (flags & (1 << 28)) != 0 {
                            userFlags.insert(.isPremium)
                        }
                        
                        if lhs.flags.contains(.isCloseFriend) {
                            userFlags.insert(.isCloseFriend)
                        }
                        if lhs.flags.contains(.requirePremium) {
                            userFlags.insert(.requirePremium)
                        }
                        var botInfo: BotUserInfo?
                        if (flags & (1 << 14)) != 0 {
                            var botFlags = BotUserInfoFlags()
                            if (flags & (1 << 15)) != 0 {
                                botFlags.insert(.hasAccessToChatHistory)
                            }
                            if (flags & (1 << 16)) == 0 {
                                botFlags.insert(.worksWithGroups)
                            }
                            if (flags & (1 << 21)) != 0 {
                                botFlags.insert(.requiresGeolocationForInlineRequests)
                            }
                            if (flags & (1 << 27)) != 0 {
                                botFlags.insert(.canBeAddedToAttachMenu)
                            }
                            if let botInfo = lhs.botInfo {
                                botFlags.formUnion(botInfo.flags.intersection(botFlagsKeptOnMinUpdate))
                            }
                            botInfo = BotUserInfo(flags: botFlags, inlinePlaceholder: botInlinePlaceholder)
                        }
                        
                        let restrictionInfo: PeerAccessRestrictionInfo? = restrictionReason.flatMap(PeerAccessRestrictionInfo.init)
                        
                        let rhsAccessHashValue = rhsAccessHash.flatMap { value -> TelegramPeerAccessHash in
                            if isMin {
                                return .genericPublic(value)
                            } else {
                                return .personal(value)
                            }
                        }
                        
                        let accessHash: TelegramPeerAccessHash?
                        if let rhsAccessHashValue = rhsAccessHashValue, case .personal = rhsAccessHashValue {
                            accessHash = rhsAccessHashValue
                        } else {
                            accessHash = lhs.accessHash ?? rhsAccessHashValue
                        }
                        
                        var nameColor: PeerColor?
                        var backgroundEmojiId: Int64?
                        if let color {
                            switch color {
                            case let .peerColor(peerColorData):
                                let (_, color, backgroundEmojiIdValue) = (peerColorData.flags, peerColorData.color, peerColorData.backgroundEmojiId)
                                if let color {
                                    nameColor = .preset(PeerNameColor(rawValue: color))
                                }
                                backgroundEmojiId = backgroundEmojiIdValue
                            case let .peerColorCollectible(peerColorCollectibleData):
                                let (_, collectibleId, giftEmojiId, backgroundEmojiIdValue, accentColor, colors, darkAccentColor, darkColors) = (peerColorCollectibleData.flags, peerColorCollectibleData.collectibleId, peerColorCollectibleData.giftEmojiId, peerColorCollectibleData.backgroundEmojiId, peerColorCollectibleData.accentColor, peerColorCollectibleData.colors, peerColorCollectibleData.darkAccentColor, peerColorCollectibleData.darkColors)
                                nameColor = .collectible(PeerCollectibleColor(
                                    collectibleId: collectibleId,
                                    giftEmojiFileId: giftEmojiId,
                                    backgroundEmojiId: backgroundEmojiIdValue,
                                    accentColor: UInt32(bitPattern: accentColor),
                                    colors: colors.map { UInt32(bitPattern: $0) },
                                    darkAccentColor: darkAccentColor.flatMap { UInt32(bitPattern: $0) },
                                    darkColors: darkColors.flatMap { $0.map { UInt32(bitPattern: $0) } }
                                ))
                                backgroundEmojiId = backgroundEmojiIdValue
                            case .inputPeerColorCollectible:
                                break
                            }
                        }

                        var profileColorIndex: Int32?
                        var profileBackgroundEmojiId: Int64?
                        if let profileColor = profileColor {
                            switch profileColor {
                            case let .peerColor(peerColorData):
                                let (_, color, backgroundEmojiIdValue) = (peerColorData.flags, peerColorData.color, peerColorData.backgroundEmojiId)
                                profileColorIndex = color
                                profileBackgroundEmojiId = backgroundEmojiIdValue
                            default:
                                break
                            }
                        }

                        let linkedCommunityId = linkedCommunityIdValue.flatMap { PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value($0)) } ?? lhs.linkedCommunityId

                        return TelegramUser(id: lhs.id, accessHash: accessHash, firstName: lhs.firstName, lastName: lhs.lastName, username: lhs.username, phone: lhs.phone, photo: telegramPhoto, botInfo: botInfo, restrictionInfo: restrictionInfo, flags: userFlags, emojiStatus: emojiStatus.flatMap(PeerEmojiStatus.init(apiStatus:)), usernames: lhs.usernames, storiesHidden: lhs.storiesHidden, nameColor: nameColor, backgroundEmojiId: backgroundEmojiId, profileColor: profileColorIndex.flatMap { PeerNameColor(rawValue: $0) }, profileBackgroundEmojiId: profileBackgroundEmojiId, subscriberCount: subscriberCount, verificationIconFileId: lhs.verificationIconFileId, linkedCommunityId: linkedCommunityId)
                    } else {
                        return TelegramUser(user: rhs)
                    }
                }
            case .userEmpty:
                return TelegramUser(user: rhs)
        }
    }
    
    static func merge(lhs: TelegramUser?, rhs: TelegramUser) -> TelegramUser {
        guard let lhs = lhs else {
            return rhs
        }
        if let rhsAccessHash = rhs.accessHash, case .personal = rhsAccessHash {
            return rhs
        } else {
            var userFlags: UserInfoFlags = []
            if rhs.flags.contains(.isVerified) {
                userFlags.insert(.isVerified)
            }
            if rhs.flags.contains(.isSupport) {
                userFlags.insert(.isSupport)
            }
            if rhs.flags.contains(.isScam) {
                userFlags.insert(.isScam)
            }
            if rhs.flags.contains(.isFake) {
                userFlags.insert(.isFake)
            }
            if rhs.flags.contains(.isPremium) {
                userFlags.insert(.isPremium)
            }

            var botInfo: BotUserInfo? = rhs.botInfo
            if let rhsBotInfo = rhs.botInfo, let lhsBotInfo = lhs.botInfo {
                botInfo = BotUserInfo(flags: rhsBotInfo.flags.union(lhsBotInfo.flags.intersection(botFlagsKeptOnMinUpdate)), inlinePlaceholder: rhsBotInfo.inlinePlaceholder)
            }
            
            let emojiStatus = rhs.emojiStatus
            
            let restrictionInfo: PeerAccessRestrictionInfo? = rhs.restrictionInfo
            
            let accessHash: TelegramPeerAccessHash?
            if let rhsAccessHashValue = rhs.accessHash, case .personal = rhsAccessHashValue {
                accessHash = rhsAccessHashValue
            } else {
                accessHash = lhs.accessHash ?? rhs.accessHash
            }
            
            let photo: [TelegramMediaImageRepresentation]
            if case .genericPublic = rhs.accessHash {
                photo = lhs.photo
            } else {
                photo = rhs.photo
            }
            
            var storiesHidden: Bool?
            if let value = rhs.storiesHidden {
                storiesHidden = value
            } else {
                storiesHidden = lhs.storiesHidden
            }

            let linkedCommunityId = rhs.linkedCommunityId ?? lhs.linkedCommunityId

            return TelegramUser(id: lhs.id, accessHash: accessHash, firstName: lhs.firstName, lastName: lhs.lastName, username: lhs.username, phone: lhs.phone, photo: photo, botInfo: botInfo, restrictionInfo: restrictionInfo, flags: userFlags, emojiStatus: emojiStatus, usernames: lhs.usernames, storiesHidden: storiesHidden, nameColor: rhs.nameColor, backgroundEmojiId: rhs.backgroundEmojiId, profileColor: rhs.profileColor, profileBackgroundEmojiId: rhs.profileBackgroundEmojiId, subscriberCount: rhs.subscriberCount, verificationIconFileId: rhs.verificationIconFileId, linkedCommunityId: linkedCommunityId)
        }
    }
}

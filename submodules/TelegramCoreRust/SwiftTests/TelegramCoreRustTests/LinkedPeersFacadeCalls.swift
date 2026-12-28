#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func linkedCallsId(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId {
    PeerId(namespace: namespace, id: ._internalFromInt64Value(id))
}

private func linkedCallsEvents<T, E>(_ limit: TimeInterval, _ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [Any] {
    let events = Atomic<[Any]>(value: [])
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = events.modify { $0 + [["next", describe(value)] as [Any]] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    defer { disposable.dispose() }
    if XCTWaiter.wait(for: [ended], timeout: limit) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    return events.with { $0 }
}

private func linkedCallsNever<E>(_ limit: TimeInterval, _ signal: Signal<Never, E>) -> [Any] {
    linkedCallsEvents(limit, signal, { _ in "never" })
}

private func linkedCallsVoid<E>(_ limit: TimeInterval, _ signal: Signal<Void, E>) -> [Any] {
    linkedCallsEvents(limit, signal, { _ in "void" })
}

private func linkedCallsPlain<T, E>(_ limit: TimeInterval, _ signal: Signal<T, E>) -> [Any] {
    linkedCallsEvents(limit, signal, { String(describing: $0) })
}

private func linkedCallsFirst<T, E>(_ limit: TimeInterval, _ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [Any] {
    linkedCallsEvents(limit, signal |> take(1), describe)
}

private func linkedCallsNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

func observeLinkedPeersFacadeCalls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let userId = linkedCallsId(Namespaces.Peer.CloudUser, 31)
        let groupId = linkedCallsId(Namespaces.Peer.CloudGroup, 32)
        let channelId = linkedCallsId(Namespaces.Peer.CloudChannel, 33)
        let missingUser = linkedCallsId(Namespaces.Peer.CloudUser, 999)
        let missingChannel = linkedCallsId(Namespaces.Peer.CloudChannel, 998)
        let missingGroup = linkedCallsId(Namespaces.Peer.CloudGroup, 997)
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        let channel = TelegramChannel(id: channelId, accessHash: .personal(2033), title: "Forum", username: nil, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
        try host.seedUsers([31], in: account)
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: [group, channel], update: { _, updated in updated })
        })
        let document = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 5), partialReference: nil, resource: EmptyMediaResource(),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 1,
            attributes: [], alternativeRepresentations: [])
        for name in input["actions"] as! [String] {
            let events: [Any]
            let limit: TimeInterval = (input["open"] as! [String]).contains(name) ? 5 : 25
            switch name {
            case "updateAddressName": events = linkedCallsVoid(limit, peers.updateAddressName(domain: .account, name: "newname"))
            case "deactivateAllAddressNames": events = linkedCallsNever(limit, peers.deactivateAllAddressNames(peerId: channelId))
            case "toggleAddressNameActive": events = linkedCallsVoid(limit, peers.toggleAddressNameActive(domain: .account, name: "alias", active: true))
            case "reorderAddressNames": events = linkedCallsVoid(limit, peers.reorderAddressNames(domain: .account, names: [TelegramPeerUsername(flags: [.isActive], username: "first")]))
            case "checkPublicChannelCreationAvailability": events = linkedCallsPlain(limit, peers.checkPublicChannelCreationAvailability(location: false))
            case "adminedPublicChannels": events = linkedCallsEvents(limit, peers.adminedPublicChannels(), { $0.count })
            case "channelsForStories": events = linkedCallsEvents(limit, peers.channelsForStories(), { $0.map { $0.id.toInt64() } })
            case "channelsForPublicReaction": events = linkedCallsEvents(limit, peers.channelsForPublicReaction(useLocalCache: false), { $0.map { $0.id.toInt64() } })
            case "channelAddressNameAssignmentAvailability": events = linkedCallsPlain(limit, peers.channelAddressNameAssignmentAvailability(peerId: nil))
            case "chatOnlineMembers": events = linkedCallsPlain(limit, peers.chatOnlineMembers(peerId: channelId))
            case "convertGroupToSupergroup": events = linkedCallsPlain(limit, peers.convertGroupToSupergroup(peerId: groupId))
            case "createGroup": events = linkedCallsEvents(limit, peers.createGroup(title: "Team", peerIds: [userId], ttlPeriod: 60), { linkedCallsNull($0?.peerId.toInt64()) })
            case "createSecretChat": events = linkedCallsPlain(limit, peers.createSecretChat(peerId: missingUser))
            case "setTimeoutCloud": events = linkedCallsNever(limit, peers.setChatMessageAutoremoveTimeoutInteractively(peerId: userId, timeout: 86400))
            case "setTimeoutSecret": events = linkedCallsNever(limit, peers.setChatMessageAutoremoveTimeoutInteractively(peerId: linkedCallsId(Namespaces.Peer.SecretChat, 40), timeout: 60))
            case "updateChannelSlowModeInteractively": events = linkedCallsVoid(limit, peers.updateChannelSlowModeInteractively(peerId: missingChannel, timeout: 10))
            case "channelAdminEventLog":
                let context = peers.channelAdminEventLog(peerId: channelId)
                events = [String(describing: type(of: context))]
            case "createChannel": events = linkedCallsPlain(limit, peers.createChannel(title: "News", description: "About"))
            case "createSupergroup": events = linkedCallsPlain(limit, peers.createSupergroup(title: "Talk", description: nil))
            case "deleteChannel": events = linkedCallsVoid(limit, peers.deleteChannel(peerId: missingChannel))
            case "updateChannelHistoryAvailability": events = linkedCallsVoid(limit, peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: missingChannel, historyAvailableForNewMembers: true))
            case "updateChannelRestrictAdMessages": events = linkedCallsNever(limit, peers.updateChannelRestrictAdMessages(peerId: missingChannel, restricted: true))
            case "toggleShouldChannelMessagesSignatures": events = linkedCallsVoid(limit, peers.toggleShouldChannelMessagesSignatures(peerId: missingChannel, signaturesEnabled: true, profilesEnabled: true))
            case "toggleMessageCopyProtection": events = linkedCallsPlain(limit, peers.toggleMessageCopyProtection(peerId: missingUser, enabled: true))
            case "requestPeerPhotos": events = linkedCallsEvents(limit, peers.requestPeerPhotos(peerId: missingUser), { $0.count })
            case "updateGroupSpecificStickerset": events = linkedCallsVoid(limit, peers.updateGroupSpecificStickerset(peerId: channelId, info: nil))
            case "updateGroupSpecificEmojiset": events = linkedCallsVoid(limit, peers.updateGroupSpecificEmojiset(peerId: channelId, info: nil))
            case "availableGroupsForChannelDiscussion": events = linkedCallsEvents(limit, peers.availableGroupsForChannelDiscussion(), { $0.map { $0.id.toInt64() } })
            case "updateGroupDiscussionForChannel": events = linkedCallsPlain(limit, peers.updateGroupDiscussionForChannel(channelId: missingChannel, groupId: nil))
            case "peerCommands": events = linkedCallsFirst(limit, peers.peerCommands(id: userId), { $0.commands.count })
            case "peerSpecificStickerPack": events = linkedCallsFirst(limit, peers.peerSpecificStickerPack(peerId: userId), { [$0.packInfo == nil, $0.canSetup] })
            case "peerSpecificEmojiPack": events = linkedCallsFirst(limit, peers.peerSpecificEmojiPack(peerId: userId), { [$0.packInfo == nil, $0.canSetup] })
            case "removePeerChat": events = linkedCallsVoid(limit, peers.removePeerChat(peerId: userId, reportChatSpam: false))
            case "getFutureCreatorAfterLeave": events = linkedCallsEvents(limit, peers.getFutureCreatorAfterLeave(peerId: missingChannel), { linkedCallsNull($0?.id.toInt64()) })
            case "checkBotUsername": events = linkedCallsPlain(limit, peers.checkBotUsername("helper_bot"))
            case "recentPeers": events = linkedCallsFirst(limit, peers.recentPeers(), { value -> Any in
                switch value {
                case let .peers(list): return list.map { $0.id.toInt64() }
                case .disabled: return "disabled"
                }
            })
            case "managedUpdatedRecentPeers": events = linkedCallsVoid(limit, peers.managedUpdatedRecentPeers())
            case "recentApps": events = linkedCallsFirst(limit, peers.recentApps(), { $0.map { $0.toInt64() } })
            case "managedUpdatedRecentApps": events = linkedCallsVoid(limit, peers.managedUpdatedRecentApps())
            case "removeRecentPeer": events = linkedCallsVoid(limit, peers.removeRecentPeer(peerId: userId))
            case "updateRecentPeersEnabled": events = linkedCallsVoid(limit, peers.updateRecentPeersEnabled(enabled: false))
            case "addRecentlyUsedInlineBot": events = linkedCallsVoid(limit, peers.addRecentlyUsedInlineBot(peerId: userId))
            case "recentlyUsedInlineBots": events = linkedCallsFirst(limit, peers.recentlyUsedInlineBots(), { $0.map { [$0.0.id.toInt64(), $0.1] as [Any] } })
            case "removeRecentlyUsedInlineBot": events = linkedCallsVoid(limit, peers.removeRecentlyUsedInlineBot(peerId: userId))
            case "removeRecentlyUsedApp": events = linkedCallsVoid(limit, peers.removeRecentlyUsedApp(peerId: userId))
            case "uploadedPeerPhoto":
                let signal = peers.uploadedPeerPhoto(resource: EngineMediaResource(EmptyMediaResource()))
                events = [String(describing: type(of: signal))]
            case "uploadedPeerVideo":
                let signal = peers.uploadedPeerVideo(resource: EngineMediaResource(EmptyMediaResource()))
                events = [String(describing: type(of: signal))]
            case "updatePeerPhoto": events = linkedCallsPlain(limit, peers.updatePeerPhoto(peerId: userId, photo: nil, mapResourceToAvatarSizes: { _, _ in .single([:]) }))
            case "generateNewChatListFilterId":
                events = [Int(peers.generateNewChatListFilterId(filters: [.allChats]))  >= 2]
            case "updateChatListFiltersDisplayTags":
                peers.updateChatListFiltersDisplayTags(isEnabled: true)
                events = [try host.first(account.postbox.transaction { _internal_currentChatListFiltersState(transaction: $0).displayTags })]
            case "updatedChatListFilters": events = linkedCallsFirst(limit, peers.updatedChatListFilters(), { $0.map { $0.id } })
            case "checkPeerChatServiceActions": events = linkedCallsVoid(limit, peers.checkPeerChatServiceActions(peerId: userId))
            case "createPeerExportedInvitation": events = linkedCallsEvents(limit, peers.createPeerExportedInvitation(peerId: missingChannel, title: "t", expireDate: 1, usageLimit: 2, requestNeeded: true, subscriptionPricing: nil), { linkedCallsNull($0?.link) })
            case "editPeerExportedInvitation": events = linkedCallsEvents(limit, peers.editPeerExportedInvitation(peerId: missingChannel, link: "l", title: nil, expireDate: nil, usageLimit: nil, requestNeeded: nil), { linkedCallsNull($0?.link) })
            case "revokePeerExportedInvitation": events = linkedCallsEvents(limit, peers.revokePeerExportedInvitation(peerId: missingChannel, link: "l"), { $0 == nil })
            case "deletePeerExportedInvitation": events = linkedCallsNever(limit, peers.deletePeerExportedInvitation(peerId: missingChannel, link: "l"))
            case "deleteAllRevokedPeerExportedInvitations": events = linkedCallsNever(limit, peers.deleteAllRevokedPeerExportedInvitations(peerId: missingChannel, adminId: userId))
            case "peerExportedInvitationsCreators": events = linkedCallsEvents(limit, peers.peerExportedInvitationsCreators(peerId: missingChannel), { $0.count })
            case "directPeerExportedInvitations": events = linkedCallsEvents(limit, peers.direct_peerExportedInvitations(peerId: missingChannel, revoked: false), { $0 == nil })
            case "peerExportedInvitations":
                let context = peers.peerExportedInvitations(peerId: missingChannel, adminId: nil, revoked: false, forceUpdate: false)
                events = [String(describing: type(of: context))]
            case "revokePersistentPeerExportedInvitation": events = linkedCallsEvents(limit, peers.revokePersistentPeerExportedInvitation(peerId: missingChannel), { linkedCallsNull($0?.link) })
            case "peerInvitationImporters":
                let context = peers.peerInvitationImporters(peerId: missingChannel, subject: .requests(query: nil))
                events = [String(describing: type(of: context))]
            case "notificationExceptionsList": events = linkedCallsEvents(limit, peers.notificationExceptionsList(), { [$0.peers.count, $0.settings.count] })
            case "fetchAndUpdateCachedPeerData": events = linkedCallsPlain(limit, peers.fetchAndUpdateCachedPeerData(peerId: missingUser))
            case "toggleItemPinned": events = linkedCallsPlain(limit, peers.toggleItemPinned(location: .group(.root), itemId: .peer(userId)))
            case "getPinnedItemIds": events = linkedCallsEvents(limit, peers.getPinnedItemIds(location: .group(.root)), { $0.map { String(describing: $0) } })
            case "reorderPinnedItemIds": events = linkedCallsPlain(limit, peers.reorderPinnedItemIds(location: .group(.root), itemIds: []))
            case "joinLinkInformation": events = linkedCallsEvents(limit, peers.joinLinkInformation("hash"), { _ in "state" })
            case "joinCallLinkInformation": events = linkedCallsEvents(limit, peers.joinCallLinkInformation("hash"), { _ in "call" })
            case "joinCallInvitationInformation": events = linkedCallsEvents(limit, peers.joinCallInvitationInformation(messageId: MessageId(peerId: userId, namespace: Namespaces.Message.Cloud, id: 3)), { _ in "call" })
            case "requestBotProfileWidgetQueryAnswer": events = linkedCallsEvents(limit, peers.requestBotProfileWidgetQueryAnswer(botId: missingUser, data: Data([1])), { linkedCallsNull($0.map { Array($0) }) })
            case "requestBotProfileWidgetPublicData": events = linkedCallsEvents(limit, peers.requestBotProfileWidgetPublicData(botId: missingUser), { _ in "data" })
            case "pollBotProfileWidgetPublicData": events = linkedCallsNever(limit, peers.pollBotProfileWidgetPublicData(botId: missingUser) |> take(1))
            case "editBotProfileWidgetData": events = linkedCallsNever(limit, peers.editBotProfileWidgetData(publicData: "{}"))
            case "editBotProfileWidgetChatData": events = linkedCallsNever(limit, peers.editBotProfileWidgetChatData(userId: missingUser, chatData: "{}"))
            case "setMainProfileTab": events = linkedCallsNever(limit, peers.setMainProfileTab(peerId: channelId, tab: .gifts))
            case "suggestBirthday": events = linkedCallsNever(limit, peers.suggestBirthday(peerId: userId, birthday: TelegramBirthday(day: 2, month: 3, year: 1990)))
            case "sendAsAvailablePeers": events = linkedCallsFirst(limit, peers.sendAsAvailablePeers(peerId: channelId), { $0.count })
            case "updatePeerSendAsPeer": events = linkedCallsNever(limit, peers.updatePeerSendAsPeer(peerId: missingChannel, sendAs: userId))
            case "liveStorySendAsAvailablePeers": events = linkedCallsFirst(limit, peers.liveStorySendAsAvailablePeers(peerId: channelId), { $0.count })
            case "updatePeerReactionSettings": events = linkedCallsNever(limit, peers.updatePeerReactionSettings(peerId: missingChannel, reactionSettings: PeerReactionSettings(allowedReactions: .all, maxReactionCount: nil, starsAllowed: nil)))
            case "notificationSoundList": events = linkedCallsFirst(limit, peers.notificationSoundList(), { linkedCallsNull($0.map { $0.sounds.count }) })
            case "saveNotificationSound": events = linkedCallsNever(limit, peers.saveNotificationSound(file: .standalone(media: document)))
            case "removeNotificationSound": events = linkedCallsNever(limit, peers.removeNotificationSound(file: .standalone(media: document)))
            case "uploadNotificationSound": events = linkedCallsEvents(limit, peers.uploadNotificationSound(title: "Ring", data: Data([1, 2, 3, 4])), { $0.file.fileId.id })
            case "deleteNotificationSound": events = linkedCallsNever(limit, peers.deleteNotificationSound(fileId: 5))
            case "setChannelForumMode": events = linkedCallsNever(limit, peers.setChannelForumMode(id: missingChannel, isForum: true, displayForumAsTabs: false))
            case "createForumChannelTopic": events = linkedCallsPlain(limit, peers.createForumChannelTopic(id: missingChannel, title: "Topic", iconColor: 1, iconFileId: nil))
            case "fetchForumChannelTopic": events = linkedCallsEvents(limit, peers.fetchForumChannelTopic(id: missingChannel, threadId: 4), { String(describing: $0) })
            case "editForumChannelTopic": events = linkedCallsNever(limit, peers.editForumChannelTopic(id: missingChannel, threadId: 4, title: "Topic", iconFileId: nil))
            case "setForumChannelTopicClosed": events = linkedCallsNever(limit, peers.setForumChannelTopicClosed(id: missingChannel, threadId: 4, isClosed: true))
            case "setForumChannelTopicHidden": events = linkedCallsNever(limit, peers.setForumChannelTopicHidden(id: missingChannel, threadId: 4, isHidden: true))
            case "setForumChannelPinnedTopics": events = linkedCallsNever(limit, peers.setForumChannelPinnedTopics(id: missingChannel, threadIds: [4]))
            case "forumChannelTopicNotificationExceptions": events = linkedCallsEvents(limit, peers.forumChannelTopicNotificationExceptions(id: missingChannel), { $0.count })
            case "getShareTheme": events = linkedCallsEvents(limit, peers.getShareTheme(peerId: userId), { $0 == nil })
            case "localShareTheme": events = linkedCallsFirst(limit, peers.localShareTheme(peerId: userId), { $0 == nil })
            case "preloadShareTheme": events = linkedCallsNever(limit, peers.preloadShareTheme(peerId: missingUser) |> take(1))
            case "setShareTheme": events = linkedCallsNever(limit, peers.setShareTheme(peerId: missingUser, theme: .default))
            case "shareThemeBackdrops": events = linkedCallsFirst(limit, peers.shareThemeBackdrops(), { $0.count })
            case "checkChatFolderLink": events = linkedCallsEvents(limit, peers.checkChatFolderLink(slug: "slug"), { _ in "contents" })
            case "joinChatFolderLink": events = linkedCallsEvents(limit, peers.joinChatFolderLink(slug: "slug", peerIds: [missingUser]), { _ in "joined" })
            case "pollChatFolderUpdates":
                let subscription = peers.pollChatFolderUpdates(folderId: 7).start()
                let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads("chatlists.getChatlistUpdates").count >= 1 }, object: nil)
                let arrived = XCTWaiter.wait(for: [issued], timeout: 25) == .completed
                subscription.dispose()
                events = [arrived]
            case "leaveChatFolder": events = linkedCallsNever(limit, peers.leaveChatFolder(folderId: 7, removePeerIds: [missingUser]))
            case "requestLeaveChatFolderSuggestions": events = linkedCallsEvents(limit, peers.requestLeaveChatFolderSuggestions(folderId: 7), { $0.map { $0.toInt64() } })
            case "keepPeerUpdated": events = linkedCallsNever(limit, peers.keepPeerUpdated(id: missingGroup, forceUpdate: false) |> take(1))
            case "updatePeerStoriesHidden":
                peers.updatePeerStoriesHidden(id: userId, isHidden: true)
                events = [try host.first(account.postbox.transaction { ($0.getPeer(userId) as? TelegramUser)?.storiesHidden == true })]
            case "getPaidMessagesRevenue": events = linkedCallsEvents(limit, peers.getPaidMessagesRevenue(scopePeerId: account.peerId, peerId: missingUser), { linkedCallsNull($0?.value) })
            case "addNoPaidMessagesException": events = linkedCallsNever(limit, peers.addNoPaidMessagesException(scopePeerId: account.peerId, peerId: userId, refundCharged: true))
            case "reinstateNoPaidMessagesException": events = linkedCallsNever(limit, peers.reinstateNoPaidMessagesException(scopePeerId: account.peerId, peerId: userId))
            case "updateChannelPaidMessagesStars": events = linkedCallsNever(limit, peers.updateChannelPaidMessagesStars(peerId: missingChannel, stars: nil, broadcastMessagesAllowed: false))
            case "recommendedBots": events = linkedCallsFirst(limit, peers.recommendedBots(peerId: userId), { $0 == nil })
            case "requestRecommendedBots": events = linkedCallsNever(limit, peers.requestRecommendedBots(peerId: missingUser))
            case "isPremiumRequiredToContact": events = linkedCallsEvents(limit, peers.isPremiumRequiredToContact([missingUser]), { $0.count })
            case "getCollectibleUsernameInfo": events = linkedCallsEvents(limit, peers.getCollectibleUsernameInfo(username: "gift"), { $0 == nil })
            case "assignCollectibleUsername": events = linkedCallsPlain(limit, peers.assignCollectibleUsername(username: "gift", to: missingUser, previousPeerId: nil))
            case "getCollectiblePhoneNumberInfo": events = linkedCallsEvents(limit, peers.getCollectiblePhoneNumberInfo(phoneNumber: "888"), { $0 == nil })
            case "updateBotBiometricsState":
                peers.updateBotBiometricsState(peerId: userId, update: { _ in TelegramBotBiometricsState(deviceId: Data([1]), accessRequested: true, accessGranted: false, opaqueToken: nil) })
                events = [try host.first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.botBiometricsState(peerId: userId))?.get(TelegramBotBiometricsState.self)?.accessRequested == true })]
            case "botsWithBiometricState": events = linkedCallsFirst(limit, peers.botsWithBiometricState(), { $0.map { $0.toInt64() }.sorted() })
            case "secureBotStorageUuid": events = linkedCallsEvents(limit, peers.secureBotStorageUuid(), { !$0.isEmpty })
            case "setBotStorageValue": events = linkedCallsNever(limit, peers.setBotStorageValue(peerId: userId, key: "k", value: "v"))
            case "clearBotStorage": events = linkedCallsNever(limit, peers.clearBotStorage(peerId: userId))
            case "toggleChatManagingBotIsPaused":
                peers.toggleChatManagingBotIsPaused(chatId: missingUser)
                events = [try host.first(account.postbox.transaction { _ in true })]
            case "removeChatManagingBot":
                peers.removeChatManagingBot(chatId: missingUser)
                events = [try host.first(account.postbox.transaction { _ in true })]
            case "setStarsReactionDefaultPrivacy":
                peers.setStarsReactionDefaultPrivacy(privacy: .anonymous)
                events = [try host.first(account.postbox.transaction { _internal_getStarsReactionDefaultPrivacy(transaction: $0) == .anonymous })]
            case "updateStarRefProgram": events = linkedCallsNever(limit, peers.updateStarRefProgram(id: missingUser, program: nil))
            case "connectedStarRefBots":
                let context = peers.connectedStarRefBots(id: missingUser)
                events = [String(describing: type(of: context))]
            case "suggestedStarRefBots":
                let context = peers.suggestedStarRefBots(id: missingUser, sortMode: .date)
                events = [String(describing: type(of: context))]
            case "connectStarRefBot": events = linkedCallsEvents(limit, peers.connectStarRefBot(id: missingUser, botId: missingUser), { _ in "item" })
            case "getStarRefBotConnection": events = linkedCallsEvents(limit, peers.getStarRefBotConnection(id: missingUser, targetId: missingUser), { $0 == nil })
            case "getPossibleStarRefBotTargets": events = linkedCallsEvents(limit, peers.getPossibleStarRefBotTargets(), { $0.map { $0.id.toInt64() } })
            default: throw CocoaError(.featureUnsupported)
            }
            trace.append([name, events] as [Any])
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

import Foundation
import SwiftSignalKit
import Postbox

/// The stored translation an update of a message keeps (the server never sends one): while the text, its entities and a
/// rich message's page's blocks are unchanged as stored, a translation of the text that is not empty, or a rich message's
/// translation, which is its page (a poll's options are not kept). An update carrying a translation of its own replaces
/// it. Without it every server copy of a translated message (a history fill, a feed page) showed the original again until
/// the translation was asked for again (a For you post opened in its channel, 2026-12-17; a rich one, 2026-12-18).
/// `mergedServerMessageUpdate` keeps the translation of edits and feed pages by its own rule, with the same blocks check
/// (`richPageBlocksAreUnchanged`), before they reach Postbox, so they arrive carrying it.
func keptTranslation(previous: [MessageAttribute], previousText: String, updated: [MessageAttribute], updatedText: String) -> TranslationMessageAttribute? {
    guard previousText == updatedText, !updated.contains(where: { $0 is TranslationMessageAttribute }) else {
        return nil
    }
    guard let translation = previous.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute, translation.additional.isEmpty, translation.pollSolution == nil else {
        return nil
    }
    // An empty translation (the server can answer one) would stand for the translation for good: the bubble shows none
    // and the history does not ask again for its language. The copy is the chat's chance to ask for it again. A rich
    // message's translation is its page, stored with no text (`translateRichMessage`), whatever text the message has:
    // kept on a copy that has a page (one edited to plain text shows no page) and when it has blocks. A text's is kept
    // when it is not empty; one that is the text itself too: the history asks for every incoming text whatever its
    // language, so a text already in the target (a link, an emoji) comes back as itself, and dropped it shimmered and was
    // asked for on every fill.
    if let page = translation.instantPage {
        guard !page.blocks.isEmpty, updated.contains(where: { $0 is RichTextMessageAttribute }) else {
            return nil
        }
    } else {
        guard !updatedText.isEmpty, !translation.text.isEmpty else {
            return nil
        }
    }
    let previousEntities = (previous.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities ?? []
    let updatedEntities = (updated.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities ?? []
    guard previousEntities == updatedEntities, richPageBlocksAreUnchanged(previous: previous, updated: updated) else {
        return nil
    }
    return translation
}

public let telegramPostboxSeedConfiguration: SeedConfiguration = {
    var messageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]] = [:]
    for peerNamespace in peerIdNamespacesWithInitialCloudMessageHoles {
        messageHoles[peerNamespace] = [
            Namespaces.Message.Cloud: Set(MessageTags.all)
        ]
    }
    
    // To avoid upgrading the database, **new** tags can be added here
    // Uninitialized peers will fill the info using messageHoles
    var upgradedMessageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]] = [:]
    for peerNamespace in peerIdNamespacesWithInitialCloudMessageHoles {
        upgradedMessageHoles[peerNamespace] = [
            Namespaces.Message.Cloud: Set([
                MessageTags.gif,
                MessageTags.pinned
            ])
        ]
    }
    
    var globalMessageIdsPeerIdNamespaces = Set<GlobalMessageIdsNamespace>()
    for peerIdNamespace in [Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup] {
        globalMessageIdsPeerIdNamespaces.insert(GlobalMessageIdsNamespace(peerIdNamespace: peerIdNamespace, messageIdNamespace: Namespaces.Message.Cloud))
    }
    
    return SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: globalMessageIdsPeerIdNamespaces,
        initializeChatListWithHole: (
            topLevel: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1)),
            groups: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
        ),
        messageHoles: messageHoles,
        upgradedMessageHoles: upgradedMessageHoles,
        messageThreadHoles: { peerIdNamespace, threadId in
            if threadId == Message.newTopicThreadId {
                return nil
            }
            if peerIdNamespacesWithInitialCloudMessageHoles.contains(peerIdNamespace) {
                return [Namespaces.Message.Cloud]
            }
            return nil
        },
        existingMessageTags: MessageTags.all,
        messageTagsWithSummary: [.pinned, .video, .photo, .gif, .music, .voiceOrInstantVideo, .webPage, .file],
        existingGlobalMessageTags: GlobalMessageTags.all,
        peerNamespacesRequiringMessageTextIndex: [Namespaces.Peer.SecretChat],
        peerSummaryCounterTags: { peer, isContact in
            if let peer = peer as? TelegramUser {
                if peer.botInfo != nil {
                    return .bot
                } else if isContact {
                    return .contact
                } else {
                    return .nonContact
                }
            } else if let _ = peer as? TelegramGroup {
                return .group
            } else if let _ = peer as? TelegramSecretChat {
                // isContact is resolved through the associated cloud user, matching what
                // ChatListFilterPredicate does, so a folder counts the chats it actually shows.
                if isContact {
                    return .contact
                } else {
                    return .nonContact
                }
            } else if let channel = peer as? TelegramChannel {
                switch channel.info {
                case .broadcast:
                    return .channel
                case .group:
                    return .group
                }
            } else if let _ = peer as? TelegramCommunity {
                return .nonContact
            } else {
                assertionFailure()
                return .nonContact
            }
        },
        peerSummaryIsThreadBased: { peer, associatedPeer in
            if let channel = peer as? TelegramChannel {
                if channel.flags.contains(.isForum) {
                    if channel.flags.contains(.displayForumAsTabs) {
                        return (false, false)
                    } else {
                        return (true, false)
                    }
                } else if channel.flags.contains(.isMonoforum) {
                    if let associatedPeer = associatedPeer as? TelegramChannel, associatedPeer.hasPermission(.manageDirect) {
                        return (true, true)
                    } else {
                        return (false, false)
                    }
                } else {
                    return (false, false)
                }
            } else if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                return (true, false)
            } else {
                return (false, false)
            }
        },
        additionalChatListIndexNamespace: Namespaces.Message.Cloud,
        messageNamespacesRequiringGroupStatsValidation: [Namespaces.Message.Cloud],
        defaultMessageNamespaceReadStates: [Namespaces.Message.Local: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: 0, markedUnread: false)],
        chatMessagesNamespaces: Set([Namespaces.Message.Cloud, Namespaces.Message.Local, Namespaces.Message.SecretIncoming]),
        getGlobalNotificationSettings: { transaction -> PostboxGlobalNotificationSettings? in
            (transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)).flatMap { settings in
                return PostboxGlobalNotificationSettings(defaultIncludePeer: { peer in
                    return settings.defaultIncludePeer(peer: peer)
                })
            }
        },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { peer in
            return GlobalNotificationSettings.defaultSettings.defaultIncludePeer(peer: peer)
        }),
        mergeMessageAttributes: { previous, previousText, updated, updatedText in
            if previous.isEmpty {
                return
            }
            if let translation = keptTranslation(previous: previous, previousText: previousText, updated: updated, updatedText: updatedText) {
                updated.append(translation)
            }
            var audioTranscription: AudioTranscriptionMessageAttribute?
            for attribute in previous {
                if let attribute = attribute as? AudioTranscriptionMessageAttribute {
                    audioTranscription = attribute
                    break
                }
            }
            var previousDerivedData: DerivedDataMessageAttribute?
            for attribute in previous {
                if let attribute = attribute as? DerivedDataMessageAttribute {
                    previousDerivedData = attribute
                    break
                }
            }
            var previousRichText: RichTextMessageAttribute?
            var previousEphemeralReplacement: EphemeralReplacementMessageAttribute?
            for attribute in previous {
                if let attribute = attribute as? RichTextMessageAttribute {
                    previousRichText = attribute
                } else if let attribute = attribute as? EphemeralReplacementMessageAttribute {
                    previousEphemeralReplacement = attribute
                }
            }
            
            if let audioTranscription {
                var found = false
                for i in 0 ..< updated.count {
                    if let attribute = updated[i] as? AudioTranscriptionMessageAttribute {
                        updated[i] = attribute.merge(withPrevious: audioTranscription)
                        found = true
                        break
                    }
                }
                if !found {
                    updated.append(audioTranscription)
                }
            }
            // The server never takes a listened mark back: a copy without it was made before the message was played.
            if previous.contains(where: { ($0 as? ConsumableContentMessageAttribute)?.consumed == true }) {
                for i in 0 ..< updated.count {
                    if let attribute = updated[i] as? ConsumableContentMessageAttribute, !attribute.consumed {
                        updated[i] = ConsumableContentMessageAttribute(consumed: true)
                    }
                }
            }
            if let previousDerivedData {
                var found = false
                for i in 0 ..< updated.count {
                    if let _ = updated[i] as? DerivedDataMessageAttribute {
                        found = true
                        break
                    }
                }
                if !found {
                    updated.append(previousDerivedData)
                }
            }
            if let previousRichText, previousRichText.fullInstantPage != nil {
                for i in 0 ..< updated.count {
                    if let attribute = updated[i] as? RichTextMessageAttribute {
                        if attribute.fullInstantPage == nil {
                            if attribute.instantPage == previousRichText.instantPage {
                                updated[i] = previousRichText
                            }
                        }
                        break
                    }
                }
            }
            if let previousEphemeralReplacement, !updated.contains(where: { $0 is EphemeralReplacementMessageAttribute }) {
                updated.append(previousEphemeralReplacement)
            }
        },
        decodeMessageThreadInfo: { entry in
            guard let data = entry.get(MessageHistoryThreadData.self) else {
                return nil
            }
            return Message.AssociatedThreadInfo(title: data.info.title, icon: data.info.icon, iconColor: data.info.iconColor, isClosed: data.isClosed)
        },
        decodeAutoremoveTimeout: { cachedData in
            if let cachedData = cachedData as? CachedUserData {
                if case let .known(value) = cachedData.autoremoveTimeout {
                    return value?.effectiveValue
                }
            } else if let cachedData = cachedData as? CachedGroupData {
                if case let .known(value) = cachedData.autoremoveTimeout {
                    return value?.effectiveValue
                }
            } else if let cachedData = cachedData as? CachedChannelData {
                if case let .known(value) = cachedData.autoremoveTimeout {
                    return value?.effectiveValue
                }
            }
            return nil
        },
        decodeDisplayPeerAsRegularChat: { cachedData in
            if let cachedData = cachedData as? CachedChannelData {
                if case let .known(value) = cachedData.viewForumAsMessages {
                    return value
                }
            }
            return false
        },
        isPeerUpgradeMessage: { message in
            for media in message.media {
                if let action = media as? TelegramMediaAction {
                    switch action.action {
                    case .groupMigratedToChannel, .channelMigratedFromGroup:
                        return true
                    default:
                        break
                    }
                }
            }
            return false
        },
        automaticThreadIndexInfo: { peerId, _ in
            if peerId.namespace == Namespaces.Peer.CloudUser {
                return StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
            } else {
                return nil
            }
        },
        customTagsFromAttributes: { attributes in
            var isTags = false
            
            for attribute in attributes {
                if let attribute = attribute as? PendingReactionsMessageAttribute, attribute.isTags {
                    isTags = true
                    break
                } else if let attribute = attribute as? ReactionsMessageAttribute, attribute.isTags {
                    isTags = true
                    break
                }
            }
            
            if !isTags {
                return []
            }
            
            guard let reactions = mergedMessageReactions(attributes: attributes, isTags: isTags), !reactions.reactions.isEmpty else {
                return []
            }
            
            var result: [MemoryBuffer] = []
            
            for reaction in reactions.reactions {
                if reaction.isSelected {
                    let tag = ReactionsMessageAttribute.messageTag(reaction: reaction.value)
                    if !result.contains(tag) {
                        result.append(tag)
                    }
                }
            }
            
            if !result.isEmpty {
                result.sort()
            }
            
            return result
        },
        displaySavedMessagesAsTopicListPreferencesKey: PreferencesKeys.displaySavedChatsAsTopics(),
        messageCounterNamespace: Namespaces.Message.Cloud,
        messageCounterKinds: messageCounterKinds,
        // The unseen mention, reaction and poll vote tags, by the raw bits they had (the conversion's input; the bits are
        // retired).
        legacyMessageCounterTags: [.mention: MessageTags(rawValue: 1 << 5), .reaction: MessageTags(rawValue: 1 << 11), .pollVote: MessageTags(rawValue: 1 << 15)],
        messageCounterKeptKinds: { peerId, peer, threadId in
            return MessageCounterKind(messageCounterKeptKinds(peerId: peerId, peer: peer, threadId: threadId))
        },
        // A read here the server has not acknowledged: a stored copy that counts its message again is kept out (plan 5).
        messageCounterPendingReads: [.consumeUnseenPersonalMessage: .mention, .readReactionOrPollVote: [.reaction, .pollVote]],
        // ... and is stored as the read left the message (batch 5).
        messageCounterKeptOutVersion: { kinds, attributes, media in
            return messageCounterKeptOutVersion(kinds: kinds, attributes: attributes, media: media)
        },
        // Every cloud chat keeps a history anchor (the no-hidden-gap design, `State/HistoryAnchors.swift`).
        messageHistoryAnchoredNamespaces: [
            Namespaces.Peer.CloudUser: [Namespaces.Message.Cloud],
            Namespaces.Peer.CloudGroup: [Namespaces.Message.Cloud],
            Namespaces.Peer.CloudChannel: [Namespaces.Message.Cloud]
        ],
        initialMessageHistoryAnchor: { transaction, peerId, namespace in
            return initialMessageHistoryAnchor(transaction: transaction, peerId: peerId, namespace: namespace)
        },
        storedMessageHistoryAnchor: { transaction, peerId, _, anchor in
            return storedMessageHistoryAnchor(transaction: transaction, peerId: peerId, anchor: anchor)
        }
    )
}()

public enum AccountTransactionError {
    case couldNotOpen
}

public func accountTransaction<T>(rootPath: String, id: AccountRecordId, encryptionParameters: ValueBoxEncryptionParameters, isReadOnly: Bool, useCopy: Bool = false, useCaches: Bool = true, removeDatabaseOnError: Bool = true, transaction: @escaping (Postbox, Transaction) -> T) -> Signal<T, AccountTransactionError> {
    let path = "\(rootPath)/\(accountRecordIdPathName(id))"
    let postbox = openPostbox(basePath: path + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryptionParameters, timestampForAbsoluteTimeBasedOperations: Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970), isMainProcess: false, isTemporary: true, isReadOnly: isReadOnly, useCopy: useCopy, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError)
    return postbox
    |> castError(AccountTransactionError.self)
    |> mapToSignal { value -> Signal<T, AccountTransactionError> in
        switch value {
        case let .postbox(postbox):
            return postbox.transaction { t in
                transaction(postbox, t)
            }
            |> castError(AccountTransactionError.self)
        case .error:
            return .fail(.couldNotOpen)
        default:
            return .complete()
        }
    }
}

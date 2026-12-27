typealias StoreMessage = Int32
typealias PeerId = String
enum MessageId { typealias Id = Int32 }
enum AuthorizedAccountState { typealias State = Int32 }
enum AddMessagesLocation: String { case Random, UpperHistoryBlock }
enum AccountStateMutationOperation {
    case AddMessages([StoreMessage], AddMessagesLocation)
    case AddScheduledMessages([StoreMessage])
    case AddQuickReplyMessages([StoreMessage])
    case UpdateState(AuthorizedAccountState.State)
    case UpdateChannelState(PeerId, Int32)
    case UpdateChannelInvalidationPts(PeerId, Int32)
    case UpdateChannelSynchronizedUntilMessage(PeerId, MessageId.Id)
    case DeleteMessages
    case DeleteMessagesWithGlobalIds
    case EditMessage
    case UpsertEphemeralReplacement
    case DeleteEphemeralMessages
    case UpdateMessagePoll
    case UpdateMessageReactions
    case UpdateMedia
    case MergeApiChats
    case MergeApiUsers
    case MergePeerPresences
    case UpdatePeer
    case ReadInbox
    case ReadOutbox
    case ResetReadState
    case ResetIncomingReadState
    case UpdatePeerChatUnreadMark
    case ResetMessageCounters
    case ForgetMessageCounters
    case ForgetChannelMessageCounters
    case UpdateNotificationSettings
    case UpdateGlobalNotificationSettings
    case UpdateSecretChat
    case AddSecretMessages
    case ReadSecretOutbox
    case AddPeerInputActivity
    case AddPeerLiveTypingDraftUpdate
    case AddPeerLiveTypingDraftStop
    case UpdateCachedPeerData
    case UpdatePinnedItemIds
    case UpdatePinnedSavedItemIds
    case RefreshStoredForumTopics
    case EditForumTopic
    case UpdatePinnedTopic
    case UpdatePinnedTopicOrder
    case ReadMessageContents
    case UpdateMessageImpressionCount
    case UpdateInstalledStickerPacks
    case UpdateRecentGifs
    case UpdateChatInputState
    case UpdateAiComposeChatStyle
    case UpdateCall
    case AddCallSignalingData
    case UpdateLangPack
    case UpdateMinAvailableMessage
    case UpdatePeerChatInclusion
    case RaiseChatListMinTimestamp
    case RestoreChatListMinTimestamp
    case UpdateTheme
    case SyncChatListFilters
    case UpdateChatListFilter
    case UpdateChatListFilterOrder
    case UpdateReadThread
    case UpdateMessagesPinned
    case UpdateGroupCallParticipants
    case UpdateGroupCall
    case UpdateGroupCallChainBlocks
    case UpdateGroupCallMessage
    case UpdateGroupCallOpaqueMessage
    case UpdateAutoremoveTimeout
    case UpdateAttachMenuBots
    case UpdateAudioTranscription
    case UpdateConfig
    case UpdateMessageWidgetData
    case UpdateExtendedMedia
    case ResetForumTopic
    case UpdateStory
    case UpdateReadStories
    case UpdateStoryStealthMode
    case UpdateStorySentReaction
    case UpdateNewAuthorization
    case UpdateNewBotConnection
    case UpdateWebBrowserSettings
    case UpdateWebBrowserException
    case UpdateWallpaper
    case UpdateStarsBalance
    case UpdateStarsRevenueStatus
    case UpdateStarsReactionsDefaultPrivacy
    case ReportMessageDelivery
    case UpdateMonoForumNoPaidException
    case UpdateReadFeed
    case UpdateFeedSettings
    case UpdateStarGiftAuctionState
    case UpdateStarGiftAuctionMyState
    case UpdateEmojiGameInfo
    case UpdateWalletState
    case UpdateAgentSettings
    case UpdateWalletTransfer
    case UpdateWalletTonConnectEvent
}

func decodeOperation(_ args: [Any]) -> AccountStateMutationOperation {
    switch args[0] as! String {
    case "messages": return .AddMessages(args[1] as! [Int32], AddMessagesLocation(rawValue: args[2] as! String)!)
    case "scheduled": return .AddScheduledMessages(args[1] as! [Int32])
    case "quick": return .AddQuickReplyMessages(args[1] as! [Int32])
    case "account": return .UpdateState(args[1] as! Int32)
    case "channel": return .UpdateChannelState(args[1] as! String, args[2] as! Int32)
    case "invalidated": return .UpdateChannelInvalidationPts(args[1] as! String, args[2] as! Int32)
    case "until": return .UpdateChannelSynchronizedUntilMessage(args[1] as! String, args[2] as! Int32)
    case "delete": return .DeleteMessages
    case "config": return .UpdateConfig
    default: fatalError()
    }
}

func encodeOperation(_ operation: AccountStateMutationOperation) -> [Any] {
    switch operation {
    case let .AddMessages(messages, location): return ["messages", messages, location.rawValue]
    case let .AddScheduledMessages(messages): return ["scheduled", messages]
    case let .AddQuickReplyMessages(messages): return ["quick", messages]
    case .DeleteMessages: return ["delete"]
    case .UpdateConfig: return ["config"]
    default: fatalError()
    }
}

func run(_ x: [String: Any]) -> Any {
    let batch = batchContentAndDeferStateOperations((x["operations"] as! [[Any]]).map(decodeOperation))
    let advance = batch.stateAdvance
    return [
        "content": batch.content.map(encodeOperation),
        "account": advance.accountState as Any? ?? NSNull(),
        "channel": advance.channelStates.mapValues { $0.pts },
        "invalidated": advance.invalidatedChannelPts,
        "until": advance.channelSynchronizedUntilMessageIds
    ] as [String: Any]
}

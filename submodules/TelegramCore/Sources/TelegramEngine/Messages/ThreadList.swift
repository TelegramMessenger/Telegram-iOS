import Foundation
import Postbox
import SwiftSignalKit

func threadListMuted(topic: PeerMuteState, chat: PeerMuteState?, defaultMuted: Bool, now: Int32) -> Bool {
    for state in [topic, chat ?? .default] {
        switch state {
        case .default: continue
        case .unmuted: return false
        case let .muted(until): return until > now
        }
    }
    return defaultMuted
}

private func threadListDraft(_ state: StoredPeerChatInterfaceState?) -> EngineChatList.Draft? {
    guard let state = state, state.overrideChatTimestamp != nil,
          let input = _internal_decodeStoredChatInterfaceState(state: state)?.synchronizeableInputState else { return nil }
    return EngineChatList.Draft(text: input.text, entities: input.entities)
}

private func threadListItem(id: EngineChatList.Item.Id, index: EngineChatList.Item.Index, peer: Peer, message: Message?, readCounters: EnginePeerReadCounters, draft: EngineChatList.Draft?, thread: MessageHistoryThreadData? = nil, muted: Bool = false, counts: [MessageCounterKind: MessageCounterStats] = [:]) -> EngineChatList.Item {
    return EngineChatList.Item(
        id: id, index: index, messages: message.map { [EngineMessage($0)] } ?? [],
        readCounters: readCounters, isMuted: muted, draft: draft, threadData: thread,
        renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil,
        hasUnseenMentions: (counts[.mention]?.count ?? 0) > 0,
        hasUnseenReactions: (counts[.reaction]?.count ?? 0) > 0,
        hasUnseenPollVotes: (counts[.pollVote]?.count ?? 0) > 0,
        forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false,
        autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false,
        isPremiumRequiredToMessage: false, mediaDraftContentType: nil
    )
}

extension TelegramEngine.Messages {
    public func threadList(peerId: EnginePeer.Id, isMonoforum: Bool) -> Signal<EngineChatList, NoError> {
        let index: PostboxViewKey = isMonoforum ? .savedMessagesIndex(peerId: peerId) : .messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention, .reaction, .pollVote]))
        let extra: PostboxViewKey = isMonoforum ? .chatInterfaceState(peerId: peerId) : .preferences(keys: [PreferencesKeys.globalNotifications])
        return self.account.postbox.combinedView(keys: [index, extra]) |> map { views -> EngineChatList in
            let items: [EngineChatList.Item]
            let loading: Bool
            if let view = views.views[index] as? MessageHistoryThreadIndexView {
                loading = view.isLoading
                let global = (views.views[extra] as? PreferencesView)?.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) ?? .defaultSettings
                let chat = (view.peerNotificationSettings as? TelegramPeerNotificationSettings)?.muteState
                let now = Int32(clamping: Int64(self.account.network.context.globalTime()))
                items = view.items.reversed().compactMap { item in
                    guard let peer = view.peer, let data = item.info.get(MessageHistoryThreadData.self) else { return nil }
                    let muted = threadListMuted(topic: data.notificationSettings.muteState, chat: chat, defaultMuted: !global.defaultIncludePeer(peer: peer), now: now)
                    let index = EngineChatList.Item.Index.forum(pinnedIndex: item.pinnedIndex.map(EngineChatList.Item.PinnedIndex.index) ?? .none, timestamp: item.index.timestamp, threadId: item.id, namespace: item.index.id.namespace, id: item.index.id.id)
                    let counters = EnginePeerReadCounters(incomingReadId: 1, outgoingReadId: 1, count: data.incomingUnreadCount, markedUnread: false)
                    return threadListItem(id: .forum(item.id), index: index, peer: peer, message: item.topMessage, readCounters: counters, draft: threadListDraft(item.embeddedInterfaceState), thread: data, muted: muted, counts: item.messageCounters)
                }
            } else if let view = views.views[index] as? MessageHistorySavedMessagesIndexView {
                loading = view.isLoading
                let draft = threadListDraft((views.views[extra] as? ChatInterfaceStateView)?.value)
                items = view.items.reversed().compactMap { item in
                    guard let peer = item.peer else { return nil }
                    let id = PeerId(item.id)
                    let messageIndex = MessageIndex(id: MessageId(peerId: id, namespace: item.index.id.namespace, id: item.index.id.id), timestamp: item.index.timestamp)
                    let index = ChatListIndex(pinningIndex: item.pinnedIndex.flatMap { UInt16(exactly: $0) }, messageIndex: messageIndex)
                    let counters = EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: Int32(clamping: item.unreadCount), markedUnread: false)
                    return threadListItem(id: .chatList(id), index: .chatList(index), peer: peer, message: item.topMessage, readCounters: counters, draft: id == self.account.peerId ? draft : nil)
                }
            } else {
                preconditionFailure()
            }
            return EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: loading)
        }
    }
}

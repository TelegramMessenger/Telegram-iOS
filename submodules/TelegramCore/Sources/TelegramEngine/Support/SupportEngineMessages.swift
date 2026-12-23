import Foundation
import Postbox
import SwiftSignalKit

public extension TelegramEngine.Messages {
    func supportChatListLoadState() -> Signal<SupportChatListLoadState, NoError> {
        return _internal_supportChatListLoadState(account: self.account)
    }

    func supportSwitchTarget(peerId: EnginePeer.Id, chatListFilterId: Int32?, searchResultPeerIds: [EnginePeer.Id]?, getFilterPredicate: @escaping (ChatListFilterData) -> ChatListFilterPredicate) -> Signal<EnginePeer?, NoError> {
        return _internal_supportSwitchTarget(account: self.account, peerId: peerId, chatListFilterId: chatListFilterId, searchResultPeerIds: searchResultPeerIds, getFilterPredicate: getFilterPredicate)
    }

    func supportChatListNeighbour(peerId: EnginePeer.Id, chatListFilterId: Int32?, downward: Bool, getFilterPredicate: @escaping (ChatListFilterData) -> ChatListFilterPredicate) -> Signal<EnginePeer?, NoError> {
        return _internal_supportChatListNeighbour(account: self.account, peerId: peerId, chatListFilterId: chatListFilterId, downward: downward, getFilterPredicate: getFilterPredicate)
    }

    func supportMarkDone(peerId: EnginePeer.Id, chatListFilterId: Int32?, searchResultPeerIds: [EnginePeer.Id]?, getFilterPredicate: @escaping (ChatListFilterData) -> ChatListFilterPredicate) -> Signal<SupportDoneResult, NoError> {
        return _internal_supportMarkDone(account: self.account, peerId: peerId, chatListFilterId: chatListFilterId, searchResultPeerIds: searchResultPeerIds, getFilterPredicate: getFilterPredicate)
    }

    func supportFetchSearchReadStates(peers: [EnginePeer]) -> Signal<Never, NoError> {
        return _internal_supportFetchSearchReadStates(account: self.account, peers: peers)
    }

    func addSupportLocalNotification(texts: [String]) -> Signal<Never, NoError> {
        return _internal_addSupportLocalNotification(account: self.account, texts: texts)
    }

    func supportUnreadDividerBoundary(peerId: EnginePeer.Id) -> Signal<Int32?, NoError> {
        return _internal_supportUnreadDividerBoundary(account: self.account, peerId: peerId)
    }

    func supportSendSwitchesChat() -> Signal<Bool, NoError> {
        return _internal_supportSendSwitchesChat(account: self.account)
    }

    func supportSwitchTargetUpdates(peerId: EnginePeer.Id, chatListFilterId: Int32?, searchResultPeerIds: @escaping () -> [EnginePeer.Id]?, getFilterPredicate: @escaping (ChatListFilterData) -> ChatListFilterPredicate) -> Signal<EnginePeer.Id?, NoError> {
        return _internal_supportSwitchTargetUpdates(account: self.account, peerId: peerId, chatListFilterId: chatListFilterId, searchResultPeerIds: searchResultPeerIds, getFilterPredicate: getFilterPredicate)
    }

    func supportSwipeToNextChatUpdates(peerId: EnginePeer.Id, chatListFilterId: Int32?, searchResultPeerIds: @escaping () -> [EnginePeer.Id]?, getFilterPredicate: @escaping (ChatListFilterData) -> ChatListFilterPredicate) -> Signal<SupportSwipeToNextChat, NoError> {
        return _internal_supportSwipeToNextChatUpdates(account: self.account, peerId: peerId, chatListFilterId: chatListFilterId, searchResultPeerIds: searchResultPeerIds, getFilterPredicate: getFilterPredicate)
    }
}

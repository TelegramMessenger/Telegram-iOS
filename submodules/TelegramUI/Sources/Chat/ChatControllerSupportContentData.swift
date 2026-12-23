import Foundation
import AccountContext
import ChatListUI
import SwiftSignalKit
import TelegramCore

func supportHasUserInfo(context: AccountContext, peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
    guard let supportContext = context.supportContext else {
        return .single(false)
    }
    return supportContext.userInfo(peerId: peerId)
    |> map { info -> Bool in
        return info != nil
    }
    |> distinctUntilChanged
}

extension ChatControllerImpl.ContentData {
    func supportFollowNextChat(context: AccountContext, supportContext: SupportContext, peerId: EnginePeer.Id, chatListFilterId: Int32?) -> Disposable {
        let accountPeerId = context.account.peerId
        return (context.engine.messages.supportSwipeToNextChatUpdates(peerId: peerId, chatListFilterId: chatListFilterId, searchResultPeerIds: { [weak supportContext] in
            return supportContext?.searchResultPeerIds
        }, getFilterPredicate: { data in
            return chatListFilterPredicate(filter: data, accountPeerId: accountPeerId)
        })
        |> deliverOnMainQueue).startStrict(next: { [weak self] target in
            guard let self else {
                return
            }
            let previousState = self.state
            switch target {
            case .off:
                self.state.supportSwipeToNextChat = false
                self.state.offerNextChannelToRead = false
                self.state.nextChannelToRead = nil
            case .noUnreadChat:
                self.state.supportSwipeToNextChat = true
                self.state.offerNextChannelToRead = true
                self.state.nextChannelToRead = nil
            case let .chat(peer, unreadCount):
                self.state.supportSwipeToNextChat = true
                self.state.offerNextChannelToRead = true
                self.state.nextChannelToRead = NextChannelToRead(peer: peer, threadData: nil, unreadCount: unreadCount, location: .same)
            }
            if self.state.supportSwipeToNextChat != previousState.supportSwipeToNextChat || self.state.offerNextChannelToRead != previousState.offerNextChannelToRead || self.state.nextChannelToRead != previousState.nextChannelToRead {
                self.onUpdated?(previousState)
            }
        })
    }
}

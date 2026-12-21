import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
internal import TelegramApi

#if TELEGRAM_NEWS_FEED_API
func requestFeedPostVote(peer: Api.InputPeer, messageId: Int32, like: Bool, request: (NewsRPC<Api.Bool>) -> Signal<Api.Bool, MTRpcError>) -> Signal<Api.Bool, MTRpcError> {
    return request(like ? Api.functions.feed.likePost(peer: peer, msgId: messageId) : Api.functions.feed.dislikePost(peer: peer, msgId: messageId))
}
#endif

/// `feed.likePost` / `feed.dislikePost` for a stored post: true once the server answered, false on a failure or without
/// the peer. A failure is logged and dropped: there is nothing to retry it against, and the next vote on the post replaces
/// it on the server.
func _internal_voteFeedPost(account: Account, id: MessageId, like: Bool) -> Signal<Bool, NoError> {
#if TELEGRAM_NEWS_FEED_API
    let method = like ? "likePost" : "dislikePost"
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(id.peerId).flatMap(apiInputPeer)
    }
    |> mapToSignal { inputPeer -> Signal<Bool, NoError> in
        guard let inputPeer else {
            Logger.shared.log("ForYouFeed", "\(method) \(id): no peer")
            return .single(false)
        }
        return requestFeedPostVote(peer: inputPeer, messageId: id.id, like: like, request: { account.network.request($0) })
        |> map { _ -> Bool in
            Logger.shared.log("ForYouFeed", "\(method) \(id): ok")
            return true
        }
        |> `catch` { error -> Signal<Bool, NoError> in
            Logger.shared.log("ForYouFeed", "\(method) \(id): \(error.errorDescription ?? "error")")
            return .single(false)
        }
    }
#else
    // Parked (TELEGRAM_NEWS_FEED_API off): nothing is sent.
    return .single(false)
#endif
}

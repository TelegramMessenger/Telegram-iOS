import Foundation
import TelegramCore

/// A post's `feed.likePost` or `feed.dislikePost`.
public enum NewsPostVote: Equatable {
    case like
    case dislike
}

public struct NewsPostVoteRequest: Equatable {
    public let messageId: EngineMessage.Id
    public let vote: NewsPostVote

    public init(messageId: EngineMessage.Id, vote: NewsPostVote) {
        self.messageId = messageId
        self.vote = vote
    }
}

/// A vote's request ended (`NewsPostVoteQueue.finished(answered:)`).
public struct NewsPostVoteEnd: Equatable {
    /// The vote to send now.
    public let next: NewsPostVoteRequest?
    /// The post whose dislike mark comes off the stored feed (`ForYouFeedContext.setPostDisliked(…, disliked: false)`):
    /// an Undo's like the server took, with no dislike of the post cast since still to go (the review of 2026-12-17). A
    /// like that never landed restores nothing, as the server still has the post disliked.
    public let restoredPost: EngineMessage.Id?

    public init(next: NewsPostVoteRequest?, restoredPost: EngineMessage.Id?) {
        self.next = next
        self.restoredPost = restoredPost
    }
}

/// Votes go out one at a time, in the order they were cast: an Undo's like must reach the server after the dislike
/// it takes back, and nothing orders two requests in flight.
public struct NewsPostVoteQueue {
    private var pending: [NewsPostVoteRequest] = []
    private var inFlight: NewsPostVoteRequest?
    /// Dislikes whose request ended and whose answer is not handled yet (`dislikeEndHandled`).
    private var endingDislikes = 0
    private var isSending: Bool {
        return self.inFlight != nil
    }

    public init() {
    }

    /// Queues the vote; returns it to send now when no vote is in flight.
    public mutating func cast(_ vote: NewsPostVote, messageId: EngineMessage.Id) -> NewsPostVoteRequest? {
        self.pending.append(NewsPostVoteRequest(messageId: messageId, vote: vote))
        if self.isSending {
            return nil
        }
        return self.takeNext()
    }

    /// The vote in flight finished, `answered` the server's answer (`true`: taken): the next one to send, if any, and
    /// the post a taken like brings back. Decided after the next vote is taken, so a dislike cast since keeps its post
    /// out.
    public mutating func finished(answered: Bool) -> NewsPostVoteEnd {
        let ended = self.inFlight
        if ended?.vote == .dislike {
            self.endingDislikes += 1
        }
        self.inFlight = nil
        let next = self.takeNext()
        var restoredPost: EngineMessage.Id?
        if let ended, ended.vote == .like, answered, !self.awaitsDislike(of: ended.messageId) {
            restoredPost = ended.messageId
        }
        return NewsPostVoteEnd(next: next, restoredPost: restoredPost)
    }

    /// A finished dislike's answer was handled (For you's tail cut, a turn after its request ended): it no longer holds
    /// the load-more.
    public mutating func dislikeEndHandled() {
        self.endingDislikes = max(0, self.endingDislikes - 1)
    }

    /// A dislike waits to be sent, for its answer or for its answer to be handled: For you sends no load-more meanwhile,
    /// so the next posts follow it (the server team, 2026-12-16; the review of 2026-12-16: a load-more sent between two
    /// dislikes was cancelled by the second's answer, its batch lost).
    public var holdsLoadMore: Bool {
        return self.inFlight?.vote == .dislike || self.pending.contains(where: { $0.vote == .dislike }) || self.endingDislikes > 0
    }

    /// A dislike of the message waits to be sent or for its answer: a like taken meanwhile restores nothing
    /// (`finished(answered:)`).
    func awaitsDislike(of messageId: EngineMessage.Id) -> Bool {
        let dislike = NewsPostVoteRequest(messageId: messageId, vote: .dislike)
        return self.inFlight == dislike || self.pending.contains(dislike)
    }

    private mutating func takeNext() -> NewsPostVoteRequest? {
        guard !self.pending.isEmpty else {
            return nil
        }
        let next = self.pending.removeFirst()
        self.inFlight = next
        return next
    }
}

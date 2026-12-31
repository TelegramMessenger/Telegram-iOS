import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// The stories a list of Star transactions names. A transaction carries a story's id alone, so its rows ask for the
/// story here: a stored copy at once, the rest from the server.
public final class TransactionStoriesContext {
    public enum Story: Equatable {
        case available(EngineStoryItem)
        /// The server does not give it: deleted, or expired and not bought.
        case unavailable
    }
    
    private enum Answer {
        case stories(Api.stories.Stories)
        case refused
        /// Nothing was learned about the stories: this build cannot read the answer, or knows no way to ask.
        case unknown
    }
    
    /// What one `stories.getStoriesByID` may name.
    private static let requestLimit = 100
    
    private let queue: Queue
    private let accountPeerId: PeerId
    private let postbox: Postbox
    private let network: Network
    
    private var asked = Set<EngineStoryId>()
    private var loaded: [EngineStoryId: Story] = [:]
    private let promise = ValuePromise<[EngineStoryId: Story]>([:])
    private let disposables = DisposableSet()
    
    init(queue: Queue, accountPeerId: PeerId, postbox: Postbox, network: Network) {
        self.queue = queue
        self.accountPeerId = accountPeerId
        self.postbox = postbox
        self.network = network
    }
    
    deinit {
        self.disposables.dispose()
    }
    
    /// The stories known so far. One that was asked for and is not here is still on its way, or could not be read: a
    /// failed request is asked again, never reported, and only the server's word makes a story `unavailable`.
    public var stories: Signal<[EngineStoryId: Story], NoError> {
        return self.promise.get()
    }
    
    /// Each story is asked for once, also one the server does not give.
    public func load(_ ids: Set<EngineStoryId>) {
        assert(self.queue.isCurrent())
        let ids = ids.subtracting(self.asked)
        if ids.isEmpty {
            return
        }
        self.asked.formUnion(ids)
        
        let accountPeerId = self.accountPeerId
        let postbox = self.postbox
        let network = self.network
        let signal = postbox.transaction { transaction -> (stored: [EngineStoryId: Story], missing: [PeerId: [Int32]]) in
            var stored: [EngineStoryId: Story] = [:]
            var missing: [PeerId: [Int32]] = [:]
            for id in ids {
                if case let .item(item)? = transaction.getStory(id: id)?.get(Stories.StoredItem.self), let story = _internal_engineStoryItem(item, transaction: transaction) {
                    stored[id] = .available(story)
                } else {
                    missing[id.peerId, default: []].append(id.id)
                }
            }
            return (stored, missing)
        }
        |> mapToSignal { stored, missing -> Signal<[EngineStoryId: Story], NoError> in
            var signals: [Signal<[EngineStoryId: Story], NoError>] = [.single(stored)]
            for (peerId, ids) in missing {
                let ids = ids.sorted()
                for start in stride(from: 0, to: ids.count, by: TransactionStoriesContext.requestLimit) {
                    let batch = Array(ids[start ..< min(start + TransactionStoriesContext.requestLimit, ids.count)])
                    signals.append(TransactionStoriesContext.request(accountPeerId: accountPeerId, postbox: postbox, network: network, peerId: peerId, ids: batch))
                }
            }
            return Signal { subscriber in
                let disposables = DisposableSet()
                for signal in signals {
                    disposables.add(signal.start(next: subscriber.putNext))
                }
                return disposables
            }
        }
        self.disposables.add((signal |> deliverOn(self.queue)).start(next: { [weak self] stories in
            guard let self, !stories.isEmpty else {
                return
            }
            self.loaded.merge(stories, uniquingKeysWith: { $1 })
            self.promise.set(self.loaded)
        }))
    }
    
    private static func request(accountPeerId: PeerId, postbox: Postbox, network: Network, peerId: PeerId, ids: [Int32]) -> Signal<[EngineStoryId: Story], NoError> {
        return postbox.transaction { transaction -> Api.InputPeer? in
            return transaction.getPeer(peerId).flatMap(apiInputPeer)
        }
        |> mapToSignal { inputPeer -> Signal<Answer, NoError> in
            guard let inputPeer else {
                return .single(.unknown)
            }
            return requestRetryingTransientErrors(network.request(Api.functions.stories.getStoriesByID(peer: inputPeer, id: ids)), logTag: "TransactionStories", describe: {
                return "getStoriesByID peer \(peerId) ids \(ids)"
            })
            |> map(Answer.stories)
            |> `catch` { error -> Signal<Answer, NoError> in
                // `TL_`: the client's own word for an answer it could not parse.
                return .single((error.errorDescription ?? "").hasPrefix("TL_") ? .unknown : .refused)
            }
        }
        |> mapToSignal { answer -> Signal<[EngineStoryId: Story], NoError> in
            return postbox.transaction { transaction -> [EngineStoryId: Story] in
                var values: [EngineStoryId: Story] = [:]
                switch answer {
                case .unknown:
                    break
                case .refused:
                    for id in ids {
                        values[EngineStoryId(peerId: peerId, id: id)] = .unavailable
                    }
                case let .stories(result):
                    let given = TransactionStoriesContext.givenIds(result)
                    for id in ids where !given.contains(id) {
                        values[EngineStoryId(peerId: peerId, id: id)] = .unavailable
                    }
                    for story in _internal_storeStories(result, accountPeerId: accountPeerId, peerId: peerId, transaction: transaction) {
                        values[EngineStoryId(peerId: peerId, id: story.id)] = .available(story)
                    }
                }
                return values
            }
        }
    }
    
    /// The stories an answer holds, also those whose media this build does not know.
    private static func givenIds(_ result: Api.stories.Stories) -> Set<Int32> {
        var ids = Set<Int32>()
        switch result {
        case let .stories(stories):
            for story in stories.stories {
                switch story {
                case let .storyItem(item):
                    ids.insert(item.id)
                case let .storyItemSkipped(item):
                    ids.insert(item.id)
                case .storyItemDeleted:
                    break
                }
            }
        }
        return ids
    }
}

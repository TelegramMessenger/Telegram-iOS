import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public enum StoryUnlockError {
    /// The server answered that there is nothing to give. Transport failures and transient errors are not one: they are
    /// asked again.
    case unavailable
}

/// The stories this account paid for and does not have the media of yet.
///
/// The server sends the media with an update, which can come before the payment's answer, much later, or not at all. So a
/// bought story waits a moment for it, then asks until the story is unlocked. The set is stored, so a story paid for just
/// before the app was killed is still waited for, and no screen offers to buy it again.
final class StoryPurchaseContext {
    private final class Watch {
        let unlockDisposable = MetaDisposable()
        let requestDisposable = MetaDisposable()
        var timer: SwiftSignalKit.Timer?
        var attempt: Int = 0

        /// Ends the asking; whether the story is unlocked is still watched.
        func pause() {
            self.timer?.invalidate()
            self.timer = nil
            self.requestDisposable.set(nil)
            self.attempt = 0
        }

        func dispose() {
            self.pause()
            self.unlockDisposable.dispose()
            self.requestDisposable.dispose()
        }
    }

    private final class Impl {
        private let queue: Queue
        private let store: (Set<StoryId>) -> Void
        private let delays: [Double]
        private let isUnlocked: (StoryId) -> Signal<Bool, NoError>
        private let request: (StoryId) -> Signal<Never, StoryUnlockError>

        private let storedDisposable = MetaDisposable()
        private var isLoaded = false
        private var watches: [StoryId: Watch] = [:]
        private var awaitingIds = Set<StoryId>()
        private var storedIds = Set<StoryId>()
        let awaiting = Promise<Set<StoryId>>()

        init(queue: Queue, stored: Signal<Set<StoryId>, NoError>, store: @escaping (Set<StoryId>) -> Void, delays: [Double], isUnlocked: @escaping (StoryId) -> Signal<Bool, NoError>, request: @escaping (StoryId) -> Signal<Never, StoryUnlockError>) {
            self.queue = queue
            self.store = store
            self.delays = delays
            self.isUnlocked = isUnlocked
            self.request = request

            self.storedDisposable.set((stored
            |> take(1)
            |> deliverOn(queue)).start(next: { [weak self] ids in
                guard let self else {
                    return
                }
                self.storedIds = ids
                for id in ids {
                    self.purchased(id)
                }
                self.isLoaded = true
                self.awaitingUpdated()
            }))
        }

        deinit {
            self.storedDisposable.dispose()
            for watch in self.watches.values {
                watch.dispose()
            }
        }

        func purchased(_ id: StoryId) {
            guard self.watches[id] == nil else {
                return
            }
            let watch = Watch()
            self.watches[id] = watch
            self.wait(id, watch)
            // Bought once, watched for the session: a locked copy that was on its way before the purchase can arrive after it.
            watch.unlockDisposable.set((self.isUnlocked(id)
            |> deliverOn(self.queue)).start(next: { [weak self, weak watch] isUnlocked in
                guard let self, let watch, self.watches[id] === watch else {
                    return
                }
                if isUnlocked {
                    watch.pause()
                    if self.awaitingIds.remove(id) != nil {
                        self.awaitingUpdated()
                    }
                } else if !self.awaitingIds.contains(id) {
                    self.wait(id, watch)
                }
            }))
        }

        private func wait(_ id: StoryId, _ watch: Watch) {
            self.awaitingIds.insert(id)
            self.awaitingUpdated()
            self.scheduleRequest(id, watch)
        }

        private func scheduleRequest(_ id: StoryId, _ watch: Watch) {
            guard let lastDelay = self.delays.last else {
                return
            }
            let delay = watch.attempt < self.delays.count ? self.delays[watch.attempt] : lastDelay
            watch.attempt += 1
            watch.timer?.invalidate()
            let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self, weak watch] in
                guard let self, let watch, self.awaitingIds.contains(id) else {
                    return
                }
                watch.timer = nil
                watch.requestDisposable.set((self.request(id)
                |> deliverOn(self.queue)).start(error: { [weak self, weak watch] _ in
                    guard let self, let watch, self.watches[id] === watch else {
                        return
                    }
                    watch.dispose()
                    self.watches[id] = nil
                    self.awaitingIds.remove(id)
                    self.awaitingUpdated()
                }, completed: { [weak self, weak watch] in
                    guard let self, let watch, self.awaitingIds.contains(id) else {
                        return
                    }
                    self.scheduleRequest(id, watch)
                }))
            }, queue: self.queue)
            watch.timer = timer
            timer.start()
        }

        private func awaitingUpdated() {
            // What an earlier launch stored is not known yet: writing now would forget it.
            guard self.isLoaded else {
                return
            }
            if self.storedIds != self.awaitingIds {
                self.storedIds = self.awaitingIds
                self.store(self.awaitingIds)
            }
            self.awaiting.set(.single(self.awaitingIds))
        }
    }

    private let queue = Queue(name: "StoryPurchaseContext")
    private let impl: QueueLocalObject<Impl>

    /// `isUnlocked` tells what is stored now and every change, and nothing for a story no store has.
    init(stored: Signal<Set<StoryId>, NoError>, store: @escaping (Set<StoryId>) -> Void, delays: [Double], isUnlocked: @escaping (StoryId) -> Signal<Bool, NoError>, request: @escaping (StoryId) -> Signal<Never, StoryUnlockError>) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(queue: queue, stored: stored, store: store, delays: delays, isUnlocked: isUnlocked, request: request)
        })
    }

    func purchased(_ id: StoryId) {
        self.impl.with { impl in
            impl.purchased(id)
        }
    }

    var awaiting: Signal<Set<StoryId>, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return (impl.awaiting.get() |> distinctUntilChanged).start(next: subscriber.putNext)
        }
    }
}

/// How long each request for a bought story waits, the last one for all that follow: soon while the buyer is likely to be
/// looking, then rarely. The server's update and every other answer with the story still unlock it at once.
let storyPurchaseRequestDelays: [Double] = [2.0, 2.0, 4.0, 8.0, 16.0, 30.0, 60.0, 120.0, 300.0, 900.0, 3600.0]

private struct StoriesAwaitingUnlock: Codable {
    var ids: [StoryId]
}

/// Asks for a bought story's media, which comes as an update. Completes when the server answered; `refresh` loads the story.
func requestStoryExtendedMedia(_ id: StoryId, postbox: Postbox, network: Network, stateManager: AccountStateManager, refresh: @escaping () -> Signal<Never, NoError>) -> Signal<Never, StoryUnlockError> {
    return postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(id.peerId).flatMap(apiInputPeer)
    }
    |> castError(StoryUnlockError.self)
    |> mapToSignal { inputPeer -> Signal<Never, StoryUnlockError> in
        guard let inputPeer else {
            return .fail(.unavailable)
        }
        // A server that has trouble for a moment is asked again: the end of the wait brings "Unlock" back for a paid story.
        return requestRetryingTransientErrors(network.request(Api.functions.stories.getExtendedMedia(peer: inputPeer, storyId: id.id)), logTag: "StoryPurchase", describe: {
            return "stories.getExtendedMedia \(id.peerId) \(id.id)"
        })
        |> `catch` { _ -> Signal<Api.Updates, StoryUnlockError> in
            // Deleted, or no longer this account's to see: the story itself tells which.
            return refresh()
            |> castError(StoryUnlockError.self)
            |> mapToSignal { _ -> Signal<Api.Updates, StoryUnlockError> in }
            |> then(.fail(.unavailable))
        }
        |> mapToSignal { updates -> Signal<Never, StoryUnlockError> in
            stateManager.addUpdates(updates)
            return .complete()
        }
    }
}

func makeStoryPurchaseContext(account: Account) -> StoryPurchaseContext {
    let postbox = account.postbox
    return StoryPurchaseContext(
        stored: postbox.transaction { transaction -> Set<StoryId> in
            return Set(transaction.getPreferencesEntry(key: PreferencesKeys.storiesAwaitingUnlock)?.get(StoriesAwaitingUnlock.self)?.ids ?? [])
        },
        store: { ids in
            let _ = postbox.transaction({ transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.storiesAwaitingUnlock, value: ids.isEmpty ? nil : PreferencesEntry(StoriesAwaitingUnlock(ids: Array(ids))))
            }).start()
        },
        delays: storyPurchaseRequestDelays,
        isUnlocked: { [weak account] id in
            guard let account else {
                return .never()
            }
            let viewKey = PostboxViewKey.story(id: id)
            let stored = account.postbox.combinedView(keys: [viewKey])
            |> mapToSignal { views -> Signal<Bool, NoError> in
                guard let view = views.views[viewKey] as? StoryView, case let .item(item)? = view.item?.get(Stories.StoredItem.self) else {
                    return .complete()
                }
                return .single(item.paid?.isLocked != true)
            }
            // A story opened from a search is in no store: the update itself is all there is.
            let updates = account.stateManager.storyUpdates
            |> mapToSignal { updates -> Signal<Bool, NoError> in
                for case let .unlocked(peerId, storyId, _, _) in updates where peerId == id.peerId && storyId == id.id {
                    return .single(true)
                }
                return .complete()
            }
            return Signal { subscriber in
                let disposable = DisposableSet()
                disposable.add(stored.startStrict(next: { subscriber.putNext($0) }))
                disposable.add(updates.startStrict(next: { subscriber.putNext($0) }))
                return disposable
            }
        },
        request: { [weak account] id in
            guard let account else {
                return .complete()
            }
            return requestStoryExtendedMedia(id, postbox: account.postbox, network: account.network, stateManager: account.stateManager, refresh: { [weak account] in
                guard let account else {
                    return .complete()
                }
                return _internal_refreshStories(account: account, peerId: id.peerId, ids: [id.id])
            })
        }
    )
}

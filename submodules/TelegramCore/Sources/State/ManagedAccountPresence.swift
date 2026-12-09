import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import MtProtoKit

private typealias SignalKitTimer = SwiftSignalKit.Timer


private final class AccountPresenceManagerImpl {
    private let queue: Queue
    private let network: Network
    let isPerformingUpdate = ValuePromise<Bool>(false, ignoreRepeated: true)
    
    private var shouldKeepOnlinePresenceDisposable: Disposable?
    private let currentRequestDisposable = MetaDisposable()
    private var onlineTimer: SignalKitTimer?
    private var automaticOfflineTimer: SignalKitTimer?
    private let automaticOfflineRequest = MetaDisposable()
    
    private var wasOnline = false
    private var initializedPresence = false
    
    init(queue: Queue, shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network) {
        self.queue = queue
        self.network = network
        
        self.shouldKeepOnlinePresenceDisposable = (combineLatest(shouldKeepOnlinePresence, ayuGramSettingsChanges())
        |> deliverOn(self.queue)).start(next: { [weak self] requestedOnline, _ in
            guard let `self` = self else {
                return
            }
            let hidden = AyuGramFeatures.isEffective(.hideOnline) || AyuGramFeatures.isEffective(.autoOffline)
            let value = requestedOnline && !hidden
            if self.wasOnline != value || (!self.initializedPresence && hidden) {
                self.wasOnline = value
                self.updatePresence(value)
            }
            self.initializedPresence = true
            let forceOffline = requestedOnline && AyuGramFeatures.isEffective(.autoOffline)
            if forceOffline && self.automaticOfflineTimer == nil {
                let timer = SignalKitTimer(timeout: 5.0, repeat: true, completion: { [weak self] in
                    self?.forceOffline()
                }, queue: self.queue)
                self.automaticOfflineTimer = timer
                timer.start()
                self.forceOffline()
            } else if !forceOffline {
                self.automaticOfflineTimer?.invalidate()
                self.automaticOfflineTimer = nil
                self.automaticOfflineRequest.set(nil)
            }
        })
    }
    
    deinit {
        assert(self.queue.isCurrent())
        self.shouldKeepOnlinePresenceDisposable?.dispose()
        self.currentRequestDisposable.dispose()
        self.onlineTimer?.invalidate()
        self.automaticOfflineTimer?.invalidate()
        self.automaticOfflineRequest.dispose()
    }

    private func forceOffline() {
        guard AyuGramFeatures.isEffective(.autoOffline) else { return }
        self.automaticOfflineRequest.set((self.network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        |> `catch` { _ -> Signal<Api.Bool, NoError> in .single(.boolFalse) }).start())
    }
    
    private func updatePresence(_ isOnline: Bool) {
        let isOnline = isOnline && !AyuGramFeatures.isEffective(.hideOnline) && !AyuGramFeatures.isEffective(.autoOffline)
        let request: Signal<Api.Bool, MTRpcError>
        if isOnline {
            let timer = SignalKitTimer(timeout: 30.0, repeat: false, completion: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.updatePresence(true)
            }, queue: self.queue)
            self.onlineTimer = timer
            timer.start()
            request = self.network.request(Api.functions.account.updateStatus(offline: .boolFalse))
        } else {
            self.onlineTimer?.invalidate()
            self.onlineTimer = nil
            request = self.network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        }
        self.isPerformingUpdate.set(true)
        self.currentRequestDisposable.set((request
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .single(.boolFalse)
        }
        |> deliverOn(self.queue)).start(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isPerformingUpdate.set(false)
        }))
    }
}

final class AccountPresenceManager {
    private let queue = Queue()
    private let impl: QueueLocalObject<AccountPresenceManagerImpl>
    
    init(shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: self.queue, generate: {
            return AccountPresenceManagerImpl(queue: queue, shouldKeepOnlinePresence: shouldKeepOnlinePresence, network: network)
        })
    }
    
    func isPerformingUpdate() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.isPerformingUpdate.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
}

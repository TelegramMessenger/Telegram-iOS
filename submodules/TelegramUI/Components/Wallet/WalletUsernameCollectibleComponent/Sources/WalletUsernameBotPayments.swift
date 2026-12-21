import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences

/// A sent payment for a username's bot permission, waiting for the server: the bot the username goes to once the
/// username's info has `bot_allowed`.
public struct WalletUsernameBotPayment: Codable, Equatable {
    public var botPeerId: Int64
    /// When the payment was sent (unix time).
    public var sentAt: Int32

    public init(botPeerId: Int64, sentAt: Int32) {
        self.botPeerId = botPeerId
        self.sentAt = sentAt
    }
}

/// Assigning a collectible username to a bot when the username does not allow bots yet: `fragment.assignUsername` with
/// the bot returns a payment (`AssignCollectibleUsernameResult.wallet`), sent once from the wallet. Its state is kept
/// here, per account and username, in memory and in the account's item cache, so that it survives the screen and the
/// app: while a payment waits, the username's info (`fragment.getCollectibleInfo`) is fetched every few seconds until
/// it has `bot_allowed`, and the username is then assigned to the bot again, which now succeeds. While a payment waits
/// nothing sends another one, and the assignment that completes it never opens a payment by itself.
public final class WalletUsernameBotPayments {
    public static let shared = WalletUsernameBotPayments()

    public enum Event {
        /// The username is now assigned to the bot.
        case assigned(accountPeerId: EnginePeer.Id, username: String, botPeerId: EnginePeer.Id)
        /// The bot did not get the username: the permission arrived but the bot would not take it (the permission
        /// stays, the payment is done), or the payment never showed on the server in time.
        case failed(accountPeerId: EnginePeer.Id, username: String, botPeerId: EnginePeer.Id, error: AssignCollectibleUsernameError)
    }

    /// How often the username's info is fetched while a payment waits.
    private static let pollInterval: Double = 5.0
    /// A payment's transaction expires within minutes; one that has not shown on the server in this long never will,
    /// and its state is dropped, so that the user can pay again.
    private static let timeout: Int32 = 60 * 60

    private struct Key: Hashable {
        let accountPeerId: EnginePeer.Id
        let username: String
    }

    private var payments: [Key: WalletUsernameBotPayment] = [:]
    private var cacheRequested = Set<Key>()
    private var watchers: [Key: MetaDisposable] = [:]
    private let revisionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    private var revision = 0
    private let eventPipe = ValuePipe<Event>()
    private let disposables = DisposableSet()

    private init() {
    }

    public var events: Signal<Event, NoError> {
        return self.eventPipe.signal()
    }

    private func key(context: AccountContext, username: String) -> Key {
        return Key(accountPeerId: context.account.peerId, username: username.lowercased())
    }

    private func bump() {
        self.revision += 1
        self.revisionPromise.set(self.revision)
    }

    /// The payment waiting for `username`; nil when there is none (or while the cache has not been read).
    public func payment(context: AccountContext, username: String) -> WalletUsernameBotPayment? {
        return self.payments[self.key(context: context, username: username)]
    }

    public func paymentSignal(context: AccountContext, username: String) -> Signal<WalletUsernameBotPayment?, NoError> {
        let key = self.key(context: context, username: username)
        return self.revisionPromise.get()
        |> map { [weak self] _ -> WalletUsernameBotPayment? in
            return self?.payments[key]
        }
        |> distinctUntilChanged
    }

    /// Reads the username's stored payment, and waits for the server if there is one. The screens that show the
    /// username call it.
    public func resume(context: AccountContext, username: String) {
        let key = self.key(context: context, username: username)
        if self.payments[key] != nil {
            self.watch(context: context, key: key)
            return
        }
        if self.cacheRequested.contains(key) {
            return
        }
        self.cacheRequested.insert(key)
        self.disposables.add((context.engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.walletUsernameBotPayments, id: EngineDataBuffer(key.username)))
        |> deliverOnMainQueue).start(next: { [weak self] entry in
            guard let self, self.payments[key] == nil, let payment = entry?.get(WalletUsernameBotPayment.self) else {
                return
            }
            if self.isExpired(payment) {
                self.store(context: context, key: key, payment: nil)
                return
            }
            self.payments[key] = payment
            self.bump()
            self.watch(context: context, key: key)
        }))
    }

    /// The payment for `username` was sent: from now on it is waited for, and nothing sends another.
    public func begin(context: AccountContext, username: String, botPeerId: EnginePeer.Id) {
        let key = self.key(context: context, username: username)
        self.cacheRequested.insert(key)
        self.store(context: context, key: key, payment: WalletUsernameBotPayment(botPeerId: botPeerId.toInt64(), sentAt: Int32(Date().timeIntervalSince1970)))
        self.watch(context: context, key: key)
    }

    private func isExpired(_ payment: WalletUsernameBotPayment) -> Bool {
        return Int32(Date().timeIntervalSince1970) - payment.sentAt > WalletUsernameBotPayments.timeout
    }

    private func store(context: AccountContext, key: Key, payment: WalletUsernameBotPayment?) {
        let id = EngineDataBuffer(key.username)
        if let payment {
            self.payments[key] = payment
            let _ = context.engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.walletUsernameBotPayments, id: id, item: payment).start()
        } else {
            self.payments.removeValue(forKey: key)
            if let watcher = self.watchers.removeValue(forKey: key) {
                watcher.dispose()
            }
            let _ = context.engine.itemCache.remove(collectionId: ApplicationSpecificItemCacheCollectionId.walletUsernameBotPayments, id: id).start()
        }
        self.bump()
    }

    private func watch(context: AccountContext, key: Key) {
        if self.watchers[key] != nil {
            return
        }
        let disposable = MetaDisposable()
        self.watchers[key] = disposable
        self.poll(context: context, key: key, disposable: disposable, after: 0.0)
    }

    /// One check after `timeout` seconds: true when the payment is done with (assigned, failed or expired).
    private func poll(context: AccountContext, key: Key, disposable: MetaDisposable, after timeout: Double) {
        let username = key.username
        let check: Signal<Bool, NoError> = context.engine.peers.getCollectibleUsernameInfo(username: username)
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] info -> Signal<Bool, NoError> in
            guard let self, let payment = self.payments[key] else {
                return .single(true)
            }
            let botPeerId = EnginePeer.Id(payment.botPeerId)
            if let info {
                WalletUsernameBackdrops.shared.set(context: context, info: info, username: username)
            }
            guard let info, info.isBotAllowed else {
                if self.isExpired(payment) {
                    self.store(context: context, key: key, payment: nil)
                    self.eventPipe.putNext(.failed(accountPeerId: key.accountPeerId, username: username, botPeerId: botPeerId, error: .generic))
                    return .single(true)
                }
                return .single(false)
            }
            // The permission is there: assign again. A payment is never asked for here; should the server still ask
            // for one, the info is fetched again.
            return context.engine.peers.assignCollectibleUsername(username: username, to: botPeerId, previousPeerId: info.assignedToPeerId)
            |> map { result -> AssignCollectibleUsernameError? in
                if case .assigned = result {
                    return nil
                }
                return .generic
            }
            |> `catch` { error -> Signal<AssignCollectibleUsernameError?, NoError> in
                return .single(error)
            }
            |> deliverOnMainQueue
            |> map { [weak self] error -> Bool in
                guard let self, self.payments[key] != nil else {
                    return true
                }
                switch error {
                case nil:
                    self.store(context: context, key: key, payment: nil)
                    WalletUsernameBackdrops.shared.reload(context: context, username: username)
                    self.eventPipe.putNext(.assigned(accountPeerId: key.accountPeerId, username: username, botPeerId: botPeerId))
                    return true
                case .activeLimitReached?:
                    self.store(context: context, key: key, payment: nil)
                    self.eventPipe.putNext(.failed(accountPeerId: key.accountPeerId, username: username, botPeerId: botPeerId, error: .activeLimitReached))
                    return true
                case .generic?, .floodWait?:
                    if self.isExpired(payment) {
                        self.store(context: context, key: key, payment: nil)
                        self.eventPipe.putNext(.failed(accountPeerId: key.accountPeerId, username: username, botPeerId: botPeerId, error: error ?? .generic))
                        return true
                    }
                    return false
                }
            }
        }
        disposable.set((Signal<Void, NoError>.single(Void())
        |> delay(timeout, queue: .mainQueue())
        |> mapToSignal { _ -> Signal<Bool, NoError> in
            return check
        }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] finished in
            guard let self, self.watchers[key] === disposable else {
                return
            }
            if finished {
                self.watchers.removeValue(forKey: key)
            } else {
                self.poll(context: context, key: key, disposable: disposable, after: WalletUsernameBotPayments.pollInterval)
            }
        }))
    }
}

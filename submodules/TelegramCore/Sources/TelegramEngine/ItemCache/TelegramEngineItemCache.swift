import Foundation
import SwiftSignalKit
import Postbox

public typealias EngineDataBuffer = ValueBoxKey

func updateItemCacheEntry<T: Codable>(postbox: Postbox, key: ItemCacheEntryId, update: @escaping (T?) -> T?) -> Signal<Never, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic(value: false)
        let disposable = postbox.transaction { transaction in
            guard !cancelled.with({ $0 }) else { return }
            let updated = update(transaction.retrieveItemCacheEntry(id: key)?.get(T.self))
            guard !cancelled.with({ $0 }) else { return }
            let entry = updated.flatMap { CodableEntry($0) }
            cancelled.with { cancelled in
                guard !cancelled else { return }
                if let entry = entry {
                    transaction.putItemCacheEntry(id: key, entry: entry)
                } else if updated == nil {
                    transaction.removeItemCacheEntry(id: key)
                }
            }
        }.start(completed: subscriber.putCompletion)
        return ActionDisposable {
            _ = cancelled.swap(true)
            disposable.dispose()
        }
    }
}

func setItemCacheEntries(transaction: Transaction, entries: [(EngineItemCacheEntryId, EngineCodableEntry?)]) {
    for (id, entry) in entries {
        if let entry = entry {
            transaction.putItemCacheEntry(id: id, entry: entry)
        } else {
            transaction.removeItemCacheEntry(id: id)
        }
    }
}

public extension TelegramEngine {
    final class ItemCache {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func entries(ids: [EngineItemCacheEntryId]) -> Signal<[EngineItemCacheEntryId: EngineCodableEntry], NoError> {
            return self.account.postbox.transaction { transaction in
                var entries: [EngineItemCacheEntryId: EngineCodableEntry] = [:]
                for id in ids {
                    entries[id] = transaction.retrieveItemCacheEntry(id: id)
                }
                return entries
            }
        }

        public func setEntries(_ entries: [(EngineItemCacheEntryId, EngineCodableEntry?)]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { setItemCacheEntries(transaction: $0, entries: entries) }
            |> ignoreValues
        }

        public func put<T: Codable>(collectionId: Int8, id: EngineDataBuffer, item: T) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                if let entry = CodableEntry(item) {
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id), entry: entry)
                }
            }
            |> ignoreValues
        }
        
        public func update<T: Codable>(collectionId: Int8, id: EngineDataBuffer, _ update: @escaping (T?) -> T?) -> Signal<Never, NoError> {
            return updateItemCacheEntry(postbox: self.account.postbox, key: ItemCacheEntryId(collectionId: collectionId, key: id), update: update)
        }

        public func remove(collectionId: Int8, id: EngineDataBuffer) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.removeItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id))
            }
            |> ignoreValues
        }
        
        public func clear(collectionIds: [Int8]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for id in collectionIds {
                    transaction.clearItemCacheCollection(collectionId: id)
                }
            }
            |> ignoreValues
        }
    }
}

public extension TelegramEngineUnauthorized {
    final class ItemCache {
        private let account: UnauthorizedAccount

        init(account: UnauthorizedAccount) {
            self.account = account
        }

        public func put<T: Codable>(collectionId: Int8, id: EngineDataBuffer, item: T) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                if let entry = CodableEntry(item) {
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id), entry: entry)
                }
            }
            |> ignoreValues
        }
        
        public func get(collectionId: Int8, id: EngineDataBuffer) -> Signal<CodableEntry?, NoError> {
            return self.account.postbox.transaction { transaction -> CodableEntry? in
                return transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id))
            }
        }
        
        public func remove(collectionId: Int8, id: EngineDataBuffer) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.removeItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id))
            }
            |> ignoreValues
        }
        
        public func clear(collectionIds: [Int8]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for id in collectionIds {
                    transaction.clearItemCacheCollection(collectionId: id)
                }
            }
            |> ignoreValues
        }
    }
}

import Foundation
@testable import DatabaseKey

/// A thread-safe in-memory item with settable statuses and counters.
final class FakeDatabaseKeychain: DatabaseKeychain {
    private let lock = NSLock()
    private var item: Data?
    private var _readCount = 0
    private var _addCount = 0
    private var _updateCount = 0
    /// When set, `read` answers it instead of the item.
    var readOverride: DatabaseKeychainRead?
    /// When set, `add` answers it without storing.
    var addOverride: DatabaseKeychainAddResult?
    /// When set, the first `add` stores these bytes (a winner of the race) and answers `.duplicate`.
    var raceWinner: Data?
    var updateStatus: Int32 = 0
    /// When set, every `read` after an `add` or `update` answers it (a read-back that does not match the store).
    var readAfterWrite: DatabaseKeychainRead?
    /// Called after every `read`, `add` and `update` with its name, outside the fake's lock.
    var onEvent: ((String) -> Void)?
    private var wrote = false

    init(item: Data? = nil) {
        self.item = item
    }

    var readCount: Int { return self.locked { self._readCount } }
    var addCount: Int { return self.locked { self._addCount } }
    var updateCount: Int { return self.locked { self._updateCount } }
    var storedItem: Data? { return self.locked { self.item } }

    private func locked<T>(_ f: () -> T) -> T {
        self.lock.lock()
        defer { self.lock.unlock() }
        return f()
    }

    func read() -> DatabaseKeychainRead {
        let result: DatabaseKeychainRead = self.locked {
            self._readCount += 1
            if self.wrote, let override = self.readAfterWrite {
                return override
            }
            if let override = self.readOverride {
                return override
            }
            if let item = self.item {
                return .found(item)
            }
            return .notFound
        }
        self.onEvent?("read")
        return result
    }

    func add(_ bytes: Data) -> DatabaseKeychainAddResult {
        let result: DatabaseKeychainAddResult = self.locked {
            self._addCount += 1
            self.wrote = true
            if let winner = self.raceWinner {
                self.raceWinner = nil
                self.item = winner
                return .duplicate
            }
            if let override = self.addOverride {
                return override
            }
            if self.item != nil {
                return .duplicate
            }
            self.item = bytes
            return .added
        }
        self.onEvent?("add")
        return result
    }

    func update(_ bytes: Data) -> Int32 {
        let result: Int32 = self.locked {
            self._updateCount += 1
            self.wrote = true
            if self.updateStatus == 0 {
                self.item = bytes
            }
            return self.updateStatus
        }
        self.onEvent?("update")
        return result
    }
}

import Foundation
import Postbox

final class MutableAccountSharedDataView<Types: AccountManagerTypes> {
    private let keys: Set<ValueBoxKey>
    fileprivate var entries: [ValueBoxKey: PreferencesEntry] = [:]
    
    init(accountManagerImpl: AccountManagerImpl<Types>, keys: Set<ValueBoxKey>) {
        self.keys = keys
        for key in keys {
            if let value = accountManagerImpl.sharedDataTable.get(key: key) {
                self.entries[key] = value
            }
        }
    }
    
    func replay(accountManagerImpl: AccountManagerImpl<Types>, updatedKeys: Set<ValueBoxKey>) -> Bool {
        if updatedKeys.isDisjoint(with: self.keys) {
            return false
        }
        self.entries.removeAll()
        for key in self.keys {
            if let value = accountManagerImpl.sharedDataTable.get(key: key) {
                self.entries[key] = value
            }
        }
        return true
    }
}

public final class AccountSharedDataView<Types: AccountManagerTypes> {
    public let entries: [ValueBoxKey: PreferencesEntry]
    
    init(_ view: MutableAccountSharedDataView<Types>) {
        self.entries = view.entries
        view.entries = [:]
    }
}

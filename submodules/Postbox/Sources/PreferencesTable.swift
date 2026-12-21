import Foundation

enum PreferencesOperation {
    case update(ValueBoxKey, PreferencesEntry?)
}

private struct CachedEntry {
    let entry: PreferencesEntry?
}

final class PreferencesTable: Table {
    private var cachedEntries: [ValueBoxKey: CachedEntry] = [:]
    private var agedEntries: [ValueBoxKey: CachedEntry] = [:]
    private var updatedEntryKeys = Set<ValueBoxKey>()
    
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: false)
    }
    
    func enumerateEntries(_ f: (PreferencesEntry) -> Bool) {
        self.valueBox.scan(self.table, values: { _, value in
            return f(PreferencesEntry(data: value.makeData()))
        })
    }
    
    func get(key: ValueBoxKey) -> PreferencesEntry? {
        if let cached = self.cachedEntries[key] {
            return cached.entry
        } else {
            if !self.agedEntries.isEmpty, let aged = self.agedEntries.removeValue(forKey: key) {
                self.cachedEntries[key] = aged
                return aged.entry
            }
            if let value = self.valueBox.get(self.table, key: key) {
                let object = PreferencesEntry(data: value.makeData())
                self.cachedEntries[key] = CachedEntry(entry: object)
                return object
            } else {
                self.cachedEntries[key] = CachedEntry(entry: nil)
                return nil
            }
        }
    }
    
    func getKeysWithPrefix(keyPrefix: ValueBoxKey) -> [ValueBoxKey] {
        var result: [ValueBoxKey] = []
        
        self.valueBox.range(self.table, start: keyPrefix, end: keyPrefix.successor, keys: { key in
            result.append(key)
            return true
        }, limit: 100000)
        
        return result
    }
    
    func set(key: ValueBoxKey, value: PreferencesEntry?, operations: inout [PreferencesOperation]) {
        self.cachedEntries[key] = CachedEntry(entry: value)
        if !self.agedEntries.isEmpty {
            self.agedEntries.removeValue(forKey: key)
        }
        updatedEntryKeys.insert(key)
        operations.append(.update(key, value))
    }

    override var memoryCacheEntryCount: Int {
        return self.cachedEntries.count + self.agedEntries.count
    }

    override func ageMemoryCache() {
        if !self.updatedEntryKeys.isEmpty {
            return
        }
        self.agedEntries = self.cachedEntries
        self.cachedEntries = [:]
    }
    
    override func clearMemoryCache() {
        self.agedEntries.removeAll()
        if self.updatedEntryKeys.isEmpty {
            self.cachedEntries.removeAll()
        } else {
            let updatedEntryKeys = self.updatedEntryKeys
            self.cachedEntries = self.cachedEntries.filter { updatedEntryKeys.contains($0.key) }
        }
    }
    
    override func beforeCommit() {
        if !self.updatedEntryKeys.isEmpty {
            for key in self.updatedEntryKeys {
                guard let cached = self.cachedEntries[key] else {
                    continue
                }
                if let value = cached.entry {
                    self.valueBox.set(self.table, key: key, value: ReadBuffer(data: value.data))
                } else {
                    self.valueBox.remove(self.table, key: key, secure: false)
                }
            }
            
            self.updatedEntryKeys.removeAll()
        }
    }
}

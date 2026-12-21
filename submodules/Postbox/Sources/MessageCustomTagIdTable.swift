import Foundation

final class MessageCustomTagIdTable: Table {
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }
    
    private let metadataTable: MessageHistoryMetadataTable
    
    private var cachedIds: [MemoryBuffer: Int32] = [:]
    private var cachedTags: [Int32: MemoryBuffer] = [:]
    
    init(valueBox: ValueBox, table: ValueBoxTable, useCaches: Bool, metadataTable: MessageHistoryMetadataTable) {
        self.metadataTable = metadataTable
        super.init(valueBox: valueBox, table: table, useCaches: useCaches)
    }
    
    func get(tag: MemoryBuffer) -> Int32 {
        if let value = self.cachedIds[tag] {
            return value
        } else if let value = self.valueBox.get(self.table, key: ValueBoxKey(tag)) {
            assert(value.length == 4)
            var result: Int32 = 0
            value.read(&result, offset: 0, length: 4)
            self.cachedIds[tag] = result
            return result
        } else {
            let id = self.metadataTable.getNextCustomTagIdAndIncrement()
            
            if self.useCaches {
                self.cachedIds[tag] = id
            }
            
            var storeId: Int32 = id
            self.valueBox.set(self.table, key: ValueBoxKey(tag), value: MemoryBuffer(memory: &storeId, capacity: 4, length: 4, freeWhenDone: false))
            
            return id
        }
    }
    
    /// The id of `tag`, nil when none was given out yet (unlike `get(tag:)`, which gives one out).
    func existingId(tag: MemoryBuffer) -> Int32? {
        if let value = self.cachedIds[tag] {
            return value
        } else if let value = self.valueBox.get(self.table, key: ValueBoxKey(tag)) {
            assert(value.length == 4)
            var result: Int32 = 0
            value.read(&result, offset: 0, length: 4)
            return result
        } else {
            return nil
        }
    }

    /// The tag whose id is `id`, nil for an id never given out: a scan of the table (an account has few custom tags), for
    /// the hole writes that know a space by its id alone (the metadata of initialized custom spaces).
    func tag(id: Int32) -> MemoryBuffer? {
        if let value = self.cachedTags[id] {
            return value
        }
        var result: MemoryBuffer?
        self.valueBox.scan(self.table, values: { key, value in
            var stored: Int32 = 0
            value.read(&stored, offset: 0, length: 4)
            if stored == id {
                result = key.toMemoryBuffer()
                return false
            }
            return true
        })
        if let result, self.useCaches {
            self.cachedTags[id] = result
        }
        return result
    }

    override func clearMemoryCache() {
        self.cachedIds.removeAll()
        self.cachedTags.removeAll()
    }
    
    override func beforeCommit() {
    }
}

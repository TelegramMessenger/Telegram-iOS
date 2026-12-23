import Foundation

final class CachedPeerDataTable: Table {
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .int64, compactValuesOnCreation: false)
    }
    
    private let sharedEncoder = PostboxEncoder()
    private let sharedKey = ValueBoxKey(length: 8)
    
    private let cachedDatas = GenerationalCache<PeerId, CachedPeerData>()
    private var missingDatas = Set<PeerId>()
    private var updatedPeers: [PeerId: (CachedPeerData?, CachedPeerData)] = [:]
    
    override init(valueBox: ValueBox, table: ValueBoxTable, useCaches: Bool) {
        super.init(valueBox: valueBox, table: table, useCaches: useCaches)
    }
    
    private func key(_ id: PeerId) -> ValueBoxKey {
        self.sharedKey.setInt64(0, value: id.toInt64())
        return self.sharedKey
    }
    
    func set(id: PeerId, data: CachedPeerData) {
        var previousValue: CachedPeerData?
        if let currentUpdate = self.updatedPeers[id] {
            previousValue = currentUpdate.0
        } else {
            previousValue = self.get(id)
        }
        
        self.cachedDatas[id] = data
        self.missingDatas.remove(id)
        self.updatedPeers[id] = (previousValue, data)
    }
    
    func remove(id: PeerId) {
        self.cachedDatas[id] = nil
        self.updatedPeers.removeValue(forKey: id)
        self.valueBox.remove(self.table, key: self.key(id), secure: false)
    }
    
    func get(_ id: PeerId) -> CachedPeerData? {
        if let status = self.cachedDatas[id] {
            return status
        }
        if self.missingDatas.contains(id) {
            return nil
        }
        if let value = self.valueBox.get(self.table, key: self.key(id)) {
            if let data = PostboxDecoder(buffer: value).decodeRootObject() as? CachedPeerData {
                self.cachedDatas[id] = data
                return data
            }
        }
        self.missingDatas.insert(id)
        return nil
    }
    
    override var memoryCacheEntryCount: Int {
        return self.cachedDatas.count
    }

    override var memoryCacheEntryLimit: Int {
        return 1024
    }

    override func ageMemoryCache() {
        self.cachedDatas.age()
        self.missingDatas.removeAll()
    }

    override func clearMemoryCache() {
        self.cachedDatas.removeAll()
        self.missingDatas.removeAll()
        self.updatedPeers.removeAll()
    }
    
    func transactionUpdatedPeers() -> [PeerId: (CachedPeerData?, CachedPeerData)] {
        return self.updatedPeers
    }
    
    override func beforeCommit() {
        for peerId in self.updatedPeers.keys {
            if let data = self.cachedDatas[peerId] {
                self.sharedEncoder.reset()
                self.sharedEncoder.encodeRootObject(data)
                
                self.valueBox.set(self.table, key: self.key(peerId), value: self.sharedEncoder.readBufferNoCopy())
            }
        }
        
        self.updatedPeers.removeAll()
        if !self.useCaches {
            self.cachedDatas.removeAll()
            self.missingDatas.removeAll()
        }
    }
}

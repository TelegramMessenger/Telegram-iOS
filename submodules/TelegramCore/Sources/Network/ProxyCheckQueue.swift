/// Decides which proxies are checked now and which wait, so that a long proxy list does not open a connection to every
/// server at once.
///
/// Every key is checked once, in list order, with at most `limit` checks running. A key that leaves the list gives its
/// place up at once; if it comes back it is checked anew, and the result of its earlier check is ignored.
struct ProxyCheckQueue<Key: Hashable> {
    struct Check: Equatable {
        let key: Key
        fileprivate let id: Int
    }
    
    private let limit: Int
    private var pending: [Key] = []
    private var running: [Key: Int] = [:]
    private var finished = Set<Key>()
    private var nextId = 0
    
    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }
    
    /// Replaces the list. Returns the checks to start and the keys that are no longer in the list.
    mutating func update(keys: [Key]) -> (started: [Check], removed: Set<Key>) {
        var validKeys = Set<Key>()
        var updatedPending: [Key] = []
        for key in keys {
            if validKeys.insert(key).inserted && self.running[key] == nil && !self.finished.contains(key) {
                updatedPending.append(key)
            }
        }
        
        let removed = Set(self.pending).union(self.running.keys).union(self.finished).subtracting(validKeys)
        for key in removed {
            self.running.removeValue(forKey: key)
        }
        self.finished.subtract(removed)
        self.pending = updatedPending
        
        return (self.startPending(), removed)
    }
    
    /// Returns the checks to start in place of the finished one, or nil if `check` is no longer the running check of its
    /// key, in which case its result must be ignored.
    mutating func finish(_ check: Check) -> [Check]? {
        guard self.running[check.key] == check.id else {
            return nil
        }
        self.running.removeValue(forKey: check.key)
        self.finished.insert(check.key)
        return self.startPending()
    }
    
    private mutating func startPending() -> [Check] {
        let count = min(self.pending.count, self.limit - self.running.count)
        guard count > 0 else {
            return []
        }
        var started: [Check] = []
        for key in self.pending.prefix(count) {
            let check = Check(key: key, id: self.nextId)
            self.nextId += 1
            self.running[key] = check.id
            started.append(check)
        }
        self.pending.removeFirst(count)
        return started
    }
}

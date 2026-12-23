import Foundation

struct MemoryCacheTrim {
    let interval: Double
    private var lastCheck: Double?

    init(interval: Double) {
        self.interval = interval
    }

    @discardableResult
    mutating func run(tables: [Table], timestamp: Double) -> [Table] {
        if let lastCheck = self.lastCheck, timestamp - lastCheck < self.interval {
            return []
        }
        self.lastCheck = timestamp
        var cleared: [Table] = []
        for table in tables {
            table.ageMemoryCache()
            if table.memoryCacheEntryCount > table.memoryCacheEntryLimit {
                table.clearMemoryCache()
                cleared.append(table)
            }
        }
        return cleared
    }
}

import Foundation

final class GenerationalCache<Key: Hashable, Value> {
    private var young: [Key: Value] = [:]
    private var old: [Key: Value] = [:]

    init() {
    }

    var count: Int {
        return self.young.count + self.old.count
    }

    var isEmpty: Bool {
        return self.young.isEmpty && self.old.isEmpty
    }

    subscript(key: Key) -> Value? {
        get {
            if let value = self.young[key] {
                return value
            }
            if let value = self.old.removeValue(forKey: key) {
                self.young[key] = value
                return value
            }
            return nil
        }
        set {
            if !self.old.isEmpty {
                self.old.removeValue(forKey: key)
            }
            self.young[key] = newValue
        }
    }

    func removeAll() {
        self.young.removeAll()
        self.old.removeAll()
    }

    func age() {
        self.old = self.young
        self.young = [:]
    }
}

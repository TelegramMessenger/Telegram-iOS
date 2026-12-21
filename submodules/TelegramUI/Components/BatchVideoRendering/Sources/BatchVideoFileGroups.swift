import Foundation

/// Which targets share one decode: every target id belongs to the group of its key (a file's id),
/// and a group exists while it has at least one target.
public struct BatchVideoFileGroups<Key: Hashable> {
    private var keysByTarget: [Int: Key] = [:]
    private var targetsByKey: [Key: [Int]] = [:]

    public init() {
    }

    /// Adds `targetId` to the group of `key`; returns true when that group is new.
    /// A target already in a group is moved to the new one.
    public mutating func add(targetId: Int, key: Key) -> Bool {
        if self.keysByTarget[targetId] != nil {
            let _ = self.remove(targetId: targetId)
        }
        self.keysByTarget[targetId] = key
        if var targets = self.targetsByKey[key] {
            targets.append(targetId)
            self.targetsByKey[key] = targets
            return false
        } else {
            self.targetsByKey[key] = [targetId]
            return true
        }
    }

    /// Removes `targetId`; returns its key when its group became empty (and so no longer exists).
    public mutating func remove(targetId: Int) -> Key? {
        guard let key = self.keysByTarget.removeValue(forKey: targetId) else {
            return nil
        }
        guard var targets = self.targetsByKey[key] else {
            return key
        }
        targets.removeAll(where: { $0 == targetId })
        if targets.isEmpty {
            self.targetsByKey.removeValue(forKey: key)
            return key
        } else {
            self.targetsByKey[key] = targets
            return nil
        }
    }

    public func key(of targetId: Int) -> Key? {
        return self.keysByTarget[targetId]
    }

    /// The group's targets in the order they joined; empty when there is no such group.
    public func targets(of key: Key) -> [Int] {
        return self.targetsByKey[key] ?? []
    }
}

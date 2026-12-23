import Foundation

/// The stats of a set of counter keys (`MessageCountersIndex`); a key without stats is absent.
final class MutableMessageCounterStatsView: MutablePostboxView {
    private let keys: Set<MessageCounterKey>
    fileprivate var stats: [MessageCounterKey: MessageCounterStats] = [:]

    init(postbox: PostboxImpl, keys: Set<MessageCounterKey>) {
        self.keys = keys
        for key in keys {
            if let stats = postbox.messageCountersIndex.stats(key) {
                self.stats[key] = stats
            }
        }
    }

    func replay(postbox: PostboxImpl, transaction: PostboxTransaction) -> Bool {
        var hasChanges = false
        for (key, stats) in transaction.currentUpdatedMessageCounterStats where self.keys.contains(key) {
            if self.stats[key] != stats {
                self.stats[key] = stats
                hasChanges = true
            }
        }
        return hasChanges
    }

    func refreshDueToExternalTransaction(postbox: PostboxImpl) -> Bool {
        var stats: [MessageCounterKey: MessageCounterStats] = [:]
        for key in self.keys {
            if let value = postbox.messageCountersIndex.stats(key) {
                stats[key] = value
            }
        }
        if stats != self.stats {
            self.stats = stats
            return true
        }
        return false
    }

    func immutableView() -> PostboxView {
        return MessageCounterStatsView(self)
    }
}

public final class MessageCounterStatsView: PostboxView {
    public let stats: [MessageCounterKey: MessageCounterStats]

    init(_ view: MutableMessageCounterStatsView) {
        self.stats = view.stats
    }
}

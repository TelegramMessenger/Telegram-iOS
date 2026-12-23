import Foundation
import WidgetCoreValues

/// Where a core's storage commits go at the end of each task, in commit order. In the app (the default): posted to main
/// (async) for `callback`, which `onStorageCommit` sets; the sink outlives the instance until the core's last task ends,
/// so a destroyed widget's last commits still arrive. Collecting (the runtime extension): kept for the task's reply.
public final class MessageWidgetStorageCommitSink {
    /// Main thread only.
    public var callback: ((MessageWidgetStorageCommit) -> Void)?
    private let collects: Bool
    private let lock = NSLock()
    private var collected: [MessageWidgetStorageCommit] = []

    public init() {
        self.collects = false
    }

    /// `collecting`: the commits wait for `takeCollected()` instead of going to main.
    public init(collecting: Bool) {
        self.collects = collecting
    }

    /// A task's commits, from the task's thread.
    public func post(_ commits: [MessageWidgetStorageCommit]) {
        if self.collects {
            self.lock.lock()
            self.collected.append(contentsOf: commits)
            self.lock.unlock()
            return
        }
        DispatchQueue.main.async {
            for commit in commits {
                self.callback?(commit)
            }
        }
    }

    /// The commits collected since the last call.
    public func takeCollected() -> [MessageWidgetStorageCommit] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        let commits = self.collected
        self.collected.removeAll()
        return commits
    }
}

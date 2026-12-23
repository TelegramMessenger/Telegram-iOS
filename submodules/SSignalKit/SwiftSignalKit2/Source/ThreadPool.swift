import Foundation

public final class ThreadPoolTaskState {
    public let cancelled = Atomic<Bool>(value: false)
}

public final class ThreadPoolTask {
    private let state = ThreadPoolTaskState()
    private let action: (ThreadPoolTaskState) -> ()
    
    public init(_ action: @escaping(ThreadPoolTaskState) -> ()) {
        self.action = action
    }
    
    public func execute() {
        if !state.cancelled.with({ $0 })  {
            self.action(self.state)
        }
    }
    
    public func cancel() {
        let _ = self.state.cancelled.swap(true)
    }
}

public final class ThreadPoolQueue : Equatable {
    private weak var threadPool: ThreadPool?
    private var tasks: [ThreadPoolTask] = []
    
    public init(threadPool: ThreadPool) {
        self.threadPool = threadPool
    }
    
    public func addTask(_ task: ThreadPoolTask) {
        if let threadPool = self.threadPool {
            threadPool.workOnQueue(self, action: {
                self.tasks.append(task)
            })
        }
    }
    
    fileprivate func popFirstTask() -> ThreadPoolTask? {
        if self.tasks.count != 0 {
            let task = self.tasks[0];
            self.tasks.remove(at: 0)
            return task
        } else {
            return nil
        }
    }
    
    fileprivate func hasTasks() -> Bool {
        return self.tasks.count != 0
    }
}

public func ==(lhs: ThreadPoolQueue, rhs: ThreadPoolQueue) -> Bool {
    return lhs === rhs
}

private let threadPoolCurrentKey: pthread_key_t = {
    var key = pthread_key_t()
    pthread_key_create(&key, nil)
    return key
}()

@objc public final class ThreadPool: NSObject {
    private let threadCount: Int
    private let threadPriority: Double
    private let idleTimeout: Double
    private var queues: [ThreadPoolQueue] = []
    private var takenQueues: [ThreadPoolQueue] = []
    private var mutex: pthread_mutex_t
    private var condition: pthread_cond_t
    private var liveThreads: Int = 0
    private var startingThreads: Int = 0
    private var waitingThreads: Int = 0
    private var signaledThreads: Int = 0
    
    @objc class func threadEntryPoint(_ threadPool: ThreadPool) {
        threadPool.threadMain()
    }
    
    public convenience init(threadCount: Int, threadPriority: Double) {
        self.init(threadCount: threadCount, threadPriority: threadPriority, idleTimeout: 10.0)
    }
    
    init(threadCount: Int, threadPriority: Double, idleTimeout: Double) {
        assert(threadCount > 0, "threadCount < 0")
        
        self.threadCount = threadCount
        self.threadPriority = threadPriority
        self.idleTimeout = idleTimeout
        self.mutex = pthread_mutex_t()
        self.condition = pthread_cond_t()
        pthread_mutex_init(&self.mutex, nil)
        pthread_cond_init(&self.condition, nil)
        
        super.init()
    }
    
    deinit {
        pthread_mutex_destroy(&self.mutex)
        pthread_cond_destroy(&self.condition)
    }
    
    private func threadMain() {
        pthread_setspecific(threadPoolCurrentKey, Unmanaged.passUnretained(self).toOpaque())
        
        let seconds = self.idleTimeout.rounded(.down)
        var idleTimeout = timespec(tv_sec: Int(seconds), tv_nsec: Int((self.idleTimeout - seconds) * 1_000_000_000.0))
        var queue: ThreadPoolQueue?
        
        pthread_mutex_lock(&self.mutex)
        self.startingThreads -= 1
        
        while true {
            if let current = queue {
                queue = nil
                if let index = self.takenQueues.firstIndex(of: current) {
                    self.takenQueues.remove(at: index)
                }
                if current.hasTasks() {
                    self.queues.append(current)
                }
            }
            
            var timedOut = false
            while self.queues.isEmpty && !timedOut {
                self.waitingThreads += 1
                let result = pthread_cond_timedwait_relative_np(&self.condition, &self.mutex, &idleTimeout)
                self.waitingThreads -= 1
                if self.signaledThreads > 0 {
                    self.signaledThreads -= 1
                }
                timedOut = result == ETIMEDOUT
            }
            
            if self.queues.isEmpty {
                self.liveThreads -= 1
                break
            }
            
            let next = self.queues.removeFirst()
            var task = next.popFirstTask()
            self.takenQueues.append(next)
            queue = next
            
            let spawnCount = self.scheduleLocked()
            pthread_mutex_unlock(&self.mutex)
            
            self.spawnThreads(spawnCount)
            
            if let current = task {
                task = nil
                autoreleasepool {
                    current.execute()
                }
            }
            
            pthread_mutex_lock(&self.mutex)
        }
        
        pthread_mutex_unlock(&self.mutex)
        pthread_setspecific(threadPoolCurrentKey, nil)
    }
    
    private func scheduleLocked() -> Int {
        var unclaimed = self.queues.count - self.signaledThreads - self.startingThreads
        var spawnCount = 0
        while unclaimed > 0 {
            if self.waitingThreads > self.signaledThreads {
                self.signaledThreads += 1
                pthread_cond_signal(&self.condition)
            } else if self.liveThreads < self.threadCount {
                self.liveThreads += 1
                self.startingThreads += 1
                spawnCount += 1
            } else {
                break
            }
            unclaimed -= 1
        }
        return spawnCount
    }
    
    private func spawnThreads(_ count: Int) {
        for _ in 0 ..< count {
            let thread = Thread(target: ThreadPool.self, selector: #selector(ThreadPool.threadEntryPoint(_:)), object: self)
            thread.threadPriority = self.threadPriority
            thread.start()
        }
    }
    
    var liveThreadCount: Int {
        pthread_mutex_lock(&self.mutex)
        let count = self.liveThreads
        pthread_mutex_unlock(&self.mutex)
        return count
    }
    
    public func addTask(_ task: ThreadPoolTask) {
        let tempQueue = self.nextQueue()
        tempQueue.addTask(task)
    }
    
    fileprivate func workOnQueue(_ queue: ThreadPoolQueue, action: () -> ()) {
        pthread_mutex_lock(&self.mutex)
        action()
        var spawnCount = 0
        if !self.queues.contains(queue) && !self.takenQueues.contains(queue) {
            self.queues.append(queue)
            spawnCount = self.scheduleLocked()
        }
        pthread_mutex_unlock(&self.mutex)
        self.spawnThreads(spawnCount)
    }
    
    public func nextQueue() -> ThreadPoolQueue {
        return ThreadPoolQueue(threadPool: self)
    }
    
    public func isCurrentThreadInPool() -> Bool {
        return pthread_getspecific(threadPoolCurrentKey) == Unmanaged.passUnretained(self).toOpaque()
    }
}

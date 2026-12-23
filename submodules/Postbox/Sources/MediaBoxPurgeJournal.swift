import Foundation

final class MediaBoxPurgeJournal {
    private struct Entry: Hashable {
        let name: String
        let process: Int32
        let started: Int64
        let instance: String
    }

    private static let liveInstancesLock = NSLock()
    private static var liveInstances = Set<String>()

    private let directory: String
    private let path: String
    private let lockPath: String
    private let process = getpid()
    private let started: Int64
    private let instance = UUID().uuidString
    private let lock = NSLock()

    init(directory: String) {
        self.directory = directory
        self.path = directory + "/pending"
        self.lockPath = directory + "/pending.lock"
        self.started = MediaBoxPurgeJournal.startTime(of: getpid()) ?? 0
        MediaBoxPurgeJournal.liveInstancesLock.lock()
        MediaBoxPurgeJournal.liveInstances.insert(self.instance)
        MediaBoxPurgeJournal.liveInstancesLock.unlock()
    }

    deinit {
        MediaBoxPurgeJournal.liveInstancesLock.lock()
        MediaBoxPurgeJournal.liveInstances.remove(self.instance)
        MediaBoxPurgeJournal.liveInstancesLock.unlock()
    }

    static func startTime(of process: pid_t) -> Int64? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, process]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        let start = info.kp_proc.p_starttime
        return Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec)
    }

    func abandoned() -> Set<String> {
        if !FileManager.default.fileExists(atPath: self.path) {
            return []
        }
        var names = Set<String>()
        self.update { entries in
            for entry in entries where self.isAbandoned(entry) {
                names.insert(entry.name)
            }
        }
        return names
    }

    func add(_ names: Set<String>) {
        if names.isEmpty {
            return
        }
        self.update { entries in
            for name in names {
                entries.insert(Entry(name: name, process: self.process, started: self.started, instance: self.instance))
            }
        }
    }

    func remove(_ names: Set<String>, includingAbandoned: Bool, where shouldRemove: (String) -> Bool) {
        if names.isEmpty {
            return
        }
        self.update { entries in
            let removable = names.filter(shouldRemove)
            entries = entries.filter { entry in
                guard removable.contains(entry.name) else { return true }
                return !(entry.instance == self.instance || (includingAbandoned && self.isAbandoned(entry)))
            }
        }
    }

    private func isAbandoned(_ entry: Entry) -> Bool {
        if entry.process <= 0 || entry.started == 0 {
            return true
        }
        guard let started = MediaBoxPurgeJournal.startTime(of: entry.process), started == entry.started else {
            return true
        }
        if entry.process != self.process {
            return false
        }
        MediaBoxPurgeJournal.liveInstancesLock.lock()
        defer { MediaBoxPurgeJournal.liveInstancesLock.unlock() }
        return !MediaBoxPurgeJournal.liveInstances.contains(entry.instance)
    }

    private func update(_ f: (inout Set<Entry>) -> Void) {
        self.lock.lock()
        defer { self.lock.unlock() }
        let _ = try? FileManager.default.createDirectory(atPath: self.directory, withIntermediateDirectories: true, attributes: nil)
        let descriptor = open(self.lockPath, O_CREAT | O_RDWR, 0o600)
        if descriptor >= 0 {
            flock(descriptor, LOCK_EX)
        }
        defer {
            if descriptor >= 0 {
                flock(descriptor, LOCK_UN)
                close(descriptor)
            }
        }
        let (stored, damaged) = self.read()
        var entries = stored
        f(&entries)
        if entries != stored || damaged {
            self.write(entries)
        }
    }

    private func read() -> (Set<Entry>, Bool) {
        guard let data = FileManager.default.contents(atPath: self.path) else {
            return ([], false)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            postboxLog("MediaBoxPurgeJournal: discarding unreadable journal \(self.path)")
            return ([], true)
        }
        var entries = Set<Entry>()
        var damaged = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let fields = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [Any], let name = fields.first as? String else {
                damaged = true
                continue
            }
            if fields.count == 1 {
                entries.insert(Entry(name: name, process: 0, started: 0, instance: ""))
            } else if fields.count == 3, let process = fields[1] as? NSNumber, let instance = fields[2] as? String {
                entries.insert(Entry(name: name, process: process.int32Value, started: 0, instance: instance))
            } else if fields.count == 4, let process = fields[1] as? NSNumber, let started = fields[2] as? NSNumber, let instance = fields[3] as? String {
                entries.insert(Entry(name: name, process: process.int32Value, started: started.int64Value, instance: instance))
            } else {
                damaged = true
            }
        }
        if damaged {
            postboxLog("MediaBoxPurgeJournal: dropped unreadable entries from \(self.path), kept \(entries.count)")
        }
        return (entries, damaged)
    }

    private func write(_ entries: Set<Entry>) {
        if entries.isEmpty {
            unlink(self.path)
            return
        }
        var data = Data()
        for entry in entries.sorted(by: { ($0.name, $0.instance) < ($1.name, $1.instance) }) {
            let fields: [Any] = [entry.name, NSNumber(value: entry.process), NSNumber(value: entry.started), entry.instance]
            if let line = try? JSONSerialization.data(withJSONObject: fields) {
                data.append(line)
                data.append(0x0a)
            }
        }
        try? data.write(to: URL(fileURLWithPath: self.path), options: [.atomic])
    }
}

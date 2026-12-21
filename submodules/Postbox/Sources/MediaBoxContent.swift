import Foundation

final class MediaBoxEncryptionRegistry {
    private final class Entry {
        let prefixes: [String]
        weak var encryption: MediaBoxEncryption?

        init(prefixes: [String], encryption: MediaBoxEncryption) {
            self.prefixes = prefixes
            self.encryption = encryption
        }
    }

    private static let lock = NSLock()
    private static var entries: [Entry] = []

    private static func normalizedPrefix(_ path: String) -> String {
        if path.hasSuffix("/") {
            return path
        }
        return path + "/"
    }

    static func register(basePath: String, encryption: MediaBoxEncryption) {
        var prefixes = [normalizedPrefix(basePath)]
        let resolved = (basePath as NSString).resolvingSymlinksInPath
        if resolved != basePath {
            prefixes.append(normalizedPrefix(resolved))
        }
        let entry = Entry(prefixes: prefixes, encryption: encryption)
        lock.lock()
        entries.removeAll(where: { $0.encryption == nil })
        entries.append(entry)
        lock.unlock()
    }

    static func encryption(forPath path: String) -> MediaBoxEncryption? {
        lock.lock()
        defer {
            lock.unlock()
        }
        var best: (length: Int, encryption: MediaBoxEncryption)?
        for entry in entries.reversed() {
            guard let encryption = entry.encryption else {
                continue
            }
            for prefix in entry.prefixes where path.hasPrefix(prefix) {
                if best == nil || prefix.count > best!.length {
                    best = (prefix.count, encryption)
                }
            }
        }
        return best?.encryption
    }
}

public enum MediaBoxContent {
    private static let keylessEncryption: MediaBoxEncryption = {
        let encryption = MediaBoxEncryption()
        encryption.keyProvider = {
            return nil
        }
        return encryption
    }()

    static func encryption(forPath path: String) -> MediaBoxEncryption {
        return MediaBoxEncryptionRegistry.encryption(forPath: path) ?? MediaBoxContent.keylessEncryption
    }

    public static func open(path: String) -> MediaBoxFileReader.OpenResult {
        return MediaBoxContent.encryption(forPath: path).openReader(path: path)
    }

    public static func reader(path: String) -> MediaBoxFileReader? {
        if case let .reader(reader) = MediaBoxContent.open(path: path) {
            return reader
        }
        return nil
    }

    public static func read(path: String) -> Data? {
        return MediaBoxContent.reader(path: path)?.readAll()
    }

    public static func read(path: String, offset: Int64, count: Int64) -> Data? {
        guard let reader = MediaBoxContent.reader(path: path) else {
            return nil
        }
        return MediaBoxContent.read(reader, offset: offset, count: count)
    }

    static func read(_ reader: MediaBoxFileReader, offset: Int64, count: Int64) -> Data? {
        let lowerBound = min(max(0, offset), reader.contentSize)
        let upperBound = min(max(lowerBound, offset + max(0, count)), reader.contentSize)
        if lowerBound == 0 && upperBound == reader.contentSize {
            return reader.readAll()
        }
        if upperBound - lowerBound > Int64(Int.max) {
            return nil
        }
        let length = Int(upperBound - lowerBound)
        var result = Data(count: length)
        if length == 0 {
            return result
        }
        let readCount = result.withUnsafeMutableBytes { bytes -> Int in
            return reader.read(bytes.baseAddress!, count: length, at: lowerBound)
        }
        if readCount != length {
            return nil
        }
        return result
    }

    public static func isEncrypted(path: String) -> Bool {
        return MediaBoxContent.reader(path: path)?.isEncrypted ?? false
    }

    public static func isProtected(path: String) -> Bool {
        let encryption = MediaBoxContent.encryption(forPath: path)
        guard encryption.isConfigured, let format = encryption.format(path: path) else {
            return false
        }
        switch format {
        case .plain:
            return false
        case .encrypted, .noKey, .unverifiable:
            return true
        }
    }

    public static func contentSize(path: String) -> Int64? {
        return MediaBoxContent.reader(path: path)?.contentSize
    }

    @discardableResult
    public static func export(path: String, to destinationPath: String) -> Bool {
        guard let reader = MediaBoxContent.reader(path: path) else {
            return false
        }
        return MediaBoxContent.write(reader, to: destinationPath)
    }

    static func write(_ reader: MediaBoxFileReader, to destinationPath: String) -> Bool {
        let directory = (destinationPath as NSString).deletingLastPathComponent
        let temporaryPath = (directory as NSString).appendingPathComponent(".\(UUID().uuidString).tgexport")
        let destination = Darwin.open(temporaryPath, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        if destination < 0 {
            return false
        }
        var success = true
        let chunkSize = 1024 * 1024
        let buffer = malloc(chunkSize)!
        var offset: Int64 = 0
        while offset < reader.contentSize {
            let count = min(chunkSize, Int(reader.contentSize - offset))
            let readCount = reader.read(buffer, count: count, at: offset)
            if readCount != count || !mediaBoxWriteFully(destination, buffer, count) {
                success = false
                break
            }
            offset += Int64(count)
        }
        free(buffer)
        if close(destination) != 0 {
            success = false
        }
        if success {
            unlink(destinationPath)
            if rename(temporaryPath, destinationPath) != 0 {
                success = false
            }
        }
        if !success {
            unlink(temporaryPath)
        }
        return success
    }

    @discardableResult
    public static func write(_ data: Data, to path: String) -> Bool {
        let encryption = MediaBoxContent.encryption(forPath: path)
        if let cipher = encryption.writeCipher() {
            return encryption.writeEncrypted(data: data, to: path, cipher: cipher, atomic: true)
        }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public static func encryptPlainFiles(inDirectory directory: String) -> Int {
        let encryption = MediaBoxContent.encryption(forPath: directory + "/")
        guard let cipher = encryption.writeCipher(), let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return 0
        }
        var encrypted = 0
        for name in names where !name.hasPrefix(".") && !MediaBoxEncryption.isScratchFileName(name) {
            let path = directory + "/" + name
            var value = stat()
            guard lstat(path, &value) == 0, (value.st_mode & S_IFMT) == S_IFREG, let format = encryption.format(path: path), case .plain = format else {
                continue
            }
            if encryption.encryptFile(from: path, to: path, cipher: cipher) {
                encrypted += 1
            }
        }
        return encrypted
    }

    @discardableResult
    public static func removeUnreadableFiles(inDirectory directory: String) -> Int {
        let encryption = MediaBoxContent.encryption(forPath: directory + "/")
        guard encryption.isConfigured, let cipher = encryption.cipher() else {
            return 0
        }
        let environment = MediaBox.migrationEnvironment
        let started = environment.clock()
        let scanStarted = Int(started.wall / 1_000_000_000)
        let markerPath = directory + "/" + MediaBoxEncryption.unreadableScanMarkerName
        guard let handle = opendir(directory) else {
            return 0
        }
        defer {
            closedir(handle)
        }
        let usesWatermark = environment.isLocalVolume(directory) && environment.renameUpdatesChangeTime(directory)
        var changedSince: Int?
        if usesWatermark {
            if !environment.ignoresUnreadableScanWatermark(), let data = FileManager.default.contents(atPath: markerPath), let value = cipher.unreadableScanWatermark(marker: data), value <= Int64(scanStarted) {
                changedSince = Int(value)
            }
        } else {
            unlink(markerPath)
        }
        let descriptor = dirfd(handle)
        var watermark = scanStarted - environment.watermarkSlack
        var complete = true
        var removed = 0
        while true {
            errno = 0
            guard let entry = environment.readDirectoryEntry(handle) else {
                if errno != 0 {
                    complete = false
                }
                break
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                return pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name.hasPrefix(".") {
                continue
            }
            var info = stat()
            if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                if errno != ENOENT {
                    complete = false
                }
                continue
            }
            if (info.st_mode & S_IFMT) != S_IFREG {
                continue
            }
            let changed = Int(info.st_ctimespec.tv_sec)
            if let changedSince = changedSince, changed < changedSince {
                continue
            }
            let file = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            if file < 0 {
                if errno != ENOENT {
                    watermark = min(watermark, changed)
                }
                continue
            }
            let format = encryption.format(fd: file)
            if case .plain = format, info.st_size >= Int64(MediaBoxFileCipher.magic.count) {
                var signature = [UInt8](repeating: 0, count: MediaBoxFileCipher.magic.count)
                let count = signature.withUnsafeMutableBytes { bytes -> Int in
                    return environment.readSignature(file, bytes.baseAddress!, bytes.count)
                }
                if count < signature.count {
                    watermark = min(watermark, changed)
                }
            }
            close(file)
            guard case .unverifiable = format else {
                continue
            }
            if unlinkat(descriptor, name, 0) == 0 {
                removed += 1
            } else if errno != ENOENT {
                watermark = min(watermark, changed)
            }
        }
        let finished = environment.clock()
        let drift = (finished.wall - started.wall) - (finished.monotonic - started.monotonic)
        if usesWatermark && complete && abs(drift) <= environment.maxClockDrift && encryption.cipher() === cipher {
            MediaBox.writeMarker(cipher.unreadableScanMarker(watermark: Int64(watermark)), to: markerPath)
        }
        return removed
    }

    public static func copyItem(atPath sourcePath: String, toPath destinationPath: String) throws {
        var destinationInfo = stat()
        if lstat(destinationPath, &destinationInfo) == 0 {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destinationPath])
        }
        var sourceInfo = stat()
        if stat(sourcePath, &sourceInfo) == 0, (sourceInfo.st_mode & S_IFMT) == S_IFDIR {
            try FileManager.default.copyItem(atPath: sourcePath, toPath: destinationPath)
            return
        }
        guard let reader = MediaBoxContent.reader(path: sourcePath) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: sourcePath])
        }
        if !reader.isEncrypted {
            let code = reader.copyPlainFile(to: destinationPath)
            if code == EEXIST {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destinationPath])
            }
            if code != 0 {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destinationPath, NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
            }
            return
        }
        guard MediaBoxContent.write(reader, to: destinationPath) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destinationPath])
        }
    }

    public static func lease(path: String, fileName: String) -> MediaBoxPlaintextLease? {
        return MediaBoxPlaintextLeaseStore.shared.lease(sourcePath: path, fileName: fileName)
    }

    public static func temporaryCopy(path: String, fileName: String, keepAlive: Double = 60 * 60) -> String? {
        guard let lease = MediaBoxContent.lease(path: path, fileName: fileName) else {
            return nil
        }
        MediaBoxPlaintextLeaseStore.shared.retain(lease, for: keepAlive)
        return lease.path
    }
}

public extension MediaResourceData {
    func reader() -> MediaBoxFileReader? {
        return MediaBoxContent.reader(path: self.storagePath)
    }

    func read() -> Data? {
        guard let reader = self.reader() else {
            return nil
        }
        if self.complete {
            return reader.readAll()
        }
        return MediaBoxContent.read(reader, offset: self.offset, count: self.size)
    }

    var isEncrypted: Bool {
        return MediaBoxContent.isEncrypted(path: self.storagePath)
    }

    func lease(fileName: String) -> MediaBoxPlaintextLease? {
        return MediaBoxContent.lease(path: self.storagePath, fileName: fileName)
    }

    @discardableResult
    func export(to destinationPath: String) -> Bool {
        return MediaBoxContent.export(path: self.storagePath, to: destinationPath)
    }
}

public final class MediaBoxPlaintextLease {
    public let path: String
    public let isDecryptedCopy: Bool
    private let onRelease: () -> Void
    private var released = false
    private let lock = NSLock()

    init(path: String, isDecryptedCopy: Bool, onRelease: @escaping () -> Void) {
        self.path = path
        self.isDecryptedCopy = isDecryptedCopy
        self.onRelease = onRelease
    }

    public var url: URL {
        return URL(fileURLWithPath: self.path)
    }

    public func release() {
        self.lock.lock()
        let shouldRelease = !self.released
        self.released = true
        self.lock.unlock()
        if shouldRelease {
            self.onRelease()
        }
    }

    deinit {
        self.release()
    }
}

public final class MediaBoxPlaintextLeaseStore {
    public static let shared = MediaBoxPlaintextLeaseStore(rootPath: (NSTemporaryDirectory() as NSString).appendingPathComponent("tg-plain"))

    private struct Key: Hashable {
        let device: UInt64
        let inode: UInt64
        let modified: Int64
        let size: Int64
        let fileName: String
    }

    private final class Item {
        let key: Key
        let directory: String
        let path: String
        let isDecryptedCopy: Bool
        var references: Int = 0
        var generation: Int = 0

        init(key: Key, directory: String, path: String, isDecryptedCopy: Bool) {
            self.key = key
            self.directory = directory
            self.path = path
            self.isDecryptedCopy = isDecryptedCopy
        }
    }

    public let rootPath: String
    public var releaseGracePeriod: Double = 30.0
    private let lock = NSLock()
    private var items: [Key: Item] = [:]
    private var purgeEpoch: Int = 0
    private let processDirectoryName: String
    private let releaseQueue = DispatchQueue(label: "org.telegram.Postbox.PlaintextLeases")

    public init(rootPath: String) {
        self.rootPath = rootPath
        let pid = getpid()
        let start = MediaBoxPurgeJournal.startTime(of: pid) ?? 0
        self.processDirectoryName = "\(pid)-\(start)"
    }

    public var processDirectory: String {
        return (self.rootPath as NSString).appendingPathComponent(self.processDirectoryName)
    }

    private func ensureDirectory(_ path: String) -> Bool {
        var value = stat()
        if lstat(path, &value) == 0 {
            if (value.st_mode & S_IFMT) != S_IFDIR || value.st_uid != getuid() {
                return false
            }
            chmod(path, S_IRWXU)
            return true
        }
        if mkdir(path, S_IRWXU) == 0 {
            return true
        }
        return errno == EEXIST
    }

    private static func safeFileName(_ fileName: String) -> String {
        var name = (fileName as NSString).lastPathComponent
        name = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "." || name == ".." {
            name = "file"
        }
        if name.hasPrefix(".") {
            name = "_" + name.dropFirst()
        }
        if name.utf8.count > 200 {
            let ext = (name as NSString).pathExtension
            let base = String((name as NSString).deletingPathExtension.prefix(120))
            name = ext.isEmpty ? base : base + "." + ext
        }
        return name
    }

    public func lease(sourcePath: String, fileName: String) -> MediaBoxPlaintextLease? {
        var value = stat()
        if stat(sourcePath, &value) != 0 || (value.st_mode & S_IFMT) != S_IFREG {
            return nil
        }
        let name = MediaBoxPlaintextLeaseStore.safeFileName(fileName)
        let key = Key(device: UInt64(bitPattern: Int64(value.st_dev)), inode: UInt64(value.st_ino), modified: Int64(value.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(value.st_mtimespec.tv_nsec), size: Int64(value.st_size), fileName: name)

        self.lock.lock()
        if let item = self.items[key], FileManager.default.fileExists(atPath: item.path) {
            item.references += 1
            item.generation += 1
            self.lock.unlock()
            return self.makeLease(item)
        }
        let purgeEpoch = self.purgeEpoch
        self.lock.unlock()

        guard let reader = MediaBoxContent.reader(path: sourcePath) else {
            return nil
        }
        guard self.ensureDirectory(self.rootPath), self.ensureDirectory(self.processDirectory) else {
            return nil
        }
        let directory = (self.processDirectory as NSString).appendingPathComponent(UUID().uuidString)
        guard mkdir(directory, S_IRWXU) == 0 else {
            return nil
        }
        let path = (directory as NSString).appendingPathComponent(name)
        let isDecryptedCopy: Bool
        if reader.isEncrypted {
            guard MediaBoxContent.write(reader, to: path) else {
                let _ = try? FileManager.default.removeItem(atPath: directory)
                return nil
            }
            chmod(path, S_IRUSR | S_IWUSR)
            isDecryptedCopy = true
        } else {
            if reader.copyPlainFile(to: path) != 0 {
                let _ = try? FileManager.default.removeItem(atPath: directory)
                return nil
            }
            chmod(path, S_IRUSR | S_IWUSR)
            isDecryptedCopy = false
        }

        self.lock.lock()
        if self.purgeEpoch != purgeEpoch {
            self.lock.unlock()
            let _ = try? FileManager.default.removeItem(atPath: directory)
            return nil
        }
        let item: Item
        var duplicateDirectory: String?
        if let existing = self.items[key], FileManager.default.fileExists(atPath: existing.path) {
            item = existing
            duplicateDirectory = directory
        } else {
            item = Item(key: key, directory: directory, path: path, isDecryptedCopy: isDecryptedCopy)
            self.items[key] = item
        }
        item.references += 1
        item.generation += 1
        self.lock.unlock()
        if let duplicateDirectory {
            let _ = try? FileManager.default.removeItem(atPath: duplicateDirectory)
        }
        return self.makeLease(item)
    }

    private func makeLease(_ item: Item) -> MediaBoxPlaintextLease {
        return MediaBoxPlaintextLease(path: item.path, isDecryptedCopy: item.isDecryptedCopy, onRelease: { [weak self, weak item] in
            guard let self, let item else {
                return
            }
            self.release(item)
        })
    }

    private func release(_ item: Item) {
        self.lock.lock()
        item.references = max(0, item.references - 1)
        let generation = item.generation
        let isUnused = item.references == 0
        let grace = self.releaseGracePeriod
        self.lock.unlock()
        if !isUnused {
            return
        }
        let remove = { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            guard item.references == 0, item.generation == generation, self.items[item.key] === item else {
                self.lock.unlock()
                return
            }
            self.items.removeValue(forKey: item.key)
            self.lock.unlock()
            let _ = try? FileManager.default.removeItem(atPath: item.directory)
        }
        if grace <= 0 {
            remove()
        } else {
            self.releaseQueue.asyncAfter(deadline: .now() + grace, execute: remove)
        }
    }

    private var retainedLeases: [ObjectIdentifier: MediaBoxPlaintextLease] = [:]

    public func retain(_ lease: MediaBoxPlaintextLease, for duration: Double) {
        let id = ObjectIdentifier(lease)
        self.lock.lock()
        self.retainedLeases[id] = lease
        self.lock.unlock()
        self.releaseQueue.asyncAfter(deadline: .now() + max(0, duration)) { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            let lease = self.retainedLeases.removeValue(forKey: id)
            self.lock.unlock()
            lease?.release()
        }
    }

    public var activeLeasePaths: [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.items.values.map { $0.path }
    }

    public func purgeAll() {
        self.lock.lock()
        self.purgeEpoch += 1
        let directories = self.items.values.map { $0.directory }
        self.items.removeAll()
        let retained = Array(self.retainedLeases.values)
        self.retainedLeases.removeAll()
        self.lock.unlock()
        for lease in retained {
            lease.release()
        }
        for directory in directories {
            let _ = try? FileManager.default.removeItem(atPath: directory)
        }
        let _ = try? FileManager.default.removeItem(atPath: self.processDirectory)
    }

    public func purge(sourcePaths: [String]) {
        var keys = Set<Key>()
        for path in sourcePaths {
            var value = stat()
            if stat(path, &value) == 0 {
                let device = UInt64(bitPattern: Int64(value.st_dev))
                let inode = UInt64(value.st_ino)
                self.lock.lock()
                for key in self.items.keys where key.device == device && key.inode == inode {
                    keys.insert(key)
                }
                self.lock.unlock()
            }
        }
        if keys.isEmpty {
            return
        }
        self.lock.lock()
        var directories: [String] = []
        for key in keys {
            if let item = self.items.removeValue(forKey: key) {
                directories.append(item.directory)
            }
        }
        self.lock.unlock()
        for directory in directories {
            let _ = try? FileManager.default.removeItem(atPath: directory)
        }
    }

    @discardableResult
    public func removeAbandonedProcessDirectories() -> Int {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: self.rootPath) else {
            return 0
        }
        var removed = 0
        for name in names where name != self.processDirectoryName {
            let parts = name.split(separator: "-", maxSplits: 1).map(String.init)
            var isAlive = false
            if parts.count == 2, let pid = Int32(parts[0]), let start = Int64(parts[1]), pid > 0 {
                if let current = MediaBoxPurgeJournal.startTime(of: pid), current == start {
                    isAlive = true
                }
            }
            if !isAlive {
                let path = (self.rootPath as NSString).appendingPathComponent(name)
                if (try? FileManager.default.removeItem(atPath: path)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }
}

public final class MediaBoxFileCursor {
    public let reader: MediaBoxFileReader
    public private(set) var position: Int64 = 0

    public init(reader: MediaBoxFileReader) {
        self.reader = reader
    }

    public convenience init?(path: String) {
        guard let reader = MediaBoxContent.reader(path: path) else {
            return nil
        }
        self.init(reader: reader)
    }

    public var size: Int64 {
        return self.reader.contentSize
    }

    public func read(_ buffer: UnsafeMutableRawPointer, count: Int) -> Int {
        let available = max(0, self.reader.contentSize - self.position)
        let length = Int(min(Int64(max(0, count)), available))
        if length == 0 {
            return 0
        }
        let result = self.reader.read(buffer, count: length, at: self.position)
        if result > 0 {
            self.position += Int64(result)
        }
        return result
    }

    public func seek(_ offset: Int64) {
        self.position = max(0, offset)
    }
}

public final class MediaBoxAppendWriter {
    private let fd: Int32
    private let dataOffset: Int64
    private let keystream: MediaBoxFileKeystream?

    private init(fd: Int32, dataOffset: Int64, keystream: MediaBoxFileKeystream?) {
        self.fd = fd
        self.dataOffset = dataOffset
        self.keystream = keystream
    }

    deinit {
        close(self.fd)
    }

    public var isEncrypted: Bool {
        return self.keystream != nil
    }

    public static func open(path: String) -> MediaBoxAppendWriter? {
        let encryption = MediaBoxContent.encryption(forPath: path)
        let fd = Darwin.open(path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        if fd < 0 {
            return nil
        }
        var value = stat()
        if fstat(fd, &value) != 0 {
            close(fd)
            return nil
        }
        if value.st_size == 0 {
            if let cipher = encryption.writeCipher() {
                let (header, keystream) = cipher.makeHeader()
                let written = header.withUnsafeBytes { bytes -> Bool in
                    return mediaBoxWriteFully(fd, bytes.baseAddress!, bytes.count)
                }
                if !written {
                    ftruncate(fd, 0)
                    close(fd)
                    return nil
                }
                return MediaBoxAppendWriter(fd: fd, dataOffset: MediaBoxFileCipher.headerLength, keystream: keystream)
            }
            return MediaBoxAppendWriter(fd: fd, dataOffset: 0, keystream: nil)
        }
        switch encryption.format(fd: fd) {
        case .plain:
            return MediaBoxAppendWriter(fd: fd, dataOffset: 0, keystream: nil)
        case let .encrypted(keystream):
            return MediaBoxAppendWriter(fd: fd, dataOffset: MediaBoxFileCipher.headerLength, keystream: keystream)
        case .unverifiable, .noKey:
            close(fd)
            return nil
        }
    }

    public func append(_ data: Data) -> Int64? {
        let end = lseek(self.fd, 0, SEEK_END)
        if end < self.dataOffset {
            return nil
        }
        let offset = Int64(end) - self.dataOffset
        if data.isEmpty {
            return offset
        }
        var content = data
        if let keystream = self.keystream, !keystream.apply(&content, at: offset) {
            return nil
        }
        let written = content.withUnsafeBytes { bytes -> Bool in
            return mediaBoxWriteFully(self.fd, bytes.baseAddress!, bytes.count)
        }
        if !written {
            ftruncate(self.fd, end)
            return nil
        }
        return offset
    }
}

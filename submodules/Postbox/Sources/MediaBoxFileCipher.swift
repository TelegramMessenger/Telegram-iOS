import Foundation
import CommonCrypto

public struct MediaBoxEncryptionKey: Equatable {
    public let id: UInt32
    public let key: Data

    public init?(id: UInt32, key: Data) {
        if key.count != 32 {
            return nil
        }
        self.id = id
        self.key = key
    }
}

private func mediaBoxHmacSha256(key: [UInt8], data: [UInt8]) -> [UInt8] {
    var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    key.withUnsafeBytes { keyBytes in
        data.withUnsafeBytes { dataBytes in
            result.withUnsafeMutableBytes { resultBytes in
                CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), keyBytes.baseAddress, keyBytes.count, dataBytes.baseAddress, dataBytes.count, resultBytes.baseAddress)
            }
        }
    }
    return result
}

private func mediaBoxConstantTimeEquals(_ lhs: ArraySlice<UInt8>, _ rhs: [UInt8]) -> Bool {
    if lhs.count != rhs.count {
        return false
    }
    var difference: UInt8 = 0
    for (index, value) in zip(lhs.indices, rhs) {
        difference |= lhs[index] ^ value
    }
    return difference == 0
}

public final class MediaBoxFileKeystream {
    private let key: [UInt8]
    private let iv: [UInt8]
    private let lock = NSLock()
    private var cryptor: CCCryptorRef?
    private var cryptorPosition: Int64 = -1

    init(key: [UInt8], iv: [UInt8]) {
        self.key = key
        self.iv = iv
    }

    deinit {
        if let cryptor = self.cryptor {
            CCCryptorRelease(cryptor)
        }
    }

    static func counter(iv: [UInt8], blockIndex: Int64) -> [UInt8] {
        var counter = iv
        var low: UInt64 = 0
        for index in 8 ..< 16 {
            low = (low << 8) | UInt64(iv[index])
        }
        low = low &+ UInt64(blockIndex)
        for index in (8 ..< 16).reversed() {
            counter[index] = UInt8(low & 0xff)
            low >>= 8
        }
        return counter
    }

    private func makeCryptor(at offset: Int64) -> CCCryptorRef? {
        let counter = MediaBoxFileKeystream.counter(iv: self.iv, blockIndex: offset / 16)
        var cryptor: CCCryptorRef?
        let status = self.key.withUnsafeBytes { keyBytes -> CCCryptorStatus in
            return counter.withUnsafeBytes { counterBytes -> CCCryptorStatus in
                return CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), counterBytes.baseAddress, keyBytes.baseAddress, keyBytes.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), let cryptor = cryptor else {
            return nil
        }
        let skip = Int(offset % 16)
        if skip != 0 {
            var scratch = [UInt8](repeating: 0, count: 16)
            var moved = 0
            let skipStatus = scratch.withUnsafeMutableBytes { scratchBytes -> CCCryptorStatus in
                return CCCryptorUpdate(cryptor, scratchBytes.baseAddress, skip, scratchBytes.baseAddress, 16, &moved)
            }
            if skipStatus != CCCryptorStatus(kCCSuccess) || moved != skip {
                CCCryptorRelease(cryptor)
                return nil
            }
        }
        return cryptor
    }

    public func apply(_ buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64) -> Bool {
        if count == 0 {
            return true
        }
        if offset < 0 {
            return false
        }
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if self.cryptor == nil || self.cryptorPosition != offset {
            if let cryptor = self.cryptor {
                CCCryptorRelease(cryptor)
                self.cryptor = nil
            }
            self.cryptor = self.makeCryptor(at: offset)
        }
        guard let cryptor = self.cryptor else {
            return false
        }
        var moved = 0
        let status = CCCryptorUpdate(cryptor, buffer, count, buffer, count, &moved)
        if status != CCCryptorStatus(kCCSuccess) || moved != count {
            CCCryptorRelease(cryptor)
            self.cryptor = nil
            self.cryptorPosition = -1
            return false
        }
        self.cryptorPosition = offset + Int64(count)
        return true
    }

    public func apply(_ data: inout Data, at offset: Int64) -> Bool {
        let count = data.count
        if count == 0 {
            return true
        }
        return data.withUnsafeMutableBytes { bytes -> Bool in
            return self.apply(bytes.baseAddress!, count: count, at: offset)
        }
    }
}

public final class MediaBoxFileCipher {
    public static let headerSize: Int = 64
    static let headerLength: Int64 = 64
    static let magic: [UInt8] = Array("TGMBENC1".utf8)
    static let formatVersion: UInt8 = 1

    static let migrationMarkerMagic: [UInt8] = Array("TGMBMIG1".utf8)
    static let unreadableScanMarkerMagic: [UInt8] = Array("TGMBUNR1".utf8)
    static let migrationMarkerVersion: UInt8 = 1
    static let migrationMarkerLength: Int = 56

    public let keyId: UInt32
    private let encryptionKey: [UInt8]
    private let macKey: [UInt8]
    private let migrationKey: [UInt8]

    public init(key: MediaBoxEncryptionKey) {
        self.keyId = key.id
        let rawKey = [UInt8](key.key)
        self.encryptionKey = mediaBoxHmacSha256(key: rawKey, data: Array("telegram.mediabox.v1.content".utf8))
        self.macKey = mediaBoxHmacSha256(key: rawKey, data: Array("telegram.mediabox.v1.header".utf8))
        self.migrationKey = mediaBoxHmacSha256(key: rawKey, data: Array("telegram.mediabox.v1.migration".utf8))
    }

    func migrationMarker(watermark: Int64) -> Data {
        return self.watermarkMarker(magic: MediaBoxFileCipher.migrationMarkerMagic, watermark: watermark)
    }

    func migrationWatermark(marker: Data) -> Int64? {
        return self.watermark(marker: marker, magic: MediaBoxFileCipher.migrationMarkerMagic)
    }

    func unreadableScanMarker(watermark: Int64) -> Data {
        return self.watermarkMarker(magic: MediaBoxFileCipher.unreadableScanMarkerMagic, watermark: watermark)
    }

    func unreadableScanWatermark(marker: Data) -> Int64? {
        return self.watermark(marker: marker, magic: MediaBoxFileCipher.unreadableScanMarkerMagic)
    }

    private func watermarkMarker(magic: [UInt8], watermark: Int64) -> Data {
        var bytes = [UInt8](repeating: 0, count: 24)
        for i in 0 ..< magic.count {
            bytes[i] = magic[i]
        }
        bytes[8] = MediaBoxFileCipher.migrationMarkerVersion
        bytes[9] = MediaBoxFileCipher.formatVersion
        for i in 0 ..< 4 {
            bytes[12 + i] = UInt8(truncatingIfNeeded: self.keyId >> (8 * UInt32(i)))
        }
        let value = UInt64(bitPattern: watermark)
        for i in 0 ..< 8 {
            bytes[16 + i] = UInt8(truncatingIfNeeded: value >> (8 * UInt64(i)))
        }
        return Data(bytes + mediaBoxHmacSha256(key: self.migrationKey, data: bytes))
    }

    private func watermark(marker: Data, magic: [UInt8]) -> Int64? {
        let bytes = [UInt8](marker)
        if bytes.count != MediaBoxFileCipher.migrationMarkerLength || Array(bytes[0 ..< 8]) != magic {
            return nil
        }
        if bytes[8] != MediaBoxFileCipher.migrationMarkerVersion || bytes[9] != MediaBoxFileCipher.formatVersion || bytes[10] != 0 || bytes[11] != 0 {
            return nil
        }
        let keyId = UInt32(bytes[12]) | (UInt32(bytes[13]) << 8) | (UInt32(bytes[14]) << 16) | (UInt32(bytes[15]) << 24)
        if keyId != self.keyId {
            return nil
        }
        if !mediaBoxConstantTimeEquals(bytes[24 ..< 56], mediaBoxHmacSha256(key: self.migrationKey, data: Array(bytes[0 ..< 24]))) {
            return nil
        }
        var value: UInt64 = 0
        for i in 0 ..< 8 {
            value |= UInt64(bytes[16 + i]) << (8 * UInt64(i))
        }
        return Int64(bitPattern: value)
    }

    static func hasSignature(_ bytes: [UInt8]) -> Bool {
        if bytes.count < MediaBoxFileCipher.magic.count {
            return false
        }
        return Array(bytes[0 ..< MediaBoxFileCipher.magic.count]) == MediaBoxFileCipher.magic
    }

    public func makeHeader() -> (header: Data, keystream: MediaBoxFileKeystream) {
        var header = [UInt8](repeating: 0, count: MediaBoxFileCipher.headerSize)
        for i in 0 ..< MediaBoxFileCipher.magic.count {
            header[i] = MediaBoxFileCipher.magic[i]
        }
        header[8] = MediaBoxFileCipher.formatVersion
        header[12] = UInt8(self.keyId & 0xff)
        header[13] = UInt8((self.keyId >> 8) & 0xff)
        header[14] = UInt8((self.keyId >> 16) & 0xff)
        header[15] = UInt8((self.keyId >> 24) & 0xff)
        var iv = [UInt8](repeating: 0, count: 16)
        iv.withUnsafeMutableBytes { bytes in
            arc4random_buf(bytes.baseAddress!, 16)
        }
        iv[8] &= 0x7f
        for i in 0 ..< 16 {
            header[16 + i] = iv[i]
        }
        let mac = mediaBoxHmacSha256(key: self.macKey, data: Array(header[0 ..< 32]))
        for i in 0 ..< 32 {
            header[32 + i] = mac[i]
        }
        return (Data(header), MediaBoxFileKeystream(key: self.encryptionKey, iv: iv))
    }

    public func keystream(header: [UInt8]) -> MediaBoxFileKeystream? {
        if header.count < MediaBoxFileCipher.headerSize || !MediaBoxFileCipher.hasSignature(header) {
            return nil
        }
        if header[8] != MediaBoxFileCipher.formatVersion || header[9] != 0 || header[10] != 0 || header[11] != 0 {
            return nil
        }
        let keyId = UInt32(header[12]) | (UInt32(header[13]) << 8) | (UInt32(header[14]) << 16) | (UInt32(header[15]) << 24)
        if keyId != self.keyId {
            return nil
        }
        let mac = mediaBoxHmacSha256(key: self.macKey, data: Array(header[0 ..< 32]))
        if !mediaBoxConstantTimeEquals(header[32 ..< 64], mac) {
            return nil
        }
        return MediaBoxFileKeystream(key: self.encryptionKey, iv: Array(header[16 ..< 32]))
    }
}

enum MediaBoxFileContentFormat {
    case plain
    case encrypted(MediaBoxFileKeystream)
    case unverifiable
    case noKey
}

func mediaBoxReadFully(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int, _ offset: Int64) -> Int {
    var total = 0
    while total < count {
        let result = pread(fd, buffer.advanced(by: total), count - total, offset + Int64(total))
        if result < 0 {
            if errno == EINTR {
                continue
            }
            return total == 0 ? -1 : total
        }
        if result == 0 {
            break
        }
        total += result
    }
    return total
}

func mediaBoxWriteFully(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Bool {
    var total = 0
    while total < count {
        let result = write(fd, buffer.advanced(by: total), count - total)
        if result < 0 {
            if errno == EINTR {
                continue
            }
            return false
        }
        if result == 0 {
            return false
        }
        total += result
    }
    return true
}

func mediaBoxPWriteFully(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int, _ offset: Int64) -> Bool {
    var total = 0
    while total < count {
        let result = pwrite(fd, buffer.advanced(by: total), count - total, offset + Int64(total))
        if result < 0 {
            if errno == EINTR {
                continue
            }
            return false
        }
        if result == 0 {
            return false
        }
        total += result
    }
    return true
}

func mediaBoxReadHeader(fd: Int32) -> [UInt8]? {
    var header = [UInt8](repeating: 0, count: MediaBoxFileCipher.headerSize)
    let count = header.withUnsafeMutableBytes { bytes -> Int in
        return mediaBoxReadFully(fd, bytes.baseAddress!, MediaBoxFileCipher.magic.count, 0)
    }
    if count != MediaBoxFileCipher.magic.count || !MediaBoxFileCipher.hasSignature(header) {
        return nil
    }
    let fullCount = header.withUnsafeMutableBytes { bytes -> Int in
        return mediaBoxReadFully(fd, bytes.baseAddress!, MediaBoxFileCipher.headerSize, 0)
    }
    if fullCount < MediaBoxFileCipher.headerSize {
        for i in max(0, fullCount) ..< MediaBoxFileCipher.headerSize {
            header[i] = 0
        }
    }
    return header
}

func mediaBoxFileHasHeader(fd: Int32) -> Bool {
    var signature = [UInt8](repeating: 0, count: MediaBoxFileCipher.magic.count)
    let count = signature.withUnsafeMutableBytes { bytes -> Int in
        return mediaBoxReadFully(fd, bytes.baseAddress!, bytes.count, 0)
    }
    return count == signature.count && signature == MediaBoxFileCipher.magic
}

func mediaBoxFileHasHeader(path: String) -> Bool {
    let fd = open(path, O_RDONLY)
    if fd < 0 {
        return false
    }
    defer {
        close(fd)
    }
    return mediaBoxFileHasHeader(fd: fd)
}

func mediaBoxContentSize(_ path: String) -> Int64? {
    guard let size = fileSize(path) else {
        return nil
    }
    if size < MediaBoxFileCipher.headerLength {
        return size
    }
    if mediaBoxFileHasHeader(path: path) {
        return size - MediaBoxFileCipher.headerLength
    }
    return size
}

public final class MediaBoxEncryption {
    private let lock = NSLock()
    private var keyProviderValue: (() -> MediaBoxEncryptionKey?)?
    private var keyProviderGeneration: Int = 0
    private var cachedCipher: MediaBoxFileCipher?
    private var encryptsWritesValue: Bool = false
    private var wasConfigured: Bool = false
    private var reportedUnverifiableFile: Bool = false
    
    static let scratchFileSuffixes: [String] = [".mbtmp", ".mbcopy", ".mbrotate"]
    static let configuredMarkerName = ".encryption-configured"
    static let migrationMarkerName = ".encryption-migrated"
    static let unreadableScanMarkerName = ".unreadable-scanned"
    
    private let configuredMarkerPath: String?
    
    static func isInternalFileName(_ name: String) -> Bool {
        return name == MediaBoxEncryption.configuredMarkerName || name == MediaBoxEncryption.migrationMarkerName || MediaBoxEncryption.isScratchFileName(name)
    }
    
    static func isScratchFileName(_ name: String) -> Bool {
        for suffix in MediaBoxEncryption.scratchFileSuffixes {
            if name.hasSuffix(suffix) {
                return true
            }
        }
        return false
    }

    public init() {
        self.configuredMarkerPath = nil
    }
    
    init(configuredMarkerPath: String?) {
        self.configuredMarkerPath = configuredMarkerPath
        if let configuredMarkerPath = configuredMarkerPath {
            var value = stat()
            if lstat(configuredMarkerPath, &value) == 0 {
                self.wasConfigured = true
            }
        }
    }
    
    private func writeConfiguredMarkerIfNeeded(_ becameConfigured: Bool) {
        if becameConfigured, let path = self.configuredMarkerPath, !FileManager.default.fileExists(atPath: path) {
            let _ = FileManager.default.createFile(atPath: path, contents: Data())
        }
    }

    public var keyProvider: (() -> MediaBoxEncryptionKey?)? {
        get {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.keyProviderValue
        }
        set {
            self.lock.lock()
            self.keyProviderValue = newValue
            self.keyProviderGeneration += 1
            self.cachedCipher = nil
            var becameConfigured = false
            if newValue != nil {
                becameConfigured = !self.wasConfigured
                self.wasConfigured = true
            }
            self.lock.unlock()
            self.writeConfiguredMarkerIfNeeded(becameConfigured)
        }
    }

    public var encryptsWrites: Bool {
        get {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.encryptsWritesValue
        }
        set {
            self.lock.lock()
            self.encryptsWritesValue = newValue
            var becameConfigured = false
            if newValue {
                becameConfigured = !self.wasConfigured
                self.wasConfigured = true
            }
            self.lock.unlock()
            self.writeConfiguredMarkerIfNeeded(becameConfigured)
        }
    }

    public var isConfigured: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.wasConfigured
    }
    
    func reportUnverifiableFile(_ path: String) {
        self.lock.lock()
        let shouldReport = !self.reportedUnverifiableFile
        self.reportedUnverifiableFile = true
        self.lock.unlock()
        if shouldReport {
            postboxLog("MediaBoxEncryption: \(path) starts with the encryption header but cannot be opened with the current key; treating it and any later such file as unavailable")
        }
    }

    public func contentSize(_ path: String) -> Int64? {
        if self.isConfigured {
            return mediaBoxContentSize(path)
        } else {
            return fileSize(path)
        }
    }

    public func cipher() -> MediaBoxFileCipher? {
        self.lock.lock()
        if let cachedCipher = self.cachedCipher {
            self.lock.unlock()
            return cachedCipher
        }
        let provider = self.keyProviderValue
        let generation = self.keyProviderGeneration
        self.lock.unlock()

        guard let key = provider?() else {
            return nil
        }
        let cipher = MediaBoxFileCipher(key: key)
        self.lock.lock()
        if self.keyProviderGeneration == generation {
            self.cachedCipher = cipher
        }
        self.lock.unlock()
        return cipher
    }

    public func writeCipher() -> MediaBoxFileCipher? {
        if !self.encryptsWrites {
            return nil
        }
        return self.cipher()
    }

    func format(fd: Int32) -> MediaBoxFileContentFormat {
        if !self.isConfigured {
            return .plain
        }
        guard let header = mediaBoxReadHeader(fd: fd) else {
            return .plain
        }
        guard let cipher = self.cipher() else {
            return .noKey
        }
        guard let keystream = cipher.keystream(header: header) else {
            return .unverifiable
        }
        return .encrypted(keystream)
    }

    func format(path: String) -> MediaBoxFileContentFormat? {
        let fd = open(path, O_RDONLY)
        if fd < 0 {
            return nil
        }
        defer {
            close(fd)
        }
        return self.format(fd: fd)
    }

    public func openReader(path: String) -> MediaBoxFileReader.OpenResult {
        return MediaBoxFileReader.open(path: path, encryption: self)
    }

    public func writeEncrypted(data: Data, to path: String, cipher: MediaBoxFileCipher, atomic: Bool) -> Bool {
        let (header, keystream) = cipher.makeHeader()
        var content = data
        if !keystream.apply(&content, at: 0) {
            return false
        }
        var result = header
        result.append(content)
        do {
            try result.write(to: URL(fileURLWithPath: path), options: atomic ? [.atomic] : [])
            return true
        } catch {
            return false
        }
    }

    public func encryptFile(from sourcePath: String, to destinationPath: String, cipher: MediaBoxFileCipher) -> Bool {
        let source = open(sourcePath, O_RDONLY)
        if source < 0 {
            return false
        }
        defer {
            close(source)
        }
        let temporaryPath = destinationPath + ".mbtmp"
        unlink(temporaryPath)
        let destination = open(temporaryPath, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        if destination < 0 {
            return false
        }
        var success = true
        let (header, keystream) = cipher.makeHeader()
        success = header.withUnsafeBytes { bytes -> Bool in
            return mediaBoxWriteFully(destination, bytes.baseAddress!, bytes.count)
        }
        if success {
            let chunkSize = 1024 * 1024
            let buffer = malloc(chunkSize)!
            var offset: Int64 = 0
            while true {
                let count = mediaBoxReadFully(source, buffer, chunkSize, offset)
                if count < 0 {
                    success = false
                    break
                }
                if count == 0 {
                    break
                }
                if !keystream.apply(buffer, count: count, at: offset) || !mediaBoxWriteFully(destination, buffer, count) {
                    success = false
                    break
                }
                offset += Int64(count)
                if count < chunkSize {
                    break
                }
            }
            free(buffer)
        }
        if success && fsync(destination) != 0 {
            success = false
        }
        close(destination)
        if success && rename(temporaryPath, destinationPath) != 0 {
            success = false
        }
        if !success {
            unlink(temporaryPath)
        }
        return success
    }

    public func decryptFile(from sourcePath: String, to destinationPath: String) -> Bool {
        guard case let .reader(reader) = self.openReader(path: sourcePath) else {
            return false
        }
        let destination = open(destinationPath, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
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
        close(destination)
        if !success {
            unlink(destinationPath)
        }
        return success
    }
}

public final class MediaBoxFileReader {
    public enum OpenResult {
        case missing
        case unavailable
        case reader(MediaBoxFileReader)
    }

    public let path: String
    public let contentSize: Int64
    public let isEncrypted: Bool
    private let fd: Int32
    private let dataOffset: Int64
    private let keystream: MediaBoxFileKeystream?

    private init(path: String, fd: Int32, contentSize: Int64, dataOffset: Int64, keystream: MediaBoxFileKeystream?) {
        self.path = path
        self.fd = fd
        self.contentSize = contentSize
        self.dataOffset = dataOffset
        self.keystream = keystream
        self.isEncrypted = keystream != nil
    }

    deinit {
        close(self.fd)
    }

    func copyPlainFile(to destinationPath: String) -> Int32 {
        if self.isEncrypted {
            return EINVAL
        }
        if fclonefileat(self.fd, AT_FDCWD, destinationPath, 0) == 0 {
            return 0
        }
        if errno == EEXIST {
            return EEXIST
        }
        let destination = Darwin.open(destinationPath, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        if destination < 0 {
            return errno
        }
        lseek(self.fd, 0, SEEK_SET)
        let status = fcopyfile(self.fd, destination, nil, copyfile_flags_t(COPYFILE_DATA))
        let copyError = errno
        close(destination)
        if status != 0 {
            unlink(destinationPath)
            return copyError != 0 ? copyError : EIO
        }
        return 0
    }

    static func open(path: String, encryption: MediaBoxEncryption) -> OpenResult {
        let fd = Darwin.open(path, O_RDONLY)
        if fd < 0 {
            return .missing
        }
        var value = stat()
        if fstat(fd, &value) != 0 {
            close(fd)
            return .missing
        }
        let physicalSize = Int64(value.st_size)
        switch encryption.format(fd: fd) {
        case .plain:
            return .reader(MediaBoxFileReader(path: path, fd: fd, contentSize: physicalSize, dataOffset: 0, keystream: nil))
        case let .encrypted(keystream):
            return .reader(MediaBoxFileReader(path: path, fd: fd, contentSize: max(0, physicalSize - MediaBoxFileCipher.headerLength), dataOffset: MediaBoxFileCipher.headerLength, keystream: keystream))
        case .unverifiable:
            close(fd)
            encryption.reportUnverifiableFile(path)
            return .unavailable
        case .noKey:
            close(fd)
            return .unavailable
        }
    }

    public func read(_ buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64) -> Int {
        if count <= 0 || offset < 0 {
            return 0
        }
        let result = mediaBoxReadFully(self.fd, buffer, count, self.dataOffset + offset)
        if result <= 0 {
            return result
        }
        if let keystream = self.keystream {
            if !keystream.apply(buffer, count: result, at: offset) {
                return -1
            }
        }
        return result
    }

    public func readData(offset: Int64, count: Int) -> Data {
        var result = Data(count: count)
        if count == 0 {
            return result
        }
        result.withUnsafeMutableBytes { bytes -> Void in
            let readCount = self.read(bytes.baseAddress!, count: count, at: offset)
            if readCount > 0 && readCount < count {
                memset(bytes.baseAddress!.advanced(by: readCount), 0, count - readCount)
            } else if readCount < 0 {
                memset(bytes.baseAddress!, 0, count)
            }
        }
        return result
    }

    public func readAll() -> Data? {
        if self.contentSize > Int64(Int.max) {
            return nil
        }
        let count = Int(self.contentSize)
        var result = Data(count: count)
        if count == 0 {
            return result
        }
        let readCount = result.withUnsafeMutableBytes { bytes -> Int in
            return self.read(bytes.baseAddress!, count: count, at: 0)
        }
        if readCount != count {
            return nil
        }
        return result
    }
}

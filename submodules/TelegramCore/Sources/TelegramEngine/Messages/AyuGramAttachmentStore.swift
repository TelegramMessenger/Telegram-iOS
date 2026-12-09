import Foundation

public struct AyuGramSavedAttachment: Codable, Equatable {
    public let fileName: String
    public let peerId: Int64
    public let messageId: Int32
    public let timestamp: Int32
    public let bytes: Int64
}

/// Files live beside MediaBox, outside its eviction paths. A serial queue reserves
/// quota across simultaneous downloads. A partial copy never replaces a good file.
enum AyuGramAttachmentStore {
    static let queue = DispatchQueue(label: "AyuGram.AttachmentStore")
    static let folderName = "Saved Attachments"

    static func folder(basePath: String) -> URL {
        return URL(fileURLWithPath: basePath).deletingLastPathComponent()
            .appendingPathComponent("ayugram-attachments", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static func name(resourceId: String, peerId: Int64, messageId: Int32, original: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in resourceId.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let basename = URL(fileURLWithPath: original).lastPathComponent
        var safe = ""
        for scalar in basename.unicodeScalars where !CharacterSet.controlCharacters.contains(scalar) && scalar != ":" && scalar != "/" {
            guard safe.utf8.count + String(scalar).utf8.count <= 140 else { break }
            safe.unicodeScalars.append(scalar)
        }
        return "\(peerId)_\(messageId)_\(String(hash, radix: 16))_\(safe.isEmpty ? "file" : safe)"
    }

    static func files(folder: URL) -> [AyuGramSavedAttachment] {
        let index = folder.appendingPathComponent(".ayugram-index", isDirectory: true)
        let urls = (try? FileManager.default.contentsOfDirectory(at: index, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16384,
                  let data = try? Data(contentsOf: url), let item = try? JSONDecoder().decode(AyuGramSavedAttachment.self, from: data),
                  URL(fileURLWithPath: item.fileName).lastPathComponent == item.fileName,
                  url.lastPathComponent == item.fileName + ".json",
                  FileManager.default.fileExists(atPath: folder.appendingPathComponent(item.fileName).path) else { return nil }
            return item
        }.sorted { $0.timestamp > $1.timestamp }
    }

    static func usedBytes(folder: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard !url.lastPathComponent.hasPrefix(".ayugram-copy-"), let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    /// The reader must stay open until this returns (cached source files can be unlinked).
    @discardableResult
    static func save(folder: URL, item: AyuGramSavedAttachment, limit: Int64, isAllowed: () -> Bool, read: (Int64, Int) -> Data?) throws -> Bool {
        guard isAllowed(), item.bytes >= 0,
              URL(fileURLWithPath: item.fileName).lastPathComponent == item.fileName else { return false }
        let destination = folder.appendingPathComponent(item.fileName)
        let index = folder.appendingPathComponent(".ayugram-index", isDirectory: true)
        let indexURL = index.appendingPathComponent(item.fileName + ".json")
        let metadata = try JSONEncoder().encode(item)
        if FileManager.default.fileExists(atPath: destination.path) {
            // Repair the index after an interrupted publish; never overwrite file bytes.
            if !FileManager.default.fileExists(atPath: indexURL.path) {
                try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
                try metadata.write(to: indexURL, options: .atomic)
            }
            return true
        }
        guard item.bytes <= Int64.max - Int64(metadata.count) else { return false }
        let needed = item.bytes + Int64(metadata.count)
        let used = usedBytes(folder: folder)
        guard limit == 0 || (needed <= limit && used <= limit - needed) else { return false }
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".ayugram-copy-" + UUID().uuidString + ".partial")
        defer { try? FileManager.default.removeItem(at: partial) }
        guard FileManager.default.createFile(atPath: partial.path, contents: nil) else { return false }
        let output = try FileHandle(forWritingTo: partial)
        defer { try? output.close() }
        var offset: Int64 = 0
        while offset < item.bytes {
            let count = Int(min(Int64(1024 * 1024), item.bytes - offset))
            guard isAllowed(), let data = read(offset, count), data.count == count else { return false }
            try output.write(contentsOf: data)
            offset += Int64(count)
        }
        try output.synchronize()
        guard isAllowed() else { return false }
        try FileManager.default.moveItem(at: partial, to: destination)
        do {
            try metadata.write(to: indexURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return true
    }
}

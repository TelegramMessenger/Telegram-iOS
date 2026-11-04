import Foundation
import LegacyComponents

// A GIF or a Live Photo's paired video sent (or previewed) from Photos is converted to an .mp4 under the legacy
// documents folder (`Documents/legacy/convertedGifs`, `convertedLivePhotos`), keyed by the asset and reused while it
// exists. The folder is outside the media box, so Storage Usage neither counts nor clears it, and nothing else deleted
// these files: they piled up with every GIF and Live Photo sent. A pending or failed send still reads its file by path
// (`LocalFileVideoMediaResource`), and a reuse refreshes the file's date, so only files untouched for a day are
// removed; a removed one is converted again from Photos when it is needed.
public let chatMediaSendConvertedMediaMaxAge: TimeInterval = 24.0 * 60.0 * 60.0

private let chatMediaSendConvertedMediaDirectories = ["convertedGifs", "convertedLivePhotos"]

// Returns the number of bytes removed. `basePath` defaults to the legacy documents folder.
@discardableResult
public func chatMediaSendRemoveStaleConvertedMedia(basePath: String? = nil, maxAge: TimeInterval = chatMediaSendConvertedMediaMaxAge, now: Date = Date()) -> Int64 {
    let resolvedBasePath: String
    if let basePath {
        resolvedBasePath = basePath
    } else {
        let provider: LegacyComponentsGlobalsProvider? = LegacyComponentsGlobals.provider()
        resolvedBasePath = provider?.dataStoragePath() ?? ""
    }
    if resolvedBasePath.isEmpty {
        return 0
    }

    let fileManager = FileManager.default
    var removedSize: Int64 = 0
    for directory in chatMediaSendConvertedMediaDirectories {
        let directoryUrl = URL(fileURLWithPath: (resolvedBasePath as NSString).appendingPathComponent(directory))
        guard let urls = try? fileManager.contentsOfDirectory(at: directoryUrl, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey], options: [.skipsSubdirectoryDescendants]) else {
            continue
        }
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]), values.isRegularFile == true, let date = values.contentModificationDate else {
                continue
            }
            if now.timeIntervalSince(date) < maxAge {
                continue
            }
            if (try? fileManager.removeItem(at: url)) != nil {
                removedSize += Int64(values.fileSize ?? 0)
            }
        }
    }
    return removedSize
}

// A reused conversion may back a new send: keep it from looking stale.
func chatMediaSendMarkConvertedMediaUsed(path: String) {
    let _ = try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
}

import Foundation
import SwiftSignalKit
import TelegramCore
import LegacyComponents
import LocalMediaResources

// A GIF or a Live Photo's paired video sent (or previewed) from Photos is converted to an .mp4 under the legacy
// documents folder (`Documents/legacy/convertedGifs`, `convertedLivePhotos`), keyed by the asset and reused while it
// exists. The folder is outside the media box, so Storage Usage neither counts nor clears it, and nothing else deleted
// these files: they piled up with every GIF and Live Photo sent. Files untouched for a day are removed, except those
// an unsent or failed message still reads by path (`LocalFileVideoMediaResource`, read again on a resend); a reuse
// refreshes the file's date. A removed file is converted again from Photos when it is needed.
public let chatMediaSendConvertedMediaMaxAge: TimeInterval = 24.0 * 60.0 * 60.0

private let chatMediaSendConvertedMediaDirectories = ["convertedGifs", "convertedLivePhotos"]

// The key a converted file is matched by: its folder and name. The absolute path of the documents folder changes when
// the app's data container moves (an update), while the paths stored in messages keep the old one.
private func chatMediaSendConvertedMediaKey(path: String) -> String {
    let url = URL(fileURLWithPath: path)
    return url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
}

// Removes stale converted files, keeping those the unsent and failed messages of `engines` (every logged-in account:
// the folder is shared) still reference. Emits the number of bytes removed.
public func chatMediaSendRemoveStaleConvertedMedia(engines: [TelegramEngine]) -> Signal<Int64, NoError> {
    let resources: Signal<[EngineMediaResource], NoError>
    if engines.isEmpty {
        resources = .single([])
    } else {
        resources = combineLatest(engines.map { $0.messages.unsentAndFailedMessageResources() })
        |> map { $0.flatMap { $0 } }
        |> take(1)
    }
    return resources
    |> deliverOn(Queue.concurrentBackgroundQueue())
    |> map { resources -> Int64 in
        var keptPaths: [String] = []
        for resource in resources {
            if let resource = resource._asResource() as? LocalFileVideoMediaResource {
                keptPaths.append(contentsOf: resource.paths)
            } else if let resource = resource._asResource() as? LocalFileReferenceMediaResource {
                keptPaths.append(resource.localFilePath)
            }
        }
        return chatMediaSendRemoveStaleConvertedMedia(keepingPaths: keptPaths)
    }
}

// Returns the number of bytes removed. `basePath` defaults to the legacy documents folder.
@discardableResult
func chatMediaSendRemoveStaleConvertedMedia(basePath: String? = nil, keepingPaths: [String] = [], maxAge: TimeInterval = chatMediaSendConvertedMediaMaxAge, now: Date = Date()) -> Int64 {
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

    let keptKeys = Set(keepingPaths.map(chatMediaSendConvertedMediaKey(path:)))
    let fileManager = FileManager.default
    var removedSize: Int64 = 0
    for directory in chatMediaSendConvertedMediaDirectories {
        let directoryUrl = URL(fileURLWithPath: (resolvedBasePath as NSString).appendingPathComponent(directory))
        guard let urls = try? fileManager.contentsOfDirectory(at: directoryUrl, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey], options: [.skipsSubdirectoryDescendants]) else {
            continue
        }
        for var url in urls {
            if keptKeys.contains(chatMediaSendConvertedMediaKey(path: url.path)) {
                continue
            }
            // The listing prefetched the dates; a reuse since then refreshed one.
            url.removeAllCachedResourceValues()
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

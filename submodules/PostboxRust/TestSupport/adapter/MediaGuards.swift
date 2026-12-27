import Foundation
import SwiftSignalKit
@testable import Postbox

private struct MissingMediaCopy: MediaResourceDataFetchCopyLocalItem {
    func copyTo(url: URL) -> Bool { true }
}

func mediaGuard(_ name: String, _ box: Postbox, _ directory: String) {
    if name == "media_reference_kind" {
        first(box.transaction { tx in
            let table = tx.postboxImpl!.mediaTable
            let id = MediaId(namespace: 0, id: 1)
            table.valueBox.set(table.table, key: table.key(id), value: MemoryBuffer(data: Data([127])))
            _ = table.removeReference(id)
        })
        return
    }
    let media = box.mediaBox
    let queue = media.dataQueue
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let path = directory + "/guard.partial"
        let id = Data("guard.partial".utf8)
        if name == "media_double_dispose" {
            let context = MediaBoxFileManager.ItemContext(id: 1, path: path, mode: .readwrite)!
            context.dispose()
            context.dispose()
            return
        }
        if name == "media_partial_size" {
            let file = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil,
                resourceId: id, path: path + ".full", partialPath: path, metaPath: path + ".meta",
                encryption: media.encryption)
            file!.internalStore(data: Data([1]), range: 0..<2)
            return
        }
        let file = MediaBoxPartialFile(queue: queue, manager: manager, storageBox: media.storageBox,
            resourceId: id, path: path, metaPath: path + ".meta", completePath: path + ".full", completed: { _ in })
        switch name {
        case "media_copy_missing":
            file!.copyLocalItem(MissingMediaCopy())
        case "media_move_missing":
            file!.moveLocalFile(tempPath: path + ".absent")
        default:
            preconditionFailure(name)
        }
    }
}

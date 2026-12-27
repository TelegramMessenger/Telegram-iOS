#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias InstallRow = [Any]

private func installInfo(_ pack: InstallRow) -> StickerPackCollectionInfo {
    let row = pack[0] as! InstallRow
    return StickerPackCollectionInfo(id: ItemCollectionId(namespace: row[0] as! Int32, id: row[1] as! Int64),
        flags: StickerPackCollectionInfoFlags(rawValue: row[7] as! Int32), accessHash: row[2] as! Int64,
        title: row[3] as! String, shortName: row[4] as! String, thumbnail: nil, thumbnailFileId: row[8] as? Int64,
        immediateThumbnailData: nil, hash: row[5] as! Int32, count: row[6] as! Int32)
}

private func installRows(_ items: [ItemCollectionItem]) -> [InstallRow] {
    items.map { item in
        let sticker = item as! StickerPackItem
        return [sticker.index.index, sticker.index.id, sticker.getStringRepresentationsOfIndexKeys()]
    }
}

private func installPackRow(_ collection: ItemCollectionInfo, _ items: [ItemCollectionItem]) -> InstallRow {
    let info = collection as! StickerPackCollectionInfo
    let row: InstallRow = [info.id.namespace, info.id.id, info.accessHash, info.title, info.shortName,
        info.hash, info.count, info.flags.rawValue, info.thumbnailFileId as Any]
    return [row, installRows(items)]
}

private func installReference(_ action: InstallRow) throws -> StickerPackReference {
    switch action[1] as! String {
    case "id": return .id(id: action[2] as! Int64, accessHash: action[3] as! Int64)
    case "name": return .name(action[2] as! String)
    case "animatedEmoji": return .animatedEmoji
    case "dice": return .dice(action[2] as! String)
    case "animatedEmojiAnimations": return .animatedEmojiAnimations
    case "premiumGifts": return .premiumGifts
    case "emojiGenericAnimations": return .emojiGenericAnimations
    case "iconStatusEmoji": return .iconStatusEmoji
    case "iconChannelStatusEmoji": return .iconChannelStatusEmoji
    case "iconTopicEmoji": return .iconTopicEmoji
    case "tonGifts": return .tonGifts
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStickerInstalls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    func items(_ pack: InstallRow) -> [StickerPackItem] {
        let media = input["media"] as! [String: Any]
        let size = media["size"] as! Int64
        return (pack[1] as! [InstallRow]).map { row in
            let id = row[1] as! Int64
            let resource = CloudDocumentMediaResource(datacenterId: media["dc"] as! Int, fileId: id,
                accessHash: media["hash"] as! Int64, size: size, fileReference: nil, fileName: nil)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
                partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [],
                immediateThumbnailData: nil, mimeType: media["mime"] as! String, size: size, attributes: [], alternativeRepresentations: [])
            return StickerPackItem(index: ItemCollectionItemIndex(index: row[0] as! Int32, id: id), file: file,
                indexKeys: (row[2] as! [String]).map { ValueBoxKey($0).toMemoryBuffer() })
        }
    }
    func collect<T, E>(_ signal: Signal<T, E>, _ encode: @escaping (T) -> Any) throws -> Any {
        let values = signal |> map { [encode($0)] } |> reduceLeft(value: [Any](), f: +)
        switch try host.first(dematerialize(signal: values)) {
        case let .Next(items): return items
        case let .Error(error): return String(describing: error)
        case .Completion: return "completed"
        }
    }
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let box = account.postbox
        var trace: [Any] = []
        for a in input["actions"] as! [InstallRow] {
            switch a[0] as! String {
            case "seed":
                let packs = a[2] as! [InstallRow]
                _ = try host.first(box.transaction { tx in
                    tx.replaceItemCollections(namespace: a[1] as! Int32, itemCollections: packs.map { pack in
                        let info = installInfo(pack)
                        return (info.id, info, items(pack))
                    })
                })
            case "stored":
                trace.append(try host.first(box.transaction { tx in
                    tx.getCollectionsItems(namespace: a[1] as! Int32).map { installPackRow($0.1, $0.2) }
                }))
            case "lookup":
                let signal = _internal_requestStickerSet(postbox: box, network: account.network, reference: try installReference(a))
                trace.append(try collect(signal) { value -> Any in
                    let ids = value.items.map { $0.index.id }
                    switch value {
                    case let .local(info, rows): return ["local", installPackRow(info, rows), ids] as InstallRow
                    case let .remote(info, rows, installed):
                        let files = rows.map { row -> InstallRow in
                            let file = (row as! StickerPackItem).file._parse()
                            let resource = file.resource as! CloudDocumentMediaResource
                            return [file.mimeType, resource.accessHash, resource.fileReference.map { Array($0) } as Any]
                        }
                        return ["remote", installPackRow(info, rows), ids, installed, files] as InstallRow
                    }
                })
            case "install":
                let pack = a[1] as! InstallRow
                let signal = _internal_installStickerSetInteractively(account: account, info: installInfo(pack), items: items(pack))
                trace.append(try collect(signal) { value -> Any in
                    switch value {
                    case .successful: return "successful"
                    case let .archived(sets): return sets.map { installPackRow($0.info, $0.items) }
                    }
                })
            case "uninstall":
                trace.append(try host.terminal(_internal_uninstallStickerSetInteractively(account: account, info: installInfo(a[1] as! InstallRow))))
            case "removeArchived":
                trace.append(try host.terminal(_internal_removeArchivedStickerPack(account: account, info: installInfo(a[1] as! InstallRow))))
            case "archived":
                let namespace = ArchivedStickerPacksNamespace(rawValue: a[1] as! Int32)!
                let sets = try host.first(_internal_archivedStickerPacks(account: account, namespace: namespace))
                trace.append(sets.map { installPackRow($0.info, $0.topItems) })
            case "archive", "delete":
                let ids = (a[2] as! [Int64]).map { ItemCollectionId(namespace: a[1] as! Int32, id: $0) }
                let option: RemoveStickerPackOption = a[0] as! String == "archive" ? .archive : .delete
                let undo = try host.first(_internal_removeStickerPacksInteractively(postbox: box, ids: ids, option: option))
                trace.append(undo.map { [$0.0, installRows($0.1)] as InstallRow } as Any)
            case "add":
                let pack = a[1] as! InstallRow
                trace.append(try host.terminal(_internal_addStickerPackInteractively(postbox: box, info: installInfo(pack),
                    items: items(pack), positionInList: a[2] as? Int, noDelay: a[3] as! Bool)))
            case "operation":
                let ns = SynchronizeInstalledStickerPacksOperationNamespace(rawValue: a[1] as! Int32)!
                let op = try host.first(box.transaction { currentSynchronizeInstalledStickerPacksOperation(transaction: $0, namespace: ns) })
                trace.append(op.map { [$0.previousPacks.map(\.id), $0.archivedPacks.map(\.id), $0.noDelay] as InstallRow } as Any)
            case "counts":
                trace.append(try host.first(box.transaction { tx in
                    (a[2] as! [Int64]).map { tx.getItemCollectionItems(collectionId: ItemCollectionId(namespace: a[1] as! Int32, id: $0)).count }
                }))
            case "requests": trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: replies.keys.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif

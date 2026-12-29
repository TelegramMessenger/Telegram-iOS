import Foundation
import Postbox
import SwiftSignalKit

extension TelegramEngine.Messages {
    public func keepingUnsentFiles<T>(_ work: Signal<T, NoError>) -> Signal<T, NoError> {
        let stories = self.account.postbox.transaction { transaction in
            let items = transaction.getLocalStoryState()?.get(Stories.LocalState.self)?.items ?? []
            return items.flatMap { story -> [MediaResource] in
                let files = [story.media as? TelegramMediaFile, story.music].compactMap { $0 }
                let photo = story.media as? TelegramMediaImage
                let previews = files.flatMap { $0.previewRepresentations } + (photo?.representations ?? [])
                return files.map { $0.resource } + previews.map { $0.resource }
            }
        }
        let index = self.account.postbox.mediaBox.storageBox
        return combineLatest(self.unsentAndFailedMessageResources(), stories) |> mapToSignal { messages, stories in
            let resources = messages.map { $0._asResource() } + stories
            index.remove(ids: resources.filter { !($0 is TelegramMultipartFetchableResource) }.map { Data($0.id.stringRepresentation.utf8) })
            return work
        }
    }
}

private let expiredMediaQueue = Queue(name: "ExpiredMedia", qos: .background)

private func expiredMediaResource(_ entry: StorageBox.Entry, transaction: Transaction) -> MediaResourceId? {
    let references = entry.references.filter { $0.peerId != 0 }
    guard !references.isEmpty, references.allSatisfy({ reference in
        let id = MessageId(peerId: PeerId(reference.peerId), namespace: Int32(reference.messageNamespace), id: reference.messageId)
        return id.peerId.namespace == Namespaces.Peer.CloudUser && transaction.getMessage(id)?.media.contains { $0 is TelegramMediaExpiredContent } == true
    }) else { return nil }
    return MediaResourceId(String(decoding: entry.id, as: UTF8.self))
}

func removeExpiredMediaPage(postbox: Postbox, after page: Data?) -> Signal<Never, NoError> {
    let box = postbox.mediaBox
    let index = box.storageBox
    let previews = box.basePath + "/cache/"
    return index.enumerateItems(startingWith: page, limit: 200) |> mapToSignal { ids, next in
        return index.get(ids: ids)
        |> mapToSignal { entries in
            postbox.transaction { transaction in entries.compactMap { expiredMediaResource($0, transaction: transaction) } }
        }
        |> mapToSignal { ids -> Signal<[MediaResourceId], NoError> in
            ids.isEmpty ? .single([]) : box.removeCachedResourcesWithResult(ids)
        }
        |> deliverOn(expiredMediaQueue)
        |> mapToSignal { removed -> Signal<Never, NoError> in
            let names = Set(removed.map { $0.stringRepresentation })
            index.remove(ids: names.map { Data($0.utf8) })
            let files = FileManager.default
            if next == nil || !names.isEmpty {
                for name in (try? files.contentsOfDirectory(atPath: previews)) ?? [] {
                    let id = String(name.prefix { $0 != ":" })
                    let file = box.basePath + "/" + id
                    if names.contains(id) || id.hasPrefix("secret-file-") && (fileSize(file) ?? fileSize(file + "_partial") ?? 0) == 0 {
                        try? files.removeItem(atPath: previews + name)
                    }
                }
            }
            return next.map { removeExpiredMediaPage(postbox: postbox, after: $0) } ?? .complete()
        }
    }
}

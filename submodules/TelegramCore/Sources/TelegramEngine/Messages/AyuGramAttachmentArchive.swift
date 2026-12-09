import Foundation
import Postbox
import SwiftSignalKit

private func ayuGramCanSaveAttachments(peerId: PeerId) -> Bool {
    return AyuGramFeatures.isEnabled(.saveAttachments)
        && AyuGramFeatures.savesChat(peerId.toInt64())
        && AyuGramFeatures.savesChat(peerId.toInt64(), attachments: true)
}

func ayuGramCanArchive(_ message: Message) -> Bool {
    return message.id.namespace == Namespaces.Message.Cloud
        && message.id.peerId.namespace != Namespaces.Peer.SecretChat
        && !message.containsSecretMedia
        && !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute })
}

private func ayuGramAttachmentResources(_ message: Message) -> [(MediaResource, String)] {
    guard ayuGramCanArchive(message) else { return [] }
    return message.media.compactMap { media in
        if let file = media as? TelegramMediaFile {
            let fallback = file.mimeType.hasPrefix("video/") ? "video.mp4" : (file.mimeType.hasPrefix("audio/") ? "audio.ogg" : "file")
            return (file.resource, file.fileName ?? fallback)
        } else if let image = media as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) {
            return (largest.resource, "photo.jpg")
        }
        return nil
    }
}

func ayuGramAttachmentFileNames(message: Message) -> [String] {
    return ayuGramAttachmentResources(message).map { resource, original in
        return AyuGramAttachmentStore.name(resourceId: resource.id.stringRepresentation, peerId: message.id.peerId.toInt64(), messageId: message.id.id, original: original)
    }
}

/// Open before deletion unlinks the cache; the retained reader owns the descriptor
/// and decrypts the bytes, rather than copying MediaBox's encrypted storage file.
func ayuGramSaveCachedAttachments(message: Message, mediaBox: MediaBox) {
    guard ayuGramCanSaveAttachments(peerId: message.id.peerId) else { return }
    for (resource, original) in ayuGramAttachmentResources(message) {
        guard let path = mediaBox.completedResourceStoragePath(resource),
              case let .reader(reader) = mediaBox.contentReader(path: path) else { continue }
        let basePath = mediaBox.basePath
        let folder = AyuGramAttachmentStore.folder(basePath: basePath)
        let item = AyuGramSavedAttachment(fileName: AyuGramAttachmentStore.name(resourceId: resource.id.stringRepresentation, peerId: message.id.peerId.toInt64(), messageId: message.id.id, original: original), peerId: message.id.peerId.toInt64(), messageId: message.id.id, timestamp: message.timestamp, bytes: reader.contentSize)
        AyuGramAttachmentStore.queue.async {
            do {
                let saved = try AyuGramAttachmentStore.save(folder: folder, item: item, limit: AyuGramFeatures.attachmentLimit, isAllowed: { FileManager.default.fileExists(atPath: basePath) && ayuGramCanSaveAttachments(peerId: message.id.peerId) }, read: { offset, count in
                    var data = Data(count: count)
                    let actual = data.withUnsafeMutableBytes { buffer -> Int in
                        guard let address = buffer.baseAddress else { return 0 }
                        return reader.read(address, count: count, at: offset)
                    }
                    return actual == count ? data : nil
                })
                if saved { NotificationCenter.default.post(name: AyuGramFeatures.settingsChanged, object: nil) }
            } catch {
                // An unwritable/full filesystem must not abort message replay.
            }
        }
    }
}

/// Watches completed downloads, without fetching anything or enabling auto-download.
/// A bounded set prevents a chat full of unopened media from retaining unbounded subscriptions.
private final class AyuGramAttachmentWatches {
    static let shared = AyuGramAttachmentWatches()
    private let queue = Queue(name: "AyuGram.AttachmentWatches")
    private var watches: [String: MetaDisposable] = [:]
    private var order: [String] = []
    private var settings: NSObjectProtocol?

    private init() {
        self.settings = NotificationCenter.default.addObserver(forName: AyuGramFeatures.settingsChanged, object: nil, queue: nil) { [weak self] _ in
            guard !AyuGramFeatures.isEnabled(.saveAttachments) else { return }
            self?.queue.async { [weak self] in
                guard let self else { return }
                let old = self.watches
                self.watches.removeAll()
                self.order.removeAll()
                for value in old.values { value.dispose() }
            }
        }
    }

    func watch(message: Message, mediaBox: MediaBox) {
        guard ayuGramCanSaveAttachments(peerId: message.id.peerId) else { return }
        for (resource, original) in ayuGramAttachmentResources(message) {
            let name = AyuGramAttachmentStore.name(resourceId: resource.id.stringRepresentation, peerId: message.id.peerId.toInt64(), messageId: message.id.id, original: original)
            let folder = AyuGramAttachmentStore.folder(basePath: mediaBox.basePath)
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) { continue }
            let key = mediaBox.basePath + "/" + name
            self.queue.async {
                guard self.watches[key] == nil, ayuGramCanSaveAttachments(peerId: message.id.peerId) else { return }
                while self.order.count >= 256 {
                    self.watches.removeValue(forKey: self.order.removeFirst())?.dispose()
                }
                let disposable = MetaDisposable()
                self.watches[key] = disposable
                self.order.append(key)
                disposable.set((mediaBox.resourceData(resource)
                |> filter { $0.complete }
                |> take(1)
                |> deliverOn(self.queue)).start(next: { _ in
                    ayuGramSaveCachedAttachments(message: message, mediaBox: mediaBox)
                }, completed: {
                    self.watches.removeValue(forKey: key)?.dispose()
                    self.order.removeAll(where: { $0 == key })
                }))
            }
        }
    }
}

func ayuGramWatchAttachments(message: Message, mediaBox: MediaBox) {
    AyuGramAttachmentWatches.shared.watch(message: message, mediaBox: mediaBox)
}

extension TelegramEngine.Messages {
    public func ayuGramSavedAttachments() -> Signal<([AyuGramSavedAttachment], Int64), NoError> {
        let folder = AyuGramAttachmentStore.folder(basePath: self.account.postbox.mediaBox.basePath)
        return ayuGramSettingsChanges()
        |> mapToSignal { _ in
            return Signal { subscriber in
                AyuGramAttachmentStore.queue.async {
                    subscriber.putNext((AyuGramAttachmentStore.files(folder: folder), AyuGramAttachmentStore.usedBytes(folder: folder)))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    public func ayuGramAttachmentURL(fileName: String) -> URL? {
        guard !fileName.isEmpty, URL(fileURLWithPath: fileName).lastPathComponent == fileName else { return nil }
        let url = AyuGramAttachmentStore.folder(basePath: self.account.postbox.mediaBox.basePath).appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func ayuGramAttachmentsFolder() -> URL {
        return AyuGramAttachmentStore.folder(basePath: self.account.postbox.mediaBox.basePath)
    }
}

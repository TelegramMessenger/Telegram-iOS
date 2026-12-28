#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z8bRMCollect<T, E>(_ signal: Signal<T, E>) throws -> (values: [T], error: E?) {
    let values = Atomic<[T]>(value: [])
    let failure = Atomic<E?>(value: nil)
    let finished = Atomic<Bool>(value: false)
    let subscription = signal.start(next: { value in
        _ = values.modify { $0 + [value] }
    }, error: { error in
        _ = failure.swap(error)
        _ = finished.swap(true)
    }, completed: {
        _ = finished.swap(true)
    })
    defer { subscription.dispose() }
    let deadline = Date().addingTimeInterval(20)
    while !finished.with({ $0 }) && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
    }
    guard finished.with({ $0 }) else {
        throw CocoaError(.userCancelled)
    }
    return (values.with { $0 }, failure.with { $0 })
}

func observeLinkedZ8bResourcesMac(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: [String: Any] = [:]
    switch input["case"] as! String {
    case "cache_usage_cancel_after_batch":
        try host.withAccount { account, _ in
            let entered = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            let holdDisp = account.postbox.transaction { _ in
                entered.signal()
                release.wait()
            }.start()
            defer { holdDisp.dispose() }
            guard entered.wait(timeout: .now() + 20) == .success else {
                throw CocoaError(.userCancelled)
            }
            let emitted = Atomic<Int>(value: 0)
            let statsDisp = _internal_collectCacheUsageStats(account: account).start(next: { _ in
                _ = emitted.modify { $0 + 1 }
            })
            let storageBarrier = DispatchSemaphore(value: 0)
            let barrierDisp = account.postbox.mediaBox.storageBox.all().start(next: { _ in
                storageBarrier.signal()
            })
            defer { barrierDisp.dispose() }
            guard storageBarrier.wait(timeout: .now() + 20) == .success else {
                release.signal()
                throw CocoaError(.userCancelled)
            }
            statsDisp.dispose()
            release.signal()
            let done = DispatchSemaphore(value: 0)
            let flushDisp = account.postbox.transaction { _ in
                done.signal()
            }.start()
            defer { flushDisp.dispose() }
            guard done.wait(timeout: .now() + 20) == .success else {
                throw CocoaError(.userCancelled)
            }
            output["emitted"] = emitted.with { $0 }
        }

    case "cache_usage_canonically_equal_ids":
        try host.withAccount { account, _ in
            try host.seedUsers([7], in: account)
            let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
            let mediaId = MediaId(namespace: Namespaces.Media.CloudImage, id: 5)
            _ = try host.first(account.postbox.transaction { transaction in
                let image = TelegramMediaImage(imageId: mediaId, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7200, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "stored", attributes: [], media: [image])], location: .Random)
            })
            let mediaBox = account.postbox.mediaBox
            let composed = "z8b-\u{e9}"
            let decomposed = "z8b-e\u{301}"
            let trailing = "z8b-last-99"
            mediaBox.storeResourceData(MediaResourceId(composed), data: Data(count: 9), synchronous: true)
            mediaBox.storeResourceData(MediaResourceId(trailing), data: Data(count: 5), synchronous: true)
            for name in [composed, decomposed, trailing] {
                mediaBox.storageBox.add(reference: StorageBox.Reference(peerId: peerId.toInt64(), messageNamespace: UInt8(Namespaces.Message.Cloud), messageId: 1), to: Data(name.utf8), contentType: 0)
            }
            output["indexed"] = try host.first(mediaBox.storageBox.all()).map { $0.id.map { Int($0) } }.sorted { $0.lexicographicallyPrecedes($1) }
            output["decomposedUsage"] = mediaBox.resourceUsage(id: MediaResourceId(decomposed))
            let answer = try z8bRMCollect(_internal_collectCacheUsageStats(account: account))
            guard case let .result(stats)? = answer.values.last else {
                throw CocoaError(.featureUnsupported)
            }
            output["peers"] = stats.media.keys.map { $0.toInt64() }
            output["imageSize"] = stats.media[peerId]?[.image]?[mediaId] ?? -1
            output["resources"] = stats.mediaResourceIds[mediaId]?.count ?? -1
        }

    case "mac_internal_xml_unreadable":
        try host.withAccount { account, engine in
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
                })
            }
            setupAccount(account)
            let resource = CloudDocumentMediaResource(
                datacenterId: 2,
                fileId: 900,
                accessHash: 901,
                size: 6,
                fileReference: nil,
                fileName: "appcast.xml"
            )
            account.postbox.mediaBox.storeResourceData(resource.id, data: Data("<rss/>".utf8), synchronous: true)
            let completePath = account.postbox.mediaBox.storePathsForId(resource.id).complete
            let chmodResult = chmod(completePath, 0)
            defer { _ = chmod(completePath, 0o644) }
            let answer = try z8bRMCollect(requestUpdatesXml(account: account, source: "updates"))
            output["chmodOk"] = chmodResult == 0
            output["valuesCount"] = answer.values.count
            output["error"] = answer.error.map { "\($0)" } ?? ""
        }

    case "mac_internal_download_export_locked":
        try host.withAccount { account, engine in
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { reply in
                    .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
                })
            }
            setupAccount(account)
            let resource = CloudDocumentMediaResource(
                datacenterId: 2,
                fileId: 901,
                accessHash: 902,
                size: 128,
                fileReference: nil,
                fileName: "new.zip"
            )
            var stored = Data("TGMBENC1".utf8)
            stored.append(Data(count: 120))
            account.postbox.mediaBox.encryptionKeyProvider = {
                return nil
            }
            account.postbox.mediaBox.storeResourceData(resource.id, data: stored, synchronous: true)
            let kept = account.postbox.mediaBox.keepResource(id: resource.id).start()
            defer { kept.dispose() }
            let temporaryNames = {
                Set(((try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())) ?? []).filter { $0.hasPrefix("tg-update-") })
            }
            let existingDirectories = temporaryNames()
            defer {
                for name in temporaryNames().subtracting(existingDirectories) {
                    _ = rmdir((NSTemporaryDirectory() as NSString).appendingPathComponent(name))
                }
            }
            let answer = try z8bRMCollect(downloadAppUpdate(account: account, source: "updates", messageId: 3))
            output["values"] = answer.values.map { "\($0)" }
            output["error"] = answer.error.map { "\($0)" } ?? ""
            output["kept"] = FileManager.default.fileExists(atPath: account.postbox.mediaBox.storePathsForId(resource.id).complete)
        }

    default:
        throw CocoaError(.featureUnsupported)
    }
    return output
}
#endif

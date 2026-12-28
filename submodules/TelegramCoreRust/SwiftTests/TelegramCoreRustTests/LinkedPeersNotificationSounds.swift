#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func linkedSoundFile(_ fields: [Any]) -> TelegramMediaFile {
    let id = (fields[0] as! NSNumber).int64Value
    let resource: TelegramMediaResource
    if fields[2] as! Bool {
        resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2000, size: 4,
            fileReference: Data([(fields[1] as! NSNumber).uint8Value]), fileName: nil)
    } else {
        resource = LocalFileMediaResource(fileId: id)
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 4, attributes: [], alternativeRepresentations: [])
}

private func linkedSoundList(_ fields: [Any]) -> NotificationSoundList {
    NotificationSoundList(hash: (fields[0] as! NSNumber).int64Value, sounds: (fields[1] as! [[Any]]).map { .init(file: linkedSoundFile($0)) })
}

private func linkedSoundValue(_ list: NotificationSoundList?) -> Any {
    guard let list else { return NSNull() }
    let sounds: [[Any]] = list.sounds.map { sound in
        let reference = (sound.file.resource as? CloudDocumentMediaResource)?.fileReference?.first
        return [sound.file.fileId.id, reference.map { Int($0) as Any } ?? NSNull()]
    }
    return [list.hash, sounds] as [Any]
}

private func linkedSound(_ value: Any) -> PeerMessageSound {
    if let name = value as? String {
        return name == "none" ? .none : .default
    }
    let fields = value as! [Any]
    if fields[0] as! String == "modern" {
        return .bundledModern(id: (fields[1] as! NSNumber).int32Value)
    }
    return .cloud(fileId: (fields[1] as! NSNumber).int64Value)
}

private func linkedSoundName(_ sound: PeerMessageSound) -> String {
    switch sound.id {
    case .none: return "none"
    case .default: return "default"
    case let .bundledClassic(id): return "classic:\(id)"
    case let .bundledModern(id): return "modern:\(id)"
    case let .cloud(fileId): return "cloud:\(fileId)"
    }
}

private func linkedSoundOutcome(_ value: RefreshOutcome) -> String {
    switch value {
    case let .answered(nextMillis): return nextMillis == nil ? "answered" : "answered:\(nextMillis!)"
    case .refused: return "refused"
    case .failed: return "failed"
    }
}

func observeLinkedPeersNotificationSounds(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        setupAccount(account)
        let peers = TelegramEngine(account: account).peers
        var running: [Disposable] = []
        defer { running.forEach { $0.dispose() } }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func cached() throws -> Any {
            linkedSoundValue(try host.first(_internal_cachedNotificationSoundList(postbox: account.postbox)))
        }
        func collect<T>(_ signal: Signal<T, NoError>, _ encode: @escaping (T) -> Any) -> [Any] {
            let result = Atomic<[Any]>(value: [])
            let ended = XCTestExpectation(description: "ended")
            let disposable = signal.start(next: { value in
                _ = result.modify { $0 + [encode(value)] }
            }, completed: {
                ended.fulfill()
            })
            defer { disposable.dispose() }
            if XCTWaiter.wait(for: [ended], timeout: 25) != .completed {
                return result.with { $0 } + ["pending"]
            }
            return result.with { $0 }
        }
        func status<E>(_ signal: Signal<Never, E>) -> String {
            let result = Atomic<String>(value: "pending")
            let ended = XCTestExpectation(description: "ended")
            let disposable = signal.start(error: { error in
                _ = result.swap(String(describing: error))
                ended.fulfill()
            }, completed: {
                _ = result.swap("done")
                ended.fulfill()
            })
            defer { disposable.dispose() }
            _ = XCTWaiter.wait(for: [ended], timeout: 25)
            return result.with { $0 }
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "settings":
                let values = (step[1] as? [String: Any]).map { fields in
                    JSON.dictionary(fields.mapValues { ($0 as? String).map { JSON.string($0) } ?? .number(($0 as! NSNumber).doubleValue) })
                }
                let configuration = AppConfiguration(data: values, hash: 0)
                let settings = NotificationSoundSettings.extract(from: configuration)
                trace.append([settings.maxDuration, settings.maxSize, settings.maxSavedCount])
            case "seed":
                let list = linkedSoundList([step[1], step[2]])
                _ = try host.first(account.postbox.transaction { _internal_setCachedNotificationSoundList(transaction: $0, notificationSoundList: list) })
            case "equal":
                trace.append(linkedSoundList(step[1] as! [Any]) == linkedSoundList(step[2] as! [Any]))
            case "cached":
                trace.append(try cached())
            case "sync":
                trace.append(collect(synchronizeNotificationSoundListOnce(postbox: account.postbox, network: account.network,
                    sendsHash: step[1] as! Bool), linkedSoundOutcome))
            case "request":
                trace.append(try host.first(requestNotificationSoundList(network: account.network, hash: (step[1] as! NSNumber).int64Value)
                    |> map(linkedSoundValue)))
            case "managed":
                let disposable = managedSynchronizeNotificationSoundList(postbox: account.postbox, network: account.network).start()
                let expected = step[1] as! NSObject
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    ((try? cached()) as? NSObject)?.isEqual(expected) == true
                }, object: nil)
                _ = XCTWaiter.wait(for: [arrived], timeout: 25)
                trace.append(try cached())
                disposable.dispose()
            case "ensure":
                trace.append(status(ensureDownloadedNotificationSoundList(postbox: account.postbox)))
            case "save":
                let file = linkedSoundFile([step[1], 1, step[3]])
                let reference: FileMediaReference = step[2] as! String == "savedGif" ? .savedGif(media: file) : .standalone(media: file)
                if step[4] as! Bool {
                    trace.append(status(peers.removeNotificationSound(file: reference)))
                } else {
                    trace.append(status(peers.saveNotificationSound(file: reference)))
                }
            case "delete":
                trace.append(status(peers.deleteNotificationSound(fileId: (step[1] as! NSNumber).int64Value)))
            case "upload":
                trace.append(try host.first(peers.uploadNotificationSound(title: "Ring", data: Data([1, 2, 3, 4]))
                    |> map { $0.file.fileId.id.description }
                    |> `catch` { error -> Signal<String, NoError> in .single(String(describing: error)) }))
            case "resolve":
                let list = (step[2] as? [Any]).map(linkedSoundList)
                trace.append(linkedSoundName(resolvedNotificationSound(sound: linkedSound(step[1]), notificationSoundList: list)))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

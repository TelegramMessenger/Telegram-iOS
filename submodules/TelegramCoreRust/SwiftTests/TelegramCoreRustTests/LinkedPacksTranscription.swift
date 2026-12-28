#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias TranscriptionFields = [String: Any]

private func transcriptionData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func transcriptionNumber(_ value: Any) -> Int32 {
    (value as! NSNumber).int32Value
}

private func transcriptionNow() -> Int32 {
    Int32(Date().timeIntervalSince1970)
}

private func transcriptionModel(_ spec: TranscriptionFields) -> CachedTranscriptionModels.Model {
    let id = Int64(transcriptionNumber(spec["id"]!))
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 1, fileReference: Data(), fileName: nil)
    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 1, attributes: [], alternativeRepresentations: [])
    return CachedTranscriptionModels.Model(file: TelegramMediaFile.Accessor(file), languages: spec["languages"] as! [String], version: transcriptionNumber(spec["version"]!))
}

private func transcriptionList(_ spec: TranscriptionFields, now: Int32) -> CachedTranscriptionModels {
    let fetchedAt = (spec["ago"] as? NSNumber).map { now - $0.int32Value } ?? transcriptionNumber(spec["fetchedAt"]!)
    return CachedTranscriptionModels(clientVersion: transcriptionNumber(spec["client"]!), models: (spec["models"] as! [TranscriptionFields]).map(transcriptionModel), fetchedAt: fetchedAt, appBuild: spec["build"] as! String)
}

private func transcriptionRow(_ list: CachedTranscriptionModels?) -> Any {
    guard let list else {
        return NSNull()
    }
    let models = list.models.map { model in
        [model.file._parse().fileId.id, model.languages, model.version] as [Any]
    }
    let age = list.fetchedAt == 0 ? nil : Int(transcriptionNow() - list.fetchedAt)
    return [list.clientVersion, models, list.appBuild, age.map { $0 >= 0 && $0 < 30 } as Any] as [Any]
}

private struct LegacyTranscriptionList: Encodable {
    let clientVersion: Int32
    let models: [String]
}

func observeLinkedPacksTranscription(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let error = reply as? TranscriptionFields {
                    return .rpcError(transcriptionNumber(error["code"]!), error["text"] as! String)
                }
                return .value(transcriptionData(reply))
            })
        }
        let schedule = TranscriptionModelsSchedule()
        let subscription = MetaDisposable()
        defer { subscription.dispose() }
        let watched = Atomic<[Any]>(value: [])
        let watcher = MetaDisposable()
        defer { watcher.dispose() }

        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }

        func requestCount() -> Int {
            engine.payloads("messages.getTranscriptionModels").count
        }

        func waitRequests(_ count: Int, _ timeout: TimeInterval) {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while requestCount() < count && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        for step in input["steps"] as! [TranscriptionFields] {
            switch step["op"] as! String {
            case "client":
                setTranscriptionModelsClient(version: transcriptionNumber(step["version"]!), appBuild: step["build"] as! String)
                observations.append(transcriptionModelsClientVersion())
            case "next":
                let stored = (step["stored"] as? TranscriptionFields).map { transcriptionList($0, now: 0) }
                observations.append(transcriptionModelsNextRequest(stored: stored, version: transcriptionNumber(step["version"]!), appBuild: step["build"] as! String, lastAttempt: (step["last"] as? NSNumber)?.int32Value, lastAttemptFailed: step["failed"] as! Bool, refreshRequested: step["refresh"] as! Bool))
            case "keep":
                let stored = (step["stored"] as? TranscriptionFields).map { transcriptionList($0, now: transcriptionNow()) }
                observations.append(transcriptionRow(nextStoredTranscriptionModels(stored: stored, answer: nil, clientVersion: 1, now: 1, appBuild: "")))
            case "store":
                let list = transcriptionList(step["list"] as! TranscriptionFields, now: transcriptionNow())
                try transaction { transaction in
                    setCachedTranscriptionModels(transaction: transaction, list)
                }
            case "watch":
                watcher.set(_internal_cachedTranscriptionModels(postbox: account.postbox).start(next: { list in
                    let _ = watched.modify { $0 + [transcriptionRow(list)] }
                }))
            case "watched":
                _ = try transaction { _ in true }
                observations.append(watched.with { $0 })
            case "rewrite":
                let current = try host.first(_internal_cachedTranscriptionModels(postbox: account.postbox))!
                try transaction { transaction in
                    setCachedTranscriptionModels(transaction: transaction, current)
                }
            case "legacy":
                try transaction { transaction in
                    let key = ValueBoxKey(length: 8)
                    key.setInt64(0, value: 0)
                    let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.transcriptionModels, key: key)
                    transaction.putItemCacheEntry(id: id, entry: CodableEntry(LegacyTranscriptionList(clientVersion: transcriptionNumber(step["client"]!), models: []))!)
                }
            case "cached":
                observations.append(transcriptionRow(try host.first(TelegramEngine(account: account).messages.cachedTranscriptionModels())))
            case "refresh":
                observations.append(try host.terminal(_internal_refreshTranscriptionModels(postbox: account.postbox, network: account.network)))
            case "request":
                observations.append(try host.first(requestTranscriptionModels(postbox: account.postbox, network: account.network, clientVersion: transcriptionNumber(step["version"]!), appBuild: step["build"] as! String, now: transcriptionNow())))
            case "once":
                let outcome = try host.first(synchronizeTranscriptionModelsOnce(postbox: account.postbox, network: account.network, schedule: schedule, enabled: step["enabled"] as! Bool))
                if case let .answered(nextMillis) = outcome {
                    observations.append(nextMillis as Any)
                } else {
                    observations.append(String(describing: outcome))
                }
            case "wantRefresh":
                schedule.requestRefresh()
            case "start":
                subscription.set(managedSynchronizeTranscriptionModels(postbox: account.postbox, network: account.network).start())
            case "poke":
                TelegramEngine(account: account).messages.requestTranscriptionModelsRefresh()
            case "settle":
                Thread.sleep(forTimeInterval: 0.6)
                observations.append(requestCount())
            case "await":
                waitRequests(Int(transcriptionNumber(step["count"]!)), 8)
                observations.append(requestCount())
            case "stop":
                subscription.set(nil)
            case "requests":
                observations.append(engine.payloads("messages.getTranscriptionModels").map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif

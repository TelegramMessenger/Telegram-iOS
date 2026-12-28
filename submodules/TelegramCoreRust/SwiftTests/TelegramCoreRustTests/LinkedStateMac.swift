#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
@testable import TelegramCore

private func macCollect<T, E>(_ signal: Signal<T, E>) throws -> (values: [T], error: E?) {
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

private func macJson(_ value: JSON) -> Any {
    switch value {
    case .null: return NSNull()
    case let .number(value): return value
    case let .string(value): return value
    case let .bool(value): return value
    case let .array(values): return values.map(macJson)
    case let .dictionary(values): return values.mapValues(macJson)
    }
}

private func macRow(_ value: Any?) -> Any {
    return value ?? NSNull()
}

func observeLinkedStateMac(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let held = DispatchGroup()
        held.enter()
        let released = Atomic<Bool>(value: false)
        let release = {
            if !released.swap(true) {
                held.leave()
            }
        }
        defer { release() }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String { return .error(error) }
                if let reply = reply as? [String: Any] {
                    return .after(held, delay: .milliseconds(0), Data((reply["held"] as! [NSNumber]).map { $0.uint8Value }))
                }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        setupAccount(account)
        var trace: [Any] = []
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "appConfig":
                let answer = try macCollect(requestAppConfiguration(network: account.network, hash: (step[1] as! NSNumber).int32Value))
                trace.append(answer.values.map { value -> Any in
                    switch value {
                    case .notModified: return "notModified"
                    case let .updated(data, hash): return ["updated", macJson(data), hash] as [Any]
                    }
                })
            case "takeout":
                let answer = try macCollect(initTakeoutSession(network: account.network,
                    contents: TakeoutSessionContents(rawValue: (step[1] as! NSNumber).int32Value),
                    fileMaxSize: (step[2] as? NSNumber)?.int64Value))
                trace.append([answer.values, macRow(answer.error?.errorDescription)] as [Any])
            case "finishTakeout":
                let answer = try macCollect(finishTakeoutSession(network: account.network, success: (step[1] as! NSNumber).boolValue))
                trace.append(macRow(answer.error?.errorDescription))
            case "dialogs":
                let list: NetworkBenchmarkDialogList
                switch step[1] as! String {
                case "main": list = .main
                case "archive": list = .archive
                default: list = .pinned
                }
                trace.append(try macCollect(networkBenchmarkRequestDialogs(network: account.network, list: list)).values)
            case "history":
                let hash = (step[2] as? NSNumber).map { TelegramPeerAccessHash.personal($0.int64Value) }
                let peer = TelegramUser(id: PeerId((step[1] as! NSNumber).int64Value), accessHash: hash, firstName: "User", lastName: nil,
                    username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                    storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                    subscriberCount: nil, verificationIconFileId: nil)
                let answer = try macCollect(networkBenchmarkRequestHistory(network: account.network, peer: peer,
                    offsetId: (step[3] as! NSNumber).int32Value, limit: (step[4] as! NSNumber).int32Value, automaticFloodWait: false))
                trace.append([networkBenchmarkCanRequestHistory(peer: peer),
                    answer.values.map { $0.map { [$0.id, macRow($0.documentSize)] as [Any] } },
                    macRow(answer.error.map { [$0.errorCode, $0.errorDescription ?? ""] as [Any] })] as [Any])
            case "xml":
                let answer = try macCollect(requestUpdatesXml(account: account, source: step[1] as! String))
                trace.append([answer.values.map { String(decoding: $0, as: UTF8.self) }, macRow(answer.error.map { "\($0)" })] as [Any])
            case "download":
                let answer = try macCollect(downloadAppUpdate(account: account, source: step[1] as! String,
                    messageId: (step[2] as! NSNumber).int32Value) |> afterNext { value in
                        if case .started = value {
                            release()
                        }
                    })
                var sizesMatch = true
                var started = false
                var finished: [Any] = []
                for value in answer.values {
                    switch value {
                    case let .started(size):
                        sizesMatch = sizesMatch && size == (step[3] as! NSNumber).intValue
                        started = true
                    case let .progress(_, size):
                        sizesMatch = sizesMatch && size == (step[3] as! NSNumber).intValue
                    case let .finished(path):
                        let directory = (path as NSString).deletingLastPathComponent
                        finished.append([(directory as NSString).lastPathComponent.hasPrefix("tg-update-"),
                            String(decoding: try Data(contentsOf: URL(fileURLWithPath: path)), as: UTF8.self)] as [Any])
                        try FileManager.default.removeItem(atPath: directory)
                    }
                }
                trace.append([sizesMatch, started, finished, macRow(answer.error.map { "\($0)" })] as [Any])
            case "store":
                let resource = step[1] as! [Any]
                account.postbox.mediaBox.storeResourceData(CloudDocumentMediaResource(datacenterId: 2,
                    fileId: (resource[0] as! NSNumber).int64Value, accessHash: 0, size: nil, fileReference: nil, fileName: nil).id,
                    data: Data((resource[1] as! String).utf8), synchronous: true)
                trace.append(NSNull())
            case "icons":
                let completed = try macCollect(requestApplicationIcons(engine: TelegramEngine(account: account), source: step[1] as! String))
                let stored = try host.first(_internal_applicationIcons(account: account))
                trace.append([completed.values.count, stored.icons.map { icon -> [Any] in
                    let messageId: Any
                    if case let .message(_, _, id, _, _, _, _) = icon.reference.content {
                        messageId = id.id
                    } else {
                        messageId = NSNull()
                    }
                    return [icon.file.fileId.id, icon.file.fileName ?? "", messageId]
                }] as [Any])
            case "autolock":
                let deadlines = Promise<Int32?>()
                let manager = NotificationAutolockReportManager(deadline: deadlines.get(), network: account.network)
                let values = Atomic<[Bool]>(value: [])
                let subscription = manager.isPerformingUpdate().start(next: { value in
                    _ = values.modify { $0 + [value] }
                })
                var expected = 1
                let ready = Date().addingTimeInterval(30)
                while values.with({ $0.count }) < expected && Date() < ready {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.002))
                }
                var rows: [Any] = []
                for deadline in step[1] as! [Any] {
                    let value: Int32?
                    if let relative = deadline as? [NSNumber] {
                        value = Int32(Date().timeIntervalSince1970) + relative[0].int32Value
                    } else {
                        value = (deadline as? NSNumber)?.int32Value
                    }
                    deadlines.set(.single(value))
                    expected += 2
                    let limit = Date().addingTimeInterval(30)
                    while values.with({ $0.count }) < expected && Date() < limit {
                        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
                    }
                    rows.append(values.with { $0 })
                }
                subscription.dispose()
                trace.append(rows)
                _ = manager
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: (input["methods"] as! [String]).map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif

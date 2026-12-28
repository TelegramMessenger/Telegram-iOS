#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func preuploadEvent(_ result: MultipartUploadResult) -> [Any] {
    switch result {
    case let .progress(value):
        return ["progress", Int((value * 10000.0).rounded())]
    case let .inputFile(file):
        guard case let .inputFile(data) = file else { return ["otherFile"] }
        return ["file", data.parts, data.name, data.md5Checksum]
    case .inputSecretFile:
        return ["secretFile"]
    }
}

private func preuploadWait(_ condition: String, _ ready: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(30.0)
    while !ready() {
        if Date() >= deadline {
            throw NSError(domain: "preupload: \(condition) not met", code: 0)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedRestmorePreupload(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, engine in
        let directory = URL(fileURLWithPath: account.basePath).appendingPathComponent("preupload-source")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let held = DispatchGroup()
        held.enter()
        var released = false
        defer { if !released { held.leave() } }
        let accepted = Data([0xb5, 0x75, 0x72, 0x99])
        engine.enqueue("upload.saveFilePart", (input["replies"] as! [String]).map { reply in
            reply == "held" ? .after(held, delay: .milliseconds(0), accepted) : .value(accepted)
        })
        var manager: MessageMediaPreuploadManager? = MessageMediaPreuploadManager()
        var holders: [String: Disposable] = [:]
        var uploads: [String: Disposable] = [:]
        defer {
            uploads.values.forEach { $0.dispose() }
            holders.values.forEach { $0.dispose() }
        }
        let events = Atomic<[String: [Any]]>(value: [:])
        let completions = Atomic<[String]>(value: [])
        let sources = Atomic<(Int, Int)>(value: (0, 0))
        let data = Promise<EngineMediaResource.ResourceData>()
        func record(_ name: String, _ event: [Any]) {
            _ = events.modify { current in
                var current = current
                current[name, default: []].append(event)
                return current
            }
        }
        func upload(_ name: String, _ resource: TelegramMediaResource) {
            uploads[name] = manager!.upload(network: account.network, postbox: account.postbox, source: .resource(.standalone(resource: resource)), encrypt: false, tag: nil,
                hintFileSize: nil, hintFileIsLarge: false, forceNoBigParts: false).start(next: { result in
                    record(name, preuploadEvent(result))
                }, error: { _ in
                    record(name, ["error"])
                }, completed: {
                    record(name, ["done"])
                })
        }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "add":
                let name = step[1] as! String
                let source = Signal<EngineMediaResource.ResourceData, NoError> { subscriber in
                    _ = sources.modify { ($0.0 + 1, $0.1) }
                    let disposable = data.get().start(next: { subscriber.putNext($0) })
                    return ActionDisposable {
                        disposable.dispose()
                        _ = sources.modify { ($0.0, $0.1 + 1) }
                    }
                }
                holders[name] = manager!.add(network: account.network, postbox: account.postbox, id: (step[2] as! NSNumber).int64Value, encrypt: false, tag: nil, source: source, onComplete: {
                    _ = completions.modify { $0 + [name] }
                })
            case "drop":
                holders.removeValue(forKey: step[1] as! String)!.dispose()
            case "upload":
                upload(step[1] as! String, LocalFileMediaResource(fileId: (step[2] as! NSNumber).int64Value))
            case "uploadStored":
                let resource = LocalFileReferenceMediaResource(localFilePath: directory.appendingPathComponent("absent").path, randomId: 5)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data((0 ..< (step[2] as! NSNumber).intValue).map { UInt8($0 % 251) }), synchronous: true)
                upload(step[1] as! String, resource)
            case "cancel":
                uploads.removeValue(forKey: step[1] as! String)!.dispose()
            case "data":
                let size = (step[1] as! NSNumber).intValue
                let file = directory.appendingPathComponent("data")
                try Data((0 ..< size).map { UInt8($0 % 251) }).write(to: file)
                data.set(.single(EngineMediaResource.ResourceData(path: file.path, availableSize: Int64(size), isComplete: true)))
            case "release":
                released = true
                held.leave()
            case "releaseManager":
                manager = nil
            case "awaitEvents":
                let name = step[1] as! String, count = (step[2] as! NSNumber).intValue
                try preuploadWait("\(count) events of \(name)") { events.with { ($0[name]?.count ?? 0) >= count } }
            case "awaitSources":
                let started = (step[1] as! NSNumber).intValue, stopped = (step[2] as! NSNumber).intValue
                try preuploadWait("sources \(started) \(stopped)") { sources.with { $0.0 >= started && $0.1 >= stopped } }
            case "quiet":
                Thread.sleep(forTimeInterval: (step[1] as! NSNumber).doubleValue / 1000.0)
            case "observe":
                trace.append([events.with { $0 }, completions.with { $0 }, sources.with { [$0.0, $0.1] }, engine.payloads("upload.saveFilePart").count] as [Any])
            default:
                preconditionFailure()
            }
        }
        requests = engine.payloads("upload.saveFilePart").map { [UInt8]($0) }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif

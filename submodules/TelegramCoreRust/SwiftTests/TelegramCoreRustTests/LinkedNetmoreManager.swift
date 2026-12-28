#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private protocol LinkedNetmoreManagerContext {
    func linkedNetmoreRead(_ read: @escaping (AnyObject) throws -> Any) throws -> Any
}

extension QueueLocalObject: LinkedNetmoreManagerContext {
    func linkedNetmoreRead(_ read: @escaping (AnyObject) throws -> Any) throws -> Any {
        return try syncWith { context in Result { try read(context) } }.get()
    }
}

private func linkedNetmoreTarget(_ value: Any) -> MultiplexedRequestTarget {
    let spec = value as! [Any]
    return spec[0] as! String == "main" ? .main(spec[1] as! Int) : .cdn(spec[1] as! Int)
}

func observeLinkedNetmoreManager(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let log = LinkedNetmoreLog()
        let acquisitions = LinkedNetmoreLog()
        var manager: MultiplexedRequestManager? = network.multiplexedRequestManager
        var managerQueue: Queue?
        var observedTimers: [MetaDisposable] = []
        var disposables: [String: Disposable] = [:]
        defer {
            for disposable in disposables.values { disposable.dispose() }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "ownManager":
                if a[1] as! Bool {
                    let allowedTargets = a.count > 2 ? a[2] as? [String] : nil
                    let worker = try host.first(network.download(datacenterId: 2, isMedia: true, tag: nil))
                    manager = MultiplexedRequestManager(takeWorker: { target, _, _ in
                        acquisitions.add(target.description)
                        return allowedTargets?.contains(target.description) == false ? nil : worker
                    })
                } else { manager = MultiplexedRequestManager(takeWorker: { _, _, _ in nil }) }
                managerQueue = Mirror(reflecting: manager!).descendant("queue") as? Queue
            case "release":
                manager = nil
            case "request", "requestLifecycle":
                let observeCompletion = a[0] as! String == "requestLifecycle"
                let name = a[1] as! String
                let data = Api.functions.upload.saveFilePart(fileId: (a[4] as! NSNumber).int64Value, filePart: 0, bytes: Buffer(data: Data()))
                disposables[name] = manager!.request(to: linkedNetmoreTarget(a[2]), consumerId: 1, resourceId: a[3] as? String, data: data, tag: nil, continueInBackground: false, expectedResponseSize: nil).start(next: { result in
                    switch result {
                    case .boolTrue: log.add(["value", name, true] as [Any])
                    case .boolFalse: log.add(["value", name, false] as [Any])
                    }
                }, error: { error in
                    log.add(["error", name, Int(error.errorCode), error.errorDescription ?? ""] as [Any])
                }, completed: {
                    if observeCompletion {
                        log.add(["completed", name])
                    }
                })
            case "priority":
                disposables[a[1] as! String] = manager!.pushPriority(resourceId: a[2] as! String, priority: a[3] as! Int)
            case "dispose":
                disposables.removeValue(forKey: a[1] as! String)!.dispose()
            case "description":
                trace.append(linkedNetmoreTarget(a[1]).description)
            case "await":
                if !engine.wait("upload.saveFilePart", count: a[1] as! Int) { trace.append("timeout waiting for \(a[1]) requests") }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) { trace.append("timeout waiting for events \(a[1])") }
            case "awaitDisposed":
                if !engine.waitDisposed("upload.saveFilePart", index: a[1] as! Int) { trace.append("timeout waiting for disposal \(a[1])") }
            case "reply":
                if !engine.succeed("upload.saveFilePart", a[1] as! Int, linkedNetmoreBytes(a[2])) {
                    trace.append("no usable request \(a[1])")
                }
            case "fail":
                if !engine.fail("upload.saveFilePart", a[1] as! Int, code: a[2] as! Int, text: a[3] as! String) {
                    trace.append("no request \(a[1])")
                }
            case "acquisitions":
                trace.append(acquisitions.take())
            case "drain":
                guard let queue = managerQueue else { throw CocoaError(.featureUnsupported) }
                queue.sync {}
            case "idleTimers":
                let active: Any
                if let manager {
                    guard let box = Mirror(reflecting: manager).descendant("context") as? LinkedNetmoreManagerContext else {
                        throw CocoaError(.featureUnsupported)
                    }
                    active = try box.linkedNetmoreRead { context in
                        guard let timers = Mirror(reflecting: context).descendant("emptyTargetDisposables") as? [AnyHashable: MetaDisposable] else {
                            throw CocoaError(.featureUnsupported)
                        }
                        let ordered = try timers.map { entry -> (Int32, MetaDisposable) in
                            guard let workerId = Mirror(reflecting: entry.key.base).descendant("id") as? Int32 else {
                                throw CocoaError(.featureUnsupported)
                            }
                            return (workerId, entry.value)
                        }.sorted { $0.0 < $1.0 }
                        return ordered.map { _, timer -> Int in
                            if let index = observedTimers.firstIndex(where: { $0 === timer }) {
                                return index
                            }
                            observedTimers.append(timer)
                            return observedTimers.count - 1
                        }.sorted()
                    }
                } else {
                    active = NSNull()
                }
                let disposed = try observedTimers.map { timer -> Bool in
                    guard let value = Mirror(reflecting: timer).descendant("disposed") as? Bool else {
                        throw CocoaError(.featureUnsupported)
                    }
                    return value
                }
                trace.append(["active": active, "disposed": disposed] as [String: Any])
            case "waitSeconds":
                Thread.sleep(forTimeInterval: a[1] as! Double)
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
            case "sent":
                trace.append(engine.payloads("upload.saveFilePart").map { payload -> Int64 in
                    payload.subdata(in: 4 ..< 12).reversed().reduce(0, { $0 << 8 | Int64($1) })
                })
            case "disposed":
                trace.append(engine.disposedIndices("upload.saveFilePart"))
            case "events":
                trace.append(log.take())
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif

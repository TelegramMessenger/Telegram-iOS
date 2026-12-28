#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func linkedZ5mShapedStart(_ profile: String) -> Bool {
    let arguments = ProcessInfo.processInfo.arguments + ["-debugNetworkProfile", profile]
    let replacement: @convention(block) (AnyObject) -> NSArray = { _ in arguments as NSArray }
    guard let method = class_getInstanceMethod(object_getClass(ProcessInfo.processInfo), NSSelectorFromString("arguments")) else {
        return false
    }
    let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
    defer { method_setImplementation(method, original) }
    return DebugNetworkShaper.shared != nil
}

func observeLinkedZ5mShaped(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let log = LinkedNetmoreLog()
    _ = contractLogger
    Logger.shared.tapTags = ["DebugNetworkShaper"]
    Logger.shared.tap = { _, text in
        log.add(["log", text.components(separatedBy: " meanHoldMs=")[0]])
    }
    defer {
        Logger.shared.tap = nil
        Logger.shared.tapTags = []
    }
    var trace: [Any] = [linkedZ5mShapedStart(input["profile"] as! String)]
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let worker = try host.first(network.download(datacenterId: 2, isMedia: true, tag: nil))
        let manager = MultiplexedRequestManager(takeWorker: { _, _, _ in worker })
        var disposables: [String: Disposable] = [:]
        defer {
            for disposable in disposables.values {
                disposable.dispose()
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "request":
                let name = a[1] as! String
                let data = Api.functions.upload.saveFilePart(fileId: 1, filePart: 0, bytes: Buffer(data: Data()))
                disposables[name] = manager.requestWithAdditionalInfo(to: .main(2), consumerId: 1, resourceId: nil, data: data, tag: nil, continueInBackground: false, expectedResponseSize: nil).start(next: { result, info in
                    var value = false
                    if case .boolTrue = result {
                        value = true
                    }
                    log.add(["value", name, value, info.networkDuration >= Double(a[2] as! Int) / 1000.0] as [Any])
                }, error: { error, _ in
                    log.add(["error", name, error.errorDescription ?? ""])
                })
            case "await":
                if !engine.wait("upload.saveFilePart", count: a[1] as! Int) {
                    trace.append("timeout waiting for requests \(a[1])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "reply":
                if !engine.succeed("upload.saveFilePart", a[1] as! Int, Data([0xb5, 0x75, 0x72, 0x99])) {
                    trace.append("no usable request \(a[1])")
                }
            case "dispose":
                disposables.removeValue(forKey: a[1] as! String)!.dispose()
            case "serverDelay":
                Thread.sleep(forTimeInterval: Double(a[1] as! Int) / 1000.0)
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

#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedZ5mUpload(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        var network: Network? = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        weak var released = network
        let log = LinkedNetmoreLog()
        let speed = network!.networkSpeedLimitedEvents.start(next: { event in
            switch event {
            case .upload: log.add("upload")
            case .download: log.add("download")
            }
        })
        var upload: Disposable?
        defer {
            upload?.dispose()
            speed.dispose()
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "start":
                upload = multipartUpload(network: network!, postbox: account.postbox, source: .data(Data(repeating: 7, count: a[1] as! Int)), encrypt: false, tag: nil, hintFileSize: nil, hintFileIsLarge: false, forceNoBigParts: false).start()
            case "await":
                if !engine.wait("upload.saveFilePart", count: a[1] as! Int) {
                    trace.append("timeout waiting for requests \(a[1])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "flood":
                trace.append(engine.floodWait("upload.saveFilePart", a[1] as! Int, seconds: 5, text: a[2] as! String))
            case "release":
                upload?.dispose()
                upload = nil
                network = nil
                let deadline = Date().addingTimeInterval(20)
                while released != nil && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                trace.append(released == nil)
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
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

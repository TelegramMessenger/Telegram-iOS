#if RUST_REFERENCE
import CloudKit
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedZ5mCloud: NSObject {
    let log: LinkedNetmoreLog

    init(log: LinkedNetmoreLog) {
        self.log = log
    }

    @objc(databaseWithDatabaseScope:) func database(scope: Int) -> AnyObject {
        log.add(["database", scope] as [Any])
        return self
    }

    @objc(fetchRecordWithID:completionHandler:) func fetch(record: CKRecord.ID, completion: @escaping @convention(block) (CKRecord?, NSError?) -> Void) {
        log.add(["fetch", record.recordName])
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { completion(nil, NSError(domain: "fixture", code: 5)) }
    }
}

private func linkedZ5mCloudCompiled() -> Bool {
    #if canImport(CloudData)
    return true
    #else
    return false
    #endif
}

func observeLinkedZ5mBackup(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = [linkedZ5mCloudCompiled()]
    let log = LinkedNetmoreLog()
    let cloud = LinkedZ5mCloud(log: log)
    guard let method = class_getClassMethod(CKContainer.self, NSSelectorFromString("defaultContainer")) else {
        throw CocoaError(.featureUnsupported)
    }
    let replacement: @convention(block) (AnyObject) -> AnyObject = { _ in cloud }
    let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
    defer { method_setImplementation(method, original) }
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        let provider = SessionContractEncryptionProvider()
        var disposables: [Disposable] = []
        var networks: [Network] = []
        defer {
            for disposable in disposables {
                disposable.dispose()
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "discover":
                let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: provider)
                let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: provider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: a[1] as! Bool, networkEngineFactory: engine)
                network.enableBackupDiscovery(arguments: arguments, phone: a[2] as? String)
                disposables.append(network.context.discover!())
                networks.append(network)
            case "awaitCloud":
                if linkedZ5mCloudCompiled() && !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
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

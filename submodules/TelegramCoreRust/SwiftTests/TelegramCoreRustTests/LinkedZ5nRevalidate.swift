#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class Z5nRevalidateResource: MediaResource {
    let id: MediaResourceId
    let size: Int64? = nil

    init(_ id: String) {
        self.id = MediaResourceId(id)
    }

    func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }
}

private final class Z5nRevalidateOutcome {
    private let semaphore = DispatchSemaphore(value: 0)
    private let value = Atomic<[Any]>(value: ["pending"])

    func set(_ result: [Any]) {
        _ = value.swap(result)
        semaphore.signal()
    }

    func wait(_ milliseconds: Int) -> [Any] {
        _ = semaphore.wait(timeout: .now() + .milliseconds(milliseconds))
        return value.with { $0 }
    }
}

private func z5nRevalidateUntil(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while !condition() {
        if Date() > deadline {
            return false
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return true
}

private func z5nRevalidateDescribe(_ result: RevalidatedMediaResource) -> [Any] {
    let reference = (result.updatedResource as? TelegramCloudMediaResourceWithFileReference)?.fileReference
    return ["ok", String(describing: type(of: result.updatedResource)), result.updatedResource.id.stringRepresentation, reference.map { Array($0) as Any } ?? NSNull(), result.updatedReference == nil]
}

func observeLinkedZ5nRevalidate(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        try host.seedUsers([500], in: account)
        let peer = PeerReference.user(id: 500, accessHash: 700)
        for item in input["cases"] as! [[String: Any]] {
            let method = item["method"] as! String
            let reply = Data((item["reply"] as! [Any]).map { UInt8($0 as! Int) })
            let resource: MediaResource
            let reference: MediaResourceReference
            if let photoId = item["photo"] as? String {
                resource = Z5nRevalidateResource(photoId)
                reference = .avatarList(peer: peer, resource: resource)
            } else {
                let document = CloudDocumentMediaResource(datacenterId: 2, fileId: 91, accessHash: 5, size: nil, fileReference: Data([1]), fileName: nil)
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 91), partialReference: nil, resource: document, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
                resource = document
                reference = .media(media: .story(peer: peer, id: (item["story"] as! NSNumber).int32Value, media: file), resource: document)
            }
            let release = item["release"] as! Bool
            let gate = DispatchGroup()
            if release {
                gate.enter()
                engine.enqueue(method, [.after(gate, delay: .milliseconds(0), reply)])
            } else {
                engine.enqueue(method, [.value(reply)])
            }
            let sent = engine.payloads(method).count
            var context: MediaReferenceRevalidationContext? = MediaReferenceRevalidationContext()
            weak var observed = context
            let outcome = Z5nRevalidateOutcome()
            let info = TelegramCloudMediaResourceFetchInfo(reference: reference, preferBackgroundReferenceRevalidation: false, continueInBackground: false)
            let disposable = revalidateMediaResourceReference(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: context!, info: info, resource: resource).start(next: { result in
                outcome.set(z5nRevalidateDescribe(result))
            }, error: { _ in
                outcome.set(["failed"])
            })
            var record: [Any] = [z5nRevalidateUntil { engine.payloads(method).count > sent }]
            if release {
                context = nil
                record.append(observed == nil)
                gate.leave()
                let stored = (item["stores"] as! NSNumber).int64Value
                record.append(z5nRevalidateUntil {
                    let found = try? host.first(account.postbox.transaction { transaction -> Bool in
                        return transaction.getPeer(PeerId(stored)) != nil
                    })
                    return found == true
                })
            }
            record.append(outcome.wait((item["wait"] as! NSNumber).intValue))
            disposable.dispose()
            withExtendedLifetime(context, {})
            trace.append(record)
        }
    }
    return trace
}
#endif

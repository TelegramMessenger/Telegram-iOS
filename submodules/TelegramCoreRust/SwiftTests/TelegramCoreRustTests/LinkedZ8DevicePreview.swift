#if RUST_REFERENCE
import Foundation
import LinkPresentation
import ObjectiveC
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class Z8MetadataScript {
    private let spec: [String: Any]?
    private let lock = NSLock()
    private var seen: [[Any]] = []
    private var cancelCount = 0

    var cancels: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cancelCount
    }

    init(_ spec: [String: Any]?) {
        self.spec = spec
    }

    var fetched: [[Any]] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.seen
    }

    private func metadata() -> LPLinkMetadata? {
        guard let spec = self.spec else {
            return nil
        }
        let metadata = LPLinkMetadata()
        if let url = spec["url"] as? String {
            metadata.url = URL(string: url)
        }
        if let title = spec["title"] as? String {
            metadata.title = title
        }
        if let summary = spec["summary"] as? String {
            metadata.setValue(summary, forKey: "_summary")
        }
        if spec.keys.contains("image") {
            let data = (spec["image"] as? [UInt8]).map { Data($0) }
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: "public.image", visibility: .all) { completion in
                completion(data, data == nil ? NSError(domain: "z8", code: 1) : nil)
                return nil
            }
            metadata.imageProvider = provider
        }
        return metadata
    }

    func during<T>(_ body: () throws -> T) throws -> T {
        let method = class_getInstanceMethod(LPMetadataProvider.self, NSSelectorFromString("startFetchingMetadataForURL:completionHandler:"))!
        let start: @convention(block) (LPMetadataProvider, NSURL, @convention(block) (LPLinkMetadata?, NSError?) -> Void) -> Void = { [weak self] provider, url, completion in
            guard let self else {
                return
            }
            self.lock.lock()
            self.seen.append([url.absoluteString ?? "", provider.shouldFetchSubresources])
            self.lock.unlock()
            completion(self.metadata(), nil)
        }
        let cancelMethod = class_getInstanceMethod(LPMetadataProvider.self, NSSelectorFromString("cancel"))!
        let cancel: @convention(block) (LPMetadataProvider) -> Void = { [weak self] _ in
            guard let self else {
                return
            }
            self.lock.lock()
            self.cancelCount += 1
            self.lock.unlock()
        }
        let previous = method_setImplementation(method, imp_implementationWithBlock(start))
        let previousCancel = method_setImplementation(cancelMethod, imp_implementationWithBlock(cancel))
        defer {
            method_setImplementation(method, previous)
            method_setImplementation(cancelMethod, previousCancel)
        }
        return try body()
    }
}

private func z8Page(_ account: Account, _ result: WebpagePreviewResult.Result?) -> Any {
    guard let result else {
        return NSNull()
    }
    guard case let .Loaded(content) = result.webpage.content else {
        return ["pending"]
    }
    account.postbox.mediaBox.dataQueue.sync {}
    let optional: (String?) -> Any = { $0.map { $0 as Any } ?? NSNull() }
    let images: [[Any]] = (content.image?.representations ?? []).map { representation in
        let stored = account.postbox.mediaBox.completedResourcePath(representation.resource).flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        return [representation.dimensions.width, representation.dimensions.height, stored.map { Array($0) as Any } ?? NSNull()]
    }
    return [
        "source": result.sourceUrl,
        "namespaces": [result.webpage.webpageId.namespace, content.image?.imageId.namespace ?? -1],
        "url": content.url,
        "display": content.displayUrl,
        "type": optional(content.type),
        "title": optional(content.title),
        "text": optional(content.text),
        "large": content.isMediaLargeByDefault.map { $0 as Any } ?? NSNull(),
        "images": images
    ] as [String: Any]
}

func observeLinkedZ8DevicePreview(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let script = Z8MetadataScript(input["metadata"] as? [String: Any])
    var events: [Any] = []
    var requests = 0
    try host.withAccount { account, engine in
        try script.during {
            let seen = Atomic<[Any]>(value: [])
            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(40))
            let completed = try host.terminal(webpagePreviewWithProgress(account: account, urls: input["urls"] as! [String], forPeerId: secret) |> beforeNext { value in
                switch value {
                case let .progress(progress):
                    _ = seen.modify { $0 + [["progress", progress] as [Any]] }
                case let .result(result):
                    _ = seen.modify { $0 + [["result", z8Page(account, result)] as [Any]] }
                }
            })
            events = seen.with { $0 } + [completed]
        }
        requests = engine.payloads("messages.getWebPagePreview").count
    }
    return ["events": events, "fetched": script.fetched, "cancels": script.cancels, "requests": requests]
}
#endif

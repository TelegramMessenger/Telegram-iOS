#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class DraftRunningValues {
    private let lock = NSLock()
    private var values: [Bool] = []

    func append(_ value: Bool) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var finishedARun: Bool {
        lock.lock()
        defer { lock.unlock() }
        return values.contains(true) && values.last == false
    }
}

private func draftThread(_ value: Any) -> Int64? {
    value is NSNull ? nil : synchNumber(value)
}

private func draftReply(_ value: Any) -> EngineMessageReplySubject? {
    guard let spec = value as? [String: Any] else {
        return nil
    }
    let id = MessageId(peerId: synchPeerId(spec["peer"]!), namespace: Namespaces.Message.Cloud, id: synchInt(spec["id"]!))
    let quote = (spec["quote"] as? String).map { EngineMessageReplyQuote(text: $0, offset: 2, entities: [], media: nil) }
    var inner: EngineMessageReplyInnerSubject?
    if let todo = spec["todo"] {
        inner = .todoItem(synchInt(todo))
    } else if spec["poll"] != nil {
        inner = .pollOption(Data([1, 2]))
    }
    return EngineMessageReplySubject(messageId: id, quote: quote, innerSubject: inner)
}

private func draftState(_ spec: [String: Any]) -> SynchronizeableChatInputState {
    let text = spec["text"] as? String ?? ""
    var entities: [MessageTextEntity] = []
    if spec["bold"] != nil {
        entities.append(MessageTextEntity(range: 0 ..< 1, type: .Bold))
    }
    var content: SynchronizeableChatInputState.Content = .textEntities(text: text, entities: entities)
    if spec["page"] != nil {
        content = .instantPage(InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: nil))
    }
    if spec["photo"] != nil {
        let imageId = MediaId(namespace: Namespaces.Media.LocalImage, id: 31)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: LocalFileMediaResource(fileId: 32), progressiveSizes: [], immediateThumbnailData: nil)
        let image = TelegramMediaImage(imageId: imageId, representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        content = .instantPage(InstantPage(blocks: [.image(id: imageId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)], media: [imageId: EngineMedia(image)], isComplete: true, rtl: false, url: "", views: nil))
    }
    var suggested: SynchronizeableChatInputState.SuggestedPost?
    if let post = spec["suggested"] as? [String: Any] {
        let price = post["price"].map { CurrencyAmount(amount: StarsAmount(value: synchNumber($0), nanos: 0), currency: .stars) }
        suggested = SynchronizeableChatInputState.SuggestedPost(price: price, timestamp: post["time"].map(synchInt))
    }
    return SynchronizeableChatInputState(replySubject: spec["reply"].flatMap(draftReply), content: content, timestamp: 100, textSelection: nil, messageEffectId: nil, suggestedPost: suggested)
}

func observeLinkedSynchDrafts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let running = DraftRunningValues()
    let preupload = MessageMediaPreuploadManager()
    return try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        environment.tags = ["drafts": OperationLogTags.SynchronizeChatInputStates]
        environment.describe = { contents in
            guard let operation = contents as? SynchronizeChatInputStateOperation else {
                return "other"
            }
            return ["draft", operation.threadId.map { $0 as Any } ?? NSNull(), operation.previousState.map { $0.text as Any } ?? NSNull()] as [Any]
        }
        environment.loops["drafts"] = { [unowned environment] core in
            managedSynchronizeChatInputStateOperations(postbox: environment.postbox, network: environment.network, messageMediaPreuploadManager: preupload, auxiliaryMethods: environment.auxiliary, stateManager: core ? try environment.manager(core: true) : nil)
            |> mapToSignal { value -> Signal<Void, NoError> in
                running.append(value)
                return .complete()
            }
        }
    }, perform: { name, action, environment in
        switch name {
        case "draft":
            let peerId = synchPeerId(action[1])
            let threadId = draftThread(action[2])
            let state = (action[3] as? [String: Any]).map(draftState)
            try environment.transaction { _internal_updateChatInputState(transaction: $0, peerId: peerId, threadId: threadId, inputState: state) }
        case "add":
            let peerId = synchPeerId(action[1])
            let threadId = draftThread(action[2])
            try environment.transaction { addSynchronizeChatInputStateOperation(transaction: $0, peerId: peerId, threadId: threadId) }
        case "waitIdle":
            environment.trace.append(["idle", environment.wait { running.finishedARun }] as [Any])
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
}
#endif

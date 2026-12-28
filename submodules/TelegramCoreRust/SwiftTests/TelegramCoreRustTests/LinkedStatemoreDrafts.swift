#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func int(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func draft(_ value: Any?) throws -> Api.DraftMessage? {
    guard let bytes = value as? [NSNumber] else {
        return nil
    }
    return try XCTUnwrapped(Api.parse(TelegramApi.Buffer(data: Data(bytes.map(\.uint8Value)))) as? Api.DraftMessage)
}

private func XCTUnwrapped<T>(_ value: T?) throws -> T {
    guard let value else {
        throw CocoaError(.coderValueNotFound)
    }
    return value
}

private func optional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func describe(_ state: SynchronizeableChatInputState?) -> Any {
    guard let state else {
        return NSNull()
    }
    var reply: Any = NSNull()
    if let subject = state.replySubject {
        var quote: Any = NSNull()
        if let value = subject.quote {
            quote = [value.text, optional(value.offset), value.entities.count] as [Any]
        }
        var inner: Any = NSNull()
        if let value = subject.innerSubject {
            switch value {
            case let .todoItem(id):
                inner = ["todo", id] as [Any]
            case let .pollOption(data):
                inner = ["poll", Array(data)] as [Any]
            }
        }
        reply = [subject.messageId.peerId.toInt64(), subject.messageId.id, quote, inner] as [Any]
    }
    let content: [Any]
    switch state.content {
    case let .textEntities(text, entities):
        content = ["text", text, entities.map { [$0.range.lowerBound, $0.range.upperBound] }]
    case let .instantPage(page):
        content = ["page", page.blocks.map { block -> String in
            if case let .paragraph(value) = block, case let .plain(text) = value {
                return text
            }
            return "other"
        }]
    }
    var suggested: Any = NSNull()
    if let value = state.suggestedPost {
        suggested = [value.price.map { [$0.currency == .ton ? "ton" : "stars", $0.amount.value, $0.amount.nanos] as [Any] as Any } ?? NSNull(), optional(value.timestamp)] as [Any]
    }
    return [reply, content, state.timestamp, optional(state.messageEffectId), suggested] as [Any]
}

private func stored(_ transaction: Transaction, _ peerId: PeerId, _ threadId: Int64?) throws -> Any {
    let state: StoredPeerChatInterfaceState?
    if let threadId {
        state = transaction.getPeerChatThreadInterfaceState(peerId, threadId: threadId)
    } else {
        state = transaction.getPeerChatInterfaceState(peerId)
    }
    let style = transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId))?.get(AiComposeChatStyle.self)
    let styleValue: Any = style.map { [optional($0.toLanguage), $0.emojify, $0.proofread] as [Any] as Any } ?? NSNull()
    guard let state, let data = state.data else {
        return [NSNull(), styleValue] as [Any]
    }
    let decoded = try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data)
    return [[describe(decoded.synchronizeableInputState), optional(decoded.clearedAt), optional(state.overrideChatTimestamp)] as [Any], styleValue] as [Any]
}

func observeLinkedStatemoreDrafts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        for step in input["steps"] as! [Fields] {
            let threadId = (step["thread"] as? NSNumber)?.int64Value
            let peerId = PeerId((step["peer"] as? NSNumber)?.int64Value ?? 0)
            let value: Any
            switch step["op"] as! String {
            case "parse":
                value = describe(_internal_synchronizeableChatInputState(accountPeerId: account.peerId, peerId: peerId, apiDraft: try draft(step["draft"])!))
            case "apply":
                let parsed = try draft(step["draft"])
                _ = try host.first(account.postbox.transaction { transaction in
                    _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: account.peerId, peerId: peerId, threadId: threadId, draft: parsed)
                })
                continue
            case "applyList":
                let entries = try (step["entries"] as! [[Any]]).map { entry in
                    (PeerId(int(entry[0])), try draft(entry[1])!)
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    _internal_applyFetchedChatInputStates(transaction: transaction, accountPeerId: account.peerId, inputStates: entries)
                })
                continue
            case "local":
                let text = step["text"] as? String
                let timestamp = (step["timestamp"] as? NSNumber)?.int32Value
                let clearedAt = (step["clearedAt"] as? NSNumber)?.int32Value
                _ = try host.first(account.postbox.transaction { transaction in
                    let state = text.map { SynchronizeableChatInputState(replySubject: nil, content: .textEntities(text: $0, entities: []), timestamp: timestamp!, textSelection: nil, messageEffectId: nil, suggestedPost: nil) }
                    _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: threadId, inputState: state, clearedAt: clearedAt)
                })
                continue
            case "state":
                value = try host.first(account.postbox.transaction { transaction -> Any in
                    (try? stored(transaction, peerId, threadId)) ?? "undecodable"
                })
            default:
                preconditionFailure()
            }
            trace.append(value)
        }
    }
    return ["trace": trace]
}
#endif

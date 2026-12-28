#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private struct TranscriptionDerivedValue: Codable {
    let value: Int32
}

private func transcriptionMessageId(_ value: Any) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: Namespaces.Message.Cloud, id: fields[1].int32Value)
}

private func transcriptionMessage(_ id: MessageId, _ host: OfflineAccountCase, _ account: Account) throws -> Message {
    try XCTUnwrapValue(try host.first(account.postbox.transaction { $0.getMessage(id) }))
}

private func XCTUnwrapValue<T>(_ value: T?) throws -> T {
    guard let value else {
        throw CocoaError(.featureUnsupported)
    }
    return value
}

private func transcriptionTrial(_ host: OfflineAccountCase, _ account: Account) throws -> AudioTranscription.TrialState? {
    try host.first(account.postbox.transaction { transaction in
        transaction.getPreferencesEntry(key: PreferencesKeys.audioTranscriptionTrialState)?.get(AudioTranscription.TrialState.self)
    })
}

func observeLinkedMsgmoreTranscription(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "message":
                let id = transcriptionMessageId(action[1])
                let forward = (action[2] as? NSNumber).map {
                    StoreMessageForwardInfo(authorId: PeerId($0.int64Value), sourceId: nil, sourceMessageId: nil, date: 5,
                        authorSignature: nil, psaType: nil, flags: [])
                }
                try host.first(account.postbox.transaction { transaction in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: 100 + id.id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: forward,
                        authorId: PeerId(1000), text: "voice", attributes: [], media: [])], location: .Random)
                })
            case "transcribe":
                let result = try host.first(messages.transcribeAudio(messageId: transcriptionMessageId(action[1])))
                switch result {
                case .success: trace.append("success")
                case .error: trace.append("error")
                }
            case "rate":
                trace.append(try host.terminal(_internal_rateAudioTranscription(postbox: account.postbox, network: account.network,
                    messageId: transcriptionMessageId(action[1]), id: (action[2] as! NSNumber).int64Value, isGood: action[3] as! Bool)))
            case "attribute":
                let message = try transcriptionMessage(transcriptionMessageId(action[1]), host, account)
                let found: [Any] = message.attributes.compactMap { attribute -> Any? in
                    guard let attribute = attribute as? AudioTranscriptionMessageAttribute else {
                        return nil
                    }
                    return [attribute.id, attribute.text, attribute.isPending, attribute.didRate,
                        attribute.error.map { $0.rawValue as Any } ?? NSNull(),
                        attribute.timestamps.map { [$0.offset, $0.milliseconds] }] as [Any]
                }
                let forwardAuthor: Any = message.forwardInfo?.author.map { $0.id.toInt64() as Any } ?? NSNull()
                trace.append([found, message.text, forwardAuthor] as [Any])
            case "setTrial":
                let cooldown = (action[1] as? NSNumber)?.int32Value
                let remaining = (action[2] as! NSNumber).int32Value
                try host.first(account.postbox.transaction { transaction in
                    _internal_updateAudioTranscriptionTrialState(transaction: transaction) { _ in
                        AudioTranscription.TrialState(cooldownUntilTime: cooldown, remainingCount: remaining)
                    }
                })
            case "trial":
                let state = try transcriptionTrial(host, account)
                trace.append(state.map { [$0.cooldownUntilTime.map { $0 as Any } ?? NSNull(), $0.remainingCount] as [Any] as Any } ?? NSNull())
            case "trialIn":
                let state = try XCTUnwrapValue(try transcriptionTrial(host, account))
                let remainingSeconds = try XCTUnwrapValue(state.cooldownUntilTime) - Int32(Date().timeIntervalSince1970)
                trace.append([(remainingSeconds + 50) / 100 * 100, state.remainingCount])
            case "derive":
                let value = (action[3] as? NSNumber).map { CodableEntry(TranscriptionDerivedValue(value: $0.int32Value))! }
                trace.append(try host.terminal(messages.storeLocallyDerivedData(messageId: transcriptionMessageId(action[1]),
                    key: action[2] as! String, value: value)))
            case "derived":
                let message = try transcriptionMessage(transcriptionMessageId(action[1]), host, account)
                let attribute = message.attributes.compactMap { $0 as? DerivedDataMessageAttribute }.first
                trace.append(attribute.map { attribute in
                    attribute.data.keys.sorted().map { key in
                        [key, attribute.data[key]!.get(TranscriptionDerivedValue.self)!.value] as [Any]
                    } as Any
                } ?? NSNull())
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

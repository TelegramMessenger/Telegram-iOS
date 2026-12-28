#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

#if os(macOS)
private func z9Collect<T, E>(_ signal: Signal<T, E>, timeout: TimeInterval = 15) throws -> (values: [T], error: E?) {
    let values = Atomic<[T]>(value: [])
    let failure = Atomic<E?>(value: nil)
    let finished = Atomic<Bool>(value: false)
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [value] }
    }, error: { error in
        _ = failure.swap(error)
        _ = finished.swap(true)
    }, completed: {
        _ = finished.swap(true)
    })
    defer { disposable.dispose() }
    let deadline = Date().addingTimeInterval(timeout)
    while !finished.with({ $0 }) && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    }
    guard finished.with({ $0 }) else {
        throw CocoaError(.userCancelled)
    }
    return (values.with { $0 }, failure.with { $0 })
}

private func z9Enqueue(_ engine: ScriptedEngine, _ replies: [String: [Any]]) {
    for (method, items) in replies {
        engine.enqueue(method, items.map { item in
            if let text = item as? String {
                return .error(text)
            }
            let bytes = (item as! [NSNumber]).map { $0.uint8Value }
            return .value(Data(bytes))
        })
    }
}

func observeLinkedZ9Transcription(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "updates":
        let rawList = input["updates"] as! [[NSNumber]]
        let updates: [Api.Update] = try rawList.map { row in
            let data = Data(row.map { $0.uint8Value })
            guard let parsed = Api.parse(TelegramApi.Buffer(data: data)) as? Api.Update else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return parsed
        }
        return audioFileTranscriptionsFromUpdates(updates).map { item -> [Any] in
            [item.id, item.text, item.isPending]
        }
    case "transcribe":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            if let replies = input["replies"] as? [String: [Any]] {
                z9Enqueue(engine, replies)
            }
            if let initialCooldown = (input["initialCooldown"] as? NSNumber)?.int32Value {
                _ = try host.terminal(account.postbox.transaction { tx in
                    _internal_updateAudioTranscriptionTrialState(transaction: tx) { _ in
                        AudioTranscription.TrialState(cooldownUntilTime: initialCooldown, remainingCount: 0)
                    }
                })
            }
            let header = input["header"] as! String
            let padding = (input["padding"] as? NSNumber)?.intValue ?? 0
            let duration = (input["duration"] as! NSNumber).doubleValue
            let data = Data(header.utf8) + Data(count: padding)
            let answer = try z9Collect(TelegramEngine(account: account).messages.transcribeAudioFile(data: data, duration: duration))
            let trial = try host.first(account.postbox.transaction { tx -> AudioTranscription.TrialState in
                tx.getPreferencesEntry(key: PreferencesKeys.audioTranscriptionTrialState)?.get(AudioTranscription.TrialState.self) ?? .defaultValue
            })
            result["values"] = answer.values.map { [$0.id, $0.text, $0.isPending] as [Any] }
            result["error"] = answer.error.map { String(describing: $0) } ?? NSNull()
            result["remainingCount"] = trial.remainingCount
            result["hasCooldown"] = trial.cooldownUntilTime != nil
            result["cooldownUntilTime"] = trial.cooldownUntilTime ?? NSNull()
            result["uploadParts"] = engine.payloads("upload.saveFilePart").count
            result["rpcCalls"] = engine.payloads("messages.transcribeAudioFile").count
        }
        return result
    case "languages":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            if let replies = input["replies"] as? [String: [Any]] {
                z9Enqueue(engine, replies)
            }
            let peerKind = input["peerKind"] as! String
            let peerId: EnginePeer.Id?
            switch peerKind {
            case "secret":
                peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(10))
            case "user":
                let uid = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
                _ = try host.terminal(account.postbox.transaction { tx in
                    let user = TelegramUser(
                        id: uid,
                        accessHash: .personal(777),
                        firstName: "Alice",
                        lastName: nil,
                        username: nil,
                        phone: nil,
                        photo: [],
                        botInfo: nil,
                        restrictionInfo: nil,
                        flags: [],
                        emojiStatus: nil,
                        usernames: [],
                        storiesHidden: nil,
                        nameColor: nil,
                        backgroundEmojiId: nil,
                        profileColor: nil,
                        profileBackgroundEmojiId: nil,
                        subscriberCount: nil,
                        verificationIconFileId: nil
                    )
                    updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                })
                peerId = uid
            default:
                peerId = nil
            }
            let answer = try z9Collect(TelegramEngine(account: account).messages.getTranscriptionLanguages(peerId: peerId))
            result["langs"] = answer.values.first ?? []
            result["rpcCalls"] = engine.payloads("messages.getTranscriptionLangs").count
            result["payloads"] = engine.payloads("messages.getTranscriptionLangs").map { Array($0) }
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#else
func observeLinkedZ9Transcription(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return NSNull()
}
#endif
#endif

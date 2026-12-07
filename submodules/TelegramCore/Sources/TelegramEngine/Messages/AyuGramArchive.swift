import Foundation
import Postbox
import SwiftSignalKit

// Separate from upstream and TelegramUIPreferences' small numeric key ranges.
private let ayuGramArchiveKey = applicationSpecificPreferencesKey(0x415955)

func ayuGramArchiveMessages(transaction: Transaction, ids: [MessageId], kind: AyuGramArchiveRecord.Kind) {
    let feature: AyuGramFeature = kind == .deleted ? .antiDelete : .antiEdit
    guard AyuGramFeatures.isEffective(feature) else { return }
    var state = transaction.getPreferencesEntry(key: ayuGramArchiveKey)?.get(AyuGramArchiveState.self) ?? AyuGramArchiveState()
    let previous = state
    for id in ids {
        // Secret chats and ephemeral media keep their original lifetime semantics.
        guard id.namespace == Namespaces.Message.Cloud,
              id.peerId.namespace != Namespaces.Peer.SecretChat,
              let message = transaction.getMessage(id), !message.text.isEmpty,
              !message.containsSecretMedia,
              !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) else {
            continue
        }
        state.append(AyuGramArchiveRecord(
            peerId: id.peerId.toInt64(), messageId: id.id, timestamp: message.timestamp,
            capturedAt: Int32(clamping: Int64(Date().timeIntervalSince1970)),
            chatTitle: transaction.getPeer(id.peerId)?.debugDisplayTitle ?? "\(id.peerId.toInt64())",
            author: message.author?.debugDisplayTitle ?? "",
            text: message.text, kind: kind
        ))
    }
    if state != previous {
        transaction.setPreferencesEntry(key: ayuGramArchiveKey, value: PreferencesEntry(state))
    }
}

func _internal_ayuGramArchive(postbox: Postbox) -> Signal<[AyuGramArchiveRecord], NoError> {
        return postbox.preferencesView(keys: [ayuGramArchiveKey])
        |> map { view in
            let state = view.values[ayuGramArchiveKey]?.get(AyuGramArchiveState.self) ?? AyuGramArchiveState()
            return Array(state.records.reversed())
        }
        |> distinctUntilChanged
}

extension TelegramEngine.Messages {
    public func ayuGramArchive() -> Signal<[AyuGramArchiveRecord], NoError> {
        return _internal_ayuGramArchive(postbox: self.account.postbox)
    }

    public func clearAyuGramArchive() -> Signal<Void, NoError> {
        return self.account.postbox.transaction { transaction in
            transaction.setPreferencesEntry(key: ayuGramArchiveKey, value: nil)
        }
    }
}

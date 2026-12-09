import Foundation
import Postbox
import SwiftSignalKit

private let ayuGramObservationsKey = applicationSpecificPreferencesKey(0x415956)

func ayuGramRecordObservation(transaction: Transaction, peerId: PeerId, kind: String, messageId: Int32 = 0, timestamp: Int32?, approximate: Bool) {
    let feature: AyuGramFeature = kind == "read" ? .saveReadDates : .saveLastOnline
    guard AyuGramFeatures.isEnabled(feature), peerId.namespace != Namespaces.Peer.SecretChat,
          AyuGramFeatures.savesChat(peerId.toInt64()) else { return }
    let now = Int32(clamping: Int64(Date().timeIntervalSince1970))
    let time = min(timestamp ?? now, now)
    guard time > 0 else { return }
    var state = transaction.getPreferencesEntry(key: ayuGramObservationsKey)?.get(AyuGramObservationState.self) ?? AyuGramObservationState()
    let previous = state
    state.append(AyuGramObservationRecord(peerId: peerId.toInt64(), title: transaction.getPeer(peerId)?.debugDisplayTitle ?? String(peerId.toInt64()), kind: kind, messageId: messageId, timestamp: time, observedAt: now, approximate: approximate))
    if state != previous { transaction.setPreferencesEntry(key: ayuGramObservationsKey, value: PreferencesEntry(state)) }
}

extension TelegramEngine.Messages {
    public func ayuGramObservations() -> Signal<[AyuGramObservationRecord], NoError> {
        return self.account.postbox.preferencesView(keys: [ayuGramObservationsKey])
        |> map { view in
            return Array((view.values[ayuGramObservationsKey]?.get(AyuGramObservationState.self)?.records ?? []).reversed())
        }
        |> distinctUntilChanged
    }

    public func clearAyuGramObservations() -> Signal<Void, NoError> {
        return self.account.postbox.transaction { transaction in
            transaction.setPreferencesEntry(key: ayuGramObservationsKey, value: nil)
        }
    }

    public func exportAyuGramData() -> Signal<URL?, NoError> {
        let folder = AyuGramAttachmentStore.folder(basePath: self.account.postbox.mediaBox.basePath)
        return combineLatest(self.ayuGramArchive() |> take(1), self.ayuGramObservations() |> take(1))
        |> mapToSignal { messages, observations in
            return Signal { subscriber in
                AyuGramAttachmentStore.queue.async {
                    do {
                        let snapshot = AyuGramDataExport(formatVersion: 1, exportedAt: Int64(Date().timeIntervalSince1970), messages: messages, observations: observations, attachments: AyuGramAttachmentStore.files(folder: folder))
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AyuGram-" + UUID().uuidString, isDirectory: true)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let url = directory.appendingPathComponent("AyuGram-Archive.json")
                        try encoder.encode(snapshot).write(to: url, options: .atomic)
                        subscriber.putNext(url)
                    } catch {
                        subscriber.putNext(nil)
                    }
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }
}

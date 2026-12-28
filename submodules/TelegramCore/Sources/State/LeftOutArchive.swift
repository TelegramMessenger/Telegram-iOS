import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// A chat list's hole at its very top, as the seed configuration and the account reset add it.
let topChatListHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

/// The archive after its first page was left out of the main list's (`folderPageLeftOutAfterServerErrors`), or of the first
/// launch's batch. It has no chat then, so the main list has no row for it and no view shows its hole: the archive would
/// stay away for good. `managedChatListHoles` therefore asks for it apart, also after a restart (the note is stored), until
/// the server answers, and only then has its hole filled. An archive the server answered is never asked for here.
enum LeftOutArchive {
    /// Not left out: its hole is filled as every hole.
    case no
    /// The server has not answered yet. Nothing else asks for its hole: a hole's fill would repeat the failing request much
    /// more often.
    case waiting
    /// The server answers the request of its hole's page again.
    case answers
}

private struct LeftOutArchiveNote: Codable, Equatable {
}

/// Notes in the page's own write whether the archive's first page was left out of it.
func noteArchivePage(transaction: Transaction, leftOut: Bool) {
    if leftOut != (transaction.getPreferencesEntry(key: PreferencesKeys.leftOutArchive) != nil) {
        transaction.setPreferencesEntry(key: PreferencesKeys.leftOutArchive, value: leftOut ? PreferencesEntry(LeftOutArchiveNote()) : nil)
    }
}

/// `pause`: the seconds before the first request; each later pause is longer by it, up to `maxPause`.
func leftOutArchive(postbox: Postbox, network: Network, pause: Double = 30.0, maxPause: Double = 300.0) -> Signal<LeftOutArchive, NoError> {
    let noteKey: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.leftOutArchive]))
    return postbox.combinedView(keys: [noteKey])
    |> map { views -> Bool in
        return (views.views[noteKey] as? PreferencesView)?.values[PreferencesKeys.leftOutArchive] != nil
    }
    |> distinctUntilChanged
    |> mapToSignal { isLeftOut -> Signal<LeftOutArchive, NoError> in
        guard isLeftOut else {
            return .single(.no)
        }
        let limit = chatListPageLimit(location: .group(Namespaces.PeerGroup.archive), upperBound: topChatListHole.index)
        let request = network.request(Api.functions.messages.getDialogs(flags: 1 << 1, folderId: Namespaces.PeerGroup.archive.rawValue, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: limit, hash: 0), failOnServerErrors: true)
        |> map { _ -> LeftOutArchive in
            return .answers
        }
        |> retry(retryOnError: { _ in true }, delayIncrement: pause, maxDelay: maxPause, maxRetries: nil, onQueue: .concurrentDefaultQueue())
        |> `catch` { _ -> Signal<LeftOutArchive, NoError> in
            return .complete()
        }
        |> delay(pause, queue: .concurrentDefaultQueue())
        return .single(.waiting) |> then(request)
    }
}

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class X6AccountPeer: Peer {
    let id: PeerId
    var indexName: PeerIndexNameRepresentation { .title(title: "x6", addressNames: []) }
    var associatedPeerId: PeerId? { nil }
    var notificationSettingsPeerId: PeerId? { nil }
    var associatedMediaIds: [MediaId]? { nil }
    var timeoutAttribute: UInt32? { nil }
    init(_ id: PeerId) { self.id = id }
    init(decoder: PostboxDecoder) { self.id = PeerId(0) }
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(_ other: Peer) -> Bool { false }
}

private struct X6AccountContent: PostboxCoding {
    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(0, forKey: "r") }
}

private func x6AccountPeerId(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId {
    PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
}

private func x6AccountBytes(_ value: TypeConstructorDescription) -> Data {
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData()
}

private func x6AccountSpin() {
    let deadline = Date(timeIntervalSinceNow: 20)
    while Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
    }
}

private func x6AccountSecretChat() -> TelegramSecretChat {
    TelegramSecretChat(id: x6AccountPeerId(Namespaces.Peer.SecretChat, 9), creationDate: 1, regularPeerId: x6AccountPeerId(Namespaces.Peer.CloudUser, 5), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
}

private func x6AccountUpload(_ account: Account, peer: Peer, photo: Bool, sizes: [Int: Data]) -> Disposable {
    let uploaded: Signal<UploadedPeerPhotoData, NoError>? = photo ? .single(UploadedPeerPhotoData.withResource(LocalFileMediaResource(fileId: 1))) : nil
    return _internal_updatePeerPhotoInternal(postbox: account.postbox, network: account.network, stateManager: nil, accountPeerId: account.peerId, peer: .single(peer), photo: uploaded, video: nil, videoStartTimestamp: nil, mapResourceToAvatarSizes: { _, _ in .single(sizes) }).start()
}

func observeLinkedX6AccountTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let item = try XCTUnwrap(input["case"] as? String)
    try host.withAccount { account, engine in
        let postbox = account.postbox
        let secretId = x6AccountPeerId(Namespaces.Peer.SecretChat, 9)
        let userId = x6AccountPeerId(Namespaces.Peer.CloudUser, 5)
        func transact(_ body: @escaping (Transaction) -> Void) throws {
            _ = try host.first(postbox.transaction { transaction -> Bool in
                body(transaction)
                return true
            })
        }
        func update(_ id: PeerId) throws {
            try transact { transaction in
                updatePeersCustom(transaction: transaction, peers: [X6AccountPeer(id)], update: { _, updated in updated })
            }
        }
        var disposable: Disposable?
        switch item {
        case "secret_peer":
            try transact { maybeReadSecretOutgoingMessage(transaction: $0, index: MessageIndex(id: MessageId(peerId: userId, namespace: Namespaces.Message.Local, id: 1), timestamp: 1)) }
        case "secret_namespace":
            try transact { maybeReadSecretOutgoingMessage(transaction: $0, index: MessageIndex(id: MessageId(peerId: secretId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1)) }
        case "actions_peer":
            try transact { applySecretOutgoingMessageReadActions(transaction: $0, id: MessageId(peerId: userId, namespace: Namespaces.Message.Local, id: 1), beginCountdownAt: 1) }
        case "actions_namespace":
            try transact { applySecretOutgoingMessageReadActions(transaction: $0, id: MessageId(peerId: secretId, namespace: Namespaces.Message.Cloud, id: 1), beginCountdownAt: 1) }
        case "peers_group":
            try update(x6AccountPeerId(Namespaces.Peer.CloudGroup, 6))
        case "peers_channel":
            try update(x6AccountPeerId(Namespaces.Peer.CloudChannel, 7))
        case "peers_secret":
            try update(secretId)
        case "peers_other":
            try update(x6AccountPeerId(PeerId.Namespace._internalFromInt32Value(6), 8))
        case "stickers":
            disposable = _internal_removeStickerPacksInteractively(postbox: postbox, ids: [ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 1), ItemCollectionId(namespace: Namespaces.ItemCollection.CloudMaskPacks, id: 2)], option: .delete).start()
        case "resource_custom":
            let fetch = EngineMediaResource.Fetch {
                .single(.progressUpdated(0.5))
            }
            disposable = TelegramEngine(account: account).resources.custom(id: "x6", fetch: fetch).start()
        case "cancel":
            TelegramEngine(account: account).resources.cancelAllFetches(id: "x6")
        case "secure":
            engine.enqueue("help.getPassportConfig", [.value(x6AccountBytes(Api.help.PassportConfig.passportConfigNotModified))])
            disposable = secureIdConfiguration(postbox: postbox, network: account.network).start()
        case "address":
            let theme = TelegramTheme(id: 1, accessHash: 2, slug: "x6", emoticon: nil, title: "x6", file: nil, settings: nil, isCreator: true, isDefault: false, installCount: nil)
            disposable = _internal_updateAddressName(account: account, domain: .theme(theme), name: nil).start()
        case "dialogs_folder":
            let peer = Api.InputPeer.inputPeerUser(.init(userId: 50, accessHash: 1))
            let filter = Api.DialogFilter.dialogFilter(.init(flags: 1, id: 2, title: .textWithEntities(.init(text: "x6", entities: [])), emoticon: nil, color: nil, pinnedPeers: [peer], includePeers: [], excludePeers: []))
            let folder = Api.Folder.folder(.init(flags: 0, id: 1, title: "x6", photo: nil))
            let dialog = Api.Dialog.dialogFolder(.init(flags: 0, folder: folder, peer: .peerUser(.init(userId: 50)), topMessage: 0, unreadMutedPeersCount: 0, unreadUnmutedPeersCount: 0, unreadMutedMessagesCount: 0, unreadUnmutedMessagesCount: 0))
            engine.enqueue("messages.getDialogFilters", [.value(x6AccountBytes(Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: [filter]))))])
            engine.enqueue("users.getUsers", [.value(wireVector([]))])
            engine.enqueue("messages.getPeerDialogs", [.value(x6AccountBytes(Api.messages.PeerDialogs.peerDialogs(.init(flags: 0, topics: nil, dialogs: [dialog], messages: [], chats: [], users: [], state: .state(.init(pts: 1, qts: 1, date: 1, seq: 1, unreadCount: 0))))))])
            let encoder = PostboxEncoder()
            encoder.encodeObject(X6AccountContent(), forKey: "c")
            disposable = (postbox.transaction { transaction -> Signal<Never, NoError> in
                synchronizeChatListFilters(transaction: transaction, accountPeerId: account.peerId, postbox: postbox, network: account.network, operation: SynchronizeChatListFiltersOperation(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset())), channelStates: .written)
            }
            |> switchToLatest).start()
        case "photo_upload":
            disposable = x6AccountUpload(account, peer: x6AccountSecretChat(), photo: true, sizes: [:])
        case "photo_remove":
            disposable = x6AccountUpload(account, peer: x6AccountSecretChat(), photo: false, sizes: [:])
        case "photo_sizes":
            let chat = Api.Chat.chat(.init(flags: 0, id: 6, title: "x6", photo: .chatPhotoEmpty, participantsCount: 1, date: 1, version: 1, migratedTo: nil, adminRights: nil, defaultBannedRights: nil))
            engine.enqueue("messages.editChatPhoto", [.value(x6AccountBytes(Api.Updates.updates(.init(updates: [], users: [], chats: [chat], date: 1, seq: 0))))])
            let group = try XCTUnwrap(parseTelegramGroupOrChannel(chat: chat))
            disposable = x6AccountUpload(account, peer: group, photo: true, sizes: [5: Data([1])])
        case "mark_read":
            engine.enqueue("messages.getDialogUnreadMarks", [.value(wireVector([x6AccountBytes(Api.DialogPeer.dialogPeerFolder(.init(folderId: 1)))]))])
            disposable = _internal_markAllChatsAsRead(postbox: postbox, network: account.network, stateManager: account.stateManager).start()
        case "live":
            try host.seedUsers([5], in: account)
            try transact { transaction in
                let map = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)
                let message = StoreMessage(id: MessageId(peerId: userId, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [.liveLocation], globalTags: [], localTags: [], forwardInfo: nil, authorId: userId, text: "", attributes: [], media: [map])
                let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            }
            disposable = _internal_topPeerActiveLiveLocationMessages(viewTracker: account.viewTracker, accountPeerId: account.peerId, peerId: userId).start()
        case "resale":
            let context = ResaleGiftsContext(account: account, source: .collection(giftId: 1), forCrafting: false, initialSorting: .valueDescending)
            disposable = context.state.start()
        case "group":
            let participants = GroupCallParticipantsContext.State(participants: [], nextParticipantsFetchOffset: nil, adminIds: [], isCreator: true, defaultParticipantsAreMuted: .init(isMuted: false, canChange: true), messagesAreEnabled: .init(isEnabled: true, canChange: true, sendPaidMessagesStars: nil), sortAscending: true, recordingStartTimestamp: nil, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, totalCount: 0, isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, sendPaidMessagesStars: nil, defaultSendAs: nil, version: 1)
            let context = GroupCallParticipantsContext(account: account, peerId: userId, myPeerId: account.peerId, id: 900, reference: .id(id: 900, accessHash: 901), state: participants, previousServiceState: nil, e2eContext: nil)
            let participant = GroupCallParticipantsContext.Update.StateUpdate.ParticipantUpdate(peerId: x6AccountPeerId(Namespaces.Peer.CloudUser, 77), ssrc: nil, videoDescription: nil, presentationDescription: nil, joinTimestamp: 1, activityTimestamp: nil, raiseHandRating: nil, muteState: nil, participationStatusChange: .joined, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil, isMin: false)
            context.addUpdates(updates: [.state(update: .init(participantUpdates: [participant], version: 2, removePendingMuteStates: []))])
            x6AccountSpin()
        case "password":
            let algorithm = Api.PasswordKdfAlgo.passwordKdfAlgoUnknown
            let password = Api.account.Password.password(.init(flags: 0, currentAlgo: nil, srpB: nil, srpId: nil, hint: nil, emailUnconfirmedPattern: nil, newAlgo: algorithm, newSecureAlgo: .securePasswordKdfAlgoSHA512(.init(salt: Buffer(data: Data([1])))), secureRandom: Buffer(data: Data([2])), pendingResetDate: nil, loginEmailPattern: nil))
            engine.enqueue("account.getPassword", [.value(x6AccountBytes(password))])
            disposable = _internal_twoStepAuthData(account.network).start()
        default:
            return
        }
        x6AccountSpin()
        disposable?.dispose()
    }
    return "no trap: \(item)"
}
#endif

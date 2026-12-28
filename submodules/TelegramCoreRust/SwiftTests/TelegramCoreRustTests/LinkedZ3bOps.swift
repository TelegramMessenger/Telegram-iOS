#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class Z3bOpsOwner {}

private func z3bOpsWait(_ condition: () throws -> Bool, timeout: TimeInterval = 20.0) throws -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try condition() {
            return true
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return try condition()
}

private func z3bOpsNilRefFile(id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
        partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 100, size: 64, fileReference: nil, fileName: "f.webp"),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "image/webp",
        size: 64,
        attributes: [],
        alternativeRepresentations: []
    )
}

private func z3bOpsCountEntries(postbox: Postbox, host: OfflineAccountCase, peerId: PeerId, tag: PeerOperationLogTag) throws -> Int {
    try host.first(postbox.transaction { tx -> Int in
        var count = 0
        tx.operationLogEnumerateEntries(peerId: peerId, tag: tag, { _ in
            count += 1
            return true
        })
        return count
    })
}

private func z3bOpsMakeManager(basePath: String) -> AccountManager<TelegramAccountManagerTypes> {
    AccountManager<TelegramAccountManagerTypes>(
        basePath: basePath,
        isTemporary: true,
        isReadOnly: false,
        useCaches: false,
        removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
    )
}

func observeLinkedZ3bOps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op = input["op"] as! String
    switch op {
    case "app_changelog":
        var emitted = false
        var completed = false
        try host.withAccount { account, _ in
            let sub = managedAppChangelog(postbox: account.postbox, network: account.network, stateManager: account.stateManager, appVersion: "1.0").start(next: { _ in
                emitted = true
            }, completed: {
                completed = true
            })
            sub.dispose()
        }
        return ["emitted": emitted, "completed": completed]

    case "app_log_collection":
        let owner = Z3bOpsOwner()
        let denied = try host.terminal(AppLogEventCollection.request(owner: owner, identifiers: ["missing-id"]) {
            .single(())
        })
        var purged = 0
        let ctx = AppLogEventCollection.makeContext(owner: owner, purge: { purged += 1 })
        var produced = false
        let invalidatedDuringProduce = try host.terminal(AppLogEventCollection.request(owner: owner, identifiers: [ctx.identifier]) {
            produced = true
            ctx.invalidate()
            return .single(())
        })
        return [
            "deniedCompleted": denied,
            "produced": produced,
            "invalidatedCompleted": invalidatedDuringProduce,
            "purged": purged
        ]

    case "app_log_send_describe":
        var logged: [String] = []
        let prevTags = Logger.shared.tapTags
        let prevTap = Logger.shared.tap
        Logger.shared.tapTags = ["SynchronizeAppLogEvents"]
        Logger.shared.tap = { _, msg in logged.append(msg) }
        defer {
            Logger.shared.tapTags = prevTags
            Logger.shared.tap = prevTap
        }
        try host.withAccount { account, engine in
            engine.enqueue("help.saveAppLog", [.rpcError(400, "BAD_REQUEST")])
            _ = try host.terminal(sendAppLogEvents(network: account.network, events: []))
        }
        return ["hasDescribe": logged.contains(where: { $0.contains("help.saveAppLog (0 events)") })]

    case "emoji_keywords_describe_and_foreign":
        var logged: [String] = []
        let prevTags = Logger.shared.tapTags
        let prevTap = Logger.shared.tap
        Logger.shared.tapTags = ["SynchronizeEmojiKeywords"]
        Logger.shared.tap = { _, msg in logged.append(msg) }
        defer {
            Logger.shared.tapTags = prevTags
            Logger.shared.tap = prevTap
        }
        var settled = false
        try host.withAccount { account, engine in
            engine.enqueue("messages.getEmojiKeywordsDifference", [.rpcError(400, "LANG_CODE_INVALID")])
            engine.enqueue("messages.getEmojiKeywords", [.rpcError(400, "LANG_CODE_INVALID")])
            let peerId = PeerId(0)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeEmojiKeywords, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeLocalizationUpdatesOperation())
                tx.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeEmojiKeywords, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeEmojiKeywordsOperation(inputLanguageCode: "en", languageCode: "en", fromVersion: 1))
                tx.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeEmojiKeywords, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeEmojiKeywordsOperation(inputLanguageCode: "de", languageCode: nil, fromVersion: nil))
            })
            let sub = managedSynchronizeEmojiKeywordsOperations(postbox: account.postbox, network: account.network, stateManager: nil).start()
            defer { sub.dispose() }
            settled = try z3bOpsWait {
                try z3bOpsCountEntries(postbox: account.postbox, host: host, peerId: peerId, tag: OperationLogTags.SynchronizeEmojiKeywords) == 0
            }
        }
        return [
            "settled": settled,
            "hasDiffDescribe": logged.contains(where: { $0.contains("messages.getEmojiKeywordsDifference en") }),
            "hasFullDescribe": logged.contains(where: { $0.contains("messages.getEmojiKeywords de") })
        ]

    case "foreign_op_entries_legacy":
        var settledAll = false
        try host.withAccount { account, _ in
            let peerId = PeerId(0)
            let foreign = SynchronizeAutosaveItemOperation(messageId: MessageId(peerId: PeerId(1), namespace: 0, id: 1), mediaId: MediaId(namespace: 0, id: 1))
            let tags: [PeerOperationLogTag] = [
                OperationLogTags.SynchronizeLocalizationUpdates,
                OperationLogTags.SynchronizeConsumeMessageContents,
                OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen,
                OperationLogTags.SynchronizeSavedGifs,
                OperationLogTags.SynchronizeSavedStickers
            ]
            _ = try host.first(account.postbox.transaction { tx -> Void in
                for tag in tags {
                    tx.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: foreign)
                }
            })
            let manager = z3bOpsMakeManager(basePath: account.basePath + "/z3b-legacy-mgr")
            defer { host.drainManager(manager) }
            let reval = MediaReferenceRevalidationContext()
            let legacyState = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .old)
            let subs = DisposableSet()
            subs.add(managedLocalizationUpdatesOperations(accountManager: manager, postbox: account.postbox, network: account.network, stateManager: nil).start())
            subs.add(managedSynchronizeConsumeMessageContentOperations(postbox: account.postbox, network: account.network, stateManager: legacyState).start())
            subs.add(managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: account.postbox, network: account.network, stateManager: nil).start())
            subs.add(managedSynchronizeSavedGifsOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: reval, stateManager: nil).start())
            subs.add(managedSynchronizeSavedStickersOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: reval, stateManager: nil).start())
            defer { subs.dispose() }
            settledAll = try z3bOpsWait {
                for tag in tags {
                    if try z3bOpsCountEntries(postbox: account.postbox, host: host, peerId: peerId, tag: tag) != 0 {
                        return false
                    }
                }
                return true
            }
        }
        return ["settled": settledAll]

    case "foreign_op_entries_core":
        var settledAll = false
        try host.withAccount { account, engine in
            engine.enqueue("updates.getDifference", [.value(wireWords(0x5d75a138, 7200, 0))])
            let peerId = PeerId(0)
            let foreign = SynchronizeAutosaveItemOperation(messageId: MessageId(peerId: PeerId(1), namespace: 0, id: 1), mediaId: MediaId(namespace: 0, id: 1))
            let tags: [PeerOperationLogTag] = [
                OperationLogTags.SynchronizeLocalizationUpdates,
                OperationLogTags.SynchronizeSavedGifs,
                OperationLogTags.SynchronizeSavedStickers
            ]
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: .init(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                for tag in tags {
                    tx.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: foreign)
                }
            })
            let manager = z3bOpsMakeManager(basePath: account.basePath + "/z3b-core-mgr")
            defer { host.drainManager(manager) }
            let coreState = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
            coreState.reset()
            let reval = MediaReferenceRevalidationContext()
            let subs = DisposableSet()
            subs.add(managedLocalizationUpdatesOperations(accountManager: manager, postbox: account.postbox, network: account.network, stateManager: coreState).start())
            subs.add(managedSynchronizeSavedGifsOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: reval, stateManager: coreState).start())
            subs.add(managedSynchronizeSavedStickersOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: reval, stateManager: coreState).start())
            defer { subs.dispose() }
            settledAll = try z3bOpsWait {
                for tag in tags {
                    if try z3bOpsCountEntries(postbox: account.postbox, host: host, peerId: peerId, tag: tag) != 0 {
                        return false
                    }
                }
                return true
            }
        }
        return ["settled": settledAll]

    case "revalidation_nil_file_reference":
        var settledAll = false
        var gifCalls = 0
        var stickerCalls = 0
        var recentCalls = 0
        try host.withAccount { account, engine in
            let gifFile = z3bOpsNilRefFile(id: 501)
            let stickerFile = z3bOpsNilRefFile(id: 502)
            let recentFile = z3bOpsNilRefFile(id: 503)
            let peerId = PeerId(0)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, item: OrderedItemListEntry(id: RecentMediaItemId(gifFile.fileId).rawValue, contents: CodableEntry(RecentMediaItem(gifFile))!), removeTailIfCountExceeds: nil)
                tx.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, item: OrderedItemListEntry(id: RecentMediaItemId(stickerFile.fileId).rawValue, contents: CodableEntry(SavedStickerItem(file: stickerFile, stringRepresentations: []))!), removeTailIfCountExceeds: nil)
                tx.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, item: OrderedItemListEntry(id: RecentMediaItemId(recentFile.fileId).rawValue, contents: CodableEntry(RecentMediaItem(recentFile))!), removeTailIfCountExceeds: nil)

                tx.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeSavedGifs, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedGifsOperation(content: .add(id: 501, accessHash: 601, fileReference: .savedGif(media: gifFile))))
                tx.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeSavedStickers, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedStickersOperation(content: .add(id: 502, accessHash: 602, fileReference: .savedSticker(media: stickerFile))))
                tx.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeRecentlyUsedStickers, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeRecentlyUsedMediaOperation(content: .add(id: 503, accessHash: 603, fileReference: .recentSticker(media: recentFile))))
            })
            engine.enqueue("messages.getSavedGifs", [.value(wireWords(0xe8025ca2))])
            engine.enqueue("messages.getFavedStickers", [.value(wireWords(0x9e8fa6d3))])
            engine.enqueue("messages.getRecentStickers", [.value(wireWords(0x0b17f890))])

            let reval = MediaReferenceRevalidationContext()
            let subs = DisposableSet()
            subs.add(managedSynchronizeSavedGifsOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: reval, stateManager: nil).start())
            subs.add(managedSynchronizeSavedStickersOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: reval, stateManager: nil).start())
            subs.add(managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, category: .stickers, revalidationContext: reval, stateManager: nil).start())
            defer { subs.dispose() }
            let tags = [OperationLogTags.SynchronizeSavedGifs, OperationLogTags.SynchronizeSavedStickers, OperationLogTags.SynchronizeRecentlyUsedStickers]
            settledAll = try z3bOpsWait {
                for tag in tags {
                    if try z3bOpsCountEntries(postbox: account.postbox, host: host, peerId: peerId, tag: tag) != 0 {
                        return false
                    }
                }
                return true
            }
            gifCalls = engine.payloads("messages.getSavedGifs").count
            stickerCalls = engine.payloads("messages.getFavedStickers").count
            recentCalls = engine.payloads("messages.getRecentStickers").count
        }
        return ["settled": settledAll, "gif": gifCalls, "sticker": stickerCalls, "recent": recentCalls]

    case "global_notifications_edge":
        var keptUpdatedPending = false
        try host.withAccount { account, engine in
            let fetchSub = managedGlobalNotificationSettings(postbox: account.postbox, network: account.network, fetches: false).start()
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: PreferencesEntry(AppConfiguration(data: nil, hash: 1)))
            })
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: nil)
            })
            fetchSub.dispose()

            let gate = DispatchGroup()
            gate.enter()
            engine.enqueue("account.updateNotifySettings", [
                .after(gate, delay: .milliseconds(0), wireWords(0x997275b5)),
                .value(wireWords(0x997275b5)),
                .value(wireWords(0x997275b5)),
                .value(wireWords(0x997275b5)),
                .value(wireWords(0x997275b5)),
                .value(wireWords(0x997275b5))
            ])
            engine.enqueue("account.setContactSignUpNotification", [.value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            engine.enqueue("account.setReactionsNotifySettings", [.rpcError(400, "SKIP"), .rpcError(400, "SKIP")])

            _ = try host.first(updateGlobalNotificationSettingsInteractively(postbox: account.postbox) { current in
                var updated = current
                updated.contactsJoined = false
                return updated
            })
            let pushSub = managedGlobalNotificationSettings(postbox: account.postbox, network: account.network, fetches: false).start()
            defer { pushSub.dispose() }
            _ = try z3bOpsWait { engine.payloads("account.updateNotifySettings").count >= 3 }
            _ = try host.first(account.postbox.transaction { tx -> Void in
                gate.leave()
                Thread.sleep(forTimeInterval: 0.15)
                tx.updatePreferencesEntry(key: PreferencesKeys.globalNotifications, { current in
                    if let current = current?.get(GlobalNotificationSettings.self) {
                        var updated = current.effective
                        updated.contactsJoined = true
                        return PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: updated, remote: current.remote))
                    }
                    return current
                })
                tx.globalNotificationSettingsUpdated()
            })
            _ = try z3bOpsWait {
                let entry = try host.first(account.postbox.transaction { tx -> GlobalNotificationSettings? in
                    tx.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)
                })
                return entry?.toBeSynchronized == nil && entry?.remote.contactsJoined == true
            }
            let finalEntry = try host.first(account.postbox.transaction { tx -> GlobalNotificationSettings? in
                tx.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)
            })
            keptUpdatedPending = finalEntry?.toBeSynchronized == nil && finalEntry?.remote.contactsJoined == true
        }
        return ["settled": keptUpdatedPending]

    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

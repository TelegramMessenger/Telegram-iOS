#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
import SwiftSignalKit
@testable import TelegramCore

private func linkedStateValues<T: PostboxCoding>(_ input: [String: Any], _ type: T.Type) -> [T] {
    (input["records"] as! [String]).map { T(decoder: linkedDecoder(linkedData($0))) }
}

private func linkedAuthorizedCodec() -> LinkedCodec {
    var codec = linkedPostbox(AuthorizedAccountState.self)
    codec.probe = { value, input in
        let value = value as! AuthorizedAccountState
        let others: [AccountState] = linkedStateValues(input, AuthorizedAccountState.self)
        let unauthorized = UnauthorizedAccountState(isTestingEnvironment: value.isTestingEnvironment, masterDatacenterId: value.masterDatacenterId, contents: .empty)
        return [
            "same": others.map { (value as AccountState) == $0 },
            "foreign": (value as AccountState) == unauthorized,
            "state": value.state.map { $0.description as Any } ?? NSNull()
        ] as [String: Any]
    }
    return codec
}

private func linkedRegularCodec() -> LinkedCodec {
    var codec = linkedPostbox(RegularChatState.self)
    codec.probe = { value, input in
        let value = value as! RegularChatState
        let others = linkedStateValues(input, RegularChatState.self)
        return [
            "same": others.map { [value == $0, value.equals($0)] },
            "foreign": value.equals(ChannelState(pts: 1, invalidatedPts: value.invalidatedPts, synchronizedUntilMessageId: nil)),
            "updated": [value.withUpdatedInvalidatedPts(9), value.withUpdatedInvalidatedPts(nil)].map { linkedHex(linkedRecord($0.encode)) }
        ] as [String: Any]
    }
    return codec
}

private func linkedActionCodec<T: PendingMessageActionData>(_ type: T.Type) -> LinkedCodec {
    var codec = linkedPostbox(type)
    codec.probe = { value, _ in
        let value = value as! T
        let others: [PendingMessageActionData] = [ConsumePersonalMessageAction(), ReadReactionAction(), SendScheduledMessageImmediatelyAction()]
        return others.map { value.isEqual(to: $0) }
    }
    return codec
}

private func linkedMediaCodec<T: Media & Equatable>(_ type: T.Type) -> LinkedCodec {
    var codec = linkedPostbox(type)
    codec.probe = { value, _ in
        let value = value as! T
        let dice = TelegramMediaDice(emoji: "x")
        return [value == value, value.isEqual(to: dice), value.isSemanticallyEqual(to: value), value.isSemanticallyEqual(to: dice)]
    }
    return codec
}

private func linkedStickerCodec() -> LinkedCodec {
    var codec = linkedCodable(SavedStickerItem.self)
    codec.probe = { value, _ in
        let value = value as! SavedStickerItem
        let stored = try AdaptedPostboxEncoder().encode(value)
        let first = try AdaptedPostboxDecoder().decode(SavedStickerItem.self, from: stored)
        let second = try AdaptedPostboxDecoder().decode(SavedStickerItem.self, from: stored)
        return [
            "id": linkedDump(value.file.fileId),
            "reread": linkedDump(first.file.fileId),
            "stable": try AdaptedPostboxEncoder().encode(first) == stored,
            "same": first == second
        ] as [String: Any]
    }
    return codec
}

private func linkedSuggestedCodec() -> LinkedCodec {
    var codec = linkedCodable(SuggestedLocalizationEntry.self)
    codec.probe = { value, input in
        let value = value as! SuggestedLocalizationEntry
        return try (input["records"] as! [String]).map { record in
            value == (try AdaptedPostboxDecoder().decode(SuggestedLocalizationEntry.self, from: linkedData(record)))
        }
    }
    return codec
}

private func linkedStoryOperations(host: OfflineAccountCase) throws -> Any {
    var result: [Int] = []
    try host.withAccount { account, _ in
        result = try host.first(account.postbox.transaction { transaction -> [Int] in
            (0 ..< 2).map { _ in
                _internal_addSynchronizePeerStoriesOperation(peerId: PeerId(1), transaction: transaction)
                var count = 0
                transaction.operationLogEnumerateEntries(peerId: PeerId(1), tag: OperationLogTags.SynchronizePeerStories, { _ in
                    count += 1
                    return true
                })
                return count
            }
        })
    }
    return result
}

private func linkedStateCodecs() -> [String: LinkedCodec] {
    let file = linkedFlat(
        linkedPostbox(TelegramMediaFile.self),
        TelegramCore_TelegramMediaFile.self,
        { (value: TelegramMediaFile, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaFile(flatBuffersObject: $0) }
    )
    let entity = linkedPostbox(MessageTextEntity.self).probing { (value: MessageTextEntity) in
        value.isShownFromSuspiciousPeer
    }
    let status = linkedPostbox(PeerStatusSettings.self).probing { (value: PeerStatusSettings) in
        [CachedUserData().withUpdatedPeerStatusSettings(value).isSuspiciousPeer, CachedUserData().isSuspiciousPeer]
    }
    return [
        "authorized": linkedAuthorizedCodec(),
        "regular": linkedRegularCodec(),
        "consume": linkedActionCodec(ConsumePersonalMessageAction.self),
        "readReaction": linkedActionCodec(ReadReactionAction.self),
        "sendScheduled": linkedActionCodec(SendScheduledMessageImmediatelyAction.self),
        "expired": linkedMediaCodec(TelegramMediaExpiredContent.self),
        "contactMedia": linkedMediaCodec(TelegramMediaContact.self),
        "unsupported": linkedMediaCodec(TelegramMediaUnsupported.self),
        "sticker": linkedStickerCodec(),
        "file": file,
        "entity": entity,
        "status": status,
        "message": linkedCodable(MessageNotificationSettings.self),
        "changelog": linkedCodable(AppChangelogState.self),
        "privacy": linkedCodable(ContentPrivacySettings.self).probing { (value: ContentPrivacySettings) in
            [true, false].map { linkedHex(try! AdaptedPostboxEncoder().encode(value.withUpdatedEnableSecretChatWebpagePreviews($0))) }
        },
        "keyword": linkedPostbox(EmojiKeywordItem.self),
        "suggested": linkedSuggestedCodec(),
        "twoStepToken": linkedCodable(TemporaryTwoStepPasswordToken.self),
        "currentTheme": linkedCodable(ThemeSettings.self),
        "pollOption": linkedPostbox(TelegramMediaPollOption.self),
        "channel": linkedPostbox(TelegramChannel.self).probing { (value: TelegramChannel) in
            value.isEqual(TelegramUser(decoder: linkedDecoder(linkedRecord { _ in })))
        },
        "logging": linkedCodable(LoggingSettings.self).probing { (value: LoggingSettings) in
            let compared = [
                value,
                value.withUpdatedLogToFile(!value.logToFile),
                value.withUpdatedLogToConsole(!value.logToConsole),
                value.withUpdatedRedactSensitiveData(!value.redactSensitiveData)
            ].map { value == $0 }
            return [compared, [
                value.withUpdatedLogToFile(!value.logToFile),
                value.withUpdatedLogToConsole(!value.logToConsole),
                value.withUpdatedRedactSensitiveData(!value.redactSensitiveData)
            ].map { linkedHex(try! AdaptedPostboxEncoder().encode($0)) }] as [Any]
        },
        "storage": linkedCodable(RemoteStorageConfiguration.self),
        "wallpapers": linkedCodable(WallpapersState.self).probing { (value: WallpapersState) in
            [value == WallpapersState.default, linkedHex(try! AdaptedPostboxEncoder().encode(WallpapersState.default))] as [Any]
        }
    ]
}

private func linkedMediaDrafts(_ cases: [[Any]], host: OfflineAccountCase) throws -> Any {
    var result: [Any] = []
    try host.withAccount { account, _ in
        result = try host.first(account.postbox.transaction { transaction -> [Any] in
            cases.enumerated().map { index, spec -> Any in
                let peerId = PeerId(Int64(index + 1))
                let draft = MediaDraftState(contentType: .audio, timestamp: (spec[0] as! NSNumber).int32Value)
                let stored = try! AdaptedPostboxEncoder().encode(InternalChatInterfaceState(synchronizeableInputState: nil, historyScrollMessageIndex: nil, mediaDraftState: draft, opaqueData: nil))
                transaction.setPeerChatInterfaceState(peerId, state: StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: nil, associatedMessageIds: [], data: stored))
                let input = (spec[1] as? NSNumber).map { timestamp in
                    SynchronizeableChatInputState(replySubject: nil, text: "t", entities: [], timestamp: timestamp.int32Value, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
                }
                _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: nil, inputState: input)
                return transaction.getPeerChatInterfaceState(peerId)?.overrideChatTimestamp.map { $0 as Any } ?? NSNull()
            }
        })
    }
    return result
}

private func linkedUpdatedWallpapers(_ records: [String], host: OfflineAccountCase) throws -> Any {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-wallpapers-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let added = try records.map { try AdaptedPostboxDecoder().decode(TelegramWallpaperNativeCodable.self, from: linkedData($0)).value }
    return try added.map { wallpaper -> String in
        try host.first(manager.transaction { transaction -> String in
            WallpapersState.update(transaction: transaction) { current in
                WallpapersState(wallpapers: current.wallpapers + [wallpaper])
            }
            return linkedHex(transaction.getSharedData(SharedDataKeys.wallapersState)?.data ?? Data())
        })
    }
}

func observeLinkedCodecStates(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if input["stories"] != nil {
        return try linkedStoryOperations(host: host)
    }
    if let index = input["versionIndex"] as? NSNumber {
        return linkedHex(linkedRecord(PeerGroupMessageStateVersionAttribute(stateIndex: index.int32Value).encode))
    }
    if let cases = input["drafts"] as? [[Any]] {
        return try linkedMediaDrafts(cases, host: host)
    }
    if let records = input["added"] as? [String] {
        return try linkedUpdatedWallpapers(records, host: host)
    }
    return try linkedCodecRun(input, linkedStateCodecs())
}
#endif

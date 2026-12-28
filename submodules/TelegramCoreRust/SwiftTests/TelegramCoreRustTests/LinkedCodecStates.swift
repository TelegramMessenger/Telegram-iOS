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
        "logging": linkedCodable(LoggingSettings.self).probing { (value: LoggingSettings) in
            [
                value.withUpdatedLogToFile(!value.logToFile),
                value.withUpdatedLogToConsole(!value.logToConsole),
                value.withUpdatedRedactSensitiveData(!value.redactSensitiveData)
            ].map { linkedHex(try! AdaptedPostboxEncoder().encode($0)) }
        },
        "storage": linkedCodable(RemoteStorageConfiguration.self),
        "wallpapers": linkedCodable(WallpapersState.self)
    ]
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
    if let records = input["added"] as? [String] {
        return try linkedUpdatedWallpapers(records, host: host)
    }
    return try linkedCodecRun(input, linkedStateCodecs())
}
#endif

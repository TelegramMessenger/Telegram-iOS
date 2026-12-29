import Postbox
import SwiftSignalKit

@_spi(Testing) public typealias EngineTestDatabase = Postbox
@_spi(Testing) public typealias EngineTestTransaction = Transaction
@_spi(Testing) public typealias EngineTestStorageBox = StorageBox
@_spi(Testing) public typealias EngineTestStoreMessage = StoreMessage
@_spi(Testing) public typealias EngineTestStoreMessageFlags = StoreMessageFlags
@_spi(Testing) public typealias EngineTestAddMessagesLocation = AddMessagesLocation
@_spi(Testing) public typealias EngineTestStoredPeerThreadCombinedState = StoredPeerThreadCombinedState

extension TelegramEngine {
    @_spi(Testing) public static func openTestDatabase(path: String, isTemporary: Bool, encryptionParameters: EngineValueBoxEncryptionParameters) -> Signal<EngineTestDatabase, NoError> {
        return openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryptionParameters, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: isTemporary, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        |> mapToSignal { result -> Signal<EngineTestDatabase, NoError> in
            guard case let .postbox(database) = result else { return .complete() }
            return .single(database)
        }
    }
}

extension TelegramEngineUnauthorized {
    @_spi(Testing) public func debugSeedOfflineAccount(_ populate: @escaping (EngineTestTransaction, (topLevel: EngineChatListHole?, groups: EngineChatListHole?)) -> Void) -> Signal<Never, NoError> {
        let holes = self.account.postbox.seedConfiguration.initializeChatListWithHole
        return self.account.postbox.transaction { populate($0, holes) } |> ignoreValues
    }
}

extension TelegramEngine.Messages {
    @_spi(Testing) public func debugApplySampleUpdates(_ update: @escaping (EngineTestTransaction) -> Void) -> Signal<Never, NoError> {
        return self.account.postbox.transaction(update) |> ignoreValues
    }
}

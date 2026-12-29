import Postbox
import SwiftSignalKit

public typealias EngineValueBoxDatabaseKeyState = ValueBoxDatabaseKeyState
public typealias EngineValueBoxDatabaseKeyProbe = ValueBoxDatabaseKeyProbe
public typealias EngineValueBoxDatabaseMigrationResult = ValueBoxDatabaseMigrationResult
public typealias EnginePostboxAccessChallengeData = PostboxAccessChallengeData
public typealias EngineMediaBoxEncryptionKey = MediaBoxEncryptionKey
public typealias EngineSqliteValueBox = SqliteValueBox
public typealias EngineValueBoxTable = ValueBoxTable
@_spi(Testing) public typealias EngineTestSqliteDatabase = Database

extension TelegramEngine {
    public static func accessChallengeData(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<EnginePostboxAccessChallengeData, NoError> {
        return accountManager.accessChallengeData() |> map { $0.data }
    }

    public static func currentAccessChallengeData(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<EnginePostboxAccessChallengeData, NoError> {
        return accountManager.transaction { $0.getAccessChallengeData() }
    }

    public static func withAccessChallengeAndPreferences<T>(accountManager: AccountManager<TelegramAccountManagerTypes>, _ body: @escaping (EnginePostboxAccessChallengeData, (EngineDataBuffer) -> EnginePreferencesEntry?) -> T) -> Signal<T, NoError> {
        return accountManager.transaction { body($0.getAccessChallengeData(), $0.getSharedData) }
    }

    public static func replaceAccessChallengeData(accountManager: AccountManager<TelegramAccountManagerTypes>, ifCurrent expected: EnginePostboxAccessChallengeData, with replacement: EnginePostboxAccessChallengeData) -> Signal<Void, NoError> {
        return accountManager.transaction { transaction in
            if transaction.getAccessChallengeData() == expected {
                transaction.setAccessChallengeData(replacement)
            }
        }
    }

    public func sealedAccountBackupData() -> Signal<AccountBackupData?, NoError> {
        return TelegramCore.accountBackupData(postbox: self.account.postbox)
    }
}

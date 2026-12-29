import Postbox
import SwiftSignalKit

public typealias EngineValueBoxDatabaseKeyState = ValueBoxDatabaseKeyState
public typealias EngineValueBoxDatabaseKeyProbe = ValueBoxDatabaseKeyProbe
public typealias EngineValueBoxDatabaseMigrationResult = ValueBoxDatabaseMigrationResult
public typealias EngineMediaBoxEncryptionKey = MediaBoxEncryptionKey
public typealias EngineSqliteValueBox = SqliteValueBox
public typealias EngineValueBoxTable = ValueBoxTable
@_spi(Testing) public typealias EngineTestSqliteDatabase = Database

extension TelegramEngine {
    public func sealedAccountBackupData() -> Signal<AccountBackupData?, NoError> {
        return TelegramCore.accountBackupData(postbox: self.account.postbox)
    }
}

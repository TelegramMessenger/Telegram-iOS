import Foundation
import SwiftSignalKit
import Postbox

public final class TelegramEngine {
    public static func setMediaMigrationDelay(_ delay: Double) {
        MediaBox.migrationDelay = delay
    }

    public static func setEncryptsNewMediaByDefault(_ value: Bool) {
        MediaBox.encryptsNewMediaByDefault = value
    }

    public static func migrateMediaDirectories(cleaning paths: [String], encrypting plainPaths: [String]) {
        Queue.concurrentBackgroundQueue().after(MediaBox.migrationDelay) {
            for path in paths {
                _ = MediaBoxContent.removeUnreadableFiles(inDirectory: path)
            }
            for path in plainPaths {
                _ = MediaBoxContent.encryptPlainFiles(inDirectory: path)
            }
        }
    }

    public static func waitForPendingWrites(until deadline: DispatchTime) {
        let written = DispatchGroup()
        for queue in [Postbox.sharedQueue, AccountManager<TelegramAccountManagerTypes>.sharedQueue] {
            written.enter()
            queue.async { queue.justDispatch { written.leave() } }
        }
        _ = written.wait(timeout: deadline)
    }

    public static func purgePlaintextMediaCopies() {
        MediaBoxPlaintextLeaseStore.shared.purgeAll()
    }

    public func combinedView(keys: [EngineRawPostboxViewKey]) -> Signal<EngineRawCombinedView, NoError> {
        return self.account.postbox.combinedView(keys: keys)
    }

    public let account: Account

    public init(account: Account) {
        self.account = account
    }

    public lazy var secureId: SecureId = {
        return SecureId(account: self.account)
    }()

    public lazy var payments: Payments = {
        return Payments(account: self.account)
    }()

    public lazy var wallet: Wallet = {
        return Wallet(account: self.account)
    }()

    public lazy var peers: Peers = {
        return Peers(account: self.account)
    }()

    public lazy var auth: Auth = {
        return Auth(account: self.account)
    }()

    public lazy var accountData: AccountData = {
        return AccountData(account: self.account)
    }()

    public lazy var stickers: Stickers = {
        return Stickers(account: self.account)
    }()

    public lazy var localization: Localization = {
        return Localization(account: self.account)
    }()
    
    public lazy var themes: Themes = {
        return Themes(account: self.account)
    }()

    public lazy var messages: Messages = {
        return Messages(account: self.account)
    }()

    public lazy var privacy: Privacy = {
        return Privacy(account: self.account)
    }()

    public lazy var calls: Calls = {
        return Calls(account: self.account)
    }()

    public lazy var historyImport: HistoryImport = {
        return HistoryImport(postbox: self.account.postbox, network: self.account.network)
    }()

    public lazy var contacts: Contacts = {
        return Contacts(account: self.account)
    }()

    public lazy var resources: Resources = {
        return Resources(account: self.account)
    }()

    public lazy var resolve: Resolve = {
        return Resolve(account: self.account)
    }()

    public lazy var data: EngineData = {
        return EngineData(accountPeerId: self.account.peerId, postbox: self.account.postbox)
    }()

    public lazy var orderedLists: OrderedLists = {
        return OrderedLists(account: self.account)
    }()

    public lazy var itemCollections: ItemCollections = {
        return ItemCollections(account: self.account)
    }()

    public lazy var itemCache: ItemCache = {
        return ItemCache(account: self.account)
    }()

    public lazy var notices: Notices = {
        return Notices(account: self.account)
    }()

    public lazy var preferences: Preferences = {
        return Preferences(account: self.account)
    }()

    public lazy var feed: Feed = {
        return Feed(account: self.account)
    }()

    public lazy var agent: Agent = {
        return Agent(account: self.account)
    }()
}

public final class TelegramEngineUnauthorized {
    public let account: UnauthorizedAccount

    public init(account: UnauthorizedAccount) {
        self.account = account
    }

    public lazy var auth: Auth = {
        return Auth(account: self.account)
    }()

    public lazy var localization: Localization = {
        return Localization(account: self.account)
    }()

    public lazy var payments: Payments = {
        return Payments(account: self.account)
    }()

    public lazy var resources: UnauthorizedResources = {
        return UnauthorizedResources(account: self.account)
    }()
    
    public lazy var itemCache: ItemCache = {
        return ItemCache(account: self.account)
    }()
}

public extension TelegramEngineUnauthorized {
    final class UnauthorizedResources {
        private let account: UnauthorizedAccount

        init(account: UnauthorizedAccount) {
            self.account = account
        }

        public func clearCaches() {
            self.account.postbox.clearCaches()
        }

        public func storeResourceData(id: EngineMediaResource.Id, data: Data, synchronous: Bool = false) {
            self.account.postbox.mediaBox.storeResourceData(MediaResourceId(id.stringRepresentation), data: data, synchronous: synchronous)
        }
    }
}

public enum SomeTelegramEngine {
    case unauthorized(TelegramEngineUnauthorized)
    case authorized(TelegramEngine)
}

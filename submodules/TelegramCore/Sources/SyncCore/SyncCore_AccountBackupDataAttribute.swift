import Foundation
import Postbox

public struct AccountBackupData: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case masterDatacenterId
        case peerId
        case masterDatacenterKey
        case masterDatacenterKeyId
        case notificationEncryptionKeyId
        case notificationEncryptionKey
        case additionalDatacenterKeys
    }
    
    public struct DatacenterKey: Codable, Equatable {
        public var id: Int32
        public var keyId: Int64
        public var key: Data
        
        public init(
            id: Int32,
            keyId: Int64,
            key: Data
        ) {
            self.id = id
            self.keyId = keyId
            self.key = key
        }
    }
    
    public var masterDatacenterId: Int32
    public var peerId: Int64
    public var masterDatacenterKey: Data
    public var masterDatacenterKeyId: Int64
    public var notificationEncryptionKeyId: Data?
    public var notificationEncryptionKey: Data?
    public var additionalDatacenterKeys: [Int32: DatacenterKey]

    public init(
        masterDatacenterId: Int32,
        peerId: Int64,
        masterDatacenterKey: Data,
        masterDatacenterKeyId: Int64,
        notificationEncryptionKeyId: Data?,
        notificationEncryptionKey: Data?,
        additionalDatacenterKeys: [Int32: DatacenterKey]
    ) {
    	self.masterDatacenterId = masterDatacenterId
    	self.peerId = peerId
    	self.masterDatacenterKey = masterDatacenterKey
    	self.masterDatacenterKeyId = masterDatacenterKeyId
        self.notificationEncryptionKeyId = notificationEncryptionKeyId
        self.notificationEncryptionKey = notificationEncryptionKey
        self.additionalDatacenterKeys = additionalDatacenterKeys
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.masterDatacenterId = try container.decode(Int32.self, forKey: .masterDatacenterId)
        self.peerId = try container.decode(Int64.self, forKey: .peerId)
        self.masterDatacenterKey = try container.decode(Data.self, forKey: .masterDatacenterKey)
        self.masterDatacenterKeyId = try container.decode(Int64.self, forKey: .masterDatacenterKeyId)
        self.notificationEncryptionKeyId = try container.decodeIfPresent(Data.self, forKey: .notificationEncryptionKeyId)
        self.notificationEncryptionKey = try container.decodeIfPresent(Data.self, forKey: .notificationEncryptionKey)
        self.additionalDatacenterKeys = try container.decodeIfPresent([Int32: DatacenterKey].self, forKey: .additionalDatacenterKeys) ?? [:]
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(self.masterDatacenterId, forKey: .masterDatacenterId)
        try container.encode(self.peerId, forKey: .peerId)
        try container.encode(self.masterDatacenterKey, forKey: .masterDatacenterKey)
        try container.encode(self.masterDatacenterKeyId, forKey: .masterDatacenterKeyId)
        try container.encodeIfPresent(self.notificationEncryptionKeyId, forKey: .notificationEncryptionKeyId)
        try container.encodeIfPresent(self.notificationEncryptionKey, forKey: .notificationEncryptionKey)
        try container.encode(self.additionalDatacenterKeys, forKey: .additionalDatacenterKeys)
    }
}

extension AccountBackupData {
    /// What tells a backup apart without its secrets: which account and which key it is.
    public struct Identity: Codable, Equatable {
        public let masterDatacenterId: Int32
        public let peerId: Int64
        public let masterDatacenterKeyId: Int64
        public let notificationEncryptionKeyId: Data?

        public init(masterDatacenterId: Int32, peerId: Int64, masterDatacenterKeyId: Int64, notificationEncryptionKeyId: Data?) {
            self.masterDatacenterId = masterDatacenterId
            self.peerId = peerId
            self.masterDatacenterKeyId = masterDatacenterKeyId
            self.notificationEncryptionKeyId = notificationEncryptionKeyId
        }
    }

    public var identity: Identity {
        return Identity(masterDatacenterId: self.masterDatacenterId, peerId: self.peerId, masterDatacenterKeyId: self.masterDatacenterKeyId, notificationEncryptionKeyId: self.notificationEncryptionKeyId)
    }
}

/// The sealed nested form: the clear ids and the secrets sealed apart.
private struct SealedBackupData: Codable {
    var masterDatacenterId: Int32
    var peerId: Int64
    var masterDatacenterKeyId: Int64
    var notificationEncryptionKeyId: Data?
    var sealedSecrets: Data
}

private struct BackupSecrets: Codable {
    var masterDatacenterKey: Data
    var notificationEncryptionKey: Data?
    var additionalDatacenterKeys: [Int32: AccountBackupData.DatacenterKey]
}

public final class AccountBackupDataAttribute: Codable, Equatable {
    enum CodingKeys: String, CodingKey {
        case data
    }

    enum StoredForm: Equatable {
        case plain(Data)
        case sealed(Data)
        case unreadable(Data)
    }

    /// nil: absent, or sealed and not opened.
    public let data: AccountBackupData?
    /// Readable without the key.
    public let identity: AccountBackupData.Identity?
    /// The nested bytes as decoded, written back verbatim; nil when made in memory or when the record had none.
    let stored: StoredForm?

    var isSealed: Bool {
        if case .sealed = self.stored {
            return true
        }
        return false
    }

    public init(data: AccountBackupData?) {
        self.data = data
        self.identity = data?.identity
        self.stored = nil
    }

    public init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let bytes: Data? = container.flatMap { (try? $0.decodeIfPresent(Data.self, forKey: .data)) ?? nil }
        guard let bytes = bytes else {
            self.data = nil
            self.identity = nil
            self.stored = nil
            return
        }

        if let plain = try? JSONDecoder().decode(AccountBackupData.self, from: bytes) {
            self.data = plain
            self.identity = plain.identity
            self.stored = .plain(bytes)
        } else if let sealed = try? JSONDecoder().decode(SealedBackupData.self, from: bytes) {
            let identity = AccountBackupData.Identity(masterDatacenterId: sealed.masterDatacenterId, peerId: sealed.peerId, masterDatacenterKeyId: sealed.masterDatacenterKeyId, notificationEncryptionKeyId: sealed.notificationEncryptionKeyId)
            var opened: AccountBackupData?
            if let coding = decoder.userInfo[.loginKeyCoding] as? LoginKeyCoding, let cipher = coding.cipher, let secretsData = cipher.open(sealed.sealedSecrets), let secrets = try? JSONDecoder().decode(BackupSecrets.self, from: secretsData) {
                opened = AccountBackupData(
                    masterDatacenterId: sealed.masterDatacenterId,
                    peerId: sealed.peerId,
                    masterDatacenterKey: secrets.masterDatacenterKey,
                    masterDatacenterKeyId: sealed.masterDatacenterKeyId,
                    notificationEncryptionKeyId: sealed.notificationEncryptionKeyId,
                    notificationEncryptionKey: secrets.notificationEncryptionKey,
                    additionalDatacenterKeys: secrets.additionalDatacenterKeys
                )
            }
            self.data = opened
            self.identity = identity
            self.stored = .sealed(bytes)
        } else {
            self.data = nil
            self.identity = nil
            self.stored = .unreadable(bytes)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        if let stored = self.stored {
            switch stored {
            case let .plain(bytes), let .sealed(bytes), let .unreadable(bytes):
                try container.encode(bytes, forKey: .data)
            }
        } else if let data = self.data {
            var serialized: Data?
            if let coding = encoder.userInfo[.loginKeyCoding] as? LoginKeyCoding, coding.seals, let cipher = coding.cipher {
                let secrets = BackupSecrets(masterDatacenterKey: data.masterDatacenterKey, notificationEncryptionKey: data.notificationEncryptionKey, additionalDatacenterKeys: data.additionalDatacenterKeys)
                if let secretsData = try? JSONEncoder().encode(secrets), let sealedSecrets = cipher.seal(secretsData) {
                    serialized = try? JSONEncoder().encode(SealedBackupData(masterDatacenterId: data.masterDatacenterId, peerId: data.peerId, masterDatacenterKeyId: data.masterDatacenterKeyId, notificationEncryptionKeyId: data.notificationEncryptionKeyId, sealedSecrets: sealedSecrets))
                }
                if serialized == nil {
                    Logger.shared.log("LoginKeys", "sealing failed, written in plaintext")
                }
            }
            if serialized == nil {
                serialized = try? JSONEncoder().encode(data)
            }
            if let serialized = serialized {
                try container.encode(serialized, forKey: .data)
            } else {
                try container.encodeNil(forKey: .data)
            }
        } else {
            try container.encodeNil(forKey: .data)
        }
    }

    public static func ==(lhs: AccountBackupDataAttribute, rhs: AccountBackupDataAttribute) -> Bool {
        return lhs.data == rhs.data && lhs.identity == rhs.identity
    }
}

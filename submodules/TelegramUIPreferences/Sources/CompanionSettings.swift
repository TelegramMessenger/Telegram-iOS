import Foundation
import TelegramCore
import SwiftSignalKit

/// What the chat companion (Utyan) looks like: a figure and a hairstyle, by their ids in the companion's
/// `utyan_looks.json`, per chat (`peers`, keyed by `key(accountPeerId:peerId:)`); a chat without its own look shows
/// `figure` and `hair`, today's duck by default. Unknown or missing ids show the default look.
public struct CompanionSettings: Codable, Equatable {
    /// A chat's look as stored: Postbox's decoder reads no dictionaries, so `peers` is stored as a list of these.
    private struct Entry: Codable {
        var key: String
        var look: Look

        init(key: String, look: Look) {
            self.key = key
            self.look = look
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)
            self.key = try container.decode(String.self, forKey: "k")
            self.look = Look(figure: try container.decode(String.self, forKey: "f"), hair: try container.decode(String.self, forKey: "h"))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)
            try container.encode(self.key, forKey: "k")
            try container.encode(self.look.figure, forKey: "f")
            try container.encode(self.look.hair, forKey: "h")
        }
    }

    public struct Look: Codable, Equatable {
        public var figure: String
        public var hair: String

        public init(figure: String, hair: String) {
            self.figure = figure
            self.hair = hair
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)
            self.figure = try container.decodeIfPresent(String.self, forKey: "f") ?? CompanionSettings.defaultSettings.figure
            self.hair = try container.decodeIfPresent(String.self, forKey: "h") ?? CompanionSettings.defaultSettings.hair
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)
            try container.encode(self.figure, forKey: "f")
            try container.encode(self.hair, forKey: "h")
        }
    }

    public var figure: String
    public var hair: String
    public var peers: [String: Look]

    public static var defaultSettings: CompanionSettings {
        return CompanionSettings(figure: "regular", hair: "tuft", peers: [:])
    }

    public init(figure: String, hair: String, peers: [String: Look] = [:]) {
        self.figure = figure
        self.hair = hair
        self.peers = peers
    }

    /// A chat's key: shared data is common to every account, so the account is part of it.
    public static func key(accountPeerId: Int64, peerId: Int64) -> String {
        return "\(accountPeerId):\(peerId)"
    }

    /// The look of the chat with `key`, or the default one.
    public func look(for key: String) -> Look {
        return self.peers[key] ?? Look(figure: self.figure, hair: self.hair)
    }

    public func withLook(_ look: Look, for key: String) -> CompanionSettings {
        var result = self
        result.peers[key] = look
        return result
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.figure = try container.decodeIfPresent(String.self, forKey: "f") ?? CompanionSettings.defaultSettings.figure
        self.hair = try container.decodeIfPresent(String.self, forKey: "h") ?? CompanionSettings.defaultSettings.hair
        // "p" held a dictionary in a build that never shipped; it is not read.
        let entries = (try? container.decodeIfPresent([Entry].self, forKey: "pl")) ?? []
        self.peers = Dictionary(entries.map { ($0.key, $0.look) }, uniquingKeysWith: { _, last in last })
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.figure, forKey: "f")
        try container.encode(self.hair, forKey: "h")
        try container.encode(self.peers.map { Entry(key: $0.key, look: $0.value) }.sorted(by: { $0.key < $1.key }), forKey: "pl")
    }
}

public func updateCompanionSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (CompanionSettings) -> CompanionSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.companionSettings, { entry in
            return SharedPreferencesEntry(f(entry?.get(CompanionSettings.self) ?? CompanionSettings.defaultSettings))
        })
    }
}

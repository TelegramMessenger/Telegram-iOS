import Foundation
import TelegramCore
import SwiftSignalKit

/// What the chat companion (Utyan) looks like in every chat: a figure and a hairstyle, by their ids in the
/// companion's `utyan_looks.json`. Unknown or missing ids show the default look.
public struct CompanionSettings: Codable, Equatable {
    public var figure: String
    public var hair: String

    public static var defaultSettings: CompanionSettings {
        return CompanionSettings(figure: "regular", hair: "tuft")
    }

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

public func updateCompanionSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (CompanionSettings) -> CompanionSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.companionSettings, { entry in
            return SharedPreferencesEntry(f(entry?.get(CompanionSettings.self) ?? CompanionSettings.defaultSettings))
        })
    }
}

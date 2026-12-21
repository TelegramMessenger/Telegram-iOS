import Foundation
import TelegramCore
import SwiftSignalKit

/// How the News tab draws a post row.
public enum NewsFeedDisplayMode: Int32, Codable, Equatable {
    /// The channel line, up to three lines of text and a thumbnail on the right.
    case compact = 0
    /// A full post, as a feed in Threads or X: the message bubble's content, its media in a horizontal
    /// gallery under the text.
    case expanded = 1
}

/// The News tab's feed: the page it shows.
public enum NewsFeedTab: Int32, Codable, Equatable {
    case forYou = 0
    case added = 1
}

public struct NewsFeedSettings: Codable, Equatable {
    public var displayMode: NewsFeedDisplayMode
    /// The feed shown last: News opens on it.
    public var selectedTab: NewsFeedTab

    public static var defaultSettings: NewsFeedSettings {
        return NewsFeedSettings(displayMode: .compact, selectedTab: .forYou)
    }

    public init(displayMode: NewsFeedDisplayMode, selectedTab: NewsFeedTab) {
        self.displayMode = displayMode
        self.selectedTab = selectedTab
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.displayMode = NewsFeedDisplayMode(rawValue: try container.decodeIfPresent(Int32.self, forKey: "displayMode") ?? 0) ?? .compact
        // Settings stored before the tab was kept open on For you.
        self.selectedTab = NewsFeedTab(rawValue: try container.decodeIfPresent(Int32.self, forKey: "selectedTab") ?? 0) ?? .forYou
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.displayMode.rawValue, forKey: "displayMode")
        try container.encode(self.selectedTab.rawValue, forKey: "selectedTab")
    }

    public func withUpdatedDisplayMode(_ displayMode: NewsFeedDisplayMode) -> NewsFeedSettings {
        return NewsFeedSettings(displayMode: displayMode, selectedTab: self.selectedTab)
    }

    public func withUpdatedSelectedTab(_ selectedTab: NewsFeedTab) -> NewsFeedSettings {
        return NewsFeedSettings(displayMode: self.displayMode, selectedTab: selectedTab)
    }
}

public func updateNewsFeedSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (NewsFeedSettings) -> NewsFeedSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.newsFeedSettings, { entry in
            let currentSettings: NewsFeedSettings
            if let entry = entry?.get(NewsFeedSettings.self) {
                currentSettings = entry
            } else {
                currentSettings = NewsFeedSettings.defaultSettings
            }
            return SharedPreferencesEntry(f(currentSettings))
        })
    }
}

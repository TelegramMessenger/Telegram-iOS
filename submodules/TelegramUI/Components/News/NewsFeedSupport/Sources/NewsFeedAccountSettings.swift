import Foundation
import TelegramCore

// News's saved settings (layer 237, `EngineFeedSettings`): the tab News opens on and Added's sources. The server's notes:
// docs/superpowers/specs/2026-12-05-news-layer-237-server-notes.md.

/// The page News opens on (0 For you, 1 Added): the account's saved tab once the device has the account's settings
/// (`EngineFeedSettings.openAdded`, cached from every answer that carries them), the device's last tab
/// (`NewsFeedSettings.selectedTab`) until then.
public func newsStartPage(accountSettings: EngineFeedSettings?, deviceOpensAdded: Bool) -> Int {
    return (accountSettings?.openAdded ?? deviceOpensAdded) ? 1 : 0
}

/// The page the server's settings move News to, if any: `feed.getSettings`, asked once as News's held requests go out,
/// may name another tab (picked on another device). It applies only while the user has not picked a tab on this screen,
/// no tab switch runs and no search is open. Only that answer is passed here: a later change of the cached settings
/// (another session's `updateForYouSettings`, a feed page's answer) never moves the tab.
public func newsServerTabPage(serverOpensAdded: Bool, shownPage: Int, userChoseTab: Bool, isTabSwitching: Bool, isSearchActive: Bool) -> Int? {
    let page = serverOpensAdded ? 1 : 0
    guard page != shownPage, !userChoseTab, !isTabSwitching, !isSearchActive else {
        return nil
    }
    return page
}

/// Added's prompts about its sources, at the top of Added, each once per account (the user, 2026-12-05).
public enum NewsAddedPrompt: Equatable {
    /// "Include N archived channels here?" with Yes and No, until answered.
    case archive(count: Int)
    /// "Show channels from these folders:", a chip per folder holding a channel, for one visit.
    case folders
}

/// What the prompts are decided by. nil: not read yet; no prompt shows before everything is known.
public struct NewsAddedPromptFacts: Equatable {
    /// The account's saved `exclude_archive`: nil until the device has the account's settings (never the default's).
    public var excludeArchive: Bool?
    /// Archived broadcast channels stored on the device, those added to News aside (they are in Added anyway).
    public var archivedChannelCount: Int?
    /// The folders News offers as sources (`newsOffersSourceFolder`: a broadcast channel stored on the device, not unread
    /// chats only), in the folders' order.
    public var foldersWithChannels: [Int32]?
    /// The archive question was answered for the account on this device (`TelegramNotices`).
    public var archiveAnswered: Bool?
    /// The folders block was seen for the account on this device.
    public var foldersShown: Bool?

    public init(excludeArchive: Bool? = nil, archivedChannelCount: Int? = nil, foldersWithChannels: [Int32]? = nil, archiveAnswered: Bool? = nil, foldersShown: Bool? = nil) {
        self.excludeArchive = excludeArchive
        self.archivedChannelCount = archivedChannelCount
        self.foldersWithChannels = foldersWithChannels
        self.archiveAnswered = archiveAnswered
        self.foldersShown = foldersShown
    }
}

/// The prompts' state: the facts as read, and what this screen did with them before its stored flags catch up.
///
/// The archive question shows while the archive has channels, Added takes them (`exclude_archive` off) and the account
/// has not answered it. The folders question follows once the archive question is settled: answered, or not asked (no
/// archived channel on the device, or the archive already left out), and only if a folder holds a channel. It shows
/// until its row is first seen, and from then on for the rest of that visit only (`foldersSeen`, `endVisit`).
public struct NewsAddedPrompts: Equatable {
    public var facts: NewsAddedPromptFacts
    /// Yes or No tapped here: the block leaves at once, before the stored flag is read back.
    private var archiveAnsweredHere = false
    /// The folders block was seen on this visit: it stays until the visit ends, whatever its stored flag says since.
    public private(set) var showsFoldersThisVisit = false

    public init(facts: NewsAddedPromptFacts = NewsAddedPromptFacts()) {
        self.facts = facts
    }

    /// What the top of Added shows now.
    public var prompt: NewsAddedPrompt? {
        if self.showsFoldersThisVisit {
            return (self.facts.foldersWithChannels ?? []).isEmpty ? nil : .folders
        }
        guard let excludeArchive = self.facts.excludeArchive, let archivedChannelCount = self.facts.archivedChannelCount, let foldersWithChannels = self.facts.foldersWithChannels, let archiveAnswered = self.facts.archiveAnswered, let foldersShown = self.facts.foldersShown else {
            return nil
        }
        if !archiveAnswered && !self.archiveAnsweredHere && !excludeArchive && archivedChannelCount > 0 {
            return .archive(count: archivedChannelCount)
        }
        if !foldersShown && !foldersWithChannels.isEmpty {
            return .folders
        }
        return nil
    }

    /// Yes or No tapped: the archive block leaves, and the folders block may follow at once.
    public mutating func answerArchive() {
        self.archiveAnsweredHere = true
    }

    /// The answer's save failed: the question is open again.
    public mutating func archiveAnswerFailed() {
        self.archiveAnsweredHere = false
    }

    /// The folders block's row was on screen with Added shown. True when this began its visit: the caller stores the
    /// account's flag, and the block stays until `endVisit`.
    public mutating func foldersSeen() -> Bool {
        guard !self.showsFoldersThisVisit, self.prompt == .folders else {
            return false
        }
        self.showsFoldersThisVisit = true
        return true
    }

    /// News left its tab: a folders block seen on this visit does not show again.
    public mutating func endVisit() {
        self.showsFoldersThisVisit = false
    }
}

/// A folder chip tapped: the selection with that folder toggled. Every other id is kept as it is, folders with no channel
/// on this device (no chip) included.
public func newsAddedFolderSelection(_ selection: [Int32], toggling id: Int32) -> [Int32] {
    if selection.contains(id) {
        return selection.filter { $0 != id }
    } else {
        return selection + [id]
    }
}

/// What a folder chip's save sends (`feed.getFeed` with `settings`): the whole selection, none selected being every
/// channel (an empty list clears the saved folders; nil would keep them), and the archive's flag as saved. The server
/// rewrites the flag with every save, so the flag is read when the save goes out, after the saves before it were
/// answered: a chip tapped while the archive answer's save is out sends that answer's flag, not the cache's older one.
public func newsAddedFolderSources(selection: [Int32], savedExcludeArchive: Bool) -> EngineFeedSourcesSettings {
    return EngineFeedSourcesSettings(excludeArchive: savedExcludeArchive, filterIds: selection)
}

/// Whether a save changes what Added shows: the archive's flag, or the folders when it names them (in any order).
public func newsAddedSourcesChange(_ sources: EngineFeedSourcesSettings, saved: EngineFeedSettings) -> Bool {
    if sources.excludeArchive != saved.excludeArchive {
        return true
    }
    if let filterIds = sources.filterIds, Set(filterIds) != Set(saved.filterIds) {
        return true
    }
    return false
}

/// The archive question's answer: Yes keeps the archive's channels in Added, No leaves them out; the folders stay as saved
/// (nil keeps them).
public func newsAddedArchiveAnswerSources(includeArchived: Bool) -> EngineFeedSourcesSettings {
    return EngineFeedSourcesSettings(excludeArchive: !includeArchived, filterIds: nil)
}

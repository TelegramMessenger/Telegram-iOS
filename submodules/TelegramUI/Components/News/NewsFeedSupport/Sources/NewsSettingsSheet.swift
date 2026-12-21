import Foundation
import CoreGraphics
import TelegramCore

// The News Settings sheet (layer 237): what it shows, what its close saves, and its Hidden Channels list. The server's
// notes: docs/superpowers/specs/2026-12-05-news-layer-237-server-notes.md ("Экран News Settings", "Hidden Channels").

/// One section's value in the sheet: the saved one (the cache, followed while the sheet is open) until the user changes
/// the section there; from then on the user's. nil until the saved value is read: the sheet never shows the defaults.
public struct NewsSettingsField<Value: Equatable>: Equatable {
    public private(set) var saved: Value?
    public private(set) var edited: Value?

    public init(saved: Value? = nil) {
        self.saved = saved
    }

    public var shown: Value? {
        return self.edited ?? self.saved
    }

    public mutating func setSaved(_ value: Value?) {
        self.saved = value
    }

    /// The user changed the section: `transform` takes what it shows. Nothing is shown before the saved value is read.
    public mutating func edit(_ transform: (Value) -> Value) {
        guard let shown = self.shown else {
            return
        }
        self.edited = transform(shown)
    }
}

/// Added's sources as the sheet edits them.
public struct NewsSettingsSources: Equatable {
    /// Leaves the archived channels out ("Archived Channels" is on while this is false).
    public var excludeArchive: Bool
    /// The folders whose channels make Added; none: every channel.
    public var filterIds: [Int32]

    public init(excludeArchive: Bool, filterIds: [Int32]) {
        self.excludeArchive = excludeArchive
        self.filterIds = filterIds
    }

    public init(settings: EngineFeedSettings) {
        self.init(excludeArchive: settings.excludeArchive, filterIds: settings.filterIds)
    }
}

/// For you's translation as the sheet edits it.
public struct NewsSettingsTranslation: Equatable {
    /// The target as saved (`for_you_translate_to_lang`); nil: translation off.
    public var target: String?
    /// The languages never translated, as detection names them (the caller normalizes the saved ones).
    public var doNotTranslate: [String]

    public init(target: String?, doNotTranslate: [String]) {
        self.target = target
        self.doNotTranslate = doNotTranslate
    }

    /// "Translate Posts" turned: on takes `defaultTarget` (the prompt's language) unless a target is set; the list stays.
    public func turned(on: Bool, defaultTarget: String) -> NewsSettingsTranslation {
        var result = self
        if on {
            result.target = self.target ?? defaultTarget
        } else {
            result.target = nil
        }
        return result
    }
}

extension NewsSettingsField where Value == NewsSettingsTranslation {
    /// "Translate Posts" turned in the sheet: on takes the saved target when there is one (off and on again is no
    /// change), else `defaultTarget`.
    public mutating func turnTranslation(on: Bool, defaultTarget: String) {
        let target = self.saved?.target ?? defaultTarget
        self.edit { $0.turned(on: on, defaultTarget: target) }
    }
}

/// What the close sends for For you's translation (`feed.setForYouSettings`).
public struct NewsSettingsTranslationSave: Equatable {
    /// nil turns translation off.
    public var toLanguage: String?
    /// The exclusions, when they changed; nil keeps the saved list.
    public var doNotTranslate: [String]?

    public init(toLanguage: String?, doNotTranslate: [String]?) {
        self.toLanguage = toLanguage
        self.doNotTranslate = doNotTranslate
    }
}

/// What the sheet's close saves, each section by its own call (no call saves the sheet whole); nil: unchanged.
public struct NewsSettingsChanges: Equatable {
    /// `feed.setInterestCategories`: the whole selection.
    public var interests: [Int32]?
    /// `feed.getFeed` with `settings`: the archive's flag and the folders, whole.
    public var sources: EngineFeedSourcesSettings?
    public var translation: NewsSettingsTranslationSave?

    public init(interests: [Int32]? = nil, sources: EngineFeedSourcesSettings? = nil, translation: NewsSettingsTranslationSave? = nil) {
        self.interests = interests
        self.sources = sources
        self.translation = translation
    }

    public var isEmpty: Bool {
        return self.interests == nil && self.sources == nil && self.translation == nil
    }
}

/// The sections the user changed in the sheet, against the saved values as they are when it closes. A section turned
/// back to what is saved sends nothing; lists compare as sets (the server keeps no order that matters here).
public func newsSettingsChanges(interests: NewsSettingsField<[Int32]>, sources: NewsSettingsField<NewsSettingsSources>, translation: NewsSettingsField<NewsSettingsTranslation>) -> NewsSettingsChanges {
    var result = NewsSettingsChanges()
    if let edited = interests.edited, Set(edited) != Set(interests.saved ?? []) {
        result.interests = edited
    }
    if let edited = sources.edited {
        if edited.excludeArchive != sources.saved?.excludeArchive || Set(edited.filterIds) != Set(sources.saved?.filterIds ?? []) {
            result.sources = EngineFeedSourcesSettings(excludeArchive: edited.excludeArchive, filterIds: edited.filterIds)
        }
    }
    if let edited = translation.edited {
        let saved = translation.saved
        let listChanged = Set(edited.doNotTranslate) != Set(saved?.doNotTranslate ?? [])
        if edited.target != saved?.target || listChanged {
            result.translation = NewsSettingsTranslationSave(toLanguage: edited.target, doNotTranslate: listChanged ? edited.doNotTranslate : nil)
        }
    }
    return result
}

/// What the close's saves end in: nil when nothing was saved (no toast), `.saved` only when every call went through
/// ("Settings saved" only after all of them, the notes), `.failed` otherwise.
public enum NewsSettingsSaveOutcome: Equatable {
    case saved
    case failed
}

public func newsSettingsSaveOutcome(_ results: [Bool]) -> NewsSettingsSaveOutcome? {
    if results.isEmpty {
        return nil
    }
    return results.allSatisfy({ $0 }) ? .saved : .failed
}

/// Whether News offers a folder as one of Added's sources: it holds a channel on this device and does not show unread
/// chats only ("Exclude Read", which changes with every read: the user, 2026-12-05).
public func newsOffersSourceFolder(_ folder: EngineFeedChannelCounts.Folder) -> Bool {
    return folder.channelCount > 0 && !folder.showsUnreadOnly
}

/// The folders with a toggle under "Show in Added" or a chip in Added's folders block, in the folders' order: those News
/// offers, and any other one in `selectedIds`, so that a selection can always be turned off. Callers pass the saved
/// selection too, so a folder turned off stays until the change is saved.
public func newsSettingsFolderRows(folders: [EngineFeedChannelCounts.Folder], selectedIds: [Int32]) -> [EngineFeedChannelCounts.Folder] {
    let selected = Set(selectedIds)
    return folders.filter { newsOffersSourceFolder($0) || selected.contains($0.id) }
}

/// A folder's toggle turned: the selection with that folder in or out. Ids of folders that no longer exist (no toggle, and
/// nothing to select) leave it, so with every toggle off the selection is empty: every channel (the user, 2026-12-05).
public func newsSettingsFolderSelection(_ selection: [Int32], folder id: Int32, isOn: Bool, existingFolders: [Int32]) -> [Int32] {
    let existing = Set(existingFolders)
    var result = selection.filter { existing.contains($0) && $0 != id }
    if isOn {
        result.append(id)
    }
    return result
}

/// The Hidden Channels list: its pages (`feed.getHiddenChannels`, newest first: the first with offset "", each next with
/// the previous answer's `next_offset`, none after an empty one), the whole count, and Unhide, which takes a row out at
/// once and puts it back if the call fails.
public struct NewsHiddenChannelsList: Equatable {
    /// A row Unhide took out, to put back where it was.
    public struct Removal: Equatable {
        public let index: Int
        public let item: EngineFeedHiddenChannel
    }

    public private(set) var items: [EngineFeedHiddenChannel] = []
    /// The whole list's count, less the rows taken out here whose call has not answered.
    public private(set) var count: Int = 0
    /// The next page's offset: "" before the first page, nil after the last.
    public private(set) var nextOffset: String? = ""
    public private(set) var isLoading = false
    /// A page arrived.
    public private(set) var isLoaded = false
    /// The last page asked failed: it is asked again when the user scrolls near the end, not by a layout pass.
    public private(set) var lastPageFailed = false
    private var pendingUnhides = Set<EnginePeer.Id>()

    public init() {
    }

    /// The section shows while it has rows: not before a page arrived, nor when Unhide took out every row read (if more
    /// remain, the next page is asked then, the content's end being in view). Not by the count, which a page answered
    /// between an Unhide's effect and its answer lowers once too often.
    public var isShown: Bool {
        return !self.items.isEmpty
    }

    /// The offset of the page to ask for now, if any: none while one is out or after the last. It is out from now on.
    public mutating func beginLoading() -> String? {
        guard !self.isLoading, let offset = self.nextOffset else {
            return nil
        }
        self.isLoading = true
        return offset
    }

    /// A page answered; nil: it failed, and the same page may be asked again.
    public mutating func loaded(_ page: EngineFeedHiddenChannelsPage?) {
        self.isLoading = false
        guard let page else {
            self.lastPageFailed = true
            return
        }
        self.lastPageFailed = false
        self.isLoaded = true
        let present = Set(self.items.map(\.peer.id))
        self.items.append(contentsOf: page.items.filter { !present.contains($0.peer.id) && !self.pendingUnhides.contains($0.peer.id) })
        // The server's count still holds the channels whose Unhide has not answered.
        self.count = max(0, Int(page.count) - self.pendingUnhides.count)
        self.nextOffset = page.nextOffset
    }

    /// Unhide tapped: the row leaves and the count drops at once.
    public mutating func unhide(_ peerId: EnginePeer.Id) -> Removal? {
        guard let index = self.items.firstIndex(where: { $0.peer.id == peerId }) else {
            return nil
        }
        let item = self.items.remove(at: index)
        self.pendingUnhides.insert(peerId)
        self.count = max(0, self.count - 1)
        return Removal(index: index, item: item)
    }

    /// Unhide went through.
    public mutating func unhideSucceeded(_ peerId: EnginePeer.Id) {
        self.pendingUnhides.remove(peerId)
    }

    /// Unhide failed: the row is back where it was (or as near as the rows taken out since allow), and so is the count.
    public mutating func unhideFailed(_ removal: Removal) {
        let peerId = removal.item.peer.id
        guard self.pendingUnhides.remove(peerId) != nil else {
            return
        }
        if !self.items.contains(where: { $0.peer.id == peerId }) {
            self.items.insert(removal.item, at: min(removal.index, self.items.count))
        }
        self.count += 1
    }

    /// Whether the next page is to be asked: one remains, none is out, and the rows end within `threshold` below the
    /// visible area's bottom (rows taken out by Unhide may leave too few to scroll). The first page is asked as the sheet
    /// opens; a page that failed is asked again only from the user's scroll (`isInteractive`).
    public func needsNextPage(visibleBottom: CGFloat, rowsBottom: CGFloat, threshold: CGFloat, isInteractive: Bool) -> Bool {
        guard !self.isLoading, self.nextOffset != nil, self.isLoaded || self.lastPageFailed else {
            return false
        }
        if self.lastPageFailed && !isInteractive {
            return false
        }
        return rowsBottom - visibleBottom <= threshold
    }
}

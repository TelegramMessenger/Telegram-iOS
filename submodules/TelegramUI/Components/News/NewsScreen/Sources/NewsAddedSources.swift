import Foundation
import SwiftSignalKit
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramNotices
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// Added's sources (layer 237) and the prompts at Added's top that save them, each once per account: "Include N
/// archived channels here?" (Yes / No), then "Show channels from these folders:" (`NewsAddedPrompts`). Read from the
/// account's saved settings (the cache, never the defaults), the device's channel counts (`TelegramEngine.Feed
/// .channelCounts`) and the account's notices. A save sends the sources whole (`saveAddedSources`: the archive's flag
/// always), one at a time in order; one that changed them reloads Added, whose cache holds the old sources' posts.
final class NewsAddedSources {
    static let archiveIdentity = AnyHashable("added-sources-archive")
    static let foldersIdentity = AnyHashable("added-sources-folders")

    /// What the prompt's row shows: a pass of Added's list runs only when it changes.
    private struct RowState: Equatable {
        var prompt: NewsAddedPrompt?
        var folders: [EngineFeedChannelCounts.Folder]
        var selectedFolderIds: [Int32]
    }

    private struct Save {
        /// Read as the save goes out, when the saves before it were answered: the server rewrites the archive's flag
        /// with every save, so a later save takes the earlier one's answer.
        let sources: (EngineFeedSettings) -> EngineFeedSourcesSettings
        /// The saved settings to read when this object has none yet (Added never shown, `start` not run): the sheet's.
        var fallbackSettings: EngineFeedSettings? = nil
        /// A failure shows the generic error toast (`saveFailed`); the settings sheet shows its own.
        var reportsFailure = true
        let completion: (Bool) -> Void
    }

    private let context: AccountContext
    private(set) var prompts = NewsAddedPrompts()
    private var settings: EngineFeedSettings?
    private var counts: EngineFeedChannelCounts?
    /// Folders picked here and not saved yet: shown at once, saved a second after the last tap, as the interests are.
    private var pendingFolderSelection: [Int32]?
    private var folderSaveTimer: SwiftSignalKit.Timer?
    private var saveQueue: [Save] = []
    private let saveDisposable = MetaDisposable()
    /// A save in the queue changed the sources: Added reloads once the queue is done.
    private var reloadsAfterSaves = false
    private var stateDisposable: Disposable?
    private var lastRowState: RowState?

    /// The prompt's row came, went or changed.
    var updated: (() -> Void)?
    /// The sources changed: Added loads anew.
    var sourcesChanged: (() -> Void)?
    /// A save failed: the saved values show again.
    var saveFailed: (() -> Void)?

    init(context: AccountContext) {
        self.context = context
    }

    deinit {
        self.stateDisposable?.dispose()
        self.saveDisposable.dispose()
        self.folderSaveTimer?.invalidate()
    }

    /// Added is first shown: what the prompts need is read from now on (all of it from the device).
    func start() {
        guard self.stateDisposable == nil else {
            return
        }
        let engine = self.context.engine
        #if DEBUG
        // A simulator launched with TG_NEWS_RESET_SETTINGS=1 puts Added's sources back to the server's defaults (the
        // archive in, every channel), turns For you's translation off with no exclusions, and asks News's prompts again:
        // a check of these prompts on a real account restores it. The translation's save follows the sources' answer:
        // each answer is stored whole, so one sent beside it could land last with the other's old values.
        if ProcessInfo.processInfo.environment["TG_NEWS_RESET_SETTINGS"] == "1" {
            let _ = ApplicationSpecificNotice.resetNewsPrompts(engine: engine).startStandalone()
            let _ = (engine.feed.saveAddedSources(EngineFeedSourcesSettings(excludeArchive: false, filterIds: []))
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] _ -> Signal<EngineFeedSettings, EngineFeedSettingsError> in
                self?.sourcesChanged?()
                return engine.feed.setForYouTranslation(toLanguage: nil, doNotTranslateLanguages: [])
            }).startStandalone()
        }
        #endif
        let notices = engine.data.subscribe(
            TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.newsAddedArchivePromptAnsweredKey()),
            TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.newsAddedFoldersPromptShownKey())
        )
        |> map { archiveAnswered, foldersShown -> (Bool, Bool) in
            return (archiveAnswered != nil, foldersShown != nil)
        }
        self.stateDisposable = (combineLatest(engine.feed.settings(), engine.feed.channelCounts(), notices)
        |> deliverOnMainQueue).start(next: { [weak self] settings, counts, notices in
            guard let self else {
                return
            }
            self.settings = settings
            self.counts = counts
            self.prompts.facts = NewsAddedPromptFacts(
                excludeArchive: settings?.excludeArchive,
                archivedChannelCount: counts.archivedChannelCount,
                foldersWithChannels: counts.folders.filter(newsOffersSourceFolder).map(\.id),
                archiveAnswered: notices.0,
                foldersShown: notices.1
            )
            self.rowMayHaveChanged()
        })
    }

    /// The folders block's row was on screen with Added shown: it stays for this visit, and is not shown again.
    func foldersSeen() {
        guard self.prompts.foldersSeen() else {
            return
        }
        let _ = ApplicationSpecificNotice.setNewsAddedFoldersPromptShown(engine: self.context.engine).startStandalone()
    }

    /// News left its tab.
    func endVisit() {
        self.prompts.endVisit()
        self.rowMayHaveChanged()
    }

    /// The prompt's row at Added's top, if one shows.
    func item(environment: NewsFeedItemEnvironment) -> CoreListComponentItem? {
        guard let prompt = self.prompts.prompt else {
            return nil
        }
        let presentationData = environment.presentationData
        let strings = presentationData.strings
        let identity: AnyHashable
        let title: String
        let chips: [NewsChipsBlockComponent.Chip]
        let action: (AnyHashable) -> Void
        switch prompt {
        case let .archive(count):
            identity = NewsAddedSources.archiveIdentity
            title = strings.News_Added_IncludeArchived(Int32(clamping: count))
            // Two answers in the chips' unselected style.
            chips = [
                NewsChipsBlockComponent.Chip(id: AnyHashable(true), content: NewsChipContent(title: strings.Common_Yes), isSelected: false),
                NewsChipsBlockComponent.Chip(id: AnyHashable(false), content: NewsChipContent(title: strings.Common_No), isSelected: false)
            ]
            action = { [weak self] id in
                if let includeArchived = id.base as? Bool {
                    self?.answerArchive(includeArchived: includeArchived)
                }
            }
        case .folders:
            identity = NewsAddedSources.foldersIdentity
            title = strings.News_Added_Folders_Title
            let selected = Set(self.selectedFolderIds)
            chips = self.chipFolders.map { folder in
                NewsChipsBlockComponent.Chip(id: AnyHashable(folder.id), content: NewsChipContent(title: folder.title.text), isSelected: selected.contains(folder.id))
            }
            action = { [weak self] id in
                if let folderId = id.base as? Int32 {
                    self?.toggleFolder(folderId)
                }
            }
        }
        return CoreListComponentItem(identity: identity, component: AnyComponent(NewsChipsBlockComponent(
            context: environment.context,
            theme: presentationData.theme,
            typography: NewsFeedTypography(lists: presentationData),
            title: title,
            chips: chips,
            action: action
        )))
    }

    /// The folders with a chip: those News offers, and a selected one, as in the settings sheet.
    private var chipFolders: [EngineFeedChannelCounts.Folder] {
        return newsSettingsFolderRows(folders: self.counts?.folders ?? [], selectedIds: (self.settings?.filterIds ?? []) + self.selectedFolderIds)
    }

    private func rowMayHaveChanged() {
        let prompt = self.prompts.prompt
        let state = RowState(prompt: prompt, folders: prompt == .folders ? self.chipFolders : [], selectedFolderIds: prompt == .folders ? self.selectedFolderIds : [])
        if state != self.lastRowState {
            self.lastRowState = state
            self.updated?()
        }
    }

    /// The folders the chips show selected: picked here, else saved. None is every channel.
    private var selectedFolderIds: [Int32] {
        return self.pendingFolderSelection ?? self.settings?.filterIds ?? []
    }

    /// Yes or No: the block leaves at once, and the answer is the account's once its save went through. A failed save
    /// asks again.
    private func answerArchive(includeArchived: Bool) {
        guard case .archive? = self.prompts.prompt else {
            return
        }
        self.prompts.answerArchive()
        self.rowMayHaveChanged()
        self.enqueue(Save(sources: { _ in newsAddedArchiveAnswerSources(includeArchived: includeArchived) }, completion: { [weak self] success in
            guard let self else {
                return
            }
            if success {
                let _ = ApplicationSpecificNotice.setNewsAddedArchivePromptAnswered(engine: self.context.engine).startStandalone()
            } else {
                self.prompts.archiveAnswerFailed()
                self.rowMayHaveChanged()
            }
        }))
    }

    /// A folder chip: the selection shows at once and is saved whole a second after the last tap.
    private func toggleFolder(_ id: Int32) {
        guard self.settings != nil else {
            return
        }
        self.pendingFolderSelection = newsAddedFolderSelection(self.selectedFolderIds, toggling: id)
        self.rowMayHaveChanged()

        self.folderSaveTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
            guard let self, let selection = self.pendingFolderSelection else {
                return
            }
            self.folderSaveTimer = nil
            self.enqueue(Save(sources: { settings in newsAddedFolderSources(selection: selection, savedExcludeArchive: settings.excludeArchive) }, completion: { [weak self] _ in
                guard let self, self.pendingFolderSelection == selection else {
                    return
                }
                // Saved, the cache has the selection (`settings` took the answer); failed, the saved one shows again.
                self.pendingFolderSelection = nil
                self.rowMayHaveChanged()
            }))
        }, queue: Queue.mainQueue())
        self.folderSaveTimer = timer
        timer.start()
    }

    /// The settings sheet's sources, saved whole as it closes, after any prompt's save still out. They replace a folder
    /// selection picked on the chips and not saved yet, which the sheet did not show. A change of sources reloads Added
    /// (`sourcesChanged`) as the prompts' saves do. `completion` learns whether the save went through.
    func save(_ sources: EngineFeedSourcesSettings, saved: EngineFeedSettings?, completion: @escaping (Bool) -> Void) {
        self.folderSaveTimer?.invalidate()
        self.folderSaveTimer = nil
        if self.pendingFolderSelection != nil {
            self.pendingFolderSelection = nil
            self.rowMayHaveChanged()
        }
        self.enqueue(Save(sources: { _ in sources }, fallbackSettings: saved, reportsFailure: false, completion: completion))
    }

    private func enqueue(_ save: Save) {
        self.saveQueue.append(save)
        if self.saveQueue.count == 1 {
            self.sendNextSave()
        }
    }

    private func sendNextSave() {
        guard let save = self.saveQueue.first else {
            return
        }
        // A prompt shows only once the settings are known; the sheet brings its own.
        guard let saved = self.settings ?? save.fallbackSettings else {
            self.saveEnded(success: false, changedSources: false)
            return
        }
        let sources = save.sources(saved)
        let changesSources = newsAddedSourcesChange(sources, saved: saved)
        self.saveDisposable.set((self.context.engine.feed.saveAddedSources(sources)
        |> deliverOnMainQueue).start(next: { [weak self] settings in
            // The answer's whole settings (stored too): the chips and the next save read them before the cache's view
            // reports them.
            self?.settings = settings
            self?.rowMayHaveChanged()
        }, error: { [weak self] _ in
            self?.saveEnded(success: false, changedSources: false)
        }, completed: { [weak self] in
            self?.saveEnded(success: true, changedSources: changesSources)
        }))
    }

    private func saveEnded(success: Bool, changedSources: Bool) {
        guard !self.saveQueue.isEmpty else {
            return
        }
        let save = self.saveQueue.removeFirst()
        if changedSources {
            self.reloadsAfterSaves = true
        }
        if !success && save.reportsFailure {
            self.saveFailed?()
        }
        save.completion(success)
        if !self.saveQueue.isEmpty {
            self.sendNextSave()
        } else if self.reloadsAfterSaves {
            self.reloadsAfterSaves = false
            self.sourcesChanged?()
        }
    }
}

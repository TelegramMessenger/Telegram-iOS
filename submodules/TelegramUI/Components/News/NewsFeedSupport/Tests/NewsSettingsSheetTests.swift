import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// The News Settings sheet (layer 237): what its close saves, its toast, the folder toggles and Hidden Channels' pages.
final class NewsSettingsSheetTests: XCTestCase {
    private func sources(excludeArchive: Bool = false, filterIds: [Int32] = []) -> NewsSettingsField<NewsSettingsSources> {
        return NewsSettingsField(saved: NewsSettingsSources(excludeArchive: excludeArchive, filterIds: filterIds))
    }

    private func translation(target: String? = nil, doNotTranslate: [String] = []) -> NewsSettingsField<NewsSettingsTranslation> {
        return NewsSettingsField(saved: NewsSettingsTranslation(target: target, doNotTranslate: doNotTranslate))
    }

    // MARK: The fields

    // A section shows its saved value, follows it while untouched, and keeps the user's once changed there.
    func testAFieldFollowsTheSavedValueUntilEdited() {
        var field = NewsSettingsField<[Int32]>(saved: [1])
        field.setSaved([1, 2])
        XCTAssertEqual(field.shown, [1, 2])
        field.edit { $0 + [3] }
        field.setSaved([4])
        XCTAssertEqual(field.shown, [1, 2, 3])
    }

    // Nothing is shown, nor can be changed, before the saved value is read: never the defaults.
    func testNothingIsEditedBeforeTheSavedValue() {
        var field = NewsSettingsField<[Int32]>()
        field.edit { $0 + [1] }
        XCTAssertNil(field.shown)
        XCTAssertNil(field.edited)
    }

    // MARK: What the close saves

    // An untouched sheet saves nothing, and shows no toast.
    func testAnUntouchedSheetSavesNothing() {
        let changes = newsSettingsChanges(interests: NewsSettingsField(saved: [1, 2]), sources: self.sources(), translation: self.translation(target: "en"))
        XCTAssertTrue(changes.isEmpty)
        XCTAssertNil(newsSettingsSaveOutcome([]))
    }

    // A section changed and turned back sends nothing; lists compare as sets.
    func testASectionTurnedBackSendsNothing() {
        var interests = NewsSettingsField<[Int32]>(saved: [1, 2])
        interests.edit { _ in [2, 1] }
        var sources = self.sources(filterIds: [2, 5])
        sources.edit { NewsSettingsSources(excludeArchive: $0.excludeArchive, filterIds: [5, 2]) }
        var translation = self.translation(target: "en", doNotTranslate: ["ru", "fa"])
        translation.turnTranslation(on: false, defaultTarget: "de")
        translation.turnTranslation(on: true, defaultTarget: "de")
        translation.edit { NewsSettingsTranslation(target: $0.target, doNotTranslate: ["fa", "ru"]) }
        XCTAssertTrue(newsSettingsChanges(interests: interests, sources: sources, translation: translation).isEmpty)
    }

    // Each changed section is sent by its own call: the interests whole, the sources whole (the archive's flag and the
    // folders), the translation's target.
    func testEachChangedSectionIsSent() {
        var interests = NewsSettingsField<[Int32]>(saved: [1])
        interests.edit { $0 + [7] }
        var sources = self.sources(filterIds: [2])
        sources.edit { NewsSettingsSources(excludeArchive: true, filterIds: $0.filterIds) }
        var translation = self.translation(target: "en")
        translation.turnTranslation(on: false, defaultTarget: "en")
        let changes = newsSettingsChanges(interests: interests, sources: sources, translation: translation)
        XCTAssertEqual(changes.interests, [1, 7])
        XCTAssertEqual(changes.sources, EngineFeedSourcesSettings(excludeArchive: true, filterIds: [2]))
        XCTAssertEqual(changes.translation, NewsSettingsTranslationSave(toLanguage: nil, doNotTranslate: nil))
    }

    // The exclusions go only when they changed: a target alone keeps the saved list (nil), as the notes ask.
    func testTheExclusionsGoOnlyWhenChanged() {
        var target = self.translation(target: "en", doNotTranslate: ["ru"])
        target.edit { NewsSettingsTranslation(target: "de", doNotTranslate: $0.doNotTranslate) }
        XCTAssertEqual(newsSettingsChanges(interests: NewsSettingsField(), sources: NewsSettingsField(), translation: target).translation, NewsSettingsTranslationSave(toLanguage: "de", doNotTranslate: nil))

        var list = self.translation(target: "en", doNotTranslate: ["ru"])
        list.edit { NewsSettingsTranslation(target: $0.target, doNotTranslate: []) }
        XCTAssertEqual(newsSettingsChanges(interests: NewsSettingsField(), sources: NewsSettingsField(), translation: list).translation, NewsSettingsTranslationSave(toLanguage: "en", doNotTranslate: []))
    }

    // Translation turned on with no target takes the default one and keeps the list; a set target stays.
    func testTurningTranslationOnTakesTheDefaultTarget() {
        let off = NewsSettingsTranslation(target: nil, doNotTranslate: ["ru"])
        XCTAssertEqual(off.turned(on: true, defaultTarget: "en"), NewsSettingsTranslation(target: "en", doNotTranslate: ["ru"]))
        let on = NewsSettingsTranslation(target: "de", doNotTranslate: [])
        XCTAssertEqual(on.turned(on: true, defaultTarget: "en").target, "de")
        XCTAssertNil(on.turned(on: false, defaultTarget: "en").target)
    }

    // In the sheet, translation turned on takes the saved target, else the default one (the prompt's language).
    func testTheSheetTurnsTranslationOnWithTheSavedTarget() {
        var saved = self.translation(target: "de")
        saved.turnTranslation(on: false, defaultTarget: "en")
        XCTAssertNil(saved.shown?.target)
        saved.turnTranslation(on: true, defaultTarget: "en")
        XCTAssertEqual(saved.shown?.target, "de")

        var off = self.translation(target: nil, doNotTranslate: ["ru"])
        off.turnTranslation(on: true, defaultTarget: "en")
        XCTAssertEqual(off.shown, NewsSettingsTranslation(target: "en", doNotTranslate: ["ru"]))
        XCTAssertEqual(newsSettingsChanges(interests: NewsSettingsField(), sources: NewsSettingsField(), translation: off).translation, NewsSettingsTranslationSave(toLanguage: "en", doNotTranslate: nil))
    }

    // "Settings saved" only once every call went through; any failure is the error toast.
    func testTheToastWaitsForEveryCall() {
        XCTAssertEqual(newsSettingsSaveOutcome([true]), .saved)
        XCTAssertEqual(newsSettingsSaveOutcome([true, true, true]), .saved)
        XCTAssertEqual(newsSettingsSaveOutcome([true, false]), .failed)
        XCTAssertEqual(newsSettingsSaveOutcome([false]), .failed)
    }

    // MARK: Folders

    private func folder(_ id: Int32, _ channelCount: Int, unreadOnly: Bool = false) -> EngineFeedChannelCounts.Folder {
        return EngineFeedChannelCounts.Folder(id: id, title: ChatFolderTitle(text: "\(id)", entities: [], enableAnimations: false), channelCount: channelCount, showsUnreadOnly: unreadOnly)
    }

    // A toggle per folder holding a channel on the device, and for a selected one that holds none here, in order.
    func testTheFolderRows() {
        let folders = [self.folder(2, 3), self.folder(3, 0), self.folder(4, 0), self.folder(5, 1)]
        XCTAssertEqual(newsSettingsFolderRows(folders: folders, selectedIds: [4]).map(\.id), [2, 4, 5])
        XCTAssertEqual(newsSettingsFolderRows(folders: folders, selectedIds: []).map(\.id), [2, 5])
    }

    // A folder of unread chats only is never offered, however many channels it holds; selected, it keeps its toggle so
    // that it can be turned off.
    func testAnUnreadOnlyFolderIsNotOffered() {
        let unread = self.folder(3, 4, unreadOnly: true)
        XCTAssertFalse(newsOffersSourceFolder(unread))
        XCTAssertTrue(newsOffersSourceFolder(self.folder(2, 1)))
        XCTAssertFalse(newsOffersSourceFolder(self.folder(4, 0)))
        let folders = [self.folder(2, 1), unread]
        XCTAssertEqual(newsSettingsFolderRows(folders: folders, selectedIds: []).map(\.id), [2])
        XCTAssertEqual(newsSettingsFolderRows(folders: folders, selectedIds: [3]).map(\.id), [2, 3])
    }

    // A toggle on adds its folder, off removes it; a deleted folder's id leaves, so every toggle off is every channel.
    func testTheFolderToggles() {
        XCTAssertEqual(newsSettingsFolderSelection([2], folder: 5, isOn: true, existingFolders: [2, 5]), [2, 5])
        XCTAssertEqual(newsSettingsFolderSelection([2, 5], folder: 2, isOn: false, existingFolders: [2, 5]), [5])
        XCTAssertEqual(newsSettingsFolderSelection([9, 5], folder: 5, isOn: false, existingFolders: [2, 5]), [])
        XCTAssertEqual(newsSettingsFolderSelection([5], folder: 5, isOn: true, existingFolders: [5]), [5])
    }

    // MARK: Hidden channels

    private func channel(_ id: Int64) -> EngineFeedHiddenChannel {
        let peer = TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(id)), accessHash: nil, title: "\(id)", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        return EngineFeedHiddenChannel(peer: EnginePeer(peer), hiddenAt: Int32(id), subscriberCount: nil)
    }

    private func page(_ ids: [Int64], count: Int32, next: String?) -> EngineFeedHiddenChannelsPage {
        return EngineFeedHiddenChannelsPage(count: count, items: ids.map(self.channel), nextOffset: next)
    }

    // The first page asks with "", the next with the previous answer's offset, none after the last; one at a time.
    func testThePagesFollowTheOffsets() {
        var list = NewsHiddenChannelsList()
        XCTAssertFalse(list.isShown)
        XCTAssertEqual(list.beginLoading(), "")
        XCTAssertNil(list.beginLoading())
        list.loaded(self.page([1, 2], count: 3, next: "a"))
        XCTAssertTrue(list.isShown)
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list.beginLoading(), "a")
        list.loaded(self.page([2, 3], count: 3, next: nil))
        XCTAssertEqual(list.items.map(\.peer.id), [1, 2, 3].map(self.peerId))
        XCTAssertNil(list.beginLoading())
    }

    // A failed page is not the end: it is asked again, but only from the user's scroll.
    func testAFailedPageIsAskedAgainFromAScroll() {
        var list = NewsHiddenChannelsList()
        let _ = list.beginLoading()
        list.loaded(nil)
        XCTAssertFalse(list.isShown)
        XCTAssertFalse(list.needsNextPage(visibleBottom: 500.0, rowsBottom: 500.0, threshold: 100.0, isInteractive: false))
        XCTAssertTrue(list.needsNextPage(visibleBottom: 500.0, rowsBottom: 500.0, threshold: 100.0, isInteractive: true))
        XCTAssertEqual(list.beginLoading(), "")
    }

    // The next page is asked as the rows' end comes near, and never after the last.
    func testTheNextPageComesAsTheEndNears() {
        var list = NewsHiddenChannelsList()
        let _ = list.beginLoading()
        list.loaded(self.page([1], count: 2, next: "a"))
        XCTAssertFalse(list.needsNextPage(visibleBottom: 100.0, rowsBottom: 1000.0, threshold: 300.0, isInteractive: true))
        XCTAssertTrue(list.needsNextPage(visibleBottom: 800.0, rowsBottom: 1000.0, threshold: 300.0, isInteractive: false))
        let _ = list.beginLoading()
        list.loaded(self.page([2], count: 2, next: nil))
        XCTAssertFalse(list.needsNextPage(visibleBottom: 1000.0, rowsBottom: 1000.0, threshold: 300.0, isInteractive: true))
    }

    // Unhide takes the row out and lowers the count at once; a failure puts both back where they were.
    func testUnhideActsAtOnceAndIsUndoneOnFailure() {
        var list = NewsHiddenChannelsList()
        let _ = list.beginLoading()
        list.loaded(self.page([1, 2, 3], count: 3, next: nil))
        let removal = list.unhide(self.peerId(2))
        XCTAssertEqual(list.items.map(\.peer.id), [1, 3].map(self.peerId))
        XCTAssertEqual(list.count, 2)
        if let removal {
            list.unhideFailed(removal)
        }
        XCTAssertEqual(list.items.map(\.peer.id), [1, 2, 3].map(self.peerId))
        XCTAssertEqual(list.count, 3)
    }

    // The last row unhidden hides the section, until a later page brings rows; a page answered while an Unhide is out
    // neither counts nor shows that channel.
    func testUnhidesInFlightAndTheSection() {
        var list = NewsHiddenChannelsList()
        let _ = list.beginLoading()
        list.loaded(self.page([1], count: 2, next: "a"))
        let _ = list.unhide(self.peerId(1))
        XCTAssertFalse(list.isShown)
        XCTAssertTrue(list.needsNextPage(visibleBottom: 500.0, rowsBottom: 500.0, threshold: 100.0, isInteractive: false))
        let _ = list.beginLoading()
        list.loaded(self.page([1, 2], count: 2, next: nil))
        XCTAssertTrue(list.isShown)
        XCTAssertEqual(list.items.map(\.peer.id), [self.peerId(2)])
        XCTAssertEqual(list.count, 1)
        list.unhideSucceeded(self.peerId(1))
        let _ = list.unhide(self.peerId(2))
        XCTAssertFalse(list.isShown)
    }

    // A page answered after the server applied an Unhide that has not answered yet leaves the count one short: the section
    // still shows its rows.
    func testTheSectionShowsItsRowsWhateverTheCount() {
        var list = NewsHiddenChannelsList()
        let _ = list.beginLoading()
        list.loaded(self.page([1, 2], count: 2, next: "a"))
        let _ = list.unhide(self.peerId(1))
        let _ = list.beginLoading()
        list.loaded(self.page([], count: 1, next: nil))
        XCTAssertEqual(list.count, 0)
        XCTAssertTrue(list.isShown)
    }

    private func peerId(_ id: Int64) -> EnginePeer.Id {
        return EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(id))
    }
}

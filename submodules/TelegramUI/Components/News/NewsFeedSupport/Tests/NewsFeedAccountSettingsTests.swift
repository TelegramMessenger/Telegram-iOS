import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// News's saved settings (layer 237): the tab News opens on, and Added's prompts about its sources.
final class NewsFeedAccountSettingsTests: XCTestCase {
    private func settings(openAdded: Bool) -> EngineFeedSettings {
        var settings = EngineFeedSettings.default
        settings.openAdded = openAdded
        return settings
    }

    // MARK: The start tab

    // The account's saved tab wins once the device has the account's settings, whatever the device last showed.
    func testTheAccountsSavedTabWins() {
        XCTAssertEqual(newsStartPage(accountSettings: self.settings(openAdded: true), deviceOpensAdded: false), 1)
        XCTAssertEqual(newsStartPage(accountSettings: self.settings(openAdded: false), deviceOpensAdded: true), 0)
    }

    // Before the account's first settings the device's last tab stands in.
    func testTheDevicesTabStandsInBeforeTheAccountsSettings() {
        XCTAssertEqual(newsStartPage(accountSettings: nil, deviceOpensAdded: true), 1)
        XCTAssertEqual(newsStartPage(accountSettings: nil, deviceOpensAdded: false), 0)
    }

    // The server's answer moves News to its tab only when it differs and nothing of the user's is under way.
    func testTheServersTabMovesAnUntouchedScreen() {
        XCTAssertEqual(newsServerTabPage(serverOpensAdded: true, shownPage: 0, userChoseTab: false, isTabSwitching: false, isSearchActive: false), 1)
        XCTAssertEqual(newsServerTabPage(serverOpensAdded: false, shownPage: 1, userChoseTab: false, isTabSwitching: false, isSearchActive: false), 0)
        XCTAssertNil(newsServerTabPage(serverOpensAdded: true, shownPage: 1, userChoseTab: false, isTabSwitching: false, isSearchActive: false))
    }

    // A tab the user picked on this screen stands, and so does one being switched to; an open search keeps its page.
    func testTheUsersPickStands() {
        XCTAssertNil(newsServerTabPage(serverOpensAdded: true, shownPage: 0, userChoseTab: true, isTabSwitching: false, isSearchActive: false))
        XCTAssertNil(newsServerTabPage(serverOpensAdded: true, shownPage: 0, userChoseTab: false, isTabSwitching: true, isSearchActive: false))
        XCTAssertNil(newsServerTabPage(serverOpensAdded: true, shownPage: 0, userChoseTab: false, isTabSwitching: false, isSearchActive: true))
    }

    // MARK: Added's prompts

    private func facts(excludeArchive: Bool? = false, archived: Int? = 24, folders: [Int32]? = [2, 3], archiveAnswered: Bool? = false, foldersShown: Bool? = false) -> NewsAddedPromptFacts {
        return NewsAddedPromptFacts(excludeArchive: excludeArchive, archivedChannelCount: archived, foldersWithChannels: folders, archiveAnswered: archiveAnswered, foldersShown: foldersShown)
    }

    // Nothing shows before every fact is read: never decided on the settings' defaults.
    func testNothingShowsBeforeEveryFactIsRead() {
        XCTAssertNil(NewsAddedPrompts().prompt)
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(excludeArchive: nil)).prompt)
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(archived: nil)).prompt)
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(folders: nil)).prompt)
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(archiveAnswered: nil)).prompt)
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(foldersShown: nil)).prompt)
    }

    // The archive question first, while the archive has channels, Added takes them and it is unanswered.
    func testTheArchiveQuestionComesFirst() {
        XCTAssertEqual(NewsAddedPrompts(facts: self.facts()).prompt, .archive(count: 24))
    }

    // Answered (here or before), the archive question is gone and the folders question follows at once.
    func testAnAnsweredArchiveQuestionGivesWayToTheFolders() {
        var prompts = NewsAddedPrompts(facts: self.facts())
        prompts.answerArchive()
        XCTAssertEqual(prompts.prompt, .folders)
        XCTAssertEqual(NewsAddedPrompts(facts: self.facts(archiveAnswered: true)).prompt, .folders)
    }

    // A failed answer's save opens the question again.
    func testAFailedAnswerAsksAgain() {
        var prompts = NewsAddedPrompts(facts: self.facts())
        prompts.answerArchive()
        prompts.archiveAnswerFailed()
        XCTAssertEqual(prompts.prompt, .archive(count: 24))
    }

    // No archived channel on the device, or the archive already left out: the archive question is not asked, and the
    // folders question does not wait for it.
    func testTheFoldersQuestionDoesNotWaitForAnArchiveQuestionNeverAsked() {
        XCTAssertEqual(NewsAddedPrompts(facts: self.facts(archived: 0)).prompt, .folders)
        XCTAssertEqual(NewsAddedPrompts(facts: self.facts(excludeArchive: true)).prompt, .folders)
    }

    // The folders question needs a folder with a channel.
    func testNoFolderWithAChannelNoFoldersQuestion() {
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(folders: [], archiveAnswered: true)).prompt)
        XCTAssertNil(NewsAddedPrompts(facts: self.facts(archived: 0, folders: [])).prompt)
    }

    // Seen once, the folders block stays for the visit (its stored flag read back changes nothing) and is gone after.
    func testTheFoldersBlockShowsForOneVisit() {
        var prompts = NewsAddedPrompts(facts: self.facts(archiveAnswered: true))
        XCTAssertTrue(prompts.foldersSeen())
        XCTAssertFalse(prompts.foldersSeen())
        prompts.facts.foldersShown = true
        XCTAssertEqual(prompts.prompt, .folders)
        prompts.endVisit()
        XCTAssertNil(prompts.prompt)
    }

    // A block not seen yet waits for a visit that shows it: leaving News without seeing it keeps it for the next.
    func testAnUnseenFoldersBlockWaitsForTheNextVisit() {
        var prompts = NewsAddedPrompts(facts: self.facts(archiveAnswered: true))
        prompts.endVisit()
        XCTAssertEqual(prompts.prompt, .folders)
    }

    // Only the folders block begins a visit: seeing the archive question does not.
    func testOnlyTheFoldersBlockBeginsAVisit() {
        var prompts = NewsAddedPrompts(facts: self.facts())
        XCTAssertFalse(prompts.foldersSeen())
        XCTAssertFalse(prompts.showsFoldersThisVisit)
    }

    // The visit's block leaves if no folder holds a channel any more.
    func testTheVisitsBlockLeavesWithItsLastFolder() {
        var prompts = NewsAddedPrompts(facts: self.facts(archiveAnswered: true))
        XCTAssertTrue(prompts.foldersSeen())
        prompts.facts.foldersWithChannels = []
        XCTAssertNil(prompts.prompt)
    }

    // MARK: What the prompts save

    // Yes keeps the archive, No leaves it out; neither touches the folders (nil keeps them).
    func testTheArchiveAnswerKeepsTheFolders() {
        XCTAssertEqual(newsAddedArchiveAnswerSources(includeArchived: true), EngineFeedSourcesSettings(excludeArchive: false, filterIds: nil))
        XCTAssertEqual(newsAddedArchiveAnswerSources(includeArchived: false), EngineFeedSourcesSettings(excludeArchive: true, filterIds: nil))
    }

    // A chip toggles its folder only; other ids, folders without a chip included, stay.
    func testAChipTogglesItsFolderOnly() {
        XCTAssertEqual(newsAddedFolderSelection([2, 7], toggling: 3), [2, 7, 3])
        XCTAssertEqual(newsAddedFolderSelection([2, 7, 3], toggling: 2), [7, 3])
    }

    // The last chip deselected saves an empty list (every channel), never nil (which would keep the saved folders).
    func testDeselectingTheLastChipSavesEveryChannel() {
        let selection = newsAddedFolderSelection([4], toggling: 4)
        XCTAssertEqual(newsAddedFolderSources(selection: selection, savedExcludeArchive: false), EngineFeedSourcesSettings(excludeArchive: false, filterIds: []))
    }

    // The archive's flag goes out with every chip save, as saved: the server rewrites it with each.
    func testAChipSaveCarriesTheSavedArchiveFlag() {
        XCTAssertEqual(newsAddedFolderSources(selection: [2], savedExcludeArchive: true), EngineFeedSourcesSettings(excludeArchive: true, filterIds: [2]))
    }

    // Added reloads only for a save that changes its sources: the archive's flag, or the folders as a set.
    func testOnlyAChangeReloads() {
        var saved = EngineFeedSettings.default
        saved.filterIds = [2, 3]
        XCTAssertFalse(newsAddedSourcesChange(newsAddedArchiveAnswerSources(includeArchived: true), saved: saved))
        XCTAssertTrue(newsAddedSourcesChange(newsAddedArchiveAnswerSources(includeArchived: false), saved: saved))
        XCTAssertFalse(newsAddedSourcesChange(newsAddedFolderSources(selection: [3, 2], savedExcludeArchive: false), saved: saved))
        XCTAssertTrue(newsAddedSourcesChange(newsAddedFolderSources(selection: [3], savedExcludeArchive: false), saved: saved))
        XCTAssertTrue(newsAddedSourcesChange(newsAddedFolderSources(selection: [], savedExcludeArchive: false), saved: saved))
    }
}

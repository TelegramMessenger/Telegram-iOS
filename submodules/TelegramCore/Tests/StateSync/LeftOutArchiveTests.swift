import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The archive whose first page the server answered with server errors (`LeftOutArchive`): the main list's page is stored
/// without it, and `managedChatListHoles` asks for the archive with growing pauses until the server answers, also after a
/// restart. Found with an account whose archive `messages.getDialogs` answered `500 RPC_CALL_FAIL` every time: it showed no
/// chats at all, and with the archive merely left out it would never have shown the archive again.
final class LeftOutArchiveTests: StateSyncTestCase {
    private let archive = Namespaces.PeerGroup.archive
    private let archivedChat = StateSyncFixture.userPeerId(201)
    private let serverError = ScriptedAnswer.error(code: 500, text: "RPC_CALL_FAIL")

    private var archivePage: ScriptedAnswer {
        return .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(201), topMessage: 7)],
            messages: [self.incomingMessage(7, from: 201, date: self.baseDate - 1)],
            users: [StateSyncApi.user(id: 201, firstName: "U201")]
        ))
    }

    private func answer(_ answers: [ScriptedAnswer]) {
        for answer in answers {
            self.server.on(Name.getDialogs, answer)
        }
    }

    /// Answers the main list's page, which names the archive or not, and fills the main list's hole with it.
    private func fillMainList(namesTheArchive: Bool = true, archiveAnswers: [ScriptedAnswer] = []) {
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        let folder = Api.Dialog.dialogFolder(.init(flags: 0, folder: .folder(.init(flags: 0, id: 1, title: "Archived Chats", photo: nil)), peer: StateSyncApi.peerUser(200), topMessage: 0, unreadMutedPeersCount: 0, unreadUnmutedPeersCount: 0, unreadMutedMessagesCount: 0, unreadUnmutedMessagesCount: 0))
        self.answer([.result(StateSyncApi.dialogs(
            dialogs: (namesTheArchive ? [folder] : []) + [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 200, date: self.baseDate)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        ))] + archiveAnswers)
        let filled: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: topChatListHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(filled), true, "the fill did not complete")
        XCTAssertNotNil(self.fixture.message(self.messageId(StateSyncFixture.userPeerId(200), 10)))
    }

    private func manageHoles(pause: Double, stateManager: AccountStateManager? = nil) -> Disposable {
        return managedChatListHoles(network: self.network, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager, leftOutArchivePause: pause).start()
    }

    private func addFolder() {
        self.fixture.transaction { transaction -> Void in
            let _ = updateChatListFiltersState(transaction: transaction, { state in
                var state = state
                state.filters = [.allChats, .filter(id: 2, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .contacts, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))]
                return state
            })
        }
    }

    private var isNoted: Bool {
        return (self.fixture.transaction { $0.getPreferencesEntry(key: PreferencesKeys.leftOutArchive) } ?? nil) != nil
    }

    private var holes: [ChatListHole] {
        return self.fixture.transaction { $0.allChatListHoles(groupId: self.archive) } ?? []
    }

    private var archivedChats: [PeerId] {
        return self.fixture.transaction { $0.chatListGetAllPeerIds(groupId: self.archive) } ?? []
    }

    private var askedCount: Int {
        return self.server.requestNames.filter { $0 == Name.getDialogs }.count
    }

    private func checkThatTheArchiveArrived(file: StaticString = #filePath, line: UInt = #line) {
        self.fixture.eventually(timeout: 10.0, file: file, line: line) { self.archivedChats == [self.archivedChat] }
        XCTAssertFalse(self.isNoted, "the archive is still noted as left out", file: file, line: line)
        XCTAssertEqual(self.holes, [], file: file, line: line)
    }

    /// Twice for the main list's page, twice while the server still fails, once more when it answers, and the fill.
    func testTheArchiveArrivesWhenTheServerAnswersAgain() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fillMainList(archiveAnswers: [self.serverError, self.serverError])
        XCTAssertTrue(self.isNoted)
        XCTAssertEqual(self.holes, [topChatListHole])
        self.answer([self.serverError, self.serverError, self.archivePage, self.archivePage])

        let disposable = self.manageHoles(pause: 0.1)
        self.checkThatTheArchiveArrived()
        disposable.dispose()
        XCTAssertEqual(self.askedCount, 7)
    }

    /// Each pause is longer than the one before, and no request goes out at once.
    func testThePausesGrow() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fillMainList(archiveAnswers: [self.serverError, self.serverError])
        self.server.always(Name.getDialogs, { _ in self.serverError })
        let started = self.server.now
        let disposable = self.manageHoles(pause: 0.4)
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs, count: 6, timeout: 15.0))
        disposable.dispose()
        let times = [started] + self.server.requests.filter { $0.name == Name.getDialogs }.suffix(3).map { $0.sentAt }
        for (index, pause) in [0.4, 0.4, 0.8].enumerated() {
            XCTAssertGreaterThanOrEqual(times[index + 1] - times[index], pause - 0.05, "\(times)")
        }
    }

    func testTheArchiveArrivesAfterARestart() throws {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fillMainList(archiveAnswers: [self.serverError, self.serverError])
        XCTAssertTrue(try self.fixture.reopen(indexRules: StateSyncFixture.indexRules))
        XCTAssertTrue(self.isNoted)
        self.answer([self.archivePage, self.archivePage])

        let disposable = self.manageHoles(pause: 0.1)
        self.checkThatTheArchiveArrived()
        disposable.dispose()
    }

    /// With a folder every hole is filled without a view; a left-out archive's keeps its pauses.
    func testAFolderDoesNotAskForALeftOutArchiveSooner() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fillMainList(archiveAnswers: [self.serverError, self.serverError])
        self.addFolder()
        let disposable = self.manageHoles(pause: 60.0)
        XCTAssertFalse(self.server.waitForRequest(Name.getDialogs, count: 4, timeout: 1.0), "asked at once")
        disposable.dispose()
    }

    /// An account without an archive, and one whose archive came with the main list's page, ask nothing more.
    func testNothingMoreIsAskedWhenNothingWasLeftOut() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fillMainList(namesTheArchive: false)
        XCTAssertFalse(self.isNoted)
        let first = self.manageHoles(pause: 0.05)
        XCTAssertFalse(self.server.waitForRequest(Name.getDialogs, count: 2, timeout: 1.0), "asked for an archive that is not there")
        first.dispose()

        self.rebuildFixture()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fillMainList(archiveAnswers: [self.archivePage])
        XCTAssertFalse(self.isNoted)
        XCTAssertEqual(self.archivedChats, [self.archivedChat])
        let second = self.manageHoles(pause: 0.05)
        XCTAssertFalse(self.server.waitForRequest(Name.getDialogs, count: 3, timeout: 1.0), "asked again for an archive that came")
        second.dispose()
    }

    /// The core path: the note makes the machine fill the hole once the server answers.
    func testTheArchiveArrivesOnTheCorePath() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore)
        self.launchIdle()
        self.fillMainList(archiveAnswers: [self.serverError, self.serverError])
        self.answer([self.serverError, self.archivePage, self.archivePage])

        let disposable = self.manageHoles(pause: 0.1, stateManager: self.stateManager)
        self.checkThatTheArchiveArrived()
        disposable.dispose()
        self.drainOperationQueue()
        XCTAssertEqual(self.askedCount, 6)
    }

    /// The first launch's batch: a server error notes the archive as left out, no archive does not.
    func testAFirstLaunchNotesALeftOutArchive() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore)
        for (error, isLeftOut) in [(self.serverError, true), (.error(code: 400, text: "FOLDER_ID_INVALID"), false)] {
            self.rebuildFixture()
            self.fixture.seedAccount(state: nil)
            self.server.always(Name.getDialogFilters, { _ in .result(StateSyncApi.dialogFilters()) })
            self.server.on(Name.getState, .result(StateSyncApi.state(pts: 300, date: self.baseDate, seq: 20)))
            self.answer([.result(StateSyncApi.dialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)],
                messages: [self.incomingMessage(10, from: 200, date: self.baseDate)],
                users: [StateSyncApi.user(id: 200, firstName: "U200")]
            )), error])
            self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)) })
            self.makeStateManager()
            self.fixture.resetStateManager()
            self.isUpdating.wait { $0.last == false }
            self.drainOperationQueue()
            XCTAssertNotNil(self.fixture.message(self.messageId(StateSyncFixture.userPeerId(200), 10)))
            XCTAssertEqual(self.isNoted, isLeftOut)
        }
    }
}

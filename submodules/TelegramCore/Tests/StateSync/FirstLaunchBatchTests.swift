import Foundation
import XCTest
import SwiftSignalKit
import MtProtoKit
import TelegramApi
@testable import TelegramCore

/// The first launch's batch (`Network.requestFirstLaunchBatch`, M8b's E-1): `updates.getState`, then the root list's
/// and the archive's top pages ordered after it, answered only when each went out once and both pages were chained to
/// the state; otherwise the batch asks to be sent again. The account's folders (`messages.getDialogFilters`, the
/// owner: "First load the folder tabs in that batch") go out in the same turn, unchained: they carry no pts, so neither
/// their resend nor their error asks for a repeat (an error leaves them to the folders' sync).
final class FirstLaunchBatchTests: StateSyncTestCase {
    private let folders = StateSyncApi.dialogFilters(tags: true, folders: [.dialogFilterDefault, StateSyncApi.contactsFolder(id: 2, title: "Work")])

    private func scriptBatch() {
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 10, date: self.baseDate, seq: 1)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsSlice(count: 40)))
        self.server.on(Name.getDialogFilters, .result(self.folders))
    }

    private func runBatch(file: StaticString = #filePath, line: UInt = #line) -> NetworkFirstLaunchBatch? {
        let recorder = SignalRecorder<NetworkFirstLaunchBatch>()
        let disposable = self.network.requestFirstLaunchBatch(rootLimit: 50, archiveLimit: 32).start(next: { value in
            recorder.record(value)
        }, error: { error in
            XCTFail("the batch failed: \(error.errorDescription ?? "")", file: file, line: line)
        })
        let values = recorder.wait(file: file, line: line, until: { !$0.isEmpty })
        disposable.dispose()
        return values.first
    }

    func testTheBatchAnswersWhenEachWentOutOnceChained() {
        self.scriptBatch()
        guard case let .answered(state, root, archive, folders) = self.runBatch() else {
            XCTFail("the batch asked for a repeat")
            return
        }
        XCTAssertNotNil(folders, "the batch's folders")
        if case let .dialogFilters(data)? = folders {
            XCTAssertEqual(data.filters.count, 2)
            XCTAssertEqual(data.flags, 1)
        }
        guard case let .state(stateData) = state else {
            XCTFail("not a state")
            return
        }
        XCTAssertEqual(stateData.pts, 10)
        guard case .dialogs(.dialogs) = root, case .dialogs(.dialogsSlice) = archive else {
            XCTFail("the pages are not the root's and the archive's answers")
            return
        }
        let names = self.server.requests.map(\.name)
        XCTAssertEqual(names, [Name.getState, Name.getDialogs, Name.getDialogs, Name.getDialogFilters], "getState first, then both pages, then the folders")
        let requests = self.server.requests
        XCTAssertEqual(requests[1].payload, Api.functions.messages.getDialogs(flags: 1 << 1, folderId: 0, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: 50, hash: 0).1.makeData(), "the root (folder_id 0, as every main-list page), pinned chats included")
        XCTAssertEqual(requests[2].payload, Api.functions.messages.getDialogs(flags: 1 << 1, folderId: 1, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: 32, hash: 0).1.makeData(), "the archive (folder_id is flags.1), its pinned chats included")
        XCTAssertEqual(requests[3].payload, Api.functions.messages.getDialogFilters().1.makeData())
        XCTAssertTrue(requests[1].chained && requests[2].chained, "the pages are chained to the state")
        XCTAssertFalse(requests[3].chained, "the folders depend on nothing")
    }

    func testAFoldersErrorAnswersTheBatchWithoutFolders() {
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 10, date: self.baseDate, seq: 1)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsSlice(count: 40)))
        self.server.on(Name.getDialogFilters, .error(code: 400, text: "METHOD_INVALID"))
        guard case let .answered(_, _, _, folders) = self.runBatch() else {
            XCTFail("a folders error asked for a repeat")
            return
        }
        XCTAssertNil(folders)
    }

    func testAResentFoldersRequestDoesNotAskForARepeat() {
        self.scriptBatch()
        self.server.answerAsResent(Name.getDialogFilters)
        guard case let .answered(_, _, _, folders) = self.runBatch() else {
            XCTFail("folders that went out twice asked for a repeat")
            return
        }
        XCTAssertNotNil(folders)
    }

    func testAResentStateAsksForARepeat() {
        self.scriptBatch()
        self.server.answerAsResent(Name.getState)
        guard case .repeatNeeded = self.runBatch() else {
            XCTFail("a state that went out twice was taken")
            return
        }
    }

    func testAnUnchainedPageAsksForARepeat() {
        self.scriptBatch()
        self.server.answerUnchained(Name.getDialogs)
        guard case .repeatNeeded = self.runBatch() else {
            XCTFail("a page sent without invokeAfterMsg was taken")
            return
        }
    }

    func testAPageErrorIsThatPagesResult() {
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 10, date: self.baseDate, seq: 1)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogs, .error(code: 400, text: "FOLDER_ID_INVALID"))
        self.server.on(Name.getDialogFilters, .result(self.folders))
        guard case let .answered(_, root, archive, _) = self.runBatch() else {
            XCTFail("the batch asked for a repeat")
            return
        }
        guard case .dialogs = root, case let .error(error) = archive else {
            XCTFail("the archive's error is not its result")
            return
        }
        XCTAssertEqual(error.errorDescription, "FOLDER_ID_INVALID")
    }
}

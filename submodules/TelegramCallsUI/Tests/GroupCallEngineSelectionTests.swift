import XCTest
@testable import TelegramCallsUI

final class GroupCallEngineSelectionTests: XCTestCase {
    func testDefaultsKeepTheCustomEngineAndAShareConnection() {
        let selection = GroupCallEngineSelection.resolve(debugReferenceEngine: false, appConfigReferenceEngine: false, debugScreenAsCamera: false, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false))
    }

    func testTheDebugSwitchSelectsTheReferenceEngine() {
        let selection = GroupCallEngineSelection.resolve(debugReferenceEngine: true, appConfigReferenceEngine: false, debugScreenAsCamera: false, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: true, sendsScreenAsCamera: false))
    }

    func testTheAppConfigFlagSelectsTheReferenceEngine() {
        let selection = GroupCallEngineSelection.resolve(debugReferenceEngine: false, appConfigReferenceEngine: true, debugScreenAsCamera: false, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: true, sendsScreenAsCamera: false))
    }

    func testScreenAsCameraRunsOnTheReferenceEngine() {
        let selection = GroupCallEngineSelection.resolve(debugReferenceEngine: false, appConfigReferenceEngine: false, debugScreenAsCamera: true, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: true, sendsScreenAsCamera: true))
    }

    func testAStreamKeepsTheCustomEngineWhateverIsAsked() {
        let selection = GroupCallEngineSelection.resolve(debugReferenceEngine: true, appConfigReferenceEngine: true, debugScreenAsCamera: true, isStream: true)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false))
    }

    func testOnlyAnInAppShareFollowsTheReferenceEngine() {
        let reference = GroupCallEngineSelection(usesReferenceEngine: true, sendsScreenAsCamera: false)
        XCTAssertTrue(reference.shareUsesReferenceEngine(capturesInApp: true))
        XCTAssertFalse(reference.shareUsesReferenceEngine(capturesInApp: false))

        let custom = GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false)
        XCTAssertFalse(custom.shareUsesReferenceEngine(capturesInApp: true))
    }
}

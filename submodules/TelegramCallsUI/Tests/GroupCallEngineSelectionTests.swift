import XCTest
@testable import TelegramCallsUI

final class GroupCallEngineSelectionTests: XCTestCase {
    func testDefaultIsReference() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: false, debugScreenAsCamera: false, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: true, sendsScreenAsCamera: false))
    }

    func testAppConfigKillswitchSelectsCustom() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: true, debugScreenAsCamera: false, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false))
    }

    func testDebugCustomEngineSelectsCustom() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: true, appConfigCustomEngine: false, debugScreenAsCamera: false, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false))
    }

    // "Screen share as camera" runs on the reference engine only, so it keeps the reference engine even against the
    // switches back to custom.
    func testScreenAsCameraOverridesCustomSwitches() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: true, appConfigCustomEngine: true, debugScreenAsCamera: true, isStream: false)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: true, sendsScreenAsCamera: true))
    }

    func testStreamAlwaysUsesCustomEngine() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: true, appConfigCustomEngine: true, debugScreenAsCamera: true, isStream: true)
        XCTAssertEqual(selection, GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false))
        let byDefault = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: false, debugScreenAsCamera: false, isStream: true)
        XCTAssertEqual(byDefault, GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false))
    }

    // A share fed by the ReplayKit extension keeps the custom engine, whatever the main connection runs.
    func testReplayKitShareStaysCustom() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: false, debugScreenAsCamera: false, isStream: false)
        XCTAssertFalse(selection.shareUsesReferenceEngine(capturesInApp: false))
        XCTAssertTrue(selection.shareUsesReferenceEngine(capturesInApp: true))

        let custom = GroupCallEngineSelection.resolve(debugCustomEngine: true, appConfigCustomEngine: false, debugScreenAsCamera: false, isStream: false)
        XCTAssertFalse(custom.shareUsesReferenceEngine(capturesInApp: true))
        XCTAssertFalse(custom.shareUsesReferenceEngine(capturesInApp: false))
    }

    func testTheAv1DebugSwitchReachesOnlyTheInAppShare() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: false, debugScreenAsCamera: false, debugAv1ScreenSharing: true, isStream: false)
        XCTAssertTrue(selection.allowsAv1ScreenSharing)
        XCTAssertTrue(selection.shareAllowsAv1Sending(capturesInApp: true))
        XCTAssertFalse(selection.shareAllowsAv1Sending(capturesInApp: false))

        let off = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: false, debugScreenAsCamera: false, debugAv1ScreenSharing: false, isStream: false)
        XCTAssertFalse(off.shareAllowsAv1Sending(capturesInApp: true))
    }

    func testAStreamNeverSendsAv1() {
        let selection = GroupCallEngineSelection.resolve(debugCustomEngine: false, appConfigCustomEngine: false, debugScreenAsCamera: false, debugAv1ScreenSharing: true, isStream: true)
        XCTAssertFalse(selection.shareAllowsAv1Sending(capturesInApp: true))
    }

    // The server may send the killswitch as a number or as a JSON bool: AppConfiguration's JSON subscript hands a bool
    // over as a Swift Bool, which `as? Double` does not take.
    func testTheAppConfigSwitchTakesANumberOrABool() {
        XCTAssertTrue(GroupCallEngineSelection.appConfigSwitchIsOn(1.0 as Double))
        XCTAssertTrue(GroupCallEngineSelection.appConfigSwitchIsOn(true))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn(0.0 as Double))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn(false))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn(nil))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn("1"))
    }
}

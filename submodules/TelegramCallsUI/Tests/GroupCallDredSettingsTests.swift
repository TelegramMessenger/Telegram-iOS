import XCTest
@testable import TelegramCallsUI

// Opus DRED in group calls (docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md): senders are on by
// default, the server's `group_call_dred_loss` (`false`, 0 or a loss figure) changes that, and
// `ios_killswitch_disable_group_call_dred_receive` turns receiving off.
final class GroupCallDredSettingsTests: XCTestCase {
    // As PresentationGroupCall reads them: the app configuration's value for each key (TelegramCore's `JSON` hands a
    // JSON number over as a Double and a JSON boolean as a Bool).
    private func resolve(_ data: [String: Any]?, debugLossOverride: Int32? = nil) -> GroupCallDredSettings {
        return GroupCallDredSettings.resolve(
            lossValue: data?[GroupCallDredSettings.lossAppConfigurationKey],
            receiveKillswitchValue: data?[GroupCallDredSettings.receiveKillswitchAppConfigurationKey],
            debugLossOverride: debugLossOverride
        )
    }

    func testTheDefaultIsTwentyFivePercent() {
        XCTAssertEqual(GroupCallDredSettings.defaultFixedPacketLossPercent, 25)
    }

    func testNoConfigurationSendsTheDefaultAndReceives() {
        XCTAssertEqual(resolve(nil), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
        XCTAssertEqual(resolve([:]), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
    }

    func testTrueSendsTheDefault() {
        XCTAssertEqual(resolve(["group_call_dred_loss": true]).fixedPacketLossPercent, 25)
    }

    func testFalseOrZeroSendsNothing() {
        XCTAssertEqual(resolve(["group_call_dred_loss": false]).fixedPacketLossPercent, 0)
        XCTAssertEqual(resolve(["group_call_dred_loss": 0.0]).fixedPacketLossPercent, 0)
        XCTAssertTrue(resolve(["group_call_dred_loss": false]).receiveEnabled)
    }

    func testALossFigureFromTheServer() {
        XCTAssertEqual(resolve(["group_call_dred_loss": 10.0]).fixedPacketLossPercent, 10)
        XCTAssertEqual(resolve(["group_call_dred_loss": 1.0]).fixedPacketLossPercent, 1)
    }

    func testLossIsClampedToAPercentage() {
        XCTAssertEqual(resolve(["group_call_dred_loss": 150.0]).fixedPacketLossPercent, 100)
        XCTAssertEqual(resolve(["group_call_dred_loss": -3.0]).fixedPacketLossPercent, 0)
    }

    // A value of another type is read as absent: the default.
    func testAValueOfAnotherTypeIsTheDefault() {
        XCTAssertEqual(resolve(["group_call_dred_loss": "0"]).fixedPacketLossPercent, 25)
        XCTAssertEqual(resolve(["group_call_dred_loss": [25.0]]).fixedPacketLossPercent, 25)
    }

    func testTheDebugOverrideWins() {
        XCTAssertEqual(resolve(["group_call_dred_loss": 25.0], debugLossOverride: 30).fixedPacketLossPercent, 30)
        XCTAssertEqual(resolve(nil, debugLossOverride: 0).fixedPacketLossPercent, 0)
        XCTAssertEqual(resolve(["group_call_dred_loss": false], debugLossOverride: 25).fixedPacketLossPercent, 25)
    }

    // Debug Settings ▸ "Group calls: DRED loss" (nil: the server's), overridden in a debug build by
    // TG_GROUP_CALL_DRED_LOSS in the launch environment.
    func testTheDebugSettingOverridesTheServer() {
        XCTAssertNil(GroupCallDredSettings.lossOverride(environment: [:], debugSetting: nil))
        XCTAssertEqual(GroupCallDredSettings.lossOverride(environment: [:], debugSetting: 0), 0)
        XCTAssertEqual(GroupCallDredSettings.lossOverride(environment: [:], debugSetting: 50), 50)
        let settings = resolve(nil, debugLossOverride: GroupCallDredSettings.lossOverride(environment: [:], debugSetting: 0))
        XCTAssertEqual(settings.fixedPacketLossPercent, 0)
        XCTAssertTrue(settings.receiveEnabled)
        #if DEBUG
        XCTAssertEqual(GroupCallDredSettings.lossOverride(environment: ["TG_GROUP_CALL_DRED_LOSS": "10"], debugSetting: 50), 10)
        XCTAssertEqual(GroupCallDredSettings.lossOverride(environment: ["TG_GROUP_CALL_DRED_LOSS": "10"], debugSetting: nil), 10)
        #endif
    }

    func testTheKillswitchTurnsReceivingOff() {
        XCTAssertFalse(resolve(["ios_killswitch_disable_group_call_dred_receive": 1.0]).receiveEnabled)
        XCTAssertFalse(resolve(["ios_killswitch_disable_group_call_dred_receive": true]).receiveEnabled)
        XCTAssertTrue(resolve(["ios_killswitch_disable_group_call_dred_receive": 0.0]).receiveEnabled)
        XCTAssertEqual(resolve(["ios_killswitch_disable_group_call_dred_receive": true]).fixedPacketLossPercent, 25)
    }

    // Only a call that sends or receives DRED waits for the weights (OpusDredWeightsLoader).
    func testOnlyACallWithDredNeedsTheWeights() {
        XCTAssertTrue(resolve(nil).needsWeights)
        XCTAssertTrue(resolve(["group_call_dred_loss": false]).needsWeights)
        XCTAssertTrue(resolve(["ios_killswitch_disable_group_call_dred_receive": true]).needsWeights)
        XCTAssertFalse(resolve(["group_call_dred_loss": false, "ios_killswitch_disable_group_call_dred_receive": true]).needsWeights)
    }

    func testTheKeys() {
        XCTAssertEqual(GroupCallDredSettings.lossAppConfigurationKey, "group_call_dred_loss")
        XCTAssertEqual(GroupCallDredSettings.receiveKillswitchAppConfigurationKey, "ios_killswitch_disable_group_call_dred_receive")
    }
}

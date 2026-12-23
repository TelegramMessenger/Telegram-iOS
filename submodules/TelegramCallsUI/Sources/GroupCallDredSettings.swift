import Foundation

/// Opus DRED in group calls (docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md), read when a call
/// creates its engine.
///
/// - Sending: on by default, at `defaultFixedPacketLossPercent`. The server's `group_call_dred_loss` changes that:
///   `false` or 0 sends none, `true` the default, a number that loss figure (percent, clamped to 100); a value of any
///   other type counts as absent. With DRED on, every outgoing Opus packet carries 1 s of DRED, libopus told that fixed
///   loss figure whatever the network reports, at a fixed 40 kbit/s (`voice_chat_send_bitrate` then unused) and without
///   in-band FEC (tgcalls `group/GroupOpusDred.h`).
/// - Receiving: on unless `ios_killswitch_disable_group_call_dred_receive` is on (non-zero or `true`): lost audio is
///   rebuilt from incoming DRED, played late, and the rest concealed by Opus's neural concealment.
/// - Testing: Debug Settings ▸ "Group calls: DRED loss" (`ExperimentalUISettings.groupCallDredLossOverride`, every
///   build) sends DRED with the chosen figure (Off: none) whatever the server says; so do debug builds launched with
///   `TG_GROUP_CALL_DRED_LOSS=<percent>`, over the setting (on the simulator `SIMCTL_CHILD_TG_GROUP_CALL_DRED_LOSS=25`;
///   on a phone `devicectl … -e '{"TG_GROUP_CALL_DRED_LOSS":"25"}'`). Both apply to the next call's engine.
struct GroupCallDredSettings: Equatable {
    static let lossAppConfigurationKey = "group_call_dred_loss"
    static let receiveKillswitchAppConfigurationKey = "ios_killswitch_disable_group_call_dred_receive"
    static let debugLossEnvironmentKey = "TG_GROUP_CALL_DRED_LOSS"

    /// The loss figure senders tell libopus unless the server says otherwise (the design's quality report).
    static let defaultFixedPacketLossPercent: Int32 = 25

    /// 0: no DRED sent.
    var fixedPacketLossPercent: Int32
    var receiveEnabled: Bool

    /// `lossValue` and `receiveKillswitchValue` are the app configuration's values for the two keys (`data[key]`:
    /// TelegramCore's `JSON` gives a JSON boolean as a `Bool` and a JSON number as a `Double`).
    static func resolve(lossValue: Any?, receiveKillswitchValue: Any?, debugLossOverride: Int32?) -> GroupCallDredSettings {
        var loss = GroupCallDredSettings.defaultFixedPacketLossPercent
        if let enabled = lossValue as? Bool {
            loss = enabled ? GroupCallDredSettings.defaultFixedPacketLossPercent : 0
        } else if let value = lossValue as? Double, value.isFinite {
            loss = Int32(max(0.0, min(100.0, value)))
        }
        if let debugLossOverride {
            loss = max(0, min(100, debugLossOverride))
        }
        let receiveEnabled = !GroupCallEngineSelection.appConfigSwitchIsOn(receiveKillswitchValue)
        return GroupCallDredSettings(fixedPacketLossPercent: loss, receiveEnabled: receiveEnabled)
    }

    /// The loss figure that replaces the server's for testing: `TG_GROUP_CALL_DRED_LOSS` in a debug build's launch
    /// environment, else the Debug Settings value (`debugSetting`, nil: none).
    static func lossOverride(environment: [String: String], debugSetting: Int32?) -> Int32? {
        return GroupCallDredSettings.debugLossOverride(environment: environment) ?? debugSetting
    }

    /// Whether the call needs libopus's neural weights (OpusDredWeightsLoader) at all: it sends or receives DRED.
    var needsWeights: Bool {
        return self.fixedPacketLossPercent > 0 || self.receiveEnabled
    }

    /// `TG_GROUP_CALL_DRED_LOSS` in a debug build's launch environment; nil otherwise.
    static func debugLossOverride(environment: [String: String]) -> Int32? {
        #if DEBUG
        if let value = environment[GroupCallDredSettings.debugLossEnvironmentKey], let loss = Int32(value) {
            return loss
        }
        #endif
        return nil
    }
}

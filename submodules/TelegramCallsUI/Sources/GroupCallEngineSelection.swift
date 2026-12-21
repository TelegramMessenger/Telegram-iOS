import Foundation
import TelegramVoip

/// Which tgcalls engine a group call's connections run on, decided once, when the call creates its engine.
struct GroupCallEngineSelection: Equatable {
    /// The main connection runs `GroupInstanceReferenceImpl` (the default), and so does an in-app share's connection
    /// (`shareUsesReferenceEngine`). Otherwise both run `GroupInstanceCustomImpl`.
    var usesReferenceEngine: Bool
    /// An in-app share goes out as the main connection's camera video instead of a share connection of its
    /// own (Debug Settings ▸ "Group calls: screen share as camera"): a share then reaches viewers the way a
    /// camera does, which tells the server's handling of share connections apart from the rest.
    var sendsScreenAsCamera: Bool
    /// Debug Settings ▸ "Group calls: AV1 screen sharing" (or `debugAv1ScreenSharingOverride`): an in-app share's
    /// connection may send its top layer in AV1 (`shareAllowsAv1Sending`, `av1ScreencastLayers`; the engine still
    /// requires the SFU to list AV1).
    var allowsAv1ScreenSharing: Bool = false

    static let debugAv1ScreenSharingEnvironmentKey = "TG_GROUP_CALL_AV1_SCREEN_SHARING"

    /// How a share allowed to send AV1 sends it: split, the 240p layer in H264 and the top layer in AV1 (tgcalls'
    /// Top). A viewer without AV1 still gets the H264 layer, and it is the layer a bridge that parses no AV1 forwards to
    /// everyone. Both layers in AV1 (Every) until 2026-12-09.
    var av1ScreencastLayers: OngoingGroupCallContext.Av1ScreencastLayers {
        return .top
    }

    /// `TG_GROUP_CALL_AV1_SCREEN_SHARING` in a debug build's launch environment: "1" turns AV1 screen sharing on, "0"
    /// off, whatever Debug Settings hold (a phone: `devicectl … -e '{"TG_GROUP_CALL_AV1_SCREEN_SHARING":"1"}'`); nil
    /// otherwise.
    static func debugAv1ScreenSharingOverride(environment: [String: String]) -> Bool? {
        #if DEBUG
        switch environment[GroupCallEngineSelection.debugAv1ScreenSharingEnvironmentKey] {
        case "1":
            return true
        case "0":
            return false
        default:
            return nil
        }
        #else
        return nil
        #endif
    }

    /// The reference engine is the default; two switches go back to the custom one.
    /// - debugCustomEngine: Debug Settings ▸ "Group calls: custom engine".
    /// - appConfigCustomEngine: the `ios_calls_group_custom_impl` app-config killswitch (non-zero).
    /// - debugScreenAsCamera: Debug Settings ▸ "Group calls: screen share as camera", which runs on the
    ///   reference engine only and so keeps it whatever the two switches say.
    /// - debugAv1ScreenSharing: Debug Settings ▸ "Group calls: AV1 screen sharing".
    /// - isStream: a stream-audio call (an RTC live story's viewer) keeps the custom engine whatever is asked:
    ///   the reference engine has no connection modes, and a stream's viewer is always a broadcast listener.
    static func resolve(debugCustomEngine: Bool, appConfigCustomEngine: Bool, debugScreenAsCamera: Bool, debugAv1ScreenSharing: Bool = false, isStream: Bool) -> GroupCallEngineSelection {
        if isStream {
            return GroupCallEngineSelection(usesReferenceEngine: false, sendsScreenAsCamera: false)
        }
        return GroupCallEngineSelection(
            usesReferenceEngine: debugScreenAsCamera || !(debugCustomEngine || appConfigCustomEngine),
            sendsScreenAsCamera: debugScreenAsCamera,
            allowsAv1ScreenSharing: debugAv1ScreenSharing
        )
    }

    /// The `ios_calls_group_custom_impl` app-config value (`AppConfiguration.data[...]`) as a switch: on for a
    /// non-zero number or `true`; absent or anything else is off. A JSON bool arrives as a Swift `Bool`, which
    /// `as? Double` does not take.
    static func appConfigSwitchIsOn(_ value: Any?) -> Bool {
        if let value = value as? Double {
            return value != 0.0
        }
        if let value = value as? Bool {
            return value
        }
        return false
    }

    /// Whether a share's connection may send its top layer in AV1: the in-app capture only (a ReplayKit share keeps
    /// its old encoding).
    func shareAllowsAv1Sending(capturesInApp: Bool) -> Bool {
        return self.allowsAv1ScreenSharing && capturesInApp
    }

    /// A share's connection runs the reference engine with the call's main connection, when the share is
    /// the in-app capture; a share fed by the ReplayKit broadcast alone keeps the custom engine, which is the
    /// only one that encodes it as before (software H264, the old caps).
    func shareUsesReferenceEngine(capturesInApp: Bool) -> Bool {
        return self.usesReferenceEngine && capturesInApp
    }
}

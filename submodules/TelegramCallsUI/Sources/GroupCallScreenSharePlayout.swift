import Foundation
import TelegramVoip

// A viewer's smooth screen share, a debug experiment (Debug Settings ▸ "Group calls: smooth screen share (300 ms)"): a
// screen share's video waits at least 300 ms between arriving and being shown (WebRTC's minimum playout delay, which
// the engines apply to that endpoint's receive stream), so the jitter buffer absorbs uneven arrival at the cost of
// latency. Cameras keep WebRTC's own delay. Decided when the call starts.
//
// With it, Debug Settings ▸ "Group calls: steady video timing" schedules incoming video with tgcalls' steady model
// (group/SteadyVideoJitterTiming.h), whose render schedule holds still while delays stay inside the 300 ms; without that
// switch the reference engine measures WebRTC's own timing and logs what the steady model would have done. The model
// applies to every incoming video of the call, cameras included, and to the reference engine only.
struct GroupCallScreenSharePlayout: Equatable {
    // A debug build launched with this set to 1 or 0 turns the smooth share on or off whatever the setting says.
    static let debugEnvironmentKey = "TG_GROUP_CALL_SMOOTH_SCREEN_SHARE"
    // Likewise for the steady video timing.
    static let steadyTimingEnvironmentKey = "TG_GROUP_CALL_STEADY_VIDEO_TIMING"
    // The steady model assumes this delay (SteadyVideoJitterTiming::Config::minPlayoutDelayMs): change both together.
    static let smoothMinPlayoutDelayMs: Int32 = 300

    // 0: WebRTC's own delay.
    var presentationMinPlayoutDelayMs: Int32
    var videoJitterTiming: OngoingGroupCallContext.VideoJitterTiming

    static func resolve(debugSetting: Bool, environmentOverride: Bool?, steadyTimingSetting: Bool = false, steadyTimingOverride: Bool? = nil) -> GroupCallScreenSharePlayout {
        let isSmooth = environmentOverride ?? debugSetting
        let videoJitterTiming: OngoingGroupCallContext.VideoJitterTiming
        if !isSmooth {
            videoJitterTiming = .webrtc
        } else if steadyTimingOverride ?? steadyTimingSetting {
            videoJitterTiming = .steady
        } else {
            videoJitterTiming = .measure
        }
        return GroupCallScreenSharePlayout(
            presentationMinPlayoutDelayMs: isSmooth ? self.smoothMinPlayoutDelayMs : 0,
            videoJitterTiming: videoJitterTiming
        )
    }

    static func debugOverride(environment: [String: String]) -> Bool? {
        return self.debugSwitch(environment[self.debugEnvironmentKey])
    }

    static func steadyTimingOverride(environment: [String: String]) -> Bool? {
        return self.debugSwitch(environment[self.steadyTimingEnvironmentKey])
    }

    private static func debugSwitch(_ value: String?) -> Bool? {
        #if DEBUG
        switch value {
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

    func minPlayoutDelayMs(isPresentation: Bool) -> Int32 {
        return isPresentation ? self.presentationMinPlayoutDelayMs : 0
    }
}

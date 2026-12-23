import Foundation
import SwiftSignalKit

// Which media path a group call takes when its context is created. An RTMP stream (`callInfo.isStream`, known at init:
// the sheet's cached call, a story's kind) gets the app's stream player and no engine; every other call keeps its engine
// with the app-side listener player inside it (`OngoingGroupCallContext(…, broadcastPlayer: true)`).
enum GroupCallMediaPath: Equatable {
    case engine
    case streamPlayer

    static func choose(isRtmp: Bool) -> GroupCallMediaPath {
        return isRtmp ? .streamPlayer : .engine
    }

    // A joined call's kind, which decides its path at creation: an RTMP stream has no engine to fall back on, so taking
    // the engine path it never plays. A cached call can lack the kind (`CachedChannelData`'s active call reads `isStream`
    // back as nil after a relaunch, and a call first seen through the channel's full info has none until
    // `getCurrentGroupCall` answers), so an unknown kind is asked for first. An unanswered lookup keeps the old guess:
    // not a stream.
    static func resolvedStreamKind(cached: Bool?, lookup: @escaping () -> Signal<Bool?, NoError>) -> Signal<Bool, NoError> {
        if let cached {
            return .single(cached)
        }
        return lookup()
        |> map { isStream -> Bool in
            return isStream ?? false
        }
    }

    // The call pushes its own audio session at init unless it is an RTMP stream, whose player's session is the stream's
    // only one (two `.play` sessions would deactivate the call's, which makes a stream leave). A push deferred until the
    // call info arrived lost its activation and the fast join (broadcast Plan 6's final review).
    static func callPushesAudioSession(isRtmp: Bool) -> Bool {
        return !isRtmp
    }

    // A stream call joins before `getCurrentGroupCall` answers (the fast join) once its audio session activates; an RTMP
    // stream has no session of the call's, so it takes the fast join at init.
    static func joinsWithoutAudioSession(isRtmp: Bool) -> Bool {
        return isRtmp
    }

    // What a call context's broadcast join result plays. Listener-format parts go to the context's listener session. A
    // unified broadcast there (a stream whose `isRtmpStream` was wrong at creation) has no player left: no engine plays
    // unified parts, so the call stays connected in `none` and logs it.
    enum CallContextBroadcast: Equatable {
        case listener
        case unsupportedUnified
    }

    static func callContextBroadcast(isExternalStream: Bool) -> CallContextBroadcast {
        return isExternalStream ? .unsupportedUnified : .listener
    }
}

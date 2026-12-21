import Foundation

// The decisions behind both `ManagedAudioSession` implementations, as pure functions over the
// holders' types: which `AVAudioSession` configuration a holder needs, which holders may hold the
// session at the same time, the one configuration that serves all of them, and whose output mode
// decides the route. Kept free of AVFoundation so it is tested on the host
// (`//submodules/TelegramAudio:AudioSessionConcurrencyPolicyTests`); the AVFoundation mapping is in
// `AudioSessionBackend.swift`. Design: docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md.

enum AudioSessionCategory: Equatable {
    case ambient
    case playback
    case playAndRecord
}

enum AudioSessionMode: Equatable {
    case `default`
    case voiceChat
    case videoChat
    case videoRecording
}

struct AudioSessionCategoryOptions: OptionSet, Equatable {
    let rawValue: Int

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    static let mixWithOthers = AudioSessionCategoryOptions(rawValue: 1 << 0)
    static let allowBluetoothHFP = AudioSessionCategoryOptions(rawValue: 1 << 1)
    static let allowBluetoothA2DP = AudioSessionCategoryOptions(rawValue: 1 << 2)
    /// `playAndRecord` only.
    static let defaultToSpeaker = AudioSessionCategoryOptions(rawValue: 1 << 3)
}

struct AudioSessionConfiguration: Equatable {
    var category: AudioSessionCategory
    var mode: AudioSessionMode
    var options: AudioSessionCategoryOptions

    /// Whether activating the session leaves other apps' audio playing. An ambient session always
    /// mixes, whatever its options say.
    var isMixable: Bool {
        return self.category == .ambient || self.options.contains(.mixWithOthers)
    }

    var isCall: Bool {
        return self.mode == .voiceChat || self.mode == .videoChat
    }

    /// `ManagedAudioSessionImpl` deactivates the session before it switches to a mixable
    /// output-only session (`.play(mixWithOthers: true)`, `.ambient`); a mixing recording does not
    /// get that bounce, because stopping playback is exactly what it must not do.
    var bouncesBeforeApplying: Bool {
        switch self.category {
        case .ambient:
            return true
        case .playback:
            return self.options.contains(.mixWithOthers)
        case .playAndRecord:
            return false
        }
    }
}

/// The category a single holder needs. `.playWithPossiblePortOverride` (voice messages with
/// raise-to-listen) needs `playAndRecord` only to be able to route to the receiver.
func audioSessionCategory(for type: ManagedAudioSessionType, headphones: Bool, outputMode: AudioSessionOutputMode) -> AudioSessionCategory {
    switch type {
    case .ambient:
        return .ambient
    case .play:
        return .playback
    case .record, .voiceCall, .videoCall:
        return .playAndRecord
    case .playWithPossiblePortOverride:
        if headphones {
            return .playback
        } else {
            switch outputMode {
            case .custom(.speaker), .system:
                return .playAndRecord
            default:
                return .playback
            }
        }
    }
}

/// The options a holder asks for, given the category the session is going to have.
///
/// `respectsSystemRecordingInput` is Debug Settings ▸ "Recording: respect system microphone"
/// (`ManagedAudioSessionImpl.respectsSystemRecordingInput`, passed in so the policy stays host-testable). With it on, a
/// recording allows Bluetooth only as an A2DP output, never HFP: HFP offers a connected headset's hands-free microphone
/// as an input, and voice and video messages lost the system-selected USB microphone to AirPods that way (#307). A
/// Bluetooth headset's own microphone is then never used for recording. `speaker: false` reaches the speaker through
/// `.defaultToSpeaker` instead of the speaker port override, which `applyAudioSessionOutputMode` skips then: by #307's
/// diagnosis (not yet checked on a device) the override also moves the input to the built-in microphone.
private func audioSessionOptions(
    for type: ManagedAudioSessionType,
    category: AudioSessionCategory,
    respectsSystemRecordingInput: Bool
) -> AudioSessionCategoryOptions {
    var options: AudioSessionCategoryOptions = []
    switch type {
    case let .play(mixWithOthers):
        if mixWithOthers {
            options.insert(.mixWithOthers)
        }
    case .ambient:
        options.insert(.mixWithOthers)
    case .playWithPossiblePortOverride:
        if case .playAndRecord = category {
            options.insert(.allowBluetoothA2DP)
        }
    case .voiceCall, .videoCall:
        options.insert(.allowBluetoothHFP)
        options.insert(.allowBluetoothA2DP)
        options.insert(.mixWithOthers)
    case let .record(speaker, video, mixWithOthers):
        if respectsSystemRecordingInput {
            options.insert(.allowBluetoothA2DP)
            if !speaker {
                options.insert(.defaultToSpeaker)
            }
        } else {
            options.insert(.allowBluetoothHFP)
            if video {
                options.insert(.allowBluetoothA2DP)
            }
        }
        if mixWithOthers {
            options.insert(.mixWithOthers)
        }
    }
    return options
}

private func audioSessionMode(for type: ManagedAudioSessionType) -> AudioSessionMode {
    switch type {
    case .voiceCall:
        return .voiceChat
    case .videoCall:
        return .videoChat
    case .record(_, true, _):
        return .videoRecording
    default:
        return .default
    }
}

/// The configuration `ManagedAudioSessionImpl` applies for one holder. `respectsSystemRecordingInput`: see
/// `audioSessionOptions`.
func audioSessionConfiguration(
    for type: ManagedAudioSessionType,
    outputMode: AudioSessionOutputMode,
    headphones: Bool,
    respectsSystemRecordingInput: Bool = false
) -> AudioSessionConfiguration {
    let category = audioSessionCategory(for: type, headphones: headphones, outputMode: outputMode)
    return AudioSessionConfiguration(
        category: category,
        mode: audioSessionMode(for: type),
        options: audioSessionOptions(
            for: type,
            category: category,
            respectsSystemRecordingInput: respectsSystemRecordingInput
        )
    )
}

/// Holders as the concurrent session sees them; see the compatibility matrix in the spec.
enum AudioSessionHolderClass: Equatable {
    case call
    case recorder(mixes: Bool)
    case foregroundPlayer
    case mixablePlayer

    init(_ type: ManagedAudioSessionType) {
        switch type {
        case .voiceCall, .videoCall:
            self = .call
        case let .record(_, _, withOthers):
            self = .recorder(mixes: withOthers)
        case .play(mixWithOthers: false), .playWithPossiblePortOverride:
            self = .foregroundPlayer
        case .play(mixWithOthers: true), .ambient:
            self = .mixablePlayer
        }
    }

    /// Which holder's output mode decides the route: the call's over the recorder's over a
    /// player's.
    var routePriority: Int {
        switch self {
        case .call:
            return 3
        case .recorder:
            return 2
        case .foregroundPlayer:
            return 1
        case .mixablePlayer:
            return 0
        }
    }

    var mixes: Bool {
        switch self {
        case .call, .mixablePlayer:
            return true
        case let .recorder(mixes):
            return mixes
        case .foregroundPlayer:
            return false
        }
    }
}

enum AudioSessionHolderRelation: Equatable {
    case coexist
    case newerSuspendsOlder
    case newerWaitsForOlder
}

/// What happens when a holder of type `newer` is pushed while a holder of type `older` exists.
///
/// Every "suspends" and "waits" here is what `ManagedAudioSessionImpl` does today: a call takes the
/// session from everything and a second call waits for the first (`SharedCallAudioContext` retires
/// the previous call's device after pushing the new holder, which relies on the new one waiting); a
/// recorder waits behind a call; "Pause Music While Recording" pauses in-app playback too; a new
/// foreground player pauses the previous one; a recorder replaces a recorder. What is new is every
/// "coexist": players under calls and recorders, mixing recordings next to playback, mixable sounds
/// next to anything.
func audioSessionHolderRelation(newer: ManagedAudioSessionType, older: ManagedAudioSessionType) -> AudioSessionHolderRelation {
    switch (AudioSessionHolderClass(newer), AudioSessionHolderClass(older)) {
    case (.call, .call):
        return .newerWaitsForOlder
    case (.call, _):
        return .newerSuspendsOlder
    case (.recorder, .call):
        return .newerWaitsForOlder
    case (.recorder, .recorder):
        return .newerSuspendsOlder
    case (.recorder(mixes: true), _):
        return .coexist
    case (.recorder(mixes: false), _):
        return .newerSuspendsOlder
    case (.foregroundPlayer, .foregroundPlayer):
        return .newerSuspendsOlder
    case (.foregroundPlayer, _):
        return .coexist
    case (.mixablePlayer, _):
        return .coexist
    }
}

/// A holder as the policy sees it: its type, and whether it opted into recording during calls (a voice
/// message; a video message pushes the same type and does not).
struct AudioSessionPolicyHolder: Equatable {
    let type: ManagedAudioSessionType
    let recordsDuringCalls: Bool

    init(type: ManagedAudioSessionType, recordsDuringCalls: Bool = false) {
        self.type = type
        self.recordsDuringCalls = recordsDuringCalls
    }
}

/// `audioSessionHolderRelation(newer:older:)` for holders: a recorder that records during calls coexists with
/// a call instead of waiting for it (it joins the call's session unchanged; the call mutes itself meanwhile).
/// A call pushed over it still suspends it.
func audioSessionHolderRelation(newer: AudioSessionPolicyHolder, older: AudioSessionPolicyHolder) -> AudioSessionHolderRelation {
    if newer.recordsDuringCalls, case .recorder = AudioSessionHolderClass(newer.type), AudioSessionHolderClass(older.type) == .call {
        return .coexist
    }
    return audioSessionHolderRelation(newer: newer.type, older: older.type)
}

enum AudioSessionHolderAdmission: Equatable {
    case admitted
    case waiting
    case suspended
}

/// Admission of every holder, oldest first. A holder waits if an older holder makes it wait (only
/// calls do, and calls are never suspended, so a wait cannot depend on a suspension). It is
/// suspended if a newer holder that is itself admitted suspends it — a holder that is waiting or
/// suspended takes nothing from anyone.
///
/// `callSessionIsLive`: whether the call's session is up — CallKit has activated it, or a call
/// without CallKit has set it up itself. Until then everything pushed after a call waits for it,
/// as with the stack: the call's holder exists from ringing (incoming) or from CallKit's start
/// action (outgoing), and media started then would run in a session CallKit has not activated yet.
func audioSessionAdmission(_ types: [ManagedAudioSessionType], callSessionIsLive: Bool = true) -> [AudioSessionHolderAdmission] {
    return audioSessionAdmission(types.map { AudioSessionPolicyHolder(type: $0) }, callSessionIsLive: callSessionIsLive)
}

func audioSessionAdmission(_ holders: [AudioSessionPolicyHolder], callSessionIsLive: Bool = true) -> [AudioSessionHolderAdmission] {
    let types = holders.map { $0.type }
    var result: [AudioSessionHolderAdmission] = Array(repeating: .admitted, count: types.count)
    for i in 0 ..< types.count {
        for j in 0 ..< i {
            if audioSessionHolderRelation(newer: holders[i], older: holders[j]) == .newerWaitsForOlder || (!callSessionIsLive && AudioSessionHolderClass(types[j]) == .call) {
                result[i] = .waiting
                break
            }
        }
    }
    for i in (0 ..< types.count).reversed() {
        if result[i] != .admitted {
            continue
        }
        for j in (i + 1) ..< types.count {
            if result[j] == .admitted && audioSessionHolderRelation(newer: holders[j], older: holders[i]) == .newerSuspendsOlder {
                result[i] = .suspended
                break
            }
        }
    }
    return result
}

/// The index, among `types` (all admitted, oldest first), of the holder whose output mode decides
/// the route: the highest `routePriority`, the newest of equals.
func audioSessionRouteOwner(_ types: [ManagedAudioSessionType]) -> Int? {
    var result: Int?
    for i in 0 ..< types.count {
        if let current = result {
            if AudioSessionHolderClass(types[i]).routePriority >= AudioSessionHolderClass(types[current]).routePriority {
                result = i
            }
        } else {
            result = i
        }
    }
    return result
}

/// The one configuration that serves every admitted holder (oldest first), or nil if there is none.
///
/// - A call is a fixed point: with a call admitted the configuration is exactly the call's. The
///   call's audio device compares the live session with its own configuration when it starts and
///   reconfigures the session itself when they differ, which resets the output override.
/// - Otherwise: `playAndRecord` if anyone needs it, else `playback` if anyone plays, else `ambient`;
///   `videoRecording` mode for a video recorder; the union of everyone's options, restricted to what
///   the category accepts; mixable only if every holder mixes.
///
/// For a single holder this is `audioSessionConfiguration(for:outputMode:headphones:respectsSystemRecordingInput:)`.
///
/// `respectsSystemRecordingInput` (see `audioSessionOptions`) changes only a recorder's options, so it does not apply
/// under a call (a voice message recorded during one joins the call's session, HFP included), and a recorder's
/// `.defaultToSpeaker` is in the union next to a player too: the recorder owns the route then anyway.
func mergedAudioSessionConfiguration(
    _ holders: [(type: ManagedAudioSessionType, outputMode: AudioSessionOutputMode)],
    headphones: Bool,
    respectsSystemRecordingInput: Bool = false
) -> AudioSessionConfiguration? {
    if holders.isEmpty {
        return nil
    }
    for holder in holders {
        if case .call = AudioSessionHolderClass(holder.type) {
            return audioSessionConfiguration(
                for: holder.type,
                outputMode: holder.outputMode,
                headphones: headphones,
                respectsSystemRecordingInput: respectsSystemRecordingInput
            )
        }
    }

    var categories: [AudioSessionCategory] = []
    var mode: AudioSessionMode = .default
    var allMix = true
    for holder in holders {
        categories.append(audioSessionCategory(for: holder.type, headphones: headphones, outputMode: holder.outputMode))
        if audioSessionMode(for: holder.type) == .videoRecording {
            mode = .videoRecording
        }
        if !AudioSessionHolderClass(holder.type).mixes {
            allMix = false
        }
    }
    let category: AudioSessionCategory
    if categories.contains(.playAndRecord) {
        category = .playAndRecord
    } else if categories.contains(.playback) {
        category = .playback
    } else {
        category = .ambient
    }

    var options: AudioSessionCategoryOptions = []
    for holder in holders {
        options.formUnion(audioSessionOptions(
            for: holder.type,
            category: category,
            respectsSystemRecordingInput: respectsSystemRecordingInput
        ))
    }
    if category != .playAndRecord {
        options.subtract([.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker])
    }
    if allMix {
        options.insert(.mixWithOthers)
    } else {
        options.remove(.mixWithOthers)
    }
    return AudioSessionConfiguration(category: category, mode: mode, options: options)
}

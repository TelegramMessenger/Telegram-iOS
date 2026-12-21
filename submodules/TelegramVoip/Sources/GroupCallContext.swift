import Foundation
import SwiftSignalKit
import TgVoipWebrtc
import TelegramCore
import CoreMedia
#if os(iOS)
import BroadcastPlayback
#endif

#if os(macOS)
public class OngoingCallContext {
    public class AudioDevice {
        
    }
}
public func callLogsPath(account: Account) -> String {
    return account.basePath + "/calls"
}
#endif


final class ContextQueueImpl: NSObject, OngoingCallThreadLocalContextQueueWebrtc {
    private let queue: Queue
    
    init(queue: Queue) {
        self.queue = queue
        
        super.init()
    }
    
    func dispatch(_ f: @escaping () -> Void) {
        self.queue.async {
            f()
        }
    }
    
    func dispatch(after seconds: Double, block f: @escaping () -> Void) {
        self.queue.after(seconds, f)
    }
    
    func isCurrent() -> Bool {
        return self.queue.isCurrent()
    }
    
    func scheduleBlock(_ f: @escaping () -> Void, after timeout: Double) -> GroupCallDisposable {
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: {
            f()
        }, queue: self.queue)
        timer.start()
        
        return GroupCallDisposable(block: {
            timer.invalidate()
        })
    }
}

// Where a call's connection mode goes: the engine knows only `none` and `rtc`; broadcast, and the call's keep flag (a
// promotion keeps broadcast playing until RTC connects), are the listener session's. A context without a session (the
// screencast contexts) idles its engine in `none` for a broadcast.
struct GroupCallModeRouting: Equatable {
    enum EngineMode: Equatable {
        case none
        case rtc
    }

    var engine: EngineMode
    // nil without a session.
    var session: OngoingGroupCallContext.ConnectionMode?
    var keepBroadcast: Bool

    static func route(_ mode: OngoingGroupCallContext.ConnectionMode, keepBroadcastConnectedIfWasEnabled: Bool, hasSession: Bool) -> GroupCallModeRouting {
        let engine: EngineMode = mode == .rtc ? .rtc : .none
        if hasSession {
            return GroupCallModeRouting(engine: engine, session: mode, keepBroadcast: keepBroadcastConnectedIfWasEnabled)
        } else {
            return GroupCallModeRouting(engine: engine, session: nil, keepBroadcast: false)
        }
    }
}

// Whether the engine is told its routed mode, and whether the context then asks it for a new join payload: the call joins
// again on every new payload (`PresentationGroupCall`'s `joinPayload` subscription), and the engine regenerates its ssrcs
// whenever it enters `none`, even from `none`. With the listener session playing broadcast the engine idles in `none`, so
// a broadcast must not ask for a new payload: the call would join again with a new ssrc and stop itself on the stale
// update about its old one (found on the simulator, 2026-11-03: every listener and RTC live story on the app-side player
// went silent 0.4 s after joining). A rejoin or a promotion (`requestCall`'s `none`) still gets its fresh payload.
// nil: leave the engine as it is.
struct GroupCallEngineModeChange: Equatable {
    var mode: GroupCallModeRouting.EngineMode
    var emitsJoinPayload: Bool

    static func change(for connectionMode: OngoingGroupCallContext.ConnectionMode, sessionPlaysBroadcast: Bool, engineMode: GroupCallModeRouting.EngineMode) -> GroupCallEngineModeChange? {
        if !sessionPlaysBroadcast {
            let engine = GroupCallModeRouting.route(connectionMode, keepBroadcastConnectedIfWasEnabled: false, hasSession: false).engine
            return GroupCallEngineModeChange(mode: engine, emitsJoinPayload: connectionMode != .rtc)
        }
        switch connectionMode {
        case .broadcast:
            return engineMode == .none ? nil : GroupCallEngineModeChange(mode: .none, emitsJoinPayload: false)
        case .none:
            return GroupCallEngineModeChange(mode: .none, emitsJoinPayload: true)
        case .rtc:
            return GroupCallEngineModeChange(mode: .rtc, emitsJoinPayload: false)
        }
    }
}

public enum BroadcastPartSubject {
    case audio
    case video(channelId: Int32, quality: OngoingGroupCallContext.VideoChannel.Quality)
}

// A part source's answer: the part's timestamp, the server's answer time in seconds, its status and, on success, its
// bytes (empty otherwise).
public struct BroadcastPartResponse: Equatable {
    public enum Status: Equatable {
        case success
        case notReady
        case resyncNeeded
    }

    public var timestampMilliseconds: Int64
    public var responseTimestamp: Double
    public var status: Status
    public var data: Data

    public init(timestampMilliseconds: Int64, responseTimestamp: Double, status: Status, data: Data) {
        self.timestampMilliseconds = timestampMilliseconds
        self.responseTimestamp = responseTimestamp
        self.status = status
        self.data = data
    }
}

public protocol BroadcastPartSource: AnyObject {
    func requestTime(completion: @escaping (Int64) -> Void) -> Disposable
    func requestPart(timestampMilliseconds: Int64, durationMilliseconds: Int64, subject: BroadcastPartSubject, completion: @escaping (BroadcastPartResponse) -> Void, rejoinNeeded: @escaping () -> Void) -> Disposable
}

final class NetworkBroadcastPartSource: BroadcastPartSource {
    private let queue: Queue
    private let engine: TelegramEngine
    private let callId: Int64
    private let accessHash: Int64
    private let isExternalStream: Bool
    private var dataSource: AudioBroadcastDataSource?
    
    #if DEBUG
    // Real parts for the broadcast decoders' fixtures (submodules/TgVoipWebrtc/BroadcastMedia/CLAUDE.md, "Real parts"):
    // with TG_BROADCAST_PART_CAPTURE=1 in the environment or -broadcastPartCapture on the launch arguments, every
    // loaded part is written whole to <caches>/broadcast-parts.
    private let captureDirectory: URL?

    static func capturesParts(environment: [String: String], arguments: [String]) -> Bool {
        return environment["TG_BROADCAST_PART_CAPTURE"] == "1" || arguments.contains("-broadcastPartCapture")
    }
    #endif

    init(queue: Queue, engine: TelegramEngine, callId: Int64, accessHash: Int64, isExternalStream: Bool) {
        self.queue = queue
        self.engine = engine
        self.callId = callId
        self.accessHash = accessHash
        self.isExternalStream = isExternalStream

        #if DEBUG
        if NetworkBroadcastPartSource.capturesParts(environment: ProcessInfo.processInfo.environment, arguments: ProcessInfo.processInfo.arguments), let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let directory = caches.appendingPathComponent("broadcast-parts", isDirectory: true)
            let _ = try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            self.captureDirectory = directory
        } else {
            self.captureDirectory = nil
        }
        #endif
    }

    func requestTime(completion: @escaping (Int64) -> Void) -> Disposable {
        if self.isExternalStream {
            let dataSource: Signal<AudioBroadcastDataSource?, NoError>
            if let dataSourceValue = self.dataSource {
                dataSource = .single(dataSourceValue)
            } else {
                dataSource = self.engine.calls.getAudioBroadcastDataSource(callId: self.callId, accessHash: self.accessHash)
            }
            
            let engine = self.engine
            let callId = self.callId
            let accessHash = self.accessHash
            
            return (dataSource
            |> deliverOn(self.queue)
            |> mapToSignal { [weak self] dataSource -> Signal<Int64?, NoError> in
                if let dataSource = dataSource {
                    self?.dataSource = dataSource
                    return engine.calls.requestStreamState(dataSource: dataSource, callId: callId, accessHash: accessHash)
                    |> mapToSignal { value in
                        if let value {
                            return .single(value.channels.first?.latestTimestamp ?? 0)
                        } else {
                            return engine.calls.serverTime()
                            |> map(Optional.init)
                        }
                    }
                } else {
                    return .single(nil)
                }
            }
            |> deliverOn(self.queue)).start(next: { result in
                if let result {
                    completion(result)
                } else {
                    completion(0)
                }
            })
        } else {
            return self.engine.calls.serverTime().start(next: { result in
                completion(result)
            })
        }
    }

    func requestPart(timestampMilliseconds: Int64, durationMilliseconds: Int64, subject: BroadcastPartSubject, completion: @escaping (BroadcastPartResponse) -> Void, rejoinNeeded: @escaping () -> Void) -> Disposable {
        let timestampIdMilliseconds: Int64
        if timestampMilliseconds != 0 {
            timestampIdMilliseconds = timestampMilliseconds
        } else {
            timestampIdMilliseconds = (Int64((Date().timeIntervalSince1970) * 1000.0) / durationMilliseconds) * durationMilliseconds
        }
        
        let dataSource: Signal<AudioBroadcastDataSource?, NoError>
        if let dataSourceValue = self.dataSource {
            dataSource = .single(dataSourceValue)
        } else {
            dataSource = self.engine.calls.getAudioBroadcastDataSource(callId: self.callId, accessHash: self.accessHash)
        }

        let callId = self.callId
        let accessHash = self.accessHash
        let engine = self.engine
        
        let queue = self.queue
        let signal = dataSource
        |> deliverOn(self.queue)
        |> mapToSignal { [weak self] dataSource -> Signal<GetAudioBroadcastPartResult?, NoError> in
            if let dataSource = dataSource {
                self?.dataSource = dataSource
                switch subject {
                case .audio:
                    return engine.calls.getAudioBroadcastPart(dataSource: dataSource, callId: callId, accessHash: accessHash, timestampIdMilliseconds: timestampIdMilliseconds, durationMilliseconds: durationMilliseconds)
                    |> map(Optional.init)
                case let .video(channelId, quality):
                    let mappedQuality: Int32
                    switch quality {
                    case .thumbnail:
                        mappedQuality = 0
                    case .medium:
                        mappedQuality = 1
                    case .full:
                        mappedQuality = 2
                    }
                    return engine.calls.getVideoBroadcastPart(dataSource: dataSource, callId: callId, accessHash: accessHash, timestampIdMilliseconds: timestampIdMilliseconds, durationMilliseconds: durationMilliseconds, channelId: channelId, quality: mappedQuality)
                    |> map(Optional.init)
                }
            } else {
                return .single(nil)
                |> delay(2.0, queue: queue)
            }
        }
        |> deliverOn(self.queue)
            
        #if DEBUG
        let captureDirectory = self.captureDirectory
        let captureName: String
        switch subject {
        case .audio:
            captureName = "audio-\(timestampIdMilliseconds).bin"
        case let .video(channelId, quality):
            let qualityIndex: Int
            switch quality {
            case .thumbnail:
                qualityIndex = 0
            case .medium:
                qualityIndex = 1
            case .full:
                qualityIndex = 2
            }
            captureName = "video-\(channelId)-\(qualityIndex)-\(timestampIdMilliseconds).bin"
        }
        #endif

        return signal.start(next: { result in
            guard let result = result else {
                completion(BroadcastPartResponse(timestampMilliseconds: timestampIdMilliseconds, responseTimestamp: Double(timestampIdMilliseconds) / 1000.0, status: .notReady, data: Data()))
                return
            }
            let part: BroadcastPartResponse
            switch result.status {
            case let .data(dataValue):
                #if DEBUG
                if let captureDirectory = captureDirectory {
                    let _ = try? dataValue.write(to: captureDirectory.appendingPathComponent(captureName))
                }
                #endif
                part = BroadcastPartResponse(timestampMilliseconds: timestampIdMilliseconds, responseTimestamp: result.responseTimestamp, status: .success, data: dataValue)
            case .notReady:
                part = BroadcastPartResponse(timestampMilliseconds: timestampIdMilliseconds, responseTimestamp: result.responseTimestamp, status: .notReady, data: Data())
            case .resyncNeeded:
                part = BroadcastPartResponse(timestampMilliseconds: timestampIdMilliseconds, responseTimestamp: result.responseTimestamp, status: .resyncNeeded, data: Data())
            case .rejoinNeeded:
                rejoinNeeded()
                return
            }
            
            completion(part)
        })
    }
}

public protocol OngoingGroupCallEncryptionContext: AnyObject {
    func encrypt(message: Data, plaintextPrefixLength: Int) -> Data?
    func decrypt(message: Data, userId: Int64) -> Data?
}

public final class OngoingGroupCallContext {
    public struct AudioStreamData {
        public var engine: TelegramEngine
        public var callId: Int64
        public var accessHash: Int64
        public var isExternalStream: Bool
        
        public init(engine: TelegramEngine, callId: Int64, accessHash: Int64, isExternalStream: Bool) {
            self.engine = engine
            self.callId = callId
            self.accessHash = accessHash
            self.isExternalStream = isExternalStream
        }
    }
    
    public enum ConnectionMode {
        case none
        case rtc
        case broadcast
    }
    
    public enum VideoContentType {
        case none
        case generic
        case screencast
        /// A screencast captured in-app (ScreenCaptureKit, iOS 27): hardware H264 at level 5.2, up to
        /// 60 fps, 2 Mbit/s. `.screencast` (the ReplayKit broadcast) encodes as before.
        case screencastInApp
        /// A main (camera) connection whose video is the in-app screen capture, encoded as `.screencastInApp`
        /// is: Debug Settings ▸ "Group calls: screen share as camera", reference engine only.
        case genericInAppScreenCapture
    }

    /// How an in-app screen share allowed to send AV1 (`allowAv1ScreencastSending`) sends it (tgcalls
    /// `GroupAv1ScreencastLayers`, "AV1 in group calls" in its guide).
    public enum Av1ScreencastLayers {
        /// One layer, AV1 as the share's codec: a viewer without AV1 sees nothing.
        case single
        /// Two layers: the 240p one in H264, the top one in AV1 (WebRTC's mixed-codec simulcast).
        case top
        /// Both of two layers in AV1, WebRTC's AV1 simulcast (the engine's default).
        case every
    }

    /// How incoming video frames are scheduled for display, the debug smooth screen share's (tgcalls
    /// `GroupVideoJitterTiming`, `group/SteadyVideoJitterTiming.h`). The reference engine only; every incoming video of
    /// the call, cameras included.
    public enum VideoJitterTiming {
        /// WebRTC's own timing.
        case webrtc
        /// WebRTC's timing, with the steady model's report (`SteadyVideoTiming #N …`) in the call log every 5 s.
        case measure
        /// The steady model: a video's render schedule holds still while its delays stay inside 300 ms.
        case steady
    }

    public struct NetworkState: Equatable {
        public var isConnected: Bool
        public var isTransitioningFromBroadcastToRtc: Bool
        public var isBroadcast: Bool
        
        public init(isConnected: Bool, isTransitioningFromBroadcastToRtc: Bool, isBroadcast: Bool) {
            self.isConnected = isConnected
            self.isTransitioningFromBroadcastToRtc = isTransitioningFromBroadcastToRtc
            self.isBroadcast = isBroadcast
        }
    }
    
    public enum AudioLevelKey: Hashable {
        case local
        case source(UInt32)
    }

    public struct MediaChannelDescription {
        public enum Kind {
            case audio
            case video
        }

        public var kind: Kind
        public var peerId: Int64
        public var audioSsrc: UInt32
        public var videoDescription: String?

        public init(kind: Kind, peerId: Int64, audioSsrc: UInt32, videoDescription: String?) {
            self.kind = kind
            self.peerId = peerId
            self.audioSsrc = audioSsrc
            self.videoDescription = videoDescription
        }
    }

    public struct VideoChannel: Equatable {
        public enum Quality {
            case thumbnail
            case medium
            case full
        }

        public struct SsrcGroup: Equatable {
            public var semantics: String
            public var ssrcs: [UInt32]

            public init(semantics: String, ssrcs: [UInt32]) {
                self.semantics = semantics
                self.ssrcs = ssrcs
            }
        }

        public var audioSsrc: UInt32
        public var peerId: Int64
        public var endpointId: String
        public var ssrcGroups: [SsrcGroup]
        public var minQuality: Quality
        public var maxQuality: Quality
        /// The least time this channel's frames wait between arriving and being shown, in ms (WebRTC's minimum playout
        /// delay); 0: WebRTC's own delay. A viewer's smooth screen share asks 300 for a screen share's channel.
        public var minPlayoutDelayMs: Int32

        public init(audioSsrc: UInt32, peerId: Int64, endpointId: String, ssrcGroups: [SsrcGroup], minQuality: Quality, maxQuality: Quality, minPlayoutDelayMs: Int32 = 0) {
            self.audioSsrc = audioSsrc
            self.peerId = peerId
            self.endpointId = endpointId
            self.ssrcGroups = ssrcGroups
            self.minQuality = minQuality
            self.maxQuality = maxQuality
            self.minPlayoutDelayMs = minPlayoutDelayMs
        }
    }

    public final class VideoFrameData {
        public final class NativeBuffer {
            public let pixelBuffer: CVPixelBuffer

            init(pixelBuffer: CVPixelBuffer) {
                self.pixelBuffer = pixelBuffer
            }
        }

        public final class NV12Buffer {
            private let wrapped: CallVideoFrameNV12Buffer

            public var width: Int {
                return Int(self.wrapped.width)
            }

            public var height: Int {
                return Int(self.wrapped.height)
            }

            public var y: Data {
                return self.wrapped.y
            }

            public var strideY: Int {
                return Int(self.wrapped.strideY)
            }

            public var uv: Data {
                return self.wrapped.uv
            }

            public var strideUV: Int {
                return Int(self.wrapped.strideUV)
            }

            init(wrapped: CallVideoFrameNV12Buffer) {
                self.wrapped = wrapped
            }
        }

        public final class I420Buffer {
            // A WebRTC frame's buffer, read through without copying, or planes decoded by the broadcast player.
            private struct Planes {
                let width: Int
                let height: Int
                let y: Data
                let strideY: Int
                let u: Data
                let strideU: Int
                let v: Data
                let strideV: Int
            }

            private enum Storage {
                case wrapped(CallVideoFrameI420Buffer)
                case planes(Planes)
            }

            private let storage: Storage

            public var width: Int {
                switch self.storage {
                case let .wrapped(wrapped):
                    return Int(wrapped.width)
                case let .planes(planes):
                    return planes.width
                }
            }

            public var height: Int {
                switch self.storage {
                case let .wrapped(wrapped):
                    return Int(wrapped.height)
                case let .planes(planes):
                    return planes.height
                }
            }

            public var y: Data {
                switch self.storage {
                case let .wrapped(wrapped):
                    return wrapped.y
                case let .planes(planes):
                    return planes.y
                }
            }

            public var strideY: Int {
                switch self.storage {
                case let .wrapped(wrapped):
                    return Int(wrapped.strideY)
                case let .planes(planes):
                    return planes.strideY
                }
            }

            public var u: Data {
                switch self.storage {
                case let .wrapped(wrapped):
                    return wrapped.u
                case let .planes(planes):
                    return planes.u
                }
            }

            public var strideU: Int {
                switch self.storage {
                case let .wrapped(wrapped):
                    return Int(wrapped.strideU)
                case let .planes(planes):
                    return planes.strideU
                }
            }

            public var v: Data {
                switch self.storage {
                case let .wrapped(wrapped):
                    return wrapped.v
                case let .planes(planes):
                    return planes.v
                }
            }

            public var strideV: Int {
                switch self.storage {
                case let .wrapped(wrapped):
                    return Int(wrapped.strideV)
                case let .planes(planes):
                    return planes.strideV
                }
            }

            init(wrapped: CallVideoFrameI420Buffer) {
                self.storage = .wrapped(wrapped)
            }

            init(width: Int, height: Int, y: Data, strideY: Int, u: Data, strideU: Int, v: Data, strideV: Int) {
                self.storage = .planes(Planes(width: width, height: height, y: y, strideY: strideY, u: u, strideU: strideU, v: v, strideV: strideV))
            }
        }

        public enum Buffer {
            case argb(NativeBuffer)
            case bgra(NativeBuffer)
            case native(NativeBuffer)
            case nv12(NV12Buffer)
            case i420(I420Buffer)
        }

        public let buffer: Buffer
        public let width: Int
        public let height: Int
        public let orientation: OngoingCallVideoOrientation
        public let deviceRelativeOrientation: OngoingCallVideoOrientation?
        public let mirrorHorizontally: Bool
        public let mirrorVertically: Bool
        /// The frame's RTP timestamp (90 kHz, the sender's stamp); 0 when it has none (a local preview, the broadcast
        /// player's frames).
        public let rtpTimestamp: UInt32

        public init(frameData: CallVideoFrameData) {
            if let nativeBuffer = frameData.buffer as? CallVideoFrameNativePixelBuffer {
                if CVPixelBufferGetPixelFormatType(nativeBuffer.pixelBuffer) == kCVPixelFormatType_32ARGB {
                    self.buffer = .argb(NativeBuffer(pixelBuffer: nativeBuffer.pixelBuffer))
                } else if CVPixelBufferGetPixelFormatType(nativeBuffer.pixelBuffer) == kCVPixelFormatType_32BGRA {
                    self.buffer = .bgra(NativeBuffer(pixelBuffer: nativeBuffer.pixelBuffer))
                } else {
                    self.buffer = .native(NativeBuffer(pixelBuffer: nativeBuffer.pixelBuffer))
                }
            } else if let nv12Buffer = frameData.buffer as? CallVideoFrameNV12Buffer {
                self.buffer = .nv12(NV12Buffer(wrapped: nv12Buffer))
            } else if let i420Buffer = frameData.buffer as? CallVideoFrameI420Buffer {
                self.buffer = .i420(I420Buffer(wrapped: i420Buffer))
            } else {
                preconditionFailure()
            }

            self.width = Int(frameData.width)
            self.height = Int(frameData.height)
            self.orientation = OngoingCallVideoOrientation(frameData.orientation)
            if frameData.hasDeviceRelativeOrientation {
                self.deviceRelativeOrientation = OngoingCallVideoOrientation(frameData.deviceRelativeOrientation)
            } else {
                self.deviceRelativeOrientation = nil
            }
            self.mirrorHorizontally = frameData.mirrorHorizontally
            self.mirrorVertically = frameData.mirrorVertically
            self.rtpTimestamp = frameData.rtpTimestamp
        }

        // A frame decoded by the broadcast player through VideoToolbox (BroadcastMediaC.h); `rotation` is the part
        // header's (0, 90, 180, 270).
        public init(pixelBuffer: CVPixelBuffer, rotation: Int32) {
            let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
            if pixelFormat == kCVPixelFormatType_32ARGB {
                self.buffer = .argb(NativeBuffer(pixelBuffer: pixelBuffer))
            } else if pixelFormat == kCVPixelFormatType_32BGRA {
                self.buffer = .bgra(NativeBuffer(pixelBuffer: pixelBuffer))
            } else {
                self.buffer = .native(NativeBuffer(pixelBuffer: pixelBuffer))
            }
            self.width = CVPixelBufferGetWidth(pixelBuffer)
            self.height = CVPixelBufferGetHeight(pixelBuffer)
            self.orientation = OngoingCallVideoOrientation(broadcastRotation: rotation)
            self.deviceRelativeOrientation = nil
            self.mirrorHorizontally = false
            self.mirrorVertically = false
            self.rtpTimestamp = 0
        }

        // A frame the broadcast player decoded in software (BroadcastMediaC.h); the planes are owned by the frame.
        public init(i420Width width: Int, height: Int, y: Data, strideY: Int, u: Data, strideU: Int, v: Data, strideV: Int, rotation: Int32) {
            self.buffer = .i420(I420Buffer(width: width, height: height, y: y, strideY: strideY, u: u, strideU: strideU, v: v, strideV: strideV))
            self.width = width
            self.height = height
            self.orientation = OngoingCallVideoOrientation(broadcastRotation: rotation)
            self.deviceRelativeOrientation = nil
            self.mirrorHorizontally = false
            self.mirrorVertically = false
            self.rtpTimestamp = 0
        }
    }

    public struct Stats {
        public struct IncomingVideoStats {
            public var receivingQuality: Int
            public var availableQuality: Int
        }

        public var incomingVideoStats: [String: IncomingVideoStats]
    }
    
    public final class Tone {
        public let samples: Data
        public let sampleRate: Int
        public let loopCount: Int
        
        public init(samples: Data, sampleRate: Int, loopCount: Int) {
            self.samples = samples
            self.sampleRate = sampleRate
            self.loopCount = loopCount
        }
    }
    
    private final class Impl {
        let queue: Queue
        let context: GroupCallThreadLocalContext
#if os(iOS)
        let audioDevice: OngoingCallContext.AudioDevice?
#endif
        
        let joinPayload = Promise<(String, UInt32)>()
        let networkState = ValuePromise<NetworkState>(NetworkState(isConnected: false, isTransitioningFromBroadcastToRtc: false, isBroadcast: false), ignoreRepeated: true)
        let isMuted = ValuePromise<Bool>(true, ignoreRepeated: true)
        let isNoiseSuppressionEnabled = ValuePromise<Bool>(true, ignoreRepeated: true)
        let audioLevels = ValuePipe<[(AudioLevelKey, Float, Bool)]>()
        let ssrcActivities = ValuePipe<[UInt32]>()
        let signalBars = ValuePromise<Int32>(0)

        private var currentRequestedVideoChannels: [VideoChannel] = []
        
        private let broadcastPartsSource = Atomic<BroadcastPartSource?>(value: nil)
        // The mode the engine was last told (it starts in `none`).
        private var engineMode: GroupCallModeRouting.EngineMode = .none
#if os(iOS)
        // The app-side broadcast player (with `broadcastPlayer`): the engine idles in `none` while the session plays,
        // and the call's network state is the session's.
        private var broadcastSession: BroadcastListenerSession?
        private var broadcastPlatform: GroupCallBroadcastPlatform?
        private var broadcastVideoOutput: GroupCallBroadcastVideoOutput?
        private let broadcastNetworkTypeDisposable = MetaDisposable()
        private var broadcastLevels = GroupCallBroadcastLevels()
#endif
        
        private let audioSessionActiveDisposable = MetaDisposable()
        
        private let logPath: String
        private let tempStatsLogFile: EngineTempBox.File
        
        init(
            queue: Queue,
            inputDeviceId: String,
            outputDeviceId: String,
            audioSessionActive: Signal<Bool, NoError>,
            video: OngoingCallVideoCapturer?,
            requestMediaChannelDescriptions: @escaping (Set<UInt32>, @escaping ([MediaChannelDescription]) -> Void) -> Disposable,
            rejoinNeeded: @escaping () -> Void,
            outgoingAudioBitrateKbit: Int32?,
            dredFixedPacketLossPercent: Int32,
            dredReceiveEnabled: Bool,
            opusDnnWeights: Data?,
            videoContentType: VideoContentType,
            enableNoiseSuppression: Bool,
            disableAudioInput: Bool,
            enableSystemMute: Bool,
            useReferenceImpl: Bool,
            prioritizeVP8: Bool,
            logPath: String,
            onMutedSpeechActivityDetected: @escaping (Bool) -> Void,
            isConference: Bool,
            audioIsActiveByDefault: Bool,
            isStream: Bool,
            sharedAudioDevice: OngoingCallContext.AudioDevice?,
            encryptionContext: OngoingGroupCallEncryptionContext?,
            allowAv1ScreencastSending: Bool,
            av1ScreencastLayers: Av1ScreencastLayers,
            videoJitterTiming: VideoJitterTiming,
            broadcastPlayer: Bool
        ) {
            self.queue = queue
            
            self.logPath = logPath
            
            self.tempStatsLogFile = EngineTempBox.shared.tempFile(fileName: "CallStats.json")
            let tempStatsLogPath = self.tempStatsLogFile.path
            
#if os(iOS)
            if sharedAudioDevice == nil && !isStream {
                self.audioDevice = OngoingCallContext.AudioDevice.create(enableSystemMute: false, enableMicrophone: true)
            } else {
                self.audioDevice = sharedAudioDevice
            }
            let audioDevice = self.audioDevice
#endif
            var networkStateUpdatedImpl: ((GroupCallNetworkState) -> Void)?
            var audioLevelsUpdatedImpl: (([NSNumber]) -> Void)?
            var activityUpdatedImpl: (([UInt32]) -> Void)?
            
            let _videoContentType: OngoingGroupCallVideoContentType
            switch videoContentType {
            case .generic:
                _videoContentType = .generic
            case .screencast:
                _videoContentType = .screencast
            case .screencastInApp:
                _videoContentType = .screencastInApp
            case .genericInAppScreenCapture:
                _videoContentType = .genericInAppScreenCapture
            case .none:
                _videoContentType = .none
            }
            
#if os(iOS)
            self.context = GroupCallThreadLocalContext(
                queue: ContextQueueImpl(queue: queue),
                networkStateUpdated: { state in
                    networkStateUpdatedImpl?(state)
                },
                audioLevelsUpdated: { levels in
                    audioLevelsUpdatedImpl?(levels)
                },
                activityUpdated: { ssrcs in
                    activityUpdatedImpl?(ssrcs.map { $0.uint32Value })
                },
                inputDeviceId: inputDeviceId,
                outputDeviceId: outputDeviceId,
                videoCapturer: video?.impl,
                requestMediaChannelDescriptions: { ssrcs, completion in
                    final class OngoingGroupCallMediaChannelDescriptionTaskImpl : NSObject, OngoingGroupCallMediaChannelDescriptionTask {
                        private let disposable: Disposable

                        init(disposable: Disposable) {
                            self.disposable = disposable
                        }

                        func cancel() {
                            self.disposable.dispose()
                        }
                    }

                    let disposable = requestMediaChannelDescriptions(Set(ssrcs.map { $0.uint32Value }), { channels in
                        completion(channels.map { channel -> OngoingGroupCallMediaChannelDescription in
                            let mappedType: OngoingGroupCallMediaChannelType
                            switch channel.kind {
                            case .audio:
                                mappedType = .audio
                            case .video:
                                mappedType = .video
                            }
                            return OngoingGroupCallMediaChannelDescription(
                                type: mappedType,
                                peerId: channel.peerId,
                                audioSsrc: channel.audioSsrc,
                                videoDescription: channel.videoDescription
                            )
                        })
                    })

                    return OngoingGroupCallMediaChannelDescriptionTaskImpl(disposable: disposable)
                },
                outgoingAudioBitrateKbit: outgoingAudioBitrateKbit ?? 32,
                dredFixedPacketLossPercent: dredFixedPacketLossPercent,
                dredReceiveEnabled: dredReceiveEnabled,
                opusDnnWeights: opusDnnWeights,
                videoContentType: _videoContentType,
                enableNoiseSuppression: enableNoiseSuppression,
                disableAudioInput: disableAudioInput,
                enableSystemMute: enableSystemMute,
                prioritizeVP8: prioritizeVP8,
                logPath: logPath,
                statsLogPath: tempStatsLogPath,
                onMutedSpeechActivityDetected: { value in
                    onMutedSpeechActivityDetected(value)
                },
                audioDevice: audioDevice?.impl,
                isConference: isConference,
                isActiveByDefault: audioIsActiveByDefault,
                encryptDecrypt: encryptionContext.flatMap { encryptionContext in
                    return { data, userId, isEncrypt, plaintextPrefixLength in
                        if isEncrypt {
                            return encryptionContext.encrypt(message: data, plaintextPrefixLength: Int(plaintextPrefixLength))
                        } else {
                            return encryptionContext.decrypt(message: data, userId: userId)
                        }
                    }
                },
                useReferenceImpl: useReferenceImpl,
                allowAv1ScreencastSending: allowAv1ScreencastSending,
                av1ScreencastLayers: {
                    switch av1ScreencastLayers {
                    case .single:
                        return .single
                    case .top:
                        return .top
                    case .every:
                        return .every
                    }
                }(),
                videoJitterTiming: {
                    switch videoJitterTiming {
                    case .webrtc:
                        return .webRtc
                    case .measure:
                        return .measure
                    case .steady:
                        return .steady
                    }
                }()
            )
#else
            self.context = GroupCallThreadLocalContext(
                queue: ContextQueueImpl(queue: queue),
                networkStateUpdated: { state in
                    networkStateUpdatedImpl?(state)
                },
                audioLevelsUpdated: { levels in
                    audioLevelsUpdatedImpl?(levels)
                },
                activityUpdated: { ssrcs in
                    activityUpdatedImpl?(ssrcs.map { $0.uint32Value })
                },
                inputDeviceId: inputDeviceId,
                outputDeviceId: outputDeviceId,
                videoCapturer: video?.impl,
                requestMediaChannelDescriptions: { ssrcs, completion in
                    final class OngoingGroupCallMediaChannelDescriptionTaskImpl : NSObject, OngoingGroupCallMediaChannelDescriptionTask {
                        private let disposable: Disposable

                        init(disposable: Disposable) {
                            self.disposable = disposable
                        }

                        func cancel() {
                            self.disposable.dispose()
                        }
                    }

                    let disposable = requestMediaChannelDescriptions(Set(ssrcs.map { $0.uint32Value }), { channels in
                        completion(channels.map { channel -> OngoingGroupCallMediaChannelDescription in
                            let mappedType: OngoingGroupCallMediaChannelType
                            switch channel.kind {
                            case .audio:
                                mappedType = .audio
                            case .video:
                                mappedType = .video
                            }
                            return OngoingGroupCallMediaChannelDescription(
                                type: mappedType,
                                peerId: channel.peerId,
                                audioSsrc: channel.audioSsrc,
                                videoDescription: channel.videoDescription
                            )
                        })
                    })

                    return OngoingGroupCallMediaChannelDescriptionTaskImpl(disposable: disposable)
                },
                outgoingAudioBitrateKbit: outgoingAudioBitrateKbit ?? 32,
                dredFixedPacketLossPercent: dredFixedPacketLossPercent,
                dredReceiveEnabled: dredReceiveEnabled,
                opusDnnWeights: opusDnnWeights,
                videoContentType: _videoContentType,
                enableNoiseSuppression: enableNoiseSuppression,
                disableAudioInput: disableAudioInput,
                prioritizeVP8: prioritizeVP8,
                logPath: logPath,
                statsLogPath: tempStatsLogPath,
                audioDevice: nil,
                isConference: isConference,
                isActiveByDefault: audioIsActiveByDefault,
                encryptDecrypt: encryptionContext.flatMap { encryptionContext in
                    return { data, userId, isEncrypt, plaintextPrefixLength in
                        if isEncrypt {
                            return encryptionContext.encrypt(message: data, plaintextPrefixLength: Int(plaintextPrefixLength))
                        } else {
                            return encryptionContext.decrypt(message: data, userId: userId)
                        }
                    }
                }
            )
#endif
            
            let queue = self.queue
            
            networkStateUpdatedImpl = { [weak self] state in
                queue.async {
                    guard let strongSelf = self else {
                        return
                    }
#if os(iOS)
                    if let session = strongSelf.broadcastSession {
                        session.setRtcConnected(state.isConnected)
                        return
                    }
#endif
                    strongSelf.networkState.set(NetworkState(isConnected: state.isConnected, isTransitioningFromBroadcastToRtc: false, isBroadcast: false))
                }
            }
            
            let audioLevels = self.audioLevels
            audioLevelsUpdatedImpl = { [weak self] levels in
                var mappedLevels: [(AudioLevelKey, Float, Bool)] = []
                var i = 0
                while i < levels.count {
                    let uintValue = levels[i].uint32Value
                    let key: AudioLevelKey
                    if uintValue == 0 {
                        key = .local
                    } else {
                        key = .source(uintValue)
                    }
                    mappedLevels.append((key, levels[i + 1].floatValue, levels[i + 2].boolValue))
                    i += 3
                }
                queue.async {
#if os(iOS)
                    if let self, self.broadcastSession != nil {
                        audioLevels.putNext(self.broadcastLevels.merged(into: mappedLevels))
                        return
                    }
#endif
                    audioLevels.putNext(mappedLevels)
                }
            }
            
            let ssrcActivities = self.ssrcActivities
            activityUpdatedImpl = { ssrcs in
                queue.async {
                    ssrcActivities.putNext(ssrcs)
                }
            }
            
            let signalBars = self.signalBars
            self.context.signalBarsChanged = { value in
                queue.async {
                    signalBars.set(value)
                }
            }
            
            self.context.emitJoinPayload({ [weak self] payload, ssrc in
                queue.async {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.joinPayload.set(.single((payload, ssrc)))
                }
            })
            
#if os(iOS)
            if broadcastPlayer {
                let broadcastPartsSource = self.broadcastPartsSource
                let videoOutput = GroupCallBroadcastVideoOutput()
                let platform = GroupCallBroadcastPlatform(queue: queue, audioCore: self.context.broadcastAudioCore, fetcher: {
                    return broadcastPartsSource.with { $0 }.map { GroupCallBroadcastFetcher(source: $0) }
                }, videoOutput: videoOutput, rejoinNeeded: rejoinNeeded)
                let session = BroadcastListenerSession(platform: platform, log: { text in
                    Logger.shared.log("BroadcastListenerSession", text)
                })
                let networkState = self.networkState
                session.networkStateUpdated = { state in
                    networkState.set(NetworkState(isConnected: state.isConnected, isTransitioningFromBroadcastToRtc: state.isTransitioningFromBroadcastToRtc, isBroadcast: state.mode == .broadcast))
                }
                // Held for the engine's next levels emission (`GroupCallBroadcastLevels`).
                session.levelsUpdated = { [weak self] levels in
                    self?.broadcastLevels.add(levels)
                }
                self.broadcastVideoOutput = videoOutput
                self.broadcastPlatform = platform
                self.broadcastSession = session
            }
#endif

            if sharedAudioDevice == nil {
                self.audioSessionActiveDisposable.set((audioSessionActive
                |> deliverOn(queue)).start(next: { [weak self] isActive in
                    guard let `self` = self else {
                        return
                    }
                    //                self.audioDevice?.setManualAudioSessionIsActive(isActive)
                    #if os(iOS)
                    self.context.setManualAudioSessionIsActive(isActive)
                    #endif
                }))
            }
        }
        
        deinit {
            self.audioSessionActiveDisposable.dispose()
#if os(iOS)
            // The core is the context's: the session stops and the platform closes while it still lives.
            self.broadcastNetworkTypeDisposable.dispose()
            self.broadcastSession?.stop()
            self.broadcastPlatform?.close()
#endif
        }
        
        func setJoinResponse(payload: String) {
            self.context.setJoinResponsePayload(payload)
        }
        
        func setAudioStreamData(audioStreamData: AudioStreamData?) {
            if let audioStreamData = audioStreamData {
                let broadcastPartsSource = NetworkBroadcastPartSource(queue: self.queue, engine: audioStreamData.engine, callId: audioStreamData.callId, accessHash: audioStreamData.accessHash, isExternalStream: audioStreamData.isExternalStream)
                let _ = self.broadcastPartsSource.swap(broadcastPartsSource)
#if os(iOS)
                if let session = self.broadcastSession {
                    // One bandwidth estimate per network class, shared with HLS (the spec's "Quality selection").
                    self.broadcastNetworkTypeDisposable.set((audioStreamData.engine.account.networkType
                    |> deliverOn(self.queue)).start(next: { [weak session] networkType in
                        session?.setNetworkClass(broadcastNetworkClass(networkType))
                    }))
                }
#endif
            }
        }
        
        func addSsrcs(ssrcs: [UInt32]) {
        }
        
        func removeSsrcs(ssrcs: [UInt32]) {
            if ssrcs.isEmpty {
                return
            }
            self.context.removeSsrcs(ssrcs.map { ssrc in
                return ssrc as NSNumber
            })
        }

        func removeIncomingVideoSource(_ ssrc: UInt32) {
            self.context.removeIncomingVideoSource(ssrc)
        }
        
        func setVolume(ssrc: UInt32, volume: Double) {
            self.context.setVolumeForSsrc(ssrc, volume: volume)
#if os(iOS)
            self.broadcastSession?.setVolume(ssrc: ssrc, volume: Float(volume))
#endif
        }

        func setRequestedVideoChannels(_ channels: [VideoChannel]) {
            if self.currentRequestedVideoChannels != channels {
                self.currentRequestedVideoChannels = channels

                self.context.setRequestedVideoChannels(channels.map { channel -> OngoingGroupCallRequestedVideoChannel in
                    let mappedMinQuality: OngoingGroupCallRequestedVideoQuality
                    switch channel.minQuality {
                    case .thumbnail:
                        mappedMinQuality = .thumbnail
                    case .medium:
                        mappedMinQuality = .medium
                    case .full:
                        mappedMinQuality = .full
                    }
                    let mappedMaxQuality: OngoingGroupCallRequestedVideoQuality
                    switch channel.maxQuality {
                    case .thumbnail:
                        mappedMaxQuality = .thumbnail
                    case .medium:
                        mappedMaxQuality = .medium
                    case .full:
                        mappedMaxQuality = .full
                    }
                    let requested = OngoingGroupCallRequestedVideoChannel(
                        audioSsrc: channel.audioSsrc,
                        userId: channel.peerId,
                        endpointId: channel.endpointId,
                        ssrcGroups: channel.ssrcGroups.map { group in
                            return OngoingGroupCallSsrcGroup(
                                semantics: group.semantics,
                                ssrcs: group.ssrcs.map { $0 as NSNumber })
                        },
                        minQuality: mappedMinQuality,
                        maxQuality: mappedMaxQuality
                    )
#if os(iOS)
                    requested.minPlayoutDelayMs = channel.minPlayoutDelayMs
#endif
                    return requested
                })
#if os(iOS)
                self.broadcastSession?.setRequestedVideoChannels(channels.map { channel in
                    return BroadcastVideoChannelRequest(endpointId: channel.endpointId, minQuality: Impl.broadcastQuality(channel.minQuality), maxQuality: Impl.broadcastQuality(channel.maxQuality))
                })
#endif
            }
        }

#if os(iOS)
        private static func broadcastQuality(_ quality: VideoChannel.Quality) -> BroadcastQuality {
            switch quality {
            case .thumbnail:
                return .thumbnail
            case .medium:
                return .medium
            case .full:
                return .full
            }
        }
#endif
        
        func stop(account: Account?, reportCallId: CallId?, debugLog: Promise<String?>) {
#if os(iOS)
            self.broadcastSession?.stop()
            self.broadcastPlatform?.close()
#endif
            self.context.stop()
            
            let logPath = self.logPath
            var statsLogPath = ""
            if !logPath.isEmpty {
                statsLogPath = logPath + ".json"
            }
            let tempStatsLogPath = self.tempStatsLogFile.path
            
            debugLog.set(.single(nil))
            
            let queue = self.queue
            self.context.stop({
                queue.async {
                    if !statsLogPath.isEmpty, let account {
                        let logsPath = callLogsPath(account: account)
                        let _ = try? FileManager.default.createDirectory(atPath: logsPath, withIntermediateDirectories: true, attributes: nil)
                        let _ = try? FileManager.default.moveItem(atPath: tempStatsLogPath, toPath: statsLogPath)
                    }
                    
                    if let callId = reportCallId, !statsLogPath.isEmpty, let data = try? Data(contentsOf: URL(fileURLWithPath: statsLogPath)), let dataString = String(data: data, encoding: .utf8), let account {
                        let engine = TelegramEngine(account: account)
                        let _ = engine.calls.saveCallDebugLog(callId: callId, log: dataString).start(next: { result in
                            switch result {
                            case .sendFullLog:
                                if !logPath.isEmpty {
                                    let _ = engine.calls.saveCompleteCallDebugLog(callId: callId, logPath: logPath).start()
                                }
                            case .done:
                                break
                            }
                        })
                    }
                }
            })
        }
        
        func setConnectionMode(_ connectionMode: ConnectionMode, keepBroadcastConnectedIfWasEnabled: Bool) {
#if os(iOS)
            let hasSession = self.broadcastSession != nil
#else
            let hasSession = false
#endif
            if let change = GroupCallEngineModeChange.change(for: connectionMode, sessionPlaysBroadcast: hasSession, engineMode: self.engineMode) {
                self.setEngineConnectionMode(change.mode, emitsJoinPayload: change.emitsJoinPayload)
            }
#if os(iOS)
            let routing = GroupCallModeRouting.route(connectionMode, keepBroadcastConnectedIfWasEnabled: keepBroadcastConnectedIfWasEnabled, hasSession: hasSession)
            if let session = self.broadcastSession, let routedMode = routing.session {
                let sessionMode: BroadcastHandoffCoordinator.Mode
                switch routedMode {
                case .none:
                    sessionMode = .none
                case .rtc:
                    sessionMode = .rtc
                case .broadcast:
                    sessionMode = .broadcast
                }
                session.setMode(sessionMode, keepBroadcastIfWasEnabled: routing.keepBroadcast)
            }
#endif
        }

        private func setEngineConnectionMode(_ engineMode: GroupCallModeRouting.EngineMode, emitsJoinPayload: Bool) {
            self.engineMode = engineMode
            let mappedConnectionMode: OngoingCallConnectionMode
            switch engineMode {
            case .none:
                mappedConnectionMode = .none
            case .rtc:
                mappedConnectionMode = .rtc
            }
            self.context.setConnectionMode(mappedConnectionMode)
            
            if emitsJoinPayload {
                self.joinPayload.set(.never())
                
                let queue = self.queue
                self.context.emitJoinPayload({ [weak self] payload, ssrc in
                    queue.async {
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.joinPayload.set(.single((payload, ssrc)))
                    }
                })
            }
        }
        
        func setIsMuted(_ isMuted: Bool) {
            self.isMuted.set(isMuted)
            self.context.setIsMuted(isMuted)
        }

        // Live captions: iOS's context only (Telegram-Mac's has a caption sink of its own).
        #if os(iOS)
        func setCaptionAudioEnabled(_ enabled: Bool) {
            self.context.setCaptionAudioEnabled(enabled)
        }

        func takeCaptionAudio() -> [UInt32: [Float]] {
            var result: [UInt32: [Float]] = [:]
            for (key, data) in self.context.takeCaptionAudio() {
                let count = data.count / MemoryLayout<Float>.size
                result[key.uint32Value] = data.withUnsafeBytes { buffer in
                    return Array(buffer.bindMemory(to: Float.self).prefix(count))
                }
            }
            return result
        }

        func captionAudioStatistics() -> String? {
            return self.context.captionAudioStatistics()
        }
        #endif

        func setIsNoiseSuppressionEnabled(_ isNoiseSuppressionEnabled: Bool) {
            self.isNoiseSuppressionEnabled.set(isNoiseSuppressionEnabled)
            self.context.setIsNoiseSuppressionEnabled(isNoiseSuppressionEnabled)
        }
        
        func requestVideo(_ capturer: OngoingCallVideoCapturer?) {
            let queue = self.queue
            self.context.requestVideo(capturer?.impl, completion: { [weak self] payload, ssrc in
                queue.async {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.joinPayload.set(.single((payload, ssrc)))
                }
            })
        }
        
        public func disableVideo() {
            let queue = self.queue
            self.context.disableVideo({ [weak self] payload, ssrc in
                queue.async {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.joinPayload.set(.single((payload, ssrc)))
                }
            })
        }
        
        func switchAudioInput(_ deviceId: String) {
            self.context.switchAudioInput(deviceId)
        }
        
        func switchAudioOutput(_ deviceId: String) {
            self.context.switchAudioOutput(deviceId)
        }
        
        func makeIncomingVideoView(endpointId: String, requestClone: Bool, completion: @escaping (OngoingCallContextPresentationCallVideoView?, OngoingCallContextPresentationCallVideoView?) -> Void) {
            self.context.makeIncomingVideoView(withEndpointId: endpointId, requestClone: requestClone, completion: { mainView, cloneView in
                if let mainView = mainView {
                    #if os(macOS)
                    let mainVideoView = OngoingCallContextPresentationCallVideoView(
                        view: mainView,
                        setOnFirstFrameReceived: { [weak mainView] f in
                            mainView?.setOnFirstFrameReceived(f)
                        },
                        getOrientation: { [weak mainView] in
                            if let mainView = mainView {
                                return OngoingCallVideoOrientation(mainView.orientation)
                            } else {
                                return .rotation0
                            }
                        },
                        getAspect: { [weak mainView] in
                            if let mainView = mainView {
                                return mainView.aspect
                            } else {
                                return 0.0
                            }
                        },
                        setOnOrientationUpdated: { [weak mainView] f in
                            mainView?.setOnOrientationUpdated { value, aspect in
                                f?(OngoingCallVideoOrientation(value), aspect)
                            }
                        }, setVideoContentMode: { [weak mainView] mode in
                            mainView?.setVideoContentMode(mode)
                        },
                        setOnIsMirroredUpdated: { [weak mainView] f in
                            mainView?.setOnIsMirroredUpdated { value in
                                f?(value)
                            }
                        }, setIsPaused: { [weak mainView] paused in
                            mainView?.setIsPaused(paused)
                        }, renderToSize: { [weak mainView] size, animated in
                            mainView?.render(to: size, animated: animated)
                        }
                    )
                    completion(mainVideoView, nil)
                    #endif
                } else {
                    completion(nil, nil)
                }
            })
        }


        func video(endpointId: String) -> Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
            let engineVideo = self.engineVideo(endpointId: endpointId)
#if os(iOS)
            if let videoOutput = self.broadcastVideoOutput {
                let broadcastVideo = videoOutput.video(endpointId: endpointId)
                return Signal { subscriber in
                    let engineDisposable = engineVideo.start(next: { value in
                        subscriber.putNext(value)
                    })
                    let broadcastDisposable = broadcastVideo.start(next: { value in
                        subscriber.putNext(value)
                    })
                    return ActionDisposable {
                        engineDisposable.dispose()
                        broadcastDisposable.dispose()
                    }
                }
            }
#endif
            return engineVideo
        }

        private func engineVideo(endpointId: String) -> Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
            let queue = self.queue
            return Signal { [weak self] subscriber in
                let disposable = MetaDisposable()

                queue.async {
                    guard let strongSelf = self else {
                        return
                    }
                    let innerDisposable = strongSelf.context.addVideoOutput(withEndpointId: endpointId) { videoFrameData in
                        subscriber.putNext(OngoingGroupCallContext.VideoFrameData(frameData: videoFrameData))
                    }
                    disposable.set(ActionDisposable {
                        innerDisposable.dispose()
                    })
                }

                return disposable
            }
        }

        func addExternalAudioData(data: Data) {
            self.context.addExternalAudioData(data)
        }

        func getStats(completion: @escaping (Stats) -> Void) {
            self.context.getStats({ stats in
                var incomingVideoStats: [String: Stats.IncomingVideoStats] = [:]
                for (key, value) in stats.incomingVideoStats {
                    incomingVideoStats[key] = Stats.IncomingVideoStats(receivingQuality: Int(value.receivingQuality), availableQuality: Int(value.availableQuality))
                }
                completion(Stats(incomingVideoStats: incomingVideoStats))
            })
        }
        
        func setTone(tone: Tone?) {
            #if os(iOS)
            let mappedTone = tone.flatMap { tone in
                CallAudioTone(samples: tone.samples, sampleRate: tone.sampleRate, loopCount: tone.loopCount)
            }
//            if let audioDevice = self.audioDevice {
//                audioDevice.setTone(mappedTone)
//            } else {
                self.context.setTone(mappedTone)
//            }
            #endif
            
        }
        
        func activateIncomingAudio() {
            #if os(iOS)
            self.context.activateIncomingAudio()
            #endif
        }
    }
    
    private let queue = Queue()
    private let impl: QueueLocalObject<Impl>
    
    public var joinPayload: Signal<(String, UInt32), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.joinPayload.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public var networkState: Signal<NetworkState, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.networkState.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public var audioLevels: Signal<[(AudioLevelKey, Float, Bool)], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.audioLevels.signal().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public var ssrcActivities: Signal<[UInt32], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.ssrcActivities.signal().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public var signalBars: Signal<Int32, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.signalBars.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public var isMuted: Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.isMuted.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }

    public var isNoiseSuppressionEnabled: Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.isNoiseSuppressionEnabled.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public init(inputDeviceId: String = "", outputDeviceId: String = "", audioSessionActive: Signal<Bool, NoError>, video: OngoingCallVideoCapturer?, requestMediaChannelDescriptions: @escaping (Set<UInt32>, @escaping ([MediaChannelDescription]) -> Void) -> Disposable, rejoinNeeded: @escaping () -> Void, outgoingAudioBitrateKbit: Int32?, videoContentType: VideoContentType, enableNoiseSuppression: Bool, disableAudioInput: Bool, enableSystemMute: Bool, useReferenceImpl: Bool, prioritizeVP8: Bool, logPath: String, onMutedSpeechActivityDetected: @escaping (Bool) -> Void, isConference: Bool, audioIsActiveByDefault: Bool, isStream: Bool, sharedAudioDevice: OngoingCallContext.AudioDevice?, encryptionContext: OngoingGroupCallEncryptionContext?, allowAv1ScreencastSending: Bool = false, av1ScreencastLayers: Av1ScreencastLayers = .every, videoJitterTiming: VideoJitterTiming = .webrtc, broadcastPlayer: Bool = false, dredFixedPacketLossPercent: Int32 = 0, dredReceiveEnabled: Bool = false, opusDnnWeights: Data? = nil) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(queue: queue, inputDeviceId: inputDeviceId, outputDeviceId: outputDeviceId, audioSessionActive: audioSessionActive, video: video, requestMediaChannelDescriptions: requestMediaChannelDescriptions, rejoinNeeded: rejoinNeeded, outgoingAudioBitrateKbit: outgoingAudioBitrateKbit, dredFixedPacketLossPercent: dredFixedPacketLossPercent, dredReceiveEnabled: dredReceiveEnabled, opusDnnWeights: opusDnnWeights, videoContentType: videoContentType, enableNoiseSuppression: enableNoiseSuppression, disableAudioInput: disableAudioInput, enableSystemMute: enableSystemMute, useReferenceImpl: useReferenceImpl, prioritizeVP8: prioritizeVP8, logPath: logPath, onMutedSpeechActivityDetected: onMutedSpeechActivityDetected, isConference: isConference, audioIsActiveByDefault: audioIsActiveByDefault, isStream: isStream, sharedAudioDevice: sharedAudioDevice, encryptionContext: encryptionContext, allowAv1ScreencastSending: allowAv1ScreencastSending, av1ScreencastLayers: av1ScreencastLayers, videoJitterTiming: videoJitterTiming, broadcastPlayer: broadcastPlayer)
        })
    }
    
    public func setConnectionMode(_ connectionMode: ConnectionMode, keepBroadcastConnectedIfWasEnabled: Bool) {
        self.impl.with { impl in
            impl.setConnectionMode(connectionMode, keepBroadcastConnectedIfWasEnabled: keepBroadcastConnectedIfWasEnabled)
        }
    }
    
    public func setIsMuted(_ isMuted: Bool) {
        self.impl.with { impl in
            impl.setIsMuted(isMuted)
        }
    }

    #if os(iOS)
    /// Live captions: the call's caption audio tap on or off (off costs the audio threads nothing).
    public func setCaptionAudioEnabled(_ enabled: Bool) {
        self.impl.with { impl in
            impl.setCaptionAudioEnabled(enabled)
        }
    }

    /// Every speaker's audio since the last call, by SSRC (0: the user's microphone), 16 kHz mono. Waits for the
    /// context's queue: call it from a worker, never from that queue.
    public func takeCaptionAudio() -> [UInt32: [Float]] {
        return self.impl.syncWith { impl in
            return impl.takeCaptionAudio()
        }
    }

    /// The caption audio tap's counts for the captions' log (rings claimed, frames dropped), nil without a tap. Waits
    /// for the context's queue, as `takeCaptionAudio` does.
    public func captionAudioStatistics() -> String? {
        return self.impl.syncWith { impl in
            return impl.captionAudioStatistics()
        }
    }
    #endif

    public func setIsNoiseSuppressionEnabled(_ isNoiseSuppressionEnabled: Bool) {
        self.impl.with { impl in
            impl.setIsNoiseSuppressionEnabled(isNoiseSuppressionEnabled)
        }
    }
    
    public func requestVideo(_ capturer: OngoingCallVideoCapturer?) {
        self.impl.with { impl in
            impl.requestVideo(capturer)
        }
    }
    
    public func disableVideo() {
        self.impl.with { impl in
            impl.disableVideo()
        }
    }
    
    public func switchAudioInput(_ deviceId: String) {
        self.impl.with { impl in
            impl.switchAudioInput(deviceId)
        }
    }
    
    public func switchAudioOutput(_ deviceId: String) {
        self.impl.with { impl in
            impl.switchAudioOutput(deviceId)
        }
    }
    
    public func setJoinResponse(payload: String) {
        self.impl.with { impl in
            impl.setJoinResponse(payload: payload)
        }
    }
    
    public func setAudioStreamData(audioStreamData: AudioStreamData?) {
        self.impl.with { impl in
            impl.setAudioStreamData(audioStreamData: audioStreamData)
        }
    }
    
    public func addSsrcs(ssrcs: [UInt32]) {
        self.impl.with { impl in
            impl.addSsrcs(ssrcs: ssrcs)
        }
    }
    
    public func removeSsrcs(ssrcs: [UInt32]) {
        self.impl.with { impl in
            impl.removeSsrcs(ssrcs: ssrcs)
        }
    }

    public func removeIncomingVideoSource(_ ssrc: UInt32) {
        self.impl.with { impl in
            impl.removeIncomingVideoSource(ssrc)
        }
    }
    
    public func setVolume(ssrc: UInt32, volume: Double) {
        self.impl.with { impl in
            impl.setVolume(ssrc: ssrc, volume: volume)
        }
    }

    public func setRequestedVideoChannels(_ channels: [VideoChannel]) {
        self.impl.with { impl in
            impl.setRequestedVideoChannels(channels)
        }
    }
    
    public func stop(account: Account?, reportCallId: CallId?, debugLog: Promise<String?>) {
        self.impl.with { impl in
            impl.stop(account: account, reportCallId: reportCallId, debugLog: debugLog)
        }
    }
    
    public func makeIncomingVideoView(endpointId: String, requestClone: Bool, completion: @escaping (OngoingCallContextPresentationCallVideoView?, OngoingCallContextPresentationCallVideoView?) -> Void) {
        self.impl.with { impl in
            impl.makeIncomingVideoView(endpointId: endpointId, requestClone: requestClone, completion: completion)
        }
    }

    public func video(endpointId: String) -> Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.video(endpointId: endpointId).start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }

    public func addExternalAudioData(data: Data) {
        self.impl.with { impl in
            impl.addExternalAudioData(data: data)
        }
    }

    public func getStats(completion: @escaping (Stats) -> Void) {
        self.impl.with { impl in
            impl.getStats(completion: completion)
        }
    }
    
    public func setTone(tone: Tone?) {
        self.impl.with { impl in
            impl.setTone(tone: tone)
        }
    }
    
    public func activateIncomingAudio() {
        self.impl.with { impl in
            impl.activateIncomingAudio()
        }
    }
}

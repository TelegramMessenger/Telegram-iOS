import Foundation
import SwiftSignalKit
import TgVoipWebrtc
import TelegramCore
#if os(macOS)
import BroadcastPlayback
#endif
import CoreMedia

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

enum BroadcastPartSubject {
    case audio
    case video(channelId: Int32, quality: OngoingGroupCallContext.VideoChannel.Quality)
}

protocol BroadcastPartSource: AnyObject {
    func requestTime(completion: @escaping (Int64) -> Void) -> Disposable
    func requestPart(timestampMilliseconds: Int64, durationMilliseconds: Int64, subject: BroadcastPartSubject, completion: @escaping (GetAudioBroadcastPartResult) -> Void) -> Disposable
}

final class NetworkBroadcastPartSource: BroadcastPartSource {
    private let queue: Queue
    private let engine: TelegramEngine
    private let callId: Int64
    private let accessHash: Int64
    private let isExternalStream: Bool
    private var dataSource: AudioBroadcastDataSource?
    
    
    init(queue: Queue, engine: TelegramEngine, callId: Int64, accessHash: Int64, isExternalStream: Bool) {
        self.queue = queue
        self.engine = engine
        self.callId = callId
        self.accessHash = accessHash
        self.isExternalStream = isExternalStream
        
    }

    func requestTime(completion: @escaping (Int64) -> Void) -> Disposable {
        if !self.isExternalStream {
            return (self.engine.calls.serverTime() |> deliverOn(self.queue)).start(next: completion)
        }

        let engine = self.engine
        let fallback = engine.calls.serverTime()
        |> map { max(0, $0 - BroadcastLivePosition.partDurationMs) }
        return (self.streamDataSource()
        |> mapToSignal { [weak self] dataSource -> Signal<Int64, NoError> in
            guard let self, let dataSource else {
                return fallback
            }
            return engine.calls.requestStreamState(dataSource: dataSource, callId: self.callId, accessHash: self.accessHash)
            |> mapToSignal { state in
                if let state {
                    return .single(state.channels.first(where: { $0.id == 1 })?.latestTimestamp ?? 0)
                }
                return fallback
            }
        }
        |> deliverOn(self.queue)).start(next: completion)
    }

    private func streamDataSource() -> Signal<AudioBroadcastDataSource?, NoError> {
        if let dataSource = self.dataSource {
            return .single(dataSource)
        }
        return self.engine.calls.getAudioBroadcastDataSource(callId: self.callId, accessHash: self.accessHash)
        |> deliverOn(self.queue)
        |> map { [weak self] source in
            self?.dataSource = source
            return source
        }
    }

    func requestPart(timestampMilliseconds: Int64, durationMilliseconds: Int64, subject: BroadcastPartSubject, completion: @escaping (GetAudioBroadcastPartResult) -> Void) -> Disposable {
        let timestampIdMilliseconds = timestampMilliseconds

        let callId = self.callId
        let accessHash = self.accessHash
        let engine = self.engine
        
        let queue = self.queue
        let signal = self.streamDataSource()
        |> mapToSignal { dataSource -> Signal<GetAudioBroadcastPartResult?, NoError> in
            if let dataSource = dataSource {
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
            
        return signal.start(next: { result in
            completion(result ?? GetAudioBroadcastPartResult(status: .notReady, responseTimestamp: Double(timestampIdMilliseconds) / 1000))
        })
    }
}

public protocol OngoingGroupCallEncryptionContext: AnyObject {
    func encrypt(message: Data, plaintextPrefixLength: Int) -> Data?
    func decrypt(message: Data, userId: Int64) -> Data?
}

public final class OngoingGroupCallContext {
    public static let supportsOpusDred = true
    public static let supportsReferenceEngine = true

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

        public init(audioSsrc: UInt32, peerId: Int64, endpointId: String, ssrcGroups: [SsrcGroup], minQuality: Quality, maxQuality: Quality) {
            self.audioSsrc = audioSsrc
            self.peerId = peerId
            self.endpointId = endpointId
            self.ssrcGroups = ssrcGroups
            self.minQuality = minQuality
            self.maxQuality = maxQuality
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
        }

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
            self.orientation = Self.orientation(rotation: rotation)
            self.deviceRelativeOrientation = nil
            self.mirrorHorizontally = false
            self.mirrorVertically = false
        }

        public init(i420Width width: Int, height: Int, y: Data, strideY: Int, u: Data, strideU: Int, v: Data, strideV: Int, rotation: Int32) {
            self.buffer = .i420(I420Buffer(width: width, height: height, y: y, strideY: strideY, u: u, strideU: strideU, v: v, strideV: strideV))
            self.width = width
            self.height = height
            self.orientation = Self.orientation(rotation: rotation)
            self.deviceRelativeOrientation = nil
            self.mirrorHorizontally = false
            self.mirrorVertically = false
        }
        private static func orientation(rotation: Int32) -> OngoingCallVideoOrientation {
            switch rotation {
            case 90: return .rotation90
            case 180: return .rotation180
            case 270: return .rotation270
            default: return .rotation0
            }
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
        
#if os(macOS)
        private var listenerSession: BroadcastListenerSession?
        private var listenerPlatform: GroupCallBroadcastPlatform?
        private var listenerVideo: GroupCallBroadcastVideoOutput?
        private var listenerLevels = GroupCallBroadcastLevels()
        private let listenerNetworkType = MetaDisposable()
        private var engineMode: OngoingCallConnectionMode = .none
#endif

        let joinPayload = Promise<(String, UInt32)>()
        let networkState = ValuePromise<NetworkState>(NetworkState(isConnected: false, isTransitioningFromBroadcastToRtc: false, isBroadcast: false), ignoreRepeated: true)
        let isMuted = ValuePromise<Bool>(true, ignoreRepeated: true)
        let isNoiseSuppressionEnabled = ValuePromise<Bool>(true, ignoreRepeated: true)
        let audioLevels = ValuePipe<[(AudioLevelKey, Float, Bool)]>()
        let ssrcActivities = ValuePipe<[UInt32]>()
        let signalBars = ValuePromise<Int32>(0)

        private var currentRequestedVideoChannels: [VideoChannel] = []
        
        private var broadcastFetcher: GroupCallBroadcastFetcher?
        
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
            case .none:
                _videoContentType = .none
            }
            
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
                },
                useReferenceImpl: useReferenceImpl
            )

            let queue = self.queue

            networkStateUpdatedImpl = { [weak self] state in
                guard let self else {
                    return
                }
                if let listenerSession = self.listenerSession {
                    listenerSession.setRtcConnected(state.isConnected)
                } else {
                    self.networkState.set(NetworkState(isConnected: state.isConnected, isTransitioningFromBroadcastToRtc: false, isBroadcast: false))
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
#if os(macOS)
                    if let self, self.listenerSession != nil {
                        audioLevels.putNext(self.listenerLevels.merged(into: mappedLevels))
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
            
#if os(macOS)
            if broadcastPlayer && videoContentType == .generic && !isConference {
                let output = GroupCallBroadcastVideoOutput()
                let platform = GroupCallBroadcastPlatform(queue: queue, audioCore: self.context.broadcastAudioCore, fetcher: { [weak self] in
                    self?.broadcastFetcher
                }, videoOutput: output, rejoinNeeded: rejoinNeeded)
                let session = BroadcastListenerSession(platform: platform)
                let networkState = self.networkState
                session.networkStateUpdated = { state in
                    networkState.set(NetworkState(isConnected: state.isConnected, isTransitioningFromBroadcastToRtc: state.isTransitioningFromBroadcastToRtc, isBroadcast: state.mode == .broadcast))
                }
                session.levelsUpdated = { [weak self] levels in
                    self?.listenerLevels.add(levels)
                }
                self.listenerSession = session
                self.listenerPlatform = platform
                self.listenerVideo = output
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
#if os(macOS)
            self.listenerNetworkType.dispose()
            self.listenerSession?.stop()
            self.listenerPlatform?.close()
#endif
        }
        
        func setJoinResponse(payload: String) {
            self.context.setJoinResponsePayload(payload)
        }
        
        func setAudioStreamData(audioStreamData: AudioStreamData?) {
            self.broadcastFetcher = audioStreamData.map { GroupCallBroadcastFetcher(queue: self.queue, audioStreamData: $0) }
            if let audioStreamData, let session = self.listenerSession {
                self.listenerNetworkType.set((audioStreamData.engine.account.networkType |> deliverOn(self.queue)).start(next: { [weak session] networkType in
                    session?.setNetworkClass(broadcastNetworkClass(networkType))
                }))
            } else {
                self.listenerNetworkType.set(nil)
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
#if os(macOS)
            self.listenerSession?.setVolume(ssrc: ssrc, volume: Float(volume))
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
                    return OngoingGroupCallRequestedVideoChannel(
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
                })
#if os(macOS)
                self.listenerSession?.setRequestedVideoChannels(channels.map {
                    BroadcastVideoChannelRequest(endpointId: $0.endpointId, minQuality: Self.broadcastQuality($0.minQuality), maxQuality: Self.broadcastQuality($0.maxQuality))
                })
#endif
            }
        }

#if os(macOS)
        private static func broadcastQuality(_ quality: VideoChannel.Quality) -> BroadcastQuality {
            switch quality {
            case .thumbnail: return .thumbnail
            case .medium: return .medium
            case .full: return .full
            }
        }
#endif

        func stop(account: Account?, reportCallId: CallId?, debugLog: Promise<String?>) {
#if os(macOS)
            self.listenerNetworkType.dispose()
            self.listenerSession?.stop()
            self.listenerPlatform?.close()
#endif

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
            let mode: BroadcastHandoffCoordinator.Mode
            switch connectionMode {
            case .none: mode = .none
            case .rtc: mode = .rtc
            case .broadcast: mode = .broadcast
            }

            let engineMode: OngoingCallConnectionMode = connectionMode == .rtc ? .rtc : .none
            if connectionMode != .broadcast || self.engineMode != .none {
                self.engineMode = engineMode
                self.context.setConnectionMode(engineMode)
            }
            self.listenerSession?.setMode(mode, keepBroadcastIfWasEnabled: keepBroadcastConnectedIfWasEnabled)

            if connectionMode == .none {
                self.joinPayload.set(.never())
                let queue = self.queue
                self.context.emitJoinPayload({ [weak self] payload, ssrc in
                    queue.async {
                        self?.joinPayload.set(.single((payload, ssrc)))
                    }
                })
            }
        }

        func setIsMuted(_ isMuted: Bool) {
            self.isMuted.set(isMuted)
            self.context.setIsMuted(isMuted)
        }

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
            self.context.makeIncomingVideoView(withEndpointId: endpointId, requestClone: requestClone, completion: { [listenerVideo = self.listenerVideo] mainView, _, renderBroadcastFrame in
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
                    if let listenerVideo, let renderBroadcastFrame {
                        mainVideoView.broadcastVideoDisposable = listenerVideo.subscribeNativeFrames(endpointId: endpointId, render: renderBroadcastFrame)
                    }
                    completion(mainVideoView, nil)
                    #endif
                } else {
                    completion(nil, nil)
                }
            })
        }


        func video(endpointId: String) -> Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
            let engineVideo = self.engineVideo(endpointId: endpointId)
#if os(macOS)
            if let listenerVideo = self.listenerVideo {
                return Signal { subscriber in
                    let rtc = engineVideo.start(next: subscriber.putNext)
                    let broadcast = listenerVideo.video(endpointId: endpointId).start(next: subscriber.putNext)
                    return ActionDisposable {
                        rtc.dispose()
                        broadcast.dispose()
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

        func setIncomingAudioHandler(_ handler: (([OngoingCallIncomingAudio]) -> Void)?) {
            self.context.setIncomingAudioHandler(handler)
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
    
    public init(inputDeviceId: String = "", outputDeviceId: String = "", audioSessionActive: Signal<Bool, NoError>, video: OngoingCallVideoCapturer?, requestMediaChannelDescriptions: @escaping (Set<UInt32>, @escaping ([MediaChannelDescription]) -> Void) -> Disposable, rejoinNeeded: @escaping () -> Void, outgoingAudioBitrateKbit: Int32?, videoContentType: VideoContentType, enableNoiseSuppression: Bool, disableAudioInput: Bool, enableSystemMute: Bool, useReferenceImpl: Bool, prioritizeVP8: Bool, logPath: String, onMutedSpeechActivityDetected: @escaping (Bool) -> Void, isConference: Bool, audioIsActiveByDefault: Bool, isStream: Bool, sharedAudioDevice: OngoingCallContext.AudioDevice?, encryptionContext: OngoingGroupCallEncryptionContext?, broadcastPlayer: Bool = false, dredFixedPacketLossPercent: Int32 = 0, dredReceiveEnabled: Bool = false, opusDnnWeights: Data? = nil) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(queue: queue, inputDeviceId: inputDeviceId, outputDeviceId: outputDeviceId, audioSessionActive: audioSessionActive, video: video, requestMediaChannelDescriptions: requestMediaChannelDescriptions, rejoinNeeded: rejoinNeeded, outgoingAudioBitrateKbit: outgoingAudioBitrateKbit, dredFixedPacketLossPercent: dredFixedPacketLossPercent, dredReceiveEnabled: dredReceiveEnabled, opusDnnWeights: opusDnnWeights, videoContentType: videoContentType, enableNoiseSuppression: enableNoiseSuppression, disableAudioInput: disableAudioInput, enableSystemMute: enableSystemMute, useReferenceImpl: useReferenceImpl, prioritizeVP8: prioritizeVP8, logPath: logPath, onMutedSpeechActivityDetected: onMutedSpeechActivityDetected, isConference: isConference, audioIsActiveByDefault: audioIsActiveByDefault, isStream: isStream, sharedAudioDevice: sharedAudioDevice, encryptionContext: encryptionContext, broadcastPlayer: broadcastPlayer)
        })
    }
    
    public func setConnectionMode(_ connectionMode: ConnectionMode, keepBroadcastConnectedIfWasEnabled: Bool) {
        self.impl.with { impl in
            impl.setConnectionMode(connectionMode, keepBroadcastConnectedIfWasEnabled: keepBroadcastConnectedIfWasEnabled)
        }
    }
    
    #if os(macOS)
    public func setCaptionAudioSink(_ sink: ((UInt32, Data) -> Void)?) {
        self.impl.with { impl in
            impl.context.setCaptionAudioSink(sink)
        }
    }
    #endif

    public func setIsMuted(_ isMuted: Bool) {
        self.impl.with { impl in
            impl.setIsMuted(isMuted)
        }
    }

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

    public func setIncomingAudioHandler(_ handler: (([OngoingCallIncomingAudio]) -> Void)?) {
        self.impl.with { impl in
            impl.setIncomingAudioHandler(handler)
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

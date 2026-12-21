import Foundation
#if !os(macOS)
import UIKit
#else
import AppKit
import TGUIKit
#endif
import CoreMedia
import SwiftSignalKit
import FFMpegBinding
import Postbox
import ManagedFile

private func FFMpegFileReader_readPacketCallback(userData: UnsafeMutableRawPointer?, buffer: UnsafeMutablePointer<UInt8>?, bufferSize: Int32) -> Int32 {
    guard let buffer else {
        return FFMPEG_CONSTANT_AVERROR_EOF
    }
    let context = Unmanaged<FFMpegFileReader>.fromOpaque(userData!).takeUnretainedValue()
    
    switch context.source {
    case let .file(file):
        let result = file.read(buffer, Int(bufferSize))
        if result == 0 {
            return FFMPEG_CONSTANT_AVERROR_EOF
        }
        return Int32(result)
    case let .resource(resource):
        let readCount = min(256 * 1024, Int64(bufferSize))
        
        var bufferOffset = 0
        let doRead: (Range<Int64>) -> Void = { range in
            let maxCount = max(0, Int(readCount) - bufferOffset)
            if maxCount > 0, let count = resource.read(range: range, into: buffer.advanced(by: bufferOffset), maxCount: maxCount) {
                bufferOffset += count
                resource.readingPosition += Int64(count)
            }
        }
        
        var mappedRangePosition: Int64 = 0
        for mappedRange in resource.mappedRanges {
            let bytesToRead = readCount - Int64(bufferOffset)
            if bytesToRead <= 0 {
                break
            }
            
            let mappedRangeSize = mappedRange.upperBound - mappedRange.lowerBound
            let mappedRangeReadingPosition = resource.readingPosition - mappedRangePosition
            
            if mappedRangeReadingPosition >= 0 && mappedRangeReadingPosition < mappedRangeSize {
                let mappedRangeAvailableBytesToRead = mappedRangeSize - mappedRangeReadingPosition
                let mappedRangeBytesToRead = min(bytesToRead, mappedRangeAvailableBytesToRead)
                if mappedRangeBytesToRead > 0 {
                    let mappedReadRange = (mappedRange.lowerBound + mappedRangeReadingPosition) ..< (mappedRange.lowerBound + mappedRangeReadingPosition + mappedRangeBytesToRead)
                    doRead(mappedReadRange)
                }
            }
            
            mappedRangePosition += mappedRangeSize
        }
        if bufferOffset != 0 {
            return Int32(bufferOffset)
        } else {
            return FFMPEG_CONSTANT_AVERROR_EOF
        }
    case let .custom(custom):
        let count = min(Int64(bufferSize), custom.size - custom.readingPosition)
        guard count > 0, let data = custom.read(custom.readingPosition ..< (custom.readingPosition + count)), !data.isEmpty, Int64(data.count) <= count else {
            return FFMPEG_CONSTANT_AVERROR_EOF
        }
        data.copyBytes(to: buffer, count: data.count)
        custom.readingPosition += Int64(data.count)
        return Int32(data.count)
    }
}

private func FFMpegFileReader_seekCallback(userData: UnsafeMutableRawPointer?, offset: Int64, whence: Int32) -> Int64 {
    let context = Unmanaged<FFMpegFileReader>.fromOpaque(userData!).takeUnretainedValue()
    if (whence & FFMPEG_AVSEEK_SIZE) != 0 {
        switch context.source {
        case let .file(file):
            return file.getSize() ?? 0
        case let .resource(resource):
            return resource.size
        case let .custom(custom):
            return custom.size
        }
    }
    switch context.source {
    case let .file(file):
        guard let size = file.getSize(), let target = ffmpegIOSeekTarget(offset: offset, whence: whence, position: file.position(), size: size), file.seek(position: target) else {
            return -Int64(EINVAL)
        }
        return target
    case let .resource(resource):
        guard let target = ffmpegIOSeekTarget(offset: offset, whence: whence, position: resource.readingPosition, size: resource.size) else {
            return -Int64(EINVAL)
        }
        resource.readingPosition = target
        return target
    case let .custom(custom):
        guard let target = ffmpegIOSeekTarget(offset: offset, whence: whence, position: custom.readingPosition, size: custom.size) else {
            return -Int64(EINVAL)
        }
        custom.readingPosition = target
        return target
    }
}

/// A media box resource's stored file, read through one reader kept open once it is stored, with what the media box's
/// range reads give (`MediaBox.resourceData(id:size:in:mode:)`): each read through the media box opens the file again,
/// and an encrypted file's header and keystream, on the media box's own queue. The first read is left to the media box,
/// which marks the file as used for its cleanup. Any thread.
final class MediaBoxStoredFile {
    private let mediaBox: MediaBox
    private let id: MediaResourceId
    private let lock = NSLock()
    private var reader: MediaBoxFileReader?

    init(mediaBox: MediaBox, id: MediaResourceId) {
        self.mediaBox = mediaBox
        self.id = id
    }

    /// The file is stored, and open here.
    var isStored: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.reader != nil
    }

    /// `range` of the stored file, clipped to it (empty past its end, or over 64 MB, as the media box gives it); nil while
    /// nothing is open here, for the caller to read through the media box (the file is opened for the next read if it is
    /// stored).
    func data(in range: Range<Int64>) -> Data? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        guard let reader = self.reader else {
            if case let .reader(reader) = self.mediaBox.encryption.openReader(path: self.mediaBox.storePathsForId(self.id).complete) {
                self.reader = reader
            }
            return nil
        }
        let lowerBound = max(0, range.lowerBound)
        let length = max(lowerBound, range.upperBound) - lowerBound
        let fileSize = reader.contentSize
        let start = min(lowerBound, fileSize)
        let count = min(length, fileSize - start)
        guard count > 0, count <= 64 * 1024 * 1024 else {
            return Data()
        }
        return reader.readData(offset: start, count: Int(count))
    }
}

public final class FFMpegFileReader {
    public enum SourceDescription {
        case file(String)
        case resource(mediaBox: MediaBox, resource: MediaResource, resourceSize: Int64, mappedRanges: [Range<Int64>])
        /// `read` gives the bytes of a range, waiting for them; nil when they can't be had.
        case custom(size: Int64, read: (Range<Int64>) -> Data?)
    }
    
    public final class StreamInfo: Equatable {
        public let index: Int
        public let codecId: Int32
        public let startTime: CMTime
        public let duration: CMTime
        public let timeBase: CMTimeValue
        public let timeScale: CMTimeScale
        public let fps: CMTime
        
        public init(index: Int, codecId: Int32, startTime: CMTime, duration: CMTime, timeBase: CMTimeValue, timeScale: CMTimeScale, fps: CMTime) {
            self.index = index
            self.codecId = codecId
            self.startTime = startTime
            self.duration = duration
            self.timeBase = timeBase
            self.timeScale = timeScale
            self.fps = fps
        }
        
        public static func ==(lhs: StreamInfo, rhs: StreamInfo) -> Bool {
            if lhs.index != rhs.index {
                return false
            }
            if lhs.codecId != rhs.codecId {
                return false
            }
            if lhs.startTime != rhs.startTime {
                return false
            }
            if lhs.duration != rhs.duration {
                return false
            }
            if lhs.timeBase != rhs.timeBase {
                return false
            }
            if lhs.timeScale != rhs.timeScale {
                return false
            }
            if lhs.fps != rhs.fps {
                return false
            }
            return true
        }
    }
    
    // (Internal for the tests.)
    enum Source {
        final class Resource {
            let mediaBox: MediaBox
            let resource: MediaResource
            let resourceSize: Int64
            let mappedRanges: [Range<Int64>]
            let size: Int64
            var readingPosition: Int64 = 0
            
            init(mediaBox: MediaBox, resource: MediaResource, resourceSize: Int64, mappedRanges: [Range<Int64>]) {
                self.mediaBox = mediaBox
                self.resource = resource
                self.resourceSize = resourceSize
                self.mappedRanges = mappedRanges
                
                var size: Int64 = 0
                for range in mappedRanges {
                    size += range.upperBound - range.lowerBound
                }
                self.size = size
            }

            /// The complete file, kept open for the reads after the first that found it: each read through the media box
            /// opened it again, and an encrypted file's header and keystream with it (6% of a core on an iPhone XS for
            /// three looping round videos). Until then (a file still downloading) every read goes through the media box.
            private var completeReader: MediaBoxFileReader?

            func read(range: Range<Int64>, into buffer: UnsafeMutableRawPointer, maxCount: Int) -> Int? {
                if let completeReader = self.completeReader {
                    return Self.read(completeReader, range: range, into: buffer, maxCount: maxCount)
                }
                let result = self.mediaBox.internal_readResourceData(id: self.resource.id, size: self.resourceSize, in: range, into: buffer, maxCount: maxCount)
                if case let .reader(reader) = self.mediaBox.encryption.openReader(path: self.mediaBox.storePathsForId(self.resource.id).complete) {
                    self.completeReader = reader
                }
                return result
            }

            /// As the media box reads a complete file (`internal_readResourceData`): the range clipped to the file, at most
            /// 64 MB, nil for an empty or failed read.
            static func read(_ reader: MediaBoxFileReader, range: Range<Int64>, into buffer: UnsafeMutableRawPointer, maxCount: Int) -> Int? {
                if maxCount <= 0 {
                    return 0
                }
                let completeSize = reader.contentSize
                let lowerBound = min(completeSize, max(0, range.lowerBound))
                let upperBound = min(completeSize, max(0, range.upperBound))
                guard lowerBound < upperBound, upperBound - lowerBound <= 64 * 1024 * 1024 else {
                    return nil
                }
                let count = Int(min(Int64(maxCount), upperBound - lowerBound))
                let result = reader.read(buffer, count: count, at: lowerBound)
                return result >= 0 ? result : nil
            }
        }

        final class Custom {
            let size: Int64
            let read: (Range<Int64>) -> Data?
            var readingPosition: Int64 = 0
            
            init(size: Int64, read: @escaping (Range<Int64>) -> Data?) {
                self.size = size
                self.read = read
            }
        }
        
        case file(ManagedFile)
        case resource(Resource)
        case custom(Custom)
    }
    
    private enum Decoder {
        case videoPassthrough(FFMpegMediaPassthroughVideoFrameDecoder)
        case video(FFMpegMediaVideoFrameDecoder)
        case audio(FFMpegAudioFrameDecoder)
        
        func send(frame: MediaTrackDecodableFrame) -> Bool {
            switch self {
            case let .videoPassthrough(decoder):
                decoder.send(frame: frame)
            case let .video(decoder):
                decoder.send(frame: frame)
            case let .audio(decoder):
                decoder.send(frame: frame)
            }
        }
        
        func sendEnd() -> Bool {
            switch self {
            case let .videoPassthrough(decoder):
                return decoder.sendEndToDecoder()
            case let .video(decoder):
                return decoder.sendEndToDecoder()
            case let .audio(decoder):
                return decoder.sendEndToDecoder()
            }
        }
    }
    
    private final class Stream {
        let info: StreamInfo
        let decoder: Decoder
        
        init(info: StreamInfo, decoder: Decoder) {
            self.info = info
            self.decoder = decoder
        }
    }
    
    public  enum SelectedStream {
        public enum MediaType {
            case audio
            case video
        }
        
        case mediaType(MediaType)
        case index(Int)
    }
    
    public enum Seek {
        case stream(streamIndex: Int, pts: Int64)
        case direct(position: Double)
    }
    
    public enum ReadFrameResult {
        case frame(MediaTrackFrame)
        case waitingForMoreData
        case endOfStream
        case error
    }
    
    public private(set) var videoRotationAngle: Double = 0.0

    private(set) var readingError = false
    private var stream: Stream?
    private var avIoContext: FFMpegAVIOContext?
    private var avFormatContext: FFMpegAVFormatContext?

    fileprivate let source: Source
    
    private var didSendEndToDecoder: Bool = false
    private var hasReadToEnd: Bool = false
    
    private var maxReadablePts: (streamIndex: Int, pts: Int64, isEnded: Bool)?
    private var lastReadPts: (streamIndex: Int, pts: Int64)?
    private var isWaitingForMoreData: Bool = false
    // While set, the video decoder skips non-reference frames, until the first packet at or after the pts (frames before
    // it are only decoded to be hidden).
    private var skipNonReferenceFrames: (codecContext: FFMpegAVCodecContext, beforePts: Int64)?

    public convenience init?(source: SourceDescription, passthroughDecoder: Bool = false, useHardwareAcceleration: Bool, skipLoopFilter: Bool = false, selectedStream: SelectedStream, seek: Seek?, maxReadablePts: (streamIndex: Int, pts: Int64, isEnded: Bool)?) {
        self.init(source: source, passthroughDecoder: passthroughDecoder, useHardwareAcceleration: useHardwareAcceleration, skipLoopFilter: skipLoopFilter, selectedStream: selectedStream, seek: seek, maxReadablePts: maxReadablePts, ignoreEditList: false)
    }

    init?(source: SourceDescription, passthroughDecoder: Bool = false, useHardwareAcceleration: Bool, skipLoopFilter: Bool = false, selectedStream: SelectedStream, seek: Seek?, maxReadablePts: (streamIndex: Int, pts: Int64, isEnded: Bool)?, ignoreEditList: Bool, skipNonReferenceFramesBefore: Double? = nil, probeOnlySelectedMediaType: Bool = false, audioOutput: (sampleRate: Int, channelCount: Int)? = nil) {
        let _ = FFMpegMediaFrameSourceContextHelpers.registerFFMpegGlobals
        
        switch source {
        case let .file(path):
            guard let file = ManagedFile(queue: nil, path: path, mode: .read) else {
                return nil
            }
            self.source = .file(file)
        case let .resource(mediaBox, resource, resourceSize, mappedRanges):
            self.source = .resource(Source.Resource(mediaBox: mediaBox, resource: resource, resourceSize: resourceSize, mappedRanges: mappedRanges))
        case let .custom(size, read):
            self.source = .custom(Source.Custom(size: size, read: read))
        }
        
        self.maxReadablePts = maxReadablePts
        
        let avFormatContext = FFMpegAVFormatContext()
        /*if hintVP9 {
            avFormatContext.forceVideoCodecId(FFMpegCodecIdVP9)
        }*/
        let ioBufferSize = 64 * 1024
        
        let avIoContext = FFMpegAVIOContext(bufferSize: Int32(ioBufferSize), opaqueContext: Unmanaged.passUnretained(self).toOpaque(), readPacket: FFMpegFileReader_readPacketCallback, writePacket: nil, seek: FFMpegFileReader_seekCallback, isSeekable: true)
        self.avIoContext = avIoContext
        
        avFormatContext.setIO(self.avIoContext!)
        
        if !avFormatContext.openInput(withDirectFilePath: nil, ignoreEditList: ignoreEditList) {
            self.readingError = true
            return nil
        }

        // The probe below otherwise analyses every stream: an audio reader would decode video frames to describe a
        // stream it never reads.
        if probeOnlySelectedMediaType, case let .mediaType(mediaType) = selectedStream {
            avFormatContext.discardStreams(notOf: mediaType == .video ? FFMpegAVFormatStreamTypeVideo : FFMpegAVFormatStreamTypeAudio)
        }

        if !avFormatContext.findStreamInfo() {
            self.readingError = true
            return nil
        }
        
        self.avFormatContext = avFormatContext
        
        var stream: Stream?
        outer: for mediaType in [.audio, .video] as [SelectedStream.MediaType] {
            streamSearch: for streamIndexNumber in avFormatContext.streamIndices(for: mediaType == .video ? FFMpegAVFormatStreamTypeVideo : FFMpegAVFormatStreamTypeAudio) {
                let streamIndex = Int(streamIndexNumber.int32Value)
                if avFormatContext.isAttachedPic(atStreamIndex: Int32(streamIndex)) {
                    continue
                }
                
                switch selectedStream {
                case let .mediaType(selectedMediaType):
                    if mediaType != selectedMediaType {
                        continue streamSearch
                    }
                case let .index(index):
                    if streamIndex != index {
                        continue streamSearch
                    }
                }
                
                let codecId = avFormatContext.codecId(atStreamIndex: Int32(streamIndex))
                
                let fpsAndTimebase = avFormatContext.fpsAndTimebase(forStreamIndex: Int32(streamIndex), defaultTimeBase: CMTimeMake(value: 1, timescale: 40000))
                let (fps, timebase) = (fpsAndTimebase.fps, fpsAndTimebase.timebase)
                
                let startTime: CMTime
                let rawStartTime = avFormatContext.startTime(atStreamIndex: Int32(streamIndex))
                if rawStartTime == Int64(bitPattern: 0x8000000000000000 as UInt64) {
                    startTime = CMTime(value: 0, timescale: timebase.timescale)
                } else {
                    startTime = CMTimeMake(value: rawStartTime, timescale: timebase.timescale)
                }
                let duration = CMTimeMake(value: avFormatContext.duration(atStreamIndex: Int32(streamIndex)), timescale: timebase.timescale)
                
                let metrics = avFormatContext.metricsForStream(at: Int32(streamIndex))
                
                let rotationAngle: Double = metrics.rotationAngle
                //let aspect = Double(metrics.width) / Double(metrics.height)
                
                let info = StreamInfo(
                    index: streamIndex,
                    codecId: codecId,
                    startTime: startTime,
                    duration: duration,
                    timeBase: timebase.value,
                    timeScale: timebase.timescale,
                    fps: fps
                )
                
                switch mediaType {
                case .video:
                    self.videoRotationAngle = rotationAngle
                    if passthroughDecoder {
                        var videoFormatData: FFMpegMediaPassthroughVideoFrameDecoder.VideoFormatData?
                        if codecId == FFMpegCodecIdMPEG4 {
                            videoFormatData = FFMpegMediaPassthroughVideoFrameDecoder.VideoFormatData(codecType: kCMVideoCodecType_MPEG4Video, width: metrics.width, height: metrics.height, extraData: Data(bytes: metrics.extradata, count: Int(metrics.extradataSize)))
                        } else if codecId == FFMpegCodecIdH264 {
                            videoFormatData = FFMpegMediaPassthroughVideoFrameDecoder.VideoFormatData(codecType: kCMVideoCodecType_H264, width: metrics.width, height: metrics.height, extraData: Data(bytes: metrics.extradata, count: Int(metrics.extradataSize)))
                        } else if codecId == FFMpegCodecIdHEVC {
                            videoFormatData = FFMpegMediaPassthroughVideoFrameDecoder.VideoFormatData(codecType: kCMVideoCodecType_HEVC, width: metrics.width, height: metrics.height, extraData: Data(bytes: metrics.extradata, count: Int(metrics.extradataSize)))
                        } else if codecId == FFMpegCodecIdAV1 {
                            videoFormatData = FFMpegMediaPassthroughVideoFrameDecoder.VideoFormatData(codecType: kCMVideoCodecType_AV1, width: metrics.width, height: metrics.height, extraData: Data(bytes: metrics.extradata, count: Int(metrics.extradataSize)))
                        }
                        
                        if let videoFormatData {
                            stream = Stream(
                                info: info,
                                decoder: .videoPassthrough(FFMpegMediaPassthroughVideoFrameDecoder(videoFormatData: videoFormatData, rotationAngle: rotationAngle))
                            )
                            break outer
                        }
                    } else {
                        if let codec = FFMpegAVCodec.find(forId: codecId, preferHardwareAccelerationCapable: useHardwareAcceleration) {
                            let codecContext = FFMpegAVCodecContext(codec: codec)
                            if avFormatContext.codecParams(atStreamIndex: Int32(streamIndex), to: codecContext) {
                                if useHardwareAcceleration {
                                    codecContext.setupHardwareAccelerationIfPossible()
                                }
                                if skipLoopFilter {
                                    codecContext.setSkipLoopFilterToAll()
                                }
                                
                                if codecContext.open() {
                                    if let skipNonReferenceFramesBefore {
                                        codecContext.setSkipNonReferenceFrames(true)
                                        self.skipNonReferenceFrames = (codecContext, CMTimeMakeWithSeconds(skipNonReferenceFramesBefore, preferredTimescale: info.timeScale).value)
                                    }
                                    stream = Stream(
                                        info: info,
                                        decoder: .video(FFMpegMediaVideoFrameDecoder(codecContext: codecContext))
                                    )
                                    break outer
                                }
                            }
                        }
                    }
                case .audio:
                    if let codec = FFMpegAVCodec.find(forId: codecId, preferHardwareAccelerationCapable: false) {
                        let codecContext = FFMpegAVCodecContext(codec: codec)
                        if avFormatContext.codecParams(atStreamIndex: Int32(streamIndex), to: codecContext) {
                            if codecContext.open() {
                                stream = Stream(
                                    info: info,
                                    decoder: .audio(FFMpegAudioFrameDecoder(codecContext: codecContext, sampleRate: audioOutput?.sampleRate ?? 48000, channelCount: audioOutput?.channelCount ?? FFMpegAudioFrameDecoder.playbackChannelCount(codecContext: codecContext)))
                                )
                                break outer
                            }
                        }
                    }
                }
            }
        }
        
        guard let stream else {
            self.readingError = true
            return nil
        }
        
        self.stream = stream
        
        if let seek {
            switch seek {
            case let .stream(streamIndex, pts):
                avFormatContext.seekFrame(forStreamIndex: Int32(streamIndex), pts: pts, positionOnKeyframe: true)
            case let .direct(position):
                let target = CMTimeMakeWithSeconds(Float64(position), preferredTimescale: stream.info.timeScale).value
                avFormatContext.seekFrame(forStreamIndex: Int32(stream.info.index), pts: target, positionOnKeyframe: true)
                if skipNonReferenceFramesBefore != nil {
                    // The seek searches decode times, so a target in the decoder delay before a keyframe lands on that
                    // keyframe, after frames of the previous group that present at or after the target. Then seek
                    // again to just before the keyframe's decode time, which lands on the keyframe before it.
                    let packet = FFMpegPacket()
                    var keyframe: (pts: Int64, dts: Int64)?
                    while avFormatContext.readFrame(into: packet) {
                        if Int(packet.streamIndex) == stream.info.index {
                            keyframe = (packet.pts, packet.dts)
                            break
                        }
                    }
                    if let keyframe, keyframe.pts != Int64.min, keyframe.dts != Int64.min, keyframe.pts > target {
                        avFormatContext.seekFrame(forStreamIndex: Int32(stream.info.index), pts: keyframe.dts - 1, positionOnKeyframe: true)
                    } else {
                        avFormatContext.seekFrame(forStreamIndex: Int32(stream.info.index), pts: target, positionOnKeyframe: true)
                    }
                }
            }
        } else {
            avFormatContext.seekFrame(forStreamIndex: Int32(stream.info.index), pts: 0, positionOnKeyframe: true)
        }
    }
    
    deinit {
    }
    
    public func frameRate() -> Int {
        if let stream = self.stream {
            return Int(stream.info.fps.seconds)
        } else {
            return 0
        }
    }
    
    public func duration() -> CMTime {
        if let stream = self.stream {
            return stream.info.duration
        } else {
            return .zero
        }
    }
    
    private func readPacketInternal() -> FFMpegPacket? {
        guard let avFormatContext = self.avFormatContext else {
            return nil
        }
        
        if let maxReadablePts = self.maxReadablePts, !maxReadablePts.isEnded, let lastReadPts = self.lastReadPts, lastReadPts.streamIndex == maxReadablePts.streamIndex, lastReadPts.pts == maxReadablePts.pts {
            self.isWaitingForMoreData = true
            return nil
        }
        
        let packet = FFMpegPacket()
        if avFormatContext.readFrame(into: packet) {
            self.lastReadPts = (Int(packet.streamIndex), packet.pts)
            return packet
        } else {
            self.hasReadToEnd = true
            return nil
        }
    }
    
    func readDecodableFrame() -> MediaTrackDecodableFrame? {
        while !self.readingError && !self.hasReadToEnd && !self.isWaitingForMoreData {
            if let packet = self.readPacketInternal() {
                if let stream = self.stream, Int(packet.streamIndex) == stream.info.index {
                    let packetPts = packet.pts
                    
                    let pts = CMTimeMake(value: packetPts, timescale: stream.info.timeScale)
                    let dts = CMTimeMake(value: packet.dts, timescale: stream.info.timeScale)
                    
                    let duration = ffmpegPacketDuration(packet.duration, timebase: CMTimeMake(value: stream.info.timeBase, timescale: stream.info.timeScale))
                        ?? CMTimeConvertScale(CMTimeMakeWithSeconds(1.0 / stream.info.fps.seconds, preferredTimescale: stream.info.timeScale), timescale: stream.info.timeScale, method: .quickTime)
                    
                    let frame = MediaTrackDecodableFrame(type: .video, packet: packet, pts: pts, dts: dts, duration: duration)
                    return frame
                }
            } else {
                break
            }
        }
        
        return nil
    }
    
    public func readFrame(argb: Bool = false) -> ReadFrameResult {
        guard let stream = self.stream else {
            return .error
        }
        
        while true {
            var result: MediaTrackFrame?
            switch stream.decoder {
            case let .video(decoder):
                result = decoder.decode(ptsOffset: nil, forceARGB: argb, unpremultiplyAlpha: false, displayImmediately: false)
            case let .videoPassthrough(decoder):
                result = decoder.decode()
            case let .audio(decoder):
                result = decoder.decode()
            }
            if let result {
                if self.didSendEndToDecoder {
                    assert(true)
                }
                return .frame(result)
            }
            
            if !self.isWaitingForMoreData && !self.readingError && !self.hasReadToEnd {
                if let decodableFrame = self.readDecodableFrame() {
                    // Every frame at or after the target is this packet's or a later one's: a B-frame at or after it
                    // follows, in decode order, the reference frame it is predicted from.
                    if let skip = self.skipNonReferenceFrames, decodableFrame.pts.value >= skip.beforePts {
                        skip.codecContext.setSkipNonReferenceFrames(false)
                        self.skipNonReferenceFrames = nil
                    }
                    let _ = stream.decoder.send(frame: decodableFrame)
                }
            } else if self.hasReadToEnd && !self.didSendEndToDecoder {
                self.didSendEndToDecoder = true
                let _ = stream.decoder.sendEnd()
            } else {
                break
            }
        }
        
        if self.isWaitingForMoreData {
            return .waitingForMoreData
        } else {
            return .endOfStream
        }
    }
    
    public func updateMaxReadablePts(pts: (streamIndex: Int, pts: Int64, isEnded: Bool)?) {
        if self.maxReadablePts?.streamIndex != pts?.streamIndex || self.maxReadablePts?.pts != pts?.pts {
            self.maxReadablePts = pts
            
            if let pts {
                if pts.isEnded {
                    self.isWaitingForMoreData = false
                } else {
                    if self.lastReadPts?.streamIndex != pts.streamIndex || self.lastReadPts?.pts != pts.pts {
                        self.isWaitingForMoreData = false
                    }
                }
            } else {
                self.isWaitingForMoreData = false
            }
        }
    }
}

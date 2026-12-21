#if DEBUG
import Foundation
import UIKit
import AVFoundation
import CryptoKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import MediaResources
import ChatMessageInteractiveInstantVideoNode
import DualRoundVideoFile
import DualRoundVideoModel

/// Video message v2, Task 0: a synthetic round video sent in place of a recording, to measure the playback clip's clock
/// against the frame on screen and to check that the server keeps the file. Launched with
/// `TG_DEBUG_ROUND_VIDEO_PROBE=576` (60 fps) or `=480` (30 fps), `=dual` for revision 2's standard side-by-side file
/// with its side track, or `=matrix:…` for a set of variants (`matrixVariants`); DEBUG builds only.
enum DebugRoundVideoProbe {
    static var requestedSide: Int? {
        guard let value = ProcessInfo.processInfo.environment["TG_DEBUG_ROUND_VIDEO_PROBE"], let side = Int(value), side == 576 || side == 480 else {
            return nil
        }
        return side
    }

    static func frameRate(side: Int) -> Int {
        return side == 576 ? 60 : 30
    }

    static func md5(_ data: Data) -> String {
        return Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Draws one frame into `buffer`: white, the black bar where `DebugRoundVideoProbeGeometry` puts it at this frame's
    /// time, and the frame's number in red at the top.
    private static func draw(frame: Int, fps: Int, side: Int, into buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        guard let base = CVPixelBufferGetBaseAddress(buffer), let context = CGContext(data: base, width: side, height: side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        let sideValue = CGFloat(side)
        context.translateBy(x: 0.0, y: sideValue)
        context.scaleBy(x: 1.0, y: -1.0)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0.0, y: 0.0, width: sideValue, height: sideValue))

        let bar = DebugRoundVideoProbeGeometry.barRect(at: Double(frame) / Double(fps))
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: bar.minX * sideValue, y: bar.minY * sideValue, width: bar.width * sideValue, height: bar.height * sideValue))

        UIGraphicsPushContext(context)
        let text = "\(frame)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: sideValue * 0.08, weight: .bold),
            .foregroundColor: UIColor.red
        ]
        let textSize = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: (sideValue - textSize.width) * 0.5, y: sideValue * 0.02), withAttributes: attributes)
        UIGraphicsPopContext()

        return context.makeImage()
    }

    private static func silentAudio(start: Int64, frames: Int, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let length = frames * 2
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else {
            return nil
        }
        guard CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) == noErr else {
            return nil
        }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames, presentationTimeStamp: CMTime(value: start, timescale: 48000), packetDescriptions: nil, sampleBufferOut: &sample) == noErr else {
            return nil
        }
        return sample
    }

    /// Writes the probe as an H.264 High `.mp4` with silent AAC (64 kbps, 48 kHz), as a dual message's file is written.
    /// Returns the first frame, or nil when writing failed.
    static func write(to url: URL, side: Int) -> UIImage? {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            return nil
        }
        let fps = self.frameRate(side: side)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: side,
            AVVideoHeightKey: side,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_200_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps
            ] as [String: Any]
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: side,
            kCVPixelBufferHeightKey as String: side
        ])
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ])
        audioInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            return nil
        }
        writer.add(videoInput)
        writer.add(audioInput)

        var description = AudioStreamBasicDescription(mSampleRate: 48000.0, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var audioFormat: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &audioFormat) == noErr, let audioFormat else {
            return nil
        }

        guard writer.startWriting() else {
            return nil
        }
        writer.startSession(atSourceTime: .zero)

        let duration = DebugRoundVideoProbeGeometry.duration
        let frameCount = Int(duration * Double(fps))
        let audioFrameCount = Int64(duration * 48000.0)
        let audioChunk = 1024
        var nextFrame = 0
        var nextAudio: Int64 = 0
        var firstFrame: UIImage?
        // Both inputs are fed as they become ready: one fed to the end before the other can stall the writer.
        while nextFrame < frameCount || nextAudio < audioFrameCount {
            var progressed = false
            if nextFrame < frameCount && videoInput.isReadyForMoreMediaData {
                guard let pool = adaptor.pixelBufferPool else {
                    return nil
                }
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                    return nil
                }
                let image = self.draw(frame: nextFrame, fps: fps, side: side, into: buffer)
                if nextFrame == 0, let image {
                    firstFrame = UIImage(cgImage: image)
                }
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(nextFrame), timescale: CMTimeScale(fps))) else {
                    return nil
                }
                nextFrame += 1
                if nextFrame == frameCount {
                    videoInput.markAsFinished()
                }
                progressed = true
            }
            if nextAudio < audioFrameCount && audioInput.isReadyForMoreMediaData {
                let frames = Int(min(Int64(audioChunk), audioFrameCount - nextAudio))
                guard let sample = self.silentAudio(start: nextAudio, frames: frames, format: audioFormat), audioInput.append(sample) else {
                    return nil
                }
                nextAudio += Int64(frames)
                if nextAudio >= audioFrameCount {
                    audioInput.markAsFinished()
                }
                progressed = true
            }
            if !progressed {
                if writer.status == .failed {
                    return nil
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        return writer.status == .completed ? firstFrame : nil
    }

    // MARK: Revision 2: the side-by-side file

    /// `TG_DEBUG_ROUND_VIDEO_PROBE=dual`: the standard side-by-side probe, with its side track.
    static var isSideBySideRequested: Bool {
        return ProcessInfo.processInfo.environment["TG_DEBUG_ROUND_VIDEO_PROBE"] == "dual"
    }

    static let sideBySideFrameRate = 30

    /// One file of the server matrix: the frame's size, whether the file carries the side track, and the size the
    /// message declares (the frame's unless given).
    struct MatrixVariant {
        let tag: String
        let geometry: DualRoundVideoFrameGeometry
        let sideTrack: Bool
        let declaredWidth: Int
        let declaredHeight: Int
    }

    /// `TG_DEBUG_ROUND_VIDEO_PROBE=matrix:576x576+t,848x848,848x848+t@576x576`: one file per item, sent in order.
    /// `WxH` is the frame, `+t` adds the side track, `@WxH` declares another size. The frame keeps the standard
    /// layout's proportions: the secondary side is 272/848 of the width, the main side fills the rest up to the height.
    static var matrixVariants: [MatrixVariant]? {
        guard let value = ProcessInfo.processInfo.environment["TG_DEBUG_ROUND_VIDEO_PROBE"], value.hasPrefix("matrix:") else {
            return nil
        }
        var result: [MatrixVariant] = []
        for item in value.dropFirst("matrix:".count).split(separator: ",") {
            let tag = String(item)
            let declaredParts = tag.split(separator: "@")
            var frame = String(declaredParts[0])
            let sideTrack = frame.hasSuffix("+t")
            if sideTrack {
                frame.removeLast(2)
            }
            let frameSize = frame.split(separator: "x").compactMap { Int($0) }
            guard frameSize.count == 2, frameSize[0] > 0, frameSize[1] > 0 else {
                return nil
            }
            var declaredSize = frameSize
            if declaredParts.count == 2 {
                declaredSize = declaredParts[1].split(separator: "x").compactMap { Int($0) }
                guard declaredSize.count == 2 else {
                    return nil
                }
            }
            let geometry = DebugRoundVideoProbeGeometry.sideBySideGeometry(width: frameSize[0], height: frameSize[1])
            result.append(MatrixVariant(tag: tag, geometry: geometry, sideTrack: sideTrack, declaredWidth: declaredSize[0], declaredHeight: declaredSize[1]))
        }
        return result.isEmpty ? nil : result
    }

    /// The probe's left camera at `time`: front, back from 1.0 s, front again from 2.5 s.
    static func sideBySideLeft(at time: Double) -> DualCameraPosition {
        return (time >= 1.0 && time < 2.5) ? .back : .front
    }

    /// Draws one side-by-side frame into `buffer`: white, "MAIN" (or the matrix variant's tag), the frame number and the
    /// left camera on the main side, the secondary side gray with "SEC".
    private static func drawSideBySide(frame: Int, left: DualCameraPosition, geometry: DualRoundVideoFrameGeometry, tag: String?, into buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        guard let base = CVPixelBufferGetBaseAddress(buffer), let context = CGContext(data: base, width: geometry.width, height: geometry.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.translateBy(x: 0.0, y: CGFloat(geometry.height))
        context.scaleBy(x: 1.0, y: -1.0)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0.0, y: 0.0, width: CGFloat(geometry.width), height: CGFloat(geometry.height)))
        context.setFillColor(UIColor(white: 0.6, alpha: 1.0).cgColor)
        context.fill(geometry.secondary)

        UIGraphicsPushContext(context)
        let mainText = "\(tag ?? "MAIN") \(frame) \(DualRoundVideoSideTimeline.encode(left))" as NSString
        var mainAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: geometry.main.height * 0.08, weight: .bold),
            .foregroundColor: UIColor.black
        ]
        var mainSize = mainText.size(withAttributes: mainAttributes)
        if mainSize.width > geometry.main.width * 0.95 {
            mainAttributes[.font] = UIFont.monospacedDigitSystemFont(ofSize: geometry.main.height * 0.08 * geometry.main.width * 0.95 / mainSize.width, weight: .bold)
            mainSize = mainText.size(withAttributes: mainAttributes)
        }
        mainText.draw(at: CGPoint(x: geometry.main.midX - mainSize.width * 0.5, y: geometry.main.midY - mainSize.height * 0.5), withAttributes: mainAttributes)
        let secondaryText = "SEC" as NSString
        let secondaryAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: geometry.secondary.height * 0.15, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        let secondarySize = secondaryText.size(withAttributes: secondaryAttributes)
        secondaryText.draw(at: CGPoint(x: geometry.secondary.midX - secondarySize.width * 0.5, y: geometry.secondary.midY - secondarySize.height * 0.5), withAttributes: secondaryAttributes)
        UIGraphicsPopContext()

        return context.makeImage()
    }

    /// Writes the side-by-side probe (H.264 High, silent AAC, the side track unless `sideTrack` is false) to `url`, as
    /// the recorder writes before finishing. Returns the first frame's main side, or nil when writing failed.
    static func writeSideBySide(to url: URL, geometry: DualRoundVideoFrameGeometry, sideTrack: Bool, tag: String?) -> UIImage? {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            return nil
        }
        let fps = self.sideBySideFrameRate
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: geometry.width,
            AVVideoHeightKey: geometry.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_470_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps
            ] as [String: Any]
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: geometry.width,
            kCVPixelBufferHeightKey as String: geometry.height
        ])
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ])
        audioInput.expectsMediaDataInRealTime = false
        let sides: DualRoundVideoSideTrackWriter? = sideTrack ? DualRoundVideoSideTrackWriter() : nil
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            return nil
        }
        writer.add(videoInput)
        writer.add(audioInput)
        if let sides {
            guard writer.canAdd(sides.input) else {
                return nil
            }
            writer.add(sides.input)
        }

        var description = AudioStreamBasicDescription(mSampleRate: 48000.0, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var audioFormat: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &audioFormat) == noErr, let audioFormat else {
            return nil
        }
        guard writer.startWriting() else {
            return nil
        }
        writer.startSession(atSourceTime: .zero)

        let duration = DebugRoundVideoProbeGeometry.duration
        let frameCount = Int(duration * Double(fps))
        let audioFrameCount = Int64(duration * 48000.0)
        let audioChunk = 1024
        var nextFrame = 0
        var nextAudio: Int64 = 0
        var firstFrame: UIImage?
        while nextFrame < frameCount || nextAudio < audioFrameCount {
            var progressed = false
            if nextFrame < frameCount && videoInput.isReadyForMoreMediaData {
                guard let pool = adaptor.pixelBufferPool else {
                    return nil
                }
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                    return nil
                }
                let time = CMTime(value: CMTimeValue(nextFrame), timescale: CMTimeScale(fps))
                let left = self.sideBySideLeft(at: time.seconds)
                let image = self.drawSideBySide(frame: nextFrame, left: left, geometry: geometry, tag: tag, into: buffer)
                if nextFrame == 0, let image, let main = image.cropping(to: geometry.main) {
                    firstFrame = UIImage(cgImage: main)
                }
                sides?.setLeft(left, at: time)
                guard adaptor.append(buffer, withPresentationTime: time) else {
                    return nil
                }
                nextFrame += 1
                if nextFrame == frameCount {
                    sides?.finish(at: CMTime(value: CMTimeValue(frameCount), timescale: CMTimeScale(fps)))
                    videoInput.markAsFinished()
                }
                progressed = true
            }
            if nextAudio < audioFrameCount && audioInput.isReadyForMoreMediaData {
                let frames = Int(min(Int64(audioChunk), audioFrameCount - nextAudio))
                guard let sample = self.silentAudio(start: nextAudio, frames: frames, format: audioFormat), audioInput.append(sample) else {
                    return nil
                }
                nextAudio += Int64(frames)
                if nextAudio >= audioFrameCount {
                    audioInput.markAsFinished()
                }
                progressed = true
            }
            if !progressed {
                if writer.status == .failed {
                    return nil
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        return writer.status == .completed ? firstFrame : nil
    }
}

extension ChatControllerImpl {
    /// Sends the probe instead of opening the recorder when the launch asked for it. Returns whether it did.
    func sendDebugRoundVideoProbeIfRequested() -> Bool {
        if DebugRoundVideoProbe.isSideBySideRequested {
            let geometry = DualRoundVideoFrameGeometry.standard
            self.sendDebugSideBySideRoundVideoProbe(DebugRoundVideoProbe.MatrixVariant(tag: "dual", geometry: geometry, sideTrack: true, declaredWidth: geometry.width, declaredHeight: geometry.height), drawsTag: false, completion: {})
            return true
        }
        if let variants = DebugRoundVideoProbe.matrixVariants {
            self.sendDebugRoundVideoProbeMatrix(variants)
            return true
        }
        guard let side = DebugRoundVideoProbe.requestedSide else {
            return false
        }
        let context = self.context
        Queue.concurrentDefaultQueue().async { [weak self] in
            let tempFile = EngineTempBox.shared.tempFile(fileName: "probe.mp4")
            guard let firstFrame = DebugRoundVideoProbe.write(to: URL(fileURLWithPath: tempFile.path), side: side), let fileData = try? Data(contentsOf: URL(fileURLWithPath: tempFile.path)) else {
                Logger.shared.log("RoundVideoProbe", "writing the \(side) probe failed")
                EngineTempBox.shared.dispose(tempFile)
                return
            }
            Logger.shared.log("RoundVideoProbe", "sent side=\(side) fps=\(DebugRoundVideoProbe.frameRate(side: side)) bytes=\(fileData.count) md5=\(DebugRoundVideoProbe.md5(fileData))")

            Queue.mainQueue().async {
                defer {
                    EngineTempBox.shared.dispose(tempFile)
                }
                guard let self else {
                    return
                }
                let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                context.engine.resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: tempFile.path)

                var previewRepresentations: [TelegramMediaImageRepresentation] = []
                let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                if let thumbnailData = firstFrame.jpegData(compressionQuality: 0.4) {
                    context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbnailResource.id), data: thumbnailData)
                    previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: Int32(side), height: Int32(side)), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                if let firstFrameData = firstFrame.jpegData(compressionQuality: 0.7) {
                    context.engine.resources.storeCachedRepresentation(resource: EngineMediaResource(resource), representation: CachedVideoFirstFrameRepresentation(), data: firstFrameData)
                }

                let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: Int64(fileData.count), attributes: [.FileName(fileName: "video.mp4"), .Video(duration: DebugRoundVideoProbeGeometry.duration, size: PixelDimensions(width: Int32(side), height: Int32(side)), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
                let attributes: [EngineMessage.Attribute] = [
                    DerivedDataMessageAttribute(data: [DebugRoundVideoProbeGeometry.derivedDataKey: EngineCodableEntry(data: Data())])
                ]
                let message: EnqueueMessage = .message(text: "", attributes: attributes, inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                self.sendMessages(self.transformEnqueueMessages([message], silentPosting: false))
            }
        }
        return true
    }

    /// Sends the matrix's variants one after another, each once the previous one is enqueued, so they keep their order.
    private func sendDebugRoundVideoProbeMatrix(_ variants: [DebugRoundVideoProbe.MatrixVariant]) {
        guard let variant = variants.first else {
            Logger.shared.log("RoundVideoProbe", "matrix sent")
            return
        }
        self.sendDebugSideBySideRoundVideoProbe(variant, drawsTag: true, completion: { [weak self] in
            self?.sendDebugRoundVideoProbeMatrix(Array(variants.dropFirst()))
        })
    }

    /// Revision 2's server check: the side-by-side probe, finished as a recording is (`DualRoundVideoFileFinisher`),
    /// sent as a round video of the variant's declared size. Its md5 and side samples are logged, to compare with the
    /// server's copy. `completion` runs on the main queue once the message is enqueued (or writing failed).
    private func sendDebugSideBySideRoundVideoProbe(_ variant: DebugRoundVideoProbe.MatrixVariant, drawsTag: Bool, completion: @escaping () -> Void) {
        let context = self.context
        let geometry = variant.geometry
        let rawFile = EngineTempBox.shared.tempFile(fileName: "probe-raw.mp4")
        let tempFile = EngineTempBox.shared.tempFile(fileName: "probe.mp4")
        let finish: (UIImage?, Data?) -> Void = { [weak self] firstFrame, fileData in
            Queue.mainQueue().async {
                defer {
                    EngineTempBox.shared.dispose(rawFile)
                    EngineTempBox.shared.dispose(tempFile)
                    completion()
                }
                guard let self, let firstFrame, let fileData else {
                    return
                }
                let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                context.engine.resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: tempFile.path)

                var previewRepresentations: [TelegramMediaImageRepresentation] = []
                let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                if let thumbnailData = firstFrame.jpegData(compressionQuality: 0.4) {
                    context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbnailResource.id), data: thumbnailData)
                    previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: Int32(geometry.main.width), height: Int32(geometry.main.height)), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: Int64(fileData.count), attributes: [.FileName(fileName: "video.mp4"), .Video(duration: DebugRoundVideoProbeGeometry.duration, size: PixelDimensions(width: Int32(variant.declaredWidth), height: Int32(variant.declaredHeight)), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
                let attributes: [EngineMessage.Attribute] = [
                    DerivedDataMessageAttribute(data: [DebugRoundVideoProbeGeometry.sideBySideDerivedDataKey: EngineCodableEntry(data: Data())])
                ]
                let message: EnqueueMessage = .message(text: "", attributes: attributes, inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                self.sendMessages(self.transformEnqueueMessages([message], silentPosting: false))
            }
        }
        Queue.concurrentDefaultQueue().async {
            let rawURL = URL(fileURLWithPath: rawFile.path)
            let url = URL(fileURLWithPath: tempFile.path)
            guard let firstFrame = DebugRoundVideoProbe.writeSideBySide(to: rawURL, geometry: geometry, sideTrack: variant.sideTrack, tag: drawsTag ? variant.tag : nil) else {
                Logger.shared.log("RoundVideoProbe", "writing the side-by-side probe failed")
                finish(nil, nil)
                return
            }
            Task {
                do {
                    try await DualRoundVideoFileFinisher.finish(AVURLAsset(url: rawURL), timeRange: nil, to: url)
                } catch {
                    Logger.shared.log("RoundVideoProbe", "finishing the side-by-side probe failed: \(error)")
                    finish(nil, nil)
                    return
                }
                let sides = await DualRoundVideoFileReader.sides(of: url)
                guard let fileData = try? Data(contentsOf: url) else {
                    finish(nil, nil)
                    return
                }
                Logger.shared.log("RoundVideoProbe", "sent \(variant.tag) \(geometry.width)x\(geometry.height) declared=\(variant.declaredWidth)x\(variant.declaredHeight) track=\(variant.sideTrack) fps=\(DebugRoundVideoProbe.sideBySideFrameRate) bytes=\(fileData.count) md5=\(DebugRoundVideoProbe.md5(fileData)) sides=\(debugRoundVideoProbeSidesDescription(sides))")
                finish(firstFrame, fileData)
            }
        }
    }
}
#endif

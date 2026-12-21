import Foundation
import UIKit
import Display
import UniversalMediaPlayer
import AccountContext
import SwiftSignalKit
import TelegramCore
import CoreMedia

public protocol BatchVideoRenderingContextTarget: AnyObject {
    var batchVideoRenderingTargetState: BatchVideoRenderingContext.TargetState? { get set }
    
    func setSampleBuffer(sampleBuffer: CMSampleBuffer)
}

public final class BatchVideoRenderingContext {
    public typealias Target = BatchVideoRenderingContextTarget
    
    public final class TargetHandle {
        private weak var context: BatchVideoRenderingContext?
        private let id: Int
        
        init(context: BatchVideoRenderingContext, id: Int) {
            self.context = context
            self.id = id
        }
        
        deinit {
            // The handle can be released on any queue; hop to main so the context's
            // non-thread-safe state (targetContexts, disposables, displayLink) is only
            // mutated from one queue.
            let context = self.context
            let id = self.id
            Queue.mainQueue().async {
                context?.targetRemoved(id: id)
            }
        }
    }
    
    public final class TargetState {
        private var lastRenderedFrame: (timestamp: Double, pts: Double, duration: Double)?
        private(set) var sampleBuffers: [CMSampleBuffer] = []
        
        init() {
        }
        
        func addSampleBuffers(sampleBuffers: [CMSampleBuffer]) {
            for sampleBuffer in sampleBuffers {
                self.sampleBuffers.append(sampleBuffer)
            }
        }
        
        func render(at timestamp: Double) -> CMSampleBuffer? {
            if !self.sampleBuffers.isEmpty {
                let sampleBuffer = self.sampleBuffers[0]
                let sampleBufferPts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                let sampleBufferDuration = CMSampleBufferGetDuration(sampleBuffer).seconds
                if let lastRenderedFrame = self.lastRenderedFrame {
                    let elapsedTime = timestamp - lastRenderedFrame.timestamp
                    let ptsDifference = sampleBufferPts - lastRenderedFrame.pts
                    if ptsDifference < 0.0 {
                        // Loop
                        if elapsedTime >= lastRenderedFrame.duration {
                            self.lastRenderedFrame = (timestamp, sampleBufferPts, sampleBufferDuration)
                            self.sampleBuffers.removeFirst()
                            return sampleBuffer
                        } else {
                            return nil
                        }
                    } else {
                        if elapsedTime >= ptsDifference {
                            self.lastRenderedFrame = (timestamp, sampleBufferPts, sampleBufferDuration)
                            self.sampleBuffers.removeFirst()
                            return sampleBuffer
                        } else {
                            return nil
                        }
                    }
                } else {
                    self.lastRenderedFrame = (timestamp, sampleBufferPts, sampleBufferDuration)
                    self.sampleBuffers.removeFirst()
                    return sampleBuffer
                }
            } else {
                return nil
            }
        }
    }
    
    private final class ReadingContext {
        let dataPath: String
        
        var isFailed: Bool = false
        var reader: FFMpegFileReader?
        // Whether the *current* reader has produced at least one frame. A reader that reaches
        // `.endOfStream` without ever producing one describes a file this build cannot decode
        // — every frame decodes but `FFMpegMediaVideoFrameDecoder` rejects the pixel layout
        // (10-bit is the remaining class; the reported 4:4:4 case and 4:2:2 are now folded
        // down to 420 in the decoder). Restarting such a reader below would decode the
        // whole file again and never return from this call — pinning a core and leaving
        // `isRendering` stuck true, which freezes every other target sharing the queue.
        var readerDidProduceFrame: Bool = false
        
        init(dataPath: String) {
            self.dataPath = dataPath
        }
        
        func advance() -> CMSampleBuffer? {
            outer: while true {
                if self.isFailed {
                    break outer
                }
                if self.reader == nil {
                    let reader = FFMpegFileReader(
                        source: .file(self.dataPath),
                        useHardwareAcceleration: false,
                        // These render into ~93pt tiles, where deblocking is not visible but
                        // is a large fraction of the decode cost of a grid of animating GIFs.
                        skipLoopFilter: true,
                        selectedStream: .mediaType(.video),
                        seek: nil,
                        maxReadablePts: nil
                    )
                    if reader == nil {
                        self.isFailed = true
                        break outer
                    }
                    self.reader = reader
                    self.readerDidProduceFrame = false
                }
                
                guard let reader = self.reader else {
                    break outer
                }
                
                switch reader.readFrame() {
                case let .frame(frame):
                    self.readerDidProduceFrame = true
                    return createSampleBuffer(fromSampleBuffer: frame.sampleBuffer, withTimeOffset: .zero, duration: nil, displayImmediately: true)
                case .error:
                    self.isFailed = true
                    break outer
                case .endOfStream:
                    if !self.readerDidProduceFrame {
                        // Nothing decodable in the whole file — fail permanently instead of
                        // looping. The target keeps its static thumbnail.
                        self.isFailed = true
                        break outer
                    }
                    // Loop the clip.
                    self.reader = nil
                case .waitingForMoreData:
                    // Invariant: the reader is only constructed once the consumer's
                    // `data.isComplete == true` (see `BatchVideoRenderingContext.update`),
                    // so a `.file(...)` source should never report waitingForMoreData.
                    // Treat it as fatal rather than spin if the invariant is ever violated.
                    self.isFailed = true
                    break outer
                }
            }
            return nil
        }
    }
    
    private final class TargetContext {
        weak var target: Target?
        let fileId: EngineMedia.Id
        
        init(target: Target, fileId: EngineMedia.Id) {
            self.target = target
            self.fileId = fileId
        }
    }
    
    // One decode per file: every target showing the file shares its reader, fetch, data
    // subscription and TargetState, and is given every frame it decodes, so two grids that show
    // the same GIF at once (a zoom transition) decode it once and play it in phase.
    private final class FileContext {
        let file: FileMediaReference
        let userLocation: MediaResourceUserLocation
        let state = TargetState()
        // The frame the group's targets show now, so a target that joins a running decode is not
        // blank until the next frame.
        var lastDisplayedSampleBuffer: CMSampleBuffer?
        
        var readingContext: QueueLocalObject<ReadingContext>?
        var fetchDisposable: Disposable?
        var dataDisposable: Disposable?
        var dataPath: String?
        
        init(
            file: FileMediaReference,
            userLocation: MediaResourceUserLocation
        ) {
            self.file = file
            self.userLocation = userLocation
        }
        
        deinit {
            self.fetchDisposable?.dispose()
            self.dataDisposable?.dispose()
        }
    }
    
    private static let sharedQueue = Queue(name: "BatchVideoRenderingContext", qos: .default)
    
    private let context: AccountContext
    
    private var targetContexts: [Int: TargetContext] = [:]
    private var fileGroups = BatchVideoFileGroups<EngineMedia.Id>()
    private var fileContexts: [EngineMedia.Id: FileContext] = [:]
    private var nextId: Int = 0
    
    private var isRendering: Bool = false
    private var displayLink: SharedDisplayLinkDriver.Link?
    
    public init(context: AccountContext) {
        self.context = context
    }
    
    public func add(target: Target, file: FileMediaReference, userLocation: MediaResourceUserLocation) -> TargetHandle {
        let id = self.nextId
        self.nextId += 1
        
        let fileId = file.media.fileId
        self.targetContexts[id] = TargetContext(target: target, fileId: fileId)
        if self.fileGroups.add(targetId: id, key: fileId) || self.fileContexts[fileId] == nil {
            self.fileContexts[fileId] = FileContext(file: file, userLocation: userLocation)
        }
        if let fileContext = self.fileContexts[fileId] {
            target.batchVideoRenderingTargetState = fileContext.state
            if let sampleBuffer = fileContext.lastDisplayedSampleBuffer {
                target.setSampleBuffer(sampleBuffer: sampleBuffer)
            }
        }
        self.update()
        
        return TargetHandle(context: self, id: id)
    }
    
    // Removes one target; the last target of a file takes the file's decode, fetch and data
    // subscription with it.
    private func removeTargetContext(id: Int) -> TargetContext? {
        guard let removed = self.targetContexts.removeValue(forKey: id) else {
            return nil
        }
        if let fileId = self.fileGroups.remove(targetId: id) {
            self.fileContexts.removeValue(forKey: fileId)
        }
        return removed
    }
    
    private func targetRemoved(id: Int) {
        if let removed = self.removeTargetContext(id: id) {
            if let target = removed.target {
                // Clear the leftover TargetState so a recycled target doesn't start its next
                // session in the group it left. The handle is released asynchronously, so the
                // same target may already be live again under a newer id: keep that one's state.
                if let current = self.targetContexts.values.first(where: { $0.target === target }), let fileContext = self.fileContexts[current.fileId] {
                    target.batchVideoRenderingTargetState = fileContext.state
                } else {
                    target.batchVideoRenderingTargetState = nil
                }
            }
            self.update()
        }
    }
    
    private func removeReleasedTargets() {
        var removeIds: [Int] = []
        for (id, targetContext) in self.targetContexts {
            if targetContext.target == nil {
                removeIds.append(id)
            }
        }
        for id in removeIds {
            let _ = self.removeTargetContext(id: id)
        }
    }
    
    private func update() {
        self.removeReleasedTargets()
        
        for (_, fileContext) in self.fileContexts {
            if fileContext.fetchDisposable == nil {
                fileContext.fetchDisposable = self.context.engine.resources.fetch(
                    reference: fileContext.file.resourceReference(fileContext.file.media.resource),
                    userLocation: fileContext.userLocation,
                    userContentType: .sticker
                ).startStrict()
            }
            if fileContext.dataDisposable == nil {
                fileContext.dataDisposable = (self.context.engine.resources.data(resource: EngineMediaResource(fileContext.file.media.resource))
                |> deliverOnMainQueue).startStrict(next: { [weak self, weak fileContext] data in
                    guard let self, let fileContext else {
                        return
                    }
                    if data.isComplete && fileContext.dataPath == nil {
                        fileContext.dataPath = data.path
                        self.update()
                    }
                })
            }
            if fileContext.readingContext == nil, let dataPath = fileContext.dataPath {
                fileContext.readingContext = QueueLocalObject(queue: BatchVideoRenderingContext.sharedQueue, generate: {
                    return ReadingContext(dataPath: dataPath)
                })
            }
        }
        
        self.updateDisplayLink()
    }
    
    private func updateDisplayLink() {
        if !self.targetContexts.isEmpty {
            if self.displayLink == nil {
                self.displayLink = SharedDisplayLinkDriver.shared.add { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.updateRendering()
                }
            }
        } else {
            self.displayLink = nil
        }
    }
    
    private func updateRendering() {
        if self.isRendering {
            return
        }
        
        self.removeReleasedTargets()
        
        var readingContexts: [EngineMedia.Id: (Int, QueueLocalObject<ReadingContext>)] = [:]
        for (fileId, fileContext) in self.fileContexts {
            if fileContext.state.sampleBuffers.count < 2, let readingContext = fileContext.readingContext {
                readingContexts[fileId] = (2 - fileContext.state.sampleBuffers.count, readingContext)
            }
        }
        
        if !readingContexts.isEmpty {
            self.isRendering = true
            
            BatchVideoRenderingContext.sharedQueue.async { [weak self] in
                var sampleBuffers: [EngineMedia.Id: [CMSampleBuffer]] = [:]
                for (fileId, (count, readingContext)) in readingContexts {
                    guard let readingContext = readingContext.unsafeGet() else {
                        continue
                    }
                    var fileSampleBuffers: [CMSampleBuffer] = []
                    for _ in 0 ..< count {
                        if let sampleBuffer = readingContext.advance() {
                            fileSampleBuffers.append(sampleBuffer)
                        }
                    }
                    sampleBuffers[fileId] = fileSampleBuffers
                }
                
                Queue.mainQueue().async {
                    guard let self else {
                        return
                    }
                    self.isRendering = false
                    
                    for (fileId, fileSampleBuffers) in sampleBuffers {
                        // A group torn down (and maybe created again) while decoding has a
                        // different reader; drop frames that are not its own.
                        guard let fileContext = self.fileContexts[fileId], let readingContext = readingContexts[fileId]?.1, fileContext.readingContext === readingContext else {
                            continue
                        }
                        fileContext.state.addSampleBuffers(sampleBuffers: fileSampleBuffers)
                    }
                    
                    self.updateFrames()
                }
            }
        } else {
            self.updateFrames()
        }
        
        self.updateDisplayLink()
    }
    
    private func updateFrames() {
        let timestamp = CACurrentMediaTime()
        for (fileId, fileContext) in self.fileContexts {
            guard let sampleBuffer = fileContext.state.render(at: timestamp) else {
                continue
            }
            fileContext.lastDisplayedSampleBuffer = sampleBuffer
            var deliveredTargets = Set<ObjectIdentifier>()
            for id in self.fileGroups.targets(of: fileId) {
                guard let target = self.targetContexts[id]?.target else {
                    continue
                }
                // One target object can briefly hold two ids (its old handle is released
                // asynchronously); give it each frame once.
                if !deliveredTargets.insert(ObjectIdentifier(target)).inserted {
                    continue
                }
                target.setSampleBuffer(sampleBuffer: sampleBuffer)
            }
        }
    }
}

private func createSampleBuffer(fromSampleBuffer sampleBuffer: CMSampleBuffer, withTimeOffset timeOffset: CMTime, duration: CMTime?, displayImmediately: Bool) -> CMSampleBuffer? {
    var itemCount: CMItemCount = 0
    var status = CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &itemCount)
    if status != 0 {
        return nil
    }
    
    var timingInfo = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(duration: CMTimeMake(value: 0, timescale: 0), presentationTimeStamp: CMTimeMake(value: 0, timescale: 0), decodeTimeStamp: CMTimeMake(value: 0, timescale: 0)), count: itemCount)
    status = CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: itemCount, arrayToFill: &timingInfo, entriesNeededOut: &itemCount)
    if status != 0 {
        return nil
    }
    
    if let dur = duration {
        for i in 0 ..< itemCount {
            timingInfo[i].decodeTimeStamp = CMTimeAdd(timingInfo[i].decodeTimeStamp, timeOffset)
            timingInfo[i].presentationTimeStamp = CMTimeAdd(timingInfo[i].presentationTimeStamp, timeOffset)
            timingInfo[i].duration = dur
        }
    } else {
        for i in 0 ..< itemCount {
            timingInfo[i].decodeTimeStamp = CMTimeAdd(timingInfo[i].decodeTimeStamp, timeOffset)
            timingInfo[i].presentationTimeStamp = CMTimeAdd(timingInfo[i].presentationTimeStamp, timeOffset)
        }
    }
    
    var sampleBufferOffset: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: itemCount, sampleTimingArray: &timingInfo, sampleBufferOut: &sampleBufferOffset)
    guard let sampleBufferOffset else {
        return nil
    }
    
    if displayImmediately {
        let attachments: NSArray = CMSampleBufferGetSampleAttachmentsArray(sampleBufferOffset, createIfNecessary: true)! as NSArray
        let dict: NSMutableDictionary = attachments[0] as! NSMutableDictionary
        dict[kCMSampleAttachmentKey_DisplayImmediately as NSString] = true as NSNumber
    }
    
    return sampleBufferOffset
}

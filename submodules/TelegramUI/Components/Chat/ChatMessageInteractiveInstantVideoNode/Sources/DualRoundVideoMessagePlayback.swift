import Foundation
import UIKit
import CoreMedia
import SwiftSignalKit
import TelegramCore
import AccountContext
import MediaResources
import TelegramUniversalVideoContent
import DualRoundVideoModel
import DualRoundVideoFile
import DualRoundVideoMessageData
import DualRoundVideoPlayback

/// The server's killswitch for dual playback, apart from the recording's (`DualVideoMessageAvailability`): with any
/// value under `killswitchKey` (`false` too, as with the app's other killswitches) a stored dual round video plays plain,
/// its main camera's side in the circle on its canvas (the presentation's fallback), and none of the dual renderer is
/// built: no replay of its inputs, no warp filters (until its first frame the preview is cut to the state the recording
/// opened in). Decided once, from the configuration the app starts with (`latch(appConfiguration:into:)`, when the app's context
/// opens), so that a message never changes how it plays while the app runs: a change takes effect at the next launch.
public enum DualRoundVideoPlaybackSwitch {
    public static let killswitchKey = "ios_killswitch_disable_dual_video_playback"

    public static func isPlaybackEnabled(killswitchValue: Any?) -> Bool {
        return killswitchValue == nil
    }

    /// The first decision, kept.
    public final class Latch: @unchecked Sendable {
        private let lock = NSLock()
        private var decision: Bool?

        public init() {
        }

        /// Decides on the first call; every later one returns that decision.
        @discardableResult
        public func decide(killswitchValue: Any?) -> Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            if let decision = self.decision {
                return decision
            }
            let decision = DualRoundVideoPlaybackSwitch.isPlaybackEnabled(killswitchValue: killswitchValue)
            self.decision = decision
            return decision
        }

        /// The decision; on until decided.
        public var isPlaybackEnabled: Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.decision ?? true
        }
    }

    /// The app's decision.
    public static let launch = Latch()

    /// Decides from the app's configuration, the first time the app's context opens (`latch` is the app's, unless a
    /// test gives its own).
    public static func latch(appConfiguration: AppConfiguration, into latch: Latch = DualRoundVideoPlaybackSwitch.launch, log: (String) -> Void = { Logger.shared.log("DualRoundVideo", $0) }) {
        if !latch.decide(killswitchValue: appConfiguration.data?[self.killswitchKey]) {
            log("playback killswitch: dual messages play plain until the next launch")
        }
    }
}

/// Whether the chat and the floating player draw `message` through the layer renderer (its canvas, no plate): it has a
/// dual layout (`dualRoundVideoMessageLayout(of:)`: display metadata that passes its check, or an older message's entry
/// this build reads).
public func isDualRoundVideoMessage(_ message: EngineMessage) -> Bool {
    return dualRoundVideoMessageLayout(of: message) != nil
}

/// The presentation factory both players give `NativeVideoContent` for a dual message, nil for any other message.
/// `captureProtected` is the chat's copy protection, as the content gets it. Until its video plays it shows the sender's
/// drawn start, or a picture of the file's whole frame cut to the camera in its big circle at the start
/// (`dualRoundVideoPreviewImage`).
public func dualRoundVideoPresentationFactory(context: AccountContext, message: EngineMessage, file: TelegramMediaFile, captureProtected: Bool) -> (() -> NativeVideoContentCustomPresentation)? {
    let engine = context.engine
    let fileReference = FileMediaReference.message(message: MessageReference(message._asMessage()), media: file)
    let userLocation: MediaResourceUserLocation = .peer(message.id.peerId)
    let factory = dualRoundVideoPresentationFactory(
        message: message,
        previewImage: { layout in
            return dualRoundVideoPreviewImage(engine: engine, fileReference: fileReference, userLocation: userLocation, layout: layout, wholeFrameContentsRect: layout.startPictureContentsRect)
        },
        filePath: dualRoundVideoFilePath(engine: engine, file: file),
        headTimescale: dualRoundVideoHeadTimescale(engine: engine, file: file),
        captureProtected: captureProtected,
        isPlaybackEnabled: DualRoundVideoPlaybackSwitch.launch.isPlaybackEnabled
    )
    #if DEBUG
    // Where the player's clock was when display metadata got its timed layout: near the start once its file's head is
    // here, not wherever the download had got to.
    if let factory {
        let messageId = message.id
        return {
            let presentation = factory()
            if let presentation = presentation as? DualRoundVideoPlaybackPresentation {
                let onMetadata = presentation.onMetadata
                let frameOutput = presentation.frameOutput
                presentation.onMetadata = { metadata in
                    onMetadata?(metadata)
                    Logger.shared.log("DualRoundVideo", "message \(messageId): timed layout at the player's \(CMTimeGetSeconds(CMTimebaseGetTime(frameOutput.timebase))) s")
                }
            }
            return presentation
        }
    }
    #endif
    return factory
}

/// `isPlaybackEnabled` false (the killswitch): the message plays plain from the start. `previewImage` is what it shows
/// before its video plays, for its layout.
func dualRoundVideoPresentationFactory(message: EngineMessage, previewImage: (DualRoundVideoMessageLayout) -> Signal<UIImage?, NoError>, filePath: Signal<String?, NoError>, headTimescale: Signal<Int32?, NoError>, captureProtected: Bool, isPlaybackEnabled: Bool) -> (() -> NativeVideoContentCustomPresentation)? {
    guard let layout = dualRoundVideoMessageLayout(of: message) else {
        return nil
    }
    let previewImage = previewImage(layout)
    let messageId = message.id
    let stableId = message.stableId
    return {
        let presentation = DualRoundVideoPlaybackPresentation(layout: layout, previewImage: previewImage, filePath: filePath, headTimescale: headTimescale, captureProtected: captureProtected, playsPlain: !isPlaybackEnabled)
        presentation.onFailed = {
            Logger.shared.log("DualRoundVideo", "message \(messageId): its file cannot be read as a dual one (its side track, or for display metadata its video's timescale), it plays plain")
        }
        // The overlays over the message (`DualRoundVideoStatusOutline`) draw the shape the video is drawn in, from its
        // timed layout (display metadata's once the file is read).
        let shownLayoutTime = DualRoundVideoShownLayoutTime.of(peerId: messageId.peerId, stableId: stableId)
        let writer = shownLayoutTime.beginWriter()
        presentation.onLayoutTime = { time in
            shownLayoutTime.update(time, writer: writer)
        }
        // Only display metadata's arrives later (an entry's is every outline's own from the start), never during init:
        // its file is read off main.
        presentation.onMetadata = { metadata in
            shownLayoutTime.update(metadata: metadata, writer: writer)
        }
        shownLayoutTime.update(presentation.layoutTime, writer: writer)
        return presentation
    }
}


/// The video track's timescale from the file's first bytes (`DualRoundVideoFileHead`), once they are here, for display
/// metadata's times: the player plays the file as it arrives. Nil when they hold no index (the complete file is read
/// then) or the file's size is not known. Fetches nothing itself: the player fetches the file.
private func dualRoundVideoHeadTimescale(engine: TelegramEngine, file: TelegramMediaFile) -> Signal<Int32?, NoError> {
    guard let size = file.size, size > 0 else {
        return .single(nil)
    }
    let resource = EngineMediaResource(file.resource)
    #if DEBUG
    let fileId = file.fileId
    #endif
    return dualRoundVideoHeadTimescale(size: size, read: { range in
        return engine.resources.rangeData(resource: resource, size: size, range: range)
        |> filter { _, isComplete in
            return isComplete
        }
        |> map { data, _ -> Data in
            return data
        }
    })
    |> map { timescale -> Int32? in
        #if DEBUG
        Logger.shared.log("DualRoundVideo", "file \(fileId): its head's timescale \(String(describing: timescale))")
        #endif
        return timescale
    }
}

/// The timescale from the start of a file of `size` bytes. `read` gives the bytes of a range once all of them are here,
/// so the start is read in ranges that grow (`DualRoundVideoFileHead.firstReadLength`, doubled up to `readLength`)
/// until one holds the index: a short range is here with the first part the player fetches, before its first frame.
func dualRoundVideoHeadTimescale(size: Int64, read: @escaping (Range<Int64>) -> Signal<Data, NoError>) -> Signal<Int32?, NoError> {
    let limit = min(size, DualRoundVideoFileHead.readLength)
    guard limit > 0 else {
        return .single(nil)
    }
    func readStart(length: Int64) -> Signal<Int32?, NoError> {
        let length = min(length, limit)
        return read(0 ..< length)
        |> take(1)
        |> mapToSignal { data -> Signal<Int32?, NoError> in
            if let timescale = DualRoundVideoFileHead.videoTimescale(in: data) {
                return .single(timescale)
            }
            if length >= limit {
                return .single(nil)
            }
            return readStart(length: length * 2)
        }
    }
    return readStart(length: DualRoundVideoFileHead.firstReadLength)
}

/// The complete file's plaintext path (the media box may keep it encrypted, and the side track is read with
/// AVFoundation, which wants an `.mp4` name), valid while subscribed; nil when no plaintext can be made of it (the
/// message then plays plain).
private func dualRoundVideoFilePath(engine: TelegramEngine, file: TelegramMediaFile) -> Signal<String?, NoError> {
    return Signal { subscriber in
        // (ended, the lease's release): a lease taken after the end is released at once.
        let state = Atomic<(ended: Bool, release: (() -> Void)?)>(value: (false, nil))
        let disposable = (engine.resources.data(id: EngineMediaResource.Id(file.resource.id))
        |> filter { $0.isComplete }
        |> take(1)).start(next: { data in
            guard let lease = data.lease(fileName: "video.mp4") else {
                subscriber.putNext(nil)
                return
            }
            let isEnded = state.modify { current in
                if current.ended {
                    return current
                }
                return (false, { lease.release() })
            }.ended
            if isEnded {
                lease.release()
                return
            }
            subscriber.putNext(lease.path)
        })
        return ActionDisposable {
            disposable.dispose()
            state.swap((true, nil)).release?()
        }
    }
}

import Foundation
import UIKit
import QuartzCore
import CoreMedia
import SwiftSignalKit
import Display
import UIKitRuntimeUtils
import UniversalMediaPlayer
import TelegramUniversalVideoContent
import DualRoundVideoModel
import DualRoundVideoFile

/// A dual round video message where the chat and the floating player show it. The player decodes the side-by-side file
/// into `frameOutput`; a display link draws, at the player's clock (the timebase's own time, not the status's
/// extrapolation), the replayed layout with the latest frame's pictures (`DualRoundVideoPlaybackDriver`).
///
/// - Until the file is read, the view shows `previewImage` (the message drawn at its start), cut to the layout. An
///   older message's entry (`DualRoundVideoMessageLayout.recorded`) reads the complete file's side track; a received
///   message's display metadata (`.events`, layer 239) needs only its video track's timescale, from the file's first
///   bytes (`headTimescale`) or else the complete file, and only then has its timed layout (`metadata`, `onMetadata`)
///   and its driver.
/// - A file that cannot be read so plays plain: its main side in the circle (for display metadata, the camera in the big
///   circle at the start: `plainRect`), as a round video plays, from its first frame on (the preview stays until then),
///   and `onFailed` is called once. The presentation falls back itself:
///   the bubble and the floating player share one content node per content id, so neither can swap the content. Until
///   the first frame the preview is cut to the layout the message starts with (`plainPreviewLayout`: its inputs up to
///   its start, replayed once at init).
/// - The server's playback killswitch (`playsPlain`) plays every dual message plain from the start and runs none of the
///   dual renderer: no driver, no replay of the message's inputs (its preview is cut to the state the recording opened
///   in), a view without the warp's private filters. Display metadata that failed its check (`.failed`) plays so too:
///   its first primary rect in the circle.
/// - The link runs while the clock runs, and for one frame when a frame arrives while it stands (the first frame, a
///   seek); otherwise nothing draws.
/// - Once the file is read, and after a size change, the message's flips are computed off the main thread
///   (`DualRoundVideoPlaybackDriver.prepareFlips`).
/// - `onLayoutTime` tells the overlay over the message (its dim, seek ring and handle) which time's shape the video is
///   drawn in: after a seek, the shape of the frame shown until the seek's frame is decoded.
public final class DualRoundVideoPlaybackPresentation: NativeVideoContentCustomPresentation {
    private final class Source: DualRoundVideoFrameSource {
        let output: MediaPlayerFrameOutput

        init(output: MediaPlayerFrameOutput) {
            self.output = output
        }

        /// While the clock stands, the first frame after it when there is none at or before it: a seek while paused (a
        /// scrub on the ring) stands the clock between frames, and the player displays none from before the seek.
        func frame(atOrBefore time: Double) -> DualRoundVideoPlaybackFrame? {
            if CMTimebaseGetRate(self.output.timebase) == 0.0 {
                return self.output.frame(forStandingClockAt: time).flatMap(DualRoundVideoPlaybackFrame.init)
            }
            return self.output.frame(atOrBefore: time).flatMap(DualRoundVideoPlaybackFrame.init)
        }
    }

    public let frameOutput = MediaPlayerFrameOutput()
    public let view: UIView
    let playbackView: DualRoundVideoPlaybackView
    /// The plain fallback: the frame's main side in the circle.
    let plainLayer = CALayer()
    private let layout: DualRoundVideoMessageLayout
    private let source: Source
    /// The timed layout: an entry's at once, display metadata's once the file's timescale is read; nil until then.
    public private(set) var metadata: DualRoundVideoMetadata?
    /// Main queue: `metadata` came after init (display metadata, its file read). Called once.
    public var onMetadata: ((DualRoundVideoMetadata) -> Void)?
    /// Nil under the killswitch, and while display metadata waits for its file.
    private(set) var driver: DualRoundVideoPlaybackDriver?
    /// What the preview is cut to while the message plays plain and has no frame yet: its start.
    let plainPreviewLayout: DualRoundVideoLayout

    private var link: SharedDisplayLinkDriver.Link?
    private var hasPendingFrame = false
    private var previewDisposable: Disposable?
    private var filePathDisposable: Disposable?
    private var headTimescaleDisposable: Disposable?
    private var isReadingFile = false
    private var didReadFile = false
    /// The frame the plain layer shows, kept so its pool cannot reuse the surface while it is on screen.
    private var plainFrame: DualRoundVideoPlaybackFrame?
    /// How many pictures the plain layer was given: one per new frame, none for a refresh that has no new one.
    private(set) var plainPictureCount = 0
    /// The host time last drawn. The link draws for its coming refresh, ahead of now: a draw outside it (a layout, the
    /// sides read) at now would step the clock back, which the held frame takes for a seek and drops mid-flip.
    private var lastHostTime: Double = 0.0

    /// The message plays plain: its file could not be read (the side track, the timescale), or the killswitch
    /// (`playsPlain`).
    private(set) var isPlain = false
    /// Main queue: the file could not be read.
    public var onFailed: (() -> Void)?

    /// The time whose layout the message was last drawn in (`DualRoundVideoPlaybackDriver.layoutTime`); nil while it
    /// plays plain, in its circle.
    public var layoutTime: Double? {
        return self.isPlain ? nil : self.driver?.layoutTime
    }
    /// Main queue: `layoutTime` changed; nil once the presentation is gone.
    public var onLayoutTime: ((Double?) -> Void)?
    private var reportedLayoutTime: Double?

    /// `filePath`: the complete file's plaintext path, valid while subscribed; nil when the complete file has no
    /// readable plaintext (the message then plays plain). `headTimescale`: for display metadata, the video track's
    /// timescale from the file's first bytes as they arrive (`DualRoundVideoFileHead`); nil leaves it to `filePath`.
    /// `captureProtected`: the chat's copy protection (with no
    /// sample buffer layer there is no `preventsCapture` to carry it). `playsPlain`: the server's playback killswitch;
    /// the message plays plain from the start, its file never read (no failure is reported). Display metadata that
    /// failed its check (`.failed`) plays so too, whatever the switch.
    public init(layout: DualRoundVideoMessageLayout, previewImage: Signal<UIImage?, NoError>, filePath: Signal<String?, NoError>, headTimescale: Signal<Int32?, NoError>, captureProtected: Bool, playsPlain: Bool = false) {
        let playsPlain = playsPlain || layout.playsPlain
        self.layout = layout
        self.view = UIView()
        self.view.isUserInteractionEnabled = false
        let frame = layout.frame
        self.playbackView = DualRoundVideoPlaybackView(geometry: frame, warp: playsPlain ? false : DualRoundVideoPlaybackView.warpAvailable())
        self.view.addSubview(self.playbackView)
        self.plainLayer.isHidden = true
        // Drawn from a display link with nothing around it: no implicit animation of a new picture or of its first
        // showing, without a transaction of its own (a commit to the render server per message per refresh).
        self.plainLayer.actions = ["contents": NSNull(), "hidden": NSNull()]
        self.plainLayer.masksToBounds = true
        self.plainLayer.contentsGravity = .resize
        self.plainLayer.contentsRect = layout.plainContentsRect
        self.view.layer.addSublayer(self.plainLayer)
        self.source = Source(output: self.frameOutput)
        let metadata = layout.metadata(timescale: nil)
        self.metadata = metadata
        if !playsPlain, let metadata {
            self.driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: self.playbackView)
        }
        // The layout of its first frame: the inputs from before it (dual turned on, a shape picked before the recording
        // began) applied once, on a replay that is not kept. Not under the killswitch, which replays nothing (that may be
        // what it was pulled for): there, the state the recording opened in.
        self.plainPreviewLayout = playsPlain ? DualRoundVideoLayout.target(for: layout.initialState) : layout.startLayout
        if captureProtected {
            setLayerDisableScreenshots(self.view.layer, true)
        }

        self.frameOutput.onFrame = { [weak self] in
            guard let self else {
                return
            }
            self.hasPendingFrame = true
            self.updateLink()
        }
        self.frameOutput.onClockChanged = { [weak self] in
            self?.updateLink()
        }
        self.previewDisposable = (previewImage
        |> deliverOnMainQueue).start(next: { [weak self] image in
            guard let self, let image else {
                return
            }
            self.playbackView.previewImage = image
        })
        if playsPlain {
            // The preview stays until the first frame, as when the file cannot be read.
            self.isPlain = true
            self.isReadingFile = true
            self.didReadFile = true
        } else {
            if case let .events(events) = layout {
                self.headTimescaleDisposable = (headTimescale
                |> deliverOnMainQueue).start(next: { [weak self] timescale in
                    self?.headRead(timescale: timescale, events: events)
                })
            }
            // Held until the file is read (no `take(1)`: completing would end the subscription at once), since the path
            // may be a decrypted copy that goes with it.
            self.filePathDisposable = (filePath
            |> deliverOnMainQueue).start(next: { [weak self] path in
                self?.readFile(path: path)
            })
        }
        self.render(hostTime: CACurrentMediaTime())
    }

    deinit {
        self.link?.invalidate()
        self.previewDisposable?.dispose()
        self.filePathDisposable?.dispose()
        self.headTimescaleDisposable?.dispose()
        self.onLayoutTime?(nil)
    }

    public func updateLayout(size: CGSize) {
        let bounds = CGRect(origin: CGPoint(), size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.playbackView.frame = bounds
        let square = DualRoundVideoLayout.square(in: bounds)
        self.plainLayer.frame = square
        self.plainLayer.cornerRadius = square.width / 2.0
        CATransaction.commit()
        if let driver = self.driver, driver.sides != nil {
            driver.prepareFlips()
        }
        self.render(hostTime: CACurrentMediaTime())
    }

    /// The plain fallback's part of the frame: an entry's main side; display metadata's first primary rect (the
    /// camera in the big circle at the start, its circle's square), whether it passed its check or not, else the whole
    /// frame.
    private func readFile(path: String?) {
        guard !self.isReadingFile else {
            return
        }
        self.isReadingFile = true
        guard let path else {
            // Asynchronous, as the read is: a path signal that delivers during init (SwiftSignalKit's main queue runs
            // inline on main) would otherwise fail before the owner has set `onFailed`.
            DispatchQueue.main.async { [weak self] in
                self?.fileRead(sides: nil, metadata: nil)
            }
            return
        }
        let url = URL(fileURLWithPath: path)
        switch self.layout {
        case .recorded:
            let task = Task.detached(priority: .userInitiated) { () -> DualRoundVideoSideTimeline? in
                return await DualRoundVideoFileReader.sides(of: url)
            }
            Task { @MainActor [weak self] in
                let sides = await task.value
                self?.sidesRead(sides)
            }
        case let .events(events):
            let task = Task.detached(priority: .userInitiated) { () -> (DualRoundVideoSideTimeline, DualRoundVideoMetadata)? in
                guard let timescale = await DualRoundVideoFileReader.videoTimescale(of: url) else {
                    return nil
                }
                return DualRoundVideoPlaybackPresentation.timed(events, timescale: timescale)
            }
            Task { @MainActor [weak self] in
                let read = await task.value
                self?.fileRead(sides: read?.0, metadata: read?.1)
            }
        case .failed:
            // Never read (it plays plain from the start); were it, it would play plain still.
            self.fileRead(sides: nil, metadata: nil)
        }
    }

    /// Display metadata's timescale from the file's first bytes (`DualRoundVideoFileHead`), before the rest has arrived:
    /// the player plays the file as it arrives, so the message is drawn dual from its first frame on, not from wherever
    /// the complete file finds it. A head without the index, or events that do not fit its timescale, leave it to the
    /// complete file. Whichever of the two is timed first is kept.
    private func headRead(timescale: Int32?, events: DualRoundVideoDisplayEvents) {
        guard let timescale, !self.didReadFile else {
            return
        }
        let task = Task.detached(priority: .userInitiated) { () -> (DualRoundVideoSideTimeline, DualRoundVideoMetadata)? in
            return DualRoundVideoPlaybackPresentation.timed(events, timescale: timescale)
        }
        Task { @MainActor [weak self] in
            guard let read = await task.value else {
                return
            }
            self?.fileRead(sides: read.0, metadata: read.1)
        }
    }

    /// Display metadata's timed layout and sides at its video track's timescale, computed off main (a long message's
    /// drags are many inputs). Nil when the events do not fit (`DualRoundVideoDisplayEvents.sides(timescale:)`).
    private static func timed(_ events: DualRoundVideoDisplayEvents, timescale: Int32) -> (DualRoundVideoSideTimeline, DualRoundVideoMetadata)? {
        guard let sides = events.sides(timescale: timescale), let metadata = events.metadata(timescale: timescale) else {
            return nil
        }
        return (sides, metadata)
    }

    /// An entry's side track, read.
    func sidesRead(_ sides: DualRoundVideoSideTimeline?) {
        self.fileRead(sides: sides, metadata: nil)
    }

    /// The file read: its sides, and display metadata's timed layout (nil for an entry, which has its own). No sides:
    /// the message plays plain.
    private func fileRead(sides: DualRoundVideoSideTimeline?, metadata: DualRoundVideoMetadata?) {
        guard !self.didReadFile else {
            return
        }
        self.didReadFile = true
        self.filePathDisposable?.dispose()
        self.filePathDisposable = nil
        self.headTimescaleDisposable?.dispose()
        self.headTimescaleDisposable = nil
        if sides != nil, let metadata, self.driver == nil {
            self.metadata = metadata
            self.driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: self.playbackView)
            self.onMetadata?(metadata)
        }
        if let sides, let driver = self.driver {
            driver.sides = sides
            driver.prepareFlips()
        } else {
            // The playback view keeps the preview until the plain layer has a frame.
            self.isPlain = true
            self.onFailed?()
        }
        self.render(hostTime: CACurrentMediaTime())
    }

    private func updateLink() {
        let isRunning = CMTimebaseGetRate(self.frameOutput.timebase) != 0.0
        if isRunning || self.hasPendingFrame {
            if self.link == nil {
                self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.hasPendingFrame = false
                    self.render(hostTime: SharedDisplayLinkDriver.shared.lastTargetTimestamp ?? CACurrentMediaTime())
                    self.updateLink()
                })
            }
        } else if let link = self.link {
            self.link = nil
            link.invalidate()
        }
    }

    func render(hostTime: Double) {
        defer {
            let layoutTime = self.layoutTime
            if layoutTime != self.reportedLayoutTime {
                self.reportedLayoutTime = layoutTime
                self.onLayoutTime?(layoutTime)
            }
        }
        let hostTime = max(hostTime, self.lastHostTime)
        self.lastHostTime = hostTime
        let time = self.frameOutput.time(atHostTime: hostTime)
        if self.isPlain {
            guard let frame = self.source.frame(atOrBefore: time) else {
                if self.plainFrame == nil {
                    // Until the first frame the preview stays, laid out at the view's size (the killswitch plays plain
                    // before the view has one) and cut to the message's start (read once, at init).
                    self.playbackView.update(layout: self.plainPreviewLayout, frame: nil, frameLeft: nil, heldFrame: nil, heldFrameLeft: nil)
                }
                return
            }
            self.plainFrame = frame
            // The file plays at its own rate and the link refreshes at the screen's: most refreshes have no new frame,
            // and a picture set again is a change for the render server all the same.
            let contents = DualRoundVideoPlaybackView.contents(of: frame.pixelBuffer)
            if (self.plainLayer.contents as AnyObject?) !== contents {
                self.plainLayer.contents = contents
                self.plainPictureCount += 1
            }
            if self.plainLayer.isHidden {
                self.plainLayer.isHidden = false
            }
            if !self.playbackView.isHidden {
                self.playbackView.isHidden = true
            }
        } else if let driver = self.driver {
            driver.render(at: time, source: self.source)
        } else {
            // Display metadata waiting for its file: the preview, cut to the message's start.
            self.playbackView.update(layout: self.plainPreviewLayout, frame: nil, frameLeft: nil, heldFrame: nil, heldFrameLeft: nil)
        }
    }
}

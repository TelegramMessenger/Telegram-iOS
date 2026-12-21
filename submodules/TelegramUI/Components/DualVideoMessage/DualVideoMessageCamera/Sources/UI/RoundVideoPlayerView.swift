import UIKit
import AVFoundation
import DualRoundVideoModel
import DualRoundVideoFile
import DualRoundVideoPlayback

/// Looping, muted playback of a recorded (dual) round video. The view is the message's whole frame: the circle
/// and the margin around it where shapes bulge past it (`DualRoundVideoLayout.canvasInset`).
///
/// The file is the side-by-side one (each camera's picture on its side of the frame). It is drawn as the chat draws a
/// sent message, through the layer renderer (`DualRoundVideoPlaybackView`, `DualRoundVideoPlaybackDriver`): each
/// display frame, the layout its metadata replays for the time on screen, with each camera's picture taken from the side
/// the file's side track gives the frame shown. The frames come from a video output on each of the player's items (the
/// looper's copies included). A trimmed message loops just its part (`setLoopRange`).
@available(iOS 17.0, *)
final class RoundVideoPlayerView: UIView {
    private var player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private var source: PlayerFrameSource
    let playbackView: DualRoundVideoPlaybackView
    private let driver: DualRoundVideoPlaybackDriver
    private let replay: DualRoundVideoLayoutReplay
    private let url: URL
    /// Draws every display frame.
    private var link: CADisplayLink?
    /// The outline the message (or the part of it looped) ends with and the one it starts with, when they differ.
    /// (None today: the layout jumps back as playback loops, as the prototype's player does.)
    private var loopOutlines: (end: DualRoundVideoShapeProfile, start: DualRoundVideoShapeProfile)?
    /// The part looped (seconds into the file), when not the whole.
    private var loopRange: ClosedRange<Double>?
    /// A looper for a new range, on its own player, until its first frame is there to take over.
    private var incoming: (player: AVQueuePlayer, source: PlayerFrameSource, looper: AVPlayerLooper)?
    /// The morph at the loop: when it began (display time), while it runs.
    private var loopMorphStart: CFTimeInterval?
    private var lastPredictedTime: Double = 0.0
    /// Played at least once.
    private var hasPlayed = false
    private var itemObservation: NSKeyValueObservation?
    private var loopObservation: NSKeyValueObservation?
    /// Each time playback has come round to the start again.
    var onLoop: (() -> Void)?
    private var statusObservation: NSKeyValueObservation?

    /// Called once the held last frame is on screen (`holdLastFrame` mode), or once it is known that it won't be.
    var onReady: (() -> Void)?
    /// The file could not be played (e.g. a partial write, no side track): keep showing whatever was there before.
    private(set) var hasFailed = false

    /// The side track has been read (the pictures can be drawn), or could not be.
    private var sidesKnown = false
    /// `holdLastFrame`: the seek to the last frame has landed; its frame is awaited. (Internal for the tests: they
    /// land it after the frame is drawn, the order the output can hand them over in.)
    var heldSeekTime: Double?
    private var didReportHold = false
    /// The time of the frame drawn (nil while nothing is: no frame yet, or the side track not read).
    private(set) var shownFrameTime: Double?
    /// What was drawn last, so a display frame that changes nothing draws nothing.
    private var drawn: (layout: DualRoundVideoLayout, frameTime: Double?, sidesKnown: Bool)?

    /// How long `holdLastFrame` waits for the file to open, its side track and its last frame before it gives up.
    private static let holdTimeout: Double = 3.0

    /// - Parameter holdLastFrame: start paused on the final frame — identical to the frozen live preview,
    ///   so the hand-over after recording is invisible. Call `play()` to start looping from the beginning.
    init(url: URL, metadata: DualRoundVideoMetadata, holdLastFrame: Bool = false) {
        let player = AVQueuePlayer()
        self.player = player
        self.source = PlayerFrameSource(player: player)
        self.replay = metadata.makeReplay()
        self.url = url
        self.loopOutlines = nil
        self.playbackView = DualRoundVideoPlaybackView(geometry: metadata.frame)
        self.driver = DualRoundVideoPlaybackDriver(metadata: metadata, view: self.playbackView)
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        // The screen fades the player in over the frozen live preview and out again (a send, "continue recording").
        // The app has group opacity off (`UIViewGroupOpacity`): faded layer by layer, the main picture would show
        // through the half-faded PiP where they overlap.
        self.layer.allowsGroupOpacity = true
        self.player.isMuted = true
        self.addSubview(self.playbackView)
        self.startLink()
        self.readSides()
        let item = AVPlayerItem(url: url)
        let looper = AVPlayerLooper(player: self.player, templateItem: item)
        self.looper = looper
        self.observeLoops(of: looper)
        guard holdLastFrame else {
            self.player.play()
            return
        }
        // The looper queues its copies of the item a moment later: wait for the first one, then for it to load.
        self.itemObservation = self.player.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
            guard let current = player.currentItem else {
                return
            }
            DispatchQueue.main.async {
                guard let self, self.statusObservation == nil, !self.isHolding else {
                    return
                }
                self.itemObservation = nil
                self.holdLastFrame(of: current)
            }
        }
        // Whatever happens, the screen hears back once.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdTimeout) { [weak self] in
            self?.reportHold(failed: true)
        }
    }

    private var isHolding = false

    private func startLink() {
        guard self.link == nil else {
            return
        }
        let link = CADisplayLink(target: PlayerTickTarget(self), selector: #selector(PlayerTickTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The side track, read once: the pictures are drawn only once it is known which camera each side holds.
    private func readSides() {
        let url = self.url
        let task = Task.detached(priority: .userInitiated) { () -> DualRoundVideoSideTimeline? in
            return await DualRoundVideoFileReader.sides(of: url)
        }
        Task { @MainActor [weak self] in
            let sides = await task.value
            guard let self else {
                return
            }
            guard let sides else {
                self.hasFailed = true
                self.reportHold(failed: true)
                return
            }
            self.driver.sides = sides
            self.sidesKnown = true
            self.driver.prepareFlips()
        }
    }

    private func observeLoops(of looper: AVPlayerLooper) {
        self.loopObservation = looper.observe(\.loopCount, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.onLoop?()
            }
        }
    }

    /// Loops just `range` (seconds into the file) from now on, from its start: the trimmed message. A new looper on
    /// a new player, whose frames take over once its first one is there (the old one plays on till then, so nothing
    /// blinks). `fromEnd`: what is on screen is the range's last frame (its end was just trimmed), so the outline
    /// morphs from there as at every loop.
    func setLoopRange(_ range: ClosedRange<Double>, fromEnd: Bool) {
        self.cancelIncoming()
        // A seek still under way on this player mustn't land on the new one; a morph under way stops here.
        self.seekTarget = nil
        self.seekCompletion = nil
        self.loopMorphStart = nil
        self.loopRange = range
        self.loopOutlines = nil
        self.pendingTakeOverFromEnd = fromEnd
        let player = AVQueuePlayer()
        player.isMuted = self.player.isMuted
        let timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600), end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: self.url), timeRange: timeRange)
        self.incoming = (player, PlayerFrameSource(player: player), looper)
        player.play()
    }

    /// `setLoopRange`'s `fromEnd`, for the take-over.
    private var pendingTakeOverFromEnd = false

    private func takeOver() {
        guard let incoming = self.incoming else {
            return
        }
        self.incoming = nil
        self.looper?.disableLooping()
        self.player.pause()
        self.player.removeAllItems()
        self.player = incoming.player
        // (The new source already holds its first frame: the picture goes on from the old one's last to it.)
        self.source = incoming.source
        self.looper = incoming.looper
        self.observeLoops(of: incoming.looper)
        if self.pendingTakeOverFromEnd, self.loopOutlines != nil {
            self.loopMorphStart = CACurrentMediaTime()
        }
        self.lastPredictedTime = self.loopRange?.lowerBound ?? 0.0
    }

    /// A new range that hasn't taken over yet is dropped (a finger is trimming again).
    private func cancelIncoming() {
        guard let incoming = self.incoming else {
            return
        }
        self.incoming = nil
        incoming.looper.disableLooping()
        incoming.player.pause()
    }

    /// Opens on the item's final frame, paused; `onReady` once it is drawn.
    private func holdLastFrame(of item: AVPlayerItem) {
        self.isHolding = true
        self.statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status != .unknown else {
                return
            }
            DispatchQueue.main.async {
                guard let self, self.statusObservation != nil else {
                    return
                }
                self.statusObservation = nil
                // A failed item has an indefinite duration, and seeking to it throws.
                guard item.status == .readyToPlay, item.duration.isNumeric, item.duration.seconds > 0.0 else {
                    self.hasFailed = true
                    self.reportHold(failed: true)
                    return
                }
                // The item has its output before the seek, so the frame it lands on is delivered.
                self.source.attachOutputs()
                // The writer ends the file one frame after its last frame: just inside that frame is the last picture.
                let end = CMTimeMaximum(.zero, CMTimeSubtract(item.duration, CMTime(value: 1, timescale: 120)))
                item.seek(to: end, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                    #if DEBUG
                    DebugLog.print("player ready: duration \(item.duration.seconds), held at \(end.seconds), seek finished \(finished)")
                    #endif
                    DispatchQueue.main.async {
                        self?.heldSeekTime = end.seconds
                    }
                }
            }
        }
    }

    /// `onReady`, once: the held last frame is drawn, or (`failed`) it won't be.
    private func reportHold(failed: Bool) {
        guard !self.didReportHold else {
            return
        }
        if failed {
            self.hasFailed = true
        }
        self.didReportHold = true
        let onReady = self.onReady
        self.onReady = nil
        onReady?()
    }

    /// Starts looping from the beginning. From the held last frame (the preview), the outline morphs from it to the
    /// start as at every loop; from anywhere else (a message in the chat opened mid-loop), the picture on screen —
    /// its shape and all — dissolves into the start, rather than the outline jumping.
    func play() {
        self.playFrom += 1
        let fromHeldEnd = self.isHolding && !self.hasPlayed
        self.hasPlayed = true
        self.lastPredictedTime = self.loopRange?.lowerBound ?? 0.0
        if fromHeldEnd {
            if self.loopOutlines != nil {
                self.loopMorphStart = CACurrentMediaTime()
            }
        } else {
            self.loopMorphStart = nil
            if self.window != nil, let picture = self.snapshotView(afterScreenUpdates: false) {
                picture.frame = self.bounds
                // (Over the picture, under anything laid over it, e.g. captions.)
                self.insertSubview(picture, aboveSubview: self.playbackView)
                UIView.animate(withDuration: 0.24, delay: 0.04, options: [.curveEaseInOut]) {
                    picture.alpha = 0.0
                } completion: { _ in
                    picture.removeFromSuperview()
                }
            }
        }
        // (An item that isn't ready can't take a seek with a completion — AVFoundation throws: the looper starts at
        // the beginning anyway.)
        guard self.player.currentItem?.status == .readyToPlay else {
            self.player.play()
            return
        }
        let attempt = self.playFrom
        self.restartSeek = attempt
        self.player.seek(to: CMTime(seconds: self.loopRange?.lowerBound ?? 0.0, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.restartSeek == attempt else {
                    return
                }
                self.restartSeek = nil
                // (Not if another seek took over — that one decides — nor if it was paused meanwhile.)
                guard finished, self.playFrom == attempt else {
                    return
                }
                self.lastPredictedTime = self.loopRange?.lowerBound ?? 0.0
                self.player.play()
            }
        }
        #if DEBUG
        DebugLog.print("player play at \(self.player.currentTime().seconds), items \(self.player.items().count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else {
                return
            }
            DebugLog.print("player 1 s later at \(self.player.currentTime().seconds), rate \(self.player.rate), items \(self.player.items().count), looper \(String(describing: self.looper?.status.rawValue)) \(String(describing: self.looper?.error))")
        }
        #endif
    }

    /// Seconds into the file on screen now.
    var currentTime: Double {
        return self.player.currentTime().seconds
    }

    /// The file's length (0 until it is known).
    var duration: Double {
        let duration = self.player.currentItem?.duration.seconds ?? 0.0
        return duration.isFinite ? duration : 0.0
    }

    /// Muted by default: the chat plays messages silently until one is opened.
    var isMuted: Bool {
        get {
            return self.player.isMuted
        }
        set {
            self.player.isMuted = newValue
        }
    }

    var isPaused: Bool {
        return self.player.rate == 0.0
    }

    func pause() {
        self.playFrom += 1
        self.cancelIncoming()
        self.player.pause()
    }

    /// Plays on from `seconds` in, where another player of the same message is now (it hands over to this one in a
    /// moment): the time this one takes to get ready and to seek is made up, so the two show the same frames.
    func play(from seconds: Double) {
        self.playFrom += 1
        self.play(from: seconds, askedAt: CACurrentMediaTime(), attempt: self.playFrom, lead: 0.05, retries: 1)
    }

    /// The `play(from:)` under way: a later `play()` or `pause()` (or another one) supersedes it.
    private var playFrom = 0

    private func play(from seconds: Double, askedAt asked: CFTimeInterval, attempt: Int, lead: Double, retries: Int) {
        // (Given up on if it never gets ready.)
        guard attempt == self.playFrom, !self.hasFailed, self.player.currentItem?.status != .failed, CACurrentMediaTime() - asked < 2.0 else {
            return
        }
        guard self.player.currentItem?.status == .readyToPlay else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                self?.play(from: seconds, askedAt: asked, attempt: attempt, lead: lead, retries: retries)
            }
            return
        }
        let duration = self.duration
        let wrapped = { (time: Double) in duration > 0.0 ? time.truncatingRemainder(dividingBy: duration) : time }
        let started = CACurrentMediaTime()
        let target = seconds + (started - asked) + lead
        self.seek(to: wrapped(target)) { [weak self] in
            guard let self, attempt == self.playFrom else {
                return
            }
            // An exact seek decodes on from a keyframe and may take longer than it was given: still behind the other
            // player by more than a frame, once more, ahead by as long as this one took.
            let behind = seconds + (CACurrentMediaTime() - asked) - target
            if behind > 1.0 / 60.0, retries > 0 {
                self.play(from: seconds, askedAt: asked, attempt: attempt, lead: CACurrentMediaTime() - started, retries: retries - 1)
            } else {
                self.resume()
            }
        }
    }

    /// Goes on from where it was paused.
    func resume() {
        self.player.play()
    }

    private var seekTarget: CMTime?
    private var isSeeking = false
    /// `play()`'s seek to the start, while it is under way (the picture before it plays on meanwhile: not a wrap).
    private var restartSeek: Int?
    private var seekCompletion: (() -> Void)?

    /// Paused at `seconds` into the file, for scrubbing: one exact seek at a time, each to the latest time asked
    /// for, so the picture keeps up with a finger. `completion` once the latest one has landed.
    func seek(to seconds: Double, completion: (() -> Void)? = nil) {
        self.cancelIncoming()
        self.player.pause()
        self.seekTarget = CMTime(seconds: max(0.0, seconds), preferredTimescale: 600)
        self.seekCompletion = completion
        if !self.isSeeking {
            self.seekToTarget()
        }
    }

    private func seekToTarget() {
        guard let target = self.seekTarget else {
            return
        }
        self.isSeeking = true
        // An item still loading can't take a seek with a completion (AVFoundation throws): this one waits for it
        // a little, and a failed one gives up.
        guard let item = self.player.currentItem, item.status == .readyToPlay else {
            if self.player.currentItem?.status == .failed || self.hasFailed {
                self.isSeeking = false
                self.seekTarget = nil
                let completion = self.seekCompletion
                self.seekCompletion = nil
                completion?()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.seekToTarget()
                }
            }
            return
        }
        // (The frame it lands on reaches the item's output.)
        self.source.attachOutputs()
        self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                self.isSeeking = false
                guard self.seekTarget == target else {
                    // The finger has moved on meanwhile.
                    self.seekToTarget()
                    return
                }
                self.seekTarget = nil
                let completion = self.seekCompletion
                self.seekCompletion = nil
                completion?()
            }
        }
    }

    /// The picture on screen now — the canvas, transparent around the shapes — for the dust effect.
    func snapshot(completion: @escaping (CGImage?) -> Void) {
        self.tick(displayTime: CACurrentMediaTime())
        let bounds = self.playbackView.bounds
        guard bounds.width > 0.0, bounds.height > 0.0 else {
            DispatchQueue.main.async {
                completion(nil)
            }
            return
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(self.traitCollection.displayScale, 1.0)
        format.opaque = false
        let playbackLayer = self.playbackView.layer
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            playbackLayer.render(in: context.cgContext)
        }
        if image.cgImage == nil {
            NSLog("[DustEffect] snapshot failed at \(self.currentTime)")
        }
        DispatchQueue.main.async {
            completion(image.cgImage)
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.link?.invalidate()
        self.incoming?.looper.disableLooping()
    }

    /// The main outline on screen at a coming display time: the replayed layout's (or the loop's morph).
    func displayedProfile(atDisplay displayTime: CFTimeInterval) -> DualRoundVideoShapeProfile {
        if let outlines = self.loopOutlines, let start = self.loopMorphStart {
            return outlines.end.mixed(with: outlines.start, Float(Self.loopSpring(displayTime - start)))
        }
        // (The time the picture's layout is drawn for: the ring around it follows the same outline.)
        return self.replay.layout(at: Self.layoutTime(clock: self.loopedTime(atDisplay: displayTime), frameTime: self.source.latest?.time)).shape
    }

    private static let loopMorphDuration = 0.55
    /// How far the frame drawn may be from the clock before it counts as another time's (a seek or a stall, not the
    /// frame or two a playing output's newest frame trails by).
    private static let staleFrame = 0.1

    /// The time whose layout is drawn with a frame: the clock's, unless the frame is another time's — a seek's start
    /// (the output's clock is at the target a display frame or more before its frame: seen on Simulator A as a scrub began)
    /// or a stall — when the layout waits with the picture, so the old picture is never cut to the new time's shapes.
    static func layoutTime(clock: Double, frameTime: Double?) -> Double {
        guard let frameTime, abs(frameTime - clock) > Self.staleFrame else {
            return clock
        }
        return frameTime
    }

    /// A short spring with a hint of bounce, 0 → 1 (as the shapes morph while recording).
    private static func loopSpring(_ t: Double) -> Double {
        guard t > 0.0 else {
            return 0.0
        }
        let omega = 2.0 * Double.pi / 0.42
        let zeta = 0.78
        let damped = omega * (1.0 - zeta * zeta).squareRoot()
        return 1.0 - exp(-zeta * omega * t) * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// One display frame (`displayTime`: the host time it will be shown at): the newest frame of the item, the layout
    /// for the time, drawn when either changed.
    func tick(displayTime: CFTimeInterval) {
        // Never for a time before the last drawn: the driver would take its clock stepping back for a seek, and a
        // flip's outgoing face would lose its held frame. The link ticks a few ms ahead of now, a size change or the
        // snapshot at now; and after the main thread was held past a refresh, the link's next target time can be
        // earlier than such a tick's now.
        let displayTime = max(displayTime, self.lastDisplayTime)
        self.lastDisplayTime = displayTime
        // A new range's player takes over once its first frame is there (until then the old one plays on).
        if let incoming = self.incoming, incoming.source.update(hostTime: displayTime) {
            self.takeOver()
        }
        self.source.update(hostTime: displayTime)
        self.followLoopMorph(displayTime: displayTime)

        let frameTime = self.source.latest?.time
        let clock = self.loopedTime(atDisplay: displayTime)
        self.lastDriverClock = clock
        var layout = self.replay.layout(at: Self.layoutTime(clock: clock, frameTime: frameTime))
        if self.loopOutlines != nil, self.loopMorphStart != nil {
            layout.shape = self.displayedProfile(atDisplay: displayTime)
        }
        if self.drawn == nil || self.drawn?.layout != layout || self.drawn?.frameTime != frameTime || self.drawn?.sidesKnown != self.sidesKnown {
            self.drawn = (layout, frameTime, self.sidesKnown)
            // The driver takes the clock, not the time drawn: a late frame's own time stepping back from the refresh
            // before would read to it as a seek, and a flip's outgoing face would lose its held frame.
            self.driver.render(at: clock, source: self.source, layout: layout)
            self.shownFrameTime = self.sidesKnown ? frameTime : nil
        }

        // The held last frame is drawn: the screen can take it over (once this frame is committed). Checked every
        // display frame, not only when one draws: the output may hand over the seek's frame before the seek reports
        // that it landed (seen on Simulator A), and nothing is drawn after that.
        if let held = self.heldSeekTime, let shown = self.shownFrameTime, shown >= held - 1.5 / 30.0, !self.didReportHold, !self.isReportingHold {
            self.isReportingHold = true
            DispatchQueue.main.async { [weak self] in
                self?.reportHold(failed: false)
            }
        }
    }

    /// The hold's report is on its way (the display frame it was drawn in commits first).
    private var isReportingHold = false

    /// The display time the last tick drew for (the display link's runs a few ms ahead of `CACurrentMediaTime()`).
    private(set) var lastDisplayTime: CFTimeInterval = 0.0

    /// The clock the last tick handed to the driver (recorded before the "changed" check: a tick that draws nothing
    /// still had one), for tests.
    private(set) var lastDriverClock: Double?

    /// Starts and ends the loop's morph as playback comes round (only when the message's outlines differ there).
    private func followLoopMorph(displayTime: CFTimeInterval) {
        guard self.loopOutlines != nil else {
            return
        }
        let time = self.time(atDisplay: displayTime)
        // Coming round while it plays on: the frame at this vsync is the first again (about to wrap, or it just
        // did). Not a scrub's jumps; the jump back from the held last frame is `play()`'s own.
        let length = self.loopRange?.upperBound ?? self.duration
        let isPlayingOn = self.player.rate > 0.0 && self.seekTarget == nil && !self.isSeeking && self.restartSeek == nil
        let wrapping = length > 0.0 && isPlayingOn && ((self.lastPredictedTime < length - 0.035 && time >= length - 0.035) || (self.lastPredictedTime > length - 0.5 && time < self.lastPredictedTime - 0.5))
        if wrapping, self.loopMorphStart.map({ displayTime - $0 > Self.loopMorphDuration }) ?? true {
            self.loopMorphStart = displayTime
        }
        self.lastPredictedTime = time
        if let start = self.loopMorphStart, displayTime - start > Self.loopMorphDuration {
            self.loopMorphStart = nil
        }
    }

    /// Seconds into the file at a coming display time (host time): the time of the frame drawn for it. The picture
    /// and everything drawn around it (the progress bar, the ring, the flight's shadow) are layers set for the same
    /// display time, so they reach the screen together; all of them take their time from here.
    func time(atDisplay displayTime: CFTimeInterval) -> Double {
        if let time = self.source.itemTime(atHostTime: displayTime) {
            return time
        }
        let now = self.player.currentTime().seconds
        guard now.isFinite else {
            return 0.0
        }
        return now + (displayTime - CACurrentMediaTime()) * Double(self.player.rate)
    }

    /// `time(atDisplay:)` within what is looped: looking ahead past the end is the start again (or past a trim's end,
    /// its start), so the layout drawn for a coming frame is that of the frame that will be there.
    func loopedTime(atDisplay displayTime: CFTimeInterval) -> Double {
        let time = self.time(atDisplay: displayTime)
        // Only while it plays on: paused, a frame past the end is its own time's (a handle dragged out past the end of
        // the part looped so far shows the frames there, before the new part takes over).
        guard self.player.rate > 0.0, self.seekTarget == nil, !self.isSeeking else {
            return time
        }
        let range = self.loopRange ?? 0.0 ... self.duration
        let length = range.upperBound - range.lowerBound
        guard length > 0.0, time > range.upperBound else {
            return time
        }
        return range.lowerBound + (time - range.upperBound).truncatingRemainder(dividingBy: length)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // (At once, as the picture always followed the view's size.)
        UIView.performWithoutAnimation {
            self.playbackView.frame = self.bounds
        }
        if self.sidesKnown {
            self.driver.prepareFlips()
        }
        self.drawn = nil
        self.tick(displayTime: CACurrentMediaTime())
    }
}

/// The frames of one player's items: each item (the looper's copies of it included) gets a video output of its own
/// (BGRA, IOSurface-backed) before it plays, and the newest frame for each display time is taken from the current
/// item's output and kept — also while paused (the held last frame, a scrub's frame).
@available(iOS 17.0, *)
private final class PlayerFrameSource: DualRoundVideoFrameSource {
    let player: AVQueuePlayer
    /// The newest frame taken.
    private(set) var latest: DualRoundVideoPlaybackFrame?

    private static let pixelBufferAttributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
    ]

    init(player: AVQueuePlayer) {
        self.player = player
    }

    /// The item's video output, added when it has none (an item the looper queues again keeps its own).
    private func output(of item: AVPlayerItem) -> AVPlayerItemVideoOutput {
        for output in item.outputs {
            if let output = output as? AVPlayerItemVideoOutput {
                return output
            }
        }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: Self.pixelBufferAttributes)
        item.add(output)
        return output
    }

    /// Every queued item has its output, so a loop's next copy delivers frames from its first one.
    func attachOutputs() {
        for item in self.player.items() {
            let _ = self.output(of: item)
        }
    }

    /// The current item's time at a display time (host time); nil without an item or a time yet.
    func itemTime(atHostTime hostTime: CFTimeInterval) -> Double? {
        guard let item = self.player.currentItem else {
            return nil
        }
        let time = self.output(of: item).itemTime(forHostTime: hostTime)
        guard time.isNumeric else {
            return nil
        }
        return time.seconds
    }

    /// Takes the current item's frame for a display time when it has a new one; whether it did.
    @discardableResult
    func update(hostTime: CFTimeInterval) -> Bool {
        self.attachOutputs()
        guard let item = self.player.currentItem else {
            return false
        }
        let output = self.output(of: item)
        let itemTime = output.itemTime(forHostTime: hostTime)
        guard itemTime.isNumeric, output.hasNewPixelBuffer(forItemTime: itemTime) else {
            return false
        }
        var displayTime = CMTime.invalid
        guard let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &displayTime) else {
            return false
        }
        self.latest = DualRoundVideoPlaybackFrame(pixelBuffer: pixelBuffer, time: displayTime.isNumeric ? displayTime.seconds : itemTime.seconds)
        return true
    }

    /// The newest frame taken: the output already gives the frame for each display time.
    func frame(atOrBefore time: Double) -> DualRoundVideoPlaybackFrame? {
        return self.latest
    }
}

@available(iOS 17.0, *)
private final class PlayerTickTarget {
    weak var view: RoundVideoPlayerView?

    init(_ view: RoundVideoPlayerView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        if let view = self.view {
            view.tick(displayTime: link.targetTimestamp)
        } else {
            link.invalidate()
        }
    }
}

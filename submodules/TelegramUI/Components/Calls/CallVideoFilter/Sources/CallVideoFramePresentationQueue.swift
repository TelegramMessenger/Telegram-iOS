import Foundation

/// When a screen share's frames go on screen. They reach the layer bunched (two hops to the main queue in
/// `AdaptedCallVideoSource`), and a frame set over one that was never on screen replaced it there: the simulator drew
/// 264–295 of about 300 frames per 5 s that the engine's sink had received without a gap. Two draws in one display
/// refresh are the same thing: the second replaces the first before the screen shows it.
///
/// The rule: a frame shows at once when the one shown before it is on screen, that is drawn and then a display refresh
/// passed (or, when no refresh comes, `refreshInterval` since the draw); otherwise it waits until then. Up to
/// `maxWaitingFrames` frames wait and go on screen in order, one per refresh; one more drops the oldest waiting frame
/// (counted as replaced). Two, because a 60 fps share on a 60 Hz display puts two frames between two refreshes
/// wherever the stream's phase crosses the display's (about 1.5 times a second for a 58.5 fps stream), and with one
/// waiting the second replaced the first: 1–9 frames per 5 s on the simulator. The stream is no faster than the
/// display, so the extra frame drains at the next refresh that has no new frame. The oldest waiting frame goes on
/// screen after `maxRefreshesWaited` refreshes, or as long in time, even if the shown one is never drawn (a hidden
/// layer). The same frame set again (`isSameFrame`) never waits. Times are seconds on one clock (`CACurrentMediaTime`).
/// Main thread only; the layer drives it (`PrivateCallVideoLayer`), the refreshes from a display link, which stops
/// while the app is not active: then arrivals alone move the frames on, at most two frames behind.
public struct CallVideoFramePresentationQueue<Frame> {
    public static var maxRefreshesWaited: Int {
        return 3
    }
    public static var maxWaitingFrames: Int {
        return 2
    }
    /// The refresh the layer's display link ticks at.
    public static var refreshInterval: Double {
        return 1.0 / 60.0
    }
    private static var longestWait: Double {
        return CallVideoFramePresentationQueue.refreshInterval * Double(CallVideoFramePresentationQueue.maxRefreshesWaited)
    }

    private enum ShownState {
        /// Set on the layer, not drawn yet.
        case undrawn
        /// Drawn, not on screen yet.
        case drawn
        /// On screen, or nothing shown.
        case onScreen
    }

    private let isSameFrame: (Frame, Frame) -> Bool
    private var shown: Frame?
    private var shownState: ShownState = .onScreen
    private var drawnAt: Double = 0.0
    /// Oldest first.
    private var waiting: [Frame] = []
    /// Since when the oldest waiting frame has waited; a newer one dropping it keeps the time (the screen has been
    /// held since then).
    private var waitingSince: Double = 0.0
    private var refreshesWaited = 0

    /// Frames that waited and then went on screen.
    public private(set) var waitedCount = 0
    /// Waiting frames dropped for a newer one (never shown).
    public private(set) var replacedCount = 0

    public init(isSameFrame: @escaping (Frame, Frame) -> Bool) {
        self.isSameFrame = isSameFrame
    }

    /// A frame arrives: the frame to show now, or nil when it waits.
    public mutating func frameArrived(_ frame: Frame, at now: Double) -> Frame? {
        self.advance(to: now)
        if let shown = self.shown, self.isSameFrame(shown, frame) {
            self.shown = frame
            return frame
        }
        if let newest = self.waiting.last, self.isSameFrame(newest, frame) {
            self.waiting[self.waiting.count - 1] = frame
            if self.waitingIsDue(at: now) {
                return self.releaseOldest(at: now)
            }
            return nil
        }
        if !self.waiting.isEmpty {
            if self.waitingIsDue(at: now) {
                let released = self.releaseOldest(at: now)
                self.enqueue(frame, at: now)
                return released
            }
            self.enqueue(frame, at: now)
            return nil
        }
        if self.shownState == .onScreen {
            self.show(frame)
            return frame
        }
        self.enqueue(frame, at: now)
        return nil
    }

    /// The shown frame was drawn.
    public mutating func shownFrameDrawn(at now: Double) {
        if self.shownState == .undrawn {
            self.shownState = .drawn
            self.drawnAt = now
        }
    }

    /// A display refresh: the waiting frame when it may go on screen now.
    public mutating func displayRefreshed(at now: Double) -> Frame? {
        // A refresh after the draw: the drawn frame is on screen, however little time passed.
        if self.shownState == .drawn {
            self.shownState = .onScreen
        }
        if self.waiting.isEmpty {
            return nil
        }
        if self.shownState != .onScreen {
            self.refreshesWaited += 1
            if self.refreshesWaited < CallVideoFramePresentationQueue.maxRefreshesWaited && !self.waitingIsDue(at: now) {
                return nil
            }
        }
        return self.releaseOldest(at: now)
    }

    /// No frame is shown any more (no video, or not a screen share): the waiting ones are dropped.
    public mutating func reset() {
        self.shown = nil
        self.shownState = .onScreen
        self.waiting = []
        self.refreshesWaited = 0
    }

    /// The counts since the last call, for the layer's log line.
    public mutating func takeCounts() -> (waited: Int, replaced: Int) {
        let counts = (waited: self.waitedCount, replaced: self.replacedCount)
        self.waitedCount = 0
        self.replacedCount = 0
        return counts
    }

    private mutating func advance(to now: Double) {
        if self.shownState == .drawn && now - self.drawnAt >= CallVideoFramePresentationQueue.refreshInterval {
            self.shownState = .onScreen
        }
    }

    private func waitingIsDue(at now: Double) -> Bool {
        return self.shownState == .onScreen || now - self.waitingSince >= CallVideoFramePresentationQueue.longestWait
    }

    /// Behind the waiting frames; with no room, the oldest waiting frame is dropped.
    private mutating func enqueue(_ frame: Frame, at now: Double) {
        if self.waiting.isEmpty {
            self.waitingSince = now
            self.refreshesWaited = 0
        } else if self.waiting.count >= CallVideoFramePresentationQueue.maxWaitingFrames {
            self.waiting.removeFirst()
            self.replacedCount += 1
        }
        self.waiting.append(frame)
    }

    /// The oldest waiting frame goes on screen; the next one waits for it from now.
    private mutating func releaseOldest(at now: Double) -> Frame {
        let frame = self.waiting.removeFirst()
        self.waitedCount += 1
        self.show(frame)
        self.waitingSince = now
        return frame
    }

    private mutating func show(_ frame: Frame) {
        self.shown = frame
        self.shownState = .undrawn
        self.refreshesWaited = 0
    }
}

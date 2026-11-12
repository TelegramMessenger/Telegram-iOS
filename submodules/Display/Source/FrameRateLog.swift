import Foundation
import UIKit

// Frame-rate diagnostics for the app's log (#241: the chat list stutters while scrolling on iPhone Duo, and stops
// stuttering while the screen is recorded). Logging only: nothing here changes a rate or a display link. Lines go to
// Logger under "FrameRate", written only while logging is enabled (Settings ▸ Debug ▸ Log to file).
//
// The app turns its 120 Hz requests on only where the screen the main window is on reports more than 61 fps
// (`FrameRateGate`); they read `UIScreen.main` before, the cover screen of an unfolded iPhone Duo. The log names both
// screens and which one the gate used.

private var frameRateLogger: ((() -> String) -> Void)?

public func setFrameRateLogger(_ f: @escaping (() -> String) -> Void) {
    frameRateLogger = f
}

func frameRateLog(_ what: @escaping @autoclosure () -> String) {
    frameRateLogger?(what)
}

/// One scroll's frame intervals: how many were one, two, three or four and more nominal frames long, and how many were
/// shorter than one, with the median and the longest. Taken from a display link's timestamps, an interval shorter than
/// one frame is a panel running faster than its screen reports, and a longer one a frame the link missed; taken from
/// callbacks' own times (a drag's touches), it is also a callback that ran late and the next one catching up. With a
/// display link, `frameDuration` is the frame it was granted (`targetTimestamp - timestamp`): the rate it actually ran at.
/// The link's first frame or two may still run at the rate before its request took effect. `addScrollUpdate` counts the
/// scroll's own offset updates in the same span: about as many as the intervals (a few fewer, as the scroll stops moving
/// visibly before it ends) when the scroll ran at the link's rate, about half or double when it did not.
struct ScrollFrameIntervals: CustomStringConvertible {
    private static let maxStoredIntervals = 4096

    let nominalFrameDuration: Double
    private(set) var count: Int = 0
    private(set) var shorterThanOneFrame: Int = 0
    /// Intervals of 1, 2, 3 and 4 or more nominal frames.
    private(set) var frames: [Int] = [0, 0, 0, 0]
    private var intervals: [Double] = []
    private var maxInterval: Double = 0.0
    private var grantedFrameDurations: (min: Double, max: Double)?
    private var scrollUpdates: Int?
    private var callbackLateness: (max: Double, slow: Int)?
    private var callbackLatenessValues: [Double] = []
    private var work: (max: Double, slow: Int)?
    private var apply: (max: Double, slow: Int)?
    private static let slowWork = 0.004
    private var lastTimestamp: Double?

    init(nominalFrameDuration: Double) {
        self.nominalFrameDuration = nominalFrameDuration
    }

    mutating func add(timestamp: Double, frameDuration: Double? = nil) {
        if let frameDuration {
            if let current = self.grantedFrameDurations {
                self.grantedFrameDurations = (min(current.min, frameDuration), max(current.max, frameDuration))
            } else {
                self.grantedFrameDurations = (frameDuration, frameDuration)
            }
        }
        defer {
            self.lastTimestamp = timestamp
        }
        guard let lastTimestamp = self.lastTimestamp else {
            return
        }
        let interval = timestamp - lastTimestamp
        self.count += 1
        self.maxInterval = max(self.maxInterval, interval)
        if self.intervals.count < ScrollFrameIntervals.maxStoredIntervals {
            self.intervals.append(interval)
        }
        let ratio = interval / self.nominalFrameDuration
        if ratio < 0.75 {
            self.shorterThanOneFrame += 1
        } else {
            self.frames[min(max(Int(ratio.rounded()), 1), 4) - 1] += 1
        }
    }

    mutating func addScrollUpdate() {
        self.scrollUpdates = (self.scrollUpdates ?? 0) + 1
    }

    /// How far past its frame's target time (`targetTimestamp`) a display link's callback ran, negative while early: a
    /// callback past it misses its frame, the main thread having been busy with something else.
    mutating func addCallbackLateness(_ value: Double) {
        self.callbackLateness = ScrollFrameIntervals.adding(value, threshold: 0.0, to: self.callbackLateness)
        if self.callbackLatenessValues.count < ScrollFrameIntervals.maxStoredIntervals {
            self.callbackLatenessValues.append(value)
        }
    }

    /// How long a scroll update's synchronous work took (`ListView.scrollViewDidScroll`). Rows that come into view are
    /// laid out off the main thread and applied later (`addApply`).
    mutating func addWork(_ value: Double) {
        self.work = ScrollFrameIntervals.adding(value, threshold: ScrollFrameIntervals.slowWork, to: self.work)
    }

    /// How long one main-thread apply of a list transaction took (`ListView.replayOperations`): rows inserted, laid out
    /// and removed as the scroll moves them in and out, and any data update applied during the scroll.
    mutating func addApply(_ value: Double) {
        self.apply = ScrollFrameIntervals.adding(value, threshold: ScrollFrameIntervals.slowWork, to: self.apply)
    }

    private static func adding(_ value: Double, threshold: Double, to current: (max: Double, slow: Int)?) -> (max: Double, slow: Int) {
        return (max(current?.max ?? -Double.infinity, value), (current?.slow ?? 0) + (value > threshold ? 1 : 0))
    }

    private static func durationsDescription(_ name: String, threshold: Double, _ value: (max: Double, slow: Int)?, values: [Double] = []) -> String {
        guard let value else {
            return ""
        }
        let median = values.isEmpty ? "" : " median=\(ScrollFrameIntervals.milliseconds(values.sorted()[values.count / 2]))"
        return " \(name)\(median) max=\(ScrollFrameIntervals.milliseconds(value.max)) >\(Int(threshold * 1000.0))ms=\(value.slow)"
    }

    var description: String {
        let nominal = "nominal=\(ScrollFrameIntervals.milliseconds(self.nominalFrameDuration))"
        let updates = (self.scrollUpdates.flatMap { " scroll updates=\($0)" } ?? "") + ScrollFrameIntervals.durationsDescription("late", threshold: 0.0, self.callbackLateness, values: self.callbackLatenessValues) + ScrollFrameIntervals.durationsDescription("didScroll work", threshold: ScrollFrameIntervals.slowWork, self.work) + ScrollFrameIntervals.durationsDescription("apply", threshold: ScrollFrameIntervals.slowWork, self.apply)
        if self.count == 0 {
            return "intervals=0 \(nominal)\(updates)"
        }
        let sorted = self.intervals.sorted()
        let median = ScrollFrameIntervals.milliseconds(sorted[sorted.count / 2])
        let maximum = ScrollFrameIntervals.milliseconds(self.maxInterval)
        var result = "intervals=\(self.count) \(nominal) <1x=\(self.shorterThanOneFrame) 1x=\(self.frames[0]) 2x=\(self.frames[1]) 3x=\(self.frames[2]) 4x+=\(self.frames[3]) median=\(median) max=\(maximum)"
        if let grantedFrameDurations = self.grantedFrameDurations {
            result += " granted=\(String(format: "%.1f", grantedFrameDurations.min * 1000.0))-\(ScrollFrameIntervals.milliseconds(grantedFrameDurations.max))"
        }
        return result + updates
    }

    private static func milliseconds(_ value: Double) -> String {
        return String(format: "%.1fms", value * 1000.0)
    }
}

private func screenDescription(_ screen: UIScreen) -> String {
    return "\(Int(screen.bounds.width))x\(Int(screen.bounds.height)) max \(screen.maximumFramesPerSecond) fps"
}

/// The main screen and the window's screen, as the frame-rate gates see them.
func frameRateScreensDescription(window: UIWindow?) -> String {
    let mainScreen = UIScreen.main
    var result = "UIScreen.main \(screenDescription(mainScreen))"
    if let screen = window?.screen {
        if screen === mainScreen {
            result += ", window on UIScreen.main"
        } else {
            result += ", window on \(screenDescription(screen))"
        }
    } else {
        result += ", no window"
    }
    result += ", \(UIScreen.screens.count) screen(s)"
    return result
}

private var lastLoggedScreensDescription: String?

/// Logs the screens at launch and whenever they change for the window (a fold or unfold, a screen connecting). A change
/// while logging is off is not logged again once it is on; each scroll's line names the screens too.
func frameRateLogScreensIfChanged(window: UIWindow) {
    guard frameRateLogger != nil else {
        return
    }
    let description = frameRateScreensDescription(window: window)
    if description != lastLoggedScreensDescription {
        lastLoggedScreensDescription = description
        frameRateLog("screens: \(description)")
    }
}

/// The frame-rate ranges asked for while a chat-list scroll is logged, by source and range.
struct FrameRateRequestTally: CustomStringConvertible {
    private var counts: [String: Int] = [:]

    mutating func note(source: String, minimum: Float, maximum: Float, preferred: Float?) {
        let key = "\(source) \(Int(minimum))-\(Int(maximum))/\(Int(preferred ?? 0.0))"
        self.counts[key, default: 0] += 1
    }

    var description: String {
        if self.counts.isEmpty {
            return "none"
        }
        return self.counts.keys.sorted().map { "\($0) x\(self.counts[$0]!)" }.joined(separator: ", ")
    }
}

/// Timers that drive content at a fixed rate instead of a display link (the animated emoji renderer's), while running.
struct FrameRateTimers: CustomStringConvertible {
    private var counts: [String: Int] = [:]

    mutating func update(name: String, isRunning: Bool) {
        let count = (self.counts[name] ?? 0) + (isRunning ? 1 : -1)
        self.counts[name] = count > 0 ? count : nil
    }

    var description: String {
        if self.counts.isEmpty {
            return "none"
        }
        return self.counts.keys.sorted().map { "\($0) x\(self.counts[$0]!)" }.joined(separator: ", ")
    }
}

// Main thread only, as the animations and timers that report here are.
var frameRateScrollRangeRequests: FrameRateRequestTally?
private(set) var frameRateRunningTimers = FrameRateTimers()

/// Notes a frame-rate range an animation or link asks for, while a chat-list scroll is being logged.
public func frameRateLogRangeRequest(source: String, minimum: Float, maximum: Float, preferred: Float?) {
    if Thread.isMainThread && frameRateScrollRangeRequests != nil {
        frameRateScrollRangeRequests?.note(source: source, minimum: minimum, maximum: maximum, preferred: preferred)
    }
}

/// Notes a fixed-rate timer starting or stopping, for each logged scroll to name the ones running.
public func frameRateLogTimer(name: String, isRunning: Bool) {
    guard Thread.isMainThread else {
        return
    }
    frameRateRunningTimers.update(name: name, isRunning: isRunning)
}

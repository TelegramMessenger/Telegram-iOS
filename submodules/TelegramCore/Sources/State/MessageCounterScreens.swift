import Foundation
import Postbox
import SwiftSignalKit

/// Which screen contexts' counter keys are on screen (unread counters, "on screen"; `docs/state-sync.md`), between the
/// UI (`AccountViewTracker.updateVisibleMessageCounters`, `updateMessageCounterContextShown`) and the confirmations
/// (`routeVisibleMessageCounters`), on both paths:
/// - a context's keys are on screen while the context is shown (its view in a window; a context starts shown) and the
///   app is in the foreground (ignored until the app first reports it: an extension never does);
/// - a context leaving is routed only once it has stayed away for `hideDelay`, so a screen that leaves the window and
///   comes straight back (a cancelled back swipe, a reparent) asks nothing; keys the screen itself empties go at once;
/// - when a getDifference cycle ends (a break: launch, a gap, a session reset, where pushes without a pts may have been
///   lost), the contexts on screen since before it began (by more than `recentlyAsked`, so a foreground just before the
///   cycle is not asked twice) are hidden and shown again, which asks their keys again on both paths (a key coming back
///   on screen is asked).
final class MessageCounterScreens {
    private struct Context {
        var keys: Set<MessageCounterKey> = []
        var isShown = true
        /// What the confirmations were last told.
        var routed: Set<MessageCounterKey> = []
        /// When `routed` last went from empty to keys (the keys were asked then).
        var shownAt: Double = 0.0
        var hideTimer: SwiftSignalKit.Timer?
    }

    private let queue: Queue
    private let hideDelay: Double
    private let recentlyAsked: Double
    private let route: (Int, Set<MessageCounterKey>) -> Void

    private var contexts: [Int: Context] = [:]
    private var inForeground = true
    private var reportedForeground = false
    private var isUpdating = false
    private var cycleStartedAt: Double = 0.0

    init(queue: Queue, hideDelay: Double, recentlyAsked: Double, route: @escaping (Int, Set<MessageCounterKey>) -> Void) {
        self.queue = queue
        self.hideDelay = hideDelay
        self.recentlyAsked = recentlyAsked
        self.route = route
    }

    deinit {
        for (_, context) in self.contexts {
            context.hideTimer?.invalidate()
        }
    }

    /// The keys a screen context shows now (empty: none).
    func update(context: Int, keys: Set<MessageCounterKey>) {
        self.queue.async {
            var value = self.contexts[context] ?? Context()
            value.keys = keys
            self.contexts[context] = value
            self.apply(context)
        }
    }

    /// Whether a screen context is shown now (its view in a window).
    func setShown(context: Int, isShown: Bool) {
        self.queue.async {
            var value = self.contexts[context] ?? Context()
            value.isShown = isShown
            self.contexts[context] = value
            self.apply(context)
        }
    }

    /// The screen context is gone (its screen deallocated): its keys leave at once and it is forgotten.
    func end(context: Int) {
        self.queue.async {
            guard let value = self.contexts.removeValue(forKey: context) else {
                return
            }
            value.hideTimer?.invalidate()
            if !value.routed.isEmpty {
                self.route(context, [])
            }
        }
    }

    /// Whether the app is in the foreground.
    func setInForeground(_ inForeground: Bool) {
        self.queue.async {
            if inForeground {
                self.reportedForeground = true
            }
            if !self.reportedForeground || self.inForeground == inForeground {
                return
            }
            self.inForeground = inForeground
            for context in self.contexts.keys.sorted() {
                self.apply(context)
            }
        }
    }

    /// Whether a getDifference cycle runs (`AccountStateManager.isUpdating`).
    func setUpdating(_ isUpdating: Bool) {
        self.queue.async {
            if isUpdating == self.isUpdating {
                return
            }
            self.isUpdating = isUpdating
            if isUpdating {
                self.cycleStartedAt = CFAbsoluteTimeGetCurrent()
                return
            }
            let again = self.contexts.keys.sorted().filter { id in
                guard let value = self.contexts[id] else {
                    return false
                }
                return !value.routed.isEmpty && value.hideTimer == nil && value.shownAt < self.cycleStartedAt - self.recentlyAsked
            }
            for id in again {
                self.route(id, [])
            }
            let now = CFAbsoluteTimeGetCurrent()
            for id in again {
                if var value = self.contexts[id] {
                    value.shownAt = now
                    self.contexts[id] = value
                    self.route(id, value.routed)
                }
            }
        }
    }

    private func apply(_ id: Int) {
        assert(self.queue.isCurrent())
        guard var value = self.contexts[id] else {
            return
        }
        let target = value.isShown && self.inForeground ? value.keys : []
        if target == value.routed {
            value.hideTimer?.invalidate()
            value.hideTimer = nil
        } else if target.isEmpty && !value.keys.isEmpty {
            // Hidden with keys: routed once it has lasted.
            if value.hideTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: self.hideDelay, repeat: false, completion: { [weak self] in
                    self?.hideLasted(id)
                }, queue: self.queue)
                value.hideTimer = timer
                timer.start()
            }
        } else {
            value.hideTimer?.invalidate()
            value.hideTimer = nil
            if value.routed.isEmpty {
                value.shownAt = CFAbsoluteTimeGetCurrent()
            }
            value.routed = target
            self.route(id, target)
        }
        if value.keys.isEmpty && value.routed.isEmpty && value.isShown {
            self.contexts.removeValue(forKey: id)
        } else {
            self.contexts[id] = value
        }
    }

    private func hideLasted(_ id: Int) {
        assert(self.queue.isCurrent())
        guard var value = self.contexts[id] else {
            return
        }
        value.hideTimer = nil
        value.routed = []
        self.contexts[id] = value
        self.route(id, [])
    }
}

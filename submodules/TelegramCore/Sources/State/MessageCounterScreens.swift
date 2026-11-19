import Foundation
import Postbox
import SwiftSignalKit

/// Which screen contexts' counter keys are on screen (unread counters, "on screen"; `docs/state-sync.md`), between the
/// UI (`AccountViewTracker.updateVisibleMessageCounters`, `updateMessageCounterContextShown`) and the confirmations
/// (`routeVisibleMessageCounters`), on both paths:
/// - a context's keys are on screen while the context is shown (its screen reports it: a chat list's node in a window, a
///   chat between viewDidAppear and viewDidDisappear; a context starts hidden, so one that never appears asks nothing)
///   and the app is in the foreground (ignored until the app first reports it: an extension never does);
/// - a context coming on screen is routed only once it has stayed for `showDelay`, and one leaving once it has stayed
///   away for `hideDelay`, so a screen that comes back for less (a cancelled back swipe) or leaves and comes straight back
///   (a reparent) asks nothing; keys a shown screen changes (a scroll) or empties go at once. The ask only corrects a
///   count the screen already shows, so its delay is not seen;
/// - a show while offline is asked when the connection is back (the request waits for it), so it counts as asked then;
/// - when a getDifference cycle ends (a break: launch, a gap, a session reset, where pushes without a pts may have been
///   lost) and a context on screen was asked before it began (by more than `recentlyAsked`, so a foreground just before
///   the cycle is not asked twice), every context on screen is hidden and shown again, which asks every key on screen
///   again on both paths (a key coming back on screen is asked), in one batch.
final class MessageCounterScreens {
    private struct Context {
        var keys: Set<MessageCounterKey> = []
        var isShown = false
        /// What the confirmations were last told.
        var routed: Set<MessageCounterKey> = []
        /// When `routed` last went from empty to keys (the keys were asked then), or the connection came back since.
        var shownAt: Double = 0.0
        /// Routed while offline: asked when the connection is back.
        var askedOffline = false
        var hideTimer: SwiftSignalKit.Timer?
        var showTimer: SwiftSignalKit.Timer?
    }

    private let queue: Queue
    private let hideDelay: Double
    private let showDelay: Double
    private let recentlyAsked: Double
    private let route: (Int, Set<MessageCounterKey>) -> Void

    private var contexts: [Int: Context] = [:]
    private var inForeground = true
    private var reportedForeground = false
    private var isOnline = true
    private var isUpdating = false
    private var cycleStartedAt: Double = 0.0

    /// `hideDelay` is longer than `showDelay`: a screen that replaces another (a pushed chat over its chat list, both
    /// told at the transition's end) routes the keys they share before the other's leave, so they stay on screen and are
    /// not asked again.
    init(queue: Queue, hideDelay: Double, showDelay: Double, recentlyAsked: Double, route: @escaping (Int, Set<MessageCounterKey>) -> Void) {
        assert(hideDelay > showDelay, "a screen replacing another must route the keys they share before the other leaves")
        self.queue = queue
        self.hideDelay = hideDelay
        self.showDelay = showDelay
        self.recentlyAsked = recentlyAsked
        self.route = route
    }

    deinit {
        for (_, context) in self.contexts {
            context.hideTimer?.invalidate()
            context.showTimer?.invalidate()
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

    /// Whether a screen context is shown now (its view in a window, its controller appeared).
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
            value.showTimer?.invalidate()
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

    /// Whether the account's connection is up (`Network.connectionStatus` online or updating): a context routed while it
    /// was not is asked now.
    func setOnline(_ isOnline: Bool) {
        self.queue.async {
            if self.isOnline == isOnline {
                return
            }
            self.isOnline = isOnline
            if !isOnline {
                return
            }
            let now = CFAbsoluteTimeGetCurrent()
            for id in self.contexts.keys.sorted() {
                guard var value = self.contexts[id], value.askedOffline else {
                    continue
                }
                value.askedOffline = false
                if !value.routed.isEmpty {
                    value.shownAt = now
                }
                self.contexts[id] = value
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
            let onScreen = self.contexts.keys.sorted().filter { id in
                return !(self.contexts[id]?.routed.isEmpty ?? true)
            }
            let askedBefore = onScreen.contains { id in
                guard let value = self.contexts[id] else {
                    return false
                }
                return !value.askedOffline && value.shownAt < self.cycleStartedAt - self.recentlyAsked
            }
            if !askedBefore {
                return
            }
            for id in onScreen {
                self.route(id, [])
            }
            let now = CFAbsoluteTimeGetCurrent()
            for id in onScreen {
                if var value = self.contexts[id] {
                    value.shownAt = now
                    value.askedOffline = !self.isOnline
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
            value.showTimer?.invalidate()
            value.showTimer = nil
        } else if target.isEmpty {
            value.showTimer?.invalidate()
            value.showTimer = nil
            if !value.keys.isEmpty {
                // Hidden with keys: routed once it has lasted.
                if value.hideTimer == nil {
                    let timer = SwiftSignalKit.Timer(timeout: self.hideDelay, repeat: false, completion: { [weak self] in
                        self?.hideLasted(id)
                    }, queue: self.queue)
                    value.hideTimer = timer
                    timer.start()
                }
            } else {
                // The screen emptied its keys: at once.
                value.hideTimer?.invalidate()
                value.hideTimer = nil
                value.routed = []
                self.route(id, [])
            }
        } else if value.routed.isEmpty {
            // Coming on screen: routed once it has lasted.
            value.hideTimer?.invalidate()
            value.hideTimer = nil
            if value.showTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: self.showDelay, repeat: false, completion: { [weak self] in
                    self?.showLasted(id)
                }, queue: self.queue)
                value.showTimer = timer
                timer.start()
            }
        } else {
            // Keys a shown screen changes: at once.
            value.hideTimer?.invalidate()
            value.hideTimer = nil
            value.showTimer?.invalidate()
            value.showTimer = nil
            value.routed = target
            if !self.isOnline {
                value.askedOffline = true
            }
            self.route(id, target)
        }
        self.store(id, value)
    }

    private func showLasted(_ id: Int) {
        assert(self.queue.isCurrent())
        guard var value = self.contexts[id] else {
            return
        }
        value.showTimer = nil
        let target = value.isShown && self.inForeground ? value.keys : []
        if !target.isEmpty && target != value.routed {
            if value.routed.isEmpty {
                value.shownAt = CFAbsoluteTimeGetCurrent()
                value.askedOffline = !self.isOnline
            }
            value.routed = target
            self.route(id, target)
        }
        self.store(id, value)
    }

    private func hideLasted(_ id: Int) {
        assert(self.queue.isCurrent())
        guard var value = self.contexts[id] else {
            return
        }
        value.hideTimer = nil
        value.routed = []
        self.route(id, [])
        self.store(id, value)
    }

    /// A context is kept while its screen is shown or it holds anything: a shown screen's keys may come later.
    private func store(_ id: Int, _ value: Context) {
        if value.keys.isEmpty && value.routed.isEmpty && !value.isShown && value.hideTimer == nil && value.showTimer == nil {
            self.contexts.removeValue(forKey: id)
        } else {
            self.contexts[id] = value
        }
    }
}

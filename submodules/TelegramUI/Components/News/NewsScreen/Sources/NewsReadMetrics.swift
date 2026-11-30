import Foundation
import CoreGraphics
import SwiftSignalKit
import AccountContext
import TelegramCore
import NewsFeedSupport

/// One News list's read metrics (`messages.reportReadMetrics`), on the phases of `MessageReadMetricsTracker` as in a
/// channel. Its list feeds it the post rows on screen (`NewsFeedListView.readMetrics`); the screen says whether the
/// list is the one shown and whether News is on screen at all. The finished reads are sent a second after the first
/// one, per channel, and at once when the list closes (News left, or the other tab shown: reads.md §5). A read keeps the attribution its post had when the read began (a phase holds it), so a search's
/// results may change before their reads end. Released, it ends the reads under way and sends them.
final class NewsReadMetrics {
    private let engine: TelegramEngine
    private let recommendation: (EngineMessage.Id) -> EngineFeedRecommendation?
    private let tracker: MessageReadMetricsTracker
    private var trackerDisposable: Disposable?
    private var pending: [TelegramMessageReadMetric] = []
    private var sendTimer: SwiftSignalKit.Timer?

    /// The list's post rows and its viewport, now.
    var rows: (() -> (rows: [NewsReadMetricsRow], viewport: CGRect))?
    /// News is on screen, uncovered, with the app in the foreground; otherwise the reads under way end and are sent.
    private var isActive = false
    /// The list is the one News shows: its posts leave the viewport otherwise.
    private var isShown = false
    /// A row's post on its long press's card while the menu is open: the card is read instead of the rows.
    private var preview: NewsPreviewRead?

    /// `recommendation` gives a shown post's recommendation (nil for Added's).
    init(engine: TelegramEngine, surface: EngineFeedSurface, recommendation: @escaping (EngineMessage.Id) -> EngineFeedRecommendation?) {
        self.engine = engine
        self.recommendation = recommendation
        self.tracker = MessageReadMetricsTracker(surface: surface)
        self.tracker.setIsActive(false)
        self.trackerDisposable = (self.tracker.completedMetrics
        |> deliverOnMainQueue).start(next: { [weak self] metric in
            self?.add(metric)
        })
    }

    deinit {
        self.trackerDisposable?.dispose()
        self.sendTimer?.invalidate()
        // The list is gone: its reads end now.
        NewsReadMetrics.send(engine: self.engine, metrics: self.pending + self.tracker.endAllPhases())
    }

    func setState(isActive: Bool, isShown: Bool) {
        if self.isActive == isActive && self.isShown == isShown {
            return
        }
        let closes = self.isActive && self.isShown && !(isActive && isShown)
        self.isActive = isActive
        self.isShown = isShown
        if closes {
            self.sendTimer?.invalidate()
            self.sendTimer = nil
            let metrics = self.pending + self.tracker.endAllPhases()
            self.pending.removeAll()
            NewsReadMetrics.send(engine: self.engine, metrics: metrics)
        }
        self.update()
    }

    /// The rows moved or changed (a scroll, a layout pass, a mode switch).
    func update() {
        self.tracker.setIsActive(self.isActive)
        guard self.isActive else {
            return
        }
        var entries: [MessageReadMetricsTracker.VisibleMessageEntry] = []
        if self.isShown, let preview = self.preview {
            // The card shows the whole post: read as `whole`, its phase taking over from the row's (`card`, `cut`).
            entries = [newsPreviewReadMetricsEntry(preview, recommendation: self.recommendation(preview.messageId))]
        } else if self.isShown, let current = self.rows?() {
            entries = newsReadMetricsEntries(rows: current.rows, viewport: current.viewport, recommendation: self.recommendation)
        }
        self.tracker.updateVisibleMessages(entries)
    }

    /// The card a row's long press opened, as it is laid out and scrolled; nil once its menu has closed, and the rows are
    /// read again.
    func setPreview(_ read: NewsPreviewRead?) {
        if self.preview == read {
            return
        }
        self.preview = read
        self.update()
    }

    /// The user touched or scrolled the list: reads count as active for 15 s.
    func reportUserActivity() {
        self.tracker.reportUserActivity()
    }

    private func add(_ metric: TelegramMessageReadMetric) {
        self.pending.append(metric)
        if self.sendTimer == nil {
            let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.sendTimer = nil
                let metrics = self.pending
                self.pending.removeAll()
                NewsReadMetrics.send(engine: self.engine, metrics: metrics)
            }, queue: .mainQueue())
            self.sendTimer = timer
            timer.start()
        }
    }

    /// `messages.reportReadMetrics` takes one channel's posts per call.
    private static func send(engine: TelegramEngine, metrics: [TelegramMessageReadMetric]) {
        var byPeer: [EnginePeer.Id: [TelegramMessageReadMetric]] = [:]
        for metric in metrics {
            byPeer[metric.messageId.peerId, default: []].append(metric)
        }
        for (peerId, peerMetrics) in byPeer {
            let _ = engine.messages.reportPeerReadMetrics(peerId: peerId, metrics: peerMetrics).startStandalone()
        }
    }
}

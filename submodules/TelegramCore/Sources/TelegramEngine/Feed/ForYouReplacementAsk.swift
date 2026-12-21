import Foundation

/// For you's fresh feed asked for (`ForYouFeedContext.refreshReplacing`): the caller's completion, answered once, and the
/// start of its request. Asked while the feed's requests are held (News loaded, not shown), one start is kept with the
/// hold and the completion stored at once: a cancel before the requests go answers it `.kept`, and the kept start then
/// sends nothing. Before, the completion went with the kept start, so such a cancel answered nothing (the screen's
/// skeleton stayed) and the start still replaced the feed when the requests went (the review of 2026-12-17). Used on the
/// owning context's queue only.
final class ForYouReplacementAsk {
    typealias Completion = (ForYouFeedContext.ReplacementResult) -> Void

    private let hold: FeedRequestHold
    private var completion: Completion?
    /// A start is kept with the hold, not run yet.
    private var isParked = false

    init(hold: FeedRequestHold) {
        self.hold = hold
    }

    /// A caller waits for its answer.
    var isWaiting: Bool {
        return self.completion != nil
    }

    /// Takes the caller's completion; one still waiting learns `.kept` (one request serves both). Unheld, `start` runs at
    /// once (it starts the request, or takes the one already out). Held, the first ask keeps a start with the hold, which
    /// runs `start` when the requests go only if a caller still waits then; later asks share it.
    func ask(_ completion: @escaping Completion, start: @escaping () -> Void) {
        if let previous = self.completion {
            self.completion = nil
            previous(.kept)
        }
        self.completion = completion
        if !self.hold.isHeld {
            start()
            return
        }
        if self.isParked {
            return
        }
        self.isParked = true
        let _ = self.hold.keepIfHeld({ [weak self] in
            guard let self else {
                return
            }
            self.isParked = false
            if self.completion != nil {
                start()
            }
        })
    }

    /// The waiting caller's completion, taken for a cancel (the caller answers it), and whether its request was sent:
    /// false while it is only kept with the hold, which then sends nothing. Nil when nobody waits.
    func cancel() -> (completion: Completion, isSent: Bool)? {
        guard let completion = self.take() else {
            return nil
        }
        return (completion, !self.isParked)
    }

    /// The waiting caller's completion, taken: nobody else answers it.
    func take() -> Completion? {
        let completion = self.completion
        self.completion = nil
        return completion
    }

    /// Answers the waiting caller; false without one.
    @discardableResult
    func answer(_ result: ForYouFeedContext.ReplacementResult) -> Bool {
        guard let completion = self.take() else {
            return false
        }
        completion(result)
        return true
    }
}

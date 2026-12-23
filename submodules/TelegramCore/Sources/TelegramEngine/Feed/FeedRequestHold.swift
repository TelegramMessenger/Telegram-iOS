import Foundation

/// The server requests a feed context is asked for while held (News loaded before it is shown), kept to run when the
/// hold ends. Used on the owning context's queue only.
final class FeedRequestHold {
    private(set) var isHeld: Bool
    private var kept: [() -> Void] = []

    init(isHeld: Bool) {
        self.isHeld = isHeld
    }

    /// While held: keeps `request` and answers true, and the caller returns. Otherwise answers false.
    func keepIfHeld(_ request: @escaping () -> Void) -> Bool {
        if !self.isHeld {
            return false
        }
        self.kept.append(request)
        return true
    }

    /// Ends the hold, then runs the kept requests in the order they were asked for. Later calls do nothing. A request
    /// asked for while they run is not held: it runs at once.
    func release() {
        if !self.isHeld {
            return
        }
        self.isHeld = false
        let kept = self.kept
        self.kept = []
        for request in kept {
            request()
        }
    }
}

import Foundation
import UIKit

/// Animations a view adds once it is in its window, for those that begin at a time (`CAAnimation.newsBegin(after:on:)`,
/// a `beginTime` converted to the layer's time). The conversion walks the layer's superlayers, so it means something
/// only once the view is where it plays: a row's first update runs before CoreList adds the row to the list (it
/// measures it first, in the same pass), where it would take media time for the list's clock. A view already in a
/// window adds them at once.
final class NewsInWindowAnimations {
    private var pending: [(deadline: Double, add: () -> Void)] = []

    /// `add` now if `view` is in a window, otherwise when it moves into one before `deadline` (media time): the
    /// appear's own rule (a row made this soon after its appear time plays it; a later one is just there), applied to a
    /// row that joins its list late.
    func run(in view: UIView, until deadline: Double, _ add: @escaping () -> Void) {
        if view.window != nil {
            add()
            return
        }
        let now = CACurrentMediaTime()
        self.pending.removeAll(where: { $0.deadline <= now })
        self.pending.append((deadline, add))
    }

    /// From the view's `didMoveToWindow`.
    func viewDidMoveToWindow(_ view: UIView) {
        guard view.window != nil, !self.pending.isEmpty else {
            return
        }
        let now = CACurrentMediaTime()
        let pending = self.pending
        self.pending.removeAll()
        for entry in pending where now < entry.deadline {
            entry.add()
        }
    }
}

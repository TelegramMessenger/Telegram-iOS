import UIKit

/// The preview's circle (the player) lent to the chat's send menu, which shows the message in it as it plays, and given back
/// to the screen: among its views just above the frozen preview, where it stood or (`holding`) where it is on screen now.
final class DualVideoMessageCircleLoan {
    let circle: UIView
    private weak var home: UIView?
    private weak var below: UIView?
    private weak var borrower: UIView?

    init(circle: UIView, home: UIView, below: UIView) {
        self.circle = circle
        self.home = home
        self.below = below
    }

    /// With the borrower: it has not been given back, nor taken anywhere else meanwhile.
    var isOut: Bool {
        guard let borrower = self.borrower else {
            return false
        }
        return self.circle.superview === borrower
    }

    /// Into `borrower`, centred at `center` there (its size unchanged: the whole canvas, the shapes' room around the circle
    /// and all). Only once, and only from the screen.
    func lend(to borrower: UIView, at center: CGPoint) -> Bool {
        guard self.borrower == nil, let home = self.home, self.circle.superview === home else {
            return false
        }
        self.borrower = borrower
        borrower.addSubview(self.circle)
        self.circle.center = center
        return true
    }

    /// Back among the screen's views, just above the frozen preview: where it is on screen now (`holding`), or at
    /// `restingCenter` (the screen's coordinates). Nothing when it is not out.
    @discardableResult
    func giveBack(holding: Bool, restingCenter: CGPoint) -> Bool {
        guard self.isOut, let borrower = self.borrower, let home = self.home else {
            return false
        }
        let center = holding ? borrower.convert(self.circle.center, to: home) : restingCenter
        self.borrower = nil
        if let below = self.below, below.superview === home {
            home.insertSubview(self.circle, aboveSubview: below)
        } else {
            home.addSubview(self.circle)
        }
        self.circle.center = center
        return true
    }
}

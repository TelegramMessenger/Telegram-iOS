import Foundation
import CoreGraphics

/// When a card's colours are sampled again from the page's gradient (`resampleCardBackgrounds`): they depend on the
/// card's top on screen only above the gradient's edge (`ProfileGradient.edgeY`), so a card that stays below it keeps the
/// colours it has. A bake parks the colours of every card it records at its motion's destination, so a recorded card is
/// forgotten and sampled again by the next apply (a catch can leave it below the edge with in-band colours otherwise).
struct ProfileCardResampleCache {
    let edgeY: CGFloat
    private var minYs: [ObjectIdentifier: CGFloat] = [:]

    init(edgeY: CGFloat) {
        self.edgeY = edgeY
    }

    /// Whether the card whose top is at `minY` on screen is sampled now (`force`: always); remembered if so.
    mutating func needsResample(_ card: ObjectIdentifier, minY: CGFloat, force: Bool) -> Bool {
        if !force, let last = self.minYs[card], last == minY || (last >= self.edgeY && minY >= self.edgeY) {
            return false
        }
        self.minYs[card] = minY
        return true
    }

    /// The card's colours are no longer the ones last sampled (a bake recorded it, or it left the page).
    mutating func forget(_ card: ObjectIdentifier) {
        self.minYs[card] = nil
    }
}

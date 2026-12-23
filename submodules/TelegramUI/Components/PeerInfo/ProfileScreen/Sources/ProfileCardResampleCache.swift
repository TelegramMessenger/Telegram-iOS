import Foundation
import CoreGraphics
import CoreList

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

    /// A part of a card sampled with it (Settings' section stack), at its own top on screen.
    mutating func noteSampled(_ card: ObjectIdentifier, minY: CGFloat) {
        self.minYs[card] = minY
    }

    /// No card's colours are known to be what it would sample: the pass's inputs changed (a layout, an input outside
    /// one, the colours' function).
    mutating func forgetAll() {
        self.minYs.removeAll()
    }

    /// Whether a bake leaves the card out of its recording (the cost of a fling's header, 2026-11-21): its top, at
    /// `contentMinY` in the page, stays below the edge at every vertex (`scrollBound`, the motion's farthest scroll), and
    /// the card shows the colours it would sample there (last sampled below the edge). Its colours are then the same at
    /// every vertex and already its model's. A recording takes a card at every vertex or at none: the bound and the card's
    /// place hold over it, and a recorded card is forgotten at its first vertex.
    func skipsRecording(_ card: ObjectIdentifier, contentMinY: CGFloat, scrollBound: CGFloat?) -> Bool {
        guard let scrollBound, let last = self.minYs[card], last >= self.edgeY else {
            return false
        }
        return contentMinY - scrollBound >= self.edgeY
    }

    /// The farthest scroll of a bake's timeline (offset, then the photo's expansion), when the photo stays closed: the
    /// cards' scroll is the offset less the photo's shift, which is 0 then. Nil when the photo moves.
    static func recordingScrollBound(_ timeline: MotionTimeline) -> CGFloat? {
        var bound = -CGFloat.greatestFiniteMagnitude
        for vertex in timeline.vertices {
            guard vertex.channels.count > 1, vertex.channels[1] == 0.0 else {
                return nil
            }
            bound = max(bound, vertex.channels[0])
        }
        return bound
    }
}

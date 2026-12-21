import Foundation

/// What a widget's display link does on a tick. The link outlives the frame it ran by `idleTicks` ticks with no frame
/// requested and none in flight, then stops. Re-created for every frame instead, a widget's frames came at two rates: a
/// snapshot main applied within its tick kept the link, which ticks at its own rate (60 Hz on a ProMotion iPhone); one
/// applied later (a demoted widget's frames are not waited for) made a new link, whose first tick is the display's next
/// refresh (120 Hz there). Measured with widget-sandbox's stress kit on an iPhone Air.
struct MessageWidgetFrameClock {
    enum Tick: Equatable {
        /// Run the requested frame.
        case frame
        /// Nothing to run yet; the link stays.
        case idle
        /// No frame for `idleTicks` ticks: the link goes, and the next request makes a new one.
        case stop
    }

    static let idleTicks = 4

    private var idle = 0

    mutating func tick(frameRequested: Bool, frameInFlight: Bool) -> Tick {
        if frameInFlight {
            return .idle
        }
        if frameRequested {
            self.idle = 0
            return .frame
        }
        self.idle += 1
        return self.idle >= MessageWidgetFrameClock.idleTicks ? .stop : .idle
    }
}

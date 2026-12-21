import Foundation

/// A camera starting up: its first pictures are black or nearly (on an iPhone the first one is about a fifth as bright
/// as the ones a moment later), then get brighter as its exposure settles. Still starting while its pictures get much
/// brighter from one to the next, and while they are nearly black — until three in a row have stopped getting
/// brighter: then its exposure has done what it can, and the dark is the room's. Half a second at most.
struct DualCameraStartUp {
    /// The longest a camera is taken to be starting up, from its first frame.
    static let longest = 0.5
    /// A picture darker than this (0...255) is nearly black.
    static let dark = 12
    /// Frames in a row that no longer get brighter, after which a dark picture is the room's.
    static let settled = 3

    private var start: Double?
    private var previous: Int?
    private var steady = 0
    /// The brightness of every frame seen while starting up, for the debug log.
    private(set) var seen: [Int] = []

    /// Whether a frame at `time` with this brightness (0...255; nil if it can't be read) is the camera still starting
    /// up, so it is not shown or recorded.
    mutating func isStartingUp(brightness: Int?, at time: Double) -> Bool {
        let start = self.start ?? time
        self.start = start
        guard time - start < Self.longest, let brightness else {
            return false
        }
        if self.seen.count < 64 {
            self.seen.append(brightness)
        }
        let previous = self.previous
        self.previous = brightness
        guard let previous else {
            return true
        }
        if brightness > previous + previous / 6 + 6 {
            self.steady = 0
            return true
        }
        self.steady += 1
        return brightness < Self.dark && self.steady < Self.settled
    }

    /// How long the camera has been starting up at `time`.
    func elapsed(at time: Double) -> Double {
        return time - (self.start ?? time)
    }
}

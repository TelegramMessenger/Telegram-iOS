import Foundation

// One listener's link, as the Go SFU's `partLink` (and `DebugNetworkShaper`) model it: parts are whole responses. A
// response's bytes start one round trip after its request was sent, or when the link is done with the responses
// before it, and take the bandwidth in force when they start.
final class PartLink {
    let profile: LabProfile
    let startTime: Double
    private var freeAt = -Double.infinity

    init(profile: LabProfile, startTime: Double) {
        self.profile = profile
        self.startTime = startTime
    }

    // When the response's bytes start and finish arriving; moves the link on.
    func transfer(bytes: Int, sentAt: Double) -> (begin: Double, finish: Double) {
        let begin = max(sentAt + self.profile.roundTrip, self.freeAt)
        let finish = begin + 8.0 * Double(bytes) / self.profile.bitsPerSecond(at: begin - self.startTime)
        self.freeAt = finish
        return (begin, finish)
    }

    func finishTime(bytes: Int, sentAt: Double) -> Double {
        return self.transfer(bytes: bytes, sentAt: sentAt).finish
    }
}

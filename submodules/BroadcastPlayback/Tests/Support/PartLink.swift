import Foundation

// One listener's link, as the Go SFU's `partLink` (and `DebugNetworkShaper`) model it: parts are whole responses. A
// response's bytes start one round trip after its request was sent, or when the link is done with the responses before
// it, and take the bandwidth in force when they start.
//
// A profile's server wait (the lab's own; the Go SFU has none) is the server's time before it answers: the link is idle
// meanwhile, and the answers come back in the order the server sends them, as MTProto's do. A waiting response's bytes
// take the first stretch of the link free for them after its wait, not a place behind every response asked before it.
final class PartLink {
    let profile: LabProfile
    let startTime: Double
    private var freeAt = -Double.infinity
    private var requestCount = 0
    // With a server wait: the link's busy stretches still to come or recent, in time order.
    private var busy: [(begin: Double, finish: Double)] = []

    init(profile: LabProfile, startTime: Double) {
        self.profile = profile
        self.startTime = startTime
    }

    // When the response's bytes start and finish arriving; moves the link on.
    func transfer(bytes: Int, sentAt: Double) -> (begin: Double, finish: Double) {
        guard let serverWait = self.profile.serverWait else {
            let begin = max(sentAt + self.profile.roundTrip, self.freeAt)
            let finish = begin + self.duration(bytes: bytes, at: begin)
            self.freeAt = finish
            return (begin, finish)
        }
        let wait = serverWait(self.requestCount)
        self.requestCount += 1
        let ready = sentAt + self.profile.roundTrip + wait
        self.busy.removeAll(where: { $0.finish < sentAt - 10.0 })
        var begin = ready
        var finish = begin + self.duration(bytes: bytes, at: begin)
        var index = 0
        while index < self.busy.count {
            let stretch = self.busy[index]
            if stretch.finish <= begin {
                index += 1
                continue
            }
            if stretch.begin >= finish {
                break
            }
            begin = stretch.finish
            finish = begin + self.duration(bytes: bytes, at: begin)
            index += 1
        }
        self.busy.insert((begin, finish), at: index)
        return (begin, finish)
    }

    private func duration(bytes: Int, at time: Double) -> Double {
        return 8.0 * Double(bytes) / self.profile.bitsPerSecond(at: time - self.startTime)
    }

    func finishTime(bytes: Int, sentAt: Double) -> Double {
        return self.transfer(bytes: bytes, sentAt: sentAt).finish
    }
}

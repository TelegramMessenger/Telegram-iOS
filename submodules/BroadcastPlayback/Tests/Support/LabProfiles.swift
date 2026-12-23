import Foundation

// A network profile for the lab: the same names and numbers as the Go SFU's broadcast link (`profileNamed` in
// `tools/go_sfu/broadcast_server.go`) and `DebugNetworkShaper.Profile` in TelegramCore.
struct LabProfile {
    let name: String
    // Seconds since the link began → bits per second from then on.
    let steps: [(start: Double, bitsPerSecond: Double)]
    let roundTrip: Double
    // The server's answer time before a response's bytes, by request index (every answer: data, NotReady, errors);
    // nil: none beyond the round trip.
    var serverWait: ((Int) -> Double)? = nil

    // At `elapsed` seconds since the link began.
    func bitsPerSecond(at elapsed: Double) -> Double {
        var result = self.steps.first?.bitsPerSecond ?? 1.0
        for step in self.steps where step.start <= elapsed {
            result = step.bitsPerSecond
        }
        return max(1.0, result)
    }
}

enum LabProfiles {
    static let wifi = LabProfile(name: "wifi", steps: [(0.0, 50_000_000.0)], roundTrip: 0.02)
    static let lte = LabProfile(name: "lte", steps: [(0.0, 10_000_000.0)], roundTrip: 0.06)
    static let poorLte = LabProfile(name: "poor-lte", steps: [(0.0, 3_000_000.0)], roundTrip: 0.15)
    static let threeG = LabProfile(name: "3g", steps: [(0.0, 1_500_000.0)], roundTrip: 0.3)
    static let stepDown = LabProfile(name: "step-down", steps: [(0.0, 10_000_000.0), (30.0, 1_000_000.0), (60.0, 10_000_000.0)], roundTrip: 0.08)
    static let all: [LabProfile] = [wifi, lte, poorLte, threeG, stepDown]

    // Wi-Fi as a phone saw Telegram's servers (the owner's iPhone, 2026-11-23): plenty of bandwidth, and every answer
    // after a server wait of 0.3-1.2 s whatever the part's size. Not in `all`: the old engine's recorded baseline has no
    // such cells (`BroadcastLab.serverWaitCells`).
    static let wifiServerWait = LabProfile(name: "wifi-server-wait", steps: [(0.0, 50_000_000.0)], roundTrip: 0.02, serverWait: LabProfiles.deviceServerWait)

    // The device's per-request wait: lognormal, median 0.36 s, p90 0.72 s, clamped to 0.25-1.6 s, fitted so that the lab
    // gives what the device measured (its TTFB estimate from NotReady answers 0.31-0.45 s, a segment's charged busy time
    // median 0.76 s and p90 1.12 s: `BroadcastQualityLabTests`); a SplitMix64 draw per request, so every run is the same.
    static func deviceServerWait(_ index: Int) -> Double {
        func splitMix(_ value: UInt64) -> UInt64 {
            var z = value &+ 0x9E3779B97F4A7C15
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        let first = splitMix(UInt64(truncatingIfNeeded: index) &* 2 &+ 0x5EED)
        let second = splitMix(first)
        let u1 = max(Double(first >> 11) / Double(1 << 53), 1e-12)
        let u2 = Double(second >> 11) / Double(1 << 53)
        let normal = sqrt(-2.0 * log(u1)) * cos(2.0 * Double.pi * u2)
        let median = 0.36
        let sigma = log(0.72 / median) / 1.2816
        return min(1.6, max(0.25, median * exp(sigma * normal)))
    }
}

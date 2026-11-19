import Foundation

// A network profile for the lab: the same names and numbers as the Go SFU's broadcast link (`profileNamed` in
// `tools/go_sfu/broadcast_server.go`) and `DebugNetworkShaper.Profile` in TelegramCore.
struct LabProfile {
    let name: String
    // Seconds since the link began → bits per second from then on.
    let steps: [(start: Double, bitsPerSecond: Double)]
    let roundTrip: Double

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
}

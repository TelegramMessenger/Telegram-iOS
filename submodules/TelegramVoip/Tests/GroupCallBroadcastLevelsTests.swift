import Foundation
import XCTest
import BroadcastPlayback
import TelegramVoip

// Speaking levels during broadcast: the engine emits a levels array every 100 ms in any mode (its own level at least),
// and the call treats each array as a full snapshot. The session's levels therefore ride the engine's next emission, as
// the engine merged its broadcast levels into its own tick; emitted separately, they alternated with arrays without
// them (the final review's finding).
final class GroupCallBroadcastLevelsTests: XCTestCase {
    private func source(_ levels: [(OngoingGroupCallContext.AudioLevelKey, Float, Bool)], _ ssrc: UInt32) -> (Float, Bool)? {
        for (key, level, voice) in levels {
            if case let .source(value) = key, value == ssrc {
                return (level, voice)
            }
        }
        return nil
    }

    func testBroadcastLevelsRideTheEnginesNextEmission() {
        var levels = GroupCallBroadcastLevels()
        let engine: [(OngoingGroupCallContext.AudioLevelKey, Float, Bool)] = [(.local, 0.05, false)]
        levels.add([BroadcastAudioLevelSample(ssrc: 11, level: 0.4, voice: true)])
        // Two polls before one engine tick: the maximum, voice if either had it.
        levels.add([BroadcastAudioLevelSample(ssrc: 11, level: 0.6, voice: false), BroadcastAudioLevelSample(ssrc: 12, level: 0.2, voice: false)])

        let first = levels.merged(into: engine)
        XCTAssertEqual(first.count, 3)
        if case .local = first[0].0 {
        } else {
            XCTFail("the engine's own entries come first")
        }
        XCTAssertEqual(self.source(first, 11)?.0, 0.6)
        XCTAssertEqual(self.source(first, 11)?.1, true)
        XCTAssertEqual(self.source(first, 12)?.0, 0.2)

        // Taken once: the next tick carries only what arrived since.
        let second = levels.merged(into: engine)
        XCTAssertEqual(second.count, 1)
    }
}

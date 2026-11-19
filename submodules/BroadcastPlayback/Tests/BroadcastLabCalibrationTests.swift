import Foundation
import XCTest
@testable import BroadcastPlayback

// The old engine's scheduler in the lab (`LegacyEngineModel`), checked against what the testbench recorded of the real
// engine (`BroadcastEngineBaseline`). The lab compares the controller with this model, so the model has to be right
// first. `testCalibrationTable` prints both (run with --test_output=all).
final class BroadcastLabCalibrationTests: XCTestCase {
    private func makeLegacy(scenario: LabScenario, profile: LabProfile, events: LabEvents, phaseMs: Int64) -> (LabEnvironment, LegacyEngineModel) {
        let startServerMs = BroadcastLab.baseServerMs + phaseMs
        let server = SimulatedBroadcastServer(scenario: scenario, events: events, startServerMs: startServerMs)
        let format: BroadcastFormat = scenario == .unified ? .unified : .listener
        let environment = LabEnvironment(server: server, link: PartLink(profile: profile, startTime: 0.0), format: format, startServerMs: startServerMs)
        let model = LegacyEngineModel(environment: environment, format: format, roundTrip: profile.roundTrip)
        return (environment, model)
    }

    func testLegacyStartsTwoPartsBehindTheServersSecondAndWaitsForThreeSegments() {
        let (environment, model) = self.makeLegacy(scenario: .audio, profile: LabProfiles.wifi, events: .none, phaseMs: 300)
        model.start()
        environment.advance(by: 0.01)
        XCTAssertEqual(environment.loadRequests.first?.request, BroadcastPartRequest(timestampMs: BroadcastLab.baseServerMs - 2000, kind: .audio))
        var steps = 0
        while !model.isPlaying && steps < 1000 {
            XCTAssertLessThan(model.madeAvailableCount, 3)
            environment.advance(by: 0.01)
            steps += 1
        }
        XCTAssertTrue(model.isPlaying)
        XCTAssertEqual(model.madeAvailableCount, 3)
    }

    func testLegacyUnderrunWaitsForThreeSeconds() {
        let (environment, model) = self.makeLegacy(scenario: .audio, profile: LabProfiles.wifi, events: .standard, phaseMs: 0)
        model.start()
        environment.advance(by: 25.0)
        // The join-missing restart, at least, has to wait again.
        XCTAssertGreaterThanOrEqual(model.resumeAvailableCounts.count, 2)
        for count in model.resumeAvailableCounts {
            XCTAssertGreaterThanOrEqual(count, 3)
        }
    }

    // The bands. Start: the testbench's start is the first detected tone block, after the first play, so the lab may be
    // earlier but not later. It is checked against both the cell's and its twin's median (none / events: start comes
    // before any event, so both sample the same thing, and their medians differ by up to 250 ms, audio-wifi 1082.5 /
    // 832.5, because a listener's start moves in steps with its join phase). Latency: the testbench's audio adds the
    // engine's 400 ms audio ring and the speaker's capture pipeline, which the lab does not have; video frames have
    // neither.
    func testLegacyModelMatchesTheRecordedEngine() {
        for cell in BroadcastLab.cells where cell.scenario != .tiles {
            guard let baseline = BroadcastEngineBaseline.cells[cell.name] else {
                XCTFail("no baseline for \(cell.name)")
                continue
            }
            let twinName = cell.name.hasSuffix("-none") ? cell.name.replacingOccurrences(of: "-none", with: "-events") : cell.name.replacingOccurrences(of: "-events", with: "-none")
            let lab = BroadcastLab.summarize(cell, .legacy)
            if let labStart = lab["audio.startMs"]?.median, let base = baseline["audio.startMs"]?.median, let twin = BroadcastEngineBaseline.cells[twinName]?["audio.startMs"]?.median {
                XCTAssertLessThanOrEqual(labStart, max(base, twin) + 100.0, "\(cell.name) audio.startMs: baseline \(base) / \(twin), lab \(labStart)")
                XCTAssertGreaterThanOrEqual(labStart, min(base, twin) - 400.0, "\(cell.name) audio.startMs: baseline \(base) / \(twin), lab \(labStart)")
            } else {
                XCTFail("\(cell.name): audio.startMs missing")
            }
            func check(_ key: String, _ range: ClosedRange<Double>, baselineMinusLab: Bool = true) {
                guard let base = baseline[key]?.median, let value = lab[key]?.median else {
                    XCTFail("\(cell.name): \(key) missing (baseline \(baseline[key]?.median.description ?? "-"), lab \(lab[key]?.median.description ?? "-"))")
                    return
                }
                let difference = baselineMinusLab ? base - value : value - base
                XCTAssertTrue(range.contains(difference), "\(cell.name) \(key): baseline \(base), lab \(value)")
            }
            check("audio.stallCount", -1.0 ... 1.0)
            let primary: String
            if cell.scenario == .unified {
                check("video.unified.latencyMedianMs", -300.0 ... 300.0)
                primary = "server.requests.unified_q2.success"
            } else {
                check("audio.latencyMedianMs", 0.0 ... 800.0)
                primary = "server.requests.audio.success"
            }
            if let base = baseline[primary]?.median, let value = lab[primary]?.median {
                XCTAssertLessThanOrEqual(abs(value - base), base * 0.15, "\(cell.name) \(primary): baseline \(base), lab \(value)")
            } else {
                XCTFail("\(cell.name): \(primary) missing")
            }
        }
        // Tiles: the failure the controller must fix has to show in the model too.
        for name in ["tiles-3g-none", "tiles-step-down-none"] {
            guard let cell = BroadcastLab.cells.first(where: { $0.name == name }) else {
                XCTFail("no cell \(name)")
                continue
            }
            let stalls = BroadcastLab.summarize(cell, .legacy)["audio.stallCount"]?.median ?? 0.0
            XCTAssertGreaterThanOrEqual(stalls, 2.0, name)
        }
    }

    func testCalibrationTable() {
        let keys = ["audio.startMs", "audio.stallCount", "audio.stallMs", "audio.latencyMedianMs", "video.unified.latencyMedianMs", "server.requests.audio.success", "server.requests.unified_q2.success"]
        var lines: [String] = []
        for cell in BroadcastLab.cells {
            let lab = BroadcastLab.summarize(cell, .legacy)
            let baseline = BroadcastEngineBaseline.cells[cell.name] ?? [:]
            var parts: [String] = [cell.name.padding(toLength: 26, withPad: " ", startingAt: 0)]
            for key in keys {
                guard let labValue = lab[key]?.median ?? (baseline[key] != nil ? .nan : nil) else {
                    continue
                }
                let base = baseline[key]?.median
                parts.append("\(key.replacingOccurrences(of: "server.requests.", with: "")) \(String(format: "%.0f", labValue))/\(base.map { String(format: "%.0f", $0) } ?? "-")")
            }
            lines.append(parts.joined(separator: "  "))
        }
        labPrint("lab legacy / recorded engine (medians)\n" + lines.joined(separator: "\n"))
    }
}

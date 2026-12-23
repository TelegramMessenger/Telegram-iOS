import Foundation
import XCTest
import BroadcastRunnerCore

final class RunnerArgumentsTests: XCTestCase {
    // tools/cli/run-broadcast-baseline.sh's run_one, word for word.
    func testArgumentsMatchTheCli() throws {
        let eventsCell = try XCTUnwrap(RunnerArguments.parse([
            "--mode", "broadcast", "--broadcast-scenario", "tiles", "--broadcast-profile", "lte", "--duration", "25",
            "--repetition", "3", "--broadcast-report", "/tmp/reports/tiles-lte-events-3.json", "--quiet",
            "--broadcast-events", "notready-burst@8,resync@14,join-missing@18",
        ]))
        var expected = RunnerArguments()
        expected.scenario = "tiles"
        expected.profile = "lte"
        expected.durationS = 25
        expected.repetition = 3
        expected.reportPath = "/tmp/reports/tiles-lte-events-3.json"
        expected.quiet = true
        expected.events = "notready-burst@8,resync@14,join-missing@18"
        XCTAssertEqual(eventsCell, expected)

        let stepDownCell = try XCTUnwrap(RunnerArguments.parse([
            "--mode", "broadcast", "--broadcast-scenario", "unified", "--broadcast-profile", "step-down", "--duration", "90",
            "--repetition", "0", "--broadcast-report", "/tmp/reports/unified-step-down-none-0.json", "--quiet",
        ]))
        expected = RunnerArguments()
        expected.scenario = "unified"
        expected.profile = "step-down"
        expected.durationS = 90
        expected.repetition = 0
        expected.reportPath = "/tmp/reports/unified-step-down-none-0.json"
        expected.quiet = true
        XCTAssertEqual(stepDownCell, expected)
        // The CLI's defaults: the fixtures relative to the repository root, the server's 300 ms availability delay.
        XCTAssertEqual(stepDownCell.fixtureDir, "submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/testdata/broadcast")
        XCTAssertEqual(stepDownCell.availabilityDelayMs, 300)
        XCTAssertEqual(stepDownCell.events, "")
    }

    func testUnknownArgumentsAreRefused() {
        XCTAssertNil(RunnerArguments.parse(["--mode", "broadcast", "--speed", "2"]))
        XCTAssertNil(RunnerArguments.parse(["--mode", "group"]))
        XCTAssertNil(RunnerArguments.parse(["--mode", "broadcast", "--duration"]))
        XCTAssertNil(RunnerArguments.parse(["--mode", "broadcast", "--duration", "long"]))
        XCTAssertEqual(RunnerArguments.parse(["--self-check"])?.selfCheck, true)
    }
}

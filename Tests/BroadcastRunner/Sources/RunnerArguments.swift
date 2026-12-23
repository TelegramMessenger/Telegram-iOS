import Foundation

// tgcalls_cli's former broadcast flags (tools/cli/main.cpp, broadcast_mode.h, at tgcalls 66a4591), so
// tools/cli/run-broadcast-baseline.sh --cli runs the runner unchanged.
public struct RunnerArguments: Equatable {
    public var scenario = "audio"
    public var profile = "wifi"
    public var events = ""
    public var availabilityDelayMs: Int32 = 300
    public var reportPath = ""
    public var fixtureDir = "submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/testdata/broadcast"
    public var durationS: Int32 = 25
    public var repetition: Int32 = 0
    public var quiet = false
    public var selfCheck = false

    public init() {
    }

    // nil for an unknown flag, a flag without its value, or a mode other than broadcast.
    public static func parse(_ arguments: [String]) -> RunnerArguments? {
        var result = RunnerArguments()
        var index = 0
        func value() -> String? {
            guard index + 1 < arguments.count else {
                return nil
            }
            index += 1
            return arguments[index]
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--self-check":
                result.selfCheck = true
            case "--quiet":
                result.quiet = true
            case "--mode":
                guard let mode = value(), mode == "broadcast" else {
                    return nil
                }
            case "--broadcast-scenario":
                guard let scenario = value() else {
                    return nil
                }
                result.scenario = scenario
            case "--broadcast-profile":
                guard let profile = value() else {
                    return nil
                }
                result.profile = profile
            case "--broadcast-events":
                guard let events = value() else {
                    return nil
                }
                result.events = events
            case "--broadcast-availability-delay-ms":
                guard let text = value(), let delay = Int32(text) else {
                    return nil
                }
                result.availabilityDelayMs = delay
            case "--broadcast-report":
                guard let path = value() else {
                    return nil
                }
                result.reportPath = path
            case "--broadcast-fixtures":
                guard let directory = value() else {
                    return nil
                }
                result.fixtureDir = directory
            case "--duration":
                guard let text = value(), let duration = Int32(text) else {
                    return nil
                }
                result.durationS = duration
            case "--repetition":
                guard let text = value(), let repetition = Int32(text) else {
                    return nil
                }
                result.repetition = repetition
            default:
                return nil
            }
            index += 1
        }
        return result
    }
}

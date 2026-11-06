import Foundation
import BroadcastRunnerCore

guard let arguments = RunnerArguments.parse(Array(CommandLine.arguments.dropFirst())) else {
    print("usage: broadcast_runner --mode broadcast --broadcast-scenario audio|tiles|unified|handoff --broadcast-profile P [--broadcast-events E] [--broadcast-availability-delay-ms N] [--broadcast-report PATH] [--broadcast-fixtures DIR] [--duration S] [--repetition N] [--quiet] | --self-check")
    exit(2)
}
if arguments.selfCheck {
    if RunnerSelfCheck.run() {
        print("self-check ok")
        exit(0)
    }
    print("self-check failed")
    exit(1)
}
// As tgcalls_cli: leave without static destruction (tgcalls' thread pool may still be running posted cleanups).
let code = RunnerRun.run(arguments)
_exit(code)

import Dispatch
import Foundation

private func threadID() -> UInt64 {
    #if canImport(Darwin)
    var id: UInt64 = 0
    precondition(pthread_threadid_np(nil, &id) == 0)
    return id
    #else
    return UInt64(pthread_self())
    #endif
}

private final class ReleaseLog {
    var entries: [(source: UInt64, thread: UInt64)] = []
}

private final class Source {
    let id: UInt64
    let releases: ReleaseLog

    init(id: UInt64, releases: ReleaseLog) {
        self.id = id
        self.releases = releases
    }

    deinit {
        releases.entries.append((id, threadID()))
    }
}

private final class Probe: @unchecked Sendable {
    private let releases = ReleaseLog()
    private var source: Source?
    private weak var observedSource: Source?
    private var input: SyncCoreInput?
    private var state: SyncCoreStateRef?
    private weak var observedState: SyncCoreStateRef?
    private var effects: [SyncCoreEffect]?

    private func apply(_ command: Substring) -> Int {
        let words = command.split(separator: " ")
        switch words[0] {
        case "index":
            let main = SyncIndexSpace(thread: 0, tag: 0, custom: 0)
            return syncIndexAddHole(sp: main, lo: UInt64(words[1])!, hi: UInt64(words[2])!).count
        case "initial":
            state = syncCoreInitial(policy: SyncCorePolicy(gapWaitMillis: UInt64(words[1])!, kind: .mainApp))
            observedState = state
        case "launch":
            effects = syncCoreStep(state!, .launched)
        case "source":
            source = Source(id: UInt64(words[1])!, releases: releases)
            observedSource = source
        case "pushed":
            input = .pushed(groups: Array(repeating: .reset, count: Int(words[1])!), source: source!)
        case "step":
            effects = syncCoreStep(state!, input!)
        case "drop-source":
            source = nil
        case "drop-input":
            input = nil
        case "drop-effects":
            effects = nil
        case "drop-state":
            state = nil
        case "observe":
            break
        default:
            fatalError("Unknown ARC action: \(command)")
        }
        return -1
    }

    func run(_ command: Substring) {
        let indexCount = apply(command)
        let released = releases.entries.map { "\($0.source):\($0.thread)" }
        let fields = ["\(threadID())", "\(observedSource?.id ?? 0)", observedState == nil ? "0" : "1",
                      "\(effects?.count ?? -1)", "\(indexCount)"]
        print((fields + released).joined(separator: " "))
        releases.entries.removeAll(keepingCapacity: true)
    }
}

@main
private enum Arc {
    static func main() {
        let probe = Probe()
        for action in CommandLine.arguments.dropFirst() {
            if action.hasPrefix("worker:") {
                let done = DispatchSemaphore(value: 0)
                Thread {
                    probe.run(action.dropFirst("worker:".count))
                    done.signal()
                }.start()
                precondition(done.wait(timeout: .now() + .seconds(30)) == .success)
            } else {
                probe.run(action[...])
            }
        }
    }
}

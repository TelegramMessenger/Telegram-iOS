import Foundation
import BroadcastPlayback
import BroadcastPlaybackTestSupport
import HLSPlayback
import BroadcastAudioCoreC
import BroadcastMediaC
import BroadcastRunnerHarness

// The testbench's server through the harness.
final class HarnessServer: RunnerServer {
    private let harness: BroadcastRunnerHarnessRef

    init(harness: BroadcastRunnerHarnessRef) {
        self.harness = harness
    }

    func fetch(_ request: BroadcastPartRequest, unified: Bool) -> RunnerFetchResult {
        var kind: Int32 = 0
        var channelId: Int32 = 0
        var quality: Int32 = 0
        switch request.kind {
        case .audio:
            break
        case let .video(channel, requestedQuality):
            kind = 1
            channelId = channel
            quality = Int32(requestedQuality.rawValue)
        case let .unified(requestedQuality):
            // The engine asked unified parts as channel 1; the server ignores the channel for them.
            kind = 2
            channelId = 1
            quality = Int32(requestedQuality.rawValue)
        }
        var status: Int32 = 2
        var responseMs: Int64 = 0
        var length: Int = 0
        let bytes = BroadcastRunnerHarnessFetch(self.harness, kind, request.timestampMs, channelId, quality, &status, &responseMs, &length)
        var data: Data?
        if let bytes {
            data = Data(bytes: bytes, count: length)
            BroadcastRunnerHarnessFree(bytes)
        }
        return RunnerFetchResult(status: status, responseMs: responseMs, data: data)
    }

    func edgeMs(unified: Bool) -> Int64 {
        return unified ? BroadcastRunnerHarnessLastPartMs(self.harness) : BroadcastRunnerHarnessServerTimeMs(self.harness)
    }
}

// One testbench run, tgcalls_cli's broadcast mode with the app-side player in the listener's place.
public enum RunnerRun {
    // tools/cli/broadcast_mode.cpp's timings (at tgcalls 66a4591).
    static let tilesSwapAtMs: Int64 = 10_000
    static let promoteAtMs: Int64 = 12_000
    static let levelsInterval: Double = 0.1
    static let unifiedSampleInterval: Double = 0.01

    static let initialTiles = [
        BroadcastVideoChannelRequest(endpointId: "ep-0", minQuality: .thumbnail, maxQuality: .thumbnail),
        BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium),
        BroadcastVideoChannelRequest(endpointId: "ep-2", minQuality: .thumbnail, maxQuality: .full),
    ]
    static let swappedTiles = [
        BroadcastVideoChannelRequest(endpointId: "ep-0", minQuality: .thumbnail, maxQuality: .full),
        BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium),
        BroadcastVideoChannelRequest(endpointId: "ep-2", minQuality: .thumbnail, maxQuality: .thumbnail),
    ]

    private final class RtcBox {
        let queue: DispatchQueue
        let setRtcConnected: (Bool) -> Void

        init(queue: DispatchQueue, setRtcConnected: @escaping (Bool) -> Void) {
            self.queue = queue
            self.setRtcConnected = setRtcConnected
        }
    }

    // The listener's session and its rejoin, which refer to each other through the platform.
    private final class Links {
        var session: BroadcastListenerSession?
        var rejoin: RunnerRejoin?
    }

    // A stream's playback from the controller, sampled as Plan 2's lab samples it (BroadcastLab.measure).
    private final class UnifiedSampler {
        var startMs: Double?
        var wasPlaying = false
        var stallCount = 0
        var stallSeconds = 0.0
        var latencies: [Double] = []

        func sample(isPlaying: Bool, positionMs: Int64?, elapsedMs: Double, serverNowMs: Int64, step: Double) {
            if isPlaying {
                if self.startMs == nil {
                    self.startMs = elapsedMs.rounded()
                }
                if let positionMs {
                    self.latencies.append(Double(serverNowMs - positionMs))
                }
            } else if self.startMs != nil {
                if self.wasPlaying {
                    self.stallCount += 1
                }
                self.stallSeconds += step
            }
            self.wasPlaying = isPlaying
        }

        var playback: BroadcastRunnerControllerPlayback {
            var result = BroadcastRunnerControllerPlayback()
            if let startMs = self.startMs {
                result.hasStart = true
                result.startMs = startMs
                result.stallCount = Int32(self.stallCount)
                result.stallMs = (self.stallSeconds * 1000.0).rounded()
            }
            if !self.latencies.isEmpty {
                let sorted = self.latencies.sorted()
                // BroadcastLab.percentile(_, 0.5): linear between ranks.
                let rank = 0.5 * Double(sorted.count - 1)
                let lower = Int(rank.rounded(.down))
                let upper = min(lower + 1, sorted.count - 1)
                result.hasLatency = true
                result.latencyMedianMs = sorted[lower] + (sorted[upper] - sorted[lower]) * (rank - Double(lower))
            }
            return result
        }
    }

    static func wallClockMs() -> Int64 {
        return Int64((Date().timeIntervalSince1970 * 1000.0).rounded(.down))
    }

    // Returns the process's exit code: 0 when the report was written.
    public static func run(_ arguments: RunnerArguments) -> Int32 {
        let created: BroadcastRunnerHarnessRef? = arguments.scenario.withCString { scenario in
            arguments.profile.withCString { profile in
                arguments.events.withCString { events in
                    arguments.fixtureDir.withCString { fixtureDir in
                        var config = BroadcastRunnerConfig(
                            scenario: scenario,
                            profile: profile,
                            events: events,
                            fixtureDir: fixtureDir,
                            availabilityDelayMs: arguments.availabilityDelayMs,
                            quiet: arguments.quiet
                        )
                        return BroadcastRunnerHarnessCreate(&config)
                    }
                }
            }
        }
        guard let harness = created else {
            return 1
        }
        let unified = arguments.scenario == "unified"
        let queue = DispatchQueue(label: "broadcast-runner.controller")
        let startMs = BroadcastRunnerHarnessStart(harness)
        RunnerTrace.startMs = startMs
        let core = BroadcastRunnerHarnessAudioCore(harness)
        let server = HarnessServer(harness: harness)
        let rejoinDelayMs = BroadcastRunnerHarnessRejoinDelayMs(harness)
        let video = RunnerVideo(harness: harness)
        var timers: [DispatchSourceTimer] = []

        // Listener scenarios: the app's composition, the shared session on the runner's platform.
        let links = Links()
        var platform: RunnerPlatform?
        // Streams: the controller on the environment, the lab's player model in ChunkMediaPlayerV2's place.
        var environment: RunnerEnvironment?
        var controller: BroadcastPlaybackController?
        var streamRejoin: RunnerRejoin?
        let player = BroadcastStreamPlayerModel(minimumAheadMs: BroadcastStreamPlayerModel.liveMinimumAheadMs)
        let sampler = UnifiedSampler()

        queue.sync {
            if unified {
                let streamEnvironment = RunnerEnvironment(queue: queue, server: server, format: .unified)
                let streamController = BroadcastPlaybackController(format: .unified, environment: streamEnvironment, bandwidthStore: HLSBandwidthStore())
                let rejoin = RunnerRejoin(delayMs: rejoinDelayMs, schedule: { delay, action in
                    let _ = streamEnvironment.schedule(after: delay, action)
                }, rejoined: {
                    streamController.rejoined()
                })
                streamEnvironment.onDeliver = { segment, data in
                    RunnerTrace.log("deliver \(segment.timestampMs) audio=\(data[segment.primary]?.count ?? -1)")
                    player.deliver(segment)
                }
                streamEnvironment.onSetUnifiedPosition = { positionMs in
                    player.setPosition(positionMs)
                }
                streamEnvironment.onDiscard = { requests in
                    player.discard(requests)
                }
                streamEnvironment.onRequestRejoin = {
                    rejoin.requested()
                }
                player.controller = streamController
                let timer = DispatchSource.makeTimerSource(queue: queue)
                var last = streamEnvironment.now
                timer.schedule(deadline: .now(), repeating: RunnerRun.unifiedSampleInterval)
                timer.setEventHandler {
                    let now = streamEnvironment.now
                    let step = now - last
                    last = now
                    let wasPlaying = player.isPlaying
                    player.tick(step: step)
                    if player.isPlaying != wasPlaying {
                        RunnerTrace.log("player \(player.isPlaying ? "plays" : "stalls") at \(player.positionMs ?? -1) step=\(Int((step * 1000.0).rounded()))ms")
                    }
                    let wall = RunnerRun.wallClockMs()
                    sampler.sample(isPlaying: player.isPlaying, positionMs: player.positionMs, elapsedMs: Double(wall - startMs), serverNowMs: wall, step: step)
                }
                timers.append(timer)
                timer.resume()
                environment = streamEnvironment
                controller = streamController
                streamRejoin = rejoin
                streamController.start()
            } else {
                let listenerPlatform = RunnerPlatform(queue: queue, server: server, core: core, video: video, requestRejoin: {
                    links.rejoin?.requested()
                })
                links.rejoin = RunnerRejoin.session(delayMs: rejoinDelayMs, schedule: { delay, action in
                    let _ = listenerPlatform.schedule(after: delay, action)
                }, setMode: { mode, keep in
                    links.session?.setMode(mode, keepBroadcastIfWasEnabled: keep)
                })
                let session = BroadcastListenerSession(platform: listenerPlatform, bandwidthStore: HLSBandwidthStore())
                session.levelsUpdated = { samples in
                    let levels = samples.map { BroadcastAudioLevel(ssrc: $0.ssrc, level: $0.level, voice: $0.voice) }
                    BroadcastRunnerHarnessRecordLevels(harness, levels, levels.count)
                }
                links.session = session
                platform = listenerPlatform
                // The listener enters broadcast.
                session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
                if arguments.scenario == "tiles" {
                    session.setRequestedVideoChannels(RunnerRun.initialTiles)
                }
            }
        }

        // tgcalls_cli's main loop: 50 ms steps until the duration, the tiles swap at 10 s, the promotion at 12 s.
        let endMs = startMs + Int64(arguments.durationS) * 1000
        var swapped = false
        var promotedAtMs: Int64 = -1
        let rtcBox = RtcBox(queue: queue, setRtcConnected: { isConnected in
            links.session?.setRtcConnected(isConnected)
        })
        let rtcContext = Unmanaged.passRetained(rtcBox).toOpaque()
        while RunnerRun.wallClockMs() < endMs {
            Thread.sleep(forTimeInterval: 0.05)
            let elapsedMs = RunnerRun.wallClockMs() - startMs
            if arguments.scenario == "tiles" && !swapped && elapsedMs >= RunnerRun.tilesSwapAtMs {
                swapped = true
                queue.async {
                    links.session?.setRequestedVideoChannels(RunnerRun.swappedTiles)
                }
            }
            if arguments.scenario == "handoff" && promotedAtMs < 0 && elapsedMs >= RunnerRun.promoteAtMs {
                promotedAtMs = RunnerRun.wallClockMs() - startMs
                queue.sync {
                    links.session?.setMode(.none, keepBroadcastIfWasEnabled: true)
                }
                let promoted = BroadcastRunnerHarnessPromote(harness, { context, isConnected in
                    guard let context else {
                        return
                    }
                    let box = Unmanaged<RtcBox>.fromOpaque(context).takeUnretainedValue()
                    box.queue.async {
                        box.setRtcConnected(isConnected)
                    }
                }, rtcContext)
                if promoted {
                    queue.sync {
                        links.session?.setMode(.rtc, keepBroadcastIfWasEnabled: false)
                    }
                }
            }
        }

        var rejoins: Int32 = 0
        queue.sync {
            RunnerTrace.log("teardown")
            for timer in timers {
                timer.cancel()
            }
            // The core stays active, playing what it has, until Finish stops the listener's device, as the engine's own
            // playout did: switched off here, the engine's silent playout would reach the recording until then, and a
            // trailing silence of 30 ms or more counts as a stall. Nothing reaches the core or the harness after this:
            // Finish releases both.
            platform?.stop()
            links.session?.stop(keepingAudio: true)
            environment?.stop()
            controller?.stop()
            video.stop()
            rejoins = Int32(links.rejoin?.count ?? streamRejoin?.count ?? 0)
            if unified {
                var playback = sampler.playback
                BroadcastRunnerHarnessSetUnifiedController(harness, &playback)
            }
        }
        let written = arguments.reportPath.withCString { path in
            return BroadcastRunnerHarnessFinish(harness, path, arguments.durationS, arguments.repetition, rejoins, promotedAtMs)
        }
        return written ? 0 : 1
    }
}

// BROADCAST_RUNNER_TRACE=1: the controller's deliveries and plays, and the audio core's enqueues, each line
// `TRACE <ms since the listener entered broadcast> <event>`. A play's `ahead` is how long before its host time the core
// got it: the core plays silence for any part of a segment it learns about late. See CLAUDE.md, "Diagnosing a run".
enum RunnerTrace {
    static var startMs: Int64 = 0
    static let enabled = ProcessInfo.processInfo.environment["BROADCAST_RUNNER_TRACE"] != nil

    static func log(_ text: String) {
        if enabled {
            print("TRACE \(RunnerRun.wallClockMs() - startMs) \(text)")
        }
    }
}

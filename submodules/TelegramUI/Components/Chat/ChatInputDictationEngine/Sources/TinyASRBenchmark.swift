import Foundation

/// tinyasr's parallelism compared on this device (the review of the threads change, I1 and M1; the user, 2026-11-21:
/// time one thread against GCD capped at the performance cores against GCD uncapped on a phone). Each round runs every
/// setup in turn, so heat and load fall on each alike: a file pass over the clip (the stop's pass, messages) and a live
/// stream fed in 100 ms pushes, paced in real time as a dictation is, with wall and process CPU time and the pushes'
/// latencies. Debug tooling: the app runs it with the launch argument `-tinyasr-benchmark` (the engine's guide).
public enum TinyASRBenchmark {
    public struct Setup: CustomStringConvertible {
        public let threads: Int
        public let parallelism: TinyASRParallelism
        /// The file pass's encoder calls go to the host encoder (the GPU's); no stream.
        public let usesHostEncoder: Bool

        public var description: String {
            let base = self.threads == 1 ? "1 thread" : "\(self.threads) threads \(self.parallelism == .capped ? "capped" : "uncapped")"
            return self.usesHostEncoder ? base + " + host encoder" : base
        }
    }

    /// One thread, then `threads` capped (the app's) and uncapped (before the review). One thread alone when
    /// `threads` is 1. With `hostEncoder`, last, the app's setup with the host encoder.
    public static func setups(threads: Int, hostEncoder: Bool = false) -> [Setup] {
        var setups = [Setup(threads: 1, parallelism: .capped, usesHostEncoder: false)]
        if threads > 1 {
            setups += [Setup(threads: threads, parallelism: .capped, usesHostEncoder: false), Setup(threads: threads, parallelism: .uncapped, usesHostEncoder: false)]
        }
        if hostEncoder {
            setups.append(Setup(threads: threads, parallelism: .capped, usesHostEncoder: true))
        }
        return setups
    }

    /// The samples of a 16 kHz mono 16-bit PCM WAV file, or nil for anything else.
    public static func samples(wav data: Data) -> [Float]? {
        let bytes = [UInt8](data)
        func u32(_ at: Int) -> Int {
            return Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24
        }
        func u16(_ at: Int) -> Int {
            return Int(bytes[at]) | Int(bytes[at + 1]) << 8
        }
        guard bytes.count >= 12, bytes[0 ..< 4].elementsEqual("RIFF".utf8), bytes[8 ..< 12].elementsEqual("WAVE".utf8) else {
            return nil
        }
        var offset = 12
        var isPCM16Mono16k = false
        while offset + 8 <= bytes.count {
            let size = u32(offset + 4)
            let body = offset + 8
            if bytes[offset ..< offset + 4].elementsEqual("fmt ".utf8), body + 16 <= bytes.count {
                isPCM16Mono16k = u16(body) == 1 && u16(body + 2) == 1 && u32(body + 4) == 16000 && u16(body + 14) == 16
            } else if bytes[offset ..< offset + 4].elementsEqual("data".utf8) {
                guard isPCM16Mono16k else {
                    return nil
                }
                let end = min(bytes.count, body + size)
                var samples: [Float] = []
                samples.reserveCapacity((end - body) / 2)
                var at = body
                while at + 1 < end {
                    samples.append(Float(Int16(bitPattern: UInt16(u16(at)))) / 32768.0)
                    at += 2
                }
                return samples
            }
            offset = body + size + (size & 1)
        }
        return nil
    }

    /// The process's CPU time so far (user and system, every thread), seconds.
    private static func processCPUTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
        return user + system
    }

    private static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else {
            return 0.0
        }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))]
    }

    private static func format(_ value: Double, _ digits: Int = 2) -> String {
        return String(format: "%.\(digits)f", value)
    }

    /// Runs every setup `rounds` times, logging a line per setup a round and a summary (medians) at the end. `samples`:
    /// 16 kHz speech in `language`, which the pack writes; the stream gets its first `streamSeconds`, `paced` in real
    /// time (false: as fast as it goes, for tests). Blocks the caller for the whole run (a paced stream takes its audio's
    /// length each time): call it on a queue of the QoS the app's callers have, user-initiated. `hostEncoder`: the app's
    /// GPU encoder for this pack, timed in an arm of its own (its file pass only).
    public static func run(asr: Data, vad: Data, samples: [Float], language: String, threads: Int, beam: UInt32, rounds: Int, streamSeconds: Double, paced: Bool, hostEncoder: TinyASRHostEncoder? = nil, log: (String) -> Void) {
        let setups = TinyASRBenchmark.setups(threads: threads, hostEncoder: hostEncoder != nil)
        var models: [TinyASRModels] = []
        for setup in setups {
            guard let loaded = try? TinyASRModels(asr: asr, vad: vad, threads: setup.threads, parallelism: setup.parallelism) else {
                log("TinyASRBenchmark: the pack doesn't load")
                return
            }
            models.append(loaded)
        }
        let rate = 16000.0
        let fileSeconds = Double(samples.count) / rate
        let streamSamples = Array(samples.prefix(Int(streamSeconds * rate)))
        log("TinyASRBenchmark: \(setups.map(\.description).joined(separator: ", ")); file \(TinyASRBenchmark.format(fileSeconds, 1)) s, stream \(TinyASRBenchmark.format(Double(streamSamples.count) / rate, 1)) s \(paced ? "paced" : "unpaced"), beam \(beam), \(rounds) rounds, thermal state \(ProcessInfo.processInfo.thermalState.rawValue)")
        var fileTimes: [[Double]] = Array(repeating: [], count: setups.count)
        var fileCPU: [[Double]] = Array(repeating: [], count: setups.count)
        var streamCPU: [[Double]] = Array(repeating: [], count: setups.count)
        var pushes: [[Double]] = Array(repeating: [], count: setups.count)
        for round in 1 ... max(1, rounds) {
            for (index, setup) in setups.enumerated() {
                let model = models[index]
                let cpuBefore = TinyASRBenchmark.processCPUTime()
                let start = CFAbsoluteTimeGetCurrent()
                var encoderLine: String?
                if let file = TinyASRFile(models: model, samples: samples, languages: [language], beam: beam, encoder: setup.usesHostEncoder ? hostEncoder : nil) {
                    while file.next() != nil {
                    }
                    encoderLine = file.encoderLog
                }
                let fileTime = CFAbsoluteTimeGetCurrent() - start
                let fileCPUTime = TinyASRBenchmark.processCPUTime() - cpuBefore
                fileTimes[index].append(fileTime)
                fileCPU[index].append(fileCPUTime)
                if setup.usesHostEncoder {
                    log("TinyASRBenchmark round \(round), \(setup): file \(TinyASRBenchmark.format(fileTime)) s (real-time factor \(TinyASRBenchmark.format(fileTime / max(fileSeconds, 0.001), 3)), cpu \(TinyASRBenchmark.format(fileCPUTime)) s); \(encoderLine ?? "no encoder line"); thermal state \(ProcessInfo.processInfo.thermalState.rawValue)")
                    continue
                }

                var latencies: [Double] = []
                let streamCPUBefore = TinyASRBenchmark.processCPUTime()
                if let stream = TinyASRStream(models: model, languages: [language], startLanguage: language, beam: beam) {
                    let chunk = 1600
                    let streamStart = CFAbsoluteTimeGetCurrent()
                    var offset = 0
                    var pushIndex = 0
                    while offset < streamSamples.count {
                        if paced {
                            let due = streamStart + Double(pushIndex + 1) * 0.1
                            let wait = due - CFAbsoluteTimeGetCurrent()
                            if wait > 0 {
                                usleep(useconds_t(wait * 1_000_000.0))
                            }
                        }
                        let end = min(offset + chunk, streamSamples.count)
                        let pushStart = CFAbsoluteTimeGetCurrent()
                        let _ = stream.push(Array(streamSamples[offset ..< end]))
                        latencies.append((CFAbsoluteTimeGetCurrent() - pushStart) * 1000.0)
                        offset = end
                        pushIndex += 1
                    }
                    let finishStart = CFAbsoluteTimeGetCurrent()
                    let _ = stream.finish()
                    latencies.append((CFAbsoluteTimeGetCurrent() - finishStart) * 1000.0)
                }
                let streamCPUTime = TinyASRBenchmark.processCPUTime() - streamCPUBefore
                streamCPU[index].append(streamCPUTime)
                pushes[index] += latencies
                log("TinyASRBenchmark round \(round), \(setup): file \(TinyASRBenchmark.format(fileTime)) s (real-time factor \(TinyASRBenchmark.format(fileTime / max(fileSeconds, 0.001), 3)), cpu \(TinyASRBenchmark.format(fileCPUTime)) s); stream cpu \(TinyASRBenchmark.format(streamCPUTime)) s, push p50 \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(latencies, 0.5), 1)) ms, p95 \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(latencies, 0.95), 1)) ms, max \(TinyASRBenchmark.format(latencies.max() ?? 0, 1)) ms, \(latencies.filter { $0 > 100.0 }.count) over 100 ms; thermal state \(ProcessInfo.processInfo.thermalState.rawValue)")
            }
        }
        for (index, setup) in setups.enumerated() {
            if setup.usesHostEncoder {
                log("TinyASRBenchmark summary, \(setup): file median \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(fileTimes[index], 0.5))) s, cpu \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(fileCPU[index], 0.5))) s")
                continue
            }
            log("TinyASRBenchmark summary, \(setup): file median \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(fileTimes[index], 0.5))) s, cpu \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(fileCPU[index], 0.5))) s; stream cpu median \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(streamCPU[index], 0.5))) s, push p50 \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(pushes[index], 0.5), 1)) ms, p95 \(TinyASRBenchmark.format(TinyASRBenchmark.percentile(pushes[index], 0.95), 1)) ms, max \(TinyASRBenchmark.format(pushes[index].max() ?? 0, 1)) ms")
        }
    }
}

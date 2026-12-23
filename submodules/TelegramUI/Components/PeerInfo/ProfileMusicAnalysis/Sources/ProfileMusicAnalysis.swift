import Foundation
import AudioFeatureExtraction

/// The music at an instant (the prototype's `Music.Pulse`, `Music.swift:17-57`).
public struct ProfileMusicPulse: Equatable {
    public struct Hit: Equatable {
        /// Seconds since the beat.
        public var since: Double
        public var accent: Double
    }

    /// The beat's push: a soft 80 ms rise, a 0.28 s decay, the last beat's tail under the next.
    public var beat: Double = 0.0
    /// A smooth step through the beat, zero at its ends, peaking in its first third.
    public var surge: Double = 0.0
    public var bass: Double = 0.0
    public var energy: Double = 0.0
    /// Seconds since the last beat, and its strength.
    public var since: Double = 100.0
    public var accent: Double = 0.0
    /// The beat grid's place: the beat's number plus the share of it gone.
    public var step: Double = 0.0
    /// The last beats, the latest first.
    public var recent: [Hit] = []

    public init() {
    }
}

/// The analysis's steps (the prototype's `Analysis`, `Music.swift:300-506`), shared by the whole-track analysis and the
/// live one: the envelopes' normalisation and smoothing, spectral-flux onsets, the tempo by autocorrelation (70-180 bpm, a
/// prior at 120), the period and phase by a comb fit, and the pulse at an instant.
enum ProfileBeatMath {
    /// The 10th and 98th percentiles: the envelope's floor and ceiling.
    static func range(_ x: [Float]) -> (lo: Float, hi: Float) {
        let sorted = x.sorted()
        return (sorted[sorted.count / 10], sorted[sorted.count * 98 / 100])
    }

    static func normalized(_ value: Float, _ range: (lo: Float, hi: Float)) -> Float {
        return min(max((value - range.lo) / max(range.hi - range.lo, 1e-3), 0.0), 1.0)
    }

    /// One step of an attack/release envelope at `rate` frames a second.
    static func smoothStep(_ v: Float, _ x: Float, attack: Double, release: Double, rate: Double) -> Float {
        let up = Float(1.0 - exp(-1.0 / (attack * rate)))
        let down = Float(1.0 - exp(-1.0 / (release * rate)))
        return v + (x - v) * (x > v ? up : down)
    }

    /// Onsets: the flux above its half-second mean, normalised by its 99th percentile.
    static func onsetEnvelope(_ flux: [Float], rate: Double) -> [Float] {
        let span = Int(rate * 0.5)
        var prefix = [Double](repeating: 0.0, count: flux.count + 1)
        for i in flux.indices {
            prefix[i + 1] = prefix[i] + Double(flux[i])
        }
        var onset = [Float](repeating: 0.0, count: flux.count)
        for i in flux.indices {
            let a = max(0, i - span)
            let b = min(flux.count, i + span + 1)
            let mean = Float((prefix[b] - prefix[a]) / Double(b - a))
            onset[i] = max(0.0, flux[i] - mean)
        }
        let peak = onset.sorted()[onset.count * 99 / 100]
        return onset.map { min($0 / max(peak, 1e-6), 1.5) }
    }

    static func at(_ onset: [Float], _ x: Double) -> Float {
        let i = Int(floor(x))
        guard i >= 0, i + 1 < onset.count else {
            return 0.0
        }
        let f = Float(x - Double(i))
        return onset[i] * (1.0 - f) + onset[i + 1] * f
    }

    /// The tempo's lag in frames: autocorrelation over 70-180 bpm, weighted towards 120.
    static func tempoLag(_ onset: [Float], rate: Double) -> Int? {
        var best = 0.0
        var bestLag = 0
        let minLag = Int(60.0 * rate / 180.0)
        let maxLag = Int(60.0 * rate / 70.0)
        guard minLag < maxLag else {
            return nil
        }
        for lag in minLag ... maxLag where lag < onset.count {
            var sum = 0.0
            for i in 0 ..< (onset.count - lag) {
                sum += Double(onset[i] * onset[i + lag])
            }
            let bpm = 60.0 * rate / Double(lag)
            let weight = exp(-0.5 * pow(log2(bpm / 120.0) / 1.0, 2.0))
            if sum * weight > best {
                best = sum * weight
                bestLag = lag
            }
        }
        return bestLag > 0 ? bestLag : nil
    }

    /// The period and the phase (frames) by a comb fit around the lag.
    static func combFit(_ onset: [Float], lag: Int) -> (period: Double, phase: Double) {
        var period = Double(lag)
        var phase = 0.0
        var score = -1.0
        var p = Double(lag) - 1.0
        while p <= Double(lag) + 1.0 {
            var phi = 0.0
            while phi < p {
                var s = 0.0
                var x = phi
                while x < Double(onset.count - 1) {
                    s += Double(ProfileBeatMath.at(onset, x))
                    x += p
                }
                if s > score {
                    score = s
                    period = p
                    phase = phi
                }
                phi += 0.5
            }
            p += 0.01
        }
        return (period, phase)
    }

    /// A beat's accent: the strong beat of its bar at full, the others at 0.7, by the onset's strength there.
    static func accent(isBarStart: Bool, strength: Float) -> Float {
        return (isBarStart ? 1.0 : 0.7) * (0.55 + 0.45 * strength)
    }

    /// The pulse at `t` (`Analysis.sample`): `beatTimes`/`accents` up to the beat at or before `t` (index `last`), `step`
    /// that beat's number.
    static func pulse(at t: Double, bass: Double, energy: Double, beatTimes: [Double], accents: [Float], last lo: Int, step: Double, period: Double) -> ProfileMusicPulse {
        var pulse = ProfileMusicPulse()
        pulse.bass = bass
        pulse.energy = energy
        let since = t - beatTimes[lo]
        let loud = 0.35 + 0.65 * pulse.energy
        pulse.since = since
        pulse.accent = Double(accents[lo]) * loud
        pulse.recent = (0 ..< 3).compactMap { j in
            lo - j >= 0 ? ProfileMusicPulse.Hit(since: t - beatTimes[lo - j], accent: Double(accents[lo - j]) * loud) : nil
        }
        func shape(_ s: Double) -> Double {
            let rise = min(s / 0.08, 1.0)
            return rise * rise * (3.0 - 2.0 * rise) * exp(-max(s - 0.08, 0.0) / 0.28)
        }
        var beat = shape(since) * pulse.accent
        if lo > 0 {
            beat += shape(since + period) * Double(accents[lo - 1]) * loud
        }
        pulse.beat = min(beat, 1.0)
        let phase = min(max(since / period, 0.0), 1.0)
        pulse.step = step + phase
        let skewed = phase + 0.17 * sin(Double.pi * phase)
        let s = sin(Double.pi * skewed)
        pulse.surge = s * s * pulse.accent
        return pulse
    }
}

/// A whole track's beat analysis (slice 8c, F §6.5): the prototype's `Analysis` (`Music.swift:300-506`), ported line for
/// line over the stream's frames (`AudioFeatureExtractor`). The app analyses the music live as the player plays it
/// (`ProfileMusicLiveAnalysis`); this is the reference the tests check the steps against.
public final class ProfileMusicAnalysis {
    /// Frames a second.
    public let rate: Double
    public let bass: [Float]
    public let energy: [Float]
    /// Seconds.
    public let beats: [Double]
    public let accents: [Float]
    public let tempo: Double

    /// Seconds of music the analysis read.
    public var duration: Double {
        return Double(self.bass.count) / self.rate
    }

    /// Whether `t` (seconds into the track) is inside the analysed music. A second before the start counts: the track's
    /// first moments less the output latency are before zero (8c fix-wave review N1), and `sample(at:)` reads silence there.
    public func covers(_ t: Double) -> Bool {
        return t >= -1.0 && t <= self.duration
    }

    /// The whole track at once (the tests' click tracks).
    public convenience init?(samples: [Float], sampleRate: Double) {
        guard let extractor = AudioFeatureExtractor(sampleRate: sampleRate) else {
            return nil
        }
        let frames = samples.withUnsafeBufferPointer { extractor.append($0) }
        self.init(bassDB: frames.map(\.bassDB), levelDB: frames.map(\.levelDB), flux: frames.map(\.flux), rate: extractor.framesPerSecond)
    }

    init?(bassDB: [Float], levelDB: [Float], flux: [Float], rate: Double) {
        guard flux.count > 200 else {
            return nil
        }
        self.rate = rate
        func smooth(_ x: [Float], attack: Double, release: Double) -> [Float] {
            var y = x
            var v: Float = 0.0
            for i in x.indices {
                v = ProfileBeatMath.smoothStep(v, x[i], attack: attack, release: release, rate: rate)
                y[i] = v
            }
            return y
        }
        let bassRange = ProfileBeatMath.range(bassDB)
        let levelRange = ProfileBeatMath.range(levelDB)
        let bass = smooth(bassDB.map { ProfileBeatMath.normalized($0, bassRange) }, attack: 0.02, release: 0.18)
        self.bass = bass
        self.energy = smooth(levelDB.map { ProfileBeatMath.normalized($0, levelRange) }, attack: 0.05, release: 0.4)

        let onset = ProfileBeatMath.onsetEnvelope(flux, rate: rate)
        guard let lag = ProfileBeatMath.tempoLag(onset, rate: rate) else {
            return nil
        }
        let (period, phase) = ProfileBeatMath.combFit(onset, lag: lag)
        self.tempo = 60.0 * rate / period

        var beats: [Double] = []
        var strength: [Float] = []
        var x = phase
        while x < Double(onset.count - 1) {
            beats.append(x / rate)
            strength.append(min(max(ProfileBeatMath.at(onset, x), ProfileBeatMath.at(onset, x - 1), ProfileBeatMath.at(onset, x + 1)), 1.0))
            x += period
        }
        // The strong beat of each bar: the one of four with the most bass.
        var barPhase = 0
        var barBest: Float = -1.0
        for b in 0 ..< 4 {
            var s: Float = 0.0
            for i in stride(from: b, to: beats.count, by: 4) {
                s += bass[min(Int(beats[i] * rate), bass.count - 1)]
            }
            if s > barBest {
                barBest = s
                barPhase = b
            }
        }
        self.beats = beats
        self.accents = beats.indices.map { i in
            ProfileBeatMath.accent(isBarStart: i % 4 == barPhase, strength: strength[i])
        }
    }

    /// The music at `t` seconds into the track (`Analysis.sample`).
    public func sample(at t: Double) -> ProfileMusicPulse {
        var pulse = ProfileMusicPulse()
        let x = t * self.rate
        let i = Int(x)
        guard i >= 0, i + 1 < self.bass.count, !self.beats.isEmpty else {
            return pulse
        }
        let f = Float(x - Double(i))
        pulse.bass = Double(self.bass[i] * (1.0 - f) + self.bass[i + 1] * f)
        pulse.energy = Double(self.energy[i] * (1.0 - f) + self.energy[i + 1] * f)
        if t < self.beats[0] {
            return pulse
        }
        var lo = 0
        var hi = self.beats.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if self.beats[mid] <= t {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return ProfileBeatMath.pulse(at: t, bass: pulse.bass, energy: pulse.energy, beatTimes: self.beats, accents: self.accents, last: lo, step: Double(lo), period: 60.0 / self.tempo)
    }
}

/// The music analysed as it plays (the user's decision of 2026-11-13: no second decode of the track; the player hands
/// over its frames on demand, `MediaPlayer.audioFeatureEvents`). The player decodes ahead of what is heard, so the frames
/// arrive before their time. It keeps the last 24 s; every second it fits the tempo and the phase on the last 10 s.
/// - The grid stays continuous under the position: a fit within 4 % of the tempo moves the period and the phase only
///   30 % of the way, keeping the beat nearest the newest frame where it was; a different tempo is taken once two fits
///   agree on it.
/// - The bass and the energy are smoothed as the frames arrive, against a normalisation re-fitted each second and eased,
///   so they do not step.
/// - A jump in the stream's time (a seek, a new track) starts over.
public final class ProfileMusicLiveAnalysis {
    private struct Grid {
        var period: Double
        var anchor: Double
        var anchorIndex: Int
        var barPhase: Int

        func index(at t: Double) -> Int {
            return self.anchorIndex + Int(floor((t - self.anchor) / self.period + 1e-9))
        }

        func time(of k: Int) -> Double {
            return self.anchor + Double(k - self.anchorIndex) * self.period
        }
    }

    private static let keepSeconds = 24.0
    private static let windowSeconds = 10.0
    private static let interval = 1.0
    /// How far ahead of what is heard the player decodes (its buffer's lead).
    private static let lead = 2.0
    /// About 2.4 s: the least a fit reads (the whole-track analysis's 200 frames, and a margin).
    private static let minimumFrames = 210

    public let framesPerSecond: Double
    private var times: [Double] = []
    private var bassDB: [Float] = []
    private var levelDB: [Float] = []
    private var flux: [Float] = []
    /// The smoothed envelopes, from the first fit on (they need its normalisation).
    private var bass: [Float] = []
    private var energy: [Float] = []
    private var bassRange: (lo: Float, hi: Float)?
    private var levelRange: (lo: Float, hi: Float)?
    private var bassValue: Float = 0.0
    private var energyValue: Float = 0.0
    private var grid: Grid?
    private var pending: (period: Double, count: Int)?
    /// The last fit's onsets: the beats' strengths.
    private var onset: (start: Double, values: [Float])?
    private var lastFitTime = -Double.infinity

    public init(framesPerSecond: Double) {
        self.framesPerSecond = framesPerSecond
    }

    /// The tempo the grid keeps (bpm), once there is one.
    public var tempo: Double? {
        return self.grid.map { 60.0 / $0.period }
    }

    public func reset() {
        self.times.removeAll()
        self.bassDB.removeAll()
        self.levelDB.removeAll()
        self.flux.removeAll()
        self.bass.removeAll()
        self.energy.removeAll()
        self.bassRange = nil
        self.levelRange = nil
        self.bassValue = 0.0
        self.energyValue = 0.0
        self.grid = nil
        self.pending = nil
        self.onset = nil
        self.lastFitTime = -Double.infinity
    }

    /// The player's frames, in the stream's order.
    public func append(_ frames: [AudioFeatureFrame]) {
        let rate = self.framesPerSecond
        for frame in frames {
            if let last = self.times.last {
                let dt = frame.time - last
                if dt <= 0.5 / rate || dt > 0.25 {
                    self.reset()
                }
            }
            self.times.append(frame.time)
            self.bassDB.append(frame.bassDB)
            self.levelDB.append(frame.levelDB)
            self.flux.append(frame.flux)
            self.smoothPending()
        }
        // Keep the last 24 s, dropped in blocks.
        let keep = Int(ProfileMusicLiveAnalysis.keepSeconds * rate)
        if self.times.count > keep + 256 {
            let drop = self.times.count - keep
            self.times.removeFirst(drop)
            self.bassDB.removeFirst(drop)
            self.levelDB.removeFirst(drop)
            self.flux.removeFirst(drop)
            self.bass.removeFirst(min(drop, self.bass.count))
            self.energy.removeFirst(min(drop, self.energy.count))
        }
        if let last = self.times.last, last - self.lastFitTime >= ProfileMusicLiveAnalysis.interval, self.times.count >= ProfileMusicLiveAnalysis.minimumFrames {
            self.fit()
        }
    }

    /// Smooths the frames not smoothed yet, once a normalisation exists.
    private func smoothPending() {
        guard let bassRange = self.bassRange, let levelRange = self.levelRange else {
            return
        }
        let rate = self.framesPerSecond
        while self.bass.count < self.times.count {
            let i = self.bass.count
            self.bassValue = ProfileBeatMath.smoothStep(self.bassValue, ProfileBeatMath.normalized(self.bassDB[i], bassRange), attack: 0.02, release: 0.18, rate: rate)
            self.energyValue = ProfileBeatMath.smoothStep(self.energyValue, ProfileBeatMath.normalized(self.levelDB[i], levelRange), attack: 0.05, release: 0.4, rate: rate)
            self.bass.append(self.bassValue)
            self.energy.append(self.energyValue)
        }
    }

    private func fit() {
        let rate = self.framesPerSecond
        let end = self.times.count
        let start = max(0, end - Int(ProfileMusicLiveAnalysis.windowSeconds * rate))
        let now = self.times[end - 1]
        self.lastFitTime = now

        // The normalisation over everything kept, eased after the first.
        let bassRange = ProfileBeatMath.range(self.bassDB)
        let levelRange = ProfileBeatMath.range(self.levelDB)
        if let current = self.bassRange, let currentLevel = self.levelRange {
            self.bassRange = (current.lo + (bassRange.lo - current.lo) * 0.3, current.hi + (bassRange.hi - current.hi) * 0.3)
            self.levelRange = (currentLevel.lo + (levelRange.lo - currentLevel.lo) * 0.3, currentLevel.hi + (levelRange.hi - currentLevel.hi) * 0.3)
        } else {
            self.bassRange = bassRange
            self.levelRange = levelRange
            self.smoothPending()
        }

        let onset = ProfileBeatMath.onsetEnvelope(Array(self.flux[start ..< end]), rate: rate)
        let windowStart = self.times[start]
        self.onset = (windowStart, onset)
        guard let lag = ProfileBeatMath.tempoLag(onset, rate: rate) else {
            return
        }
        let (periodFrames, phaseFrames) = ProfileBeatMath.combFit(onset, lag: lag)
        let period = periodFrames / rate
        let anchor = windowStart + phaseFrames / rate
        // The player decodes about 2 s ahead of what is heard: the grid is kept continuous there, under the playhead, not
        // at the newest frame (the live beat review's M2).
        let isNew = self.grid == nil
        self.updateGrid(period: period, anchor: anchor, now: max(windowStart, now - ProfileMusicLiveAnalysis.lead))

        // The strong beat of each bar: the one of four with the most bass, over the window.
        if var grid = self.grid {
            var sums: [Float] = [0.0, 0.0, 0.0, 0.0]
            let first = grid.index(at: windowStart) + 1
            let last = grid.index(at: now)
            if first <= last {
                for k in first ... last {
                    if let i = self.frameIndex(at: grid.time(of: k)), i < self.bass.count {
                        sums[((k % 4) + 4) % 4] += self.bass[i]
                    }
                }
            }
            // The strong beat moves only for a clearly stronger one (15 %), so the accent does not hop between fits (M3).
            let best = sums.indices.max(by: { sums[$0] < sums[$1] }) ?? 0
            if isNew || sums[best] > sums[grid.barPhase] * 1.15 {
                grid.barPhase = best
            }
            self.grid = grid
        }
    }

    private func updateGrid(period: Double, anchor: Double, now: Double) {
        guard var grid = self.grid else {
            self.grid = Grid(period: period, anchor: anchor, anchorIndex: 0, barPhase: 0)
            self.pending = nil
            return
        }
        let k = grid.index(at: now)
        let beat = grid.time(of: k)
        if abs(period / grid.period - 1.0) < 0.04 {
            // The fit's beat nearest the grid's, and the grid moved 30 % of the way to it.
            let fitted = anchor + ((beat - anchor) / period).rounded() * period
            grid.period += (period - grid.period) * 0.3
            grid.anchor = beat + (fitted - beat) * 0.3
            grid.anchorIndex = k
            self.grid = grid
            self.pending = nil
        } else {
            if let pending = self.pending, abs(period / pending.period - 1.0) < 0.04 {
                self.pending = (period, pending.count + 1)
            } else {
                self.pending = (period, 1)
            }
            if let pending = self.pending, pending.count >= 2 {
                // A new tempo: the fit's grid from its beat at or before now, the count going on.
                let fitted = anchor + ((now - anchor) / period).rounded(.down) * period
                self.grid = Grid(period: period, anchor: fitted, anchorIndex: k, barPhase: grid.barPhase)
                self.pending = nil
            }
        }
    }

    /// The frame at or before `t`.
    private func frameIndex(at t: Double) -> Int? {
        guard let first = self.times.first, t >= first else {
            return nil
        }
        var lo = 0
        var hi = self.times.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if self.times[mid] <= t {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    private func strength(at t: Double) -> Float {
        guard let onset = self.onset else {
            return 0.5
        }
        let x = (t - onset.start) * self.framesPerSecond
        guard x >= 0.0, x < Double(onset.values.count - 1) else {
            return 0.5
        }
        return min(max(ProfileBeatMath.at(onset.values, x), ProfileBeatMath.at(onset.values, x - 1), ProfileBeatMath.at(onset.values, x + 1)), 1.0)
    }

    /// The music at `t` seconds into the stream; nil where nothing is known (before the first fit, outside the frames
    /// kept, before a seek's place has its own music).
    public func sample(at t: Double) -> ProfileMusicPulse? {
        guard let grid = self.grid, let i = self.frameIndex(at: t), i + 1 < self.bass.count else {
            return nil
        }
        let f = Float(min(max((t - self.times[i]) / max(self.times[i + 1] - self.times[i], 1e-6), 0.0), 1.0))
        let bass = Double(self.bass[i] * (1.0 - f) + self.bass[i + 1] * f)
        let energy = Double(self.energy[i] * (1.0 - f) + self.energy[i + 1] * f)
        let k = grid.index(at: t)
        let first = self.times[0]
        // The beat at or before `t` and the two before it, while they are in the music kept.
        var beatTimes: [Double] = []
        var accents: [Float] = []
        for j in (k - 2) ... k {
            let time = grid.time(of: j)
            if time < first {
                continue
            }
            beatTimes.append(time)
            accents.append(ProfileBeatMath.accent(isBarStart: ((j % 4) + 4) % 4 == grid.barPhase, strength: self.strength(at: time)))
        }
        if beatTimes.isEmpty {
            var pulse = ProfileMusicPulse()
            pulse.bass = bass
            pulse.energy = energy
            return pulse
        }
        return ProfileBeatMath.pulse(at: t, bass: bass, energy: energy, beatTimes: beatTimes, accents: accents, last: beatTimes.count - 1, step: Double(k), period: grid.period)
    }
}

import XCTest
@testable import ProfileMusicAnalysis
import AudioFeatureExtraction

/// The beat analysis (slice 8c, F §6.5): the prototype's `Analysis` (`Music.swift:300-506`), ported.
final class ProfileMusicAnalysisTests: XCTestCase {
    /// A click track: a 20 ms burst of low tone and noise every `period` seconds, over a quiet hum.
    private func clickTrack(seconds: Double, bpm: Double, sampleRate: Double = 44100.0) -> [Float] {
        let count = Int(seconds * sampleRate)
        var samples = [Float](repeating: 0.0, count: count)
        let period = 60.0 / bpm
        var seed: UInt64 = 1
        for i in 0 ..< count {
            let t = Double(i) / sampleRate
            samples[i] = Float(0.02 * sin(2.0 * .pi * 220.0 * t))
            let since = t.truncatingRemainder(dividingBy: period)
            if since < 0.02 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let noise = Double(seed >> 11) / Double(UInt64(1) << 53) - 0.5
                let envelope = 1.0 - since / 0.02
                samples[i] += Float(envelope * (0.8 * sin(2.0 * .pi * 80.0 * t) + 0.4 * noise))
            }
        }
        return samples
    }

    /// 120 bpm in, 120 bpm out: the beats half a second apart.
    func test_clickTrack_120bpm() {
        guard let analysis = ProfileMusicAnalysis(samples: self.clickTrack(seconds: 30.0, bpm: 120.0), sampleRate: 44100.0) else {
            return XCTFail("no analysis")
        }
        XCTAssertEqual(analysis.tempo, 120.0, accuracy: 2.0)
        XCTAssertGreaterThan(analysis.beats.count, 50)
        for i in 1 ..< min(analysis.beats.count, 20) {
            XCTAssertEqual(analysis.beats[i] - analysis.beats[i - 1], 0.5, accuracy: 0.02)
        }
    }

    /// Too short to analyse (under 200 frames, about 2.3 s at 44.1 kHz): none.
    func test_short_isNil() {
        XCTAssertNil(ProfileMusicAnalysis(samples: [Float](repeating: 0.0, count: 44100), sampleRate: 44100.0))
    }

    /// Just after a beat the pulse rises over 80 ms, then decays; the last beats are remembered, at most three.
    func test_sample_beatShape() {
        guard let analysis = ProfileMusicAnalysis(samples: self.clickTrack(seconds: 30.0, bpm: 120.0), sampleRate: 44100.0), analysis.beats.count > 10 else {
            return XCTFail("no analysis")
        }
        let beat = analysis.beats[8]
        let early = analysis.sample(at: beat + 0.02)
        let peak = analysis.sample(at: beat + 0.08)
        let late = analysis.sample(at: beat + 0.4)
        XCTAssertGreaterThan(peak.beat, early.beat)
        XCTAssertGreaterThan(peak.beat, late.beat)
        XCTAssertEqual(peak.since, 0.08, accuracy: 0.03)
        XCTAssertEqual(peak.recent.count, 3)
        XCTAssertLessThanOrEqual(peak.bass, 1.0)
        XCTAssertGreaterThanOrEqual(peak.energy, 0.0)
    }

    /// The player's 16-bit stereo PCM fed in uneven chunks (its frames) gives the whole mono array's frames, stamped with
    /// the stream's time: no stream is held (the extractor keeps less than a frame plus a block).
    func test_extractor_int16StereoChunks_matchWholeArray() {
        let floats = self.clickTrack(seconds: 20.0, bpm: 120.0)
        let pcm = floats.map { Int16(max(-32768.0, min(32767.0, ($0 * 32768.0).rounded()))) }
        let quantized = pcm.map { Float($0) / 32768.0 }
        guard let whole = AudioFeatureExtractor(sampleRate: 44100.0), let chunked = AudioFeatureExtractor(sampleRate: 44100.0) else {
            return XCTFail("no extractor")
        }
        let wholeFrames = quantized.withUnsafeBufferPointer { whole.append($0) }
        // The same samples as identical left and right channels.
        var stereo = [Int16](repeating: 0, count: pcm.count * 2)
        for i in pcm.indices {
            stereo[i * 2] = pcm[i]
            stereo[i * 2 + 1] = pcm[i]
        }
        chunked.reset(at: 0.0)
        let sizes = [1152, 4096, 333, 2048, 7000, 1]
        var frames: [AudioFeatureFrame] = []
        var start = 0
        var index = 0
        while start < pcm.count {
            let end = min(pcm.count, start + sizes[index % sizes.count])
            frames.append(contentsOf: stereo[start * 2 ..< end * 2].withUnsafeBufferPointer { chunked.append(int16: $0, channels: 2) })
            start = end
            index += 1
        }
        XCTAssertEqual(frames.count, wholeFrames.count)
        for (a, b) in zip(frames, wholeFrames) {
            XCTAssertEqual(a.time, b.time, accuracy: 1e-9)
            XCTAssertEqual(a.bassDB, b.bassDB, accuracy: 1e-3)
            XCTAssertEqual(a.levelDB, b.levelDB, accuracy: 1e-3)
            XCTAssertEqual(a.flux, b.flux, accuracy: 1e-3)
        }
        XCTAssertEqual(frames[100].time, 100.0 * 512.0 / 44100.0, accuracy: 1e-9)
        XCTAssertLessThan(chunked.bufferedSampleCount, 2048 + 7000 + 65536)
    }

    /// The analysis covers the music it read, not past it: a decode cut short (a cap, a reading error) leaves the rest
    /// of the track without a club, not with a still one (8c review I1).
    func test_duration_coversOnlyTheAnalysedSpan() {
        guard let analysis = ProfileMusicAnalysis(samples: self.clickTrack(seconds: 30.0, bpm: 120.0), sampleRate: 44100.0) else {
            XCTFail("no analysis")
            return
        }
        XCTAssertEqual(analysis.duration, 30.0, accuracy: 0.1)
        XCTAssertTrue(analysis.covers(0.0))
        XCTAssertTrue(analysis.covers(29.5))
        XCTAssertFalse(analysis.covers(analysis.duration + 0.5))
        // The track's first moments less the output latency (AirPods: about 0.2 s) are before zero: still the track's,
        // or a replayed track never brings the club in (8c fix-wave review N1).
        XCTAssertTrue(analysis.covers(-0.3))
        XCTAssertFalse(analysis.covers(-1.5))
    }

    // MARK: Live (the player's frames as it plays, the user's decision of 2026-11-13)

    /// The click track's frames, as the player's tap delivers them: from `start` seconds, `chunk` seconds at a time.
    private func liveFrames(_ samples: [Float], sampleRate: Double = 44100.0, startTime: Double = 0.0) -> [AudioFeatureFrame] {
        guard let extractor = AudioFeatureExtractor(sampleRate: sampleRate) else {
            return []
        }
        extractor.reset(at: startTime)
        return samples.withUnsafeBufferPointer { extractor.append($0) }
    }

    /// A click track whose tempo changes: `bpm` for each segment's seconds.
    private func clickTrack(segments: [(seconds: Double, bpm: Double)], sampleRate: Double = 44100.0) -> [Float] {
        var result: [Float] = []
        for segment in segments {
            result.append(contentsOf: self.clickTrack(seconds: segment.seconds, bpm: segment.bpm, sampleRate: sampleRate))
        }
        return result
    }

    /// Feeds `frames` half a second at a time; after each step, `probe` sees the analysis and the newest frame's time.
    private func feed(_ live: ProfileMusicLiveAnalysis, _ frames: [AudioFeatureFrame], probe: (Double) -> Void) {
        let step = 43
        var i = 0
        while i < frames.count {
            let end = min(frames.count, i + step)
            live.append(Array(frames[i ..< end]))
            probe(frames[end - 1].time)
            i = end
        }
    }

    /// A steady 120 bpm: the grid under the playing position (2 s behind the newest frame, the player's lead) stays put
    /// across the re-analyses: every beat seen lies on one 0.5 s grid within 15 ms, and the tempo reads 120.
    func test_live_steadyClick_gridHolds() {
        let frames = self.liveFrames(self.clickTrack(seconds: 40.0, bpm: 120.0))
        let live = ProfileMusicLiveAnalysis(framesPerSecond: 44100.0 / 512.0)
        var beatTimes: [Double] = []
        self.feed(live, frames) { newest in
            let position = newest - 2.0
            guard newest > 6.0, let pulse = live.sample(at: position) else {
                return
            }
            beatTimes.append(position - pulse.since)
        }
        XCTAssertGreaterThan(beatTimes.count, 50)
        XCTAssertEqual(live.tempo ?? 0.0, 120.0, accuracy: 2.0)
        let first = beatTimes[0]
        for beat in beatTimes {
            let k = ((beat - first) / 0.5).rounded()
            XCTAssertEqual(beat - first, k * 0.5, accuracy: 0.015, "beat at \(beat)")
        }
    }

    /// Nothing is known before the analysis has 2.4 s of music; then the position is covered up to the newest frame.
    func test_live_startsAfterEnoughMusic() {
        let frames = self.liveFrames(self.clickTrack(seconds: 10.0, bpm: 120.0))
        let live = ProfileMusicLiveAnalysis(framesPerSecond: 44100.0 / 512.0)
        live.append(Array(frames[0 ..< 100]))
        XCTAssertNil(live.sample(at: 0.5))
        live.append(Array(frames[100...]))
        XCTAssertNotNil(live.sample(at: 5.0))
        XCTAssertNil(live.sample(at: 20.0))
    }

    /// A seek (the stream's time jumps) starts over: the old grid is gone until the new place has its own music.
    func test_live_seekStartsOver() {
        let live = ProfileMusicLiveAnalysis(framesPerSecond: 44100.0 / 512.0)
        live.append(self.liveFrames(self.clickTrack(seconds: 15.0, bpm: 120.0)))
        XCTAssertNotNil(live.sample(at: 10.0))
        let later = self.liveFrames(self.clickTrack(seconds: 1.0, bpm: 100.0), startTime: 60.0)
        live.append(later)
        XCTAssertNil(live.sample(at: 10.0))
        XCTAssertNil(live.sample(at: 60.5))
        live.append(self.liveFrames(self.clickTrack(seconds: 9.0, bpm: 100.0), startTime: 61.0))
        XCTAssertNotNil(live.sample(at: 66.0))
        XCTAssertEqual(live.tempo ?? 0.0, 100.0, accuracy: 3.0)
    }

    /// A change of tempo is taken once two re-analyses agree on it.
    func test_live_tempoChange() {
        let frames = self.liveFrames(self.clickTrack(segments: [(20.0, 120.0), (20.0, 100.0)]))
        let live = ProfileMusicLiveAnalysis(framesPerSecond: 44100.0 / 512.0)
        var tempoAt18 = 0.0
        self.feed(live, frames) { newest in
            if abs(newest - 18.0) < 0.3 {
                tempoAt18 = live.tempo ?? 0.0
            }
        }
        XCTAssertEqual(tempoAt18, 120.0, accuracy: 2.0)
        XCTAssertEqual(live.tempo ?? 0.0, 100.0, accuracy: 2.0)
    }

    /// The bass under a steady beat does not step when the normalisation is re-fitted: 60 ms after each click (the clicks
    /// are every 0.5 s exactly), read at the playing position as the frames arrive, it stays within 0.08 of the last.
    func test_live_bassHasNoSteps() {
        let frames = self.liveFrames(self.clickTrack(seconds: 30.0, bpm: 120.0))
        let live = ProfileMusicLiveAnalysis(framesPerSecond: 44100.0 / 512.0)
        var values: [Double] = []
        var nextClick = 8.0
        self.feed(live, frames) { newest in
            while nextClick + 0.06 <= newest - 1.0 {
                if let pulse = live.sample(at: nextClick + 0.06) {
                    values.append(pulse.bass)
                }
                nextClick += 0.5
            }
        }
        XCTAssertGreaterThan(values.count, 30)
        for i in 1 ..< values.count {
            XCTAssertEqual(values[i], values[i - 1], accuracy: 0.08, "click \(i)")
        }
    }
}

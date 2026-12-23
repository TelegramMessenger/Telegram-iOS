import Foundation
import Accelerate

/// One analysis frame of an audio stream: the power of the bass (30-160 Hz) and of the whole band up to 9 kHz in dB, and
/// the spectral flux (the rise of the log magnitudes since the previous frame), at `time` seconds into the stream (the
/// frame's first sample).
public struct AudioFeatureFrame: Equatable {
    public var time: Double
    public var bassDB: Float
    public var levelDB: Float
    public var flux: Float

    public init(time: Double, bassDB: Float, levelDB: Float, flux: Float) {
        self.time = time
        self.bassDB = bassDB
        self.levelDB = levelDB
        self.flux = flux
    }
}

/// An audio stream's frames as it goes (the profile's beat analysis, `Music.swift:330-366`): an FFT of 2048 with a hop of
/// 512 (86 frames a second at 44.1 kHz). Samples go through the frames as they arrive: only less than a frame of them is
/// kept, never the stream. A seek or a new stream starts it over (`reset(at:)`).
public final class AudioFeatureExtractor {
    public static let frameLength = 2048
    public static let hop = 512
    private static let half = 1024

    public let sampleRate: Double
    /// Frames a second.
    public var framesPerSecond: Double {
        return self.sampleRate / Double(AudioFeatureExtractor.hop)
    }

    private let fft: FFTSetup
    private let bassBins: ClosedRange<Int>
    private let topBin: Int
    private var window = [Float](repeating: 0.0, count: AudioFeatureExtractor.frameLength)
    private var frame = [Float](repeating: 0.0, count: AudioFeatureExtractor.frameLength)
    private var real = [Float](repeating: 0.0, count: AudioFeatureExtractor.half)
    private var imag = [Float](repeating: 0.0, count: AudioFeatureExtractor.half)
    private var mags = [Float](repeating: 0.0, count: AudioFeatureExtractor.half)
    private var previous = [Float](repeating: 0.0, count: AudioFeatureExtractor.half)
    /// Samples not yet past every frame that reads them; `consumed` of them are behind the next frame's start.
    private var pending: [Float] = []
    private var consumed = 0
    private var converted: [Float] = []
    private var mixed: [Float] = []
    /// The stream's time at `pending[0]`.
    private var pendingStartTime: Double = 0.0

    /// The samples held now (a bound on memory, for the tests).
    public var bufferedSampleCount: Int {
        return self.pending.count
    }

    /// The stream time the next sample continues from.
    public var nextSampleTime: Double {
        return self.pendingStartTime + Double(self.pending.count) / self.sampleRate
    }

    public init?(sampleRate: Double) {
        guard sampleRate > 0.0, let fft = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2)) else {
            return nil
        }
        self.fft = fft
        self.sampleRate = sampleRate
        let binHz = sampleRate / Double(AudioFeatureExtractor.frameLength)
        self.bassBins = max(Int(30.0 / binHz), 1) ... max(Int(160.0 / binHz), 2)
        self.topBin = min(Int(9000.0 / binHz), AudioFeatureExtractor.half - 1)
        vDSP_hann_window(&self.window, vDSP_Length(AudioFeatureExtractor.frameLength), Int32(vDSP_HANN_NORM))
    }

    deinit {
        vDSP_destroy_fftsetup(self.fft)
    }

    /// Starts over at `time`: the samples held and the previous spectrum are dropped.
    public func reset(at time: Double) {
        self.pending.removeAll(keepingCapacity: true)
        self.consumed = 0
        self.pendingStartTime = time
        for i in self.previous.indices {
            self.previous[i] = 0.0
        }
    }

    /// Signed 16-bit samples, `channels` interleaved (mixed to mono), scaled to ±1.
    public func append(int16 samples: UnsafeBufferPointer<Int16>, channels: Int) -> [AudioFeatureFrame] {
        guard let base = samples.baseAddress, channels > 0 else {
            return []
        }
        let count = samples.count / channels
        if count == 0 {
            return []
        }
        if self.converted.count < samples.count {
            self.converted = [Float](repeating: 0.0, count: samples.count)
        }
        if self.mixed.count < count {
            self.mixed = [Float](repeating: 0.0, count: count)
        }
        var scale: Float = 1.0 / (32768.0 * Float(channels))
        self.converted.withUnsafeMutableBufferPointer { out in
            vDSP_vflt16(base, 1, out.baseAddress!, 1, vDSP_Length(samples.count))
        }
        self.mixed.withUnsafeMutableBufferPointer { mixed in
            self.converted.withUnsafeBufferPointer { converted in
                // The channels summed (a strided add per channel), then scaled once.
                vDSP_vclr(mixed.baseAddress!, 1, vDSP_Length(count))
                for channel in 0 ..< channels {
                    vDSP_vadd(converted.baseAddress! + channel, vDSP_Stride(channels), mixed.baseAddress!, 1, mixed.baseAddress!, 1, vDSP_Length(count))
                }
                vDSP_vsmul(mixed.baseAddress!, 1, &scale, mixed.baseAddress!, 1, vDSP_Length(count))
            }
        }
        let frames = self.mixed.withUnsafeBufferPointer { mixed in
            return self.append(UnsafeBufferPointer(rebasing: mixed[0 ..< count]))
        }
        // A large one-off (a player's held audio, about 2 s) does not keep its conversion buffers for the stream's life.
        if self.converted.count > 65536 {
            self.converted = []
            self.mixed = []
        }
        return frames
    }

    /// Mono samples continuing the stream; the frames they complete.
    public func append(_ samples: UnsafeBufferPointer<Float>) -> [AudioFeatureFrame] {
        self.pending.append(contentsOf: samples)
        let n = AudioFeatureExtractor.frameLength
        var frames: [AudioFeatureFrame] = []
        while self.consumed + n <= self.pending.count {
            let time = self.pendingStartTime + Double(self.consumed) / self.sampleRate
            let features = self.pending.withUnsafeBufferPointer { p in
                return self.process(p.baseAddress! + self.consumed)
            }
            frames.append(AudioFeatureFrame(time: time, bassDB: features.bassDB, levelDB: features.levelDB, flux: features.flux))
            self.consumed += AudioFeatureExtractor.hop
        }
        // Drop what every frame is past, in blocks, so the buffer stays under a frame plus a block.
        if self.consumed >= 65536 {
            self.pending.removeFirst(self.consumed)
            self.pendingStartTime += Double(self.consumed) / self.sampleRate
            self.consumed = 0
        }
        return frames
    }

    /// One frame's features (`Music.swift:330-366`): the bass and the level in dB, the spectral flux.
    private func process(_ samples: UnsafePointer<Float>) -> (bassDB: Float, levelDB: Float, flux: Float) {
        let n = AudioFeatureExtractor.frameLength
        let half = AudioFeatureExtractor.half
        vDSP_vmul(samples, 1, self.window, 1, &self.frame, 1, vDSP_Length(n))
        let fft = self.fft
        self.real.withUnsafeMutableBufferPointer { r in
            self.imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                self.frame.withUnsafeBufferPointer { f in
                    f.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, 11, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &self.mags, 1, vDSP_Length(half))
            }
        }
        var low: Float = 0.0
        var all: Float = 0.0
        var rise: Float = 0.0
        for k in 1 ... self.topBin {
            let m = self.mags[k]
            let power = m * m
            all += power
            if self.bassBins.contains(k) {
                low += power
            }
            let l = log1pf(m)
            rise += max(0.0, l - self.previous[k])
            self.previous[k] = l
        }
        return (10.0 * log10f(low + 1e-6), 10.0 * log10f(all + 1e-6), rise)
    }
}

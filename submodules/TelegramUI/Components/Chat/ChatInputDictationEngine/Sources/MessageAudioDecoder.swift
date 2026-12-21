import Foundation
import AVFoundation

/// A message's audio as the models hear it: 16 kHz mono floats in -1...1, from the audio track of anything
/// `AVAudioFile` reads (a video message's `.mp4`, a `.wav`), or from a voice message's samples as FFmpeg decodes its Opus
/// (`decode(pcm16:sampleRate:)`). `AVAudioFile`, not `AVAssetReader`, whose synchronous API the macOS 27 SDK deprecates
/// (the host tests build for it, with warnings as errors). Blocks the caller: call it off the main thread.
public enum MessageAudioDecoder {
    public static let sampleRate = 16000

    /// `data`: mono signed 16-bit samples at `sampleRate` (FFmpeg's decoding of a voice message's Opus, 48 kHz), resampled
    /// in memory by the converter the file path uses: no AAC file between (`convertOpusToAAC`'s round trip was ~300 ms of
    /// a 95 s message's 400 on the iPhone Duo, 2026-12-03). Nil when there are no samples.
    public static func decode(pcm16 data: Data, sampleRate: Double) -> [Float]? {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0, let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else {
            return nil
        }
        return data.withUnsafeBytes { raw -> [Float]? in
            let pcm = raw.bindMemory(to: Int16.self)
            var position = 0
            return MessageAudioDecoder.convert(from: source, length: Int64(count), atEnd: {
                return position >= count
            }, read: { buffer, frames in
                let taken = min(Int(frames), count - position)
                guard taken > 0, let channel = buffer.floatChannelData?[0] else {
                    buffer.frameLength = 0
                    return
                }
                // As `AVAudioFile` reads 16-bit samples into floats.
                for i in 0 ..< taken {
                    channel[i] = Float(pcm[position + i]) / 32768.0
                }
                buffer.frameLength = AVAudioFrameCount(taken)
                position += taken
            })
        }
    }

    /// Nil when the file has no readable audio.
    public static func decode(url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url) else {
            return nil
        }
        return MessageAudioDecoder.convert(from: file.processingFormat, length: file.length, atEnd: {
            // Reading at the end throws rather than returning no frames.
            return file.framePosition >= file.length
        }, read: { buffer, frames in
            try file.read(into: buffer, frameCount: frames)
        })
    }

    /// The source's frames, `read` a second's worth at a time into a buffer of `source`'s format until `atEnd` (or a read
    /// of none), converted to 16 kHz mono floats. Nil when a read throws or nothing comes out.
    private static func convert(from source: AVAudioFormat, length: Int64, atEnd: () -> Bool, read: (AVAudioPCMBuffer, AVAudioFrameCount) throws -> Void) -> [Float]? {
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(MessageAudioDecoder.sampleRate), channels: 1, interleaved: false), let converter = AVAudioConverter(from: source, to: target) else {
            return nil
        }
        converter.downmix = true
        let chunk = AVAudioFrameCount(max(1.0, source.sampleRate))
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: chunk) else {
            return nil
        }
        let outputCapacity = AVAudioFrameCount(Double(chunk) * target.sampleRate / source.sampleRate) + 4096
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outputCapacity) else {
            return nil
        }
        // Sized from the source's length up front (a little over, for the converter's tail): grown as it fills, the
        // buffer doubled, and a long message held up to twice its samples at once (a 20-minute one is 73 MB).
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(max(length, 0)) * target.sampleRate / source.sampleRate) + Int(outputCapacity))
        var ended = false
        var failed = false
        while true {
            output.frameLength = 0
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                if ended || atEnd() {
                    ended = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try read(input, chunk)
                } catch {
                    failed = true
                    ended = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                if input.frameLength == 0 {
                    ended = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return input
            }
            if status == .error || failed {
                return nil
            }
            if let data = output.floatChannelData?[0], output.frameLength > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
            }
            if status == .endOfStream || (status == .inputRanDry && ended) {
                break
            }
        }
        return samples.isEmpty ? nil : samples
    }
}

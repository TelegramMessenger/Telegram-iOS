import Foundation
import AVFoundation

/// A message's audio as the models hear it: 16 kHz mono floats in -1...1, from the audio track of anything
/// `AVAudioFile` reads (an `.m4a` that a voice message's Opus was converted to, a video message's `.mp4`, a `.wav`).
/// `AVAudioFile`, not `AVAssetReader`, whose synchronous API the macOS 27 SDK deprecates (the host tests build for it,
/// with warnings as errors). Blocks the caller: call it off the main thread.
public enum MessageAudioDecoder {
    public static let sampleRate = 16000

    /// Nil when the file has no readable audio.
    public static func decode(url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url) else {
            return nil
        }
        let source = file.processingFormat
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
        // Sized from the file's length up front (a little over, for the converter's tail): grown as it fills, the buffer
        // doubled, and a long message held up to twice its samples at once (a 20-minute one is 73 MB).
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(max(file.length, 0)) * target.sampleRate / source.sampleRate) + Int(outputCapacity))
        var ended = false
        var failed = false
        while true {
            output.frameLength = 0
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                // Reading at the end throws rather than returning no frames.
                if ended || file.framePosition >= file.length {
                    ended = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try file.read(into: input, frameCount: chunk)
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

import Foundation
import CoreMedia

/// The audio of `range` (seconds) of a media file as 16 kHz mono samples in -1...1, sample 0 at the range's start and
/// silence where the file has no audio. `read` gives the file's bytes, waiting for them: only those the audio needs are
/// asked for (FFmpeg skips the video's). Nil when the file has no audio it can read, or `read` gives up before any.
public func ffmpegReadAudioSamples(size: Int64, read: @escaping (Range<Int64>) -> Data?, range: Range<Double>, isCancelled: () -> Bool) -> [Float]? {
    let sampleRate = 16000.0
    guard let reader = FFMpegFileReader(
        source: .custom(size: size, read: read),
        useHardwareAcceleration: false,
        selectedStream: .mediaType(.audio),
        // A little earlier: the decoder's first frames after a seek are incomplete.
        seek: .direct(position: max(0.0, range.lowerBound - 0.2)),
        maxReadablePts: nil,
        ignoreEditList: false,
        probeOnlySelectedMediaType: true,
        audioOutput: (sampleRate: Int(sampleRate), channelCount: 1)
    ) else {
        return nil
    }
    let count = max(0, Int(((range.upperBound - range.lowerBound) * sampleRate).rounded()))
    var samples = [Float](repeating: 0.0, count: count)
    var hasAudio = false
    var expectedIndex: Int?
    outer: while !isCancelled() {
        switch reader.readFrame() {
        case let .frame(frame):
            guard let blockBuffer = CMSampleBufferGetDataBuffer(frame.sampleBuffer) else {
                continue outer
            }
            let position = frame.position.seconds
            guard position.isFinite else {
                continue outer
            }
            hasAudio = true
            if position >= range.upperBound {
                break outer
            }
            var index = Int(((position - range.lowerBound) * sampleRate).rounded())
            // Contiguous frames stay contiguous: the rounding of their times would leave or overlap a sample.
            if let expectedIndex, abs(expectedIndex - index) <= 32 {
                index = expectedIndex
            }
            let frameCount = CMBlockBufferGetDataLength(blockBuffer) / 2
            var data = [Int16](repeating: 0, count: frameCount)
            let status = data.withUnsafeMutableBytes { bytes -> OSStatus in
                guard let baseAddress = bytes.baseAddress else {
                    return noErr
                }
                return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: frameCount * 2, destination: baseAddress)
            }
            if status == noErr {
                for i in max(0, -index) ..< max(max(0, -index), min(frameCount, count - index)) {
                    samples[index + i] = Float(data[i]) / 32768.0
                }
            }
            expectedIndex = index + frameCount
        case .waitingForMoreData, .endOfStream, .error:
            break outer
        }
    }
    if isCancelled() || !hasAudio {
        return nil
    }
    return samples
}

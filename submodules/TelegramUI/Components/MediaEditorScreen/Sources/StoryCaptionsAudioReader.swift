import Foundation
import AVFoundation
import SwiftSignalKit

private final class StoryCaptionsAudioReaderState: @unchecked Sendable {
    private let lock = NSLock()
    private var reader: AVAssetReader?
    private var cancelled = false

    func set(_ reader: AVAssetReader) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.cancelled {
            return false
        }
        self.reader = reader
        return true
    }

    var isCancelled: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cancelled
    }

    func cancel() {
        self.lock.lock()
        self.cancelled = true
        let reader = self.reader
        self.reader = nil
        self.lock.unlock()
        reader?.cancelReading()
    }
}

/// The first audio track of `asset` as 16 kHz mono Float32 samples (what tinyasr takes), at most `maxDuration` seconds
/// from the start. Nil when the asset has no audio track or reading fails. Read on a background queue; disposal cancels
/// the reader.
func storyCaptionsReadAudio(asset: AVAsset, maxDuration: Double) -> Signal<[Float]?, NoError> {
    return Signal { subscriber in
        let state = StoryCaptionsAudioReaderState()
        DispatchQueue.global(qos: .userInitiated).async {
            let samples = storyCaptionsReadAudioSync(asset: asset, maxDuration: maxDuration, state: state)
            if state.isCancelled {
                return
            }
            subscriber.putNext(samples)
            subscriber.putCompletion()
        }
        return ActionDisposable {
            state.cancel()
        }
    }
}

private func storyCaptionsReadAudioSync(asset: AVAsset, maxDuration: Double, state: StoryCaptionsAudioReaderState) -> [Float]? {
    guard let track = asset.tracks(withMediaType: .audio).first else {
        return nil
    }
    guard let reader = try? AVAssetReader(asset: asset) else {
        return nil
    }
    let duration = asset.duration.seconds
    if duration.isFinite && duration > maxDuration {
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxDuration, preferredTimescale: 1000))
    }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16000.0,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: true
    ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
        return nil
    }
    reader.add(output)
    guard state.set(reader) else {
        return nil
    }
    guard reader.startReading() else {
        return nil
    }

    let maxCount = Int(maxDuration * 16000.0)
    var samples: [Float] = []
    samples.reserveCapacity(min(maxCount, Int((duration.isFinite ? duration : maxDuration) * 16000.0)))
    while !state.isCancelled, let sampleBuffer = output.copyNextSampleBuffer() {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            continue
        }
        let length = CMBlockBufferGetDataLength(blockBuffer)
        let count = length / MemoryLayout<Float>.size
        if count == 0 {
            continue
        }
        var chunk = [Float](repeating: 0.0, count: count)
        let status = chunk.withUnsafeMutableBytes { bytes -> OSStatus in
            return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: bytes.baseAddress!)
        }
        if status != kCMBlockBufferNoErr {
            continue
        }
        samples.append(contentsOf: chunk)
        if samples.count >= maxCount {
            samples.removeLast(samples.count - maxCount)
            break
        }
    }
    if state.isCancelled {
        return nil
    }
    if reader.status == .failed {
        return nil
    }
    if reader.status == .reading {
        reader.cancelReading()
    }
    return samples
}

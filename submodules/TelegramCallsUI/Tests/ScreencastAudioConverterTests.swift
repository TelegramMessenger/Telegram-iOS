import Foundation
import XCTest
import AudioToolbox
import CoreMedia
import TelegramVoip

/// Pins `ScreencastAudioConverter`: whatever linear PCM the capture delivers becomes the
/// 48 kHz mono signed 16-bit stream `addExternalAudioData` takes.
final class ScreencastAudioConverterTests: XCTestCase {
    func testFloat32NonInterleavedStereo48kBecomesMonoS16() {
        let converter = ScreencastAudioConverter()
        let frames = 480
        let left = [Float](repeating: 0.5, count: frames)
        let right = [Float](repeating: 0.5, count: frames)
        let sampleBuffer = makeFloat32NonInterleavedSampleBuffer(channels: [left, right], sampleRate: 48000.0)

        guard let output = converter.convert(sampleBuffer: sampleBuffer) else {
            XCTFail("no output")
            return
        }
        XCTAssertEqual(output.count, frames * 2)
        let expected = Int(Int16(0.5 * 32767.0))
        let samples = int16Samples(output)
        for sample in samples {
            XCTAssertLessThanOrEqual(abs(Int(sample) - expected), 2)
        }
    }

    /// Mono must carry both channels: left 0.6 and right 0.2 give 0.4 (their mean), not 0.6 (the left
    /// channel alone) and not 0.8 (their sum).
    func testStereoIsDownmixedFromBothChannels() {
        let converter = ScreencastAudioConverter()
        let frames = 480
        let left = [Float](repeating: 0.6, count: frames)
        let right = [Float](repeating: 0.2, count: frames)
        let sampleBuffer = makeFloat32NonInterleavedSampleBuffer(channels: [left, right], sampleRate: 48000.0)

        guard let output = converter.convert(sampleBuffer: sampleBuffer) else {
            XCTFail("no output")
            return
        }
        XCTAssertEqual(output.count, frames * 2)
        let expected = Int(0.4 * 32767.0)
        let samples = int16Samples(output)
        XCTAssertLessThanOrEqual(abs(Int(samples[samples.count / 2]) - expected), 40, "got \(samples[samples.count / 2]), the mean of both channels is \(expected)")
    }

    /// Interleaved big-endian signed 16-bit stereo at 44.1 kHz (a layout other capture paths deliver):
    /// resampled to 48 kHz, byte order converted, both channels mixed.
    func testInterleavedBigEndianInt16Stereo44100BecomesMono48k() {
        let converter = ScreencastAudioConverter()
        let left: Int16 = 12000
        let right: Int16 = 4000
        var totalFrames = 0
        var lastSamples: [Int16] = []
        for _ in 0 ..< 10 {
            var interleaved: [Int16] = []
            for _ in 0 ..< 441 {
                interleaved.append(left.bigEndian)
                interleaved.append(right.bigEndian)
            }
            let sampleBuffer = makeInt16InterleavedSampleBuffer(samples: interleaved, channelCount: 2, sampleRate: 44100.0, flags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsPacked)
            if let output = converter.convert(sampleBuffer: sampleBuffer) {
                totalFrames += output.count / 2
                lastSamples = int16Samples(output)
            }
        }
        XCTAssertLessThanOrEqual(abs(totalFrames - 4800), 2, "got \(totalFrames) frames")
        XCTAssertFalse(lastSamples.isEmpty)
        let expected = (Int(left) + Int(right)) / 2
        for sample in lastSamples {
            XCTAssertLessThanOrEqual(abs(Int(sample) - expected), 40, "got \(sample), expected \(expected)")
        }
    }

    func testInt16Mono44100IsResampledTo48k() {
        let converter = ScreencastAudioConverter()
        var totalFrames = 0
        for bufferIndex in 0 ..< 10 {
            let samples = (0 ..< 441).map { i -> Int16 in
                return Int16(truncatingIfNeeded: (bufferIndex * 441 + i) % 1000)
            }
            let sampleBuffer = makeInt16InterleavedSampleBuffer(samples: samples, channelCount: 1, sampleRate: 44100.0)
            if let output = converter.convert(sampleBuffer: sampleBuffer) {
                totalFrames += output.count / 2
            }
        }
        XCTAssertLessThanOrEqual(abs(totalFrames - 4800), 2, "got \(totalFrames) frames")
    }

    /// A 440 Hz sine split into ten 44.1 kHz buffers must come out as one smooth 48 kHz sine: a
    /// converter that loses its resampler state between buffers filters each one on its own and
    /// leaves a jump at every boundary.
    func testResamplingIsContinuousAcrossBuffers() {
        let converter = ScreencastAudioConverter()
        let amplitude = 0.5 * 32767.0
        let frequency = 440.0
        var output: [Int16] = []
        for bufferIndex in 0 ..< 10 {
            let samples = (0 ..< 441).map { i -> Int16 in
                let t = Double(bufferIndex * 441 + i) / 44100.0
                return Int16(amplitude * sin(2.0 * Double.pi * frequency * t))
            }
            let sampleBuffer = makeInt16InterleavedSampleBuffer(samples: samples, channelCount: 1, sampleRate: 44100.0)
            if let data = converter.convert(sampleBuffer: sampleBuffer) {
                output.append(contentsOf: int16Samples(data))
            }
        }
        XCTAssertGreaterThan(output.count, 4000)
        let maximumStep = 2.0 * Double.pi * frequency / 48000.0 * amplitude
        var largestStep = 0
        for i in 65 ..< output.count {
            largestStep = max(largestStep, abs(Int(output[i]) - Int(output[i - 1])))
        }
        XCTAssertLessThanOrEqual(Double(largestStep), maximumStep * 1.3, "largest step \(largestStep), a smooth sine steps at most \(Int(maximumStep))")
    }

    func testInt16Mono48kPassesThrough() {
        let converter = ScreencastAudioConverter()
        let samples = (0 ..< 480).map { Int16($0 * 10) }
        let sampleBuffer = makeInt16InterleavedSampleBuffer(samples: samples, channelCount: 1, sampleRate: 48000.0)

        guard let output = converter.convert(sampleBuffer: sampleBuffer) else {
            XCTFail("no output")
            return
        }
        XCTAssertEqual(output.count, 960)
        XCTAssertEqual(int16Samples(output), samples)
    }

    func testNonPCMReturnsNil() {
        let converter = ScreencastAudioConverter()
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48000.0,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var formatDescription: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDescription), noErr)

        var data = [UInt8](repeating: 0, count: 16)
        var blockBuffer: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0, blockBufferOut: &blockBuffer), noErr)
        _ = data.withUnsafeMutableBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: blockBuffer!, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        var packetDescription = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(data.count))
        var sampleBuffer: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: blockBuffer!, formatDescription: formatDescription!, sampleCount: 1, presentationTimeStamp: .zero, packetDescriptions: &packetDescription, sampleBufferOut: &sampleBuffer), noErr)

        XCTAssertNil(converter.convert(sampleBuffer: sampleBuffer!))
    }
}

private func int16Samples(_ data: Data) -> [Int16] {
    return data.withUnsafeBytes { bytes -> [Int16] in
        return Array(bytes.bindMemory(to: Int16.self))
    }
}

/// `samples` are stored as given: pass them byte-swapped for a big-endian `flags`.
private func makeInt16InterleavedSampleBuffer(samples: [Int16], channelCount: Int, sampleRate: Double, flags: AudioFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked) -> CMSampleBuffer {
    var asbd = AudioStreamBasicDescription(
        mSampleRate: sampleRate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: flags,
        mBytesPerPacket: UInt32(2 * channelCount),
        mFramesPerPacket: 1,
        mBytesPerFrame: UInt32(2 * channelCount),
        mChannelsPerFrame: UInt32(channelCount),
        mBitsPerChannel: 16,
        mReserved: 0
    )
    let bytes = samples.withUnsafeBytes { Data($0) }
    return makePCMSampleBuffer(asbd: &asbd, buffers: [bytes], frameCount: samples.count / channelCount)
}

private func makeFloat32NonInterleavedSampleBuffer(channels: [[Float]], sampleRate: Double) -> CMSampleBuffer {
    var asbd = AudioStreamBasicDescription(
        mSampleRate: sampleRate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
        mBytesPerPacket: 4,
        mFramesPerPacket: 1,
        mBytesPerFrame: 4,
        mChannelsPerFrame: UInt32(channels.count),
        mBitsPerChannel: 32,
        mReserved: 0
    )
    let buffers = channels.map { channel in channel.withUnsafeBytes { Data($0) } }
    return makePCMSampleBuffer(asbd: &asbd, buffers: buffers, frameCount: channels[0].count)
}

/// Builds a ready PCM sample buffer whose block buffer holds `buffers` back to back (one per
/// channel for non-interleaved formats), the layout CoreMedia hands out for capture buffers.
private func makePCMSampleBuffer(asbd: inout AudioStreamBasicDescription, buffers: [Data], frameCount: Int) -> CMSampleBuffer {
    var formatDescription: CMAudioFormatDescription?
    precondition(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDescription) == noErr)

    var sampleBuffer: CMSampleBuffer?
    let createStatus = CMAudioSampleBufferCreateWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: formatDescription!, sampleCount: frameCount, presentationTimeStamp: CMTime(value: 0, timescale: CMTimeScale(asbd.mSampleRate)), packetDescriptions: nil, sampleBufferOut: &sampleBuffer)
    precondition(createStatus == noErr, "CMAudioSampleBufferCreateWithPacketDescriptions: \(createStatus)")

    let bufferList = AudioBufferList.allocate(maximumBuffers: buffers.count)
    defer {
        free(bufferList.unsafeMutablePointer)
    }
    var storage: [UnsafeMutableRawPointer] = []
    for (index, data) in buffers.enumerated() {
        let memory = UnsafeMutableRawPointer.allocate(byteCount: data.count, alignment: 16)
        data.withUnsafeBytes { bytes in
            memory.copyMemory(from: bytes.baseAddress!, byteCount: data.count)
        }
        storage.append(memory)
        bufferList[index] = AudioBuffer(mNumberChannels: asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : asbd.mChannelsPerFrame, mDataByteSize: UInt32(data.count), mData: memory)
    }
    defer {
        for memory in storage {
            memory.deallocate()
        }
    }
    let setStatus = CMSampleBufferSetDataBufferFromAudioBufferList(sampleBuffer!, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: bufferList.unsafePointer)
    precondition(setStatus == noErr, "CMSampleBufferSetDataBufferFromAudioBufferList: \(setStatus)")
    return sampleBuffer!
}

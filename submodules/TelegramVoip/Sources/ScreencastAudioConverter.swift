import Foundation
import AudioToolbox
// UnsafeMutableAudioBufferListPointer is the CoreAudio overlay's: AudioToolbox re-exports it on iOS but not on Mac Catalyst.
import CoreAudio
import CoreMedia

/// Converts the app audio of a screen share (ReplayKit's `audioApp` buffers, ScreenCaptureKit's
/// `.audio` output) into what `addExternalAudioData` takes: 48 kHz, mono, signed 16-bit,
/// native-endian, packed.
///
/// Accepts any linear PCM: integer or float, interleaved or not, any byte order, rate and channel count
/// (several channels are mixed to their mean). One
/// `AudioConverter` lives as long as the input format does, so resampling is continuous across
/// buffers (a converter per buffer filters each buffer on its own and leaves a click at every
/// boundary). Not thread-safe: use one instance per producing queue.
public final class ScreencastAudioConverter {
    private static let outputFormat = AudioStreamBasicDescription(
        mSampleRate: 48000.0,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 16,
        mReserved: 0
    )

    private var converter: AudioConverterRef?
    private var inputFormat: AudioStreamBasicDescription?

    // The buffer being fed to the converter during one `convert` call.
    fileprivate var pendingBuffers: UnsafeMutableAudioBufferListPointer?
    fileprivate var pendingFrameCount: UInt32 = 0

    public init() {
    }

    deinit {
        if let converter = self.converter {
            AudioConverterDispose(converter)
        }
    }

    public func convert(sampleBuffer: CMSampleBuffer) -> Data? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer), let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            return nil
        }
        let format = streamDescription.pointee
        guard format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate > 0.0, format.mChannelsPerFrame > 0, format.mBytesPerFrame > 0 else {
            return nil
        }
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0 else {
            return nil
        }
        guard let converter = self.converter(for: format) else {
            return nil
        }

        var bufferListSize = 0
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sampleBuffer, bufferListSizeNeededOut: &bufferListSize, bufferListOut: nil, bufferListSize: 0, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil) == noErr, bufferListSize > 0 else {
            return nil
        }
        let bufferListMemory = UnsafeMutableRawPointer.allocate(byteCount: bufferListSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer {
            bufferListMemory.deallocate()
        }
        let bufferList = bufferListMemory.bindMemory(to: AudioBufferList.self, capacity: 1)
        var blockBuffer: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: bufferList, bufferListSize: bufferListSize, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &blockBuffer) == noErr else {
            return nil
        }

        self.pendingBuffers = UnsafeMutableAudioBufferListPointer(bufferList)
        self.pendingFrameCount = UInt32(frameCount)
        defer {
            self.pendingBuffers = nil
            self.pendingFrameCount = 0
        }

        // Room for this buffer's share of output plus what the resampler may still release.
        let capacityFrames = Int((Double(frameCount) * ScreencastAudioConverter.outputFormat.mSampleRate / format.mSampleRate).rounded(.up)) + 512
        var output = Data(count: capacityFrames * Int(ScreencastAudioConverter.outputFormat.mBytesPerFrame))
        var producedFrames: UInt32 = 0
        output.withUnsafeMutableBytes { (outputBytes: UnsafeMutableRawBufferPointer) -> Void in
            var outputBufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(outputBytes.count),
                    mData: outputBytes.baseAddress
                )
            )
            var outputFrameCount = UInt32(capacityFrames)
            let status = AudioConverterFillComplexBuffer(converter, screencastAudioConverterInput, Unmanaged.passUnretained(self).toOpaque(), &outputFrameCount, &outputBufferList, nil)
            // kNoMoreInputYet is how the input callback says "this buffer is used up" without
            // ending the stream; anything else is a real failure, and the converter is rebuilt.
            if status == noErr || status == screencastAudioConverterNoMoreInputYet {
                producedFrames = outputFrameCount
            } else {
                producedFrames = 0
                self.resetConverter()
            }
        }
        if producedFrames == 0 {
            return nil
        }
        output.count = Int(producedFrames) * Int(ScreencastAudioConverter.outputFormat.mBytesPerFrame)
        return output
    }

    private func converter(for format: AudioStreamBasicDescription) -> AudioConverterRef? {
        if let converter = self.converter, let inputFormat = self.inputFormat, sameFormat(inputFormat, format) {
            return converter
        }
        self.resetConverter()

        var inputFormat = format
        var converter: AudioConverterRef?
        var outputFormat = ScreencastAudioConverter.outputFormat
        guard AudioConverterNew(&inputFormat, &outputFormat, &converter) == noErr, let converter else {
            return nil
        }
        // No priming: frames come out at the input rate from the first buffer instead of the
        // converter holding back its filter's trailing frames until the stream ends.
        var primeMethod = UInt32(kConverterPrimeMethod_None)
        AudioConverterSetProperty(converter, kAudioConverterPrimeMethod, UInt32(MemoryLayout<UInt32>.size), &primeMethod)
        // Several channels into mono: the mean of all of them. Without a mix the converter keeps the
        // first channel alone (a stereo share lost its right channel).
        if format.mChannelsPerFrame > 1 {
            var performDownmix: UInt32 = 1
            if AudioConverterSetProperty(converter, kAudioConverterPropertyPerformDownmix, UInt32(MemoryLayout<UInt32>.size), &performDownmix) == noErr {
                var mixMap = [Float32](repeating: 1.0 / Float32(format.mChannelsPerFrame), count: Int(format.mChannelsPerFrame))
                AudioConverterSetProperty(converter, kAudioConverterPropertyChannelMixMap, UInt32(MemoryLayout<Float32>.size * mixMap.count), &mixMap)
            }
        }

        self.converter = converter
        self.inputFormat = format
        return converter
    }

    private func resetConverter() {
        if let converter = self.converter {
            AudioConverterDispose(converter)
        }
        self.converter = nil
        self.inputFormat = nil
    }
}

private let screencastAudioConverterNoMoreInputYet: OSStatus = 0x6e6d6f72 // 'nmor'

private func sameFormat(_ lhs: AudioStreamBasicDescription, _ rhs: AudioStreamBasicDescription) -> Bool {
    return lhs.mSampleRate == rhs.mSampleRate
        && lhs.mFormatID == rhs.mFormatID
        && lhs.mFormatFlags == rhs.mFormatFlags
        && lhs.mBytesPerPacket == rhs.mBytesPerPacket
        && lhs.mFramesPerPacket == rhs.mFramesPerPacket
        && lhs.mBytesPerFrame == rhs.mBytesPerFrame
        && lhs.mChannelsPerFrame == rhs.mChannelsPerFrame
        && lhs.mBitsPerChannel == rhs.mBitsPerChannel
}

private func screencastAudioConverterInput(
    inAudioConverter: AudioConverterRef,
    ioNumberDataPackets: UnsafeMutablePointer<UInt32>,
    ioData: UnsafeMutablePointer<AudioBufferList>,
    ioDataPacketDescription: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?,
    inUserData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inUserData else {
        ioNumberDataPackets.pointee = 0
        return screencastAudioConverterNoMoreInputYet
    }
    let instance = Unmanaged<ScreencastAudioConverter>.fromOpaque(inUserData).takeUnretainedValue()
    guard let pendingBuffers = instance.pendingBuffers, instance.pendingFrameCount > 0 else {
        ioNumberDataPackets.pointee = 0
        return screencastAudioConverterNoMoreInputYet
    }

    // Hand over the whole buffer at once; the converter consumes it before asking again.
    let target = UnsafeMutableAudioBufferListPointer(ioData)
    let count = min(target.count, pendingBuffers.count)
    for i in 0 ..< count {
        target[i] = pendingBuffers[i]
    }
    ioNumberDataPackets.pointee = instance.pendingFrameCount
    instance.pendingFrameCount = 0
    return noErr
}

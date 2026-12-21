import AVFoundation
import CoreMedia
import Foundation

import DualRoundVideoModel

/// Writes the side track: one timed metadata sample at the first frame and one at every frame where the left camera
/// changes, each lasting until the next, and the camera's sample again every `repeatInterval` in between (no sample may
/// last long: see there). A sample is appended once its end is known (at the next change or repeat, or at `finish`), so
/// up to a second after its start; a real-time input takes that (measured up to 3 s after a sample's end).
public final class DualRoundVideoSideTrackWriter {
    /// Added to the writer before `startWriting`.
    public let input: AVAssetWriterInput

    private let adaptor: AVAssetWriterInputMetadataAdaptor
    private var current: (camera: DualCameraPosition, time: CMTime)?
    /// Samples whose end is known, waiting for the input to take them: appending to an input that is not ready for
    /// more data is an error.
    private var pending: [AVTimedMetadataGroup] = []
    private var isFinished = false

    /// How long a camera keeps its sample before it is written again. A real-time writer fails the whole file
    /// (AVFoundation −11800 ← OSStatus −17771) once a timed metadata sample lasts 3 s or more, whenever it is
    /// appended (2 s passes: measured on the Mac, 2026-12-10; the simulator fails the same way), so no sample lasts much
    /// over a second;
    /// the reader merges the repeats.
    public static let repeatInterval = CMTime(value: 1, timescale: 1)
    /// A sample that would last longer (frames stopped coming for a while) is cut into `repeatInterval` pieces.
    static let maximumSampleDuration = CMTime(value: 3, timescale: 2)

    public init() {
        var formatDescription: CMFormatDescription?
        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: DualRoundVideoFileFormat.sideTrackIdentifier,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_UTF8 as String,
        ]
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [specification] as CFArray, formatDescriptionOut: &formatDescription)
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: status == noErr ? formatDescription : nil)
        input.expectsMediaDataInRealTime = true
        input.mediaDataLocation = .beforeMainMediaDataNotInterleaved
        self.input = input
        self.adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
    }

    /// The left camera from the frame presented at `time` on. Called for every frame, in presentation order.
    public func setLeft(_ camera: DualCameraPosition, at time: CMTime) {
        guard !self.isFinished else {
            return
        }
        if let current = self.current {
            if current.camera != camera || time - current.time >= Self.repeatInterval {
                self.close(current.camera, from: current.time, to: time)
                self.current = (camera, time)
            }
        } else {
            self.current = (camera, time)
        }
        self.flush()
    }

    /// Appends the last sample, ending at `endTime`, and marks the input finished.
    public func finish(at endTime: CMTime) {
        guard !self.isFinished else {
            return
        }
        self.isFinished = true
        if let current = self.current {
            self.close(current.camera, from: current.time, to: max(endTime, current.time))
        }
        // The input is normally ready at once; the wait is bounded all the same.
        let deadline = Date().addingTimeInterval(0.5)
        while !self.pending.isEmpty && Date() < deadline {
            self.flush()
            if !self.pending.isEmpty {
                usleep(1000)
            }
        }
        self.input.markAsFinished()
    }

    /// Queues `camera`'s sample from `start` to `end`, cut into `repeatInterval` pieces while it would last over
    /// `maximumSampleDuration`.
    private func close(_ camera: DualCameraPosition, from start: CMTime, to end: CMTime) {
        var start = start
        while end - start > Self.maximumSampleDuration {
            let next = start + Self.repeatInterval
            self.pending.append(Self.group(camera, from: start, to: next))
            start = next
        }
        self.pending.append(Self.group(camera, from: start, to: end))
    }

    private func flush() {
        while let group = self.pending.first, self.input.isReadyForMoreMediaData {
            self.pending.removeFirst()
            // A failed append surfaces as the writer's own error when it finishes.
            _ = self.adaptor.append(group)
        }
    }

    private static func group(_ camera: DualCameraPosition, from start: CMTime, to end: CMTime) -> AVTimedMetadataGroup {
        let item = AVMutableMetadataItem()
        item.identifier = AVMetadataIdentifier(rawValue: DualRoundVideoFileFormat.sideTrackIdentifier)
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = DualRoundVideoSideTimeline.encode(camera) as NSString
        return AVTimedMetadataGroup(items: [item], timeRange: CMTimeRange(start: start, end: end))
    }
}

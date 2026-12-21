import AVFoundation
import CoreMedia
import Foundation

import DualRoundVideoModel

/// Reads a dual round video's side track and frame times, in movie time.
///
/// The player (FFmpeg) applies the edit lists, so every time here is a movie time. The two tracks come out of
/// `AVAssetReader` differently (measured 2026-12-10):
/// - Video samples carry their own media times, which skip the track's edit list: with frame reordering the first
///   frame sits at media time 0.0567 s, which the edit maps to 0, and a pass-through trim keeps frames before its
///   start that the edit hides. Those times are mapped through the track's segments.
/// - The side track's groups (`AVAssetReaderOutputMetadataAdaptor`) come in movie time already, the edit applied: a
///   trim at 0.8 s whose metadata edit starts 0.1356 s into the first sample reads that sample at 0 and the next at
///   its trimmed time. Mapping them again would move every trade early by the edit's offset.
public enum DualRoundVideoFileReader {
    /// The side track as a timeline; nil when the file has none, or it cannot be read, or it holds no valid sample.
    public static func sides(of url: URL) async -> DualRoundVideoSideTimeline? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .metadata) else {
            return nil
        }
        for track in tracks {
            guard await Self.isSideTrack(track) else {
                continue
            }
            guard let reader = try? AVAssetReader(asset: asset) else {
                return nil
            }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            guard reader.canAdd(output) else {
                return nil
            }
            reader.add(output)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
            guard reader.startReading() else {
                return nil
            }
            var samples: [DualRoundVideoSideTimeline.Sample] = []
            while let group = adaptor.nextTimedMetadataGroup() {
                // Movie time already (the type's comment).
                guard group.timeRange.start.isNumeric else {
                    continue
                }
                let time = group.timeRange.start.seconds
                for item in group.items {
                    if let value = try? await item.load(.stringValue), let camera = DualRoundVideoSideTimeline.decode(value) {
                        samples.append(DualRoundVideoSideTimeline.Sample(time: time, left: camera))
                    }
                }
            }
            if reader.status == .failed {
                return nil
            }
            samples.sort(by: { $0.time < $1.time })
            // The writer repeats a camera's sample every second (`DualRoundVideoSideTrackWriter.repeatInterval`): the
            // timeline keeps the first sample and the trades.
            var trades: [DualRoundVideoSideTimeline.Sample] = []
            for sample in samples where trades.last?.left != sample.left {
                trades.append(sample)
            }
            return trades.isEmpty ? nil : DualRoundVideoSideTimeline(samples: trades)
        }
        return nil
    }

    /// The video track's timescale (`naturalTimeScale`): the ticks the display metadata's pts count. Nil when the file
    /// has no readable video track.
    public static func videoTimescale(of url: URL) async -> Int32? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let timescale = try? await track.load(.naturalTimeScale), timescale > 0 else {
            return nil
        }
        return timescale
    }

    /// The video's presentation times in movie time, ascending: the frames the player shows. Empty when the file has
    /// no readable video.
    public static func frameTimes(of url: URL) async -> [Double] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            return []
        }
        let segments = (try? await track.load(.segments)) ?? []
        guard let reader = try? AVAssetReader(asset: asset) else {
            return []
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else {
            return []
        }
        reader.add(output)
        guard reader.startReading() else {
            return []
        }
        var times: [Double] = []
        while let buffer = output.copyNextSampleBuffer() {
            // Marker buffers (the stream's start and end) carry a timing but no frame.
            guard CMSampleBufferGetNumSamples(buffer) > 0 else {
                continue
            }
            var count: CMItemCount = 0
            guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr, count > 0 else {
                continue
            }
            var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
            guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count) == noErr else {
                continue
            }
            for timing in timings where timing.presentationTimeStamp.isNumeric {
                if let time = Self.movieTime(of: timing.presentationTimeStamp, in: segments) {
                    times.append(time)
                }
            }
        }
        if reader.status == .failed {
            return []
        }
        return times.sorted()
    }

    /// Whether `track` is a side track: a timed metadata track carrying `DualRoundVideoFileFormat.sideTrackIdentifier`.
    static func isSideTrack(_ track: AVAssetTrack) async -> Bool {
        guard let descriptions = try? await track.load(.formatDescriptions) else {
            return false
        }
        for description in descriptions {
            if let identifiers = CMMetadataFormatDescriptionGetIdentifiers(description) as? [String], identifiers.contains(DualRoundVideoFileFormat.sideTrackIdentifier) {
                return true
            }
        }
        return false
    }

    // MARK: Time mapping

    /// The movie time of a media time, or nil when no segment shows it. A track without segments plays its media times.
    static func movieTime(of mediaTime: CMTime, in segments: [AVAssetTrackSegment]) -> Double? {
        guard !segments.isEmpty else {
            return mediaTime.seconds
        }
        let time = mediaTime.seconds
        for segment in segments where !segment.isEmpty {
            let source = segment.timeMapping.source
            let target = segment.timeMapping.target
            let start = source.start.seconds
            let end = source.end.seconds
            if time >= start && time < end {
                return Self.map(time, source: source, target: target)
            }
        }
        return nil
    }

    private static func map(_ time: Double, source: CMTimeRange, target: CMTimeRange) -> Double {
        let sourceDuration = source.duration.seconds
        let scale = sourceDuration > 0 ? target.duration.seconds / sourceDuration : 1.0
        return target.start.seconds + (time - source.start.seconds) * scale
    }
}

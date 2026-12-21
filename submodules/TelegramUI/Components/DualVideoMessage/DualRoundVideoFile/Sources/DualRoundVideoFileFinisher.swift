import AVFoundation
import CoreMedia
import Foundation

/// Makes the file that is sent: a pass-through copy, nothing re-encoded, with every track kept (video, audio, the side
/// track) and the index at the start (fast start).
public enum DualRoundVideoFileFinisher {
    public struct ExportFailed: Error {
        public let underlying: Error?
    }

    /// Pass-through export of `asset` (or `timeRange` of it) to `url`: video, audio and the side track kept, fast
    /// start. Throws when the export fails.
    public static func finish(_ asset: AVAsset, timeRange: CMTimeRange?, to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportFailed(underlying: nil)
        }
        if let timeRange {
            session.timeRange = timeRange
        }
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: url)
        if #available(iOS 18.0, macOS 15.0, *) {
            try await session.export(to: url, as: .mp4)
        } else {
            session.outputURL = url
            session.outputFileType = .mp4
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously {
                    continuation.resume()
                }
            }
            if session.status != .completed {
                throw ExportFailed(underlying: session.error)
            }
        }
    }

    /// Parts end to end, the side track included, for `finish`; with each part's offset in the result, in seconds
    /// (where the part's own time 0 lands). Each part lasts as long as its pictures: its sound and side samples are cut
    /// to them. Throws when a part has no video track or a track cannot be inserted.
    public static func joined(_ parts: [URL]) async throws -> (composition: AVMutableComposition, offsets: [Double]) {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportFailed(underlying: nil)
        }
        var audio: AVMutableCompositionTrack?
        var sides: AVMutableCompositionTrack?
        var offsets: [Double] = []
        var cursor = CMTime.zero
        for part in parts {
            let asset = AVURLAsset(url: part)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw ExportFailed(underlying: nil)
            }
            let range = try await track.load(.timeRange)
            if cursor == .zero {
                video.preferredTransform = try await track.load(.preferredTransform)
            }
            try video.insertTimeRange(range, of: track, at: cursor)
            if let sound = try await asset.loadTracks(withMediaType: .audio).first {
                let soundRange = try await sound.load(.timeRange).intersection(range)
                if soundRange.duration > .zero {
                    if audio == nil {
                        audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                    }
                    try audio?.insertTimeRange(soundRange, of: sound, at: cursor + soundRange.start - range.start)
                }
            }
            if let side = try await self.sideTrack(of: asset) {
                let sideRange = try await side.load(.timeRange).intersection(range)
                if sideRange.duration > .zero {
                    if sides == nil {
                        sides = composition.addMutableTrack(withMediaType: .metadata, preferredTrackID: kCMPersistentTrackID_Invalid)
                    }
                    try sides?.insertTimeRange(sideRange, of: side, at: cursor + sideRange.start - range.start)
                }
            }
            offsets.append((cursor - range.start).seconds)
            cursor = cursor + range.duration
        }
        return (composition, offsets)
    }

    /// The asset's side track, if it has one.
    private static func sideTrack(of asset: AVAsset) async throws -> AVAssetTrack? {
        for track in try await asset.loadTracks(withMediaType: .metadata) where await DualRoundVideoFileReader.isSideTrack(track) {
            return track
        }
        return nil
    }
}

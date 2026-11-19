import Foundation
import SwiftSignalKit
import TelegramCore
import UniversalMediaPlayer
import BroadcastPlayback

// An RTMP stream's parts for ChunkMediaPlayerV2, as the broadcast controller hands them over (broadcast Plan 6): each
// delivered second is a temp-file part at its timestamp (seconds on the server's clock), placed on the stream's audio
// (`BroadcastStreamTimeline`). The parts state is live: a 0.2 s playable threshold (the spec's live threshold) and a
// duration past every part, so the end-of-media rule never applies. Files are disposed when their part is discarded or
// played out. Main queue only.
final class BroadcastStreamPlayerSource: ChunkMediaPlayerSourceImpl {
    static let liveMinimumPlayableDuration: Double = 0.2
    // Seconds; past any server timestamp.
    private static let liveDuration: Double = 1.0e12

    private struct Part {
        let timestampMs: Int64
        let file: EngineTempBoxFile
        let offset: Double
        let codecName: String?
    }

    private let partsPromise = Promise<ChunkMediaPlayerPartsState>()
    private var parts: [Part] = []
    private var timeline = BroadcastStreamTimeline()

    var partTimestampsMs: [Int64] {
        return self.parts.map(\.timestampMs)
    }

    var partsState: Signal<ChunkMediaPlayerPartsState, NoError> {
        return self.partsPromise.get()
    }

    // The player asked to seek (its own seeks too, e.g. on a stall).
    var onSeek: ((Double) -> Void)?

    init() {
        self.publish()
    }

    // `codecName` (the slice's video codec) makes the player decode video itself, so its frames can be tapped.
    func add(segmentTimestampMs: Int64, sliceFile: EngineTempBoxFile, audioDurationSeconds: Double?, codecName: String? = nil) {
        let offset = self.timeline.offset(timestampMs: segmentTimestampMs, audioDurationSeconds: audioDurationSeconds)
        self.parts.removeAll(where: { part in
            if part.timestampMs == segmentTimestampMs {
                BroadcastStreamPlayerSource.dispose(part.file)
                return true
            }
            return false
        })
        self.parts.append(Part(timestampMs: segmentTimestampMs, file: sliceFile, offset: offset, codecName: codecName))
        self.parts.sort(by: { $0.timestampMs < $1.timestampMs })
        self.publish()
    }

    func remove(timestampsMs: [Int64]) {
        let removed = Set(timestampsMs)
        self.removeParts(where: { removed.contains($0.timestampMs) })
    }

    // Parts that ended more than 1 s before the position: the player keeps parts within 0.5 s of its playhead valid.
    func removePlayed(before positionMs: Int64) {
        self.removeParts(where: { $0.timestampMs + BroadcastLivePosition.partDurationMs < positionMs - 1000 })
    }

    func removeAll() {
        self.removeParts(where: { _ in true })
    }

    func seek(id: Int, position: Double) {
        DispatchQueue.main.async { [weak self] in
            self?.onSeek?(position)
        }
    }

    // Motion comes from the player's status (`GroupCallStreamPlayer`): this reports the requested state, not motion.
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool) {
    }

    private func removeParts(where predicate: (Part) -> Bool) {
        var removedAny = false
        self.parts.removeAll(where: { part in
            if predicate(part) {
                BroadcastStreamPlayerSource.dispose(part.file)
                removedAny = true
                return true
            }
            return false
        })
        if removedAny {
            self.publish()
        }
    }

    // One main-queue turn later: the player's reader may still hold the file in the turn that removes its part.
    private static func dispose(_ file: EngineTempBoxFile) {
        DispatchQueue.main.async {
            EngineTempBox.shared.dispose(file)
        }
    }

    private func publish() {
        let playerParts = self.parts.map { part in
            return ChunkMediaPlayerPart(
                startTime: Double(part.timestampMs) / 1000.0,
                endTime: Double(part.timestampMs + BroadcastLivePosition.partDurationMs) / 1000.0,
                content: ChunkMediaPlayerPart.TempFile(file: part.file),
                codecName: part.codecName,
                offsetTime: part.offset
            )
        }
        self.partsPromise.set(.single(ChunkMediaPlayerPartsState(duration: BroadcastStreamPlayerSource.liveDuration, content: .parts(playerParts), minimumPlayableDuration: BroadcastStreamPlayerSource.liveMinimumPlayableDuration)))
    }
}

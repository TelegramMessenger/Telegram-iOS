import Foundation
import SwiftSignalKit
import TelegramCore
import HLSPlayback
import UniversalMediaPlayer

/// A video's audio track, decoded apart from the player: the bytes it needs come from MediaBox, fetched when missing. A
/// video that is whole on the device is read from its file; otherwise an adaptive one is read from `hls`, its lightest
/// quality, segment by segment.
public final class VideoCaptionsAudioSource {
    public struct HLS {
        public let file: FileMediaReference
        public let playlist: FileMediaReference

        public init(file: FileMediaReference, playlist: FileMediaReference) {
            self.file = file
            self.playlist = playlist
        }
    }

    /// Lets a reading thread that waits for bytes go.
    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var semaphore: DispatchSemaphore?

        var isCancelled: Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.cancelled
        }

        func set(_ semaphore: DispatchSemaphore?) {
            self.lock.lock()
            self.semaphore = semaphore
            let cancelled = self.cancelled
            self.lock.unlock()
            if cancelled {
                semaphore?.signal()
            }
        }

        func cancel() {
            self.lock.lock()
            self.cancelled = true
            let semaphore = self.semaphore
            self.lock.unlock()
            semaphore?.signal()
        }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var storedValue: T?

        var value: T? {
            get {
                self.lock.lock()
                defer { self.lock.unlock() }
                return self.storedValue
            } set(value) {
                self.lock.lock()
                self.storedValue = value
                self.lock.unlock()
            }
        }
    }

    private let engine: TelegramEngine
    private let userLocation: MediaResourceUserLocation
    private let file: FileMediaReference
    private let hls: HLS?
    private let queue = DispatchQueue(label: "org.telegram.videoCaptions.audio", qos: .userInitiated)
    /// On the queue.
    private var playlist: HLSMediaPlaylist?

    public init(engine: TelegramEngine, userLocation: MediaResourceUserLocation, file: FileMediaReference, hls: HLS?) {
        self.engine = engine
        self.userLocation = userLocation
        self.file = file
        self.hls = hls
    }

    /// 16 kHz mono samples of `range` (seconds of the video), nil when the audio can't be read. Waits for the network as
    /// long as it takes; disposal stops it.
    func samples(range: Range<Double>) -> Signal<[Float]?, NoError> {
        return Signal { subscriber in
            let cancellation = Cancellation()
            self.queue.async {
                if cancellation.isCancelled {
                    return
                }
                let samples = self.read(range: range, cancellation: cancellation)
                if cancellation.isCancelled {
                    return
                }
                subscriber.putNext(samples)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                cancellation.cancel()
            }
        }
    }

    // MARK: - On the queue

    private func read(range: Range<Double>, cancellation: Cancellation) -> [Float]? {
        if let hls = self.hls, !self.isLocal(cancellation: cancellation) {
            return self.read(hls: hls, range: range, cancellation: cancellation)
        }
        guard let size = self.file.media.size else {
            return nil
        }
        return ffmpegReadAudioSamples(size: size, read: { bytes in
            return self.bytes(self.file, size: size, range: bytes, cancellation: cancellation)
        }, range: range, isCancelled: {
            return cancellation.isCancelled
        })
    }

    private func isLocal(cancellation: Cancellation) -> Bool {
        let result = Box<Bool>()
        let semaphore = DispatchSemaphore(value: 0)
        cancellation.set(semaphore)
        let disposable = (self.engine.resources.status(resource: EngineMediaResource(self.file.media.resource))
        |> take(1)).start(next: { status in
            result.value = status == .Local
            semaphore.signal()
        })
        semaphore.wait()
        disposable.dispose()
        cancellation.set(nil)
        return result.value ?? false
    }

    private func read(hls: HLS, range: Range<Double>, cancellation: Cancellation) -> [Float]? {
        guard let size = hls.file.media.size, let playlist = self.playlist(hls: hls, cancellation: cancellation) else {
            return nil
        }
        var result: [Float]?
        let count = Int(((range.upperBound - range.lowerBound) * 16000.0).rounded())
        for segment in playlist.segments where segment.end > range.lowerBound && segment.start < range.upperBound {
            if cancellation.isCancelled {
                return nil
            }
            // The init and one segment, never the bytes between them (HLSPlayback/CLAUDE.md).
            guard let header = self.bytes(hls.file, size: size, range: playlist.initSegment, cancellation: cancellation), let body = self.bytes(hls.file, size: size, range: segment.byteRange, cancellation: cancellation) else {
                return nil
            }
            let data = header + body
            // The segment's audio can start before and end after its nominal times; a frame is in one segment only.
            let segmentRange = max(range.lowerBound, segment.start - 1.0) ..< min(range.upperBound, segment.end + 1.0)
            guard !segmentRange.isEmpty, let samples = ffmpegReadAudioSamples(size: Int64(data.count), read: { bytes in
                return data.subdata(in: (data.startIndex + Int(bytes.lowerBound)) ..< (data.startIndex + Int(bytes.upperBound)))
            }, range: segmentRange, isCancelled: {
                return cancellation.isCancelled
            }) else {
                continue
            }
            var combined = result ?? [Float](repeating: 0.0, count: count)
            result = nil
            let offset = Int(((segmentRange.lowerBound - range.lowerBound) * 16000.0).rounded())
            for index in 0 ..< samples.count where offset + index < count {
                combined[offset + index] += samples[index]
            }
            result = combined
        }
        return result
    }

    private func playlist(hls: HLS, cancellation: Cancellation) -> HLSMediaPlaylist? {
        if let playlist = self.playlist {
            return playlist
        }
        guard let size = hls.playlist.media.size, size > 0, let data = self.bytes(hls.playlist, size: size, range: 0 ..< size, cancellation: cancellation), let text = String(data: data, encoding: .utf8), let playlist = try? HLSMediaPlaylist.parse(text) else {
            return nil
        }
        self.playlist = playlist
        return playlist
    }

    /// The bytes of a range of a file, fetched when they aren't on the device; nil only when cancelled. A failed fetch
    /// starts again (a range fetch ends in completion even when it failed).
    private func bytes(_ file: FileMediaReference, size: Int64, range: Range<Int64>, cancellation: Cancellation) -> Data? {
        if range.isEmpty || cancellation.isCancelled {
            return nil
        }
        let result = Box<Data>()
        let semaphore = DispatchSemaphore(value: 0)
        cancellation.set(semaphore)
        let dataDisposable = self.engine.resources.rangeData(resource: EngineMediaResource(file.media.resource), size: size, range: range).start(next: { data, _ in
            if Int64(data.count) == range.upperBound - range.lowerBound {
                result.value = data
                semaphore.signal()
            }
        })
        let fetchDisposable = MetaDisposable()
        if semaphore.wait(timeout: .now() + 0.05) == .timedOut {
            let fetch = self.engine.resources.fetch(
                reference: file.resourceReference(file.media.resource),
                userLocation: self.userLocation,
                userContentType: .video,
                range: (range, .default),
                statsCategory: .video,
                preferBackgroundReferenceRevalidation: true,
                continueInBackground: false
            )
            |> map { _ -> Void in
                return Void()
            }
            |> `catch` { _ -> Signal<Void, NoError> in
                return .complete()
            }
            fetchDisposable.set((fetch
            |> then(.complete()
            |> delay(2.0, queue: Queue.concurrentDefaultQueue()))
            |> restart).start())
            semaphore.wait()
        }
        dataDisposable.dispose()
        fetchDisposable.dispose()
        cancellation.set(nil)
        return cancellation.isCancelled ? nil : result.value
    }
}

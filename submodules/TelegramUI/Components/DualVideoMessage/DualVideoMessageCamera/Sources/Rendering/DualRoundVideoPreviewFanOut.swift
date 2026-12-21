import Foundation

/// The cameras' news of a new frame for several pictures of them (the camera's circle, the paywall's live ones): the
/// pipeline tells one sink (on the capture queue), this one tells them all. It doesn't keep them.
final class DualRoundVideoPreviewFanOut: DualRoundVideoPreviewSink {
    private final class Entry {
        weak var sink: DualRoundVideoPreviewSink?

        init(_ sink: DualRoundVideoPreviewSink) {
            self.sink = sink
        }
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func add(_ sink: DualRoundVideoPreviewSink) {
        self.lock.lock()
        self.entries.removeAll { $0.sink == nil || $0.sink === sink }
        self.entries.append(Entry(sink))
        self.lock.unlock()
    }

    func cameraFrameDidArrive() {
        self.lock.lock()
        let entries = self.entries
        self.lock.unlock()
        for entry in entries {
            entry.sink?.cameraFrameDidArrive()
        }
    }
}

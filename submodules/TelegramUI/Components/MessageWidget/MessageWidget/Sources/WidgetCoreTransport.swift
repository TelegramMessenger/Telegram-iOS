import CoreGraphics
import Foundation

/// Runs one widget's core, below `MessageWidgetInstance`'s handshake (the design's "Two transports, one protocol").
/// `execute`, `teardown` and the queries run on the widget's queue, one at a time; `onWakeDue` is called on main. A
/// transport posts a task's storage commits to its `commitSink` (main, async) before it returns the task's snapshot, so
/// they reach the host ahead of the snapshot's bridge calls, and arrive even once the instance is gone.
protocol WidgetCoreTransport: AnyObject {
    /// Main: a wake the core asked for is due; the instance queues `.wake(key:token:)` for it.
    var onWakeDue: ((_ key: String, _ token: Int) -> Void)? { get set }
    /// Where the transport posts storage commits; the instance hands what arrives to its host (`onStorageCommit`).
    var commitSink: MessageWidgetInstance.StorageCommitSink { get }
    /// Runs `task` and returns its snapshot.
    func execute(_ task: WidgetCoreTask) -> WidgetSnapshot
    /// After the widget's last task: the core goes.
    func teardown()
    /// The live document's `<html>` attribute `name`.
    func documentElementAttribute(_ name: String) -> String?
    /// The widget's document, `rect` (CSS px) drawn at `scale`; nil before the first render.
    func documentImage(rect: CGRect, scale: CGFloat) -> CGImage?
    /// The stress kit's statistics; nil without a session.
    func stressStats() -> MessageWidgetStressStats?
}

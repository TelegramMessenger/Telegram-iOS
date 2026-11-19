import Foundation
import WidgetCoreValues

/// The message widget runtime extension's protocol: what the app sends to the extension and what comes back. Both sides
/// link this module; nothing in it is trusted when it arrives in the app.
public enum WidgetExtensionProtocol {
    /// Bumped whenever a request or reply changes shape; a reply of another version is refused.
    public static let version: Int = 5
    /// DEBUG builds of the extension: a widget whose source holds this writes through a freed block at a touch; under
    /// hard-mode memory tagging the write ends the process (the release check's positive control).
    public static let useAfterFreeWidgetMarker = "__widget_extension_use_after_free__"
    /// The app's extension point, `<app bundle id>.widgetRuntime`.
    public static let extensionPointName = "widgetRuntime"
}

public enum WidgetExtensionRequest: Codable, @unchecked Sendable, Equatable {
    /// Answers with the protocol version and the extension's pid.
    case ping
    /// Boots `html` at `width` CSS px in a fresh runtime and answers with its size and its layer tree's dump hash.
    case selfTest(html: Data, width: Double)
    /// Makes widget `widget`'s core (`MessageWidgetCore`) with `setup`; its first task is the boot.
    case open(widget: UInt64, setup: WidgetCoreSetup)
    /// Runs one task of the widget's (never `.draw`: the app draws) and answers with its `WidgetTaskReply`.
    case task(widget: UInt64, task: WidgetCoreTask)
    /// Runs the widget's recorded wake `wake` (`WidgetPendingWake.id`) as a `.wake` task, if it is still pending.
    case wake(widget: UInt64, wake: UInt64)
    /// After the widget's last task: its core goes.
    case close(widget: UInt64)
    /// The live document's `<html>` attribute `name`.
    case documentElementAttribute(widget: UInt64, name: String)
    /// The stress kit's statistics.
    case stressStats(widget: UInt64)
    /// The app ends the process (a widget's task hung past its timeout): answered at once on the session's queue, which
    /// no widget's work holds, and the process exits after the reply.
    case exit
}

/// A wake the widget's core asked for, which the app times on its own run loop: `at` is `CACurrentMediaTime()` seconds,
/// a clock both processes read alike.
public struct WidgetPendingWake: Codable, Sendable, Equatable {
    public var id: UInt64
    public var key: String
    public var at: Double

    public init(id: UInt64, key: String, at: Double) {
        self.id = id
        self.key = key
        self.at = at
    }
}

/// One task's answer: what the core decided, the publish it made (the layer-tree codec's message, `LayerTreeCodec.h`;
/// nil when the task published nothing, as a failed start), its storage commits in order, and every wake pending after
/// it (a wake missing from the list was cancelled or ran).
public struct WidgetTaskReply: Codable, Equatable {
    public var report: WidgetCoreReport
    public var publish: Data?
    public var commits: [MessageWidgetStorageCommit]
    public var wakes: [WidgetPendingWake]
    /// The extension's physical footprint after the task (`TASK_VM_INFO`'s `phys_footprint`), which the app keeps under the
    /// budget: the claim of a process that may lie, used only to keep its own widgets within its memory limit.
    public var footprintBytes: UInt64

    public init(report: WidgetCoreReport, publish: Data?, commits: [MessageWidgetStorageCommit], wakes: [WidgetPendingWake], footprintBytes: UInt64 = 0) {
        self.report = report
        self.publish = publish
        self.commits = commits
        self.wakes = wakes
        self.footprintBytes = footprintBytes
    }
}

public struct WidgetExtensionReply: Codable, @unchecked Sendable, Equatable {
    public var protocolVersion: Int
    public var pid: Int32
    /// The booted document's size in CSS px; nil when it did not start.
    public var width: Double?
    public var height: Double?
    /// FNV-1a 64 of the published layer tree's dump; 0 without a tree.
    public var treeDumpHash: UInt64
    /// Why a self-test did not start, or a widget's request could not be answered (an unknown widget, a `.draw`).
    public var failure: String?
    /// A `.task` or `.wake` request's answer.
    public var task: WidgetTaskReply?
    /// A `.documentElementAttribute` request's answer.
    public var attribute: String?
    /// A `.stressStats` request's answer.
    public var stats: MessageWidgetStressStats?
    /// A `.close`'s answer: the footprint once the widget is gone and its pages are returned; a `.ping`'s, the footprint now.
    public var footprintBytes: UInt64?
    /// A `.ping`'s answer: the process's footprint at its peak so far (`ledger_phys_footprint_peak`), and how far it is from
    /// the limit the system ends it at (`limit_bytes_remaining`).
    public var peakFootprintBytes: UInt64?
    public var limitRemainingBytes: UInt64?

    public init(protocolVersion: Int, pid: Int32, width: Double? = nil, height: Double? = nil, treeDumpHash: UInt64 = 0, failure: String? = nil,
                task: WidgetTaskReply? = nil, attribute: String? = nil, stats: MessageWidgetStressStats? = nil) {
        self.protocolVersion = protocolVersion
        self.pid = pid
        self.width = width
        self.height = height
        self.treeDumpHash = treeDumpHash
        self.failure = failure
        self.task = task
        self.attribute = attribute
        self.stats = stats
    }
}

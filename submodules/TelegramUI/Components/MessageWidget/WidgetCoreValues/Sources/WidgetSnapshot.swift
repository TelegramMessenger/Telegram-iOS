import CoreGraphics

/// What one core task leaves for main (spec 2026-10-15 D4). Main applies snapshots in `sequence` order: each one's
/// frame holds the tiles its task changed, on top of the ones before.
public struct WidgetSnapshot {
    public enum Kind: Hashable {
        case boot
        case layout
        case theme
        case touch
        case timer
        case wake
        case frame
        case visibility
        case event
        /// The bot's state changed (sdk-v1 §2.13), or a request's outcome came (§2.14): the widget's events run.
        case state
        /// Draws the tiles the tasks before it changed (MessageWidgetInstance queues one, never waited for, after a
        /// snapshot that needs it): drawing is off the critical path, which is the size.
        case draw
        /// The selectable text, exported while the widget's bubble is lifted into its context menu (sdk-v1 §5.10).
        case selection
    }

    public enum State: Equatable {
        case live
        /// Stopped (its CPU limits, its memory, a count cap, a renderer error): it keeps its last frame, with the stopped
        /// label.
        case frozen(String)
        /// The runtime could not be created or the widget did not start: the host draws the block as code.
        case failedToStart
    }

    public let sequence: Int
    public let kind: Kind
    /// The width the core is laid out at after the task.
    public let width: CGFloat
    /// The document's size after the task; nil without a renderer (a start that failed).
    public let size: CGSize?
    /// The edge the widget asked to stay put when its height changes (sdk-v1 §5.6), reported with the size.
    public let resizeAnchor: MessageWidgetResizeAnchor
    /// The tiles a `.draw` task drew (nil for every other kind, and without a renderer).
    public let frame: WidgetFrame?
    /// The task left tiles to draw: main queues a `.draw` task when it applies this snapshot.
    public let needsDraw: Bool
    /// A `.draw` task's request number (MessageWidgetInstance's), 0 for every other kind.
    public let drawRequest: Int
    public let state: State
    /// Calls the task's tap allowed.
    public let bridgeCalls: [MessageWidgetBridgeCall]
    /// The widget asked for an animation frame during the task.
    public let wantsFrame: Bool
    public let lastError: String?
    /// The diagnostics the task added.
    public let diagnostics: [(kind: String, detail: String)]
    /// Of `cpuMilliseconds`, the boot lifecycle's own steps (its scripts and its load) within their first
    /// `MessageWidgetCore.bootDemotionExemptionSlices` slices of CPU in all: the boot task stops once it has spent a slice
    /// and wakes run the rest, which is the boot's work, never a demotion.
    public let bootCpuMilliseconds: Double
    /// The CPU milliseconds of the task's runtime steps, on the widget's thread: demotion reads them (spec D6).
    public let cpuMilliseconds: Double
    /// A `.selection` task's export: nil when nothing is selectable or once the widget has stopped.
    public let selectableText: MessageWidgetSelectableText?
    public let exportsSelection: Bool
    /// A `.touch` task's answer to its down (`MessageWidgetCore.touch`); `.none` for every other task.
    public var press: MessageWidgetPress = .none
    /// An `.evaluate` task's result (tests only).
    public var evaluation: String? = nil

    public init(sequence: Int, kind: Kind, width: CGFloat, size: CGSize?, resizeAnchor: MessageWidgetResizeAnchor, frame: WidgetFrame?, needsDraw: Bool, drawRequest: Int, state: State, bridgeCalls: [MessageWidgetBridgeCall], wantsFrame: Bool, lastError: String?, diagnostics: [(kind: String, detail: String)], bootCpuMilliseconds: Double, cpuMilliseconds: Double, selectableText: MessageWidgetSelectableText?, exportsSelection: Bool, press: MessageWidgetPress = .none, evaluation: String? = nil) {
        self.sequence = sequence
        self.kind = kind
        self.width = width
        self.size = size
        self.resizeAnchor = resizeAnchor
        self.frame = frame
        self.needsDraw = needsDraw
        self.drawRequest = drawRequest
        self.state = state
        self.bridgeCalls = bridgeCalls
        self.wantsFrame = wantsFrame
        self.lastError = lastError
        self.diagnostics = diagnostics
        self.bootCpuMilliseconds = bootCpuMilliseconds
        self.cpuMilliseconds = cpuMilliseconds
        self.selectableText = selectableText
        self.exportsSelection = exportsSelection
        self.press = press
        self.evaluation = evaluation
    }
}

extension WidgetSnapshot.Kind: Codable {}
extension WidgetSnapshot.State: Codable {}

/// One diagnostic a task added (`WidgetSnapshot.diagnostics`).
public struct WidgetDiagnostic: Codable, Equatable {
    public var kind: String
    public var detail: String

    public init(kind: String, detail: String) {
        self.kind = kind
        self.detail = detail
    }
}

/// What a task's snapshot carries that the widget's core decides, as the runtime extension sends it back: not the size,
/// the frame, `needsDraw`, the draw request or the sequence, which the app derives from its own renderer and order.
public struct WidgetCoreReport: Codable, Equatable {
    public var kind: WidgetSnapshot.Kind
    public var state: WidgetSnapshot.State
    public var resizeAnchor: MessageWidgetResizeAnchor
    public var bridgeCalls: [MessageWidgetBridgeCall]
    public var wantsFrame: Bool
    public var lastError: String?
    public var diagnostics: [WidgetDiagnostic]
    public var bootCpuMilliseconds: Double
    public var cpuMilliseconds: Double
    public var selectableText: MessageWidgetSelectableText?
    public var exportsSelection: Bool
    public var press: MessageWidgetPress
    public var evaluation: String?

    public init(_ snapshot: WidgetSnapshot) {
        self.kind = snapshot.kind
        self.state = snapshot.state
        self.resizeAnchor = snapshot.resizeAnchor
        self.bridgeCalls = snapshot.bridgeCalls
        self.wantsFrame = snapshot.wantsFrame
        self.lastError = snapshot.lastError
        self.diagnostics = snapshot.diagnostics.map { WidgetDiagnostic(kind: $0.kind, detail: $0.detail) }
        self.bootCpuMilliseconds = snapshot.bootCpuMilliseconds
        self.cpuMilliseconds = snapshot.cpuMilliseconds
        self.selectableText = snapshot.selectableText
        self.exportsSelection = snapshot.exportsSelection
        self.press = snapshot.press
        self.evaluation = snapshot.evaluation
    }
}

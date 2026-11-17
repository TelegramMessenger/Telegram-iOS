import CoreGraphics
import Foundation

/// What `MessageWidgetInstance` asks of its widget's core, one value per task. Values only (no closure, no reference), so
/// a transport to another process can carry them; a new thing the instance asks of the core is a new case.
public enum WidgetCoreTask: Equatable {
    /// The first task: the core's session is made and the widget boots with the bot's state it starts with.
    case boot(WidgetCoreBoot)
    /// A new width (`fill`: exactly that width, for a bubble wider than the widget's own).
    case setWidth(CGFloat, fill: Bool)
    /// The most the document may be tall.
    case setMaximumHeight(CGFloat)
    /// What the bubble draws over the widget (sdk-v1 §2.17).
    case setContentSafeArea(MessageWidgetContentSafeArea)
    /// The device's edges under the client's chrome, a page's (sdk-v1 §2.17, §2.19).
    case setSafeArea(MessageWidgetSafeArea)
    /// A page's whole area edge to edge, `--tg-viewport-height` (sdk-v1 §2.19).
    case setViewportHeight(CGFloat)
    case setTheme(MessageWidgetTheme)
    /// The system's Reduce Motion (prefers-reduced-motion).
    case setReducedMotion(Bool)
    /// The bot's state changed (sdk-v1 §2.13).
    case setState(MessageWidgetState)
    /// The client's outcome for the widget's request or wallet call `id` (sdk-v1 §2.14, §2.18).
    case completeRequest(id: Int64, outcome: MessageWidgetRequestOutcome)
    /// The effective visibility.
    case setVisible(Bool)
    /// One pointer phase; the snapshot's `press` answers a down.
    case touch(WidgetCoreTouch)
    /// One animation frame at `time` (CACurrentMediaTime ms).
    case frame(time: Double)
    /// A wake the core asked for, which the transport reported due (`WidgetCoreTransport.onWakeDue`).
    case wake(key: String, token: Int)
    /// The selectable text of the current layout, below `visibleHeight` left out (sdk-v1 §5.10).
    case exportSelection(visibleHeight: CGFloat)
    /// Draws the tiles the tasks before it changed; `request` is the instance's draw number.
    case draw(request: Int)
    /// Tests only: `code` in the widget's context, its result the snapshot's `evaluation`.
    case evaluate(String)

    /// The kind of the task's snapshot.
    public var kind: WidgetSnapshot.Kind {
        switch self {
        case .boot:
            return .boot
        case .setWidth, .setMaximumHeight, .setContentSafeArea, .setSafeArea, .setViewportHeight:
            return .layout
        case .setTheme, .setReducedMotion:
            return .theme
        case .setState, .completeRequest:
            return .state
        case .setVisible:
            return .visibility
        case .touch:
            return .touch
        case .frame:
            return .frame
        case let .wake(key, _):
            return key == "wake" ? .wake : .timer
        case .exportSelection:
            return .selection
        case .draw:
            return .draw
        case .evaluate:
            return .event
        }
    }
}

/// The boot task's parameters: what the instance knows on main when it queues the boot.
public struct WidgetCoreBoot: Equatable {
    public var width: CGFloat
    public var maximumHeight: CGFloat
    public var theme: MessageWidgetTheme
    public var visible: Bool
    public var reducedMotion: Bool
    public var contentSafeArea: MessageWidgetContentSafeArea
    /// The bot's state the boot starts with.
    public var state: MessageWidgetState
    /// A page's device edges and viewport (sdk-v1 §2.19): none and 0 for a bubble.
    public var safeArea: MessageWidgetSafeArea
    public var viewportHeight: CGFloat

    public init(width: CGFloat, maximumHeight: CGFloat, theme: MessageWidgetTheme, visible: Bool, reducedMotion: Bool, contentSafeArea: MessageWidgetContentSafeArea, state: MessageWidgetState, safeArea: MessageWidgetSafeArea = .none, viewportHeight: CGFloat = 0.0) {
        self.width = width
        self.maximumHeight = maximumHeight
        self.theme = theme
        self.visible = visible
        self.reducedMotion = reducedMotion
        self.contentSafeArea = contentSafeArea
        self.state = state
        self.safeArea = safeArea
        self.viewportHeight = viewportHeight
    }
}

/// One pointer phase (`MessageWidgetCore.touch`'s parameters).
public struct WidgetCoreTouch: Equatable {
    public var action: Int32
    public var point: CGPoint
    public var pointer: Int32
    public var primary: Bool
    public var mouse: Bool
    public var button: Int

    public init(action: Int32, point: CGPoint, pointer: Int32, primary: Bool, mouse: Bool, button: Int) {
        self.action = action
        self.point = point
        self.pointer = pointer
        self.primary = primary
        self.mouse = mouse
        self.button = button
    }
}

/// The JavaScript engine a widget's core runs (spec M3, §9): QuickJS, or JavaScriptCore where the session finds it
/// available (`WRSession.jscAvailable`). The extension's cores always run QuickJS (D3).
public enum MessageWidgetEngineKind: String, Codable, Equatable {
    case quickJS = "quickjs"
    case jsc
}

/// What a widget's core is made with, fixed for its life.
public struct WidgetCoreSetup {
    public var source: String
    public var stoppedLabel: String
    public var maxMessageLength: Int
    /// SDK v1 §2.9: navigator.language.
    public var locale: String
    /// The stored areas the widget reads at its first touch of each (SDK v1 §3.1).
    public var storage: MessageWidgetStorage
    public var context: MessageWidgetContext
    /// The restart policy stopped the widget for good (SDK v1 §5.7): it shows the stopped badge only.
    public var startsStopped: Bool
    public var scale: CGFloat
    public var limits: MessageWidgetLimitPolicy
    public var cpuLimits: MessageWidgetCpuLimits
    /// Tests only: the page clock (Date.now) and Math.random's seed, fixed (`-[WRSession pinClockForSelfTest:seed:]`), so
    /// that two runs of a widget compare equal.
    public var pinnedPageClock: WidgetPinnedClock?
    /// The engine an in-app core runs (MessageWidgetEngine decides it); the extension ignores it (D3). Optional so the
    /// setup the app sends the extension decodes without it (nil is QuickJS), as before it existed.
    public var engine: MessageWidgetEngineKind?

    public init(source: String, stoppedLabel: String, maxMessageLength: Int, locale: String, storage: MessageWidgetStorage, context: MessageWidgetContext, startsStopped: Bool, scale: CGFloat, limits: MessageWidgetLimitPolicy, cpuLimits: MessageWidgetCpuLimits, pinnedPageClock: WidgetPinnedClock? = nil, engine: MessageWidgetEngineKind = .quickJS) {
        self.source = source
        self.stoppedLabel = stoppedLabel
        self.maxMessageLength = maxMessageLength
        self.locale = locale
        self.storage = storage
        self.context = context
        self.startsStopped = startsStopped
        self.scale = scale
        self.limits = limits
        self.cpuLimits = cpuLimits
        self.pinnedPageClock = pinnedPageClock
        self.engine = engine
    }
}

/// A fixed page clock for a test's widget: Date.now's start (ms since 1970) and Math.random's seed.
public struct WidgetPinnedClock: Codable, Equatable {
    public var epochMs: Double
    public var seed: UInt64

    public init(epochMs: Double, seed: UInt64) {
        self.epochMs = epochMs
        self.seed = seed
    }
}

extension WidgetCoreTask: Codable {}
extension WidgetCoreBoot: Codable {}
extension WidgetCoreTouch: Codable {}
extension WidgetCoreSetup: Codable, Equatable {}

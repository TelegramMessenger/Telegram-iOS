import Foundation

/// Where a widget made now runs its core (the design's "Two transports, one protocol" and "Rollout"): in the app's
/// process, in the runtime extension on iOS 26 and later, or nowhere (the pill). The server decides
/// (`ios_widgets_isolation`, fed by AccountContextImpl once per app configuration); Debug Settings' switch puts widgets in
/// the extension wherever it exists. A change of placement moves `generation` and posts `MessageWidgetAvailability`'s
/// change, and the registry boots running widgets again under the new placement (its key holds it). Any thread.
public enum MessageWidgetIsolation {
    /// The server's switch.
    public enum Mode: Equatable {
        /// Widgets run in the app (the switch absent, `off`, or a value this build does not know).
        case off
        /// In the extension where there is one, else in the app.
        case isolate
        /// In the extension where there is one, else the pill.
        case isolateOrDisable

        public init(configurationValue: Any?) {
            switch configurationValue as? String {
            case "isolate":
                self = .isolate
            case "isolate-or-disable":
                self = .isolateOrDisable
            default:
                self = .off
            }
        }
    }

    public enum Placement: Equatable {
        case app
        case `extension`
        /// The pill: isolation is required and this build or platform has no extension.
        case disabled
    }

    public static let appConfigurationKey = "ios_widgets_isolation"

    private static let lock = NSLock()
    private static var mode: Mode = .off
    private static var debugSwitch = false
    private static var generationValue = 0
    private static var availableForTesting: Bool?

    /// The server's mode (AccountContextImpl, per app configuration).
    public static var serverMode: Mode {
        get {
            return MessageWidgetIsolation.locked { MessageWidgetIsolation.mode }
        }
        set {
            MessageWidgetIsolation.change { MessageWidgetIsolation.mode = newValue }
        }
    }

    /// Debug Settings ▸ "Widgets in the runtime extension" (ExperimentalUISettings.widgetsInExtension, fed by
    /// AccountContextImpl): the extension whatever the server says, where the extension exists.
    public static var usesExtension: Bool {
        get {
            return MessageWidgetIsolation.locked { MessageWidgetIsolation.debugSwitch }
        }
        set {
            MessageWidgetIsolation.change { MessageWidgetIsolation.debugSwitch = newValue }
        }
    }

    /// Tests only: the channel a widget made in the extension talks over, in place of the real XPC one (it stands in for
    /// the extension, so the platform has one).
    static var channelForTesting: WidgetExtensionChannel?

    /// Tests only: whether the platform has the extension, in place of what this process finds.
    static var extensionAvailableForTesting: Bool? {
        get {
            return MessageWidgetIsolation.locked { MessageWidgetIsolation.availableForTesting }
        }
        set {
            MessageWidgetIsolation.change { MessageWidgetIsolation.availableForTesting = newValue }
        }
    }

    /// Moves once per change of `placement` (tests read it; the registry's key holds the placement itself).
    static var generation: Int {
        return MessageWidgetIsolation.locked { MessageWidgetIsolation.generationValue }
    }

    /// Where a widget made now runs.
    public static var placement: Placement {
        return MessageWidgetIsolation.locked { MessageWidgetIsolation.currentPlacement }
    }

    private static var currentPlacement: Placement {
        let available = MessageWidgetIsolation.availableForTesting ?? (MessageWidgetIsolation.channelForTesting != nil || MessageWidgetIsolation.platformHasExtension)
        if MessageWidgetIsolation.debugSwitch && available {
            return .extension
        }
        switch MessageWidgetIsolation.mode {
        case .off:
            return .app
        case .isolate:
            return available ? .extension : .app
        case .isolateOrDisable:
            return available ? .extension : .disabled
        }
    }

    /// iOS 26 and later, the app embeds the extension (`Extensions/*.appex`, `<app bundle id>.WidgetRuntime`; a build
    /// configuration without its profile does not), and not an iPhone app on a Mac or on visionOS, where the extension
    /// point is not the iPhone's. Found once.
    private static let platformHasExtension: Bool = {
        guard #available(iOS 26.0, *) else {
            return false
        }
        if ProcessInfo.processInfo.isiOSAppOnMac {
            return false
        }
        if #available(iOS 26.1, *), ProcessInfo.processInfo.isiOSAppOnVision {
            return false
        }
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return false
        }
        let folder = Bundle.main.bundleURL.appendingPathComponent("Extensions", isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return contents.contains { url in
            url.pathExtension == "appex" && Bundle(url: url)?.bundleIdentifier == bundleId + ".WidgetRuntime"
        }
    }()

    private static func locked<T>(_ body: () -> T) -> T {
        MessageWidgetIsolation.lock.lock()
        defer {
            MessageWidgetIsolation.lock.unlock()
        }
        return body()
    }

    /// Applies `body`; a placement it changes moves the generation and is posted to the bubbles.
    private static func change(_ body: () -> Void) {
        MessageWidgetIsolation.lock.lock()
        let before = MessageWidgetIsolation.currentPlacement
        body()
        let changed = MessageWidgetIsolation.currentPlacement != before
        if changed {
            MessageWidgetIsolation.generationValue += 1
        }
        MessageWidgetIsolation.lock.unlock()
        if changed {
            MessageWidgetAvailability.noteChange()
        }
    }

    /// The transport for a widget made now with `setup`: the extension's under `.extension` (never the app's then: no
    /// fallback while isolation is on), one that never starts under `.disabled` (the pill, whoever makes the widget),
    /// else the app's.
    static func transport(setup: WidgetCoreSetup) -> WidgetCoreTransport {
        let placement = MessageWidgetIsolation.placement
        if placement == .disabled {
            return ExtensionWidgetCoreTransport(setup: setup, channel: UnavailableWidgetExtensionChannel())
        }
        if placement == .extension {
            if let channel = MessageWidgetIsolation.channelForTesting {
                return ExtensionWidgetCoreTransport(setup: setup, channel: channel)
            }
            #if canImport(ExtensionFoundation)
            if #available(iOS 26.0, *) {
                return ExtensionWidgetCoreTransport(setup: setup, channel: XPCWidgetExtensionChannel.shared)
            }
            #endif
        }
        return InProcessWidgetCoreTransport(setup: setup)
    }
}

import Foundation
import WidgetCoreValues
import WidgetRuntimeIOS

/// Which JavaScript engine a widget made now runs (the replaceable-engine design's §9): JavaScriptCore by default (the
/// user, 2026-11-17), QuickJS when the server's `ios_widgets_engine` says `quickjs` for any live account (an override
/// always takes effect) or Debug Settings forces it. Nothing else changes it: a widget on JSC where JSC cannot run fails
/// to start (the user: no fallback to QuickJS unless the server or Debug Settings says so). Only widgets in the app:
/// the extension always runs QuickJS (D3), and isolation decides first. A change of the app's
/// engine moves `generation` and posts `MessageWidgetAvailability`'s change, and the registry boots each widget in the
/// app again under the new engine (its key holds it). Any thread.
public enum MessageWidgetEngine {
    /// Debug Settings ▸ "Widget engine" (ExperimentalUISettings.widgetEngine, fed by AccountContextImpl).
    public enum Override: Int32, Equatable {
        /// The server's key decides.
        case server = 0
        case quickJS = 1
        case jsc = 2
    }

    public static let appConfigurationKey = "ios_widgets_engine"

    /// One account's vote: `quickjs` overrides the default; anything else (`jsc`, absent, or a value this build does not
    /// know) is the default, JSC.
    public static func vote(configurationValue: Any?) -> MessageWidgetEngineKind {
        return (configurationValue as? String) == "quickjs" ? .quickJS : .jsc
    }

    private static let lock = NSLock()
    private static var serverValue: MessageWidgetEngineKind = .jsc
    private static var overrideValue: Override = .server
    private static var generationValue = 0
    private static var availableForTesting: Bool?

    /// The server's engine, every live account's votes combined (MessageWidgetAppConfiguration).
    public static var serverEngine: MessageWidgetEngineKind {
        get {
            return MessageWidgetEngine.locked { MessageWidgetEngine.serverValue }
        }
        set {
            MessageWidgetEngine.change { MessageWidgetEngine.serverValue = newValue }
        }
    }

    public static var debugOverride: Override {
        get {
            return MessageWidgetEngine.locked { MessageWidgetEngine.overrideValue }
        }
        set {
            MessageWidgetEngine.change { MessageWidgetEngine.overrideValue = newValue }
        }
    }

    /// Tests only: whether JSC can run, in place of what this process finds.
    static var jscAvailableForTesting: Bool? {
        get {
            return MessageWidgetEngine.locked { MessageWidgetEngine.availableForTesting }
        }
        set {
            MessageWidgetEngine.change { MessageWidgetEngine.availableForTesting = newValue }
        }
    }

    /// Moves once per change of the app's engine (tests read it; the registry's key holds the engine itself).
    static var generation: Int {
        return MessageWidgetEngine.locked { MessageWidgetEngine.generationValue }
    }

    /// Whether JSC can run here: compiled in, with its private functions (`WRSession.jscAvailable`): every iOS from 15.0
    /// has them (the user, 2026-11-17). Informative only (Debug Settings' row): the engine does not depend on it.
    public static var jscAvailable: Bool {
        return MessageWidgetEngine.locked { MessageWidgetEngine.currentlyAvailable }
    }

    /// The engine of a widget made now in the app.
    public static var appEngine: MessageWidgetEngineKind {
        return MessageWidgetEngine.locked { MessageWidgetEngine.currentAppEngine }
    }

    /// The engine of a widget made now at `placement`: the app's in the app, QuickJS anywhere else.
    public static func engine(for placement: MessageWidgetIsolation.Placement) -> MessageWidgetEngineKind {
        return placement == .app ? MessageWidgetEngine.appEngine : .quickJS
    }

    private static let systemHasJSC: Bool = WRSession.jscAvailable

    private static var currentlyAvailable: Bool {
        return MessageWidgetEngine.availableForTesting ?? MessageWidgetEngine.systemHasJSC
    }

    private static var currentAppEngine: MessageWidgetEngineKind {
        let wanted: MessageWidgetEngineKind
        switch MessageWidgetEngine.overrideValue {
        case .server:
            wanted = MessageWidgetEngine.serverValue
        case .quickJS:
            wanted = .quickJS
        case .jsc:
            wanted = .jsc
        }
        return wanted
    }

    private static func locked<T>(_ body: () -> T) -> T {
        MessageWidgetEngine.lock.lock()
        defer {
            MessageWidgetEngine.lock.unlock()
        }
        return body()
    }

    /// Applies `body`; an app engine it changes moves the generation and is posted to the bubbles.
    private static func change(_ body: () -> Void) {
        MessageWidgetEngine.lock.lock()
        let before = MessageWidgetEngine.currentAppEngine
        body()
        let changed = MessageWidgetEngine.currentAppEngine != before
        if changed {
            MessageWidgetEngine.generationValue += 1
        }
        MessageWidgetEngine.lock.unlock()
        if changed {
            MessageWidgetAvailability.noteChange()
        }
    }
}

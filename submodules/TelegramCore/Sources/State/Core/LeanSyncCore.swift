import Foundation
internal import LeanSyncCoreC

/// The Lean sync core's start-up (`SyncCore/Host/lean_sync_core_host.c`): the runtime, the handle class and the
/// core's modules, once. The generated bindings (`SyncCoreBindings.swift`) call `ensureInitialized()` before their
/// first Lean call, so their callers need not. A handle's Swift object is released here when Lean drops the handle,
/// on whichever thread drops it.
enum LeanSyncCore {
    /// Runs the start-up once; its value is how long it took, in ms (budget 1 ms, the M2b plan's Task 11). The first
    /// core host logs it (`logStartup`), not this: the bindings' callers include the world runs, which have no shared
    /// logger.
    private static let startupMilliseconds: Double = {
        let started = CFAbsoluteTimeGetCurrent()
        let status = lean_sync_core_initialize({ object in
            guard let object else {
                return
            }
            Unmanaged<AnyObject>.fromOpaque(object).release()
        })
        if status != 0 {
            preconditionFailure("The Lean sync core failed to initialize")
        }
        return (CFAbsoluteTimeGetCurrent() - started) * 1000.0
    }()

    private static let loggedStartup: Void = {
        #if DEBUG
        Logger.shared.log("State", "LeanSyncCore: initialized in \(String(format: "%.3f", startupMilliseconds)) ms")
        #endif
    }()

    /// Logs the start-up's duration once (DEBUG builds), for the device checklist.
    static func logStartup() {
        _ = LeanSyncCore.loggedStartup
    }

    static func ensureInitialized() {
        _ = LeanSyncCore.startupMilliseconds
    }
}

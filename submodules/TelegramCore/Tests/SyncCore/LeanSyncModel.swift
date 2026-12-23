import Foundation
@testable import TelegramCore
internal import LeanSyncModelC

/// Starts the model server's Lean modules (`SyncCore/Model/`), after the core's runtime; the generated `syncModel…`
/// functions call it first.
enum LeanSyncModel {
    private static let initialized: Void = {
        LeanSyncCore.ensureInitialized()
        if lean_sync_model_initialize() != 0 {
            preconditionFailure("The Lean model server failed to initialize")
        }
    }()

    static func ensureInitialized() {
        _ = LeanSyncModel.initialized
    }
}

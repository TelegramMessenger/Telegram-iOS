import Foundation
@testable import Postbox
internal import LeanSyncModelC

/// Starts the model's Lean modules (`SyncCore/Model/`) for Postbox's tests, after the index's runtime; the generated
/// `syncModel…` functions call it first (`ProvedIndexTrustedRowsTests` reads Postbox's tables as the model's store).
enum LeanSyncModel {
    private static let initialized: Void = {
        PostboxLeanIndex.ensureInitialized()
        if lean_sync_model_initialize() != 0 {
            preconditionFailure("The Lean model server failed to initialize")
        }
    }()

    static func ensureInitialized() {
        _ = LeanSyncModel.initialized
    }
}

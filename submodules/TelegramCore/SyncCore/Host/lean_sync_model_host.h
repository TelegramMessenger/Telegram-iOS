// The model server's start-up (SyncCore/Model/, linked only into TelegramCoreTests).
#pragma once

/// Initializes the model's Lean modules and, through them, the standard library in full, once. The Lean runtime must
/// already be running (`lean_sync_core_initialize`). Returns 0 on success.
int lean_sync_model_initialize(void);

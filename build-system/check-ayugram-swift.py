"""Parse the fork's Swift changes with the real compiler, without requiring SDK modules."""
from pathlib import Path
import subprocess

files = [
    "submodules/SettingsUI/Sources/AyuGramSettingsController.swift",
    "submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift",
]
core = Path("submodules/TelegramCore")
files += [str(path) for path in core.rglob("AyuGram*.swift")]
files += [str(core / "Sources" / path) for path in [
    "State/AccountViewTracker.swift", "State/ManagedAccountPresence.swift",
    "State/ManagedLocalInputActivities.swift", "State/Sync/StateReplay+Messages.swift",
    "State/SynchronizePeerReadState.swift", "State/PendingThreadReads.swift",
    "State/Core/SyncCoreReadStateExecutors.swift", "State/ManagedConsumePersonalMessagesActions.swift",
    "State/ManagedSynchronizeConsumeMessageContentsOperations.swift", "State/ManagedSynchronizeViewStoriesOperations.swift",
    "TelegramEngine/Messages/ApplyMaxReadIndexInteractively.swift",
    "TelegramEngine/Messages/InstallInteractiveReadMessagesAction.swift",
    "TelegramEngine/Messages/MarkAllChatsAsRead.swift",
    "TelegramEngine/Messages/MarkMessageContentAsConsumedInteractively.swift",
    "TelegramEngine/Messages/Stories.swift", "TelegramEngine/Messages/TelegramEngineMessages.swift",
]]
for filename in files:
    subprocess.run(["xcrun", "swiftc", "-frontend", "-parse", filename], check=True)
print(f"Parsed {len(files)} Swift source files")

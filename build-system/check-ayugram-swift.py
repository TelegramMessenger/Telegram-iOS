"""Parse the fork's Swift changes with the real compiler, without requiring SDK modules."""
from pathlib import Path
import subprocess

files = [
    "submodules/ItemListUI/Sources/Items/ItemListSwitchItem.swift",
    "submodules/TelegramUI/Sources/AppDelegate.swift",
    "submodules/PasscodeCore/Sources/Passcode.swift",
    "submodules/PasscodeCore/Sources/PasscodeScope.swift",
    "submodules/WidgetItems/Sources/WidgetItems.swift",
    "Telegram/Share/ShareRootController.swift",
    "Telegram/NotificationContent/NotificationViewController.swift",
    "Telegram/NotificationService/Sources/NotificationService.swift",
    "Telegram/SiriIntents/IntentHandler.swift",
    "Telegram/BroadcastUpload/BroadcastUploadExtension.swift",
    "Telegram/WidgetKitWidget/TodayViewController.swift",
    "submodules/SettingsUI/Sources/AyuGramSettingsController.swift",
    "submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift",
]
core = Path("submodules/TelegramCore")
files += [str(path) for path in core.rglob("AyuGram*.swift")]
files += [str(core / "Sources" / path) for path in [
    "State/AccountViewTracker.swift", "State/ManagedAccountPresence.swift",
    "State/ManagedLocalInputActivities.swift", "State/Sync/StateReplay+Peers.swift", "State/Sync/StateReplay+ReadStates.swift",
    "State/MessageReactions.swift", "PendingMessages/EnqueueMessage.swift", "State/Sync/StateReplay+Messages.swift",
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

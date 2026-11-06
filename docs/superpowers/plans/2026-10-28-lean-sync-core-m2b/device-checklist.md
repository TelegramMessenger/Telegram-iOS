# Lean sync core M2b: the device checklist

For the owner (or a tester) on a real device, with a test account. Agents build the `release_arm64` app (signed,
development profile); installing it, the real-account session and the on-device measurements are done here. Record the
result of each step in the right-hand column and hand the filled file back (the M2b report quotes it).

## Before

| | Step | How | Result |
|-|------|-----|--------|
| 1 | Install the build | `release_arm64` from the M2b tree (commit noted here), development profile; or a DEBUG build for steps 9 and 10's numbers | |
| 2 | Turn the core on for the test account | Server: `ios_lean_sync_core: true` in the test account's app configuration (release builds follow only the key). DEBUG build: Debug Settings ▸ "Lean sync core [Restart App]" ▸ On also works | |
| 3 | Relaunch the app (the switch applies at launch) | Kill it from the app switcher, open it | |
| 4 | Confirm the core path | Debug Settings ▸ "Export sync recording" is listed (release builds list it only on the core path) and exports a non-empty JSON; in the State log: `SyncCoreHost: chain ended, pts …` after the launch's poll | |

## The app

| | Step | How | Result |
|-|------|-----|--------|
| 5 | Live messages arrive | From a second device, send messages to the account in a private chat, a group and a channel it follows; each shows at once, in order, without a gap | |
| 6 | A long offline gap resets | Airplane mode on (or the app killed) while the second device sends more messages than `pts_total_limit` (ask for a small limit on the test account, e.g. 50); back online: the State log shows `SyncCoreHost: reset 1 to pts …`, the chat list is right, every chat's newest messages are there, older history loads on scroll | |
| 7 | A kill during a poll | Start the app after a gap (step 6's setup), kill it while it is updating ("Updating…" in the title), open it again: it catches up, nothing is lost or doubled | |
| 8 | The switch off and on again | Server key false (or Debug Settings ▸ Off), relaunch: the old path (no `SyncCoreHost` lines), messages still arrive; key true again, relaunch: the core path, and the state the old path left is where the core starts (no reset, no gap) | |

## The notification extension

| | Step | How | Result |
|-|------|-----|--------|
| 9 | A notification while the app is killed | Kill the app; send a message from the second device: the notification shows the right sender and text. The extension's log (Debug Settings ▸ "Send Notification Logs") shows its poll on the core (`standalonePollDifference` with no `NotificationService` restart after a slice) | |
| 10 | Then the app opened | Open the app from the notification: the message is in the chat once, the app does not reset, at most one extra poll after the extension's write | |
| 11 | A long gap seen first by the extension | As step 6, but with the app killed throughout; the first push wakes the extension, which ends without a reset (no `messages.getDialogs` in its log); opening the app then resets once | |

## Numbers

| | Measure | How | Result |
|-|---------|-----|--------|
| 12 | Start-up | DEBUG build: the State log's `LeanSyncCore: initialized in … ms` on a cold launch (budget 1 ms) | |
| 13 | Memory | Xcode's memory gauge (or Instruments ▸ Allocations) after step 5's session, the core path against the old path on the same account; note the difference | |
| 14 | The recording | Debug Settings ▸ "Export sync recording" after step 6: the JSON opens, holds `pushed`, `answered`, `committed` entries and no message text or name | |

## After

Turn the key off for the test account if it should not stay on. Note anything unexpected below, with the time it
happened (the State log and the recording cover the last minutes before it).

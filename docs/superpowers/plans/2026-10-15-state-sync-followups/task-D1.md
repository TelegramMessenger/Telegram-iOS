# Task D1: Remove ContactSyncManager's unreachable isContact updates

## Goal

Delete `ContactSyncManager.addIsContactUpdates` and the `.updateIsContact` operation it queues. Stage 1 cut the only
producer (the `isContact` chain from `AccountStateManager` into `Account.swift`), so nothing can call the method or
construct the operation. Pure dead-code removal: no behaviour changes.

## Today (HEAD 2ffe3d39aa)

All in `submodules/TelegramCore/Sources/State/ContactSyncManager.swift`; nothing outside the file refers to any of it
(`git grep -n "addIsContactUpdates\|updateIsContact(" -- submodules` lists only this file; the
`updateIsContactSynchronizationEnabled` hits in SettingsUI and TelegramEngineContacts are a different API):

- `:33` the enum case `case updateIsContact([(PeerId, Bool)])` of the private `ContactSyncOperationContent`.
- `:105-107` `ContactSyncManagerImpl.addIsContactUpdates(_:)`, which only calls `addOperation(.updateIsContact(...))`.
- `:134-153` the `.updateIsContact` branch of `addOperation` (merges pending updates, inserts at the head).
- `:215-229` the `.updateIsContact` branch of `startOperation` (rewrites the contact peer ids in a transaction).
- `:439-443` the wrapper `ContactSyncManager.addIsContactUpdates(_:)` (module-internal: the class is not `public`, so
  Telegram-Mac cannot call it either).

## Design

- Delete all five pieces. Both `switch` statements over `ContactSyncOperationContent` stay exhaustive with the three
  remaining cases (`waitForUpdatedState`, `updatePresences`, `sync`).
- `deliverOnMainQueue` was used only by the deleted branch; it is a SwiftSignalKit function, so nothing else changes
  (no import becomes unused in a way Swift warns about).
- Rejected: keeping the operation "for later". The isContact information now arrives through the regular peer
  updates; a dormant second writer of the contact list is a hazard, not a feature.
- No pin: the deleted code is unreachable, so there is no behaviour to hold.

## Edits

All in `ContactSyncManager.swift` (5 replacements, `tasks-D.json` entry `D1`):

1. Enum: drop the line `    case updateIsContact([(PeerId, Bool)])`.
2. Impl: drop `func addIsContactUpdates(_ updates:)` and the blank line after it (anchor ends at `func addOperation(`).
3. `addOperation`: drop the whole `case let .updateIsContact(updates):` branch (20 lines, through the
   `self.operations.insert(operation, at: 1)` / `}` pair); the `switch` now ends after the `.sync` branch.
4. `startOperation`: drop the whole `case let .updateIsContact(updates):` branch (15 lines, through
   `|> deliverOnMainQueue).start(completed: { completion() }))`).
5. `ContactSyncManager`: drop the blank line and the `addIsContactUpdates` wrapper after `beginSync`; the class now ends
   with `beginSync`.

## Tests

None added (dead code). The suite is the check:

```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D1 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D1 --tests   # 0 test edits
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D1 --prod
git grep -n "addIsContactUpdates\|updateIsContact(" -- submodules    # expect no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green, same count
```

There is no RED step.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 441 tests and `//submodules/Postbox:PostboxTests` 193 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests. TelegramCoreTests stays 441 (PostboxTests 193, untouched).

## Risks

- None at run time: no caller exists. A missed reference would be a compile error, which the test build shows.
- `swiftc -parse` does not resolve names, so rely on the `git grep` above and the test build, not on the parse.

## Commit message

```
TelegramCore: remove ContactSyncManager's unreachable isContact updates

addIsContactUpdates and the updateIsContact operation it queued lost
their only producer in stage 1, when the isContact chain from the
state manager was cut at Account.swift. Nothing can reach them. No
behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

# Fix G4 (nse group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `G4`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

In the update switch of finalStateWithUpdatesAndServerTime (Sync/UpdateInterpreter.swift), `updateDialogPinned` calls `preconditionFailure()` when its DialogPeer has no peer id (:898-903). `updatePinnedDialogs` does the same inside `order.map` (:913-918). `Api.DialogPeer.peerId` is nil exactly for `.dialogPeerFolder` (UpdatesApiUtils.swift:325-335).

The same interpreter serves pushes, getDifference other_updates and the extension's poll. A folder entry would therefore crash the app, and, when it arrives in a difference, crash it again at every launch because the state never advances; it would also crash the notification extension. The audit notes the server has never been observed sending one. `updatePinnedSavedDialogs` already uses compactMap (:931-937).

## Design

Skip the folder.
- updateDialogPinned: the trapping else branch becomes `break`. An unlabeled break inside an if inside a switch case leaves the switch, so the loop moves on to the next update, and `let item` stays definitely initialized.
- updatePinnedDialogs: use `order.compactMap { $0.peerId.map(PinnedItemId.peer) }`, exactly as updatePinnedSavedDialogs does.

A folder entry carries nothing this client models: PinnedItemId has only `.peer`, and the getPinnedDialogs sync already skips `dialogFolder` (ManagedSynchronizePinnedChatsOperations.swift:180-182). This is the smallest change, with no Api, model or persisted-encoding change.

The tests' Api values come from four new StateSyncApi factories, following the harness rule that StateSyncApi owns every constructor shape and its flags.

Alternative: rewrite as `if let peerId { … }`. Clearer to some readers, but it re-indents the block; rejected as not minimal. A log line for a skipped folder was judged unnecessary.

## Behaviour change

An updateDialogPinned (pin or unpin) that names a folder is ignored: no state change and no pinned-chats sync operation.

An updatePinnedDialogs whose order contains a folder is applied as the order of its peers. If those peers match the stored pinned set, the stored order is replaced (setPinnedItemIds); otherwise the replay queues a pinned-chats sync, as for any mismatched reorder.

Both cases used to crash the process (app or notification extension). Updates without folder entries are unchanged.

## RED (before the production change)

Both new tests trap on today's code. Measured on a hand-linked bundle of HEAD's TelegramCore with the new tests, each run alone (`bz.sh --test_filter=PushCharacterizationTests/<name>`):
- testDialogPinnedFolderIsSkippedAndTheRestOfTheBatchApplies ends with `TelegramCore/UpdateInterpreter.swift:902: Fatal error`.
- testPinnedDialogsOrderWithAFolderReordersTheChats ends with `TelegramCore/UpdateInterpreter.swift:915: Fatal error`.
Each then reports `Child process terminated with signal 5: Trace/BPT trap` (xctest exit 133).

These are crashes, not assertion failures, so the tests and the fix go in one commit. pinFlips is empty: no characterization test pins G4.

After the fix both pass in 25 of 25 repeated runs. The discriminating checks are the pinned-item read-backs, which show that the rest of the batch applied. The second test also asserts the seeded order before the push, so a Postbox ordering surprise shows up separately from the fix.

## Risks

- If the server ever means "pin the archive folder in the main list", this client still does not model it, as the getPinnedDialogs sync already doesn't. The only difference from today's intended behaviour is that there is no crash.
- A `break` inside an `if` inside the switch is easy to misread as leaving the loop; the comment says it leaves the switch. A later refactor that moves this case into a closure or helper must turn it into `return` or `continue` as appropriate.
- Server emission of dialogPeerFolder in these updates is unverified (the audit marks G4 partially confirmed). The tests prove only that the crash is gone and the rest of the batch applies.

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/StateSyncApi.swift`

Placement: Harness factories, at the end of the `// MARK: - Update` section: immediately after updateNewEncryptedMessage and before `// MARK: - Updates (pushes)`. Insert right after this anchor, which is unique and verbatim: "    static func updateNewEncryptedMessage(chatId: Int32 = 1, randomId: Int64 = 1, date: Int32, qts: Int32) -> Api.Update {\n        return .updateNewEncryptedMessage(.init(message: self.encryptedServiceMessage(chatId: chatId, randomId: randomId, date: date), qts: qts))\n    }\n". The code starts with an empty line.

```swift

    /// `dialogPeer#e56dbf05` for the chat with user `userId`.
    static func dialogPeerUser(_ userId: Int64) -> Api.DialogPeer {
        return .dialogPeer(.init(peer: self.peerUser(userId)))
    }

    /// `dialogPeerFolder#514519e2`: a chat folder (folder 1 is the archive). It names no peer:
    /// `Api.DialogPeer.peerId` is nil (issue G4).
    static func dialogPeerFolder(folderId: Int32 = 1) -> Api.DialogPeer {
        return .dialogPeerFolder(.init(folderId: folderId))
    }

    /// `updateDialogPinned#6e6fe51c`: `pinned` flags.0 when asked; no `folder_id` (flags.1), so the
    /// root chat list.
    static func updateDialogPinned(_ peer: Api.DialogPeer, pinned: Bool) -> Api.Update {
        return .updateDialogPinned(.init(flags: pinned ? (1 << 0) : 0, folderId: nil, peer: peer))
    }

    /// `updatePinnedDialogs#fa0f3ca2`: `order` flags.0; no `folder_id` (flags.1), so the root chat list.
    static func updatePinnedDialogs(order: [Api.DialogPeer]) -> Api.Update {
        return .updatePinnedDialogs(.init(flags: 1 << 0, folderId: nil, order: order))
    }

```

### Into `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

Placement: Inside PushCharacterizationTests, immediately after testInOrderPushIsAppliedWithoutRequests (flow 4) and before the `/// Flow 5, part 1.` doc comment. This keeps it away from testResetInBatchCommitsButDropsEvents, whose last assertion the Q4 fix flips. Insert right after this anchor, which is unique and verbatim: "        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10))\n        XCTAssertEqual(self.isUpdating.values, [true, false])\n    }\n". The code starts with an empty line.

```swift

    /// G4 (fixed). An updateDialogPinned naming a folder (`dialogPeerFolder`, which has no peer id) is
    /// skipped; it was `preconditionFailure()`, which crashed the app (or the extension) on the batch,
    /// and on every launch when it came in a difference. The chat pinned in the same batch is pinned.
    func testDialogPinnedFolderIsSkippedAndTheRestOfTheBatchApplies() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 1, timestamp: self.baseDate, authorId: user, text: "stored")
        self.launchIdle()

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateDialogPinned(StateSyncApi.dialogPeerFolder(), pinned: true),
            StateSyncApi.updateDialogPinned(StateSyncApi.dialogPeerUser(200), pinned: true)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        let pinned = self.fixture.transaction { transaction -> [PinnedItemId] in
            return transaction.getPinnedItemIds(groupId: .root)
        }
        XCTAssertEqual(pinned, [.peer(user)])
    }

    /// G4 (fixed). An updatePinnedDialogs order containing a folder is applied without it; it was
    /// `preconditionFailure()`. The chats are reordered as the rest of the order says.
    func testPinnedDialogsOrderWithAFolderReordersTheChats() {
        let first = self.seedUserChat(200)
        let second = self.seedUserChat(201)
        self.fixture.storeMessage(peerId: first, id: 1, timestamp: self.baseDate, authorId: first, text: "stored")
        self.fixture.storeMessage(peerId: second, id: 1, timestamp: self.baseDate, authorId: second, text: "stored")
        self.fixture.transaction { transaction -> Void in
            transaction.setPinnedItemIds(groupId: .root, itemIds: [.peer(first), .peer(second)])
        }
        let seeded = self.fixture.transaction { transaction -> [PinnedItemId] in
            return transaction.getPinnedItemIds(groupId: .root)
        }
        XCTAssertEqual(seeded, [.peer(first), .peer(second)])
        self.launchIdle()

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updatePinnedDialogs(order: [
                StateSyncApi.dialogPeerFolder(),
                StateSyncApi.dialogPeerUser(201),
                StateSyncApi.dialogPeerUser(200)
            ])
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        let pinned = self.fixture.transaction { transaction -> [PinnedItemId] in
            return transaction.getPinnedItemIds(groupId: .root)
        }
        XCTAssertEqual(pinned, [.peer(second), .peer(first)])
    }

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                let item: PinnedItemId
                if let peerId = peer.peerId {
                    item = .peer(peerId)
                } else {
                    preconditionFailure()
                }

```

with:

```swift
                let item: PinnedItemId
                if let peerId = peer.peerId {
                    item = .peer(peerId)
                } else {
                    // G4: a folder (`dialogPeerFolder`) has no peer id and is never a pinned item here
                    // (a getPinnedDialogs result skips `dialogFolder` too), so the update is skipped.
                    // This `break` leaves the switch, not the loop over the updates.
                    break
                }

```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                    updatedState.addUpdatePinnedItemIds(groupId: groupId, operation: .reorder(order.map {
                        guard let peerId = $0.peerId else {
                            preconditionFailure()
                        }
                        return .peer(peerId)
                    }))

```

with:

```swift
                    // G4: a folder in the order is left out, as `updatePinnedSavedDialogs` does below.
                    updatedState.addUpdatePinnedItemIds(groupId: groupId, operation: .reorder(order.compactMap {
                        return $0.peerId.map(PinnedItemId.peer)
                    }))

```

## Commit message

```
TelegramCore: skip folder peers in pinned-dialog updates instead of trapping (G4)

updateDialogPinned and updatePinnedDialogs called preconditionFailure() on a dialogPeerFolder, the one
DialogPeer without a peer id. The interpreter serves pushes, getDifference and the notification
extension, so such an update would crash the app (on a difference, at every launch) or the extension.
A folder is not a pinned item on this client (the getPinnedDialogs sync skips dialogFolder too): the
single update is skipped and the reorder keeps its peers, as updatePinnedSavedDialogs already does.

StateSyncApi gains dialogPeerUser, dialogPeerFolder, updateDialogPinned and updatePinnedDialogs.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

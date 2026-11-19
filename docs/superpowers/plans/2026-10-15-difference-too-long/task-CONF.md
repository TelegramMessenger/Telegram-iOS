# Task CONF: confirm stored messages with the server (shared helper)

Area B. Applies first in the plan (before RS, RB, RC, RG). Machine-readable edits: `tasks-B.json`, id `CONF`.

## Goal

Add one helper that asks the server which of a set of stored Cloud messages still exist
(`confirmStoredMessages`) and one that applies the answer inside a write transaction
(`applyStoredMessageConfirmation`). The reset's ghost tail (RG), the chat-list hole fill (LF) and the
regular-chat history fill (F tasks) all use them, so a message is deleted only when the server says it no
longer exists (spec sections 3.3, 4 and 6).

## Today

- Nothing confirms stored messages. The nearest pattern is `resolveAssociatedMessages`
  (`Sources/State/Sync/SyncResolve.swift:746-860`): `messages.getMessages` for `CloudUser`/`CloudGroup`
  ids, `channels.getMessages` per channel, `StoreMessage(apiMessage:accountPeerId:peerIsForum:)`,
  `AccumulatedPeers`. It requests reply targets in parallel (`combineLatest`) and turns every error into an
  empty answer (`catch`), which would read as "deleted" here.
- Received deletions are applied in `StateReplay.swift`:
  - `.DeleteMessagesWithGlobalIds` (`:857-865`, from `updateDeleteMessages`, private chats and basic groups):
    `transaction.deleteMessagesWithGlobalIds(ids, forEachMedia:)` collects the media,
    then `mediaBox.removeCachedResources(…, force: true)`;
  - `.DeleteMessages` (`:866-870`, from `updateDeleteChannelMessages`): `_internal_deleteMessages`
    (`Sources/TelegramEngine/Messages/DeleteMessages.swift:42`), which updates thread stats and removes
    ephemeral replacements. It removes cached media only for secret chats (`:45-52`).
- `FetchMessageHistoryHoleSource` (`Sources/State/Holes.swift:123-135`) is `.network(Network)` or
  `.download(Download)`, and its `request(_:automaticFloodWait:)` is generic over the
  `(FunctionDescription, Buffer, DeserializeFunctionResponse<T>)` tuple every `Api.functions.…` returns, so it
  serves `messages.getMessages` and `channels.getMessages` as they are. No change to it is needed.
- Retry policies at HEAD:
  - `retryRequest` (`Sources/Network/Network.swift:1507-1510`) retries every error forever, 0.2 s more per
    attempt, at most 5 s.
  - `retryRequestIfNotFrozen` (`:1512-1524`) is the shape for "retry everything except named errors":
    `retry(retryOnError:…, maxRetries: nil, …)`, then `catch`.
  - The history fill's own operator (`Sources/State/Holes.swift:966-979`) passes `maxRetries: 0`. In
    `retry(retryOnError:…)` (`SSignalKit/SwiftSignalKit/Source/Signal_Catch.swift:160-166`) the first
    error makes `count == 1`, `1 >= 0`, so it calls `putError` at once. The fill does not retry at all; its
    `catch` turns the error into `nil` and `ManagedMessageHistoryHoles` asks again later.

## Design

- **New file** `Sources/State/StoredMessageConfirmation.swift`. All internal; `internal import TelegramApi`,
  `import MtProtoKit` (the error type of the requests). Interface:
  ```swift
  struct StoredMessageConfirmation { var existing: [StoreMessage]; var peers: AccumulatedPeers; var missing: Set<MessageId> }
  func confirmStoredMessages(accountPeerId: PeerId, postbox: Postbox, source: FetchMessageHistoryHoleSource, ids: [MessageId], knownPeers: AccumulatedPeers = AccumulatedPeers()) -> Signal<StoredMessageConfirmation, NoError>
  @discardableResult
  func applyStoredMessageConfirmation(transaction: Transaction, accountPeerId: PeerId, mediaBox: MediaBox, confirmation: StoredMessageConfirmation, versions: [MessageId: UInt32]) -> [MessageId]
  ```
- **Source.** Both requests go through `source.request(…)`, the caller's own source. The reset (RG) and the
  chat-list fill (LF) pass `.network(network)`; a history fill (F1, F2) passes the source it filled through,
  so a preload fill (`.download`) confirms through its own download session.
- **Requests.**
  - Ids are de-duplicated and sorted ascending (`MessageId` order: namespace, id, peer).
  - Private chats and basic groups go to `messages.getMessages`; their ids are account-global, so one
    request mixes chats.
  - Channels go to `channels.getMessages`, one channel at a time in peer id order.
  - At most 200 ids per request. Requests run one after another, folded with `mapToSignal`: private chats
    and basic groups first, then each channel.
  - Rejected: `combineLatest` (parallel).
- **`knownPeers`: the channel's fresh access hash.** One read transaction first builds each channel's
  `Api.InputChannel`: from `knownPeers` when it carries the channel (`apiInputChannel` of
  `knownPeers.get(peerId)`), else from the stored peer. The callers pass the peers of the answer they just
  got: the reset and LF the dialogs page's `fetchedChats.peers`, the history fill its `parsedPeers`. That
  matters for the reset and LF, which confirm before their transaction stores the page's peers, so the stored
  hash can be older than the page's. The same read takes `isForumOrMonoForum` from `knownPeers`, else from the
  stored peer.
- **Retry.**
  - `messages.getMessages`: `retryRequest`, which retries every error until it succeeds. Nothing gives up
    (owner rule 1).
  - `channels.getMessages`: every error is retried until it succeeds as well
    (`retry(retryOnError:…, delayIncrement: 0.2, maxDelay: 5.0, maxRetries: nil, …)`, `retryRequest`'s curve),
    except `CHANNEL_PRIVATE` and `CHANNEL_INVALID`. Those are the server's definite answer about the channel
    (the account can no longer read it, or the channel is not valid for it), not a transient failure. They
    become a `nil` answer: logged, that channel's ids are neither existing nor missing (left untouched), the
    channel's remaining batches are not sent, and the other requests continue.
  - A `nil` answer is never parsed. Parsing an empty answer would make every requested id missing.
  - Rejected: the fill's operator. It does not retry at all (see Today), so it would turn a transient error
    into "nothing confirmed" and leave the caller to redo the whole fill.
- **Parsing one answer** (`parseStoredMessageConfirmation`, private):
  - A real message (`message`, `messageService`) whose `StoreMessage` id is a requested id is *existing*.
  - A requested id that came back under another chat (same number, different peer) is *neither*. It is
    logged with `Logger.shared.log("State", …)` and left untouched.
  - `messageEmpty` does not parse, and an omitted id is not in the answer. Both are *missing*.
  - `messagesNotModified` cannot answer an unhashed request. If it came, it confirms nothing and deletes
    nothing (logged).
  - `channelMessages` copies get `ChannelMessageStateVersionAttribute(pts:)` of the answer, as the
    history fill does (`Holes.swift:1035-1038`). Without it a channel with `invalidatedPts` would
    revalidate the fresh copy again.
  - `peerIsForum` comes from the answer's peers, else from `knownPeers` or the stored peer (a bot forum is a
    `CloudUser`).
- **Skipped ids** are logged and are neither existing nor missing: a non-Cloud namespace, a peer that is
  not a private chat, basic group or channel, or a channel with no access hash in `knownPeers` or Postbox.
- **Apply.**
  - A candidate is touched only while it is stored with the `stableVersion` in `versions`.
    `Message.stableVersion` goes up on every rewrite (`MessageHistoryTable.swift:1843`), so the newer
    write wins.
  - Missing private-chat and basic-group messages are deleted exactly as the replay's
    `.DeleteMessagesWithGlobalIds` does: `deleteMessages(forEachMedia:)` collects the media, then
    `removeCachedResources(force: true)`.
  - Missing channel messages go through `_internal_deleteMessages`, as the replay's `.DeleteMessages`
    does.
  - Existing candidates: `updatePeers` with the answers' peers, then `addMessages(.Random)` with the
    fresh copies.
  - Returns the deleted ids.
  - Rejected: routing every deletion through `_internal_deleteMessages`. For a private chat it removes no
    cached media, which a received deletion does.
- **Not here: the ghost-tail candidate rule.** `storedCloudMessagesAboveTopMessages`, which the reset and
  LF share, reads with `Transaction.messageIdsInRange`, the Postbox API RG adds after CONF in plan order. So
  RG appends it to this file (see task RG); CONF itself does not use `messageIdsInRange`.

## Edits

1. New production file `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift` with these
   members:
   - the struct;
   - the private constant `storedMessageConfirmationBatchLimit = 200`;
   - the private helpers `storedMessageConfirmationBatches`, `StoredMessageConfirmationRequest` (a batch, its
     channel, its answer), `StoredMessageConfirmationProgress` (the fold state: the confirmation so far and the
     channels that refused) and `parseStoredMessageConfirmation`;
   - `confirmStoredMessages`;
   - `applyStoredMessageConfirmation`, which stays the file's last function: RG anchors its append on the
     file's last two lines, `    return deletedIds\n}\n`.

   The full code is in `tasks-B.json` (`CONF.newProdFiles[0]`).
2. New test file `submodules/TelegramCore/Tests/StateSync/StoredMessageConfirmationTests.swift`. No BUILD
   edit: `Tests/StateSync` and `Sources` are globbed.

No existing file changes.

## Tests

The new file `Tests/StateSync/StoredMessageConfirmationTests.swift` (full code in `tasks-B.json`,
`CONF.newTestFiles[0]`). It defines a private `ConfirmationApi` holding the `messageEmpty` factory and the
payload builders (`channelsGetMessagesPayload` takes the access hash, default 1, the hash `seedChannel`
stores), so it does not edit `StateSyncApi.swift`. It holds eleven tests, all on `StateSyncTestCase`, driving
the functions directly without a state manager, through `source: .network(self.network)`:

| Test | Pins |
|---|---|
| `testRegularIdsGoInBatchesOfTwoHundredOneAfterAnother` | 250 ids give `getMessages(1…200)` and then `getMessages(201…250)`; the second is not sent while the first is held; existing {5, 240}; 248 missing; the answer's user is in `peers` |
| `testChannelIdsGoPerChannelAfterTheRegularIds` | order: `messages.getMessages([9])`, then `channels.getMessages(300, [5, 6])`, then `channels.getMessages(301, [7])`; the stored access hash is used; a channel copy carries `ChannelMessageStateVersionAttribute(pts: 40)` |
| `testMessageEmptyAndOmittedIdsAreMissing` | `messageEmpty` → missing, omitted → missing, returned → existing |
| `testIdAnsweredUnderAnotherChatIsNeitherExistingNorMissing` | id 15 answered in chat 201: in neither set; 16 missing |
| `testAnErrorIsRetriedAndNothingIsLost` | a 500 error, then success: two identical requests; the result is decided by the answer |
| `testNothingToConfirmSendsNothing` | `[]` and a `Local`-namespace id send nothing and yield an empty confirmation |
| `testAChannelThatAnswersChannelPrivateOrInvalidIsLeftUntouched` | regular ids 9 (returned), 10; channel 300 with 201 ids answers `CHANNEL_PRIVATE`, 301 answers `CHANNEL_INVALID`, 302 answers empty. Requests: `messages.getMessages([9, 10])`, `channels.getMessages(300, 1…200)`, `channels.getMessages(301, [6])`, `channels.getMessages(302, [7])`: no retry of 300 or 301, 300's second batch (201) never sent, 302 still asked. Existing {9}; missing exactly {10, 302's 7}: 300's and 301's ids are in neither set |
| `testAChannelIsAskedWithTheAccessHashOfKnownPeersFirst` | channel 300 stored with hash 1, `knownPeers` carries it with hash 2: the request carries 2. Channel 301, stored only: the request carries the stored 1 |
| `testApplyDeletesMissingAndRestoresExisting` | missing 31 deleted; existing 30 re-stored with "fresh"; the answer's user 202 stored |
| `testApplyLeavesACandidateThatChangedSinceTheReadAlone` | both candidates rewritten after the version read: nothing deleted, nothing overwritten |
| `testApplyDeletesAMissingChannelMessage` | a missing channel message is deleted through the channel path |

**Expected RED** (tests applied, production not): the `TelegramCoreTests` target does not compile. The new
file fails with `cannot find 'confirmStoredMessages' in scope`,
`cannot find type 'StoredMessageConfirmation' in scope` and
`cannot find 'applyStoredMessageConfirmation' in scope`. No existing test changes. With the production
file, all eleven pass.

## Expected count

+11 tests. Executed 371 → 382 (CONF is the first task applied).

## Risks

- **Any other permanent channel error still retries forever**, by rule 1: only `CHANNEL_PRIVATE` and
  `CHANNEL_INVALID` count as a definite answer. Another error that never clears holds the caller until it is
  disposed; for the reset that holds the poll at the head of the queue. It is cancellable: disposing the caller's signal stops it, and a
  view that goes away disposes its fill.
- **`knownPeers` is trusted first.** A peer there is used whenever `apiInputChannel` accepts it. The callers'
  `knownPeers` carry full chats for the channels they confirm (a dialogs page lists each dialog's own chat;
  the history fill confirms no channel), so a `min` copy with a `genericPublic` hash is not expected. If one
  came, its request answers `CHANNEL_INVALID` at worst, which now leaves the channel untouched.
- **Refusal granularity.** A refusal is per channel within one call: the channel's remaining batches are
  skipped. The next caller asks again.
- **A preload (`.download`) confirmation** goes through the download session, which the harness's worker
  sessions never answer, so no test drives it. It is the same code with another `source`.
- **Cached media.** Media removal for private chats and basic groups is the replay's code path and is not
  covered by a test: the harness has no media fixture. Channel deletions remove no cached media, as
  received channel deletions do not either. Spec section 3.3 says "cached media included"; that holds only
  for private chats and basic groups.
- **Payload order.** The payload assertions are deterministic because of `MessageId`'s `<` (namespace, then
  id, then peer) on the de-duplicated ids, and because `Dictionary(grouping:)` keeps that order within each
  channel. Changing the sort changes the bytes of every request and fails the first two tests.
- **Version check.** It compares only `stableVersion`. A message re-inserted with a different timestamp
  restarts at version 0 (a new row); the window is a confirmation round trip.
- **`updatePeers`** with the answers' peers runs only when something is re-stored.
- Rule 5 (Swift 6.4): there is no `[weak]` capture anywhere; every new closure is passed straight to an
  operator. Rule 4: no queue hops are added. TelegramCore shared with macOS: no UIKit, no availability-gated
  API, and no persisted encoding changes.

## Commit message

```
TelegramCore: confirm stored messages with the server before deleting them

Adds confirmStoredMessages and applyStoredMessageConfirmation, the shared step the
differenceTooLong reset, the chat-list hole fill and the regular-chat fill use to
tell a message deleted during a gap from one the server still has. Requests go
through the caller's own source, run one after another, 200 ids each, and retry
every error until they succeed, so nothing is deleted on an error. A channel is
asked with the access hash of the answer the caller just got when it has one;
CHANNEL_PRIVATE and CHANNEL_INVALID leave that channel's messages untouched. A
candidate is applied only if unchanged since it was read.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

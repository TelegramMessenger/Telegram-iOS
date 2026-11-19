# State sync stage 5 (replay phases): cross-area check

The checker's record for the stage-5 plan (`design.md` in this directory, and the seven task pages). It covers how
the four areas' drafts compose, what compiles, and what the composed result is equivalent to. Everything was measured
on scratch trees built by `git archive 061f30d1d8` (TelegramCoreTests = 530). There was no Bazel build or test run.
Every tool named here is in
`/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/a0709534-864f-48cb-8aa2-557973066435/scratchpad/s5/check/`
(the "check directory"). Their outputs are in its `out/`, `snap-root/` and `tc/` subdirectories.

## 1. Result in one paragraph

All seven tasks compose in plan order (V1 → P1 → C1 → M1 → B1 → F1 → S1) on a fresh `git archive 061f30d1d8`. There
were no collisions. Every move script's dry run and real run succeed and print the design's `verified:` line. Every
move script and JSON entry refuses a second run, and so does every earlier move script on the final tree.
`swiftc -parse` passes on every changed or new file of every task. All 32 module typechecks exit 0 (8 trees × 4 modes:
Sources with `-warnings-as-errors`, `--sil`, `--emit`, `--tests`), with no warning beyond the base's three
pre-existing test warnings. A release-shaped `-Osize -wmo -emit-sil` pass on the final tree exits 0, as on the base.
The public API dump (swift-api-digester) is identical to the base's after every task.

The composed result is the base code moved as designed. All 86 case bodies, all 24 finalize steps and all 14 prepass
statements are identical to the base, dedented, apart from exactly C1's three designed rewrites and S1's eight
designed sites. Every other changed line is one the design generates, and the multiset accounts for all of them (none
left over). The design's exact texts match byte for byte (46 checks). Each phase makes the same transaction calls in
the same order as the base. Logs, hops and visibility are unchanged.

All 106 page greps give the page's values before and after their task.

I made one fix, comment-only: S1's test doc comment was rewrapped, because its first line was 122 columns.
Design deviations still to approve: M1's six family-doc wraps (section 3).

## 2. Per-area summary

| Area | Tasks | Mechanism | Tests added | Area's own verification (from its summary) |
|---|---|---|---|---|
| VB | V1, B1 | `tasks-VB.json` (V1: 6 prod replacements + 2 new files; B1: 7 prod + 2 new files) | 6 + 6 | V1 on base and with the real P1/C1 downstream; B1 on the real V1→P1→C1 tree with M1's anchors done by hand, a design fragment tree and a stub. VB had not run B1 against M1's real output. FS's chain applied it there; the checker also typechecked that B1 snapshot and measured the page's `self.applyUpdate…` row on it (4 → 8). |
| C | P1, C1 | `move_P1.py` + `tasks-C.json` (P1: 2 prod + 1 test file), `move_C1.py` (C1 JSON empty) | 3 + 0 | `compose.sh` base→C1, typechecks, 21 script-mutation cases, a negative control (undoing the 3 rewrites gives 4 explicit-self errors) |
| M | M1 | `move_M1.py` + `tasks-M.json` (3 `private` drops) | 0 | on C's tree, typechecks, 16 mutation cases, a rebuild check (old file rebuilt line for line from the new files), B1/F1/S1 downstream applied |
| FS | F1, S1 | `move_F1.py` (F1 JSON empty), `tasks-FS.json` (S1: 8 prod + 2 new files) | 0 + 1 | the full chain with area M's real script, typechecks, 15 `move_F1` mutation cases, a negative control (T5's forward-info lines put back → the unused-variable error) |

`apply_task.py` is stage 4's, copied unchanged (VB). Its docstring still says "stage-4 plan".

## 3. Design deviations

Made by the areas (none changes code; all are doc-comment wrapping):

1. **M1: family `///` docs over 120 columns are wrapped. The architect needs to approve this.**
   - **`+Messages` becomes three lines.** This is forced. Design 3 says "wrap at 120 as two `///` lines", but the text
     is 244 characters, and two lines of 116 characters hold at most 232.
   - **Five others become two lines each.** As single lines they would be ReadStates 132 columns, Threads 129,
     Settings 180, SecretChats 126 and Payments 123. Design 3 gives them as single lines and says nothing about
     wrapping them.
   - M wrapped greedily at 120 and kept the words. The checker confirmed that the words of every family doc equal
     design 3's (`designtext.py`). The longest doc lines per file are Messages 120, ReadStates 118, Threads 118,
     Settings 116, SecretChats 118, Payments 117.
   - The same rule reproduces design 1.5's two `+StateAdvance` lines exactly.
2. **F1's doc-wrap reading is not a deviation.** Design 4 says "`///` lines over 116 characters". FS read it as "the
   method's doc passes 120 columns at its 4-space indent". The two readings are the same rule: both hold exactly when
   the text after `/// ` is longer than 112 characters. The same 10 step docs wrap under either reading:
   `addHolesFromPreviousState`, `applyForumTopicListResets`, `applyPeerActivityTimestamps`,
   `applyStickerPackOperations`, `applyRecentGifs`, `processAddedSecretMessages`, `applyLangPackDifferences`,
   `applyUpdatedThemes`, `synchronizeStoriesOfFeedPeers` and `applyLiveTypingDraftUpdates`. Step 5's doc would not
   wrap only under a third reading, the text alone over 116 characters. Nothing to approve.
3. **VB found a prose slip in the design.** Design 9.3 says "six callers", but there are five call sites of
   `FinalStateReplayer.applyReplay`. Nothing depends on the number.
4. **Additions beyond the design, named on their pages; none is a deviation.**
   - P1's test 3 adds a `count == 3` assert next to the design's `Set` check.
   - S1's test also stores a `TelegramMediaAction`, which it compares by identity, and checks each field against the
     stored value as well as against the full initializer. Its message lives in a channel with `threadId: 1`.
   - `move_P1.py` and `move_F1.py` check more than the design asks.

Made by the checker: none. The fix in section 6 is a comment rewrap in a new test file.

## 4. Composition

Driver: `compose.sh 061f30d1d8 root` in the check directory (log: `compose-root.log`; the first run, before the fix,
is `compose-root-run1.log`, and its output is identical apart from paths). It builds `root/` with
`mkroot.sh`, which takes TelegramCore and Postbox's two allow-lists, the paths `PostboxImportCheck.py` reads. It runs
each task as its page's "Edits" section says:
- **V1, B1, S1:** `apply_task.py --check`, then `--tests`, then `--prod`.
- **P1:** `move_P1.py --dry-run`, then the real run, then the JSON `--check`, `--tests` and `--prod`.
- **C1, F1:** the move script's dry run and real run, then the JSON `--check` (no replacements).
- **M1:** `move_M1.py --dry-run`, then the real run, then the JSON `--check` and `--prod`.

After each task it checks that the move script refuses a second run (dry run and real run) and that the JSON
`--check` refuses a second run. It snapshots the tree to `snap-root/<ID>/` and runs `xcrun swiftc -parse` on every
Swift file that changed since the previous snapshot. At the end it runs every earlier move script on the final tree;
each refuses.

Each script's real-run output (identical to its dry run):

| Task | Script output | Files parsed |
|---|---|---|
| V1 | `V1: 6 replacements apply cleanly; 2 new file(s) absent` | 5 (StateReplay, StateReplayPolicy, StateReplayVerification, SyncSnapshot, ReplayRejectionTests) |
| P1 | `verified: 14 statements (122 significant lines) moved into ReplayPrepass.prepare in their order, what remains of the prologue is 47 declarations, 7 bindings`; JSON 2 replacements | 4 (AccountIntermediateState, StateReplay, StateReplayPrepass, ReplayPrepassTests) |
| C1 | `verified: 61 stored properties (9 inputs, 7 from the prepass, 45 accumulators), 3 types, 1 method, 86 labels, 3 rewrites, 12 closures reading members` | 1 (StateReplay) |
| M1 | `verified: 86 labels, 84 methods in 12 files, 2 kept in the dispatcher`; JSON 3 replacements | 13 (StateReplay + 12 family files) |
| B1 | `B1: 7 replacements apply cleanly; 2 new file(s) absent` | 4 (StateReplay, +StateAdvance, StateReplayBatching, ReplayBatchingTests) |
| F1 | `verified: 24 steps` (555 lines moved, 2 step locals, 7 closures reading members, 10 docs wrapped) | 2 (StateReplay, +Finalize) |
| S1 | `S1: 8 replacements apply cleanly; 2 new file(s) absent` | 5 (StateReplay, +Messages, +Threads, StoreMessage+Updating, StoreMessageUpdatingTests) |

The second runs refuse with these messages:
- `move_P1.py`: "replayFinalState already calls ReplayPrepass.prepare(".
- `move_C1.py`: "`final class ReplayContext {` already exists".
- `move_M1.py`: "StateReplay+Messages.swift already exists".
- `move_F1.py`: "StateReplay+Finalize.swift already exists".
- A JSON entry with a new file refuses because the file already exists. M1's JSON refuses because its three
  `private func` anchors occur 0 times.

## 5. Compile results

`tc_snaps.sh` runs `tc/typecheck.py` on each snapshot in four modes: Sources with the build's flags and
`-warnings-as-errors`, `--sil`, `--emit`, then `--tests` against the emitted module. The summary is
`tc/summary-snap-root.txt`; the run before the fix is `summary-snap-root-run1.txt`, and its results are the same.

| Tree | Sources | `--sil` | `--emit` | `--tests` |
|---|---|---|---|---|
| base | 751 files, exit 0 | 0 | 0 | 83 files, 0 (3 old warnings) |
| V1 | 752, 0 | 0 | 0 | 84, 0 (3 old warnings) |
| P1 | 753, 0 | 0 | 0 | 85, 0 (3 old warnings) |
| C1 | 753, 0 | 0 | 0 | 85, 0 (3 old warnings) |
| M1 | 765, 0 | 0 | 0 | 85, 0 (3 old warnings) |
| B1 | 766, 0 | 0 | 0 | 86, 0 (3 old warnings) |
| F1 | 767, 0 | 0 | 0 | 86, 0 (3 old warnings) |
| S1 (final) | 768, 0 | 0 | 0 | 87, 0 (3 old warnings) |

The three old warnings are the same on every tree: `ResetBackoffTeardownTests.swift:64`, `StateSyncFixture.swift:479`
and `MultipartUploadTests.swift:42`.

Further checks:
- **The typecheck catches what it must.** `neg/neg.sh` makes three copies of the final tree, each with one defect,
  and each fails:
  - an unused `let` in a family method: `initialization of immutable value … was never used`;
  - C1's `self.` dropped in the `.DeleteMessages` callback: `call to method 'addMessageThreadStatsDifference' in
    closure requires explicit use of 'self'`;
  - the `[updatedThemes = self.updatedThemes]` capture list dropped: `reference to property 'updatedThemes' in
    closure requires explicit use of 'self'`.

  (`typecheck.py` writes the `--emit` command over the plain run's `.cmd` file under the same label, so the plain
  `.cmd` files left behind no longer show `-warnings-as-errors`. The `-sil` `.cmd` files show the flag, and the
  first control above proves it was applied.)
- **Release-shaped pass.** `osize.sh` replays the `--sil` command with `-Osize` instead of `-Onone`, and without
  `-enable-testing` and Swift's `-DDEBUG`. It runs the SIL optimizer, which includes SimplifyCFG, the pass CLAUDE.md
  says crashes in release builds only. It exits 0 on both the base and the final tree (136 s each). IRGen and LLVM
  were not run.
- **Public API.** `apidump.py` + `apicmp.sh` dump the emitted module with swift-api-digester. On the recomposed tree,
  re-dumped from the re-emitted modules, it is identical to the base's after every task, V1 to S1 (30,174,252 bytes
  each; `out/apicmp.txt`). `publines.py` finds the same lines carrying
  `public`/`open` in TelegramCore Sources: 11,651 → 11,651, none added or removed.

## 6. Fixes made

1. **S1, `tasks-FS.json` (S1's `newTestFiles`) and `task-S1.md` ("Tests").** The test's doc comment was rewrapped at
   120 columns; its first line was 122. The words are unchanged, and the JSON's only change is that string. A note was
   added at the end of `task-S1.md`. Afterwards the composition was rerun from scratch, along with every typecheck and
   every check below.

No collision needed a fix. B1 applies on M1's real output (as FS's chain had already shown), compiles there, and the
page's `self.applyUpdate…` row reads 4 → 8, as its fragment tree predicted.

## 7. Interface table (final tree)

| File | Declarations (all internal) |
|---|---|
| `StateReplayVerification.swift` (V1) | `enum ReplayRejection: Equatable { case missingPeers([PeerId]); case accountStateChanged; case channelStateChanged([PeerId]) }`; `static func verify(_ transaction: Transaction, finalState: AccountMutableState) -> ReplayRejection?`; `static func missingPeerIds(_: Set<PeerId>, in: [PeerId: Peer]) -> [PeerId]`; `static func statesMoved(by: [AccountStateMutationOperation]) -> (accountState: Bool, channels: Set<PeerId>)`; `static func accountStateMatches(stored:snapshot:) -> Bool`; `static func channelStateMatches(stored:snapshot:) -> Bool` |
| `StateReplayPrepass.swift` (P1) | `struct ReplayPrepass` (7 `let`s: `peerActivityTimestamps`, `holesFromPreviousStateMessageIds`, `readInboxCloudMessageIds`, `addedConferenceInvitationMessagesIds`, `wasScheduledMessageIds`, `addedIncomingMessageIds`, `mappedWalletMessageIds`); `static func prepare(transaction: Transaction, finalState: AccountFinalState) -> ReplayPrepass` |
| `StateReplay.swift` | `func replayFinalState(…)` (signature unchanged); `final class ReplayContext` (61 stored properties: table A 9, B 7, C 45; nested `LiveTypingDraftUpdate`, `PeerIdAndMessageNamespace`, `MessageThreadStatsRecord`; `init(accountManager:postbox:accountPeerId:mediaBox:encryptionProvider:transaction:finalState:removePossiblyDeliveredMessagesUniqueIds:policy:prepass:)`; `addMessageThreadStatsDifference(threadKey:remove:addedMessagePeer:addedMessageId:isOutgoing:)`; `applyContentOperations(_ operations: [AccountStateMutationOperation])`; `finalize()`; `buildResult() -> AccountReplayedFinalState`); free functions `reactionGeneratedEvent`, `recordPeerActivityTimestamp`, `upsertEphemeralReplacement`, `deleteEphemeralMessages` (no longer `private`), `recordUpdatedWebpage` |
| `StateReplay+<Family>.swift` ×12 (M1) | `extension ReplayContext`: 84 `func apply<Case>(…)`, signatures as design 3. `+StateAdvance` also starts with B1's `applyStateAdvance(_ stateAdvance: StateAdvance)` |
| `StateReplayBatching.swift` (B1) | `struct StateAdvance` (`accountState`, `channelStates`, `invalidatedChannelPts`, `channelSynchronizedUntilMessageIds`); `struct BatchedReplayOperations` (`content`, `stateAdvance`); `private final class PendingMessageBatch`; `func batchContentAndDeferStateOperations(_:) -> BatchedReplayOperations` |
| `StateReplay+Finalize.swift` (F1) | `extension ReplayContext`: the 24 step methods of design 4, `func <step>()` each |
| `StoreMessage+Updating.swift` (S1) | `extension StoreMessage { convenience init(updating message: Message, attributes: [MessageAttribute], tags: MessageTags) }` |

The class and its extensions have 113 methods: 84 cases, 24 steps, and five others: `addMessageThreadStatsDifference`,
`applyContentOperations`, `finalize`, `buildResult` and `applyStateAdvance`.

## 8. Counts

TelegramCoreTests static count (`counts.sh`: `func test…()` in `submodules/TelegramCore/Tests`):

| base | V1 | P1 | C1 | M1 | B1 | F1 | S1 |
|---|---|---|---|---|---|---|---|
| 530 | 536 | 539 | 539 | 539 | 545 | 545 | 546 |

These are the design's numbers. The new suites hold:
- `ReplayRejectionTests` (`StateSyncTestCase`): 6;
- `ReplayPrepassTests` (`StateSyncTestCase`): 3;
- `ReplayBatchingTests` (`XCTestCase`): 6;
- `StoreMessageUpdatingTests` (`StateSyncTestCase`): 1.

All 16 typecheck against the emitted module. **None has run.**

## 9. Equivalence read (composed result against `061f30d1d8`)

### 9.1 Text: every line accounted for

- **`bodycheck.py`: verbatim moves, rebuilt from the base alone.** The script takes each of the 86 case bodies of the
  base switch, finalize's 24 steps (cut at design 4's first lines, without `:2288-2289`) and the 14 prepass
  statements, and compares each, dedented, with the method that holds it now.
  - On F1 (before S1) everything is identical except exactly three lines: the `.DeleteMessages` callback's `self.`
    and the two capture lists.
  - The prepass body is the 14 statements +4, in order, with design 2/P1's separators.
  - On S1, the same three lines differ, plus S1's six family sites (T3-T8). The F1→S1 diff was read against design
    2/S1's table site by site: T1-T7 lose their forward-info locals and call
    `StoreMessage(updating: currentMessage, attributes: attributes, tags: …)`, with `tags: tags` at T4 and T6 and
    `currentMessage.tags` elsewhere. T8 keeps its full rebuild and gains the comment.
  - `StoreMessageForwardInfo(_:)` builds the same seven fields as the memberwise form T5, T7 and T8 spell out
    (Postbox `Message.swift:502-523` at the base).
- **`designtext.py`: the design's exact texts.** 46 checks, all passing:
  - Byte-identical: `StateReplayVerification.swift` = 1.2; `StoreMessage+Updating.swift` = 1.9;
    `StateReplayBatching.swift` = 1.6 with the base's `:132-145`, `:154-174` (3 renames) and `:177-187`.
  - Found verbatim: `applyStateAdvance` and its separator; `applyContentOperations`' head and the never-reached
    comment; the entry point after C1 and after B1 (doc, signature unchanged, body); P1's eight bindings and the
    prepass file's frame; `finalize()` = 1.7.
  - The class: its doc; the 61 members with table A, B and C docs and declarations in order; the three nested types
    and the func verbatim from the base; the init; `buildResult` = base `:2591-2633` +4.
  - Section 3: the 86 labels, calls and signatures; each family file's imports, doc words and method order.
  - Section 4: step names, doc words and first lines.
- **`chainset.py`: chain-wide line multiset.** It compares the stripped non-blank lines of the base `StateReplay.swift`
  (2,467) with all replay files of the final tree (3,147). Every removed and added line falls in a named category,
  with none left over.
  - Removed:
    - `verifyTransaction`'s body, and the old verify block;
    - `optimizedOperations` and `OptimizeAddMessagesState`;
    - S1's 65 rebuild and forward-info lines;
    - the old forms of the 3 rewrites;
    - four `private` headers;
    - one comment word.
  - Added:
    - imports, docs and MARKs;
    - frames, method headers and calls;
    - members and init lines;
    - the new forms of the 3 rewrites, and the 7 helper calls;
    - the design's exact texts (V1, B1, P1's `return`), and B1's 3 renames.

### 9.2 Transaction calls, per phase boundary (`txorder.py`)

Calls are listed in static order, following the final tree through its calls. The base and final sequences are equal
in every phase:

| Phase | Base | Final | Calls |
|---|---|---|---|
| verify | `verifyTransaction` | `ReplayRejection.verify` | `getState` (only with an `.UpdateState`), `getPeerChatState` per moved channel, in the `Set`'s order |
| prologue → `prepare` | `:344-576` | `ReplayPrepass.prepare` | `Stories.StoredItem`, `setStory` ×2, `getPeerChatState`, `getTopPeerMessageId`, `filterStoredMessageIds` ×2, `applyWalletTransferMessageIds` (8, same order) |
| (pure) | the declarations | `ReplayContext.init`, `batchContentAndDeferStateOperations` | none |
| content | the switch's cases | the dispatcher: 80 methods and the 2 bodies it keeps (state labels excluded) | 159 calls, same sequence |
| state | `optimizedOperations`' tail through the 4 cases | `applyStateAdvance` → the same 4 methods, in `:189-203`'s order | `getState`, `setState`, then (`getPeerChatState`, `setPeerChatState`) ×3 |
| tail → `finalize` | `:1988-2589` | 24 step calls | 64 calls, same sequence |
| result | `return AccountReplayedFinalState(` | `buildResult()` | `WalletTransaction(apiTransaction:transaction:)` |

The runtime order is the operations' order. `content` is `optimizedOperations`' output without its state tail, and
both functions run the same code on it: the batcher's arms and flushes are base text (`designtext.py`). The state
values go into containers of the base's types, by the same subscript writes, and are applied after the last content
operation and before `finalize`, as before. `walletTonConnectEvents(operation:)` returns `[]` for the four state
operations (`WalletTonConnect.swift:384-396` at the base, `default: return []`), so dropping them from the content
loop does not change `walletTonConnectEventBatch`.

### 9.3 Mechanical counts (`eqgreps.py`, replay files of each tree)

| Pattern | base | V1 | P1 | C1 | M1 | B1 | F1 | S1 |
|---|---|---|---|---|---|---|---|---|
| `Queue`/`.async`, `deliverOn`, `DispatchQueue`, `\|>`, `Signal`, `[weak`/`[unowned` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `.start(` | 5 | 5 | 5 | 5 | 5 | 5 | 5 | 5 |
| `accountManager.transaction` / `postbox.transaction` / `removeCachedResources` | 2/1/2 | same | same | same | same | same | same | same |
| `Logger.shared.log(` lines (and the multiset of the lines) | 12 | 12 (identical) | 12 (identical) | 12 (identical) | 12 (identical) | 12 (identical) | 12 (identical) | 12 (identical) |
| `transaction.<method>(` multiset | 193 calls | identical | identical | identical | identical | identical | identical | identical |
| `break` / `continue` (code) | 28/3 | 28/3 | 28/3 | 28/3 | 28/3 | 28/3 | 28/3 | 28/3 |
| `return` (code) | 85 | 94 | 95 | 96 | 96 | 96 | 96 | 96 |
| `&` inout arguments | 6 | 6 | 6 | 6 | 6 | 6 | 6 | 6 |
| `for` loops | 82 | 82 | 82 | 82 | 82 | 82 | 82 | 82 |

All 11 new `return`s are in new code: V1 9 (11 in `ReplayRejection`, minus the base's 2), P1 1 (`prepare`), C1 1
(`return context.buildResult()`).

### 9.4 Control transfers

The bodies are verbatim, so what can change is only where a transfer lands, and the compiler settles that. A
case-level or step-level `break`, `continue` or `return` (the only `return` that compiles at that level is
`return nil`) is an error inside a `Void` method. So is a labelled `break` whose label is outside the method. All
of these typecheck. The dispatcher keeps the two case-level `break`s (`.UpdateAttachMenuBots`,
`.UpdateWalletTonConnectEvent`). The other 16 switch `break`s and all 47 `return`s bind inside their bodies, as the
M1 script asserts.

### 9.5 Closures and captures

- **Explicit `self` appears only in C1's three rewrites.** No other `self` occurs in the family and finalize files
  except metatypes (`X.self`). There is no `[self]` capture list.
- **Every other closure that reads a member is non-escaping, and the compiler proves it.** Each one uses implicit
  `self`, and the compiler requires explicit `self` in an escaping closure (the negative controls show the error).
  This proves design table D's "no" column.
- **The `.DeleteMessages` callback is escaping by type but called synchronously and never stored.**
  `DeleteMessages.swift:42-74` calls it once per channel message and keeps no reference to it. `ReplayContext` is
  therefore released when `replayFinalState` returns.
- **The capture lists see the values the old by-reference captures saw.** `langPackDifferences` and `updatedThemes`
  are written only in `.UpdateLangPack` and `.UpdateTheme` (`+Settings:83-93`; base `:1602-1610`), both in the
  content phase, before `finalize`. Nothing writes them after the closures are formed, and `postbox` is a `let` input.
- **Nothing new keeps an object alive.** Every escaping closure keeps exactly what it kept before:
  - the two account-manager closures hold copies of the values, plus `postbox`;
  - the nested `postbox.transaction` closure is row 5 of table D.

### 9.6 Exclusivity

Members are class stored properties now, so their accesses are checked at run time.
- Only two `inout` arguments are members: `recordPeerActivityTimestamp(… into: &peerActivityTimestamps)`
  (`+ReadStates:18`) and `recordUpdatedWebpage(… into: &updatedWebpages)` (`+Messages:398`). The other arguments on
  those lines do not read the member, and the callee touches only its parameter.
- One line names a member twice: `slowModeLastMessageTimeouts[k] = max(slowModeLastMessageTimeouts[k] ?? 0, …)`
  (`+Messages:218`). The read ends before the write begins.
- More generally, the bodies compiled at the base with these members as local `var`s, and Swift checks exclusivity
  statically for locals that no escaping closure captures. An overlap on one of them would therefore have been a
  compile error at the base. This is an argument, not a measurement.
- Three accumulators were reached by escaping closures at the base, so their accesses were already checked at run
  time: `messageThreadStatsDifferences` (through the local func, by the `.DeleteMessages` callback) and
  `langPackDifferences` and `updatedThemes` (the account-manager closures, which now hold copies).

### 9.7 Name resolution (`namecheck.py`)

- **No member is used in the base function before its declaration.** There are 61 members; 9 were parameters, and
  the others were all declared before the loop or, for `:2288-2289`, before their first use. Every moved name
  therefore resolves to the member that replaced the local of the same name.
- **Calls to the 113 methods are qualified.** Each occurs bare only in its own `func` line, except one bare call of
  `addMessageThreadStatsDifference` in `applyAddMessages`. The base made that same bare call to the local func, and
  no module-level function has that name.
- **The new names are unique.** At `061f30d1d8`, no declaration anywhere in `submodules/` or `third-party/` is named
  `ReplayContext`, `ReplayPrepass`, `ReplayRejection`, `StateAdvance`, `BatchedReplayOperations`,
  `PendingMessageBatch` or `batchContentAndDeferStateOperations`, so no imported name is shadowed. The three nested
  types exist only in the class.
- **The prepass statements read only their own names.** Of the base function's locals and parameters they read
  their 9 own names, `transaction` and `finalState`, so no name in them falls through to a module-level declaration.

### 9.8 Containers and iteration order

Every accumulator's declaration is the base line, verbatim, with a pure initializer. The four `StateAdvance` fields
have the base's four types. Every write statement is base text (9.1). The two prepass dictionaries that later
operations go on writing, `peerActivityTimestamps` and `addedIncomingMessageIds`, now share storage with the
`prepass` value until their first write, which copies the storage first. A copy keeps the capacity, seed and buckets,
and when a resize is needed the new storage's seed comes from its address, as at the base. Iteration order is
therefore what it was: Swift seeds each storage by its address, so the order was never fixed from run to run, and
each container still sees the same writes (design 7.11). This is listed as a reviewer point.

### 9.9 Logs, the Swift 6.4 shape, UIKit and Telegram-Mac

- **Logs:** byte-identical (9.3; also V1's four-line hash `e2cdc7bc…` and B1's Sync-directory log hash `e6e2a236…`,
  unchanged before and after).
- **The Swift 6.4 weak-capture miscompile shape** (a local `let` closure with `[weak]`/`[unowned]`): none in any
  changed file.
- **No UIKit, Display or AppKit import, and no availability attribute or check added**, in any of the 25
  changed or new files.
- **Telegram-Mac and the guards:** the new files are under `Sources/**` and `Tests/**`, which Bazel (`BUILD`) and
  SwiftPM (`Package.swift`, `path: "Sources"`) both glob. TelegramCore is exempt from `PostboxImportCheck.py`
  (`EXEMPT_PREFIXES`).
- **Hygiene:**
  - no tabs, no triple newline and no trailing spaces in the new files;
  - the only whitespace-only lines are the `'    '` separators between methods, in the family files (design 1.5)
    and in `+Finalize.swift` (23, design 1.7);
  - the 4 `'        '` lines left in `StateReplay.swift` (`:11`, `:23`, `:30`, `:34`) are base text in
    `reactionGeneratedEvent`, which no task moves;
  - one comment line over 120 columns, in `.UpdateAttachMenuBots`, was already that long at the base and stays on
    one line as the design says.

## 10. Page greps re-run (step 5)

`mkgitchain.sh` builds a scratch git repository (`gitchain/`) with one commit per snapshot. `pagegreps.py` re-runs
the greps of every page's "Equivalence checks" (106 checks, transcribed with their exact patterns and pathspecs;
each output is reduced to a number or short text in the command itself) in two states:
- **Before:** HEAD and the worktree are the previous snapshot.
- **After:** HEAD and the index are the previous snapshot, and the worktree is the task's (new files untracked). That
  is the pages' "after the task, before committing". The pages that say "`git add`ed" are run with `--untracked`,
  which sees the same files.

**All 106 checks give the page's values on both sides, and none is vacuous**; output is in `out/pagegreps.txt`:
- Every check that claims a change changes from its before value to its after value.
- Every "unchanged" check that counts a non-zero number counts the same number on both sides.
- The zero-count invariants have positive controls on the pages (F1 7 and S1 11:
  `AccountStateManager.swift` gives 8 `[weak` and 74 public lines), and the same patterns are used in C1 7 and M1 4/6.

Values worth seeing:
- V1: `verifyTransaction` 8 → 2.
- P1: the prepass calls move to `StateReplayPrepass.swift:38, 41, 54, 147, 155, 163` in the page's order; the
  moved-text multiset is 1 removed / 40 added.
- C1: the label digest is `b4c4d5d7aea2ca77d0a6c39dae3a36df` on both sides; `self.` 9 → 28; the multiset is
  10 / 130; whitespace-only lines in the function 95 → 0.
- M1: the methods per file are as on the page; the multiset is 5 / 374.
- B1: `self.applyUpdate…` 4 → 8, the number the page left to the checker; `result.append(` 15 → 11.
- F1: `finalize()` is 602 → 27 lines; the 555 moved lines are identical and in order.
- S1: `git diff --stat` is `3 files changed, 8 insertions(+), 70 deletions(-)`; the static test count is 545 → 546.

One substitution: S1 check 10 also searches `submodules/Postbox`, which the scratch tree does not hold. It was run on
the worktree at `061f30d1d8`: no `init(updating` in Postbox or TelegramCore (0).

## 11. Harness coverage per task (design 6, checked)

The checker could not run tests. Design 6's table was checked against the base tests by grepping the `.update…(`
names they use: 25 names, two of them Postbox transaction calls of the fixture. They agree with design 6:
- `StateSyncApi.updateReadHistoryInbox` is defined and never called, so `.ReadInbox` stays dark.
- `updateServiceNotification` (`BranchMergeTests`) is a popup with no `inbox_date`, so nothing is stored.
- `updatePinnedChannelMessages` and `updateChannelWebPage` would produce dark cases if they were replayed. They are
  the `ChannelPollSiteTests` pushes that design 6 says are answered by an empty difference (not re-verified by
  running).

The new suites cover the following directly, without a state manager:
- `ReplayRejectionTests` covers the three verification checks, their precedence and the two predicates.
- `ReplayPrepassTests` covers the read maxima as `prepare` computes them, the not-yet-stored incoming ids with the
  peer activity times, and the starts of the previous-state holes.
- `ReplayBatchingTests` covers merging, the barrier and ordering, state operations neither flushing nor reaching
  `content`, and last-value-wins.
- `StoreMessageUpdatingTests` covers the helper's fields against the full initializer.

**Harness-dark per task.** These are paths no test reaches; the reviewers read them.
- **V1:** `verify` through a state manager for a missing peer, a changed channel pts, and both checks failing at once.
  The new tests cover `verify` directly.
- **P1:**
  - the pre-cached story writes;
  - the read maxima as `.AddMessages` uses them (forum and monoforum threads only);
  - the conference invitations;
  - the wallet transfer mapping (no test sends `updateMessageID`).
- **C1:** both capture-list rewrites. Finalize steps 14 and 15 are dark, so no test forms either closure.
- **M1:** design 6's list of 68 content-case methods (84 − 16 reached; this read "60" until the M1 review counted),
  among them all seven calls cases and all eight payments cases, and the batching barrier `UpdateAttachMenuBots`.
  `UpdatePeerChatInclusion` is reached only if the reset tests produce it; nothing asserts it.
- **B1:** none beyond the batching barrier, which the new tests cover.
- **F1:** steps 2, 5-10, 14-21, 23 and 24, including both fire-and-forget steps. Steps 11-13 run with nothing
  decrypted, because no secret chat is stored.
- **S1:** all eight sites. The unit test pins the helper.

## 12. Equivalence risks per task (for the reviewers)

- **V1.** With both checks failing, the rejection reports the account state, and every channel is still checked and
  logged (ruling 7). The caller tests `!= nil`, so its single log line and its nil are unchanged. Compare
  `channelStateMatches` with base `:93-99` and `accountStateMatches` with `:77-81`: same operand order,
  `snapshot == stored`.
- **P1.** The 14 statements leave the function and take its parameters as arguments, and `prepare` is static, so a
  name could only resolve differently if it were not a parameter or one of their own (none is; 9.7). The values
  reach the context by copy (9.8). `var` is kept for the two the replay goes on writing.
- **C1.**
  - The class's stored properties are initialized when the context is built, after `prepare`; every initializer is
    pure.
  - The three rewrites (9.5).
  - Exclusivity is now checked at run time (9.6).
  - A member is visible in every method, where a local was visible only after its declaration; 9.7 shows no
    earlier use.
  - `ReplayContext`'s lifetime: the `.DeleteMessages` callback holds it strongly but synchronously.
- **M1.** The 84 signatures against the enum. Two `@escaping` parameters (`.UpdatePeer`, `.UpdateCachedPeerData`)
  are not needed by the bodies (area M measured this) but are harmless. Enum payload closures are escaping values.
  The `f` passed on is the same value.
  `var messages = messages` shadows the parameter in `applyAddMessages`. `operation` is read only in
  `applyUpdateInstalledStickerPacks`, through its own parameter.
- **B1.**
  - `content` must equal `optimizedOperations`' output minus its state tail.
  - `applyStateAdvance` must equal `:189-203` plus the four bodies.
  - The state operations no longer pass through `walletTonConnectEvents`, which is safe by its `default: return []`.
  - The batcher now runs after `ReplayContext.init` rather than at the loop's head; it is pure and there is no
    transaction call between those two points.
- **F1.**
  - Step boundaries.
  - Step 12 still starts with the `fetchGlobalPrivacySettings` read.
  - The two step-level locals stay in their steps.
  - The fire-and-forget comment and doc move nothing.
- **S1.**
  - At each site the helper must give the same fields: T4 and T6 pass `tags`, the rest `currentMessage.tags`.
  - The deleted forward-info locals were pure reads.
  - T8 keeps its full rebuild.
  - The helper's `flatMap(StoreMessageForwardInfo.init)` resolves to `init(_:)` exactly as the old sites did.

## 13. Order of tasks and commands

V1 → P1 → C1 → M1 → B1 → F1 → S1, one commit each, with each page's "Edits" commands as `compose.sh` runs them:
- **V1, B1, S1:** `apply_task.py . <ID> --check`, `--tests`, `--prod`.
- **P1:** `move_P1.py . --dry-run`, then `move_P1.py .`, then `apply_task.py . P1 --check`, `--tests`, `--prod`.
- **C1, F1:** the move script with `--dry-run`, then for real, then `apply_task.py . <ID> --check` (no
  replacements).
- **M1:** `move_M1.py . --dry-run`, then `move_M1.py .`, then `apply_task.py . M1 --check` and `--prod`.

The module compiles only after both halves of P1 and M1. The suite runs once per task, after `--prod`, because each
new suite names its task's new API (design 2). The new files to `git add` are named on each page.

## 14. Open items

1. **No Bazel build or test run.** 546 is a static count. The 16 new tests and the whole suite have never run on these
   trees; `--tests` exit 0 is the only stand-in. The stage's reviewers or executor run
   `Make.py test --target //submodules/TelegramCore:TelegramCoreTests` (CLAUDE.md) per task.
2. **The architect must approve M1's six family-doc wraps** (section 3.1).
3. **Release compilation was exercised up to the SIL optimizer** (`-Osize`). IRGen and LLVM, and a Telegram-Mac
   SwiftPM build, were not.
4. **Carried over:**
   - `PinnedForumTopicsPeerTests.swift:16` and `:51` still name `verifyTransaction` in doc comments (design 10.3,
     stage 6);
   - `walletStoreMessage` could use the S1 helper (design 10.4, followups);
   - the `.UpdateAttachMenuBots` comment line is over 120 columns, as it was at the base.

# F1: `finalize`'s steps become named methods in `StateReplay+Finalize.swift`

Area FS, task 1 of 2 (stage 5 task 6 of 7, after B1). Mechanism: `move_F1.py` is the whole task; its `tasks-FS.json`
entry carries no edits, only `"moveScript": "move_F1.py"`. The design is `design.md` 1.7, section 4 (the step table),
2/F1, 5.2-5.4, 7 (hazards 3, 10, 13, 14) and 9.6; this page does not re-decide anything they fix.

## Goal

Spec 4.2 `finalize`: "today's post-loop steps as named steps, with the fire-and-forget side effects started inside the
transaction grouped and labelled". `finalize()` becomes 24 calls, in today's order; each step is a method of
`ReplayContext` in the new `StateReplay+Finalize.swift`, holding its statements verbatim. The two steps that start an
account-manager transaction (already adjacent) get a label comment in place, and `finalize()`'s doc names every
fire-and-forget start of the replay.

## Today (061f30d1d8, `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`)

The tail of `replayFinalState`, `:1988-2589`, runs after the operation loop and before the result statement. C1 moves
it (without the two declarations `:2288-2289`, which become stored properties) verbatim, +4, into
`ReplayContext.finalize()`, under C1's one doc line
`` /// The steps after every operation: the tail of `replayFinalState`, statement for statement. `` (at 4). M1 and B1 do not
touch it. On the composed tree after B1, `finalize()` is `StateReplay.swift:592` (a 1,242-line file) and its body is 555
significant lines, at 8 spaces, in 24 runs of top-level statements separated by blank lines:

| # | Base | First line (stripped) | Step | What it reads and writes |
|---|---|---|---|---|
| 1 | 1988-2004 | `for messageId in holesFromPreviousStateMessageIds {` | `addHolesFromPreviousState` | `addHole` ×2 per hole, 2 logs |
| 2 | 2006-2026 | `var resetForumTopicResults: [LoadMessageHistoryThreadsResult] = []` | `applyForumTopicListResets` | thread index reads, holes, `setPeerThreadCombinedState`, `applyLoadMessageHistoryThreadsResults` |
| 3 | 2028-2030 | `for (threadKey, difference) in messageThreadStatsDifferences {` | `applyMessageThreadStatsDifferences` | `updateMessageThreadStats` |
| 4 | 2032-2034 | `if !peerActivityTimestamps.isEmpty {` | `applyPeerActivityTimestamps` | `updatePeerPresenceLastActivities` |
| 5 | 2036-2213 | `if !stickerPackOperations.isEmpty {` | `applyStickerPackOperations` | item collections, sticker sync operations |
| 6 | 2215-2224 | `if !recentlyUsedStickers.isEmpty {` | `addRecentlyUsedStickers` | ordered item list |
| 7 | 2226-2251 | `if !slowModeLastMessageTimeouts.isEmpty {` | `applySlowModeTimeouts` | peers, cached data |
| 8 | 2253-2266 | `if syncRecentGifs {` | `applyRecentGifs` | saved-GIFs sync or ordered item list |
| 9 | 2268-2270 | `for peerId in recentlyUsedGuestChatBots {` | `addRecentlyUsedGuestChatBots` | `_internal_addRecentlyUsedInlineBot` |
| 10 | 2272-2274 | `for groupId in invalidateGroupStats {` | `invalidatePeerGroupStats` | `setNeedsPeerGroupMessageStatsSynchronization` |
| 11 | 2276-2286 | `for chatPeerId in updatedSecretChatTypingActivities {` | `addSecretChatTypingActivities` | `getPeer` reads; `updatedTypingActivities` |
| 12 | 2290-2325 | `let keepArchivedUnmuted = fetchGlobalPrivacySettings(transaction: transaction).keepArchivedUnmuted` | `processAddedSecretMessages` | the privacy read first, then the decryption loop; `addedSecretMessageIds`, `addedSecretMessageAuthorIds` |
| 13 | 2327-2334 | `for (chatPeerId, authorId) in addedSecretMessageAuthorIds {` | `clearTypingOfSecretMessageAuthors` | `updatedTypingActivities` |
| 14 | 2336-2369 | `if !pollLangPacks.isEmpty {` | `applyLangPackDifferences` | a localization sync, or **`accountManager.transaction {…}.start()`** (`:2339`), whose failure path starts **`postbox.transaction {…}.start()`** (`:2360`) |
| 15 | 2371-2398 | `if !updatedThemes.isEmpty {` | `applyUpdatedThemes` | the cloud themes list, then **`accountManager.transaction {…}.start()`** (`:2390`) |
| 16 | 2400-2408 | `if !webBrowserSettingsUpdates.isEmpty {` | `applyWebBrowserSettingsUpdates` | a preferences entry |
| 17 | 2410-2422 | `if !updatedWallpapers.isEmpty {` | `applyUpdatedWallpapers` | cached user data |
| 18 | 2424 | `addedIncomingMessageIds.append(contentsOf: addedSecretMessageIds)` | `addSecretMessagesToIncomingIds` | two members |
| 19 | 2426-2430 | `for id in mappedWalletMessageIds {` | `reconcileWalletTransferMessages` | pending actions, `reconcileStoredWalletTransferMessage` |
| 20 | 2432-2437 | `for (uniqueId, messageIdValue) in finalState.state.updatedOutgoingUniqueMessageIds {` | `deletePossiblyDeliveredMessages` | `deleteMessagesInteractively` |
| 21 | 2439-2441 | `if syncChatListFilters {` | `requestChatListFiltersSyncIfNeeded` | `requestChatListFiltersSync` |
| 22 | 2443-2467 | `for update in storyUpdates {` | `synchronizeStoriesOfFeedPeers` | contacts, peers, story subscriptions; story sync operations |
| 23 | 2469-2471 | `if let updatedStarsReactionsDefaultPrivacy {` | `applyStarsReactionsDefaultPrivacy` | `_internal_setStarsReactionDefaultPrivacy` |
| 24 | 2473-2589 | `if !liveTypingDraftUpdates.isEmpty {` | `applyLiveTypingDraftUpdates` | pending timestamps, `combineTypingDrafts` |

Two locals stay at the top level of the body after C1: `resetForumTopicResults` (`:2006`, step 2) and
`keepArchivedUnmuted` (`:2290`, step 12); each is read in its own step only. The body's control transfers all bind
inside one step: `continue loop`/`break loop` and an inner `switch`'s `break` in step 5 (`:2073`, `:2118-2122`,
`:2200`), `break inner` in steps 7 and 12 (`:2243`, `:2322`), `break outer` inside step 14's escaping closure, and the
`default: break` of step 22's switch (`:2465`); every `return` is inside a closure. Besides steps 14 and 15, the replay
starts two more fire-and-forget works, both in content operations: `mediaBox.removeCachedResources(…).start()` in
`.DeleteMessagesWithGlobalIds` (`:862`) and `.UpdateMinAvailableMessage` (`:879`), now `applyDeleteMessagesWithGlobalIds`
and `applyUpdateMinAvailableMessage` in `StateReplay+Messages.swift` (M1).

## Design

### `finalize()` after F1 (exact text, design 1.7; replaces C1's doc line and the whole method)

```swift
    /// The steps after every operation, in the order they ran as the tail of `replayFinalState`; each is a method in
    /// `StateReplay+Finalize.swift`.
    ///
    /// Fire-and-forget: work the replay starts inside the transaction that runs after it, on another queue, and is
    /// never waited for. Here, `applyLangPackDifferences` and `applyUpdatedThemes` start an account-manager
    /// transaction each (the first may queue a Postbox transaction from there); among the content operations,
    /// `applyDeleteMessagesWithGlobalIds` and `applyUpdateMinAvailableMessage` start `MediaBox.removeCachedResources`.
    func finalize() {
        self.addHolesFromPreviousState()
        self.applyForumTopicListResets()
        self.applyMessageThreadStatsDifferences()
        self.applyPeerActivityTimestamps()
        self.applyStickerPackOperations()
        self.addRecentlyUsedStickers()
        self.applySlowModeTimeouts()
        self.applyRecentGifs()
        self.addRecentlyUsedGuestChatBots()
        self.invalidatePeerGroupStats()
        self.addSecretChatTypingActivities()
        self.processAddedSecretMessages()
        self.clearTypingOfSecretMessageAuthors()
        // Fire-and-forget: each may start an account-manager transaction that runs after this one.
        self.applyLangPackDifferences()
        self.applyUpdatedThemes()
        self.applyWebBrowserSettingsUpdates()
        self.applyUpdatedWallpapers()
        self.addSecretMessagesToIncomingIds()
        self.reconcileWalletTransferMessages()
        self.deletePossiblyDeliveredMessages()
        self.requestChatListFiltersSyncIfNeeded()
        self.synchronizeStoriesOfFeedPeers()
        self.applyStarsReactionsDefaultPrivacy()
        self.applyLiveTypingDraftUpdates()
    }
```

Nothing else in `StateReplay.swift` changes (the script checks the text before and after the method).

### `StateReplay+Finalize.swift` (new; design 1.7)

`StateReplay.swift`'s import block (six lines, verbatim), `''`, `` /// The steps of `ReplayContext.finalize`, after every
operation, in its order. ``, `extension ReplayContext {`, the 24 methods in section 4's order separated by one line of
four spaces (`'    '`, as the family files), `}`. A method is its `///` line(s), `    func <step>() {`, the step's lines
unchanged (at 8 in `finalize()`, at 8 here: no re-indentation; blank lines inside a step stay `''`), `    }`. The blank
lines between steps are dropped. The generated lines are exactly these (the step bodies go between each header and the
next doc):

```swift
import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit
import EncryptionProvider

/// The steps of `ReplayContext.finalize`, after every operation, in its order.
extension ReplayContext {
    /// Adds each previous-state hole, from its start to just below the batch's top message there (to the end when the
    /// batch added none), and in the pinned tag from 1.
    func addHolesFromPreviousState() {
    /// For each forum whose topic list was reset: re-opens every stored thread's history, then stores the reloaded
    /// topics, or clears the forum's thread state when the reload failed.
    func applyForumTopicListResets() {
    /// Applies each thread's reply-count change collected by the operations.
    func applyMessageThreadStatsDifferences() {
    /// Updates the last activity of the peers the replay saw active (authors of incoming messages, readers of outgoing
    /// ones).
    func applyPeerActivityTimestamps() {
    /// Applies the installed sticker pack operations in order, or queues a sync of each namespace it cannot apply them
    /// to.
    func applyStickerPackOperations() {
    /// Moves the stickers the account sent to the top of the recent stickers, oldest first.
    func addRecentlyUsedStickers() {
    /// Stores, for each slow-mode group the account sent to without admin rights, until when it may send again.
    func applySlowModeTimeouts() {
    /// Queues a saved-GIFs sync when one was asked for, or else moves the GIFs the account sent to the top of the
    /// recent GIFs.
    func applyRecentGifs() {
    /// Records the authors of incoming guest-chat messages to the account as recently used inline bots.
    func addRecentlyUsedGuestChatBots() {
    /// Marks the peer groups whose message stats changed for synchronization.
    func invalidatePeerGroupStats() {
    /// Turns each secret chat's typing notification into a typing activity of the chat's peer.
    func addSecretChatTypingActivities() {
    /// Reads the archive privacy setting, then decrypts each secret chat's queued messages until its keychain stops
    /// changing, unarchiving a chat that gets one unless archived chats stay muted.
    func processAddedSecretMessages() {
    /// Clears the typing activity of each author of a decrypted secret message.
    func clearTypingOfSecretMessageAuthors() {
    /// Fire-and-forget: queues a localization sync when a pack must be polled; otherwise applies the differences,
    /// oldest first, in an account-manager transaction.
    func applyLangPackDifferences() {
    /// Stores the updated cloud themes and, fire-and-forget in an account-manager transaction, the current theme when
    /// it is one of them.
    func applyUpdatedThemes() {
    /// Applies the in-app browser settings changes in order.
    func applyWebBrowserSettingsUpdates() {
    /// Stores each peer's updated wallpaper in its cached user data.
    func applyUpdatedWallpapers() {
    /// Adds the decrypted secret messages to the incoming messages the result reports.
    func addSecretMessagesToIncomingIds() {
    /// Reconciles each pending wallet transfer whose message id the final state resolved.
    func reconcileWalletTransferMessages() {
    /// Deletes for everyone the confirmed outgoing messages the caller asked to remove if possibly delivered.
    func deletePossiblyDeliveredMessages() {
    /// Requests a chat folder sync when an operation asked for one or could not apply a folder change.
    func requestChatListFiltersSyncIfNeeded() {
    /// Queues a stories sync for each peer with an added story that the feed shows: a contact or member, neither hidden
    /// nor filtered.
    func synchronizeStoriesOfFeedPeers() {
    /// Stores the paid-reaction default privacy when an operation changed it.
    func applyStarsReactionsDefaultPrivacy() {
    /// Applies the live typing drafts: a real message cancels its chat's draft, the latest update replaces it, a stop
    /// ends it.
    func applyLiveTypingDraftUpdates() {
```

(each method ends with `    }`, followed by `'    '` before the next doc, and the file by `}`.) **Doc wrapping**: design 4
says "`///` lines over 116 characters wrap into two `///` lines at a word boundary; the words are fixed". The script
reads the `///` line as written without its indentation (`/// <text>`), so a method's line, at indentation 4, wraps
exactly when it would pass 120 columns; the break is the last space that keeps the first line within 120 (greedy
fill). Ten docs wrap: steps 1, 2, 4, 5, 8, 12, 14, 15, 22, 24. **Step 5 is the one line this reading decides**: its
text is 115 characters, so `    /// ` + text is 123 columns; read as "the text over 116" it would stay one line, past
the 120-column limit. Every generated line is within 120 columns (checked by the script and by check 11).

### How every current line maps, and why behaviour is identical

1. **Same statements, same order, same thread.** Each step's lines are the method's body, character for character,
   at the same indentation; `finalize()` calls the methods in the steps' order, synchronously, each returning before
   the next starts. Only blank lines stood between two steps (the script checks that every non-blank body line belongs
   to exactly one step and that each step ends where the next begins), so the sequence of statements executed is the
   one today's tail runs. The one runtime difference is a stack frame per step, held while that step runs.
2. **Transaction call order.** Unchanged, read per step in the table above: step 11's `getPeer` reads, then step 12's
   `fetchGlobalPrivacySettings(transaction:)` read (still its first statement, design 7.3), then the decryption loop;
   the lang-pack start stays in step 14, after step 13's typing updates, and the theme start in step 15, after its
   `replaceOrderedItemListItems`, exactly where they were; `buildResult()` still runs after the last step.
3. **Fire-and-forget, grouped and labelled in place (design 9.6).** The two steps that start an account-manager
   transaction are adjacent today (`:2336-2398`); F1 puts the comment above them and lists them, with the two
   `removeCachedResources` starts of the content operations, in `finalize()`'s doc. No start moves, so none starts at
   a different point relative to the transaction's Postbox writes. Count of code lines with `.start()`,
   `.transaction {` or `removeCachedResources` over `StateReplay*.swift`: 8 before and after (check 6).
4. **Locals and scope.** The steps' top-level declarations are exactly `resetForumTopicResults` (step 2) and
   `keepArchivedUnmuted` (step 12), and no other step names either (script check; check 9). No step has a top-level
   `defer` (it would now run at its step's end) or `guard` (its binding would now end at its step's end): the script
   refuses either. The two locals now end at their step's end instead of `finalize()`'s: `keepArchivedUnmuted` is a
   `Bool`; `resetForumTopicResults` is an array of `LoadMessageHistoryThreadsResult` (`ForumChannels.swift:564`, plain
   data: ids, peers, `StoreMessage`s, Api values) whose elements are the payloads of
   `finalState.state.resetForumTopicLists`, which the context keeps; releasing the array earlier frees only its buffer.
5. **Closures and captures (design 5.4, ruling 1).** The text moves from a method of `ReplayContext` to a method of an
   extension of `ReplayContext` in the same module, so implicit `self` means the same object and every member resolves
   as before. Per step, the closures that read a member are exactly table D rows 4-10: `applyLangPackDifferences`
   rows 4 and 5, `applyUpdatedThemes` rows 6, 7 and 8, `applyWebBrowserSettingsUpdates` row 9,
   `applyLiveTypingDraftUpdates` row 10 (script check, computed with C1's classifier over the 61 stored properties,
   every method of the class and its extensions, and the 24 step names). The non-escaping ones (6, 9, 10; 8 is inside
   7) read members synchronously, inside the call, as before. The escaping ones (4, 5, 7) read only their capture
   constants (C1's capture lists) and their `transaction` parameter, so they capture no `self`; the compiler enforces
   this (an escaping closure using implicit `self` in a class is an error), and the module typecheck is clean.
6. **Exclusivity.** No step passes a member `inout` across the new call boundary, and none of the 24 methods takes a
   parameter; each step's accesses to stored properties are its own statements, as before.
7. **Control flow.** No `return` outside a closure (one would now leave only its step, not the rest of the tail), no
   `fallthrough`; every unlabelled `break`/`continue` has its loop or switch inside its step, and every labelled one
   names a label declared in its step (`loop`, `inner`, `outer`). The script applies C1's `transfers` check to each
   step on its own.
8. **Name resolution.** The 24 step names are new: none occurs as an identifier (bare or after a dot) in the code of
   `StateReplay.swift` or of any file extending `ReplayContext` (script check), and no function of TelegramCore has
   one (check 3), so no existing call resolves to a step and no step's call resolves differently. The bodies name the
   nested types unqualified (`PeerIdAndMessageNamespace` in step 1, `LiveTypingDraftUpdate.Update` in step 24), which
   resolve inside an extension as inside the class (as in M1's family files). No `private` or `fileprivate`
   declaration is left in `StateReplay.swift` after M1 and B1 for a step to lose access to.
9. **Iteration order.** Untouched: the loops over members (`messageThreadStatsDifferences`, `slowModeLastMessageTimeouts`,
   `recentlyUsedGuestChatBots`, `invalidateGroupStats`, `updatedSecretChatTypingActivities`, `peerIdsWithAddedSecretMessages`,
   `addedSecretMessageAuthorIds`, `updatedWallpapers`, `liveTypingDraftUpdates`, …) iterate the same containers, with
   the same writes before them.
10. **`-warnings-as-errors`.** The calls are to `Void` methods (no unused result); nothing is declared and not read;
    the typecheck with the build's flags is clean.
11. **Swift 6.4 miscompile shape.** No `[weak]`/`[unowned]` capture exists in the moved text (check 7); no closure is
    added.
12. **Visibility, platforms.** The extension and its methods are internal; no public declaration changes; no persisted
    encoding is involved; logs are byte-identical (12 `Logger.shared.log(` code lines before and after). The new file is
    under `Sources/` (Bazel's `Sources/**/*.swift` glob, SwiftPM's `Sources` path), with no UIKit and no availability
    annotation, as Telegram-Mac needs.

## Edits

From the worktree root:

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_F1.py . --dry-run   # writes nothing
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_F1.py .
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . F1 --check   # 0 replacements (moveScript only)
```

On the tree after B1 the script prints (the dry run the same, with `dry run: nothing written` as its last line):

```
verified: 24 steps
  moved: 555 significant lines; step locals: resetForumTopicResults (applyForumTopicListResets), keepArchivedUnmuted (processAddedSecretMessages); 7 closures reading members, in applyLangPackDifferences, applyUpdatedThemes, applyWebBrowserSettingsUpdates, applyLiveTypingDraftUpdates; docs wrapped: 10
OK: wrote submodules/TelegramCore/Sources/State/Sync/StateReplay.swift and submodules/TelegramCore/Sources/State/Sync/StateReplay+Finalize.swift
```

`git add submodules/TelegramCore/Sources/State/Sync/StateReplay+Finalize.swift` before committing. Before writing, the
script checks (its docstring lists them): `final class ReplayContext {` once; one `    func finalize() {` at depth 1
in it, directly under C1's doc line; the body's first statement is step 1's; each of the 24 first lines once at the
body's top level, in order; each step a run of complete statements (starts and ends at depth 2, never below,
parentheses and brackets balanced), every non-blank line indented by at least 8; no top-level `defer` or `guard`; the
top-level declarations exactly the two above, named by no other step; no `return` outside closures, no `fallthrough`,
no `break`/`continue` leaving a step; the per-step closure reads equal table D rows 4-10; the stored properties of the
class are 61; no step name occurs in `StateReplay.swift` or in any file extending `ReplayContext`; the import block is
the six expected lines; the new file does not exist. On the output: both files' braces balance; `finalize()` equals the
design's exact text; the new file is the import block and one extension; each step occurs once, contiguously, framed by
its doc, header and `    }`; each method declared once and called once; every generated `///` line within 120
columns; the multiset of non-blank stripped lines of the old method equals that of the new method and file once the
generated lines and C1's doc line are accounted for; the text around `finalize()` is unchanged. A second run is refused
(`StateReplay+Finalize.swift` exists, or `finalize()` already starts with `self.addHolesFromPreviousState()`).

## Tests

None added: a verbatim move. The harness is the equivalence check (design 6): steps 1 (channel resets; the holes are
not asserted), 3 (deletes of stored channel posts, thread id 1), 4 (incoming messages from users), 11-13 (the
`updateNewEncryptedMessage` tests: no secret chat is stored, so nothing is decrypted, and `UnusedEncryptionProvider`
would trap if anything were) and 22 (`StoryUpdateEventTests`) are reached. Steps 2, 5-10, 14-21, 23 and 24, including
both fire-and-forget steps, are harness-dark; the reviewers read them as moved text (check 4 shows every line moved
unchanged and in order).

## Expected count

TelegramCoreTests **545** (unchanged from B1), 0 failures.

## Equivalence checks

Run from the worktree root after the task, before committing (HEAD is the tree after B1; the new file is untracked,
hence `--untracked`). Each "before" was measured on the scratch composition `061f30d1d8` + V1 → B1 (with area M's
`move_M1.py`), where each grep was shown to detect what it claims. `$R` is
`submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`, `$F` is
`submodules/TelegramCore/Sources/State/Sync/StateReplay+Finalize.swift`, `$SR` is
`'submodules/TelegramCore/Sources/State/Sync/StateReplay*.swift'`, and `$STEPS` is the 24 step names joined by `|`
(`addHolesFromPreviousState|applyForumTopicListResets|…|applyLiveTypingDraftUpdates`, section 4's order).

1. **The calls.** `git grep -cP '^        self\.\w+\(\)$' HEAD -- $R` — before: none (exit 1);
   `git grep -cP '^        self\.\w+\(\)$' -- $R` — after: 24. `git grep -c '^        // Fire-and-forget: each may start an account-manager transaction' -- $R`
   — after: 1. `awk '/^    func finalize\(\) \{$/,/^    \}$/' $R | wc -l` — before (`git show HEAD:$R | awk …`): 602;
   after: 27.
2. **The methods.** `git grep --untracked -cP '^    func \w+\(\) \{$' -- "$F"` — after: 24 (before: the file does not
   exist).
3. **The names are new.** `git grep -cwP "($STEPS)" HEAD -- submodules/TelegramCore` — before: none (exit 1); after
   (`--untracked`): `StateReplay+Finalize.swift:24`, `StateReplay.swift:25` (24 calls and the doc line naming
   `applyLangPackDifferences` and `applyUpdatedThemes`). `git grep -nP "func ($STEPS)\b" HEAD -- submodules/TelegramCore`
   — before: none: no function of TelegramCore has a step's name.
4. **Moved lines identical, in order.**
   `diff <(git show HEAD:$R | awk '/^    func finalize\(\) \{$/ { f = 1; next } f && /^    \}$/ { exit } f' | grep '^        ') <(grep '^        ' "$F")`
   — no output, exit 0; the left side is 555 lines (every non-blank line of the old body; in the new file only step
   lines are indented by 8 or more).
5. **Calls in the order of the methods.**
   `diff <(grep -oE '^        self\.[A-Za-z]+\(\)$' $R | sed -E 's/^ +self\.//; s/\(\)$//') <(grep -oE '^    func [A-Za-z]+\(\) \{$' "$F" | sed -E 's/^    func //; s/\(\) \{$//')`
   — no output (24 names each, section 4's order).
6. **Hops and logs unchanged (code lines, comments excluded: the new doc names `removeCachedResources`).**
   `git grep -hP '^(?!\s*//).*(\.start\(\)|\.transaction \{|removeCachedResources)' HEAD -- $SR | wc -l` — 8 before;
   the same with `--untracked` and no `HEAD` — 8 after. `git grep -hP '^(?!\s*//).*Logger\.shared\.log\(' …` — 12
   before and after.
7. **No weak captures, nothing public.** `git grep --untracked -cP '\[(weak|unowned) |(?<![\w.])(public|open)\s' -- "$F"`
   — none (exit 1). The pattern detects: `git grep -cP '\[(weak|unowned) ' HEAD -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   gives 8 and `git grep -cP '(?<![\w.])(public|open)\s' HEAD -- …/AccountStateManager.swift` gives 74.
8. **Separators.** `git grep --untracked -cP '^\s+$' -- "$F"` and `git grep --untracked -c '^    $' -- "$F"` — both
   23 after: the only whitespace-only lines are the 23 separators (blank lines inside steps are `''`). Before, the
   pattern finds the family files' separators (`git grep -cP '^\s+$' HEAD -- $SR`, e.g. `StateReplay+Messages.swift:17`).
9. **The two step locals stay in their steps.**
   `git grep --untracked -nw -e resetForumTopicResults -e keepArchivedUnmuted -e 'func applyForumTopicListResets' -e 'func applyMessageThreadStatsDifferences' -e 'func processAddedSecretMessages' -e 'func clearTypingOfSecretMessageAuthors' -- "$F"`
   — the four `resetForumTopicResults` lines fall between the `applyForumTopicListResets` and
   `applyMessageThreadStatsDifferences` headers (lines 34-59 on the scratch tree), the two `keepArchivedUnmuted` lines
   between the `processAddedSecretMessages` and `clearTypingOfSecretMessageAuthors` headers (350-390). Before:
   `git grep -nw -e resetForumTopicResults -e keepArchivedUnmuted HEAD -- $R` — the same 6 lines, in `finalize()`.
10. `git grep --untracked -cP '^(internal )?import ' -- "$F"` — 6, the block of `StateReplay.swift`.
11. `git grep --untracked -h '^    ///' -- "$F" | awk 'length > 120' | wc -l` — 0 (34 doc lines).
12. `git diff --color-moved=dimmed-zebra --color-moved-ws=allow-indentation-change HEAD -- $R` together with the new
    file: the steps show as moved; the new lines are `finalize()`'s doc, the 24 calls and the comment, and the
    generated heads above.

## Design deviations

None. One reading of an ambiguous rule, recorded so the checker can override it: design 4's "`///` lines over 116
characters" is read as the `///` line without its indentation, i.e. a method's doc wraps exactly when it would pass 120
columns (greedy fill at a word boundary). It decides one line only: step 5's doc (115 characters of text) wraps; the
other nine wrapped docs wrap under either reading. Two checks go beyond the design's list and are named as additions:
the step-name check covers identifiers after a dot as well as bare ones, over the whole of `StateReplay.swift` and of
every file extending `ReplayContext`; and the script refuses a top-level `defer` or `guard` in a step and requires the
top-level declarations to be exactly the two the design names.

## Commit message

```
TelegramCore: the replay's steps after the operations become named methods

ReplayContext.finalize() is now 24 calls, one per step of the tail that ran after the operation
loop, in the same order; each step is a method in StateReplay+Finalize.swift holding its statements
verbatim (holes from the previous state, forum topic list resets, thread stats, peer activity,
sticker packs, recent stickers and GIFs, slow mode, inline bots, group stats, secret chats, language
packs, themes, browser settings, wallpapers, wallet transfers, possibly-delivered deletions, chat
folder sync, story sync, paid-reaction privacy, live typing drafts). The two locals left in the tail
stay in the one step that reads each.

The fire-and-forget work is grouped and labelled in place: the language-pack and theme steps, which
start an account-manager transaction each, were already adjacent and get a comment, and finalize()'s
doc lists them with the two removeCachedResources starts of the content operations. Nothing moves
relative to the transaction's writes, and no dispatch is added or removed.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Verified (drafting, 2026-10-16)

On a scratch `git archive 061f30d1d8` copy (no Bazel build or test run), composed by
`scratchpad/s5/fs/compose.sh`: V1 → P1 → C1 (area C's `compose.sh`) → `move_M1.py` and M1's JSON (area M's, as
published) → B1 (`tasks-VB.json`) → `move_F1.py` → S1:
- `--dry-run` and the real run print the lines above; a second run refuses; the script also ran, with the same
  output, directly on the tree after C1 (M1 and B1 do not touch `finalize()`); on the tree after P1 (no C1) it refuses
  with `` FAIL: expected one top-level `final class ReplayContext {` … (found 0; run C1 first) `` and writes nothing;
- the composition used area M's `move_M1.py` and `tasks-M.json` as published at 20:35-20:36; if either changes,
  `scratchpad/s5/fs/compose.sh` reruns the whole chain and the parses in one command;
- `xcrun swiftc -parse` passes on every `StateReplay*.swift` file;
- the module typecheck (`check/tc/typecheck.py`, the build's flags with `-warnings-as-errors`) on the tree after F1:
  767 files, exit 0, no diagnostic; `--sil`: exit 0;
- mutation checks of the script (scratch `fs/tools/negatives_F1.py`, 15 cases): C1's doc line changed, a step's first
  line changed, a `return` in a step, a step local read by another step, a label of another step, an extra closure
  reading a member, a top-level `defer`, an extra top-level local, a statement before step 1, a step name declared in
  a family file, a step name used after a dot, two steps swapped, a step's first line twice, the new file present, a
  stored property removed: each stops it with a FAIL and nothing written;
- the checks above, measured before and after; the static test count stays 545.

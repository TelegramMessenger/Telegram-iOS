# Task I2: every case of `UpdateInterpreter.apply(_:)` becomes a method in a family file

## Goal

The second half of spec section 2's `UpdateInterpreter`: "`apply(_:)` dispatches to per-family methods in
extensions (messages, read states, peers and settings, calls, stories, payments, …). Case bodies move verbatim;
case order is preserved." After this task `apply(_:)` is a 230-line dispatcher (each original label, in its place,
calling one method) and the 114 bodies live in eleven `UpdateInterpreter+<Family>.swift` files. Done by
`move_I2.py`, a deterministic, self-checking script; the JSON entry `I2` carries no glue.

## Today

After I1 (verified on the tree after S, O, R and I1): `Sync/UpdateInterpreter.swift` (1,313 lines) holds
`struct UpdateInterpreter` (`:163`), its nested `enum TypingDraftText`, `init` (`:176`) and
`mutating func apply(_ update: Api.Update)` (`:198`), whose only statement is the update switch: 114 case labels and
`default: break`, bodies 1,100 lines. The same switch is `UpdateInterpreter.swift:185-1298` at HEAD.

## Design

**One method per case, grouped by family; one dispatch level.** Each case keeps its label in `apply`'s switch, in
its place, and its body becomes one call:

```swift
    /// Interprets one update: each case calls its method, in `UpdateInterpreter+<Family>.swift`. The cases
    /// keep the order of the switch they come from (the update loop of `finalStateWithUpdatesAndServerTime`);
    /// `default` ignores the updates not handled here.
    mutating func apply(_ update: Api.Update) {
        switch update {
            case let .updateChannelTooLong(updateChannelTooLongData):
                self.applyChannelTooLong(updateChannelTooLongData)
            case let .updatePinnedForumTopics(updatePinnedForumTopicsData):
                self.applyPinnedForumTopics(updatePinnedForumTopicsData)
            ...
            case .updateStickerSets:
                self.applyStickerSets()
            ...
            case .updateSentWalletTransaction, .updateWalletGaslessInfo:
                self.applyWalletTransferUpdate(update)
            ...
            default:
                break
        }
    }
```

and the body moves, verbatim, into the method of that name:

```swift
// UpdateInterpreter+Channels.swift
import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit
import EncryptionProvider

/// Channel updates that carry a pts, checked against the channel's state, and the ones that ask
/// for their channel to be polled. What they ask for collects in `channelRecovery`.
extension UpdateInterpreter {
    mutating func applyChannelTooLong(_ updateChannelTooLongData: Api.Update.Cons_updateChannelTooLong) {
        let (channelId, channelPts) = (updateChannelTooLongData.channelId, updateChannelTooLongData.pts)
        ...   <the case body, re-indented from 16 to 8 spaces>
    }
    
    mutating func applyPinnedForumTopics(_ updatePinnedForumTopicsData: Api.Update.Cons_updatePinnedForumTopics) {
        ...
```

Rules the script applies (no judgement per case):
- **Name**: `apply` + the case name without `update` (`updateNewMessage` → `applyNewMessage`); the one label with two
  constructors is named in a table (`updateSentWalletTransaction, updateWalletGaslessInfo` → `applyWalletTransferUpdate`).
- **Parameter**: named exactly like the case's binding, typed `Api.Update.Cons_<case>`: the payload type of
  `case <case>(Cons_<case>)`, which is how SwiftTL generates every constructor with fields
  (`build-system/SwiftTL/Sources/SwiftTL/CodeGeneration.swift:709`; `Wallet.swift:219` already names
  `Api.Update.Cons_updateWalletGaslessInfo`). A label without a binding gets no parameter. A body that reads the
  switch subject `update` (only the wallet-transfer case) gets `_ update: Api.Update`. So no body line changes.
- **Indentation**: each body is re-indented uniformly (its smallest indentation becomes 8); relative indentation is
  kept, including the odd lines (`.updatePinnedForumTopics`' label at 8 spaces is normalised to 12 in the dispatcher).
- **Order**: the dispatcher keeps every label in the original order; within a family file the methods keep the
  switch's relative order. `enum TypingDraftText` moves verbatim to the top of the Typing extension (an extension may
  declare a nested type; `.updateUserTyping` reads it unqualified, as before).
- **Comments** directly above a label (none today) would stay above it in the dispatcher.

**The one changed line.** `.updateDialogPinned` has G4's `break` inside an `if let … else { … }`; it leaves the switch,
so the loop goes on with the next update. Inside a method an unlabelled `break` outside a loop or switch does not
compile ("unlabeled 'break' is only allowed inside a loop or switch", a Sema error `swiftc -parse` does not report;
reproduced in a scratch type-check). It becomes `return`: it leaves `applyDialogPinned`, after which `apply`'s case
ends and `apply` returns, exactly where the `break` landed. Its comment changes with it:

```swift
            // G4: a folder (`dialogPeerFolder`) has no peer id and is never a pinned item here
            // (a getPinnedDialogs result skips `dialogFolder` too), so the update is skipped.
-            // This `break` leaves the switch, not the loop over the updates.
-            break
+            // This `return` leaves only this update's method; the loop over the updates goes on.
+            return
```

The script finds every `break`/`continue`/`fallthrough` whose target would be outside its body (a brace-stack walk
that tells loops, switches, closures and plain blocks apart) and stops unless it is exactly this listed one. Today
the switch has six `break`s: three bind to nested switches (`.updateDialogUnreadMark` twice,
`.updateGroupCallParticipants`), one to a nested `for` (`.updateServiceNotification`), `default`'s stays in the
dispatcher, and G4's.

**Families** (the spec's "messages, read states, peers and settings, calls, stories, payments, …"; every case in
exactly one, checked):

| File | Methods | Cases |
| --- | --- | --- |
| `+Channels` | 7 | the pts-carrying channel updates and the ones that request a poll: `ChannelTooLong`, `PinnedForumTopics`, `DeleteChannelMessages`, `EditChannelMessage`, `ChannelWebPage`, `NewChannelMessage`, `PinnedChannelMessages` |
| `+Messages` | 22 | common-box, ephemeral, secret (`NewEncryptedMessage`), scheduled, quick-reply messages; service notifications; web pages, transcriptions, views, drafts, polls, message ids, reactions, extended media; `ChannelAvailableMessages` |
| `+ReadStates` | 13 | inbox/outbox (channel, history, discussion, monoforum), unread mark, `EncryptedMessagesRead`, read contents, `ReadFeed` |
| `+Peers` | 18 | `Channel`, `Chat`, basic-group participants (5), banned rights, blocked, user status/name/phone/emoji status, peer settings, `Encryption`, history TTL, join requests, wallpaper |
| `+Bots` | 5 | bot commands, menu button, attach-menu bots, web-view result, join-chat web-view decision |
| `+Typing` | 4 | user, chat, channel and secret-chat typing, plus `TypingDraftText` |
| `+ChatList` | 9 | pinned dialogs (4), pinned forum topic, folder peers, dialog filters (3) |
| `+Calls` | 7 | phone calls and group calls |
| `+Stories` | 4 | story, read stories, stealth mode, sent reaction |
| `+Payments` | 11 | stars balance, wallet (4 labels), revenue status, paid-reaction privacy, monoforum paid exception, gift auctions (2), emoji game |
| `+Settings` | 14 | notify settings, stickers (4), saved GIFs, lang pack (2), theme, config, new authorization, bot connection, web browser (2) |

Resulting sizes: `UpdateInterpreter.swift` 1,313 → 432 lines; the families 25 (Stories) to 315 (Messages) lines.

**Why behaviour is identical.**
- *Same code, same order.* Every body runs unchanged (G4's `return` is the `break`'s exact target, above). The
  dispatcher matches the same patterns in the same order (they are distinct constructors anyway), and each case
  makes one synchronous call. No signal, queue, closure or allocation is added; `apply` is still called once per
  update by the same loop.
- *Same names.* Inside an extension method, `updatedState`, `channelRecovery`, `state`, `accountPeerId`, `updatesDate`,
  `serverTime`, `currentTime` are I1's members through implicit `self`, as they were inside `apply`; each binding is
  the method's parameter of the same name and type. A member shadows a global of the same base name only inside the
  type: the script stops if any body reads a generated method name or `apply`. (`applyTheme` shares its base name
  with the public `applyTheme(accountManager:account:theme:autoNight:)` in `Themes.swift:479`; no body calls it, and
  outside the struct nothing resolves differently.)
- *Escaping captures.* Each method is `mutating`; `updatePeer`/`updateCachedPeerData` take `@escaping` closures, and
  an escaping closure that captured `self` would be a SIL error invisible to `swiftc -parse`. The script checks that no
  closure in any body reads a stored property (35 closures in the bodies; they read only locals and parameters,
  which they copy as before).
- *Exclusivity.* A body's `updatedState.f(… updatedState.x …)` evaluates its arguments before the mutating access,
  for a stored property of `inout self` exactly as for the local `var` it was before I1.
- *Visibility.* The methods are internal (called from another file); they and the struct are not public, so
  `AccountStateManager`'s public API is untouched. Each family file carries `UpdateInterpreter.swift`'s import block,
  including `internal import TelegramApi`, which the `Api.Update.Cons_*` parameter types need.
- *`-warnings-as-errors`.* An unused method parameter is not a warning; every binding was already used by its body.

## Edits

1. Run the move (after I1; it refuses to run twice):
   ```sh
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_I2.py . --dry-run
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_I2.py .
   ```
   It prints `verified: 114 cases + default, 11 families, …, rewrites [G4's two lines]`, one line per family file and
   the new size of `UpdateInterpreter.swift`, then writes the eleven files and `UpdateInterpreter.swift`.

   What it checks before writing anything: the structure (one `struct UpdateInterpreter`, one `apply`, the switch as
   its only statement, labels at brace depth 3); `apply`'s doc comment is the one I1 wrote (it is replaced by the
   one above); the family partition is exact (every case in one family, no family name without a case); method
   names are unique; per body: braces balance, no read of a generated method name or `apply`, no closure reading a
   stored property, no `break`/`continue`/`fallthrough` leaving the body except G4's; G4's two rewrites apply exactly
   once; then on the output: the dispatcher's labels equal the switch's, in order, each once; the multiset of
   non-blank lines (compared stripped) over `UpdateInterpreter.swift` plus the eleven files equals the old one once
   generated lines (imports, extension and method scaffolding, the dispatch calls, `apply`'s doc) and the two
   rewrites are accounted for; each body occurs contiguously, framed by its method, exactly once in its family file;
   each method is declared once and called once; `TypingDraftText` moved exactly once; every file's braces balance;
   no family file exists yet.
   I2 requires `apply(_:)`'s doc comment exactly as I1 wrote it (`APPLY_DOC_OLD` in `move_I2.py`); if it was edited
   between the two commits, the script stops ("the doc comment above apply(_:) is not the one move_I1.py wrote"):
   update `APPLY_DOC_OLD` to match, nothing else.
2. JSON glue: none (`tasks-I.json` entry `I2` is empty).
3. Review it as a move:
   ```sh
   git add -N submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter+*.swift
   git diff --stat
   git diff --color-moved=dimmed-zebra --color-moved-ws=allow-indentation-change -- submodules/TelegramCore/Sources/State/Sync/
   ```
   Every body shows as moved; the new lines are the labels' call lines, the method headers and braces, the file
   headers, `apply`'s doc and G4's two lines.

## Tests

None added; the script proves the partition and the harness proves the behaviour. Every harness test that delivers
an update batch goes through the dispatcher; `ChannelPollSiteTests` reaches all seven channel-recovery sites (now in
`+Channels`), `PinnedForumTopicsPeerTests` the pinned-topics case, `PushCharacterizationTests`/`PushOrderingPinTests`/
`SeqContainerEdgeTests` typing and presence, `StoryUpdateEventTests` stories, `ChannelSyncCharacterizationTests` the
channel cases on both the push and the difference path.

```sh
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0. The count after I1 (506 if no other round lands), 0 failures.

## Equivalence checks

1. `git diff --color-moved` with `allow-indentation-change`: no body line shows as changed except G4's comment and
   `break` → `return`.
2. The dispatcher's labels are the old labels, same text and order (the script checks; eyeball the first and last
   few and the two-constructor wallet label).
3. Each method's parameter name equals its label's binding and its type is `Api.Update.Cons_<that case>`; the wallet
   method takes `_ update: Api.Update` and is called with `update`.
4. G4: the `return` sits where the `break` was, inside the `else` of `if let peerId = peer.peerId`.
5. `TypingDraftText` is declared once, in `UpdateInterpreter+Typing.swift`, verbatim.
6. Each family file starts with `UpdateInterpreter.swift`'s import block (with `internal import TelegramApi`).
7. No method or type is `public`; `UpdateInterpreter.swift` still holds `sortedUpdates`, `finalStateWithUpdates`,
   `finalStateWithUpdatesAndServerTime` and the struct with `init` and `apply`.
8. Autoclosures (invisible to the script's brace-based closure check) are non-escaping: `Logger.log`'s message is
   `@autoclosure () -> String` (`Utils/Log.swift:284`), as is every `@autoclosure` in TelegramCore and Postbox, so the
   log lines reading `updatedState` inside the `mutating` methods are legal.

## Commit message

```
TelegramCore: one method per update case, in UpdateInterpreter+<Family>.swift

UpdateInterpreter.apply(_:) keeps every case label of the update
switch, in its order, and each case now calls one method holding its
body, unchanged, in a file per family: channels, messages, read
states, peers, bots, typing, chat list, calls, stories, payments and
settings. A method's parameter carries the case binding's name and
payload type, so no body line changes, except one: the G4 break in
updateDialogPinned, which left the switch, becomes the return that
leaves the method. Done by move_I2.py, which checks the moved lines,
the labels, the partition and that no closure captures the struct.

No behaviour change: the same code runs in the same order; the
dispatch is one synchronous call per update.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

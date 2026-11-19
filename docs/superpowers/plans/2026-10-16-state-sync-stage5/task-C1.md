# C1: `ReplayContext` holds `replayFinalState`'s locals; the loop, the tail and the result become its methods

Area C, task 2 of 2 (stage 5 task 3 of 7, after P1). Mechanism: `move_C1.py` is the whole task; its `tasks-C.json`
entry carries no edits, only `"moveScript": "move_C1.py"`. The design is `design.md` sections 0 (rulings 1, 3, 4),
1.1, 1.4, 1.8, 2/C1 (tables A-D), 5.2-5.4 and 7; this page does not re-decide anything they fix. The suggested F2
(`buildResult`) is folded in here (design 9.1).

## Goal

Spec 4.1: `ReplayContext` holds the transaction, the account id and every accumulator that is a local today, each
with a one-line note of its reader (persisted, event, or consulted by a later case). Spec 4.2's phase skeleton:
`replayFinalState` becomes verify → `ReplayPrepass.prepare` → `applyContentOperations()` → `finalize()` →
`buildResult()`, the last three methods of the context, each holding today's text verbatim.

## Today (061f30d1d8, `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`)

`replayFinalState` (`:325-2634`) is the file's last declaration. After V1 and P1 (lines 260-2443 there) its body is:

- the verify block (V1) and, after one `''`, P1's `let prepass = ReplayPrepass.prepare(…)` and seven bindings
  (`var peerActivityTimestamps = prepass.peerActivityTimestamps`, …);
- the DECLARATION region (base `:345-574` minus what P1 moved): 43 single-line `var` accumulators (base `:345`,
  `:347-366`, `:368-383`, `:450`, `:525`, `:544`, `:551`, `:557`, `:574`), `enum LiveTypingDraftUpdate` (`:424-448`),
  `struct PeerIdAndMessageNamespace: Hashable` (`:546-549`), `final class MessageThreadStatsRecord` (`:553-556`) and
  the local `func addMessageThreadStatsDifference(threadKey:…)` (`:558-572`), which writes
  `messageThreadStatsDifferences`;
- the content loop `:578-1986`: `for operation in optimizedOperations(finalState.state.operations) {`, the
  `walletTonConnectEventBatch.append(…)` line, `switch operation {` with 86 labels and no `default`;
- the tail `:1988-2589`, the steps after the loop. Two more accumulators are declared in it at depth 1,
  `var addedSecretMessageIds: [MessageId] = []` and `var addedSecretMessageAuthorIds: [PeerId: PeerId] = [:]`
  (`:2288-2289`), and two locals each read by one step only, `resetForumTopicResults` (`:2006`) and
  `keepArchivedUnmuted` (`:2290`);
- the result `:2591-2633`, `return AccountReplayedFinalState(` … `)`.

Closures in that text read the function's locals and parameters. Two of them escape the replay: the account-manager
transactions at `:2339` (language packs) and `:2390` (themes), each started with `.start()` and run later on the
account manager's queue; and one is an escaping parameter called synchronously, `.DeleteMessages`' thread-stats
callback (`:866-868`, `_internal_deleteMessages`' `manualAddMessageThreadStatsDifference:`, an optional and so
escaping closure, which `TelegramEngine/Messages/DeleteMessages.swift:42-67` calls in place and drops).

## Design

### The entry point after C1 (exact, design 1.1)

```swift
) -> AccountReplayedFinalState? {
    if policy.verifiesTransaction, ReplayRejection.verify(transaction, finalState: finalState.state) != nil {
        Logger.shared.log("State", "failed to verify final state")
        return nil
    }

    let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)
    let context = ReplayContext(accountManager: accountManager, postbox: postbox, accountPeerId: accountPeerId, mediaBox: mediaBox, encryptionProvider: encryptionProvider, transaction: transaction, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, policy: policy, prepass: prepass)
    context.applyContentOperations()
    context.finalize()
    return context.buildResult()
}
```

The signature does not change (ruling 8); `auxiliaryMethods` stays unread and the context does not store it. The
verify statement is located structurally (design 5.3) and copied, and so is the `let prepass` line.

### The class (exact generated text, design 1.4)

After the function's closing brace, `''`, then the text below. The 45 accumulator declarations and the three local
types are the function's own lines, verbatim; the rest is generated from design 1.4 and tables A-C (`move_C1.py`
carries them as data and checks the generated init line and context call against the design's exact text):

```swift
/// One replay of a final state, inside one Postbox transaction (`replayFinalState`). It holds the replay's inputs,
/// what the prepass found (`ReplayPrepass`) and every accumulator the operations fill: `finalize` persists some of
/// them and `buildResult` hands the rest on as events. Its stored properties were the locals of `replayFinalState`;
/// each says who reads it.
///
/// A class, not a struct: an operation's closure that escapes (`_internal_deleteMessages`' thread-stats callback, an
/// optional and therefore escaping parameter) updates an accumulator, which a `mutating` struct method cannot allow.
/// The two closures that outlive the transaction (`finalize`'s account-manager transactions) capture copies of the
/// values they read, never the context, so nothing keeps it, or its transaction, after `replayFinalState` returns.
/// Used once, synchronously, inside the transaction.
final class ReplayContext {
    // MARK: - Inputs
    /// Input. `finalize` starts its language-pack and theme transactions on it.
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    /// Input. The language-pack fallback transaction and the possibly-delivered deletions use it.
    let postbox: Postbox
    /// Input. The account's own peer, which several operations and steps treat apart.
    let accountPeerId: PeerId
    /// Input. Deletions remove cached resources from it; secret chats store media in it.
    let mediaBox: MediaBox
    /// Input. Secret chats only: updating one and decrypting its added messages.
    let encryptionProvider: EncryptionProvider
    /// Input. The one Postbox transaction every read and write of the replay goes through.
    let transaction: Transaction
    /// Input. The replayed final state: operations, side tables read by cases and steps, and the result's state.
    let finalState: AccountFinalState
    /// Input. Read by `finalize`: confirmed outgoing messages to delete if possibly delivered.
    let removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId]
    /// Input. `.UpdateState` keeps the stored date when it says so (`keepsStoredDate`).
    let policy: ReplayPolicy

    // MARK: - From the prepass
    /// Prepass, then `.ReadOutbox`. Persisted by `finalize` as the peers' last activity.
    var peerActivityTimestamps: [PeerId: Int32]
    /// Prepass. Persisted by `finalize`: where each previous-state hole starts.
    let holesFromPreviousStateMessageIds: [MessageId]
    /// Prepass. Consulted by `.AddMessages`: a thread's unread count moves only above a known read maximum.
    let readInboxCloudMessageIds: [PeerId: Int32]
    /// Prepass. Event: the added incoming messages that invite to a conference call.
    let addedConferenceInvitationMessagesIds: [MessageId]
    /// Prepass. Event: sent scheduled messages that were not stored before the replay.
    let wasScheduledMessageIds: [MessageId]
    /// Prepass, then `finalize` (decrypted secret messages). Event: incoming messages new to Postbox.
    var addedIncomingMessageIds: [MessageId]
    /// Prepass. Persisted by `finalize`: the pending wallet transfers to reconcile.
    let mappedWalletMessageIds: [MessageId]

    // MARK: - Accumulators
    /// Persisted by `finalize`: the secret chats whose queued encrypted messages it decrypts.
    var peerIdsWithAddedSecretMessages = Set<PeerId>()
    /// Event: typing activity. `finalize` adds the secret chats' typing and clears their authors'.
    var updatedTypingActivities: [PeerActivitySpace: [PeerId: PeerInputActivity?]] = [:]
    /// Event: each thread's highest incoming read id.
    var updatedIncomingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id] = [:]
    /// Event: each thread's highest outgoing read id.
    var updatedOutgoingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id] = [:]
    /// Turned into typing activities by `finalize`, which reads each secret chat's peer.
    var updatedSecretChatTypingActivities = Set<PeerId>()
    /// Event: web pages updated, or resolved to empty (a nil value).
    var updatedWebpages: [MediaId: TelegramMediaWebpage?] = [:]
    /// Event.
    var updatedCalls: [Api.PhoneCall] = []
    /// Event.
    var addedCallSignalingData: [(Int64, Data)] = []
    /// Event.
    var updatedGroupCallParticipants: [(Int64, GroupCallParticipantsContext.Update)] = []
    /// Event.
    var groupCallMessageUpdates: [GroupCallMessageUpdate] = []
    /// Event. Also read by `finalize`: an added story may queue its peer's stories for sync.
    var storyUpdates: [InternalStoryUpdate] = []
    /// Persisted by `finalize`, in order, or as a sync of the namespaces it cannot apply.
    var stickerPackOperations: [AccountStateUpdateStickerPacksOperation] = []
    /// Persisted by `finalize`: the recent stickers; each keeps its latest message.
    var recentlyUsedStickers: [MediaId: (MessageIndex, TelegramMediaFile)] = [:]
    /// Persisted by `finalize`: until when each slow-mode group allows the next message.
    var slowModeLastMessageTimeouts:[PeerId : Int32] = [:]
    /// Persisted by `finalize`: the recent GIFs, unless `syncRecentGifs`.
    var recentlyUsedGifs: [MediaId: (MessageIndex, TelegramMediaFile)] = [:]
    /// Persisted by `finalize`: a saved-GIFs sync instead of adding to the recent GIFs.
    var syncRecentGifs = false
    /// Applied by `finalize` in an account-manager transaction (fire-and-forget), unless a pack is polled.
    var langPackDifferences: [String: [Api.LangPackDifference]] = [:]
    /// Read by `finalize`: any entry queues a localization sync instead of applying the differences.
    var pollLangPacks = Set<String>()
    /// Persisted by `finalize`, and the current theme in an account-manager transaction (fire-and-forget).
    var updatedThemes: [Int64: TelegramTheme] = [:]
    /// Persisted by `finalize`: each peer's wallpaper in its cached data.
    var updatedWallpapers: [PeerId: TelegramWallpaper?] = [:]
    /// Event: the account's own presence delays notifications until then.
    var delayNotificatonsUntil: Int32?
    /// Consulted by later chat-folder operations, which stop applying; `finalize` then requests a sync.
    var syncChatListFilters = false
    /// Event, also recorded by `FinalStateReplayer.applyReplay` in `messagesRemovedContext`.
    var deletedMessageIds: [DeletedMessageId] = []
    /// Event.
    var updateConfig = false
    /// Event.
    var updatedStarsBalance: [PeerId: StarsAmount] = [:]
    /// Event.
    var updatedTonBalance: [PeerId: StarsAmount] = [:]
    /// Event, mapped to `WalletTransferUpdate`s by `buildResult`.
    var walletTransferApiUpdates: [Api.Update] = []
    /// Event: what `walletTonConnectEvents(operation:)` finds in every operation.
    var walletTonConnectEventBatch: [WalletTonConnectEvent] = []
    /// Event.
    var updatedWalletState: Api.WalletState?
    /// Event.
    var updatedStarsRevenueStatus: [PeerId: StarsRevenueStats.Balances] = [:]
    /// Persisted by `finalize`.
    var updatedStarsReactionsDefaultPrivacy: TelegramPaidReactionPrivacy?
    /// Event.
    var reportMessageDelivery = Set<MessageId>()
    /// Event.
    var updatedStarGiftAuctionState: [Int64: GiftAuctionContext.State.AuctionState] = [:]
    /// Event.
    var updatedStarGiftAuctionMyState: [Int64: GiftAuctionContext.State.MyState] = [:]
    /// Event.
    var updatedEmojiGameInfo: EmojiGameInfo?
    /// Persisted by `finalize` as recently used inline bots.
    var recentlyUsedGuestChatBots = Set<PeerId>()
    /// Persisted by `finalize`, applied in order to the web browser settings.
    var webBrowserSettingsUpdates: [(AccountWebBrowserSettings) -> AccountWebBrowserSettings] = []
    /// Consulted by later `.AddMessages` (a message cancels its draft); persisted by `finalize`.
    var liveTypingDraftUpdates: [PeerAndThreadId: [LiveTypingDraftUpdate]] = [:]
    /// Event: new reactions to the account's messages in private chats.
    var addedReactionEvents: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)] = []
    /// Persisted by `finalize`: the peer groups whose message stats are synchronized again.
    var invalidateGroupStats = Set<PeerGroupId>()
    /// Read by `finalize`: each previous-state hole ends below the batch's top message there.
    var topUpperHistoryBlockMessages: [PeerIdAndMessageNamespace: MessageId.Id] = [:]
    /// Persisted by `finalize`: each thread's reply-count change (`addMessageThreadStatsDifference`).
    var messageThreadStatsDifferences: [MessageThreadKey: MessageThreadStatsRecord] = [:]
    /// Event.
    var isPremiumUpdated = false
    /// Filled by `finalize`'s decryption; added to `addedIncomingMessageIds`.
    var addedSecretMessageIds: [MessageId] = []
    /// Filled by `finalize`'s decryption; each author's typing is cleared.
    var addedSecretMessageAuthorIds: [PeerId: PeerId] = [:]

    // MARK: - Local types
    enum LiveTypingDraftUpdate {
        struct Update {
            var id: Int64
            var threadId: Int64?
            var authorId: PeerId
            var timestamp: Int32
            var canStop: Bool
            var keepOnStop: Bool
            var content: PeerLiveTypingDraftUpdateContent

            init(id: Int64, threadId: Int64?, authorId: PeerId, timestamp: Int32, canStop: Bool, keepOnStop: Bool, content: PeerLiveTypingDraftUpdateContent) {
                self.id = id
                self.threadId = threadId
                self.authorId = authorId
                self.timestamp = timestamp
                self.canStop = canStop
                self.keepOnStop = keepOnStop
                self.content = content
            }
        }

        case update(Update)
        case stop(randomId: Int64, timestamp: Int32)
        case cancel(updatedTimestamp: Int32)
    }

    struct PeerIdAndMessageNamespace: Hashable {
        let peerId: PeerId
        let namespace: MessageId.Namespace
    }

    final class MessageThreadStatsRecord {
        var removedCount: Int = 0
        var peers: [ReplyThreadUserMessage] = []
    }

    /// Takes the replay's inputs and the prepass's results; every accumulator starts empty.
    init(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox, accountPeerId: PeerId, mediaBox: MediaBox, encryptionProvider: EncryptionProvider, transaction: Transaction, finalState: AccountFinalState, removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId], policy: ReplayPolicy, prepass: ReplayPrepass) {
        self.accountManager = accountManager
        self.postbox = postbox
        self.accountPeerId = accountPeerId
        self.mediaBox = mediaBox
        self.encryptionProvider = encryptionProvider
        self.transaction = transaction
        self.finalState = finalState
        self.removePossiblyDeliveredMessagesUniqueIds = removePossiblyDeliveredMessagesUniqueIds
        self.policy = policy
        self.peerActivityTimestamps = prepass.peerActivityTimestamps
        self.holesFromPreviousStateMessageIds = prepass.holesFromPreviousStateMessageIds
        self.readInboxCloudMessageIds = prepass.readInboxCloudMessageIds
        self.addedConferenceInvitationMessagesIds = prepass.addedConferenceInvitationMessagesIds
        self.wasScheduledMessageIds = prepass.wasScheduledMessageIds
        self.addedIncomingMessageIds = prepass.addedIncomingMessageIds
        self.mappedWalletMessageIds = prepass.mappedWalletMessageIds
    }
```

then `''`, the local func verbatim (base `:558-572`, at 4, now a method), and the three methods, each separated by one
`''`:

```swift
    /// Applies the final state's operations in the order `optimizedOperations` batches them. The switch is the
    /// operation loop of `replayFinalState`, case for case.
    func applyContentOperations() {
        <the content loop, base :578-1986, each non-blank line +4 spaces>
    }

    /// The steps after every operation: the tail of `replayFinalState`, statement for statement.
    func finalize() {
        <the steps, base :1988-2589 without :2288-2289, each non-blank line +4 spaces>
    }

    /// The replay's result: the final state and the events that the operations and `finalize` collected. Built last,
    /// inside the transaction: its wallet transfer events read it (`WalletTransaction(apiTransaction:transaction:)`).
    func buildResult() -> AccountReplayedFinalState {
        <the result, base :2591-2633, each non-blank line +4 spaces>
    }
}
```

Every whitespace-only line the script writes is `''` (the function's region held 95 whitespace-only lines after P1;
the file holds none from the function on after C1). StateReplay.swift goes from 2,443 to 2,561 lines.

### The three rewrites (ruling 4; the only changed text in moved lines)

| Base | In | Old (stripped) | New (stripped) |
|---|---|---|---|
| 867 | `applyContentOperations`, `.DeleteMessages` | `addMessageThreadStatsDifference(threadKey: id, remove: remove, addedMessagePeer: nil, addedMessageId: nil, isOutgoing: false)` | `self.addMessageThreadStatsDifference(threadKey: id, remove: remove, addedMessagePeer: nil, addedMessageId: nil, isOutgoing: false)` |
| 2339 | `finalize`, language packs | `let _ = (accountManager.transaction { transaction -> Void in` | `let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in` |
| 2390 | `finalize`, themes | `let _ = accountManager.transaction { transaction in` | `let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in` |

### Table D: every closure in the moved text that reads a member (after the rewrites)

| # | In | Opening line (stripped) | Members read | Escapes? |
|---|---|---|---|---|
| 1 | `.EditMessage` | `transaction.updateMessage(id, update: { previousMessage in` | transaction | no (`Postbox.swift:626`) |
| 2 | `.UpdateChatListFilterOrder` | `let _ = updateChatListFiltersState(transaction: transaction, { state in` | syncChatListFilters (written) | no (`ChatListFiltering.swift:1256`) |
| 3 | `.UpdateChatListFilter` | the same text as 2 | syncChatListFilters (written) | no |
| 4 | lang packs | `let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in` | langPackDifferences, postbox, transaction | yes: its capture constants and parameter |
| 5 | lang packs, inside 4 | `let _ = (postbox.transaction { transaction -> Void in` | transaction | yes: its parameter |
| 6 | themes | `let themes = entries.map { entry -> TelegramTheme in` | updatedThemes | no (`Array.map`) |
| 7 | themes | `let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in` | transaction, updatedThemes | yes: capture constant and parameter |
| 8 | themes, inside 7 | `transaction.updateSharedData(SharedDataKeys.themeSettings, { current in` | updatedThemes | inside 7: 7's capture constant |
| 9 | web browser | `transaction.updatePreferencesEntry(key: PreferencesKeys.webBrowserSettings, { current in` | webBrowserSettingsUpdates | no (`Postbox.swift:953`) |
| 10 | live typing drafts | `transaction.combineTypingDrafts(locations: Set(liveTypingDraftUpdates.keys), update: { key, current in` | liveTypingDraftUpdates, transaction | no (`Postbox.swift:1512`) |
| 11 | result | `walletTransferUpdates: walletTransferApiUpdates.compactMap { update in` | transaction | no |
| 12 | result, inside 11 | `return .sentTransaction(WalletSentTransfer(apiTransfer: data), data.transaction.map {` | transaction | no (`Optional.map`) |

`move_C1.py` computes this set itself (design 5.4's classifier: stage 3's brace classifier with the label and `)`
fixes, plus declaration braces, which are not closures) and compares it as a multiset of (stripped opening line, set of
member names), so the line shared by rows 2 and 3 counts twice. The `.DeleteMessages` closure reads no member after
the rewrite (`self.` qualifies the call), so it is not in the table.

### Why behaviour is identical

1. **Same statements, same order, same thread.** The function runs `prepare` (P1), then builds the context, which
   runs no code but assignments (its stored-property initializers are `[]`, `[:]`, `Set<T>()`, `false` or the
   implicit nil of an optional: `move_C1.py` checks each one, so moving them from their declaration points to the
   construction is unobservable, design 1.4), then the loop, the steps and the result, each one synchronous call in
   the order they ran in. No dispatch, `Queue.async`, `deliverOn` or signal is added or removed (equivalence check 6).
2. **Name resolution.** Inside a method of the class, every moved name resolves through implicit `self` to the member
   that replaced the local of the same name, with the same type (inputs: the signature's types; prepass values:
   `ReplayPrepass`'s field types; accumulators: their own declaration lines). Shadowing is unchanged: case bindings and
   body locals shadow members exactly as they shadowed the function's locals, and the closures' `transaction`
   parameters (rows 4, 5, 7) still shadow the member. A member is visible in the whole class where a local was
   visible only after its declaration, so `move_C1.py` checks that no member name is referenced in the function before
   its declaration (none is: in particular `addedSecretMessageIds`/`addedSecretMessageAuthorIds`, declared mid-tail,
   are not named before `:2288`), and that the three new method names occur nowhere in the moved text. The nested
   types are named unqualified inside the class, as before. `resetForumTopicResults` and `keepArchivedUnmuted` stay
   locals of `finalize()`.
3. **Closures and captures (ruling 1).** A class method may use implicit `self` in a non-escaping closure; rows 1-3,
   6 and 9-12 are non-escaping (the callee's parameter is not `@escaping`), so they read `self`'s members
   synchronously, inside the call, as they read the locals. The escaping ones read only their capture constants and
   parameters: rows 4 and 7 capture **copies** of `langPackDifferences`, `postbox` and `updatedThemes`. Today they
   captured the locals by reference; nothing writes those three after the closures are formed (their last writes are
   in the content loop, design 4; `postbox` is a `let`), and the closures run later on the account manager's queue
   against the values the replay ended with, so the copies hold the same values. The context itself, and the
   transaction it holds, is captured by no escaping closure except `.DeleteMessages`' callback, which
   `_internal_deleteMessages` calls synchronously and drops; so the context is released when `replayFinalState`
   returns, as its locals were. The compiler enforces all of this: with the three rewrites undone, the typecheck
   fails with exactly four "requires explicit use of 'self'" errors (`langPackDifferences` and `postbox` in row 4,
   `updatedThemes` in row 8 inside row 7, `addMessageThreadStatsDifference` in `.DeleteMessages`; drafting negative
   control), and with them in place it is clean.
4. **Exclusivity (design 7.7).** Class stored properties are checked at run time where the locals were checked
   statically. No access overlaps: the only `inout` uses of members (`into: &peerActivityTimestamps`,
   `into: &updatedWebpages`) pass no other argument that reads the same member; `for … in member` iterates a copy;
   the non-escaping closures that write `syncChatListFilters` (rows 2-3) run while no other access to it is open.
5. **Control flow.** The loop moves whole, so every `break`/`continue` in it keeps its target: the script checks that
   none binds to the replay's loop itself and that every labelled one names a label of its own region; the 47
   `return`s of the loop are all inside closures. The steps have no `return` outside closures and no transfer that
   leaves them; the result's own `return` is its first line. No `fallthrough`.
6. **Values and iteration order.** Every container keeps its type and its sequence of writes (design 7.11): the
   accumulators are the same declarations, and `peerActivityTimestamps` and `addedIncomingMessageIds` continue from
   the prepass values as the bindings did. `buildResult()` runs last, inside the transaction, so its
   `WalletTransaction(apiTransaction:transaction:)` reads (`Wallet.swift:342-354`) happen at the same point, in
   argument order (design 1.8).
7. **`-warnings-as-errors`.** Unused stored properties and parameters do not warn; every capture-list name is read;
   `let context` is read; `prepass` is read by the initializer. The typecheck with the build's flags is clean.
8. **Swift 6.4 miscompile shape.** No `[weak]`/`[unowned]` capture list exists or is added; the two new capture lists
   are value captures on escaping closures, not stored in local `let`s.
9. **Visibility and persistence.** `ReplayContext` and its members are internal; no public declaration changes; no
   persisted encoding is involved. Logs are byte-identical (no log line added, removed or changed).

## Edits

From the worktree root:

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_C1.py . --dry-run   # writes nothing
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_C1.py .
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . C1 --check   # 0 replacements (moveScript only)
```

The script prints, on the tree after P1:

```
verified: 61 stored properties (9 inputs, 7 from the prepass, 45 accumulators), 3 types, 1 method, 86 labels, 3 rewrites, 12 closures reading members
  moved: the content loop (1348 significant lines), the steps (555), the result (43); rewrites in: content, finalize, finalize
OK: wrote submodules/TelegramCore/Sources/State/Sync/StateReplay.swift
```

Only StateReplay.swift changes (no new file to `git add`). Before writing, the script checks: P1 ran
(StateReplayPrepass.swift exists, its seven fields have table B's names and types, and the function holds
`let prepass = …` and the seven bindings right after the verify statement); the function is found once and is the
file's last declaration; its parameters are table A's inputs, with their types, plus `auxiliaryMethods`; the
declaration region holds exactly table C rows 1-43 as single-line `var`s, in order, and the three types and the func,
and nothing else; each accumulator's initial value is pure; the loop is found once, starts with the wallet events
line and `switch operation {`, and its switch has 86 labels and no `default`; the tail starts with
`for messageId in holesFromPreviousStateMessageIds {`, holds table C rows 44-45 once each, adjacent, at depth 1, and
ends with the result statement (whose parentheses close on the function's last line); the 61 member names are unique
and none is referenced in the function before its declaration; each rewrite matches exactly one moved line; the
control transfers of point 5; the generated method names occur nowhere in the moved text; the closure-read set
equals table D; then, on the output: braces balance, `final class ReplayContext {` occurs once, each method once with
its doc, the 86 labels are unchanged and in order (at depth 4), each moved block occurs once, verbatim and contiguous
(re-indented), and the multiset of non-blank stripped lines of the old function minus the seven bindings, with the
three rewrites applied, equals that of the new function and class minus the generated lines; the text before the
function is unchanged. A second run is refused (`final class ReplayContext {` already exists).

## Tests

None added: a verbatim move, and the harness is the equivalence check (design 6: every test that replays
anything). The `.DeleteMessages` rewrite is reached by `ChatListRecentDeletionTests`,
`ChannelSyncCharacterizationTests.testDeleteForChannelWithoutStatePollsChannelDifference` and
`FinalStateReplayerTests.testAnAppliedReplayRecordsWhatItDeleted`. The two fire-and-forget capture-list rewrites are
harness-dark (design 6, finalize steps 14 and 15); the reviewers read them against point 3.

## Expected count

TelegramCoreTests **539** (unchanged from P1), 0 failures.

## Equivalence checks

Run from the worktree root after the task. "Before" is the tree after P1, where each grep was run and shown to detect
what it claims (scratch composition `061f30d1d8` + V1 + P1). `$R` is
`submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`.

1. `git grep -c '^final class ReplayContext {$' -- $R` — before: none (exit 1); after: 1.
2. `git grep -cP '^    func (applyContentOperations|finalize|buildResult)\(' -- $R` — before: none; after: 3; and
   `git grep -cP '^    (return )?context\.(applyContentOperations|finalize|buildResult)\(\)$' -- $R` — before: none;
   after: 3.
3. **The rewrites.**
   `git grep -cF -e '[langPackDifferences = self.langPackDifferences, postbox = self.postbox]' -e '[updatedThemes = self.updatedThemes]' -- $R`
   — before: none; after: 2. `git grep -c 'self.addMessageThreadStatsDifference(' -- $R` — before: none; after: 1.
4. `git grep -cP '(?<![\w.])self\.' -- $R` — before: 9 (the nested `Update` struct's init, and
   `OptimizeAddMessagesState`'s); after: 28 (+1 `.DeleteMessages`, +2 capture-list lines, +16 init assignments).
   `git grep -cP '^        self\.\w+ = (prepass\.)?\w+$' -- $R` — before: 2 (`OptimizeAddMessagesState.init`);
   after: 18.
5. **Labels unchanged, in order.**
   `git show HEAD:$R | sed -n '/^    for operation in optimizedOperations(finalState.state.operations) {$/,/^    }$/p' | grep -E '^            case .*:$' | sed 's/^ *//' | md5`
   and
   `sed -n '/^        for operation in optimizedOperations(finalState.state.operations) {$/,/^        }$/p' $R | grep -E '^                case .*:$' | sed 's/^ *//' | md5`
   — both 86 lines, the same digest (`b4c4d5d7aea2ca77d0a6c39dae3a36df` on the scratch composition).
6. **Hops and logs, unchanged.** `git grep -cP '\.start\(\)|\.transaction \{|removeCachedResources' -- $R` — 8 before
   and after; `git grep -c 'Logger.shared.log(' -- $R` — 9 before and after.
7. `git grep -cP '\[(weak|unowned) ' -- $R` and
   `git grep -cP '(?<![\w.])(public|open)\s' -- $R submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift`
   — none before and after (exit 1).
8. **Moved text identical.**
   `diff <(git show HEAD:$R | sed 's/^ *//' | grep -v '^$' | sort) <(sed 's/^ *//' $R | grep -v '^$' | sort)` —
   removes exactly 10 lines (the 7 bindings and the 3 old rewrite lines) and adds exactly 130: the 3 new rewrite lines
   and 127 generated ones (4 entry lines, 10 class doc lines, the class line, 4 MARK lines, 18 table A lines, 14 table
   B lines, 45 accumulator docs, the init's doc, line, 16 assignments and brace, 5 method doc lines, 3 method headers,
   3 method braces and the class's brace).
9. `awk '/^func replayFinalState\(/ { f = 1 } f && /^[ ]+$/ { n++ } END { print n+0 }' $R` — 95 before, 0 after.
10. `git diff --color-moved=dimmed-zebra --color-moved-ws=allow-indentation-change HEAD -- $R` shows the loop, the
    steps, the result, the types and the func as moved; the new lines are the generated ones of check 8 and the
    three rewrites.
11. Read the 12 closures of table D in the new text and confirm the "Escapes?" column against the callees named
    there; read the two capture lists against point 3.

## Design deviations

None.

## Commit message

```
TelegramCore: ReplayContext holds replayFinalState's locals

replayFinalState's locals become the stored properties of a final class ReplayContext, each with a
note of who reads it: the replay's inputs, the seven values ReplayPrepass.prepare returns, and the
45 accumulators the operations fill. The operation loop, the steps after it and the result statement
move verbatim into its applyContentOperations(), finalize() and buildResult(); replayFinalState now
verifies, prepares, builds the context and calls the three in today's order. The local types and
addMessageThreadStatsDifference move into the class unchanged.

A class, not a struct: .DeleteMessages' thread-stats callback is an escaping closure that updates an
accumulator. Three moved lines change, so that no escaping closure reads the context implicitly: the
callback calls self.addMessageThreadStatsDifference, and the two account-manager transactions capture
copies of langPackDifferences, postbox and updatedThemes, which nothing writes after they are
formed. Nothing keeps the context, or its transaction, after the replay returns.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Verified (drafting, 2026-10-16)

On a scratch `git archive 061f30d1d8` copy (no Bazel build or test run), V1 (`tasks-VB.json`) → `move_P1.py` →
P1's JSON → `move_C1.py`:
- `--dry-run` and the real run print the lines above; a second run refuses; on the tree without P1 the script
  refuses (StateReplayPrepass.swift not found);
- `xcrun swiftc -parse` passes on StateReplay.swift and every file of the composition;
- the module typecheck (`check/tc/typecheck.py`, the build's flags with `-warnings-as-errors`): 753 files, exit 0, no
  diagnostic; `--sil`: exit 0; `--emit` then `--tests`: exit 0 (85 test files, only the pre-existing warnings);
- negative control: with the three rewrites undone, the typecheck fails with exactly four implicit-`self` errors
  (`addMessageThreadStatsDifference` in `.DeleteMessages`; `langPackDifferences` and `postbox` in row 4;
  `updatedThemes` in row 8), so every other closure that reads a member is non-escaping, as table D says;
- mutation checks of the script (scratch `c/tools/negatives.py`, 10 cases): the tree without P1, a changed rewrite target, an extra closure reading
  a member, a member read before its declaration, an impure accumulator, a `return` in the steps, a `continue` bound
  to the replay's loop, a step `break` with no target, a generated method name in moved text, and an unexpected
  declaration each stop it with a FAIL and nothing written;
- the greps above, measured before and after; the static test count is 539.

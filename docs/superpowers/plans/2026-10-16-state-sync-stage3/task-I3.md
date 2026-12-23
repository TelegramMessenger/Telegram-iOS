# Task I3 (seam 7): `AccountFinalStateEvents`' memberwise init has no default values

## Goal

Spec section 2, seam 7: "`AccountFinalStateEvents.union` keeps its current merge rules; its memberwise init loses
the default values so an omitted field is a compile error." Today every one of the 35 parameters has a default, so a
field added to the struct and forgotten in `union(with:)` compiles and is silently dropped at every merge (that is
how R1 lost typing, the notification delay, outgoing thread read states and emoji game info until stage 7 fixed it).
After this task the memberwise init names every field at every call; the empty events become an explicit `init()`;
tests that name only the fields they are about go through a test-target helper.

## Today

`submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift` (HEAD 9911eafe4a / b7defca0b7):
- `:941` `struct AccountFinalStateEvents` (35 `let`s), `:980` `isEmpty`;
- `:984` the memberwise `init(addedIncomingMessageIds: [MessageId] = [], …, updatedEmojiGameInfo: EmojiGameInfo? = nil)`,
  one line, every parameter defaulted to `[]`, `[:]`, `nil`, `Set()` or `false`;
- `:1022` `init(state: AccountReplayedFinalState)` assigns each stored property directly;
- `:1065` `union(with:)` calls the memberwise init with all 35 labels.

Construction sites (`AccountFinalStateEvents(`, by argument labels; the same after areas S, O and R, line numbers
shift):
- empty, `AccountFinalStateEvents()`: `AccountStateManager.swift:193, :460, :1046, :1067, :1144`;
  `WebpageUpdateEventsTests.swift:56`; `AccountFinalStateEventsUnionTests.swift:187, :290`;
- `init(state:)`: `AccountStateManager.swift:784, :1021, :1128, :1139, :1423` (R2 moves some of them; still 5 after R);
- every field: `union(with:)`; `AccountFinalStateEventsUnionTests.swift:95` (`earlier`) and `:139` (`later`);
- some fields only (these stop compiling): `WebpageUpdateEventsTests.swift:52, :54, :64, :65` (`updatedWebpages:`),
  `AccountFinalStateEventsUnionTests.swift:288` (five fields) and `:297` (three).

No production site names only some fields.

## Design

```swift
    /// No events. Every field is given here, as at every other construction: the memberwise init below
    /// has no default values, so a field added to the struct does not compile until `init()`,
    /// `init(state:)` and `union(with:)` each say what it is (seam 7). Tests that name only some fields
    /// use the test target's `AccountFinalStateEvents.testing(...)`.
    init() {
        self.init(addedIncomingMessageIds: [], addedReactionEvents: [], …, updatedStarGiftAuctionMyState: [:], updatedEmojiGameInfo: nil)
    }
    
    init(addedIncomingMessageIds: [MessageId], addedReactionEvents: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)], …, updatedEmojiGameInfo: EmojiGameInfo?) {
        <body unchanged>
```

(the full lines are in `tasks-I.json`, generated from `:984` by dropping each ` = <default>` and passing each removed
default, in order, to `self.init` in `init()`).

- **Why an explicit `init()`** rather than a `static let empty`: the five production sites and three test sites keep
  their text (`AccountFinalStateEvents()` now resolves to `init()`), so this task does not edit
  `AccountStateManager.swift`, which areas O and R rewrite; and `init()` lists every field too, so it is one more
  place a new field cannot be forgotten. A computed or stored `static` would add a lazily initialised global of a
  non-`Sendable` type for no gain.
- **How a new field is now caught.** Adding a stored `let` fails `init(state:)` (definite initialisation, as today)
  and the memberwise init's body until it gets a parameter; that parameter has no default (the convention this
  task establishes, stated in `init()`'s doc), so `init()`, `union(with:)` and the test helper fail until each passes
  it.
- **Tests.** A test-target extension restores the defaults for tests only, as a differently named factory:

  ```swift
  // Tests/StateSync/AccountFinalStateEvents+Testing.swift
  extension AccountFinalStateEvents {
      /// Events with only the named fields set; every other field is empty, as `AccountFinalStateEvents()`
      /// has it. Test target only: production code gives every field (the memberwise init has no default
      /// values, seam 7), which is what keeps `union(with:)` complete when a field is added.
      static func testing(
          addedIncomingMessageIds: [MessageId] = [],
          …                                             // the 35 parameters, the old defaults, the init's order
          updatedEmojiGameInfo: EmojiGameInfo? = nil
      ) -> AccountFinalStateEvents {
          return AccountFinalStateEvents(addedIncomingMessageIds: addedIncomingMessageIds, …, updatedEmojiGameInfo: updatedEmojiGameInfo)
      }
  }
  ```

  The six partial sites become `AccountFinalStateEvents.testing(<the same arguments>)`. A differently named factory
  cannot be ambiguous with the memberwise init (an extension `init` with the same labels and defaults would be).
  `earlier`/`later` in the union tests keep the memberwise init: they set every field on purpose ("Every field
  set"), and now a new field breaks them until the test covers it.
- **The rewrite is a script** (`move_I3.py`), because the test-only rounds may touch these files: it finds every
  `AccountFinalStateEvents(` in TelegramCore's Sources and Tests, classifies it by its top-level argument labels
  (none → `init()`; `state:` → `init(state:)`; all 35 in order → memberwise; an ordered subset → partial), rewrites
  only the partial ones, only in Tests, and changes nothing but the callee text. A partial construction in Sources
  stops it (none exists after S, O and R).

**Why behaviour is identical.** `init()` passes exactly the removed defaults, so `AccountFinalStateEvents()` builds
the same value as before at all eight sites; `isEmpty` is unchanged and still true for it. The memberwise init's
labels, order, types and body are unchanged; `union(with:)` and `init(state:)` are untouched, so every merge rule
stays. `testing(...)` passes its arguments through with the old defaults, so each test builds the value it built
before. Nothing in the state update path, no queue and no public API is involved (`AccountFinalStateEvents` is
internal); nothing is persisted.

## Edits

1. Rewrite the partial test constructions (works before or after step 2; reads the field list from the init):
   ```sh
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_I3.py . --dry-run
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_I3.py .
   ```
   Expected output: `memberwise init: 35 fields`, the six rewrites (`WebpageUpdateEventsTests.swift:52, 54, 64, 65`,
   `AccountFinalStateEventsUnionTests.swift:288, 297`), `kept: 8 empty, 5 init(state:), 3 full, 0 already testing(...);
   rewritten: 6 in 2 file(s)`.
2. Apply the JSON (`tasks-I.json` entry `I3`: the helper file, and the one replacement of the init line):
   ```sh
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . I3 --check
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . I3 --tests
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . I3 --prod
   ```
   (Re-running `move_I3.py --dry-run` afterwards reports `4 full` — the helper's own call — and `6 already testing(...)`.)

## Tests

No new test function; one new test-support file (`AccountFinalStateEvents+Testing.swift`). The merge rules stay
pinned by `AccountFinalStateEventsUnionTests` (now constructing through `init()`, the memberwise init and
`testing(...)`), `WebpageUpdateEventsTests`, and, for the `isEmpty` gating of `processEvents`,
`PushOrderingPinTests` (own-presence batch). `testUnionIntoEmptyEventsKeepsEveryField` unions into
`AccountFinalStateEvents()` and checks every field, so it also pins that `init()` is empty field by field.

```sh
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0. The count after I2 (506 if no other round lands), 0 failures.

## Equivalence checks

1. The new memberwise line differs from the old one only by the removed ` = <default>` texts (35 of them).
2. `init()` passes, label by label, exactly those removed defaults (`[]`, `[:]`, `nil`, `Set()`, `false`).
3. `init(state:)`, `union(with:)`, `isEmpty` and every stored property are untouched.
4. No production file other than `AccountIntermediateState.swift` changes; the five `AccountFinalStateEvents()` in
   `AccountStateManager.swift` are unchanged text.
5. Each rewritten test line differs only by `AccountFinalStateEvents(` → `AccountFinalStateEvents.testing(`; the
   helper's parameters are the init's, in order, with the old defaults.

## Commit message

```
TelegramCore: AccountFinalStateEvents' memberwise init has no defaults

Every parameter of the memberwise init had a default value, so a field
added to the struct and forgotten in union(with:) compiled and was
dropped at every merge, which is how R1 lost four fields. The defaults
go; the empty events become an explicit init() that passes each field
the value its default had, so AccountFinalStateEvents() builds the
same events at every site. Tests that name only some fields use a
test-target AccountFinalStateEvents.testing(...) with the old defaults
(move_I3.py rewrites the six partial test constructions).

No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

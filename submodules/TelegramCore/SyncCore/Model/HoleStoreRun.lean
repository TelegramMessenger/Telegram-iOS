import Model.HistoryWorld

/-!
Differential test 5 (phase C1 of the one two-way sync machine; design §7.5, D8): the history store's operations as
data. `holeStoreRun` applies a sequence of `HoleOp`s to `HStore`, each through the functions the history world's moves
use, then the derived anchor (`raised`, as `HistoryWorld.writeStore`), and gives the canonical text after each. The
Swift test (`Tests/SyncCore/HistoryIndexDifferentialTests.swift`) applies the same ops to Postbox's hole index and
anchor, one transaction each, and compares the text. One chat; its messages' spaces given by the config, which a retag changes.

A space crosses as three numbers: a thread (0 for none), a tag (0 for none, else one of `hTags`) and a custom tag (0 for
none, else its id + 1: Saved Messages' reaction tags, the pseudo-thread `customThread` of the history model).
-/

namespace Model

open SyncCore SyncCore.History

/-- A message of the run: its id, its thread (0 for none), its tags as a mask of Postbox's `MessageTags` bits (the ones
`hTags` names count) and its custom tags' ids. -/
structure HoleMsg where
  id : Nat
  thread : Nat
  tags : Nat
  custom : Array Nat := #[]
  deriving Repr, Inhabited

/-- The run's chat: a channel (fills raise thread marks) or not; the threads it has (each written down from the start,
as the Swift side initializes their indexes); the custom tags the canonical text compares; its messages' spaces. -/
structure HoleRunConfig where
  channel : Bool
  threads : Array Nat
  customs : Array Nat := #[]
  msgs : Array HoleMsg
  deriving Repr, Inhabited

/-- One operation, each one Postbox transaction on the Swift side. -/
inductive HoleOp where
  /-- `addMessages([id], .Random)`: R2 in every space the message lies in, nothing for a message stored already
  (`preexisting`). -/
  | random (id : Nat)
  /-- `addMessages(ids, .Random)`, one batch: each id's R2 from the anchor before the batch, nothing for a stored id (one
  stored earlier in the batch included). -/
  | randomBatch (ids : Array Nat)
  /-- `addMessages(ids, .InOrder)`: R3. -/
  | inOrder (ids : Array Nat)
  /-- `addMessages([top], .UpperHistoryBlock)`: R2, and the holes from the top up cleared when it lies above the anchor
  and nothing is stored above it (the first half of `dialogTopAll`). -/
  | upper (top : Nat)
  /-- `addHoleInEverySpace(lo...hi)`. -/
  | holeEvery (lo hi : Nat)
  /-- `addHole` in the space `(thread, tag, custom)`; on the main history Postbox adds it in every tag too, on a thread's
  own space in each of its seeded tag spaces (a custom tag's own space: in it alone); a thread's or custom tag's tag
  space it names is seeded first. -/
  | addHole (thread tag custom lo hi : Nat)
  /-- `removeHole` in the space `(thread, tag, custom)`; on the main history Postbox removes it from every tag too, on a
  thread's own space from each of its seeded tag spaces (a custom tag's own space: from it alone); a thread's or custom
  tag's tag space it names is seeded first. -/
  | removeHole (thread tag custom lo hi : Nat)
  /-- `deleteMessages([id])`. -/
  | delete (id : Nat)
  /-- `deleteMessagesInRange(minId: lo, maxId: hi)`: the stored ids of `[lo, hi]` deleted, nothing holed. -/
  | deleteRange (lo hi : Nat)
  /-- `setMessageHistoryAnchor`: `none` when `set` is false. -/
  | setAnchor (set : Bool) (anchor : Nat)
  /-- `raiseHistoryAnchorOverMainHoles(to: n)`: the main holes passed copied into every space, then raised. -/
  | fillToTop (n : Nat)
  /-- `setHistoryAnchorFromDialogTop(top)`: `[1, top − 1]` holed in every space, the anchor the top; an anchor above the
  top kept, nothing holed (H3, owner 2026-12-02). -/
  | dialogAnchor (top : Nat)
  /-- A history fill's commit in the space `(thread, tag, custom)` (`historyFillStore` for a `.direct` fill): the page stored
  `.Fill` over `[lo, hi]`, the confirmation's `gone` deleted, the range closed but for I-2's window (the space proved
  `sent` when the request went out, 0 for nothing), a channel thread's fill mark raised. The page is the answer. -/
  | fill (thread tag custom : Nat) (page gone : Array Nat) (lo hi sent : Nat)
  /-- A read of the space `(thread, tag, custom)` (`getHoles`, a view's): a thread's or custom tag's tag space seeded if
  it was not (lazy seeding). -/
  | seed (thread tag custom : Nat)
  /-- `updateMessage` of message `id` giving it the tags `tags` (a mask, as `HoleMsg.tags`) and the custom tags `custom`,
  its thread kept: a stored message holes below itself in each space it joins (`joinSpaces`); one not stored writes
  nothing. The config takes the new tags either way (P5 of the C4a.2 plan). -/
  | retag (id tags : Nat) (custom : Array Nat)
  /-- `clearHistoryToTop(top)`, the interactive clear (P3 of the C4a.2 plan): every stored id deleted, every space's holes
  up to the top removed but a custom tag's, the threads' fill marks dropped, the anchor raised to the top. -/
  | clearTo (top : Nat)
  /-- `clearHistory` of the whole chat, claiming nothing: the marks dropped, `[1, hi]` holed in every space (`hi` the
  higher of the anchor and the newest stored id), every stored id deleted, the anchor kept. -/
  | clearChat
  /-- `clearHistory` of thread `th`, claiming nothing: its mark dropped, `[lo, hi]` of its stored ids holed in each
  space each of them lay in, they deleted. -/
  | clearThread (th : Nat)
  /-- `markHistoryStart` of thread `th` (0: the whole chat) at `id`: `[1, id − 1]` out of the topic's holes, or out of
  every space's of the chat but a custom tag's (Task 6 of the C4a.2 plan). -/
  | historyStart (th id : Nat)
  /-- The account's own sent message taking Cloud id `id` in place (P2 of the C4a.2 plan, `storeSentMessageInPlace` after
  `updateMessage`): `sequenced` (its answer carried a pts) stores it with no hole; otherwise it lies out of order, R2 in
  every space; an id stored already (the local copy merged into it) writes nothing. -/
  | sentInPlace (id : Nat) (sequenced : Bool)
  /-- Test 6 (C4b.1): a history fill's commit through the host's whole write (`historyFillStore`, after the guard). The
  page answered (`page`), of which `deleted` are ids the record of recent deletions holds (not stored again); a confirming
  chat's confirmation, `gone` deleted and `reopened` answered as gone but written again meanwhile (left stored);
  `[filledLo, filledHi]` the range the page fills and `[lo, hi]` the part it closes; `sent` I-2's newest at the send;
  `toTop` the fill reached the top of the history (a channel's main fill raises the anchor). -/
  | hostFill (thread tag custom : Nat) (page deleted gone reopened : Array Nat) (filledLo filledHi lo hi sent : Nat)
      (toTop : Bool)
  /-- Test 6 (C4b.1): a chat-list page's write for this chat's dialog, its top `top` (`writeFetchedChatListPage`: the top
  stored `.UpperHistoryBlock`, a confirming chat's stored ids above it holed, its first anchor; a channel's state and
  anchor from the top when it has no state yet, `newState`). -/
  | hostTop (top : Nat) (newState : Bool)
  /-- Test 6 (C4b.2a): the account reset's write of this confirming chat (`writeAccountReset`): its dialog's top `top`
  (0: listed with none), `past` the account's stored pts past the reset's (the core path keeps it), `listed` the chat on
  the reset's page (an unlisted one is only holed and loses its anchor); `ghost` the top is one deleted while the answer
was in flight, which the reset does not store (C4b.2b). -/
  | hostReset (top : Nat) (past listed ghost : Bool)
  /-- Test 6 (C4b.2a): the account reset's write of this channel, `how` it meets it (`ChannelResetHow`: 0 unlisted, 1 past,
  2 at the answer, 3 behind it (a pts jump), 4 stateless, 5 moved with no top), its dialog's top `top`; `topics` the
  topics a forum's reset holes from 1, as Postbox's thread index lists them before it (none for a channel that is no
  forum), and `ghost` a top deleted while the answer was in flight, which the reset does not store (C4b.2b). -/
  | hostChannelReset (how top : Nat) (topics : Array Nat) (ghost : Bool)
  /-- Test 6 (C4b.2a): a channel's too-long answer through the replay (`applyChannelDifference`'s state, the prepass and
  the finalize), the answer's messages `answer` (ascending, its top the last; the host stores them in either order, the
server's newest first among them, C4b.2b); `topics` the forum's topics with a record
  (its topic list reset, the reload failed). -/
  | hostTooLong (answer topics : Array Nat)
  /-- Test 6 (C4b.2a): a channel's dialogs reset through the replay (`applyPeerDialogs`' state, the prepass and the
  finalize), its dialog's top `top` (0: none); `topics` as for `hostTooLong`. -/
  | hostDialogsReset (top : Nat) (topics : Array Nat)
  /-- Test 6 (C4b.2c): a channel's revalidation of a view of the space `(thread, tag)`, through the host's write
  (`syncCoreHistoryValidationWrite`, the core's commit after its race and age checks): the answer `page`, of which
  `deleted` are ids the record of recent deletions holds (not stored again); the confirmation's `gone` (absent, deleted)
  and `found` (still there, stamped); on a tag view `untag` (0: none), a post the server returned without the tag, which
  loses it. -/
  | hostValidate (thread tag : Nat) (page deleted gone found : Array Nat) (untag : Nat)
  deriving Repr, Inhabited

/-- The tags the canonical text compares: every tag the model keeps holes for, Postbox's thirteen. -/
def comparedTags : List Nat := hTags

/-- The space `(thread, tag, custom)`: a custom tag's in the custom tag's pseudo-thread. -/
def holeSpace (thread tag custom : Nat) : Space :=
  if custom == 0 then (if thread == 0 then none else some thread, tag)
  else Space.custom (if thread == 0 then none else some thread) (custom - 1) tag

/-- A message's spaces under the config (the main history alone for an id the config does not name). -/
def HoleRunConfig.spacesOf (cfg : HoleRunConfig) (id : Nat) : List Space :=
  match cfg.msgs.toList.find? (·.id == id) with
  | some m => ({ thread := if m.thread == 0 then none else some m.thread,
                 tags := hTags.filter fun b => Nat.land m.tags b != 0, custom := m.custom.toList } : MsgSpaces).spaces
  | none => [Space.main]

/-- The config with message `id`'s tags `tags` and custom tags `custom` (a retag; an id the config does not name gets
them, with no thread). -/
def HoleRunConfig.retag (cfg : HoleRunConfig) (id tags : Nat) (custom : Array Nat) : HoleRunConfig :=
  if cfg.msgs.any (·.id == id) then
    { cfg with msgs := cfg.msgs.map fun m => if m.id == id then { m with tags, custom } else m }
  else { cfg with msgs := cfg.msgs.push { id, thread := 0, tags, custom } }

/-- The config with tag `tag` taken off message `id` (a revalidation's untag). -/
def HoleRunConfig.untag (cfg : HoleRunConfig) (id tag : Nat) : HoleRunConfig :=
  { cfg with msgs := cfg.msgs.map fun m => if m.id == id then { m with tags := m.tags - Nat.land m.tags tag } else m }

/-- The store a run starts from: every hole Postbox seeds (one over every id in every space), the config's threads
written down. -/
def HoleRunConfig.initial (cfg : HoleRunConfig) : HStore :=
  { spaceHoles := cfg.threads.toList.map fun th => (holeSpace th 0 0, [(1, topId)]) }

/-- `op` applied, then the derived anchor. -/
def HoleRunConfig.apply (cfg : HoleRunConfig) (s : HStore) : HoleOp → HStore
  | .random id => (s.storeOutAll cfg.spacesOf id).raised
  | .randomBatch ids => (ids.toList.foldl (fun t i => t.storeOutAll cfg.spacesOf i) s).raised
  | .inOrder ids => (s.deliverAll cfg.spacesOf ids.toList).raised
  | .upper top =>
    let s1 := s.storeOutAll cfg.spacesOf top
    ((s1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top).raised
  | .holeEvery lo hi => ((s.addIn Space.main lo hi).addOthersEvery lo hi).raised
  | .addHole thread tag custom lo hi =>
    let sp := holeSpace thread tag custom
    (if sp == Space.main then s.addAllIn (Space.main :: tagSpaces) lo hi
     else if tag == 0 && custom == 0 then s.addFanAllIn (HStore.threadSpaces thread) lo hi
     else s.addIn sp lo hi).raised
  | .removeHole thread tag custom lo hi =>
    let sp := holeSpace thread tag custom
    (if sp == Space.main then (s.removeIn Space.main lo hi).removeTags lo hi
     else if tag == 0 && custom == 0 then s.removeFanAllIn (HStore.threadSpaces thread) lo hi
     else s.removeIn sp lo hi).raised
  | .delete id => (s.deleteId id).raised
  | .deleteRange lo hi => (s.deleteIds (s.stored.filter fun i => lo ≤ i && i ≤ hi)).raised
  | .setAnchor set a => ({ s with synced := if set then some a else none } : HStore).raised
  | .fillToTop n => ((s.copyMainHoles (s.anchor + 1) n).raiseTo [n]).raised
  | .dialogAnchor top =>
    if s.synced.any (top < ·) then s.raised
    else ({ ((s.addIn Space.main 1 (top - 1)).addOthersEvery 1 (top - 1)) with synced := some top } : HStore).raised
  | .fill thread tag custom page gone lo hi sent =>
    (commitStoreIn cfg.spacesOf (holeSpace thread tag custom) cfg.channel s page.toList gone.toList page.toList (lo, hi)
      sent).raised
  | .seed thread tag custom => (s.seedIn (holeSpace thread tag custom)).raised
  | .retag id tags custom =>
    if s.stored.contains id then
      (s.joinSpaces id (((cfg.retag id tags custom).spacesOf id).filter fun sp => !(cfg.spacesOf id).contains sp)).raised
    else s.raised
  | .clearTo top => (s.clearTo top).raised
  | .clearChat => s.clearChat.raised
  | .clearThread th => (s.clearThread cfg.spacesOf th).raised
  | .historyStart th id => (s.startAt (s.startSpaces (if th == 0 then none else some th)) id).raised
  | .sentInPlace id sequenced =>
    if s.stored.contains id then s.raised
    else if sequenced then (s.storeSentInPlace id).raised
    else (s.storeOutAll cfg.spacesOf id).raised
  | .hostFill thread tag custom page deleted gone reopened filledLo filledHi lo hi sent toTop =>
    -- `HistoryWorld.commit`'s guarded branch: the page without the deleted ids stored, the gone deleted (but the
    -- reopened, written again meanwhile), the close over the answer, the re-holes after it, a channel's fill to the top.
    let sp := holeSpace thread tag custom
    let kept := page.toList.filter fun i => !deleted.contains i
    let goneKept := gone.toList.filter fun i => !reopened.contains i
    let s1 := (commitStoreIn cfg.spacesOf sp cfg.channel s kept goneKept page.toList (lo, hi) sent).reholeAfter sp
      cfg.channel (filledLo, filledHi) (lo, hi) reopened.toList
    let s2 := if cfg.channel && sp == Space.main && toTop then
        match listMax kept with
        | some top => (s1.copyMainHoles (s1.anchor + 1) top).raiseTo kept
        | none => s1
      else s1
    s2.raised
  | .hostTop top newState => (s.dialogTopAll cfg.spacesOf (!cfg.channel) newState top).raised
  | .hostReset top past listed ghost =>
    (if !listed then accountResetStoreAll cfg.spacesOf s []
     else if past then
       (if top == 0 then accountResetPastNoTopAll s
        else if ghost then accountResetPastGhostAll s top else accountResetPastStoreAll cfg.spacesOf s top)
     else if top == 0 then accountResetNoTopAll cfg.spacesOf s
     else if ghost then accountResetGhostAll cfg.spacesOf s top
     else accountResetStoreAll cfg.spacesOf s [top]).raised
  | .hostChannelReset how top topics ghost =>
    let h : ChannelResetHow := match how with
      | 0 => .unlisted | 1 => .past top | 2 => .atAnswer top | 3 => .ahead top | 4 => .fresh top | _ => .dropAnchor
    let w := if ghost && top != 0 then channelResetGhostAll cfg.spacesOf s h else channelResetStoreAll cfg.spacesOf s h
    (w.holeThreadsIn topics.toList).raised
  | .hostTooLong answer topics =>
    ((tooLongStoreAll cfg.spacesOf s answer.toList answer.size).topicListReset cfg.spacesOf
      (s.topicsWithMessages cfg.spacesOf topics.toList)).raised
  | .hostDialogsReset top topics => (dialogsResetStoreAll cfg.spacesOf s top topics.toList).raised
  | .hostValidate _ _ page deleted gone found _ =>
    -- `HistoryWorld.commit`'s revalidation (`validateStoreAll`); the untag joins no space, so it writes no hole.
    (validateStoreAll cfg.spacesOf s (page.toList.filter fun i => !deleted.contains i) gone.toList found.toList).raised

/-- `[1,2,3]`. -/
def holeIds (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

/-- The canonical text of a store over ids `1…n`: its stored ids, its anchor, the ids each compared space covers by a
hole (the main history, each tag, each of the config's threads and its tags, each compared custom tag's own space and
its tags, in the whole chat and in each thread) and each thread's fill mark. Holes as covered ids,
not as lists: the model's lists may overlap, Postbox's are merged. `unverified` and `behind` have no Postbox field. -/
def HoleRunConfig.canonical (cfg : HoleRunConfig) (s : HStore) (n : Nat) : String :=
  let ids := List.range' 1 n
  let covered (sp : Space) := holeIds (ids.filter (s.inHoleIn sp ·))
  let threads := cfg.threads.toList.map fun th =>
    s!" th{th}={covered (holeSpace th 0 0)} mark{th}={s.markOf th}" ++
      String.join (comparedTags.map fun b => s!" th{th}t{b}={covered (holeSpace th b 0)}")
  let customIn (th : Nat) (name : String) (c : Nat) :=
    s!" {name}c{c}={covered (holeSpace th 0 (c + 1))}" ++
      String.join (comparedTags.map fun b => s!" {name}c{c}t{b}={covered (holeSpace th b (c + 1))}")
  let customs := cfg.customs.toList.map fun c =>
    customIn 0 "" c ++ String.join (cfg.threads.toList.map fun th => customIn th s!"th{th}" c)
  s!"stored={holeIds (ids.filter s.stored.contains)} anchor={(s.synced.map toString).getD "-"}" ++
    s!" main={covered Space.main}" ++ String.join (comparedTags.map fun b => s!" t{b}={covered (holeSpace 0 b 0)}") ++
    String.join threads ++ String.join customs

/-- The canonical text after each op of `ops`, from the config's initial store, over ids `1…n`. -/
def holeStoreRun (cfg : HoleRunConfig) (ops : Array HoleOp) (n : Nat) : Array String :=
  (ops.foldl (fun (acc : HoleRunConfig × HStore × Array String) op =>
    let s := acc.1.apply acc.2.1 op
    let cfg' := match op with
      | .retag id tags custom => acc.1.retag id tags custom
      | .hostValidate _ tag _ _ _ _ untag => if untag != 0 then acc.1.untag untag tag else acc.1
      | _ => acc.1
    (cfg', s, acc.2.2.push (cfg'.canonical s n))) (cfg, cfg.initial, #[])).2.2

end Model

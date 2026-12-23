import Model.World
import SyncCore.History.Step

/-!
History's world (M5 plan decisions 5 and 6), composed beside the combined world as M4's chat list was. The server keeps
each chat's ids; the store keeps what it stored, its holes (inclusive ranges; a fresh login has one over every id) and
the ids a gap left unverified on a chat that does not confirm (a channel's `invalidatedPts`, which revalidation, M5b,
settles). New messages and delivered deletions reach both sides; a gap is a stretch the store missed
(`differenceTooLong`): the server changed ids in it that the store did not hear of, and the store has a hole over it.
Views want their chat's first hole, asked downward from its top to 1, as Postbox's views ask.

A channel's too-long answer is the host's own (F-1): while a channel is behind, the server makes messages the store
has not heard of (`missed`, owed by the channel's difference), other fills (a thread's, the pinned list's, a reply
target's) store any server message, newer ones too (`foreignWrite`), and the too-long answer stores the newest messages
and adds a hole from just above the store's anchor (`synced`, Swift's `synchronizedUntilMessageId`, which only in-order
delivery and the too-long answer move) to just below the server's top, from 1 when the anchor is unknown.

The machine (`SyncCore.History`) runs at content `Token`, as M4's world: a page's content is its request's token. The
host's commit is guarded by the gaps since the request was sent (the epoch, H-d): after one, it stores the page and
closes nothing.
-/

namespace Model

open SyncCore SyncCore.History

structure HChat where
  peer : Nat
  /-- The server's ids, ascending. -/
  server : List Nat
  /-- Its fills confirm stored messages their answer leaves out (`historyFillReconciles`). -/
  reconciles : Bool
  deriving DecidableEq, Repr, Inhabited

/-- A history space: a thread (`none` for the chat's own history) and a tag (`0` for none), as the machine's
`Key.thread` and `Key.space`. -/
abbrev Space := Option Nat × Nat

/-- The main history: no thread, no tag. It holds every message. -/
def Space.main : Space := (none, 0)

/-- The tags whose spaces a store keeps holes for (Postbox's `seedConfiguration.messageHoles`: a fixed set, each tag's
space made with the chat, so a main history hole added or removed everywhere is added or removed in every tag). -/
def hTags : List Nat := [1, 2]

/-- The tags' spaces. -/
def tagSpaces : List Space := hTags.map fun t => ((none, t) : Space)

/-- A space a view or a link can name: the main history, a tag's, a thread's. -/
def Space.valid (sp : Space) : Bool :=
  sp == Space.main || (sp.1.isNone && hTags.contains sp.2) || (sp.1.isSome && sp.2 == 0)

/-- A message's spaces beside the main history, fixed when it is made (R0: one thread at most; its tags). -/
structure MsgSpaces where
  thread : Option Nat := none
  tags : List Nat := []
  deriving DecidableEq, Repr, Inhabited

/-- Every space a message lies in: the main history, its thread's, its tags' (of `hTags`). -/
def MsgSpaces.spaces (e : MsgSpaces) : List Space :=
  Space.main :: ((e.thread.toList.map fun th => ((some th, 0) : Space)) ++
    (e.tags.filter hTags.contains).map fun t => ((none, t) : Space))

structure HStore where
  stored : List Nat := []
  /-- The main history's holes. -/
  holes : List (Nat × Nat) := [(1, topId)]
  unverified : List Nat := []
  /-- The newest id known to have no gap below it on a channel (Swift's `synchronizedUntilMessageId`): set by in-order
  delivery and by the too-long answer, never by a fill. -/
  synced : Option Nat := none
  /-- The ids the channel's difference still owes the store: made on the server while it was behind. -/
  behind : List Nat := []
  /-- The holes of every space but the main history's, by space. A space absent here is one hole over every id, as a
  thread or tag no store has touched in Postbox. -/
  spaceHoles : List (Space × List (Nat × Nat)) := []
  /-- Each channel thread's fill mark (Postbox's `threadFillMark`): the newest id a fill of the thread saw with nothing
  unproven below it, so every message of the thread made since has a higher id. -/
  marks : List (Nat × Nat) := []
  deriving DecidableEq, Repr, Inhabited

/-- The holes of space `sp`: the main history's are `holes`; a space absent from `spaceHoles` is one hole over every
id. -/
def HStore.holesIn (s : HStore) (sp : Space) : List (Nat × Nat) :=
  if sp = Space.main then s.holes else (s.spaceHoles.lookup sp).getD [(1, topId)]

/-- The store with the holes of space `sp` set to `l`. -/
def HStore.withHolesIn (s : HStore) (sp : Space) (l : List (Nat × Nat)) : HStore :=
  if sp = Space.main then { s with holes := l }
  else { s with spaceHoles := (sp, l) :: s.spaceHoles.filter fun e => e.1 != sp }

/-- The store with the main history's holes set to `l`. -/
def HStore.withHoles (s : HStore) (l : List (Nat × Nat)) : HStore := { s with holes := l }

def HStore.inHole (s : HStore) (id : Nat) : Bool := s.holes.any fun h => h.1 ≤ id && id ≤ h.2

/-- `id` lies in a hole of space `sp`. -/
def HStore.inHoleIn (s : HStore) (sp : Space) (id : Nat) : Bool :=
  (s.holesIn sp).any fun h => h.1 ≤ id && id ≤ h.2

/-- `holes` without `[a, b]`. -/
def subtractRange (holes : List (Nat × Nat)) (a b : Nat) : List (Nat × Nat) :=
  holes.flatMap fun h =>
    if h.2 < a || b < h.1 then [h]
    else (if h.1 < a then [(h.1, a - 1)] else []) ++ (if b < h.2 then [(b + 1, h.2)] else [])

/-- `[lo, hi]` without what `holes` already covers: the parts a new hole adds (Postbox's hole index merges a hole into
the ones it overlaps). -/
def uncovered (holes : List (Nat × Nat)) (lo hi : Nat) : List (Nat × Nat) :=
  holes.foldl (fun acc h => subtractRange acc h.1 h.2) (if lo ≤ hi then [(lo, hi)] else [])

/-- A thread's fill mark (0 without one). -/
def HStore.markOf (s : HStore) (th : Nat) : Nat := (s.marks.lookup th).getD 0

/-- `[lo, hi]` added to space `sp`'s holes: what of it no hole of the space covers yet. -/
def HStore.addIn (s : HStore) (sp : Space) (lo hi : Nat) : HStore :=
  s.withHolesIn sp (s.holesIn sp ++ uncovered (s.holesIn sp) lo hi)

/-- `[lo, hi]` taken out of space `sp`'s holes. -/
def HStore.removeIn (s : HStore) (sp : Space) (lo hi : Nat) : HStore :=
  s.withHolesIn sp (subtractRange (s.holesIn sp) lo hi)

/-- `[lo, hi]` added in each of `sps`. -/
def HStore.addAllIn (s : HStore) (sps : List Space) (lo hi : Nat) : HStore :=
  sps.foldl (fun t sp => t.addIn sp lo hi) s

/-- `addHoleInEverySpace` outside the main history (the main history's part is each move's own): every tag, and every
thread's own space written down (`.everywhere`), from just above the thread's fill mark. A space not written down is one
hole already. -/
def HStore.addOthersEvery (s : HStore) (lo hi : Nat) : HStore :=
  let threads := (s.spaceHoles.map (·.1)).filter fun sp => sp.1.isSome && sp.2 == 0
  threads.foldl (fun t sp => match sp.1 with
      | some th => t.addIn sp (max lo (t.markOf th + 1)) hi
      | none => t)
    (s.addAllIn tagSpaces lo hi)

/-- Every tag's holes without `[lo, hi]` (a main history hole removed everywhere: Postbox's `remove(.everywhere)`). -/
def HStore.removeTags (s : HStore) (lo hi : Nat) : HStore := tagSpaces.foldl (fun t sp => t.removeIn sp lo hi) s

/-- The main history's holes inside a window (I-2's kept window, read in the main history). -/
def clipTo (holes : List (Nat × Nat)) : Option (Nat × Nat) → List (Nat × Nat)
  | none => []
  | some (lo, hi) => holes.filterMap fun h => if max h.1 lo ≤ min h.2 hi then some (max h.1 lo, min h.2 hi) else none

/-- The chat's history anchor (Postbox's `MessageHistoryAnchor`, Swift's `synchronizedUntilMessageId`): every server id
at or below it is stored or under a hole; 0 without one. -/
def HStore.anchor (s : HStore) : Nat := s.synced.getD 0

/-- The lowest id above `a` under a hole (Postbox's `MessageHistoryHoleIndexTable.lowestHoleBound(above:)`). -/
def lowestHoledAbove (holes : List (Nat × Nat)) (a : Nat) : Option Nat :=
  holes.foldl (fun acc h =>
    if h.1 ≤ h.2 && a < h.2 then
      let l := max h.1 (a + 1)
      some ((acc.map (min l)).getD l)
    else acc) none

/-- The derived anchor (Postbox's `raiseMessageHistoryAnchor`): with an anchor `a` below the newest stored id, it rises
to just below the lowest hole above it, at most to the newest stored id; never lowered, and none stays none. -/
def HStore.raised (s : HStore) : HStore :=
  match s.synced, listMax s.stored with
  | some a, some n =>
    let r := ((lowestHoledAbove s.holes a).map fun l => min n (l - 1)).getD n
    if a < r then { s with synced := some r } else s
  | _, _ => s

/-- R2 (Postbox's `addMessages` for `.Random`, `storeKeepingHistoryAnchor`): a message stored out of order holes
`[a + 1, id − 1]` below itself, `a` the anchor (from 1 without one). -/
def HStore.storeOut (s : HStore) (id : Nat) : HStore :=
  { s with stored := s.stored ++ [id], holes := s.holes ++ uncovered s.holes (s.anchor + 1) (id - 1) }

/-- The holes from `x` up go when nothing is stored above `x` (Postbox's `clearHolesAbove`: a missing tail is no hidden
gap). -/
def HStore.clearAbove (s : HStore) (x : Nat) : HStore :=
  if s.stored.all (· ≤ x) then { s with holes := subtractRange s.holes x topId } else s

/-- Whether in-order delivery's and a dialog top's clear of the holes above runs (Postbox's `highest > a` before
`clearHolesAbove(from: highest)`): for a batch above the anchor, or without one. A batch at or below the anchor (an owed
id a fill to the top passed, the page above it deleted since) proves nothing of what lies above it: the next owed id, and
a message stored just above the anchor under a hole for its next fill, keep their holes. -/
def HStore.clearsAbove (s : HStore) (hi : Nat) : Bool :=
  match s.synced with
  | some a => decide (a < hi)
  | none => true

/-- `clearAbove x` when `c` holds (`clearsAbove`). -/
def HStore.clearAboveIf (s : HStore) (c : Bool) (x : Nat) : HStore := if c then s.clearAbove x else s

/-- R3, in-order delivery of a batch `xs` (Postbox's `addMessages` for `.InOrder`: a push, or a page of the channel's
difference): with an anchor `a` below the batch's newest `hi`, the holes in `(a, hi]` go; without one, `[1, lo − 1]` is
holed below its lowest (R1's note: nothing below it is known); the batch is stored; the holes from `hi` up go when nothing
is stored above it, when the batch lies above the anchor (`clearsAbove`); the anchor becomes `hi`, never lowered. An
empty batch changes nothing. -/
def HStore.deliverInOrder (s : HStore) (xs : List Nat) : HStore :=
  match listMin xs, listMax xs with
  | some lo, some hi =>
    let holes := match s.synced with
      | some a => if a < hi then subtractRange s.holes (a + 1) hi else s.holes
      | none => s.holes ++ uncovered s.holes 1 (lo - 1)
    let stored := s.stored ++ xs.filter fun i => !s.stored.contains i
    ({ s with stored, holes, synced := some (max s.anchor hi) } : HStore).clearAboveIf (s.clearsAbove hi) hi
  | _, _ => s

/-- A gap over `[lo, hi]` takes R4's shape (the host's gaps are resets that move the anchor: the channel's too-long
answer, the account reset, the pts jump): at or below the anchor it holes `[lo, hi]`; above it, it holes from just above
the anchor and raises the anchor to `hi` (below `next`, the next id), the owed ids it passes no longer owed (the reset's
pts moves past them). Without an anchor it holes `[lo, hi]`: in-order delivery then holes below itself, clearing
nothing. -/
def HStore.gapped (s : HStore) (lo hi next : Nat) : HStore :=
  match s.synced with
  | some a =>
    if hi ≤ a then { s with holes := s.holes ++ [(lo, hi)] }
    else
      let a' := max a (min hi (next - 1))
      { s with holes := s.holes ++ [(min lo (a + 1), hi)], synced := some a', behind := s.behind.filter (a' < ·) }
  | none => { s with holes := s.holes ++ [(lo, hi)] }

/-- R2 in every space a message lies in (Postbox's `.Random`, `addHoleBelow`): the main history's as `storeOut`, then
its thread's and tags', each from just above the anchor. `m` gives a message's spaces. -/
def HStore.storeOutAll (s : HStore) (m : Nat → List Space) (id : Nat) : HStore :=
  (s.storeOut id).addAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1)

/-- R3 outside the main history, after the main history's (`main`, the store after `deliverInOrder`; `synced`, the
anchor before): with an anchor `a` below the batch's newest `hi`, `(a, hi]` leaves every tag and each delivered message's
thread; without one, `[1, lo − 1]` is holed in every space. -/
def HStore.deliverOthers (main : HStore) (m : Nat → List Space) (xs : List Nat) (synced : Option Nat) (lo hi : Nat) :
    HStore :=
  match synced with
  | some a =>
    if a < hi then
      ((xs.flatMap m).filter fun (sp : Space) => sp.1.isSome).foldl (fun (t : HStore) sp => t.removeIn sp (a + 1) hi)
        (main.removeTags (a + 1) hi)
    else main
  | none => main.addOthersEvery 1 (lo - 1)

/-- Every tag's holes from `hi` up go when nothing is stored above it (`clearHolesAbove`'s fan-out to the tags). -/
def HStore.clearTagsAbove (s : HStore) (hi : Nat) : HStore :=
  if s.stored.all (· ≤ hi) then s.removeTags hi topId else s

/-- `clearTagsAbove x` when `c` holds (`clearsAbove`). -/
def HStore.clearTagsAboveIf (s : HStore) (c : Bool) (x : Nat) : HStore := if c then s.clearTagsAbove x else s

/-- R3 in every space (Postbox's `.InOrder`): the main history's as `deliverInOrder`; with an anchor `a` below the
batch's newest `hi`, `(a, hi]` also leaves every tag and each delivered message's thread; without one, `[1, lo − 1]`
is holed in every space; every tag's holes from `hi` up go when nothing is stored above it and the batch lies above the
anchor (`clearHolesAbove`, `clearsAbove`). -/
def HStore.deliverAll (s : HStore) (m : Nat → List Space) (xs : List Nat) : HStore :=
  match listMin xs, listMax xs with
  | some lo, some hi =>
    ((s.deliverInOrder xs).deliverOthers m xs s.synced lo hi).clearTagsAboveIf (s.clearsAbove hi) hi
  | _, _ => s

/-- A gap's hole in every space (`addHoleInEverySpace`: the host's resets): `gapped`'s, and the same in every tag and
every thread written down. -/
def HStore.gappedAll (s : HStore) (lo hi next : Nat) : HStore :=
  let lo' := match s.synced with
    | some a => if hi ≤ a then lo else min lo (a + 1)
    | none => lo
  (s.gapped lo hi next).addOthersEvery lo' hi

/-- The page size of the world's views (the page size decides nothing). -/
def hCount : Nat := 2

/-- The page size of a link's fill (the thread opener's around a comment): large enough for `closedBy`'s sparse around
rule (a page of fewer than half the count closes what it asked). -/
def hLinkCount : Nat := 4

/-- The space an entry fills. -/
def _root_.SyncCore.History.Entry.sp (e : Entry) : Space := (e.key.thread, e.key.space)

/-- The host's record of an answered page (Swift: the page box): the gaps when its request was sent, its entry, its ids,
and what the host observed for it since: the candidates it read, the batch it asked to confirm, the ids the answer found
gone. -/
structure PageRec where
  token : Token
  gaps : Nat
  entry : Entry
  /-- The bounds the request was sent with. -/
  b : Bounds
  ids : List Nat
  /-- The answer's `count` and `offset_id_offset`, which the host's `filledRange` reads (around fills infer from them). -/
  total : Option Nat := none
  offset : Option Nat := none
  /-- The store's next id when the page was answered: every id the page holds is below it, and every id made later is
  at or above it. -/
  next : Nat := 0
  cands : Option (List Nat) := none
  batch : List Nat := []
  gone : Option (List Nat) := none
  /-- The asked ids the confirmation's answer found the server still has (M5b: revalidation settles them). -/
  found : Option (List Nat) := none
  /-- The highest id the store held when the request went out (`newestAtSend`, I-2's trigger). -/
  newest : Nat := 0
  deriving DecidableEq, Repr, Inhabited

structure HistoryWorld where
  chats : List HChat
  nextId : Nat
  stores : List (Nat × HStore)
  /-- Every deletion the store heard of (D2's record). -/
  deleted : List (Nat × Nat) := []
  /-- The gaps so far: a page sent before one closes nothing. -/
  gaps : Nat := 0
  core : Option (History.State Token) := none
  effects : List (History.Effect Token) := []
  /-- Requests in flight: token, entry, bounds, the gaps when sent. -/
  requests : List (Token × Entry × Bounds × Nat) := []
  /-- Answered pages, by their request's token (a page's content). -/
  answered : List PageRec := []
  /-- Confirmations in flight: token, the page's content, the chat, the batch. -/
  confirms : List (Token × Option Token × Nat × List Nat) := []
  inbox : List (History.Input Token) := []
  timers : List Token := []
  /-- The views open: a chat and a space. -/
  viewing : List (Nat × Space) := []
  /-- Per request, the newest id its space proved when it went out (the host reads it before sending). -/
  sentNewest : List (Token × Nat) := []
  /-- Each message's spaces beside the main history, fixed with the world: ids are made in order, so every run's are
  some list's. -/
  spaces : List (Nat × MsgSpaces) := []
  deriving DecidableEq, Repr, Inhabited

def HistoryWorld.store (w : HistoryWorld) (peer : Nat) : HStore := ((w.stores.find? (·.1 == peer)).map (·.2)).getD {}

def HistoryWorld.setStore (w : HistoryWorld) (peer : Nat) (s : HStore) : HistoryWorld :=
  { w with stores := (peer, s) :: w.stores.filter (·.1 != peer) }

/-- A move's store write: the store, then the derived anchor (Postbox raises it after every store and every removed main
hole, `raiseMessageHistoryAnchor`). -/
def HistoryWorld.writeStore (w : HistoryWorld) (peer : Nat) (s : HStore) : HistoryWorld := w.setStore peer s.raised

def HistoryWorld.chat? (w : HistoryWorld) (peer : Nat) : Option HChat := w.chats.find? (·.peer == peer)

def HistoryWorld.serverIds (w : HistoryWorld) (peer : Nat) : List Nat := ((w.chat? peer).map (·.server)).getD []

/-- The spaces message `id` lies in. -/
def HistoryWorld.spacesOf (w : HistoryWorld) (id : Nat) : List Space := ((w.spaces.lookup id).getD {}).spaces

/-- The server's ids of `peer`'s chat in space `sp`. -/
def HistoryWorld.serverIn (w : HistoryWorld) (peer : Nat) (sp : Space) : List Nat :=
  (w.serverIds peer).filter fun i => (w.spacesOf i).contains sp

/-- A view's first hole of `peer`'s chat in space `sp`: its highest, asked downward to 1. -/
def HistoryWorld.firstHole (w : HistoryWorld) (peer : Nat) (sp : Space) : Option Entry :=
  let holes := (w.store peer).holesIn sp
  match holes.foldl (fun (b : Option (Nat × Nat)) h => match b with
      | some x => if x.2 < h.2 then some h else some x
      | none => some h) none with
  | some h =>
    some { key := { peer, thread := sp.1, space := sp.2 }, direction := .range h.2 1, count := hCount,
           shape := { reconciles := ((w.chat? peer).map (·.reconciles)).getD false } }
  | none => none

/-- The ids a revalidation asks (M5b): a store's stored unverified ids outside holes, real ids (`1...topId`). -/
def HStore.toValidate (s : HStore) : List Nat :=
  s.stored.filter fun i => s.unverified.contains i && !s.inHole i && decide (0 < i) && decide (i ≤ topId)

/-- A viewed channel's revalidation batch (M5b): its ids to validate, asked downward over their run (from the highest
down to just below the lowest, `getHistory`'s exclusive `min_id`), `implicit` (the page justifies the whole run, so every
id it leaves out is confirmed), confirmed, and settled by the commit. -/
def HistoryWorld.validationEntry (w : HistoryWorld) (peer : Nat) : Option Entry :=
  let ids := (w.store peer).toValidate
  match listMax ids, listMin ids with
  | some hi, some lo =>
    some { key := { peer, thread := none, space := 0 }, direction := .range hi (lo - 1), count := hCount,
           shape := { implicit := true, reconciles := true, validates := true } }
  | _, _ => none

/-- `getHistory` over `ids` (ascending) with `b`: upward the lowest `limit` in the range; downward the highest `limit`
below `offsetId` and above `minId`; around (`addOffset < 0`, `maxId` the top) half the limit at or above the anchor and
the rest below. -/
def pageOf (ids : List Nat) (direction : Direction) (b : Bounds) : List Nat :=
  match direction with
  | .range start finish =>
    if start ≤ finish then (ids.filter fun i => b.minId.blt i && i.blt b.maxId).take b.limit
    else ((ids.filter fun i => b.minId.blt i && i.blt b.offsetId).reverse.take b.limit).reverse
  | .around anchor =>
    let newer := (ids.filter (anchor ≤ ·)).take (b.limit / 2)
    let older := ((ids.filter (· < anchor)).reverse.take (b.limit - b.limit / 2)).reverse
    older ++ newer

/-- The server's `count`: the chat's whole history. -/
def serverTotal (ids : List Nat) : Option Nat := some ids.length

/-- The server's `offset_id_offset` around an anchor: its ids at or above the anchor (none for a range). -/
def serverOffset (ids : List Nat) : Direction → Option Nat
  | .around a => some (ids.filter (a ≤ ·)).length
  | .range _ _ => none

/-- The too-long answer's hole (F-1): from just above the anchor, or from 1 when it is unknown, to just below the server's
top (to `topId` when it has none); none when that is empty. -/
def tooLongHole (synced : Option Nat) (server : List Nat) : Option (Nat × Nat) :=
  let lo := (synced.map (· + 1)).getD 1
  let hi := ((listMax server).map fun t => min (t - 1) topId).getD topId
  if lo ≤ hi then some (lo, hi) else none

/-- The store after a channel's too-long answer over `server` (the server's ids after it): the newest `hCount` messages
stored, the hole (what of it no hole covers yet: `addHoleInEverySpace` merges it), every stored message unverified (the channel's `invalidatedPts` moves to the answer's pts), the anchor
at the server's top, nothing owed. -/
def tooLongStore (s : HStore) (server : List Nat) : HStore :=
  { s with stored := s.stored ++ (server.reverse.take hCount).filter fun i => !s.stored.contains i,
           holes := s.holes ++ ((tooLongHole s.synced server).map fun h => uncovered s.holes h.1 h.2).getD [],
           unverified := s.unverified ++ s.stored,
           synced := (listMax server).or s.synced,
           behind := [] }

/-- The too-long answer in every space: `tooLongStore`'s; its stored messages' R2 below them in their threads and tags
(stored `.Random` under the old anchor); its hole in every tag and every thread written down (`addHoleInEverySpace`, a
thread's from above its fill mark). -/
def tooLongStoreAll (m : Nat → List Space) (s : HStore) (server : List Nat) : HStore :=
  let fresh := (server.reverse.take hCount).filter fun i => !s.stored.contains i
  let s1 := fresh.foldl (fun t id => t.addAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
    (tooLongStore s server)
  match tooLongHole s.synced server with
  | some h => s1.addOthersEvery h.1 h.2
  | none => s1

/-- The account reset's write of a confirming chat (a private chat or basic group; `ResetState.swift`): every space
holed from 1 (`addHoleInEverySpace`, a thread's from above its fill mark) and the anchor dropped (R4: the account's pts
jumps, so nothing the anchor proved holds), nothing owed; then the dialog's top, the server's newest, stored (R2 below
it in its spaces), every stored id above it deleted (the ghost tail), the main history's and every tag's holes from it
up gone (`clearHolesAboveStoredTops`), and the anchor at the top. Nothing is marked unverified (its fills confirm).
With nothing left on the server the chat keeps its holes, without an anchor. -/
def accountResetStoreAll (m : Nat → List Space) (s : HStore) (server : List Nat) : HStore :=
  let s0 : HStore := ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } : HStore)
    |>.addOthersEvery 1 topId
  match listMax server with
  | some top =>
    let s1 := if s0.stored.contains top then s0 else s0.storeOutAll m top
    let s2 : HStore := { s1 with stored := s1.stored.filter (· ≤ top), unverified := s1.unverified.filter (· ≤ top) }
    ({ s2 with holes := subtractRange s2.holes top topId, synced := some top } : HStore).removeTags top topId
  | none => s0

/-- The account reset of a confirming chat whose answer is older than the store (`ResetState.swift`): another writer
moved the account past it and the core path keeps the newer pts (`keepsHigherStoredPts`). Every space holed from 1 and the
anchor dropped (`addHoleInEverySpace`), then the answer's top stored (`.Random`: R2 below it in its spaces), clearing
nothing above it: the top may be one that writer deleted since, which the reset cannot tell (its record of deletions is
per process) and no difference delivers, so it waits under the reset's hole for the chat's next fill to confirm it.
Nothing is deleted: a stored id above the top may be newer than the answer, delivered in order, and nothing would deliver
it again. Nothing owed is dropped: the newer pts stays. The anchor is the newest stored id (the top, unless the chat
keeps ids above it), so in-order delivery clears only above it. -/
def accountResetPastStoreAll (m : Nat → List Space) (s : HStore) (top : Nat) : HStore :=
  let s0 : HStore := ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore)
    |>.addOthersEvery 1 topId
  let s1 := if s0.stored.contains top then s0 else s0.storeOutAll m top
  { s1 with synced := some ((listMax s1.stored).getD top) }

/-- The same reset when the answer's dialog lists no top (`top_message` 0): every space holed from 1 and the anchor
dropped, nothing stored, deleted or dropped from what is owed; the chat is anchored at its newest stored id, and keeps
none when it stores nothing. -/
def accountResetPastNoTopAll (s : HStore) : HStore :=
  let s0 : HStore := ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore)
    |>.addOthersEvery 1 topId
  { s0 with synced := listMax s0.stored }

/-- How a channel's account reset meets it (`ResetState.swift`). The host decides by the channel's stored pts against
the answer's, which the model does not keep: each way is enabled where the store and the server look as that case
leaves them (`channelResetEnabled`). Since the owner's decision of 2026-11-20 no way deletes: a channel keeps what it
stores above the answer's top. -/
inductive ChannelResetHow where
  /-- No dialog in the answer, or one with no top on a channel at or past the answer: the reset's hole, nothing else. -/
  | unlisted
  /-- The channel's stored pts past the answer's (another writer moved it): `top` stored, the anchor kept. -/
  | past (top : Nat)
  /-- Its stored pts the answer's: `top` stored, the anchor kept, but brought down to `top` when the reset clears above
  it. -/
  | atAnswer (top : Nat)
  /-- Its stored pts below the answer's: a pts jump, `top` the anchor, what is stored unverified. -/
  | ahead (top : Nat)
  /-- No stored state: `top` the anchor, and what is stored unverified when it stored anything before (none on a first
  launch). -/
  | fresh (top : Nat)
  /-- Moved, or no stored state, with no top: no anchor, what is stored unverified. -/
  | dropAnchor
  deriving DecidableEq, Repr

/-- The account reset's hole on a channel: every space holed from 1 (`addHoleInEverySpace`, a thread's from above its
fill mark), the anchor kept (a channel's own pts orders its history). -/
def channelResetHoles (s : HStore) : HStore :=
  ({ s with holes := s.holes ++ uncovered s.holes 1 topId } : HStore).addOthersEvery 1 topId

/-- The answer's top stored onto the reset's hole (`.UpperHistoryBlock`: R2 below it in its spaces when it is new). -/
def channelResetTop (m : Nat → List Space) (s0 : HStore) (top : Nat) : HStore :=
  if s0.stored.contains top then s0 else s0.storeOutAll m top

/-- A channel's account reset, `how` it meets the channel. `past`: the top's `.UpperHistoryBlock` clears the holes
from it up only when it lies above the anchor and nothing is stored above it. `atAnswer`, `ahead`: the reset then
clears them whatever the anchor when nothing is stored above the top (`clearHolesAboveStoredTops`), and an anchor above
the top comes down to it (the ids between them may be owed, and a store at or below the anchor holes nothing below
itself); `ahead` makes the top the anchor (`setHistoryAnchorForPtsJump`), drops what is owed up to it (the pts jumps past it) and marks what is
stored unverified (`invalidatedPts`); `fresh` the same, marking only when the store held anything before. `dropAnchor`
leaves no anchor and marks what is stored unverified. Nothing is deleted. -/
def channelResetStoreAll (m : Nat → List Space) (s : HStore) : ChannelResetHow → HStore
  | .unlisted => channelResetHoles s
  | .past top =>
    let s0 := channelResetHoles s
    ((channelResetTop m s0 top).clearAboveIf (s0.clearsAbove top) top).clearTagsAboveIf (s0.clearsAbove top) top
  | .atAnswer top =>
    let s1 := channelResetTop m (channelResetHoles s) top
    let s2 := (s1.clearAbove top).clearTagsAbove top
    if s1.stored.all (· ≤ top) then { s2 with synced := s2.synced.map (min · top) } else s2
  | .ahead top =>
    let s2 := ((channelResetTop m (channelResetHoles s) top).clearAbove top).clearTagsAbove top
    { s2 with synced := some top, behind := s2.behind.filter (top < ·), unverified := s2.unverified ++ s2.stored }
  | .fresh top =>
    let s2 := ((channelResetTop m (channelResetHoles s) top).clearAbove top).clearTagsAbove top
    { s2 with synced := some top, behind := s2.behind.filter (top < ·),
              unverified := if s.stored.isEmpty then s2.unverified else s2.unverified ++ s2.stored }
  | .dropAnchor =>
    let s0 := channelResetHoles s
    { s0 with synced := none, unverified := s0.unverified ++ s0.stored }

/-- Where the store and the server look as the reset's case `how` leaves them: the answer's top a server id, and
whatever the server made after the answer (above its top) owed by the channel's difference, or for `past` stored by the
writer that moved the channel past it. -/
def channelResetEnabled (server : List Nat) (s : HStore) : ChannelResetHow → Bool
  | .unlisted => true
  | .past top => server.contains top &&
      server.all fun i => decide (i ≤ top) || s.stored.contains i || s.behind.contains i
  | .atAnswer top | .ahead top | .fresh top => server.contains top && server.all fun i => decide (i ≤ top) || s.behind.contains i
  | .dropAnchor => server.all fun i => s.behind.contains i

/-- A dialog's top written (`.UpperHistoryBlock`; a chat-list page's top, the pinned chats', a folder's): stored, with
R2's hole below it in every space it lies in when it is new; the main history's and every tag's holes from it up gone
when nothing is stored above it and it lies above the anchor (`clearHolesAbove`, `clearsAbove`); on a confirming chat the stored ids above it stay, under a hole from
the lowest of them up in the main history and every tag, for its next fill to confirm (`Holes.swift`'s chat-list page);
a chat without an anchor takes the top, with `[1, top − 1]` holed in every space (a closed space may owe an id below it)
(`setHistoryAnchorFromDialogTop`), but for a confirming chat keeping stored ids above the top
(`setFirstHistoryAnchorsFromDialogTops`). -/
def HStore.dialogTopAll (s : HStore) (m : Nat → List Space) (confirms : Bool) (top : Nat) : HStore :=
  let s1 := if s.stored.contains top then s else s.storeOutAll m top
  let s2 := (s1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top
  let s3 := if confirms then
      match listMin (s2.stored.filter (top < ·)) with
      | some lo => ({ s2 with holes := s2.holes ++ uncovered s2.holes lo topId } : HStore).addAllIn tagSpaces lo topId
      | none => s2
    else s2
  match s3.synced with
  | some _ => s3
  | none =>
    -- A confirming chat keeping stored ids above its top takes none: in-order delivery over it would clear the hole they
    -- wait under.
    if confirms && s2.stored.any (top < ·) then s3 else
    let s4 := ({ s3 with holes := s3.holes ++ uncovered s3.holes 1 (top - 1) } : HStore).addOthersEvery 1 (top - 1)
    { s4 with synced := some top }

/-- The core takes `input`; its effects join the ones not yet performed. -/
def HistoryWorld.feed (w : HistoryWorld) (input : History.Input Token) : HistoryWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

def HistoryWorld.record? (w : HistoryWorld) (t : Token) : Option PageRec := w.answered.find? (·.token == t)

def HistoryWorld.setRecord (w : HistoryWorld) (r : PageRec) : HistoryWorld :=
  { w with answered := w.answered.map fun q => if q.token == r.token then r else q }

def HistoryWorld.reconciles (w : HistoryWorld) (peer : Nat) : Bool := ((w.chat? peer).map (·.reconciles)).getD false

/-- A link's fill (the thread opener's around a comment, a comment link's): around `id` in space `sp`. -/
def HistoryWorld.linkEntry (w : HistoryWorld) (peer : Nat) (sp : Space) (id : Nat) : Entry :=
  { key := { peer, thread := sp.1, space := sp.2 }, direction := .around id, count := hLinkCount,
    shape := { aroundInfers := sp == Space.main, sparseAround := sp != Space.main, reconciles := w.reconciles peer } }

/-- The request shapes whose page the host can justify a close by (`window_down`, `window_up`, `window_around`): a range
up to `topId`, asked to 1 when downward, or around an anchor with a count of 2 to 100 (both halves asked, the limit the
count), with a positive count, of a kind that does not close everything (live locations close on the server's word
alone). Postbox's views and the preloader ask nothing else: downward to 1, upward to `Int32.max - 1`, or around. -/
def safeShape (e : Entry) : Bool :=
  !e.shape.implicit && 0 < e.count &&
    match e.direction with
    | .range start finish =>
      1 ≤ start && (if start ≤ finish then finish ≤ topId else finish == 1 && start ≤ topId)
    | .around _ => 2 ≤ e.count && e.count ≤ 100

/-- What a page justifies closing: today's `filledRange`, recomputed by the host from its own record. -/
def PageRec.justified (r : PageRec) : Nat × Nat := closedBy r.entry r.b r.ids r.total r.offset false

def inRange (r : Nat × Nat) (i : Nat) : Bool := r.1 ≤ i && i ≤ r.2

/-- On a chat that does not confirm, the closed range starts at or below every id of the answer (`syncCoreHistoryCommit`):
the core closes what the page justifies, from its start, and only a confirming chat's plan is cut at a candidate. The
fill's hole below its page (`fillHoleBelowPage`) then covers what lies below the page and above the floor. -/
def HistoryWorld.fromPage (w : HistoryWorld) (r : PageRec) (closed : Nat × Nat) : Bool :=
  w.reconciles r.entry.key.peer || r.ids.all fun i => closed.1 ≤ i

/-- The host's guard on a plan's closed range: its page justifies it, on a chat that confirms every candidate the host
read inside it was asked and answered, it is a range (a crossed one closes nothing, as Swift's `ClosedRange`
cannot be crossed), on a chat that does not confirm it starts at or below the answer (`fromPage`), and it is a range of
the host's ids (`ClosedRange<Int32>`: it ends at most at `int32Max`). -/
def HistoryWorld.closeOk (w : HistoryWorld) (r : PageRec) (closed : Nat × Nat) : Bool :=
  safeShape r.entry && r.b == bounds r.entry.direction r.entry.count && r.justified.1 ≤ closed.1 &&
    closed.2 ≤ r.justified.2 &&
    (!w.reconciles r.entry.key.peer ||
      match r.cands with
      | some cs => cs.all fun x => !inRange closed x || (r.batch.contains x && r.gone.isSome)
      | none => false) &&
    closed.1 ≤ closed.2 && w.fromPage r closed && closed.2 ≤ int32Max

/-- Where a fill proves its own space from (Postbox's `.Fill`): the start of the range it closes when its page, of
highest id `h`, reaches it; else the page's lowest id (a confirming chat's plan, cut just above a candidate). -/
def provenFrom (page : List Nat) (closed : Nat × Nat) (h : Nat) : Nat :=
  if closed.1 ≤ h then closed.1 else (listMin page).getD h

/-- A fill's own space below its page (Postbox's `holeFillSpaceBelowPage` for `.Fill`): `[f + 1, provenFrom − 1]`, `f`
the higher of the anchor and the newest id stored before the page (below it the space is stored or holed already),
outside the space's holes: nothing between `f` and the page is known (a message a confirming chat's difference still
owes may lie there). A fill over its hole adds nothing. `s` is the store before the page. -/
def fillHoleBelowPage (s : HStore) (page : List Nat) (closed : Nat × Nat) : List (Nat × Nat) :=
  match listMax page with
  | some h => uncovered s.holes (max s.anchor ((listMax s.stored).getD 0) + 1) (provenFrom page closed h - 1)
  | none => []

/-- The page stored (Postbox's `addMessages` for `.Fill`): its ids not stored yet, the hole below it in its own space, the
anchor raised. -/
def HStore.storePage (s : HStore) (page : List Nat) (closed : Nat × Nat) : HStore :=
  ({ s with stored := s.stored ++ page.filter fun i => !s.stored.contains i,
            holes := s.holes ++ fillHoleBelowPage s page closed } : HStore).raised

/-- The newest id a store proves: its newest stored id, or its anchor when that is higher (a fill to the top raises
it to its page's newest, which may be deleted since). -/
def HStore.proven (s : HStore) : Nat := max ((listMax s.stored).getD 0) s.anchor

/-- I-2 (`historyFillHolesKeptBelowNewerStore`, every `.direct` fill): the answer knows nothing above its newest id `t`
(`closed.1 − 1` for an empty answer) of what was made after it. With the newest id the store proves, `n`, risen since
the request went out (above `n₀`, what it proved then: a message stored out of order, another fill's page or its raise
to the top) and above `t + 1`, the part of the close between them, `[t + 1, n − 1]`, is the window whose holes the
close keeps: an id there under no hole is stored already, so nothing delivered in order is holed again. `s` is the
store after the page, before the close. -/
def keptBelowNewer (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : Option (Nat × Nat) :=
  let t := (listMax answer).getD (closed.1 - 1)
  let n := s.proven
  let lo := max (t + 1) closed.1
  let hi := min (n - 1) closed.2
  if n₀ < n && t + 1 < n && lo ≤ hi then some (lo, hi) else none

/-- The holes without `closed`, but for `kept`'s part of it (the close skips the kept window). -/
def closeSkipping (holes : List (Nat × Nat)) (closed : Nat × Nat) : Option (Nat × Nat) → List (Nat × Nat)
  | none => subtractRange holes closed.1 closed.2
  | some (lo, hi) =>
    let below := if closed.1 < lo then subtractRange holes closed.1 (lo - 1) else holes
    if hi < closed.2 then subtractRange below (hi + 1) closed.2 else below

/-- A fill's close (`historyFillStore`): its range closed but for I-2's window, then the anchor raised (Postbox's
`removeHole` raises it). -/
def HStore.closeFill (s : HStore) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : HStore :=
  ({ s with holes := closeSkipping s.holes closed (keptBelowNewer s answer closed n₀) } : HStore).raised

/-- The newest id stored in space `sp` (0 with none). -/
def HStore.newestIn (s : HStore) (m : Nat → List Space) (sp : Space) : Nat :=
  (listMax (s.stored.filter fun i => (m i).contains sp)).getD 0

/-- A thread's own space's fill mark (0 elsewhere: the host reads it for `.everywhere` with a thread id only). -/
def HStore.markIn (s : HStore) (sp : Space) : Nat := match sp with | (some th, 0) => s.markOf th | _ => 0

/-- The newest id space `sp` proves (`historyFillSpaceProvenTop`): its newest stored id, or the highest of the raises
that outlive their pages when higher: the anchor and, in a thread's space, the thread's fill mark (owner, 2026-11-18). -/
def HStore.provenIn (s : HStore) (m : Nat → List Space) (sp : Space) : Nat :=
  max (max (s.newestIn m sp) s.anchor) (s.markIn sp)

/-- The floor of a fill's own space (`holeFillSpaceBelowPage`): the anchor, the space's newest stored id, and, in a
thread's own space, its fill mark. -/
def HStore.fillFloor (s : HStore) (m : Nat → List Space) (sp : Space) : Nat :=
  max (max s.anchor (s.newestIn m sp)) (s.markIn sp)

/-- A fill's other spaces (`.Fill`'s `addHoleBelow(skipping:)`): each id the page stores new above `a + 1` holes
`[a + 1, upper]` in its spaces but the fill's own, `upper` the closed range's `closed.1 − 1` for a main fill, the id's
own `id − 1` otherwise. -/
def HStore.fillOthers (s : HStore) (m : Nat → List Space) (sp : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : HStore :=
  (fresh.filter (a + 1 < ·)).foldl (fun t id => t.addAllIn ((m id).filter (· != sp)) (a + 1)
    (if sp = Space.main then closed.1 - 1 else id - 1)) s

/-- A page stored as a fill of space `sp` (Postbox's `.Fill`): a main fill's main history as `storePage`; any other
fill's ids stored; the fill's other spaces; its own space holed between its floor and the page. -/
def HStore.storePageIn (s : HStore) (m : Nat → List Space) (sp : Space) (page : List Nat) (closed : Nat × Nat) :
    HStore :=
  let fresh := page.filter fun i => !s.stored.contains i
  if sp = Space.main then (s.storePage page closed).fillOthers m sp fresh s.anchor closed
  else
    let below := match listMax page with
      | some h => uncovered (s.holesIn sp) (s.fillFloor m sp + 1) (provenFrom page closed h - 1)
      | none => []
    let s1 := ({ s with stored := s.stored ++ fresh } : HStore).fillOthers m sp fresh s.anchor closed
    (s1.withHolesIn sp (s1.holesIn sp ++ below)).raised

/-- I-2 in space `sp`: `keptBelowNewer` with the space's proven newest id. -/
def keptBelowNewerIn (s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) : Option (Nat × Nat) :=
  let t := (listMax answer).getD (closed.1 - 1)
  let n := s.provenIn m sp
  let lo := max (t + 1) closed.1
  let hi := min (n - 1) closed.2
  if n₀ < n && t + 1 < n && lo ≤ hi then some (lo, hi) else none

/-- A fill's close: a main fill's is `closeFill`, and every tag loses what the main history's close takes (the closed
range but the main history's holes I-2 keeps: Postbox removes it everywhere); any other fill closes its own space but
for its own kept window. -/
def HStore.closeFillIn (s : HStore) (m : Nat → List Space) (sp : Space) (answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) : HStore :=
  if sp = Space.main then
    (uncovered (clipTo s.holes (keptBelowNewer s answer closed n₀)) closed.1 closed.2).foldl
      (fun t p => t.removeTags p.1 p.2) (s.closeFill answer closed n₀)
  else s.withHolesIn sp (closeSkipping (s.holesIn sp) closed (keptBelowNewerIn s m sp answer closed n₀))

/-- A channel thread's fill mark after its fill (`raiseHistoryThreadFillMark`, Postbox's
`raiseMessageHistoryThreadFillMark`): raised to the answer's newest id `top` when that is at most the top of what the
close took (`closedParts`) and every id above the thread's floor (the higher of its mark and the anchor) up to `top` was
closed or is under a hole of the thread; never lowered. -/
def HStore.raiseMark (s : HStore) (th : Nat) (closedParts : List (Nat × Nat)) (top : Nat) : HStore :=
  let floor := max (s.markOf th) s.anchor
  if floor < top && closedParts.any (fun p => top ≤ p.2) &&
      uncovered (closedParts ++ s.holesIn (some th, 0)) (floor + 1) top == [] then
    { s with marks := (th, top) :: s.marks.filter (·.1 != th) }
  else s

/-- After a channel thread's fill of its own space (`.everywhere`): its mark raised over what the close took (`s` the
store before the close, `s'` after). -/
def HStore.markAfter (s' s : HStore) (m : Nat → List Space) (sp : Space) (channel : Bool) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : HStore :=
  match sp, listMax answer with
  | (some th, 0), some top =>
    if channel then
      s'.raiseMark th (uncovered (clipTo (s.holesIn sp) (keptBelowNewerIn s m sp answer closed n₀)) closed.1 closed.2) top
    else s'
  | _, _ => s'

/-- A guarded commit's store in every space: the page stored as a fill of `sp`, the gone deleted, the close, a channel
thread's mark. A main fill's main history is `commitStore`'s. -/
def commitStoreIn (m : Nat → List Space) (sp : Space) (channel : Bool) (s : HStore) (page gone answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : HStore :=
  let s1 := s.storePageIn m sp page closed
  let s2 := { s1 with stored := s1.stored.filter fun i => !gone.contains i,
                      unverified := s1.unverified.filter fun i => !gone.contains i }
  (s2.closeFillIn m sp answer closed n₀).markAfter s2 m sp channel answer closed n₀

/-- A guarded commit's store (`historyFillStore` after `syncCoreHistoryCommit`'s guard): the page stored, then the gone
deleted (a deleted message's unverified tag goes with it, as in Postbox), then the close over the answer. -/
def commitStore (s : HStore) (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : HStore :=
  let s1 := s.storePage page closed
  let s2 := { s1 with stored := s1.stored.filter fun i => !gone.contains i,
                      unverified := s1.unverified.filter fun i => !gone.contains i }
  s2.closeFill answer closed n₀

/-- The fill-to-top raise (`historyFillStore`, `raiseHistoryAnchor(… to: maxId)`): a channel's main fill whose page
justifies a range up to the top raises the anchor to its answer's newest id, raise only. -/
def HStore.raiseTo (s : HStore) (answer : List Nat) : HStore :=
  match listMax answer with
  | some t => { s with synced := some (max s.anchor t) }
  | none => s

/-- The host's guard on a page sent before a gap: on a chat that does not confirm (a channel, whose gap invalidates it:
every message the page writes is below the channel's `invalidatedPts` and revalidated, or was fetched after the gap's
snapshot and holds nothing it hid), a range its page justifies, as `closeOk` reads it, that ends
below the store's next id when the page was answered (every id made since is at or above it; the Swift host's: the
range ends at or below an id that existed when the request went out, the highest stored or the page's highest), and
starts at or below the answer (`fromPage`). -/
def HistoryWorld.staleCloseOk (w : HistoryWorld) (r : PageRec) (closed : Nat × Nat) : Bool :=
  !w.reconciles r.entry.key.peer && safeShape r.entry && r.b == bounds r.entry.direction r.entry.count &&
    r.justified.1 ≤ closed.1 && closed.2 ≤ r.justified.2 && closed.1 ≤ closed.2 && closed.2 < r.next &&
    w.fromPage r closed

/-- The main history's holes in `[lo, hi]` added in every other space (the host's `raiseHistoryAnchorOverMainHoles`):
an anchor raised on the main history's word alone passes them, and every space shares the anchor. -/
def HStore.copyMainHoles (s : HStore) (lo hi : Nat) : HStore :=
  (clipTo s.holes (some (lo, hi))).foldl (fun t h => t.addOthersEvery h.1 h.2) s

/-- The fill-to-top raise of a chat that does not confirm (a channel; `historyFillStore`): a main fill whose page
justifies a range up to the top raises the anchor to the newest id it stored, `page` (its answer's ids not deleted
since), never past one deleted since; every main hole it passes goes into every other space first. -/
def HistoryWorld.fillToTop (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) : HStore :=
  if !w.reconciles r.entry.key.peer && r.entry.sp == Space.main && r.justified.2 == topId then
    match listMax page with
    | some n => (s.copyMainHoles (s.anchor + 1) n).raiseTo page
    | none => s
  else s

/-- A revalidation's store (M5b): the page stored (its ids not deleted since; the host's `addMessages(.Random)`, so R2
holes `[a + 1, id − 1]` below each new one, `a` the anchor), the confirmation's gone deleted, and the ids it vouches
for settled: the page's, and the ones its confirmation found the server still has, still stored. -/
def validateStore (s : HStore) (page gone found : List Nat) : HStore :=
  let fresh := page.filter fun i => !s.stored.contains i
  { s with stored := (s.stored.filter fun i => !gone.contains i) ++ fresh,
           holes := s.holes ++ uncovered s.holes (s.anchor + 1) ((listMax fresh).getD 0 - 1),
           unverified := s.unverified.filter fun i => !page.contains i && !found.contains i && !gone.contains i }

/-- A revalidation's store in every space: `validateStore`'s, and R2 below each new id in its thread and tags. -/
def validateStoreAll (m : Nat → List Space) (s : HStore) (page gone found : List Nat) : HStore :=
  (page.filter fun i => !s.stored.contains i).foldl
    (fun t id => t.addAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1)) (validateStore s page gone found)

/-- A stale page's store in every space: the page stored as a fill of `sp`, its ids unverified, the close, a channel
thread's mark. -/
def staleStoreIn (m : Nat → List Space) (sp : Space) (channel : Bool) (s : HStore) (page ids answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : HStore :=
  let s1 := s.storePageIn m sp page closed
  let s2 := ({ s1 with unverified := s1.unverified ++ ids } : HStore)
  (s2.closeFillIn m sp answer closed n₀).markAfter s2 m sp channel answer closed n₀

/-- A stale page's store: its ids not deleted since stored and unverified (the Swift host's: below the
channel's `invalidatedPts`, so revalidated when shown), then the close over the answer. -/
def staleStore (s : HStore) (page ids answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : HStore :=
  let s1 := s.storePage page closed
  ({ s1 with unverified := s1.unverified ++ ids } : HStore).closeFill answer closed n₀

/-- The host's commit, guarded by what it observed itself: a page sent before a gap writes nothing (H-d) and is asked
again after the backoff (`raced`), unless `staleCloseOk` lets it write, its ids unverified; otherwise its
ids not deleted since are stored (D2), what its own confirmation answer found gone is deleted, and the plan's range
leaves the holes when the guard holds (`closeOk`). -/
def HistoryWorld.commit (w : HistoryWorld) (token : Token) (plan : Plan Token) : HistoryWorld :=
  match plan.content.bind w.record? with
  | none => { w with inbox := w.inbox ++ [History.Input.committed token .guarded] }
  | some r =>
    let answered := w.answered.filter (·.token != r.token)
    if r.entry.shape.validates then
      -- A revalidation: after a gap since it was sent it writes nothing; otherwise it stores its page, deletes what its
      -- confirmation found gone and settles what it vouches for; it closes no hole.
      if r.gaps != w.gaps then
        { w with answered, inbox := w.inbox ++ [History.Input.committed token .raced] }
      else
        let peer := r.entry.key.peer
        let s := w.store peer
        let gone := r.gone.getD []
        let page := r.ids.filter fun i => !w.deleted.contains (peer, i)
        let found := (r.found.getD []).filter fun i => !w.deleted.contains (peer, i) && s.stored.contains i && !gone.contains i
        let w' := w.writeStore peer (validateStoreAll w.spacesOf s page gone found)
        { w' with answered, inbox := w.inbox ++ [History.Input.committed token .applied] }
    else if r.gaps != w.gaps then
      if w.staleCloseOk r plan.closed then
        let peer := r.entry.key.peer
        let page := r.ids.filter fun i => !w.deleted.contains (peer, i)
        let w' := w.writeStore peer (w.fillToTop r page
          (staleStoreIn w.spacesOf r.entry.sp (!w.reconciles peer) (w.store peer) page page r.ids plan.closed r.newest))
        { w' with answered, inbox := w.inbox ++ [History.Input.committed token .applied] }
      else
        { w with answered, inbox := w.inbox ++ [History.Input.committed token .raced] }
    else if w.closeOk r plan.closed then
      let peer := r.entry.key.peer
      let page := r.ids.filter fun i => !w.deleted.contains (peer, i)
      let w' := w.writeStore peer (w.fillToTop r page
        (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles peer) (w.store peer) page (r.gone.getD []) r.ids plan.closed r.newest))
      { w' with answered, inbox := w.inbox ++ [History.Input.committed token .applied] }
    else
      -- The host's guard (`syncCoreHistoryCommit`) writes nothing for a plan its page does not justify.
      { w with answered, inbox := w.inbox ++ [History.Input.committed token .guarded] }

def HistoryWorld.performEffect (w : HistoryWorld) : History.Effect Token → HistoryWorld
  | .send token entry b =>
    { w with requests := w.requests ++ [(token, entry, b, w.gaps)],
             sentNewest := (token, (w.store entry.key.peer).provenIn w.spacesOf entry.sp) :: w.sentNewest }
  | .readCandidates token entry closed _ content =>
    match content.bind w.record? with
    | some r =>
      -- The host reads over what the page justifies, and keeps them with the page.
      let s := w.store r.entry.key.peer
      let cands := s.stored.filter fun i => (w.spacesOf i).contains r.entry.sp && inRange r.justified i && !r.ids.contains i
      let w' := w.setRecord { r with cands := some cands }
      { w' with inbox := w.inbox ++ [.candidates token (cands.filter (inRange closed))] }
    | none => { w with inbox := w.inbox ++ [.candidates token []] }
  | .confirm token entry batch content =>
    let w' := match content.bind w.record? with
      | some r => w.setRecord { r with batch, gone := none }
      | none => w
    { w' with confirms := w.confirms ++ [(token, content, entry.key.peer, batch)] }
  | .commit token plan => w.commit token plan
  | .startTimer token _ => { w with timers := w.timers ++ [token] }
  | .cancel token =>
    { w with requests := w.requests.filter (·.1 != token), confirms := w.confirms.filter (·.1 != token),
             inbox := w.inbox.filter fun i => match i with
               | .answered t _ | .candidates t _ | .confirmed t _ | .confirmFailed t _ => t != token
               | _ => true }

def HistoryWorld.killed (w : HistoryWorld) : HistoryWorld :=
  { w with core := none, effects := [], requests := [], answered := [], confirms := [], inbox := [], timers := [] }

def HistoryWorld.launched (w : HistoryWorld) : HistoryWorld := { w with core := some History.initial }

/-- The wanted entries the host fed (the view's first holes it has shown). -/
def HistoryWorld.wanted (w : HistoryWorld) : List Entry :=
  ((w.core.map (·.wanted)).getD []).filterMap fun (src, e) => if src == .view then some e else none

/-- The links' wants the host fed (the thread opener's). -/
def HistoryWorld.openers (w : HistoryWorld) : List Entry :=
  ((w.core.map (·.wanted)).getD []).filterMap fun (src, e) => if src == .opener then some e else none

/-- The revalidation batches the host fed (M5b). -/
def HistoryWorld.validations (w : HistoryWorld) : List Entry :=
  ((w.core.map (·.wanted)).getD []).filterMap fun (src, e) => if src == .validation then some e else none

inductive HChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | confirmAnswer (i : Nat)
  | confirmFail (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  /-- The host feeds a viewed space's first hole, or drops a want the views no longer show. -/
  | want (peer : Nat) (sp : Space)
  | unwant
  /-- The host feeds a viewed channel's revalidation batch, or drops one (M5b). -/
  | validate (peer : Nat)
  | unvalidate
  /-- The environment. -/
  | viewOn (peer : Nat) (sp : Space)
  | viewOff (peer : Nat) (sp : Space)
  | newMessage (peer : Nat)
  /-- A push of `more + 1` new messages of one chat, stored as one batch (the replay merges one update group's adds,
  `StateReplayBatching`): in order when the chat owes nothing, else owed. -/
  | newMessages (peer more : Nat)
  | delete (peer id : Nat)
  /-- A gap over `[lo, hi]`: the server drops `drop` there, the store does not hear of it. -/
  | gap (peer lo hi : Nat) (drop : List Nat)
  /-- A channel's message the store does not hear of: the server makes it, the channel's difference owes it (F-1). -/
  | missed (peer : Nat)
  /-- Another fill stores a server message: a thread's, the pinned list's, a reply target's (F-1). -/
  | foreignWrite (peer id : Nat)
  /-- A channel's too-long answer: the server dropped `drop` meanwhile; the host stores the newest messages and adds the
  hole from its anchor (F-1). -/
  | tooLong (peer : Nat) (drop : List Nat)
  /-- The account reset of a confirming chat with an answer older than the store, `top` its top: another writer moved the
  account past it and the core path keeps the newer pts, so every server id above the top is stored or owed. -/
  | resetPast (peer top : Nat)
  /-- The same reset when the answer's dialog lists no top: the server had nothing when it answered, so every server id
  is stored or owed. -/
  | resetPastNoTop (peer : Nat)
  /-- A channel's account reset (`differenceTooLong`), `how` it meets the channel. -/
  | channelReset (peer : Nat) (how : ChannelResetHow)
  /-- The channel's difference (or the account's) delivers the lowest `more + 1` ids it owes in order, one batch (R3: a
  page, the replay's merged adds): those the server still has. -/
  | deliverOwed (peer more : Nat)
  /-- A link opened (a comment link, the thread opener): a fill of space `sp` around the server's `id`, wanted as the
  opener's; and the opener's want withdrawn when its fill ended. -/
  | link (peer : Nat) (sp : Space) (id : Nat)
  | unlink
  /-- A dialog's top written: a chat-list page's, the pinned chats' or a folder's (the server's newest message of the
  chat). -/
  | dialogTop (peer : Nat)
  deriving DecidableEq, Repr, Inhabited

def HChoice.quiescent : HChoice → Bool
  | .perform _ | .answer _ | .confirmAnswer _ | .deliver _ | .fire _ | .want _ _ | .unwant | .validate _ | .unvalidate
    | .deliverOwed _ _ | .unlink => true
  | _ => false

def HistoryWorld.next (w : HistoryWorld) : HChoice → Option HistoryWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun (token, entry, b, sentGaps) =>
    let ids := pageOf (w.serverIn entry.key.peer entry.sp) entry.direction b
    let total := serverTotal (w.serverIn entry.key.peer entry.sp)
    let offset := serverOffset (w.serverIn entry.key.peer entry.sp) entry.direction
    { w with requests := w.requests.eraseIdx i,
             answered := w.answered ++ [{ token, gaps := sentGaps, entry, b, ids, total, offset, next := w.nextId,
                                          newest := (w.sentNewest.lookup token).getD 0 }],
             inbox := w.inbox ++ [.answered token (.page token ids total offset false)] }
  | .fail i => w.requests[i]?.map fun (token, _, _, _) =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered token (.failed .transient)] }
  | .confirmAnswer i => w.confirms[i]?.map fun (token, content, peer, batch) =>
    -- The server's answer over the page's chat: the asked ids it no longer has, of those the store holds.
    let chat := ((content.bind w.record?).map (·.entry.key.peer)).getD peer
    let gone := batch.filter fun id => !(w.serverIds chat).contains id && (w.store chat).stored.contains id
    let found := batch.filter fun id => (w.serverIds chat).contains id
    let w' := match content.bind w.record? with
      | some r => w.setRecord { r with batch, gone := some gone, found := some found }
      | none => w
    { w' with confirms := w.confirms.eraseIdx i, inbox := w.inbox ++ [.confirmed token gone] }
  | .confirmFail i => w.confirms[i]?.map fun (token, _, _, _) =>
    { w with confirms := w.confirms.eraseIdx i, inbox := w.inbox ++ [.confirmFailed token .transient] }
  | .deliver i => if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .want peer sp =>
    if w.core.isSome && w.viewing.contains (peer, sp) then
      (w.firstHole peer sp).bind fun e => if w.wanted.contains e then none else some (w.feed (.wanted .view e))
    else none
  | .unwant =>
    (w.wanted.find? fun e => !(w.viewing.contains (e.key.peer, e.sp) && w.firstHole e.key.peer e.sp == some e)).map fun e =>
      w.feed (.unwanted .view e)
  | .validate peer =>
    if w.core.isSome && w.viewing.contains (peer, Space.main) then
      (w.validationEntry peer).bind fun e => if w.validations.contains e then none else some (w.feed (.wanted .validation e))
    else none
  | .unvalidate => w.validations.head?.map fun e => w.feed (.unwanted .validation e)
  | .viewOn peer sp => if w.viewing.contains (peer, sp) || (w.chat? peer).isNone || !sp.valid then none
    else some { w with viewing := (peer, sp) :: w.viewing }
  | .viewOff peer sp =>
    if w.viewing.contains (peer, sp) then some { w with viewing := w.viewing.filter (· != (peer, sp)) } else none
  | .newMessage peer => (w.chat? peer).bind fun c =>
    let id := w.nextId
    let s := w.store peer
    let chats := w.chats.map (fun d => if d.peer == peer then { d with server := c.server ++ [id] } else d)
    -- Message ids are the host's `Int32`s: none above `topId`.
    if decide (id ≤ topId) then
      if s.behind.isEmpty then
        -- R3: delivered in order.
        let w' := w.writeStore peer (s.deliverAll w.spacesOf [id])
        some { w' with chats, nextId := w.nextId + 1 }
      else
        -- R5: a push while the channel is behind waits for its difference: owed, not stored.
        let w' := w.setStore peer { s with behind := s.behind ++ [id] }
        some { w' with chats, nextId := w.nextId + 1 }
    else none
  | .newMessages peer more => (w.chat? peer).bind fun c =>
    let ids := List.range' w.nextId (more + 1)
    let s := w.store peer
    let chats := w.chats.map (fun d => if d.peer == peer then { d with server := c.server ++ ids } else d)
    if decide (w.nextId + more ≤ topId) then
      if s.behind.isEmpty then
        -- R3: the batch delivered in order (`deliverAll`: its threads lose their holes over all of it).
        let w' := w.writeStore peer (s.deliverAll w.spacesOf ids)
        some { w' with chats, nextId := w.nextId + (more + 1) }
      else
        -- R5: owed, not stored, every message of it.
        let w' := w.setStore peer { s with behind := s.behind ++ ids }
        some { w' with chats, nextId := w.nextId + (more + 1) }
    else none
  | .delete peer id =>
    if (w.serverIds peer).contains id then
      let s := w.store peer
      let w' := w.writeStore peer { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) }
      some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (· != id) } else d),
                     deleted := (peer, id) :: w.deleted }
    else none
  | .gap peer lo hi drop =>
    (w.chat? peer).bind fun c =>
      if 1 ≤ lo && lo ≤ hi && hi ≤ topId && drop.all (fun i => lo ≤ i && i ≤ hi) then
        let s := w.store peer
        let unverified := if c.reconciles then s.unverified
          else s.unverified ++ s.stored.filter fun i => lo ≤ i && i ≤ hi
        -- A confirming chat's gap is the account's, a reset (R4): without an anchor it holes every space from 1 up to its
        -- top, and the owed ids it passes come in no order any more (with one, `gapped` moves the anchor past them).
        let fresh := c.reconciles && s.synced.isNone
        let behind := if fresh then s.behind.filter (hi < ·) else s.behind
        let w' := w.writeStore peer (({ s with unverified, behind } : HStore).gappedAll (if fresh then 1 else lo) hi w.nextId)
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d),
                       gaps := w.gaps + 1 }
      else none
  | .missed peer =>
    (w.chat? peer).bind fun c =>
      if decide (w.nextId ≤ topId) then
        let id := w.nextId
        let s := w.store peer
        let w' := w.setStore peer { s with behind := s.behind ++ [id] }
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := c.server ++ [id] } else d),
                       nextId := w.nextId + 1 }
      else none
  | .foreignWrite peer id =>
    if (w.serverIds peer).contains id && !(w.store peer).stored.contains id then
      some (w.writeStore peer ((w.store peer).storeOutAll w.spacesOf id))
    else none
  | .tooLong peer drop =>
    (w.chat? peer).bind fun c =>
      if !c.reconciles then
        let server := c.server.filter (!drop.contains ·)
        let w' := w.writeStore peer (tooLongStoreAll w.spacesOf (w.store peer) server)
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d),
                       gaps := w.gaps + 1 }
      else
        -- A confirming chat's gap is the account's: the account reset writes it.
        let server := c.server.filter (!drop.contains ·)
        let w' := w.writeStore peer (accountResetStoreAll w.spacesOf (w.store peer) server)
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d),
                       gaps := w.gaps + 1 }
  | .resetPast peer top =>
    (w.chat? peer).bind fun c =>
      let s := w.store peer
      if c.reconciles && c.server.contains top && c.server.all (fun i => decide (i ≤ top) || s.stored.contains i || s.behind.contains i) then
        -- The core path's reset bumps every peer's gap epoch (`chatListResetEpoch`): a page sent before it closes nothing.
        let w' := w.writeStore peer (accountResetPastStoreAll w.spacesOf s top)
        some { w' with gaps := w.gaps + 1 }
      else none
  | .resetPastNoTop peer =>
    (w.chat? peer).bind fun c =>
      let s := w.store peer
      if c.reconciles && c.server.all (fun i => s.stored.contains i || s.behind.contains i) then
        let w' := w.writeStore peer (accountResetPastNoTopAll s)
        some { w' with gaps := w.gaps + 1 }
      else none
  | .channelReset peer how =>
    (w.chat? peer).bind fun c =>
      let s := w.store peer
      if !c.reconciles && channelResetEnabled c.server s how then
        let w' := w.writeStore peer (channelResetStoreAll w.spacesOf s how)
        some { w' with gaps := w.gaps + 1 }
      else none
  | .deliverOwed peer more =>
    (w.chat? peer).bind fun c =>
      let s := w.store peer
      match s.behind with
      | [] => none
      | b :: rest =>
        some (w.writeStore peer (({ s with behind := (b :: rest).drop (more + 1) } : HStore).deliverAll w.spacesOf
          (((b :: rest).take (more + 1)).filter c.server.contains)))
  | .link peer sp id =>
    if w.core.isSome && sp.valid && (w.serverIn peer sp).contains id then
      let e := w.linkEntry peer sp id
      if w.openers.contains e then none else some (w.feed (.wanted .opener e))
    else none
  | .unlink => w.openers.head?.map fun e => w.feed (.unwanted .opener e)
  | .dialogTop peer => (w.chat? peer).bind fun c =>
    (listMax c.server).map fun top => w.writeStore peer ((w.store peer).dialogTopAll w.spacesOf c.reconciles top)

/-- The worlds history reaches: a fresh login (every chat a hole, the servers' ids ascending, positive, below
`topId` and the next id), then any step, a kill or a launch of the app's core (which only a stopped core takes, as
M3's `launch`). -/
inductive HReachable : HistoryWorld → Prop
  | initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces)) : (chats.map (·.peer)).Nodup →
      0 < nextId → (∀ c ∈ chats, c.server.Pairwise (· < ·) ∧ ∀ i ∈ c.server, 0 < i ∧ i < nextId ∧ i ≤ topId) →
      HReachable { chats, nextId, stores := [], spaces }
  | step : HReachable w → w.next c = some w' → HReachable w'
  | kill : HReachable w → HReachable w.killed
  | launch : HReachable w → w.core = none → HReachable w.launched

/-- The spaces G is judged in: the main history, every tag's, every thread a message lies in. -/
def HistoryWorld.knownSpaces (w : HistoryWorld) : List Space :=
  Space.main :: (tagSpaces ++ w.spaces.filterMap fun e => e.2.thread.map fun th => ((some th, 0) : Space))

/-- History agrees with the server, G (no hidden gap, the no-hidden-gap design's Goal 2), in every space: every server id
of a space that a chat's store neither stores nor holes there is above every id it stores in the space, so no view shows
messages on both sides of a missing one; and, outside its main holes and unverified ids, every id it stores is the
server's. Ids the channel's difference owes excuse nothing. -/
def HistoryAgrees.b (w : HistoryWorld) : Bool :=
  w.chats.all fun c =>
    let s := w.store c.peer
    (w.knownSpaces.all fun sp =>
      let storedIn := s.stored.filter fun j => (w.spacesOf j).contains sp
      (w.serverIn c.peer sp).all fun i => s.stored.contains i || s.inHoleIn sp i || storedIn.all (· < i)) &&
      (s.stored.all fun i => s.inHole i || s.unverified.contains i || c.server.contains i)

/-- Every viewed space is synced: no hole left in it. -/
def HistorySynced.b (w : HistoryWorld) : Bool := w.viewing.all fun v => ((w.store v.1).holesIn v.2).isEmpty

/-! ### What an open view shows (R6, Task 4)

A view of a chat's space at the bottom (Postbox's `MessageHistoryView`, the chat's history list): opened, it shows the
space's stored ids above its highest hole; after every move it keeps what it showed that the store still holds and
shows every other id of its space the store holds that no missing message separates from what it kept
(`HistoryViewHoldBack`); with nothing left to keep it is opened again (`ChatHistoryListNode.applyHole`). -/

/-- What a view of space `sp` opened at the bottom shows (`sampleHoleRanges` from the upper bound): the space's stored
ids above its highest hole, none when a hole lies above the newest. -/
def HStore.openedIn (s : HStore) (m : Nat → List Space) (sp : Space) : List Nat :=
  let floor := ((s.holesIn sp).map (·.2)).foldl max 0
  (s.stored.filter fun i => (m i).contains sp && decide (floor < i)).mergeSort (· ≤ ·)

/-- Whether a hole id of space `sp` that the store does not hold lies strictly between `a` and `b`: a message the view
cannot show (Postbox's missing ids: the space's hole ids but its entries). -/
def HStore.missingBetween (s : HStore) (sp : Space) (a b : Nat) : Bool :=
  (List.range' (a + 1) (b - a - 1)).any fun i => s.inHoleIn sp i && !s.stored.contains i

/-- Whether a view that kept the block `[lo, hi]` holds `x` back (`HistoryViewHoldBack.holdsBack`): a missing message
strictly between them. An id at the block's edge shows, under a hole of its own too. -/
def HStore.holdsBack (s : HStore) (sp : Space) (lo hi x : Nat) : Bool :=
  (decide (hi < x) && s.missingBetween sp hi x) || (decide (x < lo) && s.missingBetween sp x lo)

/-- A view of space `sp` after a move, from what it showed (`old`): what it kept that the store still holds, and every
other id of the space the store holds that is not held back from that block; opened again with nothing kept. -/
def HStore.viewAfter (s : HStore) (m : Nat → List Space) (sp : Space) (old : List Nat) : List Nat :=
  let inSp := s.stored.filter fun i => (m i).contains sp
  let kept := old.filter inSp.contains
  match listMin kept, listMax kept with
  | some lo, some hi => (inSp.filter fun i => !s.holdsBack sp lo hi i).mergeSort (· ≤ ·)
  | _, _ => s.openedIn m sp

/-- Every view of `h` after a move, from what each showed before (`shown`): a new view opens, a closed one goes. -/
def HistoryWorld.updateViews (h : HistoryWorld) (shown : List ((Nat × Space) × List Nat)) :
    List ((Nat × Space) × List Nat) :=
  h.viewing.map fun v => (v, (h.store v.1).viewAfter h.spacesOf v.2 ((shown.lookup v).getD []))

/-- The history world with what each open view shows (R6). Its moves are the history world's, each followed by every
view's update; what the views show steers no move. -/
structure HViewWorld where
  h : HistoryWorld
  shown : List ((Nat × Space) × List Nat) := []
  deriving Repr, Inhabited

def HViewWorld.next (w : HViewWorld) (c : HChoice) : Option HViewWorld :=
  (w.h.next c).map fun h => { h, shown := h.updateViews w.shown }

/-- The view world's runs: the history world's (`HReachable`), every move followed by the views' update. -/
inductive HVReachable : HViewWorld → Prop
  | initial (chats : List HChat) (nextId : Nat) (spaces : List (Nat × MsgSpaces)) : (chats.map (·.peer)).Nodup →
      0 < nextId → (∀ c ∈ chats, c.server.Pairwise (· < ·) ∧ ∀ i ∈ c.server, 0 < i ∧ i < nextId ∧ i ≤ topId) →
      HVReachable { h := { chats, nextId, stores := [], spaces } }
  | step : HVReachable w → w.next c = some w' → HVReachable w'
  | kill : HVReachable w → HVReachable { w with h := w.h.killed }
  | launch : HVReachable w → w.h.core = none → HVReachable { w with h := w.h.launched }

/-- G of every open view (R6): it shows ids the store holds in its space, and no server id of the space between two ids
it shows is left out. -/
def HViewWorld.viewsOkB (w : HViewWorld) : Bool :=
  w.shown.all fun e =>
    let s := w.h.store e.1.1
    (e.2.all fun i => s.stored.contains i && (w.h.spacesOf i).contains e.1.2) &&
      match listMin e.2, listMax e.2 with
      | some lo, some hi =>
        (w.h.serverIn e.1.1 e.1.2).all fun i => !(decide (lo < i) && decide (i < hi)) || e.2.contains i
      | _, _ => true

end Model

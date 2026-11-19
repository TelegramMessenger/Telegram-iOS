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

structure HStore where
  stored : List Nat := []
  holes : List (Nat × Nat) := [(1, topId)]
  unverified : List Nat := []
  /-- The newest id known to have no gap below it on a channel (Swift's `synchronizedUntilMessageId`): set by in-order
  delivery and by the too-long answer, never by a fill. -/
  synced : Option Nat := none
  /-- The ids the channel's difference still owes the store: made on the server while it was behind. -/
  behind : List Nat := []
  deriving DecidableEq, Repr, Inhabited

def HStore.inHole (s : HStore) (id : Nat) : Bool := s.holes.any fun h => h.1 ≤ id && id ≤ h.2

/-- `holes` without `[a, b]`. -/
def subtractRange (holes : List (Nat × Nat)) (a b : Nat) : List (Nat × Nat) :=
  holes.flatMap fun h =>
    if h.2 < a || b < h.1 then [h]
    else (if h.1 < a then [(h.1, a - 1)] else []) ++ (if b < h.2 then [(b + 1, h.2)] else [])

/-- The page size of the world's views (the page size decides nothing). -/
def hCount : Nat := 2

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
  viewing : List Nat := []
  deriving DecidableEq, Repr, Inhabited

def HistoryWorld.store (w : HistoryWorld) (peer : Nat) : HStore := ((w.stores.find? (·.1 == peer)).map (·.2)).getD {}

def HistoryWorld.setStore (w : HistoryWorld) (peer : Nat) (s : HStore) : HistoryWorld :=
  { w with stores := (peer, s) :: w.stores.filter (·.1 != peer) }

def HistoryWorld.chat? (w : HistoryWorld) (peer : Nat) : Option HChat := w.chats.find? (·.peer == peer)

def HistoryWorld.serverIds (w : HistoryWorld) (peer : Nat) : List Nat := ((w.chat? peer).map (·.server)).getD []

/-- The view's first hole of `peer`'s chat: its highest, asked downward to 1. -/
def HistoryWorld.firstHole (w : HistoryWorld) (peer : Nat) : Option Entry :=
  let holes := (w.store peer).holes
  match holes.foldl (fun (b : Option (Nat × Nat)) h => match b with
      | some x => if x.2 < h.2 then some h else some x
      | none => some h) none with
  | some h =>
    some { key := { peer, thread := none, space := 0 }, direction := .range h.2 1, count := hCount,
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
stored, the hole, every stored message unverified (the channel's `invalidatedPts` moves to the answer's pts), the anchor
at the server's top, nothing owed. -/
def tooLongStore (s : HStore) (server : List Nat) : HStore :=
  { s with stored := s.stored ++ (server.reverse.take hCount).filter fun i => !s.stored.contains i,
           holes := s.holes ++ (tooLongHole s.synced server).toList,
           unverified := s.unverified ++ s.stored,
           synced := (listMax server).or s.synced,
           behind := [] }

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

/-- The host's guard on a plan's closed range: its page justifies it, on a chat that confirms every candidate the host
read inside it was asked and answered, and it is a range (a crossed one closes nothing, as Swift's `ClosedRange`
cannot be crossed). -/
def HistoryWorld.closeOk (w : HistoryWorld) (r : PageRec) (closed : Nat × Nat) : Bool :=
  safeShape r.entry && r.b == bounds r.entry.direction r.entry.count && r.justified.1 ≤ closed.1 &&
    closed.2 ≤ r.justified.2 &&
    (!w.reconciles r.entry.key.peer ||
      match r.cands with
      | some cs => cs.all fun x => !inRange closed x || (r.batch.contains x && r.gone.isSome)
      | none => false) &&
    closed.1 ≤ closed.2

/-- A commit's store: the page stored, the gone deleted (a deleted message's unverified tag goes with it, as in Postbox),
the range closed when the guard holds. -/
def commitStore (s : HStore) (page gone : List Nat) (ok : Bool) (closed : Nat × Nat) : HStore := { s with stored := (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i, holes := if ok then subtractRange s.holes closed.1 closed.2 else s.holes, unverified := s.unverified.filter fun i => !gone.contains i }

/-- The host's guard on a page sent before a gap: on a chat that does not confirm (a channel, whose gap invalidates it:
every message the page writes is below the channel's `invalidatedPts` and revalidated, or was fetched after the gap's
snapshot and holds nothing it hid), a range its page justifies, as `closeOk` reads it, that ends
below the store's next id when the page was answered (every id made since is at or above it; the Swift host's: the
range ends at or below an id that existed when the request went out, the highest stored or the page's highest). -/
def HistoryWorld.staleCloseOk (w : HistoryWorld) (r : PageRec) (closed : Nat × Nat) : Bool :=
  !w.reconciles r.entry.key.peer && safeShape r.entry && r.b == bounds r.entry.direction r.entry.count &&
    r.justified.1 ≤ closed.1 && closed.2 ≤ r.justified.2 && closed.1 ≤ closed.2 && closed.2 < r.next

/-- A revalidation's store (M5b): the page stored (its ids not deleted since), the confirmation's gone deleted, and the
ids it vouches for settled: the page's, and the ones its confirmation found the server still has, still stored. -/
def validateStore (s : HStore) (page gone found : List Nat) : HStore := { s with stored := (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i, unverified := s.unverified.filter fun i => !page.contains i && !found.contains i && !gone.contains i }

/-- A stale page's store: its ids not deleted since stored and unverified (the Swift host's: below the
channel's `invalidatedPts`, so revalidated when shown), the range closed. -/
def staleStore (s : HStore) (page ids : List Nat) (closed : Nat × Nat) : HStore := { s with stored := s.stored ++ page.filter fun i => !s.stored.contains i, holes := subtractRange s.holes closed.1 closed.2, unverified := s.unverified ++ ids }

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
        let w' := w.setStore peer (validateStore s page gone found)
        { w' with answered, inbox := w.inbox ++ [History.Input.committed token .applied] }
    else if r.gaps != w.gaps then
      if w.staleCloseOk r plan.closed then
        let peer := r.entry.key.peer
        let page := r.ids.filter fun i => !w.deleted.contains (peer, i)
        let w' := w.setStore peer (staleStore (w.store peer) page page plan.closed)
        { w' with answered, inbox := w.inbox ++ [History.Input.committed token .applied] }
      else
        { w with answered, inbox := w.inbox ++ [History.Input.committed token .raced] }
    else
      let peer := r.entry.key.peer
      let page := r.ids.filter fun i => !w.deleted.contains (peer, i)
      let ok := w.closeOk r plan.closed
      let result : CommitResult := if ok then .applied else .guarded
      let w' := w.setStore peer (commitStore (w.store peer) page (r.gone.getD []) ok plan.closed)
      { w' with answered, inbox := w.inbox ++ [History.Input.committed token result] }

def HistoryWorld.performEffect (w : HistoryWorld) : History.Effect Token → HistoryWorld
  | .send token entry b => { w with requests := w.requests ++ [(token, entry, b, w.gaps)] }
  | .readCandidates token entry closed _ content =>
    match content.bind w.record? with
    | some r =>
      -- The host reads over what the page justifies, and keeps them with the page.
      let s := w.store r.entry.key.peer
      let cands := s.stored.filter fun i => inRange r.justified i && !r.ids.contains i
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
  /-- The host feeds a viewed chat's first hole, or drops a want the views no longer show. -/
  | want (peer : Nat)
  | unwant
  /-- The host feeds a viewed channel's revalidation batch, or drops one (M5b). -/
  | validate (peer : Nat)
  | unvalidate
  /-- The environment. -/
  | viewOn (peer : Nat)
  | viewOff (peer : Nat)
  | newMessage (peer : Nat)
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
  deriving DecidableEq, Repr, Inhabited

def HChoice.quiescent : HChoice → Bool
  | .perform _ | .answer _ | .confirmAnswer _ | .deliver _ | .fire _ | .want _ | .unwant | .validate _ | .unvalidate => true
  | _ => false

def HistoryWorld.next (w : HistoryWorld) : HChoice → Option HistoryWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun (token, entry, b, sentGaps) =>
    let ids := pageOf (w.serverIds entry.key.peer) entry.direction b
    let total := serverTotal (w.serverIds entry.key.peer)
    let offset := serverOffset (w.serverIds entry.key.peer) entry.direction
    { w with requests := w.requests.eraseIdx i,
             answered := w.answered ++ [{ token, gaps := sentGaps, entry, b, ids, total, offset, next := w.nextId }],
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
  | .want peer =>
    if w.core.isSome && w.viewing.contains peer then
      (w.firstHole peer).bind fun e => if w.wanted.contains e then none else some (w.feed (.wanted .view e))
    else none
  | .unwant =>
    (w.wanted.find? fun e => !(w.viewing.contains e.key.peer && w.firstHole e.key.peer == some e)).map fun e =>
      w.feed (.unwanted .view e)
  | .validate peer =>
    if w.core.isSome && w.viewing.contains peer then
      (w.validationEntry peer).bind fun e => if w.validations.contains e then none else some (w.feed (.wanted .validation e))
    else none
  | .unvalidate => w.validations.head?.map fun e => w.feed (.unwanted .validation e)
  | .viewOn peer => if w.viewing.contains peer || (w.chat? peer).isNone then none
    else some { w with viewing := peer :: w.viewing }
  | .viewOff peer => if w.viewing.contains peer then some { w with viewing := w.viewing.filter (· != peer) } else none
  | .newMessage peer => (w.chat? peer).map fun c =>
    let id := w.nextId
    let s := w.store peer
    let w' := w.setStore peer { s with stored := s.stored ++ [id], synced := if s.behind.isEmpty then some id else s.synced }
    { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := c.server ++ [id] } else d),
              nextId := w.nextId + 1 }
  | .delete peer id =>
    if (w.serverIds peer).contains id then
      let s := w.store peer
      let w' := w.setStore peer { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) }
      some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (· != id) } else d),
                     deleted := (peer, id) :: w.deleted }
    else none
  | .gap peer lo hi drop =>
    (w.chat? peer).bind fun c =>
      if 1 ≤ lo && lo ≤ hi && hi ≤ topId && drop.all (fun i => lo ≤ i && i ≤ hi) then
        let s := w.store peer
        let unverified := if c.reconciles then s.unverified
          else s.unverified ++ s.stored.filter fun i => lo ≤ i && i ≤ hi
        let w' := w.setStore peer { s with holes := s.holes ++ [(lo, hi)], unverified }
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d),
                       gaps := w.gaps + 1 }
      else none
  | .missed peer =>
    (w.chat? peer).bind fun c =>
      if !c.reconciles && decide (w.nextId ≤ topId) then
        let id := w.nextId
        let s := w.store peer
        let w' := w.setStore peer { s with behind := s.behind ++ [id] }
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := c.server ++ [id] } else d),
                       nextId := w.nextId + 1 }
      else none
  | .foreignWrite peer id =>
    if (w.serverIds peer).contains id && !(w.store peer).stored.contains id then
      let s := w.store peer
      some (w.setStore peer { s with stored := s.stored ++ [id] })
    else none
  | .tooLong peer drop =>
    (w.chat? peer).bind fun c =>
      if !c.reconciles then
        let server := c.server.filter (!drop.contains ·)
        let w' := w.setStore peer (tooLongStore (w.store peer) server)
        some { w' with chats := w.chats.map (fun d => if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d),
                       gaps := w.gaps + 1 }
      else none

/-- The worlds history reaches: a fresh login (every chat a hole, the servers' ids ascending, positive, below
`topId` and the next id), then any step, a kill or a launch of the app's core (which only a stopped core takes, as
M3's `launch`). -/
inductive HReachable : HistoryWorld → Prop
  | initial (chats : List HChat) (nextId : Nat) : (chats.map (·.peer)).Nodup → 0 < nextId →
      (∀ c ∈ chats, c.server.Pairwise (· < ·) ∧ ∀ i ∈ c.server, 0 < i ∧ i < nextId ∧ i ≤ topId) →
      HReachable { chats, nextId, stores := [] }
  | step : HReachable w → w.next c = some w' → HReachable w'
  | kill : HReachable w → HReachable w.killed
  | launch : HReachable w → w.core = none → HReachable w.launched

/-- History agrees with the server (M3's `Agrees` for history): outside a chat's holes, its unverified ids and the ids its
channel's difference still owes, an id is stored exactly when the server has it. -/
def HistoryAgrees.b (w : HistoryWorld) : Bool :=
  w.chats.all fun c =>
    let s := w.store c.peer
    let outside := fun i => !s.inHole i && !s.unverified.contains i && !s.behind.contains i
    (c.server.all fun i => !outside i || s.stored.contains i) &&
      (s.stored.all fun i => !outside i || c.server.contains i)

/-- A viewed chat is synced: no hole left. -/
def HistorySynced.b (w : HistoryWorld) : Bool := w.viewing.all fun p => (w.store p).holes.isEmpty

end Model

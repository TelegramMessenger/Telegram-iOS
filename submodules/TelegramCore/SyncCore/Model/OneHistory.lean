import Model.RStore

/-!
History's machine in the one world (phase C4b.3b-2): its fills, links and revalidations write the one world's finer
store (`RStore`).

The machine, its requests, page records, confirmations, timers and views are a `HistoryWorld`'s (`OneHistory.world`),
whose own server, stores and record of deletions stay empty. A move runs `HistoryWorld.next` on a projection
(`OneHistory.project`): the same machine over the one world's server, the finer store's histories and what the app's
process heard deleted. What it changes of the histories is written back (`RStore.adoptHistories`). So the commit, its
guards and the bounds are `HistoryWorld`'s own.

- **Gap epochs per chat** (the host's `syncCoreHistoryGapEpoch`: the account's resets plus a channel's too-long and reset
  commits): the projection's epoch is always 1, and a gap written over a chat moves its requests and records to 0.
- **`heard`**: what the app's process deleted from its store (Swift's `RecentlyDeletedMessages`, per process): every id
  an update it applied deletes, and the ghost tail an account reset deletes, which the host deletes like any message.
  Not the extension's deletions. Its five minutes are not modeled, as in `HistoryWorld`.
- **The next id is each chat's own**: the account's chats share one, a channel has its own.
- **A left channel** refuses: its requests and confirmations answer a definite error (CHANNEL_PRIVATE), as M3's do.
- **Threads and tags** (phase C4k): each message id's, the finer store's ghost map (`RStore.spaces`), handed to the
  projection at every move (`OneHistory.at`) and written back by a retag; the machine's own world keeps none.
-/

namespace Model

open SyncCore SyncCore.History

/-- A chat as history's world names it. -/
def histKey : PeerId → Nat
  | .user i => 3 * i.id
  | .chat i => 3 * i.id + 1
  | .channel i => 3 * i.id + 2

structure OneHistory where
  /-- The machine and what is in flight for it; its `chats`, `stores`, `deleted`, `nextId` stay empty. -/
  world : HistoryWorld := { chats := [], nextId := 0, stores := [], gaps := 1 }
  /-- What the app's process deleted from its store, by chat. -/
  heard : List (Nat × Nat) := []
  deriving DecidableEq, Repr, Inhabited

/-! ### The projection -/

/-- The next id after every id a log made. -/
def nextIdOf (log : List LogEntry) : Nat :=
  (log.foldl (fun n e => match e.event with
    | .newMessage m => max n m.id
    | _ => n) 0) + 1

/-- One chat as the projection has it: its finer store's name, history's server side of it, its next id. -/
structure OneChat where
  peer : PeerId
  chat : HChat
  next : Nat
  history : HStore
  /-- Its history-clear tops (H6): ids the server no longer has that its dialog may still name as its top. -/
  cleared : List Nat := []

def accountChat (r : RStore) (server : Server) (p : Peer) : OneChat :=
  { peer := p.toPeerId,
    chat := { peer := histKey p.toPeerId, server := (server.messagesOf p).map (·.id), reconciles := true,
              next := some (nextIdOf server.accountLog) },
    next := nextIdOf server.accountLog, history := (r.chat p.toPeerId).history,
    cleared := ((server.chat? p).map (·.historyClearIds)).getD [] }

def channelChat (r : RStore) (server : Server) (c : Nat) : OneChat :=
  { peer := .channel ⟨c⟩,
    chat := { peer := histKey (.channel ⟨c⟩), reconciles := false,
              server := (server.messagesOf (.channel c)).map (·.id), next := some (nextIdOf (server.channelLog c)) },
    next := nextIdOf (server.channelLog c), history := (r.channel c).history }

/-- The chats history knows: the account's once it has a state, a channel once it has one. -/
def oneChats (r : RStore) (server : Server) : List OneChat :=
  (if r.state.isSome then server.shape.accountChats.map (accountChat r server) else []) ++
    server.shape.channels.filterMap fun c => (r.channelStates.lookup c).map fun _ => channelChat r server c

/-- The history world the machine's moves run on: each chat with its own next id, the world's the highest of them. -/
def OneHistory.project (h : OneHistory) (chats : List OneChat) : HistoryWorld :=
  { h.world with chats := chats.map (·.chat), nextId := chats.foldl (fun n c => max n c.next) 1, gaps := 1,
                 stores := chats.map fun c => (c.chat.peer, c.history),
                 cleared := chats.flatMap fun c => (c.cleared.filter fun i =>
                   0 < i && i ≤ topId && i < c.next && !c.chat.server.contains i).map (c.chat.peer, ·),
                 deleted := h.heard.filter fun d => chats.any (·.chat.peer == d.1) && chats.all fun c =>
                   c.chat.peer != d.1 || !(c.history.stored.contains d.2 || c.chat.server.contains d.2) }

/-- What a history's write leaves of one chat: its history, and, for an id it no longer stores and the store still dates
(a confirmation found it gone before the account or the channel heard of its deletion), the ghost `gone`. -/
def RStore.adoptHistory (r : RStore) (c : OneChat) (s : HStore) : RStore :=
  if s == c.history then r
  else
    let write (x : RChat) : RChat := { x with history := s }
    let lost (x : RChat) := (x.dates.map (·.1)).filter fun i => !s.stored.contains i && !r.gone.contains (c.peer, i)
    match c.peer with
    | .channel i => { r.setChannel i.id (write (r.channel i.id)) with gone := r.gone ++ (lost (r.channel i.id)).map (c.peer, ·) }
    | p => { r.setChat p (write (r.chat p)) with gone := r.gone ++ (lost (r.chat p)).map (p, ·) }

def RStore.adoptHistories (r : RStore) (chats : List OneChat) (w : HistoryWorld) : RStore :=
  chats.foldl (fun r c => r.adoptHistory c (w.store c.chat.peer)) r

/-- The machine's part of a history world, its projected part emptied. -/
def machineOnly (w : HistoryWorld) : HistoryWorld :=
  { w with chats := [], nextId := 0, stores := [], deleted := [], gaps := 1, cleared := [], spaces := [] }

/-- A left channel's request or confirmation refused (a confirmation by its page's chat, the chat its answer reads); none
when the move answers no left channel's. -/
def OneHistory.refused (h : OneHistory) (left : List Nat) (c : HChoice) : Option OneHistory :=
  let isLeft (key : Nat) : Bool := left.any fun ch => histKey (.channel ⟨ch⟩) == key
  match c with
  | .answer i => match h.world.requests[i]? with
    | some q => if isLeft q.2.1.key.peer then
        some { h with world := { h.world with requests := h.world.requests.eraseIdx i,
                                              inbox := h.world.inbox ++ [.answered q.1 (.failed leftError)] } }
      else none
    | none => none
  | .confirmAnswer i => match h.world.confirms[i]? with
    | some q => if isLeft (h.world.confirmChat q) then
        some { h with world := { h.world with confirms := h.world.confirms.eraseIdx i,
                                              inbox := h.world.inbox ++ [.confirmFailed q.1 leftError] } }
      else none
    | none => none
  | _ => none

/-- History's machine with the finer store's map of threads and tags, which its projection reads. -/
def OneHistory.at (h : OneHistory) (r : RStore) : OneHistory := { h with world := { h.world with spaces := r.spaces } }

/-- A retag the one world draws (phase C4k): besides `retagOk`'s guard on the spaces a message leaves, no page of its
chat answered in a space it joins justifies it. Such a page was read when the message lay outside that space, so its
window and its candidates say nothing of it; a commit of it could claim the space without it. The spaces map is keyed by
id alone, so the id is no other chat's: no other chat or channel of the server has it and no other history of the finer
store holds it, the projection's chats (`retagOk`) and the ones outside it (the account's before its first state, a
channel's before its own) alike. -/
def OneHistory.joinClear (h : OneHistory) (r : RStore) (server : Server) : HChoice → Bool
  | .retag peer id e =>
    let w := (h.at r).world
    (w.answered.all fun a => a.entry.key.peer != peer || !(w.joinedBy id e).contains a.entry.sp ||
      !inRange a.justified id) &&
    (server.chats.all fun st => histKey st.peer.toPeerId == peer || !st.messages.any (·.id == id)) &&
    (server.channels.all fun c => histKey (.channel ⟨c.id⟩) == peer || !c.messages.any (·.id == id)) &&
    (r.chats.all fun x => histKey x.1 == peer || !x.2.history.stored.contains id) &&
    (r.channels.all fun x => histKey (.channel ⟨x.1⟩) == peer || !x.2.history.stored.contains id)
  | _ => true

/-- A move of history's machine: the machine and the finer store after it (a retag's map written back). -/
def OneHistory.next (h : OneHistory) (r : RStore) (server : Server) (left : List Nat) (c : HChoice) :
    Option (OneHistory × RStore) :=
  if c.ofMachine && h.joinClear r server c then
    let chats := oneChats r server
    match h.refused left c with
    | some refused => some (refused, r)
    | none => (((h.at r).project chats).next c).map fun w =>
      ({ h with world := machineOnly w }, { r.adoptHistories chats w with spaces := w.spaces })
  else none

/-! ### What an M3 move does to it -/

/-- A gap written over the chats `on` holds of: what was asked before it is of an older epoch. -/
def OneHistory.gapped (h : OneHistory) (on : Nat → Bool) : OneHistory :=
  { h with world := { h.world with
      requests := h.world.requests.map fun q => if on q.2.1.key.peer then (q.1, q.2.1, q.2.2.1, 0) else q,
      answered := h.world.answered.map fun a => if on a.entry.key.peer then { a with gaps := 0 } else a } }

def deletedIds (updates : Array (UpdateRecord Unit)) : List Nat :=
  updates.toList.flatMap fun u => match u.kind with
    | .delete ids => ids.toList
    | _ => []

/-- The account's ids `ids` deleted: the host records them without a chat. -/
def OneHistory.hearAccount (h : OneHistory) (server : Server) (ids : List Nat) : OneHistory :=
  { h with heard := h.heard ++ server.shape.accountChats.flatMap fun p => ids.map (histKey p.toPeerId, ·) }

/-- The ids the write from `r` to `r'` took out of the account's chats. -/
def removedFrom (server : Server) (r r' : RStore) : List (Nat × Nat) :=
  server.shape.accountChats.flatMap fun p =>
    (((r.chat p.toPeerId).history.stored).filter fun i => !(r'.chat p.toPeerId).history.stored.contains i).map
      (histKey p.toPeerId, ·)

/-- What the M3 move `c` from `before` to `after` does to history's machine, `r` and `r'` the finer store around it: a
kill takes it with the app's machines and what its process heard, it starts with the first stored state as the other
machines do; the app's commits are heard; a channel's too-long answer and reset and the account's resets are gaps. -/
def OneHistory.afterMain (h : OneHistory) (before : World) (c : Choice) (after : World) (r r' : RStore) : OneHistory :=
  match c with
  | .kill => { world := h.world.killed, heard := [] }
  | .launch => if before.store.state.isSome then { h with world := h.world.launched } else h
  | .commitFirstLaunch i =>
    if (before.firstLaunchAnswers[i]?).isSome && before.store.state.isNone then { h with world := h.world.launched } else h
  | .commitAccountReset i =>
    if (before.accountResetAnswers[i]?).isSome && before.store.state.isSome then
      let gapped := h.gapped fun _ => true
      { gapped with heard := gapped.heard ++ removedFrom before.server r r' }
    else h
  | .perform i => match before.effects[i]? with
    | some (.commit _ plan) =>
      if after.store == before.store then h else h.hearAccount before.server (deletedIds plan.updates)
    | _ => h
  | .extPerform i => match before.extEffects[i]? with
    | some (.commit ..) =>
      if after.store == before.store then h
      else h.gapped fun key => before.server.shape.accountChats.any fun p => histKey p.toPeerId == key
    | _ => h
  | .chPerform i => match before.chan.effects[i]? with
    | some (.commit _ plan) =>
      if after.store == before.store then h
      else
        let key := histKey (.channel plan.channel)
        let heard := { h with heard := h.heard ++ (deletedIds plan.updates).map (key, ·) }
        if plan.hole.isSome then heard.gapped (· == key) else heard
    | _ => h
  | _ => h

/-! ### Its invariant, as Booleans

Against the server's log as of the pts the store has: the server deletes before the store hears of it, so a clause
that speaks of an id the server no longer has asks that no entry above the stored pts touches it. -/

/-- What a chat's clauses read of the one world: its projection, its log, the stored pts, its history-clear tops. -/
structure OneFacts where
  chat : OneChat
  log : List LogEntry
  pts : Nat
  cleared : List Nat

def oneFacts (r : RStore) (server : Server) : List OneFacts :=
  (if r.state.isSome then server.shape.accountChats.map fun p =>
      { chat := accountChat r server p, log := server.accountLog, pts := (r.state.map (·.pts)).getD 0,
        cleared := ((server.chat? p).map (·.historyClearIds)).getD [] } else []) ++
    server.shape.channels.filterMap fun c => (r.channelStates.lookup c).map fun st =>
      { chat := channelChat r server c, log := server.channelLog c, pts := st.pts, cleared := [] }

/-- The clauses of one record, its chat's facts `f`; `current`: no gap was written over the chat since it was asked.
`ids`: an id of the page is the server's, heard deleted, or touched above the stored pts. `window`: the page holds every
server id of its space it justifies made before it was answered. `cands`: every stored id of its space it justifies that
the server lacks is among its candidates (`m`, the map of threads and tags). `gone`, `batch`, `found`: the same of its confirmation. `after`: a server id made after the answer and at
or below the stored pts is stored. `afterNone`: so, across gaps, in a channel without an anchor. `next`: the page's ids
and the newest id proved at the send are below its next id, which is at most the chat's. -/
def recordClauses (m : Nat → List Space) (f : OneFacts) (heard : List (Nat × Nat)) (a : PageRec) : List Bool :=
  let current := a.gaps == 1
  let s := f.chat.history
  let S := f.chat.chat.server
  let untouched (i : Nat) := untouchedAfterB f.log f.pts i
  let made (i : Nat) := createdAtOrBeforeB f.log f.pts i
  let shaped := safeShape a.entry && a.b == bounds a.entry.direction a.entry.count
  let ghost (i : Nat) := !S.contains i && untouched i && !s.unverified.contains i && !f.cleared.contains i
  [ !current || a.ids.all fun i => S.contains i || heard.contains (f.chat.chat.peer, i) || !untouched i,
    !shaped || S.all fun i => !(m i).contains a.entry.sp || !inRange a.justified i || !decide (i < a.next) ||
      a.ids.contains i,
    !current || a.cands.all fun cs => s.stored.all fun i =>
      !(ghost i && (m i).contains a.entry.sp && inRange a.justified i) || cs.contains i,
    !current || a.gone.all fun g => g.all fun i => !S.contains i,
    !current || a.gone.all fun g => a.batch.all fun i => !(ghost i && s.stored.contains i) || g.contains i,
    !current || a.found.all fun g => g.all fun i => S.contains i || heard.contains (f.chat.chat.peer, i) || !untouched i,
    !current || S.all fun i => !(decide (a.next ≤ i) && made i) || s.stored.contains i,
    f.chat.chat.reconciles || s.synced.isSome || S.all fun i => !(decide (a.next ≤ i) && made i) || s.stored.contains i,
    a.ids.all (· < a.next) && decide (a.newest < a.next) && decide (a.next ≤ f.chat.next) ]

/-- The invariant's clauses beside G's: the records' nine; `marked`, a channel's stored id the server lacks is
unverified even under a hole; `heard` (`HeardOk.recs`, `.chan`), an id a page asked since its chat's last gap names, heard
deleted and stored, is no ghost in an account chat and touched above the stored pts in a channel (not every stored id
heard deleted: a dialog top or a page may store again an id a stale reset took as its ghost tail, and a later reset keep
it under its hole once the server deletes it); the anchor stored; the pages in flight below the chat's next id. -/
def OneHistory.clauses (h : OneHistory) (r : RStore) (server : Server) : List Bool :=
  let facts := oneFacts r server
  let rows := h.world.answered.filterMap fun a =>
    (facts.find? (·.chat.chat.peer == a.entry.key.peer)).map fun f => recordClauses r.spacesOf f h.heard a
  ((List.range 9).map fun k => rows.all (·.getD k true)) ++
    [ facts.all fun f => f.chat.chat.reconciles || f.chat.history.stored.all fun i =>
        f.chat.chat.server.contains i || !untouchedAfterB f.log f.pts i || f.chat.history.unverified.contains i,
      h.world.answered.all fun a => a.gaps != 1 || (facts.find? (·.chat.chat.peer == a.entry.key.peer)).all fun f =>
        (a.ids ++ a.found.getD []).all fun i =>
          !h.heard.contains (f.chat.chat.peer, i) || !f.chat.history.stored.contains i ||
            if f.chat.chat.reconciles then
              f.chat.chat.server.contains i || !untouchedAfterB f.log f.pts i || f.chat.history.unverified.contains i ||
                f.cleared.contains i
            else !untouchedAfterB f.log f.pts i,
      facts.all fun f => f.chat.history.synced.all fun a =>
        !f.chat.chat.server.contains a || f.chat.history.stored.contains a,
      h.world.requests.all fun q => (facts.find? (·.chat.chat.peer == q.2.1.key.peer)).all fun f =>
        decide ((h.world.sentNewest.lookup q.1).getD 0 < f.chat.next) ]

/-- What history's liveness asks of a world with nothing owed (`HInv`, `AnchorOk`, `HolesOk`), as Booleans, a cleared
chat's history-clear tops `cleared` excused (H6): R1 and the anchor; a stored id the server lacks; the ids' bounds; the
deletions; the holes. -/
def OneHistory.goodClauses (h : OneHistory) (r : RStore) (server : Server) (left : List Nat) : List Bool :=
  let facts := (oneFacts r server).filter fun f => left.all fun c => f.chat.peer != .channel ⟨c⟩
  let per (p : OneFacts → Bool) : Bool := facts.all p
  let w := (h.at r).project (facts.map (·.chat))
  [ per fun f => f.chat.chat.server.all fun i => f.chat.history.stored.contains i || f.chat.history.inHole i ||
      (f.chat.history.synced.isNone && f.chat.history.stored.all (· < i)),
    per fun f => f.chat.history.synced.all fun a => f.chat.chat.server.all fun i =>
      !decide (a < i) || f.chat.history.stored.contains i,
    per fun f => f.chat.history.stored.all fun i => f.chat.chat.server.contains i || f.chat.history.unverified.contains i ||
      (f.chat.chat.reconciles && (f.chat.history.inHole i || f.cleared.contains i)),
    per fun f => f.chat.history.stored.all (· < f.chat.next) && decide (f.chat.history.anchor < f.chat.next) &&
      f.chat.history.unverified.all f.chat.history.stored.contains,
    w.deleted.all fun d => !(w.serverIds d.1).contains d.2 && !(w.store d.1).stored.contains d.2,
    per fun f => f.chat.history.holes.all (fun x => decide (1 ≤ x.1) && decide (x.1 ≤ x.2) && decide (x.2 ≤ topId)) &&
      f.chat.history.stored.Nodup && f.chat.history.behind.isEmpty,
    w.answered.all fun a => a.ids.Nodup && a.ids.all (· ≤ topId) ]

end Model

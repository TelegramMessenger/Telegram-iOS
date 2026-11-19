import Model.World
import Model.CounterIndex
import SyncCore.Counters.Step

/-!
The unread counters' world (unread counters plan 3, Task 3), composed beside the M3 world as the read state's is. Each
key (`Counters.Key`: a chat or a thread, and a kind) has the server's side (the ids it counts, its newest id) and the
store's (Postbox's index of the key, `CounterIndex`; the local reads the server has not acknowledged; a stored
read-all and the version it carries). The environment:
- makes a message counted (a mention received or made by an edit, a reaction, a vote), not counted (read elsewhere),
  or deletes one, each delivered to the app (a push in flight, applied later by a quiescent move: pts-carrying updates
  always arrive) or lost (a push without a pts dropped, or an id of an account chat the client cannot attribute);
- reads a message or all of a key locally; shows keys; jumps; answers a chat-list or topic page.

The host feeds the machine (`Counters.State`) what is on screen, each shown key's confirmed bit when it changed, a
jump's lowest hole and each stored read-all; it sends the requests, recording each key's version, records each answer
(the server's count, top and whether the top is counted, as the server has them when it answers) and commits guarded
as Swift's `writeServerMessageCounter`:
- a pending local read or read-all unconfirms and writes nothing;
- a confirmation's key whose version moved since the send writes nothing;
- an equal count confirms;
- any other count resets the key.

A commit names the keys to ask again (raced, or left unconfirmed by a pending read). A read-all's answer clears the
key on the server; its commit confirms the key when its version is the read-all's, unless a newer read-all of the key
was stored meanwhile, which confirms it in its turn. A fill's page leaves out the ids read locally and not yet
acknowledged.

What the theorems excuse is named, never hidden (the ghost `excused`):
- the ids a lost event touched;
- an id whose push a key without stats ignored (an answer in flight for the key misses it);
- an id a stale push touched: one older than the id's latest server event (updates without a pts arrive in any order,
  and a later event may have been lost, cleared by a read-all or acknowledged as a local read);
- an id a write made known as not counted while the server counts it (`uncovered`: a hole dropped while a member the
  server counts was in it; since plan 5 a write drops holes only at count 0, so only a count already wrong, brought to
  0 by an excused event, and a reset's own answer at its count drop them);
- a known id with a push in flight when an equal count confirmed the key (`writePage`: the answer already reflects the
  push, which counts again when applied);
- the ids a read-all's answer cleared while the client counted them or had them in flight.

A `member` push of an id read here and not yet acknowledged is kept out and unconfirms the key (unread counters plan 5:
Swift keeps the message seen while its read is pending); it excuses nothing.

A reset learns the excused ids its answer saw at or below its top, and a fill those in its range.

The machine runs with the app's core: launched and killed with it; at its start it takes the keys shown before (the
host's kept inputs). The M3 world's steps change this world only at a kill, a launch, and the account reset's and first
launch's commits, which reset the chat keys of the chats their page lists from the server's counts (taken at the
commit: the answer and its write as one move; a chat the page leaves out, and every topic key, is not written). A
chat's own reset (a channel's too-long answer, a topic reset) is an environment move, and so is a push lost in flight
(one without a pts, at a kill). So every M3 theorem holds of the combined world's M3 part as it is, and the counters'
are about this part (`Proofs/Counters/`). Simplified from Swift (plan 4's D2: the theorems' scope):
- keys are independent: Swift's read-all of a chat zeroes its threads' keys, a thread's unconfirms the chat's, and its
  pending-read guard is per chat and kind family (coarser: it unconfirms where the world writes);
- a repeated read-all at the same version is one request (the second's server effect is reachable as lost `seen`
  events);
- the top messages a confirmation stores move no key here: an equal count confirms, a different one resets with the
  top counted or not;
- a raced key takes nothing.
-/

namespace Model

open SyncCore

inductive PushKind where
  | member
  | seen
  | deleted
  deriving DecidableEq, Repr, Inhabited

/-- One key: the server's ids it counts and newest id; the store's index, unacknowledged local reads and stored
read-all; the ghost `excused`. -/
structure CtChat where
  key : Counters.Key
  server : List Nat := []
  top : Nat := 0
  index : Option CounterIndex := none
  pendingReads : List Nat := []
  readAll : Option Nat := none
  excused : List Nat := []
  /-- Ghost: each id's latest server event, by its place in the server's order. -/
  lastEvent : List (Nat × Nat) := []
  /-- The M3 chat whose dialog carries the key's count (an account reset or a first launch writes the key when its page
  lists that chat); none: no such reset writes it. -/
  chat : Option PeerId := none
  /-- Ghost: a read-all's answer cleared the key's server since its index last zeroed (no move reads it; the proofs'
  agreement while a read-all is stored rests on it). -/
  cleared : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- The chats a reset's page lists. -/
def listedPeers (tops : List ResetTop) : List PeerId := (tops.filter (·.listed)).map (·.peer)

/-- What happened to an id on the server, as a push in flight to the app carries it; `seq`, its event's place in the
server's order (ghost). -/
structure CtPush where
  key : Counters.Key
  id : Nat
  kind : PushKind
  seq : Nat
  deriving DecidableEq, Repr, Inhabited

/-- `ids` excused, each once. -/
def excuseAll (excused ids : List Nat) : List Nat := ids.foldl (fun l id => if l.contains id then l else l ++ [id]) excused

/-- The ids' latest event updated to `seq`. -/
def CtChat.touch (c : CtChat) (ids : List Nat) (seq : Nat) : CtChat :=
  { c with lastEvent := ids.map (·, seq) ++ c.lastEvent.filter fun e => !ids.contains e.1 }

/-- An answer at `answeredAt` saw the id's latest event (an id with no event since the start is seen by every answer). -/
def CtChat.seenBy (c : CtChat) (id answeredAt : Nat) : Bool :=
  match c.lastEvent.find? (·.1 == id) with
  | some e => e.2 < answeredAt
  | none => true

/-- The store's guard of a server count: a local read the server has not acknowledged, or a stored read-all. -/
def CtChat.pending (c : CtChat) : Bool := !c.pendingReads.isEmpty || c.readAll.isSome

def CtChat.withIndex (c : CtChat) (f : CounterIndex → CounterIndex) : CtChat := { c with index := c.index.map f }

def CtChat.confirmed (c : CtChat) : Bool := (c.index.map (·.confirmed)).getD false

def CtChat.version (c : CtChat) : Option Nat := c.index.map (·.version)

inductive WriteKind where
  | reset
  | page
  deriving DecidableEq, Repr, Inhabited

/-- The key reset from an answer: its count, one hole up to its top, its top a counted member when the server counts
it; the excused ids at or below its top whose latest event the answer saw (`answeredAt`: the answer's place in the
server's order) are no longer excused. -/
def CtChat.resetTo (c : CtChat) (count top : Nat) (topCounted : Bool) (answeredAt : Nat) : CtChat :=
  { c with index := some (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top count true
                            (if topCounted then [top] else [])),
           excused := c.excused.filter fun id => !(decide (id ≤ top) && c.seenBy id answeredAt) }

/-- Swift's `writeServerMessageCounter`: a count with no top is not believed; a pending local read or read-all
unconfirms; a page's equal count confirms; anything else resets. -/
def CtChat.writeAnswer (c : CtChat) (kind : WriteKind) (count top : Nat) (topCounted : Bool) (answeredAt : Nat) :
    CtChat :=
  if top == 0 && 0 < count then c
  else if c.pending then c.withIndex (·.setConfirmed false)
  else
    match kind, c.index with
    | .page, some i =>
      if i.count == count then c.withIndex (·.setConfirmed true) else c.resetTo count top topCounted answeredAt
    | _, _ => c.resetTo count top topCounted answeredAt

/-- A confirmation's answer for one key, recorded when the server answered. -/
structure CtRow where
  key : Counters.Key
  count : Nat
  top : Nat
  topCounted : Bool
  /-- The answer's place in the server's order: it saw every event before it. -/
  answeredAt : Nat
  /-- The key's version when the request went out. -/
  version : Option Nat
  /-- Ghost: the key's server ids when it answered (no move reads it; the safety invariant's snapshot). -/
  seen : List Nat := []
  deriving DecidableEq, Repr, Inhabited

inductive CtAnswer where
  | confirm (rows : List CtRow)
  /-- A fill's page and count, and (ghost) the key's server ids when it answered. -/
  | fill (key : Counters.Key) (lo hi : Nat) (page : List Nat) (count : Nat) (answeredAt : Nat) (version : Option Nat)
      (seen : List Nat)
  | read (key : Counters.Key) (version : Nat)
  deriving DecidableEq, Repr, Inhabited

def requestKeys : Counters.Request → List Counters.Key
  | .confirm keys => keys
  | .fill k _ _ => [k]
  | .readAll k _ => [k]

structure CounterWorld where
  chats : List CtChat
  /-- The keys on screen. -/
  visible : List Counters.Key := []
  core : Option Counters.State := none
  /-- The machine runs at content `Token`: an answer's content is its request's token, which its commit carries back. -/
  effects : List (Counters.Effect Token) := []
  /-- The requests out, each with its keys' versions when it was sent. -/
  requests : List (Token × Counters.Request × List (Counters.Key × Option Nat)) := []
  answered : List (Token × CtAnswer) := []
  inbox : List (Counters.Input Token) := []
  timers : List Token := []
  /-- The pushes in flight. -/
  pushes : List CtPush := []
  /-- Ghost: the next server event's place in the server's order. -/
  seq : Nat := 0
  /-- Ghost: how many writes `uncovered` excused ids for (the tests measure it). -/
  uncoveredHits : Nat := 0
  /-- The confirmed bit last fed for each shown key. -/
  told : List (Counters.Key × Bool) := []
  /-- Ghost: every request sent, in order (the tests count them). -/
  log : List Counters.Request := []
  deriving DecidableEq, Repr, Inhabited

namespace CounterWorld

def chatOf (w : CounterWorld) (k : Counters.Key) : Option CtChat := w.chats.find? (·.key == k)

/-- The key `k` changed by `f`. -/
def update (w : CounterWorld) (k : Counters.Key) (f : CtChat → CtChat) : CounterWorld :=
  { w with chats := w.chats.map fun c => if c.key == k then f c else c }

def versionOf (w : CounterWorld) (k : Counters.Key) : Option Nat := (w.chatOf k).bind (·.version)

/-- The ids of the key's pushes in flight. -/
def inFlight (w : CounterWorld) (k : Counters.Key) : List Nat := (w.pushes.filter (·.key == k)).map (·.id)

/-- The ids of the key's `member` pushes in flight. -/
def memberPushes (w : CounterWorld) (k : Counters.Key) : List Nat :=
  (w.pushes.filter fun p => p.key == k && p.kind == .member).map (·.id)

/-- The ids a write made known that the server counts and the index does not, outside what is in flight or read
locally: a write that drops a hole (Postbox's rule: a confirmed count equal to the known members leaves nothing
uncounted in the holes) whose count only matched its known members by coincidence, a member the server no longer
counts among them. Named: for a key with nothing excused it is none. -/
def uncovered (w : CounterWorld) (before after : CtChat) : List Nat :=
  match after.index with
  | some a =>
    after.server.filter fun id =>
      !((before.index.map (·.known id)).getD false) && a.known id && !a.members.contains id &&
        !after.pendingReads.contains id && !(w.inFlight after.key).contains id
  | none => []

/-- The key `k` changed by a write `f`; what the write made known wrongly is excused (`uncovered`). -/
def changeChat (w : CounterWorld) (k : Counters.Key) (f : CtChat → CtChat) : CounterWorld :=
  let hit := match w.chatOf k with
    | some c => !(w.uncovered c (f c)).isEmpty
    | none => false
  let w' := w.update k fun c =>
    let c' := f c
    { c' with excused := excuseAll c'.excused (w.uncovered c c') }
  { w' with uncoveredHits := if hit then w.uncoveredHits + 1 else w.uncoveredHits }

/-- A page's write of key `k` (`writeAnswer .page`). An equal count confirms the key and keeps its members, so a push
in flight on an id the index knows, whose event the answer already reflects, would count again when applied: those ids
are excused (named; the client cannot see what is in flight). -/
def writePage (w : CounterWorld) (k : Counters.Key) (count top : Nat) (topCounted : Bool) (answeredAt : Nat) :
    CounterWorld :=
  w.changeChat k fun c =>
    let c' := c.writeAnswer .page count top topCounted answeredAt
    match c.index with
    | some i =>
      if !(top == 0 && 0 < count) && !c.pending && i.count == count then
        { c' with excused := excuseAll c'.excused ((w.inFlight k).filter i.known) }
      else c'
    | none => c'

/-- The core takes `input`; its effects join the ones not yet performed. -/
def feed (w : CounterWorld) (input : Counters.Input Token) : CounterWorld :=
  match w.core with
  | some core =>
    let stepped := core.step input
    { w with core := some stepped.state, effects := w.effects ++ stepped.effects.toList }
  | none => w

def committed (w : CounterWorld) (t : Token) (result : Counters.CommitResult) : CounterWorld :=
  { w with inbox := w.inbox ++ [.committed t result] }

/-- A confirmation's commit: its keys whose version moved take nothing; the others are written as a page; the keys to
ask again are the raced ones and the ones a pending local read left unconfirmed. -/
def commitConfirm (w : CounterWorld) (t : Token) (rows : List CtRow) : CounterWorld :=
  let raced := (rows.filter fun r => w.versionOf r.key != r.version).map (·.key)
  let written := rows.foldl (fun acc r =>
      if raced.contains r.key then acc
      else acc.writePage r.key r.count r.top r.topCounted r.answeredAt) w
  let unconfirmed := (rows.filter fun r =>
      !raced.contains r.key && !((written.chatOf r.key).map (·.confirmed)).getD false).map (·.key)
  written.committed t (.done (raced ++ unconfirmed) [])

/-- A fill's commit: raced, nothing; under a stored read-all, nothing either (the read-all settles the key, and a page
taken before the server read all is stale); otherwise its page (without the ids read locally and not yet acknowledged) fills
the range, with the server's count unless a local read is pending; the excused ids the answer saw in the range are
learned (a key without stats, which takes nothing, learns none). -/
def commitFill (w : CounterWorld) (t : Token) (k : Counters.Key) (lo hi : Nat) (page : List Nat) (count : Nat)
    (answeredAt : Nat) (version : Option Nat) : CounterWorld :=
  if w.versionOf k != version then w.committed t (.done [k] [])
  else if ((w.chatOf k).bind (·.readAll)).isSome then w.committed t (.done [] [])
  else
    (w.changeChat k fun c =>
      { c.withIndex (·.fill lo hi (page.filter (!c.pendingReads.contains ·)) (if c.pending then none else some count))
        with excused := if c.index.isNone then c.excused
          else c.excused.filter fun id => !(CounterIndex.inRange lo hi id && c.seenBy id answeredAt) }).committed t
      (.done [] [])

/-- A newer read-all of the key than `version` is stored. -/
def newerReadAll (w : CounterWorld) (k : Counters.Key) (version : Nat) : Bool :=
  match (w.chatOf k).bind (·.readAll) with
  | some v => v != version
  | none => false

/-- A read-all's commit, as the host's (`endMessageCounterReadAll`): the stored read-all it covered goes, the key is
confirmed when its version is still the read-all's, and the version moves (`CounterIndex.touch`), so an answer taken
before the server read all is raced. A newer read-all stored meanwhile is left with the key: its own commit confirms
it (this one's touch would move the version that one carries). -/
def commitRead (w : CounterWorld) (t : Token) (k : Counters.Key) (version : Nat) : CounterWorld :=
  if w.newerReadAll k version then w.committed t (.done [] [])
  else
    (w.changeChat k fun c =>
      { (if c.version == some version then c.withIndex (·.setConfirmed true) else c).withIndex CounterIndex.touch with
        readAll := none }).committed t (.done [] [])

/-- A commit carrying an answer: the record the host keeps under its content, then the record goes. -/
def commitAnswer (w : CounterWorld) (t : Token) (content : Token) : CounterWorld :=
  let w' := { w with answered := w.answered.filter (·.1 != content) }
  match w.answered.find? (·.1 == content) with
  | some (_, .confirm rows) => w'.commitConfirm t rows
  | some (_, .fill k lo hi page count answeredAt version _) => w'.commitFill t k lo hi page count answeredAt version
  | some (_, .read k version) => w'.commitRead t k version
  | none => w'.committed t (.done [] [])

/-- The host sends a request, with its keys' versions. -/
def sent (w : CounterWorld) (t : Token) (r : Counters.Request) : CounterWorld :=
  { w with requests := w.requests ++ [(t, r, (requestKeys r).map fun k => (k, w.versionOf k))], log := w.log ++ [r] }

def performEffect (w : CounterWorld) : Counters.Effect Token → CounterWorld
  | .send t r => w.sent t r
  | .commit t plan =>
    match plan with
    | .confirmed _ content | .filled _ _ _ content | .read _ _ content => w.commitAnswer t content
    | .rejected _ _ => w.committed t (.done [] [])
  | .startTimer t _ => { w with timers := w.timers ++ [t] }
  | .cancel t =>
    { w with requests := w.requests.filter (·.1 != t),
             inbox := w.inbox.filter fun i => match i with
               | .answered t' _ => t' != t
               | _ => true }

/-- The key's version recorded when the request went out. -/
def sentVersion (versions : List (Counters.Key × Option Nat)) (k : Counters.Key) : Option Nat :=
  ((versions.find? (·.1 == k)).map (·.2)).getD none

def row (w : CounterWorld) (versions : List (Counters.Key × Option Nat)) (k : Counters.Key) : CtRow :=
  let c := (w.chatOf k).getD { key := k }
  { key := k, count := c.server.length, top := c.top, topCounted := c.server.contains c.top, answeredAt := w.seq,
    version := sentVersion versions k, seen := c.server }

/-- The range a fill asks: the key's lowest hole as it was at the send, as Swift's executor reads it in the send's
transaction (`requestMessageCounterFill` with no hole given), not the jump's range, which a change of the key since can
have left stale; an empty range (`(1, 0)`: the fill writes nothing) when the key had no hole, where Swift sends nothing.
The world reads it when the server answers: while the key's version is the one sent, its holes are the send's
(`versions_move`); once it moved, the commit is raced whatever the range, and the jump's stands. -/
def fillRange (w : CounterWorld) (k : Counters.Key) (lo hi : Nat) (version : Option Nat) : Nat × Nat :=
  if w.versionOf k == version then (((w.chatOf k).bind (·.index)).bind (·.holes.head?)).getD (1, 0) else (lo, hi)

/-- The server answers a request: a confirmation's counts and tops; a fill's page of the key's members in the range it
asks (`fillRange`) and its count; a read-all clears the key, and the members the client counts or has in flight are
excused. -/
def answerRequest (w : CounterWorld) (r : Token × Counters.Request × List (Counters.Key × Option Nat)) :
    CounterWorld :=
  match r.2.1 with
  | .confirm keys =>
    { w with answered := w.answered ++ [(r.1, .confirm (keys.map (w.row r.2.2)))],
             inbox := w.inbox ++ [.answered r.1 (.answered r.1)] }
  | .fill k lo hi =>
    let c := (w.chatOf k).getD { key := k }
    let range := w.fillRange k lo hi (sentVersion r.2.2 k)
    { w with answered := w.answered ++ [(r.1, .fill k range.1 range.2 (c.server.filter (CounterIndex.inRange range.1 range.2))
                                                c.server.length w.seq (sentVersion r.2.2 k) c.server)],
             inbox := w.inbox ++ [.answered r.1 (.answered r.1)] }
  | .readAll k version =>
    let cleared := w.update k fun c =>
      { (c.touch c.server w.seq) with
        server := [], excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k),
        cleared := true }
    { cleared with seq := w.seq + 1, answered := cleared.answered ++ [(r.1, .read k version)],
                   inbox := cleared.inbox ++ [.answered r.1 (.answered r.1)] }

/-- A push older than its id's latest server event: it brings an older state (updates without a pts arrive in any
order, and a later event on the id may have been lost, cleared by a read-all, or acknowledged as a local read). -/
def staleFor (c : CtChat) (p : CtPush) : Bool :=
  match c.lastEvent.find? (·.1 == p.id) with
  | some e => p.seq < e.2
  | none => false

/-- A `member` push of an id read here and not yet acknowledged (unread counters plan 5): Swift keeps the message
seen while its read is pending, so it is applied as `seen`, and the key is unconfirmed (asked again once acknowledged).
-/
def keptOut (c : CtChat) (p : CtPush) : Bool := p.kind == .member && c.pendingReads.contains p.id

/-- A push applied: the index takes the id's new membership, or its deletion. Excused: a push a key without stats
ignores (Postbox's rule; an answer in flight for the key does not see it, its version none before and after) and a
stale push. A push kept out (`keptOut`) excuses nothing: the acknowledgement clears the id on the server; its index
step is Swift's order (`MessageHistoryTable.storedVersionCounterKinds`): unconfirmed, the version moved, then the copy
stored as the read left it, `seen`. -/
def applyPush (c : CtChat) (p : CtPush) : CtChat :=
  let kept := keptOut c p
  let c := if c.index.isNone || staleFor c p then { c with excused := excuseAll c.excused [p.id] } else c
  if kept then c.withIndex (fun i => (i.setConfirmed false).touch.setMember p.id false)
  else match p.kind with
    | .member => c.withIndex (·.setMember p.id true)
    | .seen => c.withIndex (·.setMember p.id false)
    | .deleted => c.withIndex (·.delete p.id)

/-- An event on the server: delivered as a push in flight, or lost (excused). -/
def event (w : CounterWorld) (k : Counters.Key) (id : Nat) (kind : PushKind) (delivered : Bool)
    (server : List Nat → List Nat) : CounterWorld :=
  let w' := w.update k fun c =>
    { (c.touch [id] w.seq) with
      server := server c.server, top := max c.top id, excused := if delivered then c.excused else excuseAll c.excused [id] }
  let w' := { w' with seq := w.seq + 1 }
  if delivered then { w' with pushes := w'.pushes ++ [{ key := k, id, kind, seq := w.seq }] } else w'

def killed (w : CounterWorld) : CounterWorld :=
  { w with core := none, effects := [], requests := [], answered := [], inbox := [], timers := [], told := [],
           visible := [] }

/-- A new machine; the keys shown before its start are fed to it (the host's `startOthers` delivers the inputs it kept). -/
def launched (w : CounterWorld) : CounterWorld :=
  let started := { w with core := some Counters.initial }
  if started.visible.isEmpty then started else started.feed (.visible started.visible)

/-- A key reset from the server's count and top (taken now: the answer and its write as one move). -/
def resetKey (w : CounterWorld) (k : Counters.Key) : CounterWorld :=
  w.changeChat k fun c => c.writeAnswer .reset c.server.length c.top (c.server.contains c.top) w.seq

/-- A key's confirmation dropped, its version and what it knows as they are (Swift's `setConfirmed false`). -/
def unconfirmKey (w : CounterWorld) (k : Counters.Key) : CounterWorld :=
  w.changeChat k fun c => c.withIndex (·.setConfirmed false)

/-- The account reset's or a first launch's write: the chat keys of the chats its page lists (`peers`), from the
server's counts; every other key unconfirmed, as the gap's skipped updates may have changed it (Swift's
`unconfirmMessageCounters(except:)`, so it is asked when it comes on screen). Swift writes the counts the page's
dialogs carry, its topics' too; the world's page carries no topics, so it unconfirms every topic key. -/
def resetListed (w : CounterWorld) (peers : List PeerId) : CounterWorld :=
  w.chats.foldl (fun acc c =>
    if c.key.thread.isNone && (c.chat.map peers.contains).getD false then acc.resetKey c.key
    else acc.unconfirmKey c.key) w

/-- The machine holds the read-all `(k, v)`: wanted or running. -/
def holdsReadAll (core : Counters.State) (k : Counters.Key) (v : Nat) : Bool :=
  core.wanted.contains (.readAll k v) || core.running.any (·.request == .readAll k v)

/-- A jump's hole: the lowest one, when it lies below the lowest member, or no member is known while the count is above
the known members. -/
def jumpHole (i : CounterIndex) : Option (Nat × Nat) :=
  match i.holes.head? with
  | some h =>
    match i.lowest with
    | some l => if h.1 < l then some h else none
    | none => if i.members.length < i.count then some h else none
  | none => none

end CounterWorld

inductive CtChoice where
  | perform (i : Nat)
  | answer (i : Nat)
  | fail (i : Nat)
  | deliver (i : Nat)
  | fire (i : Nat)
  | push (i : Nat)
  /-- A local read reaches the server. -/
  | ack (k : Counters.Key) (id : Nat)
  /-- The host feeds a stored read-all the machine does not hold. -/
  | wantReadAll (k : Counters.Key)
  /-- The host feeds a shown key's confirmed bit that changed. -/
  | stats (k : Counters.Key)
  /-- The environment: a message counted, not counted, deleted (delivered or lost); a local read of a member; a local
  read-all; the screen; a jump; a chat-list or topic page. -/
  | member (k : Counters.Key) (id : Nat) (delivered : Bool)
  | seen (k : Counters.Key) (id : Nat) (delivered : Bool)
  | delete (k : Counters.Key) (id : Nat) (delivered : Bool)
  | readLocal (k : Counters.Key) (id : Nat)
  | readAllLocal (k : Counters.Key)
  | show (keys : List Counters.Key)
  | jump (k : Counters.Key)
  | page (k : Counters.Key)
  /-- A chat's or topic's own reset (a channel's too-long answer, a topic reset). -/
  | reset (k : Counters.Key)
  /-- A push in flight lost (one without a pts, at a kill): its id excused. -/
  | lose (i : Nat)
  deriving DecidableEq, Repr, Inhabited

def CtChoice.quiescent : CtChoice → Bool
  | .perform _ | .answer _ | .deliver _ | .fire _ | .push _ | .ack .. | .wantReadAll _ | .stats _ => true
  | _ => false

namespace CounterWorld

def next (w : CounterWorld) : CtChoice → Option CounterWorld
  | .perform i => w.effects[i]?.map fun effect => { w with effects := w.effects.eraseIdx i }.performEffect effect
  | .answer i => w.requests[i]?.map fun r => { w with requests := w.requests.eraseIdx i }.answerRequest r
  | .fail i => w.requests[i]?.map fun r =>
    { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered r.1 (.failed .transient)] }
  | .deliver i =>
    if w.core.isSome then w.inbox[i]?.map fun input => { w with inbox := w.inbox.eraseIdx i }.feed input
    else none
  | .fire i => w.timers[i]?.map fun token =>
    { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired token] }
  | .push i => w.pushes[i]?.map fun p =>
    ({ w with pushes := w.pushes.eraseIdx i } : CounterWorld).changeChat p.key (applyPush · p)
  | .ack k id =>
    match w.chatOf k with
    | some c =>
      if c.pendingReads.contains id then
        let acked := w.update k fun c =>
          { (c.touch [id] w.seq).withIndex CounterIndex.touch with
            pendingReads := c.pendingReads.erase id, server := c.server.erase id }
        some { acked with seq := w.seq + 1 }
      else none
    | none => none
  | .wantReadAll k =>
    match w.core, w.chatOf k with
    | some core, some c =>
      match c.readAll with
      | some v => if holdsReadAll core k v then none else some (w.feed (.readAll k v))
      | none => none
    | _, _ => none
  | .stats k =>
    match w.core, w.chatOf k with
    | some _, some c =>
      match c.index with
      | some i =>
        if w.visible.contains k && w.told.find? (·.1 == k) != some (k, i.confirmed) then
          some ({ w with told := (k, i.confirmed) :: w.told.filter (·.1 != k) }.feed (.stats k i.confirmed))
        else none
      | none => none
    | _, _ => none
  | .member k id delivered =>
    match w.chatOf k with
    | some c =>
      if 1 ≤ id && id ≤ c.top + 1 && !c.server.contains id then
        some (w.event k id .member delivered fun s => s ++ [id])
      else none
    | none => none
  | .seen k id delivered =>
    match w.chatOf k with
    | some c => if c.server.contains id then some (w.event k id .seen delivered (·.erase id)) else none
    | none => none
  | .delete k id delivered =>
    match w.chatOf k with
    | some c => if 1 ≤ id && id ≤ c.top then some (w.event k id .deleted delivered (·.erase id)) else none
    | none => none
  | .readLocal k id =>
    match w.chatOf k with
    | some c =>
      match c.index with
      | some i =>
        if i.members.contains id && !c.pendingReads.contains id then
          some (w.changeChat k fun c => { c.withIndex (·.setMember id false) with pendingReads := c.pendingReads ++ [id] })
        else none
      | none => none
    | none => none
  | .readAllLocal k =>
    (w.chatOf k).map fun _ => w.update k fun c =>
      let zero := match c.index with
        | some i => i.zeroed
        | none => CounterIndex.resetFrom 0 0 0 false []
      { c with index := some zero, readAll := some zero.version, cleared := c.cleared && c.index == some zero }
  | .show keys =>
    if keys.all fun k => (w.chatOf k).isSome then some ({ w with visible := keys }.feed (.visible keys)) else none
  | .jump k =>
    match w.core, w.chatOf k with
    | some _, some c =>
      match c.index.bind jumpHole with
      | some h => some (w.feed (.jump k h.1 h.2))
      | none => none
    | _, _ => none
  | .page k =>
    (w.chatOf k).map fun c => w.writePage k c.server.length c.top (c.server.contains c.top) w.seq
  | .reset k => (w.chatOf k).map fun _ => w.resetKey k
  | .lose i => w.pushes[i]?.map fun p =>
    ({ w with pushes := w.pushes.eraseIdx i } : CounterWorld).update p.key fun c =>
      { c with excused := excuseAll c.excused [p.id] }

/-- The quiescent moves to try, in a fixed order (the tests' quiescence): what the host feeds first (pushes,
acknowledgements, stored read-alls, changed confirmed bits), then the machine's work. -/
def quiescentMoves (w : CounterWorld) : List CtChoice :=
  [.push 0] ++ (w.chats.flatMap fun c => c.pendingReads.map (.ack c.key ·)) ++ w.chats.map (.wantReadAll ·.key) ++
    w.chats.map (.stats ·.key) ++ [.deliver 0, .perform 0, .answer 0, .fire 0]

/-- The key's confirmed bit (false without stats). -/
def confirmedOf (w : CounterWorld) (k : Counters.Key) : Bool := ((w.chatOf k).map (·.confirmed)).getD false

/-- The host's stats view reports every change of a key's confirmed bit (a Postbox view emits once per transaction, and
the host compares each emission with what it told the machine): a key whose bit moved in a step is told again, its
`told` entry gone. Without it the world could skip a bit that flipped twice between two feeds (confirmed by a commit,
unconfirmed by a push before the feed), leaving a shown key unconfirmed with nothing asking it. -/
def noteStats (before after : CounterWorld) : CounterWorld :=
  { after with told := after.told.filter fun e => before.confirmedOf e.1 == after.confirmedOf e.1 }

/-- A move with the host's stats view: what the combined world's step does (`UWorld.next`). -/
def move (w : CounterWorld) (c : CtChoice) : Option CounterWorld := (w.next c).map (noteStats w)

/-! What the theorems say, and their Boolean forms for the tests. -/

/-- Excused from agreement: a lost event's id, one in flight, one read locally and not yet acknowledged. -/
def exempt (w : CounterWorld) (c : CtChat) (id : Nat) : Prop :=
  id ∈ c.excused ∨ id ∈ w.inFlight c.key ∨ id ∈ c.pendingReads

def exemptB (w : CounterWorld) (c : CtChat) (id : Nat) : Bool :=
  c.excused.contains id || (w.inFlight c.key).contains id || c.pendingReads.contains id

/-- Nothing excused: no lost event's id, nothing in flight, no local read or read-all pending. -/
def Exact (w : CounterWorld) (c : CtChat) : Prop :=
  c.excused = [] ∧ w.inFlight c.key = [] ∧ c.pendingReads = [] ∧ c.readAll = none

def exactChatB (w : CounterWorld) (c : CtChat) : Bool :=
  c.excused.isEmpty && (w.inFlight c.key).isEmpty && c.pendingReads.isEmpty && c.readAll.isNone

def invB (w : CounterWorld) : Bool := w.chats.all fun c => (c.index.map CounterIndex.Inv.b).getD true

/-- Outside its holes and the exceptions, a key's known members are the server's (a read-all pending aside). -/
def agreeB (w : CounterWorld) : Bool :=
  w.chats.all fun c =>
    match c.index with
    | none => true
    | some i =>
      c.readAll.isSome || (List.range (c.top + 2)).all fun id =>
        !i.known id || w.exemptB c id || (i.members.contains id == c.server.contains id)

/-- A confirmed key with nothing excused counts what the server counts. -/
def exactB (w : CounterWorld) : Bool :=
  w.chats.all fun c =>
    match c.index with
    | none => true
    | some i => !(i.confirmed && w.exactChatB c) || i.count == c.server.length

/-! The safety invariant's clauses (plan 4, Task 2: checked by the sessions before the proofs read them; their Props
are in `Proofs/Counters/`). -/

/-- The server's ids, each once, within `[1, top]`. -/
def serverOkB (w : CounterWorld) : Bool :=
  w.chats.all fun c => decide c.server.Nodup && c.server.all fun id => 1 ≤ id && id ≤ c.top

/-- Every hole within `[1, top]`. -/
def holesOkB (w : CounterWorld) : Bool :=
  w.chats.all fun c => match c.index with
    | some i => i.holes.all fun h => 1 ≤ h.1 && h.2 ≤ c.top
    | none => true

/-- The recorded answers' places in the server's order. -/
def answeredAts (w : CounterWorld) : List Nat :=
  w.answered.flatMap fun a => match a.2 with
    | .confirm rows => rows.map (·.answeredAt)
    | .fill _ _ _ _ _ answeredAt _ _ => [answeredAt]
    | .read .. => []

/-- Every push's and every id's latest event's place below the next one, every recorded answer's at most it; each id's
latest event once. -/
def freshB (w : CounterWorld) : Bool :=
  w.pushes.all (·.seq < w.seq) && w.answeredAts.all (· ≤ w.seq) &&
    w.chats.all fun c => decide (c.lastEvent.map (·.1)).Nodup && c.lastEvent.all (·.2 < w.seq)

/-- A push in flight is not newer than its id's latest event; when it is that event (not stale), the server counts the
id exactly when the push says so. -/
def pushTruthB (w : CounterWorld) : Bool :=
  w.pushes.all fun p =>
    match w.chatOf p.key with
    | some c =>
      match c.lastEvent.find? (·.1 == p.id) with
      | some e => decide (p.seq ≤ e.2) && (e.2 != p.seq || c.server.contains p.id == (p.kind == .member))
      | none => false
    | none => false

/-- A local read pending: once, and not a member unless excused. -/
def pendingOkB (w : CounterWorld) : Bool :=
  w.chats.all fun c => decide c.pendingReads.Nodup && c.pendingReads.all fun id =>
    !((c.index.map (·.members.contains id)).getD false) || c.excused.contains id

/-- An answer's snapshot of key `k` (`seen`: the server's ids when it answered) where its commit would write (the key's
version still `version`, no read-all stored): its ids once, within the key's top, and every id the server's as `seen`
has it unless exempt. -/
def snapshotOkB (w : CounterWorld) (k : Counters.Key) (version : Option Nat) (seen : List Nat) : Bool :=
  match w.chatOf k with
  | some c =>
    w.versionOf k != version || c.readAll.isSome ||
      (decide seen.Nodup && seen.all (fun id => 1 ≤ id && id ≤ c.top) &&
        (List.range (c.top + 2)).all fun id => seen.contains id == c.server.contains id || w.exemptB c id)
  | none => true

/-- Every recorded answer is the server's at its answer (its count, top and page from its snapshot), and its snapshot
still holds where its commit would write. -/
def rowsOkB (w : CounterWorld) : Bool :=
  w.answered.all fun a => match a.2 with
    | .confirm rows => rows.all fun r =>
      r.count == r.seen.length && r.topCounted == r.seen.contains r.top && r.seen.all (· ≤ r.top) &&
        (w.chatOf r.key).all (fun c => decide (r.top ≤ c.top)) && w.snapshotOkB r.key r.version r.seen
    | .fill k lo hi page count _ version seen =>
      count == seen.length && page == seen.filter (CounterIndex.inRange lo hi) && w.snapshotOkB k version seen
    | .read .. => true

/-- A read-all of a key is asked only while the store holds one, at most its version (its answer clears the key's
server, so the key's snapshots wait for its commit, which moves the version): a stored read-all at most its key's index
version; every read-all wanted, and every one at its request, its send and its request out, at most the stored one; a
committing one at most a stored one; every running one at most its key's index version; the read-alls wanted and the
ones running one per key; a wanted one newer than a running one of its key. -/
def readAllsOkB (w : CounterWorld) : Bool :=
  let ra := fun k => (w.chatOf k).bind (·.readAll)
  let iv := fun k => ((w.chatOf k).bind (·.index)).map (·.version)
  let atMost : Option Nat → Nat → Bool := fun o v => (o.map fun v' => decide (v ≤ v')).getD false
  (w.chats.all fun c => (c.readAll.map fun v => atMost (c.index.map (·.version)) v).getD true) &&
  (w.requests.all fun q => match q.2.1 with
    | .readAll k v => atMost (ra k) v
    | _ => true) &&
  (w.effects.all fun e => match e with
    | .send _ (.readAll k v) => atMost (ra k) v
    | _ => true) &&
  (match w.core with
   | some s =>
     (s.wanted.all fun x => match x with
       | .readAll k v => atMost (ra k) v
       | _ => true) &&
     (s.running.all fun o => match o.request with
       | .readAll k v =>
         atMost (iv k) v && (match o.stage with
           | .request => atMost (ra k) v
           | .committing => (ra k).all fun v' => decide (v ≤ v'))
       | _ => true) &&
     decide ((s.wanted.filterMap fun x => match x with
       | .readAll k _ => some k
       | _ => none).Nodup) &&
     decide ((s.running.filterMap fun o => match o.request with
       | .readAll k _ => some k
       | _ => none).Nodup) &&
     (s.wanted.all fun x => match x with
       | .readAll k v => s.running.all fun o => match o.request with
         | .readAll k' v0 => k' != k || decide (v0 < v)
         | _ => true
       | _ => true)
   | none => true)

/-- A recorded answer's snapshot of key `k` (answered at `at'`) where its commit would write (the key's version still
`version`, no read-all stored): the server's as `seen` has it on every id whose latest event the answer saw; the
index's on every id it knows, unless excused, read locally, or under a push older than the answer. -/
def recordOkB (w : CounterWorld) (k : Counters.Key) (version : Option Nat) (at' : Nat) (seen : List Nat) : Bool :=
  match w.chatOf k with
  | some c =>
    w.versionOf k != version || c.readAll.isSome ||
      (List.range (c.top + 2)).all fun id =>
        (!c.seenBy id at' || seen.contains id == c.server.contains id) &&
        (match c.index with
          | some i => !i.known id || i.members.contains id == seen.contains id || c.excused.contains id ||
              c.pendingReads.contains id || w.pushes.any (fun p => p.key == k && p.id == id && p.seq < at')
          | none => true)
  | none => true

/-- Every recorded answer's snapshot, `recordOkB`: the form the proofs carry from one move to the next. -/
def recordsOkB (w : CounterWorld) : Bool :=
  w.answered.all fun a => match a.2 with
    | .confirm rows => rows.all fun r => w.recordOkB r.key r.version r.answeredAt r.seen
    | .fill k _ _ _ _ at' version seen => w.recordOkB k version at' seen
    | .read .. => true

/-- The fewest ids where a ghost `U` (what the count counts beyond the known members: `count − known members` ids, each
unknown or excused, none a member) and the server disagree, unknown and not exempt (plan 4's D5, revised: an excused id
the index knows as no member can carry the count's surplus too, as after an equal count over a lost event's id): the
unknown ids the server counts, not exempt, taken first; then the exempt candidates (free); then the others (one each).
`none`: no such `U` (fewer candidates than it needs). -/
def minErrors (w : CounterWorld) (c : CtChat) (i : CounterIndex) : Option Nat :=
  let candidates := (List.range (c.top + 2)).filter fun id =>
    (!i.known id || c.excused.contains id) && !i.members.contains id
  let must := (candidates.filter fun id => c.server.contains id && !w.exemptB c id).length
  let free := (candidates.filter fun id => w.exemptB c id).length
  let m := i.count - i.members.length
  if candidates.length < m then none else some ((must - m) + (m - must - free))

/-- A confirmed key without a stored read-all counts what the server counts, but for errors its excused ids pay for:
agreement and exactness joined (with nothing exempt, no error: the count is the server's). -/
def countOkB (w : CounterWorld) : Bool :=
  w.chats.all fun c => match c.index with
    | some i => !i.confirmed || c.readAll.isSome || (w.minErrors c i).any (· ≤ c.excused.length)
    | none => true

/-- The safety invariant, every clause. -/
def ctInvB (w : CounterWorld) : Bool :=
  w.invB && w.agreeB && w.exactB && w.serverOkB && w.holesOkB && w.freshB && w.pushTruthB && w.pendingOkB &&
    w.rowsOkB && w.countOkB && w.readAllsOkB && w.recordsOkB

/-! The machine's liveness invariant's clauses (plan 4, Task 4: checked by the sessions before
`Proofs/Counters/Live.lean` reads them). -/

/-- Timer `t` on its way: its start, running, or fired and waiting in the inbox. -/
def timerOnWay (w : CounterWorld) (t : Token) : Bool :=
  w.effects.any (fun e => match e with | .startTimer t' _ => t' == t | _ => false) || w.timers.contains t ||
    w.inbox.any fun x => match x with | .timerFired t' => t' == t | _ => false

/-- Running operation `o` has its one item on its way: at the request stage its send, its request out or its answer in
the inbox; committing, its commit or its `committed` input. -/
def opOnWay (w : CounterWorld) (o : Counters.Op) : Bool :=
  match o.stage with
  | .request =>
    w.effects.any (fun e => match e with | .send t _ => t == o.token | _ => false) ||
      w.requests.any (·.1 == o.token) ||
      w.inbox.any fun x => match x with | .answered t _ => t == o.token | _ => false
  | .committing =>
    w.effects.any (fun e => match e with | .commit t _ => t == o.token | _ => false) ||
      w.inbox.any fun x => match x with | .committed t _ => t == o.token | _ => false

/-- The host feeds key `k`'s confirmed bit: the `stats` move is enabled. -/
def statsEnabled (w : CounterWorld) (k : Counters.Key) : Bool :=
  match w.chatOf k with
  | some c =>
    match c.index with
    | some i => w.visible.contains k && w.told.find? (·.1 == k) != some (k, i.confirmed)
    | none => false
  | none => false

/-- The machine asks key `k`, or will: arriving, wanted (a confirmation backing off is wanted again), running, a
re-ask timer, or to be asked again when its running confirmation ends. -/
def covered (s : Counters.State) (k : Counters.Key) : Bool :=
  s.arriving.contains k || s.wanted.contains (.confirm k) || s.busy (.confirm k) || s.reAskTimers.any (·.1 == k) ||
    s.unsettled.contains k

/-- While the machine runs: its operations' tokens distinct and fresh, each with its item on its way; no ready want
left unstarted with a slot free; every timer slot's timer on its way; nothing ended (the world fails transiently only);
no cancel; an arrival with its quiet timer; the machine's screen the world's; every shown key not confirmed whose bit
the host will not feed covered; and a confirmation's keys at its `committed` input in the inbox asked again, confirmed,
fed, or covered other than by that confirmation (unsettled, arriving, wanted, a re-ask timer). -/
def liveOnB (w : CounterWorld) (s : Counters.State) : Bool :=
  decide (s.running.map (·.token)).Nodup && s.running.all (fun o => decide (o.token.n < s.nextToken)) &&
    (decide (Counters.limit ≤ s.running.length) || s.nextRequest.isNone) &&
    s.running.all w.opOnWay &&
    s.waiting.all (fun x => x.timer.all w.timerOnWay) && s.quietTimer.all w.timerOnWay &&
    s.capTimer.all w.timerOnWay && s.reAskTimers.all (fun e => w.timerOnWay e.2) &&
    s.settleTimers.all (fun e => w.timerOnWay e.2) && s.ended.isEmpty &&
    w.effects.all (fun e => match e with | .cancel _ => false | _ => true) &&
    (s.arriving.isEmpty || s.quietTimer.isSome) && s.visible == w.visible &&
    w.visible.all (fun k => w.confirmedOf k || w.statsEnabled k || covered s k) &&
    s.running.all fun o =>
      match o.stage, o.request with
      | .committing, .confirm keys =>
        w.inbox.all fun x =>
          match x with
          | .committed t (.done again _) =>
            t != o.token || keys.all fun k =>
              !w.visible.contains k || again.contains k || w.confirmedOf k || w.statsEnabled k ||
                s.unsettled.contains k || s.arriving.contains k || s.wanted.contains (.confirm k) ||
                s.reAskTimers.any (·.1 == k)
          | _ => true
      | _, _ => true

/-- The machine's liveness invariant: its clauses while it runs. -/
def ctLiveB (w : CounterWorld) : Bool :=
  match w.core with
  | some s => w.liveOnB s
  | none => true

def quietB (w : CounterWorld) : Bool :=
  w.effects.isEmpty && w.requests.isEmpty && w.timers.isEmpty && w.inbox.isEmpty && w.pushes.isEmpty &&
    w.chats.all fun c => c.pendingReads.isEmpty && c.readAll.isNone

/-- Every shown key is confirmed. -/
def visibleConfirmedB (w : CounterWorld) : Bool :=
  w.visible.all fun k => ((w.chatOf k).map (·.confirmed)).getD false

end CounterWorld

/-- The combined world: the M3 world and the counters'. -/
structure UWorld where
  main : World
  ct : CounterWorld
  deriving Repr, Inhabited

inductive UChoice where
  | main (c : Choice)
  | ct (c : CtChoice)
  deriving DecidableEq, Repr, Inhabited

def UChoice.quiescent : UChoice → Bool
  | .main c => c.quiescent
  | .ct c => c.quiescent

/-- What an M3 step does to the counters: a kill and a launch take its machine with the app's; the account reset's and
a first launch's commits reset the chat keys of the chats their page lists from the server's counts. -/
def CounterWorld.afterMain (w : CounterWorld) (main : World) : Choice → CounterWorld
  | .kill => w.killed
  | .launch => if main.store.state.isSome then w.launched else w
  | .commitAccountReset i =>
    match main.accountResetAnswers[i]? with
    | some answer => if main.store.state.isSome then w.resetListed (listedPeers answer.2.2) else w
    | none => w
  | .commitFirstLaunch i =>
    match main.firstLaunchAnswers[i]? with
    | some answer => if main.store.state.isNone then (w.resetListed (listedPeers answer.2.2)).launched else w
    | none => w
  | _ => w

def UWorld.next (w : UWorld) : UChoice → Option UWorld
  | .main c => (w.main.next c).map fun main => { main, ct := w.ct.noteStats (w.ct.afterMain w.main c) }
  | .ct c => (w.ct.move c).map fun ct => { w with ct }

inductive UStep : UWorld → UWorld → Prop
  | next (c : UChoice) : w.next c = some w' → UStep w w'

/-- A quiescent move of the combined world: an M3 quiescent step, or a counters one. -/
inductive UQuiescentStep : UWorld → UWorld → Prop
  | main (c : Choice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) →
      w.next (.main c) = some w' → UQuiescentStep w w'
  | ct (c : CtChoice) : c.quiescent = true → w.next (.ct c) = some w' → UQuiescentStep w w'

inductive UQuiescentRun : UWorld → UWorld → Prop
  | refl (w : UWorld) : UQuiescentRun w w
  | step : UQuiescentStep w w' → UQuiescentRun w' w'' → UQuiescentRun w w''

/-- Every key's server side well formed: its ids at or below its top, each once; no stats yet; no server event in the
ghost order yet. -/
def CtChat.Initial (c : CtChat) : Prop :=
  c.server.Nodup ∧ (∀ id ∈ c.server, 1 ≤ id ∧ id ≤ c.top) ∧ c.index = none ∧ c.pendingReads = [] ∧ c.readAll = none ∧
    c.excused = [] ∧ c.lastEvent = []

inductive UReachable : UWorld → Prop
  | initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (chats : List CtChat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      (chats.map (·.key)).Nodup → (∀ c ∈ chats, c.Initial) →
      UReachable { main := World.initial shape baseDate limits policy ptsTotalLimit, ct := { chats } }
  /-- A fresh login (M8a): the M3 world's fresh base. -/
  | fresh (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat)
      (resetPage : Nat) (chats : List CtChat) :
    shape.chats.Nodup → 0 < limits.differenceSlice → 0 < limits.channelTooLongMessages →
      (chats.map (·.key)).Nodup → (∀ c ∈ chats, c.Initial) →
      UReachable { main := World.fresh shape baseDate limits policy ptsTotalLimit resetPage, ct := { chats } }
  | step : UReachable w → UStep w w' → UReachable w'

/-- Nothing of the counters' in flight, nothing pending. -/
def CountersQuiet (w : CounterWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.timers = [] ∧ w.inbox = [] ∧ w.pushes = [] ∧ w.answered = [] ∧
    ∀ c ∈ w.chats, c.pendingReads = [] ∧ c.readAll = none

end Model

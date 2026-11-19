import Model.CounterWorld
import Model.Run

/-! The counters world (unread counters plan 3, Task 3): a shown key is confirmed by one request; a push the answer
already counted is not counted twice; a dropped push is named (`excused`) until a reset learns its id; a local read is
−1 at once and exact once acknowledged; a read-all zeroes the key and confirms it on its acknowledgement, a page during
it keeps zero, a mention in flight when the server clears it is named; a confirmation under a pending local read leaves
the key unconfirmed and the re-ask after the acknowledgement confirms it; a raced confirmation is asked again; a kill
mid-confirmation asks again after the launch; a jump fills the lowest hole. Seeded random sessions (events delivered or
lost, local reads and read-alls, pages, the screen, jumps, faults, kills, launches, the account reset) check after
every step every index's invariants, agreement outside the exceptions and a confirmed exact key's count; the session
then shows every key and quiesces, which must leave every key confirmed and, exact, equal to the server's. A failing
`#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.CounterWorldTests

def chat (peer : Nat) (kind : Counters.Kind := .mention) : Counters.Key := { peer, thread := none, kind }
def topic (peer thread : Nat) (kind : Counters.Kind := .mention) : Counters.Key := { peer, thread := some thread, kind }
def ck := chat 1
def ck2 := chat 2 .reaction
def ck3 := topic 3 7

/-- An index that knows every id: the server's members, no hole, confirmed. -/
def knowing (server : List Nat) : CounterIndex := { members := server, count := server.length, confirmed := true }

/-- The chats an account reset's or a first launch's page lists: `ck`'s and `ck3`'s (a topic key, which a reset never
writes); `ck2`'s chat is left out. -/
def testListed : List PeerId := [.user ⟨1⟩, .channel ⟨3⟩]

def start : CounterWorld :=
  { chats := [{ key := ck, server := [10, 20], top := 30, chat := some (.user ⟨1⟩) },
              { key := ck2, server := [5], top := 9 },
              { key := ck3, server := [], top := 4, chat := some (.channel ⟨3⟩) }],
    core := some Counters.initial }

def startKnowing : CounterWorld :=
  { start with chats := start.chats.map fun c => if c.key == ck then { c with index := some (knowing c.server) } else c }

def go (w : CounterWorld) (cs : List CtChoice) : CounterWorld := cs.foldl (fun w c => (w.move c).getD w) w

def quiesce (fuel : Nat) (w : CounterWorld) : CounterWorld :=
  match fuel with
  | 0 => w
  | n + 1 =>
    match w.quiescentMoves.findSome? w.move with
    | some w' => quiesce n w'
    | none => w

def indexOf (w : CounterWorld) (k : Counters.Key) : CounterIndex := ((w.chatOf k).bind (·.index)).getD default
def chatOf (w : CounterWorld) (k : Counters.Key) : CtChat := (w.chatOf k).getD default

-- A shown key is confirmed by one request: no stats before, its answer's count and a hole up to its top after.
def shown := quiesce 100 (go start [.show [ck]])
#guard (indexOf shown ck).confirmed && (indexOf shown ck).count == 2 && (indexOf shown ck).holes == [(1, 30)]
#guard shown.log == [.confirm [ck]]

-- The request out; the steps up to it.
def upToSend (w : CounterWorld) : CounterWorld :=
  go w [.show [ck], .perform 0, .perform 0, .fire 0, .deliver 0, .perform 0]
#guard (upToSend start).requests.length == 1

-- A new mention in flight when the server answers: the answer counts it, the reset learns it as its top, and the push
-- applied after the commit counts nothing more.
def inFlight := go (upToSend start) [.member ck 31 true, .answer 0, .deliver 0, .perform 0, .push 0]
#guard (indexOf inFlight ck).count == 3 && (chatOf inFlight ck).server.length == 3 && (indexOf inFlight ck).confirmed
#guard (indexOf inFlight ck).members == [31]

-- A dropped read elsewhere is named; the next confirmation, its count different, resets the key and learns the id.
def dropped := go shown [.seen ck 10 false]
#guard (chatOf dropped ck).excused == [10] && (indexOf dropped ck).count == 2
def reShown := quiesce 100 (go dropped [.show [], .show [ck]])
#guard (indexOf reShown ck).count == 1 && (indexOf reShown ck).confirmed && (chatOf reShown ck).excused == []

-- A local read is −1 at once; acknowledged, the key is exact.
def readOne := go startKnowing [.readLocal ck 10]
#guard (indexOf readOne ck).count == 1 && (indexOf readOne ck).confirmed && (chatOf readOne ck).pendingReads == [10]
def acked := go readOne [.ack ck 10]
#guard (chatOf acked ck).server == [20] && (chatOf acked ck).pendingReads == [] && (indexOf acked ck).count == 1

-- A read-all zeroes the key; sent, answered and committed, it confirms it.
def readAll := quiesce 100 (go startKnowing [.readAllLocal ck])
#guard (indexOf readAll ck).count == 0 && (indexOf readAll ck).confirmed && (chatOf readAll ck).server == [] &&
  (chatOf readAll ck).readAll == none && readAll.log == [.readAll ck (indexOf (go startKnowing [.readAllLocal ck]) ck).version]

-- A page during a pending read-all keeps zero, unconfirmed; the read-all's commit confirms it.
def pageDuring := go startKnowing [.readAllLocal ck, .page ck]
#guard (indexOf pageDuring ck).count == 0 && !(indexOf pageDuring ck).confirmed
#guard (indexOf (quiesce 100 pageDuring) ck).confirmed && (indexOf (quiesce 100 pageDuring) ck).count == 0

-- A mention in flight when the server clears it is named; a later reset learns it.
def readAllRaced := go startKnowing [.readAllLocal ck, .member ck 31 true, .wantReadAll ck, .deliver 0, .perform 0,
  .answer 0, .deliver 0, .perform 0, .push 0]
#guard (indexOf readAllRaced ck).count == 1 && (chatOf readAllRaced ck).server == [] &&
  (chatOf readAllRaced ck).excused == [31]
def readAllLearned := go readAllRaced [.page ck]
#guard (indexOf readAllLearned ck).count == 0 && (chatOf readAllLearned ck).excused == []

-- A newer read-all stored while one runs: the first's commit leaves the key to it, unconfirmed; the second, sent after,
-- confirms the key (the host's `endMessageCounterReadAll`: the first's touch would move the version the second carries).
def readAllTwice := go startKnowing [.readAllLocal ck, .wantReadAll ck, .perform 0, .member ck 31 true, .push 0,
  .readAllLocal ck, .answer 0, .deliver 0, .perform 0]
#guard (chatOf readAllTwice ck).readAll.isSome && !(indexOf readAllTwice ck).confirmed && readAllTwice.log.length == 1
def readAllTwiceDone := quiesce 100 readAllTwice
#guard (indexOf readAllTwiceDone ck).confirmed && (indexOf readAllTwiceDone ck).count == 0 &&
  (chatOf readAllTwiceDone ck).readAll == none && readAllTwiceDone.log.length == 2

-- The ghost `cleared` (plan 4, Task 7): a read-all's answer sets it; a zero that changes the index resets it; a zero of
-- a key already zero keeps it.
def readAllAnswered := go startKnowing [.readAllLocal ck, .wantReadAll ck, .perform 0, .answer 0]
#guard (chatOf readAllAnswered ck).cleared && !(chatOf (go startKnowing [.readAllLocal ck]) ck).cleared
#guard !(chatOf (go readAllAnswered [.member ck 31 true, .push 0, .readAllLocal ck]) ck).cleared
#guard (chatOf (go readAllAnswered [.readAllLocal ck]) ck).cleared

-- A confirmation under a pending local read leaves the key unconfirmed; acknowledged, it is asked again and confirmed.
def shownKnowing := quiesce 100 (go startKnowing [.show [ck]])
#guard (indexOf shownKnowing ck).confirmed && (indexOf shownKnowing ck).count == 2
def guarded := go shownKnowing [.readLocal ck 10, .show [], .show [ck], .perform 0, .perform 0, .fire 0, .deliver 0,
  .perform 0, .answer 0, .deliver 0, .perform 0]
#guard !(indexOf guarded ck).confirmed && (indexOf guarded ck).count == 1
def guardedAcked := quiesce 200 (go guarded [.ack ck 10])
#guard (indexOf guardedAcked ck).confirmed && (indexOf guardedAcked ck).count == 1

-- A confirmation raced by an update is asked again.
def raced := go (upToSend startKnowing) [.member ck 25 true, .push 0, .answer 0, .deliver 0, .perform 0]
#guard (indexOf raced ck).count == 3 && raced.log.length == 1
def racedDone := quiesce 200 raced
#guard racedDone.log.length == 2 && (indexOf racedDone ck).confirmed && (indexOf racedDone ck).count == 3

-- A kill mid-confirmation takes the request with it; shown after the launch, the key is asked again.
def killed := quiesce 100 (go ((upToSend start).killed.launched) [.show [ck]])
#guard killed.log.length == 2 && (indexOf killed ck).confirmed && (indexOf killed ck).count == 2

-- A jump fills the lowest hole below the lowest member.
def holed : CounterWorld :=
  { start with chats := start.chats.map fun c =>
      if c.key == ck then { c with index := some (CounterIndex.resetFrom 0 30 2 true []) } else c }
def jumped := quiesce 100 (go holed [.jump ck])
#guard (indexOf jumped ck).members == [10, 20] && (indexOf jumped ck).holes == [] && jumped.log == [.fill ck 1 30]

-- Races the sessions found, each in plan 2's Swift too:
-- an answer taken before a local read's acknowledgement and written after it is raced (the acknowledgement moves the
-- version), so the key keeps its −1 and is asked again;
def ackRaced := go startKnowing [.readLocal ck 10, .show [ck], .perform 0, .perform 0, .fire 0, .deliver 0, .perform 0,
  .answer 0, .ack ck 10, .deliver 0, .perform 0]
#guard (indexOf ackRaced ck).count == 1 && (chatOf ackRaced ck).server == [20]
#guard (indexOf (quiesce 200 ackRaced) ck).confirmed && (indexOf (quiesce 200 ackRaced) ck).count == 1
-- a fill wanted before a local read-all and committed under it writes nothing;
def fillUnderReadAll := go holed [.jump ck, .readAllLocal ck, .perform 0, .answer 0, .deliver 0, .perform 0]
#guard (indexOf fillUnderReadAll ck).members == [] && (indexOf fillUnderReadAll ck).count == 0
-- an equal count confirming a key while a push it already reflects is in flight names that id: applied, the push counts
-- again.
def equalInFlight := go startKnowing [.seen ck 10 true, .member ck 25 false, .page ck, .push 0]
#guard (chatOf equalInFlight ck).excused.contains 10 && (indexOf equalInFlight ck).count == 1 &&
  (chatOf equalInFlight ck).server.length == 2

/-- The chats' keys. -/
def keys : List Counters.Key := start.chats.map (·.key)

/-- One random step: a kill, a launch, the account reset, or a counters choice drawn at random. -/
def randomStep (w : CounterWorld) (r : Rng) : CounterWorld × Rng :=
  let kind := r.below 30
  let pick := kind.rng.below 3
  let idDraw := pick.rng.below 40
  let flip := idDraw.rng.below 2
  let n := idDraw.value
  let k := (keys[pick.value]?).getD ck
  let c := (w.chatOf k).getD default
  let within (len : Nat) : Nat := n % (max len 1)
  let member? := ((c.index.map (·.members)).getD []).head?
  let w' := match kind.value with
    | 0 => w.noteStats w.killed
    | 1 => if w.core.isNone then w.noteStats w.launched else w
    | 2 => w.noteStats (w.resetListed testListed)
    | 3 | 4 => (w.move (.member k (1 + n % (c.top + 1)) (flip.value == 0))).getD w
    | 5 => (w.move (.seen k ((c.server[within c.server.length]?).getD 0) (flip.value == 0))).getD w
    | 6 => (w.move (.delete k (1 + n % (max c.top 1)) (flip.value == 0))).getD w
    | 7 => (member?.bind fun id => w.move (.readLocal k id)).getD w
    | 8 => (w.move (.readAllLocal k)).getD w
    | 9 => (w.move (.show (((keys.zip [1, 2, 4]).filter fun p => n / p.2 % 2 == 1).map (·.1)))).getD w
    | 10 => (w.move (.jump k)).getD w
    | 11 => (w.move (.page k)).getD w
    | 12 => (w.move (.fail (within w.requests.length))).getD w
    | 13 | 14 => (w.move (.push (within w.pushes.length))).getD w
    | 15 => ((c.pendingReads.head?).bind fun id => w.move (.ack k id)).getD w
    | 16 | 17 | 18 => (w.move (.deliver (within w.inbox.length))).getD w
    | 19 | 20 | 21 => (w.move (.perform (within w.effects.length))).getD w
    | 22 | 23 => (w.move (.answer (within w.requests.length))).getD w
    | 24 | 25 => (w.move (.fire (within w.timers.length))).getD w
    | 26 => (w.move (.wantReadAll k)).getD w
    | 28 => (w.move (.reset k)).getD w
    | 29 => (w.move (.lose (within w.pushes.length))).getD w
    | _ => (w.move (.stats k)).getD w
  (w', flip.rng)

/-- After every step: the safety invariant, every clause (plan 4, Task 2): every index's invariants, agreement outside
the exceptions, a confirmed exact key's count, and what the proofs carry (the servers' and holes' shape, the ghost order,
push truth, pending reads, the answers' snapshots, the count clause). -/
def holds (w : CounterWorld) : Bool := w.ctInvB && w.ctLiveB

/-- `holds` after every move of `cs` from `w`. -/
def allHold (w : CounterWorld) (cs : List CtChoice) : Bool :=
  (cs.foldl (fun (acc : CounterWorld × Bool) c => let w' := (acc.1.move c).getD acc.1; (w', acc.2 && holds w'))
    (w, holds w)).2

-- A shown key's confirmed bit flips twice between two feeds (a re-ask's commit confirms it, a push unconfirms it before
-- the host feeds the change): the host's view reports every change (`noteStats`), so the key is asked again (plan 4,
-- Task 4: without it the key stayed unconfirmed with nothing asking it).
def flipped := go shown [.member ck 5 true, .push 0, .stats ck, .perform 0, .fire 0, .deliver 0, .perform 0,
  .answer 0, .deliver 0, .perform 0, .deliver 0, .member ck 6 true, .push 0]
#guard !(indexOf flipped ck).confirmed
#guard (indexOf (quiesce 500 flipped) ck).confirmed && (quiesce 500 flipped).quietB

-- A fill and a confirmation of one key in flight together: the confirmation's reset (its count differs) moves the
-- version, so the fill's commit is raced and the fill sent again; then both are done, the key confirmed, nothing in
-- flight (the liveness run's drain, plan 4 Task 5).
def holed3 : CounterWorld :=
  { start with chats := start.chats.map fun c =>
      if c.key == ck then { c with index := some (CounterIndex.resetFrom 0 30 3 false []) } else c }
def racedFill := go holed3 [.show [ck], .jump ck, .perform 0, .perform 0, .perform 0, .fire 0, .deliver 0,
  .perform 0, .answer 0, .answer 0, .deliver 1, .perform 0]
def fillsSent (w : CounterWorld) : Nat := (w.log.filter fun r => match r with | .fill .. => true | _ => false).length
#guard fillsSent racedFill == 1 && racedFill.requests.isEmpty && (indexOf racedFill ck).count == 2
#guard allHold holed3 [.show [ck], .jump ck, .perform 0, .perform 0, .perform 0, .fire 0, .deliver 0, .perform 0,
  .answer 0, .answer 0, .deliver 1, .perform 0]
def racedFillDone := quiesce 500 racedFill
#guard (indexOf racedFillDone ck).confirmed && racedFillDone.quietB && fillsSent racedFillDone == 2 &&
  holds racedFillDone

-- Plan 3's STOP-line shape: an unconfirmed key whose count is its known members, a hole holding the server's top (its
-- member event lost, excused); a confirmation answered with the top counted; a delete of the top applied before the
-- commit changes no stats (unknown, members = count) but moves the version, so the commit is raced and takes nothing;
-- asked again, the key ends confirmed at the server's count, the reset learning the top.
def topSteps : List CtChoice :=
  [.page ck, .member ck 25 true, .push 0, .member ck 26 true, .push 0, .member ck 30 false, .show [ck], .perform 0,
   .perform 0, .fire 0, .deliver 0, .perform 0, .answer 0, .delete ck 30 true, .push 0, .deliver 0, .perform 0]
def topDeleted := go start topSteps
#guard allHold start topSteps
#guard (indexOf topDeleted ck).members == [25, 26] && !(indexOf topDeleted ck).confirmed &&
  (chatOf topDeleted ck).excused.contains 30 && topDeleted.log.length == 1
def topDeletedDone := quiesce 500 topDeleted
#guard (indexOf topDeletedDone ck).confirmed && (indexOf topDeletedDone ck).count == 4 &&
  (chatOf topDeletedDone ck).excused == [] && topDeletedDone.log.length == 2 && holds topDeletedDone

/-- Quiescent moves until a request is out. -/
def untilRequest : Nat → CounterWorld → CounterWorld
  | 0, w => w
  | n + 1, w =>
    if !w.requests.isEmpty then w
    else match w.quiescentMoves.findSome? w.move with
      | some w' => untilRequest n w'
      | none => w

-- An unknown id deleted before a confirmation's commit while the key's count is its known members (member pushes of
-- unknown ids left count = members, unconfirmed; 10 stays unknown in the hole): the delete changes no stats but moves
-- the key's version, so the confirmation, which counted 10, is raced and asked again, and the key ends confirmed at the
-- server's count (taken, the answer would confirm one above the server, nothing excused).
def unknownDeleted : CounterWorld :=
  go (untilRequest 200 (go shown [.member ck 25 true, .push 0, .member ck 26 true, .push 0]))
    [.answer 0, .delete ck 10 true, .push 0]
#guard holds unknownDeleted && (indexOf unknownDeleted ck).count == 2 && !(indexOf unknownDeleted ck).confirmed
def unknownDeletedDone := quiesce 500 unknownDeleted
#guard (indexOf unknownDeletedDone ck).confirmed && (indexOf unknownDeletedDone ck).count == 3 &&
  (chatOf unknownDeletedDone ck).server == [20, 25, 26] && holds unknownDeletedDone && unknownDeletedDone.quietB &&
  unknownDeletedDone.log.length == 3

-- The answers' snapshots where their commits would write (plan 4, Task 6, `recordsOkB`), each exemption pinned by a
-- world that needs it. A member's seen event pushed but in flight across a confirmation's answer: the answer lacks 25,
-- the index still counts it, and only the push older than the answer excuses the index's side.
def rowOf (w : CounterWorld) (k : Counters.Key) : Option CtRow :=
  w.answered.findSome? fun a => match a.2 with
    | .confirm rows => rows.find? (·.key == k)
    | _ => none
def seenInFlight := go (untilRequest 200 (go shown [.member ck 25 true, .push 0])) [.seen ck 25 true, .answer 0]
#guard holds seenInFlight && (match rowOf seenInFlight ck with
  | some r => seenInFlight.versionOf ck == r.version && !r.seen.contains 25 &&
      (indexOf seenInFlight ck).members.contains 25 && !(chatOf seenInFlight ck).excused.contains 25 &&
      seenInFlight.pushes.any (fun p => p.id == 25 && p.seq < r.answeredAt)
  | none => false)
-- A member's seen event lost (excused), the answer, then its member event pushed and applied, changing nothing: the
-- server counts 25 again and the answer does not; only "the answer did not see the id's latest event" waives the
-- server's side.
def seenLost := go (untilRequest 200 (go shown [.member ck 25 true, .push 0, .seen ck 25 false]))
  [.answer 0, .member ck 25 true, .push 0]
#guard holds seenLost && (match rowOf seenLost ck with
  | some r => seenLost.versionOf ck == r.version && !r.seen.contains 25 && (chatOf seenLost ck).server.contains 25 &&
      !(chatOf seenLost ck).seenBy 25 r.answeredAt
  | none => false)

-- An equal-count page at its known members keeps the holes (plan 5; plan 4, Task 6's second Stage 0 finding had it drop
-- them, moving the version). A lost member event's id (1, excused) carries the count while 5 is left uncounted in the
-- hole; a confirmation answered then counts 5. Then 5 is deleted (its push in flight), 1 is deleted (lost), and an
-- equal-count page confirms the key at its known members: the hole stays, so 5 stays unknown and its delete, applied
-- after, moves the version; the confirmation does not leave the key confirmed at 3 against the server's one message.
def holesDropped := go (untilRequest 200 (go start [.reset ck2, .member ck2 1 false, .member ck2 6 true, .push 0,
  .show [ck2]])) [.answer 0, .delete ck2 5 true, .delete ck2 1 false, .page ck2, .push 0]
#guard holds holesDropped && (indexOf holesDropped ck2).holes == [(1, 9)] && (indexOf holesDropped ck2).confirmed &&
  (indexOf holesDropped ck2).count == 1
def holesDroppedDone := quiesce 500 holesDropped
#guard (indexOf holesDroppedDone ck2).confirmed && (indexOf holesDroppedDone ck2).count == 1 &&
  (chatOf holesDroppedDone ck2).server == [6] && holds holesDroppedDone && holesDroppedDone.quietB &&
  holesDroppedDone.log.length == 2

-- A jump's range from before a reset (plan 4, Task 8's Stage 0 finding): the fill asks the key's hole as it is at the
-- send ([1, 32], as Swift's executor reads it), not the jump's [1, 30], so it leaves no hole. Filling [1, 30] left
-- [31, 32] a hole and took the server's count, which counts 33, whose push was in flight on an id the index knew (above
-- its top): the push counted it again, 6 against 5, confirmed. Here the count is the known members, unconfirmed while
-- the server's 5 counts the push in flight, and the server's once it lands.
def staleJump := go (untilRequest 50 (go start [.reset ck, .jump ck, .member ck 31 true, .push 0, .member ck 32 false,
  .reset ck])) [.member ck 33 true, .answer 0, .deliver 0, .perform 0]
#guard holds staleJump && (indexOf staleJump ck).holes == [] && (indexOf staleJump ck).count == 4 &&
  !(indexOf staleJump ck).confirmed
def staleJumpPushed := go staleJump [.push 0]
#guard holds staleJumpPushed && (indexOf staleJumpPushed ck).count == 5 && (chatOf staleJumpPushed ck).server.length == 5

-- Two counts agree while the members differ: a known member the server no longer counts (excused) and two unknown ids
-- it counts; an equal-count page confirms the key, the error paid by the excused id; it is not exact.
def membersDiffer (excused : List Nat) : CounterWorld :=
  { start with chats := start.chats.map fun c =>
      if c.key == ck then
        { c with server := [7, 8], index := some { members := [5], holes := [(6, 10)], count := 2 }, excused }
      else c }
def membersDifferPaged := go (membersDiffer [5]) [.page ck]
#guard (indexOf membersDifferPaged ck).confirmed && (indexOf membersDifferPaged ck).holes == [(6, 10)] &&
  membersDifferPaged.countOkB && !membersDifferPaged.exactChatB (chatOf membersDifferPaged ck) && holds membersDifferPaged
-- Without the excuse, the count clause sees the error.
#guard !(go (membersDiffer []) [.page ck]).countOkB
-- An equal count whose surplus over the known members is an excused id the index knows as no member (its member event
-- lost above the hole), no id left unknown: that id carries the surplus (plan 4's D5, revised; seed 1072654).
def surplusExcused : CounterWorld :=
  { start with chats := start.chats.map fun c =>
      if c.key == ck then
        { c with server := [1, 10, 7, 11], excused := [11],
                 index := some { members := [1, 7, 10], holes := [(10, 10)], count := 4 } }
      else c }
def surplusExcusedPaged := go surplusExcused [.page ck]
#guard (indexOf surplusExcusedPaged ck).confirmed && surplusExcusedPaged.countOkB && holds surplusExcusedPaged

-- What Swift does that the world reaches (plan 4, Task 1). An account reset writes the chat keys its page lists only: a
-- key of a chat it leaves out keeps what it knows and its excuses, unconfirmed (batch 5: the gap's skipped updates may
-- have changed it, so the screen asks it).
def stale : CounterWorld :=
  { start with chats := start.chats.map fun c =>
      if c.key == ck then { c with index := some (knowing [10]) }
      else if c.key == ck2 then { c with index := some (knowing []), excused := [3] } else c }
def resetListedOnly := stale.resetListed testListed
#guard (indexOf resetListedOnly ck).count == 2 && (indexOf resetListedOnly ck).confirmed
#guard (indexOf stale ck2).confirmed && !(indexOf resetListedOnly ck2).confirmed &&
  (indexOf resetListedOnly ck2).members == (indexOf stale ck2).members &&
  (indexOf resetListedOnly ck2).holes == (indexOf stale ck2).holes &&
  (indexOf resetListedOnly ck2).count == (indexOf stale ck2).count && (chatOf resetListedOnly ck2).excused == [3]
-- A first launch gives the listed chat keys stats; the others stay without.
def firstLaunched := ({ start with core := none }.resetListed testListed).launched
#guard (chatOf firstLaunched ck).index.isSome && (chatOf firstLaunched ck2).index.isNone &&
  (chatOf firstLaunched ck3).index.isNone && firstLaunched.core.isSome
-- A chat's own reset (a channel's too-long answer, a topic reset): under a pending local read the key is left
-- unconfirmed with its count; otherwise it takes the server's.
def resetPending := go readOne [.reset ck]
#guard !(indexOf resetPending ck).confirmed && (indexOf resetPending ck).count == 1
def resetChat := go stale [.reset ck]
#guard (indexOf resetChat ck).confirmed && (indexOf resetChat ck).count == 2 && (indexOf resetChat ck).holes == [(1, 30)]
-- A push in flight lost at a kill (one without a pts): gone, its id named.
def lostAfterKill := go (go shown [.member ck 31 true]).killed [.lose 0]
#guard lostAfterKill.pushes == [] && (chatOf lostAfterKill ck).excused == [31] && holds lostAfterKill
-- Keys shown before the machine starts are fed at its start (the host's kept inputs), and asked.
def shownBeforeStart := quiesce 200 (go { start with core := none } [.show [ck]]).launched
#guard (indexOf shownBeforeStart ck).confirmed && shownBeforeStart.log == [.confirm [ck]]

/-- `quiesce`, checking `holds` after every move: the safety invariant holds in every world the quiescence passes too. -/
def quiesceHolds (fuel : Nat) (w : CounterWorld) : Bool × CounterWorld :=
  match fuel with
  | 0 => (true, w)
  | n + 1 =>
    match w.quiescentMoves.findSome? w.move with
    | some w' => if holds w' then quiesceHolds n w' else (false, w')
    | none => (true, w)

/-- `steps` random steps, checked after each; then the core launched, every key shown, and quiescence, checked after
every move, which must leave every key confirmed (and, exact, equal to the server's) and nothing in flight. -/
def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → CounterWorld → Rng → Bool × CounterWorld
    | 0, w, _ => (holds w, w)
    | n + 1, w, r =>
      if holds w then
        let (w', r') := randomStep w r
        loop n w' r'
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let shownAll := (w.move (.show keys)).getD w
  let (quietOk, ended) := quiesceHolds 3000 shownAll
  ok && holds shownAll && quietOk && holds ended && ended.quietB && ended.visibleConfirmedB

#guard (List.range 300).all fun seed => session (seed + 1) 60

/-- A session's quiesced end, every key shown. -/
def ended (seed steps : Nat) : CounterWorld :=
  let rec loop : Nat → CounterWorld → Rng → CounterWorld
    | 0, w, _ => w
    | n + 1, w, r => let (w', r') := randomStep w r; loop n w' r'
  let w := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  quiesce 3000 ((w.move (.show keys)).getD w)

-- The theorems' claim is not swallowed by what they excuse: most keys end exact (the sessions lose half of all events,
-- far more than a real network), and a write rarely makes a counted id known as not counted (`uncovered`).
def ends := (List.range 300).map fun s => ended (s + 1) 60
#guard 10 * (ends.foldl (fun a w => a + (w.chats.filter w.exactChatB).length) 0) ≥ 6 * (3 * ends.length)
#guard (ends.filter (·.uncoveredHits > 0)).length ≤ 15

/-- Quiescent moves until a request is out, none answered and no push applied. -/
def quiesceUntilRequest (fuel : Nat) (w : CounterWorld) : CounterWorld :=
  match fuel with
  | 0 => w
  | n + 1 =>
    if !w.requests.isEmpty then w
    else match (w.quiescentMoves.filter fun c => match c with | .answer _ | .push _ => false | _ => true).findSome? w.move with
      | some w' => quiesceUntilRequest n w'
      | none => w

-- Recording a non-member inside a hole moves the version, though the count stays (the reason the version cannot move
-- only on changes of the count): a confirmed key (count 2 over its hole, the server's 10 and 20 unknown to it) learns a
-- mention 25 and is asked again; the server answers 3, then 10 is read elsewhere and its push applied before the
-- commit. The version moved, so the commit is raced and the key asked again, ending at the server's 2. Had the record
-- kept the version, the commit would leave it confirmed at 3 (the answers' snapshots, `ctInvB`, fail from the push on);
-- the seeded sessions above do not reach this order.
def readBeforeCommitAsked := quiesceUntilRequest 40 (go shown [.member ck 25 true, .push 0])
#guard readBeforeCommitAsked.requests.length == 1
def readBeforeCommitAnswered := go readBeforeCommitAsked [.answer 0]
def readBeforeCommitRead := go readBeforeCommitAnswered [.seen ck 10 true, .push 0]
#guard (indexOf readBeforeCommitRead ck).nonMembers == [10] && (indexOf readBeforeCommitRead ck).count == 2
#guard (indexOf readBeforeCommitAnswered ck).version < (indexOf readBeforeCommitRead ck).version
#guard holds readBeforeCommitRead
def readBeforeCommitEnded := quiesceHolds 100 readBeforeCommitRead
#guard readBeforeCommitEnded.1 && (chatOf readBeforeCommitEnded.2 ck).server == [20, 25]
#guard (indexOf readBeforeCommitEnded.2 ck).count == 2 && (indexOf readBeforeCommitEnded.2 ck).confirmed

-- A kept-out push (a member push of an id read here, not yet acknowledged) in Swift's order
-- (`MessageHistoryTable.storedVersionCounterKinds`): unconfirmed, the version moved, then `seen`. A confirmed key whose
-- one counted member is that id goes to 0 unconfirmed and keeps its hole; recording `seen` first, while still
-- confirmed, would drop the hole at count 0 as a confirmed key's write does.
def keptOutLast : CtChat :=
  CounterWorld.applyPush
    { key := ck, top := 10, pendingReads := [12],
      index := some { members := [12], count := 1, confirmed := true, holes := [(1, 10)], version := 3 } }
    { key := ck, id := 12, kind := .member, seq := 0 }
#guard keptOutLast.index.map (fun i => (i.count, i.confirmed, i.holes, i.version)) == some (0, false, [(1, 10)], 5)

-- An equal-count confirmation, then a member push inside the hole it already counted: the key counts 2 over its hole;
-- 25 becomes a member (its push in flight) and 10 is read elsewhere (its push lost, so 10 is named); an unknown id's
-- delete unconfirms the key, which is asked again. The server answers 2, equal, so the commit only confirms (the version
-- stays); 25's push applied after learns it as a member without counting it again (2, not 3), unconfirms the key (no
-- answer listed it), and the re-ask confirms 2.
def equalThenPush := go shown [.member ck 25 true, .seen ck 10 false, .delete ck 15 true, .push 1]
#guard allHold shown [.member ck 25 true, .seen ck 10 false, .delete ck 15 true, .push 1]
def equalThenPushAsked := quiesceUntilRequest 40 equalThenPush
#guard equalThenPushAsked.requests.length == 1 && equalThenPushAsked.pushes.map (·.id) == [25] && holds equalThenPushAsked
def equalThenPushConfirmed := go equalThenPushAsked [.answer 0, .deliver 0, .perform 0]
#guard (indexOf equalThenPushConfirmed ck).confirmed && (indexOf equalThenPushConfirmed ck).count == 2 &&
  (indexOf equalThenPushConfirmed ck).version == (indexOf equalThenPushAsked ck).version
def equalThenPushApplied := go equalThenPushConfirmed [.push 0]
#guard allHold equalThenPushAsked [.answer 0, .deliver 0, .perform 0, .push 0]
#guard (indexOf equalThenPushApplied ck).members == [25] && (indexOf equalThenPushApplied ck).count == 2
def equalThenPushEnded := quiesceHolds 200 equalThenPushApplied
#guard equalThenPushEnded.1 && (indexOf equalThenPushEnded.2 ck).confirmed && (indexOf equalThenPushEnded.2 ck).count == 2 &&
  (chatOf equalThenPushEnded.2 ck).server == [20, 25]

-- A read elsewhere and a new member both dropped, then an equal count: the server's count stays 2 (10 read, 25 counted,
-- neither push delivered), so after an unknown id's delete unconfirms the key the answer equals the index and only
-- confirms (the version stays); both ids are named, so the count clause holds with the members differing.
def bothDropped := go shown [.seen ck 10 false, .member ck 25 false, .delete ck 15 true, .push 0]
#guard allHold shown [.seen ck 10 false, .member ck 25 false, .delete ck 15 true, .push 0]
#guard (chatOf bothDropped ck).excused == [10, 25] && !(indexOf bothDropped ck).confirmed
def bothDroppedEnded := quiesceHolds 200 bothDropped
#guard bothDroppedEnded.1 && (indexOf bothDroppedEnded.2 ck).confirmed && (indexOf bothDroppedEnded.2 ck).count == 2 &&
  (indexOf bothDroppedEnded.2 ck).version == (indexOf bothDropped ck).version &&
  (chatOf bothDroppedEnded.2 ck).excused == [10, 25]

-- A confirmed key wrong with nothing to ask it again (the map's Open issues, "confirmed means exact: what is left": the
-- target is a confirmed key always exact, and one the client cannot keep exact unconfirmed and asked again; the model
-- does not take Swift's forget rules yet). The
-- account reset counts 10 and 20 in the hole; 12 is counted, then not counted, the second push applied first; an equal
-- count confirms, naming 12 (its first push still in flight). 5 is learned inside the hole (taken as one it counted) and
-- 12's older push counts 12 again: 3 (5, 12 and one in the hole) against the server's 3 (10, 20, 5), though the server
-- does not count 12 and counts both 10 and 20; a page confirms it. Then 12 is counted on the server (lost), read and
-- acknowledged here, and counted again (lost): confirmed at 2 against 4, nothing in flight or read locally, 12 the one
-- excused id. The seeded sessions do not reach this order. Once the gap is closed the last guard turns: the key ends
-- unconfirmed (and is asked again) or at the server's count.
def wrongWhileConfirmedPath : List CtChoice :=
  [.member ck 12 true, .seen ck 12 true, .push 1, .page ck, .member ck 5 true, .push 1, .push 0, .page ck,
    .member ck 12 false, .readLocal ck 12, .ack ck 12, .member ck 12 false]
#guard allHold (start.resetListed testListed) wrongWhileConfirmedPath
def wrongWhileConfirmedEqual := go (start.resetListed testListed) (wrongWhileConfirmedPath.take 8)
#guard (indexOf wrongWhileConfirmedEqual ck).confirmed && (indexOf wrongWhileConfirmedEqual ck).count == 3 &&
  (indexOf wrongWhileConfirmedEqual ck).members == [5, 12] && (chatOf wrongWhileConfirmedEqual ck).server == [10, 20, 5] &&
  (chatOf wrongWhileConfirmedEqual ck).excused == [12]
def wrongWhileConfirmed := go (start.resetListed testListed) wrongWhileConfirmedPath
#guard (indexOf wrongWhileConfirmed ck).confirmed && (chatOf wrongWhileConfirmed ck).readAll.isNone && wrongWhileConfirmed.inFlight ck == [] &&
  (chatOf wrongWhileConfirmed ck).pendingReads == [] && (chatOf wrongWhileConfirmed ck).excused == [12] &&
  (indexOf wrongWhileConfirmed ck).count == 2 && (chatOf wrongWhileConfirmed ck).server.length == 4

end Model.Tests.CounterWorldTests

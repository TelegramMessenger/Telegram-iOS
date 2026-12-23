import Model.OutboxWorld
import Model.Run

/-! The outbox's world (M6b Task 2): a local change reaches the server; coalesced changes go out in one request; a
commit removes only what its request carried (a change made meanwhile stays); a superseded request is cancelled and its
entries sent with the newer; a failing request backs off; a definite answer ends the entry, logged; at most three
requests at once; a background tag waits for the others; a kill keeps the operation logs. Seeded random sessions
(local changes of eight slots, faults, definite refusals, kills, launches) check after every step that every change is
still stored, reflected by the server or rejected, and that nothing the server or the log recorded goes; the session
then launched, with only quiescent steps, leaves the outbox empty and every change reflected or rejected. A failing
`#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.OutboxWorldTests

def slot (tag : Outbox.Tag) (key : Outbox.EntryKey) : Outbox.Slot := { tag, key }
def consume := slot .consumeContents (.peer 1)
def removes := slot .cloudRemove (.peer 1)
def viewed (peer : Nat) := slot .viewedStories (.peer peer)
def pinned := slot .pinnedChats (.folder 0)
def drafts := slot .drafts (.thread 1 none)
def stories := slot .peerStories (.peer 1)
def log := slot .appLog .global
def slots : List Outbox.Slot := [consume, removes, viewed 7, viewed 8, pinned, drafts, stories, log]
def start : OutboxWorld := ({} : OutboxWorld).launched

/-- A quiescent choice, the first enabled one in a fixed order (the host's feeds first, then the machine's work). -/
def quiescentChoice? (w : OutboxWorld) : Option ObChoice :=
  let candidates := (List.range w.stored.length).map ObChoice.want ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → OutboxWorld → OutboxWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def quiet (w : OutboxWorld) : Bool :=
  w.effects.isEmpty && w.requests.isEmpty && w.timers.isEmpty && w.inbox.isEmpty

def go (w : OutboxWorld) : List ObChoice → OutboxWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

def done (w : OutboxWorld) : Bool := OutboxSynced.b w && quiet w

-- A local change reaches the server and leaves the outbox.
def one := quiesce 100 (go start [.change consume false])
#guard one.server == [⟨consume, 0, false⟩] && one.stored == [] && done one
-- Nothing is asked without a stored entry.
#guard (quiesce 100 start).requests == [] && quiet (quiesce 100 start)

-- Coalesced changes go out in one request: pinned chats' two changes within the delay carry both entries.
def pinning := go start [.change pinned false, .change pinned false, .want 0, .want 1, .perform 0, .fire 0, .deliver 0, .perform 0]
#guard pinning.requests == [(⟨1⟩, [⟨pinned, 0, false⟩, ⟨pinned, 1, false⟩])]
#guard (quiesce 100 pinning).server == [⟨pinned, 0, false⟩, ⟨pinned, 1, false⟩] && done (quiesce 100 pinning)

-- A commit removes only what its request carried: a change made after the send stays, and goes next.
def sent := go start [.change consume false, .want 0, .perform 0]
def between := go sent [.change consume false, .answer 0, .deliver 0]
#guard between.effects == [.commit ⟨1⟩ ⟨0⟩ (.applied ⟨consume, 0, 0⟩ ⟨0⟩)]
#guard (go between [.perform 0]).stored == [⟨consume, 1, false⟩]
#guard (quiesce 100 between).server == [⟨consume, 0, false⟩, ⟨consume, 1, false⟩] && done (quiesce 100 between)

-- A superseded request (viewed stories) is cancelled; its entry goes with the newer one.
def marking := go start [.change (viewed 7) false, .want 0, .perform 0, .change (viewed 7) false, .want 1]
#guard marking.effects == [.cancel ⟨0⟩, .send ⟨1⟩ ⟨viewed 7, 0, 1⟩]
#guard (go marking [.perform 0]).requests == []
#guard (quiesce 100 marking).server == [⟨viewed 7, 0, false⟩, ⟨viewed 7, 1, false⟩] && done (quiesce 100 marking)
-- O-1: another thread's mark-read is its own request, never folded into this one.
#guard (go start [.change (viewed 7) false, .change (viewed 8) false, .want 0, .want 1]).effects ==
  [.send ⟨0⟩ ⟨viewed 7, 0, 0⟩, .send ⟨1⟩ ⟨viewed 8, 1, 1⟩]

-- A failing request backs off and is asked again; the change still reaches the server.
def failed := go sent [.fail 0, .deliver 0]
#guard failed.effects == [.startTimer ⟨1⟩ 200] && failed.stored == [⟨consume, 0, false⟩]
#guard (quiesce 100 failed).server == [⟨consume, 0, false⟩] && done (quiesce 100 failed)
-- A definite answer ends the entry: removed, logged as rejected; nothing is asked again.
def refused := quiesce 100 (go sent [.reject 0])
#guard refused.stored == [] && refused.rejected == [⟨consume, 0, false⟩] && refused.server == [] && done refused

-- At most three requests at once across slots.
def four := go start [.change consume false, .change removes false, .change (viewed 7) false, .change (viewed 8) false,
  .want 0, .want 1, .want 2, .want 3, .perform 0, .perform 0, .perform 0]
#guard four.requests.length == 3 && four.effects == []
#guard done (quiesce 200 four)

-- Append: deletions go each in order.
#guard (quiesce 100 (go start [.change removes false, .change removes false])).server == [⟨removes, 0, false⟩, ⟨removes, 1, false⟩]

-- A background tag waits while another entry is queued or running.
def pull := go start [.change consume false, .change stories false, .want 0, .want 1, .perform 0]
#guard pull.requests.map (·.1) == [⟨0⟩] && pull.effects == []
#guard done (quiesce 100 pull) && (quiesce 100 pull).server == [⟨consume, 0, false⟩, ⟨stories, 1, false⟩]

-- A kill drops what is in flight and keeps the operation logs; the entry is fed again after the launch.
def killed := (go start [.change drafts false, .want 0, .perform 0, .fire 0]).killed.launched
#guard killed.requests == [] && killed.stored == [⟨drafts, 0, false⟩]
#guard done (quiesce 100 killed)

/-- One random step: a kill, a launch, or an outbox choice drawn at random. -/
def randomStep (w : OutboxWorld) (r : Rng) : OutboxWorld × Rng :=
  let kind := r.below 48
  let pick := kind.rng.below 8
  let n := pick.value
  let k := slots[n]?.getD consume
  let within (len : Nat) : Nat := n % (max len 1)
  let w' := match kind.value with
    | 0 => if n == 0 then w.killed else w
    | 1 | 2 | 3 => if w.core.isNone then w.launched else w
    | 4 | 5 | 6 | 7 => (w.next (.change k false)).getD w
    -- A pull its adder writes (launch sync time, Part 4c): the kind only the hold reads.
    | 8 => (w.next (.change k true)).getD w
    | 9 | 10 => (w.next (.fail (within w.requests.length))).getD w
    | 11 => (w.next (.reject (within w.requests.length))).getD w
    | 12 | 13 | 14 | 15 | 16 => (w.next (.answer (within w.requests.length))).getD w
    | 17 | 18 | 19 | 20 | 21 | 22 | 40 | 41 | 42 | 43 => (w.next (.perform (within w.effects.length))).getD w
    | 23 | 24 | 25 | 26 | 27 | 28 | 44 | 45 | 46 | 47 => (w.next (.deliver (within w.inbox.length))).getD w
    | 29 | 30 | 31 => (w.next (.fire (within w.timers.length))).getD w
    | _ =>
      let len := w.stored.length
      let fed := (List.range len).findSome? fun j => w.next (.want ((n + j) % len))
      fed.getD w
  (w', pick.rng)

/-- Nothing the server, the log of rejections or the changes recorded went. -/
def monotone (before after : OutboxWorld) : Bool :=
  before.server.all after.server.contains && before.rejected.all after.rejected.contains &&
    before.changes.all after.changes.contains

/-- Every change is stored, reflected or rejected, and every stored entry is a change. -/
def safe (w : OutboxWorld) : Bool := w.keptB && w.noLostChangeB && w.stored.all w.changes.contains

/-- `steps` random steps from the start, checking after each that every change is kept and nothing recorded went;
then the core launched and quiescence, which must leave the outbox empty, every change reflected or rejected, and
nothing in flight. -/
def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → OutboxWorld → Rng → Bool × OutboxWorld
    | 0, w, _ => (safe w, w)
    | n + 1, w, r =>
      if safe w then
        let (w', r') := randomStep w r
        if monotone w w' then loop n w' r' else (false, w)
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let ended := quiesce 2000 w
  ok && done ended && safe ended

#guard (List.range 300).all fun seed => session (seed + 1) 200

end Model.Tests.OutboxWorldTests

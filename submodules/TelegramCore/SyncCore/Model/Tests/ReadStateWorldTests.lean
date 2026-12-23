import Model.ReadStateWorld
import Model.Run

/-! The read state's world (M6a Task 2): a local read is pushed until the server has it; a validation applies the
server's read state, or pushes a local mark the server is behind; a commit over a newer local mark writes nothing; a
failing request backs off; at most three requests at once; the account reset keeps a local mark ahead of the server
and its push. Seeded random sessions (local reads, reads elsewhere delivered or lost, messages, validations, faults,
kills, launches, the account reset) check after every step that no local mark and no server mark goes down and that a
local mark ahead of the server's has its push stored; the session then launched, with only quiescent steps, leaves every
slot synced. A failing `#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.ReadStateWorldTests

def key (peer : Nat) (thread : Option Nat := none) : ReadState.Key := { peer, thread }
def slot (k : ReadState.Key) (server top localMark : Nat) (pending : Option RsOp := none) : RsChat :=
  { key := k, server, top, localMark, pending }
def chats : List RsChat :=
  [slot (key 1) 5 20 5, slot (key 2) 3 9 3, slot (key 1 (some 7)) 0 4 0, slot (key 3) 8 8 8, slot (key 4) 1 30 1]
def start : ReadStateWorld := ({ chats } : ReadStateWorld).launched

/-- A quiescent choice, the first enabled one in a fixed order (the host's feeds first, then the machine's work). -/
def quiescentChoice? (w : ReadStateWorld) : Option RsChoice :=
  let candidates := w.chats.map (RsChoice.want ·.key) ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → ReadStateWorld → ReadStateWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def quiet (w : ReadStateWorld) : Bool :=
  w.effects.isEmpty && w.requests.isEmpty && w.timers.isEmpty && w.inbox.isEmpty

def go (w : ReadStateWorld) : List RsChoice → ReadStateWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

def serverOf (w : ReadStateWorld) (k : ReadState.Key) : Nat := w.serverOf k
def localOf (w : ReadStateWorld) (k : ReadState.Key) : Nat := w.localOf k

-- A local read is pushed: the server takes the mark, the stored push is settled.
def readOne := quiesce 100 (go start [.readLocal (key 1) 12])
#guard serverOf readOne (key 1) == 12 && localOf readOne (key 1) == 12 && ReadStateSynced.b readOne && quiet readOne
-- A thread's read is a slot of its own (R-6).
def threadRead := quiesce 100 (go start [.readLocal (key 1 (some 7)) 3])
#guard serverOf threadRead (key 1 (some 7)) == 3 && serverOf threadRead (key 1) == 5 && ReadStateSynced.b threadRead
-- Nothing is asked without a stored operation.
#guard (quiesce 100 start).requests == [] && (quiesce 100 start).chats == chats

-- A read elsewhere whose update was lost is picked up by a validation: the server's read state is written.
def lost := go start [.readElsewhere (key 2) 7 false]
#guard localOf lost (key 2) == 3
def validated := quiesce 100 (go lost [.askValidate (key 2)])
#guard localOf validated (key 2) == 7 && ReadStateSynced.b validated
-- A validation that finds the server behind the local mark pushes it (R-2), never validating again.
def aheadThenValidate := go start [.readLocal (key 4) 9, .askValidate (key 4)]
#guard (aheadThenValidate.chatOf (key 4)).map (·.pending) == some (some .push)
def behindStore : ReadStateWorld := { start with chats := [slot (key 4) 1 30 9 (some .validate)] }
def behindRun := go behindStore [.want (key 4), .perform 0, .answer 0, .deliver 0]
#guard behindRun.effects == [.send ⟨1⟩ (key 4) (.push 9)]
#guard serverOf (quiesce 100 behindRun) (key 4) == 9 && ReadStateSynced.b (quiesce 100 behindRun)

-- A push's commit over a newer local mark writes nothing and settles nothing: the newer mark is pushed after it.
def pushing := go start [.readLocal (key 1) 10, .want (key 1), .perform 0, .answer 0, .deliver 0]
def newerBetween := go pushing [.readLocal (key 1) 15, .perform 0]
#guard newerBetween.inbox == [.committed ⟨1⟩ .superseded]
#guard (newerBetween.chatOf (key 1)).map (·.pending) == some (some .push)
#guard serverOf (quiesce 100 newerBetween) (key 1) == 15 && ReadStateSynced.b (quiesce 100 newerBetween)
-- A validation's read state older than a read update delivered since writes nothing (the update's mark stays).
def validating := go lost [.askValidate (key 2), .want (key 2), .perform 0, .answer 0, .deliver 0]
def updateBetween := go validating [.readElsewhere (key 2) 9 true, .perform 0]
#guard updateBetween.inbox == [.committed ⟨1⟩ .superseded] && localOf updateBetween (key 2) == 9
#guard ReadStateSynced.b (quiesce 100 updateBetween)

-- A failing request backs off and is asked again; the read still reaches the server.
def failed := go start [.readLocal (key 1) 11, .want (key 1), .perform 0, .fail 0, .deliver 0, .perform 0]
#guard failed.timers.length == 1
#guard serverOf (quiesce 100 failed) (key 1) == 11 && ReadStateSynced.b (quiesce 100 failed)

-- At most three requests at once across slots.
def four := go start [.readLocal (key 1) 6, .readLocal (key 2) 4, .readLocal (key 4) 2, .readLocal (key 1 (some 7)) 1,
  .want (key 1), .want (key 2), .want (key 4), .want (key 1 (some 7)), .perform 0, .perform 0, .perform 0]
#guard four.requests.length == 3 && four.effects == []
#guard ReadStateSynced.b (quiesce 200 four)

-- The account reset keeps a local mark ahead of the server's and its push; it takes the server's mark elsewhere.
def ahead := go start [.readLocal (key 1) 13, .readElsewhere (key 2) 6 false]
#guard ((ahead.resetMarks.chatOf (key 1)).map fun c => (c.localMark, c.pending)) == some (13, some .push)
#guard ((ahead.resetMarks.chatOf (key 2)).map fun c => (c.localMark, c.pending)) == some (6, none)
-- A kill drops what is in flight; the stored push is fed again after the launch.
def killed := (go start [.readLocal (key 1) 14, .want (key 1), .perform 0]).killed.launched
#guard killed.requests == [] && serverOf (quiesce 100 killed) (key 1) == 14

/-- One random step: a kill, a launch, the account reset, or a read-state choice drawn at random. -/
def randomStep (w : ReadStateWorld) (r : Rng) : ReadStateWorld × Rng :=
  let kind := r.below 24
  let pick := kind.rng.below 5
  let n := pick.value
  let k := (chats[n]?.map (·.key)).getD (key 1)
  let c := (w.chatOf k).getD default
  let within (len : Nat) : Nat := n % (max len 1)
  let w' := match kind.value with
    | 0 => w.killed
    | 1 => if w.core.isNone then w.launched else w
    | 2 => w.resetMarks
    | 3 | 4 => (w.next (.readLocal k (c.localMark + 1 + n % 2))).getD w
    | 5 => (w.next (.readElsewhere k (c.server + 1 + n % 3) (n % 2 == 0))).getD w
    | 6 => (w.next (.arrive k)).getD w
    | 7 => (w.next (.askValidate k)).getD w
    | 8 | 9 => (w.next (.fail (within w.requests.length))).getD w
    | 10 | 11 => (w.next (.answer (within w.requests.length))).getD w
    | 12 | 13 | 14 => (w.next (.perform (within w.effects.length))).getD w
    | 15 | 16 | 17 => (w.next (.deliver (within w.inbox.length))).getD w
    | 18 | 22 => (w.next (.fire (within w.timers.length))).getD w
    | _ => (w.next (.want k)).getD w
  (w', pick.rng)

/-- No slot's local or server mark went down. -/
def monotone (before after : ReadStateWorld) : Bool :=
  before.chats.all fun c => (after.chatOf c.key).all fun d => c.localMark ≤ d.localMark && c.server ≤ d.server

def owed (w : ReadStateWorld) : Bool := w.chats.all RsChat.owedB

/-- `steps` random steps from the start, checking after each that no mark went down and that every local mark ahead of
the server's has its push stored; then the core launched and quiescence, which must leave every slot synced and nothing
in flight. -/
def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → ReadStateWorld → Rng → Bool × ReadStateWorld
    | 0, w, _ => (owed w, w)
    | n + 1, w, r =>
      if owed w then
        let (w', r') := randomStep w r
        if monotone w w' then loop n w' r' else (false, w)
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let ended := quiesce 900 w
  ok && ReadStateSynced.b ended && quiet ended && owed ended

#guard (List.range 300).all fun seed => session (seed + 1) 60

end Model.Tests.ReadStateWorldTests

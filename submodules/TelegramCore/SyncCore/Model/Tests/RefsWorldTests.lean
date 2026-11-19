import Model.RefsWorld
import Model.Run

/-! The reference follow-ups' world (M7b Task 2): a registered reference is fetched and stored; one the server deleted is
settled definitely missing; a target the app deleted while its request was in flight stays deleted; a target the update
stream stored meanwhile is not written over; a newer registration during a fetch is fetched after it; a failure backs
off; a definite refusal settles the generation; a kill drops what is in flight and the persisted want is fed again after
the launch. Seeded random sessions (registrations, server deletions and edits, app deletions, the update stream, faults,
refusals, kills, launches) check after every step that no generation goes down, that every key registered beyond what is
settled has its want persisted, and that no target the app deleted has a stored copy; the session then launched, with
only quiescent steps, leaves every key synced. A failing `#guard` fails the build of `ModelLeanTests`. -/

open SyncCore Model

namespace Model.Tests.RefsWorldTests

def reply (peer : Nat) : Refs.Key := { peer, kind := .reply }
def story (peer : Nat) : Refs.Key := { peer, kind := .story }
def emoji : Refs.Key := { peer := 0, kind := .emoji }
def keys : List Refs.Key := [reply 1, reply 2, story 3, emoji, reply 4]
def start : RefsWorld := ({ chats := keys.map fun k => { key := k, settled := 0, gen := 0 } } : RefsWorld).launched

def quiescentChoice? (w : RefsWorld) : Option RfChoice :=
  let candidates := w.chats.map (RfChoice.want ·.key) ++ (List.range w.inbox.length).map .deliver ++
    (List.range w.effects.length).map .perform ++ (List.range w.requests.length).map .answer ++
    (List.range w.timers.length).map .fire
  candidates.find? fun c => (w.next c).isSome

def quiesce : Nat → RefsWorld → RefsWorld
  | 0, w => w
  | n + 1, w =>
    match quiescentChoice? w with
    | some c => quiesce n ((w.next c).getD w)
    | none => w

def quiet (w : RefsWorld) : Bool :=
  w.effects.isEmpty && w.requests.isEmpty && w.timers.isEmpty && w.inbox.isEmpty

def go (w : RefsWorld) : List RfChoice → RefsWorld
  | [] => w
  | c :: cs => go ((w.next c).getD w) cs

def storedOf (w : RefsWorld) (k : Refs.Key) (id : Nat) : Option Nat :=
  ((w.chatOf k).bind (·.targetOf id)).bind (·.stored)

-- A registered reply target is fetched and stored; the key is settled.
def one := quiesce 100 (go start [.register (reply 1) 5 true false])
#guard storedOf one (reply 1) 5 == some 0 && RefsSynced.b one && quiet one
-- Nothing is asked without a persisted want.
#guard (quiesce 100 start).requests == [] && (quiesce 100 start).chats == start.chats

-- A target the server deleted is settled, definitely missing: nothing stored.
def gone := quiesce 100 (go start [.register (reply 1) 5 false false])
#guard storedOf gone (reply 1) 5 == none && RefsSynced.b gone

-- A target the app deleted while its request was in flight is not stored again (the record).
def inFlight := go start [.register (reply 1) 5 true false, .want (reply 1), .perform 0, .answer 0, .appDelete (reply 1) 5]
#guard storedOf (quiesce 100 inFlight) (reply 1) 5 == none && RefsSynced.b (quiesce 100 inFlight)
-- A target the update stream stored meanwhile (newer, edited) is not written over by the older answer.
def edited := go start [.register (reply 1) 5 true false, .want (reply 1), .perform 0, .answer 0,
  .serverEdit (reply 1) 5, .storeElsewhere (reply 1) 5]
#guard storedOf (quiesce 100 edited) (reply 1) 5 == some 1

-- A newer registration during a fetch is fetched after it.
def newer := go start [.register (reply 1) 5 true false, .want (reply 1), .perform 0, .register (reply 1) 6 true false]
#guard RefsSynced.b (quiesce 100 newer) && storedOf (quiesce 100 newer) (reply 1) 6 == some 0
  && storedOf (quiesce 100 newer) (reply 1) 5 == some 0

-- A failing request backs off and is asked again; a definite refusal settles the generation without a write.
def failed := go start [.register (reply 1) 5 true false, .want (reply 1), .perform 0, .fail 0, .deliver 0, .perform 0]
#guard failed.timers.length == 1 && storedOf (quiesce 100 failed) (reply 1) 5 == some 0
def refused := quiesce 100 (go start [.register (reply 1) 5 true false, .want (reply 1), .perform 0, .refuse 0])
#guard storedOf refused (reply 1) 5 == none && RefsSynced.b refused

-- At most three requests at once.
def four := go start [.register (reply 1) 1 true false, .register (reply 2) 1 true false, .register (story 3) 1 true true,
  .register emoji 1 true false, .want (reply 1), .want (reply 2), .want (story 3), .want emoji,
  .perform 0, .perform 0, .perform 0]
#guard four.requests.length == 3 && four.effects == []
#guard RefsSynced.b (quiesce 200 four)

-- A kill drops what is in flight; the persisted want is fed again after the launch.
def killed := (go start [.register (reply 1) 5 true false, .want (reply 1), .perform 0]).killed.launched
#guard killed.requests == [] && storedOf (quiesce 100 killed) (reply 1) 5 == some 0

def randomStep (w : RefsWorld) (r : Rng) : RefsWorld × Rng :=
  let kind := r.below 26
  let pick := kind.rng.below 5
  let n := pick.value
  let k := keys[n]?.getD (reply 1)
  let c := (w.chatOf k).getD default
  let id := n % 3 + c.targets.length % 2
  let within (len : Nat) : Nat := n % (max len 1)
  let w' := match kind.value with
    | 0 => w.killed
    | 1 => if w.core.isNone then w.launched else w
    | 2 | 3 => (w.next (.register k (c.targets.length + 1) (n % 3 != 0) (n % 2 == 0))).getD w
    | 4 => (w.next (.serverDelete k id)).getD w
    | 5 => (w.next (.serverEdit k id)).getD w
    | 6 => (w.next (.appDelete k id)).getD w
    | 7 => (w.next (.storeElsewhere k id)).getD w
    | 8 | 9 => (w.next (.fail (within w.requests.length))).getD w
    | 23 => (w.next (.refuse (within w.requests.length))).getD w
    | 10 | 11 => (w.next (.answer (within w.requests.length))).getD w
    | 12 | 13 | 14 => (w.next (.perform (within w.effects.length))).getD w
    | 15 | 16 | 17 => (w.next (.deliver (within w.inbox.length))).getD w
    | 18 | 22 => (w.next (.fire (within w.timers.length))).getD w
    | _ => (w.next (.want k)).getD w
  (w', pick.rng)

def monotone (before after : RefsWorld) : Bool :=
  before.chats.all fun c => (after.chatOf c.key).all fun d => c.gen ≤ d.gen && c.settled ≤ d.settled

def owed (w : RefsWorld) : Bool := w.chats.all RfChat.owedB

def clean (w : RefsWorld) : Bool := w.chats.all RfChat.cleanB

def session (seed steps : Nat) : Bool :=
  let rec loop : Nat → RefsWorld → Rng → Bool × RefsWorld
    | 0, w, _ => (owed w && clean w, w)
    | n + 1, w, r =>
      if owed w && clean w then
        let (w', r') := randomStep w r
        if monotone w w' then loop n w' r' else (false, w)
      else (false, w)
  let (ok, w) := loop steps start { state := seed.toUInt64 }
  let w := if w.core.isNone then w.launched else w
  let ended := quiesce 900 w
  ok && RefsSynced.b ended && quiet ended && owed ended && clean ended

#guard (List.range 300).all fun seed => session (seed + 1) 60

end Model.Tests.RefsWorldTests

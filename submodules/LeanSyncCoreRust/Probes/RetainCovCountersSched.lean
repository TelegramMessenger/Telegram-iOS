import SyncCore.Counters.Step
import SyncCore.Sched.Step

open SyncCore

private def observations (u r : String) (unchanged : Bool) : String :=
  let line (s : String) := ((s.replace "\\" "\\\\").replace "\n" "\\n").replace "\t" "\\t"
  s!"{line u}\t{line r}\t{unchanged}"

private structure Held where
  text : String
  again : Unit → String

@[noinline, nospecialize] private def later {α : Type} (f : α → String) (x : α) (_ : Unit) : String := f x

@[noinline, nospecialize] private def hold {α : Type} [Repr α] (x : α) : Held := ⟨reprStr x, later reprStr x⟩

private def holdList {α : Type} [Repr α] : List α → Array Held
  | [] => #[]
  | h :: t => #[hold (h :: t), hold h] ++ holdList t

private def intact (hs : Array Held) : Bool := hs.all fun h => h.again () == h.text

@[noinline] private def observePair {α : Type} [Repr α] (u r : α) (hs : Array Held) : String :=
  let su := reprStr u
  let sr := reprStr r
  observations su sr (intact hs)

@[noinline] private def mkKey (k peer : Nat) (th : Option Nat) (kind : Counters.Kind) : Counters.Key :=
  { peer := peer + k, thread := th.map (· + k), kind := kind }

@[noinline] private def mkCounterState (k : Nat) (wanted : List Counters.Want) : Counters.State :=
  let k1 := mkKey k 10 none .mention
  let k2 := mkKey k 20 (some 5) .reaction
  let k3 := mkKey k 30 none .pollVote
  { visible := [k1, k2, k3],
    arriving := [k1, k3],
    asked := [k2],
    ended := [],
    unsettled := [k2],
    wanted := wanted,
    running := [
      { token := ⟨k + 1⟩, request := .confirm [k1, k3], failures := 1, stage := .request },
      { token := ⟨k + 2⟩, request := .readAll k2 (k + 4), failures := 0, stage := .request }
    ],
    waiting := [
      { slot := .confirm k1, timer := some ⟨k + 10⟩, failures := 2 },
      { slot := .fill k3, timer := some ⟨k + 11⟩, failures := 1 },
      { slot := .readAll k2, timer := none, failures := 3 }
    ],
    reAsk := [(k1, 1), (k2, 2)],
    reAskTimers := [(k1, ⟨k + 20⟩), (k2, ⟨k + 21⟩)],
    settleTimers := [(k1, ⟨k + 30⟩), (k2, ⟨k + 31⟩)],
    quietTimer := some ⟨k + 40⟩,
    capTimer := some ⟨k + 41⟩,
    nextToken := k + 50 }

private def holdCounterState (s : Counters.State) : Array Held :=
  #[hold s, hold s.quietTimer, hold s.capTimer] ++
    holdList s.visible ++ holdList s.arriving ++ holdList s.asked ++ holdList s.ended ++
    holdList s.unsettled ++ holdList s.wanted ++ holdList s.running ++ holdList s.waiting ++
    holdList s.reAsk ++ holdList s.reAskTimers ++ holdList s.settleTimers

@[noinline] private def runCountersAndThen (k : Nat) : String :=
  let mkSt (m : Nat) : Counters.Stepped Nat :=
    { state := mkCounterState m [], effects := #[.cancel ⟨m + 1⟩] }
  let u := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 9⟩ 100] }
  let kept : Counters.Stepped Nat :=
    { state := { mkCounterState k [] with nextToken := k + 51 }, effects := #[.startTimer ⟨k + 9⟩ 100] }
  let hs := #[hold kept, hold kept.state, hold kept.effects]
  let r := (mkSt k).andThen fun _ => kept
  observePair u r hs

@[noinline] private def runCountersHelpers (k : Nat) : String :=
  let mkKeys (m : Nat) : List Counters.Key :=
    [mkKey m 10 none .mention, mkKey m 10 none .reaction, mkKey m 20 none .pollVote, mkKey m 30 none .mention]
  let mkReq (m : Nat) : Counters.Request := .confirm (mkKeys m)
  let uSlots := (mkReq k).slots
  let req := mkReq k
  let hs1 := #[hold req] ++ holdList (mkKeys k)
  let rSlots := req.slots
  let uTake := Counters.takePeers 2 (mkKeys k)
  let ks := mkKeys k
  let hs2 := holdList ks
  let rTake := Counters.takePeers 2 ks
  let uFail := (mkCounterState k []).failuresFor (mkReq k)
  let stF := mkCounterState k []
  let reqF := mkReq k
  let hs3 := holdCounterState stF ++ #[hold reqF]
  let rFail := stF.failuresFor reqF
  let mkWants (m : Nat) : List Counters.Want :=
    [.confirm (mkKey m 40 (some 7) .mention),
     .confirm (mkKey m 40 (some 8) .reaction),
     .confirm (mkKey m 50 none .mention),
     .confirm (mkKey m 60 none .pollVote)]
  let uBatchT := (mkCounterState k (mkWants k)).batch (mkKey k 40 (some 7) .mention)
  let uBatchC := (mkCounterState k (mkWants k)).batch (mkKey k 50 none .mention)
  let stB := mkCounterState k (mkWants k)
  let hs4 := holdCounterState stB
  let rBatchT := stB.batch (mkKey k 40 (some 7) .mention)
  let rBatchC := stB.batch (mkKey k 50 none .mention)
  let uConf := (mkCounterState k (mkWants k)).confirmRequest Counters.Want.isTopicConfirm
  let uNext1 := (mkCounterState k [.fill (mkKey k 70 none .mention) (k + 1) (k + 9)]).nextRequest
  let uNext2 := (mkCounterState k [.readAll (mkKey k 70 none .mention) (k + 3)]).nextRequest
  let uNext3 := (mkCounterState k (mkWants k)).nextRequest
  let stN1 := mkCounterState k [.fill (mkKey k 70 none .mention) (k + 1) (k + 9)]
  let stN2 := mkCounterState k [.readAll (mkKey k 70 none .mention) (k + 3)]
  let stN3 := mkCounterState k (mkWants k)
  let hs5 := holdCounterState stN1 ++ holdCounterState stN2 ++ holdCounterState stN3
  let rConf := stN3.confirmRequest Counters.Want.isTopicConfirm
  let rNext1 := stN1.nextRequest
  let rNext2 := stN2.nextRequest
  let rNext3 := stN3.nextRequest
  observePair (uSlots, uTake, uFail, uBatchT, uBatchC, uConf, uNext1, uNext2, uNext3)
          (rSlots, rTake, rFail, rBatchT, rBatchC, rConf, rNext1, rNext2, rNext3)
          (hs1 ++ hs2 ++ hs3 ++ hs4 ++ hs5)

@[noinline] private def runCountersOps (k : Nat) : String :=
  let k1 := mkKey k 10 none .mention
  let k4 := mkKey k 40 none .mention
  let k5 := mkKey k 50 none .reaction
  let mkOp (m : Nat) : Counters.Op :=
    { token := ⟨m + 1⟩, request := .confirm [mkKey m 10 none .mention, mkKey m 30 none .pollVote], failures := 1, stage := .request }
  let mkW (m : Nat) : List Counters.Want :=
    [.confirm (mkKey m 40 none .mention), .confirm (mkKey m 50 none .reaction), .readAll (mkKey m 40 none .mention) (m + 1)]
  let uAdv := (mkCounterState k (mkW k)).advance (mkOp k)
  let stA := mkCounterState k (mkW k)
  let opA := mkOp k
  let hsA := holdCounterState stA ++ #[hold opA]
  let rAdv := stA.advance opA
  let uStd := (mkCounterState k (mkW k)).started (.confirm [k4])
  let stS := mkCounterState k (mkW k)
  let hsS := holdCounterState stS
  let rStd := stS.started (.confirm [k4])
  let uVis : Counters.Stepped Nat := (mkCounterState k (mkW k)).onVisible [k1, k4, k5]
  let stV := mkCounterState k (mkW k)
  let visKeys := [k1, k4, k5]
  let hsV := holdCounterState stV ++ holdList visKeys
  let rVis : Counters.Stepped Nat := stV.onVisible visKeys
  let uRA : Counters.Stepped Nat := (mkCounterState k (mkW k)).onReadAll k4 (k + 9)
  let stR := mkCounterState k (mkW k)
  let hsR := holdCounterState stR
  let rRA : Counters.Stepped Nat := stR.onReadAll k4 (k + 9)
  let uBO : Counters.Stepped Nat := (mkCounterState k (mkW k)).backOff (mkOp k) 2
  let stB := mkCounterState k (mkW k)
  let opB := mkOp k
  let hsB := holdCounterState stB ++ #[hold opB]
  let rBO : Counters.Stepped Nat := stB.backOff opB 2
  let uT1 : Counters.Stepped Nat := (mkCounterState k (mkW k)).onTimerFired ⟨k + 20⟩
  let uT2 : Counters.Stepped Nat := (mkCounterState k (mkW k)).onTimerFired ⟨k + 30⟩
  let uT3 : Counters.Stepped Nat := (mkCounterState k (mkW k)).onTimerFired ⟨k + 10⟩
  let stT1 := mkCounterState k (mkW k)
  let stT2 := mkCounterState k (mkW k)
  let stT3 := mkCounterState k (mkW k)
  let hsT := holdCounterState stT1 ++ holdCounterState stT2 ++ holdCounterState stT3
  let rT1 : Counters.Stepped Nat := stT1.onTimerFired ⟨k + 20⟩
  let rT2 : Counters.Stepped Nat := stT2.onTimerFired ⟨k + 30⟩
  let rT3 : Counters.Stepped Nat := stT3.onTimerFired ⟨k + 10⟩
  observePair (uAdv, uStd, uVis, uRA, uBO, uT1, uT2, uT3)
          (rAdv, rStd, rVis, rRA, rBO, rT1, rT2, rT3)
          (hsA ++ hsS ++ hsV ++ hsR ++ hsB ++ hsT)

@[noinline] private def mkPolicy (order : Sched.Order) (defRule : Sched.OnDefinite) (cd : Option Nat) (ls : Option Nat) : Sched.Policy :=
  { cls := .background,
    group := 1,
    limit := 3,
    perKey := true,
    order := order,
    requeue := .back,
    onDefinite := defRule,
    cancel := .onSupersede,
    delay := 0,
    settle := none,
    lease := ls,
    reask := none,
    period := none,
    idleOnly := false,
    cooldown := cd }

@[noinline] private def mkSpec (order : Sched.Order) (defRule : Sched.OnDefinite) (cd : Option Nat) (ls : Option Nat) : Sched.Spec Nat Nat :=
  { policy := fun _ _ => mkPolicy order defRule cd ls,
    merge := fun a b => max a b,
    rank := fun k _ => k,
    keepWants := false }

@[noinline] private def mkSchedState (k : Nat) : Sched.State Nat Nat :=
  { queue := [{ key := k + 1, want := k + 10 }, { key := k + 2, want := k + 20 }, { key := k + 3, want := k + 30 }],
    running := [
      { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false },
      { token := ⟨k + 2⟩, key := k + 4, want := k + 40, others := [], failures := 0, stage := .at 0, expired := true }
    ],
    waiting := [
      { key := k + 1, timer := some ⟨k + 20⟩, failures := 2, cooldown := false },
      { key := k + 5, timer := some ⟨k + 21⟩, failures := 0, cooldown := true }
    ],
    timers := [(⟨k + 30⟩, k + 1), (⟨k + 31⟩, k + 2)],
    held := [.background, .refs, .pull],
    nextToken := k + 50 }

private def holdSchedState (s : Sched.State Nat Nat) : Array Held :=
  #[hold s] ++ holdList s.queue ++ holdList s.running ++ holdList s.waiting ++ holdList s.timers ++ holdList s.held

@[noinline] private def runSchedAndThen (k : Nat) : String :=
  let mkSt (m : Nat) : Sched.Stepped Nat Nat :=
    { state := mkSchedState m, effects := #[.cancel ⟨m + 1⟩] }
  let u := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 9⟩ 100] }
  let kept : Sched.Stepped Nat Nat :=
    { state := { mkSchedState k with nextToken := k + 51 }, effects := #[.startTimer ⟨k + 9⟩ 100] }
  let hs := #[hold kept, hold kept.state, hold kept.effects]
  let r := (mkSt k).andThen fun _ => kept
  observePair u r hs

@[noinline] private def runSchedOps (k : Nat) : String :=
  let sp1 := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let sp2 := mkSpec .oldestFirst .reject none (some (k + 200))
  let mkRun (m : Nat) : Sched.Running Nat Nat :=
    { token := ⟨m + 1⟩, key := m + 1, want := m + 10, others := [], failures := 1, stage := .at 0, expired := false }
  let uAdv := (mkSchedState k).advance (mkRun k) (.at 1)
  let stAdv := mkSchedState k
  let rAdv := stAdv.advance (mkRun k) (.at 1)
  let uIF := (mkSchedState k).inFlight sp1 1
  let stIF := mkSchedState k
  let rIF := stIF.inFlight sp1 1
  let mkQ (m : Nat) : List (Sched.Queued Nat Nat) :=
    [{ key := m + 1, want := m + 10 }, { key := m + 2, want := m + 20 }]
  let uPB := Sched.putBack sp1 (mkQ k) { key := k + 1, want := k + 99 } true
  let qPB := mkQ k
  let rPB := Sched.putBack sp1 qPB { key := k + 1, want := k + 99 } true
  let uEnq1 := (mkSchedState k).enqueue sp1 (k + 1) (k + 99)
  let uEnq2 := (mkSchedState k).enqueue sp2 (k + 1) (k + 99)
  let stE1 := mkSchedState k
  let stE2 := mkSchedState k
  let rEnq1 := stE1.enqueue sp1 (k + 1) (k + 99)
  let rEnq2 := stE2.enqueue sp2 (k + 1) (k + 99)
  let uFin1 := (mkSchedState k).finish sp1 (mkRun k) .done
  let uFin2 := (mkSchedState k).finish sp2 (mkRun k) .done
  let stF1 := mkSchedState k
  let stF2 := mkSchedState k
  let rFin1 := stF1.finish sp1 (mkRun k) .done
  let rFin2 := stF2.finish sp2 (mkRun k) .done
  let uDef1 := (mkSchedState k).onDefinite sp1 (mkRun k)
  let uDef2 := (mkSchedState k).onDefinite sp2 (mkRun k)
  let stD1 := mkSchedState k
  let stD2 := mkSchedState k
  let rDef1 := stD1.onDefinite sp1 (mkRun k)
  let rDef2 := stD2.onDefinite sp2 (mkRun k)
  let uTF1 := (mkSchedState k).onTimerFired sp1 ⟨k + 20⟩
  let uTF2 := (mkSchedState k).onTimerFired sp1 ⟨k + 21⟩
  let uTF3 := (mkSchedState k).onTimerFired sp1 ⟨k + 30⟩
  let uTF4 := (mkSchedState k).onTimerFired sp1 ⟨k + 1⟩
  let stT1 := mkSchedState k
  let stT2 := mkSchedState k
  let stT3 := mkSchedState k
  let stT4 := mkSchedState k
  let rTF1 := stT1.onTimerFired sp1 ⟨k + 20⟩
  let rTF2 := stT2.onTimerFired sp1 ⟨k + 21⟩
  let rTF3 := stT3.onTimerFired sp1 ⟨k + 30⟩
  let rTF4 := stT4.onTimerFired sp1 ⟨k + 1⟩
  let uH := (mkSchedState k).onHold .refs false
  let stH := mkSchedState k
  let rH := stH.onHold .refs false
  let hs := holdSchedState stAdv ++ holdSchedState stIF ++ holdList qPB ++
    holdSchedState stE1 ++ holdSchedState stE2 ++ holdSchedState stF1 ++ holdSchedState stF2 ++
    holdSchedState stD1 ++ holdSchedState stD2 ++ holdSchedState stT1 ++ holdSchedState stT2 ++
    holdSchedState stT3 ++ holdSchedState stT4 ++ holdSchedState stH
  observePair (uAdv, uIF, uPB, uEnq1, uEnq2, uFin1, uFin2, uDef1, uDef2, uTF1, uTF2, uTF3, uTF4, uH)
          (rAdv, rIF, rPB, rEnq1, rEnq2, rFin1, rFin2, rDef1, rDef2, rTF1, rTF2, rTF3, rTF4, rH)
          hs

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "countersAndThen" => some (runCountersAndThen k)
    | "countersHelpers" => some (runCountersHelpers k)
    | "countersOps" => some (runCountersOps k)
    | "schedAndThen" => some (runSchedAndThen k)
    | "schedOps" => some (runSchedOps k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

import SyncCore.Account.Step
import SyncCore.Channels.Step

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

private def runSnap (r : Account.Run Nat) : String :=
  s!"{r.value}/{r.date}/{r.afterHole}/{r.collected.size}/{r.merged.size}/{r.advanced}"

private def holdRun (r : Account.Run Nat) : Held := ⟨runSnap r, later runSnap r⟩

private def spanSnap (s : Account.Spanned Nat) : String :=
  s!"{s.span.last}.{s.span.count}.{s.update.isSome}.{s.peers}"

private def contSnap (c : Account.Container Nat) : String :=
  s!"{c.span.last}.{c.span.count}.{c.date}.{c.updates.size}.{c.peers}"

@[noinline] private def mkRecord (k : Nat) (web : Bool) : UpdateRecord Nat :=
  { span := some ⟨k + 10, 1⟩, kind := if web then .webPage else .other, content := k + 7 }

@[noinline] private def mkRun (k : Nat) (val : Nat) (hole : Bool) : Account.Run Nat :=
  { value := val + k, date := k + 5, afterHole := hole, collected := #[mkRecord k false], merged := #[k + 1], advanced := false }

@[noinline] private def runAccountSequencing (k : Nat) : String :=
  let uSp := (Account.spannedOf (k + 1) (mkRecord k false)).map spanSnap
  let rec1 := mkRecord k false
  let hs1 := #[hold rec1, hold rec1.span]
  let rSp := (Account.spannedOf (k + 1) rec1).map spanSnap
  let uGp := (Account.groupPtsSpans (.updatePts ⟨k + 10, 1⟩ (k + 2))).map spanSnap
  let gp : UpdateGroup Nat := .updatePts ⟨k + 10, 1⟩ (k + 2)
  let hs2 := #[hold gp]
  let rGp := (Account.groupPtsSpans gp).map spanSnap
  let uGc := (Account.groupContainers (.withSeq #[mkRecord k false] ⟨k + 10, 1⟩ (k + 3) (k + 4))).map contSnap
  let gc : UpdateGroup Nat := .withSeq #[mkRecord k false] ⟨k + 10, 1⟩ (k + 3) (k + 4)
  let hs3 := #[hold gc]
  let rGc := (Account.groupContainers gc).map contSnap
  let spApply (m : Nat) : Account.Spanned Nat := { span := ⟨m + 10, 1⟩, update := some (mkRecord m false), peers := m + 2 }
  let spAlready (m : Nat) : Account.Spanned Nat := { span := ⟨m + 5, 1⟩, update := some (mkRecord m true), peers := m + 2 }
  let spGap (m : Nat) : Account.Spanned Nat := { span := ⟨m + 20, 1⟩, update := some (mkRecord m false), peers := m + 2 }
  let spNone (m : Nat) : Account.Spanned Nat := { span := ⟨m + 10, 1⟩, update := none, peers := m + 2 }
  let uP1 := runSnap (Account.Run.ptsStep (mkRun k 9 false) (spApply k))
  let uP2 := runSnap (Account.Run.ptsStep (mkRun k 9 false) (spAlready k))
  let uP3 := runSnap (Account.Run.ptsStep (mkRun k 9 false) (spGap k))
  let pRun1 := mkRun k 9 false
  let pRun2 := mkRun k 9 false
  let pRun3 := mkRun k 9 false
  let hs4 := #[holdRun pRun1, holdRun pRun2, holdRun pRun3]
  let rP1 := runSnap (Account.Run.ptsStep pRun1 (spApply k))
  let rP2 := runSnap (Account.Run.ptsStep pRun2 (spAlready k))
  let rP3 := runSnap (Account.Run.ptsStep pRun3 (spGap k))
  let uQ1 := runSnap (Account.Run.qtsStep (mkRun k 9 false) (spApply k))
  let uQ2 := runSnap (Account.Run.qtsStep (mkRun k 9 false) (spNone k))
  let uQ3 := runSnap (Account.Run.qtsStep (mkRun k 9 false) (spGap k))
  let qRun1 := mkRun k 9 false
  let qRun2 := mkRun k 9 false
  let qRun3 := mkRun k 9 false
  let hs5 := #[holdRun qRun1, holdRun qRun2, holdRun qRun3]
  let rQ1 := runSnap (Account.Run.qtsStep qRun1 (spApply k))
  let rQ2 := runSnap (Account.Run.qtsStep qRun2 (spNone k))
  let rQ3 := runSnap (Account.Run.qtsStep qRun3 (spGap k))
  let contApply (m : Nat) : Account.Container Nat := { span := ⟨m + 10, 1⟩, date := m + 99, updates := #[mkRecord m false], peers := m + 3 }
  let contGap (m : Nat) : Account.Container Nat := { span := ⟨m + 20, 1⟩, date := m + 99, updates := #[mkRecord m false], peers := m + 3 }
  let uS1 := runSnap (Account.Run.seqStep (mkRun k 9 false) (contApply k))
  let uS2 := runSnap (Account.Run.seqStep (mkRun k 9 false) (contGap k))
  let sRun1 := mkRun k 9 false
  let sRun2 := mkRun k 9 false
  let hs6 := #[holdRun sRun1, holdRun sRun2]
  let rS1 := runSnap (Account.Run.seqStep sRun1 (contApply k))
  let rS2 := runSnap (Account.Run.seqStep sRun2 (contGap k))
  let st : AccountState := ⟨k + 9, k + 9, k + 5, k + 9⟩
  let gs : Array (UpdateGroup Nat) := #[.withPts #[mkRecord k false] (k + 1), .updatePts ⟨k + 11, 1⟩ (k + 2),
    .withQts #[mkRecord k false] (k + 3), .withSeq #[mkRecord k false] ⟨k + 10, 1⟩ (k + 6) (k + 4)]
  let uSeq := Account.sequence ⟨k + 9, k + 9, k + 5, k + 9⟩ gs
  let hs7 := #[hold st, hold gs]
  let rSeq := Account.sequence st gs
  observePair (uSp, uGp, uGc, uP1, uP2, uP3, uQ1, uQ2, uQ3, uS1, uS2, uSeq)
          (rSp, rGp, rGc, rP1, rP2, rP3, rQ1, rQ2, rQ3, rS1, rS2, rSeq)
          (hs1 ++ hs2 ++ hs3 ++ hs4 ++ hs5 ++ hs6 ++ hs7)

@[noinline] private def mkAcctState (k : Nat) (kind : Account.PolicyKind) (q : List (Account.Entry Nat)) : Account.State Nat :=
  { policy := ⟨k + 50, kind⟩,
    stored := some ⟨k + 10, k + 20, k + 30, k + 40⟩,
    queue := q,
    status := .idle,
    nextToken := k + 1,
    resets := 0,
    channelResets := .none }

@[noinline] private def mkAcctQueue (k : Nat) : List (Account.Entry Nat) :=
  [{ op := .fetchDifference #[k + 1], running := some (.readInputs ⟨k⟩) },
   { op := .processBatch #[.updatePts ⟨k + 11, 1⟩ (k + 2)] #[k + 3], running := none },
   { op := .stateBarrier [k + 4, k + 5] #[k + 6], running := none },
   { op := .replayPrebuilt (k + 7), running := none },
   { op := .dispatchEvents #[k + 8], running := none },
   { op := .custom (k + 9), running := none },
   { op := .gapWait, running := none }]

private def holdAcctState (s : Account.State Nat) : Array Held :=
  #[hold s, hold s.stored, hold s.channelResets] ++ holdList s.queue ++
    (s.queue.map fun e => #[hold e.op, hold e.running]).toArray.flatten

@[noinline] private def runAccountAndThen (k : Nat) : String :=
  let mkSt (m : Nat) : Account.Stepped Nat :=
    { state := mkAcctState m .mainApp [{ op := .custom (m + 1), running := none }], effects := #[.status .idle] }
  let u := (mkSt k).andThen fun s => { state := s.bump, effects := #[.probe ⟨k + 5⟩] }
  let keptAfter : Account.Stepped Nat :=
    { state := (mkAcctState k .mainApp [{ op := .custom (k + 1), running := none }]).bump, effects := #[.probe ⟨k + 5⟩] }
  let hs := #[hold keptAfter, hold keptAfter.state, hold keptAfter.effects]
  let r := (mkSt k).andThen fun _ => keptAfter
  observePair u r hs

@[noinline] private def runAccountExtPlan (k : Nat) : String :=
  let mkBasis (m : Nat) : AccountState := ⟨m + 10, m + 20, m + 30, m + 40⟩
  let mkAns1 (m : Nat) : Account.Answer Nat := .difference #[] #[] ⟨m + 15, m + 25, m + 35, m + 45⟩ (m + 9)
  let mkAns2 (m : Nat) : Account.Answer Nat := .differenceEmpty (m + 35) (m + 45) (m + 9)
  let mkAns3 (m : Nat) : Account.Answer Nat := .differenceSlice #[] #[] ⟨m + 15, m + 25, m + 35, m + 45⟩ (m + 9)
  let u1 := Account.extensionDifferencePlan (mkBasis k) (mkAns1 k)
  let u2 := Account.extensionDifferencePlan (mkBasis k) (mkAns2 k)
  let u3 := Account.extensionDifferencePlan (mkBasis k) (mkAns3 k)
  let b1 := mkBasis k
  let a1 := mkAns1 k
  let a2 := mkAns2 k
  let a3 := mkAns3 k
  let hs := #[hold b1, hold a1, hold a2, hold a3]
  let r1 := Account.extensionDifferencePlan b1 a1
  let r2 := Account.extensionDifferencePlan b1 a2
  let r3 := Account.extensionDifferencePlan b1 a3
  observePair (u1, u2, u3) (r1, r2, r3) hs

@[noinline] private def runAccountStep (k : Nat) : String :=
  let mkDisp (m : Nat) := mkAcctState m .mainApp [{ op := .dispatchEvents #[m + 1, m + 2], running := none }]
  let mkCust (m : Nat) := mkAcctState m .mainApp [{ op := .custom (m + 3), running := none }]
  let mkPre (m : Nat) := mkAcctState m .mainApp [{ op := .replayPrebuilt (m + 4), running := none }]
  let mkPrb1 (m : Nat) := mkAcctState m .mainApp [{ op := .stateBarrier [m + 1] #[m + 2], running := some (.probe ⟨m + 1⟩) }]
  let mkPrb2 (m : Nat) := mkAcctState m .mainApp [
    { op := .stateBarrier [m + 1] #[m + 2], running := some (.probe ⟨m + 1⟩) },
    { op := .custom (m + 9), running := none }]
  let mkRep (m : Nat) := mkAcctState m .mainApp (mkAcctQueue m)
  let u := (
    (mkDisp k).startPlain,
    (mkCust k).startPlain,
    (mkPre k).startPlain,
    (mkPrb1 k).onProbed,
    (mkPrb2 k).onProbed,
    (mkRep k).replaceWith (.fetchDifference #[k + 20])
  )
  let s1 := mkDisp k
  let s2 := mkCust k
  let s3 := mkPre k
  let s4 := mkPrb1 k
  let s5 := mkPrb2 k
  let s6 := mkRep k
  let hs := holdAcctState s1 ++ holdAcctState s2 ++ holdAcctState s3 ++ holdAcctState s4 ++ holdAcctState s5 ++ holdAcctState s6
  let r := (
    s1.startPlain,
    s2.startPlain,
    s3.startPlain,
    s4.onProbed,
    s5.onProbed,
    s6.replaceWith (.fetchDifference #[k + 20])
  )
  observePair u r hs

@[noinline] private def mkChan (k : Nat) (run : Option Channels.Running) (excl : Bool) : Channels.Channel Nat :=
  { stored := some ⟨k + 10, some (k + 5)⟩,
    running := run,
    held := #[mkRecord k false],
    sources := #[k + 1],
    wantPoll := false,
    wantReset := false,
    reachable := true,
    watchers := 1,
    viewWant := false,
    viewOnly := false,
    timeout := 30,
    viewTimer := some ⟨k + 9⟩,
    excluded := excl }

@[noinline] private def mkChanState (k : Nat) (id : ChannelId) (c : Channels.Channel Nat) : Channels.State Nat :=
  { policy := ⟨k + 20, .mainApp⟩,
    channels := [(id, c), (⟨k + 99⟩, mkChan (k + 1) none true)],
    accountAsked := [id, ⟨k + 99⟩],
    nextToken := k + 2 }

private def holdChan (c : Channels.Channel Nat) : Array Held :=
  #[hold c, hold c.stored, hold c.running, hold c.held, hold c.sources, hold c.viewTimer]

private def holdChanState (s : Channels.State Nat) : Array Held :=
  #[hold s] ++ holdList s.accountAsked ++ holdList s.channels ++
    (s.channels.map fun x => holdChan x.2).toArray.flatten

@[noinline] private def runChannelsAndThen (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let mkSt (m : Nat) : Channels.Stepped Nat :=
    { state := mkChanState m id (mkChan m none false), effects := #[.resetsSettled] }
  let u := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.readState ⟨k + 8⟩ id] }
  let kept : Channels.Stepped Nat :=
    { state := { mkChanState k id (mkChan k none false) with nextToken := k + 3 }, effects := #[.readState ⟨k + 8⟩ id] }
  let hs := #[hold kept, hold kept.state, hold kept.effects]
  let r := (mkSt k).andThen fun _ => kept
  observePair u r hs

@[noinline] private def runChannelsSeq (k : Nat) : String :=
  let mkSeq (m : Nat) : Channels.Sequenced Nat := { pts := m + 9, afterHole := false, kept := #[] }
  let recA (m : Nat) : UpdateRecord Nat := { span := some ⟨m + 10, 1⟩, kind := .other, content := m + 1 }
  let recG (m : Nat) : UpdateRecord Nat := { span := some ⟨m + 20, 1⟩, kind := .other, content := m + 2 }
  let recO (m : Nat) : UpdateRecord Nat := { span := some ⟨m + 5, 1⟩, kind := .other, content := m + 3 }
  let recN (m : Nat) : UpdateRecord Nat := { span := none, kind := .other, content := m + 4 }
  let u1 := Channels.Sequenced.add (mkSeq k) (recA k)
  let u2 := Channels.Sequenced.add (mkSeq k) (recG k)
  let u3 := Channels.Sequenced.add (mkSeq k) (recO k)
  let u4 := Channels.Sequenced.add (mkSeq k) (recN k)
  let q1 := mkSeq k
  let q2 := mkSeq k
  let q3 := mkSeq k
  let q4 := mkSeq k
  let hs := #[hold q1, hold q2, hold q3, hold q4]
  let r1 := Channels.Sequenced.add q1 (recA k)
  let r2 := Channels.Sequenced.add q2 (recG k)
  let r3 := Channels.Sequenced.add q3 (recO k)
  let r4 := Channels.Sequenced.add q4 (recN k)
  let arr (m : Nat) : Array (UpdateRecord Nat) := #[recA m, recG m, recO m, recN m]
  let uRec := Channels.sequenceRecords (k + 9) (arr k)
  let a := arr k
  let hs2 := #[hold a]
  let rRec := Channels.sequenceRecords (k + 9) a
  observePair (u1, u2, u3, u4, uRec) (r1, r2, r3, r4, rRec) (hs ++ hs2)

@[noinline] private def runChannelsDirect (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let st0 (m : Nat) := mkChanState m id (mkChan m none false)
  let basis : Option Channels.ChannelState := some ⟨k + 10, some (k + 5)⟩
  let reqDiff : Channels.Request := .difference id (k + 10) (k + 20)
  let reqDial : Channels.Request := .dialog id
  let uSR1 := (st0 k).onStateRead id (mkChan k (some (.read ⟨k + 1⟩ false)) false) false basis
  let uSR2 := (st0 k).onStateRead id (mkChan k (some (.read ⟨k + 1⟩ true)) false) true basis
  let cSR1 := mkChan k (some (.read ⟨k + 1⟩ false)) false
  let cSR2 := mkChan k (some (.read ⟨k + 1⟩ true)) false
  let sSR1 := st0 k
  let sSR2 := st0 k
  let hsSR := holdChan cSR1 ++ holdChan cSR2 ++ holdChanState sSR1 ++ holdChanState sSR2
  let rSR1 := sSR1.onStateRead id cSR1 false basis
  let rSR2 := sSR2.onStateRead id cSR2 true basis
  let ansDiff : Channels.Answer Nat := .difference (k + 15) true (some 30) #[] #[] (k + 1)
  let ansLong : Channels.Answer Nat := .tooLong (some (k + 16)) (some (k + 16)) (some 30) #[] (k + 2)
  let ansDial : Channels.Answer Nat := .dialog (some (k + 17)) (some (k + 17)) #[] (k + 3)
  let ansFail : Channels.Answer Nat := .failed .transient
  let uA1 := (st0 k).onAnswer id (mkChan k (some (.request ⟨k + 1⟩ reqDiff basis 0)) false) reqDiff basis 0 ansDiff
  let uA2 := (st0 k).onAnswer id (mkChan k (some (.request ⟨k + 1⟩ reqDiff basis 0)) false) reqDiff basis 0 ansLong
  let uA3 := (st0 k).onAnswer id (mkChan k (some (.request ⟨k + 1⟩ reqDial basis 0)) false) reqDial basis 0 ansDial
  let uA4 := (st0 k).onAnswer id (mkChan k (some (.request ⟨k + 1⟩ reqDiff basis 0)) false) reqDiff basis 0 ansFail
  let cA1 := mkChan k (some (.request ⟨k + 1⟩ reqDiff basis 0)) false
  let cA2 := mkChan k (some (.request ⟨k + 1⟩ reqDiff basis 0)) false
  let cA3 := mkChan k (some (.request ⟨k + 1⟩ reqDial basis 0)) false
  let cA4 := mkChan k (some (.request ⟨k + 1⟩ reqDiff basis 0)) false
  let hsA := holdChan cA1 ++ holdChan cA2 ++ holdChan cA3 ++ holdChan cA4
  let rA1 := (st0 k).onAnswer id cA1 reqDiff basis 0 ansDiff
  let rA2 := (st0 k).onAnswer id cA2 reqDiff basis 0 ansLong
  let rA3 := (st0 k).onAnswer id cA3 reqDial basis 0 ansDial
  let rA4 := (st0 k).onAnswer id cA4 reqDiff basis 0 ansFail
  let planned : Channels.ChannelState := ⟨k + 15, some (k + 5)⟩
  let uC1 := (st0 k).onCommitted id (mkChan k (some (.commit ⟨k + 1⟩ planned .reset)) false) planned .reset .applied
  let uC2 := (st0 k).onCommitted id (mkChan k (some (.commit ⟨k + 1⟩ planned (.push true))) false) planned (.push true) (.rejected basis)
  let cC1 := mkChan k (some (.commit ⟨k + 1⟩ planned .reset)) false
  let cC2 := mkChan k (some (.commit ⟨k + 1⟩ planned (.push true))) false
  let hsC := holdChan cC1 ++ holdChan cC2
  let rC1 := (st0 k).onCommitted id cC1 planned .reset .applied
  let rC2 := (st0 k).onCommitted id cC2 planned (.push true) (.rejected basis)
  let uT1 := (st0 k).onTimerFired id (mkChan k (some (.retry ⟨k + 1⟩ reqDiff basis 1)) false) ⟨k + 1⟩
  let uT2 := (st0 k).onTimerFired id (mkChan k none false) ⟨k + 9⟩
  let cT1 := mkChan k (some (.retry ⟨k + 1⟩ reqDiff basis 1)) false
  let cT2 := mkChan k none false
  let hsT := holdChan cT1 ++ holdChan cT2
  let rT1 := (st0 k).onTimerFired id cT1 ⟨k + 1⟩
  let rT2 := (st0 k).onTimerFired id cT2 ⟨k + 9⟩
  let sRA := st0 k
  let ids := [id, ⟨k + 99⟩, ⟨k + 50⟩]
  let uRA := (st0 k).onResetAsked [id, ⟨k + 99⟩, ⟨k + 50⟩] true
  let hsRA := holdChanState sRA ++ holdList ids
  let rRA := sRA.onResetAsked ids true
  observePair (uSR1, uSR2, uA1, uA2, uA3, uA4, uC1, uC2, uT1, uT2, uRA)
          (rSR1, rSR2, rA1, rA2, rA3, rA4, rC1, rC2, rT1, rT2, rRA)
          (hsSR ++ hsA ++ hsC ++ hsT ++ hsRA)

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "acctSeq" => some (runAccountSequencing k)
    | "acctAndThen" => some (runAccountAndThen k)
    | "acctExtPlan" => some (runAccountExtPlan k)
    | "acctStep" => some (runAccountStep k)
    | "chanAndThen" => some (runChannelsAndThen k)
    | "chanSeq" => some (runChannelsSeq k)
    | "chanDirect" => some (runChannelsDirect k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

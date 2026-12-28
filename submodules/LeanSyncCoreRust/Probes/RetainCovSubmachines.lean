import SyncCore.ChatList.Step
import SyncCore.Refs.Step
import SyncCore.ReadState.Step
import SyncCore.History.Step
import SyncCore.TopicList.Step
import SyncCore.Outbox.Step
import SyncCore.Priority.Step
import SyncCore.Refresh.Step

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

@[noinline] private def mkChatHole (k n : Nat) : ChatList.Hole :=
  { folder := k % 2, index := { timestamp := k + n * 10, messageId := k + n, peer := k + n + 100 } }

@[noinline] private def mkChatState (k : Nat) (withRun : Bool) : ChatList.State :=
  let h1 := mkChatHole k 1
  let h2 := mkChatHole k 2
  let h3 := mkChatHole k 3
  let h4 := mkChatHole k 4
  { wanted := [h1, h2, h3],
    running := if withRun then some (.request ⟨k + 1⟩ h1 1) else none,
    waiting := [
      { hole := h1, timer := some ⟨k + 10⟩, failures := 1 },
      { hole := h2, timer := some ⟨k + 11⟩, failures := 2 },
      { hole := h3, timer := none, failures := 3 },
      { hole := h4, timer := some ⟨k + 10⟩, failures := 1 }
    ],
    nextToken := k + 20 }

private def holdChatState (s : ChatList.State) : Array Held :=
  #[hold s, hold s.running] ++ holdList s.wanted ++ holdList s.waiting

@[noinline] private def runChatList (k : Nat) : String :=
  let mkSt (m : Nat) : ChatList.Stepped Nat :=
    { state := mkChatState m false, effects := #[.cancel ⟨m + 1⟩] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let kept : ChatList.Stepped Nat :=
    { state := { mkChatState k false with nextToken := k + 21 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let uStart : ChatList.Stepped Nat := (mkChatState k false).start
  let stStart := mkChatState k false
  let rStart : ChatList.Stepped Nat := stStart.start
  let uNH := (mkChatState k false).nextHole
  let stNH := mkChatState k false
  let rNH := stNH.nextHole
  let uUnw : ChatList.Stepped Nat := (mkChatState k true).onUnwanted (mkChatHole k 1)
  let stUnw := mkChatState k true
  let rUnw : ChatList.Stepped Nat := stUnw.onUnwanted (mkChatHole k 1)
  let uWAT := (mkChatState k false).waitingAfterTimer ⟨k + 10⟩
  let stWAT := mkChatState k false
  let rWAT := stWAT.waitingAfterTimer ⟨k + 10⟩
  let uRepr := reprStr (mkChatState k true)
  let stRepr := mkChatState k true
  let hsRepr := holdChatState stRepr
  let rRepr := reprStr stRepr
  let hs := hsAT ++ holdChatState stStart ++ holdChatState stNH ++ holdChatState stUnw ++ holdChatState stWAT ++ hsRepr
  observePair (uAT, uStart, uNH, uUnw, uWAT, uRepr) (rAT, rStart, rNH, rUnw, rWAT, rRepr) hs

@[noinline] private def mkRefKey (k n : Nat) : Refs.Key := { peer := k + n, kind := .reply }

@[noinline] private def mkRefWant (k n : Nat) (vis : Bool) : Refs.Want :=
  { key := mkRefKey k n, gen := k + n * 5, visible := vis }

@[noinline] private def mkRefState (k : Nat) : Refs.State :=
  let w1 := mkRefWant k 1 true
  let w2 := mkRefWant k 2 false
  let w3 := mkRefWant k 3 true
  { wanted := [w1, w2, w3],
    running := [
      { token := ⟨k + 1⟩, want := mkRefWant k 4 true, failures := 1, stage := .request },
      { token := ⟨k + 2⟩, want := mkRefWant k 5 false, failures := 0, stage := .committing },
      { token := ⟨k + 3⟩, want := mkRefWant k 6 true, failures := 2, stage := .request }
    ],
    waiting := [
      { key := mkRefKey k 1, timer := some ⟨k + 10⟩, failures := 1 },
      { key := mkRefKey k 2, timer := none, failures := 2 },
      { key := mkRefKey k 3, timer := some ⟨k + 11⟩, failures := 3 }
    ],
    nextToken := k + 20 }

private def holdRefState (s : Refs.State) : Array Held :=
  #[hold s] ++ holdList s.wanted ++ holdList s.running ++ holdList s.waiting

@[noinline] private def runRefs (k : Nat) : String :=
  let mkSt (m : Nat) : Refs.Stepped Nat :=
    { state := mkRefState m, effects := #[.cancel ⟨m + 1⟩] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let kept : Refs.Stepped Nat :=
    { state := { mkRefState k with nextToken := k + 21 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let uM1 := Refs.Want.merge (mkRefWant k 1 false) (mkRefWant k 1 true)
  let uM2 := Refs.Want.merge (mkRefWant k 10 true) (mkRefWant k 1 false)
  let v1 := mkRefWant k 1 true
  let v2 := mkRefWant k 1 false
  let hsM := #[hold v1, hold v2]
  let rM1 := Refs.Want.merge (mkRefWant k 1 false) v1
  let rM2 := Refs.Want.merge (mkRefWant k 10 true) v2
  let mkOp (m : Nat) : Refs.Op := { token := ⟨m + 1⟩, want := mkRefWant m 4 true, failures := 1, stage := .request }
  let uAdv := (mkRefState k).advance (mkOp k)
  let stAdv := mkRefState k
  let rAdv := stAdv.advance (mkOp k)
  let uStd := (mkRefState k).started (mkRefWant k 1 true)
  let stStd := mkRefState k
  let rStd := stStd.started (mkRefWant k 1 true)
  let uRepr := reprStr (mkRefState k)
  let stRepr := mkRefState k
  let hsRepr := holdRefState stRepr
  let rRepr := reprStr stRepr
  let hs := hsAT ++ hsM ++ holdRefState stAdv ++ holdRefState stStd ++ hsRepr
  observePair (uAT, uM1, uM2, uAdv, uStd, uRepr) (rAT, rM1, rM2, rAdv, rStd, rRepr) hs

@[noinline] private def mkReadKey (k n : Nat) : ReadState.Key := { peer := k + n, thread := some (k + n + 1) }

@[noinline] private def mkReadWant (k n : Nat) (push : Bool) : ReadState.Want :=
  { key := mkReadKey k n, mark := k + n * 10, push := push }

@[noinline] private def mkReadState (k : Nat) : ReadState.State :=
  { wanted := [mkReadWant k 1 true, mkReadWant k 2 false, mkReadWant k 3 true],
    running := [
      { token := ⟨k + 1⟩, want := mkReadWant k 4 false, failures := 1, stage := .request },
      { token := ⟨k + 2⟩, want := mkReadWant k 5 true, failures := 0, stage := .committing },
      { token := ⟨k + 3⟩, want := mkReadWant k 6 false, failures := 2, stage := .request }
    ],
    waiting := [
      { key := mkReadKey k 1, timer := some ⟨k + 10⟩, failures := 1 },
      { key := mkReadKey k 2, timer := none, failures := 2 },
      { key := mkReadKey k 3, timer := some ⟨k + 11⟩, failures := 3 }
    ],
    nextToken := k + 20 }

private def holdReadState (s : ReadState.State) : Array Held :=
  #[hold s] ++ holdList s.wanted ++ holdList s.running ++ holdList s.waiting

@[noinline] private def runReadState (k : Nat) : String :=
  let mkSt (m : Nat) : ReadState.Stepped Nat :=
    { state := mkReadState m, effects := #[.cancel ⟨m + 1⟩] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let kept : ReadState.Stepped Nat :=
    { state := { mkReadState k with nextToken := k + 21 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let uM1 := ReadState.Want.merge (mkReadWant k 1 false) (mkReadWant k 1 true)
  let uM2 := ReadState.Want.merge (mkReadWant k 10 true) (mkReadWant k 1 false)
  let v1 := mkReadWant k 1 true
  let v2 := mkReadWant k 1 false
  let hsM := #[hold v1, hold v2]
  let rM1 := ReadState.Want.merge (mkReadWant k 1 false) v1
  let rM2 := ReadState.Want.merge (mkReadWant k 10 true) v2
  let mkOp (m : Nat) : ReadState.Op := { token := ⟨m + 1⟩, want := mkReadWant m 4 false, failures := 1, stage := .request }
  let uAdv := (mkReadState k).advance (mkOp k)
  let stAdv := mkReadState k
  let rAdv := stAdv.advance (mkOp k)
  let uTP : ReadState.Stepped Nat := (mkReadState k).toPush (mkOp k)
  let stTP := mkReadState k
  let opTP := mkOp k
  let hsTP := holdReadState stTP ++ #[hold opTP, hold opTP.want]
  let rTP : ReadState.Stepped Nat := stTP.toPush opTP
  let uRepr := reprStr (mkReadState k)
  let stRepr := mkReadState k
  let hsRepr := holdReadState stRepr
  let rRepr := reprStr stRepr
  let hs := hsAT ++ hsM ++ holdReadState stAdv ++ hsTP ++ hsRepr
  observePair (uAT, uM1, uM2, uAdv, uTP, uRepr) (rAT, rM1, rM2, rAdv, rTP, rRepr) hs

@[noinline] private def mkHistEntry (k n : Nat) (around : Bool) : History.Entry :=
  { key := { peer := k + n, thread := none, space := 0 },
    direction := if around then .around (k + 20) else .range (k + 1) (k + 50),
    count := 40,
    shape := { aroundInfers := true, sparseAround := false, implicit := false, reconciles := true } }

@[noinline] private def mkHistState (k : Nat) : History.State Nat :=
  let e1 := mkHistEntry k 1 true
  let e2 := mkHistEntry k 2 false
  let e3 := mkHistEntry k 3 true
  { wanted := [(.view, e1), (.preload, e2), (.thread, e3)],
    running := [
      { token := ⟨k + 1⟩, source := .preload, entry := mkHistEntry k 4 false, stage := .request 1 },
      { token := ⟨k + 2⟩, source := .view, entry := mkHistEntry k 5 true, stage := .request 0 }
    ],
    waiting := [
      { entry := e1, timer := none, failures := 1 },
      { entry := e2, timer := some ⟨k + 10⟩, failures := 2 }
    ],
    paused := [(mkHistEntry k 6 false, ⟨k + 11⟩), (mkHistEntry k 7 true, ⟨k + 12⟩)],
    nextToken := k + 20 }

private def holdHistState (s : History.State Nat) : Array Held :=
  #[hold s] ++ holdList s.wanted ++ holdList s.running ++ holdList s.waiting ++ holdList s.paused

@[noinline] private def runHistory (k : Nat) : String :=
  let mkSt (m : Nat) : History.Stepped Nat :=
    { state := mkHistState m, effects := #[.cancel ⟨m + 1⟩] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let kept : History.Stepped Nat :=
    { state := { mkHistState k with nextToken := k + 21 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let mkFill (m : Nat) : History.Fill Nat :=
    { token := ⟨m + 1⟩, source := .preload, entry := mkHistEntry m 4 false, stage := .request 1 }
  let uRep := (mkHistState k).replace (mkFill k) .committing
  let stRep := mkHistState k
  let rRep := stRep.replace (mkFill k) .committing
  let uPre := (mkHistState k).preloading
  let stPre := mkHistState k
  let rPre := stPre.preloading
  let uNxt := (mkHistState k).next
  let stNxt := mkHistState k
  let rNxt := stNxt.next
  let uSO := (mkHistState k).startOne
  let stSO := mkHistState k
  let rSO := stSO.startOne
  let uOW := (mkHistState k).onWanted .opener (mkHistEntry k 6 false)
  let stOW := mkHistState k
  let rOW := stOW.onWanted .opener (mkHistEntry k 6 false)
  let uOU := (mkHistState k).onUnwanted .view (mkHistEntry k 1 true)
  let stOU := mkHistState k
  let rOU := stOU.onUnwanted .view (mkHistEntry k 1 true)
  let ids (m : Nat) : List Nat := [m + 10, m + 20, m + 30]
  let off (m : Nat) : Option Nat := some (m + 1)
  let uAR := History.aroundRange (k + 20) (ids k) (some 10) (off k) false
  let oAR := off k
  let iAR := ids k
  let hsAR := #[hold oAR] ++ holdList iAR
  let rAR := History.aroundRange (k + 20) iAR (some 10) oAR false
  let entCB := mkHistEntry k 1 true
  let bCB := History.bounds entCB.direction entCB.count
  let uCB := History.closedBy (mkHistEntry k 1 true) bCB (ids k) (some 10) (off k) false
  let hsCB := #[hold entCB, hold entCB.direction, hold bCB]
  let rCB := History.closedBy entCB bCB iAR (some 10) oAR false
  let closedCP : Nat × Nat := (k + 5, k + 50)
  let candsCP : List Nat := [k + 10, k + 15, k + 25, k + 35, k + 45]
  let uCP := History.confirmPlan (.around (k + 20)) (k + 5, k + 50) [k + 10, k + 15, k + 25, k + 35, k + 45] 2
  let hsCP := #[hold closedCP] ++ holdList candsCP
  let rCP := History.confirmPlan (.around (k + 20)) closedCP candsCP 2
  let hs := hsAT ++ holdHistState stRep ++ holdHistState stPre ++ holdHistState stNxt ++ holdHistState stSO ++
    holdHistState stOW ++ holdHistState stOU ++ hsAR ++ hsCB ++ hsCP
  observePair (uAT, uRep, uPre, uNxt, uSO, uOW, uOU, uAR, uCB, uCP)
          (rAT, rRep, rPre, rNxt, rSO, rOW, rOU, rAR, rCB, rCP) hs

@[noinline] private def mkTopicHole (k n : Nat) : TopicList.Hole :=
  { peer := k + n, index := some { timestamp := k + n * 10, messageId := k + n, thread := k + n + 1 } }

@[noinline] private def mkTopicState (k : Nat) : TopicList.State Nat :=
  let h1 := mkTopicHole k 1
  let h2 := mkTopicHole k 2
  let h3 := mkTopicHole k 3
  { wanted := [h1, h2],
    running := [
      { token := ⟨k + 1⟩, hole := h1, failures := 1, stage := .request },
      { token := ⟨k + 2⟩, hole := h2, failures := 0, stage := .confirming (k + 9) }
    ],
    waiting := [
      { hole := h1, timer := some ⟨k + 10⟩, failures := 1 },
      { hole := h3, timer := some ⟨k + 10⟩, failures := 2 },
      { hole := h2, timer := none, failures := 3 }
    ],
    nextToken := k + 20 }

private def holdTopicState (s : TopicList.State Nat) : Array Held :=
  #[hold s] ++ holdList s.wanted ++ holdList s.running ++ holdList s.waiting

@[noinline] private def runTopicList (k : Nat) : String :=
  let mkSt (m : Nat) : TopicList.Stepped Nat :=
    { state := mkTopicState m, effects := #[.cancel ⟨m + 1⟩] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let kept : TopicList.Stepped Nat :=
    { state := { mkTopicState k with nextToken := k + 21 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let mkFill (m : Nat) : TopicList.Fill Nat :=
    { token := ⟨m + 1⟩, hole := mkTopicHole m 1, failures := 1, stage := .request }
  let uAdv := (mkTopicState k).advance (mkFill k) .committing
  let stAdv := mkTopicState k
  let rAdv := stAdv.advance (mkFill k) .committing
  let uWAT := (mkTopicState k).waitingAfterTimer ⟨k + 10⟩
  let stWAT := mkTopicState k
  let rWAT := stWAT.waitingAfterTimer ⟨k + 10⟩
  let hs := hsAT ++ holdTopicState stAdv ++ holdTopicState stWAT
  observePair (uAT, uAdv, uWAT) (rAT, rAdv, rWAT) hs

@[noinline] private def mkOutEntry (k n : Nat) : Outbox.Entry :=
  { slot := { tag := .drafts, key := .peer (k + n) }, first := k + n, last := k + n + 5 }

@[noinline] private def mkOutState (k : Nat) : Outbox.State :=
  let e1 := mkOutEntry k 1
  let e2 := mkOutEntry k 2
  let e3 := mkOutEntry k 3
  { wanted := [e1, e2],
    running := [
      { token := ⟨k + 1⟩, entry := e3, failures := 1, stage := .request, request := ⟨k + 1⟩ },
      { token := ⟨k + 2⟩, entry := mkOutEntry k 4, failures := 0, stage := .committing, request := ⟨k + 2⟩ }
    ],
    waiting := [{ slot := e1.slot, timer := none, failures := 2 }],
    nextToken := k + 20 }

private def holdOutState (s : Outbox.State) : Array Held :=
  #[hold s] ++ holdList s.wanted ++ holdList s.running ++ holdList s.waiting

@[noinline] private def runOutbox (k : Nat) : String :=
  let mkSt (m : Nat) : Outbox.Stepped Nat :=
    { state := mkOutState m, effects := #[.cancel ⟨m + 1⟩] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let kept : Outbox.Stepped Nat :=
    { state := { mkOutState k with nextToken := k + 21 }, effects := #[.startTimer ⟨k + 2⟩ 100] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let mkOp (m : Nat) : Outbox.Op :=
    { token := ⟨m + 1⟩, entry := mkOutEntry m 3, failures := 1, stage := .request, request := ⟨m + 1⟩ }
  let uAdv := (mkOutState k).advance (mkOp k)
  let stAdv := mkOutState k
  let rAdv := stAdv.advance (mkOp k)
  let uStd := (mkOutState k).started (mkOutEntry k 1)
  let stStd := mkOutState k
  let rStd := stStd.started (mkOutEntry k 1)
  let hs := hsAT ++ holdOutState stAdv ++ holdOutState stStd
  observePair (uAT, uAdv, uStd) (rAT, rAdv, rStd) hs

@[noinline] private def mkPrioState (k : Nat) (phase : Priority.Status) (held : Bool) : Priority.State :=
  { policy := { kind := .mainApp, capMillis := k + 1000 },
    phase := phase,
    committed := true,
    known := true,
    firstPage := [⟨k + 1⟩, ⟨k + 2⟩],
    holeAbove := false,
    pending := [],
    held := held,
    timer := if held then some ⟨k + 5⟩ else none,
    nextToken := k + 10 }

private def holdPrioState (s : Priority.State) : Array Held :=
  #[hold s, hold s.timer] ++ holdList s.firstPage ++ holdList s.pending

@[noinline] private def runPriority (k : Nat) : String :=
  let uSet1 := (mkPrioState k .catchingUp true).settle
  let stSet1 := mkPrioState k .catchingUp true
  let rSet1 := stSet1.settle
  let uSet2 := (mkPrioState k .idle false).settle
  let stSet2 := mkPrioState k .idle false
  let rSet2 := stSet2.settle
  let uCS1 := (mkPrioState k .idle false).onChainStarted
  let stCS1 := mkPrioState k .idle false
  let rCS1 := stCS1.onChainStarted
  let uCS2 := (mkPrioState k .catchingUp true).onChainStarted
  let stCS2 := mkPrioState k .catchingUp true
  let rCS2 := stCS2.onChainStarted
  let uIdle := (mkPrioState k .catchingUp true).onIdle
  let stIdle := mkPrioState k .catchingUp true
  let rIdle := stIdle.onIdle
  let uTF := (mkPrioState k .catchingUp true).onTimerFired ⟨k + 5⟩
  let stTF := mkPrioState k .catchingUp true
  let rTF := stTF.onTimerFired ⟨k + 5⟩
  let mkStep (m : Nat) : Priority.Stepped :=
    { state := mkPrioState m .idle false,
      effects := #[.status .catchingUp, .hold .background, .startTimer ⟨m + 1⟩ 1000, .release .background false] }
  let uRepr := reprStr (mkStep k)
  let stRepr := mkStep k
  let hsRepr := #[hold stRepr, hold stRepr.effects]
  let rRepr := reprStr stRepr
  let hs := holdPrioState stSet1 ++ holdPrioState stSet2 ++ holdPrioState stCS1 ++ holdPrioState stCS2 ++
    holdPrioState stIdle ++ holdPrioState stTF ++ hsRepr
  observePair (uSet1, uSet2, uCS1, uCS2, uIdle, uTF, uRepr) (rSet1, rSet2, rCS1, rCS2, rIdle, rTF, rRepr) hs

@[noinline] private def mkRefrState (k : Nat) : Refresh.State :=
  { entries := Refresh.Entry.all.map fun e => { entry := e, due := true, inFlight := none, failures := k % 2, timer := none, expired := false },
    held := false,
    launched := true,
    nextToken := k + 10 }

private def holdRefrState (s : Refresh.State) : Array Held :=
  #[hold s] ++ holdList s.entries

@[noinline] private def runRefresh (k : Nat) : String :=
  let mkSt (m : Nat) : Refresh.Stepped :=
    { state := mkRefrState m, effects := #[.startTimer ⟨m + 1⟩ 100] }
  let uAT := (mkSt k).andThen fun s => { state := { s with nextToken := s.nextToken + 1 }, effects := #[.startTimer ⟨k + 2⟩ 200] }
  let kept : Refresh.Stepped :=
    { state := { mkRefrState k with nextToken := k + 11 }, effects := #[.startTimer ⟨k + 2⟩ 200] }
  let hsAT := #[hold kept, hold kept.state, hold kept.effects]
  let rAT := (mkSt k).andThen fun _ => kept
  let uSO := (mkRefrState k).startOne .appUpdate
  let stSO := mkRefrState k
  let rSO := stSO.startOne .appUpdate
  let mkStep (m : Nat) : Refresh.Stepped :=
    { state := mkRefrState m,
      effects := #[.send ⟨m + 1⟩ .appUpdate false, .startTimer ⟨m + 1⟩ 30000, .send ⟨m + 2⟩ .promoData true, .startTimer ⟨m + 2⟩ 30000] }
  let uRepr := reprStr (mkStep k)
  let stRepr := mkStep k
  let hsRepr := #[hold stRepr, hold stRepr.effects]
  let rRepr := reprStr stRepr
  let hs := hsAT ++ holdRefrState stSO ++ hsRepr
  observePair (uAT, uSO, uRepr) (rAT, rSO, rRepr) hs

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "chatList" => some (runChatList k)
    | "refs" => some (runRefs k)
    | "readState" => some (runReadState k)
    | "history" => some (runHistory k)
    | "topicList" => some (runTopicList k)
    | "outbox" => some (runOutbox k)
    | "priority" => some (runPriority k)
    | "refresh" => some (runRefresh k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

import SyncCore.One.Step

open SyncCore SyncCore.One

deriving instance Repr for History.HostPlan, History.HostEffect, MachineEffect, One.Effect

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

private def steppedSnap (st : One.Stepped Nat) : String :=
  s!"{reprStr st.state}/{st.effects.size}"

@[noinline, nospecialize] private def holdStepped (st : One.Stepped Nat) : Held :=
  ⟨steppedSnap st, later steppedSnap st⟩

private def stepView (st : One.Stepped Nat) : String :=
  reprStr (st.state.glue, st.effects)

private def ruleView : HoldRule Nat → String
  | .consumed s => "consumed " ++ reprStr s.glue.kept
  | .pass s => "pass " ++ reprStr s.glue.kept

@[noinline] private def mkHistEntry (k n : Nat) : History.Entry :=
  { key := { peer := k + n, thread := none, space := 0 },
    direction := .around (k + 20),
    count := 40 }

@[noinline] private def mkOutSlot (k n : Nat) (tag : Outbox.Tag) : Outbox.Slot :=
  { tag := tag, key := .peer (k + n) }

@[noinline] private def mkOutEntry (k n : Nat) (tag : Outbox.Tag) : Outbox.Entry :=
  { slot := mkOutSlot k n tag, first := k + n, last := k + n + 5 }

@[noinline] private def mkOneState (k : Nat) : One.State Nat :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let c1 : ChannelId := ⟨k + 1⟩
  let c2 : ChannelId := ⟨k + 2⟩
  let c3 : ChannelId := ⟨k + 3⟩
  let chReset : Channels.Channel Nat := { running := some (.read ⟨k + 50⟩ true) }
  let chState : Channels.State Nat :=
    { base.sync.channels with channels := [(c2, chReset), (c3, chReset)], nextToken := k + 60 }
  let prioState : Priority.State := { base.sync.priority with held := true, firstPage := [c1] }
  let s1 := mkOutSlot k 1 .drafts
  let s2 := mkOutSlot k 2 .drafts
  let t1 : Timer := { domain := .refresh, token := ⟨k + 1⟩, kind := .up, due := k + 200, wallAt := some (k + 50), seq := 0 }
  let t2 : Timer := { domain := .refresh, token := ⟨k + 2⟩, kind := .up, due := k + 500, wallAt := some (k + 300), seq := 1 }
  let t3 : Timer := { domain := .outbox, token := ⟨k + 3⟩, kind := .up, due := k + 400, wallAt := none, seq := 2 }
  let t4 : Timer := { domain := .priority, token := ⟨k + 4⟩, kind := .connected, due := k + 600, wallAt := none, seq := 3 }
  let kept : Kept Nat :=
    { history := [(.preload, mkHistEntry k 1), (.preload, mkHistEntry k 2)],
      readStates := [{ peer := k + 1, thread := none }, { peer := k + 2, thread := some (k + 3) }],
      refs := [{ peer := k + 1, kind := .reply }, { peer := k + 2, kind := .story }],
      outbox := [(mkOutEntry k 1 .drafts, true), (mkOutEntry k 2 .appLog, false)],
      waitingForIdle := [(mkOutEntry k 3 .installedStickers, false)],
      channelEffects := [.readState ⟨k + 50⟩ c1, .readState ⟨k + 50⟩ c2, .readState ⟨k + 50⟩ c3] }
  let page : Page :=
    { known := true,
      store := [{ channel := some c1, rank := [k + 10, k + 20, k + 30] },
                { channel := some c2, rank := [k + 5, k + 15, k + 25] },
                { channel := none, rank := [k + 1, k + 2, k + 3] }],
      named := [c2, c3],
      tops := [{ channel := c2, rank := [k + 20, k + 30, k + 40], stored := false },
               { channel := c3, rank := [k + 1, k + 2, k + 3], stored := true },
               { channel := c1, rank := [k + 15, k + 25, k + 35], stored := false }],
      channels := [c1, c2, c3],
      lastPending := [c2],
      inChain := false,
      generation := k + 1,
      holeAbove := false }
  let glue : Glue Nat :=
    { pending := [{ input := .account .launched, tag := some (k + 77) }],
      launched := true,
      launchHold := true,
      accountCatchingUp := true,
      resumeHold := true,
      refreshEnabled := true,
      refreshLaunched := true,
      kept := kept,
      started := true,
      beforeStart := [],
      startReadAsked := false,
      askedOwed := [c1],
      paced := [],
      page := page,
      timers := [t1, t2, t3, t4],
      timerSeq := 4,
      connectedNow := true,
      resumeUntil := some (k + 100),
      holdStart := k,
      delayOf := [(s1, ⟨k + 3⟩), (s2, ⟨k + 99⟩)],
      lastWake := (none, none) }
  { config := base.config,
    clock := { wall := k + 100, up := k + 250, connected := k + 150 },
    sync := { base.sync with channels := chState, priority := prioState },
    glue := glue }

private def holdOneState (s : One.State Nat) : Array Held :=
  let g := s.glue
  let k := g.kept
  #[hold s, hold s.config, hold s.clock, hold s.sync, hold g, hold k, hold g.page, hold g.resumeUntil, hold g.lastWake] ++
    holdList g.pending ++ holdList g.timers ++ holdList g.delayOf ++ holdList g.askedOwed ++
    holdList k.history ++ holdList k.readStates ++ holdList k.refs ++ holdList k.outbox ++
    holdList k.waitingForIdle ++ holdList k.channelEffects ++
    holdList g.page.store ++ holdList g.page.named ++ holdList g.page.tops ++ holdList g.page.channels

private def holdRuleEq (a b : HoldRule Nat) : Bool :=
  match a, b with
  | .consumed x, .consumed y => x == y
  | .pass x, .pass y => x == y
  | _, _ => false

@[noinline] private def runOneHold (k : Nat) : String :=
  let mkInputs (m : Nat) : List (Sync.Input Nat) :=
    [.history (.wanted .preload (mkHistEntry m 5)),
     .history (.unwanted .preload (mkHistEntry m 1)),
     .readState (.validate { peer := m + 9, thread := none } (m + 1)),
     .refs (.wanted { peer := m + 9, kind := .emoji } (m + 2) false),
     .refs (.dropped { peer := m + 1, kind := .reply }),
     .outbox (.added (mkOutEntry m 5 .drafts) true),
     .outbox (.added (mkOutEntry m 6 .installedStickers) false),
     .outbox (.removed (mkOutSlot m 1 .drafts))]
  let u1 := (mkOneState k).holdPost (.history (.wanted .preload (mkHistEntry k 5)))
  let u2 := (mkOneState k).holdPost (.history (.unwanted .preload (mkHistEntry k 1)))
  let u3 := (mkOneState k).holdPost (.readState (.validate { peer := k + 9, thread := none } (k + 1)))
  let u4 := (mkOneState k).holdPost (.refs (.wanted { peer := k + 9, kind := .emoji } (k + 2) false))
  let u5 := (mkOneState k).holdPost (.refs (.dropped { peer := k + 1, kind := .reply }))
  let u6 := (mkOneState k).holdPost (.outbox (.added (mkOutEntry k 5 .drafts) true))
  let u7 := (mkOneState k).holdPost (.outbox (.added (mkOutEntry k 6 .installedStickers) false))
  let u8 := (mkOneState k).holdPost (.outbox (.removed (mkOutSlot k 1 .drafts)))
  let inps := mkInputs k
  let s1 := mkOneState k
  let s2 := mkOneState k
  let s3 := mkOneState k
  let s4 := mkOneState k
  let s5 := mkOneState k
  let s6 := mkOneState k
  let s7 := mkOneState k
  let s8 := mkOneState k
  let hsIn := holdList inps
  let r1 := s1.holdPost (inps.getD 0 (.account .launched))
  let r2 := s2.holdPost (inps.getD 1 (.account .launched))
  let r3 := s3.holdPost (inps.getD 2 (.account .launched))
  let r4 := s4.holdPost (inps.getD 3 (.account .launched))
  let r5 := s5.holdPost (inps.getD 4 (.account .launched))
  let r6 := s6.holdPost (inps.getD 5 (.account .launched))
  let r7 := s7.holdPost (inps.getD 6 (.account .launched))
  let r8 := s8.holdPost (inps.getD 7 (.account .launched))
  let uHB := (mkOneState k).handBack
  let sHB := mkOneState k
  let rHB := sHB.handBack
  let uRel := (mkOneState k).release false
  let sRel := mkOneState k
  let rRel := sRel.release false
  let uSt1 := (mkOneState k).statusGlue .catchingUp
  let uSt2 := (mkOneState k).statusGlue .idle
  let sSt1 := mkOneState k
  let sSt2 := mkOneState k
  let rSt1 := sSt1.statusGlue .catchingUp
  let rSt2 := sSt2.statusGlue .idle
  let hs := hsIn ++ holdOneState s1 ++ holdOneState s2 ++ holdOneState s3 ++ holdOneState s4 ++
    holdOneState s5 ++ holdOneState s6 ++ holdOneState s7 ++ holdOneState s8 ++
    holdOneState sHB ++ holdOneState sRel ++ holdOneState sSt1 ++ holdOneState sSt2
  let same := holdRuleEq u1 r1 && holdRuleEq u2 r2 && holdRuleEq u3 r3 && holdRuleEq u4 r4 &&
    holdRuleEq u5 r5 && holdRuleEq u6 r6 && holdRuleEq u7 r7 && holdRuleEq u8 r8 &&
    uHB.state == rHB.state && uHB.effects == rHB.effects &&
    uRel.state == rRel.state && uRel.effects == rRel.effects &&
    uSt1.state == rSt1.state && uSt1.effects == rSt1.effects &&
    uSt2.state == rSt2.state && uSt2.effects == rSt2.effects
  let left := String.intercalate "|" [ruleView u1, ruleView u2, ruleView u3, ruleView u4, ruleView u5, ruleView u6, ruleView u7, ruleView u8, stepView uHB, stepView uRel, stepView uSt1, stepView uSt2]
  let right := String.intercalate "|" [ruleView r1, ruleView r2, ruleView r3, ruleView r4, ruleView r5, ruleView r6, ruleView r7, ruleView r8, stepView rHB, stepView rRel, stepView rSt1, stepView rSt2]
  observations left right (same && intact hs)

@[noinline] private def runOneStep (k : Nat) : String :=
  let mkSt (m : Nat) : One.Stepped Nat := { state := mkOneState m, effects := #[.more] }
  let uThen := (mkSt k).then fun s => { state := s, effects := #[.channelResetsEnded] }
  let keptAfter : One.Stepped Nat := { state := mkOneState k, effects := #[.channelResetsEnded] }
  let hsThen := #[holdStepped keptAfter] ++ holdOneState keptAfter.state
  let rThen := (mkSt k).then fun _ => keptAfter
  let uFR := (mkOneState k).fireResume
  let sFR := mkOneState k
  let rFR := sFR.fireResume
  let uRW := (mkOneState k).rearmByWall
  let sRW := mkOneState k
  let rRW := sRW.rearmByWall
  let slots (m : Nat) : List Outbox.Slot := [mkOutSlot m 1 .drafts, mkOutSlot m 2 .drafts]
  let uFl := (mkOneState k).flush (slots k)
  let sFl := mkOneState k
  let slFl := slots k
  let rFl := sFl.flush slFl
  let uHd := (mkOneState k).head
  let sHd := mkOneState k
  let rHd := sHd.head
  let uH1 := (mkOneState k).onHost .foreground
  let uH2 := (mkOneState k).onHost (.owedResets [⟨k + 1⟩, ⟨k + 5⟩, ⟨k + 6⟩])
  let uH3 := (mkOneState k).onHost (.pageCommitted (.chatList (.committed ⟨k + 1⟩ .applied)) (k + 88)
    [{ channel := ⟨k + 5⟩, stored := none, reachable := true, pts := some (k + 9), source := k + 1 }])
  let sH1 := mkOneState k
  let sH2 := mkOneState k
  let sH3 := mkOneState k
  let rH1 := sH1.onHost .foreground
  let rH2 := sH2.onHost (.owedResets [⟨k + 1⟩, ⟨k + 5⟩, ⟨k + 6⟩])
  let rH3 := sH3.onHost (.pageCommitted (.chatList (.committed ⟨k + 1⟩ .applied)) (k + 88)
    [{ channel := ⟨k + 5⟩, stored := none, reachable := true, pts := some (k + 9), source := k + 1 }])
  let uSN := (mkOneState k).stepNow (.account .launched)
  let sSN := mkOneState k
  let rSN := sSN.stepNow (.account .launched)
  let hs := hsThen ++ holdOneState sFR ++ holdOneState sRW ++ holdOneState sFl ++ holdList slFl ++
    holdOneState sHd ++ holdOneState sH1 ++ holdOneState sH2 ++ holdOneState sH3 ++ holdOneState sSN
  let same := uThen.state == rThen.state && uThen.effects == rThen.effects &&
    uFR.state == rFR.state && uFR.effects == rFR.effects &&
    uRW.state == rRW.state && uRW.effects == rRW.effects &&
    uFl.state == rFl.state && uFl.effects == rFl.effects &&
    uHd == rHd &&
    uH1.state == rH1.state && uH1.effects == rH1.effects &&
    uH2.state == rH2.state && uH2.effects == rH2.effects &&
    uH3.state == rH3.state && uH3.effects == rH3.effects &&
    uSN.state == rSN.state && uSN.effects == rSN.effects
  let left := String.intercalate "|" [stepView uThen, stepView uFR, stepView uRW, stepView uFl, reprStr uHd, stepView uH1, stepView uH2, stepView uH3, stepView uSN]
  let right := String.intercalate "|" [stepView rThen, stepView rFR, stepView rRW, stepView rFl, reprStr rHd, stepView rH1, stepView rH2, stepView rH3, stepView rSN]
  observations left right (same && intact hs)

@[noinline] private def runOneTimers (k : Nat) : String :=
  let ranOut : Option (Sync.Input Nat) := some (.outbox (.added (mkOutEntry k 1 .drafts) false))
  let uAO1 := (mkOneState k).absorbOne none [] .priority ⟨k + 20⟩ 1000
  let uAO2 := (mkOneState k).absorbOne none [⟨k + 21⟩] .refresh ⟨k + 21⟩ 2000
  let uAO3 := (mkOneState k).absorbOne none [] .refresh ⟨k + 22⟩ 2000
  let uAO4 := (mkOneState k).absorbOne ranOut [] .outbox ⟨k + 23⟩ 300
  let sAO1 := mkOneState k
  let sAO2 := mkOneState k
  let sAO3 := mkOneState k
  let sAO4 := mkOneState k
  let rAO1 := sAO1.absorbOne none [] .priority ⟨k + 20⟩ 1000
  let rAO2 := sAO2.absorbOne none [⟨k + 21⟩] .refresh ⟨k + 21⟩ 2000
  let rAO3 := sAO3.absorbOne none [] .refresh ⟨k + 22⟩ 2000
  let rAO4 := sAO4.absorbOne ranOut [] .outbox ⟨k + 23⟩ 300
  let effs (m : Nat) : Array (One.Effect Nat) :=
    #[.machine (.priority (.startTimer ⟨m + 30⟩ 1000)),
      .machine (.refresh (.send ⟨m + 31⟩ .appUpdate false)),
      .machine (.refresh (.startTimer ⟨m + 31⟩ 30000)),
      .machine (.refresh (.startTimer ⟨m + 32⟩ 5000)),
      .machine (.outbox (.startTimer ⟨m + 33⟩ 300)),
      .machine (.account (.startTimer ⟨m + 34⟩ 70)),
      .machine (.channels (.startTimer ⟨m + 35⟩ 200)),
      .more]
  let uAbs := (mkOneState k).absorb ranOut (effs k)
  let sAbs := mkOneState k
  let rAbs := sAbs.absorb ranOut (effs k)
  let uWW := One.Stepped.withWake { state := mkOneState k, effects := #[.more] }
  let sWW := mkOneState k
  let rWW := One.Stepped.withWake { state := sWW, effects := #[.more] }
  let uDT := (mkOneState k).dueTimers
  let sDT := mkOneState k
  let rDT := sDT.dueTimers
  let mkTimers (m : Nat) : List Timer :=
    [{ domain := .refresh, token := ⟨m + 1⟩, kind := .up, due := m + 200, wallAt := none, seq := 0 },
     { domain := .outbox, token := ⟨m + 2⟩, kind := .up, due := m + 100, wallAt := none, seq := 1 },
     { domain := .priority, token := ⟨m + 3⟩, kind := .connected, due := m + 300, wallAt := none, seq := 2 }]
  let uEar := One.earliest (mkTimers k) .up
  let tsEar := mkTimers k
  let rEar := One.earliest tsEar .up
  let hs := holdOneState sAO1 ++ holdOneState sAO2 ++ holdOneState sAO3 ++ holdOneState sAO4 ++
    holdOneState sAbs ++ holdOneState sWW ++ holdOneState sDT ++ holdList tsEar
  let same := uAO1 == rAO1 && uAO2 == rAO2 && uAO3 == rAO3 && uAO4 == rAO4 &&
    uAbs.state == rAbs.state && uAbs.effects == rAbs.effects &&
    uWW.state == rWW.state && uWW.effects == rWW.effects &&
    uDT == rDT && uEar == rEar
  let left := String.intercalate "|" [reprStr uAO1.glue.timers, reprStr uAO2.glue.timers, reprStr uAO3.glue.timers, reprStr uAO4.glue.timers, stepView uAbs, stepView uWW, reprStr uDT, reprStr uEar]
  let right := String.intercalate "|" [reprStr rAO1.glue.timers, reprStr rAO2.glue.timers, reprStr rAO3.glue.timers, reprStr rAO4.glue.timers, stepView rAbs, stepView rWW, reprStr rDT, reprStr rEar]
  observations left right (same && intact hs)

private def namingSnap (n : Naming) : String :=
  s!"{n.ranked.length}/{n.unranked.length}/{(n.ranked.map fun x => x.rank.length).foldl (· + ·) 0}"

private def holdNaming (n : Naming) : Held := ⟨namingSnap n, later namingSnap n⟩

@[noinline] private def runOneLaunchCoordBoundary (k : Nat) : String :=
  let c1 : ChannelId := ⟨k + 1⟩
  let c2 : ChannelId := ⟨k + 2⟩
  let c3 : ChannelId := ⟨k + 3⟩
  let c4 : ChannelId := ⟨k + 4⟩
  let tops (m : Nat) : List ChannelTop :=
    [{ channel := ⟨m + 1⟩, rank := [m + 50, m + 60, m + 70], stored := false },
     { channel := ⟨m + 2⟩, rank := [m + 10, m + 20, m + 30], stored := true },
     { channel := ⟨m + 3⟩, rank := [m + 5, m + 6, m + 7], stored := false }]
  let mkN (m : Nat) : Naming :=
    { ranked := [{ channel := some ⟨m + 1⟩, rank := [m + 10, m + 20, m + 30] }], unranked := [⟨m + 9⟩] }
  let uN1 := namingSnap (Naming.name (tops k) (mkN k) c1)
  let uN2 := namingSnap (Naming.name (tops k) (mkN k) c3)
  let uN3 := namingSnap (Naming.name (tops k) (mkN k) c4)
  let n1 := mkN k
  let n2 := mkN k
  let n3 := mkN k
  let ts := tops k
  let hsN := #[holdNaming n1, holdNaming n2, holdNaming n3] ++ holdList ts
  let rN1 := namingSnap (Naming.name ts n1 c1)
  let rN2 := namingSnap (Naming.name ts n2 c3)
  let rN3 := namingSnap (Naming.name ts n3 c4)
  let store (m : Nat) : List PageEntry :=
    [{ channel := some ⟨m + 1⟩, rank := [m + 10, m + 20, m + 30] },
     { channel := some ⟨m + 2⟩, rank := [m + 5, m + 6, m + 7] },
     { channel := none, rank := [m + 1, m + 2, m + 3] }]
  let uRFP := One.rankedFirstPage (store k) [c1, c2, c3, c4] (tops k) 20
  let stRFP := store k
  let nmRFP := [c1, c2, c3, c4]
  let rRFP := One.rankedFirstPage stRFP nmRFP ts 20
  let uSNm := (mkOneState k).name [c1, c3, c4] (tops k)
  let sSNm := mkOneState k
  let rSNm := sSNm.name [c1, c3, c4] ts
  let uPS := (mkOneState k).preScanAll #[.status .idle, .readPollInputs ⟨k + 1⟩, .endChain ⟨k + 2⟩ #[]]
  let sPS := mkOneState k
  let rPS := sPS.preScanAll #[.status .idle, .readPollInputs ⟨k + 1⟩, .endChain ⟨k + 2⟩ #[]]
  let uSP := (mkOneState k).stepPriority .chainStarted
  let sSP := mkOneState k
  let rSP := sSP.stepPriority .chainStarted
  let uGE1 := One.glueEffects (mkOneState k) (.account (.endChain ⟨k + 1⟩ #[k + 2]))
  let uGE2 := One.glueEffects (mkOneState k) (.channels .resetsSettled)
  let uGE3 := One.glueEffects (mkOneState k) (.chatList (.cancel ⟨k + 3⟩))
  let e1 : Sync.Effect Nat := .account (.endChain ⟨k + 1⟩ #[k + 2])
  let e2 : Sync.Effect Nat := .channels .resetsSettled
  let e3 : Sync.Effect Nat := .chatList (.cancel ⟨k + 3⟩)
  let sGE := mkOneState k
  let hsGE := #[hold e1, hold e2, hold e3] ++ holdOneState sGE
  let rGE1 := One.glueEffects sGE e1
  let rGE2 := One.glueEffects sGE e2
  let rGE3 := One.glueEffects sGE e3
  let uFO := One.freshOwed [c1] [c1, c2, c3]
  let askedFO := [c1]
  let chansFO := [c1, c2, c3]
  let rFO := One.freshOwed askedFO chansFO
  let mkPost (m : Nat) : Posted Nat := { input := .chatList (.wanted { folder := 0, index := ⟨m + 1, m + 2, m + 3⟩ }), tag := some (m + 9) }
  let uPace := (mkOneState k).pace (mkPost k)
  let sPace := mkOneState k
  let pPace := mkPost k
  let rPace := sPace.pace pPace
  let uME : List (MachineEffect Nat) := [
    One.MachineEffect.of (.account (.probe ⟨k + 5⟩)),
    One.MachineEffect.of (.channels (.readState ⟨k + 5⟩ ⟨k + 1⟩)),
    One.MachineEffect.of (.chatList (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.history (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.topicList (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.readState (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.outbox (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.priority (.startTimer ⟨k + 5⟩ 100)),
    One.MachineEffect.of (.refs (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.counters (.cancel ⟨k + 5⟩)),
    One.MachineEffect.of (.refresh (.startTimer ⟨k + 5⟩ 100))]
  let eM0 : Sync.Effect Nat := .account (.probe ⟨k + 5⟩)
  let eM1 : Sync.Effect Nat := .channels (.readState ⟨k + 5⟩ ⟨k + 1⟩)
  let eM2 : Sync.Effect Nat := .chatList (.cancel ⟨k + 5⟩)
  let eM3 : Sync.Effect Nat := .history (.cancel ⟨k + 5⟩)
  let eM4 : Sync.Effect Nat := .topicList (.cancel ⟨k + 5⟩)
  let eM5 : Sync.Effect Nat := .readState (.cancel ⟨k + 5⟩)
  let eM6 : Sync.Effect Nat := .outbox (.cancel ⟨k + 5⟩)
  let eM7 : Sync.Effect Nat := .priority (.startTimer ⟨k + 5⟩ 100)
  let eM8 : Sync.Effect Nat := .refs (.cancel ⟨k + 5⟩)
  let eM9 : Sync.Effect Nat := .counters (.cancel ⟨k + 5⟩)
  let eM10 : Sync.Effect Nat := .refresh (.startTimer ⟨k + 5⟩ 100)
  let hsME := #[hold eM0, hold eM1, hold eM2, hold eM3, hold eM4, hold eM5, hold eM6, hold eM7, hold eM8, hold eM9, hold eM10]
  let rME : List (MachineEffect Nat) := [
    One.MachineEffect.of eM0,
    One.MachineEffect.of eM1,
    One.MachineEffect.of eM2,
    One.MachineEffect.of eM3,
    One.MachineEffect.of eM4,
    One.MachineEffect.of eM5,
    One.MachineEffect.of eM6,
    One.MachineEffect.of eM7,
    One.MachineEffect.of eM8,
    One.MachineEffect.of eM9,
    One.MachineEffect.of eM10]
  let eME : Sync.Effect Nat := .account (.probe ⟨k + 5⟩)
  let mkPage (m : Nat) : Page :=
    { known := true,
      store := store m,
      named := [⟨m + 1⟩, ⟨m + 2⟩, ⟨m + 3⟩],
      tops := tops m,
      channels := [⟨m + 1⟩, ⟨m + 2⟩, ⟨m + 3⟩],
      lastPending := [⟨m + 1⟩, ⟨m + 2⟩, ⟨m + 3⟩],
      inChain := true,
      generation := m + 1,
      holeAbove := true }
  let uPRepr := reprStr (mkPage k)
  let pRepr := mkPage k
  let hsPRepr := #[hold pRepr] ++ holdList pRepr.store ++ holdList pRepr.tops ++ holdList pRepr.channels
  let rPRepr := reprStr pRepr
  let hs := hsN ++ holdList stRFP ++ holdList nmRFP ++ holdOneState sSNm ++ holdOneState sPS ++
    holdOneState sSP ++ hsGE ++ holdList askedFO ++ holdList chansFO ++ holdOneState sPace ++
    #[hold pPace, hold eME] ++ hsME ++ hsPRepr
  let same := uN1 == rN1 && uN2 == rN2 && uN3 == rN3 && uRFP == rRFP &&
    uSNm == rSNm && uPS.state == rPS.state && uPS.effects == rPS.effects &&
    uSP.state == rSP.state && uSP.effects == rSP.effects &&
    uGE1 == rGE1 && uGE2 == rGE2 && uGE3 == rGE3 &&
    uFO.fresh == rFO.fresh && uFO.asked == rFO.asked &&
    uPace.state == rPace.state && uPace.effects == rPace.effects &&
    uME == rME && uPRepr == rPRepr
  let left := String.intercalate "|" [uN1, uN2, uN3, reprStr uRFP, reprStr uSNm, stepView uPS, stepView uSP, reprStr uGE1, reprStr uGE2, reprStr uGE3, reprStr (uFO.fresh, uFO.asked), stepView uPace, reprStr uME, uPRepr]
  let right := String.intercalate "|" [rN1, rN2, rN3, reprStr rRFP, reprStr rSNm, stepView rPS, stepView rSP, reprStr rGE1, reprStr rGE2, reprStr rGE3, reprStr (rFO.fresh, rFO.asked), stepView rPace, reprStr rME, rPRepr]
  observations left right (same && intact hs)

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "oneHold" => some (runOneHold k)
    | "oneStep" => some (runOneStep k)
    | "oneTimers" => some (runOneTimers k)
    | "oneLaunch" => some (runOneLaunchCoordBoundary k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

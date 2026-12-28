import SyncCore.One.Step
import SyncCore.Sched.Step

open SyncCore

private structure Held where
  text : String
  again : Unit → String

@[noinline, nospecialize] private def later {α : Type} (f : α → String) (x : α) (_ : Unit) : String := f x

@[noinline, nospecialize] private def hold {α : Type} [Repr α] (x : α) : Held := ⟨reprStr x, later reprStr x⟩

private def intact (hs : Array Held) : Bool := hs.all fun h => h.again () == h.text

@[noinline] private def mkRec (k : Nat) : UpdateRecord Nat :=
  { span := some ⟨k + 10, 1⟩, kind := .other, content := k + 7 }

@[noinline] private def uSpannedOf (k : Nat) : String :=
  let res := Account.spannedOf (k + 1) (mkRec k)
  toString res.length

@[noinline] private def rSpannedOf (k : Nat) : String :=
  let rec1 := mkRec k
  let hs := #[hold rec1, hold rec1.span]
  let res := Account.spannedOf (k + 1) rec1
  if intact hs then toString res.length else "mutated"

@[noinline] private def uGroupPtsSpans (k : Nat) : String :=
  let g : UpdateGroup Nat := .updatePts ⟨k + 10, 1⟩ (k + 2)
  toString (Account.groupPtsSpans g).length

@[noinline] private def rGroupPtsSpans (k : Nat) : String :=
  let g : UpdateGroup Nat := .updatePts ⟨k + 10, 1⟩ (k + 2)
  let hs := #[hold g]
  let res := Account.groupPtsSpans g
  if intact hs then toString res.length else "mutated"

@[noinline] private def uGroupContainers (k : Nat) : String :=
  let g : UpdateGroup Nat := .withSeq #[mkRec k] ⟨k + 10, 1⟩ (k + 3) (k + 4)
  toString (Account.groupContainers g).length

@[noinline] private def rGroupContainers (k : Nat) : String :=
  let g : UpdateGroup Nat := .withSeq #[mkRec k] ⟨k + 10, 1⟩ (k + 3) (k + 4)
  let hs := #[hold g]
  let res := Account.groupContainers g
  if intact hs then toString res.length else "mutated"

@[noinline] private def mkChan (k : Nat) (run : Option Channels.Running) : Channels.Channel Nat :=
  { stored := some ⟨k + 10, some (k + 5)⟩,
    running := run,
    held := #[mkRec k],
    sources := #[k + 1],
    wantPoll := false,
    wantReset := false,
    reachable := true,
    watchers := 1,
    viewWant := false,
    viewOnly := false,
    timeout := 30,
    viewTimer := some ⟨k + 9⟩,
    excluded := false }

@[noinline] private def mkChanState (k : Nat) : Channels.State Nat :=
  { policy := ⟨k + 20, .mainApp⟩,
    channels := [(⟨k + 99⟩, mkChan (k + 5) none)],
    accountAsked := [⟨k + 1⟩],
    nextToken := k + 2 }

@[noinline] private def uChanOnStateRead (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let c := mkChan k (some (.read ⟨k + 1⟩ false))
  reprStr ((mkChanState k).onStateRead id c false (some ⟨k + 10, none⟩))

@[noinline] private def rChanOnStateRead (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let c := mkChan k (some (.read ⟨k + 1⟩ false))
  let hs := #[hold c]
  let out := reprStr ((mkChanState k).onStateRead id c false (some ⟨k + 10, none⟩))
  if intact hs then out else "mutated"

@[noinline] private def uChanOnAnswer (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let basis : Option Channels.ChannelState := some ⟨k + 10, some (k + 5)⟩
  let req : Channels.Request := .difference id (k + 10) (k + 20)
  let c := mkChan k (some (.request ⟨k + 1⟩ req basis 0))
  reprStr ((mkChanState k).onAnswer id c req basis 0 (.difference (k + 15) true (some 30) #[] #[] (k + 1)))

@[noinline] private def rChanOnAnswer (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let basis : Option Channels.ChannelState := some ⟨k + 10, some (k + 5)⟩
  let req : Channels.Request := .difference id (k + 10) (k + 20)
  let c := mkChan k (some (.request ⟨k + 1⟩ req basis 0))
  let hs := #[hold c]
  let out := reprStr ((mkChanState k).onAnswer id c req basis 0 (.difference (k + 15) true (some 30) #[] #[] (k + 1)))
  if intact hs then out else "mutated"

@[noinline] private def uChanOnCommitted (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let planned : Channels.ChannelState := ⟨k + 15, some (k + 5)⟩
  let c := mkChan k (some (.commit ⟨k + 1⟩ planned .reset))
  reprStr ((mkChanState k).onCommitted id c planned .reset .applied)

@[noinline] private def rChanOnCommitted (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let planned : Channels.ChannelState := ⟨k + 15, some (k + 5)⟩
  let c := mkChan k (some (.commit ⟨k + 1⟩ planned .reset))
  let hs := #[hold c]
  let out := reprStr ((mkChanState k).onCommitted id c planned .reset .applied)
  if intact hs then out else "mutated"

@[noinline] private def uChanOnTimerFired (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let c := mkChan k none
  reprStr ((mkChanState k).onTimerFired id c ⟨k + 9⟩)

@[noinline] private def rChanOnTimerFired (k : Nat) : String :=
  let id : ChannelId := ⟨k + 1⟩
  let c := mkChan k none
  let hs := #[hold c]
  let out := reprStr ((mkChanState k).onTimerFired id c ⟨k + 9⟩)
  if intact hs then out else "mutated"

@[noinline] private def uRefsWantMerge (k : Nat) : String :=
  let w : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 5, visible := false }
  let v : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 9, visible := true }
  reprStr (Refs.Want.merge w v)

@[noinline] private def rRefsWantMerge (k : Nat) : String :=
  let w : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 5, visible := false }
  let v : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 9, visible := true }
  let hs := #[hold v]
  let out := reprStr (Refs.Want.merge w v)
  if intact hs then out else "mutated"

@[noinline] private def uRefsWantMergeGt (k : Nat) : String :=
  let w : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 20, visible := true }
  let v : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 3, visible := false }
  reprStr (Refs.Want.merge w v)

@[noinline] private def rRefsWantMergeGt (k : Nat) : String :=
  let w : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 20, visible := true }
  let v : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 3, visible := false }
  let hs := #[hold v]
  let out := reprStr (Refs.Want.merge w v)
  if intact hs then out else "mutated"

@[noinline] private def uRefsStarted (k : Nat) : String :=
  let w1 : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 5, visible := true }
  let w2 : Refs.Want := { key := { peer := k + 2, kind := .story }, gen := k + 6, visible := false }
  let st : Refs.State := { wanted := [w1, w2], running := [], waiting := [], nextToken := k + 10 }
  reprStr (st.started w1)

@[noinline] private def rRefsStarted (k : Nat) : String :=
  let w1 : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 5, visible := true }
  let w2 : Refs.Want := { key := { peer := k + 2, kind := .story }, gen := k + 6, visible := false }
  let st : Refs.State := { wanted := [w1, w2], running := [], waiting := [], nextToken := k + 10 }
  let hs := #[hold st]
  let out := reprStr (st.started w1)
  if intact hs then out else "mutated"

@[noinline] private def uReadWantMerge (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 5, push := false }
  let v : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 9, push := true }
  reprStr (ReadState.Want.merge w v)

@[noinline] private def rReadWantMerge (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 5, push := false }
  let v : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 9, push := true }
  let hs := #[hold v]
  let out := reprStr (ReadState.Want.merge w v)
  if intact hs then out else "mutated"

@[noinline] private def uReadWantMergeGt (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 20, push := true }
  let v : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 3, push := false }
  reprStr (ReadState.Want.merge w v)

@[noinline] private def rReadWantMergeGt (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 20, push := true }
  let v : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 3, push := false }
  let hs := #[hold v]
  let out := reprStr (ReadState.Want.merge w v)
  if intact hs then out else "mutated"

@[noinline] private def uReadToPush (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 5, push := false }
  let o : ReadState.Op := { token := ⟨k + 1⟩, want := w, failures := 0, stage := .request }
  let st : ReadState.State := { wanted := [], running := [{ token := ⟨k + 2⟩, want := { key := { peer := k + 9, thread := none }, mark := k + 1, push := true }, failures := 0, stage := .request }], waiting := [], nextToken := k + 10 }
  reprStr (st.toPush o : ReadState.Stepped Nat)

@[noinline] private def rReadToPush (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 5, push := false }
  let o : ReadState.Op := { token := ⟨k + 1⟩, want := w, failures := 0, stage := .request }
  let st : ReadState.State := { wanted := [], running := [{ token := ⟨k + 2⟩, want := { key := { peer := k + 9, thread := none }, mark := k + 1, push := true }, failures := 0, stage := .request }], waiting := [], nextToken := k + 10 }
  let hs := #[hold o, hold o.want, hold st]
  let out := reprStr (st.toPush o : ReadState.Stepped Nat)
  if intact hs then out else "mutated"

@[noinline] private def uChatOnUnwanted (k : Nat) : String :=
  let h : ChatList.Hole := { folder := 0, index := { timestamp := k + 10, messageId := k + 1, peer := k + 100 } }
  let st : ChatList.State := { wanted := [h], running := some (.request ⟨k + 1⟩ h 0), waiting := [], nextToken := k + 10 }
  reprStr (st.onUnwanted h : ChatList.Stepped Nat)

@[noinline] private def rChatOnUnwanted (k : Nat) : String :=
  let h : ChatList.Hole := { folder := 0, index := { timestamp := k + 10, messageId := k + 1, peer := k + 100 } }
  let st : ChatList.State := { wanted := [h], running := some (.request ⟨k + 1⟩ h 0), waiting := [], nextToken := k + 10 }
  let hs := #[hold st, hold st.running]
  let out := reprStr (st.onUnwanted h : ChatList.Stepped Nat)
  if intact hs then out else "mutated"

@[noinline] private def mkOneBase (k : Nat) : One.State Nat :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let e1 : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  let outE : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 1) }, first := k + 1, last := k + 5 }
  let outI : Outbox.Entry := { slot := { tag := .installedStickers, key := .peer (k + 2) }, first := k + 2, last := k + 6 }
  { config := base.config,
    clock := { wall := k + 100, up := k + 250, connected := k + 150 },
    sync := { base.sync with priority := { base.sync.priority with held := true } },
    glue := { base.glue with
      pending := [{ input := .account .launched, tag := some (k + 77) }],
      launched := true, launchHold := true, accountCatchingUp := true,
      resumeHold := true, refreshEnabled := true, refreshLaunched := true, started := true,
      resumeUntil := some (k + 100),
      kept := { history := [(.preload, e1)],
                refs := [{ peer := k + 1, kind := .reply }],
                outbox := [(outE, true)],
                waitingForIdle := [(outI, false)] },
      timers := [{ domain := .refresh, token := ⟨k + 1⟩, kind := .up, due := k + 200, wallAt := some (k + 50), seq := 0 }],
      lastWake := (none, none) } }

private def holdRuleTag : One.HoldRule Nat → String
  | .consumed s => "c:" ++ toString s.glue.kept.history.length ++ ":" ++ toString s.glue.kept.readStates.length ++ ":" ++ toString s.glue.kept.outbox.length ++ ":" ++ toString s.glue.kept.waitingForIdle.length
  | .pass s => "p:" ++ toString s.glue.kept.refs.length ++ ":" ++ toString s.glue.kept.outbox.length

@[noinline] private def uHoldHistWant (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 5, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  holdRuleTag ((mkOneBase k).holdPost (.history (.wanted .preload e)))

@[noinline] private def rHoldHistWant (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 5, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  let inp : Sync.Input Nat := .history (.wanted .preload e)
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uHoldHistUnwant (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  holdRuleTag ((mkOneBase k).holdPost (.history (.unwanted .preload e)))

@[noinline] private def rHoldHistUnwant (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  let inp : Sync.Input Nat := .history (.unwanted .preload e)
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uHoldReadVal (k : Nat) : String :=
  holdRuleTag ((mkOneBase k).holdPost (.readState (.validate { peer := k + 9, thread := none } (k + 1))))

@[noinline] private def rHoldReadVal (k : Nat) : String :=
  let inp : Sync.Input Nat := .readState (.validate { peer := k + 9, thread := none } (k + 1))
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uHoldRefsWant (k : Nat) : String :=
  holdRuleTag ((mkOneBase k).holdPost (.refs (.wanted { peer := k + 9, kind := .emoji } (k + 2) false)))

@[noinline] private def rHoldRefsWant (k : Nat) : String :=
  let inp : Sync.Input Nat := .refs (.wanted { peer := k + 9, kind := .emoji } (k + 2) false)
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uHoldRefsDrop (k : Nat) : String :=
  holdRuleTag ((mkOneBase k).holdPost (.refs (.dropped { peer := k + 1, kind := .reply })))

@[noinline] private def rHoldRefsDrop (k : Nat) : String :=
  let inp : Sync.Input Nat := .refs (.dropped { peer := k + 1, kind := .reply })
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uHoldOutAdd (k : Nat) : String :=
  let e : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 5) }, first := k + 5, last := k + 9 }
  holdRuleTag ((mkOneBase k).holdPost (.outbox (.added e true)))

@[noinline] private def rHoldOutAdd (k : Nat) : String :=
  let e : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 5) }, first := k + 5, last := k + 9 }
  let inp : Sync.Input Nat := .outbox (.added e true)
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uHoldOutRem (k : Nat) : String :=
  holdRuleTag ((mkOneBase k).holdPost (.outbox (.removed { tag := .drafts, key := .peer (k + 1) })))

@[noinline] private def rHoldOutRem (k : Nat) : String :=
  let inp : Sync.Input Nat := .outbox (.removed { tag := .drafts, key := .peer (k + 1) })
  let s := mkOneBase k
  let hs := #[hold s, hold inp]
  let out := holdRuleTag (s.holdPost inp)
  if intact hs then out else "mutated"

@[noinline] private def uOneGlueEffects (k : Nat) : String :=
  let e : Sync.Effect Nat := .account (.endChain ⟨k + 1⟩ #[k + 2])
  toString (One.glueEffects (mkOneBase k) e).size

@[noinline] private def rOneGlueEffects (k : Nat) : String :=
  let e : Sync.Effect Nat := .account (.endChain ⟨k + 1⟩ #[k + 2])
  let s := mkOneBase k
  let hs := #[hold s, hold e]
  let out := toString (One.glueEffects s e).size
  if intact hs then out else "mutated"

@[noinline] private def uOneFireResume (k : Nat) : String :=
  let st := (mkOneBase k).fireResume
  s!"{st.state.glue.resumeHold}/{st.effects.size}"

@[noinline] private def rOneFireResume (k : Nat) : String :=
  let s := mkOneBase k
  let hs := #[hold s, hold s.glue, hold s.glue.resumeUntil]
  let st := s.fireResume
  if intact hs then s!"{st.state.glue.resumeHold}/{st.effects.size}" else "mutated"

@[noinline] private def uOneHead (k : Nat) : String :=
  reprStr (mkOneBase k).head

@[noinline] private def rOneHead (k : Nat) : String :=
  let s := mkOneBase k
  let hs := #[hold s, hold s.glue.pending]
  let out := reprStr s.head
  if intact hs then out else "mutated"

@[noinline] private def uOneWithWake (k : Nat) : String :=
  let st := One.Stepped.withWake { state := mkOneBase k, effects := #[.more] }
  s!"{reprStr st.state.glue.lastWake}/{st.effects.size}"

@[noinline] private def rOneWithWake (k : Nat) : String :=
  let s := mkOneBase k
  let hs := #[hold s, hold s.glue]
  let st := One.Stepped.withWake { state := s, effects := #[.more] }
  if intact hs then s!"{reprStr st.state.glue.lastWake}/{st.effects.size}" else "mutated"

@[noinline] private def uOnePace (k : Nat) : String :=
  let p : One.Posted Nat := { input := .chatList (.wanted { folder := 0, index := ⟨k + 1, k + 2, k + 3⟩ }), tag := some (k + 9) }
  let st := (mkOneBase k).pace p
  s!"{st.state.glue.paced.length}/{st.effects.size}"

@[noinline] private def rOnePace (k : Nat) : String :=
  let s := mkOneBase k
  let p : One.Posted Nat := { input := .chatList (.wanted { folder := 0, index := ⟨k + 1, k + 2, k + 3⟩ }), tag := some (k + 9) }
  let hs := #[hold s, hold p]
  let st := s.pace p
  if intact hs then s!"{st.state.glue.paced.length}/{st.effects.size}" else "mutated"

@[noinline] private def uHistAroundRange (k : Nat) : String :=
  let ids := [k + 10, k + 20, k + 30]
  reprStr (History.aroundRange (k + 20) ids (some 10) (some (k + 1)) false)

@[noinline] private def rHistAroundRange (k : Nat) : String :=
  let ids := [k + 10, k + 20, k + 30]
  let off : Option Nat := some (k + 1)
  let hs := #[hold off, hold ids]
  let out := reprStr (History.aroundRange (k + 20) ids (some 10) off false)
  if intact hs then out else "mutated"

@[noinline] private def uHistAroundRangeMiss (k : Nat) : String :=
  let ids := [k + 10, k + 20, k + 30]
  reprStr (History.aroundRange (k + 20) ids (some 10) (some (k + 99)) false)

@[noinline] private def rHistAroundRangeMiss (k : Nat) : String :=
  let ids := [k + 10, k + 20, k + 30]
  let off : Option Nat := some (k + 99)
  let hs := #[hold off, hold ids]
  let out := reprStr (History.aroundRange (k + 20) ids (some 10) off false)
  if intact hs then out else "mutated"

@[noinline] private def uHistClosedBy (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .range (k + 1) (k + 50), count := 40 }
  reprStr (History.closedBy e (History.bounds e.direction e.count) [k + 10, k + 20] none none false)

@[noinline] private def rHistClosedBy (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .range (k + 1) (k + 50), count := 40 }
  let hs := #[hold e, hold e.direction]
  let out := reprStr (History.closedBy e (History.bounds e.direction e.count) [k + 10, k + 20] none none false)
  if intact hs then out else "mutated"

@[noinline] private def runPair (u r : Nat → String) (k : Nat) : String :=
  let su := u k
  let sr := r k
  if su == sr then "ok" else s!"mismatch:{su}!={sr}"

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "spannedOf" => some (runPair uSpannedOf rSpannedOf k)
    | "groupPtsSpans" => some (runPair uGroupPtsSpans rGroupPtsSpans k)
    | "groupContainers" => some (runPair uGroupContainers rGroupContainers k)
    | "chanOnStateRead" => some (runPair uChanOnStateRead rChanOnStateRead k)
    | "chanOnAnswer" => some (runPair uChanOnAnswer rChanOnAnswer k)
    | "chanOnCommitted" => some (runPair uChanOnCommitted rChanOnCommitted k)
    | "chanOnTimerFired" => some (runPair uChanOnTimerFired rChanOnTimerFired k)
    | "refsWantMerge" => some (runPair uRefsWantMerge rRefsWantMerge k)
    | "refsWantMergeGt" => some (runPair uRefsWantMergeGt rRefsWantMergeGt k)
    | "refsStarted" => some (runPair uRefsStarted rRefsStarted k)
    | "readWantMerge" => some (runPair uReadWantMerge rReadWantMerge k)
    | "readWantMergeGt" => some (runPair uReadWantMergeGt rReadWantMergeGt k)
    | "readToPush" => some (runPair uReadToPush rReadToPush k)
    | "chatOnUnwanted" => some (runPair uChatOnUnwanted rChatOnUnwanted k)
    | "holdHistWant" => some (runPair uHoldHistWant rHoldHistWant k)
    | "holdHistUnwant" => some (runPair uHoldHistUnwant rHoldHistUnwant k)
    | "holdReadVal" => some (runPair uHoldReadVal rHoldReadVal k)
    | "holdRefsWant" => some (runPair uHoldRefsWant rHoldRefsWant k)
    | "holdRefsDrop" => some (runPair uHoldRefsDrop rHoldRefsDrop k)
    | "holdOutAdd" => some (runPair uHoldOutAdd rHoldOutAdd k)
    | "holdOutRem" => some (runPair uHoldOutRem rHoldOutRem k)
    | "oneGlueEffects" => some (runPair uOneGlueEffects rOneGlueEffects k)
    | "oneFireResume" => some (runPair uOneFireResume rOneFireResume k)
    | "oneHead" => some (runPair uOneHead rOneHead k)
    | "oneWithWake" => some (runPair uOneWithWake rOneWithWake k)
    | "onePace" => some (runPair uOnePace rOnePace k)
    | "histAroundRange" => some (runPair uHistAroundRange rHistAroundRange k)
    | "histAroundRangeMiss" => some (runPair uHistAroundRangeMiss rHistAroundRangeMiss k)
    | "histClosedBy" => some (runPair uHistClosedBy rHistClosedBy k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

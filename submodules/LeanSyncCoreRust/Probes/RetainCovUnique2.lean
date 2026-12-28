import SyncCore.One.Step
import SyncCore.Sched.Step

open SyncCore

private structure Held where
  text : String
  again : Unit → String

@[noinline, nospecialize] private def later {α : Type} (f : α → String) (x : α) (_ : Unit) : String := f x

@[noinline, nospecialize] private def hold {α : Type} [Repr α] (x : α) : Held := ⟨reprStr x, later reprStr x⟩

private def holdList {α : Type} [Repr α] : List α → Array Held
  | [] => #[]
  | h :: t => #[hold (h :: t), hold h] ++ holdList t

private def intact (hs : Array Held) : Bool := hs.all fun h => h.again () == h.text

@[noinline] private def mkKey (k peer : Nat) (th : Option Nat) (kind : Counters.Kind) : Counters.Key :=
  { peer := peer + k, thread := th.map (· + k), kind := kind }

@[noinline] private def mkCounterState (k : Nat) : Counters.State :=
  let k1 := mkKey k 10 none .mention
  let k2 := mkKey k 20 (some 5) .reaction
  let k3 := mkKey k 30 none .pollVote
  { visible := [k1, k2, k3],
    arriving := [k1, k3],
    asked := [k2],
    ended := [],
    unsettled := [k2],
    wanted := [.confirm k1, .confirm k3, .readAll k1 (k + 1)],
    running := [
      { token := ⟨k + 1⟩, request := .confirm [k1, k3], failures := 1, stage := .request },
      { token := ⟨k + 2⟩, request := .readAll k2 (k + 4), failures := 0, stage := .request }
    ],
    waiting := [
      { slot := .confirm k1, timer := some ⟨k + 10⟩, failures := 2 },
      { slot := .fill k3, timer := some ⟨k + 11⟩, failures := 1 }
    ],
    reAsk := [(k1, 1)],
    reAskTimers := [(k1, ⟨k + 20⟩)],
    settleTimers := [(k1, ⟨k + 30⟩)],
    quietTimer := some ⟨k + 40⟩,
    capTimer := some ⟨k + 41⟩,
    nextToken := k + 50 }

@[noinline] private def uTakePeers (k : Nat) : String :=
  let ks := [mkKey k 10 none .mention, mkKey k 10 none .reaction, mkKey k 20 none .pollVote, mkKey k 30 none .mention]
  reprStr (Counters.takePeers 2 ks)

@[noinline] private def rTakePeers (k : Nat) : String :=
  let ks := [mkKey k 10 none .mention, mkKey k 10 none .reaction, mkKey k 20 none .pollVote, mkKey k 30 none .mention]
  let hs := holdList ks
  let out := reprStr (Counters.takePeers 2 ks)
  if intact hs then out else "mutated"

@[noinline] private def uCountersAdvance (k : Nat) : String :=
  let op : Counters.Op := { token := ⟨k + 1⟩, request := .confirm [mkKey k 10 none .mention, mkKey k 30 none .pollVote], failures := 1, stage := .request }
  reprStr ((mkCounterState k).advance op)

@[noinline] private def rCountersAdvance (k : Nat) : String :=
  let s := mkCounterState k
  let op : Counters.Op := { token := ⟨k + 1⟩, request := .confirm [mkKey k 10 none .mention, mkKey k 30 none .pollVote], failures := 1, stage := .request }
  let hs := #[hold s] ++ holdList s.running
  let out := reprStr (s.advance op)
  if intact hs then out else "mutated"

@[noinline] private def uCountersStarted (k : Nat) : String :=
  let req : Counters.Request := .confirm [mkKey k 10 none .mention]
  reprStr ((mkCounterState k).started req)

@[noinline] private def rCountersStarted (k : Nat) : String :=
  let s := mkCounterState k
  let req : Counters.Request := .confirm [mkKey k 10 none .mention]
  let hs := #[hold s] ++ holdList s.wanted
  let out := reprStr (s.started req)
  if intact hs then out else "mutated"

@[noinline] private def uCountersOnVisible (k : Nat) : String :=
  let ks := [mkKey k 10 none .mention, mkKey k 40 none .mention, mkKey k 50 none .reaction]
  reprStr ((mkCounterState k).onVisible ks : Counters.Stepped Nat)

@[noinline] private def rCountersOnVisible (k : Nat) : String :=
  let s := mkCounterState k
  let ks := [mkKey k 10 none .mention, mkKey k 40 none .mention, mkKey k 50 none .reaction]
  let hs := #[hold s] ++ holdList ks
  let out := reprStr (s.onVisible ks : Counters.Stepped Nat)
  if intact hs then out else "mutated"

@[noinline] private def uCountersOnReadAll (k : Nat) : String :=
  reprStr ((mkCounterState k).onReadAll (mkKey k 10 none .mention) (k + 9) : Counters.Stepped Nat)

@[noinline] private def rCountersOnReadAll (k : Nat) : String :=
  let s := mkCounterState k
  let hs := #[hold s] ++ holdList s.wanted ++ holdList s.running
  let out := reprStr (s.onReadAll (mkKey k 10 none .mention) (k + 9) : Counters.Stepped Nat)
  if intact hs then out else "mutated"

@[noinline] private def uCountersBackOff (k : Nat) : String :=
  let op : Counters.Op := { token := ⟨k + 1⟩, request := .confirm [mkKey k 10 none .mention, mkKey k 30 none .pollVote], failures := 1, stage := .request }
  reprStr ((mkCounterState k).backOff op 2 : Counters.Stepped Nat)

@[noinline] private def rCountersBackOff (k : Nat) : String :=
  let s := mkCounterState k
  let op : Counters.Op := { token := ⟨k + 1⟩, request := .confirm [mkKey k 10 none .mention, mkKey k 30 none .pollVote], failures := 1, stage := .request }
  let hs := #[hold s, hold op] ++ holdList s.waiting
  let out := reprStr (s.backOff op 2 : Counters.Stepped Nat)
  if intact hs then out else "mutated"

@[noinline] private def mkPolicy (order : Sched.Order) (defRule : Sched.OnDefinite) (cd : Option Nat) (ls : Option Nat) : Sched.Policy :=
  { cls := .background, group := 1, limit := 3, perKey := true, order := order, requeue := .back,
    onDefinite := defRule, cancel := .onSupersede, delay := 0, settle := none, lease := ls, reask := none,
    period := none, idleOnly := false, cooldown := cd }

@[noinline] private def mkSpec (order : Sched.Order) (defRule : Sched.OnDefinite) (cd : Option Nat) (ls : Option Nat) : Sched.Spec Nat Nat :=
  { policy := fun _ _ => mkPolicy order defRule cd ls, merge := fun a b => max a b, rank := fun k _ => k, keepWants := false }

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
    timers := [(⟨k + 30⟩, k + 1)],
    held := [.background, .refs],
    nextToken := k + 50 }

@[noinline] private def uSchedPutBack (k : Nat) : String :=
  let sp := mkSpec .newestFirst .reject none none
  let q : List (Sched.Queued Nat Nat) := [{ key := k + 1, want := k + 10 }, { key := k + 2, want := k + 20 }]
  reprStr (Sched.putBack sp q { key := k + 1, want := k + 99 } true)

@[noinline] private def rSchedPutBack (k : Nat) : String :=
  let sp := mkSpec .newestFirst .reject none none
  let q : List (Sched.Queued Nat Nat) := [{ key := k + 1, want := k + 10 }, { key := k + 2, want := k + 20 }]
  let hs := holdList q
  let out := reprStr (Sched.putBack sp q { key := k + 1, want := k + 99 } true)
  if intact hs then out else "mutated"

@[noinline] private def uSchedEnqNew (k : Nat) : String :=
  let sp := mkSpec .newestFirst .reject none none
  reprStr ((mkSchedState k).enqueue sp (k + 1) (k + 99))

@[noinline] private def rSchedEnqNew (k : Nat) : String :=
  let sp := mkSpec .newestFirst .reject none none
  let s := mkSchedState k
  let hs := #[hold s] ++ holdList s.queue
  let out := reprStr (s.enqueue sp (k + 1) (k + 99))
  if intact hs then out else "mutated"

@[noinline] private def uSchedEnqOld (k : Nat) : String :=
  let sp := mkSpec .oldestFirst .reject none none
  reprStr ((mkSchedState k).enqueue sp (k + 1) (k + 99))

@[noinline] private def rSchedEnqOld (k : Nat) : String :=
  let sp := mkSpec .oldestFirst .reject none none
  let s := mkSchedState k
  let hs := #[hold s] ++ holdList s.queue
  let out := reprStr (s.enqueue sp (k + 1) (k + 99))
  if intact hs then out else "mutated"

@[noinline] private def uSchedAdvance (k : Nat) : String :=
  let r : Sched.Running Nat Nat := { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false }
  reprStr ((mkSchedState k).advance r (.at 1))

@[noinline] private def rSchedAdvance (k : Nat) : String :=
  let s := mkSchedState k
  let r : Sched.Running Nat Nat := { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false }
  let hs := #[hold s] ++ holdList s.running
  let out := reprStr (s.advance r (.at 1))
  if intact hs then out else "mutated"

@[noinline] private def uSchedFinish (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let r : Sched.Running Nat Nat := { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false }
  reprStr ((mkSchedState k).finish sp r .done)

@[noinline] private def rSchedFinish (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let s := mkSchedState k
  let r : Sched.Running Nat Nat := { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false }
  let hs := #[hold s, hold r]
  let out := reprStr (s.finish sp r .done)
  if intact hs then out else "mutated"

@[noinline] private def uSchedDefinite (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let r : Sched.Running Nat Nat := { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false }
  reprStr ((mkSchedState k).onDefinite sp r)

@[noinline] private def rSchedDefinite (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let s := mkSchedState k
  let r : Sched.Running Nat Nat := { token := ⟨k + 1⟩, key := k + 1, want := k + 10, others := [], failures := 1, stage := .at 0, expired := false }
  let hs := #[hold s, hold r]
  let out := reprStr (s.onDefinite sp r)
  if intact hs then out else "mutated"

@[noinline] private def uSchedTimer (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  reprStr ((mkSchedState k).onTimerFired sp ⟨k + 20⟩)

@[noinline] private def rSchedTimer (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let s := mkSchedState k
  let hs := #[hold s] ++ holdList s.waiting
  let out := reprStr (s.onTimerFired sp ⟨k + 20⟩)
  if intact hs then out else "mutated"

@[noinline] private def uSchedLease (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  reprStr ((mkSchedState k).onTimerFired sp ⟨k + 1⟩)

@[noinline] private def rSchedLease (k : Nat) : String :=
  let sp := mkSpec .newestFirst (.pause (k + 100)) (some (k + 50)) (some (k + 200))
  let s := mkSchedState k
  let hs := #[hold s] ++ holdList s.running
  let out := reprStr (s.onTimerFired sp ⟨k + 1⟩)
  if intact hs then out else "mutated"

@[noinline] private def uChatWAT (k : Nat) : String :=
  let h1 : ChatList.Hole := { folder := 0, index := ⟨k + 10, k + 1, k + 100⟩ }
  let h2 : ChatList.Hole := { folder := 0, index := ⟨k + 20, k + 2, k + 200⟩ }
  let st : ChatList.State := { wanted := [h1], running := none, waiting := [{ hole := h1, timer := some ⟨k + 10⟩, failures := 1 }, { hole := h2, timer := some ⟨k + 10⟩, failures := 2 }], nextToken := k + 20 }
  reprStr (st.waitingAfterTimer ⟨k + 10⟩)

@[noinline] private def rChatWAT (k : Nat) : String :=
  let h1 : ChatList.Hole := { folder := 0, index := ⟨k + 10, k + 1, k + 100⟩ }
  let h2 : ChatList.Hole := { folder := 0, index := ⟨k + 20, k + 2, k + 200⟩ }
  let st : ChatList.State := { wanted := [h1], running := none, waiting := [{ hole := h1, timer := some ⟨k + 10⟩, failures := 1 }, { hole := h2, timer := some ⟨k + 10⟩, failures := 2 }], nextToken := k + 20 }
  let hs := #[hold st] ++ holdList st.waiting
  let out := reprStr (st.waitingAfterTimer ⟨k + 10⟩)
  if intact hs then out else "mutated"

@[noinline] private def uTopicAdv (k : Nat) : String :=
  let h1 : TopicList.Hole := { peer := k + 1, index := none }
  let f : TopicList.Fill Nat := { token := ⟨k + 1⟩, hole := h1, failures := 1, stage := .request }
  let st : TopicList.State Nat := { wanted := [h1], running := [f], waiting := [], nextToken := k + 10 }
  reprStr (st.advance f .committing)

@[noinline] private def rTopicAdv (k : Nat) : String :=
  let h1 : TopicList.Hole := { peer := k + 1, index := none }
  let f : TopicList.Fill Nat := { token := ⟨k + 1⟩, hole := h1, failures := 1, stage := .request }
  let st : TopicList.State Nat := { wanted := [h1], running := [f], waiting := [], nextToken := k + 10 }
  let hs := #[hold st] ++ holdList st.running
  let out := reprStr (st.advance f .committing)
  if intact hs then out else "mutated"

@[noinline] private def uTopicWAT (k : Nat) : String :=
  let h1 : TopicList.Hole := { peer := k + 1, index := none }
  let h2 : TopicList.Hole := { peer := k + 2, index := none }
  let st : TopicList.State Nat := { wanted := [h1], running := [], waiting := [{ hole := h1, timer := some ⟨k + 10⟩, failures := 1 }, { hole := h2, timer := some ⟨k + 10⟩, failures := 2 }], nextToken := k + 20 }
  reprStr (st.waitingAfterTimer ⟨k + 10⟩)

@[noinline] private def rTopicWAT (k : Nat) : String :=
  let h1 : TopicList.Hole := { peer := k + 1, index := none }
  let h2 : TopicList.Hole := { peer := k + 2, index := none }
  let st : TopicList.State Nat := { wanted := [h1], running := [], waiting := [{ hole := h1, timer := some ⟨k + 10⟩, failures := 1 }, { hole := h2, timer := some ⟨k + 10⟩, failures := 2 }], nextToken := k + 20 }
  let hs := #[hold st] ++ holdList st.waiting
  let out := reprStr (st.waitingAfterTimer ⟨k + 10⟩)
  if intact hs then out else "mutated"

@[noinline] private def uOutboxAdv (k : Nat) : String :=
  let e : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 1) }, first := k + 1, last := k + 5 }
  let op : Outbox.Op := { token := ⟨k + 1⟩, entry := e, failures := 1, stage := .request, request := ⟨k + 1⟩ }
  let st : Outbox.State := { wanted := [e], running := [op], waiting := [], nextToken := k + 10 }
  reprStr (st.advance op)

@[noinline] private def rOutboxAdv (k : Nat) : String :=
  let e : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 1) }, first := k + 1, last := k + 5 }
  let op : Outbox.Op := { token := ⟨k + 1⟩, entry := e, failures := 1, stage := .request, request := ⟨k + 1⟩ }
  let st : Outbox.State := { wanted := [e], running := [op], waiting := [], nextToken := k + 10 }
  let hs := #[hold st] ++ holdList st.running
  let out := reprStr (st.advance op)
  if intact hs then out else "mutated"

@[noinline] private def uOutboxStd (k : Nat) : String :=
  let e1 : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 1) }, first := k + 1, last := k + 5 }
  let e2 : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 2) }, first := k + 2, last := k + 6 }
  let st : Outbox.State := { wanted := [e1, e2], running := [], waiting := [], nextToken := k + 10 }
  reprStr (st.started e1)

@[noinline] private def rOutboxStd (k : Nat) : String :=
  let e1 : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 1) }, first := k + 1, last := k + 5 }
  let e2 : Outbox.Entry := { slot := { tag := .drafts, key := .peer (k + 2) }, first := k + 2, last := k + 6 }
  let st : Outbox.State := { wanted := [e1, e2], running := [], waiting := [], nextToken := k + 10 }
  let hs := #[hold st] ++ holdList st.wanted
  let out := reprStr (st.started e1)
  if intact hs then out else "mutated"

@[noinline] private def uHistReplace (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  let f : History.Fill Nat := { token := ⟨k + 1⟩, source := .view, entry := e, stage := .request 0 }
  let st : History.State Nat := { wanted := [(.view, e)], running := [f], waiting := [], paused := [], nextToken := k + 10 }
  reprStr (st.replace f .committing)

@[noinline] private def rHistReplace (k : Nat) : String :=
  let e : History.Entry := { key := { peer := k + 1, thread := none, space := 0 }, direction := .around (k + 20), count := 40 }
  let f : History.Fill Nat := { token := ⟨k + 1⟩, source := .view, entry := e, stage := .request 0 }
  let st : History.State Nat := { wanted := [(.view, e)], running := [f], waiting := [], paused := [], nextToken := k + 10 }
  let hs := #[hold st] ++ holdList st.running
  let out := reprStr (st.replace f .committing)
  if intact hs then out else "mutated"

@[noinline] private def uRefsAdv (k : Nat) : String :=
  let w : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 5, visible := true }
  let op : Refs.Op := { token := ⟨k + 1⟩, want := w, failures := 1, stage := .request }
  let st : Refs.State := { wanted := [], running := [op], waiting := [], nextToken := k + 10 }
  reprStr (st.advance op)

@[noinline] private def rRefsAdv (k : Nat) : String :=
  let w : Refs.Want := { key := { peer := k + 1, kind := .reply }, gen := k + 5, visible := true }
  let op : Refs.Op := { token := ⟨k + 1⟩, want := w, failures := 1, stage := .request }
  let st : Refs.State := { wanted := [], running := [op], waiting := [], nextToken := k + 10 }
  let hs := #[hold st] ++ holdList st.running
  let out := reprStr (st.advance op)
  if intact hs then out else "mutated"

@[noinline] private def uReadAdv (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 5, push := true }
  let op : ReadState.Op := { token := ⟨k + 1⟩, want := w, failures := 1, stage := .request }
  let st : ReadState.State := { wanted := [], running := [op], waiting := [], nextToken := k + 10 }
  reprStr (st.advance op)

@[noinline] private def rReadAdv (k : Nat) : String :=
  let w : ReadState.Want := { key := { peer := k + 1, thread := none }, mark := k + 5, push := true }
  let op : ReadState.Op := { token := ⟨k + 1⟩, want := w, failures := 1, stage := .request }
  let st : ReadState.State := { wanted := [], running := [op], waiting := [], nextToken := k + 10 }
  let hs := #[hold st] ++ holdList st.running
  let out := reprStr (st.advance op)
  if intact hs then out else "mutated"

@[noinline] private def uOnePaceBeforeStart (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let p : One.Posted Nat := { input := .chatList (.wanted { folder := 0, index := ⟨k + 1, k + 2, k + 3⟩ }), tag := some (k + 9) }
  let st := base.pace p
  s!"{st.state.glue.beforeStart.length}/{st.effects.size}"

@[noinline] private def rOnePaceBeforeStart (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let p : One.Posted Nat := { input := .chatList (.wanted { folder := 0, index := ⟨k + 1, k + 2, k + 3⟩ }), tag := some (k + 9) }
  let hs := #[hold base, hold p]
  let st := base.pace p
  if intact hs then s!"{st.state.glue.beforeStart.length}/{st.effects.size}" else "mutated"

@[noinline] private def uOnePaceDropped (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let p : One.Posted Nat := { input := .channels (.pushed (.tooLong ⟨k + 1⟩ none true none) (k + 2)), tag := some (k + 9) }
  let st := base.pace p
  s!"{st.state.glue.paced.length}/{st.effects.size}"

@[noinline] private def rOnePaceDropped (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let p : One.Posted Nat := { input := .channels (.pushed (.tooLong ⟨k + 1⟩ none true none) (k + 2)), tag := some (k + 9) }
  let hs := #[hold base, hold p]
  let st := base.pace p
  if intact hs then s!"{st.state.glue.paced.length}/{st.effects.size}" else "mutated"

@[noinline] private def uOneRearm (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let t1 : One.Timer := { domain := .refresh, token := ⟨k + 1⟩, kind := .up, due := k + 200, wallAt := some (k + 50), seq := 0 }
  let t2 : One.Timer := { domain := .refresh, token := ⟨k + 2⟩, kind := .up, due := k + 500, wallAt := some (k + 300), seq := 1 }
  let s : One.State Nat := { base with clock := { wall := k + 100, up := k + 150, connected := k + 100 }, glue := { base.glue with started := true, timers := [t1, t2] } }
  let st := s.rearmByWall
  s!"{st.state.glue.timers.length}/{st.effects.size}"

@[noinline] private def rOneRearm (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let t1 : One.Timer := { domain := .refresh, token := ⟨k + 1⟩, kind := .up, due := k + 200, wallAt := some (k + 50), seq := 0 }
  let t2 : One.Timer := { domain := .refresh, token := ⟨k + 2⟩, kind := .up, due := k + 500, wallAt := some (k + 300), seq := 1 }
  let s : One.State Nat := { base with clock := { wall := k + 100, up := k + 150, connected := k + 100 }, glue := { base.glue with started := true, timers := [t1, t2] } }
  let hs := #[hold s] ++ holdList s.glue.timers
  let st := s.rearmByWall
  if intact hs then s!"{st.state.glue.timers.length}/{st.effects.size}" else "mutated"

@[noinline] private def uOneFlush (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let sl1 : Outbox.Slot := { tag := .drafts, key := .peer (k + 1) }
  let sl2 : Outbox.Slot := { tag := .drafts, key := .peer (k + 2) }
  let t1 : One.Timer := { domain := .outbox, token := ⟨k + 3⟩, kind := .up, due := k + 400, wallAt := none, seq := 0 }
  let s : One.State Nat := { base with glue := { base.glue with started := true, timers := [t1], delayOf := [(sl1, ⟨k + 3⟩), (sl2, ⟨k + 99⟩)] } }
  let st := s.flush [sl1, sl2]
  s!"{st.state.glue.delayOf.length}/{st.effects.size}"

@[noinline] private def rOneFlush (k : Nat) : String :=
  let base : One.State Nat := One.initial { kind := .mainApp, gapWaitMillis := k + 50, channelLimit := k + 20, capMillis := k + 1000, refreshScalePerMille := 1000 }
  let sl1 : Outbox.Slot := { tag := .drafts, key := .peer (k + 1) }
  let sl2 : Outbox.Slot := { tag := .drafts, key := .peer (k + 2) }
  let t1 : One.Timer := { domain := .outbox, token := ⟨k + 3⟩, kind := .up, due := k + 400, wallAt := none, seq := 0 }
  let s : One.State Nat := { base with glue := { base.glue with started := true, timers := [t1], delayOf := [(sl1, ⟨k + 3⟩), (sl2, ⟨k + 99⟩)] } }
  let hs := #[hold s] ++ holdList s.glue.delayOf
  let st := s.flush [sl1, sl2]
  if intact hs then s!"{st.state.glue.delayOf.length}/{st.effects.size}" else "mutated"

@[noinline] private def runPair (u r : Nat → String) (k : Nat) : String :=
  let su := u k
  let sr := r k
  if su == sr then "ok" else s!"mismatch:{su}!={sr}"

private def dispatch (arg : String) : Option String := do
  match arg.splitOn ":" with
  | [name, ks] =>
    let k ← ks.toNat?
    match name with
    | "takePeers" => some (runPair uTakePeers rTakePeers k)
    | "countersAdvance" => some (runPair uCountersAdvance rCountersAdvance k)
    | "countersStarted" => some (runPair uCountersStarted rCountersStarted k)
    | "countersOnVisible" => some (runPair uCountersOnVisible rCountersOnVisible k)
    | "countersOnReadAll" => some (runPair uCountersOnReadAll rCountersOnReadAll k)
    | "countersBackOff" => some (runPair uCountersBackOff rCountersBackOff k)
    | "schedPutBack" => some (runPair uSchedPutBack rSchedPutBack k)
    | "schedEnqNew" => some (runPair uSchedEnqNew rSchedEnqNew k)
    | "schedEnqOld" => some (runPair uSchedEnqOld rSchedEnqOld k)
    | "schedAdvance" => some (runPair uSchedAdvance rSchedAdvance k)
    | "schedFinish" => some (runPair uSchedFinish rSchedFinish k)
    | "schedDefinite" => some (runPair uSchedDefinite rSchedDefinite k)
    | "schedTimer" => some (runPair uSchedTimer rSchedTimer k)
    | "schedLease" => some (runPair uSchedLease rSchedLease k)
    | "chatWAT" => some (runPair uChatWAT rChatWAT k)
    | "topicAdv" => some (runPair uTopicAdv rTopicAdv k)
    | "topicWAT" => some (runPair uTopicWAT rTopicWAT k)
    | "outboxAdv" => some (runPair uOutboxAdv rOutboxAdv k)
    | "outboxStd" => some (runPair uOutboxStd rOutboxStd k)
    | "histReplace" => some (runPair uHistReplace rHistReplace k)
    | "refsAdv" => some (runPair uRefsAdv rRefsAdv k)
    | "readAdv" => some (runPair uReadAdv rReadAdv k)
    | "onePaceBeforeStart" => some (runPair uOnePaceBeforeStart rOnePaceBeforeStart k)
    | "onePaceDropped" => some (runPair uOnePaceDropped rOnePaceDropped k)
    | "oneRearm" => some (runPair uOneRearm rOneRearm k)
    | "oneFlush" => some (runPair uOneFlush rOneFlush k)
    | _ => none
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some out := dispatch arg | throw (IO.userError arg)
    IO.println out

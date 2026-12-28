import SyncCore.ChatList.Step
import SyncCore.ReadState.Step
import SyncCore.Refs.Step
import SyncCore.Refresh.Step
import SyncCore.History.Step
import SyncCore.Sched.Step

open SyncCore

attribute [local instance_reducible]
  ChatList.instReprState.repr
  ChatList.State.start
  ChatList.State.onUnwanted
  ReadState.instReprState.repr
  ReadState.Want.merge
  ReadState.State.toPush
  Refs.instReprState.repr
  Refs.Want.merge
  Refs.State.started
  Refresh.instReprStepped.repr
  History.State.preloading
  History.State.startOne
  History.State.onWanted
  History.State.onUnwanted
  Sched.State.inFlight
  Sched.putBack
  Sched.State.enqueue
  Sched.State.finish
  Sched.State.onDefinite
  Sched.State.onTimerFired
  Sched.State.onHold

namespace ClassFStepMachines

@[noinline, nospecialize]
private def clean (value : Std.Format) : String :=
  String.intercalate " " (((value.pretty 1000000).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def useRepr {α : Type} (f : α → Nat → Std.Format) (x : α) : String :=
  clean (f x 0)

@[noinline, nospecialize]
private def holdAfter {α β : Type} (x : α) (f : α → β) (check : α → String) (showOut : β → String) : String :=
  let out := f x
  showOut out ++ "|" ++ check x

@[noinline, nospecialize]
private def mkChatListHole (n : Nat) : ChatList.Hole :=
  ⟨n % 2, ⟨n + 100, n + 20, n + 3⟩⟩

@[noinline, nospecialize]
private def mkChatListWaiting (n : Nat) : List ChatList.Waiting :=
  [⟨mkChatListHole n, some ⟨n⟩, 1⟩,
   ⟨mkChatListHole (n + 1), none, 2⟩,
   ⟨mkChatListHole (n + 2), some ⟨n + 1⟩, 3⟩]

@[noinline, nospecialize]
private def mkReadStateWaiting (n : Nat) : List ReadState.Waiting :=
  [⟨⟨n + 1, none⟩, some ⟨n⟩, 1⟩,
   ⟨⟨n + 2, some (n + 5)⟩, none, 2⟩,
   ⟨⟨n + 3, none⟩, some ⟨n + 1⟩, 3⟩]

@[noinline, nospecialize]
private def mkRefsWaiting (n : Nat) : List Refs.Waiting :=
  [⟨⟨n + 1, .reply⟩, some ⟨n⟩, 1⟩,
   ⟨⟨n + 2, .message⟩, none, 2⟩,
   ⟨⟨n + 3, .story⟩, some ⟨n + 1⟩, 3⟩]

@[noinline, nospecialize]
private def mkHistoryEntry (n : Nat) : History.Entry :=
  ⟨⟨n + 1, none, 0⟩, .range (n + 10) (n + 20), 30, {}⟩

@[noinline, nospecialize]
private def schedPolicy (order : Sched.Order) (k : Nat) (w : Nat) : Sched.Policy :=
  { cls := .visible, group := 0, limit := 2, perKey := true, order, requeue := .back,
    onDefinite := .pause (k + w + 500), cancel := .onUnwant 0, delay := 0,
    settle := none, lease := none, reask := none, period := none, idleOnly := false,
    cooldown := some (k + w + 1000) }

@[noinline, nospecialize]
private def schedSpec (order : Sched.Order) : Sched.Spec Nat Nat :=
  { policy := schedPolicy order, merge := fun a b => max a b, rank := fun _ w => w }

@[noinline, nospecialize]
private def callChatStart (s : ChatList.State) : ChatList.Stepped Nat :=
  ChatList.State.start s

@[noinline, nospecialize]
private def callChatUnwanted (s : ChatList.State) (h : ChatList.Hole) : ChatList.Stepped Nat :=
  ChatList.State.onUnwanted s h

@[noinline, nospecialize]
private def callReadMerge (w v : ReadState.Want) : ReadState.Want :=
  ReadState.Want.merge w v

@[noinline, nospecialize]
private def callReadToPush (s : ReadState.State) (o : ReadState.Op) : ReadState.Stepped Nat :=
  ReadState.State.toPush s o

@[noinline, nospecialize]
private def callRefsMerge (w v : Refs.Want) : Refs.Want :=
  Refs.Want.merge w v

@[noinline, nospecialize]
private def callRefsStarted (s : Refs.State) (w : Refs.Want) : Refs.State :=
  Refs.State.started s w

@[noinline, nospecialize]
private def callHistoryPreloading (s : History.State Nat) : Nat :=
  History.State.preloading s

@[noinline, nospecialize]
private def callHistoryStartOne (s : History.State Nat) : Option (History.Stepped Nat) :=
  History.State.startOne s

@[noinline, nospecialize]
private def callHistoryOnWanted (s : History.State Nat) (src : History.Source) (e : History.Entry) : History.Stepped Nat :=
  History.State.onWanted s src e

@[noinline, nospecialize]
private def callHistoryOnUnwanted (s : History.State Nat) (src : History.Source) (e : History.Entry) : History.Stepped Nat :=
  History.State.onUnwanted s src e

@[noinline, nospecialize]
private def callSchedInFlight {K W : Type} [DecidableEq K] (spec : Sched.Spec K W) (s : Sched.State K W) (g : Nat) : Nat :=
  Sched.State.inFlight spec s g

@[noinline, nospecialize]
private def callSchedPutBack {K W : Type} [DecidableEq K] (spec : Sched.Spec K W) (q : List (Sched.Queued K W))
    (item : Sched.Queued K W) (last : Bool) : List (Sched.Queued K W) :=
  Sched.putBack spec q item last

@[noinline, nospecialize]
private def callSchedEnqueue {K W : Type} [DecidableEq K] (spec : Sched.Spec K W) (s : Sched.State K W)
    (k : K) (w : W) : Sched.Stepped K W :=
  Sched.State.enqueue spec s k w

@[noinline, nospecialize]
private def callSchedFinish {K W : Type} [DecidableEq K] (spec : Sched.Spec K W) (s : Sched.State K W)
    (r : Sched.Running K W) (o : Sched.Outcome W) : Sched.Stepped K W :=
  Sched.State.finish spec s r o

@[noinline, nospecialize]
private def callSchedOnDefinite {K W : Type} [DecidableEq K] (spec : Sched.Spec K W) (s : Sched.State K W)
    (r : Sched.Running K W) : Sched.Stepped K W :=
  Sched.State.onDefinite spec s r

@[noinline, nospecialize]
private def callSchedOnTimerFired {K W : Type} [DecidableEq K] (spec : Sched.Spec K W) (s : Sched.State K W)
    (t : Token) : Sched.Stepped K W :=
  Sched.State.onTimerFired spec s t

@[noinline, nospecialize]
private def callSchedOnHold {K W : Type} [DecidableEq K] (s : Sched.State K W) (c : Sched.Class) (on : Bool) :
    Sched.Stepped K W :=
  Sched.State.onHold s c on

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["chatlist", "repr-excl", ns] =>
    let n ← ns.toNat?
    let s : ChatList.State := { wanted := [], running := none, waiting := mkChatListWaiting n, nextToken := n + 9 }
    return useRepr ChatList.instReprState.repr s
  | ["chatlist", "repr-shared", ns] =>
    let n ← ns.toNat?
    let s : ChatList.State := { wanted := [], running := none, waiting := mkChatListWaiting n, nextToken := n + 9 }
    return holdAfter s (useRepr ChatList.instReprState.repr) (fun x => s!"w={x.waiting.length}") id
  | ["chatlist", "start-shared", ns] =>
    let n ← ns.toNat?
    let h := mkChatListHole n
    let s : ChatList.State := { wanted := [h], running := none, waiting := [], nextToken := n + 4 }
    return holdAfter s callChatStart
      (fun orig => s!"orig={orig.nextToken},{orig.running.isNone}")
      (fun out => s!"next={out.state.nextToken},eff={out.effects.size},run={out.state.running.isSome}")
  | ["chatlist", "unwanted-excl", ns] =>
    let n ← ns.toNat?
    let h := mkChatListHole n
    let h2 := mkChatListHole (n + 1)
    let s : ChatList.State :=
      { wanted := [h, h2], running := some (.request ⟨n + 3⟩ h 0), waiting := [], nextToken := n + 4 }
    let out := callChatUnwanted s h
    return s!"next={out.state.nextToken},eff={out.effects.size},wanted={out.state.wanted.length},run={out.state.running.isSome}"
  | ["readstate", "merge-excl", ns, p1s, p2s] =>
    let n ← ns.toNat?
    let p1 := p1s == "1"
    let p2 := p2s == "1"
    let w : ReadState.Want := ⟨⟨n + 1, none⟩, n + 10, p1⟩
    let v : ReadState.Want := ⟨⟨n + 1, none⟩, n + 20, p2⟩
    let r1 := callReadMerge w v
    let w2 : ReadState.Want := ⟨⟨n + 1, none⟩, n + 30, p1⟩
    let v2 : ReadState.Want := ⟨⟨n + 1, none⟩, n + 5, p2⟩
    let r2 := callReadMerge w2 v2
    return s!"{r1.key.peer}.{r1.mark}.{r1.push}|{r2.key.peer}.{r2.mark}.{r2.push}"
  | ["readstate", "repr-excl", ns] =>
    let n ← ns.toNat?
    let s : ReadState.State := { wanted := [], running := [], waiting := mkReadStateWaiting n, nextToken := n + 9 }
    return useRepr ReadState.instReprState.repr s
  | ["readstate", "repr-shared", ns] =>
    let n ← ns.toNat?
    let s : ReadState.State := { wanted := [], running := [], waiting := mkReadStateWaiting n, nextToken := n + 9 }
    return holdAfter s (useRepr ReadState.instReprState.repr) (fun x => s!"w={x.waiting.length}") id
  | ["readstate", "topush-excl", ns] =>
    let n ← ns.toNat?
    let k : ReadState.Key := ⟨n + 2, some (n + 3)⟩
    let o : ReadState.Op := ⟨⟨n⟩, ⟨k, n + 15, false⟩, 0, .request⟩
    let s : ReadState.State := { wanted := [], running := [], waiting := [], nextToken := n + 1 }
    let out := callReadToPush s o
    let pushFlag := match out.state.running.head? with
      | some op => toString op.want.push
      | none => "-"
    return s!"next={out.state.nextToken},eff={out.effects.size},push={pushFlag}"
  | ["refs", "merge-excl", ns, v1s, v2s] =>
    let n ← ns.toNat?
    let v1 := v1s == "1"
    let v2 := v2s == "1"
    let w : Refs.Want := ⟨⟨n + 1, .reply⟩, n + 10, v1⟩
    let v : Refs.Want := ⟨⟨n + 1, .reply⟩, n + 20, v2⟩
    let r1 := callRefsMerge w v
    let w2 : Refs.Want := ⟨⟨n + 1, .reply⟩, n + 30, v1⟩
    let v2w : Refs.Want := ⟨⟨n + 1, .reply⟩, n + 5, v2⟩
    let r2 := callRefsMerge w2 v2w
    return s!"{r1.key.peer}.{r1.gen}.{r1.visible}|{r2.key.peer}.{r2.gen}.{r2.visible}"
  | ["refs", "repr-excl", ns] =>
    let n ← ns.toNat?
    let s : Refs.State := { wanted := [], running := [], waiting := mkRefsWaiting n, nextToken := n + 9 }
    return useRepr Refs.instReprState.repr s
  | ["refs", "repr-shared", ns] =>
    let n ← ns.toNat?
    let s : Refs.State := { wanted := [], running := [], waiting := mkRefsWaiting n, nextToken := n + 9 }
    return holdAfter s (useRepr Refs.instReprState.repr) (fun x => s!"w={x.waiting.length}") id
  | ["refs", "started-excl", ns] =>
    let n ← ns.toNat?
    let w : Refs.Want := ⟨⟨n + 1, .story⟩, n + 7, true⟩
    let s : Refs.State := { wanted := [w], running := [], waiting := [], nextToken := n + 3 }
    let out := callRefsStarted s w
    return s!"next={out.nextToken},wanted={out.wanted.length},run={out.running.length}"
  | ["refresh", "repr", ns] =>
    let n ← ns.toNat?
    let st : Refresh.Stepped :=
      { state := { entries := [], held := false, launched := true, nextToken := n + 3 },
        effects := #[.startTimer ⟨n⟩ 100, .startTimer ⟨n + 1⟩ 200, .startTimer ⟨n + 2⟩ 300] }
    let a := useRepr Refresh.instReprStepped.repr st
    let st2 : Refresh.Stepped :=
      { state := { entries := [], held := false, launched := true, nextToken := n + 3 },
        effects := #[.startTimer ⟨n⟩ 100, .startTimer ⟨n + 1⟩ 200, .startTimer ⟨n + 2⟩ 300] }
    let b := holdAfter st2 (useRepr Refresh.instReprStepped.repr) (fun x => s!"eff={x.effects.size}") id
    return s!"{a}||{b}"
  | ["history", "preloading-excl", ns] =>
    let n ← ns.toNat?
    let e1 := mkHistoryEntry n
    let e2 := mkHistoryEntry (n + 1)
    let s : History.State Nat :=
      { wanted := [], running := [⟨⟨n⟩, .preload, e1, .request 0⟩, ⟨⟨n + 1⟩, .view, e2, .request 0⟩],
        waiting := [], paused := [], nextToken := n + 2 }
    return toString (callHistoryPreloading s)
  | ["history", "startone-excl", ns] =>
    let n ← ns.toNat?
    let e := mkHistoryEntry n
    let s : History.State Nat :=
      { wanted := [(.view, e)], running := [], waiting := [], paused := [], nextToken := n + 5 }
    match callHistoryStartOne s with
    | some out => return s!"next={out.state.nextToken},run={out.state.running.length},eff={out.effects.size}"
    | none => return "none"
  | ["history", "onwanted-excl", ns] =>
    let n ← ns.toNat?
    let e1 := mkHistoryEntry n
    let e2 := mkHistoryEntry (n + 5)
    let s : History.State Nat :=
      { wanted := [], running := [], waiting := [], paused := [(e2, ⟨n + 1⟩), (e1, ⟨n + 2⟩)], nextToken := n + 3 }
    let out := callHistoryOnWanted s .opener e1
    return s!"next={out.state.nextToken},paused={out.state.paused.length},run={out.state.running.length},eff={out.effects.size}"
  | ["history", "onunwanted-excl", ns] =>
    let n ← ns.toNat?
    let e1 := mkHistoryEntry n
    let e2 := mkHistoryEntry (n + 5)
    let s : History.State Nat :=
      { wanted := [(.view, e1)], running := [], waiting := [⟨e2, some ⟨n + 1⟩, 2⟩, ⟨e1, some ⟨n + 2⟩, 1⟩],
        paused := [], nextToken := n + 3 }
    let out := callHistoryOnUnwanted s .view e1
    return s!"wanted={out.state.wanted.length},waiting={out.state.waiting.length},eff={out.effects.size}"
  | ["sched", "inflight-excl", ns] =>
    let n ← ns.toNat?
    let spec := schedSpec .oldestFirst
    let r1 : Sched.Running Nat Nat := ⟨⟨n⟩, n + 1, n + 10, [], 0, .at 0, false⟩
    let r2 : Sched.Running Nat Nat := ⟨⟨n + 1⟩, n + 2, n + 20, [], 0, .at 0, true⟩
    let s : Sched.State Nat Nat := ⟨[], [r1, r2], [], [], [], n + 2⟩
    return toString (callSchedInFlight spec s 0)
  | ["sched", "putback-excl", ns] =>
    let n ← ns.toNat?
    let spec := schedSpec .oldestFirst
    let queue : List (Sched.Queued Nat Nat) := [⟨n + 1, n + 5⟩]
    let item : Sched.Queued Nat Nat := ⟨n + 1, n + 12⟩
    let out := callSchedPutBack spec queue item true
    return String.intercalate "," (out.map fun q => s!"{q.key}:{q.want}")
  | ["sched", "enqueue-excl", mode, ns] =>
    let n ← ns.toNat?
    let order := if mode == "newest" then Sched.Order.newestFirst else Sched.Order.oldestFirst
    let spec := schedSpec order
    let s : Sched.State Nat Nat := ⟨[⟨n + 1, n + 5⟩], [], [], [], [], n + 2⟩
    let out := callSchedEnqueue spec s (n + 1) (n + 14)
    return String.intercalate "," (out.state.queue.map fun q => s!"{q.key}:{q.want}")
  | ["sched", "finish-excl", ns] =>
    let n ← ns.toNat?
    let spec := schedSpec .oldestFirst
    let r : Sched.Running Nat Nat := ⟨⟨n⟩, n + 1, n + 10, [], 0, .at 0, false⟩
    let s : Sched.State Nat Nat := ⟨[], [r], [], [], [], n + 3⟩
    let out := callSchedFinish spec s r .done
    let ms := match out.effects[1]? with
      | some (.startTimer t m) => s!"{t.n}:{m}"
      | _ => "-"
    return s!"next={out.state.nextToken},wait={out.state.waiting.length},timer={ms}"
  | ["sched", "ondefinite-excl", ns] =>
    let n ← ns.toNat?
    let spec := schedSpec .oldestFirst
    let r : Sched.Running Nat Nat := ⟨⟨n⟩, n + 1, n + 10, [], 0, .at 0, false⟩
    let s : Sched.State Nat Nat := ⟨[], [r], [], [], [], n + 4⟩
    let out := callSchedOnDefinite spec s r
    let ms := match out.effects[1]? with
      | some (.startTimer t m) => s!"{t.n}:{m}"
      | _ => "-"
    return s!"next={out.state.nextToken},wait={out.state.waiting.length},timer={ms}"
  | ["sched", "timer-waiting-excl", ns] =>
    let n ← ns.toNat?
    let spec := schedSpec .oldestFirst
    let s : Sched.State Nat Nat := ⟨[], [], [⟨n + 1, some ⟨n⟩, 2, false⟩], [], [], n + 2⟩
    let out := callSchedOnTimerFired spec s ⟨n⟩
    let tState := match out.state.waiting.head? with
      | some w => s!"{w.key}:{w.timer.isNone}:{w.failures}"
      | none => "-"
    return s!"wait={out.state.waiting.length},{tState}"
  | ["sched", "timer-domain-excl", ns] =>
    let n ← ns.toNat?
    let spec := schedSpec .oldestFirst
    let s : Sched.State Nat Nat := ⟨[], [], [], [(⟨n⟩, n + 7)], [], n + 2⟩
    let out := callSchedOnTimerFired spec s ⟨n⟩
    let fired := match out.effects[0]? with
      | some (.fired t k) => s!"{t.n}:{k}"
      | _ => "-"
    return s!"timers={out.state.timers.length},fired={fired}"
  | ["sched", "onhold-shared", ns] =>
    let n ← ns.toNat?
    let held : List Sched.Class := if n % 2 == 0 then [.visible, .background] else [.background, .visible]
    let s : Sched.State Nat Nat := ⟨[], [], [], [], held, n + 1⟩
    return holdAfter s (fun st => callSchedOnHold st .visible false)
      (fun orig => s!"orig={orig.held.length}")
      (fun out => s!"now={out.state.held.length}")
  | _ => none

end ClassFStepMachines

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := ClassFStepMachines.observe arg | throw (IO.userError arg)
    IO.println result

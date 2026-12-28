import SyncCore.ChatList.Step
import SyncCore.History.Step
import SyncCore.ReadState.Step
import SyncCore.Refs.Step
import SyncCore.Sched.Step
import SyncCore.TopicList.Step

open SyncCore

set_option compiler.small 0

attribute [local instance_reducible]
  SyncCore.ChatList.State.onAnswer
  SyncCore.ChatList.State.onCommitted
  SyncCore.ChatList.State.onUnwanted
  SyncCore.History.State.fill?
  SyncCore.ReadState.State.commit
  SyncCore.ReadState.State.onAnswer
  SyncCore.ReadState.State.startAll
  SyncCore.Refs.State.commit
  SyncCore.Refs.State.onAnswer
  SyncCore.Refs.State.onCommitted
  SyncCore.Refs.State.onDropped
  SyncCore.Refs.State.startAll
  SyncCore.Refs.State.stepHeld
  SyncCore.Refs.refsInputHeld
  SyncCore.Sched.Running.members
  SyncCore.Sched.State.advance
  SyncCore.Sched.State.again
  SyncCore.Sched.State.backingOff
  SyncCore.Sched.State.busy
  SyncCore.Sched.State.covered
  SyncCore.Sched.State.drop
  SyncCore.Sched.State.foreground
  SyncCore.Sched.State.inFlight
  SyncCore.Sched.State.isHeld
  SyncCore.Sched.State.onAnswered
  SyncCore.Sched.State.onHold
  SyncCore.Sched.State.queued
  SyncCore.Sched.State.ready
  SyncCore.Sched.State.startAll
  SyncCore.Sched.pick
  SyncCore.Sched.putBack
  SyncCore.Sched.sameWait
  SyncCore.TopicList.State.advance
  SyncCore.TopicList.State.backingOff
  SyncCore.TopicList.State.commit
  SyncCore.TopicList.State.drop
  SyncCore.TopicList.State.ready
  SyncCore.TopicList.State.startAll

@[noinline, nospecialize] private def use1 {α β : Type} (f : α → β) (a : α) : β := f a
@[noinline, nospecialize] private def use2 {α β γ : Type} (f : α → β → γ) (a : α) (b : β) : γ := f a b
@[noinline, nospecialize] private def use3 {α β γ δ : Type} (f : α → β → γ → δ) (a : α) (b : β) (c : γ) : δ := f a b c
@[noinline, nospecialize] private def use4 {α β γ δ ε : Type} (f : α → β → γ → δ → ε) (a : α) (b : β) (c : γ) (d : δ) : ε := f a b c d
@[noinline, nospecialize] private def use5 {α β γ δ ε ζ : Type} (f : α → β → γ → δ → ε → ζ) (a : α) (b : β) (c : γ) (d : δ) (e : ε) : ζ := f a b c d e
@[noinline, nospecialize] private def use6 {α β γ δ ε ζ η : Type} (f : α → β → γ → δ → ε → ζ → η) (a : α) (b : β) (c : γ) (d : δ) (e : ε) (g : ζ) : η := f a b c d e g

private def testPolicy : Sched.Policy :=
  { cls := .visible, group := 0, limit := 2, perKey := true, order := .oldestFirst, requeue := .back,
    onDefinite := .reject, cancel := .onUnwant 0, delay := 0, settle := none, lease := none,
    reask := none, period := none }

private def testSpec : Sched.Spec Nat Nat :=
  { policy := fun _ _ => testPolicy, merge := fun n _ => n, rank := fun k _ => k }

@[instance_reducible]
private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["chatList", raw] =>
    let n ← raw.toNat?
    let h : ChatList.Hole := ⟨0, ⟨n, n + 1, n + 2⟩⟩
    let s : ChatList.State := { wanted := [h], running := some (.request ⟨0⟩ h 0), waiting := [], nextToken := 1 }
    let r1 := use4 (fun st hole fail ans => @ChatList.State.onAnswer Nat st hole fail ans) s h 0 (.page n)
    let r2 := use2 (fun st hole => @ChatList.State.onCommitted Nat st hole) r1.state h
    let r3 := use2 (fun st hole => @ChatList.State.onUnwanted Nat st hole) s h
    return s!"{r1.effects.size},{r2.effects.size},{r3.effects.size}"
  | ["history", raw] =>
    let n ← raw.toNat?
    let e : History.Entry := ⟨⟨n, none, 0⟩, .range n (n + 5), 10, {}⟩
    let fl : History.Fill Nat := ⟨⟨n⟩, .thread, e, .request 0⟩
    let s : History.State Nat := { wanted := [], running := [fl], waiting := [], paused := [], nextToken := n + 1 }
    let found := use2 (fun st tok => @History.State.fill? Nat st tok) s ⟨n⟩
    return s!"{found.isSome}"
  | ["readState", raw] =>
    let n ← raw.toNat?
    let k : ReadState.Key := ⟨n, none⟩
    let w : ReadState.Want := ⟨k, n, false⟩
    let op : ReadState.Op := ⟨⟨0⟩, w, 0, .request⟩
    let s : ReadState.State := { wanted := [w], running := [op], waiting := [], nextToken := 1 }
    let r1 := use3 (fun st o pl => @ReadState.State.commit Nat st o pl) s op (.pushed k n (n + 1))
    let r2 := use3 (fun st o ans => @ReadState.State.onAnswer Nat st o ans) s op (.pushed (n + 2))
    let r3 := use2 (fun st fuel => @ReadState.State.startAll Nat st fuel) { ReadState.initial with wanted := [w] } 1
    return s!"{r1.effects.size},{r2.effects.size},{r3.effects.size}"
  | ["refs", raw] =>
    let n ← raw.toNat?
    let k : Refs.Key := ⟨n, .story⟩
    let w : Refs.Want := ⟨k, n, true⟩
    let op : Refs.Op := ⟨⟨0⟩, w, 0, .request⟩
    let s : Refs.State := { wanted := [w], running := [op], waiting := [], nextToken := 1 }
    let r1 := use3 (fun st o pl => @Refs.State.commit Nat st o pl) s op (.resolved k n (n + 1))
    let r2 := use3 (fun st o ans => @Refs.State.onAnswer Nat st o ans) s op (.resolved (n + 2))
    let r3 := use3 (fun st o res => @Refs.State.onCommitted Nat st o res) r1.state { op with token := ⟨1⟩, stage := .committing } .applied
    let r4 := use2 (fun st key => @Refs.State.onDropped Nat st key) s k
    let r5 := use2 (fun st fuel => @Refs.State.startAll Nat st fuel) { Refs.initial with wanted := [w] } 1
    let r6 := use3 (fun st held inp => @Refs.State.stepHeld Nat st held inp) Refs.initial true (.wanted k n false)
    let r7 := use1 (fun inp => @Refs.refsInputHeld Nat inp) (.wanted k n false)
    return s!"{r1.effects.size},{r2.effects.size},{r3.effects.size},{r4.effects.size},{r5.effects.size},{r6.effects.size},{r7}"
  | ["schedA", raw] =>
    let n ← raw.toNat?
    let q : Sched.Queued Nat Nat := ⟨n, n + 1⟩
    let r : Sched.Running Nat Nat := ⟨⟨0⟩, n, n + 1, [], 0, .at 0, false⟩
    let s : Sched.State Nat Nat := { queue := [q], running := [r], waiting := [], timers := [], held := [.background], nextToken := 1 }
    let mems := (use1 (fun run => @Sched.Running.members Nat Nat run) r).length
    let adv := (use3 (fun st run sg => @Sched.State.advance Nat Nat st run sg) s r .committing).effects.size
    let agn := (use6 (fun iK sp st run w kf => @Sched.State.again Nat Nat iK sp st run w kf) inferInstance testSpec s r (some (n + 2)) false).effects.size
    let bof := use4 (fun iK sp st k => @Sched.State.backingOff Nat Nat iK sp st k) inferInstance testSpec s n
    let bsy := use4 (fun iK sp st k => @Sched.State.busy Nat Nat iK sp st k) inferInstance testSpec s n
    let cov := use5 (fun iK sp st k w => @Sched.State.covered Nat Nat iK sp st k w) inferInstance testSpec s n (n + 1)
    let drp := (use2 (fun st tok => @Sched.State.drop Nat Nat st tok) s ⟨0⟩).running.length
    let fgd := use3 (fun sp st g => @Sched.State.foreground Nat Nat sp st g) testSpec s 0
    let inf := use3 (fun sp st g => @Sched.State.inFlight Nat Nat sp st g) testSpec s 0
    let hld := use2 (fun st c => @Sched.State.isHeld Nat Nat st c) s .background
    return s!"{mems},{adv},{agn},{bof},{bsy},{cov},{drp},{fgd},{inf},{hld}"
  | ["schedB", raw] =>
    let n ← raw.toNat?
    let q : Sched.Queued Nat Nat := ⟨n, n + 1⟩
    let r : Sched.Running Nat Nat := ⟨⟨0⟩, n, n + 1, [], 0, .at 0, false⟩
    let s : Sched.State Nat Nat := { queue := [q], running := [r], waiting := [], timers := [], held := [], nextToken := 1 }
    let ans := (use6 (fun iK sp st tok sg o => @Sched.State.onAnswered Nat Nat iK sp st tok sg o) inferInstance testSpec s ⟨0⟩ (.at 0) .done).effects.size
    let onH := (use3 (fun st c on => @Sched.State.onHold Nat Nat st c on) s .background true).state.held.length
    let qd := use3 (fun iK st k => @Sched.State.queued Nat Nat iK st k) inferInstance s n
    let rdy := use4 (fun iK sp st q1 => @Sched.State.ready Nat Nat iK sp st q1) inferInstance testSpec { s with running := [] } q
    let stA := (use4 (fun iK sp st fuel => @Sched.State.startAll Nat Nat iK sp st fuel) inferInstance testSpec { s with running := [] } 1).effects.size
    let pk := (use3 (fun sp o qs => @Sched.pick Nat Nat sp o qs) testSpec .oldestFirst [q]).isSome
    let pb := (use5 (fun iK sp qs q1 last => @Sched.putBack Nat Nat iK sp qs q1 last) inferInstance testSpec [] q true).length
    let sw := use4 (fun iK sp a b => @Sched.sameWait Nat Nat iK sp a b) inferInstance testSpec n n
    return s!"{ans},{onH},{qd},{rdy},{stA},{pk},{pb},{sw}"
  | ["topicList", raw] =>
    let n ← raw.toNat?
    let h : TopicList.Hole := ⟨n, some ⟨n + 1, n + 2, n + 3⟩⟩
    let fl : TopicList.Fill Nat := ⟨⟨0⟩, h, 0, .request⟩
    let s : TopicList.State Nat := { wanted := [h], running := [fl], waiting := [], nextToken := 1 }
    let adv := (use3 (fun st f sg => @TopicList.State.advance Nat st f sg) s fl .committing).nextToken
    let bof := use2 (fun st hole => @TopicList.State.backingOff Nat st hole) s h
    let cmt := (use4 (fun st f c rm => @TopicList.State.commit Nat st f c rm) s fl n []).effects.size
    let drp := (use2 (fun st tok => @TopicList.State.drop Nat st tok) s ⟨0⟩).running.length
    let rdy := use2 (fun st hole => @TopicList.State.ready Nat st hole) { s with running := [] } h
    let stA := (use2 (fun st fuel => @TopicList.State.startAll Nat st fuel) { TopicList.initial with wanted := [h] } 1).effects.size
    return s!"{adv},{bof},{cmt},{drp},{rdy},{stA}"
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result

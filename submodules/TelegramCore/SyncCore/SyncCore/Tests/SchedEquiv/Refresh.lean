import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.Refresh.Step

/-!
The scheduler against the refresh machine (`SyncCore/Refresh/Step.lean`), step by step: at most four in flight within
their 30 s lease, one per entry, in `Entry.all`'s order; nothing before the launch or while held (`hold .pull`); a due
mark during a fetch fetches again; the period, or the answer's own next wait, is a domain timer whose fire makes the
entry due; a failure backs off with the account's curve.

The owner's normalisation at phase A's gate (2026-11-27): a failure blocks its entry like every other machine's, where
today's machine sends a due mark that arrives during the retry's wait at once. That one input is what the two differ
in, by that ruling, until Phase D applies it to the shipping machine: an entry due, not in flight, and waiting on its
retry (marked during the wait, or during the request that then failed), which today's machine sends at once. The
harness leaves out every input after which today's machine holds an entry due or in flight while its retry waits
(`excluded`), replacing it by a timer that fires into nothing.
-/

namespace SyncCore.Tests.SchedEquiv.RefreshEquiv

open SyncCore SyncCore.Refresh SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.Refresh.State
abbrev I := SyncCore.Refresh.Input
abbrev E := SyncCore.Refresh.Effect

/-- Refresh's row (spec §2.2): four within a 30 s lease, one per entry, `Entry.all`'s order, the class held at the
launch and the release. -/
def policy (_ : Entry) (_ : Unit) : Sched.Policy :=
  { cls := .pull, group := 0, limit := cap, perKey := true, order := .table, requeue := .back, onDefinite := .retry,
    cancel := .never, delay := 0, settle := none, lease := some leaseMillis, reask := none, period := none }

def spec : Sched.Spec Entry Unit := { policy, merge := fun _ _ => (), rank := fun e _ => Entry.all.idxOf e }

structure A where
  sched : Sched.State Entry Unit
  launched : Bool
  held : Bool
  /-- Each entry's current period timer (a newer timer of the entry, or its failure, makes an older one fire into
  nothing, as the machine's one timer per entry does). -/
  periods : List (Entry × Token)

def image : Sched.Effect Entry Unit → Array E
  | .send t e _ _ => #[.send t e e.rule.sendsHash]
  | .startTimer t ms => #[.startTimer t ms]
  | .cancel _ | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

def holdOf (launched held : Bool) : Bool := held || !launched

def adStep (a : A) (i : I) : A × Array E :=
  let out (st : Sched.Stepped Entry Unit) (launched held : Bool) (periods : List (Entry × Token)) : A × Array E :=
    ({ sched := st.state, launched, held, periods }, st.effects.flatMap image)
  match i with
  | .launched held =>
    out (a.sched.stepAll spec (.hold .pull (holdOf true held) :: Entry.all.map (.want · ()))) true held a.periods
  | .due e => out (a.sched.step spec (.want e ())) a.launched a.held a.periods
  | .sessionReset =>
    out (a.sched.stepAll spec ((Entry.all.filter (·.rule.pushSignalled)).map (.want · ()))) a.launched a.held a.periods
  | .held on => out (a.sched.step spec (.hold .pull (holdOf a.launched on))) a.launched on a.periods
  | .answered t next =>
    match a.sched.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      let timer := match next <|> r.key.rule.period with
        | some millis => [.timer r.key millis]
        | none => []
      let st := a.sched.stepAll spec (.answered t (.at 0) .done :: timer)
      let periods := a.periods.filter (·.1 != r.key)
      let periods := match timer, st.state.timers.reverse.find? (·.2 == r.key) with
        | [_], some p => (r.key, p.1) :: periods
        | _, _ => periods
      out st a.launched a.held periods
  | .failed t =>
    match a.sched.running.find? (·.token == t) with
    | none => (a, #[])
    | some r =>
      out (a.sched.step spec (.answered t (.at 0) .transient)) a.launched a.held (a.periods.filter (·.1 != r.key))
  | .timerFired t =>
    let st := a.sched.step spec (.timerFired t)
    match st.effects.toList.findSome? (fun e => match e with
        | .fired _ k => some k
        | _ => none) with
    | some e =>
      if a.periods.contains (e, t) then
        let st2 := st.state.step spec (.want e ())
        ({ sched := st2.state, launched := a.launched, held := a.held, periods := a.periods.filter (·.1 != e) },
          st.effects.flatMap image ++ st2.effects.flatMap image)
      else out st a.launched a.held a.periods
    | none => out st a.launched a.held a.periods

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ _ | .startTimer t _ => [t]

def mapTokens (f : Token → Token) : E → E
  | .send t e h => .send (f t) e h
  | .startTimer t ms => .startTimer (f t) ms

/-- A retry is a timer of at most 5 s (`retryDelay`'s cap); a lease shares its send's token, 30 s; a period, longer. -/
def items : E → List Item
  | .send t _ _ => [⟨t, .send⟩]
  | .startTimer t ms => if ms == leaseMillis then [⟨t, .lease⟩] else if ms ≤ 5000 then [⟨t, .stage⟩] else [⟨t, .timer⟩]

def retires : E → List Token := fun _ => []

def renameInput (f : Token → Token) : I → I
  | .answered t n => .answered (f t) n
  | .failed t => .failed (f t)
  | .timerFired t => .timerFired (f t)
  | i => i

def inputToken : I → Option Token
  | .answered t _ | .failed t | .timerFired t => some t
  | _ => none

def inputTag : I → Nat
  | .launched .. => 0
  | .due .. => 1
  | .sessionReset => 2
  | .held .. => 3
  | .answered .. => 4
  | .failed .. => 5
  | .timerFired .. => 6

def effectTag : E → Nat
  | .send .. => 0
  | .startTimer .. => 1

/-- Seven entries, the first of each kind of rule: periods of an hour and of 10 min, none, push-signalled ones. -/
def entries : List Entry := Entry.all.take 7 ++ [.attachMenuBots, .recentReactions, .transcriptionModels]

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let mark (r : Rng) : I × Rng :=
    let x := r.below 10
    match x.1 with
    | 0 => let h := x.2.below 3; (.launched (h.1 == 0), h.2)
    | 1 => (.sessionReset, x.2)
    | 2 => let h := x.2.below 3; (.held (h.1 == 0), h.2)
    | _ => let e := x.2.pick entries; (.due e.1, e.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 26 then mark r
  else if c.1 < 52 then
    match pickKind r inFlight .send with
    | some (t, r) =>
      let x := r.below 5
      match x.1 with
      | 0 => (.failed t, x.2)
      | 1 => (.answered t (some 7200000), x.2)
      | _ => (.answered t none, x.2)
    | none => mark r
  else if c.1 < 64 then
    match pickKind r inFlight .stage with
    | some (t, r) => (.timerFired t, r)
    | none => mark r
  else if c.1 < 76 then
    match pickKind r inFlight .lease with
    | some (t, r) => (.timerFired t, r)
    | none => mark r
  else if c.1 < 86 then
    match pickKind r inFlight .timer with
    | some (t, r) => (.timerFired t, r)
    | none => mark r
  else if c.1 < 96 then
    if delivered.isEmpty then mark r
    else
      let t := r.pick delivered
      let x := t.2.below 3
      match x.1 with
      | 0 => (.answered t.1 none, x.2)
      | 1 => (.failed t.1, x.2)
      | _ => (.timerFired t.1, x.2)
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ none, x.2)

/-- Today's machine holds an entry whose retry is on its way (a timer with failures: a period's starts at an answer,
which forgets them) and that is due again or already sent again: what the owner's ruling changes. -/
def excluded (s : OldS) (_ : I) : Bool :=
  s.entries.any fun e => e.timer.isSome && 0 < e.failures && (e.due || e.inFlight.isSome)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep,
    adInit := { sched := { (Sched.initial : Sched.State Entry Unit) with held := [.pull] }, launched := false,
                held := true, periods := [] },
    adStep, tokens, mapTokens, items, retires, renameInput, gen, inputToken, inputTag, inputTags := 7, effectTag,
    effectTags := [0, 1], excluded, safe := some (.timerFired ⟨2000000⟩) }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.RefreshEquiv

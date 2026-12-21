import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.History.Step

/-!
The scheduler against history's machine (`SyncCore/History/Step.lean`), step by step: a want per source and hole, one
fill per chat key (`sameSlot`), backoff and pause per hole (`sameWait`), the preloader's three (a group of its own), the
best source first and the newest on a tie (`ranked`), a want preempting a lower-ranked fill of another hole of its key
(`preemptBelow`), stages request → reading → confirming → commit, the 20 s pause after any end (`cooldown`, the exception
the owner allowed at phase A's gate) ended by a new opener want or a cleared peer (`clearCooldown`); wants outlive their
fill (`wantsPersist`) and a key no source wants any more is dropped (`withdraw`, `dropSlot`) — the two History-only rules
reported at the gate. The adapter keeps no queue and allocates no token; its domain data is each fill's page (content and
closed range) between stages, keyed by want.
-/

namespace SyncCore.Tests.SchedEquiv.HistoryEquiv

open SyncCore SyncCore.History SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.History.State Nat
abbrev I := SyncCore.History.Input Nat
abbrev E := SyncCore.History.Effect Nat
abbrev K := Source × Entry

/-- History's row (spec §2.2): one fill per key; the preloader at most three; ranks by source; a definite answer ends
the fill (and pauses it); preempted below; the 20 s pause. -/
def policy (k : K) (_ : Unit) : Sched.Policy :=
  { cls := if k.1 == .preload then .background else .visible, group := if k.1 == .preload then 1 else 0,
    limit := if k.1 == .preload then preloadSlots else 1000000, perKey := true, order := .ranked, requeue := .keep,
    onDefinite := .reject, cancel := .preemptBelow, delay := 0, settle := none, lease := none, reask := none,
    period := none, cooldown := some pauseMillis }

def spec : Sched.Spec K Unit :=
  { policy, merge := fun _ _ => (), rank := fun k _ => k.1.rank, covers := fun a _ b _ => a == b, wantsPersist := true,
    sameSlot := fun a b => a.2.key == b.2.key, sameWait := fun a b => a.2 == b.2 }

structure A where
  sched : Sched.State K Unit
  /-- Each running fill's page between its stages: its content and the range it closes. -/
  pages : List (K × (Option Nat × (Nat × Nat)))

def image : Sched.Effect K Unit → Array E
  | .send t k _ _ => #[.send t k.2 (bounds k.2.direction k.2.count)]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

def adStep (a : A) (i : I) : A × Array E :=
  let out (st : Sched.Stepped K Unit) (stage : Option (Token → E)) (pages : List (K × (Option Nat × (Nat × Nat)))) :
      A × Array E :=
    let effects := st.effects.flatMap fun e => match e, stage with
      | .advanced _ new _, some f => #[f new]
      | e, _ => image e
    ({ sched := st.state, pages }, effects)
  let run (input : Sched.Input K Unit) (stage : Option (Token → E)) (pages : List (K × (Option Nat × (Nat × Nat)))) :
      A × Array E := out (a.sched.step spec input) stage pages
  let keep (k : K) (content : Option Nat) (closed : Nat × Nat) : List (K × (Option Nat × (Nat × Nat))) :=
    (k, (content, closed)) :: a.pages.filter (·.1 != k)
  let afterPage (t : Token) (r : Sched.Running K Unit) (content : Option Nat) (closed : Nat × Nat) (ids : List Nat) :
      A × Array E :=
    let e := r.key.2
    if e.shape.reconciles then
      run (.answered t (.at 0) (.next 1)) (some fun n => .readCandidates n e closed ids content) (keep r.key content closed)
    else run (.answered t (.at 0) .commit) (some fun n => .commit n { entry := e, content, closed, gone := [] }) a.pages
  match i with
  | .wanted src e =>
    if src == .opener && !a.sched.queued (src, e) then
      out (a.sched.stepAll spec [.clearCooldown (src, e), .want (src, e) ()]) none a.pages
    else run (.want (src, e) ()) none a.pages
  | .unwanted src e =>
    let others := a.sched.queue.any fun q => q.key != (src, e) && q.key.2.key == e.key
    if others then run (.withdraw (src, e)) none a.pages
    else out (a.sched.stepAll spec [.withdraw (src, e), .dropSlot (src, e)]) none a.pages
  | .answered t answer =>
    match a.sched.running.find? (fun r => r.token == t && r.stage == .at 0) with
    | none => (a, #[])
    | some r =>
      let b := bounds r.key.2.direction r.key.2.count
      match answer with
      | .page content ids total offsetIdOffset inexact =>
        afterPage t r (some content) (closedBy r.key.2 b ids total offsetIdOffset inexact) ids
      | .notModified => afterPage t r none (b.lo, b.hi) []
      | .failed error => run (.answered t (.at 0) (if error.isTransient then .transient else .definite)) none a.pages
      | .unavailable => run (.answered t (.at 0) .definite) none a.pages
  | .candidates t ids =>
    match a.sched.running.find? (fun r => r.token == t && r.stage == .at 1) with
    | none => (a, #[])
    | some r =>
      match a.pages.find? (·.1 == r.key) with
      | none => (a, #[])
      | some p =>
        let e := r.key.2
        let content := p.2.1
        let closed := p.2.2
        if ids.isEmpty then
          run (.answered t (.at 1) .commit) (some fun n => .commit n { entry := e, content, closed, gone := [] }) a.pages
        else
          let plan := confirmPlan e.direction closed ids confirmationLimit
          run (.answered t (.at 1) (.next 2)) (some fun n => .confirm n e plan.1 content) (keep r.key content plan.2)
  | .confirmed t gone =>
    match a.sched.running.find? (fun r => r.token == t && r.stage == .at 2) with
    | none => (a, #[])
    | some r =>
      match a.pages.find? (·.1 == r.key) with
      | none => (a, #[])
      | some p =>
        run (.answered t (.at 2) .commit)
          (some fun n => .commit n { entry := r.key.2, content := p.2.1, closed := p.2.2, gone }) a.pages
  | .confirmFailed t error =>
    run (.answered t (.at 2) (if error.isTransient then .transient else .definite)) none a.pages
  | .committed t result =>
    run (.answered t .committing (match result with
      | .raced => .transient
      | _ => .done)) none a.pages
  | .timerFired t => run (.timerFired t) none a.pages
  | .resetPeer peer =>
    let paused := (a.sched.waiting.filter fun w => w.cooldown && w.key.2.key.peer == peer).map (·.key)
    out (a.sched.stepAll spec (paused.map .clearCooldown)) none a.pages

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ _ | .readCandidates t _ _ _ _ | .confirm t _ _ _ | .commit t _ | .startTimer t _ | .cancel t => [t]

def mapTokens (f : Token → Token) : E → E
  | .send t e b => .send (f t) e b
  | .readCandidates t e c ids x => .readCandidates (f t) e c ids x
  | .confirm t e b x => .confirm (f t) e b x
  | .commit t p => .commit (f t) p
  | .startTimer t ms => .startTimer (f t) ms
  | .cancel t => .cancel (f t)

/-- A stage token: `readCandidates` (kind `stage`) or `confirm` (kind `lease`, reused here as "the second stage"). -/
def items : E → List Item
  | .send t _ _ => [⟨t, .send⟩]
  | .readCandidates t _ _ _ _ => [⟨t, .stage⟩]
  | .confirm t _ _ _ => [⟨t, .lease⟩]
  | .commit t _ => [⟨t, .commit⟩]
  | .startTimer t _ => [⟨t, .timer⟩]
  | .cancel _ => []

def retires : E → List Token
  | .cancel t => [t]
  | _ => []

def renameInput (f : Token → Token) : I → I
  | .answered t a => .answered (f t) a
  | .candidates t ids => .candidates (f t) ids
  | .confirmed t g => .confirmed (f t) g
  | .confirmFailed t e => .confirmFailed (f t) e
  | .committed t r => .committed (f t) r
  | .timerFired t => .timerFired (f t)
  | i => i

def inputToken : I → Option Token
  | .answered t _ | .candidates t _ | .confirmed t _ | .confirmFailed t _ | .committed t _ | .timerFired t => some t
  | _ => none

def inputTag : I → Nat
  | .wanted .. => 0
  | .unwanted .. => 1
  | .answered .. => 2
  | .candidates .. => 3
  | .confirmed .. => 4
  | .confirmFailed .. => 5
  | .committed .. => 6
  | .timerFired .. => 7
  | .resetPeer .. => 8

def effectTag : E → Nat
  | .send .. => 0
  | .readCandidates .. => 1
  | .confirm .. => 2
  | .commit .. => 3
  | .startTimer .. => 4
  | .cancel .. => 5

def key (peer : Nat) : Key := { peer, thread := none, space := 0 }

/-- Five holes over three chat keys: two holes of one key (so a want can preempt), a confirming one, around and range. -/
def holes : List Entry :=
  [{ key := key 1, direction := .range 10 20, count := 100 },
   { key := key 1, direction := .around 50, count := 100, shape := { reconciles := true } },
   { key := key 2, direction := .range 1 30, count := 60, shape := { reconciles := true } },
   { key := key 3, direction := .around 7, count := 100 },
   { key := key 3, direction := .range 40 90, count := 60 }]

def sources : List Source := [.opener, .view, .sparse, .thread, .preload, .preload, .validation]

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

def answerOf (r : Rng) : Answer Nat × Rng :=
  let p := r.below 8
  let a : Answer Nat := match p.1 with
    | 0 | 1 | 2 => .page 90 [12, 15, 18] (some 40) none false
    | 7 => .page 91 [] none none false
    | 3 => .notModified
    | 4 => .failed .transient
    | 5 => .failed (.definite 400 "X")
    | _ => .unavailable
  (a, p.2)

def errorOf (r : Rng) : RequestError × Rng :=
  let p := r.below 3
  (match p.1 with
    | 0 => .transient
    | 1 => .floodWait 2
    | _ => .definite 400 "X", p.2)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let w (r : Rng) : I × Rng := let s := r.pick sources; let h := s.2.pick holes; (.wanted s.1 h.1, h.2)
  let c := r.below 100
  let r := c.2
  -- A fill in a later stage is answered first more often than its share, so the stages are reached.
  let staged := inFlight.any (·.kind == .lease) || inFlight.any (·.kind == .stage)
  if staged && c.1 < 35 then
    match pickKind r inFlight .lease with
    | some (t, r) =>
      let x := r.below 2
      if x.1 == 0 then let e := errorOf x.2; (.confirmFailed t e.1, e.2) else (.confirmed t [13], x.2)
    | none =>
      match pickKind r inFlight .stage with
      | some (t, r) => let x := r.below 4; (.candidates t (if x.1 == 0 then [] else [11, 13, 19]), x.2)
      | none => w r
  else if c.1 < 22 then w r
  else if c.1 < 32 then let s := r.pick sources; let h := s.2.pick holes; (.unwanted s.1 h.1, h.2)
  else if c.1 < 50 then
    match pickKind r inFlight .send with
    | some (t, r) => let a := answerOf r; (.answered t a.1, a.2)
    | none => w r
  else if c.1 < 57 then
    match pickKind r inFlight .stage with
    | some (t, r) => let x := r.below 2; (.candidates t (if x.1 == 0 then [] else [11, 13, 19]), x.2)
    | none => w r
  else if c.1 < 64 then
    match pickKind r inFlight .lease with
    | some (t, r) =>
      let x := r.below 3
      if x.1 == 0 then let e := errorOf x.2; (.confirmFailed t e.1, e.2) else (.confirmed t [13], x.2)
    | none => w r
  else if c.1 < 74 then
    match pickKind r inFlight .commit with
    | some (t, r) =>
      let x := r.below 4
      (.committed t (match x.1 with
        | 0 => .raced
        | 1 => .stale
        | 2 => .guarded
        | _ => .applied), x.2)
    | none => w r
  else if c.1 < 84 then
    match pickKind r inFlight .timer with
    | some (t, r) => (.timerFired t, r)
    | none => w r
  else if c.1 < 88 then let p := r.below 4; (.resetPeer p.1, p.2)
  else if c.1 < 97 then
    if delivered.isEmpty then w r
    else
      let t := r.pick delivered
      let x := t.2.below 4
      match x.1 with
      | 0 => let a := answerOf x.2; (.answered t.1 a.1, a.2)
      | 1 => (.committed t.1 .applied, x.2)
      | 2 => (.candidates t.1 [], x.2)
      | _ => (.timerFired t.1, x.2)
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ .notModified, x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := { sched := Sched.initial, pages := [] }, adStep, tokens, mapTokens, items,
    retires, renameInput, gen, inputToken, inputTag, inputTags := 9, effectTag, effectTags := [0, 1, 2, 3, 4, 5] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.HistoryEquiv

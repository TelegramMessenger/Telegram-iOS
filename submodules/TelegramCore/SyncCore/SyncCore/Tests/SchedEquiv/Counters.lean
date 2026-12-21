import SchedEquiv.Harness
import SyncCore.Sched.Step
import SyncCore.Counters.Step

/-!
The scheduler against the unread counters' machine (`SyncCore/Counters/Step.lean`), step by step. The scheduler holds
the requests: at most three, one per slot, fills before read-alls before topic confirmations before chat confirmations
(`table`), a confirmation carrying one forum's topic keys or the chat keys of up to 100 peers (`batch`, the exception the
owner allowed at phase A's gate), never cancelled. The adapter holds the domain's interest in keys on screen, as phase F's
triggers will: the shown keys, the arrivals and their quiet and cap timers, the re-ask ladder and its settle timers, the
ended and unsettled keys; every timer it needs is the scheduler's (`Input.timer`), and it allocates no token. The quiet
and cap timers belong to no key: they run under a key the generator never uses (`arrivalKey`).
-/

namespace SyncCore.Tests.SchedEquiv.CountersEquiv

open SyncCore SyncCore.Counters SyncCore.Tests.SchedEquiv

abbrev OldS := SyncCore.Counters.State
abbrev I := SyncCore.Counters.Input Nat
abbrev E := SyncCore.Counters.Effect Nat

def kindRank : Want → Nat
  | .fill .. => 0
  | .readAll .. => 1
  | .confirm k => if k.thread.isSome then 2 else 3

/-- The counters' row (spec §2.2): three at once, one per slot, fills first, then read-alls, topic confirmations, chat
confirmations, the oldest within each; a failed want put back last unless its slot wants something already; never
cancelled. -/
def policy (_ : Slot) (_ : Want) : Sched.Policy :=
  { cls := .visible, group := 0, limit := limit, perKey := true, order := .table, requeue := .backIfShown,
    onDefinite := .reject, cancel := .never, delay := 0, settle := some (quietMillis, capMillis), lease := none,
    reask := some { steps := reAskMillis, settleMillis }, period := none }

/-- The ready confirmations one request carries (today's `State.batch`): one forum's topic keys, or the chat keys of
the first `chatBatch` peers. -/
def batchWants (k : Slot) (w : Want) (ready : List (Sched.Queued Slot Want)) : List (Sched.Queued Slot Want) :=
  match w with
  | .confirm c =>
    let confirms := ready.filter fun q => match q.want with
      | .confirm _ => true
      | _ => false
    let keyOf (q : Sched.Queued Slot Want) : Key := match q.want with
      | .confirm x => x
      | _ => default
    match c.thread with
    | some _ => confirms.filter fun q => (keyOf q).peer == c.peer && (keyOf q).thread.isSome
    | none =>
      let chats := confirms.filter fun q => (keyOf q).thread.isNone
      let peers := ((chats.map fun q => (keyOf q).peer).eraseDups).take chatBatch
      chats.filter fun q => peers.contains (keyOf q).peer
  | _ => [{ key := k, want := w }]

def batch (k : Slot) (w : Want) (ready : List (Sched.Queued Slot Want)) : List Slot :=
  (batchWants k w ready).map (·.key)

def covers (_ : Slot) (new : Want) (_ : Slot) (old : Want) : Bool :=
  match new, old with
  | .fill .., .fill .. => true
  | .readAll _ v, .readAll _ v' => v == v'
  | _, _ => false

def spec : Sched.Spec Slot Want :=
  { policy, merge := fun new _ => new, rank := fun _ w => kindRank w, covers, batch }

/-- The key the arrival timers run under (no generated key has this peer). -/
def arrivalKey : Slot := .readAll { peer := 1000000, thread := none, kind := .mention }

structure A where
  sched : Sched.State Slot Want
  visible : List Key := []
  arriving : List Key := []
  asked : List Key := []
  ended : List Key := []
  unsettled : List Key := []
  reAsk : List (Key × Nat) := []
  reAskTimers : List (Key × Token) := []
  settleTimers : List (Key × Token) := []
  quietTimer : Option Token := none
  capTimer : Option Token := none

def requestOf (r : Sched.Running Slot Want) : Request :=
  match r.want with
  | .confirm _ => .confirm (r.members.filterMap fun m => match m.want with
    | .confirm k => some k
    | _ => none)
  | .fill k lo hi => .fill k lo hi
  | .readAll k v => .readAll k v

def image : Sched.Effect Slot Want → Array E
  | .send t k w others => #[.send t (requestOf { token := t, key := k, want := w, others, failures := 0, stage := .at 0,
                                                 expired := false })]
  | .cancel t => #[.cancel t]
  | .startTimer t ms => #[.startTimer t ms]
  | .advanced _ _ _ | .ended _ _ _ | .fired _ _ => #[]

/-- Several scheduler inputs, then one start; the commit's plan for an `advanced`. -/
def feed (a : A) (inputs : List (Sched.Input Slot Want)) (plan : Option (Plan Nat)) : Sched.State Slot Want × Array E :=
  let st := a.sched.stepAll spec inputs
  (st.state, st.effects.flatMap fun e => match e, plan with
    | .advanced _ new _, some p => #[.commit new p]
    | e, _ => image e)

/-- What the scheduler says of a key's confirmation. -/
def A.queuedConfirm (a : A) (k : Key) : Bool := a.sched.queued (.confirm k)
def A.busyConfirm (a : A) (k : Key) : Bool := a.sched.busy spec (.confirm k)
def A.backingOffConfirm (a : A) (k : Key) : Bool := a.sched.backingOff spec (.confirm k)

/-- The tokens of the domain timers `after` holds and `before` did not, in the order the scheduler started them. -/
def newTimers (before after : Sched.State Slot Want) : List Token :=
  (after.timers.filter fun e => !before.timers.contains e).map (·.1)

/-- A timer list whose last entries take the tokens the scheduler gave them (one per token). -/
def patchLast {α : Type} (l : List (α × Token)) (tokens : List Token) : List (α × Token) :=
  l.take (l.length - tokens.length) ++ ((l.drop (l.length - tokens.length)).zip tokens).map fun p => (p.1.1, p.2)

/-- Today's `reAskLater`, over the scheduler's state, with the timers it starts (their tokens filled in after the
scheduler's step, `patchLast`). -/
def A.reAskLater (a : A) (k : Key) (next : Nat) : A × List (Sched.Input Slot Want) :=
  if a.visible.contains k && !a.ended.contains k && a.busyConfirm k && !a.unsettled.contains k then
    ({ a with unsettled := a.unsettled ++ [k] }, [])
  else if !a.visible.contains k || a.ended.contains k || a.arriving.contains k || a.queuedConfirm k ||
      a.busyConfirm k || a.backingOffConfirm k || a.reAskTimers.any (·.1 == k) then (a, [])
  else
    let step := ((a.reAsk.find? (·.1 == k)).map (·.2)).getD 0
    ({ a with reAskTimers := a.reAskTimers ++ [(k, ⟨next⟩)],
              reAsk := (k, min (step + 1) (reAskMillis.length - 1)) :: a.reAsk.filter (·.1 != k),
              settleTimers := a.settleTimers.filter (·.1 != k) },
     [.timer (.confirm k) (reAskMillis.getD step 30000)])

/-- Today's `reAskAll`: one key after another. -/
def A.reAskAll (a : A) (keys : List Key) (next : Nat) : A × List (Sched.Input Slot Want) :=
  keys.foldl (fun acc k =>
    let r := acc.1.reAskLater k (next + acc.2.length)
    (r.1, acc.2 ++ r.2)) (a, [])

def A.endKeys (a : A) (keys : List Key) : A :=
  { a with ended := a.ended ++ keys.filter fun k => a.visible.contains k && !a.ended.contains k }

def adStep (a : A) (i : I) : A × Array E :=
  let with_ (a : A) (r : Sched.State Slot Want × Array E) : A × Array E := ({ a with sched := r.1 }, r.2)
  match i with
  | .visible keys =>
    let leaving := ((a.sched.queue.map (·.key)) ++ (a.sched.waiting.map (·.key))).filter fun s => match s with
      | .confirm k => !keys.contains k
      | _ => false
    let a' : A :=
      { a with visible := keys, arriving := a.arriving.filter keys.contains, asked := a.asked.filter keys.contains,
               ended := a.ended.filter keys.contains, unsettled := a.unsettled.filter keys.contains,
               reAsk := a.reAsk.filter (fun e => keys.contains e.1),
               reAskTimers := a.reAskTimers.filter (fun e => keys.contains e.1),
               settleTimers := a.settleTimers.filter (fun e => keys.contains e.1) }
    let a' := if a'.arriving.isEmpty then { a' with quietTimer := none, capTimer := none } else a'
    let unwants := leaving.eraseDups.map Sched.Input.unwant
    let coming := (keys.filter fun k => !a'.asked.contains k && !a'.arriving.contains k).eraseDups
    if coming.isEmpty then with_ a' (feed a' unwants none)
    else
      match a'.capTimer with
      | none =>
        let st := feed a' (unwants ++ [.timer arrivalKey quietMillis, .timer arrivalKey capMillis]) none
        let tokens := newTimers a.sched st.1
        with_ { a' with arriving := a'.arriving ++ coming, quietTimer := tokens[0]?, capTimer := tokens[1]? } st
      | some _ =>
        let st := feed a' (unwants ++ [.timer arrivalKey quietMillis]) none
        with_ { a' with arriving := a'.arriving ++ coming, quietTimer := (newTimers a.sched st.1)[0]? } st
  | .stats k confirmed =>
    if confirmed then
      let a' := { a with unsettled := a.unsettled.erase k }
      if a'.visible.contains k && a'.reAsk.any (·.1 == k) && !a'.settleTimers.any (·.1 == k) then
        let st := feed a' [.timer (.confirm k) settleMillis] none
        with_ { a' with settleTimers := patchLast (a'.settleTimers ++ [(k, ⟨0⟩)]) (newTimers a.sched st.1) } st
      else with_ a' (feed a' [] none)
    else
      let r := a.reAskLater k 0
      let st := feed r.1 r.2 none
      with_ { r.1 with reAskTimers := patchLast r.1.reAskTimers (newTimers a.sched st.1) } st
  | .jump k lo hi => with_ a (feed a [.want (.fill k) (.fill k lo hi)] none)
  | .readAll k v =>
    if a.sched.covered spec (.readAll k) (.readAll k v) then (a, #[])
    else with_ a (feed a [.withdraw (.readAll k), .want (.readAll k) (.readAll k v)] none)
  | .answered t answer =>
    match a.sched.running.find? (fun r => r.token == t && r.stage == .at 0) with
    | none => (a, #[])
    | some r =>
      let req := requestOf r
      match answer with
      | .answered content => with_ a (feed a [.answered t (.at 0) .commit] (some (req.plan content)))
      | .failed error =>
        if error.isDefinite then
          let a' := match req with
            | .confirm keys => a.endKeys keys
            | _ => a
          with_ a' (feed a' [.answered t (.at 0) .commit] (some (.rejected req error)))
        else
          let unshown := r.members.filterMap fun m => match m.want with
            | .confirm k => if a.visible.contains k then none else some (Sched.Input.withdraw m.key)
            | _ => none
          with_ a (feed a (.answered t (.at 0) .transient :: unshown) none)
  | .committed t result =>
    match a.sched.running.find? (fun r => r.token == t && r.stage == .committing) with
    | none => (a, #[])
    | some r =>
      match requestOf r, result with
      | .readAll _ _, .more => with_ a (feed a [.answered t .committing (.again none false)] none)
      | .fill k _ _, .done again _ =>
        with_ a (feed a [.answered t .committing (if again.contains k then .again none false else .done)] none)
      | .confirm keys, .done again ended =>
        let done := a.sched.apply spec (.answered t .committing .done)
        let unsettled := a.unsettled.filter keys.contains
        let a1 := ({ a with sched := done.state, unsettled := a.unsettled.filter (!keys.contains ·) } : A).endKeys ended
        let r2 := a1.reAskAll (again ++ unsettled) 0
        let rest := done.state.stepAll spec r2.2
        ({ r2.1 with sched := rest.state, reAskTimers := patchLast r2.1.reAskTimers (newTimers done.state rest.state) },
          (done.effects ++ rest.effects).flatMap image)
      | _, _ => with_ a (feed a [.answered t .committing .done] none)
  | .timerFired t =>
    let fired := a.sched.apply spec (.timerFired t)
    let isDomain := fired.effects.any fun e => match e with
      | .fired _ _ => true
      | _ => false
    if !isDomain then
      let st := fired.state.stepAll spec []
      ({ a with sched := st.state }, (fired.effects ++ st.effects).flatMap image)
    else if a.quietTimer == some t || a.capTimer == some t then
      let coming := a.arriving.filter a.visible.contains
      let a' := { a with sched := fired.state, arriving := [], quietTimer := none, capTimer := none,
                         asked := a.asked ++ coming }
      with_ a' (feed a' (coming.map fun c => .want (.confirm c) (.confirm c)) none)
    else
      match a.reAskTimers.find? (·.2 == t) with
      | some e =>
        let a' := { a with sched := fired.state, reAskTimers := a.reAskTimers.filter (·.2 != t) }
        with_ a' (feed a' [.want (.confirm e.1) (.confirm e.1)] none)
      | none =>
        match a.settleTimers.find? (·.2 == t) with
        | some e =>
          ({ a with sched := fired.state, settleTimers := a.settleTimers.filter (·.2 != t),
                    reAsk := a.reAsk.filter (·.1 != e.1) }, #[])
        | none => ({ a with sched := fired.state }, #[])

def oldStep (s : OldS) (i : I) : OldS × Array E := let st := s.step i; (st.state, st.effects)

def tokens : E → List Token
  | .send t _ | .commit t _ | .startTimer t _ | .cancel t => [t]

def mapTokens (f : Token → Token) : E → E
  | .send t r => .send (f t) r
  | .commit t p => .commit (f t) p
  | .startTimer t ms => .startTimer (f t) ms
  | .cancel t => .cancel (f t)

def items : E → List Item
  | .send t _ => [⟨t, .send⟩]
  | .commit t _ => [⟨t, .commit⟩]
  | .startTimer t _ => [⟨t, .timer⟩]
  | .cancel _ => []

def retires : E → List Token := fun _ => []

def renameInput (f : Token → Token) : I → I
  | .answered t a => .answered (f t) a
  | .committed t r => .committed (f t) r
  | .timerFired t => .timerFired (f t)
  | i => i

def inputToken : I → Option Token
  | .answered t _ | .committed t _ | .timerFired t => some t
  | _ => none

def inputTag : I → Nat
  | .visible .. => 0
  | .stats .. => 1
  | .jump .. => 2
  | .readAll .. => 3
  | .answered .. => 4
  | .committed .. => 5
  | .timerFired .. => 6

def effectTag : E → Nat
  | .send .. => 0
  | .commit .. => 1
  | .startTimer .. => 2
  | .cancel .. => 3

def chat (peer : Nat) (kind : SyncCore.Counters.Kind := .mention) : Key := { peer, thread := none, kind }
def topic (peer thread : Nat) : Key := { peer, thread := some thread, kind := .mention }

/-- Seven keys: chats of four peers (one with two kinds) and two topics of one forum. -/
def keys : List Key := [chat 1, chat 1 SyncCore.Counters.Kind.reaction, chat 2, chat 3, chat 4, topic 5 1, topic 5 2]

def pickKind (r : Rng) (inFlight : List Item) (kind : Kind) : Option (Token × Rng) :=
  let xs := inFlight.filter (·.kind == kind)
  if xs.isEmpty then none else let p := r.pick xs; some (p.1.token, p.2)

/-- A subset of the keys, each kept with probability one half. -/
def subset (r : Rng) : List Key × Rng :=
  keys.foldl (fun acc k => let x := acc.2.below 2; (if x.1 == 0 then acc.1 ++ [k] else acc.1, x.2)) ([], r)

def gen (r : Rng) (inFlight : List Item) (delivered : List Token) : I × Rng :=
  let shown (r : Rng) : I × Rng := let s := subset r; (.visible s.1, s.2)
  let c := r.below 100
  let r := c.2
  if c.1 < 14 then shown r
  else if c.1 < 26 then let k := r.pick keys; let x := k.2.below 2; (.stats k.1 (x.1 == 0), x.2)
  else if c.1 < 31 then let k := r.pick keys; (.jump k.1 1 9, k.2)
  else if c.1 < 36 then let k := r.pick keys; let v := k.2.below 3; (.readAll k.1 (v.1 + 1), v.2)
  else if c.1 < 56 then
    match pickKind r inFlight .send with
    | some (t, r) =>
      let x := r.below 5
      (.answered t (match x.1 with
        | 0 | 1 | 2 => .answered 90
        | 3 => .failed .transient
        | _ => .failed (.definite 400 "PEER_ID_INVALID")), x.2)
    | none => shown r
  else if c.1 < 70 then
    match pickKind r inFlight .commit with
    | some (t, r) =>
      let x := r.below 4
      let a := x.2.pick keys
      let e := a.2.pick keys
      (.committed t (match x.1 with
        | 0 => .more
        | 1 => .done [a.1] []
        | 2 => .done [] [e.1]
        | _ => .done [] []), e.2)
    | none => shown r
  else if c.1 < 90 then
    match pickKind r inFlight .timer with
    | some (t, r) => (.timerFired t, r)
    | none => shown r
  else if c.1 < 97 then
    if delivered.isEmpty then shown r
    else
      let t := r.pick delivered
      let x := t.2.below 3
      match x.1 with
      | 0 => (.answered t.1 (.answered 91), x.2)
      | 1 => (.committed t.1 (.done [] []), x.2)
      | _ => (.timerFired t.1, x.2)
  else let x := r.below 3; (.answered ⟨1000000 + x.1⟩ (.answered 92), x.2)

def domain : Domain OldS I E A :=
  { oldInit := initial, oldStep, adInit := { sched := Sched.initial }, adStep, tokens, mapTokens, items, retires,
    renameInput, gen, inputToken, inputTag, inputTags := 7, effectTag, effectTags := [0, 1, 2] }

#eval report domain 100 40
#guard checkDomain domain 100 40 20

end SyncCore.Tests.SchedEquiv.CountersEquiv

import SyncCore.One.Timers

/-!
The one machine's step (phase B, Task 1): an input joins the inbox, `run` steps its head by its machine (today's
eleven steps, untouched; refs' through its held step with the host's hold), `now` steps one at once. Before the first
stored state only the account and the priority machines run (`Start.lean`, Task 4). Every step takes the clocks, fires
the timers due (`Timers.lean`, Task 8) into the inbox behind what its input posts (a run's behind the input it takes),
keeps the timers its machines start, and asks for the host's one wake last.
-/

namespace SyncCore.One

/-- `b` after `a`: `b`'s step from `a`'s state, the effects in order. -/
def Stepped.then (a : Stepped H) (b : State H → Stepped H) : Stepped H :=
  let n := b a.state
  { state := n.state, effects := a.effects ++ n.effects }

/-- `p` joins the inbox. -/
def State.enqueue (s : State H) (p : Posted H) : Stepped H :=
  { state := { s with glue := { s.glue with pending := s.glue.pending ++ [p] } }, effects := #[.more] }

/-- `x` joins the inbox; before the start, unless it is the account's or the priority machine's, it is kept or dropped
(`Start.lean`). -/
def State.gate (s : State H) (x : Sync.Input H) (tag : Option H) : Stepped H :=
  if s.glue.started then s.enqueue { input := x, tag }
  else
    match beforeStartOf x with
    | .runs => s.enqueue { input := x, tag }
    | .dropped => { state := s, effects := #[] }
    | .kept => s.keep { input := x, tag }

/-- `x` posted: the hold keeps it or lets it pass (`Hold.lean`, R5: checked when posted), then the start's gate. -/
def State.post (s : State H) (x : Sync.Input H) (tag : Option H) : Stepped H :=
  match s.holdPost x with
  | .consumed s => { state := s, effects := #[] }
  | .pass s => s.gate x tag

/-- `x`'s machine steps it: `Sync.State.step`, but the refs machine through its held step with the host's hold (today's
host passes `priorityHeld`). -/
def State.stepMachine (s : State H) (x : Sync.Input H) : Sync.Stepped H :=
  match x with
  | .refs input =>
    let stepped := s.sync.refs.stepHeld s.held input
    { state := { s.sync with refs := stepped.state }, effects := stepped.effects.map .refs }
  | _ => s.sync.step x

/-- Before `x` runs: a chain's commit is judged with the page's channels' work as it is now. -/
def State.beforeRun (s : State H) : Sync.Input H → Stepped H
  | .priority .chainEnded => s.refreshPending true
  | _ => s.unchanged

/-- What `x`'s machine step's effects start before any is performed: the account's pre-scan (main app). -/
def State.preRun (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) : Stepped H :=
  match x with
  | .account _ =>
    if s.isMainApp then s.preScanAll (effects.filterMap fun | .account e => some e | _ => none) else s.unchanged
  | _ => s.unchanged

/-- After `x`'s effects: a channel step's change of the page's channels' work; after the first page, the kept reads of
channels now on it. -/
def State.afterRun (s : State H) : Sync.Input H → Stepped H
  | .channels _ => s.refreshPending false
  | .priority (.firstPage _ _ _) => s.handBack
  | _ => s.unchanged

/-- `x` stepped by its machine, with the glue around it: what runs before it, the pre-scan of its effects, its
effects as the step gives them (`glueEffects`), what runs after. -/
def State.stepNow (s : State H) (x : Sync.Input H) : Stepped H :=
  let before := s.beforeRun x
  let stepped := before.state.stepMachine x
  let s := { before.state with sync := stepped.state }
  let pre := s.preRun x stepped.effects
  let glued := stepped.effects.foldl (fun acc e =>
    let n := acc.state.glueOne e
    { state := n.state, effects := acc.effects ++ n.effects }) ({ state := pre.state, effects := #[] } : Stepped H)
  let after := glued.state.afterRun x
  { state := after.state, effects := before.effects ++ pre.effects ++ glued.effects ++ after.effects }

/-- Timer `t` fired: taken out, its machine's `timerFired` posted (as the host posted it from its timer). -/
def State.fireOne (s : State H) (t : Timer) : Stepped H := (s.dropTimer t).post (timerInput t.domain t.token) none

def State.fireAll (s : State H) (timers : List Timer) : Stepped H :=
  timers.foldl (fun acc t => acc.then (·.fireOne t)) s.unchanged

/-- The resume's hold passed its cap of connected time: it ends, and the refresh machine hears its hold. -/
def State.fireResume (s : State H) : Stepped H :=
  match s.glue.resumeUntil with
  | some deadline =>
    if deadline ≤ s.clock.connected then
      let s := { s with glue := { s.glue with resumeUntil := none, resumeHold := false } }
      if s.glue.refreshLaunched then s.post (.refresh (.held s.held)) none else s.unchanged
    else s.unchanged
  | none => s.unchanged

/-- What is due fires, by (`due`, `seq`), then the resume's end. -/
def State.fire (s : State H) : Stepped H := (s.fireAll s.dueTimers).then State.fireResume

/-- At the foreground, in token order: a timer with a wall-clock deadline past fires; one with time left is due that
far ahead of uptime (uptime does not count the time the device slept, or a period could stretch toward twice its
length), never later than its uptime deadline: a wall clock set forward when it started and back since would park it
for as long as the clock was ahead (M3; the owner, 2026-12-01: "we need to fix it"). -/
def State.rearmByWall (s : State H) : Stepped H :=
  let walled := (s.glue.timers.filter (·.wallAt.isSome)).mergeSort fun a b => a.token.n ≤ b.token.n
  walled.foldl (fun acc t =>
    match t.wallAt with
    | some w =>
      if w ≤ acc.state.clock.wall then acc.then (·.fireOne t)
      else
        let s := acc.state
        { state := s.withTimers (s.glue.timers.map fun x =>
            if x == t then { x with due := min x.due (s.clock.up + (w - s.clock.wall)) } else x), effects := acc.effects }
    | none => acc) s.unchanged

/-- The outbox's flush: each pre-send delay of `slots` fires now. -/
def State.flush (s : State H) (slots : List Outbox.Slot) : Stepped H :=
  let firing := s.glue.delayOf.filter fun x => slots.contains x.1
  firing.foldl (fun acc x =>
    match acc.state.glue.timers.find? fun t => t.domain == .outbox && t.token == x.2 with
    | some t => acc.then (·.fireOne t)
    | none => { acc with state := { acc.state with glue := { acc.state.glue with
        delayOf := acc.state.glue.delayOf.filter (· != x) } } }) s.unchanged

/-- The priority machine's report of the first page as the glue has it now: the page's channels, its hole above and
their work as the channel machine has it; a page not read yet is no page (only the work, which marks nothing known). -/
def State.pageReport (s : State H) : State H × Priority.Input :=
  let channels := s.glue.page.channels
  let pending := Priority.pendingAmong s.sync.channels channels
  (s.withPage { s.glue.page with lastPending := pending },
    if s.glue.page.known then .firstPage channels s.glue.page.holeAbove pending else .pending pending)

/-- An input as it runs: a first page or a report of its work is the glue's page as it is now (`pageReport`), not as
it was when the input was posted (what ran ahead of it in the inbox may have moved it). -/
def State.asRun (s : State H) : Sync.Input H → State H × Sync.Input H
  | .priority (.firstPage _ _ _) => ((s.pageReport).1, .priority s.pageReport.2)
  | .priority (.pending _) => ((s.pageReport).1, .priority s.pageReport.2)
  | x => (s, x)

/-- The next input (`State.next`) taken, the timers due fired (they join the inbox behind it), the input stepped by its
machine as it runs (`asRun`), then `more` if any is left; with none, only the timers fire. -/
def State.run (s : State H) : Stepped H :=
  match s.next with
  | none => s.fire.then fun s => { state := s, effects := s.moreIf }
  | some p =>
    let fired := s.dropNext.fire
    let ran := fired.state.asRun p.input
    let stepped := ran.1.stepNow ran.2
    { state := stepped.state, effects := fired.effects ++ stepped.effects ++ stepped.state.moreIf }

/-- The refresh machine launches once, with the core and its environment (main app), held as the core is. -/
def State.launchRefresh (s : State H) : Stepped H :=
  if s.glue.refreshEnabled && s.glue.launched && !s.glue.refreshLaunched && s.isMainApp then
    { state := { s with glue := { s.glue with refreshLaunched := true } },
      effects := #[.refreshLaunched (s.held || s.glue.resumeHold)] }
  else s.unchanged

def State.onHost (s : State H) : HostInput H → Stepped H
  | .launched =>
    let first := !s.glue.launched
    let s := if first then { s with glue := { s.glue with launched := true, launchHold := s.isMainApp } } else s
    let held := if first && s.isMainApp then s.post (.priority .chainStarted) none else s.unchanged
    let posted := held.state.post (.account .launched) none
    let refresh := posted.state.launchRefresh
    { state := refresh.state, effects := held.effects ++ posted.effects ++ refresh.effects }
  | .storedStateRead hasState holes => s.onStoredStateRead hasState holes
  | .namedResets channels tops fromAccount =>
    let s := if fromAccount && s.isMainApp then s.name channels tops else s
    let channels := if fromAccount then dedup channels else channels
    if channels.isEmpty then { state := s, effects := #[] }
    else s.post (.channels (.resetAsked channels fromAccount)) none
  | .owedResets channels =>
    let owed := freshOwed s.glue.askedOwed channels
    let s := { s with glue := { s.glue with askedOwed := owed.asked } }
    if owed.fresh.isEmpty then { state := s, effects := #[] }
    else s.post (.channels (.resetAsked owed.fresh false)) none
  | .firstPage entries holeAbove =>
    if !s.isMainApp then s.unchanged
    else
      let s := (s.withPage { s.glue.page with store := entries, known := true, holeAbove }).rerank
      let pending := Priority.pendingAmong s.sync.channels s.glue.page.channels
      let s := s.withPage { s.glue.page with lastPending := pending }
      s.post (.priority (.firstPage s.glue.page.channels holeAbove pending)) none
  | .firstPageChainEnd chain =>
    if s.isMainApp && chain == s.glue.page.generation then s.post (.priority .chainEnded) none else s.unchanged
  | .refreshEnabled => { s with glue := { s.glue with refreshEnabled := true } }.launchRefresh
  | .foreground =>
    let held :=
      if s.glue.refreshLaunched then
        let s := { s with glue := { s.glue with resumeHold := true,
                                                resumeUntil := some (s.clock.connected + s.config.capMillis) } }
        s.post (.refresh (.held true)) none
      else s.unchanged
    held.then State.rearmByWall
  | .wake => s.unchanged
  | .connected on => { state := { s with glue := { s.glue with connectedNow := on } }, effects := #[] }
  | .outboxFlush slots => s.flush slots
  | .pageCommitted commit tag positions =>
    let paced := (positions.map fun p => ({ input := observe p, tag := none } : Posted H)) ++
      [{ input := commit, tag := some tag }]
    let stepped := paced.foldl (fun acc p =>
      let n := acc.state.pace p
      { state := n.state, effects := acc.effects ++ n.effects }) ({ state := s, effects := #[] } : Stepped H)
    { state := stepped.state, effects := stepped.effects ++ stepped.state.moreIf }

/-- The step's input after the clocks are taken, then what is due fires: what the host posts runs next, as it did when
its timers were its own callbacks, so its checks and reads (a chain's end against the chain now, the foreground's hold
of the refresh machine before the periods passed while the app was away) have nothing between them and the run. -/
def State.stepInput (s : State H) : Input H → Stepped H
  | .post x tag => (s.post x (some tag)).then State.fire
  | .host x => (s.onHost x).then State.fire
  | .run => s.run

/-- One step at `clock`: the clocks taken, the input with the timers due, the timers its machines start kept
(`absorb`), the wake last if the earliest deadlines changed. -/
def State.step (s : State H) (clock : Clock) (input : Input H) : Stepped H :=
  let s := s.takeClock clock
  let ran := match input with
    | .run => s.next.map (·.input)
    | _ => none
  let stepped := s.stepInput input
  (stepped.state.absorb ran stepped.effects).withWake

/-- What the host reads of the inbox's head. -/
def State.head (s : State H) : Option (Head H) :=
  match s.next with
  | none => none
  | some p =>
    match p.tag, p.input with
    | some tag, _ => some (.posted tag)
    | none, .account .launched => some .launched
    | none, x =>
      match timerToken x with
      | some t => some (.fired (inputDomain x) t)
      | none => some (.made (inputDomain x))

end SyncCore.One

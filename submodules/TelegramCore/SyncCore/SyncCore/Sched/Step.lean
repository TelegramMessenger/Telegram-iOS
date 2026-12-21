import SyncCore.Sched.Policy
import SyncCore.Account.Step

/-!
The generic scheduler (spec §5.1): one table of jobs over any key `K` and want `W`, every decision of today's queue
machines taken from the job's `Policy`. A key has at most one queued want (a newer one merges into it, `Spec.merge`),
its running jobs, and its slot's waiting record (failures, and the backoff or delay timer while it runs).

A step applies its input to the job it names (a token no job holds, or an input for another stage of the job, changes
nothing), then starts every queued want that is ready: its slot not backing off or delayed, not busy where the policy
is per key, its class not held, its group with a free slot; in its group's `order`. `stepAll` applies several inputs
and starts once. Tokens come from one counter, one for each send, each stage change and each timer, in the order the
effects go out; a lease timer reuses its send's token. A domain timer (`Input.timer`) is the domain's own (a period, a
re-ask): its fire comes back as `Effect.fired`, and what it means is the domain's.
Phase A: no domain uses it yet; `SyncCore/Tests/SchedEquiv/` checks it against today's machines.
-/

namespace SyncCore.Sched

/-- A key's queued want. -/
structure Queued (K W : Type) where
  key : K
  want : W
  deriving DecidableEq, Repr

/-- What the domain asks of a key's want: its policy, how a newer want folds into the queued one, and its rank. -/
structure Spec (K W : Type) where
  policy : K → W → Policy
  /-- `merge new old`: the queued `old` with the newer `new` folded in. -/
  merge : W → W → W
  /-- For `Order.ranked` and `Order.table`: lower starts first. -/
  rank : K → W → Nat
  /-- `covers k new j old`: a running or queued `old` of `j` (of `k`'s waiting slot) already asks everything `new` does,
  so `new` changes nothing (refs, read state, outbox; history: the same source and hole). -/
  covers : K → W → K → W → Bool := fun _ _ _ _ => false
  /-- Wants stay queued while their job runs and leave at its end (the chat list's and topic lists' holes); an unwanted
  key keeps a running backoff, and a fired timer forgets the failures of keys no longer wanted. -/
  keepWants : Bool := false
  /-- `sameSlot a b`: a running job of `a` makes `b` busy too (the topic lists: one page per peer; the outbox: one
  request per slot). -/
  sameSlot : K → K → Bool := fun _ _ => false
  /-- `sameWait a b`: `a`'s backoff, delay and failures are `b`'s too (the outbox: per slot, whatever the entry). -/
  sameWait : K → K → Bool := fun _ _ => false
  /-- Wants are interests: they stay queued through their job's start and end, and leave only by `withdraw` (history:
  a view's hole is asked again after its pause; a History-only rule, reported at phase A's gate). -/
  wantsPersist : Bool := false
  /-- `batch k w ready`: the keys whose ready wants one request for `k`'s `w` also carries, chosen at its start from the
  ready wants (oldest first; the counters: one forum's topic keys, or the chat keys of up to 100 peers; an exception the
  owner allowed at phase A's gate). The request carries those keys' ready wants, in the ready order. -/
  batch : K → W → List (Queued K W) → List K := fun _ _ _ => []

/-- A running job's stage: its request (0) and the domain's later stages, or its commit, which is never cancelled. -/
inductive Stage where
  | at (n : Nat)
  | committing
  deriving DecidableEq, Repr, Inhabited

/-- What the domain makes of an answer, a stage's result or a commit's result. -/
inductive Outcome (W : Type) where
  /-- The job moves to stage `n` under a fresh token, keeping its slot. -/
  | next (n : Nat)
  /-- The job moves to its commit under a fresh token, keeping its slot. -/
  | commit
  /-- Success: the job ends, its key's failures are forgotten. -/
  | done
  /-- The job ends and its want (or `want`, which replaces it) goes back to be asked again, its key's failures
  forgotten unless `keepFailures` (refs' `tooOld`; the read state's validation that finds the server behind). -/
  | again (want : Option W) (keepFailures : Bool)
  /-- A transient failure: the key backs off `retryDelay (failures + 1)` and the want goes back (`Policy.requeue`). -/
  | transient
  /-- A definite answer: `Policy.onDefinite`. -/
  | definite
  deriving DecidableEq, Repr, Inhabited

inductive Input (K W : Type) where
  | want (k : K) (w : W)
  | unwant (k : K)
  /-- The result of the job holding `t` at `stage`. -/
  | answered (t : Token) (stage : Stage) (o : Outcome W)
  | timerFired (t : Token)
  | hold (c : Class) (on : Bool)
  /-- A domain timer for `k` (a period, a re-ask): its fire is `Effect.fired`. -/
  | timer (k : K) (millis : Nat)
  /-- `k`'s queued want goes; nothing else changes (a key leaving the screen, a source of a hole withdrawn). -/
  | withdraw (k : K)
  /-- `k`'s slot is dropped: its running job cancelled unless it commits, its backoffs forgotten (not a cooldown):
  history's chat key that no source wants any more (a History-only rule, reported at phase A's gate). -/
  | dropSlot (k : K)
  /-- `k`'s cooldown ends now (history: a new opener want, a cleared peer). -/
  | clearCooldown (k : K)
  deriving DecidableEq, Repr

inductive Effect (K W : Type) where
  /-- A job's request: its key's want, and the other wants it carries (a batch). -/
  | send (t : Token) (k : K) (w : W) (others : List (Queued K W))
  | advanced (old new : Token) (k : K)
  | cancel (t : Token)
  | startTimer (t : Token) (millis : Nat)
  | ended (k : K) (w : W) (o : Outcome W)
  /-- A domain timer fired. -/
  | fired (t : Token) (k : K)
  deriving DecidableEq, Repr

structure Running (K W : Type) where
  token : Token
  key : K
  want : W
  /-- The other wants its request carries (a batch). -/
  others : List (Queued K W) := []
  failures : Nat
  stage : Stage
  /-- Past its lease: still running, no longer counted toward its group's limit. -/
  expired : Bool
  deriving DecidableEq, Repr

structure Waiting (K : Type) where
  key : K
  timer : Option Token
  failures : Nat
  /-- A cooldown after a job's end, not a backoff. -/
  cooldown : Bool := false
  deriving DecidableEq, Repr

structure State (K W : Type) where
  /-- The queued wants, oldest first; each key once. -/
  queue : List (Queued K W)
  running : List (Running K W)
  waiting : List (Waiting K)
  /-- The domain timers on their way. -/
  timers : List (Token × K)
  held : List Class
  nextToken : Nat
  deriving DecidableEq, Repr

structure Stepped (K W : Type) where
  state : State K W
  effects : Array (Effect K W)
  deriving DecidableEq, Repr

variable {K W : Type} [DecidableEq K]

def initial : State K W := { queue := [], running := [], waiting := [], timers := [], held := [], nextToken := 0 }

def Stepped.none (s : State K W) : Stepped K W := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped K W) (next : State K W → Stepped K W) : Stepped K W :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

def State.token (s : State K W) : Token := ⟨s.nextToken⟩

def State.queued (s : State K W) (k : K) : Bool := s.queue.any (·.key == k)

def State.isHeld (s : State K W) (c : Class) : Bool := s.held.contains c

section
variable (spec : Spec K W)

def policyOf (q : Queued K W) : Policy := spec.policy q.key q.want

def runningPolicy (r : Running K W) : Policy := spec.policy r.key r.want

/-- `a` and `b` share their waiting record. -/
def sameWait (a b : K) : Bool := a == b || spec.sameWait a b

/-- A job runs for `k`, or for a key of its slot. -/
def State.busy (s : State K W) (k : K) : Bool :=
  s.running.any fun r => r.key == k || spec.sameSlot r.key k || r.others.any (·.key == k)

def State.backingOff (s : State K W) (k : K) : Bool := s.waiting.any fun w => sameWait spec w.key k && w.timer.isSome

def State.failuresOf (s : State K W) (k : K) : Nat :=
  ((s.waiting.find? fun w => sameWait spec w.key k).map (·.failures)).getD 0

/-- The waiting records but `k`'s. -/
def State.waitingBut (s : State K W) (k : K) : List (Waiting K) := s.waiting.filter fun w => !sameWait spec w.key k

/-- The running jobs of group `g` that count toward its limit. -/
def State.inFlight (s : State K W) (g : Nat) : Nat :=
  (s.running.filter fun r => !r.expired && (runningPolicy spec r).group == g).length

/-- The job's wants (its key's, then the others it carries). -/
def Running.members (r : Running K W) : List (Queued K W) := { key := r.key, want := r.want } :: r.others

/-- A want of group `g` that is not `idleOnly` is queued or running (a running job's every want counts). -/
def State.foreground (s : State K W) (g : Nat) : Bool :=
  s.queue.any (fun q => (policyOf spec q).group == g && !(policyOf spec q).idleOnly) ||
    s.running.any fun r => r.members.any fun m => (policyOf spec m).group == g && !(policyOf spec m).idleOnly

def State.ready (s : State K W) (q : Queued K W) : Bool :=
  let p := policyOf spec q
  !s.backingOff spec q.key && !((p.perKey || spec.keepWants || spec.wantsPersist) && s.busy spec q.key) &&
    !s.isHeld p.cls &&
    decide (s.inFlight spec p.group < p.limit) && (!p.idleOnly || !s.foreground spec p.group)

/-- The best of `cands` (oldest first) under `o`. -/
def pick (o : Order) : List (Queued K W) → Option (Queued K W)
  | [] => none
  | q :: rest =>
    match pick o rest with
    | none => some q
    | some b =>
      match o with
      | .oldestFirst => some q
      | .newestFirst => some b
      | .table => if spec.rank b.key b.want < spec.rank q.key q.want then some b else some q
      | .ranked => if spec.rank b.key b.want ≤ spec.rank q.key q.want then some b else some q

/-- The want to start next: the best ready want, by the order of the oldest ready one's policy (groups bound how many
run, not who goes first). -/
def State.nextWant (s : State K W) : Option (Queued K W) :=
  let ready := s.queue.filter (s.ready spec)
  match ready with
  | [] => none
  | q :: _ => pick spec (policyOf spec q).order ready

/-- `q` starts: its want leaves the queue (unless wants are kept), a job runs with its slot's failures, its send goes
out (with its lease). -/
def State.started (s : State K W) (q : Queued K W) : Stepped K W :=
  let p := policyOf spec q
  let ready := s.queue.filter (s.ready spec)
  let chosen := spec.batch q.key q.want ready
  let others := ready.filter fun v => v.key != q.key && chosen.contains v.key
  let failures := others.foldl (fun n m => max n (s.failuresOf spec m.key)) (s.failuresOf spec q.key)
  let job : Running K W :=
    { token := s.token, key := q.key, want := q.want, others, failures, stage := .at 0, expired := false }
  let lease : Array (Effect K W) := match p.lease with
    | some millis => #[.startTimer s.token millis]
    | none => #[]
  { state := { s with nextToken := s.nextToken + 1,
                      queue := if spec.keepWants || spec.wantsPersist then s.queue
                        else s.queue.filter fun v => v.key != q.key && !others.any (·.key == v.key),
                      running := s.running ++ [job] },
    effects := #[.send s.token q.key q.want others] ++ lease }

def State.startAll (s : State K W) : Nat → Stepped K W
  | 0 => Stepped.none s
  | fuel + 1 =>
    match s.nextWant spec with
    | some q => (s.started spec q).andThen fun s' => s'.startAll fuel
    | none => Stepped.none s

/-- Every ready want starts that a free slot allows. -/
def State.start (s : State K W) : Stepped K W := s.startAll spec s.queue.length

/-- `w` among the queued wants: merged into its key's, which keeps its place, or put `last` (else first). -/
def putBack (queue : List (Queued K W)) (q : Queued K W) (last : Bool) : List (Queued K W) :=
  if queue.any (·.key == q.key) then
    queue.map fun v => if v.key == q.key then { v with want := spec.merge v.want q.want } else v
  else if last then queue ++ [q] else q :: queue

/-- The job's wants back in the queue. `keep`, "the want never left", holds only where the spec keeps its wants; where it
does not, the want left at its start and goes back as `back` (else nothing would ask it again). -/
def State.requeue (s : State K W) (r : Running K W) : State K W :=
  match (runningPolicy spec r).requeue with
  | .keep =>
    if spec.keepWants || spec.wantsPersist then s
    else { s with queue := r.members.foldl (fun queue q => putBack spec queue q true) s.queue }
  | .front => { s with queue := r.members.foldl (fun queue q => putBack spec queue q false) s.queue }
  | .back | .backIfShown => { s with queue := r.members.foldl (fun queue q => putBack spec queue q true) s.queue }

/-- The waiting records but those of `r`'s wants. -/
def State.waitingButJob (s : State K W) (r : Running K W) : List (Waiting K) :=
  s.waiting.filter fun w => !r.members.any fun m => sameWait spec w.key m.key

/-- A running or queued want of `k`'s waiting slot already asks everything `w` does. -/
def State.covered (s : State K W) (k : K) (w : W) : Bool :=
  s.running.any (fun r => sameWait spec r.key k && spec.covers k w r.key r.want) ||
    s.queue.any fun v => sameWait spec v.key k && spec.covers k w v.key v.want

/-- `w` queued for `k`: merged into its key's queued want (which keeps its place, or under `newestFirst` moves to the
newest: "the most recently changed first"), or queued last; a delayed policy's first want of its slot waits on a
timer. -/
def State.enqueue (s : State K W) (k : K) (w : W) : Stepped K W :=
  let q : Queued K W := { key := k, want := w }
  let p := policyOf spec q
  let wasQueued := s.queued k
  let slotQueued := s.queue.any fun v => sameWait spec v.key k
  let merged := match p.order with
    | .newestFirst =>
      (s.queue.filter (·.key != k)) ++ (s.queue.filter (·.key == k)).map fun v => { v with want := spec.merge w v.want }
    | _ => s.queue.map fun v => if v.key == k then { v with want := spec.merge w v.want } else v
  let s' := { s with queue := if wasQueued then merged else s.queue ++ [q] }
  if 0 < p.delay && !slotQueued && !s.backingOff spec k then
    let waiting := { key := k, timer := some s'.token, failures := s.failuresOf spec k : Waiting K } :: s'.waitingBut spec k
    { state := { s' with nextToken := s'.nextToken + 1, waiting }, effects := #[.startTimer s'.token p.delay] }
  else Stepped.none s'

/-- The running job of `k`'s slot a newer want supersedes (`onSupersede`), or a better-ranked want of another waiting
slot preempts (`preemptBelow`), where its policy says so; never a commit. -/
def State.superseding (s : State K W) (k : K) (w : W) : Option (Running K W) :=
  match (policyOf spec { key := k, want := w }).cancel with
  | .onSupersede => s.running.find? fun r => (r.key == k || spec.sameSlot r.key k) && r.stage != .committing
  | .preemptBelow => s.running.find? fun r =>
      (r.key == k || spec.sameSlot r.key k) && !sameWait spec r.key k && decide (spec.rank k w < spec.rank r.key r.want) &&
        r.stage != .committing
  | _ => none

def State.drop (s : State K W) (t : Token) : State K W := { s with running := s.running.filter (·.token != t) }

/-- A new want: nothing when a running or queued want of its key covers it; a superseded request is cancelled first
and its want folded into the new one; then queued. -/
def State.onWant (s : State K W) (k : K) (w : W) : Stepped K W :=
  if s.covered spec k w then Stepped.none s
  else
    let preempts := (policyOf spec { key := k, want := w }).cancel == .preemptBelow
    match s.superseding spec k w with
    | some r =>
      let cancelled : Stepped K W := { state := s.drop r.token, effects := #[.cancel r.token] }
      cancelled.andThen fun s' => s'.enqueue spec k (if preempts then w else spec.merge w r.want)
    | none => s.enqueue spec k w

/-- A key no longer wanted: its queued want and its backoff go (a running backoff stays where wants are kept); its
running job is cancelled unless it commits or the policy never cancels. -/
def State.onUnwant (s : State K W) (k : K) : Stepped K W :=
  let s := { s with queue := s.queue.filter (·.key != k),
                    waiting := s.waiting.filter fun w => !sameWait spec w.key k || (spec.keepWants && w.timer.isSome) }
  match s.running.find? (·.key == k) with
  | some r =>
    match r.stage, (runningPolicy spec r).cancel with
    | .committing, _ => Stepped.none s
    | _, .never => Stepped.none s
    | _, _ => { state := s.drop r.token, effects := #[.cancel r.token] }
  | none => Stepped.none s

/-- The job moves to `stage` under a fresh token. -/
def State.advance (s : State K W) (r : Running K W) (stage : Stage) : Stepped K W :=
  { state := { s with nextToken := s.nextToken + 1,
                      running := s.running.map fun g => if g.token == r.token then { g with token := s.token, stage }
                        else g },
    effects := #[.advanced r.token s.token r.key] }

/-- The job ends: its slot's failures are forgotten (a timer it waits on stays), and where wants are kept until done
its want goes; with a cooldown, the slot waits it out. -/
def State.finish (s : State K W) (r : Running K W) (o : Outcome W) : Stepped K W :=
  let queue := if spec.keepWants && !spec.wantsPersist then s.queue.filter (fun v => !r.members.any (·.key == v.key))
    else s.queue
  match (runningPolicy spec r).cooldown with
  | some millis =>
    let s := s.drop r.token
    let waiting := { key := r.key, timer := some s.token, failures := 0, cooldown := true : Waiting K } ::
      s.waitingBut spec r.key
    { state := { s with nextToken := s.nextToken + 1, waiting, queue },
      effects := #[.ended r.key r.want o, .startTimer s.token millis] }
  | none =>
    { state := { s.drop r.token with
                   waiting := s.waiting.filter fun w => !r.members.any (fun m => sameWait spec w.key m.key) || w.timer.isSome,
                   queue },
      effects := #[.ended r.key r.want o] }

/-- A transient failure: the slot backs off with the account's curve, the want goes back, the slot is free. -/
def State.backOff (s : State K W) (r : Running K W) : Stepped K W :=
  let failures := r.failures + 1
  let s := (s.drop r.token).requeue spec r
  let waiting := r.members.map (fun m => ({ key := m.key, timer := some s.token, failures } : Waiting K)) ++
    s.waitingButJob spec r
  { state := { s with nextToken := s.nextToken + 1, waiting },
    effects := #[.startTimer s.token (Account.retryDelay failures)] }

/-- The job ends and its want (or its replacement) is asked again; its slot's failures are forgotten unless kept. -/
def State.again (s : State K W) (r : Running K W) (want : Option W) (keepFailures : Bool) : Stepped K W :=
  let r' := match want with
    | some w => { r with want := w }
    | none => r
  let s' := (s.drop r.token).requeue spec r'
  Stepped.none (if keepFailures then s' else { s' with waiting := s.waitingButJob spec r })

def State.onDefinite (s : State K W) (r : Running K W) : Stepped K W :=
  match (runningPolicy spec r).onDefinite with
  | .reject | .rejectAndEnd => s.finish spec r .definite
  | .retry => s.backOff spec r
  | .pause millis =>
    let s := s.drop r.token
    let waiting := { key := r.key, timer := some s.token, failures := 0 : Waiting K } :: s.waitingBut spec r.key
    { state := { s with nextToken := s.nextToken + 1, waiting },
      effects := #[.ended r.key r.want .definite, .startTimer s.token millis] }

def State.onOutcome (s : State K W) (r : Running K W) : Outcome W → Stepped K W
  | .next n => s.advance r (.at n)
  | .commit => s.advance r .committing
  | .done => s.finish spec r .done
  | .again want keepFailures => s.again spec r want keepFailures
  | .transient => s.backOff spec r
  | .definite => s.onDefinite spec r

def State.onAnswered (s : State K W) (t : Token) (stage : Stage) (o : Outcome W) : Stepped K W :=
  match s.running.find? (·.token == t) with
  | some r => if r.stage == stage then s.onOutcome spec r o else Stepped.none s
  | none => Stepped.none s

/-- A backoff's or a delay's timer makes its slot ready; a domain timer comes back to the domain; a lease's frees its
job's slot; any other changes nothing. -/
def State.onTimerFired (s : State K W) (t : Token) : Stepped K W :=
  if s.waiting.any (·.timer == some t) then
    let cleared := (s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w).filter
      fun w => !(w.cooldown && w.timer.isNone)
    let waiting := if spec.keepWants then cleared.filter fun w => w.timer.isSome || s.queued w.key else cleared
    Stepped.none { s with waiting }
  else
    match s.timers.find? (·.1 == t) with
    | some e => { state := { s with timers := s.timers.filter (·.1 != t) }, effects := #[.fired t e.2] }
    | none =>
      if s.running.any (fun r => r.token == t && !r.expired && (runningPolicy spec r).lease.isSome) then
        Stepped.none { s with running := s.running.map fun r => if r.token == t then { r with expired := true } else r }
      else Stepped.none s

def State.onHold (s : State K W) (c : Class) (on : Bool) : Stepped K W :=
  if on then Stepped.none { s with held := if s.held.contains c then s.held else s.held ++ [c] }
  else Stepped.none { s with held := s.held.filter (· != c) }

def State.onDropSlot (s : State K W) (k : K) : Stepped K W :=
  let inSlot (j : K) : Bool := j == k || spec.sameSlot j k || spec.sameSlot k j
  let s := { s with waiting := s.waiting.filter fun w => !inSlot w.key || w.cooldown }
  match s.running.find? (fun r => inSlot r.key) with
  | some r =>
    match r.stage, (runningPolicy spec r).cancel with
    | .committing, _ => Stepped.none s
    | _, .never => Stepped.none s
    | _, _ => { state := s.drop r.token, effects := #[.cancel r.token] }
  | none => Stepped.none s

def State.onTimer (s : State K W) (k : K) (millis : Nat) : Stepped K W :=
  { state := { s with nextToken := s.nextToken + 1, timers := s.timers ++ [(s.token, k)] },
    effects := #[.startTimer s.token millis] }

/-- An input's change, before the free slots fill. -/
def State.apply (s : State K W) : Input K W → Stepped K W
  | .want k w => s.onWant spec k w
  | .unwant k => s.onUnwant spec k
  | .answered t stage o => s.onAnswered spec t stage o
  | .timerFired t => s.onTimerFired spec t
  | .hold c on => s.onHold c on
  | .timer k millis => s.onTimer k millis
  | .withdraw k => Stepped.none { s with queue := s.queue.filter (·.key != k) }
  | .dropSlot k => s.onDropSlot spec k
  | .clearCooldown k => Stepped.none { s with waiting := s.waiting.filter fun w => !(sameWait spec w.key k && w.cooldown) }

def State.step (s : State K W) (i : Input K W) : Stepped K W := (s.apply spec i).andThen (State.start spec)

/-- Several inputs, then one start (an outbox slot's removal, a batch of arrivals). -/
def State.stepAll (s : State K W) (inputs : List (Input K W)) : Stepped K W :=
  (inputs.foldl (fun acc i => acc.andThen (·.apply spec i)) (Stepped.none s)).andThen (State.start spec)

end

end SyncCore.Sched

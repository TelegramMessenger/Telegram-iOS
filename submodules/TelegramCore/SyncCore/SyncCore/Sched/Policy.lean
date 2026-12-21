/-!
The scheduler's policy as data (the one two-way sync machine, spec `2026-11-27-two-way-sync-machine-design.md` §5.1):
what every queue of today's machines decides by its own code (its limit, its order, what a failure does, what a
definite answer does, when a running request is cancelled, the pre-send delay, the lease) is a value of these types.
Phase A: no domain uses the scheduler yet.
-/

namespace SyncCore.Sched

/-- Who may be held, and what goes first (spec §5.1's table). -/
inductive Class where
  | catchUp
  | visible
  | edit
  | refs
  | background
  | pull
  deriving DecidableEq, Repr, Inhabited

/-- Which ready want of a group starts first. -/
inductive Order where
  /-- The most recent want first. -/
  | newestFirst
  /-- The oldest want first. -/
  | oldestFirst
  /-- The lowest rank first, the most recent on a tie (history's sources). -/
  | ranked
  /-- The lowest rank first, the oldest on a tie (a fixed table, as refresh's `Entry.all`). -/
  | table
  deriving DecidableEq, Repr, Inhabited

/-- Where a failed job's want goes back. -/
inductive Requeue where
  /-- The want never left the queue (a domain that keeps its wants while their job runs). -/
  | keep
  /-- Merged into its key's queued want, which keeps its place, else first. -/
  | front
  /-- Merged into its key's queued want, which keeps its place, else last. -/
  | back
  /-- As `back`, while the key is shown. The scheduler does not know what is shown: it requeues as `back`, and the domain
  withdraws what is not shown (the counters' adapter, phase F's `shown` trigger). -/
  | backIfShown
  deriving DecidableEq, Repr, Inhabited

/-- What a definite answer does to its job. -/
inductive OnDefinite where
  /-- The job ends; the domain records the refusal. -/
  | reject
  /-- The job ends and its key waits `millis` before it may start again. -/
  | pause (millis : Nat)
  /-- As a transient failure. -/
  | retry
  /-- The job ends, and its keys with it, until the domain wants them again. The scheduler ends the job as `reject`;
  ending the keys is the domain's (the counters' ended keys). -/
  | rejectAndEnd
  deriving DecidableEq, Repr, Inhabited

/-- When a running job that is not committing is cancelled. -/
inductive CancelRule where
  | never
  /-- When its key is no longer wanted. `graceMillis` is not read by the scheduler: the host keeps today's grace (history's
  1 s) before it sends the `unwant`. -/
  | onUnwant (graceMillis : Nat)
  /-- When a newer want of its key supersedes it. -/
  | onSupersede
  /-- When a better-ranked want of its key arrives. -/
  | preemptBelow
  deriving DecidableEq, Repr, Inhabited

/-- A re-ask ladder: the waits while a key is shown and unsatisfied, and the confirmed time that resets it. -/
structure Ladder where
  steps : List Nat
  settleMillis : Nat
  deriving DecidableEq, Repr, Inhabited

/-- One job's policy (spec §5.1). Slots are per `group`; `limit` counts the group's running jobs within their lease. -/
structure Policy where
  cls : Class
  group : Nat
  limit : Nat
  perKey : Bool
  order : Order
  requeue : Requeue
  onDefinite : OnDefinite
  cancel : CancelRule
  /-- A new want waits this long before it may be sent (0: none). -/
  delay : Nat
  /-- Arrival batching: a quiet wait and its cap. Not read by the scheduler: a trigger of the domain (phase F; the
  counters' adapter runs it on domain timers, `Input.timer`). -/
  settle : Option (Nat × Nat)
  /-- After this long a running job no longer counts toward its group's limit; it keeps running. -/
  lease : Option Nat
  /-- A re-ask ladder. Not read by the scheduler: a trigger of the domain, as `settle`. -/
  reask : Option Ladder
  /-- A period. Not read by the scheduler: a trigger of the domain, as `settle` (refresh's adapter). -/
  period : Option Nat
  /-- Starts only while no job of another kind in its group is queued or running (the outbox's background tags; an
  exception the owner allowed at phase A's gate, 2026-11-27). -/
  idleOnly : Bool := false
  /-- After its job ends (done or definite), the key's slot waits this long before it may start again (history's 20 s
  pause; an exception the owner allowed at phase A's gate, 2026-11-27). -/
  cooldown : Option Nat := none
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Sched

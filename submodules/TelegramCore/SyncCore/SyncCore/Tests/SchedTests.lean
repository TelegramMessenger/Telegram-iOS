import SyncCore.Sched.Step

/-! `SyncCore.Sched.State.step`, the generic scheduler of the one machine (phase A, spec §5.1), on a refs-shaped
policy and its variants. Keys and wants are `Nat`; a want merges by `max`. A failing `#guard` fails the build of
`SyncCoreLeanTests`. -/

open SyncCore SyncCore.Sched

namespace SyncCore.Tests.SchedTests

def t (n : Nat) : Token := ⟨n⟩

/-- Refs' row (spec §2.2): three at once, one per key, the oldest first, a failed want merged back or last, a definite
answer rejected, an unwanted key's request cancelled. -/
def refsPolicy : Policy :=
  { cls := .refs, group := 0, limit := 3, perKey := true, order := .oldestFirst, requeue := .back,
    onDefinite := .reject, cancel := .onUnwant 0, delay := 0, settle := none, lease := none, reask := none,
    period := none }

def spec (p : Policy) : Spec Nat Nat := { policy := fun _ _ => p, merge := fun n o => max n o, rank := fun _ _ => 0 }

def run (p : Policy) (s : State Nat Nat) (inputs : List (Input Nat Nat)) : Stepped Nat Nat :=
  inputs.foldl (fun acc i => acc.andThen fun st => st.step (spec p) i) (Stepped.none s)

-- At most `limit` at once, the oldest first.
def four := run refsPolicy initial [.want 1 0, .want 2 0, .want 3 0, .want 4 0]
#guard four.effects == #[.send (t 0) 1 0 [], .send (t 1) 2 0 [], .send (t 2) 3 0 []]

-- A transient failure backs off with the account's curve (`retryDelay 1 = 200`) and frees the slot.
def failed := run refsPolicy four.state [.answered (t 1) (.at 0) .transient]
#guard failed.effects == #[.startTimer (t 3) 200, .send (t 4) 4 0 []]

-- An answer that commits moves the job to its commit under a fresh token; it keeps its slot.
def committing := run refsPolicy failed.state [.answered (t 0) (.at 0) .commit]
#guard committing.effects == #[.advanced (t 0) (t 5) 1]

-- A committing job is never cancelled.
#guard (run refsPolicy committing.state [.unwant 1]).effects == #[]
#guard (run refsPolicy committing.state [.unwant 1]).state.running.any (·.token == t 5)

-- A token no job holds, or an input for another stage of the job, changes nothing.
#guard (committing.state.step (spec refsPolicy) (.answered (t 99) (.at 0) .done)).state == committing.state
#guard (committing.state.step (spec refsPolicy) (.answered (t 99) (.at 0) .done)).effects == #[]
#guard (committing.state.step (spec refsPolicy) (.answered (t 5) (.at 0) .done)).state == committing.state
#guard (committing.state.step (spec refsPolicy) (.answered (t 0) .committing .done)).state == committing.state

-- A held class starts nothing; the release starts what waited. Another class's hold does not stop it.
def held := run refsPolicy initial [.hold .refs true, .want 5 0]
#guard held.effects == #[]
#guard (run refsPolicy held.state [.hold .refs false]).effects == #[.send (t 0) 5 0 []]
#guard (run refsPolicy initial [.hold .pull true, .want 5 0]).effects == #[.send (t 0) 5 0 []]

-- A definite answer under `reject` ends the job, and the slot goes to the next want.
#guard (run refsPolicy four.state [.answered (t 2) (.at 0) .definite]).effects == #[.ended 3 0 .definite, .send (t 3) 4 0 []]

-- The backoff's timer makes the key ready; it starts once a slot is free, with its failures; a second fire of the
-- same timer changes nothing; the next failure waits longer.
def retried := run refsPolicy failed.state [.answered (t 2) (.at 0) .done, .timerFired (t 3)]
#guard retried.effects == #[.ended 3 0 .done, .send (t 5) 2 0 []]
#guard retried.state.running.any fun r => r.key == 2 && r.failures == 1
#guard (retried.state.step (spec refsPolicy) (.timerFired (t 3))).state == retried.state
#guard (retried.state.step (spec refsPolicy) (.timerFired (t 3))).effects == #[]
#guard (run refsPolicy retried.state [.answered (t 5) (.at 0) .transient]).effects == #[.startTimer (t 6) 400]

-- A failed want merges back into its key's queued want, which keeps its place, or goes last.
#guard (run refsPolicy four.state [.want 4 7, .answered (t 1) (.at 0) .transient]).effects ==
  #[.startTimer (t 3) 200, .send (t 4) 4 7 []]

-- A want of a running key waits for its key, then starts.
#guard (run refsPolicy initial [.want 1 0, .want 1 5]).effects == #[.send (t 0) 1 0 []]
#guard (run refsPolicy initial [.want 1 0, .want 1 5, .answered (t 0) (.at 0) .done]).effects ==
  #[.send (t 0) 1 0 [], .ended 1 0 .done, .send (t 1) 1 5 []]
-- With the slots full it waits its turn: the oldest want goes first.
#guard (run refsPolicy four.state [.want 1 5, .answered (t 0) (.at 0) .done]).effects == #[.ended 1 0 .done, .send (t 3) 4 0 []]

-- An unwanted key's running request is cancelled and its slot given on.
#guard (run refsPolicy four.state [.unwant 2]).effects == #[.cancel (t 1), .send (t 3) 4 0 []]

-- A lease (refresh's, Part 4e): a send starts a timer under its own token; its fire frees the slot without ending the
-- request, whose answer is still taken.
def leasePolicy : Policy := { refsPolicy with cls := .pull, limit := 4, lease := some 30000 }
def leased := run leasePolicy initial [.want 1 0, .want 2 0, .want 3 0, .want 4 0, .want 5 0]
#guard leased.effects == #[.send (t 0) 1 0 [], .startTimer (t 0) 30000, .send (t 1) 2 0 [], .startTimer (t 1) 30000,
  .send (t 2) 3 0 [], .startTimer (t 2) 30000, .send (t 3) 4 0 [], .startTimer (t 3) 30000]
def expired := run leasePolicy leased.state [.timerFired (t 0)]
#guard expired.effects == #[.send (t 4) 5 0 [], .startTimer (t 4) 30000]
#guard expired.state.running.any fun r => r.key == 1 && r.expired
#guard (run leasePolicy expired.state [.answered (t 0) (.at 0) .done]).effects == #[.ended 1 0 .done]

-- A pre-send delay (the outbox's 2 s for pins and drafts): a new want waits on a timer before it is sent.
def delayPolicy : Policy := { refsPolicy with delay := 2000 }
#guard (run delayPolicy initial [.want 1 0]).effects == #[.startTimer (t 0) 2000]
#guard (run delayPolicy initial [.want 1 0, .timerFired (t 0)]).effects == #[.startTimer (t 0) 2000, .send (t 1) 1 0 []]

-- A failed want goes back even under `requeue := .keep` where the spec keeps no wants: it left the queue at its start,
-- so nothing would ask it again (the final review's I1).
def keepPolicy : Policy := { refsPolicy with requeue := .keep }
#guard (run keepPolicy initial [.want 1 0, .answered (t 0) (.at 0) .transient, .timerFired (t 1)]).effects ==
  #[.send (t 0) 1 0 [], .startTimer (t 1) 200, .send (t 2) 1 0 []]

-- Where wants are kept until done, a batched job's end removes every want it carried, not only its own key's: the
-- others are answered too, so nothing asks them again (`sched_bounded`'s measure counts on it).
def keptBatchSpec : Spec Nat Nat :=
  { spec refsPolicy with keepWants := true, batch := fun k _ _ => if k == 1 then [2] else [] }
def keptBatch : Stepped Nat Nat :=
  [.hold .refs true, .want 1 0, .want 2 0, .hold .refs false, .answered (t 0) (.at 0) .done].foldl
    (fun acc i => acc.andThen fun st => st.step keptBatchSpec i) (Stepped.none initial)
#guard keptBatch.state.queue.isEmpty
#guard keptBatch.state.running.isEmpty

end SyncCore.Tests.SchedTests

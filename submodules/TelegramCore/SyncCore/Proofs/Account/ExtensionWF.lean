import Proofs.Account.Step

/-! The extension's step keeps the machine's structural facts: only the head runs (`wf_stepExtension`) and every
token it emits is fresh (`freshFrom_stepExtension`), row by row as `Step.lean` does for the app's step. -/

namespace Proofs

open SyncCore SyncCore.Account

variable {H : Type}

theorem freshFrom_extensionEnd (s : State H) : FreshFrom s.nextToken s.extensionEnd :=
  (freshFrom_finish_start { s.pop with resets := 0 } #[]).of_eq rfl

theorem wf_extensionEnd (s : State H) (h : WF s) : WF s.extensionEnd.state :=
  wf_finish_start { s.pop with resets := 0 } #[] (wf_pop s h)

theorem freshFrom_extensionOnPollInputs (s : State H) (i : PollInputs) :
    FreshFrom s.nextToken (s.extensionOnPollInputs i) := by
  unfold State.extensionOnPollInputs
  split
  · split
    · exact (freshFrom_sendForHead _ _ _).of_eq rfl
    · exact (freshFrom_extensionEnd _).of_eq rfl
  · exact freshFrom_none s

theorem wf_extensionOnPollInputs (s : State H) (i : PollInputs) (h : WF s) : WF (s.extensionOnPollInputs i).state := by
  unfold State.extensionOnPollInputs
  split
  · split
    · exact wf_sendForHead _ _ _ h
    · exact wf_extensionEnd { s with stored := i.stored } h
  · exact h

theorem freshFrom_extensionOnDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat)
    (a : Answer H) : FreshFrom s.nextToken (s.extensionOnDifferenceAnswer basis limit f a) := by
  unfold State.extensionOnDifferenceAnswer
  split
  · exact freshFrom_extensionEnd s
  · split
    · exact freshFrom_commitForHead s _ _
    · split
      · exact freshFrom_extensionEnd s
      · exact freshFrom_retryForHead s _ _

theorem wf_extensionOnDifferenceAnswer (s : State H) (basis : AccountState) (limit : Option Nat) (f : Nat)
    (a : Answer H) (h : WF s) : WF (s.extensionOnDifferenceAnswer basis limit f a).state := by
  unfold State.extensionOnDifferenceAnswer
  split
  · exact wf_extensionEnd s h
  · split
    · exact wf_commitForHead s _ _ h
    · split
      · exact wf_extensionEnd s h
      · exact wf_retryForHead s _ _ h

theorem freshFrom_extensionOnAnswered (s : State H) (a : Answer H) : FreshFrom s.nextToken (s.extensionOnAnswered a) := by
  unfold State.extensionOnAnswered
  split
  · exact freshFrom_extensionOnDifferenceAnswer s _ _ _ _
  · exact freshFrom_onGetStateAnswer s _ _
  · exact freshFrom_none s

theorem wf_extensionOnAnswered (s : State H) (a : Answer H) (h : WF s) : WF (s.extensionOnAnswered a).state := by
  unfold State.extensionOnAnswered
  split
  · exact wf_extensionOnDifferenceAnswer s _ _ _ _ h
  · exact wf_onGetStateAnswer s _ _ h
  · exact h

theorem freshFrom_extensionOnCommitted (s : State H) (r : CommitResult H) :
    FreshFrom s.nextToken (s.extensionOnCommitted r) := by
  unfold State.extensionOnCommitted
  split
  · split
    · exact (freshFrom_start _).of_eq rfl
    · exact (freshFrom_extensionEnd _).of_eq rfl
  · exact (freshFrom_restart _ _).of_eq rfl
  · exact (freshFrom_restart _ _).of_eq rfl
  · exact freshFrom_onCommitted s _

theorem wf_extensionOnCommitted (s : State H) (r : CommitResult H) (h : WF s) : WF (s.extensionOnCommitted r).state := by
  unfold State.extensionOnCommitted
  split
  · split
    · exact wf_start _ (wf_pushFront_pop _ _ h)
    · exact wf_extensionEnd _ h
  · exact wf_restart _ _ (wf_pop s h)
  · exact wf_restart _ _ (wf_pop s h)
  · exact wf_onCommitted s _ h

theorem freshFrom_stepExtension (s : State H) (i : Input H) : FreshFrom s.nextToken (s.stepExtension i) := by
  unfold State.stepExtension
  split
  · split
    · exact freshFrom_extensionOnPollInputs s _
    · exact freshFrom_none s
  · split
    · exact freshFrom_extensionOnAnswered s _
    · exact freshFrom_none s
  · split
    · exact freshFrom_extensionOnCommitted s _
    · exact freshFrom_none s
  · exact freshFrom_step s _

theorem wf_stepExtension (s : State H) (i : Input H) (h : WF s) : WF (s.stepExtension i).state := by
  unfold State.stepExtension
  split
  · split
    · exact wf_extensionOnPollInputs s _ h
    · exact h
  · split
    · exact wf_extensionOnAnswered s _ h
    · exact h
  · split
    · exact wf_extensionOnCommitted s _ h
    · exact h
  · exact wf_step s _ h

end Proofs

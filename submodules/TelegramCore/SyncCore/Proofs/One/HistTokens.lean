import Proofs.One.HistEntries

/-!
The tokens of the requests history's machine sends (phase C4b.3b-2): a step sends with tokens it takes fresh, one after
another, so no two of its requests share a token, and none shares one with what was in flight before it (every token in
flight is below the state's next).
-/

namespace Model

open SyncCore SyncCore.History

/-- The tokens of the sends among `L`, in order. -/
def sendToks (L : List (History.Effect Token)) : List Nat :=
  L.filterMap fun x => match x with
    | .send t _ _ => some t.n
    | _ => none

/-- A step's sends, from a state whose next token was `N`: fresh, rising tokens. -/
structure SendFresh (N : Nat) (r : HStepped) : Prop where
  le : N ≤ r.state.nextToken
  range : ∀ n ∈ sendToks r.effects.toList, N ≤ n ∧ n < r.state.nextToken
  sorted : (sendToks r.effects.toList).Pairwise (· < ·)

theorem sendToks_append (L M : List (History.Effect Token)) : sendToks (L ++ M) = sendToks L ++ sendToks M := by
  simp [sendToks, List.filterMap_append]

theorem mem_sendToks {L : List (History.Effect Token)} {t : Token} {e : Entry} {b : Bounds}
    (h : History.Effect.send t e b ∈ L) : t.n ∈ sendToks L :=
  List.mem_filterMap.mpr ⟨_, h, rfl⟩

theorem SendFresh.mono {N N' : Nat} {r : HStepped} (h : SendFresh N r) (hle : N' ≤ N) : SendFresh N' r :=
  ⟨Nat.le_trans hle h.le, fun n hn => ⟨Nat.le_trans hle (h.range n hn).1, (h.range n hn).2⟩, h.sorted⟩

theorem sendFresh_quiet {N : Nat} {r : HStepped} (hle : N ≤ r.state.nextToken) (hs : sendToks r.effects.toList = []) :
    SendFresh N r := ⟨hle, fun n hn => by simp [hs] at hn, hs ▸ .nil⟩

theorem sendFresh_none (s : HState) : SendFresh s.nextToken (Stepped.none s) :=
  sendFresh_quiet (Nat.le_refl _) rfl

theorem sendFresh_none' {N : Nat} (s : HState) (h : N ≤ s.nextToken) : SendFresh N (Stepped.none s) :=
  (sendFresh_none s).mono h

theorem SendFresh.andThen {N : Nat} {st : HStepped} (h : SendFresh N st) {g : HState → HStepped}
    (hg : SendFresh st.state.nextToken (g st.state)) : SendFresh N (st.andThen g) := by
  refine ⟨Nat.le_trans h.le hg.le, fun n hn => ?_, ?_⟩
  · simp only [Stepped.andThen, Array.toList_append, sendToks_append, List.mem_append] at hn
    rcases hn with hn | hn
    · exact ⟨(h.range n hn).1, Nat.lt_of_lt_of_le (h.range n hn).2 hg.le⟩
    · exact ⟨Nat.le_trans h.le (hg.range n hn).1, (hg.range n hn).2⟩
  · simp only [Stepped.andThen, Array.toList_append, sendToks_append]
    refine List.pairwise_append.mpr ⟨h.sorted, hg.sorted, fun a ha b hb => ?_⟩
    exact Nat.lt_of_lt_of_le (h.range a ha).2 (hg.range b hb).1

theorem sendFresh_startOne {s : HState} {st : HStepped} (hs : s.startOne = some st) : SendFresh s.nextToken st := by
  unfold State.startOne at hs
  cases hn : s.next with
  | none => rw [hn] at hs; cases hs
  | some x =>
    rw [hn] at hs
    obtain ⟨src, e⟩ := x
    simp only [Option.map_some] at hs
    cases hs
    refine ⟨Nat.le_succ _, fun n hn => ?_, ?_⟩
    · simp [sendToks, State.token] at hn; subst hn; exact ⟨Nat.le_refl _, Nat.lt_succ_self _⟩
    · simp [sendToks]

theorem sendFresh_startAll : ∀ (n : Nat) (s : HState), SendFresh s.nextToken (s.startAll n)
  | 0, s => by unfold State.startAll; exact sendFresh_none s
  | n + 1, s => by
    unfold State.startAll
    cases hs : s.startOne with
    | none => exact sendFresh_none s
    | some st => exact (sendFresh_startOne hs).andThen (sendFresh_startAll n _)

theorem sendFresh_start (s : HState) : SendFresh s.nextToken s.start := sendFresh_startAll _ s

theorem sendFresh_start' {N : Nat} (s : HState) (h : N ≤ s.nextToken) : SendFresh N s.start := (sendFresh_start s).mono h

theorem sendFresh_preempt (s : HState) (src : Source) (e : Entry) : SendFresh s.nextToken (s.preempt src e) := by
  unfold State.preempt
  split
  · exact sendFresh_quiet (Nat.le_refl _) (by simp [sendToks])
  · exact sendFresh_none s

theorem sendFresh_then_start {N : Nat} {st : HStepped} (h : SendFresh N st) : SendFresh N (st.andThen State.start) :=
  h.andThen (sendFresh_start _)

theorem sendFresh_onWanted (s : HState) (src : Source) (e : Entry) : SendFresh s.nextToken (s.onWanted src e) := by
  unfold State.onWanted
  split
  · exact sendFresh_none s
  · split
    · exact sendFresh_then_start (sendFresh_preempt
        ({ s with wanted := (src, e) :: s.wanted, paused := s.paused.filter (·.1 != e) } : HState) src e)
    · exact sendFresh_then_start (sendFresh_preempt ({ s with wanted := (src, e) :: s.wanted } : HState) src e)

theorem sendFresh_onUnwanted (s : HState) (src : Source) (e : Entry) : SendFresh s.nextToken (s.onUnwanted src e) := by
  unfold State.onUnwanted
  dsimp only
  split
  · exact sendFresh_none' _ (Nat.le_refl _)
  · split
    · split
      · exact sendFresh_none' _ (Nat.le_refl _)
      · exact sendFresh_then_start (sendFresh_quiet (Nat.le_refl _) (by simp [sendToks]))
    · exact sendFresh_none' _ (Nat.le_refl _)

theorem sendFresh_endFill (s : HState) (f : Fill Token) : SendFresh s.nextToken (s.endFill f) := by
  unfold State.endFill
  exact sendFresh_then_start (sendFresh_quiet (Nat.le_succ _) (by simp [sendToks]))

theorem sendFresh_backOff (s : HState) (f : Fill Token) (n : Nat) : SendFresh s.nextToken (s.backOff f n) := by
  unfold State.backOff
  exact sendFresh_then_start (sendFresh_quiet (Nat.le_succ _) (by simp [sendToks]))

theorem sendFresh_afterPage (s : HState) (f : Fill Token) (c : Option Token) (closed : Nat × Nat) (ids : List Nat)
    (n : Nat) : SendFresh s.nextToken (s.afterPage f c closed ids n) := by
  unfold State.afterPage
  split <;> exact sendFresh_quiet (Nat.le_succ _) (by simp [sendToks])

theorem sendFresh_step (s : HState) (x : History.Input Token) : SendFresh s.nextToken (s.step x) := by
  cases x with
  | wanted src e => exact sendFresh_onWanted s src e
  | unwanted src e => exact sendFresh_onUnwanted s src e
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact sendFresh_start' _ (Nat.le_refl _)
    · split
      · exact sendFresh_start' _ (Nat.le_refl _)
      · exact sendFresh_none s
  | resetPeer peer => exact sendFresh_start' _ (Nat.le_refl _)
  | answered t a =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact sendFresh_none s
    | some f =>
      dsimp only
      cases f.stage with
      | request n =>
        dsimp only
        cases a with
        | page c ids total off inexact => exact sendFresh_afterPage s f _ _ _ _
        | notModified => exact sendFresh_afterPage s f _ _ _ _
        | failed err =>
          simp only [State.onAnswer]
          split
          · exact sendFresh_backOff s f _
          · exact sendFresh_endFill s f
        | unavailable => exact sendFresh_endFill s f
      | _ => exact sendFresh_none s
  | candidates t ids =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact sendFresh_none s
    | some f =>
      dsimp only
      cases f.stage with
      | reading c closed n =>
        dsimp only
        unfold State.onCandidates
        split <;> exact sendFresh_quiet (Nat.le_succ _) (by simp [sendToks])
      | _ => exact sendFresh_none s
  | confirmed t gone =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact sendFresh_none s
    | some f =>
      dsimp only
      cases f.stage with
      | confirming c closed n =>
        exact sendFresh_quiet (Nat.le_succ _) (by simp [State.onConfirmed, sendToks])
      | _ => exact sendFresh_none s
  | confirmFailed t err =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact sendFresh_none s
    | some f =>
      dsimp only
      cases f.stage with
      | confirming c closed n =>
        dsimp only
        split
        · exact sendFresh_backOff s f _
        · exact sendFresh_endFill s f
      | _ => exact sendFresh_none s
  | committed t result =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact sendFresh_none s
    | some f =>
      dsimp only
      cases f.stage with
      | committing =>
        dsimp only
        cases result with
        | raced => exact sendFresh_backOff s f _
        | _ => exact sendFresh_endFill s f
      | _ => exact sendFresh_none s

/-- Among sends of rising tokens, a token names one send. -/
theorem send_unique : ∀ {L : List (History.Effect Token)}, (sendToks L).Pairwise (· < ·) →
    ∀ {t : Token} {e e' : Entry} {b b' : Bounds}, History.Effect.send t e b ∈ L → History.Effect.send t e' b' ∈ L →
      e = e' ∧ b = b'
  | [], _, _, _, _, _, _, h, _ => by cases h
  | x :: L, hp, t, e, e', b, b', h1, h2 => by
    cases x with
    | send t0 e0 b0 =>
      simp only [sendToks, List.filterMap_cons] at hp
      have hp' := List.pairwise_cons.mp hp
      rcases List.mem_cons.mp h1 with hA | hA <;> rcases List.mem_cons.mp h2 with hB | hB
      · cases hA; cases hB; exact ⟨rfl, rfl⟩
      · cases hA
        have := hp'.1 _ (mem_sendToks hB); omega
      · cases hB
        have := hp'.1 _ (mem_sendToks hA); omega
      · exact send_unique hp'.2 hA hB
    | _ =>
      simp only [sendToks, List.filterMap_cons] at hp
      rcases List.mem_cons.mp h1 with h1 | h1
      · cases h1
      rcases List.mem_cons.mp h2 with h2 | h2
      · cases h2
      exact send_unique hp h1 h2

end Model

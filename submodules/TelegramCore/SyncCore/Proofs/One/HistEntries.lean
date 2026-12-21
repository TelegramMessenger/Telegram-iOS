import Proofs.History.Machine

/-!
Where history's machine takes its entries from (phase C4b.3b-2): every entry its state holds after a step (wanted,
running, waiting, paused) and every entry an effect names was in the state before or is the entry the input wants. The
one world reads it as "every fill is of a chat the projection has, in the main history".
-/

namespace Model

open SyncCore SyncCore.History

/-- The entries a machine state holds. -/
def stEntries (s : HState) : List Entry :=
  s.wanted.map (·.2) ++ s.running.map (·.entry) ++ s.waiting.map (·.entry) ++ s.paused.map (·.1)

/-- The entry an effect names. -/
def effEntry : History.Effect Token → Option Entry
  | .send _ e _ => some e
  | .readCandidates _ e .. => some e
  | .confirm _ e .. => some e
  | .commit _ p => some p.entry
  | _ => none

def StOk (P : Entry → Prop) (s : HState) : Prop := ∀ e ∈ stEntries s, P e

structure EntOk (P : Entry → Prop) (r : HStepped) : Prop where
  st : StOk P r.state
  eff : ∀ x ∈ r.effects.toList, ∀ e, effEntry x = some e → P e

variable {P : Entry → Prop}

theorem stOk_iff (s : HState) : StOk P s ↔ (∀ w ∈ s.wanted, P w.2) ∧ (∀ f ∈ s.running, P f.entry) ∧
    (∀ y ∈ s.waiting, P y.entry) ∧ ∀ p ∈ s.paused, P p.1 := by
  unfold StOk stEntries
  simp only [List.mem_append, List.mem_map]
  constructor
  · intro h
    exact ⟨fun w hw => h _ (.inl (.inl (.inl ⟨w, hw, rfl⟩))), fun f hf => h _ (.inl (.inl (.inr ⟨f, hf, rfl⟩))),
      fun y hy => h _ (.inl (.inr ⟨y, hy, rfl⟩)), fun p hp => h _ (.inr ⟨p, hp, rfl⟩)⟩
  · rintro ⟨h1, h2, h3, h4⟩ e he
    rcases he with ((⟨w, hw, rfl⟩ | ⟨f, hf, rfl⟩) | ⟨y, hy, rfl⟩) | ⟨p, hp, rfl⟩
    · exact h1 w hw
    · exact h2 f hf
    · exact h3 y hy
    · exact h4 p hp

theorem StOk.mk' {s : HState} (h1 : ∀ w ∈ s.wanted, P w.2) (h2 : ∀ f ∈ s.running, P f.entry)
    (h3 : ∀ y ∈ s.waiting, P y.entry) (h4 : ∀ p ∈ s.paused, P p.1) : StOk P s := (stOk_iff s).mpr ⟨h1, h2, h3, h4⟩

theorem StOk.wanted {s : HState} (h : StOk P s) : ∀ w ∈ s.wanted, P w.2 := ((stOk_iff s).mp h).1
theorem StOk.running {s : HState} (h : StOk P s) : ∀ f ∈ s.running, P f.entry := ((stOk_iff s).mp h).2.1
theorem StOk.waiting {s : HState} (h : StOk P s) : ∀ y ∈ s.waiting, P y.entry := ((stOk_iff s).mp h).2.2.1
theorem StOk.paused {s : HState} (h : StOk P s) : ∀ p ∈ s.paused, P p.1 := ((stOk_iff s).mp h).2.2.2

theorem entOk_none {s : HState} (h : StOk P s) : EntOk P (Stepped.none s) := ⟨h, fun x hx => by simp [Stepped.none] at hx⟩

theorem EntOk.andThen {st : HStepped} (h : EntOk P st) {g : HState → HStepped} (hg : ∀ s, StOk P s → EntOk P (g s)) :
    EntOk P (st.andThen g) := by
  have k := hg _ h.st
  refine ⟨k.st, fun x hx e he => ?_⟩
  simp only [Stepped.andThen, Array.toList_append, List.mem_append] at hx
  rcases hx with hx | hx
  · exact h.eff x hx e he
  · exact k.eff x hx e he

theorem entOk_startOne {s : HState} (h : StOk P s) {st : HStepped} (hs : s.startOne = some st) : EntOk P st := by
  unfold State.startOne at hs
  cases hn : s.next with
  | none => rw [hn] at hs; cases hs
  | some x =>
    rw [hn] at hs
    obtain ⟨src, e⟩ := x
    simp only [Option.map_some] at hs
    cases hs
    have he : P e := h.wanted _ (next_mem hn).1
    refine ⟨StOk.mk' h.wanted (fun f hf => ?_) h.waiting h.paused, fun x hx e' he' => ?_⟩
    · simp only [List.mem_cons] at hf
      rcases hf with rfl | hf
      · exact he
      · exact h.running f hf
    · simp at hx; subst hx; simp [effEntry] at he'; subst he'; exact he

theorem entOk_startAll : ∀ (n : Nat) {s : HState}, StOk P s → EntOk P (s.startAll n)
  | 0, s, h => by unfold State.startAll; exact entOk_none h
  | n + 1, s, h => by
    unfold State.startAll
    cases hs : s.startOne with
    | none => exact entOk_none h
    | some st => exact (entOk_startOne h hs).andThen fun s' hs' => entOk_startAll n hs'

theorem entOk_start {s : HState} (h : StOk P s) : EntOk P s.start := entOk_startAll _ h

theorem stOk_drop {s : HState} (h : StOk P s) (t : Token) : StOk P (s.drop t) :=
  StOk.mk' h.wanted (fun f hf => h.running f (List.mem_filter.mp hf).1) h.waiting h.paused

theorem entOk_preempt {s : HState} (h : StOk P s) (src : Source) (e : Entry) : EntOk P (s.preempt src e) := by
  unfold State.preempt
  split
  · exact ⟨stOk_drop h _, fun x hx e' he' => by simp at hx; subst hx; simp [effEntry] at he'⟩
  · exact entOk_none h

theorem entOk_onWanted {s : HState} (h : StOk P s) (src : Source) {e : Entry} (he : P e) :
    EntOk P (s.onWanted src e) := by
  have hw : ∀ w ∈ (src, e) :: s.wanted, P w.2 := fun w hw => by
    simp only [List.mem_cons] at hw
    rcases hw with rfl | hw
    · exact he
    · exact h.wanted w hw
  unfold State.onWanted
  split
  · exact entOk_none h
  · split
    · have h1 : StOk P ({ s with wanted := (src, e) :: s.wanted, paused := s.paused.filter (·.1 != e) } : HState) :=
        StOk.mk' hw h.running h.waiting (fun p hp => h.paused p (List.mem_filter.mp hp).1)
      exact EntOk.andThen (g := State.start) (entOk_preempt h1 src e) fun s' hs' => entOk_start hs'
    · have h1 : StOk P ({ s with wanted := (src, e) :: s.wanted } : HState) := StOk.mk' hw h.running h.waiting h.paused
      exact EntOk.andThen (g := State.start) (entOk_preempt h1 src e) fun s' hs' => entOk_start hs'

theorem entOk_onUnwanted {s : HState} (h : StOk P s) (src : Source) (e : Entry) : EntOk P (s.onUnwanted src e) := by
  unfold State.onUnwanted
  have h1 : StOk P { s with wanted := s.wanted.filter (· != (src, e)) } :=
    StOk.mk' (fun w hw => h.wanted w (List.mem_filter.mp hw).1) h.running h.waiting h.paused
  dsimp only
  split
  · exact entOk_none h1
  · have h2 : StOk P ({ s with wanted := s.wanted.filter (fun x => x != (src, e)), waiting := s.waiting.filter (fun y => y.entry.key != e.key) } : HState) :=
      StOk.mk' (fun w hw => h.wanted w (List.mem_filter.mp hw).1) h.running
        (fun y hy => h.waiting y (List.mem_filter.mp hy).1) h.paused
    split
    · split
      · exact entOk_none h2
      · exact EntOk.andThen (g := State.start) ⟨stOk_drop h2 _, fun x hx e' he' => by
          simp at hx; subst hx; simp [effEntry] at he'⟩ fun s' hs' => entOk_start hs'
    · exact entOk_none h2

theorem entOk_endFill {s : HState} (h : StOk P s) {f : Fill Token} (hf : P f.entry) : EntOk P (s.endFill f) := by
  unfold State.endFill
  have hd := stOk_drop h f.token
  refine EntOk.andThen (g := State.start) ⟨StOk.mk' hd.wanted hd.running (fun y hy => hd.waiting y (List.mem_filter.mp hy).1)
    (fun p hp => ?_), fun x hx e' he' => by simp at hx; subst hx; simp [effEntry] at he'⟩ fun s' hs' => entOk_start hs'
  simp only [List.mem_cons] at hp
  rcases hp with rfl | hp
  · exact hf
  · exact hd.paused p (List.mem_filter.mp hp).1

theorem entOk_backOff {s : HState} (h : StOk P s) {f : Fill Token} (hf : P f.entry) (n : Nat) :
    EntOk P (s.backOff f n) := by
  unfold State.backOff
  have hd := stOk_drop h f.token
  refine EntOk.andThen (g := State.start) ⟨StOk.mk' hd.wanted hd.running (fun y hy => ?_) hd.paused,
    fun x hx e' he' => by simp at hx; subst hx; simp [effEntry] at he'⟩ fun s' hs' => entOk_start hs'
  simp only [List.mem_cons] at hy
  rcases hy with rfl | hy
  · exact hf
  · exact hd.waiting y (List.mem_filter.mp hy).1

theorem stOk_replace {s : HState} (h : StOk P s) (f : Fill Token) (st : Stage Token) : StOk P (s.replace f st) := by
  refine StOk.mk' h.wanted (fun g hg => ?_) h.waiting h.paused
  simp only [State.replace, List.mem_map] at hg
  obtain ⟨g0, hg0, rfl⟩ := hg
  split
  · exact h.running g0 hg0
  · exact h.running g0 hg0

theorem entOk_afterPage {s : HState} (h : StOk P s) {f : Fill Token} (hf : P f.entry) (c : Option Token)
    (closed : Nat × Nat) (ids : List Nat) (n : Nat) : EntOk P (s.afterPage f c closed ids n) := by
  unfold State.afterPage
  split
  · exact ⟨stOk_replace h _ _, fun x hx e' he' => by simp at hx; subst hx; simp [effEntry] at he'; subst he'; exact hf⟩
  · exact ⟨stOk_replace h _ _, fun x hx e' he' => by simp at hx; subst hx; simp [effEntry] at he'; subst he'; exact hf⟩

theorem entOk_step {s : HState} (h : StOk P s) (x : History.Input Token)
    (hx : ∀ src e, x = .wanted src e → P e) : EntOk P (s.step x) := by
  have fillOk : ∀ {t : Token} {f : Fill Token}, s.fill? t = some f → P f.entry := fun hf =>
    h.running _ (fill?_some hf).1
  cases x with
  | wanted src e => exact entOk_onWanted h src (hx src e rfl)
  | unwanted src e => exact entOk_onUnwanted h src e
  | timerFired t =>
    simp only [State.step, State.onTimerFired]
    split
    · exact entOk_start (StOk.mk' h.wanted h.running h.waiting fun p hp => h.paused p (List.mem_filter.mp hp).1)
    · split
      · refine entOk_start (StOk.mk' h.wanted h.running (fun y hy => ?_) h.paused)
        simp only [List.mem_map] at hy
        obtain ⟨y0, hy0, rfl⟩ := hy
        split
        · exact h.waiting y0 hy0
        · exact h.waiting y0 hy0
      · exact entOk_none h
  | resetPeer peer =>
    simp only [State.step, State.onResetPeer]
    exact entOk_start (StOk.mk' h.wanted h.running h.waiting fun p hp => h.paused p (List.mem_filter.mp hp).1)
  | answered t a =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact entOk_none h
    | some f =>
      dsimp only
      cases f.stage with
      | request n =>
        dsimp only
        cases a with
        | page c ids total off inexact => exact entOk_afterPage h (fillOk hf) _ _ _ _
        | notModified => exact entOk_afterPage h (fillOk hf) _ _ _ _
        | failed err =>
          simp only [State.onAnswer]
          split
          · exact entOk_backOff h (fillOk hf) _
          · exact entOk_endFill h (fillOk hf)
        | unavailable => exact entOk_endFill h (fillOk hf)
      | _ => exact entOk_none h
  | candidates t ids =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact entOk_none h
    | some f =>
      dsimp only
      cases f.stage with
      | reading c closed n =>
        dsimp only
        unfold State.onCandidates
        split
        · exact ⟨stOk_replace h _ _, fun x hx e' he' => by
            simp at hx; subst hx; simp [effEntry] at he'; subst he'; exact fillOk hf⟩
        · exact ⟨stOk_replace h _ _, fun x hx e' he' => by
            simp at hx; subst hx; simp [effEntry] at he'; subst he'; exact fillOk hf⟩
      | _ => exact entOk_none h
  | confirmed t gone =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact entOk_none h
    | some f =>
      dsimp only
      cases f.stage with
      | confirming c closed n =>
        exact ⟨stOk_replace h _ _, fun x hx e' he' => by
          simp [State.onConfirmed] at hx; subst hx; simp [effEntry] at he'; subst he'; exact fillOk hf⟩
      | _ => exact entOk_none h
  | confirmFailed t err =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact entOk_none h
    | some f =>
      dsimp only
      cases f.stage with
      | confirming c closed n =>
        dsimp only
        split
        · exact entOk_backOff h (fillOk hf) _
        · exact entOk_endFill h (fillOk hf)
      | _ => exact entOk_none h
  | committed t result =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact entOk_none h
    | some f =>
      dsimp only
      cases f.stage with
      | committing =>
        dsimp only
        cases result with
        | raced => exact entOk_backOff h (fillOk hf) _
        | _ => exact entOk_endFill h (fillOk hf)
      | _ => exact entOk_none h

theorem stOk_initial : StOk P (History.initial : HState) := fun e he => by simp [stEntries, History.initial] at he

end Model

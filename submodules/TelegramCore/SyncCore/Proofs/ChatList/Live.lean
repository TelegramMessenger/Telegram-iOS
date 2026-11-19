import Proofs.ChatList.Machine

/-!
The chat-list world's machine invariant (M4 Task 4), what liveness needs of every reachable world: tokens are fresh
(below the core's next one), the running fill and every backoff's timer have something in flight that will come back
(an effect, a request, a timer or an input), a cancel never names the running request, and a machine with nothing
running has no hole it could start.
-/

namespace Model

open SyncCore SyncCore.ChatList

def clEffTok : ChatList.Effect Token → Nat
  | .send t _ | .commit t _ | .startTimer t _ | .cancel t => t.n

/-- The inputs the host feeds back (an answer, a commit's end, a timer): the inbox holds nothing else. -/
def clFeedback : ChatList.Input Token → Bool
  | .answered .. | .committed .. | .timerFired .. => true
  | _ => false

structure MOn (w : ChatListWorld) (s : ChatList.State) : Prop where
  fresh_e : ∀ e ∈ w.effects, clEffTok e < s.nextToken
  fresh_r : ∀ r ∈ w.requests, r.1.n < s.nextToken
  fresh_a : ∀ a ∈ w.answered, a.1.n < s.nextToken
  fresh_run : ∀ r, s.running = some r → r.token.n < s.nextToken
  kinds : ∀ i ∈ w.inbox, clFeedback i = true
  ev_req : ∀ t h f, s.running = some (.request t h f) →
    ChatList.Effect.send t h ∈ w.effects ∨ (t, h) ∈ w.requests ∨ ∃ a, ChatList.Input.answered t a ∈ w.inbox
  ev_commit : ∀ t h, s.running = some (.commit t h) →
    (∃ p, ChatList.Effect.commit t p ∈ w.effects) ∨ ∃ r, ChatList.Input.committed t r ∈ w.inbox
  ev_wait : ∀ x ∈ s.waiting, ∀ t, x.timer = some t →
    (∃ m, ChatList.Effect.startTimer t m ∈ w.effects) ∨ t ∈ w.timers ∨ ChatList.Input.timerFired t ∈ w.inbox
  cancel_lt : ∀ t, ChatList.Effect.cancel t ∈ w.effects → ∀ r, s.running = some r → t.n < r.token.n
  idle : s.running = none → s.nextHole = none

structure MInv (w : ChatListWorld) : Prop where
  off : w.core = none → w.effects = [] ∧ w.requests = [] ∧ w.answered = [] ∧ w.inbox = [] ∧ w.timers = []
  on : ∀ s, w.core = some s → MOn w s

theorem mem_eraseIdx_or {α : Type} {l : List α} {i : Nat} {x e : α} (hx : x ∈ l) (he : l[i]? = some e) :
    x ∈ l.eraseIdx i ∨ x = e := by
  obtain ⟨j, hj⟩ := List.mem_iff_getElem?.mp hx
  by_cases hji : j = i
  · subst hji; rw [hj] at he; exact Or.inr (Option.some.inj he)
  · exact Or.inl (List.mem_eraseIdx_iff_getElem?.mpr ⟨j, hji, hj⟩)

theorem MOn.congr {w w' : ChatListWorld} {s : ChatList.State} (m : MOn w s) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (ha : ∀ a ∈ w'.answered, a ∈ w.answered) (hi : w'.inbox = w.inbox)
    (ht : w'.timers = w.timers) : MOn w' s where
  fresh_e := he ▸ m.fresh_e
  fresh_r := hr ▸ m.fresh_r
  fresh_a := fun a h => m.fresh_a a (ha a h)
  fresh_run := m.fresh_run
  kinds := hi ▸ m.kinds
  ev_req := he ▸ hr ▸ hi ▸ m.ev_req
  ev_commit := he ▸ hi ▸ m.ev_commit
  ev_wait := he ▸ ht ▸ hi ▸ m.ev_wait
  cancel_lt := he ▸ m.cancel_lt
  idle := m.idle

/-! ### One input, as the invariant reads it -/

/-- The running fill's evidence among the effects an input produced. -/
def RunEvid (r : ChatList.Running) (E : List (ChatList.Effect Token)) : Prop :=
  match r with
  | .request t h _ => ChatList.Effect.send t h ∈ E
  | .commit t _ => ∃ p, ChatList.Effect.commit t p ∈ E

/-- The input is not the running fill's answer or commit end (else the machine would have moved on). -/
def Unconsumed (s : ChatList.State) (x : ChatList.Input Token) : Prop :=
  (∀ t h f a, s.running = some (.request t h f) → x ≠ .answered t a) ∧
    (∀ t h c, s.running = some (.commit t h) → x ≠ .committed t c)

structure FeedOk (s : ChatList.State) (x : ChatList.Input Token) (r : ChatList.Stepped Token) : Prop where
  tok : s.nextToken ≤ r.state.nextToken
  eff : ∀ e ∈ r.effects.toList, (s.nextToken ≤ clEffTok e ∧ clEffTok e < r.state.nextToken ∧ ∀ t, e ≠ .cancel t) ∨
    ∃ t, e = .cancel t ∧ t.n < s.nextToken ∧ ∀ rr, r.state.running = some rr → t.n < rr.token.n
  run : (r.state.running = s.running ∧ Unconsumed s x) ∨
    (∃ rr, r.state.running = some rr ∧ s.nextToken ≤ rr.token.n ∧ rr.token.n < r.state.nextToken ∧
      RunEvid rr r.effects.toList) ∨ r.state.running = none
  wait : ∀ y ∈ r.state.waiting, ∀ t, y.timer = some t →
    (y ∈ s.waiting ∧ x ≠ .timerFired t) ∨ ∃ m, ChatList.Effect.startTimer t m ∈ r.effects.toList
  idle : r.state.running = none → r.state.nextHole = none

theorem FeedOk.noop {s : ChatList.State} {x : ChatList.Input Token} (hu : Unconsumed s x)
    (hx : ∀ y ∈ s.waiting, ∀ t, y.timer = some t → x ≠ .timerFired t) (hidle : s.running = none → s.nextHole = none) :
    FeedOk s x (Stepped.none s) where
  tok := Nat.le_refl _
  eff := by simp
  run := Or.inl ⟨rfl, hu⟩
  wait := fun y hy t ht => Or.inl ⟨hy, hx y hy t ht⟩
  idle := hidle

/-- `start` after a row that left `s1` (nothing running, or the same fill), its own facts lifted. -/
theorem FeedOk.start {s s1 : ChatList.State} {x : ChatList.Input Token} {E : Array (ChatList.Effect Token)}
    (htok : s.nextToken ≤ s1.nextToken)
    (heff : ∀ e ∈ E.toList, (s.nextToken ≤ clEffTok e ∧ clEffTok e < s1.nextToken ∧ ∀ t, e ≠ .cancel t) ∨
      ∃ t, e = .cancel t ∧ t.n < s.nextToken ∧ s1.running = none)
    (hrun : (s1.running = s.running ∧ Unconsumed s x) ∨ s1.running = none)
    (hwait : ∀ y ∈ s1.waiting, ∀ t, y.timer = some t →
      (y ∈ s.waiting ∧ x ≠ .timerFired t) ∨ ∃ m, ChatList.Effect.startTimer t m ∈ E.toList)
    :
    FeedOk s x ((ChatList.Stepped.mk s1 E).andThen ChatList.State.start) := by
  have F := start_facts (H := Token) s1
  rw [show (ChatList.Stepped.mk s1 E).andThen ChatList.State.start =
    ⟨(s1.start : ChatList.Stepped Token).state, E ++ (s1.start : ChatList.Stepped Token).effects⟩ from rfl]
  generalize (s1.start : ChatList.Stepped Token) = R at F ⊢
  rcases F.shape with ⟨hs, he⟩ | ⟨h, hr0, _, hnt, hr, he⟩
  · refine { tok := ?_, eff := ?_, run := ?_, wait := ?_, idle := ?_ } <;> dsimp only <;> rw [hs] <;> try rw [he]
    · exact htok
    · intro e he'
      simp only [Array.toList_append, List.mem_append, List.not_mem_nil, or_false] at he'
      rcases heff e he' with h1 | ⟨t, rfl, ht, hn⟩
      · exact Or.inl h1
      · exact Or.inr ⟨t, rfl, ht, fun rr hrr => by rw [hn] at hrr; simp at hrr⟩
    · rcases hrun with h1 | h1
      · exact Or.inl h1
      · exact Or.inr (Or.inr h1)
    · intro y hy t ht
      rcases hwait y hy t ht with h1 | ⟨m, hm⟩
      · exact Or.inl h1
      · exact Or.inr ⟨m, by simp [hm]⟩
    · rw [← hs]; exact F.idle
  · have hn1 : s1.running = none := hr0
    refine { tok := ?_, eff := ?_, run := ?_, wait := ?_, idle := ?_ } <;> dsimp only
    · rw [hnt]; omega
    · intro e he'
      simp only [Array.toList_append, List.mem_append, he] at he'
      rcases he' with he' | he'
      · rcases heff e he' with ⟨h1, h2⟩ | ⟨t, rfl, ht⟩
        · exact Or.inl ⟨h1, by rw [hnt]; omega, h2.2⟩
        · refine Or.inr ⟨t, rfl, ht.1, fun rr hrr => ?_⟩
          rw [hr] at hrr; cases hrr
          show t.n < s1.nextToken
          omega
      · simp at he'; subst he'; exact Or.inl ⟨by simp [clEffTok, ChatList.State.token]; omega, by simp [clEffTok, ChatList.State.token]; omega, by simp⟩
    · refine Or.inr (Or.inl ⟨_, hr, by simp [ChatList.Running.token, ChatList.State.token]; omega,
        by simp [ChatList.Running.token, ChatList.State.token]; omega, ?_⟩)
      simp [RunEvid, he]
    · intro y hy t ht
      rw [F.waiting] at hy
      rcases hwait y hy t ht with h1 | ⟨m, hm⟩
      · exact Or.inl h1
      · exact Or.inr ⟨m, by simp [hm]⟩
    · intro h0; rw [hr] at h0; simp at h0

theorem start_andThen (s1 : ChatList.State) :
    (s1.start : ChatList.Stepped Token) = (ChatList.Stepped.mk s1 #[]).andThen ChatList.State.start := by
  show _ = ChatList.Stepped.mk _ (#[] ++ _)
  cases h : (s1.start : ChatList.Stepped Token)
  simp

/-- With nothing left to start, dropping hole `h` from the wanted holes and its finished backoffs leaves nothing to
start (the other holes' backoffs are kept). -/
theorem nextHole_drop {s : ChatList.State} (hn : s.nextHole = none) (h : ChatList.Hole) :
    ({ s with wanted := s.wanted.filter (· != h),
               waiting := s.waiting.filter fun w => w.hole != h || w.timer.isSome } : ChatList.State).nextHole
      = none := by
  have hb := nextHole_none hn
  unfold ChatList.State.nextHole
  rw [List.filter_eq_nil_iff.mpr]
  · rfl
  · intro h' hm
    simp only [List.mem_filter, bne_iff_ne, ne_eq] at hm
    obtain ⟨hw, hne⟩ := hm
    have := hb h' hw
    simp only [ChatList.State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq,
      Option.isSome_iff_exists] at this ⊢
    obtain ⟨y, hy, rfl, ht⟩ := this
    simp only [Bool.not_eq_eq_eq_not, Bool.not_true, Bool.not_eq_false]
    simp only [List.any_eq_true, List.mem_filter, bne_iff_ne, ne_eq, Bool.and_eq_true, beq_iff_eq,
      Option.isSome_iff_exists, Bool.or_eq_true, decide_eq_true_eq]
    exact ⟨y, ⟨hy, Or.inl hne⟩, rfl, ht⟩

/-- Every input's row, as `FeedOk` reads it. -/
theorem feedOk (s : ChatList.State) (x : ChatList.Input Token)
    (hfresh : ∀ rr, s.running = some rr → rr.token.n < s.nextToken) (hidle : s.running = none → s.nextHole = none) :
    FeedOk s x (s.step x) := by
  cases x with
  | wanted h =>
    simp only [ChatList.State.step, ChatList.State.onWanted]
    split
    · exact FeedOk.noop ⟨fun _ _ _ _ _ => by simp, fun _ _ _ _ => by simp⟩ (fun _ _ _ _ => by simp) hidle
    · rw [start_andThen]
      exact FeedOk.start (Nat.le_refl _) (by simp)
        (Or.inl ⟨rfl, fun _ _ _ _ _ => by simp, fun _ _ _ _ => by simp⟩)
        (fun y hy t _ => Or.inl ⟨hy, by simp⟩)
  | unwanted h =>
    simp only [ChatList.State.step, ChatList.State.onUnwanted]
    split
    · rename_i token hole f hr
      split
      · exact FeedOk.start (Nat.le_refl _)
          (fun e he => by
            simp at he; subst he
            exact Or.inr ⟨token, rfl, hfresh _ hr, rfl⟩)
          (Or.inr rfl)
          (fun y hy t _ => Or.inl ⟨(List.mem_filter.mp hy).1, by simp⟩)
      · refine { tok := Nat.le_refl _, eff := by simp, run := Or.inl ⟨rfl, ?_⟩,
                 wait := fun y hy t _ => Or.inl ⟨(List.mem_filter.mp hy).1, by simp⟩, idle := ?_ }
        · exact ⟨fun _ _ _ _ _ => by simp, fun _ _ _ _ => by simp⟩
        · intro h0; rw [hr] at h0; simp at h0
    · rename_i hr
      refine { tok := Nat.le_refl _, eff := by simp, run := Or.inl ⟨rfl, ?_⟩,
               wait := fun y hy t _ => Or.inl ⟨(List.mem_filter.mp hy).1, by simp⟩, idle := ?_ }
      · exact ⟨fun _ _ _ _ _ => by simp, fun _ _ _ _ => by simp⟩
      · intro h0; exact nextHole_drop (hidle h0) h
  | answered t a =>
    simp only [ChatList.State.step]
    split
    · rename_i token h f hr
      split
      · rename_i heq
        have ht : token = t := by simpa using heq
        subst ht
        unfold ChatList.State.onAnswer
        cases a with
        | page c =>
          exact { tok := Nat.le_succ _,
                  eff := fun e he => by simp at he; subst he; exact Or.inl ⟨by simp [clEffTok, ChatList.State.token], by simp [clEffTok, ChatList.State.token], by simp⟩,
                  run := Or.inr (Or.inl ⟨_, rfl, by simp [ChatList.Running.token, ChatList.State.token],
                    by simp [ChatList.Running.token, ChatList.State.token], by simp [RunEvid]⟩),
                  wait := fun y hy t _ => Or.inl ⟨hy, by simp⟩,
                  idle := fun h0 => by simp at h0 }
        | notModified =>
          exact { tok := Nat.le_succ _,
                  eff := fun e he => by simp at he; subst he; exact Or.inl ⟨by simp [clEffTok, ChatList.State.token], by simp [clEffTok, ChatList.State.token], by simp⟩,
                  run := Or.inr (Or.inl ⟨_, rfl, by simp [ChatList.Running.token, ChatList.State.token],
                    by simp [ChatList.Running.token, ChatList.State.token], by simp [RunEvid]⟩),
                  wait := fun y hy t _ => Or.inl ⟨hy, by simp⟩,
                  idle := fun h0 => by simp at h0 }
        | stale =>
          unfold ChatList.State.backOff
          exact FeedOk.start (Nat.le_succ _)
            (fun e he => by simp at he; subst he; exact Or.inl ⟨by simp [clEffTok, ChatList.State.token], by simp [clEffTok, ChatList.State.token], by simp⟩)
            (Or.inr rfl)
            (fun y hy t' ht' => by
              simp only [List.mem_cons, List.mem_filter] at hy
              rcases hy with rfl | ⟨hy, _⟩
              · simp at ht'; subst ht'; exact Or.inr ⟨Account.retryDelay (f + 1), by simp⟩
              · exact Or.inl ⟨hy, by simp⟩)
        | failed err =>
          unfold ChatList.State.backOff
          exact FeedOk.start (Nat.le_succ _)
            (fun e he => by simp at he; subst he; exact Or.inl ⟨by simp [clEffTok, ChatList.State.token], by simp [clEffTok, ChatList.State.token], by simp⟩)
            (Or.inr rfl)
            (fun y hy t' ht' => by
              simp only [List.mem_cons, List.mem_filter] at hy
              rcases hy with rfl | ⟨hy, _⟩
              · simp at ht'; subst ht'; exact Or.inr ⟨Account.retryDelay (f + 1), by simp⟩
              · exact Or.inl ⟨hy, by simp⟩)
      · rename_i hne
        refine FeedOk.noop ⟨fun t' h' f' a' hr' => ?_, fun _ _ _ _ => by simp⟩ (fun _ _ _ _ => by simp) hidle
        rw [hr] at hr'; cases hr'; simp; intro h; subst h; simp at hne
    · rename_i hr
      refine FeedOk.noop ⟨fun t' h' f' a' hr' => ?_, fun _ _ _ _ => by simp⟩ (fun _ _ _ _ => by simp) hidle
      exact absurd hr' (hr _ _ _)
  | committed t c =>
    simp only [ChatList.State.step]
    split
    · rename_i token h hr
      split
      · unfold ChatList.State.onCommitted
        rw [start_andThen]
        exact FeedOk.start (Nat.le_refl _) (by simp) (Or.inr rfl)
          (fun y hy t' _ => Or.inl ⟨(List.mem_filter.mp hy).1, by simp⟩)
      · rename_i hne
        refine FeedOk.noop ⟨fun _ _ _ _ _ => by simp, fun t' h' c' hr' => ?_⟩ (fun _ _ _ _ => by simp) hidle
        rw [hr] at hr'; cases hr'; simp; intro h; subst h; simp at hne
    · rename_i hr
      refine FeedOk.noop ⟨fun _ _ _ _ _ => by simp, fun t' h' c' hr' => ?_⟩ (fun _ _ _ _ => by simp) hidle
      exact absurd hr' (hr _ _)
  | timerFired t =>
    simp only [ChatList.State.step, ChatList.State.onTimerFired]
    split
    · rw [start_andThen]
      refine FeedOk.start (Nat.le_refl _) (by simp)
        (Or.inl ⟨rfl, fun _ _ _ _ _ => by simp, fun _ _ _ _ => by simp⟩) ?_
      intro y hy t' ht'
      simp only [ChatList.State.waitingAfterTimer, List.mem_filter, List.mem_map] at hy
      obtain ⟨⟨z, hz, rfl⟩, _⟩ := hy
      split at ht'
      · simp at ht'
      · rename_i hzt
        refine Or.inl ⟨by simp only [hzt, Bool.false_eq_true, ite_false]; exact hz, ?_⟩
        simp only [ne_eq, ChatList.Input.timerFired.injEq]
        intro h; subst h; exact hzt (by simp [ht'])
    · rename_i hno
      refine FeedOk.noop ⟨fun _ _ _ _ _ => by simp, fun _ _ _ _ => by simp⟩ ?_ hidle
      intro y hy t' ht'
      simp only [ne_eq, ChatList.Input.timerFired.injEq]
      intro h; subst h
      exact hno (List.any_eq_true.mpr ⟨y, hy, by simp [ht']⟩)

/-! ### The world's steps keep the invariant -/

/-- Feeding `x` to the core of `w1`, a world that is `w` with `x` (and nothing else of the inbox) possibly taken out. -/
theorem MOn.fed {w w1 : ChatListWorld} {s : ChatList.State} {x : ChatList.Input Token} (m : MOn w s)
    (hc : w1.core = some s) (he : w1.effects = w.effects) (hr : w1.requests = w.requests) (ha : w1.answered = w.answered)
    (ht : w1.timers = w.timers) (hi : ∀ y ∈ w1.inbox, y ∈ w.inbox) (hx : ∀ y ∈ w.inbox, y ∈ w1.inbox ∨ y = x) :
    MOn (w1.feed x) (s.step x).state := by
  have F := feedOk s x m.fresh_run m.idle
  have hfeed : w1.feed x = { w1 with core := some (s.step x).state, effects := w1.effects ++ (s.step x).effects.toList } := by
    unfold ChatListWorld.feed; rw [hc]
  rw [hfeed]
  refine { fresh_e := ?_, fresh_r := ?_, fresh_a := ?_, fresh_run := ?_, kinds := ?_, ev_req := ?_,
           ev_commit := ?_, ev_wait := ?_, cancel_lt := ?_, idle := F.idle }
  · intro e hmem
    simp only [List.mem_append] at hmem
    rcases hmem with hmem | hmem
    · rw [he] at hmem; exact Nat.lt_of_lt_of_le (m.fresh_e e hmem) F.tok
    · rcases F.eff e hmem with ⟨_, h2, _⟩ | ⟨t, rfl, h1, _⟩
      · exact h2
      · exact Nat.lt_of_lt_of_le h1 F.tok
  · intro r hmem; rw [hr] at hmem; exact Nat.lt_of_lt_of_le (m.fresh_r r hmem) F.tok
  · intro a hmem; rw [ha] at hmem; exact Nat.lt_of_lt_of_le (m.fresh_a a hmem) F.tok
  · intro rr hrr
    rcases F.run with ⟨heq, _⟩ | ⟨rr', h1, _, h3, _⟩ | hn
    · rw [heq] at hrr; exact Nat.lt_of_lt_of_le (m.fresh_run rr hrr) F.tok
    · rw [h1] at hrr; cases hrr; exact h3
    · rw [hn] at hrr; cases hrr
  · intro y hy; exact m.kinds y (hi y hy)
  · intro t h f hrun
    rcases F.run with ⟨heq, hu⟩ | ⟨rr', h1, _, _, h4⟩ | hn
    · rw [heq] at hrun
      rcases m.ev_req t h f hrun with h0 | h0 | ⟨a, h0⟩
      · exact Or.inl (List.mem_append_left _ (he ▸ h0))
      · exact Or.inr (Or.inl (hr ▸ h0))
      · rcases hx _ h0 with h0 | h0
        · exact Or.inr (Or.inr ⟨a, h0⟩)
        · exact absurd h0.symm (hu.1 t h f a hrun)
    · rw [h1] at hrun; cases hrun
      exact Or.inl (List.mem_append_right _ h4)
    · rw [hn] at hrun; cases hrun
  · intro t h hrun
    rcases F.run with ⟨heq, hu⟩ | ⟨rr', h1, _, _, h4⟩ | hn
    · rw [heq] at hrun
      rcases m.ev_commit t h hrun with ⟨p, h0⟩ | ⟨c, h0⟩
      · exact Or.inl ⟨p, List.mem_append_left _ (he ▸ h0)⟩
      · rcases hx _ h0 with h0 | h0
        · exact Or.inr ⟨c, h0⟩
        · exact absurd h0.symm (hu.2 t h c hrun)
    · rw [h1] at hrun; cases hrun
      obtain ⟨p, hp⟩ := h4
      exact Or.inl ⟨p, List.mem_append_right _ hp⟩
    · rw [hn] at hrun; cases hrun
  · intro y hy t hyt
    rcases F.wait y hy t hyt with ⟨hy0, hne⟩ | ⟨mm, hmm⟩
    · rcases m.ev_wait y hy0 t hyt with ⟨mm, h0⟩ | h0 | h0
      · exact Or.inl ⟨mm, List.mem_append_left _ (he ▸ h0)⟩
      · exact Or.inr (Or.inl (ht ▸ h0))
      · rcases hx _ h0 with h0 | h0
        · exact Or.inr (Or.inr h0)
        · exact absurd h0.symm hne
    · exact Or.inl ⟨mm, List.mem_append_right _ hmm⟩
  · intro t hmem rr hrr
    simp only [List.mem_append] at hmem
    rcases hmem with hmem | hmem
    · rw [he] at hmem
      rcases F.run with ⟨heq, _⟩ | ⟨rr', h1, h2, _, _⟩ | hn
      · rw [heq] at hrr; exact m.cancel_lt t hmem rr hrr
      · rw [h1] at hrr; cases hrr
        have := m.fresh_e _ hmem
        simp only [clEffTok] at this
        omega
      · rw [hn] at hrr; cases hrr
    · rcases F.eff _ hmem with ⟨_, _, hne⟩ | ⟨t', ht', _, h3⟩
      · exact absurd rfl (hne t)
      · cases ht'; exact h3 rr hrr

/-- The invariant from its fields that a step moves: what the effects, requests, answered pages and inbox hold, and the
evidence. -/
theorem MOn.of {w w' : ChatListWorld} {s : ChatList.State} (m : MOn w s)
    (he : ∀ x ∈ w'.effects, x ∈ w.effects) (hr : ∀ x ∈ w'.requests, x.1.n < s.nextToken)
    (ha : ∀ x ∈ w'.answered, x.1.n < s.nextToken) (hk : ∀ y ∈ w'.inbox, clFeedback y = true)
    (evr : ∀ t h f, s.running = some (.request t h f) →
      ChatList.Effect.send t h ∈ w'.effects ∨ (t, h) ∈ w'.requests ∨ ∃ a, ChatList.Input.answered t a ∈ w'.inbox)
    (evc : ∀ t h, s.running = some (.commit t h) →
      (∃ p, ChatList.Effect.commit t p ∈ w'.effects) ∨ ∃ r, ChatList.Input.committed t r ∈ w'.inbox)
    (evw : ∀ x ∈ s.waiting, ∀ t, x.timer = some t →
      (∃ m, ChatList.Effect.startTimer t m ∈ w'.effects) ∨ t ∈ w'.timers ∨ ChatList.Input.timerFired t ∈ w'.inbox) :
    MOn w' s where
  fresh_e := fun e h => m.fresh_e e (he e h)
  fresh_r := hr
  fresh_a := ha
  fresh_run := m.fresh_run
  kinds := hk
  ev_req := evr
  ev_commit := evc
  ev_wait := evw
  cancel_lt := fun t h => m.cancel_lt t (he _ h)
  idle := m.idle

theorem perform_commit_shape (w : ChatListWorld) (t : Token) (plan : ChatList.Plan Token) :
    ∃ r, (w.performEffect (.commit t plan)).inbox = w.inbox ++ [.committed t r] ∧
      (w.performEffect (.commit t plan)).effects = w.effects ∧
      (w.performEffect (.commit t plan)).requests = w.requests ∧
      (∀ a ∈ (w.performEffect (.commit t plan)).answered, a ∈ w.answered) ∧
      (w.performEffect (.commit t plan)).timers = w.timers ∧ (w.performEffect (.commit t plan)).core = w.core := by
  cases hc : plan.content with
  | none => exact ⟨.holeGone, by simp [ChatListWorld.performEffect, hc]⟩
  | some ct =>
    cases hf : w.answered.find? (·.1 == ct) with
    | none =>
      refine ⟨.holeGone, ?_⟩
      simp only [ChatListWorld.performEffect, hc, hf, List.mem_filter, true_and]
      exact ⟨fun a ha => ha.1, trivial⟩
    | some entry =>
      obtain ⟨_, hole, page⟩ := entry
      by_cases hg : (hole == plan.hole && w.store.holes.contains plan.hole.index) = true
      · refine ⟨.applied, ?_⟩
        simp only [ChatListWorld.performEffect, hc, hf, hg, ite_true, List.mem_filter, true_and]
        exact ⟨fun a ha => ha.1, trivial⟩
      · refine ⟨.holeGone, ?_⟩
        simp only [ChatListWorld.performEffect, hc, hf, hg, Bool.false_eq_true, ite_false, List.mem_filter, true_and]
        exact ⟨fun a ha => ha.1, trivial⟩

theorem MOn.perform {w : ChatListWorld} {s : ChatList.State} (m : MOn w s) {i : Nat} {e : ChatList.Effect Token}
    (hei : w.effects[i]? = some e) : MOn ({ w with effects := w.effects.eraseIdx i }.performEffect e) s := by
  have hsub : ∀ x ∈ w.effects.eraseIdx i, x ∈ w.effects := fun x hx => List.mem_of_mem_eraseIdx hx
  have hemem : e ∈ w.effects := List.mem_of_getElem? hei
  have hsplit : ∀ x ∈ w.effects, x ∈ w.effects.eraseIdx i ∨ x = e := fun x hx => mem_eraseIdx_or hx hei
  cases e with
  | send t h =>
    refine m.of hsub ?_ m.fresh_a m.kinds ?_ ?_ ?_
    · intro r hr
      simp only [ChatListWorld.performEffect, List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact m.fresh_r r hr
      · exact m.fresh_e _ hemem
    · intro t' h' f hrun
      rcases m.ev_req t' h' f hrun with h0 | h0 | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl h0
        · cases h0; exact Or.inr (Or.inl (by simp [ChatListWorld.performEffect]))
      · exact Or.inr (Or.inl (by simp [ChatListWorld.performEffect, h0]))
      · exact Or.inr (Or.inr h0)
    · intro t' h' hrun
      rcases m.ev_commit t' h' hrun with ⟨p, h0⟩ | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨p, h0⟩
        · cases h0
      · exact Or.inr h0
    · intro y hy t' hyt
      rcases m.ev_wait y hy t' hyt with ⟨mm, h0⟩ | h0 | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨mm, h0⟩
        · cases h0
      · exact Or.inr (Or.inl h0)
      · exact Or.inr (Or.inr h0)
  | commit t plan =>
    obtain ⟨r, hin, hef, hre, han, hti, _⟩ := perform_commit_shape { w with effects := w.effects.eraseIdx i } t plan
    refine m.of (fun x hx => hsub x (by rw [hef] at hx; exact hx)) (fun x hx => m.fresh_r x (by rw [hre] at hx; exact hx))
      (fun x hx => m.fresh_a x (han x hx))
      ?_ ?_ ?_ ?_
    · intro y hy; rw [hin] at hy
      simp only [List.mem_append, List.mem_singleton] at hy
      rcases hy with hy | rfl
      · exact m.kinds y hy
      · rfl
    · intro t' h' f hrun
      rcases m.ev_req t' h' f hrun with h0 | h0 | ⟨a, h0⟩
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl (by rw [hef]; exact h0)
        · cases h0
      · exact Or.inr (Or.inl (by rw [hre]; exact h0))
      · exact Or.inr (Or.inr ⟨a, by rw [hin]; exact List.mem_append_left _ h0⟩)
    · intro t' h' hrun
      rcases m.ev_commit t' h' hrun with ⟨p, h0⟩ | ⟨c, h0⟩
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨p, by rw [hef]; exact h0⟩
        · cases h0; exact Or.inr ⟨r, by rw [hin]; simp⟩
      · exact Or.inr ⟨c, by rw [hin]; exact List.mem_append_left _ h0⟩
    · intro y hy t' hyt
      rcases m.ev_wait y hy t' hyt with ⟨mm, h0⟩ | h0 | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨mm, by rw [hef]; exact h0⟩
        · cases h0
      · exact Or.inr (Or.inl (by rw [hti]; exact h0))
      · exact Or.inr (Or.inr (by rw [hin]; exact List.mem_append_left _ h0))
  | startTimer t ms =>
    refine m.of hsub m.fresh_r m.fresh_a m.kinds ?_ ?_ ?_
    · intro t' h' f hrun
      rcases m.ev_req t' h' f hrun with h0 | h0 | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl h0
        · cases h0
      · exact Or.inr (Or.inl h0)
      · exact Or.inr (Or.inr h0)
    · intro t' h' hrun
      rcases m.ev_commit t' h' hrun with ⟨p, h0⟩ | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨p, h0⟩
        · cases h0
      · exact Or.inr h0
    · intro y hy t' hyt
      rcases m.ev_wait y hy t' hyt with ⟨mm, h0⟩ | h0 | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨mm, h0⟩
        · cases h0; exact Or.inr (Or.inl (by simp [ChatListWorld.performEffect]))
      · exact Or.inr (Or.inl (by simp [ChatListWorld.performEffect, h0]))
      · exact Or.inr (Or.inr h0)
  | cancel t =>
    refine m.of hsub ?_ ?_ ?_ ?_ ?_ ?_
    · intro r hr; simp only [ChatListWorld.performEffect, List.mem_filter] at hr; exact m.fresh_r r hr.1
    · intro a ha; simp only [ChatListWorld.performEffect, List.mem_filter] at ha; exact m.fresh_a a ha.1
    · intro y hy; simp only [ChatListWorld.performEffect, List.mem_filter] at hy; exact m.kinds y hy.1
    · intro t' h' f hrun
      have hlt := m.cancel_lt t hemem _ hrun
      simp only [ChatList.Running.token] at hlt
      have hne : t' ≠ t := fun h => by subst h; omega
      rcases m.ev_req t' h' f hrun with h0 | h0 | ⟨a, h0⟩
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl h0
        · cases h0
      · exact Or.inr (Or.inl (by simp [ChatListWorld.performEffect, h0, hne]))
      · exact Or.inr (Or.inr ⟨a, by simp [ChatListWorld.performEffect, h0, hne]⟩)
    · intro t' h' hrun
      rcases m.ev_commit t' h' hrun with ⟨p, h0⟩ | ⟨c, h0⟩
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨p, h0⟩
        · cases h0
      · exact Or.inr ⟨c, by simp [ChatListWorld.performEffect, h0]⟩
    · intro y hy t' hyt
      rcases m.ev_wait y hy t' hyt with ⟨mm, h0⟩ | h0 | h0
      · rcases hsplit _ h0 with h0 | h0
        · exact Or.inl ⟨mm, h0⟩
        · cases h0
      · exact Or.inr (Or.inl h0)
      · exact Or.inr (Or.inr (by simp [ChatListWorld.performEffect, h0]))

theorem MOn.feedHere {w : ChatListWorld} {s : ChatList.State} (m : MOn w s) (hc : w.core = some s)
    (x : ChatList.Input Token) : MOn (w.feed x) (s.step x).state :=
  m.fed hc rfl rfl rfl rfl (fun _ h => h) (fun _ h => Or.inl h)

theorem feed_core (w : ChatListWorld) (x : ChatList.Input Token) {s : ChatList.State} (hc : w.core = some s) :
    (w.feed x).core = some (s.step x).state := by
  unfold ChatListWorld.feed; rw [hc]

theorem feed_none (w : ChatListWorld) (x : ChatList.Input Token) (hc : w.core = none) : w.feed x = w := by
  unfold ChatListWorld.feed; rw [hc]

theorem MInv.feedHere {w : ChatListWorld} (mi : MInv w) (x : ChatList.Input Token) : MInv (w.feed x) := by
  rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
  · rw [feed_none w x hc]; exact mi
  · refine { off := (fun h => by rw [feed_core w x hc] at h; cases h), on := fun s' hs' => ?_ }
    rw [feed_core w x hc] at hs'; cases hs'
    exact (mi.on s hc).feedHere hc x

/-- Every chat-list step keeps the machine invariant. -/
theorem MInv.next {w w' : ChatListWorld} (mi : MInv w) {c : ClChoice} (h : w.next c = some w') : MInv w' := by
  cases c with
  | perform i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
    · rw [(mi.off hc).1] at he; simp at he
    ·
      have hcore : ({ w with effects := w.effects.eraseIdx i }.performEffect e).core = some s := by
        cases e <;> first
          | (obtain ⟨_, _, _, _, _, _, h6⟩ := perform_commit_shape { w with effects := w.effects.eraseIdx i } _ _; rw [h6]; exact hc)
          | (simp [ChatListWorld.performEffect, hc])
      refine { off := (fun h0 => by rw [hcore] at h0; cases h0), on := fun s' hs' => ?_ }
      rw [hcore] at hs'; cases hs'
      exact (mi.on s hc).perform he
  | answer i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
    · rw [(mi.off hc).2.1] at hr; simp at hr
    ·
      refine { off := (fun h0 => by simp [hc] at h0), on := fun s' hs' => ?_ }
      simp only [hc, Option.some.injEq] at hs'; subst hs'
      have m := mi.on s hc
      have hrm : r ∈ w.requests := List.mem_of_getElem? hr
      refine m.of (fun x hx => hx) (fun x hx => m.fresh_r x (List.mem_of_mem_eraseIdx hx)) ?_ ?_ ?_ ?_ ?_
      · intro a ha
        simp only [List.mem_append, List.mem_singleton] at ha
        rcases ha with ha | rfl
        · exact m.fresh_a a ha
        · exact m.fresh_r r hrm
      · intro y hy
        simp only [List.mem_append, List.mem_singleton] at hy
        rcases hy with hy | rfl
        · exact m.kinds y hy
        · rfl
      · intro t h f hrun
        rcases m.ev_req t h f hrun with h0 | h0 | ⟨a, h0⟩
        · exact Or.inl h0
        · rcases mem_eraseIdx_or h0 hr with h0 | h0
          · exact Or.inr (Or.inl h0)
          · subst h0; exact Or.inr (Or.inr ⟨.page t, by simp⟩)
        · exact Or.inr (Or.inr ⟨a, List.mem_append_left _ h0⟩)
      · intro t h hrun
        rcases m.ev_commit t h hrun with h0 | ⟨c, h0⟩
        · exact Or.inl h0
        · exact Or.inr ⟨c, List.mem_append_left _ h0⟩
      · intro y hy t hyt
        rcases m.ev_wait y hy t hyt with h0 | h0 | h0
        · exact Or.inl h0
        · exact Or.inr (Or.inl h0)
        · exact Or.inr (Or.inr (List.mem_append_left _ h0))
  | fail i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
    · rw [(mi.off hc).2.1] at hr; simp at hr
    ·
      refine { off := (fun h0 => by simp [hc] at h0), on := fun s' hs' => ?_ }
      simp only [hc, Option.some.injEq] at hs'; subst hs'
      have m := mi.on s hc
      refine m.of (fun x hx => hx) (fun x hx => m.fresh_r x (List.mem_of_mem_eraseIdx hx)) m.fresh_a ?_ ?_ ?_ ?_
      · intro y hy
        simp only [List.mem_append, List.mem_singleton] at hy
        rcases hy with hy | rfl
        · exact m.kinds y hy
        · rfl
      · intro t h f hrun
        rcases m.ev_req t h f hrun with h0 | h0 | ⟨a, h0⟩
        · exact Or.inl h0
        · rcases mem_eraseIdx_or h0 hr with h0 | h0
          · exact Or.inr (Or.inl h0)
          · subst h0; exact Or.inr (Or.inr ⟨.failed .transient, by simp⟩)
        · exact Or.inr (Or.inr ⟨a, List.mem_append_left _ h0⟩)
      · intro t h hrun
        rcases m.ev_commit t h hrun with h0 | ⟨c, h0⟩
        · exact Or.inl h0
        · exact Or.inr ⟨c, List.mem_append_left _ h0⟩
      · intro y hy t hyt
        rcases m.ev_wait y hy t hyt with h0 | h0 | h0
        · exact Or.inl h0
        · exact Or.inr (Or.inl h0)
        · exact Or.inr (Or.inr (List.mem_append_left _ h0))
  | deliver i =>
    simp only [ChatListWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, hx, rfl⟩ := h
      obtain ⟨s, hc⟩ := Option.isSome_iff_exists.mp hsome
      have m := mi.on s hc
      have hc1 : ({ w with inbox := w.inbox.eraseIdx i } : ChatListWorld).core = some s := hc
      refine { off := (fun h0 => by rw [feed_core _ x hc1] at h0; cases h0), on := fun s' hs' => ?_ }
      rw [feed_core _ x hc1] at hs'; cases hs'
      exact m.fed hc1 rfl rfl rfl rfl (fun y hy => List.mem_of_mem_eraseIdx hy) (fun y hy => mem_eraseIdx_or hy hx)
    · cases h
  | fire i =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    rcases Option.eq_none_or_eq_some w.core with hc | ⟨s, hc⟩
    · rw [(mi.off hc).2.2.2.2] at ht; simp at ht
    ·
      refine { off := (fun h0 => by simp [hc] at h0), on := fun s' hs' => ?_ }
      simp only [hc, Option.some.injEq] at hs'; subst hs'
      have m := mi.on s hc
      refine m.of (fun x hx => hx) m.fresh_r m.fresh_a ?_ ?_ ?_ ?_
      · intro y hy
        simp only [List.mem_append, List.mem_singleton] at hy
        rcases hy with hy | rfl
        · exact m.kinds y hy
        · rfl
      · intro t' h f hrun
        rcases m.ev_req t' h f hrun with h0 | h0 | ⟨a, h0⟩
        · exact Or.inl h0
        · exact Or.inr (Or.inl h0)
        · exact Or.inr (Or.inr ⟨a, List.mem_append_left _ h0⟩)
      · intro t' h hrun
        rcases m.ev_commit t' h hrun with h0 | ⟨c, h0⟩
        · exact Or.inl h0
        · exact Or.inr ⟨c, List.mem_append_left _ h0⟩
      · intro y hy t' hyt
        rcases m.ev_wait y hy t' hyt with h0 | h0 | h0
        · exact Or.inl h0
        · rcases mem_eraseIdx_or h0 ht with h0 | h0
          · exact Or.inr (Or.inl h0)
          · subst h0; exact Or.inr (Or.inr (by simp))
        · exact Or.inr (Or.inr (List.mem_append_left _ h0))
  | want =>
    simp only [ChatListWorld.next] at h
    split at h
    · split at h
      · cases h; exact mi.feedHere _
      · cases h
    · cases h
  | unwant =>
    simp only [ChatListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact mi.feedHere _
  | viewOn =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h
    · cases h
      exact { off := mi.off, on := fun s hs => (mi.on s hs).congr rfl rfl (fun a h => h) rfl rfl }
  | viewOff =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h
      exact { off := mi.off, on := fun s hs => (mi.on s hs).congr rfl rfl (fun a h => h) rfl rfl }
    · cases h
  | move peer =>
    simp only [ChatListWorld.next] at h
    split at h
    · cases h
      exact { off := mi.off, on := fun s hs => (mi.on s hs).congr rfl rfl (fun a h => h) rfl rfl }
    · cases h

end Model

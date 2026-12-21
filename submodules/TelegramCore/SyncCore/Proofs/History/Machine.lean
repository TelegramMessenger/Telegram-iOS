import Proofs.ChatList.Liveness
import SyncCore.History.Step

/-!
The history machine's facts liveness needs (M5 Task 4), about the machine alone: `start` starts every ready want (so
none is left: `next = none`), only from the wants, with fresh tokens, and never adds weight; the owners of tokens
(running fills, pauses, backoff timers) stay distinct and below the next token.
-/

namespace Model

open SyncCore SyncCore.History

abbrev HState := History.State Token
abbrev HStepped := History.Stepped Token

theorem best_mem : ∀ {l : List (Source × Entry)} {x : Source × Entry}, best l = some x → x ∈ l
  | [], _, h => by simp [best] at h
  | w :: rest, x, h => by
    simp only [best] at h
    cases hb : best rest with
    | none => rw [hb] at h; cases h; simp
    | some b =>
      rw [hb] at h
      dsimp only at h
      split at h
      · cases h; exact List.mem_cons_of_mem _ (best_mem hb)
      · cases h; simp

theorem best_cons_ne (w : Source × Entry) (rest : List (Source × Entry)) : best (w :: rest) ≠ none := by
  simp only [best]
  cases best rest with
  | none => simp
  | some b => dsimp only; split <;> simp

theorem best_none {l : List (Source × Entry)} (h : best l = none) : l = [] := by
  cases l with
  | nil => rfl
  | cons w rest => exact absurd h (best_cons_ne w rest)

/-! ### Readiness and `start` -/

def startedState (s : HState) (src : Source) (e : Entry) : HState :=
  { s with nextToken := s.nextToken + 1,
           running := { token := s.token, source := src, entry := e, stage := .request (s.failuresOf e) } :: s.running }

def readyCount (s : HState) : Nat := (s.wanted.filter fun w => s.ready w.1 w.2).length

theorem next_none_iff (s : HState) : s.next = none ↔ readyCount s = 0 := by
  unfold State.next readyCount
  constructor
  · intro h; rw [best_none h]; rfl
  · intro h; rw [List.length_eq_zero_iff.mp h]; rfl

theorem next_mem {s : HState} {x : Source × Entry} (h : s.next = some x) : x ∈ s.wanted ∧ s.ready x.1 x.2 = true := by
  have := best_mem h
  simp only [List.mem_filter] at this
  exact this

theorem busy_of_entry {s : HState} {e : Entry} (h : s.running.any (·.entry == e) = true) : s.busy e.key = true := by
  simp only [State.busy, List.any_eq_true, beq_iff_eq] at h ⊢
  obtain ⟨f, hf, rfl⟩ := h
  exact ⟨f, hf, rfl⟩

theorem ready_started {s : HState} {src : Source} {e : Entry} {src' : Source} {e' : Entry}
    (h : (startedState s src e).ready src' e' = true) : s.ready src' e' = true := by
  simp only [State.ready, startedState, State.busy, State.isPaused, State.backingOff, State.preloading,
    List.any_cons, Bool.and_eq_true, Bool.not_eq_true', Bool.or_eq_false_iff,
    Bool.or_eq_true, bne_iff_ne, ne_eq] at h ⊢
  obtain ⟨⟨⟨⟨_, h1⟩, h2⟩, h3⟩, h4⟩ := h
  refine ⟨⟨⟨h1, h2⟩, h3⟩, ?_⟩
  rcases h4 with h4 | h4
  · exact Or.inl h4
  · right
    refine decide_eq_true (Nat.lt_of_le_of_lt ?_ (of_decide_eq_true h4))
    exact List.Sublist.length_le (List.Sublist.filter _ (List.sublist_cons_self _ _))

theorem not_ready_started (s : HState) (src : Source) (e : Entry) (src' : Source) :
    (startedState s src e).ready src' e = false := by
  simp [State.ready, startedState, State.busy]

theorem startOne_some {s : HState} {st : HStepped} (h : s.startOne = some st) :
    ∃ src e, s.next = some (src, e) ∧ st = ⟨startedState s src e, #[.send s.token e (bounds e.direction e.count)]⟩ := by
  unfold State.startOne at h
  cases hn : s.next with
  | none => rw [hn] at h; cases h
  | some x =>
    rw [hn] at h
    obtain ⟨src, e⟩ := x
    cases h
    exact ⟨src, e, rfl, rfl⟩

theorem startOne_none {s : HState} (h : s.startOne = none) : s.next = none := by
  unfold State.startOne at h
  cases hn : s.next with
  | none => rfl
  | some x => rw [hn] at h; cases h

theorem readyCount_started {s : HState} {src : Source} {e : Entry} (h : s.next = some (src, e)) :
    readyCount (startedState s src e) < readyCount s := by
  obtain ⟨hm, hr⟩ := next_mem h
  unfold readyCount
  exact filter_length_lt s.wanted _ _ (fun x _ hx => ready_started hx) hm hr (not_ready_started s src e src)

theorem startAll_idle : ∀ (n : Nat) (s : HState), readyCount s ≤ n → (s.startAll n).state.next = none
  | 0, s, h => by
    show s.next = none
    exact (next_none_iff s).mpr (by omega)
  | n + 1, s, h => by
    simp only [State.startAll]
    cases hs : s.startOne with
    | none => exact startOne_none hs
    | some st =>
      obtain ⟨src, e, hn, rfl⟩ := startOne_some hs
      show ((startedState s src e).startAll n).state.next = none
      exact startAll_idle n _ (by have := readyCount_started hn; omega)

theorem readyCount_le (s : HState) : readyCount s ≤ s.wanted.length := List.length_filter_le _ _

theorem start_idle (s : HState) : s.start.state.next = none := startAll_idle _ s (readyCount_le s)

/-! ### Weights -/

def wantW (s : HState) (w : Source × Entry) : Nat :=
  if (s.running.any (·.entry == w.2) || s.isPaused w.2 || s.backingOff w.2) = true then 1 else 13

def fillW (f : Fill Token) : Nat :=
  match f.stage with
  | .request _ => 9
  | .reading .. => 7
  | .confirming .. => 4
  | .committing => 2

def hmW (s : HState) : Nat := (s.wanted.map (wantW s)).sum + (s.running.map fillW).sum

def hEffW : History.Effect Token → Nat
  | .send .. => 3
  | .readCandidates .. => 2
  | .confirm .. => 3
  | .commit .. => 2
  | .startTimer .. => 1
  | .cancel _ => 1

def hEffSum (l : List (History.Effect Token)) : Nat := (l.map hEffW).sum

theorem wantW_pos (s : HState) (w : Source × Entry) : 1 ≤ wantW s w := by
  unfold wantW; split <;> omega

theorem wantW_le (s : HState) (w : Source × Entry) : wantW s w ≤ 13 := by
  unfold wantW; split <;> omega

theorem sum_le_map {α : Type} : ∀ (l : List α) (f g : α → Nat), (∀ x ∈ l, f x ≤ g x) →
    (l.map f).sum ≤ (l.map g).sum
  | [], _, _, _ => by simp
  | x :: rest, f, g, h => by
    simp only [List.map_cons, List.sum_cons]
    have := sum_le_map rest f g (fun y hy => h y (List.mem_cons_of_mem _ hy))
    have := h x (List.mem_cons_self ..)
    omega

theorem sum_le_sub {α : Type} : ∀ (l : List α) (f g : α → Nat) (d : Nat), (∀ x ∈ l, f x ≤ g x) →
    ∀ y ∈ l, f y + d ≤ g y → (l.map f).sum + d ≤ (l.map g).sum
  | [], _, _, _, _, y, hy, _ => by simp at hy
  | x :: rest, f, g, d, h, y, hy, hd => by
    simp only [List.map_cons, List.sum_cons]
    rcases List.mem_cons.mp hy with rfl | hy
    · have := sum_le_map rest f g (fun z hz => h z (List.mem_cons_of_mem _ hz)); omega
    · have := sum_le_sub rest f g d (fun z hz => h z (List.mem_cons_of_mem _ hz)) y hy hd
      have := h x (List.mem_cons_self ..)
      omega

theorem wantW_started (s : HState) (src : Source) (e : Entry) (w : Source × Entry) :
    wantW (startedState s src e) w ≤ wantW s w := by
  unfold wantW
  by_cases hc : (s.running.any (·.entry == w.2) || s.isPaused w.2 || s.backingOff w.2) = true
  · have : ((startedState s src e).running.any (·.entry == w.2) || (startedState s src e).isPaused w.2 ||
        (startedState s src e).backingOff w.2) = true := by
      simp only [Bool.or_eq_true] at hc ⊢
      rcases hc with (hc | hc) | hc
      · exact Or.inl (Or.inl (by simp only [startedState, List.any_cons, hc, Bool.or_true]))
      · exact Or.inl (Or.inr hc)
      · exact Or.inr hc
    simp only [this, hc, ite_true, Nat.le_refl]
  · simp only [hc]; split <;> simp

theorem wantW_started_self (s : HState) (src : Source) (e : Entry) : wantW (startedState s src e) (src, e) = 1 := by
  simp [wantW, startedState]

theorem wantW_ready {s : HState} {src : Source} {e : Entry} (h : s.ready src e = true) : wantW s (src, e) = 13 := by
  unfold wantW
  split
  · rename_i hc
    exfalso
    simp only [State.ready, Bool.and_eq_true, Bool.not_eq_true'] at h
    simp only [Bool.or_eq_true] at hc
    rcases hc with (hc | hc) | hc
    · have := busy_of_entry hc; rw [h.1.1.1] at this; cases this
    · rw [h.1.1.2] at hc; cases hc
    · rw [h.1.2] at hc; cases hc
  · rfl

theorem hmW_started {s : HState} {src : Source} {e : Entry} (h : s.next = some (src, e)) :
    hmW (startedState s src e) + 3 ≤ hmW s := by
  obtain ⟨hm, hr⟩ := next_mem h
  have h1 := sum_le_sub s.wanted (wantW (startedState s src e)) (wantW s) 12 (fun x _ => wantW_started s src e x)
    (src, e) hm (by rw [wantW_started_self, wantW_ready hr]; omega)
  unfold hmW
  have h2 : (startedState s src e).running = _ :: s.running := rfl
  rw [h2, List.map_cons, List.sum_cons]
  have h3 : (startedState s src e).wanted = s.wanted := rfl
  rw [h3]
  simp only [fillW]
  omega

/-! ### Owners, and what one row keeps -/

/-- The tokens the machine waits on: its running fills', its pauses' and its backoffs' timers. -/
def owners (s : HState) : List Nat :=
  s.running.map (·.token.n) ++ s.paused.map (·.2.n) ++ s.waiting.filterMap (·.timer.map (·.n))

structure MFacts (s : HState) : Prop where
  nodup : (owners s).Nodup
  fresh : ∀ n ∈ owners s, n < s.nextToken
  pausedOnce : (s.paused.map (·.1)).Nodup
  waitingOnce : (s.waiting.map (·.entry)).Nodup
  idle : s.next = none

def hEffTok : History.Effect Token → Nat
  | .send t .. | .readCandidates t .. | .confirm t .. | .commit t _ | .startTimer t _ | .cancel t => t.n

/-- The input a running fill waits on, at its stage. -/
def consumes (f : Fill Token) (x : History.Input Token) : Bool :=
  match f.stage, x with
  | .request _, .answered t _ => t == f.token
  | .reading .., .candidates t _ => t == f.token
  | .confirming .., .confirmed t _ => t == f.token
  | .confirming .., .confirmFailed t _ => t == f.token
  | .committing, .committed t _ => t == f.token
  | _, _ => false

/-- The effect a fill's stage sent. -/
def StageEvid (f : Fill Token) (E : List (History.Effect Token)) : Prop :=
  match f.stage with
  | .request _ => ∃ b, History.Effect.send f.token f.entry b ∈ E
  | .reading .. => ∃ e c i ct, History.Effect.readCandidates f.token e c i ct ∈ E
  | .confirming .. => ∃ e b ct, History.Effect.confirm f.token e b ct ∈ E
  | .committing => ∃ p, History.Effect.commit f.token p ∈ E

theorem StageEvid.mono {f : Fill Token} {E E' : List (History.Effect Token)} (h : ∀ x ∈ E, x ∈ E')
    (he : StageEvid f E) : StageEvid f E' := by
  unfold StageEvid at he ⊢
  cases hs : f.stage <;> simp only [hs] at he ⊢
  · obtain ⟨b, hb⟩ := he; exact ⟨b, h _ hb⟩
  · obtain ⟨a, b, c, d, hb⟩ := he; exact ⟨a, b, c, d, h _ hb⟩
  · obtain ⟨a, b, c, hb⟩ := he; exact ⟨a, b, c, h _ hb⟩
  · obtain ⟨b, hb⟩ := he; exact ⟨b, h _ hb⟩

/-- The effects a page's pipeline sends on: a read of its candidates, a confirmation, a commit. -/
def pipeEff : History.Effect Token → Bool
  | .readCandidates .. | .confirm .. | .commit .. => true
  | _ => false

/-- The inputs a page's pipeline moves on: its answer, its candidates, its confirmation's answer. -/
def pipeIn : History.Input Token → Bool
  | .answered _ (.page ..) | .answered _ .notModified | .candidates .. | .confirmed .. => true
  | _ => false

/-- What one row of the machine keeps, read against the state it started from and the input it took. -/
structure RowOk (s : HState) (x : History.Input Token) (r : HStepped) : Prop where
  facts : MFacts r.state
  tok : s.nextToken ≤ r.state.nextToken
  eff : ∀ e ∈ r.effects.toList, (s.nextToken ≤ hEffTok e ∧ hEffTok e < r.state.nextToken ∧ ∀ t, e ≠ .cancel t) ∨
    ∃ t, e = .cancel t ∧ t.n < s.nextToken ∧ ∀ f ∈ r.state.running, f.token ≠ t
  run : ∀ f ∈ r.state.running, (f ∈ s.running ∧ consumes f x = false) ∨
    (s.nextToken ≤ f.token.n ∧ f.token.n < r.state.nextToken ∧ StageEvid f r.effects.toList)
  paused : ∀ p ∈ r.state.paused, (p ∈ s.paused ∧ x ≠ .timerFired p.2) ∨
    ∃ m, History.Effect.startTimer p.2 m ∈ r.effects.toList
  wait : ∀ y ∈ r.state.waiting, ∀ t, y.timer = some t → (y ∈ s.waiting ∧ x ≠ .timerFired t) ∨
    ∃ m, History.Effect.startTimer t m ∈ r.effects.toList
  /-- Every request it sends is a fill it runs, of that entry, with its entry's bounds. -/
  sends : ∀ t e b, History.Effect.send t e b ∈ r.effects.toList →
    ∃ f ∈ r.state.running, f.token = t ∧ f.entry = e ∧ b = bounds e.direction e.count
  /-- Only a page's pipeline moves it on. -/
  pipe : ∀ e ∈ r.effects.toList, pipeEff e = true → pipeIn x = true

theorem owners_started (s : HState) (src : Source) (e : Entry) :
    owners (startedState s src e) = s.nextToken :: owners s := by
  simp [owners, startedState, State.token]

/-- What `startAll` does, whichever wants it starts. -/
structure StartRel (s : HState) (r : HStepped) : Prop where
  wanted : r.state.wanted = s.wanted
  paused : r.state.paused = s.paused
  waiting : r.state.waiting = s.waiting
  tok : s.nextToken ≤ r.state.nextToken
  running : ∃ new : List (Fill Token), r.state.running = new ++ s.running ∧
    ∀ f ∈ new, s.nextToken ≤ f.token.n ∧ f.token.n < r.state.nextToken ∧ (∃ k, f.stage = .request k) ∧
      History.Effect.send f.token f.entry (bounds f.entry.direction f.entry.count) ∈ r.effects.toList
  effects : ∀ x ∈ r.effects.toList, ∃ t e b, x = .send t e b ∧ s.nextToken ≤ t.n ∧ t.n < r.state.nextToken
  sendsOf : ∀ x ∈ r.effects.toList, ∃ f ∈ r.state.running, x = .send f.token f.entry (bounds f.entry.direction f.entry.count)
  owners : (owners s).Nodup → (∀ n ∈ owners s, n < s.nextToken) →
    (owners r.state).Nodup ∧ ∀ n ∈ owners r.state, n < r.state.nextToken
  weight : hmW r.state + hEffSum r.effects.toList ≤ hmW s

theorem startRel_none (s : HState) : StartRel s (Stepped.none s) where
  wanted := rfl
  paused := rfl
  waiting := rfl
  tok := Nat.le_refl _
  running := ⟨[], by simp [Stepped.none], by simp⟩
  effects := by simp [Stepped.none]
  sendsOf := by simp [Stepped.none]
  owners := fun h1 h2 => ⟨h1, h2⟩
  weight := by simp [Stepped.none, hEffSum]

theorem startAll_rel : ∀ (n : Nat) (s : HState), StartRel s (s.startAll n)
  | 0, s => startRel_none s
  | n + 1, s => by
    simp only [State.startAll]
    cases hs : s.startOne with
    | none => exact startRel_none s
    | some st =>
      obtain ⟨src, e, hn, rfl⟩ := startOne_some hs
      have ih := startAll_rel n (startedState s src e)
      generalize hR : (startedState s src e).startAll n = R at ih
      have hthen : (Stepped.andThen ⟨startedState s src e, #[.send s.token e (bounds e.direction e.count)]⟩
          (fun s' => s'.startAll n)) = ⟨R.state, #[.send s.token e (bounds e.direction e.count)] ++ R.effects⟩ := by
        simp only [Stepped.andThen, hR]
      dsimp only
      rw [hthen]
      have hnt : (startedState s src e).nextToken = s.nextToken + 1 := rfl
      have htokR := ih.tok
      refine { wanted := ih.wanted, paused := ih.paused, waiting := ih.waiting, tok := ?_,
               running := ?_, effects := ?_, sendsOf := ?_, owners := ?_, weight := ?_ }
      all_goals try dsimp only
      · omega
      · obtain ⟨new, hnew, hf⟩ := ih.running
        refine ⟨new ++ [{ token := s.token, source := src, entry := e, stage := .request (s.failuresOf e) }], ?_, ?_⟩
        · rw [hnew]; simp [startedState]
        · intro f hf'
          simp only [List.mem_append, List.mem_singleton] at hf'
          rcases hf' with hf' | rfl
          · obtain ⟨h1, h2, h3, h4⟩ := hf f hf'
            exact ⟨by omega, h2, h3, by simp [h4]⟩
          · exact ⟨by simp [State.token], by simp [State.token]; omega, ⟨_, rfl⟩, by simp⟩
      · intro x hx
        simp only [Array.toList_append, List.mem_append] at hx
        rcases hx with hx | hx
        · simp at hx; subst hx; exact ⟨_, _, _, rfl, by simp [State.token], by simp [State.token]; omega⟩
        · obtain ⟨t, e', b, rfl, h1, h2⟩ := ih.effects x hx
          exact ⟨t, e', b, rfl, by omega, h2⟩
      · intro x hx
        simp only [Array.toList_append, List.mem_append] at hx
        rcases hx with hx | hx
        · simp at hx; subst hx
          obtain ⟨new, hnew, _⟩ := ih.running
          exact ⟨{ token := s.token, source := src, entry := e, stage := .request (s.failuresOf e) },
            by rw [hnew]; simp [startedState], rfl⟩
        · exact ih.sendsOf x hx
      · intro h1 h2
        apply ih.owners
        · rw [owners_started, List.nodup_cons]
          exact ⟨fun hm => by have := h2 _ hm; omega, h1⟩
        · rw [owners_started]
          intro m hm
          rcases List.mem_cons.mp hm with rfl | hm
          · rw [hnt]; omega
          · have := h2 m hm; rw [hnt]; omega
      · have h1 := ih.weight
        have h2 := hmW_started hn
        simp only [Array.toList_append, hEffSum, List.map_append, List.sum_append] at h1 ⊢
        simp [hEffW]
        omega

theorem start_rel (s : HState) : StartRel s s.start := startAll_rel _ s

theorem hStart_andThen (s1 : HState) : (s1.start : HStepped) = (Stepped.mk s1 #[]).andThen State.start := by
  show _ = Stepped.mk _ (#[] ++ _)
  cases h : (s1.start : HStepped)
  simp

/-- A row that ends with `start`, from what the row itself left. -/
theorem rowOk_start {s s1 : HState} {x : History.Input Token} {E : Array (History.Effect Token)}
    (hn : (owners s1).Nodup) (hfr : ∀ n ∈ owners s1, n < s1.nextToken) (hpo : (s1.paused.map (·.1)).Nodup)
    (hwo : (s1.waiting.map (·.entry)).Nodup) (htok : s.nextToken ≤ s1.nextToken)
    (heff : ∀ e ∈ E.toList, (s.nextToken ≤ hEffTok e ∧ hEffTok e < s1.nextToken ∧ ∀ t, e ≠ .cancel t) ∨
      ∃ t, e = .cancel t ∧ t.n < s.nextToken ∧ ∀ f ∈ s1.running, f.token ≠ t)
    (hrun : ∀ f ∈ s1.running, (f ∈ s.running ∧ consumes f x = false) ∨
      (s.nextToken ≤ f.token.n ∧ f.token.n < s1.nextToken ∧ StageEvid f E.toList))
    (hpaused : ∀ p ∈ s1.paused, (p ∈ s.paused ∧ x ≠ .timerFired p.2) ∨
      ∃ m, History.Effect.startTimer p.2 m ∈ E.toList)
    (hwait : ∀ y ∈ s1.waiting, ∀ t, y.timer = some t → (y ∈ s.waiting ∧ x ≠ .timerFired t) ∨
      ∃ m, History.Effect.startTimer t m ∈ E.toList)
    (hEs : ∀ t e b, History.Effect.send t e b ∉ E.toList := by simp) (hEp : ∀ e ∈ E.toList, pipeEff e = false := by simp [pipeEff]) :
    RowOk s x ((Stepped.mk s1 E).andThen State.start) := by
  have rel := start_rel s1
  have hidle := start_idle s1
  have hthen : (Stepped.mk s1 E).andThen State.start = ⟨s1.start.state, E ++ s1.start.effects⟩ := rfl
  rw [hthen]
  generalize s1.start = R at rel hidle
  have hsub : ∀ y ∈ E.toList, y ∈ (E ++ R.effects).toList := fun y hy => by simp [hy]
  obtain ⟨new, hnew, hnf⟩ := rel.running
  have hRt := rel.tok
  refine { facts := ?_, tok := ?_, eff := ?_, run := ?_, paused := ?_, wait := ?_, sends := ?_, pipe := ?_ }
  all_goals try dsimp only
  · obtain ⟨h1, h2⟩ := rel.owners hn hfr
    refine { nodup := h1, fresh := h2, pausedOnce := by rw [rel.paused]; exact hpo,
             waitingOnce := by rw [rel.waiting]; exact hwo, idle := hidle }
  · omega
  · intro e he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · rcases heff e he with ⟨h1, h2, h3⟩ | ⟨t, rfl, ht, hno⟩
      · exact Or.inl ⟨h1, by omega, h3⟩
      · refine Or.inr ⟨t, rfl, ht, fun f hf => ?_⟩
        rw [hnew] at hf
        rcases List.mem_append.mp hf with hf | hf
        · intro heq; have := (hnf f hf).1; rw [heq] at this; omega
        · exact hno f hf
    · obtain ⟨t, e', b, rfl, h1, h2⟩ := rel.effects e he
      exact Or.inl ⟨by simp [hEffTok]; omega, by simp [hEffTok]; omega, by simp⟩
  · intro f hf
    rw [hnew] at hf
    rcases List.mem_append.mp hf with hf | hf
    · obtain ⟨h1, h2, ⟨k, hk⟩, h4⟩ := hnf f hf
      refine Or.inr ⟨by omega, h2, ?_⟩
      unfold StageEvid; rw [hk]
      exact ⟨bounds f.entry.direction f.entry.count, by
        simp only [Array.toList_append, List.mem_append]; exact Or.inr h4⟩
    · rcases hrun f hf with h1 | ⟨h1, h2, h3⟩
      · exact Or.inl h1
      · exact Or.inr ⟨h1, by omega, StageEvid.mono hsub h3⟩
  · intro p hp
    rw [rel.paused] at hp
    rcases hpaused p hp with h1 | ⟨m, hm⟩
    · exact Or.inl h1
    · exact Or.inr ⟨m, hsub _ hm⟩
  · intro y hy t ht
    rw [rel.waiting] at hy
    rcases hwait y hy t ht with h1 | ⟨m, hm⟩
    · exact Or.inl h1
    · exact Or.inr ⟨m, hsub _ hm⟩
  · intro t e b he
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · exact absurd he (hEs t e b)
    · obtain ⟨f, hf, heq⟩ := rel.sendsOf _ he
      cases heq
      exact ⟨f, hf, rfl, rfl, rfl⟩
  · intro e he hp
    simp only [Array.toList_append, List.mem_append] at he
    rcases he with he | he
    · rw [hEp e he] at hp; cases hp
    · obtain ⟨t, e', b, rfl, _, _⟩ := rel.effects e he
      simp [pipeEff] at hp

/-! ### List facts for the owners -/

theorem eq_of_nodup_map {α β : Type} (φ : α → β) : ∀ {l : List α}, (l.map φ).Nodup → ∀ {x y : α}, x ∈ l → y ∈ l →
    φ x = φ y → x = y
  | [], _, _, _, hx, _, _ => by simp at hx
  | z :: rest, h, x, y, hx, hy, he => by
    rw [List.map_cons, List.nodup_cons] at h
    rcases List.mem_cons.mp hx with h1 | h1
    · rcases List.mem_cons.mp hy with h2 | h2
      · rw [h1, h2]
      · subst h1; exact absurd (he ▸ List.mem_map_of_mem h2) h.1
    · rcases List.mem_cons.mp hy with h2 | h2
      · subst h2; exact absurd (he.symm ▸ List.mem_map_of_mem h1) h.1
      · exact eq_of_nodup_map φ h.2 h1 h2 he

theorem nodup_map_swap : ∀ (L R : List Nat) (a b : Nat), (L ++ R).Nodup → b ∉ L → b ∉ R →
    ((L.map fun n => if n = a then b else n) ++ R).Nodup
  | [], R, _, _, h, _, _ => by simpa using h
  | x :: L, R, a, b, h, hbL, hbR => by
    rw [List.cons_append, List.nodup_cons] at h
    simp only [List.mem_cons, not_or] at hbL
    rw [List.map_cons, List.cons_append, List.nodup_cons]
    refine ⟨?_, nodup_map_swap L R a b h.2 hbL.2 hbR⟩
    simp only [List.mem_append, List.mem_map, not_or, not_exists, not_and]
    have hxL : x ∉ L := fun hm => h.1 (List.mem_append_left _ hm)
    have hxR : x ∉ R := fun hm => h.1 (List.mem_append_right _ hm)
    split
    · rename_i hxa
      refine ⟨fun y hy he => ?_, hbR⟩
      split at he
      · rename_i hya; exact hxL (by rw [hxa, ← hya]; exact hy)
      · exact hbL.2 (he ▸ hy)
    · refine ⟨fun y hy he => ?_, hxR⟩
      split at he
      · exact hbL.1 he
      · exact hxL (he ▸ hy)

theorem nodup_fresh_cons {L O : List Nat} {N : Nat} (hn : O.Nodup) (hf : ∀ n ∈ O, n < N) (hs : L.Sublist O) :
    (N :: L).Nodup :=
  List.nodup_cons.mpr ⟨fun hm => by have := hf N (hs.subset hm); omega, hn.sublist hs⟩

theorem owners_sub {s s' : HState} (hr : (s'.running.map (·.token.n)).Sublist (s.running.map (·.token.n)))
    (hp : (s'.paused.map (·.2.n)).Sublist (s.paused.map (·.2.n)))
    (hw : (s'.waiting.filterMap (·.timer.map (·.n))).Sublist (s.waiting.filterMap (·.timer.map (·.n)))) :
    (owners s').Sublist (owners s) := (hr.append hp).append hw

theorem running_nodup {s : HState} (h : (owners s).Nodup) : (s.running.map (·.token.n)).Nodup :=
  h.sublist ((List.sublist_append_left _ _).trans (List.sublist_append_left _ _))

theorem fill?_some {s : HState} {t : Token} {f : Fill Token} (h : s.fill? t = some f) : f ∈ s.running ∧ f.token = t :=
  ⟨List.mem_of_find?_eq_some h, by have := List.find?_some h; simpa using this⟩

theorem fill?_none {s : HState} {t : Token} (h : s.fill? t = none) : ∀ f ∈ s.running, f.token ≠ t := by
  intro f hf he
  have := List.find?_eq_none.mp h f hf
  simp [he] at this

def xTok : History.Input Token → Option Token
  | .answered t _ | .candidates t _ | .confirmed t _ | .confirmFailed t _ | .committed t _ | .timerFired t => some t
  | _ => none

theorem consumes_tok {f : Fill Token} {x : History.Input Token} (h : consumes f x = true) :
    xTok x = some f.token ∧ ∀ t, x ≠ .timerFired t := by
  unfold consumes at h
  cases hs : f.stage <;> cases x <;> simp_all [xTok]

/-- A fill whose token is not the input's does not take it. -/
theorem consumes_other {f g : Fill Token} {x : History.Input Token} (hc : consumes f x = true) (hne : g.token ≠ f.token) :
    consumes g x = false := by
  cases h : consumes g x
  · rfl
  · have h1 := (consumes_tok hc).1; have h2 := (consumes_tok h).1
    rw [h1] at h2; exact absurd (Option.some.inj h2).symm hne

theorem tok_eq_of_nodup {s : HState} (hn : (owners s).Nodup) {f g : Fill Token} (hf : f ∈ s.running)
    (hg : g ∈ s.running) (he : g.token = f.token) : g = f :=
  eq_of_nodup_map (·.token.n) (running_nodup hn) hg hf (by simp [he])

/-! ### The rows' shapes -/

theorem rowOk_none {s s1 : HState} {x : History.Input Token} (hf : MFacts s1) (htok : s.nextToken = s1.nextToken)
    (hrun : ∀ f ∈ s1.running, f ∈ s.running ∧ consumes f x = false)
    (hpaused : ∀ p ∈ s1.paused, p ∈ s.paused ∧ x ≠ .timerFired p.2)
    (hwait : ∀ y ∈ s1.waiting, ∀ t, y.timer = some t → y ∈ s.waiting ∧ x ≠ .timerFired t) :
    RowOk s x (Stepped.none s1) where
  facts := hf
  tok := by simp [Stepped.none, htok]
  eff := by simp [Stepped.none]
  run := fun f h => Or.inl (hrun f h)
  paused := fun p h => Or.inl (hpaused p h)
  wait := fun y h t ht => Or.inl (hwait y h t ht)
  sends := by simp [Stepped.none]
  pipe := by simp [Stepped.none]

def replaceFn (f : Fill Token) (T : Token) (st : Stage Token) (g : Fill Token) : Fill Token :=
  if g.token == f.token then { g with token := T, stage := st } else g

theorem replace_eq (s : HState) (f : Fill Token) (st : Stage Token) :
    s.replace f st = { s with running := s.running.map (replaceFn f s.token st), nextToken := s.nextToken + 1 } := rfl

theorem replaceFn_entry (f : Fill Token) (T : Token) (st : Stage Token) (g : Fill Token) :
    (replaceFn f T st g).entry = g.entry ∧ (replaceFn f T st g).source = g.source := by
  unfold replaceFn; split <;> exact ⟨rfl, rfl⟩

theorem any_map_congr {α : Type} (g : α → α) (p : α → Bool) (h : ∀ x, p (g x) = p x) :
    ∀ l : List α, (l.map g).any p = l.any p
  | [] => rfl
  | x :: rest => by simp only [List.map_cons, List.any_cons, h x, any_map_congr g p h rest]

theorem filter_map_congr {α : Type} (g : α → α) (p : α → Bool) (h : ∀ x, p (g x) = p x) :
    ∀ l : List α, ((l.map g).filter p).length = (l.filter p).length
  | [] => rfl
  | x :: rest => by
    simp only [List.map_cons, List.filter_cons, h x]
    split <;> simp [filter_map_congr g p h rest]

theorem ready_replace (s : HState) (f : Fill Token) (st : Stage Token) : (s.replace f st).ready = s.ready := by
  have hbusy : ∀ k, (s.replace f st).busy k = s.busy k := fun k => by
    rw [replace_eq]; unfold State.busy
    exact any_map_congr _ _ (fun g => by simp only [(replaceFn_entry f s.token st g).1]) _
  have hpre : (s.replace f st).preloading = s.preloading := by
    rw [replace_eq]; unfold State.preloading
    exact filter_map_congr _ _ (fun g => by simp only [(replaceFn_entry f s.token st g).2]) _
  funext src e
  simp only [State.ready, hbusy, hpre]
  rfl

theorem next_replace (s : HState) (f : Fill Token) (st : Stage Token) : (s.replace f st).next = s.next := by
  unfold State.next
  rw [ready_replace]
  rfl

theorem owners_replace (s : HState) (f : Fill Token) (st : Stage Token) :
    owners (s.replace f st) =
      ((s.running.map (·.token.n)).map fun n => if n = f.token.n then s.nextToken else n) ++
        (s.paused.map (·.2.n) ++ s.waiting.filterMap (·.timer.map (·.n))) := by
  rw [replace_eq]
  simp only [owners, List.map_map, List.append_assoc]
  congr 1
  apply List.map_congr_left
  intro g _
  simp only [Function.comp, replaceFn]
  split
  · rename_i h; simp at h; simp [h, State.token]
  · rename_i h
    have : g.token.n ≠ f.token.n := fun h' => h (by cases hg : g.token; cases hf : f.token; simp_all)
    simp [this]

/-- A row that moves a fill on to its next stage under a fresh token, with that stage's effect. -/
theorem rowOk_replace {s : HState} {x : History.Input Token} {f : Fill Token} (hm : MFacts s) (_hf : f ∈ s.running)
    (hc : consumes f x = true) (st : Stage Token) (e : History.Effect Token) (he : hEffTok e = s.nextToken)
    (hne : ∀ t, e ≠ .cancel t) (hev : ∀ g : Fill Token, StageEvid { g with token := s.token, stage := st } [e])
    (hns : ∀ t en b, e ≠ .send t en b) (hpipe : pipeEff e = true → pipeIn x = true) :
    RowOk s x ⟨s.replace f st, #[e]⟩ := by
  have hfresh := hm.fresh
  have hnt : (s.replace f st).nextToken = s.nextToken + 1 := rfl
  have hnx := consumes_tok hc
  refine { facts := ?_, tok := ?_, eff := ?_, run := ?_, paused := ?_, wait := ?_, sends := ?_, pipe := ?_ }
  all_goals try dsimp only
  · refine { nodup := ?_, fresh := ?_, pausedOnce := hm.pausedOnce, waitingOnce := hm.waitingOnce,
             idle := by rw [next_replace]; exact hm.idle }
    · rw [owners_replace]
      have h0 := hm.nodup
      unfold owners at h0
      rw [List.append_assoc] at h0
      exact nodup_map_swap _ _ _ _ h0 (fun hm' => by
          have := hfresh _ (List.mem_append_left _ (List.mem_append_left _ hm')); omega)
        (fun hm' => by
          have := hfresh s.nextToken (by unfold owners; rw [List.append_assoc]; exact List.mem_append_right _ hm')
          omega)
    · rw [owners_replace, hnt]
      intro n hn
      rcases List.mem_append.mp hn with hn | hn
      · obtain ⟨m, hm', rfl⟩ := List.mem_map.mp hn
        split
        · omega
        · have := hfresh m (List.mem_append_left _ (List.mem_append_left _ hm')); omega
      · have := hfresh n (by unfold owners; rw [List.append_assoc]; exact List.mem_append_right _ hn)
        omega
  · omega
  · intro e' he'
    simp at he'; subst he'
    exact Or.inl ⟨by omega, by omega, hne⟩
  · intro g hg
    rw [replace_eq] at hg
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hg
    unfold replaceFn
    split
    · rename_i h
      refine Or.inr ⟨by simp [State.token], by simp [State.token]; omega, ?_⟩
      exact hev y
    · rename_i h
      exact Or.inl ⟨hy, consumes_other hc (fun h' => h (by simp [h']))⟩
  · intro p hp; exact Or.inl ⟨hp, hnx.2 _⟩
  · intro y hy t _; exact Or.inl ⟨hy, hnx.2 _⟩
  · intro t en b he; simp at he; exact absurd he.symm (hns t en b)
  · intro e' he' hp; simp at he'; subst he'; exact hpipe hp

theorem nodup_mid {A P W A' P' W' : List Nat} {N : Nat} (hA : A'.Sublist A) (hP : P'.Sublist P) (hW : W'.Sublist W)
    (hn : (A ++ P ++ W).Nodup) (hf : ∀ n ∈ A ++ P ++ W, n < N) :
    ((A' ++ (N :: P') ++ W').Nodup ∧ ∀ n ∈ A' ++ (N :: P') ++ W', n < N + 1) ∧
      ((A' ++ P' ++ (N :: W')).Nodup ∧ ∀ n ∈ A' ++ P' ++ (N :: W'), n < N + 1) := by
  have hs : (A' ++ P' ++ W').Sublist (A ++ P ++ W) := (hA.append hP).append hW
  have hc := nodup_fresh_cons hn hf hs
  have h1 : (A' ++ (N :: P') ++ W').Perm (N :: (A' ++ P' ++ W')) := by
    have := (List.perm_middle (a := N) (l₁ := A') (l₂ := P')).append_right W'
    simp at this; simp [this]
  have h2 : (A' ++ P' ++ (N :: W')).Perm (N :: (A' ++ P' ++ W')) := List.perm_middle
  have hfr : ∀ n ∈ N :: (A' ++ P' ++ W'), n < N + 1 := fun n hn' => by
    rcases List.mem_cons.mp hn' with rfl | hn'
    · omega
    · have := hf n (hs.subset hn'); omega
  exact ⟨⟨h1.nodup_iff.mpr hc, fun n hn' => hfr n (h1.subset hn')⟩,
    ⟨h2.nodup_iff.mpr hc, fun n hn' => hfr n (h2.subset hn')⟩⟩

theorem filter_map_sub {α β : Type} (l : List α) (p : α → Bool) (g : α → β) :
    ((l.filter p).map g).Sublist (l.map g) := List.filter_sublist.map g

theorem consumes_unwanted (f : Fill Token) (src : Source) (e : Entry) : consumes f (.unwanted src e) = false := by
  unfold consumes; cases f.stage <;> rfl

theorem consumes_wanted (f : Fill Token) (src : Source) (e : Entry) : consumes f (.wanted src e) = false := by
  unfold consumes; cases f.stage <;> rfl

theorem consumes_timer (f : Fill Token) (t : Token) : consumes f (.timerFired t) = false := by
  unfold consumes; cases f.stage <;> rfl

/-- A row that ends a fill: its entry pauses 20 s, its key starts its next want. -/
theorem rowOk_endFill {s : HState} {x : History.Input Token} {f : Fill Token} (hm : MFacts s)
    (hc : consumes f x = true) : RowOk s x (s.endFill f) := by
  have hnx := consumes_tok hc
  let S : HState := { s with running := s.running.filter (·.token != f.token), nextToken := s.nextToken + 1, paused := (f.entry, s.token) :: s.paused.filter (·.1 != f.entry), waiting := s.waiting.filter (·.entry != f.entry) }
  show RowOk s x ((Stepped.mk S #[.startTimer s.token pauseMillis]).andThen State.start)
  have h0 : (s.running.map (·.token.n) ++ s.paused.map (·.2.n) ++ s.waiting.filterMap (·.timer.map (·.n))).Nodup :=
    hm.nodup
  have hf0 : ∀ n ∈ s.running.map (·.token.n) ++ s.paused.map (·.2.n) ++ s.waiting.filterMap (·.timer.map (·.n)),
      n < s.nextToken := hm.fresh
  have hmid := nodup_mid (N := s.nextToken) (filter_map_sub s.running (fun g => g.token != f.token) (·.token.n))
    (filter_map_sub s.paused (fun p => p.1 != f.entry) (·.2.n))
    ((List.filter_sublist (p := fun y => y.entry != f.entry) (l := s.waiting)).filterMap (fun y : Waiting => y.timer.map fun t : Token => t.n))
    h0 hf0
  apply rowOk_start (s1 := S) (by unfold owners; exact hmid.1.1) (by unfold owners; exact hmid.1.2)
  · show (f.entry :: (s.paused.filter (·.1 != f.entry)).map (·.1)).Nodup
    refine List.nodup_cons.mpr ⟨?_, hm.pausedOnce.sublist (filter_map_sub s.paused (fun p => p.1 != f.entry) (·.1))⟩
    simp
  · exact hm.waitingOnce.sublist (filter_map_sub s.waiting (fun y => y.entry != f.entry) (·.entry))
  · show s.nextToken ≤ s.nextToken + 1; omega
  · intro e he; simp at he; subst he
    exact Or.inl ⟨by simp [hEffTok, State.token], by simp [hEffTok, State.token, S], by simp⟩
  · intro g hg
    simp only [S, List.mem_filter, bne_iff_ne, ne_eq] at hg
    exact Or.inl ⟨hg.1, consumes_other hc hg.2⟩
  · intro p hp
    simp only [S, List.mem_cons, List.mem_filter] at hp
    rcases hp with rfl | hp
    · exact Or.inr ⟨pauseMillis, by simp⟩
    · exact Or.inl ⟨hp.1, hnx.2 _⟩
  · intro y hy t _
    simp only [S, List.mem_filter] at hy
    exact Or.inl ⟨hy.1, hnx.2 _⟩

/-- A row that backs a fill off: its entry waits on a timer, its key starts its next want. -/
theorem rowOk_backOff {s : HState} {x : History.Input Token} {f : Fill Token} (hm : MFacts s)
    (hc : consumes f x = true) (failures : Nat) : RowOk s x (s.backOff f failures) := by
  have hnx := consumes_tok hc
  let S : HState := { s with running := s.running.filter (·.token != f.token), nextToken := s.nextToken + 1, waiting := { entry := f.entry, timer := some s.token, failures } :: s.waiting.filter (·.entry != f.entry) }
  show RowOk s x ((Stepped.mk S #[.startTimer s.token (Account.retryDelay failures)]).andThen State.start)
  have h0 : (s.running.map (·.token.n) ++ s.paused.map (·.2.n) ++ s.waiting.filterMap (·.timer.map (·.n))).Nodup :=
    hm.nodup
  have hf0 : ∀ n ∈ s.running.map (·.token.n) ++ s.paused.map (·.2.n) ++ s.waiting.filterMap (·.timer.map (·.n)),
      n < s.nextToken := hm.fresh
  have hmid := nodup_mid (N := s.nextToken) (filter_map_sub s.running (fun g => g.token != f.token) (·.token.n))
    (List.Sublist.refl (s.paused.map fun p : Entry × Token => p.2.n))
    ((List.filter_sublist (p := fun y => y.entry != f.entry) (l := s.waiting)).filterMap (fun y : Waiting => y.timer.map fun t : Token => t.n))
    h0 hf0
  apply rowOk_start (s1 := S) (by unfold owners; exact hmid.2.1) (by unfold owners; exact hmid.2.2)
  · exact hm.pausedOnce
  · show (f.entry :: (s.waiting.filter (·.entry != f.entry)).map (·.entry)).Nodup
    refine List.nodup_cons.mpr ⟨?_, hm.waitingOnce.sublist
      (filter_map_sub s.waiting (fun y => y.entry != f.entry) (·.entry))⟩
    simp
  · show s.nextToken ≤ s.nextToken + 1; omega
  · intro e he; simp at he; subst he
    exact Or.inl ⟨by simp [hEffTok, State.token], by simp [hEffTok, State.token, S], by simp⟩
  · intro g hg
    simp only [S, List.mem_filter, bne_iff_ne, ne_eq] at hg
    exact Or.inl ⟨hg.1, consumes_other hc hg.2⟩
  · intro p hp; exact Or.inl ⟨hp, hnx.2 _⟩
  · intro y hy t ht
    simp only [S, List.mem_cons, List.mem_filter] at hy
    rcases hy with rfl | hy
    · simp at ht; subst ht; exact Or.inr ⟨Account.retryDelay failures, by simp⟩
    · exact Or.inl ⟨hy.1, hnx.2 _⟩

theorem next_none_of {s s' : HState} (h : ∀ w ∈ s'.wanted, w ∈ s.wanted ∧ s'.ready w.1 w.2 = s.ready w.1 w.2)
    (hn : s.next = none) : s'.next = none := by
  rw [next_none_iff] at hn ⊢
  unfold readyCount at hn ⊢
  rw [List.length_eq_zero_iff, List.filter_eq_nil_iff] at hn ⊢
  intro w hw
  rw [(h w hw).2]
  exact hn w (h w hw).1

theorem paused_waiting_disjoint {s : HState} (hn : (owners s).Nodup) {p : Entry × Token} (hp : p ∈ s.paused)
    {y : Waiting} (hy : y ∈ s.waiting) : y.timer ≠ some p.2 := by
  intro ht
  unfold owners at hn
  rw [List.nodup_append] at hn
  refine hn.2.2 p.2.n (List.mem_append_right _ (List.mem_map_of_mem hp)) p.2.n ?_ rfl
  exact List.mem_filterMap.mpr ⟨y, hy, by simp [ht]⟩

theorem mfacts_sub {s s' : HState} (hm : MFacts s) (hs : (owners s').Sublist (owners s))
    (ht : s'.nextToken = s.nextToken) (hp : (s'.paused.map (·.1)).Sublist (s.paused.map (·.1)))
    (hw : (s'.waiting.map (·.entry)).Sublist (s.waiting.map (·.entry))) (hi : s'.next = none) : MFacts s' where
  nodup := hm.nodup.sublist hs
  fresh := fun n hn => ht ▸ hm.fresh n (hs.subset hn)
  pausedOnce := hm.pausedOnce.sublist hp
  waitingOnce := hm.waitingOnce.sublist hw
  idle := hi

/-- A row that leaves the machine as it was. -/
theorem rowOk_same {s : HState} {x : History.Input Token} (hm : MFacts s) (hc : ∀ g ∈ s.running, consumes g x = false)
    (hx : ∀ t, x ≠ .timerFired t) : RowOk s x (Stepped.none s) :=
  rowOk_none hm rfl (fun g hg => ⟨hg, hc g hg⟩) (fun p hp => ⟨hp, hx _⟩) (fun y hy _ _ => ⟨hy, hx _⟩)

theorem consumes_none_of {s : HState} (hm : MFacts s) {x : History.Input Token} {t : Token} (hx : xTok x = some t)
    (h : ∀ f, s.fill? t = some f → consumes f x = false) : ∀ g ∈ s.running, consumes g x = false := by
  intro g hg
  cases hc : consumes g x
  · rfl
  · have h1 := (consumes_tok hc).1
    rw [hx] at h1
    have ht := Option.some.inj h1
    cases hf : s.fill? t with
    | none => exact absurd ht.symm (fill?_none hf g hg)
    | some f =>
      obtain ⟨hfm, hft⟩ := fill?_some hf
      have := tok_eq_of_nodup hm.nodup hfm hg (hft.trans ht).symm
      rw [this, h f hf] at hc; cases hc

theorem filterMap_sub_of {α β : Type} (f f' : α → Option β) (h : ∀ x, f' x = none ∨ f' x = f x) :
    ∀ l : List α, (l.filterMap f').Sublist (l.filterMap f)
  | [] => by simp
  | x :: rest => by
    simp only [List.filterMap_cons]
    have ih := filterMap_sub_of f f' h rest
    cases h1 : f' x with
    | none =>
      cases h2 : f x
      · exact ih
      · exact ih.cons _
    | some b =>
      have : f x = some b := by rcases h x with h3 | h3 <;> rw [h1] at h3; cases h3; exact h3.symm
      rw [this]
      exact ih.cons_cons _

theorem rowOk_timer (s : HState) (t : Token) (hm : MFacts s) : RowOk s (.timerFired t) (s.onTimerFired t) := by
  unfold State.onTimerFired
  split
  · rename_i hp
    obtain ⟨p0, hp0, hp0t⟩ := List.any_eq_true.mp hp
    simp only [beq_iff_eq] at hp0t
    let S : HState := { s with paused := s.paused.filter (·.2 != t) }
    show RowOk s _ (S.start)
    rw [hStart_andThen]
    have hsub : (owners S).Sublist (owners s) :=
      owners_sub (List.Sublist.refl _) (filter_map_sub s.paused _ _) (List.Sublist.refl _)
    apply rowOk_start (s := s) (s1 := S) (hm.nodup.sublist hsub) (fun n hn => hm.fresh n (hsub.subset hn))
      (hm.pausedOnce.sublist (filter_map_sub s.paused _ _)) hm.waitingOnce (Nat.le_refl _)
    · simp
    · intro g hg; exact Or.inl ⟨hg, consumes_timer g t⟩
    · intro p hp'
      simp only [S, List.mem_filter, bne_iff_ne, ne_eq] at hp'
      exact Or.inl ⟨hp'.1, fun h => hp'.2 (by cases h; rfl)⟩
    · intro y hy t' ht'
      refine Or.inl ⟨hy, fun h => ?_⟩
      cases h
      exact paused_waiting_disjoint hm.nodup hp0 hy (by rw [hp0t]; exact ht')
  · rename_i hp
    split
    · let clr : Waiting → Waiting := fun w => if w.timer == some t then { w with timer := none } else w
      let S : HState := { s with waiting := s.waiting.map clr }
      show RowOk s _ (S.start)
      rw [hStart_andThen]
      have hw : (S.waiting.filterMap (·.timer.map (·.n))).Sublist (s.waiting.filterMap (·.timer.map (·.n))) := by
        simp only [S, List.filterMap_map]
        apply filterMap_sub_of
        intro w
        simp only [Function.comp, clr]
        split
        · left; rfl
        · right; rfl
      have hsub : (owners S).Sublist (owners s) := owners_sub (List.Sublist.refl _) (List.Sublist.refl _) hw
      have hwe : S.waiting.map (·.entry) = s.waiting.map (·.entry) := by
        simp only [S, List.map_map]
        apply List.map_congr_left
        intro w _
        simp only [Function.comp, clr]
        split <;> rfl
      apply rowOk_start (s := s) (s1 := S) (hm.nodup.sublist hsub) (fun n hn => hm.fresh n (hsub.subset hn))
        hm.pausedOnce (by rw [hwe]; exact hm.waitingOnce) (Nat.le_refl _)
      · simp
      · intro g hg; exact Or.inl ⟨hg, consumes_timer g t⟩
      · intro p hp'
        refine Or.inl ⟨hp', fun h => ?_⟩
        cases h
        exact hp (List.any_eq_true.mpr ⟨p, hp', by simp⟩)
      · intro y hy t' ht'
        obtain ⟨w, hw', rfl⟩ := List.mem_map.mp hy
        simp only [clr] at ht' ⊢
        split at ht'
        · simp at ht'
        · rename_i hne
          rw [if_neg hne]
          refine Or.inl ⟨hw', fun h => ?_⟩
          cases h
          exact hne (by simp [ht'])
    · rename_i hw
      refine rowOk_none hm rfl (fun g hg => ⟨hg, consumes_timer g t⟩) (fun p hp' => ⟨hp', fun h => ?_⟩)
        (fun y hy t' ht' => ⟨hy, fun h => ?_⟩)
      · cases h; exact hp (List.any_eq_true.mpr ⟨p, hp', by simp⟩)
      · cases h; exact hw (List.any_eq_true.mpr ⟨y, hy, by simp [ht']⟩)

theorem any_filter_of {α : Type} (p q : α → Bool) :
    ∀ l : List α, (∀ x ∈ l, p x = true → q x = true) → (l.filter q).any p = l.any p
  | [], _ => rfl
  | x :: rest, h => by
    simp only [List.filter_cons, List.any_cons]
    have ih := any_filter_of p q rest (fun y hy => h y (List.mem_cons_of_mem _ hy))
    cases hq : q x
    · have : p x = false := by
        cases hp : p x
        · rfl
        · exact absurd (h x (List.mem_cons_self ..) hp) (by simp [hq])
      simp [this, ih]
    · simp [ih]

theorem rowOk_wanted (s : HState) (src : Source) (e : Entry) (hm : MFacts s) :
    RowOk s (.wanted src e) (s.onWanted src e) := by
  unfold State.onWanted
  split
  · exact rowOk_same hm (fun g _ => consumes_wanted g src e) (by simp)
  split
  · -- The opener's want also ends its entry's pause (M-2).
    let S : HState := { s with wanted := (src, e) :: s.wanted, paused := s.paused.filter (·.1 != e) }
    show RowOk s _ ((S.preempt src e).andThen State.start)
    have hpsub : (owners S).Sublist (owners s) :=
      owners_sub (List.Sublist.refl _) (filter_map_sub s.paused _ _) (List.Sublist.refl _)
    have hponce : (S.paused.map (·.1)).Nodup :=
      hm.pausedOnce.sublist (filter_map_sub s.paused (fun p => p.1 != e) (·.1))
    unfold State.preempt
    split
    · rename_i f hf
      have hfm : f ∈ s.running := List.mem_of_find?_eq_some hf
      have hdsub : (owners (State.drop S f.token)).Sublist (owners s) :=
        owners_sub (filter_map_sub _ _ _) (filter_map_sub s.paused _ _) (List.Sublist.refl _)
      apply rowOk_start (s := s) (hm.nodup.sublist hdsub) (fun n hn => hm.fresh n (hdsub.subset hn))
        hponce hm.waitingOnce (Nat.le_refl _)
      · intro e' he'
        simp at he'; subst he'
        refine Or.inr ⟨f.token, rfl, ?_, ?_⟩
        · exact hm.fresh _ (List.mem_append_left _ (List.mem_append_left _ (List.mem_map_of_mem hfm)))
        · intro g hg
          simp only [State.drop, List.mem_filter, bne_iff_ne, ne_eq] at hg
          exact hg.2
      · intro g hg
        simp only [State.drop, List.mem_filter] at hg
        exact Or.inl ⟨hg.1, consumes_wanted g src e⟩
      · intro p hp; exact Or.inl ⟨(List.mem_filter.mp hp).1, by simp⟩
      · intro y hy _ _; exact Or.inl ⟨hy, by simp⟩
    · apply rowOk_start (s := s) (s1 := S) (E := #[]) (hm.nodup.sublist hpsub) (fun n hn => hm.fresh n (hpsub.subset hn))
        hponce hm.waitingOnce (Nat.le_refl _)
      · simp
      · intro g hg; exact Or.inl ⟨hg, consumes_wanted g src e⟩
      · intro p hp; exact Or.inl ⟨(List.mem_filter.mp hp).1, by simp⟩
      · intro y hy _ _; exact Or.inl ⟨hy, by simp⟩
  · let S : HState := { s with wanted := (src, e) :: s.wanted }
    show RowOk s _ ((S.preempt src e).andThen State.start)
    unfold State.preempt
    split
    · rename_i f hf
      have hfm : f ∈ s.running := List.mem_of_find?_eq_some hf
      have hdsub : (owners (State.drop S f.token)).Sublist (owners s) :=
        owners_sub (filter_map_sub _ _ _) (List.Sublist.refl _) (List.Sublist.refl _)
      apply rowOk_start (s := s) (hm.nodup.sublist hdsub) (fun n hn => hm.fresh n (hdsub.subset hn))
        hm.pausedOnce hm.waitingOnce (Nat.le_refl _)
      · intro e' he'
        simp at he'; subst he'
        refine Or.inr ⟨f.token, rfl, ?_, ?_⟩
        · exact hm.fresh _ (List.mem_append_left _ (List.mem_append_left _ (List.mem_map_of_mem hfm)))
        · intro g hg
          simp only [State.drop, List.mem_filter, bne_iff_ne, ne_eq] at hg
          exact hg.2
      · intro g hg
        simp only [State.drop, List.mem_filter] at hg
        exact Or.inl ⟨hg.1, consumes_wanted g src e⟩
      · intro p hp; exact Or.inl ⟨hp, by simp⟩
      · intro y hy _ _; exact Or.inl ⟨hy, by simp⟩
    · apply rowOk_start (s := s) (s1 := S) (E := #[]) hm.nodup hm.fresh hm.pausedOnce hm.waitingOnce (Nat.le_refl _)
      · simp
      · intro g hg; exact Or.inl ⟨hg, consumes_wanted g src e⟩
      · intro p hp; exact Or.inl ⟨hp, by simp⟩
      · intro y hy _ _; exact Or.inl ⟨hy, by simp⟩

/-- The state a withdrawn want leaves when no want of its key is left. -/
def unwantedState (s : HState) (src : Source) (e : Entry) : HState := { s with wanted := s.wanted.filter (· != (src, e)), waiting := s.waiting.filter (·.entry.key != e.key) }

theorem rowOk_unwanted (s : HState) (src : Source) (e : Entry) (hm : MFacts s) :
    RowOk s (.unwanted src e) (s.onUnwanted src e) := by
  have hx : ∀ t, History.Input.unwanted (H := Token) src e ≠ .timerFired t := by simp
  unfold State.onUnwanted
  dsimp only
  split
  · refine rowOk_none (mfacts_sub hm (List.Sublist.refl _) rfl (List.Sublist.refl _) (List.Sublist.refl _) ?_) rfl
      (fun g hg => ⟨hg, consumes_unwanted g src e⟩) (fun p hp => ⟨hp, hx _⟩) (fun y hy _ _ => ⟨hy, hx _⟩)
    exact next_none_of (fun w hw => ⟨(List.mem_filter.mp hw).1, rfl⟩) hm.idle
  · rename_i hany
    have hwsub : ((s.waiting.filter (·.entry.key != e.key)).filterMap (·.timer.map (·.n))).Sublist
        (s.waiting.filterMap (·.timer.map (·.n))) := List.filter_sublist.filterMap _
    have hidle2 : State.next (unwantedState s src e) = none := by
      refine next_none_of (fun w hw => ⟨(List.mem_filter.mp hw).1, ?_⟩) hm.idle
      have hk : w.2.key ≠ e.key := fun hk => hany (List.any_eq_true.mpr ⟨w, hw, by simp [hk]⟩)
      simp only [unwantedState, State.ready, State.busy, State.isPaused, State.backingOff, State.preloading]
      rw [any_filter_of _ _ _ (fun y _ hy => by
        simp only [Bool.and_eq_true, beq_iff_eq] at hy
        simp [hy.1, hk])]
      rfl
    have hm2 : MFacts (unwantedState s src e) :=
      mfacts_sub hm (owners_sub (List.Sublist.refl _) (List.Sublist.refl _) hwsub) rfl (List.Sublist.refl _)
        (filter_map_sub _ _ _) hidle2
    split
    · rename_i f hf
      have hfm := List.mem_of_find?_eq_some hf
      split
      · exact rowOk_none hm2 rfl (fun g hg => ⟨hg, consumes_unwanted g src e⟩) (fun p hp => ⟨hp, hx _⟩)
          (fun y hy _ _ => ⟨by simp only [unwantedState, List.mem_filter] at hy; exact hy.1, hx _⟩)
      · have hdsub : (owners (State.drop (unwantedState s src e) f.token)).Sublist (owners s) :=
          owners_sub (filter_map_sub _ _ _) (List.Sublist.refl _) hwsub
        apply rowOk_start (s := s) (hm.nodup.sublist hdsub) (fun n hn => hm.fresh n (hdsub.subset hn))
          hm.pausedOnce (hm.waitingOnce.sublist (filter_map_sub _ _ _)) (Nat.le_refl _)
        · intro e' he'
          simp at he'; subst he'
          refine Or.inr ⟨f.token, rfl, ?_, ?_⟩
          · exact hm.fresh _ (List.mem_append_left _ (List.mem_append_left _ (List.mem_map_of_mem hfm)))
          · intro g hg
            simp only [State.drop, List.mem_filter, bne_iff_ne, ne_eq] at hg
            exact hg.2
        · intro g hg
          simp only [State.drop, List.mem_filter] at hg
          exact Or.inl ⟨hg.1, consumes_unwanted g src e⟩
        · intro p hp; exact Or.inl ⟨hp, hx _⟩
        · intro y hy _ _
          simp only [State.drop, unwantedState, List.mem_filter] at hy
          exact Or.inl ⟨hy.1, hx _⟩
    · exact rowOk_none hm2 rfl (fun g hg => ⟨hg, consumes_unwanted g src e⟩) (fun p hp => ⟨hp, hx _⟩)
        (fun y hy _ _ => ⟨by simp only [unwantedState, List.mem_filter] at hy; exact hy.1, hx _⟩)

theorem rowOk_resetPeer (s : HState) (peer : Nat) (hm : MFacts s) :
    RowOk s (.resetPeer peer) (s.onResetPeer peer) := by
  unfold State.onResetPeer
  let S : HState := { s with paused := s.paused.filter (·.1.key.peer != peer) }
  show RowOk s _ (S.start)
  rw [hStart_andThen]
  have hsub : (owners S).Sublist (owners s) :=
    owners_sub (List.Sublist.refl _) (filter_map_sub s.paused _ _) (List.Sublist.refl _)
  apply rowOk_start (s := s) (s1 := S) (hm.nodup.sublist hsub) (fun n hn => hm.fresh n (hsub.subset hn))
    (hm.pausedOnce.sublist (filter_map_sub s.paused _ _)) hm.waitingOnce (Nat.le_refl _)
  · simp
  · intro g hg; exact Or.inl ⟨hg, by unfold consumes; cases g.stage <;> rfl⟩
  · intro p hp'
    exact Or.inl ⟨(List.mem_filter.mp hp').1, by simp⟩
  · intro y hy _ _
    exact Or.inl ⟨hy, by simp⟩

/-- Every row of the machine, as `RowOk` reads it. -/
theorem rowOk (s : HState) (x : History.Input Token) (hm : MFacts s) : RowOk s x (s.step x) := by
  have ign : ∀ (t : Token), xTok x = some t → ∀ f, s.fill? t = some f → consumes f x = false →
      (∀ t', x ≠ .timerFired t') → RowOk s x (Stepped.none s) := fun t hx f hf hc hnt =>
    rowOk_same hm (consumes_none_of hm hx (fun f' h => by rw [hf] at h; cases h; exact hc)) hnt
  have ign0 : ∀ (t : Token), xTok x = some t → s.fill? t = none → (∀ t', x ≠ .timerFired t') →
      RowOk s x (Stepped.none s) := fun t hx hf hnt =>
    rowOk_same hm (consumes_none_of hm hx (fun f' h => by rw [hf] at h; cases h)) hnt
  cases x with
  | wanted src e => exact rowOk_wanted s src e hm
  | unwanted src e => exact rowOk_unwanted s src e hm
  | timerFired t => exact rowOk_timer s t hm
  | resetPeer peer => exact rowOk_resetPeer s peer hm
  | answered t a =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact ign0 t rfl hf (by simp)
    | some f =>
      obtain ⟨hfm, hft⟩ := fill?_some hf
      dsimp only
      cases hst : f.stage with
      | request failures =>
        have hc : consumes f (.answered t a) = true := by unfold consumes; rw [hst]; simp [hft]
        dsimp only
        unfold State.onAnswer
        cases a with
        | page content ids total off inexact =>
          dsimp only; unfold State.afterPage; split
          · exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
          · exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
        | notModified =>
          dsimp only; unfold State.afterPage; split
          · exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
          · exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
        | failed err =>
          dsimp only; split
          · exact rowOk_backOff hm hc _
          · exact rowOk_endFill hm hc
        | unavailable => exact rowOk_endFill hm hc
      | reading c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | confirming c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | committing => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
  | candidates t ids =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact ign0 t rfl hf (by simp)
    | some f =>
      obtain ⟨hfm, hft⟩ := fill?_some hf
      dsimp only
      cases hst : f.stage with
      | reading content closed failures =>
        have hc : consumes f (.candidates t ids) = true := by unfold consumes; rw [hst]; simp [hft]
        dsimp only
        unfold State.onCandidates
        split
        · exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
        · exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
      | request fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | confirming c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | committing => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
  | confirmed t gone =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact ign0 t rfl hf (by simp)
    | some f =>
      obtain ⟨hfm, hft⟩ := fill?_some hf
      dsimp only
      cases hst : f.stage with
      | confirming content closed failures =>
        have hc : consumes f (.confirmed t gone) = true := by unfold consumes; rw [hst]; simp [hft]
        dsimp only
        exact rowOk_replace hm hfm hc _ _ (by simp [hEffTok, State.token]) (by simp) (fun g => by simp [StageEvid]) (by simp) (fun _ => rfl)
      | request fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | reading c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | committing => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
  | confirmFailed t err =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact ign0 t rfl hf (by simp)
    | some f =>
      obtain ⟨hfm, hft⟩ := fill?_some hf
      dsimp only
      cases hst : f.stage with
      | confirming content closed failures =>
        have hc : consumes f (.confirmFailed t err) = true := by unfold consumes; rw [hst]; simp [hft]
        dsimp only
        split
        · exact rowOk_backOff hm hc _
        · exact rowOk_endFill hm hc
      | request fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | reading c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | committing => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
  | committed t r =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact ign0 t rfl hf (by simp)
    | some f =>
      obtain ⟨hfm, hft⟩ := fill?_some hf
      dsimp only
      cases hst : f.stage with
      | committing =>
        have hc : consumes f (.committed t r) = true := by unfold consumes; rw [hst]; simp [hft]
        cases r with
        | raced => exact rowOk_backOff hm hc _
        | applied => exact rowOk_endFill hm hc
        | stale => exact rowOk_endFill hm hc
        | guarded => exact rowOk_endFill hm hc
      | request fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | reading c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)
      | confirming c cl fl => exact ign t rfl f hf (by unfold consumes; rw [hst]) (by simp)

/-! ### The drain's weight: every fed-back input and every withdrawn want lowers it -/

def fedBack : History.Input Token → Bool
  | .answered .. | .candidates .. | .confirmed .. | .confirmFailed .. | .committed .. => true
  | _ => false

theorem sum_filter_out {α : Type} (g : α → Nat) (p : α → Bool) : ∀ (l : List α) (y : α), y ∈ l → p y = false →
    ((l.filter p).map g).sum + g y ≤ (l.map g).sum
  | [], _, hy, _ => by simp at hy
  | x :: rest, y, hy, hp => by
    simp only [List.filter_cons, List.map_cons, List.sum_cons]
    rcases List.mem_cons.mp hy with rfl | hy
    · rw [hp]; simp only [Bool.false_eq_true, ite_false]
      have := sum_filter_le rest p g; omega
    · have := sum_filter_out g p rest y hy hp
      split <;> simp <;> omega

theorem weight_start {s1 : HState} {E : Array (History.Effect Token)} {B : Nat} (h : hmW s1 + hEffSum E.toList < B) :
    hmW ((Stepped.mk s1 E).andThen State.start).state + hEffSum ((Stepped.mk s1 E).andThen State.start).effects.toList
      < B := by
  have := (start_rel s1).weight
  show hmW s1.start.state + hEffSum (E ++ s1.start.effects).toList < B
  simp only [Array.toList_append, hEffSum, List.map_append, List.sum_append] at this h ⊢
  omega

/-- `wantW` reads only whether a want's entry runs, pauses or backs off: a state where each of those that held still
holds weighs its wants no more. -/
theorem wantW_le_of {s s' : HState} {w : Source × Entry}
    (h : (s.running.any (·.entry == w.2) || s.isPaused w.2 || s.backingOff w.2) = true →
      (s'.running.any (·.entry == w.2) || s'.isPaused w.2 || s'.backingOff w.2) = true) : wantW s' w ≤ wantW s w := by
  unfold wantW
  by_cases hc : (s.running.any (·.entry == w.2) || s.isPaused w.2 || s.backingOff w.2) = true
  · simp only [hc, h hc, ite_true, Nat.le_refl]
  · simp only [hc]; split <;> simp

theorem wantW_eq_of {s s' : HState} {w : Source × Entry}
    (h : (s'.running.any (·.entry == w.2) || s'.isPaused w.2 || s'.backingOff w.2) =
      (s.running.any (·.entry == w.2) || s.isPaused w.2 || s.backingOff w.2)) : wantW s' w = wantW s w := by
  unfold wantW; rw [h]

def stageW (st : Stage Token) : Nat :=
  match st with
  | .request _ => 9
  | .reading .. => 7
  | .confirming .. => 4
  | .committing => 2

theorem fillW_eq (f : Fill Token) : fillW f = stageW f.stage := by
  unfold fillW stageW; cases f.stage <;> rfl

theorem sum_replace_none (f : Fill Token) (T : Token) (st : Stage Token) :
    ∀ l : List (Fill Token), (∀ g ∈ l, g.token ≠ f.token) → l.map (replaceFn f T st) = l
  | [], _ => rfl
  | g :: rest, h => by
    simp only [List.map_cons]
    have hg : replaceFn f T st g = g := by
      unfold replaceFn; split
      · rename_i he; exact absurd (by simpa using he) (h g (List.mem_cons_self ..))
      · rfl
    rw [hg, sum_replace_none f T st rest (fun g' hg' => h g' (List.mem_cons_of_mem _ hg'))]

theorem sum_replace (f : Fill Token) (T : Token) (st : Stage Token) :
    ∀ l : List (Fill Token), (l.map (·.token.n)).Nodup → f ∈ l →
      ((l.map (replaceFn f T st)).map fillW).sum + fillW f = (l.map fillW).sum + stageW st
  | [], _, hf => by simp at hf
  | g :: rest, hn, hf => by
    rw [List.map_cons, List.nodup_cons] at hn
    simp only [List.map_cons, List.sum_cons]
    by_cases hgt : g.token = f.token
    · have hfr : f ∉ rest := fun hm => hn.1 (by rw [hgt]; exact List.mem_map_of_mem hm)
      have hgf : g = f := by rcases List.mem_cons.mp hf with h | h; exact h.symm; exact absurd h hfr
      subst hgf
      have hnone : ∀ g' ∈ rest, g'.token ≠ g.token := fun g' hg' he =>
        hn.1 (by rw [← he]; exact List.mem_map_of_mem hg')
      rw [sum_replace_none g T st rest hnone]
      have : fillW (replaceFn g T st g) = stageW st := by simp [replaceFn, fillW_eq]
      omega
    · have hfr : f ∈ rest := by rcases List.mem_cons.mp hf with h | h; exact absurd (by rw [h]) hgt; exact h
      have := sum_replace f T st rest hn.2 hfr
      have hg : replaceFn f T st g = g := by unfold replaceFn; simp [hgt]
      rw [hg]; omega

theorem weight_replace {s : HState} {f : Fill Token} (hm : MFacts s) (hf : f ∈ s.running) (st : Stage Token)
    (e : History.Effect Token) (hw : stageW st + hEffW e < fillW f + 1) :
    hmW (s.replace f st) + hEffSum [e] < hmW s + 1 := by
  have h1 := sum_replace f s.token st s.running (running_nodup hm.nodup) hf
  have hwant : (s.wanted.map (wantW (s.replace f st))).sum = (s.wanted.map (wantW s)).sum := by
    congr 1
    apply List.map_congr_left
    intro w _
    apply wantW_eq_of
    rw [replace_eq]
    simp only [State.isPaused, State.backingOff]
    rw [any_map_congr _ _ (fun g => by simp only [(replaceFn_entry f s.token st g).1])]
  unfold hmW
  have hw' : (s.replace f st).wanted = s.wanted := rfl
  have hr' : (s.replace f st).running = s.running.map (replaceFn f s.token st) := rfl
  rw [hw', hwant, hr']
  simp only [hEffSum, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil] at h1 ⊢
  omega

theorem cond_iff (s : HState) (e : Entry) :
    (s.running.any (·.entry == e) || s.isPaused e || s.backingOff e) = true ↔
      (∃ g ∈ s.running, g.entry = e) ∨ (∃ p ∈ s.paused, p.1 = e) ∨ ∃ y ∈ s.waiting, y.entry = e ∧ y.timer.isSome := by
  simp [State.isPaused, State.backingOff, List.any_eq_true, or_assoc]

theorem weight_endFill {s : HState} {f : Fill Token} (hm : MFacts s) (hf : f ∈ s.running) :
    hmW (s.endFill f).state + hEffSum (s.endFill f).effects.toList < hmW s + 1 := by
  let S : HState := { s with running := s.running.filter (·.token != f.token), nextToken := s.nextToken + 1, paused := (f.entry, s.token) :: s.paused.filter (·.1 != f.entry), waiting := s.waiting.filter (·.entry != f.entry) }
  show hmW ((Stepped.mk S #[.startTimer s.token pauseMillis]).andThen State.start).state +
    hEffSum ((Stepped.mk S #[.startTimer s.token pauseMillis]).andThen State.start).effects.toList < _
  apply weight_start
  have hwant : (s.wanted.map (wantW S)).sum ≤ (s.wanted.map (wantW s)).sum := by
    apply sum_le_map
    intro w _
    apply wantW_le_of
    rw [cond_iff, cond_iff]
    by_cases hwe : f.entry = w.2
    · intro _; exact Or.inr (Or.inl ⟨(f.entry, s.token), by simp [S], hwe⟩)
    · rintro (⟨g, hg, hge⟩ | ⟨p, hp, hpe⟩ | ⟨y, hy, hye, hyt⟩)
      · refine Or.inl ⟨g, ?_, hge⟩
        simp only [S, List.mem_filter, bne_iff_ne, ne_eq]
        exact ⟨hg, fun ht => hwe (by rw [← tok_eq_of_nodup hm.nodup hf hg ht]; exact hge)⟩
      · exact Or.inr (Or.inl ⟨p, by simp [S, hp, hpe, Ne.symm hwe], hpe⟩)
      · exact Or.inr (Or.inr ⟨y, by simp [S, hy, hye, Ne.symm hwe], hye, hyt⟩)
  have hrun := sum_filter_out fillW (·.token != f.token) s.running f hf (by simp)
  have hfw : 2 ≤ fillW f := by unfold fillW; split <;> omega
  unfold hmW
  show (S.wanted.map (wantW S)).sum + (S.running.map fillW).sum + hEffSum [_] < _
  simp only [hEffSum, hEffW, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
  have : S.wanted = s.wanted := rfl
  rw [this]
  have : S.running = s.running.filter (·.token != f.token) := rfl
  rw [this]
  omega

theorem weight_backOff {s : HState} {f : Fill Token} (hm : MFacts s) (hf : f ∈ s.running) (failures : Nat) :
    hmW (s.backOff f failures).state + hEffSum (s.backOff f failures).effects.toList < hmW s + 1 := by
  let S : HState := { s with running := s.running.filter (·.token != f.token), nextToken := s.nextToken + 1, waiting := { entry := f.entry, timer := some s.token, failures } :: s.waiting.filter (·.entry != f.entry) }
  show hmW ((Stepped.mk S #[.startTimer s.token (Account.retryDelay failures)]).andThen State.start).state +
    hEffSum ((Stepped.mk S #[.startTimer s.token (Account.retryDelay failures)]).andThen State.start).effects.toList < _
  apply weight_start
  have hwant : (s.wanted.map (wantW S)).sum ≤ (s.wanted.map (wantW s)).sum := by
    apply sum_le_map
    intro w _
    apply wantW_le_of
    rw [cond_iff, cond_iff]
    by_cases hwe : f.entry = w.2
    · intro _; exact Or.inr (Or.inr ⟨{ entry := f.entry, timer := some s.token, failures }, by simp [S], hwe, rfl⟩)
    · rintro (⟨g, hg, hge⟩ | ⟨p, hp, hpe⟩ | ⟨y, hy, hye, hyt⟩)
      · refine Or.inl ⟨g, ?_, hge⟩
        simp only [S, List.mem_filter, bne_iff_ne, ne_eq]
        exact ⟨hg, fun ht => hwe (by rw [← tok_eq_of_nodup hm.nodup hf hg ht]; exact hge)⟩
      · exact Or.inr (Or.inl ⟨p, hp, hpe⟩)
      · exact Or.inr (Or.inr ⟨y, by simp [S, hy, hye, Ne.symm hwe], hye, hyt⟩)
  have hrun := sum_filter_out fillW (·.token != f.token) s.running f hf (by simp)
  have hfw : 2 ≤ fillW f := by unfold fillW; split <;> omega
  unfold hmW
  show (S.wanted.map (wantW S)).sum + (S.running.map fillW).sum + hEffSum [_] < _
  simp only [hEffSum, hEffW, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
  have : S.wanted = s.wanted := rfl
  rw [this]
  have : S.running = s.running.filter (·.token != f.token) := rfl
  rw [this]
  omega

theorem wanted_drop_weight {s s' : HState} {src : Source} {e : Entry} (hw : (src, e) ∈ s.wanted)
    (hs : s'.wanted = s.wanted.filter (· != (src, e)))
    (heq : ∀ w ∈ s'.wanted, wantW s' w = wantW s w) :
    (s'.wanted.map (wantW s')).sum + 1 ≤ (s.wanted.map (wantW s)).sum := by
  have h1 : (s'.wanted.map (wantW s')).sum = (s'.wanted.map (wantW s)).sum := by
    congr 1; exact List.map_congr_left heq
  rw [h1, hs]
  have := sum_filter_out (wantW s) (· != (src, e)) s.wanted (src, e) hw (by simp)
  have := wantW_pos s (src, e)
  omega

/-- A withdrawn want the machine holds lowers the weight. -/
theorem unwanted_weight (s : HState) (src : Source) (e : Entry) (hm : MFacts s) (hw : (src, e) ∈ s.wanted) :
    hmW (s.onUnwanted src e).state + hEffSum (s.onUnwanted src e).effects.toList < hmW s := by
  unfold State.onUnwanted
  dsimp only
  split
  · simp only [Stepped.none, hEffSum, Array.toList_empty, List.map_nil, List.sum_nil]
    unfold hmW
    have := wanted_drop_weight (s' := { s with wanted := s.wanted.filter (· != (src, e)) }) hw rfl
      (fun w _ => rfl)
    simp only at this ⊢
    omega
  · rename_i hany
    have hk : ∀ w ∈ (unwantedState s src e).wanted, w.2.key ≠ e.key := fun w hw' hk =>
      hany (List.any_eq_true.mpr ⟨w, hw', by simp [hk]⟩)
    have heq2 : ∀ w ∈ (unwantedState s src e).wanted, wantW (unwantedState s src e) w = wantW s w := by
      intro w hw'
      apply wantW_eq_of
      simp only [unwantedState, State.isPaused, State.backingOff]
      rw [any_filter_of _ _ _ (fun y _ hy => by
        simp only [Bool.and_eq_true, beq_iff_eq] at hy
        simp [hy.1, hk w hw'])]
    have hdrop := wanted_drop_weight hw rfl heq2
    split
    · rename_i f hf
      have hfm := List.mem_of_find?_eq_some hf
      have hfk : f.entry.key = e.key := by have := List.find?_some hf; simpa using this
      split
      · show hmW (unwantedState s src e) + hEffSum [] < hmW s
        simp only [hEffSum, List.map_nil, List.sum_nil]
        unfold hmW
        have : (unwantedState s src e).running = s.running := rfl
        rw [this]
        omega
      · rename_i hst
        apply weight_start
        have hfw : 4 ≤ fillW f := by
          unfold fillW; split
          · omega
          · omega
          · omega
          · rename_i h; exact absurd h hst
        have hrun := sum_filter_out fillW (·.token != f.token) s.running f hfm (by simp)
        have heq3 : ∀ w ∈ (State.drop (unwantedState s src e) f.token).wanted,
            wantW (State.drop (unwantedState s src e) f.token) w = wantW (unwantedState s src e) w := by
          intro w hw'
          apply wantW_eq_of
          simp only [State.drop, State.isPaused, State.backingOff]
          congr 2
          apply any_filter_of
          intro g hg hge
          simp only [beq_iff_eq] at hge
          simp only [bne_iff_ne, ne_eq]
          intro ht
          have := tok_eq_of_nodup hm.nodup hfm hg ht
          subst this
          exact hk w hw' (by rw [← hge, hfk])
        have hw3 : (State.drop (unwantedState s src e) f.token).wanted = (unwantedState s src e).wanted := rfl
        have hr3 : (State.drop (unwantedState s src e) f.token).running = s.running.filter (·.token != f.token) := rfl
        have : ((State.drop (unwantedState s src e) f.token).wanted.map
            (wantW (State.drop (unwantedState s src e) f.token))).sum =
            ((unwantedState s src e).wanted.map (wantW (unwantedState s src e))).sum := by
          rw [hw3]; congr 1; exact List.map_congr_left (fun w hw' => heq3 w (hw3 ▸ hw'))
        have hH : hmW (State.drop (unwantedState s src e) f.token) =
            ((unwantedState s src e).wanted.map (wantW (unwantedState s src e))).sum +
              ((s.running.filter (·.token != f.token)).map fillW).sum := by
          rw [← this, ← hr3]; rfl
        have hs : hmW s = (s.wanted.map (wantW s)).sum + (s.running.map fillW).sum := rfl
        have hgoal : hmW (State.drop (unwantedState s src e) f.token) + hEffSum [History.Effect.cancel f.token] <
            hmW s := by
          rw [hH, hs]
          simp only [hEffSum, hEffW, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
          omega
        exact hgoal
    · show hmW (unwantedState s src e) + hEffSum [] < hmW s
      simp only [hEffSum, List.map_nil, List.sum_nil]
      unfold hmW
      have : (unwantedState s src e).running = s.running := rfl
      rw [this]
      omega

theorem weight_none (s : HState) : hmW (Stepped.none s).state + hEffSum (Stepped.none s).effects.toList < hmW s + 1 := by
  simp [Stepped.none, hEffSum]

/-- Every fed-back input lowers the machine's weight and its effects' below the input's own (1). -/
theorem row_weight (s : HState) (x : History.Input Token) (hm : MFacts s) (hk : fedBack x = true) :
    hmW (s.step x).state + hEffSum (s.step x).effects.toList < hmW s + 1 := by
  cases x with
  | wanted => simp [fedBack] at hk
  | unwanted => simp [fedBack] at hk
  | timerFired => simp [fedBack] at hk
  | resetPeer => simp [fedBack] at hk
  | answered t a =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact weight_none s
    | some f =>
      have hfm := (fill?_some hf).1
      dsimp only
      cases hst : f.stage with
      | request failures =>
        dsimp only
        unfold State.onAnswer
        cases a with
        | page content ids total off inexact =>
          dsimp only; unfold State.afterPage; split
          · exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
          · exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
        | notModified =>
          dsimp only; unfold State.afterPage; split
          · exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
          · exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
        | failed err =>
          dsimp only; split
          · exact weight_backOff hm hfm _
          · exact weight_endFill hm hfm
        | unavailable => exact weight_endFill hm hfm
      | reading => exact weight_none s
      | confirming => exact weight_none s
      | committing => exact weight_none s
  | candidates t ids =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact weight_none s
    | some f =>
      have hfm := (fill?_some hf).1
      dsimp only
      cases hst : f.stage with
      | reading content closed failures =>
        dsimp only
        unfold State.onCandidates
        split
        · exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
        · exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
      | request => exact weight_none s
      | confirming => exact weight_none s
      | committing => exact weight_none s
  | confirmed t gone =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact weight_none s
    | some f =>
      have hfm := (fill?_some hf).1
      dsimp only
      cases hst : f.stage with
      | confirming content closed failures =>
        exact weight_replace hm hfm _ _ (by rw [fillW_eq, hst]; simp [stageW, hEffW])
      | request => exact weight_none s
      | reading => exact weight_none s
      | committing => exact weight_none s
  | confirmFailed t err =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact weight_none s
    | some f =>
      have hfm := (fill?_some hf).1
      dsimp only
      cases hst : f.stage with
      | confirming content closed failures =>
        dsimp only; split
        · exact weight_backOff hm hfm _
        · exact weight_endFill hm hfm
      | request => exact weight_none s
      | reading => exact weight_none s
      | committing => exact weight_none s
  | committed t r =>
    simp only [State.step]
    cases hf : s.fill? t with
    | none => exact weight_none s
    | some f =>
      have hfm := (fill?_some hf).1
      dsimp only
      cases hst : f.stage with
      | committing =>
        cases r with
        | raced => exact weight_backOff hm hfm _
        | applied => exact weight_endFill hm hfm
        | stale => exact weight_endFill hm hfm
        | guarded => exact weight_endFill hm hfm
      | request => exact weight_none s
      | reading => exact weight_none s
      | confirming => exact weight_none s

end Model

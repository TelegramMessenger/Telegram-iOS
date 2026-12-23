import Proofs.ChatList.Link

/-!
The chat list's drain measure (M4 Task 4). In a quiescent run no page fails, so the failed answers already in the inbox
only ever go (`clFails`); below that, every perform, answer, timer and delivered input lowers a weight (`clWeight`):
effects, requests and inputs are weighted along a fill's pipeline, and the machine by its wanted holes (a hole not yet
started weighs more than a whole fill) and its running fill.
-/

namespace Model

open SyncCore SyncCore.ChatList

def effW : ChatList.Effect Token → Nat
  | .send .. => 7
  | .commit .. => 3
  | .startTimer .. => 3
  | .cancel .. => 1

def inW : ChatList.Input Token → Nat
  | .answered .. => 5
  | .committed .. => 2
  | .timerFired .. => 1
  | _ => 1

def isFail : ChatList.Input Token → Bool
  | .answered _ .stale | .answered _ (.failed _) => true
  | _ => false

def holeW (s : ChatList.State) (h : ChatList.Hole) : Nat :=
  if s.running.map (·.hole) = some h then 1 else 11

def runW : Option ChatList.Running → Nat
  | none => 0
  | some (.request ..) => 2
  | some (.commit ..) => 1

def mW (s : ChatList.State) : Nat := (s.wanted.map (holeW s)).sum + runW s.running

def effSum (l : List (ChatList.Effect Token)) : Nat := (l.map effW).sum

def clWeight (w : ChatListWorld) : Nat :=
  effSum w.effects + 6 * w.requests.length + (w.inbox.map inW).sum + 2 * w.timers.length +
    (w.core.map mW).getD 0

def clFails (w : ChatListWorld) : Nat := (w.inbox.filter isFail).length

theorem sum_holeW_le {s s' : ChatList.State} (l : List ChatList.Hole)
    (h : ∀ x ∈ l, holeW s' x ≤ holeW s x) : (l.map (holeW s')).sum ≤ (l.map (holeW s)).sum := by
  induction l with
  | nil => simp
  | cons x rest ih =>
    simp only [List.map_cons, List.sum_cons]
    have := h x List.mem_cons_self
    have := ih (fun y hy => h y (List.mem_cons_of_mem _ hy))
    omega

theorem holeW_none {s : ChatList.State} (hr : s.running = none) (x : ChatList.Hole) : holeW s x = 11 := by
  simp [holeW, hr]

theorem holeW_le (s : ChatList.State) (x : ChatList.Hole) : holeW s x ≤ 11 := by
  unfold holeW; split <;> omega

theorem holeW_started (s : ChatList.State) (h x : ChatList.Hole) :
    holeW (s.started h) x = if x = h then 1 else 11 := by
  simp only [holeW, ChatList.State.started, Option.map_some, ChatList.Running.hole, Option.some.injEq]
  by_cases hx : x = h
  · simp [hx]
  · simp [hx, Ne.symm hx]

theorem sum_started (s : ChatList.State) (h : ChatList.Hole) :
    ∀ l : List ChatList.Hole, h ∈ l → (l.map (holeW (s.started h))).sum + 10 ≤ 11 * l.length := by
  intro l hl
  induction l with
  | nil => simp at hl
  | cons x rest ih =>
    simp only [List.map_cons, List.sum_cons, List.length_cons, holeW_started]
    have hle : ∀ l : List ChatList.Hole, (l.map (holeW (s.started h))).sum ≤ 11 * l.length := by
      intro l
      induction l with
      | nil => simp
      | cons y r ihr => simp only [List.map_cons, List.sum_cons, List.length_cons]; have := holeW_le (s.started h) y; omega
    by_cases hxh : x = h
    · simp only [hxh, ite_true]; have := hle rest; omega
    · simp only [hxh, ite_false]
      have hl' : h ∈ rest := by
        rcases List.mem_cons.mp hl with h0 | h0
        · exact absurd h0.symm hxh
        · exact h0
      have := ih hl'; omega

theorem sum_none {s : ChatList.State} (hr : s.running = none) :
    ∀ l : List ChatList.Hole, (l.map (holeW s)).sum = 11 * l.length := by
  intro l
  induction l with
  | nil => simp
  | cons y r ih => simp only [List.map_cons, List.sum_cons, List.length_cons, holeW_none hr, ih]; omega

/-- `start` never adds weight: it sends a page only for a wanted hole, which then weighs 1 instead of 11. -/
theorem start_weight (s : ChatList.State) :
    mW (s.start : ChatList.Stepped Token).state + effSum (s.start : ChatList.Stepped Token).effects.toList ≤ mW s := by
  rcases start_cases (H := Token) s with ⟨h, hr, hn, he⟩ | ⟨_, he⟩
  · rw [he]
    have hmem := (nextHole_mem hn).1
    have h1 := sum_started s h s.wanted hmem
    have h2 := sum_none hr s.wanted
    simp only [mW, effSum, hr]
    have hw : (s.started h).wanted = s.wanted := rfl
    have hrun : (s.started h).running = some (.request s.token h (s.failuresOf h)) := rfl
    rw [hw, hrun]
    simp only [runW, List.map, effW, List.sum_cons, List.sum_nil]
    omega
  · rw [he]; simp [effSum]

theorem start_weight_of {s1 : ChatList.State} {E : Array (ChatList.Effect Token)} (hE : effSum E.toList = 0) :
    mW ((ChatList.Stepped.mk s1 E).andThen ChatList.State.start).state +
      effSum ((ChatList.Stepped.mk s1 E).andThen ChatList.State.start).effects.toList ≤ mW s1 := by
  have := start_weight s1
  simp only [ChatList.Stepped.andThen_state, ChatList.Stepped.andThen_effects, Array.toList_append, effSum,
    List.map_append, List.sum_append] at this ⊢
  simp only [effSum] at hE
  omega

theorem sum_drop_running {s s1 : ChatList.State} {h : ChatList.Hole} (hrun : s.running.map (·.hole) = some h)
    (hr1 : s1.running = none) :
    ∀ l : List ChatList.Hole, ((l.filter (· != h)).map (holeW s1)).sum ≤ (l.map (holeW s)).sum := by
  intro l
  induction l with
  | nil => simp
  | cons x rest ih =>
    simp only [List.filter_cons, List.map_cons, List.sum_cons]
    by_cases hx : x = h
    · simp only [hx, bne_self_eq_false, Bool.false_eq_true, ite_false]; omega
    · have : (x != h) = true := by simpa using hx
      simp only [this, ite_true, List.map_cons, List.sum_cons, holeW_none hr1]
      have : holeW s x = 11 := by simp [holeW, hrun, Ne.symm hx]
      omega

/-- The state after a commit ended: nothing running, its hole no longer wanted or waiting. -/
def dropHole (s : ChatList.State) (h : ChatList.Hole) : ChatList.State :=
  { s with running := none, wanted := s.wanted.filter (· != h), waiting := s.waiting.filter (·.hole != h) }

/-- The state after a backoff's timer `t` fired: its hole is ready again (forgotten if no view wants it). -/
def clearTimer (s : ChatList.State) (t : Token) : ChatList.State :=
  { s with waiting := s.waitingAfterTimer t }

/-- A delivered input that is not a failure lowers the machine's weight and its effects' below the input's own. -/
theorem feed_weight (s : ChatList.State) (x : ChatList.Input Token) (hk : clFeedback x = true)
    (hf : isFail x = false) : mW (s.step x).state + effSum (s.step x).effects.toList + 1 ≤ mW s + inW x := by
  cases x with
  | wanted h => simp [clFeedback] at hk
  | unwanted h => simp [clFeedback] at hk
  | answered t a =>
    simp only [ChatList.State.step]
    split
    · rename_i token h f hr
      split
      · unfold ChatList.State.onAnswer
        cases a with
        | stale => simp [isFail] at hf
        | failed e => simp [isFail] at hf
        | page c =>
          have hw : holeW { s with nextToken := s.nextToken + 1, running := some (.commit s.token h) } = holeW s := by
            funext y; simp [holeW, hr, ChatList.Running.hole]
          simp only [mW, effSum, hw, hr, runW, inW, List.map, effW, List.sum_cons, List.sum_nil]
          omega
        | notModified =>
          have hw : holeW { s with nextToken := s.nextToken + 1, running := some (.commit s.token h) } = holeW s := by
            funext y; simp [holeW, hr, ChatList.Running.hole]
          simp only [mW, effSum, hw, hr, runW, inW, List.map, effW, List.sum_cons, List.sum_nil]
          omega
      · simp [effSum, inW]
    · simp [effSum, inW]
  | committed t c =>
    simp only [ChatList.State.step]
    split
    · rename_i token h hr
      split
      · have hrow : (s.onCommitted h : ChatList.Stepped Token) = (dropHole s h).start := rfl
        rw [hrow, start_andThen]
        have h1 := start_weight_of (s1 := dropHole s h) (E := #[]) (by simp [effSum])
        have h2 := sum_drop_running (s := s) (s1 := dropHole s h) (h := h) (by simp [hr, ChatList.Running.hole]) rfl
          s.wanted
        simp only [mW] at h1 h2 ⊢
        have hw : (dropHole s h).wanted = s.wanted.filter (· != h) := rfl
        have hn : (dropHole s h).running = none := rfl
        rw [hw, hn] at h1; rw [hr]; simp only [runW, inW] at h1 ⊢
        omega
      · simp [effSum, inW]
    · simp [effSum, inW]
  | timerFired t =>
    simp only [ChatList.State.step]
    have hrow : (s.onTimerFired t : ChatList.Stepped Token) =
        if s.waiting.any (·.timer == some t) then (clearTimer s t).start else ChatList.Stepped.none s := rfl
    rw [hrow]
    split
    · rw [start_andThen]
      have h1 := start_weight_of (s1 := clearTimer s t) (E := #[]) (by simp [effSum])
      have hw : holeW (clearTimer s t) = holeW s := by funext y; simp [holeW, clearTimer]
      have hm : mW (clearTimer s t) = mW s := by unfold mW; rw [hw]; rfl
      rw [hm] at h1
      simp only [inW]
      omega
    · simp [effSum, inW]

/-! ### The store's measure: each hole weighs one and the dialogs it covers -/

def coverCount (dialogs : List ClDialog) (h : ChatList.HoleIndex) : Nat := (dialogs.filter fun d => h.covers d.key).length

def clH (w : ChatListWorld) : Nat := (w.store.holes.map fun h => 1 + coverCount w.dialogs h).sum

theorem sum_erase {l : List ChatList.HoleIndex} {h : ChatList.HoleIndex} (f : ChatList.HoleIndex → Nat) (hm : h ∈ l) :
    ((l.erase h).map f).sum + f h = (l.map f).sum := by
  induction l with
  | nil => simp at hm
  | cons x rest ih =>
    by_cases hx : x = h
    · subst hx; simp; omega
    · have hm' : h ∈ rest := by
        rcases List.mem_cons.mp hm with h0 | h0
        · exact absurd h0.symm hx
        · exact h0
      rw [List.erase_cons_tail (by simpa using hx)]
      simp only [List.map_cons, List.sum_cons]
      have := ih hm'; omega

theorem filter_length_le {α : Type} (l : List α) (q q' : α → Bool) (h : ∀ x ∈ l, q x = true → q' x = true) :
    (l.filter q).length ≤ (l.filter q').length := by
  induction l with
  | nil => simp
  | cons x rest ih =>
    have ih' := ih (fun y hy => h y (List.mem_cons_of_mem _ hy))
    simp only [List.filter_cons]
    by_cases hq : q x = true
    · simp [hq, h x List.mem_cons_self hq]; omega
    · simp only [hq, Bool.false_eq_true, ite_false]
      split <;> simp <;> omega

theorem filter_length_lt {α : Type} (l : List α) (q q' : α → Bool) (h : ∀ x ∈ l, q x = true → q' x = true)
    {y : α} (hy : y ∈ l) (hq' : q' y = true) (hq : q y = false) : (l.filter q).length < (l.filter q').length := by
  induction l with
  | nil => simp at hy
  | cons x rest ih =>
    have hle := filter_length_le rest q q' (fun z hz => h z (List.mem_cons_of_mem _ hz))
    simp only [List.filter_cons]
    rcases List.mem_cons.mp hy with rfl | hy'
    · simp [hq, hq']; omega
    · have := ih (fun z hz => h z (List.mem_cons_of_mem _ hz)) hy'
      by_cases hqx : q x = true
      · simp [hqx, h x List.mem_cons_self hqx]; omega
      · simp only [hqx, Bool.false_eq_true, ite_false]
        split <;> simp <;> omega

theorem covers_of_below {h k j : ChatList.HoleIndex} (hk : h.covers k = true) (hpos : 0 < k.timestamp)
    (hj : k.covers j = true) : h.covers j = true := by
  have hk_ne : (k == Model.ChatList.topIndex) = false := by
    cases k; simp [Model.ChatList.topIndex] at hpos ⊢; omega
  simp only [ChatList.HoleIndex.covers, hk_ne, Bool.false_or] at hj
  simp only [ChatList.HoleIndex.covers, Bool.or_eq_true] at hk ⊢
  rcases hk with hk | hk
  · exact Or.inl hk
  · exact Or.inr (above_trans hk hj)

theorem not_covers_self {k : ChatList.HoleIndex} (hpos : 0 < k.timestamp) : k.covers k = false := by
  have hk_ne : (k == Model.ChatList.topIndex) = false := by
    cases k; simp [Model.ChatList.topIndex] at hpos ⊢; omega
  simp [ChatList.HoleIndex.covers, hk_ne, above_irrefl]

/-- A write over a hole the store has, with a page below it, never raises the measure. -/
theorem write_H_le {dialogs : List ClDialog} {st : ChatListStore} {h : ChatList.HoleIndex} {page : Page}
    (hm : h ∈ st.holes) (hp : ∀ p, page = some p → h.covers p.key = true ∧ 0 < p.key.timestamp) :
    ((st.write h page).holes.map fun x => 1 + coverCount dialogs x).sum ≤
      (st.holes.map fun x => 1 + coverCount dialogs x).sum := by
  have he := sum_erase (fun x => 1 + coverCount dialogs x) hm
  cases page with
  | none => simp only [ChatListStore.write]; omega
  | some p =>
    obtain ⟨hc, hpos⟩ := hp p rfl
    have hle : coverCount dialogs p.key ≤ coverCount dialogs h :=
      filter_length_le _ _ _ (fun d _ hd => covers_of_below hc hpos hd)
    simp only [ChatListStore.write, List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons,
      List.sum_nil]
    omega

/-- The write of a fresh page (its dialog one of the server's) lowers the measure. -/
theorem write_H_lt {dialogs : List ClDialog} {st : ChatListStore} {h : ChatList.HoleIndex} {page : Page}
    (hm : h ∈ st.holes) (hp : ∀ p, page = some p → h.covers p.key = true ∧ 0 < p.key.timestamp ∧ p ∈ dialogs) :
    ((st.write h page).holes.map fun x => 1 + coverCount dialogs x).sum <
      (st.holes.map fun x => 1 + coverCount dialogs x).sum := by
  have he := sum_erase (fun x => 1 + coverCount dialogs x) hm
  cases page with
  | none => simp only [ChatListStore.write]; omega
  | some p =>
    obtain ⟨hc, hpos, hmem⟩ := hp p rfl
    have hlt : coverCount dialogs p.key < coverCount dialogs h :=
      filter_length_lt _ _ _ (fun d _ hd => covers_of_below hc hpos hd) hmem hc (not_covers_self hpos)
    simp only [ChatListStore.write, List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons,
      List.sum_nil]
    omega

end Model

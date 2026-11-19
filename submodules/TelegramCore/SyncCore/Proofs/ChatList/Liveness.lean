import Proofs.ChatList.Measure

/-!
The chat list's liveness (M4 Task 4, spec 7): from every reachable world with a view on the list, quiescent steps reach
one where the M3 world is synced and the chat list is too (`c_synced_reachable`). The M3 run comes first
(`synced_reachable`); then, with the M3 world left as it is, the chat list drains what is in flight (`drain_step`, by
the failed answers and then the weight) and fills the first hole from a quiet world (`fill_cycle`, which lowers the
store's measure), until no hole is left.
-/

namespace Model

open SyncCore SyncCore.ChatList

def Quiet (w : ChatListWorld) : Prop := w.effects = [] ∧ w.requests = [] ∧ w.timers = [] ∧ w.inbox = []

theorem commit_store (w : ChatListWorld) (t : Token) (plan : ChatList.Plan Token) :
    (w.performEffect (.commit t plan)).store = w.store ∨
      ∃ e ∈ w.answered, e.2.1 = plan.hole ∧ plan.hole.index ∈ w.store.holes ∧
        (w.performEffect (.commit t plan)).store = w.store.writePinned plan.hole.index e.2.2 w.pinned := by
  cases hc : plan.content with
  | none => left; simp [ChatListWorld.performEffect, hc]
  | some ct =>
    cases hf : w.answered.find? (·.1 == ct) with
    | none => left; simp [ChatListWorld.performEffect, hc, hf]
    | some entry =>
      obtain ⟨tk, hole, page⟩ := entry
      by_cases hg : (hole == plan.hole && w.store.holes.contains plan.hole.index) = true
      · right
        simp only [Bool.and_eq_true, beq_iff_eq, List.contains_iff_mem] at hg
        refine ⟨(tk, hole, page), List.mem_of_find?_eq_some hf, hg.1, hg.2, ?_⟩
        simp only [ChatListWorld.performEffect, hc, hf, Bool.and_eq_true, beq_iff_eq, List.contains_iff_mem, hg,
          and_self, ite_true]
      · left
        have hg' : ¬(hole = plan.hole ∧ plan.hole.index ∈ w.store.holes) := by simpa using hg
        simp only [ChatListWorld.performEffect, hc, hf]
        simp [hg']

theorem sum_filter_le {α : Type} (l : List α) (p : α → Bool) (f : α → Nat) :
    ((l.filter p).map f).sum ≤ (l.map f).sum := by
  induction l with
  | nil => simp
  | cons x rest ih => simp only [List.filter_cons]; split <;> simp <;> omega

theorem fails_filter_le (l : List (ChatList.Input Token)) (p : ChatList.Input Token → Bool) :
    ((l.filter p).filter isFail).length ≤ (l.filter isFail).length := by
  rw [List.filter_filter]
  exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)

/-- An effect performed: the failed answers do not grow, and below them the weight drops by more than nothing. -/
theorem perform_weight (w : ChatListWorld) (e : ChatList.Effect Token) :
    clFails (w.performEffect e) ≤ clFails w ∧ clWeight (w.performEffect e) < clWeight w + effW e := by
  cases e with
  | send t h =>
    simp only [clFails, clWeight, ChatListWorld.performEffect, List.length_append, List.length_singleton, effW]
    omega
  | startTimer t ms =>
    simp only [clFails, clWeight, ChatListWorld.performEffect, List.length_append, List.length_singleton, effW]
    omega
  | cancel t =>
    have hle : clWeight (w.performEffect (.cancel t)) ≤ clWeight w := by
      simp only [clWeight, ChatListWorld.performEffect]
      exact Nat.add_le_add_right (Nat.add_le_add_right (Nat.add_le_add (Nat.add_le_add_left
        (Nat.mul_le_mul_left _ (List.length_filter_le _ _)) _) (sum_filter_le _ _ _)) _) _
    simp only [clFails, ChatListWorld.performEffect, effW] at hle ⊢
    exact ⟨fails_filter_le _ _, by omega⟩
  | commit t plan =>
    obtain ⟨r, hin, hef, hre, _, hti, hco⟩ := perform_commit_shape w t plan
    simp only [clFails, clWeight, hin, hef, hre, hti, hco, List.filter_append, List.length_append, List.map_append,
      List.sum_append, isFail, List.filter_cons, List.filter_nil, Bool.false_eq_true, ite_false, List.length_nil,
      List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, inW, effW]
    omega

/-- One quiescent step of the drain: a perform, an answer, a timer or a delivered input, whichever is first in flight. It
drops a failed answer, or keeps them and lowers the weight; the store's measure does not rise. -/
theorem drain_step {W : CWorld} (ci : CInv W) {s : ChatList.State} (hc : W.cl.core = some s) (hq : ¬ Quiet W.cl) :
    ∃ c : ClChoice, c.quiescent = true ∧ ∃ cl', W.cl.next c = some cl' ∧ clFails cl' ≤ clFails W.cl ∧
      (clFails cl' < clFails W.cl ∨ clWeight cl' < clWeight W.cl) ∧ clH cl' ≤ clH W.cl := by
  have m := ci.m.on s hc
  have hpages : PagesBelow W.cl := ci.pages
  generalize W.cl = w at hc hq m hpages ⊢
  cases he : w.effects with
  | cons e rest =>
    refine ⟨.perform 0, rfl, ({ w with effects := rest } : ChatListWorld).performEffect e,
      by simp [ChatListWorld.next, he], ?_⟩
    obtain ⟨hf, hwt⟩ := perform_weight { w with effects := rest } e
    have hw0 : clWeight ({ w with effects := rest } : ChatListWorld) + effW e = clWeight w := by
      simp only [clWeight, effSum, he, List.map_cons, List.sum_cons]; omega
    have hf0 : clFails ({ w with effects := rest } : ChatListWorld) = clFails w := rfl
    refine ⟨hf0 ▸ hf, Or.inr (by omega), ?_⟩
    have hfr := perform_frame { w with effects := rest } e
    unfold clH; rw [hfr.2.1]
    cases e with
    | commit t plan =>
      rcases commit_store { w with effects := rest } t plan with hs | ⟨e, hem, heh, hmem, hs⟩
      · rw [hs]; exact Nat.le_refl _
      · rw [hs, writePinned_holes]
        exact write_H_le hmem (fun p hp => by
          have := hpages e hem p hp; rw [heh] at this; exact this)
    | send t h => exact Nat.le_refl _
    | startTimer t ms => exact Nat.le_refl _
    | cancel t => exact Nat.le_refl _
  | nil =>
    cases hr : w.requests with
    | cons r rest =>
      refine ⟨.answer 0, rfl, _, by simp [ChatListWorld.next, hr]; rfl, ?_⟩
      simp only [clFails, clWeight, clH, hr, List.length_cons, List.filter_append,
        List.map_append, List.sum_append, List.length_append, isFail, List.filter_cons, List.filter_nil,
        Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, inW]
      omega
    | nil =>
      cases ht : w.timers with
      | cons t rest =>
        refine ⟨.fire 0, rfl, _, by simp [ChatListWorld.next, ht]; rfl, ?_⟩
        simp only [clFails, clWeight, clH, ht, List.length_cons, List.filter_append,
          List.map_append, List.sum_append, isFail, List.filter_cons, List.filter_nil, Bool.false_eq_true, ite_false,
          List.length_nil, List.length_append, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, inW]
        omega
      | nil =>
        cases hi : w.inbox with
        | nil => exact absurd ⟨he, hr, ht, hi⟩ hq
        | cons x rest =>
          have hc1 : ({ w with inbox := rest } : ChatListWorld).core = some s := hc
          have hfeed : ({ w with inbox := rest } : ChatListWorld).feed x =
              { w with inbox := rest, core := some (s.step x).state, effects := w.effects ++ (s.step x).effects.toList } := by
            unfold ChatListWorld.feed; rw [hc1]
          have hnext : w.next (.deliver 0) = some (({ w with inbox := rest } : ChatListWorld).feed x) := by
            unfold ChatListWorld.next
            simp only [show w.core.isSome = true by simp [hc], ite_true, hi]
            rfl
          refine ⟨.deliver 0, rfl, _, hnext, ?_⟩
          rw [hfeed]
          have hk : clFeedback x = true := m.kinds x (by rw [hi]; exact List.mem_cons_self)
          by_cases hf : isFail x = true
          · simp only [clFails, hi, List.filter_cons, hf, ite_true, List.length_cons, clH]
            exact ⟨Nat.le_succ _, Or.inl (Nat.lt_succ_self _), Nat.le_refl _⟩
          · have hf' : isFail x = false := by simpa using hf
            have hwt := feed_weight s x hk hf'
            simp only [clFails, clWeight, clH, hi, hc, List.filter_cons, hf', Bool.false_eq_true, ite_false,
              List.map_cons, List.sum_cons, Option.map_some, Option.getD_some, effSum, List.map_append,
              List.sum_append] at hwt ⊢
            refine ⟨Nat.le_refl _, Or.inr (by omega), Nat.le_refl _⟩

/-- With nothing in flight, nothing runs, no backoff waits on a timer and no hole is wanted (each would have something
in flight, and with nothing running every wanted hole would back off). -/
theorem quiet_facts {w : ChatListWorld} {s : ChatList.State} (m : MOn w s) (hq : Quiet w) :
    s.running = none ∧ (∀ y ∈ s.waiting, y.timer = none) ∧ s.wanted = [] := by
  obtain ⟨he, hr, ht, hi⟩ := hq
  have hrun : s.running = none := by
    cases hs : s.running with
    | none => rfl
    | some r =>
      cases r with
      | request t h f =>
        rcases m.ev_req t h f hs with h0 | h0 | ⟨_, h0⟩
        · rw [he] at h0; simp at h0
        · rw [hr] at h0; simp at h0
        · rw [hi] at h0; simp at h0
      | commit t h =>
        rcases m.ev_commit t h hs with ⟨_, h0⟩ | ⟨_, h0⟩
        · rw [he] at h0; simp at h0
        · rw [hi] at h0; simp at h0
  have hwait : ∀ y ∈ s.waiting, y.timer = none := by
    intro y hy
    cases hyt : y.timer with
    | none => rfl
    | some t =>
      rcases m.ev_wait y hy t hyt with ⟨_, h0⟩ | h0 | h0
      · rw [he] at h0; simp at h0
      · rw [ht] at h0; simp at h0
      · rw [hi] at h0; simp at h0
  refine ⟨hrun, hwait, ?_⟩
  have hb := nextHole_none (m.idle hrun)
  cases hw : s.wanted with
  | nil => rfl
  | cons h rest =>
    have := hb h (by rw [hw]; exact List.mem_cons_self)
    simp only [ChatList.State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at this
    obtain ⟨y, hy, _, hyt⟩ := this
    rw [hwait y hy] at hyt; simp at hyt

inductive CQuiescentRun : CWorld → CWorld → Prop
  | refl (w : CWorld) : CQuiescentRun w w
  | step : CQuiescentStep w w₁ → CQuiescentRun w₁ w₂ → CQuiescentRun w w₂

theorem CQuiescentRun.trans {a b c : CWorld} (r1 : CQuiescentRun a b) (r2 : CQuiescentRun b c) : CQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem CQuiescentStep.reachable {w w' : CWorld} (h : CReachable w) (s : CQuiescentStep w w') : CReachable w' := by
  cases s with
  | main c _ _ hn => exact .step h (.next _ hn)
  | cl c _ hn => exact .step h (.next _ hn)

theorem CQuiescentRun.reachable {w w' : CWorld} (h : CReachable w) (r : CQuiescentRun w w') : CReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (s.reachable h)

/-- A quiescent chat-list step, lifted: the M3 world stays, and so do the view and whether the core runs. -/
theorem cl_lift {W : CWorld} {c : ClChoice} (hq : c.quiescent = true) {cl' : ChatListWorld} (hn : W.cl.next c = some cl') :
    CQuiescentStep W { W with cl := cl' } ∧ cl'.viewing = W.cl.viewing ∧ cl'.core.isSome = W.cl.core.isSome ∧
      cl'.dialogs = W.cl.dialogs := by
  obtain ⟨h1, _, h3⟩ := cl_next_frame hn
  refine ⟨.cl c hq (by simp [CWorld.next, hn]), ?_, h1, ?_⟩
  · rcases h3 with ⟨_, _, hv⟩ | ⟨peer, rfl, _, _⟩
    · exact hv hq
    · simp [ClChoice.quiescent] at hq
  · rcases h3 with ⟨hd, _, _⟩ | ⟨peer, rfl, _, _⟩
    · exact hd
    · simp [ClChoice.quiescent] at hq

/-- The drain: from a reachable world whose chat-list core runs, chat-list quiescent steps reach a quiet one, the M3
world, the view and the dialogs as they were, the store's measure no higher. -/
theorem drain {W : CWorld} (h : CReachable W) (hc : W.cl.core.isSome = true) :
    ∃ W', CQuiescentRun W W' ∧ W'.main = W.main ∧ Quiet W'.cl ∧ W'.cl.viewing = W.cl.viewing ∧
      W'.cl.core.isSome = true ∧ W'.cl.dialogs = W.cl.dialogs ∧ clH W'.cl ≤ clH W.cl := by
  suffices key : ∀ nf nw, ∀ W : CWorld, CReachable W → W.cl.core.isSome = true → clFails W.cl = nf →
      clWeight W.cl ≤ nw →
      ∃ W', CQuiescentRun W W' ∧ W'.main = W.main ∧ Quiet W'.cl ∧ W'.cl.viewing = W.cl.viewing ∧
        W'.cl.core.isSome = true ∧ W'.cl.dialogs = W.cl.dialogs ∧ clH W'.cl ≤ clH W.cl from
    key _ _ W h hc rfl (Nat.le_refl _)
  intro nf
  induction nf using Nat.strongRecOn with
  | ind nf ihf =>
    intro nw
    induction nw with
    | zero =>
      intro W h hc hf hw
      have h0 : clWeight W.cl = 0 := Nat.le_zero.mp hw
      unfold clWeight at h0
      have hq : Quiet W.cl := by
        refine ⟨?_, ?_, ?_, ?_⟩
        · cases he : W.cl.effects with
          | nil => rfl
          | cons e _ => rw [he] at h0; cases e <;> simp [effSum, effW] at h0
        · cases hr : W.cl.requests with
          | nil => rfl
          | cons _ _ => rw [hr] at h0; simp at h0
        · cases ht : W.cl.timers with
          | nil => rfl
          | cons _ _ => rw [ht] at h0; simp at h0
        · cases hi : W.cl.inbox with
          | nil => rfl
          | cons x _ => rw [hi] at h0; cases x <;> simp [inW] at h0
      exact ⟨W, .refl W, rfl, hq, rfl, hc, rfl, Nat.le_refl _⟩
    | succ nw ihw =>
      intro W h hc hf hw
      by_cases hq : Quiet W.cl
      · exact ⟨W, .refl W, rfl, hq, rfl, hc, rfl, Nat.le_refl _⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, cl', hn, hf1, hdec, hH⟩ := drain_step (cInv_always h) hs hq
        obtain ⟨st, hv, hcs, hd⟩ := cl_lift hcq hn
        have hr' := st.reachable h
        have hc' : ({ W with cl := cl' } : CWorld).cl.core.isSome = true := by simp only; rw [hcs]; exact hc
        by_cases hlt : clFails cl' < nf
        · obtain ⟨W', r, hm, hq', hv', hc'', hd', hH'⟩ :=
            ihf _ hlt (clWeight cl') { W with cl := cl' } hr' hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hv'.trans hv, hc'', hd'.trans hd, Nat.le_trans hH' hH⟩
        · have hf' : clFails cl' = nf := by omega
          have hwlt : clWeight cl' < clWeight W.cl := by
            rcases hdec with h1 | h1
            · omega
            · exact h1
          obtain ⟨W', r, hm, hq', hv', hc'', hd', hH'⟩ := ihw { W with cl := cl' } hr' hc' hf' (by show clWeight cl' ≤ nw; omega)
          exact ⟨W', .step st r, hm, hq', hv'.trans hv, hc'', hd'.trans hd, Nat.le_trans hH' hH⟩

/-! ### One fill from a quiet world -/

/-- The machine's rows of one fill, from a quiet machine (nothing running, nothing wanted, no backoff timer). -/
theorem cycle_machine (s : ChatList.State) (hrun : s.running = none) (hwait : ∀ y ∈ s.waiting, y.timer = none)
    (hw : s.wanted = []) (R : ChatList.Hole) :
    let s1 : ChatList.State := { s with wanted := [R] }
    (s.step (.wanted R) : ChatList.Stepped Token) = { state := s1.started R, effects := #[.send s.token R] } := by
  intro s1
  have hb : s1.backingOff R = false := by
    simp only [ChatList.State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _
    simp [hwait y hy]
  have hn : s1.nextHole = some R := by
    simp only [ChatList.State.nextHole, s1, List.filter_cons, List.filter_nil]
    have : (!s1.backingOff R) = true := by simp [hb]
    simp only [s1] at this
    simp [this, ChatList.highest]
  have hstep : (s.step (.wanted R) : ChatList.Stepped Token) = s1.start := by
    simp [ChatList.State.step, ChatList.State.onWanted, hw, s1]
  rw [hstep]
  rcases start_cases (H := Token) s1 with ⟨h, _, hh, he⟩ | ⟨hno, _⟩
  · rw [hn] at hh; cases hh; exact he
  · rcases hno with h0 | h0
    · exact absurd hrun h0
    · rw [hn] at h0; cases h0

theorem answer_machine (s : ChatList.State) (t : Token) (R : ChatList.Hole) (f : Nat) (c : Token)
    (hr : s.running = some (.request t R f)) :
    (s.step (.answered t (.page c)) : ChatList.Stepped Token) =
      { state := { s with nextToken := s.nextToken + 1, running := some (.commit s.token R) },
        effects := #[.commit s.token { hole := R, content := some c }] } := by
  simp [ChatList.State.step, hr, ChatList.State.onAnswer]

theorem committed_machine (s : ChatList.State) (t : Token) (R : ChatList.Hole) (r : ChatList.CommitResult)
    (hr : s.running = some (.commit t R)) (hw : s.wanted = [R]) :
    (s.step (.committed t r) : ChatList.Stepped Token).effects = #[] := by
  have hrow : (s.step (.committed t r) : ChatList.Stepped Token) = (dropHole s R).start := by
    simp [ChatList.State.step, hr, ChatList.State.onCommitted, dropHole]
  rw [hrow]
  have hn : (dropHole s R).nextHole = none := by
    simp [ChatList.State.nextHole, dropHole, hw, ChatList.highest]
  rcases start_cases (H := Token) (dropHole s R) with ⟨h, _, hh, _⟩ | ⟨_, he⟩
  · rw [hn] at hh; cases hh
  · rw [he]; rfl

theorem find_fresh {l : List (Token × ChatList.Hole × Page)} {t : Token} (hf : ∀ a ∈ l, a.1.n < t.n)
    (x : ChatList.Hole × Page) : (l ++ [(t, x)]).find? (·.1 == t) = some (t, x) := by
  induction l with
  | nil => simp
  | cons a tl ih =>
    obtain ⟨a1, ax⟩ := a
    have ha : a1.n < t.n := hf _ List.mem_cons_self
    have hne : (a1 == t) = false := by
      simp only [beq_eq_false_iff_ne, ne_eq]; intro h; subst h; omega
    simp only [List.cons_append, List.find?_cons, hne]
    exact ih (fun b hb => hf b (List.mem_cons_of_mem _ hb))

theorem cl_qstep {W : CWorld} {c : ClChoice} (hq : c.quiescent = true) {cl' : ChatListWorld}
    (hn : W.cl.next c = some cl') : CQuiescentStep W { W with cl := cl' } :=
  .cl c hq (by simp [CWorld.next, hn])

/-- From a quiet world with a view on the list and a hole left, five quiescent steps fill the first hole with its fresh
page: the view wants it, its request goes and is answered, the answer is delivered and its commit performed. The store's
measure drops. -/
theorem fill_cycle {W : CWorld} (h : CReachable W) {s : ChatList.State} (hc : W.cl.core = some s) (hq : Quiet W.cl)
    (hv : W.cl.viewing = true) {hh : ChatList.HoleIndex} {rest : List ChatList.HoleIndex}
    (hholes : W.cl.store.holes = hh :: rest) :
    ∃ W', CQuiescentRun W W' ∧ W'.main = W.main ∧ W'.cl.viewing = W.cl.viewing ∧ W'.cl.core.isSome = true ∧
      W'.cl.dialogs = W.cl.dialogs ∧ clH W'.cl < clH W.cl := by
  have ci := cInv_always h
  have m := ci.m.on s hc
  obtain ⟨hrun, hwait, hwanted⟩ := quiet_facts m hq
  obtain ⟨he, hr, ht, hi⟩ := hq
  let R : ChatList.Hole := ChatListWorld.root hh
  let s1 : ChatList.State := { s with wanted := [R] }
  let s2 := s1.started R
  -- 1. the view wants the first hole; its page's request is the effect
  let w1 : ChatListWorld := { W.cl with core := some s2, effects := [.send s.token R] }
  have hn1 : W.cl.next .want = some w1 := by
    have hfeed : W.cl.feed (.wanted R) = w1 := by
      unfold ChatListWorld.feed; rw [hc]; simp only [cycle_machine s hrun hwait hwanted R, he]; rfl
    rw [← hfeed]
    simp only [ChatListWorld.next, ChatListWorld.firstHole, hholes, List.head?_cons, hv, Bool.true_and]
    rw [hc]; simp [hwanted, R]
  -- 2. the request goes
  let w2 : ChatListWorld := { w1 with effects := [], requests := [(s.token, R)] }
  have hn2 : w1.next (.perform 0) = some w2 := by
    simp [ChatListWorld.next, w1, w2, ChatListWorld.performEffect, hr]
  -- 3. the server answers it with the page below the hole
  let page := W.cl.pageOf hh
  let w3 : ChatListWorld := { w2 with requests := [], answered := W.cl.answered ++ [(s.token, R, page)], inbox := [.answered s.token (.page s.token)] }
  have hn3 : w2.next (.answer 0) = some w3 := by
    simp [ChatListWorld.next, w2, w3, w1, hi, page, R, ChatListWorld.root, ChatListWorld.pageOf]
  -- 4. the answer is delivered: the commit is the effect
  let s3 : ChatList.State := { s2 with nextToken := s2.nextToken + 1, running := some (.commit s2.token R) }
  let plan : ChatList.Plan Token := { hole := R, content := some s.token }
  let w4 : ChatListWorld := { w3 with inbox := [], core := some s3, effects := [.commit s2.token plan] }
  have hr2 : s2.running = some (.request s.token R (s1.failuresOf R)) := rfl
  have hn4 : w3.next (.deliver 0) = some w4 := by
    have hstep := answer_machine s2 s.token R (s1.failuresOf R) s.token hr2
    simp only [ChatListWorld.next, w3, w2, w1, Option.isSome_some, ite_true, List.getElem?_cons_zero,
      Option.map_some, List.eraseIdx_cons_zero, ChatListWorld.feed, hstep, Option.some.injEq]
    simp [w4, w3, w2, w1, s3, plan]
  -- 5. the commit writes the page over the hole, which the store still has
  have hfresh : ∀ a ∈ W.cl.answered, a.1.n < s.token.n := fun a ha => m.fresh_a a ha
  let w5 : ChatListWorld := { w4 with effects := [], store := W.cl.store.writePinned hh page W.cl.pinned, answered := (W.cl.answered ++ [(s.token, R, page)]).filter (·.1 != s.token), inbox := [.committed s2.token .applied] }
  have hn5 : w4.next (.perform 0) = some w5 := by
    have hfind := find_fresh hfresh (R, page)
    simp only [ChatListWorld.next, w4, List.getElem?_cons_zero, Option.map_some, List.eraseIdx_cons_zero,
      ChatListWorld.performEffect, plan, w3, hfind, Option.some.injEq]
    simp [w5, w4, w3, w2, w1, hholes, R, ChatListWorld.root]
  refine ⟨{ W with cl := w5 }, ?_, rfl, rfl, rfl, rfl, ?_⟩
  · exact .step (cl_qstep (W := W) rfl hn1)
      (.step (cl_qstep (W := { W with cl := w1 }) rfl hn2)
      (.step (cl_qstep (W := { W with cl := w2 }) rfl hn3)
      (.step (cl_qstep (W := { W with cl := w3 }) rfl hn4)
      (.step (cl_qstep (W := { W with cl := w4 }) rfl hn5) (.refl _)))))
  · show ((W.cl.store.writePinned hh page W.cl.pinned).holes.map (fun x => 1 + coverCount W.cl.dialogs x)).sum <
      (W.cl.store.holes.map fun x => 1 + coverCount W.cl.dialogs x).sum
    rw [writePinned_holes]
    refine write_H_lt (by rw [hholes]; exact List.mem_cons_self) (fun p hp => ?_)
    obtain ⟨hm, hcov⟩ := highestDialog_mem hp
    exact ⟨((Bool.and_eq_true _ _).mp hcov).1, (ci.keys p hm).1, hm⟩

/-! ### The theorem -/

/-- From a reachable world whose chat-list core runs, with a view on the list, chat-list quiescent steps reach one with
no hole left, every dialog listed; the M3 world stays as it is. -/
theorem cl_synced (n : Nat) : ∀ W : CWorld, CReachable W → W.cl.core.isSome = true → W.cl.viewing = true →
    clH W.cl ≤ n → ∃ W', CQuiescentRun W W' ∧ W'.main = W.main ∧ ChatListSynced W'.cl := by
  induction n with
  | zero =>
    intro W h hc hv hH
    obtain ⟨W1, r1, hm1, _, _, _, _, hH1⟩ := drain h hc
    have h1 := r1.reachable h
    have hnil : W1.cl.store.holes = [] := by
      cases hl : W1.cl.store.holes with
      | nil => rfl
      | cons x rest => exfalso; unfold clH at hH1 hH; rw [hl] at hH1; simp at hH1; omega
    exact ⟨W1, r1, hm1, hnil, fun d hd => by
      rcases (cInv_always h1).cl.covered d hd with hl | ⟨x, hx, _⟩
      · exact hl
      · rw [hnil] at hx; cases hx⟩
  | succ n ih =>
    intro W h hc hv hH
    obtain ⟨W1, r1, hm1, hq1, hv1, hc1, _, hH1⟩ := drain h hc
    have h1 := r1.reachable h
    cases hl : W1.cl.store.holes with
    | nil =>
      exact ⟨W1, r1, hm1, hl, fun d hd => by
        rcases (cInv_always h1).cl.covered d hd with hl' | ⟨x, hx, _⟩
        · exact hl'
        · rw [hl] at hx; cases hx⟩
    | cons hh rest =>
      obtain ⟨s1, hs1⟩ := Option.isSome_iff_exists.mp hc1
      obtain ⟨W2, r2, hm2, hv2, hc2, _, hH2⟩ := fill_cycle h1 hs1 hq1 (hv1.trans hv) hl
      obtain ⟨W3, r3, hm3, hs3⟩ := ih W2 (r2.reachable h1) hc2 (hv2.trans (hv1.trans hv)) (by omega)
      exact ⟨W3, r1.trans (r2.trans r3), hm3.trans (hm2.trans hm1), hs3⟩

theorem afterMain_viewing (cl : ChatListWorld) (main : World) (c : Choice) : (cl.afterMain main c).viewing = cl.viewing := by
  unfold ChatListWorld.afterMain; split
  · rfl
  · split <;> rfl
  · split
    · obtain ⟨s, hs⟩ := resetToPage_eq cl main.resetPage; rw [hs]
    · rfl
  · split
    · obtain ⟨s, hs⟩ := resetToPage_eq cl main.resetPage
      show (cl.resetToPage main.resetPage).viewing = _; rw [hs]
    · rfl
  · rfl

/-- An M3 quiescent run, lifted to the combined world: the chat list follows it (kills, launches, resets), its view
kept. -/
theorem lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : CWorld, W.main = m → ∃ W', CQuiescentRun W W' ∧ W'.main = m' ∧ W'.cl.viewing = W.cl.viewing := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm, rfl⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : CQuiescentStep W { main := m1, cl := W.cl.afterMain W.main c } :=
      .main c hq hwat (by simp [CWorld.next, hn])
    obtain ⟨W', r', hm', hv'⟩ := ih { main := m1, cl := W.cl.afterMain W.main c } rfl
    exact ⟨W', .step st r', hm', hv'.trans (afterMain_viewing _ _ _)⟩

/-- Spec 7's liveness with the chat list (M4 plan decision 8): from every reachable world with a view on the chat list,
quiescent steps reach one where the account and every channel are synced (M3's `synced_reachable`) and the chat list is
too: no hole left, every dialog listed. -/
theorem c_synced_reachable {w : CWorld} (h : CReachable w) (hv : w.cl.viewing = true) :
    ∃ w', CQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      ChatListSynced w'.cl := by
  have hm := main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1, hv1⟩ := lift_main r w rfl
  have h1 := r1.reachable h
  have hcore : m'.core.isSome = true := by
    cases hco : m'.core with
    | some _ => rfl
    | none =>
      exfalso
      exact ht m'.launched (.next .launch rfl (Or.inl (Proofs.terminal_watches ht)) (by simp [World.next, hco]))
  have hc1 : W1.cl.core.isSome = true := by
    rw [(cInv_always h1).link, hm1]; simp [hcore, Proofs.terminal_state hm' ht]
  obtain ⟨W2, r2, hm2, hs2⟩ := cl_synced (clH W1.cl) W1 h1 hc1 (hv1.trans hv) (Nat.le_refl _)
  refine ⟨W2, r1.trans r2, ?_, ?_, hs2⟩
  · rw [hm2, hm1]; exact Proofs.terminal_synced hm' ht
  · rw [hm2, hm1]; exact fun c hc => Proofs.channel_terminal_synced hm' ht hc

end Model

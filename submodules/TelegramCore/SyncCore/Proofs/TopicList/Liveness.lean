import Proofs.TopicList.Live

/-!
The topic lists' liveness (M5c Task 4), mirroring M4's chat-list liveness:

- `tl_synced_reachable`: from every reachable world with a view on `peer`'s list, quiescent steps reach one where the
  account and every channel are synced (M3's run to a terminal world comes first) and `TopicListSynced w'.tl peer`.
  After the M3 run the topic lists drain what is in flight (`tl_drain`, by the failed inputs and then a weight that every
  perform, answer, confirmation, timer and delivered input lowers; at most `limit` fills at once needs no fairness
  argument of its own: a wanted hole nothing runs for weighs more than a whole fill, and the machine never leaves a ready
  hole unstarted with a slot free), and from the quiet world one fill at a time moves the peer's boundary down
  (`tl_fill_cycle`, lowering `tlMu`) until its list is complete; `tl_covered_always` then stores every server topic.
- `tl_clean_reachable`: with, in addition, nothing in flight for the topic lists (`TlQuiet w.tl`) and the peer's boundary
  at the top, the same run is a sweep from the top: each page confirms the stored topics it leaves out and removes the
  ones the server deleted (`cleanBelow_write`), so at the end no stored topic of the peer is one the server deleted.
  Some such hypothesis is needed: a page answered before a topic was stored and then deleted above it can commit over
  the top hole and move the boundary below that topic for good.
-/

namespace SyncCore.TopicList

variable {H : Type}

/-! ### One fill's machine rows, from an idle machine -/

theorem cycle_want (s : State H) (hr : s.running = []) (hw : s.wanted = []) (ht : ∀ y ∈ s.waiting, y.timer = none)
    (h : Hole) :
    s.step (.wanted h) = { state := ({ s with wanted := [h] } : State H).started h, effects := #[.send s.token h] } := by
  have hb : ({ wanted := [h], running := [], waiting := s.waiting, nextToken := s.nextToken } : State H).backingOff h
      = false := by
    simp only [State.backingOff, List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [ht y hy]
  simp only [State.step, State.onWanted, hw, List.contains_nil, Bool.false_eq_true, ite_false, State.start,
    List.length_cons, List.length_nil, State.startAll, State.startOne, hr, limit]
  simp [State.nextHole, State.ready, hb, Stepped.andThen, Stepped.none, State.token, State.started]

theorem cycle_answer_commit (s : State H) (f : Fill H) (hr : s.running = [f]) (hst : f.stage = .request) (c : H) :
    s.step (.answered f.token (.page c [])) =
      { state := s.advance f .committing, effects := #[.commit s.token { hole := f.hole, content := c, removed := [] }] } := by
  simp [State.step, hr, hst, State.onAnswer, State.commit]

theorem cycle_answer_confirm (s : State H) (f : Fill H) (hr : s.running = [f]) (hst : f.stage = .request) (c : H)
    {L : List Nat} (hL : L ≠ []) :
    s.step (.answered f.token (.page c L)) =
      { state := s.advance f (.confirming c), effects := #[.confirm s.token f.hole L] } := by
  obtain ⟨x, xs, rfl⟩ := List.exists_cons_of_ne_nil hL
  simp [State.step, hr, hst, State.onAnswer]

theorem cycle_confirmed (s : State H) (g : Fill H) (hr : s.running = [g]) {c : H} (hst : g.stage = .confirming c)
    (gone : List Nat) :
    s.step (.confirmed g.token g.hole gone) =
      { state := s.advance g .committing,
        effects := #[.commit s.token { hole := g.hole, content := c, removed := gone }] } := by
  simp [State.step, hr, hst, State.commit]

theorem cycle_committed (s : State H) (g : Fill H) (hr : s.running = [g]) (hst : g.stage = .committing)
    (hw : s.wanted = [g.hole]) (r : CommitResult) :
    (s.step (.committed g.token r)).effects = #[] ∧ (s.step (.committed g.token r)).state.running = [] ∧
      (s.step (.committed g.token r)).state.wanted = [] ∧
      ∀ y ∈ (s.step (.committed g.token r)).state.waiting, y ∈ s.waiting := by
  simp only [State.step, hr, List.find?_cons, beq_self_eq_true, hst, State.onCommitted, State.start, State.drop, hw]
  simp only [List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ite_false, List.filter_nil, List.length_nil,
    State.startAll, Stepped.none]
  simp only [true_and]
  exact fun y hy => (List.mem_filter.mp hy).1

end SyncCore.TopicList

namespace Model

open SyncCore SyncCore.TopicList

/-! ### The inbox holds only the world's inputs -/

/-- The inbox never holds a want: the host feeds those directly. -/
def TlKinds (w : TopicListWorld) : Prop := ∀ x ∈ w.inbox, x.fed = false

theorem TlKinds.next {w w' : TopicListWorld} (hk : TlKinds w) {c : TlChoice} (h : w.next c = some w') : TlKinds w' := by
  have app : ∀ (l : List (Input Token)) (y : Input Token), (∀ x ∈ l, x.fed = false) → y.fed = false →
      ∀ x ∈ l ++ [y], x.fed = false := by
    intro l y hl hy x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hx | rfl
    · exact hl x hx
    · exact hy
  have feed : ∀ (v : TopicListWorld) (x : Input Token), TlKinds v → TlKinds (v.feed x) := by
    intro v x hv; unfold TopicListWorld.feed; split <;> exact hv
  cases c with
  | perform i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      simp only [TopicListWorld.performEffect]
      split
      · split <;> exact app _ _ hk rfl
      · exact app _ _ hk rfl
    | cancel t => exact fun x hx => hk x (List.mem_filter.mp hx).1
    | _ => exact hk
  | answer i | fail i | answerConfirm i | failConfirm i | fire i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact app _ _ hk rfl
  | deliver i =>
    simp only [TopicListWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact feed _ _ (fun y hy => hk y (List.mem_of_mem_eraseIdx hy))
    · cases h
  | want peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · split at h
      · cases h; exact feed _ _ hk
      · cases h
    · cases h
  | unwant =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact feed _ _ hk
  | viewOn peer | viewOff peer | delete peer thread =>
    simp only [TopicListWorld.next] at h
    split at h <;> cases h <;> exact hk
  | create peer thread =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
    · cases h; exact hk
  | move peer thread | read peer thread readId =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    first | exact hk | (split <;> exact hk)

theorem tlKinds_always {w : TWorld} (h : TReachable w) : TlKinds w.tl := by
  induction h with
  | initial => intro x hx; simp at hx
  | fresh => intro x hx; simp at hx
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      show TlKinds (_ : TopicListWorld)
      unfold TopicListWorld.afterMain
      split
      · intro x hx; simp [TopicListWorld.killed] at hx
      · split <;> exact ih
      · split <;> exact ih
      · split <;> exact ih
      · exact ih
    | tl c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨tl, htl, rfl⟩ := hc
      exact ih.next htl

/-! ### The drain's measure -/

def TlQuiet (w : TopicListWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.confirms = [] ∧ w.timers = [] ∧ w.inbox = []

def tlFails (w : TopicListWorld) : Nat := (w.inbox.filter Input.isFail).length

def tlWeight (w : TopicListWorld) : Nat :=
  (w.effects.map TopicList.effW).sum + 7 * w.requests.length + 4 * w.confirms.length + 2 * w.timers.length +
    (w.inbox.map TopicList.inW).sum + 9 * (w.core.map State.idle).getD 0

theorem sum_filter_le' {α : Type} (l : List α) (p : α → Bool) (f : α → Nat) :
    ((l.filter p).map f).sum ≤ (l.map f).sum := by
  induction l with
  | nil => simp
  | cons x rest ih => simp only [List.filter_cons]; split <;> simp <;> omega

theorem fails_filter (l : List (Input Token)) (p : Input Token → Bool) :
    ((l.filter p).filter Input.isFail).length ≤ (l.filter Input.isFail).length := by
  rw [List.filter_filter]
  exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)

/-- An effect performed: the failed inputs do not grow, and the weight drops below the effect's. -/
theorem tl_perform_weight (v : TopicListWorld) (e : Effect Token) :
    tlFails (v.performEffect e) ≤ tlFails v ∧ tlWeight (v.performEffect e) < tlWeight v + TopicList.effW e := by
  have hc := tl_perform_core v e
  cases e with
  | send t h =>
    simp only [tlFails, tlWeight, TopicListWorld.performEffect, List.length_append, List.length_singleton,
      TopicList.effW]
    omega
  | confirm t h X =>
    simp only [tlFails, tlWeight, TopicListWorld.performEffect, List.length_append, List.length_singleton,
      TopicList.effW]
    omega
  | startTimer t ms =>
    simp only [tlFails, tlWeight, TopicListWorld.performEffect, List.length_append, List.length_singleton,
      TopicList.effW]
    omega
  | cancel t =>
    refine ⟨fails_filter _ _, ?_⟩
    have h1 := List.length_filter_le (fun x : Token × Hole => x.1 != t) v.requests
    have h2 := List.length_filter_le (fun x : Token × Hole × List Nat => x.1 != t) v.confirms
    have key : ∀ {a b c d e i g h j : Nat}, b ≤ a → d ≤ c → i ≤ e →
        g + 7 * b + 4 * d + 2 * h + i + 9 * j < g + 7 * a + 4 * c + 2 * h + e + 9 * j + 1 := by
      intros; omega
    simp only [tlWeight, TopicListWorld.performEffect, TopicList.effW]
    exact key h1 h2 (sum_filter_le' _ _ _)
  | commit t p =>
    have key : ∀ (ans : List (Token × Hole × TlPage)) (st : TopicListStore) (r : CommitResult),
        tlFails { v with answered := ans, store := st, inbox := v.inbox ++ [.committed t r] } ≤ tlFails v ∧
        tlWeight { v with answered := ans, store := st, inbox := v.inbox ++ [.committed t r] } <
          tlWeight v + TopicList.effW (Effect.commit t p) := by
      intro ans st r
      simp only [tlFails, tlWeight, List.filter_append, List.length_append, List.map_append, List.sum_append,
        List.filter_cons, List.filter_nil, Input.isFail, Bool.false_eq_true, ite_false, List.length_nil,
        List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, TopicList.inW, TopicList.effW]
      omega
    simp only [TopicListWorld.performEffect]
    split
    · split
      · exact key _ _ _
      · exact key _ _ _
    · exact key _ _ _

/-- One quiescent step of the drain: the first effect, request, confirmation, timer or input in flight. It drops a
failed input, or keeps them and lowers the weight. -/
theorem tl_drain_step {w : TopicListWorld} (li : LInv w) (hk : TlKinds w) {s : State Token}
    (hc : w.core = some s) (hq : ¬ TlQuiet w) :
    ∃ c : TlChoice, c.quiescent = true ∧ ∃ w', w.next c = some w' ∧ tlFails w' ≤ tlFails w ∧
      (tlFails w' < tlFails w ∨ tlWeight w' < tlWeight w) := by
  have m := li.on s hc
  cases he : w.effects with
  | cons e rest =>
    refine ⟨.perform 0, rfl, _, by simp [TopicListWorld.next, he]; rfl, ?_⟩
    obtain ⟨hf, hwt⟩ := tl_perform_weight { w with effects := rest } e
    have hw0 : tlWeight ({ w with effects := rest } : TopicListWorld) + TopicList.effW e = tlWeight w := by
      simp only [tlWeight, he, List.map_cons, List.sum_cons]; omega
    exact ⟨hf, Or.inr (by omega)⟩
  | nil =>
    cases hr : w.requests with
    | cons r rest =>
      refine ⟨.answer 0, rfl, _, by simp [TopicListWorld.next, hr]; rfl, ?_⟩
      simp only [tlFails, tlWeight, hr, List.length_cons, List.filter_append, List.map_append, List.sum_append,
        List.length_append, Input.isFail, List.filter_cons, List.filter_nil, Bool.false_eq_true, ite_false,
        List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, TopicList.inW]
      omega
    | nil =>
      cases hcf : w.confirms with
      | cons cf rest =>
        refine ⟨.answerConfirm 0, rfl, _, by simp [TopicListWorld.next, hcf]; rfl, ?_⟩
        simp only [tlFails, tlWeight, hcf, List.length_cons, List.filter_append, List.map_append, List.sum_append,
          List.length_append, Input.isFail, List.filter_cons, List.filter_nil, Bool.false_eq_true, ite_false,
          List.length_nil, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, TopicList.inW]
        omega
      | nil =>
        cases ht : w.timers with
        | cons t rest =>
          refine ⟨.fire 0, rfl, _, by simp [TopicListWorld.next, ht]; rfl, ?_⟩
          simp only [tlFails, tlWeight, ht, List.length_cons, List.filter_append, List.map_append,
            List.sum_append, List.length_append, Input.isFail, List.filter_cons, List.filter_nil,
            Bool.false_eq_true, ite_false, List.length_nil, List.map_cons, List.map_nil, List.sum_cons,
            List.sum_nil, TopicList.inW]
          omega
        | nil =>
          cases hi : w.inbox with
          | nil => exact absurd ⟨he, hr, hcf, ht, hi⟩ hq
          | cons x rest =>
            have hc1 : ({ w with inbox := rest } : TopicListWorld).core = some s := hc
            have hnext : w.next (.deliver 0) = some (({ w with inbox := rest } : TopicListWorld).feed x) := by
              unfold TopicListWorld.next
              simp only [show w.core.isSome = true by simp [hc], ite_true, hi]
              rfl
            refine ⟨.deliver 0, rfl, _, hnext, ?_⟩
            rw [tl_feed_eq hc1]
            have hfd : x.fed = false := hk x (by rw [hi]; exact List.mem_cons_self)
            by_cases hf : x.isFail = true
            · simp only [tlFails, hi, List.filter_cons, hf, ite_true, List.length_cons]
              exact ⟨Nat.le_succ _, Or.inl (Nat.lt_succ_self _)⟩
            · have hf' : x.isFail = false := by simpa using hf
              have hwt := (step_live s m.nodup m.fresh m.sat x).1.weight hf' hfd
              simp only [tlFails, tlWeight, hi, hc, List.filter_cons, hf', Bool.false_eq_true, ite_false,
                List.map_cons, List.sum_cons, Option.map_some, Option.getD_some, List.map_append,
                List.sum_append, he] at hwt ⊢
              refine ⟨Nat.le_refl _, Or.inr (by simp at hwt ⊢; omega)⟩

/-! ### Quiescent runs of the combined world -/

inductive TQuiescentRun : TWorld → TWorld → Prop
  | refl (w : TWorld) : TQuiescentRun w w
  | step : TQuiescentStep w w₁ → TQuiescentRun w₁ w₂ → TQuiescentRun w w₂

theorem TQuiescentRun.trans {a b c : TWorld} (r1 : TQuiescentRun a b) (r2 : TQuiescentRun b c) : TQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem TQuiescentStep.reachable {w w' : TWorld} (h : TReachable w) (s : TQuiescentStep w w') : TReachable w' := by
  cases s with
  | main c _ _ hn => exact .step h (.next _ hn)
  | tl c _ hn => exact .step h (.next _ hn)

theorem TQuiescentRun.reachable {w w' : TWorld} (h : TReachable w) (r : TQuiescentRun w w') : TReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (s.reachable h)

/-- A quiescent topic-list step keeps the views (only `viewOn`/`viewOff` move them, and they are not quiescent) and the
server's topics (creations, moves, reads and deletions are not quiescent either). -/
theorem tl_quiescent_frame {w w' : TopicListWorld} {c : TlChoice} (hq : c.quiescent = true) (h : w.next c = some w') :
    w'.viewing = w.viewing ∧ w'.topics = w.topics ∧ w'.deleted = w.deleted := by
  have feed : ∀ (v : TopicListWorld) (x : Input Token),
      (v.feed x).viewing = v.viewing ∧ (v.feed x).topics = v.topics ∧ (v.feed x).deleted = v.deleted := by
    intro v x; unfold TopicListWorld.feed; split <;> exact ⟨rfl, rfl, rfl⟩
  have perf : ∀ (v : TopicListWorld) (e : Effect Token), (v.performEffect e).viewing = v.viewing ∧
      (v.performEffect e).topics = v.topics ∧ (v.performEffect e).deleted = v.deleted := by
    intro v e
    cases e <;> simp only [TopicListWorld.performEffect] <;> (try split) <;> (try split) <;>
      first | exact ⟨rfl, rfl, rfl⟩ | simp
  cases c <;> simp [TlChoice.quiescent] at hq
  all_goals simp only [TopicListWorld.next] at h
  · simp only [Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h; exact perf _ _
  · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact ⟨rfl, rfl, rfl⟩
  · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact ⟨rfl, rfl, rfl⟩
  · split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h; exact feed _ _
    · cases h
  · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact ⟨rfl, rfl, rfl⟩
  · split at h
    · split at h
      · cases h; exact feed _ _
      · cases h
    · cases h
  · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact feed _ _

/-- A quiescent topic-list step, lifted: the M3 world stays, and so do the views, the server's topics and whether the
core runs. -/
theorem tl_lift {W : TWorld} {c : TlChoice} (hq : c.quiescent = true) {tl' : TopicListWorld}
    (hn : W.tl.next c = some tl') :
    TQuiescentStep W { W with tl := tl' } ∧ tl'.viewing = W.tl.viewing ∧ tl'.topics = W.tl.topics ∧
      tl'.deleted = W.tl.deleted ∧ tl'.core.isSome = W.tl.core.isSome := by
  obtain ⟨h1, h2, h3⟩ := tl_quiescent_frame hq hn
  exact ⟨.tl c hq (by simp [TWorld.next, hn]), h1, h2, h3, tl_next_core_isSome hn⟩

/-- The drain: from a reachable world whose topic-list core runs, topic-list quiescent steps reach a quiet one, the M3
world, the views and the server's topics as they were. -/
theorem tl_drain {W : TWorld} (h : TReachable W) (hc : W.tl.core.isSome = true) :
    ∃ W', TQuiescentRun W W' ∧ W'.main = W.main ∧ TlQuiet W'.tl ∧ W'.tl.viewing = W.tl.viewing ∧
      W'.tl.core.isSome = true ∧ W'.tl.topics = W.tl.topics ∧ W'.tl.deleted = W.tl.deleted := by
  suffices key : ∀ nf nw, ∀ W : TWorld, TReachable W → W.tl.core.isSome = true → tlFails W.tl = nf →
      tlWeight W.tl ≤ nw →
      ∃ W', TQuiescentRun W W' ∧ W'.main = W.main ∧ TlQuiet W'.tl ∧ W'.tl.viewing = W.tl.viewing ∧
        W'.tl.core.isSome = true ∧ W'.tl.topics = W.tl.topics ∧ W'.tl.deleted = W.tl.deleted from
    key _ _ W h hc rfl (Nat.le_refl _)
  intro nf
  induction nf using Nat.strongRecOn with
  | ind nf ihf =>
    intro nw
    induction nw with
    | zero =>
      intro W h hc hf hw
      by_cases hq : TlQuiet W.tl
      · exact ⟨W, .refl W, rfl, hq, rfl, hc, rfl, rfl⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, tl', hn, hf1, hdec⟩ := tl_drain_step (lInv_always h) (tlKinds_always h) hs hq
        obtain ⟨st, hv, ht, hd, hcs⟩ := tl_lift hcq hn
        have hc' : ({ W with tl := tl' } : TWorld).tl.core.isSome = true := by simp only; rw [hcs]; exact hc
        by_cases hlt : tlFails tl' < nf
        · obtain ⟨W', r, hm, hq', hv', hc'', ht', hd'⟩ :=
            ihf _ (hf ▸ hlt) (tlWeight tl') { W with tl := tl' } (st.reachable h) hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hv'.trans hv, hc'', ht'.trans ht, hd'.trans hd⟩
        · exfalso; rcases hdec with h1 | h1 <;> omega
    | succ nw ihw =>
      intro W h hc hf hw
      by_cases hq : TlQuiet W.tl
      · exact ⟨W, .refl W, rfl, hq, rfl, hc, rfl, rfl⟩
      · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
        obtain ⟨c, hcq, tl', hn, hf1, hdec⟩ := tl_drain_step (lInv_always h) (tlKinds_always h) hs hq
        obtain ⟨st, hv, ht, hd, hcs⟩ := tl_lift hcq hn
        have hr' := st.reachable h
        have hc' : ({ W with tl := tl' } : TWorld).tl.core.isSome = true := by simp only; rw [hcs]; exact hc
        by_cases hlt : tlFails tl' < nf
        · obtain ⟨W', r, hm, hq', hv', hc'', ht', hd'⟩ :=
            ihf _ (hf ▸ hlt) (tlWeight tl') { W with tl := tl' } hr' hc' rfl (Nat.le_refl _)
          exact ⟨W', .step st r, hm, hq', hv'.trans hv, hc'', ht'.trans ht, hd'.trans hd⟩
        · have hf' : tlFails tl' = nf := by omega
          have hwlt : tlWeight tl' < tlWeight W.tl := by
            rcases hdec with h1 | h1
            · omega
            · exact h1
          obtain ⟨W', r, hm, hq', hv', hc'', ht', hd'⟩ :=
            ihw { W with tl := tl' } hr' hc' hf' (by show tlWeight tl' ≤ nw; omega)
          exact ⟨W', .step st r, hm, hq', hv'.trans hv, hc'', ht'.trans ht, hd'.trans hd⟩

/-! ### A quiet world -/

/-- With nothing in flight, nothing runs, no backoff waits on a timer and no hole is wanted (each would have something
in flight, and with a slot free every wanted hole would be backing off). -/
theorem tl_quiet_facts {w : TopicListWorld} {s : State Token} (m : LOn w s) (hq : TlQuiet w) :
    s.running = [] ∧ (∀ y ∈ s.waiting, y.timer = none) ∧ s.wanted = [] := by
  obtain ⟨he, hr, hc, ht, hi⟩ := hq
  have hrun : s.running = [] := by
    cases hs : s.running with
    | nil => rfl
    | cons g rest =>
      exfalso
      rcases m.ev g (by rw [hs]; exact List.mem_cons_self) with h | h | ⟨y, hy, _⟩
      · unfold Fill.evIn at h; rw [he] at h; split at h <;> simp at h
      · unfold TlReqEv at h; rw [hr, hc] at h; split at h <;> simp at h
      · rw [hi] at hy; cases hy
  have hwait : ∀ y ∈ s.waiting, y.timer = none := by
    intro y hy
    cases hyt : y.timer with
    | none => rfl
    | some t =>
      rcases m.evWait y hy t hyt with ⟨_, h⟩ | h | h
      · rw [he] at h; cases h
      · rw [ht] at h; cases h
      · rw [hi] at h; cases h
  refine ⟨hrun, hwait, ?_⟩
  have hn := m.sat (by rw [hrun]; decide)
  cases hw : s.wanted with
  | nil => rfl
  | cons h rest =>
    exfalso
    unfold State.nextHole at hn
    have := List.find?_eq_none.mp hn h (by rw [hw]; exact List.mem_cons_self)
    apply this
    simp only [State.ready, State.backingOff, hrun, List.any_nil, Bool.not_false, Bool.and_true, Bool.not_eq_true',
      List.any_eq_false, Bool.and_eq_true, beq_iff_eq, not_and]
    intro y hy _; simp [hwait y hy]

/-! ### The store's measure for one peer -/

/-- What is left of `peer`'s list: nothing when complete, else one plus the server topics below its boundary. -/
def tlMu (topics : List TlTopic) (st : TopicListStore) (peer : Nat) : Nat :=
  if st.boundaryOf peer = .complete then 0
  else 1 + (topics.filter fun t => t.peer == peer && (st.boundaryOf peer).covers t.key).length

theorem holeOf_some {w : TopicListWorld} {peer : Nat} {h : Hole} (hh : w.holeOf peer = some h) :
    h.peer = peer ∧ h.boundary = w.store.boundaryOf peer := by
  unfold TopicListWorld.holeOf at hh
  cases hb : w.store.boundaryOf peer <;> rw [hb] at hh <;> simp [TlBoundary.hole] at hh <;> subst hh <;>
    simp [Hole.boundary]

theorem holeOf_ne {w : TopicListWorld} {peer : Nat} (hb : w.store.boundaryOf peer ≠ .complete) :
    ∃ h, w.holeOf peer = some h := by
  unfold TopicListWorld.holeOf
  cases hb' : w.store.boundaryOf peer with
  | complete => exact absurd hb' hb
  | top => exact ⟨_, rfl⟩
  | «at» k => exact ⟨_, rfl⟩

theorem covers_trans {b : TlBoundary} {k j : TopicIndex} (hk : b.covers k = true) (hj : k.above j = true) :
    b.covers j = true := by
  cases b with
  | top => rfl
  | «at» x => exact tAbove_trans hk hj
  | complete => cases hk

/-- A fresh page written over its peer's current hole: the peer's measure drops. -/
theorem mu_write {w : TopicListWorld} {h : Hole} (hp : h.boundary = w.store.boundaryOf h.peer) (removed : List Nat) :
    tlMu w.topics (w.store.write h (w.pageOf h) removed) h.peer < tlMu w.topics w.store h.peer := by
  have hnc : w.store.boundaryOf h.peer ≠ .complete := by
    rw [← hp]; unfold Hole.boundary; split <;> simp
  unfold tlMu
  simp only [hnc, ↓reduceIte, boundaryOf_write]
  cases hpg : w.pageOf h with
  | none => simp; omega
  | some p =>
    simp only [reduceCtorEq, ite_false]
    have hpm := highestTopic_mem hpg
    simp only [Bool.and_eq_true, beq_iff_eq] at hpm
    refine Nat.add_lt_add_left (filter_length_lt _ _ _ ?_ hpm.1 ?_ ?_) 1
    · intro t _ ht
      simp only [Bool.and_eq_true, beq_iff_eq, TlBoundary.covers] at ht ⊢
      refine ⟨ht.1, ?_⟩
      rw [← hp]; exact covers_trans hpm.2.2 ht.2
    · simp only [Bool.and_eq_true, beq_iff_eq]; rw [← hp]; exact hpm.2
    · simp [TlBoundary.covers, tAbove_irrefl]

theorem find_fresh_tl {α : Type} {l : List (Token × α)} {t : Token} (hf : ∀ a ∈ l, a.1.n < t.n) (x : α) :
    (l ++ [(t, x)]).find? (·.1 == t) = some (t, x) := by
  induction l with
  | nil => simp
  | cons a tl ih =>
    have ha : a.1.n < t.n := hf _ List.mem_cons_self
    have hne : (a.1 == t) = false := by
      simp only [beq_eq_false_iff_ne, ne_eq]; intro h; rw [h] at ha; omega
    simp only [List.cons_append, List.find?_cons, hne]
    exact ih (fun b hb => hf b (List.mem_cons_of_mem _ hb))

theorem tl_qstep {W : TWorld} {c : TlChoice} (hq : c.quiescent = true) {tl' : TopicListWorld}
    (hn : W.tl.next c = some tl') : TQuiescentStep W { W with tl := tl' } :=
  .tl c hq (by simp [TWorld.next, hn])

/-- From a quiet world with a view on `peer` and its list not complete, quiescent steps fill the peer's hole with its
fresh page and come back quiet: the view wants the hole, its page is asked and answered, the stored topics it leaves
out (if any) are confirmed, the commit writes, and its end is delivered. The write removes exactly the left-out topics
the server deleted. -/
theorem tl_fill_cycle {W : TWorld} (h : TReachable W) {s : State Token} (hc : W.tl.core = some s)
    (hq : TlQuiet W.tl) {peer : Nat} (hv : peer ∈ W.tl.viewing) (hb : W.tl.store.boundaryOf peer ≠ .complete) :
    ∃ W', TQuiescentRun W W' ∧ W'.main = W.main ∧ TlQuiet W'.tl ∧ W'.tl.viewing = W.tl.viewing ∧
      W'.tl.core.isSome = true ∧ W'.tl.topics = W.tl.topics ∧ W'.tl.deleted = W.tl.deleted ∧
      ∃ hole : Hole, hole.peer = peer ∧ hole.boundary = W.tl.store.boundaryOf peer ∧
        W'.tl.store = W.tl.store.write hole (W.tl.pageOf hole)
          ((W.tl.leftOut hole (W.tl.pageOf hole)).filter fun x => W.tl.deleted.contains (hole.peer, x)) := by
  have m := (lInv_always h).on s hc
  have ton := (tlInv_always h).on s hc
  obtain ⟨hrun, hwait, hwanted⟩ := tl_quiet_facts m hq
  obtain ⟨he, hr, hcf, ht, hi⟩ := hq
  obtain ⟨H, hH⟩ := holeOf_ne hb
  obtain ⟨hHp, hHb⟩ := holeOf_some hH
  let τ : Token := s.token
  let s1 := ({ s with wanted := [H] } : State Token).started H
  let f : Fill Token := { token := τ, hole := H, failures := ({ s with wanted := [H] } : State Token).failuresOf H,
                          stage := .request }
  have hs1r : s1.running = [f] := by simp [s1, State.started, hrun, f, τ, State.token]
  -- 1. the view wants the hole: its page's request is the effect
  let w1 : TopicListWorld := { W.tl with core := some s1, effects := [.send τ H] }
  have hn1 : W.tl.next (.want peer) = some w1 := by
    have hfeed : W.tl.feed (.wanted H) = w1 := by
      rw [tl_feed_eq hc, cycle_want s hrun hwanted hwait H]; simp [w1, he, s1, τ]
    rw [← hfeed]
    simp only [TopicListWorld.next, hc, hH]
    simp [hwanted, hv]
  -- 2. the request goes
  let w2 : TopicListWorld := { w1 with effects := [], requests := [(τ, H)] }
  have hn2 : w1.next (.perform 0) = some w2 := by
    simp [TopicListWorld.next, w1, w2, TopicListWorld.performEffect, hr]
  -- 3. the server answers it
  let page := W.tl.pageOf H
  let L := W.tl.leftOut H page
  let w3 : TopicListWorld := { w2 with requests := [], answered := W.tl.answered ++ [(τ, H, page)],
                                       inbox := [.answered τ (.page τ L)] }
  have hn3 : w2.next (.answer 0) = some w3 := by
    simp [TopicListWorld.next, w2, w3, w1, hi, page, L, TopicListWorld.pageOf, TopicListWorld.leftOut]
  have hfresh : ∀ a ∈ W.tl.answered, a.1.n < τ.n := fun a ha => ton.freshAns a ha
  have hguard : W.tl.store.boundaryOf H.peer = H.boundary := by rw [hHp, hHb]
  have hs1w : s1.wanted = [H] := rfl
  have hs1t : s1.nextToken = s.nextToken + 1 := rfl
  have hfind := find_fresh_tl hfresh (H, page)
  by_cases hL : L = []
  · -- 4. the answer is delivered: the commit is the effect
    let s2 := s1.advance f .committing
    let τ2 := s1.token
    let plan : Plan Token := { hole := H, content := τ, removed := [] }
    let w4 : TopicListWorld := { w3 with inbox := [], core := some s2, effects := [.commit τ2 plan] }
    have hn4 : w3.next (.deliver 0) = some w4 := by
      have hstep : s1.step (.answered τ (.page τ [])) =
          { state := s1.advance f .committing, effects := #[.commit s1.token plan] } :=
        cycle_answer_commit s1 f hs1r rfl τ
      have hc3 : ({ w3 with inbox := [] } : TopicListWorld).core = some s1 := rfl
      have hx : w3.inbox[0]? = some (.answered τ (.page τ [])) := by simp [w3, hL]
      simp only [TopicListWorld.next, show w3.core.isSome = true from rfl, ite_true, hx, Option.map_some]
      rw [show (w3.inbox.eraseIdx 0) = [] by simp [w3]]
      rw [tl_feed_eq hc3]
      simp only [hstep]
      simp [w4, w3, w2, w1, plan, s2, τ2]
    -- 5. the commit writes the page over the hole, which is still the store's
    let w5 : TopicListWorld := { w4 with effects := [], store := W.tl.store.write H page [],
                                         answered := (W.tl.answered ++ [(τ, H, page)]).filter (·.1 != τ),
                                         inbox := [.committed τ2 .applied] }
    have hn5 : w4.next (.perform 0) = some w5 := by
      simp only [TopicListWorld.next, w4, List.getElem?_cons_zero, Option.map_some, List.eraseIdx_cons_zero,
        TopicListWorld.performEffect, plan, w3, hfind]
      simp [w5, w4, w3, w2, w1, hguard]
    -- 6. its end is delivered: nothing is left
    let f2 : Fill Token := { f with token := τ2, stage := .committing }
    have hs2r : s2.running = [f2] := by simp [s2, State.advance, hs1r, f2, τ2]
    obtain ⟨hce, hcr, hcw, hcwait⟩ := cycle_committed s2 f2 hs2r rfl (by simp [s2, State.advance, hs1w, f2, f])
      .applied
    let s3 := (s2.step (.committed τ2 .applied)).state
    let w6 : TopicListWorld := { w5 with inbox := [], core := some s3 }
    have hn6 : w5.next (.deliver 0) = some w6 := by
      have hc5 : ({ w5 with inbox := [] } : TopicListWorld).core = some s2 := rfl
      have hx : w5.inbox[0]? = some (.committed τ2 .applied) := by simp [w5]
      simp only [TopicListWorld.next, show w5.core.isSome = true from rfl, ite_true, hx, Option.map_some]
      rw [show (w5.inbox.eraseIdx 0) = [] by simp [w5]]
      rw [tl_feed_eq hc5]
      have : (s2.step (.committed f2.token .applied)).effects.toList = [] := by rw [hce]
      simp only [Option.some.injEq]
      simp [w6, w5, s3, f2] at this ⊢
      try exact this
    refine ⟨{ W with tl := w6 }, ?_, rfl, ?_, rfl, rfl, rfl, rfl, H, hHp, hHb, ?_⟩
    · exact .step (tl_qstep (W := W) rfl hn1)
        (.step (tl_qstep (W := { W with tl := w1 }) rfl hn2)
        (.step (tl_qstep (W := { W with tl := w2 }) rfl hn3)
        (.step (tl_qstep (W := { W with tl := w3 }) rfl hn4)
        (.step (tl_qstep (W := { W with tl := w4 }) rfl hn5)
        (.step (tl_qstep (W := { W with tl := w5 }) rfl hn6) (.refl _))))))
    · exact ⟨rfl, rfl, hcf, ht, rfl⟩
    · show W.tl.store.write H page [] = _
      have : (L.filter fun x => W.tl.deleted.contains (H.peer, x)) = [] := by rw [hL]; rfl
      simp only [L, page] at this; rw [this]
  · -- 4. the answer is delivered: the confirmation of the left-out topics is the effect
    let s2 := s1.advance f (.confirming τ)
    let τ2 := s1.token
    let w4 : TopicListWorld := { w3 with inbox := [], core := some s2, effects := [.confirm τ2 H L] }
    have hn4 : w3.next (.deliver 0) = some w4 := by
      have hstep : s1.step (.answered τ (.page τ L)) =
          { state := s1.advance f (.confirming τ), effects := #[.confirm s1.token H L] } :=
        cycle_answer_confirm s1 f hs1r rfl τ hL
      have hc3 : ({ w3 with inbox := [] } : TopicListWorld).core = some s1 := rfl
      have hx : w3.inbox[0]? = some (.answered τ (.page τ L)) := by simp [w3]
      simp only [TopicListWorld.next, show w3.core.isSome = true from rfl, ite_true, hx, Option.map_some]
      rw [show (w3.inbox.eraseIdx 0) = [] by simp [w3]]
      rw [tl_feed_eq hc3]
      simp only [hstep]
      simp [w4, w3, w2, w1, s2, τ2]
    -- 5. the confirmation goes
    let w5 : TopicListWorld := { w4 with effects := [], confirms := [(τ2, H, L)] }
    have hn5 : w4.next (.perform 0) = some w5 := by
      simp [TopicListWorld.next, w4, w5, w3, w2, w1, TopicListWorld.performEffect, hcf]
    -- 6. the server answers which of them it deleted
    let gone := L.filter fun x => W.tl.deleted.contains (H.peer, x)
    let w6 : TopicListWorld := { w5 with confirms := [], inbox := [.confirmed τ2 H gone] }
    have hn6 : w5.next (.answerConfirm 0) = some w6 := by
      simp [TopicListWorld.next, w5, w6, w4, w3, w2, w1, gone]
    -- 7. the answer is delivered: the commit is the effect
    let f2 : Fill Token := { f with token := τ2, stage := .confirming τ }
    have hs2r : s2.running = [f2] := by simp [s2, State.advance, hs1r, f2, τ2]
    let s3 := s2.advance f2 .committing
    let τ3 := s2.token
    let plan : Plan Token := { hole := H, content := τ, removed := gone }
    let w7 : TopicListWorld := { w6 with inbox := [], core := some s3, effects := [.commit τ3 plan] }
    have hn7 : w6.next (.deliver 0) = some w7 := by
      have hstep : s2.step (.confirmed τ2 H gone) =
          { state := s2.advance f2 .committing, effects := #[.commit s2.token plan] } :=
        cycle_confirmed s2 f2 hs2r rfl gone
      have hc6 : ({ w6 with inbox := [] } : TopicListWorld).core = some s2 := rfl
      have hx : w6.inbox[0]? = some (.confirmed τ2 H gone) := by simp [w6]
      simp only [TopicListWorld.next, show w6.core.isSome = true from rfl, ite_true, hx, Option.map_some]
      rw [show (w6.inbox.eraseIdx 0) = [] by simp [w6]]
      rw [tl_feed_eq hc6]
      simp only [hstep]
      simp [w7, w6, w5, w4, w3, w2, w1, s3, τ3]
    -- 8. the commit writes
    let w8 : TopicListWorld := { w7 with effects := [], store := W.tl.store.write H page gone,
                                         answered := (W.tl.answered ++ [(τ, H, page)]).filter (·.1 != τ),
                                         inbox := [.committed τ3 .applied] }
    have hn8 : w7.next (.perform 0) = some w8 := by
      simp only [TopicListWorld.next, w7, List.getElem?_cons_zero, Option.map_some, List.eraseIdx_cons_zero,
        TopicListWorld.performEffect, plan, w6, w5, w4, w3, hfind]
      simp [w8, w7, w6, w5, w4, w3, w2, w1, hguard]
    -- 9. its end is delivered: nothing is left
    let f3 : Fill Token := { f2 with token := τ3, stage := .committing }
    have hs3r : s3.running = [f3] := by simp [s3, State.advance, hs2r, f3, τ3]
    obtain ⟨hce, _, _, _⟩ := cycle_committed s3 f3 hs3r rfl
      (by simp [s3, s2, State.advance, hs1w, f3, f2, f]) .applied
    let s4 := (s3.step (.committed τ3 .applied)).state
    let w9 : TopicListWorld := { w8 with inbox := [], core := some s4 }
    have hn9 : w8.next (.deliver 0) = some w9 := by
      have hc8 : ({ w8 with inbox := [] } : TopicListWorld).core = some s3 := rfl
      have hx : w8.inbox[0]? = some (.committed τ3 .applied) := by simp [w8]
      simp only [TopicListWorld.next, show w8.core.isSome = true from rfl, ite_true, hx, Option.map_some]
      rw [show (w8.inbox.eraseIdx 0) = [] by simp [w8]]
      rw [tl_feed_eq hc8]
      have : (s3.step (.committed f3.token .applied)).effects.toList = [] := by rw [hce]
      simp only [Option.some.injEq]
      simp [w9, w8, s4, f3] at this ⊢
      try exact this
    refine ⟨{ W with tl := w9 }, ?_, rfl, ?_, rfl, rfl, rfl, rfl, H, hHp, hHb, rfl⟩
    · exact .step (tl_qstep (W := W) rfl hn1)
        (.step (tl_qstep (W := { W with tl := w1 }) rfl hn2)
        (.step (tl_qstep (W := { W with tl := w2 }) rfl hn3)
        (.step (tl_qstep (W := { W with tl := w3 }) rfl hn4)
        (.step (tl_qstep (W := { W with tl := w4 }) rfl hn5)
        (.step (tl_qstep (W := { W with tl := w5 }) rfl hn6)
        (.step (tl_qstep (W := { W with tl := w6 }) rfl hn7)
        (.step (tl_qstep (W := { W with tl := w7 }) rfl hn8)
        (.step (tl_qstep (W := { W with tl := w8 }) rfl hn9) (.refl _)))))))))
    · exact ⟨rfl, rfl, rfl, ht, rfl⟩

/-! ### Stored topics are known to the server -/

/-- Each stored topic, and each answered page's topic, is on the server or one it deleted (a store record only ever comes
from a server topic). -/
structure TlKnown (w : TopicListWorld) : Prop where
  store : ∀ t ∈ w.store.topics, w.onServer t.peer t.thread = true ∨ (t.peer, t.thread) ∈ w.deleted
  answered : ∀ e ∈ w.answered, ∀ p, e.2.2 = some p → w.onServer p.peer p.thread = true ∨ (p.peer, p.thread) ∈ w.deleted

theorem mem_merge {s : TopicListStore} {t u : TlTopic} (hu : u ∈ (s.merge t).topics) :
    (u.peer = t.peer ∧ u.thread = t.thread) ∨ u ∈ s.topics := by
  unfold TopicListStore.merge at hu
  split at hu
  · simp only [List.mem_map] at hu
    obtain ⟨u0, hu0, rfl⟩ := hu
    split
    · exact Or.inl ⟨rfl, rfl⟩
    · exact Or.inr hu0
  · simp only [List.mem_append, List.mem_singleton] at hu
    rcases hu with hu | rfl
    · exact Or.inr hu
    · exact Or.inl ⟨rfl, rfl⟩

theorem mem_write {s : TopicListStore} {h : Hole} {page : TlPage} {removed : List Nat} {u : TlTopic}
    (hu : u ∈ (s.write h page removed).topics) :
    (∃ p, page = some p ∧ u.peer = p.peer ∧ u.thread = p.thread) ∨
      (u ∈ s.topics ∧ ¬ (u.peer = h.peer ∧ u.thread ∈ removed)) := by
  have hrem : ∀ v ∈ (s.remove h.peer removed).topics, v ∈ s.topics ∧ ¬ (v.peer = h.peer ∧ v.thread ∈ removed) := by
    intro v hv
    obtain ⟨hv, hn⟩ := List.mem_filter.mp hv
    exact ⟨hv, fun ⟨h1, h2⟩ => by simp [h1, h2] at hn⟩
  unfold TopicListStore.write at hu
  cases page with
  | none => exact Or.inr (hrem u hu)
  | some p =>
    rcases mem_merge hu with h1 | h1
    · exact Or.inl ⟨p, rfl, h1⟩
    · exact Or.inr (hrem u h1)

theorem onServer_iff (w : TopicListWorld) (a b : Nat) :
    w.onServer a b = true ↔ ∃ t ∈ w.topics, t.peer = a ∧ t.thread = b := by
  simp [TopicListWorld.onServer]

theorem onServer_pairs {w w' : TopicListWorld} (h : tlPairs w'.topics = tlPairs w.topics) (a b : Nat) :
    w'.onServer a b = w.onServer a b := by
  have key : ∀ v : TopicListWorld, v.onServer a b = true ↔ (a, b) ∈ tlPairs v.topics := by
    intro v; rw [onServer_iff]; simp [tlPairs]
  cases h1 : w.onServer a b <;> cases h2 : w'.onServer a b <;> try rfl
  · exact absurd ((key w).mpr (h ▸ (key w').mp h2)) (by simp [h1])
  · exact absurd ((key w').mpr (h ▸ (key w).mp h1)) (by simp [h2])

theorem TlKnown.transfer {w w' : TopicListWorld} (kn : TlKnown w) (hp : tlPairs w'.topics = tlPairs w.topics)
    (hd : w'.deleted = w.deleted) (ha : w'.answered = w.answered)
    (hs : ∀ u ∈ w'.store.topics, w.onServer u.peer u.thread = true ∨
      ∃ v ∈ w.store.topics, v.peer = u.peer ∧ v.thread = u.thread) : TlKnown w' := by
  refine ⟨fun u hu => ?_, fun e he q hq => ?_⟩
  · rw [onServer_pairs hp, hd]
    rcases hs u hu with h | ⟨v, hv, h1, h2⟩
    · exact Or.inl h
    · rw [← h1, ← h2]; exact kn.store v hv
  · rw [onServer_pairs hp, hd]; rw [ha] at he; exact kn.answered e he q hq

theorem TlKnown.next {w w' : TopicListWorld} (kn : TlKnown w) {c : TlChoice} (h : w.next c = some w') :
    TlKnown w' := by
  have feed : ∀ (v : TopicListWorld) (x : Input Token), TlKnown v → TlKnown (v.feed x) := by
    intro v x hv; unfold TopicListWorld.feed; split
    · exact ⟨hv.store, hv.answered⟩
    · exact hv
  cases c with
  | perform i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      simp only [TopicListWorld.performEffect]
      split
      · rename_i k hole page hf
        have hpk : ∀ q, page = some q → w.onServer q.peer q.thread = true ∨ (q.peer, q.thread) ∈ w.deleted :=
          kn.answered _ (List.mem_of_find?_eq_some hf)
        split
        · refine ⟨fun u hu => ?_, fun e he => kn.answered e (List.mem_filter.mp he).1⟩
          rcases mem_write hu with ⟨q, hq, h1, h2⟩ | ⟨hu, _⟩
          · rw [h1, h2]; exact hpk q hq
          · exact kn.store u hu
        · exact ⟨kn.store, fun e he => kn.answered e (List.mem_filter.mp he).1⟩
      · exact ⟨kn.store, fun e he => kn.answered e (List.mem_filter.mp he).1⟩
    | _ => simp only [TopicListWorld.performEffect]; exact ⟨kn.store, kn.answered⟩
  | answer i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, _, rfl⟩ := h
    refine ⟨kn.store, fun e he q hq => ?_⟩
    simp only [List.mem_append, List.mem_singleton] at he
    rcases he with he | rfl
    · exact kn.answered e he q hq
    · left
      have := (highestTopic_mem hq).1
      exact (onServer_iff _ _ _).mpr ⟨q, this, rfl, rfl⟩
  | fail i | answerConfirm i | failConfirm i | fire i =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ⟨kn.store, kn.answered⟩
  | deliver i =>
    simp only [TopicListWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact feed _ _ ⟨kn.store, kn.answered⟩
    · cases h
  | want peer =>
    simp only [TopicListWorld.next] at h
    split at h
    · split at h
      · cases h; exact feed _ _ kn
      · cases h
    · cases h
  | unwant =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact feed _ _ kn
  | viewOn peer | viewOff peer =>
    simp only [TopicListWorld.next] at h
    split at h <;> cases h <;> exact ⟨kn.store, kn.answered⟩
  | create peer thread =>
    simp only [TopicListWorld.next, TopicListWorld.brought] at h
    split at h
    · cases h
    · cases h
      have grow : ∀ a b, w.onServer a b = true →
          ({ w with topics := w.topics ++ [{ peer, thread, key := { timestamp := w.nextDate, messageId := 0, thread },
                                             readId := 0 }] } : TopicListWorld).onServer a b = true := by
        intro a b hab
        obtain ⟨t, ht, h1, h2⟩ := (onServer_iff _ _ _).mp hab
        exact (onServer_iff _ _ _).mpr ⟨t, List.mem_append_left _ ht, h1, h2⟩
      refine ⟨fun u hu => ?_, fun e he q hq => (kn.answered e he q hq).imp_left (grow _ _)⟩
      rcases mem_merge hu with ⟨h1, h2⟩ | hu
      · left; rw [h1, h2]
        exact (onServer_iff _ _ _).mpr ⟨_, List.mem_append_right _ (List.mem_singleton_self _), rfl, rfl⟩
      · exact (kn.store u hu).imp_left (grow _ _)
  | move peer thread =>
    simp only [TopicListWorld.next, TopicListWorld.brought, Option.map_eq_some_iff] at h
    obtain ⟨t0, ht0, rfl⟩ := h
    have hm := List.find?_some ht0
    simp only [Bool.and_eq_true, beq_iff_eq] at hm
    refine kn.transfer (tlPairs_map (fun u _ => ?_)) rfl rfl (fun u hu => ?_)
    · split
      · rename_i hc; simp only [Bool.and_eq_true, beq_iff_eq] at hc; exact ⟨hm.1.trans hc.1.symm, hm.2.trans hc.2.symm⟩
      · exact ⟨rfl, rfl⟩
    · rcases mem_merge hu with ⟨h1, h2⟩ | hu
      · left; rw [h1, h2]
        exact (onServer_iff _ _ _).mpr ⟨t0, List.mem_of_find?_eq_some ht0, rfl, rfl⟩
      · exact Or.inr ⟨u, hu, rfl, rfl⟩
  | read peer thread readId =>
    simp only [TopicListWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    have hpairs : ∀ u ∈ w.topics, ((fun (u : TlTopic) => if u.peer == peer && u.thread == thread then
        { u with readId } else u) u).peer = u.peer ∧ ((fun (u : TlTopic) => if u.peer == peer && u.thread == thread then
        { u with readId } else u) u).thread = u.thread := fun u _ => by simp only; split <;> exact ⟨rfl, rfl⟩
    split
    · rename_i st hst
      have hstm : st ∈ w.store.topics := List.mem_of_find?_eq_some hst
      refine kn.transfer (tlPairs_map hpairs) rfl rfl (fun u hu => ?_)
      rcases mem_merge hu with ⟨h1, h2⟩ | hu
      · exact Or.inr ⟨st, hstm, h1.symm, h2.symm⟩
      · exact Or.inr ⟨u, hu, rfl, rfl⟩
    · exact kn.transfer (tlPairs_map hpairs) rfl rfl (fun u hu => Or.inr ⟨u, hu, rfl, rfl⟩)
  | delete peer thread =>
    simp only [TopicListWorld.next] at h
    split at h
    · cases h
      have tr : ∀ a b, w.onServer a b = true ∨ (a, b) ∈ w.deleted →
          ({ w with topics := w.topics.filter (fun t => !(t.peer == peer && t.thread == thread)),
                    deleted := w.deleted ++ [(peer, thread)] } : TopicListWorld).onServer a b = true ∨
            (a, b) ∈ w.deleted ++ [(peer, thread)] := by
        intro a b hab
        rcases hab with hab | hab
        · obtain ⟨t, ht, h1, h2⟩ := (onServer_iff _ _ _).mp hab
          by_cases hp : t.peer = peer ∧ t.thread = thread
          · right; rw [← h1, ← h2, hp.1, hp.2]; exact List.mem_append_right _ (List.mem_singleton_self _)
          · left; exact (onServer_iff _ _ _).mpr ⟨t, List.mem_filter.mpr ⟨ht, by
            by_cases hp1 : t.peer = peer
            · have hp2 : ¬ t.thread = thread := fun h2 => hp ⟨hp1, h2⟩
              simp [hp2]
            · simp [hp1]⟩, h1, h2⟩
        · exact Or.inr (List.mem_append_left _ hab)
      exact ⟨fun u hu => tr _ _ (kn.store u hu), fun e he q hq => tr _ _ (kn.answered e he q hq)⟩
    · cases h

theorem tlKnown_always {w : TWorld} (h : TReachable w) : TlKnown w.tl := by
  induction h with
  | initial => exact ⟨fun _ h => by simp at h, fun _ h => by simp at h⟩
  | fresh => exact ⟨fun _ h => by simp at h, fun _ h => by simp at h⟩
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, _, rfl⟩ := hc
      show TlKnown (_ : TopicListWorld)
      unfold TopicListWorld.afterMain
      split
      · exact ⟨ih.store, fun _ h => by simp [TopicListWorld.killed] at h⟩
      · split
        · exact ⟨ih.store, ih.answered⟩
        · exact ih
      · split
        · exact ⟨fun _ h => by simp [TopicListWorld.resetLists] at h, fun _ h => by simp [TopicListWorld.resetLists] at h⟩
        · exact ih
      · split
        · exact ⟨fun _ h => by simp [TopicListWorld.resetLists, TopicListWorld.launched] at h,
            fun _ h => by simp [TopicListWorld.resetLists, TopicListWorld.launched] at h⟩
        · exact ih
      · exact ih
    | tl c =>
      simp only [TWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨tl, htl, rfl⟩ := hc
      exact ih.next htl

/-! ### A sweep's cleanliness -/

/-- Every stored topic of `peer` is on the server, or still below its boundary (a later page of the sweep confirms
it). -/
def TlCleanBelow (w : TopicListWorld) (peer : Nat) : Prop :=
  ∀ t ∈ w.store.topics, t.peer = peer → w.onServer t.peer t.thread = true ∨ (w.store.boundaryOf peer).covers t.key = true

/-- A fresh page written over the peer's hole, removing the left-out topics the server deleted, keeps every stored topic
of the peer on the server or below the new boundary. -/
theorem cleanBelow_write {v v' : TopicListWorld} (kn : TlKnown v) {peer : Nat} (hc : TlCleanBelow v peer)
    {hole : Hole} (hp : hole.peer = peer) (hb : hole.boundary = v.store.boundaryOf peer) (ht : v'.topics = v.topics)
    (hs : v'.store = v.store.write hole (v.pageOf hole)
      ((v.leftOut hole (v.pageOf hole)).filter fun x => v.deleted.contains (hole.peer, x))) :
    TlCleanBelow v' peer := by
  have hon : ∀ a b, v'.onServer a b = v.onServer a b := fun a b => by unfold TopicListWorld.onServer; rw [ht]
  intro t htm htp
  rw [hon]
  rw [hs] at htm ⊢
  -- A stored topic of the peer in the page's span, not removed, is on the server.
  have inSpan : t ∈ v.store.topics → tlInSpan hole (v.pageOf hole) t = true →
      ¬ (t.peer = hole.peer ∧ t.thread ∈ (v.leftOut hole (v.pageOf hole)).filter
        fun x => v.deleted.contains (hole.peer, x)) → v.onServer t.peer t.thread = true := by
    intro htold hspan hnr
    have hl : t.thread ∈ v.leftOut hole (v.pageOf hole) :=
      List.mem_map.mpr ⟨t, List.mem_filter.mpr ⟨htold, hspan⟩, rfl⟩
    have hnd : (t.peer, t.thread) ∉ v.deleted := by
      intro hd
      apply hnr
      refine ⟨by rw [hp, htp], List.mem_filter.mpr ⟨hl, ?_⟩⟩
      rw [hp, ← htp]; simpa using hd
    exact (kn.store t htold).resolve_right hnd
  rcases mem_write htm with ⟨p, hpg, h1, h2⟩ | ⟨htold, hnr⟩
  · left; rw [h1, h2]
    exact (onServer_iff _ _ _).mpr ⟨p, (highestTopic_mem hpg).1, rfl, rfl⟩
  · rcases hc t htold htp with h | hcov
    · exact Or.inl h
    · rw [boundaryOf_write]
      simp only [← hp, ite_true]
      have hspan0 : t.peer = hole.peer ∧ hole.boundary.covers t.key = true := ⟨by rw [hp, htp], by rw [hb]; exact hcov⟩
      cases hpg : v.pageOf hole with
      | none =>
        left; refine inSpan htold ?_ hnr
        rw [hpg]; simp [tlInSpan, hspan0.1, hspan0.2]
      | some p =>
        by_cases habove : p.key.above t.key = true
        · right; exact habove
        · left
          have hpm := highestTopic_mem hpg
          simp only [Bool.and_eq_true, beq_iff_eq] at hpm
          by_cases hth : p.thread = t.thread
          · exact (onServer_iff _ _ _).mpr ⟨p, hpm.1, by rw [hpm.2.1, hspan0.1], hth⟩
          · refine inSpan htold ?_ hnr
            rw [hpg]
            simp only [tlInSpan, hspan0.1, beq_self_eq_true, hspan0.2, Bool.true_and, Option.all_some,
              Bool.and_eq_true, Bool.not_eq_true', bne_iff_ne, ne_eq]
            exact ⟨by simpa using habove, hth⟩

/-! ### The cycles -/

theorem tl_cycles (P : TopicListWorld → Prop) (peer : Nat)
    (hP : ∀ (W W' : TWorld) (hole : Hole), TReachable W → P W.tl → hole.peer = peer →
      hole.boundary = W.tl.store.boundaryOf peer → W'.tl.topics = W.tl.topics →
      W'.tl.store = W.tl.store.write hole (W.tl.pageOf hole)
        ((W.tl.leftOut hole (W.tl.pageOf hole)).filter fun x => W.tl.deleted.contains (hole.peer, x)) → P W'.tl)
    (n : Nat) : ∀ W : TWorld, TReachable W → W.tl.core.isSome = true → peer ∈ W.tl.viewing → TlQuiet W.tl →
      P W.tl → tlMu W.tl.topics W.tl.store peer ≤ n →
      ∃ W', TQuiescentRun W W' ∧ W'.main = W.main ∧ W'.tl.store.boundaryOf peer = .complete ∧ P W'.tl ∧
        TlQuiet W'.tl ∧ W'.tl.core.isSome = true ∧ W'.tl.viewing = W.tl.viewing := by
  induction n with
  | zero =>
    intro W h hc hv hq hp hm
    by_cases hb : W.tl.store.boundaryOf peer = .complete
    · exact ⟨W, .refl W, rfl, hb, hp, hq, hc, rfl⟩
    · exfalso; unfold tlMu at hm; simp only [hb, ↓reduceIte] at hm; omega
  | succ n ih =>
    intro W h hc hv hq hp hm
    by_cases hb : W.tl.store.boundaryOf peer = .complete
    · exact ⟨W, .refl W, rfl, hb, hp, hq, hc, rfl⟩
    · obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hc
      obtain ⟨W2, r2, hm2, hq2, hv2, hc2, ht2, _, hole, hhp, hhb, hst⟩ := tl_fill_cycle h hs hq hv hb
      have h2 := r2.reachable h
      have hlt : tlMu W2.tl.topics W2.tl.store peer < tlMu W.tl.topics W.tl.store peer := by
        rw [ht2, hst, ← hhp]; exact mu_write (by rw [hhp]; exact hhb) _
      obtain ⟨W3, r3, hm3, hb3, hp3, hq3, hc3, hv3⟩ := ih W2 h2 hc2 (by rw [hv2]; exact hv) hq2
        (hP W W2 hole h hp hhp hhb ht2 hst) (by omega)
      exact ⟨W3, r2.trans r3, hm3.trans hm2, hb3, hp3, hq3, hc3, hv3.trans hv2⟩

theorem tl_afterMain_frame (tl : TopicListWorld) (main : World) (c : Choice) :
    (tl.afterMain main c).viewing = tl.viewing ∧ (TlQuiet tl → TlQuiet (tl.afterMain main c)) ∧
      ((tl.afterMain main c).store = tl.store ∨ (tl.afterMain main c).store = {}) := by
  unfold TopicListWorld.afterMain
  split
  · exact ⟨rfl, fun _ => ⟨rfl, rfl, rfl, rfl, rfl⟩, Or.inl rfl⟩
  · split
    · exact ⟨rfl, id, Or.inl rfl⟩
    · exact ⟨rfl, id, Or.inl rfl⟩
  · split
    · exact ⟨rfl, id, Or.inr rfl⟩
    · exact ⟨rfl, id, Or.inl rfl⟩
  · split
    · exact ⟨rfl, id, Or.inr rfl⟩
    · exact ⟨rfl, id, Or.inl rfl⟩
  · exact ⟨rfl, id, Or.inl rfl⟩

/-- An M3 quiescent run, lifted to the combined world: the topic lists follow it (kills, launches, resets), their views
kept, a quiet world kept quiet, the store kept or wiped. -/
theorem tl_lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : TWorld, W.main = m → ∃ W', TQuiescentRun W W' ∧ W'.main = m' ∧ W'.tl.viewing = W.tl.viewing ∧
      (TlQuiet W.tl → TlQuiet W'.tl) ∧ (W'.tl.store = W.tl.store ∨ W'.tl.store = {}) := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm, rfl, id, Or.inl rfl⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : TQuiescentStep W { main := m1, tl := W.tl.afterMain W.main c } :=
      .main c hq hwat (by simp [TWorld.next, hn])
    obtain ⟨hv0, hq0, hs0⟩ := tl_afterMain_frame W.tl W.main c
    obtain ⟨W', r', hm', hv', hq', hs'⟩ := ih { main := m1, tl := W.tl.afterMain W.main c } rfl
    refine ⟨W', .step st r', hm', hv'.trans hv0, fun h => hq' (hq0 h), ?_⟩
    rcases hs' with h1 | h1
    · rcases hs0 with h2 | h2
      · exact Or.inl (h1.trans h2)
      · exact Or.inr (h1.trans h2)
    · exact Or.inr h1

/-- The M3 run to a terminal world, lifted: the M3 world synced, every channel synced, the topic lists' core running. -/
theorem tl_main_phase {w : TWorld} (h : TReachable w) :
    ∃ W1, TQuiescentRun w W1 ∧ Synced W1.main ∧ (∀ c ∈ W1.main.server.channels, ChannelSynced W1.main c.id) ∧
      W1.tl.core.isSome = true ∧ W1.tl.viewing = w.tl.viewing ∧ (TlQuiet w.tl → TlQuiet W1.tl) ∧
      (W1.tl.store = w.tl.store ∨ W1.tl.store = {}) ∧ ∀ W2 : TWorld, W2.main = W1.main → Synced W2.main ∧
        ∀ c ∈ W2.main.server.channels, ChannelSynced W2.main c.id := by
  have hm := tl_main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1, hv1, hq1, hs1⟩ := tl_lift_main r w rfl
  have h1 := r1.reachable h
  have hcore : m'.core.isSome = true := by
    cases hco : m'.core with
    | some _ => rfl
    | none =>
      exfalso
      exact ht m'.launched (.next .launch rfl (Or.inl (Proofs.terminal_watches ht)) (by simp [World.next, hco]))
  have hsy := Proofs.terminal_synced hm' ht
  have hch := fun c (hc : c ∈ m'.server.channels) => Proofs.channel_terminal_synced hm' ht hc
  refine ⟨W1, r1, hm1 ▸ hsy, hm1 ▸ hch, by rw [(tInv_always h1).link, hm1]; simp [hcore, Proofs.terminal_state hm' ht],
    hv1, hq1, hs1, ?_⟩
  intro W2 hm2
  rw [hm2, hm1]; exact ⟨hsy, hch⟩

/-! ### The theorems -/

/-- The topic lists' liveness: from every reachable world with a view on `peer`'s list, quiescent steps reach one where
the account and every channel are synced (M3) and `peer`'s list is complete, every server topic of it stored. -/
theorem tl_synced_reachable {w : TWorld} (h : TReachable w) {peer : Nat} (hv : peer ∈ w.tl.viewing) :
    ∃ w', TQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      TopicListSynced w'.tl peer := by
  obtain ⟨W1, r1, _, _, hc1, hv1, _, _, hsync⟩ := tl_main_phase h
  have h1 := r1.reachable h
  obtain ⟨W2, r2, hm2, hq2, hv2, hc2, _, _⟩ := tl_drain h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hb3, _⟩ := tl_cycles (fun _ => True) peer (fun _ _ _ _ _ _ _ _ _ => trivial) _ W2 h2 hc2
    (by rw [hv2, hv1]; exact hv) hq2 trivial (Nat.le_refl _)
  have h3 := r3.reachable h2
  obtain ⟨hs, hch⟩ := hsync W3 (hm3.trans hm2)
  refine ⟨W3, r1.trans (r2.trans r3), hs, hch, hb3, fun t ht htp => ?_⟩
  rcases tl_covered_always h3 t ht with hl | hcov
  · exact hl
  · rw [htp, hb3] at hcov; cases hcov

/-- A sweep from the top: from a reachable world with nothing in flight for the topic lists, a view on `peer`'s list and
its boundary at the top, quiescent steps also leave no stored topic of `peer` the server deleted. -/
theorem tl_clean_reachable {w : TWorld} (h : TReachable w) {peer : Nat} (hv : peer ∈ w.tl.viewing)
    (hq : TlQuiet w.tl) (htop : w.tl.store.boundaryOf peer = .top) :
    ∃ w', TQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      TopicListSynced w'.tl peer ∧ TopicListClean w'.tl peer := by
  obtain ⟨W1, r1, _, _, hc1, hv1, hq1, hs1, hsync⟩ := tl_main_phase h
  have h1 := r1.reachable h
  have hclean1 : TlCleanBelow W1.tl peer := by
    intro t _ _
    right
    rcases hs1 with hs | hs
    · rw [hs, htop]; rfl
    · rw [hs]; rfl
  obtain ⟨W3, r3, hm3, hb3, hcl3, -⟩ := tl_cycles (fun v => TlCleanBelow v peer) peer
    (fun W W' hole hW hP hhp hhb ht hst => cleanBelow_write (tlKnown_always hW) hP hhp hhb ht hst) _ W1 h1 hc1
    (by rw [hv1]; exact hv) (hq1 hq) hclean1 (Nat.le_refl _)
  have h3 := r3.reachable h1
  obtain ⟨hs, hch⟩ := hsync W3 hm3
  refine ⟨W3, r1.trans r3, hs, hch, ⟨hb3, fun t ht htp => ?_⟩, fun t ht htp => ?_⟩
  · rcases tl_covered_always h3 t ht with hl | hcov
    · exact hl
    · rw [htp, hb3] at hcov; cases hcov
  · rcases hcl3 t ht htp with hon | hcov
    · exact hon
    · rw [hb3] at hcov; cases hcov

end Model

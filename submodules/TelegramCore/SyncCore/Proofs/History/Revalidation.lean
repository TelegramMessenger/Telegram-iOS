import Proofs.History.Liveness

/-!
Revalidation's liveness (M5b Task 4; per validated space, phase C4b.2c): from every reachable world whose core runs,
quiescent steps reach one where every viewed space has no hole and no viewed space the app revalidates has anything to
revalidate (`history_revalidated_reachable`; the model's revalidation is a batch of one viewed space, fed for a view of a
`Space.validated` space, as `HistoryViewStateValidation.swift` asks it). The measure is lexicographic: Liveness's `mu`
first (stale pages, owed chats, unstored server ids, the viewed anchors' gap, the viewed spaces' held ids), then `vV`,
the validated views' ids to validate (`HStore.toValidateIn`). No quiescent step raises the pair: a step that can add an id to
validate (a stale page's commit, which tags its page; a close, which uncovers tagged ids; an owed delivery) lowers
`mu`. A drain settles; from a settled world without holes a validated view's revalidation fill takes its highest id out
of `toValidateIn`, so `vV` drops.
-/

namespace Model

open SyncCore SyncCore.History

/-! ### Two facts of every reachable world: an unverified id is stored, and a space is viewed once -/

def UnvOk (w : HistoryWorld) : Prop := ∀ p, ∀ i ∈ (w.store p).unverified, i ∈ (w.store p).stored

theorem UnvOk.congr {w w' : HistoryWorld} (h : UnvOk w) (hs : w'.stores = w.stores) : UnvOk w' := by
  intro p i hi
  have : w'.store p = w.store p := by simp [HistoryWorld.store, hs]
  rw [this] at hi ⊢; exact h p i hi

/-- Safety's `AnchorOk.unverified`. -/
theorem unvOk_always {w : HistoryWorld} (h : HReachable w) : UnvOk w := (hInvAll_always h).2.2.unverified

theorem unvOk_good {w : HistoryWorld} (h : HGood w) : UnvOk w := h.anchor.unverified

theorem perform_viewing (w : HistoryWorld) (e : History.Effect Token) : (w.performEffect e).viewing = w.viewing := by
  cases e with
  | commit t plan =>
    obtain ⟨_, _, _, _, heq⟩ := commit_shape w t plan
    simp only [HistoryWorld.performEffect]; rw [heq]
  | readCandidates => simp only [HistoryWorld.performEffect]; split <;> rfl
  | confirm => simp only [HistoryWorld.performEffect]; split <;> rfl
  | send => rfl
  | startTimer => rfl
  | cancel => rfl

/-- A chat's space is viewed once. -/
theorem viewing_nodup {w : HistoryWorld} (h : HReachable w) : w.viewing.Nodup := by
  induction h with
  | initial => exact List.nodup_nil
  | @step w c w' hr hs ih =>
    cases c with
    | viewOn peer sp =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs
      · rename_i hc
        cases hs
        simp only [Bool.or_eq_true, not_or] at hc
        exact List.nodup_cons.mpr ⟨by simpa using hc.1.1, ih⟩
    | viewOff peer sp =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih.filter _
      · cases hs
    | fail i | refuse i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | confirmFail i | refuseConfirm i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | newMessage peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · split at hs
        · cases hs; exact ih
        · cases hs; exact ih
      · cases hs
    | newMessages peer more =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · split at hs
        · cases hs; exact ih
        · cases hs; exact ih
      · cases hs
    | delete peer id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | gap peer lo hi' drop =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | missed peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | foreignWrite peer id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | tooLong peer drop =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs; exact ih
    | resetPastNoTop peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | resetPast peer top =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | channelReset peer how =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | dialogTop peer ns =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hs
      obtain ⟨c, _, top, _, rfl⟩ := hs
      exact ih
    | seed peer sp =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs
      · cases hs; exact ih
    | retag peer id e =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | clearedTo peer top =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | clear peer th =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | historyStart peer th id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | sentInPlace peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | link peer sp id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · split at hs
        · cases hs
        · cases hs; rw [(feed_stores w _).2]; exact ih
      · cases hs
    | perform i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨e, _, rfl⟩ := hs
      rw [perform_viewing]; exact ih
    | _ => rw [(quiescent_mu (holesOk_always hr) (hInvAll_always hr).1 (hInvAll_always hr).2.2 rfl hs
        (StepPays.ofNotPerform (fun _ h => by cases h))).2]; exact ih
  | kill _ ih => exact ih
  | launch _ _ ih => exact ih

/-! ### The ids to validate -/

/-- A space's ids to validate in a store (`HStore.toValidateIn`). -/
def uCountIn (m : Nat → List Space) (s : HStore) (sp : Space) : Nat := (s.toValidateIn m sp).length

/-- The viewed spaces the app revalidates (`Space.validated`): the model's revalidation (`validate`) is fed for them. -/
def validatedViews (w : HistoryWorld) : List (Nat × Space) := w.viewing.filter (·.2.validated)

theorem mem_validatedViews {w : HistoryWorld} {v : Nat × Space} :
    v ∈ validatedViews w ↔ v ∈ w.viewing ∧ v.2.validated = true := by
  unfold validatedViews; exact List.mem_filter

theorem validatedViews_congr {w w' : HistoryWorld} (hv : w'.viewing = w.viewing) :
    validatedViews w' = validatedViews w := by
  unfold validatedViews; rw [hv]

/-- The validated views of chats the world knows (phase C4g): a view of a chat it does not know, a left channel's, is
excused, as `HistorySynced.bK` excuses its holes. With every view's chat known, `validatedViews` (`validatedViewsK_eq`). -/
def validatedViewsK (w : HistoryWorld) : List (Nat × Space) :=
  w.viewing.filter fun v => v.2.validated && (w.chat? v.1).isSome

theorem mem_validatedViewsK {w : HistoryWorld} {v : Nat × Space} :
    v ∈ validatedViewsK w ↔ v ∈ w.viewing ∧ v.2.validated = true ∧ (w.chat? v.1).isSome = true := by
  unfold validatedViewsK; simp [List.mem_filter]

theorem validatedViewsK_congr {w w' : HistoryWorld} (hv : w'.viewing = w.viewing) (hc : w'.chats = w.chats) :
    validatedViewsK w' = validatedViewsK w := by
  unfold validatedViewsK; rw [hv]; simp only [HistoryWorld.chat?, hc]

theorem validatedViewsK_eq {w : HistoryWorld} (hkv : KnownViews w) : validatedViewsK w = validatedViews w := by
  unfold validatedViewsK validatedViews
  refine List.filter_congr fun v hv => ?_
  rw [hkv v hv]; simp

/-- The viewed validated spaces' ids to validate, of the chats the world knows. -/
def uV (w : HistoryWorld) : Nat := ((validatedViewsK w).map fun v => uCountIn w.spacesOf (w.store v.1) v.2).sum

def vV (w : HistoryWorld) : Nat := uV w

theorem sum_map_le_of {α : Type} {f g : α → Nat} : ∀ (l : List α), (∀ x ∈ l, f x ≤ g x) →
    (l.map f).sum ≤ (l.map g).sum
  | [], _ => Nat.le_refl _
  | x :: rest, h => by
    simp only [List.map_cons, List.sum_cons]
    have h1 := sum_map_le_of rest (fun y hy => h y (List.mem_cons_of_mem _ hy))
    have h2 := h x List.mem_cons_self
    omega

theorem sum_map_lt_of {α : Type} {f g : α → Nat} : ∀ (l : List α), (∀ x ∈ l, f x ≤ g x) → ∀ y ∈ l, f y < g y →
    (l.map f).sum < (l.map g).sum
  | [], _, _, hy, _ => by simp at hy
  | x :: rest, h, y, hy, hlt => by
    simp only [List.map_cons, List.sum_cons]
    have h1 := sum_map_le_of rest (fun z hz => h z (List.mem_cons_of_mem _ hz))
    have h2 := h x List.mem_cons_self
    rcases List.mem_cons.mp hy with rfl | hy
    · omega
    · have := sum_map_lt_of rest (fun z hz => h z (List.mem_cons_of_mem _ hz)) y hy hlt
      omega

theorem filter_mono_sublist {p q : Nat → Bool} : ∀ (l : List Nat), (∀ x ∈ l, p x = true → q x = true) →
    (l.filter p).Sublist (l.filter q)
  | [], _ => List.Sublist.slnil
  | x :: rest, h => by
    have ih := filter_mono_sublist rest (fun y hy => h y (List.mem_cons_of_mem _ hy))
    simp only [List.filter_cons]
    by_cases hp : p x = true
    · simp only [hp, ite_true, h x List.mem_cons_self hp]; exact ih.cons_cons x
    · simp only [hp, Bool.false_eq_true, ite_false]
      split
      · exact ih.cons x
      · exact ih

theorem sublist_length_lt {l m : List Nat} (h : l.Sublist m) {x : Nat} (hx : x ∈ m) (hn : x ∉ l) :
    l.length < m.length := by
  rcases Nat.lt_or_eq_of_le h.length_le with h' | h'
  · exact h'
  · exact absurd ((h.eq_of_length h') ▸ hx) hn

/-- A commit that stores its page and deletes some stored ids, drops tags and opens no hole of `sp` leaves no more to
validate in `sp`, and less when an id to validate loses its tag. -/
theorem toValidateIn_sublist {m : Nat → List Space} {sp : Space} {s s' : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored)
    {page gone : List Nat}
    (hst : s'.stored = (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i)
    (hunv : ∀ i ∈ s'.unverified, i ∈ s.unverified)
    (hh : ∀ i, i ≤ topId → s.inHoleIn sp i = true → s'.inHoleIn sp i = true) :
    (s'.toValidateIn m sp).Sublist (s.toValidateIn m sp) := by
  unfold HStore.toValidateIn
  rw [hst, List.filter_append]
  have hB : (page.filter fun i => !s.stored.contains i).filter
      (fun i => s'.unverified.contains i && (m i).contains sp && !s'.inHoleIn sp i && decide (0 < i) &&
        decide (i ≤ topId)) = [] := by
    rw [List.filter_eq_nil_iff]
    intro i hi
    have hns : i ∉ s.stored := by simpa using (List.mem_filter.mp hi).2
    have : i ∉ s'.unverified := fun h => hns (hu i (hunv i h))
    simp [this]
  rw [hB, List.append_nil]
  refine (List.Sublist.filter _ List.filter_sublist).trans (filter_mono_sublist _ fun i _ h => ?_)
  simp only [Bool.and_eq_true, List.contains_iff_mem, Bool.not_eq_true', decide_eq_true_eq] at h ⊢
  refine ⟨⟨⟨⟨hunv i h.1.1.1.1, h.1.1.1.2⟩, ?_⟩, h.1.2⟩, h.2⟩
  cases hs : s.inHoleIn sp i with
  | false => rfl
  | true => exact absurd (hh i h.2 hs) (by simp [h.1.1.2])

theorem toValidateIn_raised (m : Nat → List Space) (s : HStore) (sp : Space) :
    s.raised.toValidateIn m sp = s.toValidateIn m sp := by
  simp only [HStore.toValidateIn, HStore.inHoleIn, HStore.holesIn, raised_stored, raised_holes, raised_unverified,
    raised_spaceHoles]

theorem uCountIn_raised (m : Nat → List Space) (s : HStore) (sp : Space) : uCountIn m s.raised sp = uCountIn m s sp := by
  unfold uCountIn; rw [toValidateIn_raised]

theorem toValidateIn_unverified {m : Nat → List Space} {s : HStore} {sp : Space} {x : Nat}
    (h : x ∈ s.toValidateIn m sp) : x ∈ s.unverified := by
  simp only [HStore.toValidateIn, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem] at h
  exact h.2.1.1.1.1

/-- For the main history the ids to validate in a space are `toValidate`'s: every message lies in the main history. -/
theorem toValidateIn_main (w : HistoryWorld) (s : HStore) : s.toValidateIn w.spacesOf Space.main = s.toValidate := by
  unfold HStore.toValidateIn HStore.toValidate
  congr 1; funext i
  simp [spacesOf_main w i, HStore.inHoleIn, HStore.holesIn, HStore.inHole]

/-- A viewed main history's revalidation batch is `validationEntry`'s. -/
theorem validationEntryIn_main (w : HistoryWorld) (p : Nat) : w.validationEntryIn p Space.main = w.validationEntry p := by
  unfold HistoryWorld.validationEntryIn HistoryWorld.validationEntry
  rw [toValidateIn_main]; rfl

/-- A fan of holes into spaces, folded over ids, keeps every hole. -/
theorem fan_foldl_holeIn (m : Nat → List Space) (lo : Nat) {sp : Space} {i : Nat} :
    ∀ (l : List Nat) (t : HStore), t.holeIn sp i →
      (l.foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) lo (id - 1)) t).holeIn sp i
  | [], _, h => h
  | _ :: xs, _, h => fan_foldl_holeIn m lo xs _ (holeIn_addFanAllIn_of _ _ _ h)

/-- A revalidation's store keeps every hole of every space. -/
theorem validateStoreAll_holeIn (m : Nat → List Space) (s : HStore) (page gone found : List Nat) {sp : Space} {i : Nat}
    (h : s.holeIn sp i) : (validateStoreAll m s page gone found).holeIn sp i := by
  unfold validateStoreAll
  refine fan_foldl_holeIn m _ _ _ ?_
  obtain ⟨x, hx, h1, h2⟩ := h
  refine ⟨x, ?_, h1, h2⟩
  by_cases hsp : sp = Space.main
  · simp only [HStore.holesIn, hsp, ite_true, validateStore] at hx ⊢; exact List.mem_append_left _ hx
  · simp only [HStore.holesIn, hsp, ite_false, validateStore] at hx ⊢; exact hx

/-- A revalidation's store leaves no more to validate in any space. -/
theorem toValidateIn_validateAll_sublist (m : Nat → List Space) (sp : Space) {s : HStore}
    (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (page gone found : List Nat) :
    ((validateStoreAll m s page gone found).toValidateIn m sp).Sublist (s.toValidateIn m sp) :=
  toValidateIn_sublist (page := page) (gone := gone) hu ((validateStoreAll_mainEq m s page gone found).stored.trans rfl)
    (fun i hi => by
      rw [(validateStoreAll_mainEq m s page gone found).unverified] at hi
      exact (List.mem_filter.mp hi).1)
    (fun i _ hs => (inHoleIn_iff _ _ _).mpr (validateStoreAll_holeIn m s page gone found ((inHoleIn_iff _ _ _).mp hs)))

/-- A fresh commit tags nothing: its store's unverified ids are the store's before, but the gone. -/
theorem commitStoreIn_unverified (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    ∀ i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).unverified, i ∈ s.unverified := by
  intro i hi
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).unverified] at hi
    simp only [commitStore, HStore.closeFill, HStore.storePage, raised_unverified, List.mem_filter] at hi
    exact hi.1
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).unverified] at hi
    simp only [HStore.dropGone, List.mem_filter] at hi
    rw [← (storePageIn_other s m hsp page closed).2.1]
    exact hi.1

/-- A store whose stored ids are distinct, whose tags were all tags before and whose holes of `sp` cover at least what
they did (up to `topId`) has no more to validate in `sp`. -/
theorem uCountIn_sub {m : Nat → List Space} {sp : Space} {s s' : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored)
    (hnd : s'.stored.Nodup) (hunv : ∀ i ∈ s'.unverified, i ∈ s.unverified)
    (hh : ∀ i, i ≤ topId → s.inHoleIn sp i = true → s'.inHoleIn sp i = true) :
    uCountIn m s' sp ≤ uCountIn m s sp := by
  unfold uCountIn
  refine List.Nodup.length_le_of_subset (hnd.sublist List.filter_sublist) fun i hi => ?_
  simp only [HStore.toValidateIn, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem, Bool.not_eq_true',
    decide_eq_true_eq] at hi ⊢
  obtain ⟨_, ⟨⟨⟨h1, h1'⟩, h2⟩, h3⟩, h4⟩ := hi
  refine ⟨hu i (hunv i h1), ⟨⟨⟨hunv i h1, h1'⟩, ?_⟩, h3⟩, h4⟩
  cases hs : s.inHoleIn sp i with
  | false => rfl
  | true => exact absurd (hh i h4 hs) (by simp [h2])

/-- A step that changes only `p`'s store, with the views and the messages' spaces kept, leaves no more to validate when
`p`'s store has no more in each of its viewed validated spaces. -/
theorem vV_step {w w' : HistoryWorld} {p : Nat} (hview : w'.viewing = w.viewing) (hsp : w'.spaces = w.spaces)
    (hch : w'.chats = w.chats)
    (hother : ∀ q, q ≠ p → w'.store q = w.store q)
    (hcount : ∀ sp, (p, sp) ∈ validatedViewsK w →
      uCountIn w.spacesOf (w'.store p) sp ≤ uCountIn w.spacesOf (w.store p) sp) : vV w' ≤ vV w := by
  unfold vV uV
  rw [validatedViewsK_congr hview hch, funext (spacesOf_congr hsp)]
  refine sum_map_le_of _ fun v hv => ?_
  by_cases hvp : v.1 = p
  · obtain ⟨q, sp⟩ := v; simp only at hvp; subst hvp; exact hcount sp hv
  · rw [hother _ hvp]; exact Nat.le_refl _

theorem vV_congr {w w' : HistoryWorld} (hs : w'.stores = w.stores) (hv : w'.viewing = w.viewing)
    (hsp : w'.spaces = w.spaces) (hch : w'.chats = w.chats) : vV w' ≤ vV w :=
  vV_step (p := 0) hv hsp hch (fun q _ => store_of_stores hs q) (fun _ _ => by rw [store_of_stores hs]; exact Nat.le_refl _)

theorem find_of_record {w : HistoryWorld} {t : Token} {r : PageRec} (h : w.record? t = some r) :
    w.answered.find? (·.token == r.token) = some r := by
  have := (record?_mem h).2
  rw [this]; exact h

/-- A fresh commit lowers the measure, or leaves no more to validate: it tags nothing, so an id it adds to validate in a
space was tagged under a hole of that space its close took; when a validated view shows that space, that close drops
the measure (a new id stored, the viewed chat's anchor raised, or else a held id leaves the viewed space while no space
holds a new one). -/
theorem fresh_vV {w W : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (hu : UnvOk w)
    {r : PageRec} (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps) {closed : Nat × Nat}
    (hchats : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests)
    (hgaps : W.gaps = w.gaps) (hnx : W.nextId = w.nextId) (hsps : W.spaces = w.spaces)
    (hans : W.answered = w.answered.filter (·.token != r.token))
    (hstores : W.stores = (w.writeStore r.entry.key.peer (w.fillToTop r
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      ((commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed
        r.newest).reholeAfter r.entry.sp (!w.reconciles r.entry.key.peer) r.justified closed []))).stores)
    (hpay : w.reconciles r.entry.key.peer = true → (r.justified.1 < closed.1 ∨ closed.2 < r.justified.2) →
      ∃ g ∈ r.gone.getD [], g ∈ (w.store r.entry.key.peer).stored)
    (hnd : (W.store r.entry.key.peer).stored.Nodup) :
    MLt (mu W) (mu w) ∨ vV W ≤ vV w := by
  by_cases hP : w.reconciles r.entry.key.peer = true ∧ (r.justified.1 < closed.1 ∨ closed.2 < r.justified.2)
  · exact Or.inl (fresh_partial_lt h hi hao hrm hgap hchats hv hreq hgaps hnx hans hstores hpay hP)
  have okR := hi.records r hrm hgap
  generalize hpage : r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) = page at hstores
  generalize hX4 : commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
    page (r.gone.getD []) r.ids closed r.newest = X4 at hstores
  have hid : X4.reholeAfter r.entry.sp (!w.reconciles r.entry.key.peer) r.justified closed [] = X4 := by
    unfold HStore.reholeAfter
    cases hrc : w.reconciles r.entry.key.peer
    · rfl
    · have h1 : ¬ r.justified.1 < closed.1 := fun h => hP ⟨hrc, Or.inl h⟩
      have h2 : ¬ closed.2 < r.justified.2 := fun h => hP ⟨hrc, Or.inr h⟩
      simp [h1, h2]
  rw [hid] at hstores
  have hst : ∀ q, W.store q = if q = r.entry.key.peer then (w.fillToTop r page X4).raised else w.store q := fun q => by
    have hs' : W.stores = (w.setStore r.entry.key.peer (w.fillToTop r page X4).raised).stores := hstores
    have : W.store q = (w.setStore r.entry.key.peer (w.fillToTop r page X4).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hother : ∀ q, q ≠ r.entry.key.peer → W.store q = w.store q := fun q hq => by rw [hst]; simp [hq]
  -- a chat the world does not know (phase C4f): none of its spaces is viewed
  cases hpk : (w.chat? r.entry.key.peer).isSome
  · exact Or.inr (vV_step hv hsps hchats hother fun sp hsp => by
      have := (mem_validatedViewsK.mp hsp).2.2; simp [hpk] at this)
  replace okR := okR hpk
  have hXu : ∀ i ∈ ((w.fillToTop r page X4).raised).unverified, i ∈ (w.store r.entry.key.peer).unverified :=
    fun i hi' => by
      rw [raised_unverified, fillToTop_unverified, ← hX4] at hi'
      exact commitStoreIn_unverified _ _ _ _ _ _ _ _ _ i hi'
  by_cases hcl : ∀ sp, (r.entry.key.peer, sp) ∈ validatedViewsK w → ∀ i, i ≤ topId →
      (w.store r.entry.key.peer).holeIn sp i → ((w.fillToTop r page X4).raised).holeIn sp i
  · refine Or.inr (vV_step hv hsps hchats hother fun sp hsp => ?_)
    rw [hst]; simp only [ite_true]
    have hndX : ((w.fillToTop r page X4).raised).stored.Nodup := by
      have := hnd; rw [hst] at this; simpa using this
    exact uCountIn_sub (hu _) hndX hXu fun i hiT hs' =>
      (inHoleIn_iff _ _ i).mpr (hcl sp hsp i hiT ((inHoleIn_iff _ _ i).mp hs'))
  obtain ⟨sp, hspv, i, hiT, hsi, hxi⟩ : ∃ sp, (r.entry.key.peer, sp) ∈ validatedViewsK w ∧ ∃ i, i ≤ topId ∧
      (w.store r.entry.key.peer).holeIn sp i ∧ ¬ ((w.fillToTop r page X4).raised).holeIn sp i :=
    Classical.byContradiction fun hne => hcl fun sp hsp i hiT hs' =>
      Classical.byContradiction fun hx => hne ⟨sp, hsp, i, hiT, hs', hx⟩
  left
  have hpageS : ∀ j ∈ page, j ∈ w.serverIds r.entry.key.peer := fun j hj => by
    rw [← hpage] at hj
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hj
    rcases okR.ids j h1 with h' | h'
    · exact h'
    · simp [h'] at h2
  have hgone : ∀ i ∈ w.serverIds r.entry.key.peer, i ∉ r.gone.getD [] := fun i hs hg' => by
    cases hg : r.gone with
    | none => rw [hg] at hg'; cases hg'
    | some g => rw [hg] at hg'; exact (okR.gone g hg i hg').1 hs
  have hpsub : ∀ j ∈ page, j ∈ r.ids := fun j hj => by rw [← hpage] at hj; exact (List.mem_filter.mp hj).1
  have hXs : ∀ j, j ∈ ((w.fillToTop r page X4).raised).stored ↔
      (j ∈ (w.store r.entry.key.peer).stored ∨ j ∈ page) ∧ j ∉ r.gone.getD [] := by
    by_cases hspm : r.entry.sp = Space.main
    · have hsh := commitMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hspm] at hX4
      rw [hX4] at hsh
      exact (commitMain_post hsh (fillToTop_cases w r page X4)).1
    · have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hX4] at hsh
      rw [fillToTop_other w hspm]
      exact (commitOther_post hsh).1
  have hkeep : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → ∀ i ∈ c.server,
      i ∈ (w.store r.entry.key.peer).stored → i ∈ ((w.fillToTop r page X4).raised).stored := fun c hcm hcp i hi' hsi =>
    (hXs i).mpr ⟨Or.inl hsi, hgone i (by rw [← hcp, serverIds_of_mem hi.nodup hcm]; exact hi')⟩
  have hbeh : ((w.fillToTop r page X4).raised).behind = (w.store r.entry.key.peer).behind := by
    rw [raised_behind]
    rcases fillToTop_cases w r page X4 with he | ⟨n, _, he⟩
    · rw [he, ← hX4, commitStoreIn_behind]
    · rw [he]
      obtain ⟨a, ha⟩ := raiseTo_eq (X4.copyMainHoles (X4.anchor + 1) n) page
      rw [ha]; show (X4.copyMainHoles _ _).behind = _
      rw [(copyMainHoles_mainEq _ _ _).behind, ← hX4, commitStoreIn_behind]
  have h4 : (w.store r.entry.key.peer).anchor ≤ X4.anchor := by
    rw [← hX4]; exact commitStoreIn_anchor_ge _ _ _ _ _ _ _ _ _
  have hX4a : X4.anchor ≤ ((w.fillToTop r page X4).raised).anchor :=
    Nat.le_trans (fillToTop_anchor_ge _ _ _ _) (anchor_le_raised _)
  have hans' : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered := by
    rw [hans]; exact staleRecN_filter_le _ _ _
  have hghostY : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → ∀ i, i ∈ ((w.fillToTop r page X4).raised).stored →
      i ∉ c.server → i ∈ (w.store r.entry.key.peer).stored := fun c hcm hcp i hi' hns => by
    rcases ((hXs i).mp hi').1 with h' | h'
    · exact h'
    · exact absurd (by have := hpageS i h'; rw [← hcp, serverIds_of_mem hi.nodup hcm] at this; exact this) hns
  refine commit_write_lt hst hchats hv hreq hgaps hnx hans' hbeh hkeep (by omega) hghostY ?_
  by_cases hnew : ∃ j ∈ page, j ∉ (w.store r.entry.key.peer).stored
  · obtain ⟨j, hj, hjn⟩ := hnew
    obtain ⟨c, hcm, hcp, hjc⟩ := chat_of_serverIds (hpageS j hj)
    exact Or.inl ⟨c, hcm, hcp, j, hjc, hjn, (hXs j).mpr ⟨Or.inr hj, hgone j (hpageS j hj)⟩⟩
  have hfresh : ∀ j ∈ page, j ∈ (w.store r.entry.key.peer).stored := fun j hj =>
    Classical.byContradiction fun hn => hnew ⟨j, hj, hn⟩
  by_cases hA : (w.store r.entry.key.peer).anchor < ((w.fillToTop r page X4).raised).anchor
  · exact Or.inr (Or.inl ⟨hA, hao.synced _, sp, (mem_validatedViewsK.mp hspv).1⟩)
  have hAe : ((w.fillToTop r page X4).raised).anchor ≤ (w.store r.entry.key.peer).anchor := Nat.le_of_not_lt hA
  have hcov : ∀ sp j, j ≤ topId → ((w.fillToTop r page X4).raised).holeIn sp j →
      (w.store r.entry.key.peer).holeIn sp j := by
    by_cases hspm : r.entry.sp = Space.main
    · have hsh := commitMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hspm] at hX4
      rw [hX4] at hsh
      have hc := commitMain_cover hsh hfresh
      intro sp' j _ h'
      rw [holeIn_raised] at h'
      rcases fillToTop_cases w r page X4 with he | ⟨n, hn, he⟩
      · rw [he] at h'; exact hc sp' j h'
      · have h5 : n ≤ ((w.fillToTop r page X4).raised).anchor := by
          refine Nat.le_trans ?_ (anchor_le_raised _)
          rw [he, raiseTo_anchor _ hn]; omega
        rw [he, holeIn_raiseTo, copyMainHoles_empty _ (by omega)] at h'
        exact hc sp' j h'
    · have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hX4] at hsh
      have hc := commitOther_cover hspm hX4.symm hsh hfresh (fun j hj => h.recSpaces r hrm j (hpsub j hj))
      intro sp' j _ h'
      rw [holeIn_raised, fillToTop_other w hspm] at h'
      exact hc sp' j h'
  exact Or.inr (Or.inr (Or.inl ⟨hcov, sp, (mem_validatedViewsK.mp hspv).1, i, hiT, hsi, hxi⟩))

/-- A commit lowers the measure, or leaves no more to validate. -/
theorem vV_commit {w : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (hu : UnvOk w)
    (t : Token)
    (plan : Plan Token) (hpay : CommitPays w plan) (hnd : ∀ q, ((w.commit t plan).store q).stored.Nodup) :
    MLt (mu (w.commit t plan)) (mu w) ∨ vV (w.commit t plan) ≤ vV w := by
  revert hnd
  unfold HistoryWorld.commit
  rcases hr : plan.content.bind w.record? with _ | r
  · intro _; exact Or.inr (vV_congr rfl rfl rfl rfl)
  · obtain ⟨c, _, hrec⟩ := Option.bind_eq_some_iff.mp hr
    obtain ⟨hrm, hrt⟩ := record?_mem hrec
    have hf := firstRec_of_record? hrec
    simp only []
    cases hval : r.entry.shape.validates
    · simp only [Bool.false_eq_true, ↓reduceIte]
      cases hg : (r.gaps != w.gaps)
      · simp only [Bool.false_eq_true, ↓reduceIte]
        have hg' : r.gaps = w.gaps := by simpa using hg
        cases hok : w.closeOk r plan.closed
        · simp only [Bool.false_eq_true, ↓reduceIte]; intro _; exact Or.inr (vV_congr rfl rfl rfl rfl)
        · simp only [↓reduceIte]; intro hnd
          exact fresh_vV (W := _) h hi hao hu hrm hg' rfl rfl rfl rfl rfl rfl rfl rfl
            (fun hrc hpart => hpay r hr hg' hval hok hrc hpart) (hnd r.entry.key.peer)
      · simp only [↓reduceIte]
        have hg' : r.gaps ≠ w.gaps := by simpa using hg
        cases hok : w.staleCloseOk r plan.closed
        · simp only [Bool.false_eq_true, ↓reduceIte]; intro _; exact Or.inr (vV_congr rfl rfl rfl rfl)
        · simp only [↓reduceIte]; intro _
          refine Or.inl (mlt_mk1 ?_)
          show staleReqN _ + staleRecN _ _ < staleReqN w + staleRecN w.gaps w.answered
          simp only [staleReqN]
          have := staleRecN_filter_lt (g := w.gaps) hf hg'
          simp only [HistoryWorld.writeStore, HistoryWorld.setStore] at this ⊢
          omega
    · simp only [↓reduceIte]
      cases hg : (r.gaps != w.gaps)
      · simp only [Bool.false_eq_true, ↓reduceIte]; intro _
        right
        refine vV_step (p := r.entry.key.peer) rfl rfl rfl (fun q hq => ?_) (fun sp _ => ?_)
        · show (w.setStore _ _).store q = _
          rw [store_setStore]; simp [hq]
        · show uCountIn _ ((w.setStore _ _).store _) _ ≤ _
          rw [store_setStore_same, uCountIn_raised]
          exact (toValidateIn_validateAll_sublist _ sp (hu _) _ _ _).length_le
      · simp only [↓reduceIte]; intro _; exact Or.inr (vV_congr rfl rfl rfl rfl)

theorem vV_perform {w : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (hu : UnvOk w)
    (e : History.Effect Token) (hpay : ∀ t plan, e = .commit t plan → CommitPays w plan)
    (hnd : ∀ q, ((w.performEffect e).store q).stored.Nodup) :
    MLt (mu (w.performEffect e)) (mu w) ∨ vV (w.performEffect e) ≤ vV w := by
  cases e with
  | commit t plan => exact vV_commit h hi hao hu t plan (hpay t plan rfl) hnd
  | send => exact Or.inr (vV_congr rfl rfl rfl rfl)
  | startTimer => exact Or.inr (vV_congr rfl rfl rfl rfl)
  | cancel => exact Or.inr (vV_congr rfl rfl rfl rfl)
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, _, heq⟩ := readCandidates_shape w t entry closed ids content
    rw [heq]; exact Or.inr (vV_congr rfl rfl rfl rfl)
  | confirm t entry batch content =>
    obtain ⟨an, _, heq⟩ := confirm_shape w t entry batch content
    rw [heq]; exact Or.inr (vV_congr rfl rfl rfl rfl)

theorem vV_feed (w : HistoryWorld) (x : History.Input Token) : vV (w.feed x) ≤ vV w :=
  vV_congr (feed_stores w x).1 (feed_stores w x).2 (feed_spaces w x) (by cases hc : w.core <;> simp [HistoryWorld.feed, hc])

/-- No quiescent step raises the pair (`mu`, `vV`): it lowers `mu`, or leaves no more to validate. -/
theorem vStep {w w' : HistoryWorld} (hr : HGood w) {c : HChoice} (hq : c.quiescent = true)
    (hn : w.next c = some w') (hpay : StepPays w c) : MLt (mu w') (mu w) ∨ vV w' ≤ vV w := by
  have hh := HGood.holes hr
  have hinv := HGood.all hr
  have hu := unvOk_good hr
  have hnd' := (HGood.holes (HGood.step hr hn)).stored
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, he, rfl⟩ := hn
    exact vV_perform (w := { w with effects := w.effects.eraseIdx i })
      ⟨hh.holes, hh.stored, hh.ids, hh.idsTop, hh.spaces, hh.recSpaces⟩ (hinv.1.congr rfl rfl rfl rfl rfl rfl)
      (hinv.2.2.keep rfl rfl rfl hinv.2.2.sent (fun r hr => ⟨r, hr, rfl, rfl, rfl, rfl⟩) rfl) (hu.congr rfl) e
      (fun t plan hep => hpay i t plan rfl (by rw [he, hep])) hnd'
  | answer i | refuse i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact Or.inr (vV_congr rfl rfl rfl rfl)
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases hrr : content.bind w.record? with
    | none => simp only [hrr]; exact Or.inr (vV_congr rfl rfl rfl rfl)
    | some r => simp only [hrr]; exact Or.inr (vV_congr rfl rfl rfl rfl)
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact Or.inr (vV_feed { w with inbox := w.inbox.eraseIdx i } x)
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact Or.inr (vV_congr rfl rfl rfl rfl)
  | want peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact Or.inr (vV_feed w _)
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | validate peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact Or.inr (vV_feed w _)
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | deliverOwed peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
    · rename_i b rest hbr
      cases hn
      obtain ⟨hcm, hcp⟩ := chat?_mem hc
      have hst : ∀ q, (w.writeStore peer (({ w.store peer with behind := (b :: rest).drop (more + 1) } : HStore).deliverAll
          w.spacesOf (((b :: rest).take (more + 1)).filter c.server.contains))).store q =
          if q = peer then (({ w.store peer with behind := (b :: rest).drop (more + 1) } : HStore).deliverAll w.spacesOf
            (((b :: rest).take (more + 1)).filter c.server.contains)).raised else w.store q :=
        fun q => store_setStore _ _ _ _
      have hb : ∀ (t : HStore) (xs : List Nat), (t.deliverAll w.spacesOf xs).behind = t.behind := fun t xs => by
        rw [(deliverAll_mainEq t w.spacesOf xs).behind, deliverInOrder_behind]
      refine Or.inl (mlt_mk2 (Nat.le_refl _) ?_)
      refine owingN_lt rfl (fun d _ => ?_) hcm ?_
      · show (HistoryWorld.store _ d.peer).behind.length ≤ (w.store d.peer).behind.length
        rw [hst]; split
        · rename_i hdp
          rw [raised_behind, hb, hdp, hbr]; simp only [List.length_drop, List.length_cons]; omega
        · exact Nat.le_refl _
      · show (HistoryWorld.store _ c.peer).behind.length < (w.store c.peer).behind.length
        rw [hst, hcp]; simp only [ite_true]; rw [raised_behind, hb, hbr]
        simp only [List.length_drop, List.length_cons]; omega
  | fail => simp [HChoice.quiescent] at hq
  | confirmFail => simp [HChoice.quiescent] at hq
  | viewOn => simp [HChoice.quiescent] at hq
  | viewOff => simp [HChoice.quiescent] at hq
  | newMessage => simp [HChoice.quiescent] at hq
  | newMessages => simp [HChoice.quiescent] at hq
  | delete => simp [HChoice.quiescent] at hq
  | gap => simp [HChoice.quiescent] at hq
  | missed => simp [HChoice.quiescent] at hq
  | foreignWrite => simp [HChoice.quiescent] at hq
  | tooLong => simp [HChoice.quiescent] at hq
  | resetPastNoTop => simp [HChoice.quiescent] at hq
  | resetPast => simp [HChoice.quiescent] at hq
  | channelReset => simp [HChoice.quiescent] at hq
  | dialogTop => simp [HChoice.quiescent] at hq
  | seed => simp [HChoice.quiescent] at hq
  | retag => simp [HChoice.quiescent] at hq
  | clearedTo => simp [HChoice.quiescent] at hq
  | clear => simp [HChoice.quiescent] at hq
  | historyStart => simp [HChoice.quiescent] at hq
  | sentInPlace => simp [HChoice.quiescent] at hq
  | link => simp [HChoice.quiescent] at hq

/-- Along a quiescent run the pair (`mu`, `vV`) never rises. -/
theorem HPRun.lex {w w' : HistoryWorld} (r : HPRun w w') (h : HGood w) :
    MLt (mu w') (mu w) ∨ (mu w' = mu w ∧ vV w' ≤ vV w) := by
  induction r with
  | refl => exact Or.inr ⟨rfl, Nat.le_refl _⟩
  | step hq hn hp rest ih =>
    have h1 := vStep h hq hn hp
    have hm := ((HPRun.single hq hn hp).measure h).1
    rcases ih (.step h hn) with h2 | ⟨h2, h3⟩
    · exact Or.inl (h2.trans_le hm)
    · rw [h2]
      rcases h1 with h1 | h1
      · exact Or.inl h1
      · rcases hm with hm | hm
        · exact Or.inl hm
        · exact Or.inr ⟨hm, by omega⟩

theorem lex_step {A B C : M6} {a b c : Nat} (h1 : MLe A B) (h2 : MLt B C ∨ (B = C ∧ b ≤ c))
    (h3 : a < b) : MLt A C ∨ (A = C ∧ a < c) := by
  rcases h2 with h2 | ⟨h2, h4⟩
  · exact Or.inl (h1.trans_lt h2)
  · subst h2
    rcases h1 with h1 | h1
    · exact Or.inl h1
    · exact Or.inr ⟨h1, by omega⟩

theorem lex_comb {A B C : M6} {a b c : Nat} (h1 : MLt B C ∨ (B = C ∧ b ≤ c))
    (h2 : MLt A B ∨ (A = B ∧ a < b)) : MLt A C ∨ (A = C ∧ a < c) := by
  rcases h2 with h2 | ⟨h2, h3⟩
  · rcases h1 with h1 | ⟨h1, _⟩
    · exact Or.inl (h2.trans_le (Or.inl h1))
    · subst h1; exact Or.inl h2
  · subst h2
    rcases h1 with h1 | ⟨h1, h4⟩
    · exact Or.inl h1
    · exact Or.inr ⟨h1, by omega⟩

/-! ### From a settled world: a revalidation fill starts alone -/

theorem validations_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry} (he : e ∈ w.validations) :
    (Source.validation, e) ∈ s.wanted := by
  simp only [HistoryWorld.validations, hc, Option.map_some, Option.getD_some, List.mem_filterMap] at he
  obtain ⟨⟨src, e'⟩, hm, hx⟩ := he
  split at hx
  · rename_i hs; simp at hs hx; subst hs; subst hx; exact hm
  · cases hx

theorem validations_of_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry}
    (he : (Source.validation, e) ∈ s.wanted) : e ∈ w.validations := by
  simp only [HistoryWorld.validations, hc, Option.map_some, Option.getD_some, List.mem_filterMap]
  exact ⟨(.validation, e), he, by simp⟩

theorem phase_validate {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} {sp : Space} (P : Pre w0 w s)
    (hp : (p, sp) ∈ validatedViewsK w) (hve : w.validationEntryIn p sp = some e) (hnw : e ∉ w.validations) :
    ∃ w', HPRun w w' ∧ Started w0 w' e := by
  have m := (HGood.hm P.reach).on s P.core
  have hn : w.next (.validate p sp) = some (w.feed (.wanted .validation e)) := by
    simp [HistoryWorld.next, P.core, (mem_validatedViewsK.mp hp).1, (mem_validatedViewsK.mp hp).2, hve, hnw]
  have run := HPRun.single' rfl hn (fun _ h => by cases h)
  rw [feed_some _ _ P.core] at run
  have hns : (Source.validation, e) ∉ s.wanted := fun h => hnw (validations_of_mem P.core h)
  let S1 : HState := { s with wanted := (.validation, e) :: s.wanted }
  have hstep : s.step (.wanted .validation e) = S1.start := by
    simp only [State.step, State.onWanted]
    rw [if_neg (by simpa using hns), if_neg (by decide)]
    -- Nothing runs, so nothing gives way to the want.
    have hpre : S1.preempt .validation e = Stepped.none S1 := by
      simp [State.preempt, S1, P.running]
    rw [hpre, hStart_andThen]
    rfl
  have hready : ∀ x ∈ S1.wanted, S1.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    rcases List.mem_cons.mp hx with rfl | hx
    · rfl
    · have : S1.ready x.1 x.2 = s.ready x.1 x.2 := rfl
      rw [this, not_ready_of_idle m.facts.idle hx] at hrx; cases hrx
  rw [hstep] at run
  rcases start_only hready with ⟨src', hst⟩ | hst
  · rw [hst] at run
    exact ⟨_, run, started_mk P.running (run.good P.reach) (P.same.trans ⟨rfl, rfl, rfl, rfl⟩) P.effects P.requests
      P.confirms P.inbox (fun r hr => m.fresh_a r hr)⟩
  · rw [hst] at run
    have P' : Pre w0 { w with core := some S1, effects := w.effects ++ [] } S1 :=
      { reach := by simpa [Stepped.none] using run.good P.reach
        core := rfl
        effects := by simp [P.effects]
        requests := P.requests
        confirms := P.confirms
        inbox := P.inbox
        running := P.running
        same := P.same.trans ⟨rfl, rfl, rfl, rfl⟩ }
    have run' : HPRun w { w with core := some S1, effects := w.effects ++ [] } := by simpa [Stepped.none] using run
    have hew : (Source.validation, e) ∈ S1.wanted := List.mem_cons_self
    cases hpe : S1.isPaused e
    · obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩
    · obtain ⟨w', r', hst'⟩ := phase_pause P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩

/-- From nothing in flight and nothing running, a viewed chat's revalidation fill starts alone. -/
theorem phaseV1 {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} {sp : Space} (P : Pre w0 w s)
    (hp : (p, sp) ∈ validatedViewsK w) (hve : w.validationEntryIn p sp = some e) : ∃ w', HPRun w w' ∧ Started w0 w' e := by
  by_cases hw : e ∈ w.validations
  · have hew := validations_mem P.core hw
    cases hpe : s.isPaused e
    · exact phase_backoff P hew hpe
    · exact phase_pause P hew hpe
  · exact phase_validate P hp hve hw

/-! ### The revalidation fill's commit takes its highest id out -/

def vEntry (p : Nat) (sp : Space) (hi f : Nat) : Entry :=
  { key := { peer := p, thread := sp.1, space := sp.2 }, direction := .range hi f, count := hCount,
    shape := { implicit := true, reconciles := true, validates := true } }

theorem validationEntryIn_spec {w : HistoryWorld} {p : Nat} {sp : Space} {e : Entry}
    (h : w.validationEntryIn p sp = some e) :
    ∃ hi lo, e = vEntry p sp hi (lo - 1) ∧ hi ∈ (w.store p).toValidateIn w.spacesOf sp ∧ lo ≤ hi ∧ 0 < lo ∧
      hi ≤ topId := by
  unfold HistoryWorld.validationEntryIn at h
  dsimp only at h
  cases hmx : listMax ((w.store p).toValidateIn w.spacesOf sp) with
  | none => simp [hmx] at h
  | some hi =>
    cases hmn : listMin ((w.store p).toValidateIn w.spacesOf sp) with
    | none => simp [hmx, hmn] at h
    | some lo =>
      simp only [hmx, hmn, Option.some.injEq] at h
      have hhi := listMax_mem hmx
      have hlo := listMin_mem hmn
      have hle := listMin_le hmn hi hhi
      have hlo' := (List.mem_filter.mp hlo).2
      have hhi' := (List.mem_filter.mp hhi).2
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hlo' hhi'
      exact ⟨hi, lo, h.symm, hhi, hle, hlo'.1.2, hhi'.2⟩

/-- A revalidation page justifies its whole run, from just below the batch's lowest id up to its highest (`implicit`). -/
theorem justified_v {S : List Nat} {p : Nat} {sp : Space} {hi f : Nat} (htop : hi ≤ topId) (hf : f < hi) :
    ∃ x, closedBy (vEntry p sp hi f) (bounds (.range hi f) hCount)
        (pageOf S (.range hi f) (bounds (.range hi f) hCount)) none none false = (x, hi) ∧ x ≤ hi := by
  have hmin : min hi topId = hi := Nat.min_eq_left htop
  refine ⟨f, ?_, by omega⟩
  unfold closedBy
  split <;> simp [vEntry, bounds, show ¬ hi ≤ f by omega, hmin, show f ≤ hi by omega]

theorem edge_v {x hi f : Nat} (hf : f < hi) : edge (.range hi f) (x, hi) = hi := by
  simp only [edge]; split <;> omega

/-- The revalidation's commit: it settles an id to validate that its page holds, its confirmation found gone, or its
confirmation found still there, and it touches no hole: `hV` stays, `vV` drops. -/
theorem vV_validate_lt {W : HistoryWorld} (hu : UnvOk W) {t : Token} {plan : Plan Token}
    {r : PageRec} (hrec : plan.content.bind W.record? = some r) (hval : r.entry.shape.validates = true)
    (hgap : r.gaps = W.gaps) {p : Nat} (hpeer : r.entry.key.peer = p) {sp : Space} (hp : (p, sp) ∈ validatedViewsK W)
    {x : Nat} (hx : x ∈ (W.store p).toValidateIn W.spacesOf sp)
    (hset : (x ∈ r.ids ∧ (p, x) ∉ W.deleted) ∨ x ∈ r.gone.getD [] ∨
      (x ∈ r.found.getD [] ∧ (p, x) ∉ W.deleted ∧ x ∈ (W.store p).stored ∧ x ∉ r.gone.getD [])) :
    vV (W.commit t plan) < vV W := by
  have hc : W.commit t plan = { W.writeStore p (validateStoreAll W.spacesOf (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)) with
      answered := W.answered.filter (·.token != r.token),
      inbox := W.inbox ++ [History.Input.committed t .applied] } := by
    unfold HistoryWorld.commit
    simp only [hrec, hval, ite_true, hgap, bne_self_eq_false, Bool.false_eq_true, ite_false, hpeer]
  rw [hc]
  have hsub := fun sp' => toValidateIn_validateAll_sublist W.spacesOf sp' (hu p)
    (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
    ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
      !(r.gone.getD []).contains i)
  have hnot : x ∉ (validateStoreAll W.spacesOf (W.store p) (r.ids.filter fun i => !W.deleted.contains (p, i))
      (r.gone.getD []) ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) &&
        (W.store p).stored.contains i && !(r.gone.getD []).contains i)).toValidateIn W.spacesOf sp := by
    intro hm
    have hu' := toValidateIn_unverified hm
    rw [(validateStoreAll_mainEq _ _ _ _ _).unverified] at hu'
    have h3 := (List.mem_filter.mp hu').2
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at h3
    obtain ⟨⟨h3a, h3b⟩, h3c⟩ := h3
    rcases hset with ⟨h1, h2⟩ | h1 | ⟨h1, h2, h4, h5⟩
    · have : x ∈ r.ids.filter fun i => !W.deleted.contains (p, i) := List.mem_filter.mpr ⟨h1, by simpa using h2⟩
      simp [List.contains_iff_mem.mpr this] at h3a
      exact h2 (h3a h1)
    · simp [h1] at h3c
    · have : x ∈ (r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
          !(r.gone.getD []).contains i := List.mem_filter.mpr ⟨h1, by simp [h2, h4, h5]⟩
      simp [List.contains_iff_mem.mpr this] at h3b
      exact h5 (h3b h1 h2 h4)
  generalize validateStoreAll W.spacesOf (W.store p) (r.ids.filter fun i => !W.deleted.contains (p, i))
    (r.gone.getD []) ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
      !(r.gone.getD []).contains i) = V at hsub hnot ⊢
  have hst : ∀ q, q ≠ p → (W.setStore p V.raised).store q = W.store q := fun q hq => by
    rw [store_setStore]; simp [hq]
  show ((validatedViewsK W).map fun v => uCountIn W.spacesOf ((W.setStore p V.raised).store v.1) v.2).sum < _
  unfold vV uV
  refine sum_map_lt_of _ (fun v _ => ?_) (p, sp) hp ?_
  · by_cases hvp : v.1 = p
    · obtain ⟨q, sp'⟩ := v; simp only at hvp; subst hvp
      show uCountIn _ ((W.setStore q V.raised).store q) sp' ≤ _
      rw [store_setStore_same, uCountIn_raised]; exact (hsub sp').length_le
    · show uCountIn _ ((W.setStore p V.raised).store v.1) v.2 ≤ _
      rw [hst _ hvp]; exact Nat.le_refl _
  · show uCountIn _ ((W.setStore p V.raised).store p) sp < _
    rw [store_setStore_same, uCountIn_raised]
    exact sublist_length_lt (hsub sp) hx hnot

/-- The last step of the revalidation fill: its commit performed. -/
theorem finish_validate {w W : HistoryWorld} (run : HPRun w W) (hreach : HGood w) {t : Token}
    {plan : Plan Token} (heff : W.effects = [.commit t plan]) {r : PageRec} (hcont : plan.content = some r.token)
    (hrec : W.record? r.token = some r) (hval : r.entry.shape.validates = true) (hgap : r.gaps = W.gaps) {p : Nat}
    (hpeer : r.entry.key.peer = p) {sp : Space} (hp : (p, sp) ∈ validatedViewsK W) {x : Nat}
    (hx : x ∈ (W.store p).toValidateIn W.spacesOf sp)
    (hset : (x ∈ r.ids ∧ (p, x) ∉ W.deleted) ∨ x ∈ r.gone.getD [] ∨
      (x ∈ r.found.getD [] ∧ (p, x) ∉ W.deleted ∧ x ∈ (W.store p).stored ∧ x ∉ r.gone.getD []))
    (hcf : W.confirms = []) (hinb : W.inbox = []) (hnr : ∀ s, W.core = some s → ∀ g ∈ s.running, ∀ k, g.stage ≠ .request k) :
    ∃ w', HPRun w w' ∧ (MLt (mu w') (mu w) ∨ (mu w' = mu w ∧ vV w' < vV w)) ∧ DrainOk w' := by
  have hreachW := run.good hreach
  have hn := perform_single heff
  have hpay : CommitPays W plan := fun r' hr' _ hval' => by
    simp only [hcont, Option.bind_some] at hr'; rw [hrec] at hr'; cases hr'; rw [hval] at hval'; cases hval'
  have hstp : StepPays W (.perform 0) := StepPays.commit (by rw [heff]; rfl) hpay
  have hlex := run.lex hreach
  have hlt := vV_validate_lt (W := { W with effects := [] }) ((unvOk_good hreachW).congr rfl)
    (t := t) (plan := plan) (r := r) (by simp only [hcont, Option.bind_some]; exact hrec) hval hgap hpeer hp hx hset
  have hm := ((HPRun.single rfl hn hstp).measure hreachW).1
  refine ⟨_, run.trans (.single rfl hn hstp), ?_, drainOk_commit hcf hinb (fun s hs => agree_of_noreq (hnr s hs))⟩
  have h2 : vV ({ W with effects := [] } : HistoryWorld) = vV W := rfl
  rw [h2] at hlt
  exact lex_step hm hlex hlt

/-- The revalidation fill, started alone: its commit takes the batch's highest id out of what there is to validate. -/
theorem phaseV2 {w0 w : HistoryWorld} {p : Nat} {sp : Space} {hi f : Nat} (St : Started w0 w (vEntry p sp hi f))
   
    (hp : (p, sp) ∈ validatedViewsK w) (hhi : hi ∈ (w.store p).toValidateIn w.spacesOf sp) (hf : f < hi) (htop : hi ≤ topId) :
    ∃ w', HPRun w w' ∧ (MLt (mu w') (mu w) ∨ (mu w' = mu w ∧ vV w' < vV w)) ∧ DrainOk w' := by
  have hh := HGood.holes St.reach
  have hinv := (HGood.invGaps St.reach).1
  have hhs : hi ∈ (w.store p).stored := (List.mem_filter.mp hhi).1
  have hnd : (p, hi) ∉ w.deleted := fun hd => (hinv.deletedOff p hi hd).2.1 hhs
  obtain ⟨s, f', k, hrun, hfe, hk, hnt, hans, hcf0, run⟩ := phase2_prefix St ((mem_validatedViewsK.mp hp).2.2)
  obtain ⟨x, hJ, hxh⟩ := justified_v (S := w.serverIn p sp) (p := p) (sp := sp) htop hf
  have hstep : s.step (p2Answer w f'.token (vEntry p sp hi f)) = s.afterPage f' (some f'.token)
      (x, hi) (p2Ids w (vEntry p sp hi f)) k := by
    have := step_answered hrun hk f'.token (p2Ids w (vEntry p sp hi f))
      (serverTotal (w.serverIn (vEntry p sp hi f).key.peer (vEntry p sp hi f).sp))
      (serverOffset (w.serverIn (vEntry p sp hi f).key.peer (vEntry p sp hi f).sp) (vEntry p sp hi f).direction)
    rw [hfe, closedBy_range_counts (vEntry p sp hi f) _ _ _ _ none none rfl] at this
    rw [← hJ]
    exact this
  have hJr : (p2Rec w f'.token (vEntry p sp hi f)).justified = (x, hi) := by
    unfold PageRec.justified
    rw [closedBy_range_counts (p2Rec w f'.token (vEntry p sp hi f)).entry _ _ _ _ none none rfl]
    exact hJ
  have hrec : (p2World3 w s f'.token (vEntry p sp hi f)).record? f'.token = some (p2Rec w f'.token (vEntry p sp hi f)) :=
    record_app (w := p2World3 w s f'.token (vEntry p sp hi f)) (r := p2Rec w f'.token (vEntry p sp hi f))
      (A := w.answered) rfl hans
  have hsame3 : Same w (p2World3 w s f'.token (vEntry p sp hi f)) := ⟨rfl, rfl, rfl, rfl⟩
  have hreach3 := run.good St.reach
  have hW3core : (p2World3 w s f'.token (vEntry p sp hi f)).core =
      some (s.replace f' (.reading (some f'.token) (x, hi) k)) := by
    simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [vEntry]
  have hW3eff : (p2World3 w s f'.token (vEntry p sp hi f)).effects =
      [.readCandidates s.token (vEntry p sp hi f) (x, hi) (p2Ids w (vEntry p sp hi f)) (some f'.token)] := by
    simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [vEntry]
  have hrecV3 : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).record? f'.token =
      some (p2Rec w f'.token (vEntry p sp hi f)) := hrec
  have h4 := readCandidates_found hrecV3 s.token (vEntry p sp hi f) (x, hi) (p2Ids w (vEntry p sp hi f))
  have hn4 : (p2World3 w s f'.token (vEntry p sp hi f)).next (.perform 0) = some
      (({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).performEffect
        (.readCandidates s.token (vEntry p sp hi f) (x, hi) (p2Ids w (vEntry p sp hi f)) (some f'.token))) := by
    simp [HistoryWorld.next, hW3eff]
  rw [h4] at hn4
  have hV3same : Same w ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld) :=
    hsame3.trans ⟨rfl, rfl, rfl, rfl⟩
  have hV3ans : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).answered =
      w.answered ++ [p2Rec w f'.token (vEntry p sp hi f)] := rfl
  have hV3core : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).core =
      some (s.replace f' (.reading (some f'.token) (x, hi) k)) := hW3core
  have hV3gaps : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).gaps = w.gaps := rfl
  have hV3del : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).deleted = w.deleted := rfl
  have hV3inbox : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).inbox = [] := rfl
  have hV3conf : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).confirms = [] := hcf0
  have hV3eff : ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld).effects = [] := rfl
  have run4 := run.trans (.single rfl hn4 (StepPays.ofEffect (by rw [hW3eff]; rfl) (fun _ _ h => by cases h)))
  generalize ({ p2World3 w s f'.token (vEntry p sp hi f) with effects := [] } : HistoryWorld) = V3
    at hn4 hV3same hV3ans hV3core hV3gaps hV3del hrecV3 hV3inbox hV3conf hV3eff run4
  generalize hR0 : p2Rec w f'.token (vEntry p sp hi f) = R0 at hn4 hV3ans hrecV3 hJr run4
  have hR0tok : R0.token = f'.token := by rw [← hR0]; rfl
  have hR0gaps : R0.gaps = w.gaps := by rw [← hR0]; rfl
  have hR0peer : R0.entry.key.peer = p := by rw [← hR0]; rfl
  have hR0val : R0.entry.shape.validates = true := by rw [← hR0]; rfl
  have hR0ids : R0.ids = p2Ids w (vEntry p sp hi f) := by rw [← hR0]; rfl
  have hR0entry : R0.entry = vEntry p sp hi f := by rw [← hR0]; rfl
  have hans0 : ∀ q ∈ w.answered, q.token ≠ R0.token := fun q hq => by rw [hR0tok]; exact hans q hq
  have hstV3 : (V3.store p).stored.Nodup := by rw [hV3same.store]; exact hh.stored p
  generalize hC : candsOf V3 R0 = C at hn4 run4
  have hCin : ∀ c ∈ C, x ≤ c ∧ c ≤ hi := by
    intro c hc
    rw [← hC] at hc
    simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq] at hc
    exact hc.2.1.2
  have hCnd : C.Nodup := by
    rw [← hC]; unfold candsOf; rw [hR0peer]; exact hstV3.sublist List.filter_sublist
  have hC' : C.filter (inRange (x, hi)) = C :=
    List.filter_eq_self.mpr (fun c hc => by have := hCin c hc; simp [inRange]; omega)
  rw [hC'] at hn4 run4
  -- the batch's highest id: in the page, or a candidate
  have hhiC : hi ∉ R0.ids → hi ∈ C := by
    intro hni
    rw [← hC]
    simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq, hR0peer,
      Bool.not_eq_true']
    rw [hV3same.store]
    refine ⟨hhs, ⟨?_, hxh, Nat.le_refl _⟩, by simpa using hni⟩
    rw [hR0entry]
    show (V3.spacesOf hi).contains sp = true
    rw [spacesOf_congr hV3same.spaces]
    have := (List.mem_filter.mp hhi).2
    simp only [Bool.and_eq_true] at this
    exact this.1.1.1.2
  have hs1 := replace_single hrun (.reading (some f'.token) (x, hi) k)
  have hW4core : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).core = some (s.replace f' (.reading (some f'.token) (x, hi) k)) := hV3core
  have hW4inbox : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).inbox = [.candidates s.token C] := by simp [hV3inbox]
  have hW4ans : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).answered = w.answered ++ [{ R0 with cands := some C }] := setRecord_app hV3ans hans0 rfl
  have hW4same : Same w ({ V3.setRecord { R0 with cands := some C } with
      inbox := V3.inbox ++ [.candidates s.token C] } : HistoryWorld) := hV3same.trans ⟨rfl, rfl, rfl, rfl⟩
  have hW4eff : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).effects = [] := hV3eff
  have hW4conf : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).confirms = [] := hV3conf
  have hW4gaps : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).gaps = w.gaps := hV3gaps
  have hW4del : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).deleted = w.deleted := hV3del
  generalize ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld) = W4 at hn4 hW4core hW4inbox hW4ans hW4same hW4eff hW4conf hW4gaps hW4del run4
  have hn5 := deliver_single hW4core hW4inbox
  have hstep5 := step_candidates hs1.1 (rfl : ({ f' with token := s.token, stage := .reading (some f'.token) (x, hi) k } :
    Fill Token).stage = _) C
  have run5 := run4.trans (.single' rfl hn5 (fun _ h => by cases h))
  have hsame5 : Same w (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)) :=
    hW4same.trans ⟨rfl, rfl, rfl, rfl⟩
  have hdel5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).deleted =
      w.deleted := hW4del
  have hgaps5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).gaps =
      w.gaps := hW4gaps
  cases hCe : C with
  | nil =>
    have hhiR : hi ∈ R0.ids := Classical.byContradiction fun h => by have := hhiC h; rw [hCe] at this; simp at this
    have heff5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token [])).effects =
        [.commit (s.replace f' (.reading (some f'.token) (x, hi) k)).token
          { entry := vEntry p sp hi f, content := some f'.token, closed := (x, hi), gone := [] }] := by
      simp only [fedWorld]; rw [hCe] at hstep5; rw [hstep5]; simp [State.onCandidates, hW4eff, hfe]
    have hrec5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token [])).record?
        ({ R0 with cands := some [] } : PageRec).token = some { R0 with cands := some [] } := by
      rw [hCe] at hW4ans; exact record_app hW4ans hans0
    have hst5 : ((s.replace f' (.reading (some f'.token) (x, hi) k)).step (.candidates s.token [])).state =
        (s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k } .committing := by
      rw [hCe] at hstep5; rw [hstep5]; simp [State.onCandidates]
    rw [hCe] at run5 hsame5 hdel5 hgaps5
    exact finish_validate run5 St.reach heff5 (by simp [hR0tok]) hrec5 hR0val (by rw [hgaps5]; exact hR0gaps)
      hR0peer (by rw [validatedViewsK_congr hsame5.viewing hsame5.chats]; exact hp)
      (by rw [hsame5.store, funext (spacesOf_congr hsame5.spaces)]; exact hhi)
      (Or.inl ⟨hhiR, by rw [hdel5]; exact hnd⟩) hW4conf rfl (fun s' hs' => by
        simp only [fedWorld, Option.some.injEq] at hs'
        subst hs'; rw [hst5]; exact noreq_replace_single hs1.1 (fun _ h => by cases h))
  | cons c0 rest =>
    have hCne : C.isEmpty = false := by rw [hCe]; rfl
    generalize hP : confirmPlan (.range hi f) (x, hi) C confirmationLimit = P
    obtain ⟨batch, cut⟩ := P
    have hbatch : batch = (orderByDistance hi C).take (max 1 confirmationLimit) := by
      have := congrArg Prod.fst hP
      simp only [confirmPlan, edge_v hf] at this
      exact this.symm
    have heff5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).effects =
        [.confirm (s.replace f' (.reading (some f'.token) (x, hi) k)).token (vEntry p sp hi f) batch
          (some f'.token)] := by
      simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hW4eff, hfe, vEntry, hP]
    have hcore5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).core =
        some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)) := by
      simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hfe, vEntry, hP]
    have hans1 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C } : PageRec).token := hans0
    have hrecV5 : ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
        effects := [] } : HistoryWorld).record? f'.token = some { R0 with cands := some C } := by
      have := record_app (w := { fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k))
        (.candidates s.token C) with effects := [] }) hW4ans hans1
      rw [← hR0tok]
      exact this
    have hn6 := perform_single heff5
    rw [confirm_found hrecV5] at hn6
    have run6 := run5.trans (.single rfl hn6 (StepPays.ofEffect (by rw [heff5]; rfl) (fun _ _ h => by cases h)))
    generalize hW6 : ({ ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
        effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
        confirms := ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).confirms ++
          [((s.replace f' (.reading (some f'.token) (x, hi) k)).token, some f'.token, (vEntry p sp hi f).key.peer,
            batch)] } : HistoryWorld) = W6 at hn6 run6
    have hW6conf : W6.confirms = [((s.replace f' (.reading (some f'.token) (x, hi) k)).token, some f'.token, p,
        batch)] := by rw [← hW6]; simp [fedWorld, hW4conf, vEntry]
    have hW6ans : W6.answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := none }] := by
      rw [← hW6]
      exact setRecord_app (w := { fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k))
        (.candidates s.token C) with effects := [] }) hW4ans hans1 rfl
    have hW6core : W6.core = some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
        { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
        (.confirming (some f'.token) cut k)) := by rw [← hW6]; exact hcore5
    have hW6same : Same w W6 := by rw [← hW6]; exact hsame5.trans ⟨rfl, rfl, rfl, rfl⟩
    have hW6gaps : W6.gaps = w.gaps := by rw [← hW6]; exact hgaps5
    have hW6del : W6.deleted = w.deleted := by rw [← hW6]; exact hdel5
    have hW6eff : W6.effects = [] := by rw [← hW6]; rfl
    have hW6inbox : W6.inbox = [] := by rw [← hW6]; rfl
    have hans2 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := none } :
        PageRec).token := hans0
    have hrecW6 : W6.record? f'.token = some { R0 with cands := some C, batch := batch, gone := none } := by
      have := record_app hW6ans hans2
      rw [← hR0tok]; exact this
    have hn7 := confirmAnswer_found hrecW6 hW6conf (by
      show (W6.chat? R0.entry.key.peer).isSome = true; rw [hR0peer]
      simpa [HistoryWorld.chat?, hW6same.chats] using (mem_validatedViewsK.mp hp).2.2)
    have run7 := run6.trans (.single' rfl hn7 (fun _ h => by cases h))
    have hGdef : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch =
        batch.filter fun id => !(w.serverIds p).contains id && (w.store p).stored.contains id := by
      simp only [goneOf, hR0peer, HistoryWorld.serverIds, HistoryWorld.chat?, hW6same.chats, HistoryWorld.store,
        hW6same.stores]
    have hFdef : foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch =
        batch.filter fun id => (w.serverIds p).contains id := by
      simp only [foundOf, hR0peer, HistoryWorld.serverIds, HistoryWorld.chat?, hW6same.chats]
    generalize hG : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = G at hn7 run7 hGdef
    generalize hFD : foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = FD at hn7 run7 hFdef
    have hW7core : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).core = some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)) := hW6core
    have hW7inbox : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).inbox = [.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G] := by
      simp [answeredWorld, HistoryWorld.setRecord, hW6inbox]
    have hW7ans : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := some G, found := some FD }] :=
      setRecord_app hW6ans hans2 rfl
    have hW7same : Same w (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G) := hW6same.trans ⟨rfl, rfl, rfl, rfl⟩
    have hW7eff : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).effects = [] := hW6eff
    have hW7gaps : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).gaps = w.gaps := hW6gaps
    have hW7del : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).deleted = w.deleted := hW6del
    have hW7conf : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).confirms = [] := rfl
    generalize (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G) = W7 at hn7 run7 hW7core hW7inbox hW7ans hW7same hW7eff hW7gaps hW7del hW7conf
    have hn8 := deliver_single hW7core hW7inbox
    have run8 := run7.trans (.single' rfl hn8 (fun _ h => by cases h))
    have hs2 := replace_single hs1.1 (.confirming (some f'.token) cut k)
    have hstep8 := step_confirmed hs2.1 rfl G
    have heff8 : (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)).effects =
        [.commit ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)).token
          { entry := vEntry p sp hi f, content := some f'.token, closed := cut, gone := G }] := by
      simp only [fedWorld]; rw [hstep8]; simp [State.onConfirmed, hW7eff, hfe]
    have hans3 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := some G, found := some FD } :
        PageRec).token := hans0
    have hrec8 := record_app (w := fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)) hW7ans hans3
    have hsame8 : Same w (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)) := hW7same.trans ⟨rfl, rfl, rfl, rfl⟩
    -- the highest id: the page holds it, or it was asked and found gone or still there
    have hset : (hi ∈ R0.ids ∧ (p, hi) ∉ w.deleted) ∨ hi ∈ G ∨
        (hi ∈ FD ∧ (p, hi) ∉ w.deleted ∧ hi ∈ (w.store p).stored ∧ hi ∉ G) := by
      by_cases hiR : hi ∈ R0.ids
      · exact Or.inl ⟨hiR, hnd⟩
      · have hiC := hhiC hiR
        have hib : hi ∈ batch := by
          rw [hbatch]
          obtain ⟨rest', hr'⟩ := head_orderByDistance hi C hiC
          rw [hr']
          have : max 1 confirmationLimit = (max 1 confirmationLimit - 1) + 1 := by omega
          rw [this, List.take_succ_cons]; exact List.mem_cons_self
        rw [hGdef, hFdef]
        by_cases hsv : hi ∈ w.serverIds p
        · right; right
          refine ⟨List.mem_filter.mpr ⟨hib, by simpa using hsv⟩, hnd, hhs, fun hg => ?_⟩
          have := (List.mem_filter.mp hg).2
          simp [hsv] at this
        · right; left
          exact List.mem_filter.mpr ⟨hib, by simp [hsv, hhs]⟩
    exact finish_validate run8 St.reach heff8 (by simp [hR0tok]) hrec8 hR0val (by exact hR0gaps.trans hW7gaps.symm)
      hR0peer (by rw [validatedViewsK_congr hsame8.viewing hsame8.chats]; exact hp)
      (by rw [hsame8.store, funext (spacesOf_congr hsame8.spaces)]; exact hhi)
      (by
        have hd8 : (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
            { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
            (.confirming (some f'.token) cut k))
            (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)).deleted = w.deleted := hW7del
        rw [hd8, hsame8.store]
        simpa using hset)
      hW7conf rfl (fun s' hs' => by
        simp only [fedWorld, Option.some.injEq] at hs'
        subst hs'; rw [hstep8]; simp only [State.onConfirmed]
        exact noreq_replace_single hs2.1 (fun _ h => by cases h))

/-! ### The theorem -/

theorem validationEntryIn_some {w : HistoryWorld} {p : Nat} {sp : Space}
    (h : (w.store p).toValidateIn w.spacesOf sp ≠ []) : ∃ e, w.validationEntryIn p sp = some e := by
  unfold HistoryWorld.validationEntryIn
  dsimp only
  cases hl : (w.store p).toValidateIn w.spacesOf sp with
  | nil => exact absurd hl h
  | cons x rest => simp [listMax, listMin]

/-- Every viewed space without holes, and nothing left to revalidate in any viewed space the app revalidates (the main
history, a thread's own space, every tag's but live locations'; `Space.validated`). -/
def Revalidated (w : HistoryWorld) : Prop :=
  HistorySynced.b w = true ∧ ∀ v ∈ validatedViews w, (w.store v.1).toValidateIn w.spacesOf v.2 = []

/-- What `Revalidated` said before phase C4b.2c, a consequence of what it says now: nothing left to revalidate in a
chat viewed in its main history. -/
theorem Revalidated.main {w : HistoryWorld} (h : Revalidated w) :
    ∀ p, (p, Space.main) ∈ w.viewing → (w.store p).toValidate = [] := fun p hp => by
  rw [← toValidateIn_main w]; exact h.2 (p, Space.main) (mem_validatedViews.mpr ⟨hp, rfl⟩)

theorem lex_comb2 {A B C : M6} {a b c : Nat} (h1 : MLt A B ∨ (A = B ∧ a ≤ b))
    (h2 : MLt B C ∨ (B = C ∧ b < c)) : MLt A C ∨ (A = C ∧ a < c) := by
  rcases h1 with h1 | ⟨h1, h3⟩
  · rcases h2 with h2 | ⟨h2, _⟩
    · exact Or.inl (h1.trans_le (Or.inl h2))
    · subst h2; exact Or.inl h1
  · subst h1
    rcases h2 with h2 | ⟨h2, h4⟩
    · exact Or.inl h2
    · exact Or.inr ⟨h2, by omega⟩

/-- Revalidated but for the views of chats the world does not know (phase C4g): no viewed space of a known chat has a
hole (`HistorySynced.bK`), and no validated view of one has an id left to revalidate. -/
def RevalidatedK (w : HistoryWorld) : Prop :=
  HistorySynced.bK w = true ∧ ∀ v ∈ validatedViewsK w, (w.store v.1).toValidateIn w.spacesOf v.2 = []

theorem RevalidatedK.revalidated {w : HistoryWorld} (h : RevalidatedK w) (hkv : KnownViews w) : Revalidated w :=
  ⟨synced_of_bK hkv h.1, by rw [← validatedViewsK_eq hkv]; exact h.2⟩

/-- From a settled world: a round (a hole's fill or a revalidation) lowers the pair, and the orderly drain after it does
not raise it. -/
theorem revalidated_settled (M : M6) : ∀ (w : HistoryWorld), mu w = M → ∀ (b : Nat), vV w < b →
    HGood w → Settled w → w.core.isSome = true → ∃ w', HQRun w w' ∧ RevalidatedK w' := by
  induction M using WellFounded.induction mlt_wf with
  | _ M ihM =>
    intro w hM b hb h hset hc
    induction b generalizing w with
    | zero => exact absurd hb (Nat.not_lt_zero _)
    | succ b ihb =>
      obtain ⟨s1, hcs1⟩ := Option.isSome_iff_exists.mp hc
      have m := (HGood.hm h).on s1 hcs1
      have P : Pre w w s1 := ⟨h, hcs1, hset.1, hset.2.1, hset.2.2.1, hset.2.2.2.1, settled_running m hset,
        Same.refl w⟩
      -- whichever round comes next, it and the drain after it end lower in the pair; recurse on the settled end
      have next : ∀ w3, HPRun w w3 → (MLt (mu w3) (mu w) ∨ (mu w3 = mu w ∧ vV w3 < vV w)) → DrainOk w3 →
          ∃ w', HQRun w w' ∧ RevalidatedK w' := by
        intro w3 r3 hl3 hq3
        have h3 := r3.good h
        obtain ⟨w4, r4, hset4, hc4⟩ := hDrainO (tfCount w3 + 1) w3 (Nat.lt_succ_self _) (drainW w3 + 1)
          (Nat.lt_succ_self _) h3 (r3.core hc) hq3
        have r := r3.trans r4
        have h4 := r.good h
        rcases lex_comb2 (r4.lex h3) hl3 with hlt | ⟨heq, hv⟩
        · obtain ⟨w5, r5, hs5⟩ := ihM (mu w4) (by rw [← hM]; exact hlt) w4 rfl (vV w4 + 1) (Nat.lt_succ_self _)
            h4 hset4 hc4
          exact ⟨w5, r.toQ.trans r5, hs5⟩
        · obtain ⟨w5, r5, hs5⟩ := ihb w4 (by rw [heq, hM]) (by omega) h4 hset4 hc4
          exact ⟨w5, r.toQ.trans r5, hs5⟩
      rcases synced_or_hole w with hs | ⟨⟨p, sp⟩, hp, hpk, hne⟩
      · by_cases hv : ∃ v ∈ validatedViewsK w, (w.store v.1).toValidateIn w.spacesOf v.2 ≠ []
        · obtain ⟨⟨p, sp⟩, hp, hne⟩ := hv
          obtain ⟨e, hve⟩ := validationEntryIn_some hne
          obtain ⟨hi, lo, rfl, hhi, hle, hlo, htop⟩ := validationEntryIn_spec hve
          obtain ⟨w2, r2, St⟩ := phaseV1 P hp hve
          obtain ⟨w3, r3, hl3, hq3⟩ := phaseV2 St
            (by rw [validatedViewsK_congr St.same.viewing St.same.chats]; exact hp)
            (by rw [St.same.store, funext (spacesOf_congr St.same.spaces)]; exact hhi)
            (by omega) htop
          exact next w3 (r2.trans r3) (lex_comb (r2.lex h) hl3) hq3
        · refine ⟨w, .refl w, hs, fun v hv' => ?_⟩
          exact Classical.byContradiction fun hne => hv ⟨v, hv', hne⟩
      · obtain ⟨hs0, hhole, hfh⟩ := firstHole_spec hne
        obtain ⟨w2, r2, St⟩ := phase1 P hp hfh
        obtain ⟨w3, r3, hlt, hq3⟩ := phase2 St hp hpk hhole rfl
        exact next w3 (r2.trans r3) (Or.inl (hlt.trans_le (r2.measure h).1)) hq3

/-- Revalidation's liveness, the views of chats the world does not know excused (phase C4g, as `history_synced_good`
excuses their holes): from every `HGood` world whose core runs, quiescent steps reach one where no viewed space of a
known chat has a hole and no validated view of one has an id left to revalidate. -/
theorem history_revalidatedK_good {w : HistoryWorld} (h : HGood w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ RevalidatedK w' := by
  obtain ⟨w1, r1, hset, hc1⟩ := hDrain (tfCount w + 1) w (Nat.lt_succ_self _) (drainW w + 1) (Nat.lt_succ_self _) h hc
  obtain ⟨w', r', hs⟩ := revalidated_settled (mu w1) w1 rfl (vV w1 + 1) (Nat.lt_succ_self _) (r1.good h) hset hc1
  exact ⟨w', r1.trans r', hs⟩

/-- Revalidation's liveness (M5b Task 4; per space, Task 3; per validated space, phase C4b.2c): from every reachable
world whose core runs, quiescent steps (performs, answers, confirmation answers, deliveries, timers, the host's wants,
revalidations among them, and withdrawn links) reach one where every viewed space has no hole and no viewed space the
app revalidates (`Space.validated`: the main history, a thread's own space, every tag's but live locations') has a stored id
of it left unverified outside its holes (`Revalidated.main`: the main history's, as before). A gap, a failure, a deletion or a new message is
not needed for it, and no view changes. -/
theorem history_revalidated_good {w : HistoryWorld} (h : HGood w) (hkv : KnownViews w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ Revalidated w' := by
  obtain ⟨w', r', hs⟩ := history_revalidatedK_good h hc
  exact ⟨w', r', hs.revalidated (r'.knownViews hkv)⟩

/-- Revalidation's liveness from every reachable world whose core runs (`history_revalidated_good` over
`hGood_always`). -/
theorem history_revalidated_reachable {w : HistoryWorld} (h : HReachable w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ Revalidated w' :=
  history_revalidated_good (hGood_always h) (knownViews_always h) hc

end Model

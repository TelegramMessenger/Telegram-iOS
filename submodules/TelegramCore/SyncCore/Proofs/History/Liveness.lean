import Proofs.History.Live
import Proofs.History.Spaces

/-!
History's liveness (M5 Task 4, plan decision 6; per space, Task 3): from every reachable world whose core runs,
quiescent steps reach one where every viewed space of a chat has no hole (`history_synced_reachable`). The measure (`mu`)
is lexicographic: what was sent before a gap, the chats a difference owes, the server ids no store holds, how far the
viewed chats' anchors are below the next id (`anchorGapN`), and the ids the viewed spaces hold under holes (`hV`); no
quiescent step raises it (a commit that holes a space anew stores a server id or raises the chat's anchor). A chosen run
first drains what is in flight without firing a timer (by the timer inputs, then the machine's weight), and from that
settled world fills a viewed space's first hole: its want starts it once its pause and backoff timers fire, and its
commit stores a server id, raises the anchor, or takes the hole's top out of the space, so the measure drops.
-/

namespace Model

open SyncCore SyncCore.History

def WellHole (h : Nat × Nat) : Prop := 1 ≤ h.1 ∧ h.1 ≤ h.2 ∧ h.2 ≤ topId

/-- What liveness needs of the stores: holes are ranges inside `[1, topId]`, a store holds each id once, and so does a
page record, whose ids are real ones. -/
structure HolesOk (w : HistoryWorld) : Prop where
  holes : ∀ p, ∀ h ∈ (w.store p).holes, WellHole h
  stored : ∀ p, (w.store p).stored.Nodup
  ids : ∀ r ∈ w.answered, r.ids.Nodup
  idsTop : ∀ r ∈ w.answered, ∀ i ∈ r.ids, i ≤ topId
  /-- Every space's holes are ranges inside `[1, topId]` too (Task 3). -/
  spaces : ∀ p, ∀ sp, ∀ h ∈ (w.store p).holesIn sp, WellHole h
  /-- A page record's ids lie in its entry's space (its page is the space's server ids). -/
  recSpaces : ∀ r ∈ w.answered, ∀ i ∈ r.ids, r.entry.sp ∈ w.spacesOf i

theorem wellHole_subtract {holes : List (Nat × Nat)} (h : ∀ x ∈ holes, WellHole x) (a b : Nat) :
    ∀ x ∈ subtractRange holes a b, WellHole x := by
  intro x hx
  simp only [subtractRange, List.mem_flatMap] at hx
  obtain ⟨y, hy, hx⟩ := hx
  have := h y hy
  unfold WellHole at this ⊢
  split at hx
  · simp at hx; subst hx; exact this
  · rename_i hov
    simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hov
    simp only [List.mem_append] at hx
    rcases hx with hx | hx <;> split at hx <;> simp at hx <;> subst hx <;> simp <;> omega

/-- What a new hole adds is a range inside `[1, topId]` when the hole is. -/
theorem wellHole_uncovered (holes : List (Nat × Nat)) {lo hi : Nat} (hlo : 1 ≤ lo) (hhi : hi ≤ topId) :
    ∀ x ∈ uncovered holes lo hi, WellHole x := by
  unfold uncovered
  suffices key : ∀ (hs acc : List (Nat × Nat)), (∀ x ∈ acc, WellHole x) →
      ∀ x ∈ hs.foldl (fun acc h => subtractRange acc h.1 h.2) acc, WellHole x by
    apply key
    split
    · intro x hx; simp only [List.mem_singleton] at hx; subst hx; unfold WellHole; omega
    · intro x hx; cases hx
  intro hs
  induction hs with
  | nil => exact fun acc hacc => hacc
  | cons y t ih => exact fun acc hacc => ih _ (wellHole_subtract hacc _ _)

theorem wellHole_closeSkipping {holes : List (Nat × Nat)} (h : ∀ x ∈ holes, WellHole x) (closed : Nat × Nat)
    (kept : Option (Nat × Nat)) : ∀ x ∈ closeSkipping holes closed kept, WellHole x := by
  cases kept with
  | none => exact wellHole_subtract h _ _
  | some k =>
    obtain ⟨lo, hi⟩ := k
    simp only [closeSkipping]
    have hb : ∀ x ∈ (if closed.1 < lo then subtractRange holes closed.1 (lo - 1) else holes), WellHole x := by
      split
      · exact wellHole_subtract h _ _
      · exact h
    split
    · exact wellHole_subtract hb _ _
    · exact hb

theorem pageOf_sorted {S : List Nat} (hs : S.Pairwise (· < ·)) (d : Direction) (b : Bounds) :
    (pageOf S d b).Pairwise (· < ·) := by
  have hrev : ∀ (l : List Nat) (n : Nat), ((l.reverse.take n).reverse).Sublist l := fun l n => by
    have := (List.take_sublist n l.reverse).reverse
    simpa using this
  unfold pageOf
  split
  · split
    · exact hs.sublist ((List.take_sublist _ _).trans List.filter_sublist)
    · exact hs.sublist ((hrev _ _).trans List.filter_sublist)
  · rename_i anchor
    rw [List.pairwise_append]
    refine ⟨hs.sublist ((hrev _ _).trans List.filter_sublist),
      hs.sublist ((List.take_sublist _ _).trans List.filter_sublist), ?_⟩
    intro x hx y hy
    have hx' := (hrev _ _).subset hx
    have hy' := (List.take_sublist _ _).subset hy
    simp only [List.mem_filter, decide_eq_true_eq] at hx' hy'
    omega

theorem nodup_of_sorted {l : List Nat} (h : l.Pairwise (· < ·)) : l.Nodup := h.imp (fun h => Nat.ne_of_lt h)

/-- The too-long answer's hole is a range inside `[1, topId]`. -/
theorem tooLongHole_well {synced : Option Nat} {S : List Nat} {x : Nat × Nat} (hx : x ∈ (tooLongHole synced S).toList) :
    WellHole x := by
  unfold tooLongHole at hx
  simp only at hx
  split at hx
  · rename_i hle
    simp only [Option.toList_some, List.mem_singleton] at hx
    subst hx
    refine ⟨?_, hle, ?_⟩
    · cases synced <;> simp
    · cases listMax S <;> simp [Nat.min_le_right]
  · simp at hx

theorem holesIn_addIn_other (s : HStore) {sp sp' : Space} (h : sp' ≠ sp) (lo hi : Nat) :
    (s.addIn sp lo hi).holesIn sp' = s.holesIn sp' := by
  unfold HStore.addIn; exact holesIn_withHolesIn_other s _ h

/-- A fill's other spaces' holes leave its own space's alone. -/
theorem holesIn_fillOthers_spf (s : HStore) (m : Nat → List Space) (spf : Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) : (s.fillOthers m spf fresh a closed).holesIn spf = s.holesIn spf := by
  have key : ∀ (l : List Space), (∀ sp ∈ l, sp ≠ spf) → ∀ (t : HStore) (lo hi : Nat),
      (t.addAllIn l lo hi).holesIn spf = t.holesIn spf := by
    intro l hl
    induction l with
    | nil => intro t lo hi; rfl
    | cons y rest ih =>
      intro t lo hi
      unfold HStore.addAllIn at ih ⊢
      simp only [List.foldl_cons]
      rw [ih (fun sp hsp => hl sp (by simp [hsp]))]
      exact holesIn_addIn_other t (Ne.symm (hl y (by simp))) lo hi
  unfold HStore.fillOthers
  generalize fresh.filter (a + 1 < ·) = l
  induction l generalizing s with
  | nil => rfl
  | cons x rest ih =>
    simp only [List.foldl_cons]
    rw [ih]
    exact key _ (fun sp hsp => by simpa using (List.mem_filter.mp hsp).2) s _ _

/-- A store's main history well formed: its holes ranges inside `[1, topId]`, each id stored once. -/
def MainOk (st : HStore) : Prop := (∀ h ∈ st.holes, WellHole h) ∧ st.stored.Nodup

/-- Every space's holes are ranges inside `[1, topId]`, the main history's among them (Task 3). -/
def AllWell (st : HStore) : Prop := ∀ sp, ∀ h ∈ st.holesIn sp, WellHole h

/-- A store that is well formed: every space's holes ranges inside `[1, topId]`, each id stored once. -/
structure StoreOk (st : HStore) : Prop where
  holes : ∀ h ∈ st.holes, WellHole h
  stored : st.stored.Nodup
  all : AllWell st

theorem StoreOk.mk2 {st : HStore} (ha : AllWell st) (hs : st.stored.Nodup) : StoreOk st :=
  ⟨by have := ha Space.main; rwa [holesIn_main] at this, hs, ha⟩

theorem HolesOk.store {w : HistoryWorld} (h : HolesOk w) (p : Nat) : StoreOk (w.store p) :=
  ⟨h.holes p, h.stored p, h.spaces p⟩

theorem HolesOk.of {w' : HistoryWorld} (hs : ∀ p, StoreOk (w'.store p)) (ha : ∀ r ∈ w'.answered, r.ids.Nodup)
    (ht : ∀ r ∈ w'.answered, ∀ i ∈ r.ids, i ≤ topId)
    (hr : ∀ r ∈ w'.answered, ∀ i ∈ r.ids, r.entry.sp ∈ w'.spacesOf i) : HolesOk w' :=
  ⟨fun p => (hs p).holes, fun p => (hs p).stored, ha, ht, fun p => (hs p).all, hr⟩

theorem setRecord_recSpaces {w : HistoryWorld} (h : ∀ r ∈ w.answered, ∀ i ∈ r.ids, r.entry.sp ∈ w.spacesOf i)
    {r' : PageRec} (hr : ∀ i ∈ r'.ids, r'.entry.sp ∈ w.spacesOf i) :
    ∀ r ∈ (w.setRecord r').answered, ∀ i ∈ r.ids, r.entry.sp ∈ (w.setRecord r').spacesOf i := by
  intro r hr'
  simp only [HistoryWorld.setRecord, List.mem_map] at hr'
  obtain ⟨q, hq, rfl⟩ := hr'
  split
  · exact hr
  · exact h q hq

/-! #### Every space's holes through the store operations -/

theorem allWell_withHolesIn {s : HStore} (h : AllWell s) {sp : Space} {l : List (Nat × Nat)}
    (hl : ∀ x ∈ l, WellHole x) : AllWell (s.withHolesIn sp l) := by
  intro sp' x hx
  by_cases he : sp' = sp
  · subst he; rw [holesIn_withHolesIn_same] at hx; exact hl x hx
  · rw [holesIn_withHolesIn_other s l he] at hx; exact h sp' x hx

theorem allWell_addIn {s : HStore} (h : AllWell s) (sp : Space) {lo hi : Nat} (h1 : 1 ≤ lo) (h2 : hi ≤ topId) :
    AllWell (s.addIn sp lo hi) := by
  unfold HStore.addIn
  refine allWell_withHolesIn h fun x hx => ?_
  rcases List.mem_append.mp hx with hx | hx
  · exact h sp x hx
  · exact wellHole_uncovered _ h1 h2 x hx

theorem allWell_removeIn {s : HStore} (h : AllWell s) (sp : Space) (lo hi : Nat) : AllWell (s.removeIn sp lo hi) := by
  unfold HStore.removeIn; exact allWell_withHolesIn h (wellHole_subtract (h sp) _ _)

theorem allWell_addAllIn {s : HStore} (h : AllWell s) (sps : List Space) {lo hi : Nat} (h1 : 1 ≤ lo)
    (h2 : hi ≤ topId) : AllWell (s.addAllIn sps lo hi) := by
  unfold HStore.addAllIn
  induction sps generalizing s with
  | nil => exact h
  | cons x rest ih => exact ih (allWell_addIn h x h1 h2)

theorem allWell_addOthersEvery {s : HStore} (h : AllWell s) {lo hi : Nat} (h1 : 1 ≤ lo) (h2 : hi ≤ topId) :
    AllWell (s.addOthersEvery lo hi) := by
  unfold HStore.addOthersEvery; dsimp only
  have h0 := allWell_addAllIn h tagSpaces h1 h2
  generalize ((s.spaceHoles.map (·.1)).filter fun sp => sp.1.isSome && sp.2 == 0) = ths
  generalize s.addAllIn tagSpaces lo hi = t at h0
  induction ths generalizing t with
  | nil => exact h0
  | cons x rest ih =>
    simp only [List.foldl_cons]
    apply ih
    split
    · exact allWell_addIn h0 _ (by omega) h2
    · exact h0

theorem allWell_removeTags {s : HStore} (h : AllWell s) (lo hi : Nat) : AllWell (s.removeTags lo hi) := by
  unfold HStore.removeTags
  generalize tagSpaces = sps
  induction sps generalizing s with
  | nil => exact h
  | cons x rest ih => exact ih (allWell_removeIn h x lo hi)

theorem allWell_foldl_removeTags (l : List (Nat × Nat)) {s : HStore} (h : AllWell s) :
    AllWell (l.foldl (fun t p => t.removeTags p.1 p.2) s) := by
  induction l generalizing s with
  | nil => exact h
  | cons x rest ih => exact ih (allWell_removeTags h _ _)

theorem allWell_foldl_addAllIn (l : List Nat) (f : Nat → List Space) {lo : Nat} (g : Nat → Nat) {s : HStore}
    (h : AllWell s) (h1 : 1 ≤ lo) (h2 : ∀ id ∈ l, g id ≤ topId) :
    AllWell (l.foldl (fun t id => t.addAllIn (f id) lo (g id)) s) := by
  induction l generalizing s with
  | nil => exact h
  | cons x rest ih =>
    exact ih (allWell_addAllIn h _ h1 (h2 x (by simp))) fun id hid => h2 id (by simp [hid])

theorem allWell_fillOthers {s : HStore} (h : AllWell s) (m : Nat → List Space) (spf : Space) (fresh : List Nat)
    (a : Nat) (closed : Nat × Nat) (h2 : ∀ id ∈ fresh, (if spf = Space.main then closed.1 - 1 else id - 1) ≤ topId) :
    AllWell (s.fillOthers m spf fresh a closed) := by
  unfold HStore.fillOthers
  exact allWell_foldl_addAllIn _ (fun j => (m j).filter (· != spf))
    (fun j => if spf = Space.main then closed.1 - 1 else j - 1) h (by omega) (fun id hid => h2 id (List.mem_filter.mp hid).1)

theorem holesIn_raised (s : HStore) (sp : Space) : s.raised.holesIn sp = s.holesIn sp := by
  simp only [HStore.holesIn, raised_holes, raised_spaceHoles]

theorem allWell_raised {s : HStore} (h : AllWell s) : AllWell s.raised := fun sp x hx => by
  rw [holesIn_raised] at hx; exact h sp x hx

/-- A step that changes only the main history's holes keeps every other space's. -/
theorem allWell_of_main {s t : HStore} (h : AllWell s) (hsh : t.spaceHoles = s.spaceHoles)
    (hm : ∀ x ∈ t.holes, WellHole x) : AllWell t := by
  intro sp x hx
  by_cases hsp : sp = Space.main
  · subst hsp; rw [holesIn_main] at hx; exact hm x hx
  · have : t.holesIn sp = s.holesIn sp := by simp [HStore.holesIn, hsp, hsh]
    rw [this] at hx; exact h sp x hx

theorem allWell_copyMainHoles {s : HStore} (h : AllWell s) (lo hi : Nat) : AllWell (s.copyMainHoles lo hi) := by
  unfold HStore.copyMainHoles
  have hc : ∀ x ∈ clipTo s.holes (some (lo, hi)), 1 ≤ x.1 ∧ x.2 ≤ topId := fun x hx => by
    simp only [clipTo, List.mem_filterMap] at hx
    obtain ⟨y, hy, hxy⟩ := hx
    have hw := h Space.main y (by rw [holesIn_main]; exact hy)
    split at hxy
    · cases hxy; unfold WellHole at hw; dsimp only; omega
    · cases hxy
  generalize clipTo s.holes (some (lo, hi)) = l at hc
  induction l generalizing s with
  | nil => exact h
  | cons x rest ih =>
    exact ih (allWell_addOthersEvery h (hc x (by simp)).1 (hc x (by simp)).2) fun y hy => hc y (by simp [hy])

theorem allWell_raiseTo {s : HStore} (h : AllWell s) (page : List Nat) : AllWell (s.raiseTo page) := by
  obtain ⟨a, ha⟩ := raiseTo_eq s page; rw [ha]; exact h

/-! #### The main history's part of the Task 2 stores -/

theorem mainOk_raised {s : HStore} (h : MainOk s) : MainOk s.raised := by
  obtain ⟨a, ha⟩ := raised_eq s; rw [ha]; exact h

theorem nodup_append_new {l xs : List Nat} (hl : l.Nodup) (hx : xs.Nodup) :
    (l ++ xs.filter fun i => !l.contains i).Nodup := by
  rw [List.nodup_append]
  refine ⟨hl, hx.sublist List.filter_sublist, ?_⟩
  intro a ha b hb hab; subst hab; simp only [List.mem_filter] at hb; simp [ha] at hb

/-- Where a fill proves its own space from is at most its page's highest id. -/
theorem provenFrom_le {page : List Nat} {closed : Nat × Nat} {t : Nat} (ht : listMax page = some t) :
    provenFrom page closed t ≤ t := by
  unfold provenFrom
  split
  · assumption
  · cases hl : listMin page with
    | none => simp
    | some lo => simp only [Option.getD_some]; exact listMax_ge ht lo (listMin_mem hl)

theorem mainOk_storePage {s : HStore} (h : MainOk s) {page : List Nat} (hp : page.Nodup)
    (htop : ∀ i ∈ page, i ≤ topId) (closed : Nat × Nat) : MainOk (s.storePage page closed) := by
  refine mainOk_raised ⟨fun x hx => ?_, nodup_append_new h.2 hp⟩
  rcases List.mem_append.mp hx with hx | hx
  · exact h.1 x hx
  · unfold fillHoleBelowPage at hx
    cases hm : listMax page with
    | none => rw [hm] at hx; cases hx
    | some t =>
      rw [hm] at hx
      simp only at hx
      have := htop t (listMax_mem hm)
      have := provenFrom_le (closed := closed) hm
      exact wellHole_uncovered _ (by omega) (by omega) x hx

theorem mainOk_closeFill {s : HStore} (h : MainOk s) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    MainOk (s.closeFill answer closed n₀) :=
  mainOk_raised ⟨wellHole_closeSkipping h.1 _ _, h.2⟩

theorem mainOk_validate {st : HStore} (h : MainOk st) {page : List Nat} (hp : page.Nodup)
    (htop : ∀ i ∈ page, i ≤ topId) (gone found : List Nat) : MainOk (validateStore st page gone found) := by
  refine ⟨fun x hx => ?_, ?_⟩
  · rcases List.mem_append.mp hx with hx | hx
    · exact h.1 x hx
    · cases hm : listMax (page.filter fun j => !st.stored.contains j) with
      | none => rw [hm] at hx; exact wellHole_uncovered _ (by omega) (by simp) x hx
      | some t =>
        rw [hm] at hx
        have := htop t (List.mem_filter.mp (listMax_mem hm)).1
        exact wellHole_uncovered _ (by omega) (by simp only [Option.getD_some]; omega) x hx
  · simp only [validateStore]
    rw [List.nodup_append]
    refine ⟨h.2.sublist List.filter_sublist, hp.sublist List.filter_sublist, ?_⟩
    intro a ha b hb hab
    subst hab
    simp only [List.mem_filter] at ha hb
    simp [ha.1] at hb

theorem mainOk_clearAboveIf {s : HStore} (h : MainOk s) (c : Bool) (x : Nat) : MainOk (s.clearAboveIf c x) := by
  unfold HStore.clearAboveIf HStore.clearAbove
  split
  · split
    · exact ⟨wellHole_subtract h.1 _ _, h.2⟩
    · exact h
  · exact h

theorem mainOk_clearAbove {s : HStore} (h : MainOk s) (x : Nat) : MainOk (s.clearAbove x) := by
  unfold HStore.clearAbove
  split
  · exact ⟨wellHole_subtract h.1 _ _, h.2⟩
  · exact h

theorem mainOk_deliverInOrder {s : HStore} (h : MainOk s) {xs : List Nat} (hx : xs.Nodup)
    (htop : ∀ i ∈ xs, i ≤ topId) : MainOk (s.deliverInOrder xs) := by
  cases hlo : listMin xs with
  | none => rw [listMin_none hlo, deliverInOrder_nil]; exact h
  | some lo =>
    obtain ⟨hi, hhi⟩ := listMax_some_of_min hlo
    have hlt := htop lo (listMin_mem hlo)
    rw [deliverInOrder_of hlo hhi]
    have hb : ∀ x ∈ (match s.synced with
        | some a => if a < hi then subtractRange s.holes (a + 1) hi else s.holes
        | none => s.holes ++ uncovered s.holes 1 (lo - 1)), WellHole x := by
      split
      · split
        · exact wellHole_subtract h.1 _ _
        · exact h.1
      · intro x hx
        rcases List.mem_append.mp hx with hx | hx
        · exact h.1 x hx
        · exact wellHole_uncovered _ (Nat.le_refl 1) (by omega) x hx
    exact mainOk_clearAboveIf ⟨hb, nodup_append_new h.2 hx⟩ _ hi

/-! #### Task 3's stores -/

theorem storeOk_raised {s : HStore} (h : StoreOk s) : StoreOk s.raised :=
  StoreOk.mk2 (allWell_raised h.all) (by rw [raised_stored]; exact h.stored)

theorem storeOk_storeOutAll {s : HStore} (h : StoreOk s) (m : Nat → List Space) {id : Nat} (htop : id ≤ topId)
    (hnew : id ∉ s.stored) : StoreOk (s.storeOutAll m id) := by
  have hst : (s.storeOut id).stored.Nodup := by
    show (s.stored ++ [id]).Nodup
    rw [List.nodup_append]
    refine ⟨h.stored, by simp, ?_⟩
    intro a ha b hb hab
    simp only [List.mem_singleton] at hb
    subst hb; subst hab; exact hnew ha
  have hA : AllWell (s.storeOut id) := allWell_of_main h.all rfl fun x hx => by
    rcases List.mem_append.mp hx with hx | hx
    · exact h.holes x hx
    · exact wellHole_uncovered _ (by omega) (by omega) x hx
  refine StoreOk.mk2 (allWell_addAllIn hA _ (by omega) (by omega)) ?_
  rw [(storeOutAll_mainEq s m id).stored]; exact hst

theorem storeOk_deliverAll {s : HStore} (h : StoreOk s) (m : Nat → List Space) {xs : List Nat} (hx : xs.Nodup)
    (htop : ∀ i ∈ xs, i ≤ topId) : StoreOk (s.deliverAll m xs) := by
  have hD := mainOk_deliverInOrder ⟨h.holes, h.stored⟩ hx htop
  have hDA : AllWell (s.deliverInOrder xs) := allWell_of_main h.all (deliverInOrder_spaceHoles s xs) hD.1
  refine StoreOk.mk2 ?_ (by rw [(deliverAll_mainEq s m xs).stored]; exact hD.2)
  unfold HStore.deliverAll
  split
  · rename_i lo hi hlo hhi
    have hlt := htop lo (listMin_mem hlo)
    unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
    have hE : AllWell ((s.deliverInOrder xs).deliverOthers m xs s.synced lo hi) := by
      unfold HStore.deliverOthers
      split
      · rename_i a _
        split
        · have h0 := allWell_removeTags hDA (a + 1) hi
          generalize ((xs.flatMap m).filter fun (sp : Space) => sp.1.isSome) = ths
          generalize (s.deliverInOrder xs).removeTags (a + 1) hi = t at h0
          induction ths generalizing t with
          | nil => exact h0
          | cons y rest ih => exact ih _ (allWell_removeIn h0 _ _ _)
        · exact hDA
      · exact allWell_addOthersEvery hDA (Nat.le_refl 1) (by omega)
    split
    · split
      · exact allWell_removeTags hE _ _
      · exact hE
    · exact hE
  · exact h.all

theorem storeOk_gappedAll {s : HStore} (h : StoreOk s) (u b : List Nat) {lo hi : Nat} (next : Nat) (h1 : 1 ≤ lo)
    (h12 : lo ≤ hi) (h2 : hi ≤ topId) : StoreOk (({ s with unverified := u, behind := b } : HStore).gappedAll lo hi next) := by
  have hG : ∀ x ∈ (({ s with unverified := u, behind := b } : HStore).gapped lo hi next).holes, WellHole x := by
    unfold HStore.gapped
    split
    · split
      · intro x hx
        rcases List.mem_append.mp hx with hx | hx
        · exact h.holes x hx
        · simp at hx; subst hx; unfold WellHole; omega
      · intro x hx
        rcases List.mem_append.mp hx with hx | hx
        · exact h.holes x hx
        · simp at hx; subst hx; unfold WellHole; omega
    · intro x hx
      rcases List.mem_append.mp hx with hx | hx
      · exact h.holes x hx
      · simp at hx; subst hx; unfold WellHole; omega
  have hGA : AllWell (({ s with unverified := u, behind := b } : HStore).gapped lo hi next) :=
    allWell_of_main (s := s) h.all (gapped_spaceHoles _ _ _ _) hG
  refine StoreOk.mk2 ?_ (by rw [(gappedAll_mainEq _ _ _ _).stored, gapped_stored]; exact h.stored)
  unfold HStore.gappedAll
  dsimp only
  refine allWell_addOthersEvery hGA ?_ h2
  split
  · split
    · exact h1
    · omega
  · exact h1

theorem storeOk_tooLongStoreAll {s : HStore} (h : StoreOk s) (m : Nat → List Space) {S : List Nat}
    (hsorted : S.Pairwise (· < ·)) (htopS : ∀ i ∈ S, i ≤ topId) : StoreOk (tooLongStoreAll m s S) := by
  have hT : ∀ x ∈ (tooLongStore s S).holes, WellHole x := by
    intro x hx
    simp only [tooLongStore, List.mem_append] at hx
    rcases hx with hx | hx
    · exact h.holes x hx
    · generalize hth : tooLongHole s.synced S = th at hx
      cases th with
      | none => cases hx
      | some y =>
        have hy := tooLongHole_well (x := y) (by rw [hth]; simp)
        simp only [Option.map_some, Option.getD_some] at hx
        exact wellHole_uncovered _ hy.1 hy.2.2 x hx
  have hTA : AllWell (tooLongStore s S) := allWell_of_main h.all rfl hT
  have hnew : ∀ id ∈ (S.reverse.take hCount).filter (fun i => !s.stored.contains i), id - 1 ≤ topId := fun id hid => by
    have := htopS id (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_filter.mp hid).1)); omega
  refine StoreOk.mk2 ?_ ?_
  · unfold tooLongStoreAll; dsimp only
    have hF := allWell_foldl_addAllIn _ (fun id => (m id).filter (· != Space.main)) (lo := s.anchor + 1)
      (fun id => id - 1) hTA (by omega) hnew
    split
    · rename_i y hy
      have hw := tooLongHole_well (x := y) (by rw [hy]; simp)
      exact allWell_addOthersEvery hF hw.1 hw.2.2
    · exact hF
  · rw [(tooLongStoreAll_mainEq m s S).stored]
    show (s.stored ++ _).Nodup
    rw [List.nodup_append]
    refine ⟨h.stored, ((List.pairwise_reverse.mpr (hsorted.imp fun hab => (Nat.ne_of_lt hab).symm) :
      List.Nodup _).sublist (List.take_sublist _ _)).filter _, ?_⟩
    intro a ha b hb hab
    subst hab
    simp only [List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hb
    exact hb.2 ha

theorem storeOk_validateStoreAll {s : HStore} (h : StoreOk s) (m : Nat → List Space) {page : List Nat}
    (hp : page.Nodup) (htop : ∀ i ∈ page, i ≤ topId) (gone found : List Nat) :
    StoreOk (validateStoreAll m s page gone found) := by
  have hV := mainOk_validate ⟨h.holes, h.stored⟩ hp htop gone found
  have hVA : AllWell (validateStore s page gone found) := allWell_of_main h.all rfl hV.1
  refine StoreOk.mk2 ?_ (by rw [(validateStoreAll_mainEq m s page gone found).stored]; exact hV.2)
  unfold validateStoreAll
  exact allWell_foldl_addAllIn _ _ (fun id => id - 1) hVA (by omega) fun id hid => by
    have := htop id (List.mem_filter.mp hid).1; omega

/-- A fill's commit, fresh or stale, keeps every space's holes ranges inside `[1, topId]`: a main fill's other spaces
holed below its range need the range to start at or below `topId + 1` when it stores anything new. -/
theorem storeOk_storePageIn {s : HStore} (h : StoreOk s) (m : Nat → List Space) (sp : Space) {page : List Nat}
    (hp : page.Nodup) (htop : ∀ i ∈ page, i ≤ topId) (closed : Nat × Nat)
    (hc1 : page.filter (fun i => !s.stored.contains i) ≠ [] → closed.1 ≤ topId + 1) :
    StoreOk (s.storePageIn m sp page closed) := by
  have hf : ∀ id ∈ page.filter (fun i => !s.stored.contains i),
      (if sp = Space.main then closed.1 - 1 else id - 1) ≤ topId := fun id hid => by
    have := htop id (List.mem_filter.mp hid).1
    have hne : page.filter (fun i => !s.stored.contains i) ≠ [] := by intro he; rw [he] at hid; cases hid
    have := hc1 hne
    split <;> omega
  unfold HStore.storePageIn
  split
  · rename_i hsp
    subst hsp
    dsimp only
    have hP := mainOk_storePage ⟨h.holes, h.stored⟩ hp htop closed
    have hPA : AllWell (s.storePage page closed) := allWell_of_main h.all
      (by unfold HStore.storePage; rw [raised_spaceHoles]) hP.1
    refine StoreOk.mk2 (allWell_fillOthers hPA m Space.main _ _ closed hf) ?_
    rw [(fillOthers_main_mainEq _ m _ _ closed).stored]; exact hP.2
  · rename_i hsp
    dsimp only
    refine storeOk_raised (StoreOk.mk2 ?_ (by
      simp only [withHolesIn_stored, fillOthers_st]; exact nodup_append_new h.stored hp))
    refine allWell_withHolesIn (allWell_fillOthers (s := ({ s with stored := s.stored ++ _ } : HStore)) h.all m sp _ _
      closed hf) fun x hx => ?_
    rcases List.mem_append.mp hx with hx | hx
    · rw [holesIn_fillOthers_spf] at hx; exact h.all sp x hx
    · split at hx
      · rename_i t ht
        have := htop t (listMax_mem ht)
        have := provenFrom_le (closed := closed) ht
        exact wellHole_uncovered _ (by omega) (by omega) x hx
      · cases hx

theorem storeOk_closeFillIn {s : HStore} (h : StoreOk s) (m : Nat → List Space) (sp : Space) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) : StoreOk (s.closeFillIn m sp answer closed n₀) := by
  unfold HStore.closeFillIn
  split
  · have hC := mainOk_closeFill ⟨h.holes, h.stored⟩ answer closed n₀
    have hCA : AllWell (s.closeFill answer closed n₀) := allWell_of_main h.all
      (by unfold HStore.closeFill; rw [raised_spaceHoles]) hC.1
    refine StoreOk.mk2 (allWell_foldl_removeTags _ hCA) ?_
    rw [(foldl_removeTags_mainEq _ _).stored]; exact hC.2
  · exact StoreOk.mk2 (allWell_withHolesIn h.all (wellHole_closeSkipping (h.all sp) _ _))
      (by rw [withHolesIn_stored]; exact h.stored)

theorem storeOk_markAfter {s' s : HStore} (h : StoreOk s') (m : Nat → List Space) (sp : Space) (ch : Bool)
    (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) : StoreOk (s'.markAfter s m sp ch answer closed n₀) := by
  obtain ⟨mk, hmk⟩ := markAfter_shape s' s m sp ch answer closed n₀
  rw [hmk]; exact ⟨h.holes, h.stored, h.all⟩

theorem storeOk_commitIn {s : HStore} (h : StoreOk s) (m : Nat → List Space) (sp : Space) (ch : Bool)
    {page : List Nat} (hp : page.Nodup) (htop : ∀ i ∈ page, i ≤ topId) (gone answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) (hc1 : page.filter (fun i => !s.stored.contains i) ≠ [] → closed.1 ≤ topId + 1) :
    StoreOk (commitStoreIn m sp ch s page gone answer closed n₀) := by
  have h1 := storeOk_storePageIn h m sp hp htop closed hc1
  unfold commitStoreIn
  dsimp only
  refine storeOk_markAfter (storeOk_closeFillIn ?_ _ _ _ _ _) _ _ _ _ _ _
  exact ⟨h1.holes, h1.stored.sublist List.filter_sublist, h1.all⟩

theorem storeOk_staleIn {s : HStore} (h : StoreOk s) (m : Nat → List Space) (sp : Space) (ch : Bool)
    {page : List Nat} (hp : page.Nodup) (htop : ∀ i ∈ page, i ≤ topId) (ids answer : List Nat) (closed : Nat × Nat)
    (n₀ : Nat) (hc1 : page.filter (fun i => !s.stored.contains i) ≠ [] → closed.1 ≤ topId + 1) :
    StoreOk (staleStoreIn m sp ch s page ids answer closed n₀) := by
  have h1 := storeOk_storePageIn h m sp hp htop closed hc1
  unfold staleStoreIn
  dsimp only
  refine storeOk_markAfter (storeOk_closeFillIn ?_ _ _ _ _ _) _ _ _ _ _ _
  exact ⟨h1.holes, h1.stored, h1.all⟩

theorem storeOk_fillToTop (w : HistoryWorld) (r : PageRec) (page : List Nat) {s : HStore} (h : StoreOk s) :
    StoreOk (w.fillToTop r page s) := by
  rcases fillToTop_cases w r page s with he | ⟨n, _, he⟩
  · rw [he]; exact h
  · rw [he]
    obtain ⟨a, ha⟩ := raiseTo_eq (s.copyMainHoles (s.anchor + 1) n) page
    refine StoreOk.mk2 (allWell_raiseTo (allWell_copyMainHoles h.all _ _) page) ?_
    rw [ha]; exact (copyMainHoles_mainEq s _ _).stored ▸ h.stored

theorem storeOk_set {w : HistoryWorld} (h : HolesOk w) (p : Nat) {st : HStore} (hst : StoreOk st) (q : Nat) :
    StoreOk ((w.setStore p st).store q) := by
  rw [store_setStore]; split
  · exact hst
  · exact h.store q

theorem setRecord_ids {w : HistoryWorld} (h : ∀ r ∈ w.answered, r.ids.Nodup) {r' : PageRec} (hr : r'.ids.Nodup) :
    ∀ r ∈ (w.setRecord r').answered, r.ids.Nodup := by
  intro r hr'
  simp only [HistoryWorld.setRecord, List.mem_map] at hr'
  obtain ⟨q, hq, rfl⟩ := hr'
  split
  · exact hr
  · exact h q hq

theorem setRecord_idsTop {w : HistoryWorld} (h : ∀ r ∈ w.answered, ∀ i ∈ r.ids, i ≤ topId) {r' : PageRec}
    (hr : ∀ i ∈ r'.ids, i ≤ topId) : ∀ r ∈ (w.setRecord r').answered, ∀ i ∈ r.ids, i ≤ topId := by
  intro r hr'
  simp only [HistoryWorld.setRecord, List.mem_map] at hr'
  obtain ⟨q, hq, rfl⟩ := hr'
  split
  · exact hr
  · exact h q hq

theorem HolesOk.perform {w : HistoryWorld} (h : HolesOk w) (e : History.Effect Token) : HolesOk (w.performEffect e) := by
  cases e with
  | send => exact ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
  | startTimer => exact ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
  | cancel => exact ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      have hrm := (record?_mem hc).1
      exact ⟨h.holes, h.stored, setRecord_ids h.ids (h.ids r hrm), setRecord_idsTop h.idsTop (h.idsTop r hrm),
        h.spaces, setRecord_recSpaces h.recSpaces (h.recSpaces r hrm)⟩
    · exact ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      have hrm := (record?_mem hc).1
      exact ⟨h.holes, h.stored, setRecord_ids h.ids (h.ids r hrm), setRecord_idsTop h.idsTop (h.idsTop r hrm),
        h.spaces, setRecord_recSpaces h.recSpaces (h.recSpaces r hrm)⟩
    · exact ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
  | commit t plan =>
    simp only [HistoryWorld.performEffect]
    unfold HistoryWorld.commit
    split
    · exact ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      have hrm := (record?_mem hc).1
      dsimp only
      have hfa : ∀ q ∈ w.answered.filter (·.token != r.token), q.ids.Nodup := fun q hq =>
        h.ids q (List.mem_filter.mp hq).1
      have hft : ∀ q ∈ w.answered.filter (·.token != r.token), ∀ i ∈ q.ids, i ≤ topId := fun q hq =>
        h.idsTop q (List.mem_filter.mp hq).1
      have hfr : ∀ q ∈ w.answered.filter (·.token != r.token), ∀ i ∈ q.ids, q.entry.sp ∈ w.spacesOf i :=
        fun q hq => h.recSpaces q (List.mem_filter.mp hq).1
      have hpn := (h.ids r hrm).sublist (List.filter_sublist (p := fun i => !w.deleted.contains (r.entry.key.peer, i)))
      have hpt : ∀ i ∈ r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)), i ≤ topId :=
        fun i hi' => h.idsTop r hrm i (List.mem_filter.mp hi').1
      split
      · split
        · exact ⟨h.holes, h.stored, hfa, hft, h.spaces, hfr⟩
        · refine HolesOk.of (fun q => ?_) hfa hft hfr
          exact storeOk_set h _ (storeOk_raised (storeOk_validateStoreAll (h.store _) _ hpn hpt _ _)) q
      split
      · split
        · rename_i hok
          obtain ⟨_, _, _, _, _, _, hfrom⟩ := staleCloseOk_facts hok
          refine HolesOk.of (fun q => ?_) hfa hft hfr
          refine storeOk_set h _ (storeOk_raised (storeOk_fillToTop _ _ _ (storeOk_staleIn (h.store _) _ _ _ hpn hpt
            _ _ _ _ fun hne => ?_))) q
          obtain ⟨j, hj⟩ := List.exists_mem_of_ne_nil _ hne
          have hjr := (List.mem_filter.mp (List.mem_filter.mp hj).1).1
          have := hfrom j hjr
          have := h.idsTop r hrm j hjr
          omega
        · exact ⟨h.holes, h.stored, hfa, hft, h.spaces, hfr⟩
      · split
        · rename_i hok
          have hb : plan.closed.1 ≤ topId + 1 := by
            simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hok
            obtain ⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, hcl⟩, _⟩, hbd⟩ := hok
            unfold topId; omega
          refine HolesOk.of (fun q => ?_) hfa hft hfr
          exact storeOk_set h _ (storeOk_raised (storeOk_fillToTop _ _ _ (storeOk_commitIn (h.store _) _ _ _ hpn hpt
            _ _ _ _ fun _ => hb))) q
        · exact ⟨h.holes, h.stored, hfa, hft, h.spaces, hfr⟩

/-- A confirming chat's account reset keeps every store's holes ranges inside `[1, topId]` and its ids once. -/
theorem storeOk_accountReset {s : HStore} (h : StoreOk s) (m : Nat → List Space) {S : List Nat}
    (htopS : ∀ i ∈ S, i ≤ topId) : StoreOk (accountResetStoreAll m s S) := by
  unfold accountResetStoreAll
  dsimp only
  generalize hB0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } :
    HStore) = B0
  have b0 : StoreOk B0 := by
    rw [← hB0]
    have hm : ∀ x ∈ s.holes ++ uncovered s.holes 1 topId, WellHole x := fun x hx => by
      rcases List.mem_append.mp hx with hx | hx
      · exact h.holes x hx
      · exact wellHole_uncovered _ (Nat.le_refl _) (Nat.le_refl _) x hx
    exact ⟨hm, h.stored, allWell_of_main h.all rfl hm⟩
  generalize hA0 : B0.addOthersEvery 1 topId = A0
  have a0 : StoreOk A0 := by
    rw [← hA0]
    exact StoreOk.mk2 (allWell_addOthersEvery b0.all (Nat.le_refl _) (Nat.le_refl _))
      (by rw [(addOthersEvery_mainEq _ _ _).stored]; exact b0.stored)
  split
  · rename_i t ht
    have htt : t ≤ topId := htopS t (listMax_mem ht)
    generalize hA1 : (if A0.stored.contains t = true then A0 else A0.storeOutAll m t) = A1
    have a1 : StoreOk A1 := by
      rw [← hA1]; split
      · exact a0
      · rename_i hc; exact storeOk_storeOutAll a0 m htt (by simpa using hc)
    have hm : ∀ x ∈ subtractRange A1.holes t topId, WellHole x := wellHole_subtract a1.holes t topId
    refine StoreOk.mk2 (allWell_removeTags (allWell_of_main a1.all (by rfl) hm) t topId) ?_
    rw [(removeTags_mainEq _ _ _).stored]
    exact a1.stored.filter _
  · exact a0

/-- A dialog top keeps every store's holes ranges inside `[1, topId]` and its ids once. -/
theorem storeOk_accountResetPastNoTop {s : HStore} (h : StoreOk s) : StoreOk (accountResetPastNoTopAll s) := by
  unfold accountResetPastNoTopAll
  dsimp only
  generalize hB0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore) = B0
  have b0 : StoreOk B0 := by
    rw [← hB0]
    have hm : ∀ x ∈ s.holes ++ uncovered s.holes 1 topId, WellHole x := fun x hx => by
      rcases List.mem_append.mp hx with hx | hx
      · exact h.holes x hx
      · exact wellHole_uncovered _ (Nat.le_refl _) (Nat.le_refl _) x hx
    exact ⟨hm, h.stored, allWell_of_main h.all rfl hm⟩
  generalize hA0 : B0.addOthersEvery 1 topId = A0
  have a0 : StoreOk A0 := by
    rw [← hA0]
    exact StoreOk.mk2 (allWell_addOthersEvery b0.all (Nat.le_refl _) (Nat.le_refl _))
      (by rw [(addOthersEvery_mainEq _ _ _).stored]; exact b0.stored)
  exact ⟨a0.holes, a0.stored, a0.all⟩

theorem storeOk_accountResetPast {s : HStore} (h : StoreOk s) (m : Nat → List Space) {top : Nat}
    (htop : top ≤ topId) : StoreOk (accountResetPastStoreAll m s top) := by
  unfold accountResetPastStoreAll
  dsimp only
  generalize hB0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore) = B0
  have b0 : StoreOk B0 := by
    rw [← hB0]
    have hm : ∀ x ∈ s.holes ++ uncovered s.holes 1 topId, WellHole x := fun x hx => by
      rcases List.mem_append.mp hx with hx | hx
      · exact h.holes x hx
      · exact wellHole_uncovered _ (Nat.le_refl _) (Nat.le_refl _) x hx
    exact ⟨hm, h.stored, allWell_of_main h.all rfl hm⟩
  generalize hA0 : B0.addOthersEvery 1 topId = A0
  have a0 : StoreOk A0 := by
    rw [← hA0]
    exact StoreOk.mk2 (allWell_addOthersEvery b0.all (Nat.le_refl _) (Nat.le_refl _))
      (by rw [(addOthersEvery_mainEq _ _ _).stored]; exact b0.stored)
  generalize hA1 : (if A0.stored.contains top = true then A0 else A0.storeOutAll m top) = A1
  have a1 : StoreOk A1 := by
    rw [← hA1]; split
    · exact a0
    · rename_i hc; exact storeOk_storeOutAll a0 m htop (by simpa using hc)
  exact ⟨a1.holes, a1.stored, a1.all⟩

/-- A channel's account reset's hole (`channelResetHoles`) keeps the store's holes inside `[1, topId]` and its ids
once. -/
theorem storeOk_channelResetHoles {s : HStore} (h : StoreOk s) : StoreOk (channelResetHoles s) := by
  unfold channelResetHoles
  generalize hB0 : ({ s with holes := s.holes ++ uncovered s.holes 1 topId } : HStore) = B0
  have b0 : StoreOk B0 := by
    rw [← hB0]
    have hm : ∀ x ∈ s.holes ++ uncovered s.holes 1 topId, WellHole x := fun x hx => by
      rcases List.mem_append.mp hx with hx | hx
      · exact h.holes x hx
      · exact wellHole_uncovered _ (Nat.le_refl _) (Nat.le_refl _) x hx
    exact ⟨hm, h.stored, allWell_of_main h.all rfl hm⟩
  exact StoreOk.mk2 (allWell_addOthersEvery b0.all (Nat.le_refl _) (Nat.le_refl _))
    (by rw [(addOthersEvery_mainEq _ _ _).stored]; exact b0.stored)

/-- The answer's top stored and the holes above it cleared (`chTopClear`) keep the same. -/
theorem storeOk_chTopClear {s0 : HStore} (h : StoreOk s0) (m : Nat → List Space) (c : Bool) {top : Nat}
    (htop : top ≤ topId) : StoreOk (chTopClear m s0 c top) := by
  unfold chTopClear
  generalize hA1 : channelResetTop m s0 top = A1
  have a1 : StoreOk A1 := by
    rw [← hA1]; unfold channelResetTop; split
    · exact h
    · rename_i hc; exact storeOk_storeOutAll h m htop (by simpa using hc)
  have c1 : StoreOk (A1.clearAboveIf c top) := by
    have hm : ∀ x ∈ (A1.clearAboveIf c top).holes, WellHole x :=
      (mainOk_clearAboveIf ⟨a1.holes, a1.stored⟩ _ top).1
    have hsh : (A1.clearAboveIf c top).spaceHoles = A1.spaceHoles := by
      unfold HStore.clearAboveIf; split
      · unfold HStore.clearAbove; split <;> rfl
      · rfl
    exact ⟨hm, by rw [clearAboveIf_stored]; exact a1.stored, allWell_of_main a1.all hsh hm⟩
  unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
  split
  · split
    · exact StoreOk.mk2 (allWell_removeTags c1.all _ _) (by rw [(removeTags_mainEq _ _ _).stored]; exact c1.stored)
    · exact c1
  · exact c1

/-- A channel's account reset (`channelResetStoreAll`), every way, keeps the same: its anchor, owed and unverified ids
change nothing of it. -/
theorem storeOk_channelReset {s : HStore} (h : StoreOk s) (m : Nat → List Space) {server : List Nat}
    {how : ChannelResetHow} (hcond : ChannelResetCond server s how) (hserver : ∀ i ∈ server, i ≤ topId) :
    StoreOk (channelResetStoreAll m s how) := by
  have h0 := storeOk_channelResetHoles h
  cases how with
  | unlisted => rw [channelResetStoreAll_unlisted]; exact h0
  | dropAnchor => rw [channelResetStoreAll_dropAnchor]; exact ⟨h0.holes, h0.stored, h0.all⟩
  | past top =>
    obtain ⟨htop, _⟩ := hcond
    rw [channelResetStoreAll_past]; exact storeOk_chTopClear h0 m _ (hserver top htop)
  | atAnswer top =>
    obtain ⟨htop, _⟩ := hcond
    rw [channelResetStoreAll_atAnswer]
    have b := storeOk_chTopClear h0 m true (hserver top htop)
    split
    · exact ⟨b.holes, b.stored, b.all⟩
    · exact b
  | ahead top =>
    obtain ⟨htop, _⟩ := hcond
    rw [channelResetStoreAll_ahead]
    have b := storeOk_chTopClear h0 m true (hserver top htop)
    exact ⟨b.holes, b.stored, b.all⟩
  | fresh top =>
    obtain ⟨htop, _⟩ := hcond
    rw [channelResetStoreAll_fresh]
    have b := storeOk_chTopClear h0 m true (hserver top htop)
    exact ⟨b.holes, b.stored, b.all⟩

theorem storeOk_dialogTopAll {s : HStore} (h : StoreOk s) (m : Nat → List Space) (cf : Bool) {top : Nat}
    (htop : top ≤ topId) : StoreOk (s.dialogTopAll m cf top) := by
  unfold HStore.dialogTopAll
  dsimp only
  generalize hA1 : (if s.stored.contains top = true then s else s.storeOutAll m top) = A1
  have a1 : StoreOk A1 := by
    rw [← hA1]; split
    · exact h
    · rename_i hc; exact storeOk_storeOutAll h m htop (by simpa using hc)
  generalize hA2 : (A1.clearAboveIf (s.clearsAbove top) top).clearTagsAboveIf (s.clearsAbove top) top = A2
  have a2 : StoreOk A2 := by
    rw [← hA2]
    have c1 : StoreOk (A1.clearAboveIf (s.clearsAbove top) top) := by
      have hm : ∀ x ∈ (A1.clearAboveIf (s.clearsAbove top) top).holes, WellHole x :=
        (mainOk_clearAboveIf ⟨a1.holes, a1.stored⟩ _ top).1
      have hsh : (A1.clearAboveIf (s.clearsAbove top) top).spaceHoles = A1.spaceHoles := by
        unfold HStore.clearAboveIf; split
        · unfold HStore.clearAbove; split <;> rfl
        · rfl
      exact ⟨hm, by rw [clearAboveIf_stored]; exact a1.stored, allWell_of_main a1.all hsh hm⟩
    unfold HStore.clearTagsAboveIf HStore.clearTagsAbove
    split
    · split
      · exact StoreOk.mk2 (allWell_removeTags c1.all _ _) (by rw [(removeTags_mainEq _ _ _).stored]; exact c1.stored)
      · exact c1
    · exact c1
  generalize hA3 : (if cf = true then
      match listMin (A2.stored.filter (top < ·)) with
      | some lo => ({ A2 with holes := A2.holes ++ uncovered A2.holes lo topId } : HStore).addAllIn tagSpaces lo topId
      | none => A2
    else A2) = A3
  have a3 : StoreOk A3 := by
    rw [← hA3]; split
    · split
      · rename_i lo hlo
        have hlo1 : 1 ≤ lo := by
          have := (List.mem_filter.mp (listMin_mem hlo)).2
          simp only [decide_eq_true_eq] at this; omega
        have hm : ∀ x ∈ A2.holes ++ uncovered A2.holes lo topId, WellHole x := fun x hx => by
          rcases List.mem_append.mp hx with hx | hx
          · exact a2.holes x hx
          · exact wellHole_uncovered _ hlo1 (Nat.le_refl _) x hx
        exact StoreOk.mk2 (allWell_addAllIn (allWell_of_main a2.all (by rfl) hm) _ hlo1 (Nat.le_refl _))
          (by rw [(addAllIn_mainEq _ tagSpaces_ne _ _).stored]; exact a2.stored)
      · exact a2
    · exact a2
  split
  · exact a3
  · split
    · exact a3
    · have hm : ∀ x ∈ A3.holes ++ uncovered A3.holes 1 (top - 1), WellHole x := fun x hx => by
        rcases List.mem_append.mp hx with hx | hx
        · exact a3.holes x hx
        · exact wellHole_uncovered _ (Nat.le_refl _) (by omega) x hx
      have a4 : StoreOk (({ A3 with holes := A3.holes ++ uncovered A3.holes 1 (top - 1) } : HStore).addOthersEvery 1
          (top - 1)) :=
        StoreOk.mk2 (allWell_addOthersEvery (allWell_of_main
          (t := ({ A3 with holes := A3.holes ++ uncovered A3.holes 1 (top - 1) } : HStore)) a3.all (by rfl) hm)
          (Nat.le_refl _) (show top - 1 ≤ topId by omega)) (by rw [(addOthersEvery_mainEq _ _ _).stored]; exact a3.stored)
      exact ⟨a4.holes, a4.stored, allWell_of_main a4.all (by rfl) a4.holes⟩

theorem HolesOk.next {w w' : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) {c : HChoice}
    (hn : w.next c = some w') : HolesOk w' := by
  have hw : ∀ {v : HistoryWorld} (p : Nat) (X : HStore), v.stores = (w.writeStore p X).stores →
      v.answered = w.answered → StoreOk X → (hsp : v.spaces = w.spaces := by first | rfl | simp) → HolesOk v :=
      fun {v} p X hs ha hX hsp => by
    refine HolesOk.of (fun q => ?_) (by rw [ha]; exact h.ids) (by rw [ha]; exact h.idsTop)
      (fun r hr i hi' => by rw [ha] at hr; rw [spacesOf_congr hsp]; exact h.recSpaces r hr i hi')
    have : v.store q = (w.setStore p X.raised).store q := by simp [HistoryWorld.store, hs, HistoryWorld.writeStore]
    rw [this]; exact storeOk_set h p (storeOk_raised hX) q
  have hset : ∀ {v : HistoryWorld} (p : Nat) (X : HStore), v.stores = (w.setStore p X).stores →
      v.answered = w.answered → StoreOk X → (hsp : v.spaces = w.spaces := by first | rfl | simp) → HolesOk v :=
      fun {v} p X hs ha hX hsp => by
    refine HolesOk.of (fun q => ?_) (by rw [ha]; exact h.ids) (by rw [ha]; exact h.idsTop)
      (fun r hr i hi' => by rw [ha] at hr; rw [spacesOf_congr hsp]; exact h.recSpaces r hr i hi')
    have : v.store q = (w.setStore p X).store q := by simp [HistoryWorld.store, hs]
    rw [this]; exact storeOk_set h p hX q
  have same : ∀ {v : HistoryWorld}, v.stores = w.stores → v.answered = w.answered →
      (hsp : v.spaces = w.spaces := by first | rfl | simp) → HolesOk v := fun {v} hs ha hsp => by
    have hst : ∀ p, v.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
    exact ⟨fun p => by rw [hst]; exact h.holes p, fun p => by rw [hst]; exact h.stored p,
      by rw [ha]; exact h.ids, by rw [ha]; exact h.idsTop, fun p => by rw [hst]; exact h.spaces p,
      fun r hr i hi' => by rw [ha] at hr; rw [spacesOf_congr hsp]; exact h.recSpaces r hr i hi'⟩
  have hfeed : ∀ (v : HistoryWorld) (x : History.Input Token), v.stores = w.stores → v.answered = w.answered →
      v.spaces = w.spaces → HolesOk (v.feed x) := fun v x hs ha hsp => by
    unfold HistoryWorld.feed; split
    · exact same hs ha hsp
    · exact same hs ha hsp
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact (⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩ : HolesOk { w with effects := w.effects.eraseIdx i }).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, _, rfl⟩ := hn
    refine ⟨h.holes, h.stored, fun r hr => ?_, fun r hr => ?_, h.spaces, fun r hr => ?_⟩
    · simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact h.ids r hr
      · exact nodup_of_sorted (pageOf_sorted ((hi.serverIds _).1.filter _) _ _)
    · simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact h.idsTop r hr
      · exact fun i hi' => hao.serverTop _ i (List.mem_filter.mp (pageOf_sub hi')).1
    · simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact h.recSpaces r hr
      · intro i hi'
        have := (List.mem_filter.mp (pageOf_sub hi')).2
        show entry.sp ∈ w.spacesOf i
        simpa using this
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact same rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases hr : content.bind w.record? with
    | none => simp only [hr]; exact same rfl rfl
    | some r =>
      simp only [hr, Option.map_some, Option.getD_some]
      have hrm := (record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)).1
      exact ⟨h.holes, h.stored, setRecord_ids h.ids (h.ids r hrm), setRecord_idsTop h.idsTop (h.idsTop r hrm),
        h.spaces, setRecord_recSpaces h.recSpaces (h.recSpaces r hrm)⟩
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact same rfl rfl
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact hfeed _ x rfl rfl rfl
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact same rfl rfl
  | want peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact hfeed _ _ rfl rfl rfl
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ rfl rfl rfl
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact hfeed _ _ rfl rfl rfl
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ rfl rfl rfl
  | viewOn peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact same rfl rfl
  | viewOff peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact same rfl rfl
    · cases hn
  | link peer sp id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
      · cases hn; exact hfeed _ _ rfl rfl rfl
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ rfl rfl rfl
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · rename_i htop
      split at hn
      · cases hn
        refine hw peer _ rfl rfl (storeOk_deliverAll (h.store peer) _ (by simp) (fun i hi' => ?_))
        simp at hi'; subst hi'; simpa using htop
      · cases hn
        exact hset peer _ rfl rfl ⟨(h.store peer).holes, h.stored peer, h.spaces peer⟩
    · cases hn
  | newMessages peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · rename_i htop
      split at hn
      · cases hn
        refine hw peer _ rfl rfl (storeOk_deliverAll (h.store peer) _ (List.nodup_range' 1) (fun i hi' => ?_))
        simp at hi' htop; omega
      · cases hn
        exact hset peer _ rfl rfl ⟨(h.store peer).holes, h.stored peer, h.spaces peer⟩
    · cases hn
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      exact hw peer _ rfl rfl ⟨(h.store peer).holes, (h.stored peer).sublist List.filter_sublist, h.spaces peer⟩
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
      have h1 := hcond.1.1.1
      have h2 := hcond.1.1.2
      exact hw peer _ rfl rfl (storeOk_gappedAll (h.store peer) _ _ w.nextId (by split <;> omega)
        (by split <;> omega) hcond.1.2)
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      exact hset peer _ rfl rfl ⟨(h.store peer).holes, h.stored peer, h.spaces peer⟩
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not,
        decide_eq_true_eq] at hcond
      exact hw peer _ rfl rfl (storeOk_storeOutAll (h.store peer) _ (hao.serverTop peer id hcond.1) hcond.2)
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      have hcm := (chat?_mem hc).1
      refine hw peer _ rfl rfl (storeOk_tooLongStoreAll (h.store peer) _ ((hi.sorted c hcm).filter _) fun i hi' => ?_)
      exact (hao.chat c hcm).top i (List.mem_filter.mp hi').1
    · cases hn
      have hcm := (chat?_mem hc).1
      exact hw peer _ rfl rfl (storeOk_accountReset (h.store peer) _ fun i hi' =>
        (hao.chat c hcm).top i (List.mem_filter.mp hi').1)
  | resetPastNoTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      exact hw peer _ rfl rfl (storeOk_accountResetPastNoTop (h.store peer))
    · cases hn
  | resetPast peer top =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      have hcm := (chat?_mem hc).1
      obtain ⟨_, htop, _⟩ := resetPast_cond hcond
      exact hw peer _ rfl rfl (storeOk_accountResetPast (h.store peer) _ ((hao.chat c hcm).top top htop))
    · cases hn
  | channelReset peer how =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      have hcm := (chat?_mem hc).1
      obtain ⟨_, hen⟩ : c.reconciles = false ∧ channelResetEnabled c.server (w.store peer) how = true := by
        simpa using hcond
      exact hw peer _ rfl rfl (storeOk_channelReset (h.store peer) _ (channelReset_cond hen)
        fun i hi' => (hao.chat c hcm).top i hi')
    · cases hn
  | dialogTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
    obtain ⟨c, hc, top, htop, rfl⟩ := hn
    have hcm := (chat?_mem hc).1
    exact hw peer _ rfl rfl (storeOk_dialogTopAll (h.store peer) _ _ ((hao.chat c hcm).top top (listMax_mem htop)))
  | deliverOwed peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
    · rename_i b rest hbr
      cases hn
      have hsorted := hao.sorted peer
      rw [hbr] at hsorted
      refine hw peer _ rfl rfl (storeOk_deliverAll (s := { w.store peer with behind := (b :: rest).drop (more + 1) })
        ⟨(h.store peer).holes, (h.store peer).stored, (h.store peer).all⟩ _
        (nodup_of_sorted ((hsorted.sublist (List.take_sublist _ _)).filter _)) (fun i hi' => ?_))
      exact (hao.bound peer i (by rw [hbr]; exact (List.take_sublist _ _).subset (List.mem_filter.mp hi').1)).2

theorem holesOk_always {w : HistoryWorld} (h : HReachable w) : HolesOk w := by
  induction h with
  | initial chats nextId _ _ _ =>
    refine ⟨fun p x hx => ?_, fun p => by simp [HistoryWorld.store], fun r hr => by simp at hr,
      fun r hr => by simp at hr, fun p sp x hx => ?_, fun r hr => by simp at hr⟩
    · simp [HistoryWorld.store] at hx; subst hx; unfold WellHole; decide
    · simp [HistoryWorld.store, HStore.holesIn] at hx
      subst hx; unfold WellHole; decide
  | step hr hs ih => exact ih.next (hInvAll_always hr).1 (hInvAll_always hr).2.2 hs
  | kill _ ih => exact ⟨ih.holes, ih.stored, fun r hr => by simp [HistoryWorld.killed] at hr,
      fun r hr => by simp [HistoryWorld.killed] at hr, ih.spaces, fun r hr => by simp [HistoryWorld.killed] at hr⟩
  | launch _ _ ih => exact ⟨ih.holes, ih.stored, ih.ids, ih.idsTop, ih.spaces, ih.recSpaces⟩

/-! ### The viewed spaces' held ids (`hV`, the measure's last part) -/

/-- The ids in `[0, topId]` a store holds under a hole of space `sp`. -/
def holeCount (s : HStore) (sp : Space) : Nat := ((List.range (topId + 1)).filter fun i => s.inHoleIn sp i).length

/-- The viewed spaces' held ids, summed (Task 3: the measure's last part). -/
def hV (w : HistoryWorld) : Nat := (w.viewing.map fun v => holeCount (w.store v.1) v.2).sum

theorem feed_stores (w : HistoryWorld) (x : History.Input Token) : (w.feed x).stores = w.stores ∧
    (w.feed x).viewing = w.viewing := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl⟩

theorem store_of_stores {w w' : HistoryWorld} (h : w'.stores = w.stores) (p : Nat) : w'.store p = w.store p := by
  simp [HistoryWorld.store, h]

/-! ### The measure: what is stale, the chats that owe, the server's ids no store holds, the viewed holes

No quiescent step raises it, compared lexicographically: only a stale commit stores an id a gap may have dropped (and it
uses up its record), only the channel's difference delivering what a chat owes adds R1's hole below its batch (and the
chat owes nothing after), a fill's hole below its page and a revalidation's R2 hole come only with a server id stored
above them, and a commit deletes only ids the server has not. A token's records count once, by its first record. -/

/-- The distinct ids of a list. -/
def dd : List Nat → List Nat
  | [] => []
  | x :: l => if x ∈ dd l then dd l else x :: dd l

theorem mem_dd : ∀ {l : List Nat} {x : Nat}, x ∈ dd l ↔ x ∈ l
  | [], x => by simp [dd]
  | y :: l, x => by
    unfold dd
    split
    · rename_i h
      rw [mem_dd, List.mem_cons]
      constructor
      · exact Or.inr
      · rintro (rfl | h')
        · exact mem_dd.mp h
        · exact h'
    · rw [List.mem_cons, List.mem_cons, mem_dd]

theorem nodup_dd : ∀ l : List Nat, (dd l).Nodup
  | [] => by simp [dd]
  | y :: l => by
    unfold dd
    split
    · exact nodup_dd l
    · rename_i h; exact List.nodup_cons.mpr ⟨h, nodup_dd l⟩

theorem dd_le {A B : List Nat} (h : ∀ x ∈ A, x ∈ B) : (dd A).length ≤ (dd B).length :=
  (nodup_dd A).length_le_of_subset fun x hx => mem_dd.mpr (h x (mem_dd.mp hx))

theorem dd_lt {A B : List Nat} (h : ∀ x ∈ A, x ∈ B) {y : Nat} (hy : y ∈ B) (hya : y ∉ A) :
    (dd A).length < (dd B).length := by
  have hsub : dd A ⊆ (dd B).erase y := fun x hx => by
    have hxa := mem_dd.mp hx
    have hne : x ≠ y := fun e => hya (e ▸ hxa)
    exact (List.mem_erase_of_ne hne).mpr (mem_dd.mpr (h x hxa))
  have h1 := (nodup_dd A).length_le_of_subset hsub
  rw [List.length_erase_of_mem (mem_dd.mpr hy)] at h1
  have := List.length_pos_of_mem (mem_dd.mpr hy)
  omega

theorem dd_le_succ {A B : List Nat} {y : Nat} (h : ∀ x ∈ A, x ∈ B ∨ x = y) :
    (dd A).length ≤ (dd B).length + 1 := by
  have := (nodup_dd A).length_le_of_subset (l₂ := y :: dd B) fun x hx => by
    rcases h x (mem_dd.mp hx) with h' | h'
    · exact List.mem_cons_of_mem _ (mem_dd.mpr h')
    · rw [h']; exact List.mem_cons_self ..
  simpa using this

/-- A token's first record. -/
def firstRec (rs : List PageRec) (n : Nat) : Option PageRec := rs.find? fun q => q.token.n == n

/-- The tokens whose first record is stale (sent under other gaps than `g`). -/
def staleSet (g : Nat) (rs : List PageRec) : List Nat :=
  (rs.map (·.token.n)).filter fun n => (firstRec rs n).any (·.gaps != g)

theorem mem_staleSet {g : Nat} {rs : List PageRec} {x : Nat} :
    x ∈ staleSet g rs ↔ (firstRec rs x).any (·.gaps != g) = true := by
  simp only [staleSet, List.mem_filter, List.mem_map]
  constructor
  · exact fun h => h.2
  · intro h
    refine ⟨?_, h⟩
    cases hf : firstRec rs x with
    | none => rw [hf] at h; cases h
    | some r =>
      have := List.find?_some hf
      exact ⟨r, List.mem_of_find?_eq_some hf, by simpa using this⟩

/-- How many of a list's records are stale, a token counting once. -/
def staleRecN (g : Nat) (rs : List PageRec) : Nat := (dd (staleSet g rs)).length

/-- Replacing a token's records by a copy of its first record (`setRecord`) keeps the count. -/
theorem staleRecN_setRecord {g : Nat} {rs : List PageRec} {r r' : PageRec} (hr : firstRec rs r.token.n = some r)
    (ht : r'.token = r.token) (hg : r'.gaps = r.gaps) :
    staleRecN g (rs.map fun q => if q.token == r.token then r' else q) = staleRecN g rs := by
  rw [← ht]
  have key : ∀ x, firstRec (rs.map fun q => if q.token == r'.token then r' else q) x =
      (firstRec rs x).map fun q => if q.token == r'.token then r' else q := by
    intro x
    simp only [firstRec, List.find?_map]
    have hp : ((fun q : PageRec => q.token.n == x) ∘ fun q => if q.token == r'.token then r' else q) =
        fun q => q.token.n == x := by
      funext q
      simp only [Function.comp]
      split
      · rename_i hq; simp only [beq_iff_eq] at hq; rw [← hq]
      · rfl
    rw [hp]
  have hmem : ∀ x, x ∈ staleSet g (rs.map fun q => if q.token == r'.token then r' else q) ↔ x ∈ staleSet g rs := by
    intro x
    rw [mem_staleSet, mem_staleSet, key]
    cases hf : firstRec rs x with
    | none => rfl
    | some q =>
      simp only [Option.map_some, Option.any_some]
      split
      · rename_i hq
        simp only [beq_iff_eq] at hq
        have hqt : q.token.n = x := by have := List.find?_some hf; simpa using this
        have hrx : r.token.n = x := by rw [← hqt, hq, ht]
        rw [hrx, hf] at hr
        simp only [Option.some.injEq] at hr
        rw [hg, hr]
      · rfl
  exact Nat.le_antisymm (dd_le fun x hx => (hmem x).mp hx) (dd_le fun x hx => (hmem x).mpr hx)

/-- After a token's records are filtered out, another token's first record is what it was. -/
theorem firstRec_filter {rs : List PageRec} {c : Token} {x : Nat} (hx : x ≠ c.n) :
    firstRec (rs.filter (·.token != c)) x = firstRec rs x := by
  simp only [firstRec, List.find?_filter]
  congr 1
  funext a
  by_cases ha : a.token.n = x
  · have hac : a.token ≠ c := fun e => hx (by rw [← ha, e])
    simp [ha, hac]
  · simp [ha]

theorem firstRec_filter_self (rs : List PageRec) (c : Token) : firstRec (rs.filter (·.token != c)) c.n = none := by
  simp only [firstRec, List.find?_eq_none, List.mem_filter, bne_iff_ne, ne_eq, beq_iff_eq]
  intro a ⟨_, hac⟩ hn
  exact hac (token_ext hn)

/-- A commit's filter takes a token's records away: never more, and one fewer when its first record is stale. -/
theorem staleRecN_filter_le (g : Nat) (rs : List PageRec) (c : Token) :
    staleRecN g (rs.filter (·.token != c)) ≤ staleRecN g rs := by
  refine dd_le fun x hx => ?_
  rw [mem_staleSet] at hx ⊢
  by_cases hxc : x = c.n
  · rw [hxc, firstRec_filter_self] at hx; cases hx
  · rwa [firstRec_filter hxc] at hx

theorem staleRecN_filter_lt {g : Nat} {rs : List PageRec} {r : PageRec} (hr : firstRec rs r.token.n = some r)
    (hs : r.gaps ≠ g) : staleRecN g (rs.filter (·.token != r.token)) < staleRecN g rs := by
  refine dd_lt (y := r.token.n) (fun x hx => ?_) ?_ ?_
  · rw [mem_staleSet] at hx ⊢
    by_cases hxc : x = r.token.n
    · rw [hxc, firstRec_filter_self] at hx; cases hx
    · rwa [firstRec_filter hxc] at hx
  · rw [mem_staleSet, hr]; simpa using hs
  · rw [mem_staleSet, firstRec_filter_self]; simp

/-- Appending a record adds at most its own token. -/
theorem staleRecN_append (g : Nat) (rs : List PageRec) (r : PageRec) :
    staleRecN g (rs ++ [r]) ≤ staleRecN g rs + (if r.gaps != g then 1 else 0) := by
  have key : ∀ x ∈ staleSet g (rs ++ [r]), x ∈ staleSet g rs ∨ (x = r.token.n ∧ r.gaps ≠ g) := by
    intro x hx
    rw [mem_staleSet] at hx
    simp only [firstRec, List.find?_append] at hx
    cases hf : rs.find? (fun q => q.token.n == x) with
    | some q =>
      rw [hf] at hx
      left; rw [mem_staleSet]; simp only [firstRec, hf]; simpa using hx
    | none =>
      rw [hf] at hx
      simp only [Option.none_or, List.find?_cons, List.find?_nil] at hx
      split at hx
      · rename_i hrx
        right; simp only [beq_iff_eq] at hrx
        exact ⟨hrx.symm, by simpa using hx⟩
      · cases hx
  split
  · rename_i hs
    exact dd_le_succ fun x hx => (key x hx).imp id (fun h => h.1)
  · rename_i hs
    have := dd_le (A := staleSet g (rs ++ [r])) (B := staleSet g rs) fun x hx => by
      rcases key x hx with h | h
      · exact h
      · simp at hs; exact absurd hs h.2
    exact Nat.le_trans this (Nat.le_add_right _ _)

/-- Erasing one element of a list takes it from the filter's count. -/
theorem filter_eraseIdx_length {α : Type} (p : α → Bool) (l : List α) (i : Nat) (hi : i < l.length) :
    ((l.eraseIdx i).filter p).length + (if p l[i] then 1 else 0) = (l.filter p).length := by
  have hsplit : l = l.take i ++ l[i] :: l.drop (i + 1) := by simp
  rw [List.eraseIdx_eq_take_drop_succ]
  conv => rhs; rw [hsplit]
  simp only [List.filter_append, List.length_append, List.filter_cons]
  split <;> simp <;> omega


def staleReqN (w : HistoryWorld) : Nat := (w.requests.filter fun q => q.2.2.2 != w.gaps).length

/-- What a gap since made stale: requests, and records a token counting once. -/
def staleN (w : HistoryWorld) : Nat := staleReqN w + staleRecN w.gaps w.answered

/-- The ids the chats owe. -/
def owingN (w : HistoryWorld) : Nat := (w.chats.map fun c => (w.store c.peer).behind.length).sum

/-- The server's ids no store holds. -/
def unstoredN (w : HistoryWorld) : Nat :=
  (w.chats.map fun c => (c.server.filter fun i => !(w.store c.peer).stored.contains i).length).sum

/-- How far the viewed chats' anchors are below the next id (`AnchorOk`: every anchor is), once per view: a viewed
chat's raise lowers it, so the copy of the main holes a fill to the top passes, which adds holes in other spaces,
is paid for (a chat no view shows counts in neither part), and so is a close whose raise lets I-2 keep a window.
Quiescent steps make no id, so the next id stays. -/
def anchorGapN (w : HistoryWorld) : Nat := (w.viewing.map fun v => w.nextId - (w.store v.1).anchor).sum

/-- Liveness's measure. -/
def mu (w : HistoryWorld) : Nat × Nat × Nat × Nat × Nat := (staleN w, owingN w, unstoredN w, anchorGapN w, hV w)

abbrev muRel : WellFoundedRelation (Nat × Nat × Nat × Nat × Nat) :=
  Prod.lex Nat.lt_wfRel (Prod.lex Nat.lt_wfRel (Prod.lex Nat.lt_wfRel (Prod.lex Nat.lt_wfRel Nat.lt_wfRel)))

def MLt (a b : Nat × Nat × Nat × Nat × Nat) : Prop := muRel.rel a b
def MLe (a b : Nat × Nat × Nat × Nat × Nat) : Prop := MLt a b ∨ a = b

theorem mlt_iff {a b : Nat × Nat × Nat × Nat × Nat} : MLt a b ↔ a.1 < b.1 ∨ (a.1 = b.1 ∧ (a.2.1 < b.2.1 ∨
    (a.2.1 = b.2.1 ∧ (a.2.2.1 < b.2.2.1 ∨ (a.2.2.1 = b.2.2.1 ∧ (a.2.2.2.1 < b.2.2.2.1 ∨
      (a.2.2.2.1 = b.2.2.2.1 ∧ a.2.2.2.2 < b.2.2.2.2))))))) := by
  show Prod.Lex (· < ·) (Prod.Lex (· < ·) (Prod.Lex (· < ·) (Prod.Lex (· < ·) (· < ·)))) a b ↔ _
  simp only [Prod.lex_def]

theorem mle_iff {a b : Nat × Nat × Nat × Nat × Nat} : MLe a b ↔ a.1 < b.1 ∨ (a.1 = b.1 ∧ (a.2.1 < b.2.1 ∨
    (a.2.1 = b.2.1 ∧ (a.2.2.1 < b.2.2.1 ∨ (a.2.2.1 = b.2.2.1 ∧ (a.2.2.2.1 < b.2.2.2.1 ∨
      (a.2.2.2.1 = b.2.2.2.1 ∧ a.2.2.2.2 ≤ b.2.2.2.2))))))) := by
  unfold MLe
  rw [mlt_iff]
  obtain ⟨a1, a2, a3, a4, a5⟩ := a
  obtain ⟨b1, b2, b3, b4, b5⟩ := b
  simp only [Prod.mk.injEq]
  omega

theorem mlt_wf : WellFounded MLt := muRel.wf

theorem MLe.refl (a : Nat × Nat × Nat × Nat × Nat) : MLe a a := Or.inr rfl

theorem MLe.trans {a b c : Nat × Nat × Nat × Nat × Nat} (h1 : MLe a b) (h2 : MLe b c) : MLe a c := by
  rw [mle_iff] at *; omega

theorem MLt.trans_le {a b c : Nat × Nat × Nat × Nat × Nat} (h1 : MLt a b) (h2 : MLe b c) : MLt a c := by
  rw [mlt_iff] at *; rw [mle_iff] at h2; omega

theorem MLe.trans_lt {a b c : Nat × Nat × Nat × Nat × Nat} (h1 : MLe a b) (h2 : MLt b c) : MLt a c := by
  rw [mlt_iff] at *; rw [mle_iff] at h1; omega

theorem mle_mk {a b : Nat × Nat × Nat × Nat × Nat} (h1 : a.1 ≤ b.1) (h2 : a.2.1 ≤ b.2.1) (h3 : a.2.2.1 ≤ b.2.2.1)
    (h4 : a.2.2.1 = b.2.2.1 → a.2.2.2.1 ≤ b.2.2.2.1)
    (h5 : a.2.2.1 = b.2.2.1 → a.2.2.2.1 = b.2.2.2.1 → a.2.2.2.2 ≤ b.2.2.2.2) : MLe a b := by
  rw [mle_iff]; omega

theorem mlt_mk1 {a b : Nat × Nat × Nat × Nat × Nat} (h1 : a.1 < b.1) : MLt a b := by rw [mlt_iff]; omega
theorem mlt_mk2 {a b : Nat × Nat × Nat × Nat × Nat} (h1 : a.1 ≤ b.1) (h2 : a.2.1 < b.2.1) : MLt a b := by
  rw [mlt_iff]; omega
theorem mlt_mk3 {a b : Nat × Nat × Nat × Nat × Nat} (h1 : a.1 ≤ b.1) (h2 : a.2.1 ≤ b.2.1) (h3 : a.2.2.1 < b.2.2.1) :
    MLt a b := by rw [mlt_iff]; omega
theorem mlt_mk4 {a b : Nat × Nat × Nat × Nat × Nat} (h1 : a.1 ≤ b.1) (h2 : a.2.1 ≤ b.2.1) (h3 : a.2.2.1 ≤ b.2.2.1)
    (h4 : a.2.2.2.1 < b.2.2.2.1) : MLt a b := by rw [mlt_iff]; omega
theorem mlt_mk5 {a b : Nat × Nat × Nat × Nat × Nat} (h1 : a.1 ≤ b.1) (h2 : a.2.1 ≤ b.2.1) (h3 : a.2.2.1 ≤ b.2.2.1)
    (h4 : a.2.2.2.1 ≤ b.2.2.2.1) (h5 : a.2.2.2.2 < b.2.2.2.2) : MLt a b := by rw [mlt_iff]; omega

theorem filterLen_mono {α : Type} (p q : α → Bool) :
    ∀ l : List α, (∀ x ∈ l, p x = true → q x = true) → (l.filter p).length ≤ (l.filter q).length
  | [], _ => by simp
  | x :: t, h => by
    have ih := filterLen_mono p q t (fun y hy => h y (List.mem_cons_of_mem _ hy))
    have hx := h x (List.mem_cons_self ..)
    simp only [List.filter_cons]
    cases hp : p x <;> cases hq : q x <;> simp [hp, hq] at hx ⊢ <;> omega

theorem filterLen_lt {α : Type} (p q : α → Bool) :
    ∀ l : List α, (∀ x ∈ l, p x = true → q x = true) → (∃ x ∈ l, q x = true ∧ p x = false) →
      (l.filter p).length < (l.filter q).length
  | [], _, ⟨_, hx, _⟩ => by simp at hx
  | x :: t, h, ⟨y, hy, hqy, hpy⟩ => by
    have hle := filterLen_mono p q t (fun z hz => h z (List.mem_cons_of_mem _ hz))
    have hx := h x (List.mem_cons_self ..)
    simp only [List.filter_cons]
    rcases List.mem_cons.mp hy with rfl | hy
    · simp [hqy, hpy]; omega
    · have ih := filterLen_lt p q t (fun z hz => h z (List.mem_cons_of_mem _ hz)) ⟨y, hy, hqy, hpy⟩
      cases hp : p x <;> cases hq : q x <;> simp [hp, hq] at hx ⊢ <;> omega

/-- With the chats fixed, no chat owes more ids; one fewer when a chat's owed ids shrink. -/
theorem owingN_le {w w' : HistoryWorld} (hc : w'.chats = w.chats)
    (h : ∀ c ∈ w.chats, (w'.store c.peer).behind.length ≤ (w.store c.peer).behind.length) : owingN w' ≤ owingN w := by
  unfold owingN; rw [hc]
  exact sum_le_map _ _ _ h

theorem owingN_lt {w w' : HistoryWorld} (hc : w'.chats = w.chats)
    (h : ∀ c ∈ w.chats, (w'.store c.peer).behind.length ≤ (w.store c.peer).behind.length)
    {c : HChat} (hcm : c ∈ w.chats) (hlt : (w'.store c.peer).behind.length < (w.store c.peer).behind.length) :
    owingN w' < owingN w := by
  unfold owingN; rw [hc]
  have := sum_le_sub w.chats (fun c => (w'.store c.peer).behind.length) (fun c => (w.store c.peer).behind.length) 1 h
    c hcm (by omega)
  omega

/-- With the chats fixed and every stored server id kept: no more of the server's ids unheld; fewer when a server id
is newly stored. -/
theorem unstoredN_le {w w' : HistoryWorld} (hc : w'.chats = w.chats)
    (h : ∀ c ∈ w.chats, ∀ i ∈ c.server, i ∈ (w.store c.peer).stored → i ∈ (w'.store c.peer).stored) :
    unstoredN w' ≤ unstoredN w := by
  unfold unstoredN; rw [hc]
  refine sum_le_map _ _ _ fun c hcm => filterLen_mono _ _ _ fun i hi hx => ?_
  simp only [Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hx ⊢
  exact fun hs => hx (h c hcm i hi hs)

theorem unstoredN_lt {w w' : HistoryWorld} (hc : w'.chats = w.chats)
    (h : ∀ c ∈ w.chats, ∀ i ∈ c.server, i ∈ (w.store c.peer).stored → i ∈ (w'.store c.peer).stored)
    {c : HChat} (hcm : c ∈ w.chats) {i : Nat} (hi : i ∈ c.server) (hn : i ∉ (w.store c.peer).stored)
    (hn' : i ∈ (w'.store c.peer).stored) : unstoredN w' < unstoredN w := by
  unfold unstoredN; rw [hc]
  have := sum_le_sub w.chats (fun c => (c.server.filter fun i => !(w'.store c.peer).stored.contains i).length)
    (fun c => (c.server.filter fun i => !(w.store c.peer).stored.contains i).length) 1
    (fun d hdm => filterLen_mono _ _ _ fun j hj hx => by
      simp only [Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hx ⊢
      exact fun hs => hx (h d hdm j hj hs))
    c hcm (filterLen_lt _ _ _ (fun j hj hx => by
      simp only [Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hx ⊢
      exact fun hs => hx (h c hcm j hj hs)) ⟨i, hi, by simpa using hn, by simpa using hn'⟩)
  omega

theorem firstRec_of_record? {w : HistoryWorld} {t : Token} {r : PageRec} (h : w.record? t = some r) :
    firstRec w.answered r.token.n = some r := by
  have hrt := (record?_mem h).2
  simp only [HistoryWorld.record?] at h
  simp only [firstRec]
  rw [← h, hrt]
  congr 1
  funext q
  rw [Bool.eq_iff_iff, beq_iff_eq, beq_iff_eq]
  constructor
  · exact token_ext
  · intro e; rw [e]

theorem uncovered_empty (holes : List (Nat × Nat)) {lo hi : Nat} (h : hi < lo) : uncovered holes lo hi = [] := by
  unfold uncovered
  rw [if_neg (by omega)]
  suffices key : ∀ (hs : List (Nat × Nat)), hs.foldl (fun acc h => subtractRange acc h.1 h.2) [] = [] from key holes
  intro hs
  induction hs with
  | nil => rfl
  | cons y t ih => simpa [List.foldl, subtractRange] using ih

/-- A server id of a chat's store: its chat is in the world. -/
theorem chat_of_serverIds {w : HistoryWorld} {p i : Nat} (h : i ∈ w.serverIds p) :
    ∃ c ∈ w.chats, c.peer = p ∧ i ∈ c.server := by
  unfold HistoryWorld.serverIds at h
  cases hc : w.chat? p with
  | none => rw [hc] at h; simp at h
  | some c =>
    rw [hc] at h; simp only [Option.map_some, Option.getD_some] at h
    obtain ⟨hcm, hcp⟩ := chat?_mem hc
    exact ⟨c, hcm, hcp, h⟩

/-! #### The viewed spaces' held ids, the anchors' gap -/

theorem holeCount_le {s t : HStore} {sp : Space} (h : ∀ i, i ≤ topId → t.holeIn sp i → s.holeIn sp i) :
    holeCount t sp ≤ holeCount s sp := by
  unfold holeCount
  refine filterLen_mono _ _ _ fun i hi hx => ?_
  have hle : i ≤ topId := Nat.lt_succ_iff.mp (List.mem_range.mp hi)
  rw [inHoleIn_iff] at hx ⊢; exact h i hle hx

theorem holeCount_lt {s t : HStore} {sp : Space} (h : ∀ i, i ≤ topId → t.holeIn sp i → s.holeIn sp i) {i : Nat}
    (hi : i ≤ topId) (hs : s.holeIn sp i) (ht : ¬ t.holeIn sp i) : holeCount t sp < holeCount s sp := by
  unfold holeCount
  refine filterLen_lt _ _ _ (fun j hj hx => ?_) ⟨i, List.mem_range.mpr (by omega), ?_, ?_⟩
  · have hle : j ≤ topId := Nat.lt_succ_iff.mp (List.mem_range.mp hj)
    rw [inHoleIn_iff] at hx ⊢; exact h j hle hx
  · rw [inHoleIn_iff]; exact hs
  · cases hb : t.inHoleIn sp i
    · rfl
    · exact absurd ((inHoleIn_iff _ _ _).mp hb) ht

theorem hV_le {w W : HistoryWorld} (hv : W.viewing = w.viewing)
    (h : ∀ v ∈ w.viewing, holeCount (W.store v.1) v.2 ≤ holeCount (w.store v.1) v.2) : hV W ≤ hV w := by
  unfold hV; rw [hv]; exact sum_le_map _ _ _ h

theorem hV_lt {w W : HistoryWorld} (hv : W.viewing = w.viewing)
    (h : ∀ v ∈ w.viewing, holeCount (W.store v.1) v.2 ≤ holeCount (w.store v.1) v.2) {v : Nat × Space}
    (hvm : v ∈ w.viewing) (hlt : holeCount (W.store v.1) v.2 < holeCount (w.store v.1) v.2) : hV W < hV w := by
  unfold hV; rw [hv]
  have := sum_le_sub w.viewing _ _ 1 h v hvm (by omega)
  omega

theorem anchorGapN_le {w W : HistoryWorld} (hv : W.viewing = w.viewing) (hn : W.nextId = w.nextId)
    (h : ∀ v ∈ w.viewing, (w.store v.1).anchor ≤ (W.store v.1).anchor) : anchorGapN W ≤ anchorGapN w := by
  unfold anchorGapN; rw [hv, hn]; exact sum_le_map _ _ _ fun v hvm => by have := h v hvm; omega

theorem anchorGapN_lt {w W : HistoryWorld} (hv : W.viewing = w.viewing) (hn : W.nextId = w.nextId)
    (h : ∀ v ∈ w.viewing, (w.store v.1).anchor ≤ (W.store v.1).anchor) {v : Nat × Space} (hvm : v ∈ w.viewing)
    (hlt : (w.store v.1).anchor < (W.store v.1).anchor) (htop : (w.store v.1).anchor < w.nextId) :
    anchorGapN W < anchorGapN w := by
  unfold anchorGapN; rw [hv, hn]
  have := sum_le_sub w.viewing (fun v => w.nextId - (W.store v.1).anchor) (fun v => w.nextId - (w.store v.1).anchor)
    1 (fun d hd => by have := h d hd; omega) v hvm (by omega)
  omega

/-- Writing one store and dropping records: nothing stale grows, the owing chats stay, the server's ids no store
holds and the anchors' gap never grow, given the store keeps its owed ids, every server id it held and its anchor; the
viewed holes never grow when the store holds no new id in any space. -/
theorem hmu_write {w W : HistoryWorld} {p : Nat} {X : HStore} (hst : ∀ q, W.store q = if q = p then X else w.store q)
    (hc : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests) (hg : W.gaps = w.gaps)
    (hn : W.nextId = w.nextId) (hans : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered) (hbeh : X.behind = (w.store p).behind)
    (hkeep : ∀ c ∈ w.chats, c.peer = p → ∀ i ∈ c.server, i ∈ (w.store p).stored → i ∈ X.stored)
    (hanc : (w.store p).anchor ≤ X.anchor) :
    staleN W ≤ staleN w ∧ owingN W = owingN w ∧ unstoredN W ≤ unstoredN w ∧ anchorGapN W ≤ anchorGapN w ∧
      ((∀ sp i, i ≤ topId → X.holeIn sp i → (w.store p).holeIn sp i) → hV W ≤ hV w) := by
  have hbq : ∀ q, (W.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; split
    · rename_i h; subst h; exact hbeh
    · rfl
  refine ⟨?_, ?_, ?_, ?_, fun hl => ?_⟩
  · unfold staleN staleReqN; rw [hreq, hg]; omega
  · exact Nat.le_antisymm (owingN_le hc fun c _ => Nat.le_of_eq (by rw [hbq]))
      (owingN_le (w := W) (w' := w) hc.symm fun c _ => Nat.le_of_eq (by rw [hbq]))
  · refine unstoredN_le hc fun c hcm i hi hs => ?_
    rw [hst]; split
    · rename_i h; subst h; exact hkeep c hcm rfl i hi hs
    · exact hs
  · refine anchorGapN_le hv hn fun c _ => ?_
    rw [hst]; split
    · rename_i h; subst h; exact hanc
    · exact Nat.le_refl _
  · refine hV_le hv fun v _ => ?_
    rw [hst]; split
    · rename_i h; subst h; exact holeCount_le fun i hi h' => hl _ i hi h'
    · exact Nat.le_refl _

/-- A commit's write: the measure does not rise; it falls when the commit stores a server id the store lacked, or
raises the chat's anchor, and otherwise the store holds no new id in any space. -/
theorem commit_write_mu {w W : HistoryWorld} {p : Nat} {X : HStore}
    (hst : ∀ q, W.store q = if q = p then X else w.store q)
    (hc : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests) (hg : W.gaps = w.gaps)
    (hn : W.nextId = w.nextId) (hans : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered) (hbeh : X.behind = (w.store p).behind)
    (hkeep : ∀ c ∈ w.chats, c.peer = p → ∀ i ∈ c.server, i ∈ (w.store p).stored → i ∈ X.stored)
    (hanc : (w.store p).anchor ≤ X.anchor)
    (hcase : (∃ c ∈ w.chats, c.peer = p ∧ ∃ i ∈ c.server, i ∉ (w.store p).stored ∧ i ∈ X.stored) ∨
      ((w.store p).anchor < X.anchor ∧ (w.store p).anchor < w.nextId ∧ ∃ sp, (p, sp) ∈ w.viewing) ∨
      (∀ sp, (p, sp) ∉ w.viewing) ∨
      (∀ sp i, i ≤ topId → X.holeIn sp i → (w.store p).holeIn sp i)) : MLe (mu W) (mu w) := by
  obtain ⟨hs, ho, hu, ha, hh⟩ := hmu_write hst hc hv hreq hg hn hans hbeh hkeep hanc
  have hanc' : ∀ v ∈ w.viewing, (w.store v.1).anchor ≤ (W.store v.1).anchor := fun v _ => by
    rw [hst]; split
    · rename_i h; rw [h]; exact hanc
    · exact Nat.le_refl _
  rcases hcase with ⟨c, hcm, hcp, i, hi, hni, hn'⟩ | ⟨hlt, htop, sp, hvm⟩ | hnv | hcov
  · refine Or.inl (mlt_mk3 hs (Nat.le_of_eq ho) ?_)
    refine unstoredN_lt hc (fun d hdm j hj hsj => ?_) hcm hi (by rw [hcp]; exact hni) ?_
    · rw [hst]; split
      · rename_i hq; rw [hq] at hsj; exact hkeep d hdm hq j hj hsj
      · exact hsj
    · rw [hst, hcp]; simp only [ite_true]; exact hn'
  · refine Or.inl (mlt_mk4 hs (Nat.le_of_eq ho) hu ?_)
    refine anchorGapN_lt hv hn hanc' hvm ?_ htop
    show (w.store p).anchor < (W.store p).anchor
    rw [hst]; simp only [ite_true]; exact hlt
  · refine mle_mk hs (Nat.le_of_eq ho) hu (fun _ => ha) fun _ _ => ?_
    refine hV_le hv fun v hvm => ?_
    rw [hst]; split
    · rename_i h
      have : (p, v.2) ∈ w.viewing := by rw [← h]; exact hvm
      exact absurd this (hnv v.2)
    · exact Nat.le_refl _
  · exact mle_mk hs (Nat.le_of_eq ho) hu (fun _ => ha) fun _ _ => hh hcov

/-- A commit's write that drops the measure: it stores a server id the store lacked, raises the chat's anchor, or holds
no new id in any space and no longer holds an id a viewed space of the chat held. -/
theorem commit_write_lt {w W : HistoryWorld} {p : Nat} {X : HStore}
    (hst : ∀ q, W.store q = if q = p then X else w.store q)
    (hc : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests) (hg : W.gaps = w.gaps)
    (hn : W.nextId = w.nextId) (hans : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered)
    (hbeh : X.behind = (w.store p).behind)
    (hkeep : ∀ c ∈ w.chats, c.peer = p → ∀ i ∈ c.server, i ∈ (w.store p).stored → i ∈ X.stored)
    (hanc : (w.store p).anchor ≤ X.anchor)
    (hcase : (∃ c ∈ w.chats, c.peer = p ∧ ∃ i ∈ c.server, i ∉ (w.store p).stored ∧ i ∈ X.stored) ∨
      ((w.store p).anchor < X.anchor ∧ (w.store p).anchor < w.nextId ∧ ∃ sp, (p, sp) ∈ w.viewing) ∨
      ((∀ sp i, i ≤ topId → X.holeIn sp i → (w.store p).holeIn sp i) ∧ ∃ sp, (p, sp) ∈ w.viewing ∧
        ∃ i, i ≤ topId ∧ (w.store p).holeIn sp i ∧ ¬ X.holeIn sp i)) : MLt (mu W) (mu w) := by
  rcases hcase with h1 | h2 | ⟨hcov, sp, hvm, i, hi, hsi, hx⟩
  · obtain ⟨hs, ho, _⟩ := hmu_write hst hc hv hreq hg hn hans hbeh hkeep hanc
    obtain ⟨c, hcm, hcp, j, hj, hni, hn'⟩ := h1
    refine mlt_mk3 hs (Nat.le_of_eq ho) ?_
    refine unstoredN_lt hc (fun d hdm k hk hsk => ?_) hcm hj (by rw [hcp]; exact hni) ?_
    · rw [hst]; split
      · rename_i hq; rw [hq] at hsk; exact hkeep d hdm hq k hk hsk
      · exact hsk
    · rw [hst, hcp]; simp only [ite_true]; exact hn'
  · obtain ⟨hs, ho, hu, _⟩ := hmu_write hst hc hv hreq hg hn hans hbeh hkeep hanc
    have hanc' : ∀ v ∈ w.viewing, (w.store v.1).anchor ≤ (W.store v.1).anchor := fun v _ => by
      rw [hst]; split
      · rename_i h; rw [h]; exact hanc
      · exact Nat.le_refl _
    obtain ⟨hlt, htop, sp, hvm⟩ := h2
    refine mlt_mk4 hs (Nat.le_of_eq ho) hu ?_
    refine anchorGapN_lt hv hn hanc' hvm ?_ htop
    show (w.store p).anchor < (W.store p).anchor
    rw [hst]; simp only [ite_true]; exact hlt
  · obtain ⟨hs, ho, hu, ha, _⟩ := hmu_write hst hc hv hreq hg hn hans hbeh hkeep hanc
    refine mlt_mk5 hs (Nat.le_of_eq ho) hu ha ?_
    refine hV_lt hv (fun v _ => ?_) hvm ?_
    · rw [hst]; split
      · rename_i h; subst h; exact holeCount_le fun j hj h' => hcov _ j hj h'
      · exact Nat.le_refl _
    · show holeCount (W.store p) sp < holeCount (w.store p) sp
      rw [hst]; simp only [ite_true]
      exact holeCount_lt (fun j hj h' => hcov sp j hj h') hi hsi hx

/-! #### A commit holds no new id when it stores none -/

theorem fillHoleBelowPage_nil {s : HStore} {page : List Nat} {closed : Nat × Nat} (h : ∀ j ∈ page, j ∈ s.stored) :
    fillHoleBelowPage s page closed = [] := by
  unfold fillHoleBelowPage
  cases hm : listMax page with
  | none => rfl
  | some t =>
    simp only
    apply uncovered_empty
    have ht := h t (listMax_mem hm)
    have hpf := provenFrom_le (closed := closed) hm
    cases hn : listMax s.stored with
    | none => rw [listMax_none hn] at ht; cases ht
    | some n => have := listMax_ge hn t ht; simp only [Option.getD_some]; omega

theorem copyMainHoles_empty (s : HStore) {lo hi : Nat} (h : hi < lo) : s.copyMainHoles lo hi = s := by
  unfold HStore.copyMainHoles
  have : clipTo s.holes (some (lo, hi)) = [] := by
    simp only [clipTo]
    exact List.filterMap_eq_nil_iff.mpr fun x _ => by rw [if_neg (by omega)]
  rw [this]; rfl

theorem commitMain_cover {m : Nat → List Space} {s X4 : HStore} {page gone answer : List Nat}
    {closed : Nat × Nat} {n₀ : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      s2.anchor = (s.storePage page closed).anchor ∧ (∀ i, s2.hole i ↔ (s.storePage page closed).hole i) ∧
      (∀ sp, sp ≠ Space.main → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧
          i ≤ closed.1 - 1) ∧
      X4 = (uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2).foldl
          (fun t p => t.removeTags p.1 p.2) (s2.closeFill answer closed n₀))
    (hfresh : ∀ j ∈ page, j ∈ s.stored) : ∀ sp i, X4.holeIn sp i → s.holeIn sp i := by
  obtain ⟨s2, _, _, _, hs2h, hs2in, hX4⟩ := hsh
  intro sp i h'
  by_cases hm : sp = Space.main
  · subst hm
    rw [holeIn_main] at h' ⊢
    have hme4 : MainEq X4 (s2.closeFill answer closed n₀) := by rw [hX4]; exact foldl_removeTags_mainEq _ _
    rw [MainEq.hole hme4] at h'
    have h3 := (hs2h i).mp ((hole_closeFill _ _ _ _ _).mp h').1
    unfold HStore.storePage at h3
    rw [hole_raised] at h3
    obtain ⟨x, hx, h1, h2⟩ := h3
    rcases List.mem_append.mp hx with hx | hx
    · exact ⟨x, hx, h1, h2⟩
    · rw [fillHoleBelowPage_nil hfresh] at hx; cases hx
  · rw [hX4, holeIn_foldl_removeTags, holeIn_closeFill _ _ _ _ hm, hs2in sp hm] at h'
    rcases h'.1 with h1 | ⟨j, hj, _⟩
    · exact h1
    · have hj' := (List.mem_filter.mp hj).1
      exact absurd (hfresh j (List.mem_filter.mp hj').1) (by simpa using (List.mem_filter.mp hj').2)

theorem commitOther_mainHole {m : Nat → List Space} {s : HStore} {spf : Space} (hspf : spf ≠ Space.main) {ch : Bool}
    {page gone answer : List Nat} {closed : Nat × Nat} {n₀ : Nat} (hfresh : ∀ j ∈ page, j ∈ s.stored) (i : Nat) :
    (commitStoreIn m spf ch s page gone answer closed n₀).hole i → s.hole i := by
  rw [MainEq.hole (commitStoreIn_other m hspf ch s page gone answer closed n₀)]
  obtain ⟨L, hL⟩ := storePageIn_other_eq s m hspf page closed
  have hf : page.filter (fun i => !s.stored.contains i) = [] :=
    List.filter_eq_nil_iff.mpr fun j hj => by simpa using hfresh j hj
  rw [hL, hf]
  intro h'
  simp only [HStore.dropGone, HStore.hole, raised_holes] at h'
  unfold HStore.withHolesIn at h'
  rw [if_neg hspf] at h'
  simp [HStore.fillOthers] at h'
  obtain ⟨a, b, hab, h1, h2⟩ := h'
  exact ⟨(a, b), hab, h1, h2⟩

theorem commitOther_cover {m : Nat → List Space} {s X : HStore} {spf : Space} (hspf : spf ≠ Space.main) {ch : Bool}
    {page gone answer : List Nat} {closed : Nat × Nat} {n₀ : Nat}
    (hX : X = commitStoreIn m spf ch s page gone answer closed n₀)
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      (∀ i, s.anchor < i → i ≤ s2.anchor → ¬ s2.hole i) ∧ s.anchor ≤ s2.anchor ∧
      (∀ sp, sp ≠ Space.main → sp ≠ spf → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ s.anchor + 1 ≤ i ∧
          i ≤ j - 1) ∧
      (∀ i, s2.holeIn spf i ↔ s.holeIn spf i ∨
        ∃ h, listMax page = some h ∧ s.fillFloor m spf + 1 ≤ i ∧ i ≤ provenFrom page closed h - 1) ∧
      X = (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed
        (keptBelowNewerIn s2 m spf answer closed n₀))).markAfter s2 m spf ch answer closed n₀)
    (hfresh : ∀ j ∈ page, j ∈ s.stored) (hpsp : ∀ j ∈ page, spf ∈ m j) : ∀ sp i, X.holeIn sp i → s.holeIn sp i := by
  have hmain := commitOther_mainHole (m := m) (ch := ch) (gone := gone) (answer := answer) (closed := closed)
    (n₀ := n₀) hspf hfresh
  obtain ⟨s2, _, _, _, _, hs2o, hs2f, hX'⟩ := hsh
  obtain ⟨mk, hmkX⟩ := markAfter_shape
    (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed (keptBelowNewerIn s2 m spf answer closed n₀))) s2 m spf
    ch answer closed n₀
  intro sp i h'
  by_cases hm : sp = Space.main
  · subst hm
    rw [holeIn_main] at h' ⊢
    rw [hX] at h'
    exact hmain i h'
  rw [hX', hmkX] at h'
  by_cases hsf : sp = spf
  · subst hsf
    change (s2.withHolesIn sp _).holeIn sp i at h'
    rw [holeIn_withHolesIn_same, inHole_closeSkipping _ _ _
      (fun lo hi hk => let w := keptBelowNewerIn_window hk; ⟨w.1, w.2.1, w.2.2.1⟩) i] at h'
    rcases (hs2f i).mp h'.1 with h1 | ⟨t, ht, h1, h2⟩
    · exact h1
    · exfalso
      have htp := listMax_mem ht
      have hpf := provenFrom_le (closed := closed) ht
      have hnew := le_newestIn (hfresh t htp) (hpsp t htp)
      unfold HStore.fillFloor at h1
      have : s.newestIn m sp ≤ max (max s.anchor (s.newestIn m sp)) (s.markIn sp) := by omega
      omega
  · change (s2.withHolesIn spf _).holeIn sp i at h'
    rw [holeIn_withHolesIn_other _ _ hsf, hs2o sp hm hsf] at h'
    rcases h' with h1 | ⟨j, hj, _⟩
    · exact h1
    · have hj' := (List.mem_filter.mp hj).1
      exact absurd (hfresh j (List.mem_filter.mp hj').1) (by simpa using (List.mem_filter.mp hj').2)

theorem commitStore_anchor_ge (s : HStore) (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    s.anchor ≤ (commitStore s page gone answer closed n₀).anchor := by
  unfold commitStore HStore.closeFill
  dsimp only
  refine Nat.le_trans ?_ (anchor_le_raised _)
  show s.anchor ≤ (s.storePage page closed).anchor
  unfold HStore.storePage
  refine Nat.le_trans (Nat.le_of_eq ?_) (anchor_le_raised _)
  rfl

theorem fillToTop_anchor_ge (w : HistoryWorld) (r : PageRec) (page : List Nat) (s : HStore) :
    s.anchor ≤ (w.fillToTop r page s).anchor := by
  rcases fillToTop_cases w r page s with he | ⟨n, hn, he⟩
  · rw [he]; exact Nat.le_refl _
  · rw [he, raiseTo_anchor _ hn, (copyMainHoles_mainEq _ _ _).anchor]; omega

theorem commitStoreIn_anchor_ge (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    s.anchor ≤ (commitStoreIn m sp ch s page gone answer closed n₀).anchor := by
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).anchor]
    exact commitStore_anchor_ge _ _ _ _ _ _
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).anchor]
    obtain ⟨L, hL⟩ := storePageIn_other_eq s m hsp page closed
    simp only [HStore.dropGone]
    show s.anchor ≤ (s.storePageIn m sp page closed).anchor
    rw [hL]
    refine Nat.le_trans (Nat.le_of_eq ?_) (anchor_le_raised _)
    simp [HStore.anchor, HStore.withHolesIn, hsp]

/-- A fresh commit (`closeOk`): the measure does not rise. A hole it adds in any space comes with a server id it
stores, or with the anchor it raises to the top (its copy of the main holes it passes). -/
theorem fresh_mu {w W : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) {r : PageRec}
    (hrm : r ∈ w.answered)
    (hgap : r.gaps = w.gaps) {closed : Nat × Nat}
    (hchats : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests)
    (hgaps : W.gaps = w.gaps) (hnx : W.nextId = w.nextId)
    (hans : W.answered = w.answered.filter (·.token != r.token))
    (hstores : W.stores = (w.writeStore r.entry.key.peer (w.fillToTop r
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed
        r.newest))).stores) :
    MLe (mu W) (mu w) := by
  have okR := hi.records r hrm hgap
  generalize hpage : r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) = page at hstores
  generalize hX4 : commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
    page (r.gone.getD []) r.ids closed r.newest = X4 at hstores
  have hst : ∀ q, W.store q = if q = r.entry.key.peer then (w.fillToTop r page X4).raised else w.store q := fun q => by
    have hs' : W.stores = (w.setStore r.entry.key.peer (w.fillToTop r page X4).raised).stores := hstores
    have : W.store q = (w.setStore r.entry.key.peer (w.fillToTop r page X4).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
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
  -- what the commit stores, as each kind's own lemma reads it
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
  have hanc : (w.store r.entry.key.peer).anchor ≤ ((w.fillToTop r page X4).raised).anchor := by
    refine Nat.le_trans ?_ (anchor_le_raised _)
    refine Nat.le_trans ?_ (fillToTop_anchor_ge _ _ _ _)
    rw [← hX4]; exact commitStoreIn_anchor_ge _ _ _ _ _ _ _ _ _
  have hans' : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered := by
    rw [hans]; exact staleRecN_filter_le _ _ _
  refine commit_write_mu hst hchats hv hreq hgaps hnx hans' hbeh hkeep hanc ?_
  by_cases hnew : ∃ j ∈ page, j ∉ (w.store r.entry.key.peer).stored
  · obtain ⟨j, hj, hjn⟩ := hnew
    obtain ⟨c, hcm, hcp, hjc⟩ := chat_of_serverIds (hpageS j hj)
    exact Or.inl ⟨c, hcm, hcp, j, hjc, hjn, (hXs j).mpr ⟨Or.inr hj, hgone j (hpageS j hj)⟩⟩
  have hfresh : ∀ j ∈ page, j ∈ (w.store r.entry.key.peer).stored := fun j hj =>
    Classical.byContradiction fun hn => hnew ⟨j, hj, hn⟩
  by_cases hspm : r.entry.sp = Space.main
  · have hsh := commitMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
      (r.gone.getD []) r.ids closed r.newest
    rw [hspm] at hX4
    rw [hX4] at hsh
    have hcov := commitMain_cover hsh hfresh
    rcases fillToTop_cases w r page X4 with he | ⟨n, hn, he⟩
    · right; right; right
      intro sp i _ h'
      rw [holeIn_raised, he] at h'
      exact hcov sp i h'
    · by_cases hle : n ≤ X4.anchor
      · right; right; right
        intro sp i _ h'
        rw [holeIn_raised, he, holeIn_raiseTo, copyMainHoles_empty _ (by omega)] at h'
        exact hcov sp i h'
      · have h4 : (w.store r.entry.key.peer).anchor ≤ X4.anchor := by
          rw [← hX4]; exact commitStoreIn_anchor_ge _ _ _ _ _ _ _ _ _
        have h5 : n ≤ ((w.fillToTop r page X4).raised).anchor := by
          refine Nat.le_trans ?_ (anchor_le_raised _)
          rw [he, raiseTo_anchor _ hn]; omega
        by_cases hvw : ∃ sp, (r.entry.key.peer, sp) ∈ w.viewing
        · right; left
          exact ⟨by omega, hao.synced r.entry.key.peer, hvw⟩
        · right; right; left
          exact fun sp hsp => hvw ⟨sp, hsp⟩
  · rw [fillToTop_other w hspm] at *
    have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
      (r.gone.getD []) r.ids closed r.newest
    have hcov := commitOther_cover hspm hX4.symm (by rw [hX4] at hsh; exact hsh) hfresh
      (fun j hj => h.recSpaces r hrm j (hpsub j hj))
    right; right; right
    intro sp i _ h'
    rw [holeIn_raised] at h'
    exact hcov sp i h'

/-- A revalidation's commit: the measure does not rise; R2's hole below its new ids comes with a server id it stores. -/
theorem validate_mu {w W : HistoryWorld} (h : HolesOk w) (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered)
    (hnx : W.nextId = w.nextId)
    (hgap : r.gaps = w.gaps)
    (hchats : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests)
    (hgaps : W.gaps = w.gaps) (hans : W.answered = w.answered.filter (·.token != r.token)) {found : List Nat}
    (hstores : W.stores = (w.writeStore r.entry.key.peer
      (validateStoreAll w.spacesOf (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) found)).stores) :
    MLe (mu W) (mu w) := by
  have okR := hi.records r hrm hgap
  generalize hpage : r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) = page at hstores
  generalize hG : r.gone.getD [] = G at hstores
  have hst : ∀ q, W.store q = if q = r.entry.key.peer then
      (validateStoreAll w.spacesOf (w.store r.entry.key.peer) page G found).raised else w.store q := fun q => by
    have hs' : W.stores = (w.setStore r.entry.key.peer
      (validateStoreAll w.spacesOf (w.store r.entry.key.peer) page G found).raised).stores := hstores
    have : W.store q = (w.setStore r.entry.key.peer
      (validateStoreAll w.spacesOf (w.store r.entry.key.peer) page G found).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hpageS : ∀ j ∈ page, j ∈ w.serverIds r.entry.key.peer := fun j hj => by
    rw [← hpage] at hj
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hj
    rcases okR.ids j h1 with h' | h'
    · exact h'
    · simp [h'] at h2
  have hgone : ∀ i ∈ w.serverIds r.entry.key.peer, i ∉ G := fun i hs hg' => by
    rw [← hG] at hg'
    cases hg : r.gone with
    | none => rw [hg] at hg'; cases hg'
    | some g => rw [hg] at hg'; exact (okR.gone g hg i hg').1 hs
  have hme := validateStoreAll_mainEq w.spacesOf (w.store r.entry.key.peer) page G found
  have hXs : ∀ j, j ∈ ((validateStoreAll w.spacesOf (w.store r.entry.key.peer) page G found).raised).stored ↔
      (j ∈ (w.store r.entry.key.peer).stored ∧ j ∉ G) ∨ (j ∈ page ∧ j ∉ (w.store r.entry.key.peer).stored) :=
    fun j => by rw [raised_stored, hme.stored]; exact validateStore_stored _ _ _ _ j
  have hans' : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered := by
    rw [hans]; exact staleRecN_filter_le _ _ _
  refine commit_write_mu hst hchats hv hreq hgaps hnx hans' (by rw [raised_behind, hme.behind]; rfl)
    (fun c hcm hcp i hi' hsi => (hXs i).mpr (Or.inl ⟨hsi, hgone i (by
      rw [← hcp, serverIds_of_mem hi.nodup hcm]; exact hi')⟩))
    (Nat.le_trans (by rw [hme.anchor]; exact Nat.le_refl _) (anchor_le_raised _)) ?_
  by_cases hnew : ∃ j ∈ page, j ∉ (w.store r.entry.key.peer).stored
  · obtain ⟨j, hj, hjn⟩ := hnew
    obtain ⟨c, hcm, hcp, hjc⟩ := chat_of_serverIds (hpageS j hj)
    exact Or.inl ⟨c, hcm, hcp, j, hjc, hjn, (hXs j).mpr (Or.inr ⟨hj, hjn⟩)⟩
  have hf : page.filter (fun j => !(w.store r.entry.key.peer).stored.contains j) = [] :=
    List.filter_eq_nil_iff.mpr fun j hj => by
      have : j ∈ (w.store r.entry.key.peer).stored := Classical.byContradiction fun hn => hnew ⟨j, hj, hn⟩
      simpa using this
  right; right; right
  intro sp i _ h'
  rw [holeIn_raised] at h'
  unfold validateStoreAll at h'
  rw [hf] at h'
  simp only [List.foldl_nil] at h'
  by_cases hm : sp = Space.main
  · subst hm
    rw [holeIn_main] at h' ⊢
    obtain ⟨x, hx, h1, h2⟩ := h'
    simp only [validateStore, hf] at hx
    rcases List.mem_append.mp hx with hx | hx
    · exact ⟨x, hx, h1, h2⟩
    · rw [uncovered_empty _ (by simp [listMax])] at hx; cases hx
  · exact (holeIn_of_spaceHoles (t := validateStore (w.store r.entry.key.peer) page G found)
      (s := w.store r.entry.key.peer) hm rfl i).mp h'

theorem mu_eq {w W : HistoryWorld} (hs : W.stores = w.stores) (hc : W.chats = w.chats) (hv : W.viewing = w.viewing)
    (hr : W.requests = w.requests) (ha : W.answered = w.answered) (hg : W.gaps = w.gaps)
    (hn : W.nextId = w.nextId := by first | rfl | simp) : mu W = mu w := by
  have hst : ∀ p, W.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  simp only [mu, staleN, staleReqN, owingN, unstoredN, anchorGapN, hV, hst, hc, hv, hr, ha, hg, hn]

theorem same_mu {w W : HistoryWorld} (hs : W.stores = w.stores) (hc : W.chats = w.chats) (hv : W.viewing = w.viewing)
    (hr : W.requests = w.requests) (ha : W.answered = w.answered) (hg : W.gaps = w.gaps)
    (hn : W.nextId = w.nextId := by first | rfl | simp) :
    MLe (mu W) (mu w) ∧ W.viewing = w.viewing := ⟨Or.inr (mu_eq hs hc hv hr ha hg hn), hv⟩

theorem feed_mu (w : HistoryWorld) (x : History.Input Token) :
    MLe (mu (w.feed x)) (mu w) ∧ (w.feed x).viewing = w.viewing := by
  unfold HistoryWorld.feed; split
  · exact same_mu rfl rfl rfl rfl rfl rfl
  · exact same_mu rfl rfl rfl rfl rfl rfl

/-- Dropping records only (a guarded or raced commit) keeps the measure from rising. -/
theorem drop_mu {w W : HistoryWorld} (c : Token) (hs : W.stores = w.stores) (hc : W.chats = w.chats)
    (hv : W.viewing = w.viewing) (hr : W.requests = w.requests) (ha : W.answered = w.answered.filter (·.token != c))
    (hg : W.gaps = w.gaps) (hn : W.nextId = w.nextId := by first | rfl | simp) : MLe (mu W) (mu w) := by
  have hst : ∀ p, W.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  refine mle_mk ?_ ?_ ?_ (fun _ => ?_) fun _ _ => ?_
  · show staleReqN W + staleRecN W.gaps W.answered ≤ staleReqN w + staleRecN w.gaps w.answered
    simp only [staleReqN, hr, hg, ha]
    have := staleRecN_filter_le w.gaps w.answered c
    omega
  · simp only [mu, owingN, hst, hc]; exact Nat.le_refl _
  · simp only [mu, unstoredN, hst, hc]; exact Nat.le_refl _
  · simp only [mu, anchorGapN, hst, hv, hn]; exact Nat.le_refl _
  · simp only [mu, hV, hst, hv]; exact Nat.le_refl _

/-- A performed effect keeps the measure from rising. -/
theorem perform_mu {w : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (e : History.Effect Token) :
    MLe (mu (w.performEffect e)) (mu w) ∧ (w.performEffect e).viewing = w.viewing := by
  cases e with
  | send t entry b =>
    refine ⟨Or.inr ?_, rfl⟩
    have hsn : staleN (w.performEffect (.send t entry b)) = staleN w := by
      simp [staleN, staleReqN, HistoryWorld.performEffect, List.filter_append]
    show (staleN _, owingN _, unstoredN _, anchorGapN _, hV _) =
      (staleN w, owingN w, unstoredN w, anchorGapN w, hV w)
    rw [hsn]; rfl
  | startTimer t ms => exact same_mu rfl rfl rfl rfl rfl rfl
  | cancel t =>
    refine ⟨mle_mk ?_ (Nat.le_refl _) (Nat.le_refl _) (fun _ => Nat.le_refl _) (fun _ _ => Nat.le_refl _), rfl⟩
    show staleReqN _ + staleRecN _ _ ≤ staleReqN w + staleRecN w.gaps w.answered
    simp only [staleReqN, HistoryWorld.performEffect]
    have : ((w.requests.filter (·.1 != t)).filter fun q => q.2.2.2 != w.gaps).length ≤
        (w.requests.filter fun q => q.2.2.2 != w.gaps).length := by
      rw [List.filter_filter]
      exact filterLen_mono _ _ _ fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1
    omega
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      have hrec := Option.bind_eq_some_iff.mp hr |>.choose_spec.2
      have hf := firstRec_of_record? hrec
      refine ⟨Or.inr ?_, rfl⟩
      simp only [mu, staleN, staleReqN, HistoryWorld.setRecord, owingN, unstoredN, anchorGapN, hV, HistoryWorld.store]
      rw [staleRecN_setRecord hf (by rfl) (by rfl)]
    · exact same_mu rfl rfl rfl rfl rfl rfl
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      have hrec := Option.bind_eq_some_iff.mp hr |>.choose_spec.2
      have hf := firstRec_of_record? hrec
      refine ⟨Or.inr ?_, rfl⟩
      simp only [mu, staleN, staleReqN, HistoryWorld.setRecord, owingN, unstoredN, anchorGapN, hV, HistoryWorld.store]
      rw [staleRecN_setRecord hf (by rfl) (by rfl)]
    · exact same_mu rfl rfl rfl rfl rfl rfl
  | commit t plan =>
    refine ⟨?_, by
      obtain ⟨_, _, _, _, heq⟩ := commit_shape w t plan
      simp only [HistoryWorld.performEffect]; rw [heq]⟩
    simp only [HistoryWorld.performEffect, HistoryWorld.commit]
    rcases hr : plan.content.bind w.record? with _ | r
    · exact Or.inr (mu_eq rfl rfl rfl rfl rfl rfl)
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
          · simp only [Bool.false_eq_true, ↓reduceIte]
            exact drop_mu (w := w) (W := _) r.token rfl rfl rfl rfl rfl rfl
          · simp only [↓reduceIte]
            exact fresh_mu (W := _) h hi hao hrm hg' rfl rfl rfl rfl rfl rfl rfl
        · simp only [↓reduceIte]
          have hg' : r.gaps ≠ w.gaps := by simpa using hg
          cases hok : w.staleCloseOk r plan.closed
          · simp only [Bool.false_eq_true, ↓reduceIte]
            exact drop_mu (w := w) (W := _) r.token rfl rfl rfl rfl rfl rfl
          · simp only [↓reduceIte]
            refine Or.inl (mlt_mk1 ?_)
            show staleReqN _ + staleRecN _ _ < staleReqN w + staleRecN w.gaps w.answered
            simp only [staleReqN]
            have := staleRecN_filter_lt (g := w.gaps) hf hg'
            simp only [HistoryWorld.writeStore, HistoryWorld.setStore] at this ⊢
            omega
      · simp only [↓reduceIte]
        cases hg : (r.gaps != w.gaps)
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact validate_mu (W := _) h hi hrm rfl (by simpa using hg) rfl rfl rfl rfl rfl rfl
        · simp only [↓reduceIte]
          exact drop_mu (w := w) (W := _) r.token rfl rfl rfl rfl rfl rfl


/-- A quiescent step keeps the views and raises no measure. -/
theorem quiescent_mu {w w' : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) {c : HChoice}
    (hq : c.quiescent = true) (hn : w.next c = some w') : MLe (mu w') (mu w) ∧ w'.viewing = w.viewing := by
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact perform_mu (w := { w with effects := w.effects.eraseIdx i })
      ⟨h.holes, h.stored, h.ids, h.idsTop, h.spaces, h.recSpaces⟩
      (hi.congr rfl rfl rfl rfl rfl rfl) (hao.keep rfl rfl rfl hao.sent (fun r hr => ⟨r, hr, rfl, rfl, rfl, rfl⟩) rfl) e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, hq', rfl⟩ := hn
    refine ⟨mle_mk ?_ (Nat.le_refl _) (Nat.le_refl _) (fun _ => Nat.le_refl _) (fun _ _ => Nat.le_refl _), rfl⟩
    have hil : i < w.requests.length := by
      refine Nat.lt_of_not_le fun hc => ?_
      rw [List.getElem?_eq_none hc] at hq'; cases hq'
    have hget : w.requests[i] = (token, entry, b, sent) := by
      rw [List.getElem?_eq_getElem hil] at hq'; simpa using hq'
    have h1 := filter_eraseIdx_length (fun q => q.2.2.2 != w.gaps) w.requests i hil
    rw [hget] at h1
    have h2 := staleRecN_append w.gaps w.answered { token, gaps := sent, entry, b, ids := pageOf (w.serverIn entry.key.peer entry.sp) entry.direction b, total := serverTotal (w.serverIn entry.key.peer entry.sp), offset := serverOffset (w.serverIn entry.key.peer entry.sp) entry.direction, next := w.nextId, newest := (w.sentNewest.lookup token).getD 0 }
    show staleReqN _ + staleRecN _ _ ≤ staleReqN w + staleRecN w.gaps w.answered
    simp only [staleReqN]
    simp only at h1 h2
    by_cases hs : (sent != w.gaps) = true
    · simp only [hs, ite_true] at h1 h2; omega
    · simp only [hs, Bool.false_eq_true, ite_false] at h1 h2; omega
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases hr : content.bind w.record? with
    | none => simp only [hr]; exact ⟨Or.inr (mu_eq (by rfl) (by rfl) (by rfl) (by rfl) (by rfl) (by rfl)), trivial⟩
    | some r =>
      simp only [hr]
      have hrec := Option.bind_eq_some_iff.mp hr |>.choose_spec.2
      have hf := firstRec_of_record? hrec
      refine ⟨Or.inr ?_, rfl⟩
      simp only [mu, staleN, staleReqN, HistoryWorld.setRecord, owingN, unstoredN, anchorGapN, hV, HistoryWorld.store]
      rw [staleRecN_setRecord hf (by rfl) (by rfl)]
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact feed_mu { w with inbox := w.inbox.eraseIdx i } x
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact same_mu rfl rfl rfl rfl rfl rfl
  | want peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact feed_mu w _
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact feed_mu w _
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact feed_mu w _
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact feed_mu w _
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact feed_mu w _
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
      refine ⟨Or.inl (mlt_mk2 (Nat.le_refl _) ?_), rfl⟩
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
  | link => simp [HChoice.quiescent] at hq

/-! ### Quiescent runs -/

inductive HQRun : HistoryWorld → HistoryWorld → Prop
  | refl (w : HistoryWorld) : HQRun w w
  | step {w w₁ w₂ : HistoryWorld} {c : HChoice} : c.quiescent = true → w.next c = some w₁ → HQRun w₁ w₂ → HQRun w w₂

theorem HQRun.trans {a b c : HistoryWorld} (r1 : HQRun a b) (r2 : HQRun b c) : HQRun a c := by
  induction r1 with
  | refl => exact r2
  | step hq hn _ ih => exact .step hq hn (ih r2)

theorem HQRun.single {w w' : HistoryWorld} {c : HChoice} (hq : c.quiescent = true) (hn : w.next c = some w') :
    HQRun w w' := .step hq hn (.refl _)

theorem HQRun.reachable {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) : HReachable w' := by
  induction r with
  | refl => exact h
  | step _ hn _ ih => exact ih (.step h hn)

theorem HQRun.measure {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) :
    MLe (mu w') (mu w) ∧ w'.viewing = w.viewing := by
  induction r with
  | refl => exact ⟨MLe.refl _, rfl⟩
  | step hq hn _ ih =>
    have h1 := quiescent_mu (holesOk_always h) (hInvAll_always h).1 (hInvAll_always h).2.2 hq hn
    have h2 := ih (.step h hn)
    exact ⟨h2.1.trans h1.1, h2.2.trans h1.2⟩

/-! ### The drain -/

def isTimer : History.Input Token → Bool
  | .timerFired _ => true
  | _ => false

def tfCount (w : HistoryWorld) : Nat := (w.inbox.filter isTimer).length

def fbCount (l : List (History.Input Token)) : Nat := (l.filter fedBack).length

def drainW (w : HistoryWorld) : Nat :=
  match w.core with
  | some s => hmW s + hEffSum w.effects + 2 * w.requests.length + 2 * w.confirms.length + fbCount w.inbox
  | none => 0

def stale (w : HistoryWorld) (e : Entry) : Bool :=
  !(w.viewing.contains (e.key.peer, e.sp) && w.firstHole e.key.peer e.sp == some e)

/-- Nothing in flight but timers, and every want a viewed space's first hole. -/
def Settled (w : HistoryWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.confirms = [] ∧ w.inbox = [] ∧ w.wanted.find? (stale w) = none

def DrainLt (w' w : HistoryWorld) : Prop :=
  tfCount w' < tfCount w ∨ (tfCount w' ≤ tfCount w ∧ drainW w' < drainW w)

theorem fbCount_append (a b : List (History.Input Token)) : fbCount (a ++ b) = fbCount a + fbCount b := by
  simp [fbCount, List.filter_append]

theorem tfCount_le_filter (w : HistoryWorld) (p : History.Input Token → Bool) (hp : ∀ x, isTimer x = true → p x = true) :
    ((w.inbox.filter p).filter isTimer).length = tfCount w := by
  unfold tfCount
  rw [List.filter_filter]
  congr 1
  apply List.filter_congr
  intro x _
  cases h : isTimer x <;> simp [h, hp x]

theorem wanted_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry} (he : e ∈ w.wanted) :
    (Source.view, e) ∈ s.wanted := by
  simp only [HistoryWorld.wanted, hc, Option.map_some, Option.getD_some, List.mem_filterMap] at he
  obtain ⟨⟨src, e'⟩, hm, hx⟩ := he
  split at hx
  · rename_i hs; simp at hs hx; subst hs; subst hx; exact hm
  · cases hx

theorem drain_unwant {w : HistoryWorld} {s : HState} (hc : w.core = some s) (m : HMOn w s) {e : Entry}
    (he : e ∈ w.wanted) : DrainLt (w.feed (.unwanted .view e)) w := by
  right
  rw [feed_some w _ hc]
  have := unwanted_weight s .view e m.facts (wanted_mem hc he)
  refine ⟨Nat.le_refl _, ?_⟩
  simp only [drainW, hc, State.step, hEffSum, List.map_append, List.sum_append] at this ⊢
  omega

/-- The inbox a cancel keeps. -/
def cancelKeep (t : Token) : History.Input Token → Bool
  | .answered t' _ | .candidates t' _ | .confirmed t' _ | .confirmFailed t' _ => t' != t
  | _ => true

theorem drain_perform {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : History.Effect Token}
    {rest : List (History.Effect Token)} (he : w.effects = e :: rest) :
    DrainLt ({ w with effects := w.effects.eraseIdx 0 }.performEffect e) w := by
  right
  have hw : w.effects.eraseIdx 0 = rest := by rw [he]; rfl
  rw [hw]
  cases e with
  | send t entry b =>
    simp only [HistoryWorld.performEffect, drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons,
      List.length_append, List.length_singleton]
    omega
  | startTimer t ms =>
    simp only [HistoryWorld.performEffect, drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons]
    omega
  | cancel t =>
    have hW : { w with effects := rest }.performEffect (.cancel t) =
        { w with effects := rest, requests := w.requests.filter (·.1 != t),
                 confirms := w.confirms.filter (·.1 != t), inbox := w.inbox.filter (cancelKeep t) } := rfl
    rw [hW]
    simp only [drainW, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons]
    refine ⟨Nat.le_of_eq (tfCount_le_filter w _ (fun x hx => by cases x <;> simp_all [isTimer, cancelKeep])), ?_⟩
    have h1 := List.length_filter_le (fun q : Token × Entry × Bounds × Nat => q.1 != t) w.requests
    have h2 := List.length_filter_le (fun q : Token × Option Token × Nat × List Nat => q.1 != t) w.confirms
    have h3 : fbCount (w.inbox.filter (cancelKeep t)) ≤ fbCount w.inbox := by
      unfold fbCount; rw [List.filter_filter]
      exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)
    omega
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, _, heq⟩ := readCandidates_shape { w with effects := rest } t entry closed ids content
    rw [heq]
    simp only [drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons, fbCount_append]
    refine ⟨by simp [List.filter_append, isTimer], ?_⟩
    simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
    omega
  | confirm t entry batch content =>
    obtain ⟨an, _, heq⟩ := confirm_shape { w with effects := rest } t entry batch content
    rw [heq]
    simp only [drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons, List.length_append,
      List.length_singleton]
    omega
  | commit t plan =>
    obtain ⟨st, an, r, _, heq⟩ := commit_shape { w with effects := rest } t plan
    simp only [HistoryWorld.performEffect]
    rw [heq]
    simp only [drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons, fbCount_append]
    refine ⟨by simp [List.filter_append, isTimer], ?_⟩
    simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
    omega

theorem next_core {w w' : HistoryWorld} {c : HChoice} (hn : w.next c = some w') (hc : w.core.isSome = true) :
    w'.core.isSome = true := by
  have hfeed : ∀ (v : HistoryWorld) (x : History.Input Token), v.core.isSome = true → (v.feed x).core.isSome = true :=
    fun v x hv => by
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hv
      rw [feed_some v x hs]; rfl
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    rw [(perform_facts _ e).core]; exact hc
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases content.bind w.record? <;> exact hc
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | deliver i =>
    simp only [HistoryWorld.next, hc, ite_true, Option.map_eq_some_iff] at hn
    obtain ⟨x, _, rfl⟩ := hn
    exact hfeed _ x hc
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact hfeed _ _ hc
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ hc
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact hfeed _ _ hc
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ hc
  | viewOn peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact hc
  | viewOff peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨_, _, hn⟩ := hn
    split at hn
    · split at hn
      · cases hn; exact hc
      · cases hn; exact hc
    · cases hn
  | newMessages peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨_, _, hn⟩ := hn
    split at hn
    · split at hn
      · cases hn; exact hc
      · cases hn; exact hc
    · cases hn
  | deliverOwed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨_, _, hn⟩ := hn
    split at hn
    · cases hn
    · cases hn; exact hc
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn; exact hc
  | resetPastNoTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | resetPast peer top =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | channelReset peer how =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | dialogTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
    obtain ⟨c, _, top, _, rfl⟩ := hn
    exact hc
  | link peer sp id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
      · cases hn; exact hfeed _ _ hc
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ hc

/-- One step of the drain, whichever comes first: a stale want withdrawn, the first effect performed, the first request
answered, the first confirmation answered, the first input delivered. -/
theorem hDrain_step {w : HistoryWorld} (h : HReachable w) {s : HState} (hc : w.core = some s) (hns : ¬ Settled w) :
    ∃ c w', c.quiescent = true ∧ w.next c = some w' ∧ DrainLt w' w := by
  have m := (hmInv_always h).on s hc
  cases hf : w.wanted.find? (stale w) with
  | some e =>
    refine ⟨.unwant, _, rfl, ?_, drain_unwant hc m (List.mem_of_find?_eq_some hf)⟩
    simp only [HistoryWorld.next]
    have : (w.wanted.find? fun e => !(w.viewing.contains (e.key.peer, e.sp) && w.firstHole e.key.peer e.sp == some e)) =
        some e := hf
    rw [this]; rfl
  | none =>
    cases he : w.effects with
    | cons e rest =>
      refine ⟨.perform 0, _, rfl, ?_, drain_perform hc he⟩
      simp [HistoryWorld.next, he]
    | nil =>
    cases hr : w.requests with
    | cons q rest =>
      obtain ⟨t, entry, b, g⟩ := q
      refine ⟨.answer 0, _, rfl, by simp [HistoryWorld.next, hr]; rfl, Or.inr ⟨?_, ?_⟩⟩
      · simp [tfCount, List.filter_append, isTimer]
      · simp only [drainW, hc, hr, List.eraseIdx_cons_zero, List.length_cons, fbCount_append]
        simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
        omega
    | nil =>
    cases hcf : w.confirms with
    | cons q rest =>
      obtain ⟨t, content, peer, batch⟩ := q
      have hW : ∃ an g, w.next (.confirmAnswer 0) = some { w with answered := an, confirms := rest, inbox := w.inbox ++ [.confirmed t g] } := by
        simp only [HistoryWorld.next, hcf, List.getElem?_cons_zero, Option.map_some, Option.some.injEq,
          List.eraseIdx_cons_zero]
        cases content.bind w.record? with
        | none => exact ⟨w.answered, _, rfl⟩
        | some r => exact ⟨_, _, rfl⟩
      obtain ⟨an, g, hW⟩ := hW
      refine ⟨.confirmAnswer 0, _, rfl, hW, Or.inr ⟨?_, ?_⟩⟩
      · simp [tfCount, List.filter_append, isTimer]
      · simp only [drainW, hc, hcf, List.length_cons, fbCount_append]
        simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
        omega
    | nil =>
    cases hi : w.inbox with
    | cons x rest =>
      have hn : w.next (.deliver 0) = some ({ w with inbox := rest }.feed x) := by
        simp only [HistoryWorld.next, hc, Option.isSome_some, ite_true, hi, List.getElem?_cons_zero, Option.map_some,
          List.eraseIdx_cons_zero]
      refine ⟨.deliver 0, _, rfl, hn, ?_⟩
      rw [feed_some _ x (by exact hc)]
      cases hx : isTimer x
      · -- a fed-back input: the machine's weight drops below the input's own
        have hk := m.kinds x (by rw [hi]; exact List.mem_cons_self ..)
        have hfb : fedBack x = true := by cases x <;> simp_all [inItem, isTimer, fedBack]
        have hw := row_weight s x m.facts hfb
        right
        refine ⟨by simp [tfCount, hi, hx], ?_⟩
        simp only [drainW, hc, hi, hEffSum, List.map_append, List.sum_append, List.eraseIdx_cons_zero] at hw ⊢
        simp only [fbCount, List.filter_cons, hfb, ite_true, List.length_cons]
        omega
      · left
        simp [tfCount, hi, hx]
    | nil =>
    exact absurd ⟨he, hr, hcf, hi, hf⟩ hns

/-- The drain: from a reachable world whose core runs, quiescent steps reach a settled one. -/
theorem hDrain : ∀ (a : Nat) (w : HistoryWorld), tfCount w < a → ∀ (b : Nat), drainW w < b → HReachable w →
    w.core.isSome = true → ∃ w', HQRun w w' ∧ Settled w' ∧ w'.core.isSome = true
  | 0, _, ha, _, _, _, _ => absurd ha (Nat.not_lt_zero _)
  | a + 1, w, ha, 0, hb, _, _ => absurd hb (Nat.not_lt_zero _)
  | a + 1, w, ha, b + 1, hb, h, hc => by
    by_cases hs : Settled w
    · exact ⟨w, .refl w, hs, hc⟩
    · obtain ⟨s, hcs⟩ := Option.isSome_iff_exists.mp hc
      obtain ⟨c, w', hq, hn, hlt⟩ := hDrain_step h hcs hs
      have h' := HReachable.step h hn
      have hc' := next_core hn hc
      rcases hlt with hlt | ⟨hle, hlt⟩
      · obtain ⟨w'', r, hs'', hc''⟩ := hDrain a w' (by omega) (drainW w' + 1) (by omega) h' hc'
        exact ⟨w'', .step hq hn r, hs'', hc''⟩
      · obtain ⟨w'', r, hs'', hc''⟩ := hDrain (a + 1) w' (by omega) b (by omega) h' hc'
        exact ⟨w'', .step hq hn r, hs'', hc''⟩

/-! ### From a settled world: the first hole's fill -/

theorem settled_running {w : HistoryWorld} {s : HState} (m : HMOn w s) (hs : Settled w) : s.running = [] := by
  obtain ⟨he, hr, hcf, hi, _⟩ := hs
  cases hrun : s.running with
  | nil => rfl
  | cons f rest =>
    have := m.ev_run f (by rw [hrun]; exact List.mem_cons_self ..)
    rw [mem_items, he, hr, hcf, hi] at this
    simp only [List.not_mem_nil, false_and, exists_false, false_or] at this
    obtain ⟨t, _, ht⟩ := this
    have := congrArg Prod.snd ht
    simp only at this
    unfold stageKind at this
    split at this <;> omega

theorem settled_timer {w : HistoryWorld} (hs : Settled w) {n : Nat} (h : (n, 4) ∈ items w) :
    ∃ t ∈ w.timers, t.n = n := by
  obtain ⟨he, hr, hcf, hi, _⟩ := hs
  rw [mem_items, he, hr, hcf, hi] at h
  simp only [List.not_mem_nil, false_and, exists_false, false_or, Prod.mk.injEq] at h
  obtain ⟨t, ht, h1, _⟩ := h
  exact ⟨t, ht, h1⟩

/-- The view's entry for a chat's hole topped at `h2` in space `sp`. -/
def holeEntry (p : Nat) (sp : Space) (h2 : Nat) (rc : Bool) : Entry :=
  { key := { peer := p, thread := sp.1, space := sp.2 }, direction := .range h2 1, count := hCount,
    shape := { reconciles := rc } }

theorem foldl_mem_gen {α : Type} (f : Option α → α → Option α) (hf : ∀ b y, f b y = some y ∨ f b y = b) :
    ∀ (l : List α) (b : Option α) {x : α}, l.foldl f b = some x → x ∈ l ∨ b = some x
  | [], b, x, h => Or.inr h
  | y :: rest, b, x, h => by
    simp only [List.foldl_cons] at h
    rcases foldl_mem_gen f hf rest _ h with h' | h'
    · exact Or.inl (List.mem_cons_of_mem _ h')
    · rcases hf b y with h2 | h2
      · rw [h2] at h'; cases h'; exact Or.inl List.mem_cons_self
      · rw [h2] at h'; exact Or.inr h'

theorem foldl_some_gen {α : Type} (f : Option α → α → Option α) (hf : ∀ b y, (f b y).isSome = true) :
    ∀ (l : List α) (b : Option α), l ≠ [] → (l.foldl f b).isSome = true
  | [], _, h => absurd rfl h
  | y :: rest, b, _ => by
    simp only [List.foldl_cons]
    cases rest with
    | nil => exact hf b y
    | cons z rest' => exact foldl_some_gen f hf (z :: rest') _ (by simp)

/-- A chat's space with a hole has a first hole: its entry asks from one of the space's holes' top. -/
theorem firstHole_spec {w : HistoryWorld} {p : Nat} {sp : Space} (hh : (w.store p).holesIn sp ≠ []) :
    ∃ x ∈ (w.store p).holesIn sp, w.firstHole p sp = some (holeEntry p sp x.2 (w.reconciles p)) := by
  unfold HistoryWorld.firstHole
  simp only
  split
  · rename_i x heq
    refine ⟨x, ?_, rfl⟩
    rcases foldl_mem_gen _ (fun b y => by
        cases b with
        | none => exact Or.inl rfl
        | some z => by_cases hz : z.2 < y.2 <;> simp [hz]) _ _ heq with hm | hm
    · exact hm
    · cases hm
  · rename_i heq
    revert heq
    refine fun heq => ?_
    have key : ∀ {α : Type} (f : Option α → α → Option α) (l : List α), (∀ b y, (f b y).isSome = true) → l ≠ [] →
        l.foldl f none ≠ none := fun f l hf hl h => by
      have := foldl_some_gen f hf l none hl; rw [h] at this; cases this
    exact (key _ _ (fun b y => by
      cases b with
      | none => rfl
      | some z => by_cases hz : z.2 < y.2 <;> simp [hz]) hh heq).elim

theorem startAll_idle_none : ∀ (n : Nat) (s : HState), s.next = none → s.startAll n = Stepped.none s
  | 0, s, _ => rfl
  | n + 1, s, h => by
    simp only [State.startAll]
    have : s.startOne = none := by simp [State.startOne, h]
    rw [this]

/-- `start` when only `e`'s wants could start: it starts one of them, or nothing if none is ready. -/
theorem start_only {s : HState} {e : Entry} (hready : ∀ x ∈ s.wanted, s.ready x.1 x.2 = true → x.2 = e) :
    (∃ src, s.start = ⟨startedState s src e, #[.send s.token e (bounds e.direction e.count)]⟩) ∨
      s.start = Stepped.none s := by
  cases hn : s.next with
  | none => right; exact startAll_idle_none _ s hn
  | some x =>
    left
    obtain ⟨hxm, hxr⟩ := next_mem hn
    have hxe := hready x hxm hxr
    obtain ⟨src, e'⟩ := x
    simp only at hxe; subst hxe
    refine ⟨src, ?_⟩
    have hlen : s.wanted.length = (s.wanted.length - 1) + 1 := by
      have := List.length_pos_of_mem hxm; omega
    unfold State.start
    rw [hlen]
    simp only [State.startAll]
    have h1 : s.startOne = some ⟨startedState s src e', #[.send s.token e' (bounds e'.direction e'.count)]⟩ := by
      simp [State.startOne, hn, startedState]
    rw [h1]
    have hidle : (startedState s src e').next = none := by
      rw [next_none_iff]
      unfold readyCount
      rw [List.length_eq_zero_iff, List.filter_eq_nil_iff]
      intro y hy hry
      have hr := ready_started hry
      have := hready y hy hr
      rw [← this] at hry
      rw [not_ready_started] at hry
      cases hry
    show Stepped.andThen _ _ = _
    simp only [Stepped.andThen]
    rw [startAll_idle_none _ _ hidle]
    simp [Stepped.none]

theorem not_ready_of_idle {s : HState} (h : s.next = none) {x : Source × Entry} (hx : x ∈ s.wanted) :
    s.ready x.1 x.2 = false := by
  rw [next_none_iff] at h
  unfold readyCount at h
  rw [List.length_eq_zero_iff, List.filter_eq_nil_iff] at h
  cases hr : s.ready x.1 x.2
  · rfl
  · exact absurd hr (h x hx)

theorem ready_of_free {s : HState} (hr : s.running = []) {e : Entry} (hp : s.isPaused e = false)
    (hb : s.backingOff e = false) (src : Source) : s.ready src e = true := by
  simp [State.ready, State.busy, State.preloading, hr, hp, hb, preloadSlots]

theorem eq_of_nodup_filterMap {α β : Type} (g : α → Option β) : ∀ {l : List α}, (l.filterMap g).Nodup →
    ∀ {x y : α} {v : β}, x ∈ l → y ∈ l → g x = some v → g y = some v → x = y
  | [], _, _, _, _, hx, _, _, _ => by simp at hx
  | z :: rest, h, x, y, v, hx, hy, hgx, hgy => by
    simp only [List.filterMap_cons] at h
    have hrest : (rest.filterMap g).Nodup := by
      split at h
      · exact h
      · exact (List.nodup_cons.mp h).2
    rcases List.mem_cons.mp hx with h1 | h1
    · rcases List.mem_cons.mp hy with h2 | h2
      · rw [h1, h2]
      · subst h1; rw [hgx] at h
        exact absurd (List.mem_filterMap.mpr ⟨y, h2, hgy⟩) (List.nodup_cons.mp h).1
    · rcases List.mem_cons.mp hy with h2 | h2
      · subst h2; rw [hgy] at h
        exact absurd (List.mem_filterMap.mpr ⟨x, h1, hgx⟩) (List.nodup_cons.mp h).1
      · exact eq_of_nodup_filterMap g hrest h1 h2 hgx hgy

theorem paused_tok_unique {s : HState} (hm : MFacts s) {q q' : Entry × Token} (hq : q ∈ s.paused)
    (hq' : q' ∈ s.paused) (h : q.2 = q'.2) : q = q' := by
  have hn : (s.paused.map (·.2.n)).Nodup :=
    hm.nodup.sublist ((List.sublist_append_right _ _).trans (List.sublist_append_left _ _))
  exact eq_of_nodup_map (·.2.n) hn hq hq' (by simp [h])

theorem paused_entry_unique {s : HState} (hm : MFacts s) {q q' : Entry × Token} (hq : q ∈ s.paused)
    (hq' : q' ∈ s.paused) (h : q.1 = q'.1) : q = q' := eq_of_nodup_map (·.1) hm.pausedOnce hq hq' h

theorem waiting_tok_unique {s : HState} (hm : MFacts s) {y y' : Waiting} {t : Token} (hy : y ∈ s.waiting)
    (hy' : y' ∈ s.waiting) (h : y.timer = some t) (h' : y'.timer = some t) : y = y' := by
  have hn : (s.waiting.filterMap (·.timer.map (·.n))).Nodup := hm.nodup.sublist (List.sublist_append_right _ _)
  exact eq_of_nodup_filterMap _ hn (v := t.n) hy hy' (by simp [h]) (by simp [h'])

theorem waiting_entry_unique {s : HState} (hm : MFacts s) {y y' : Waiting} (hy : y ∈ s.waiting)
    (hy' : y' ∈ s.waiting) (h : y.entry = y'.entry) : y = y' := eq_of_nodup_map (·.entry) hm.waitingOnce hy hy' h

theorem timer_index {w : HistoryWorld} {t : Token} (h : t ∈ w.timers) : ∃ j : Nat, w.timers[j]? = some t :=
  List.mem_iff_getElem?.mp h

/-- What the fill of the first hole leaves alone: the stores, the views and the chats. -/
structure Same (w0 w : HistoryWorld) : Prop where
  stores : w.stores = w0.stores
  viewing : w.viewing = w0.viewing
  chats : w.chats = w0.chats
  spaces : w.spaces = w0.spaces

theorem Same.trans {a b c : HistoryWorld} (h1 : Same a b) (h2 : Same b c) : Same a c :=
  ⟨h2.stores.trans h1.stores, h2.viewing.trans h1.viewing, h2.chats.trans h1.chats, h2.spaces.trans h1.spaces⟩

theorem Same.spacesOf {w0 w : HistoryWorld} (h : Same w0 w) : w.spacesOf = w0.spacesOf :=
  funext fun i => spacesOf_congr h.spaces i

theorem Same.store {w0 w : HistoryWorld} (h : Same w0 w) (p : Nat) : w.store p = w0.store p := by
  simp [HistoryWorld.store, h.stores]

theorem Same.firstHole {w0 w : HistoryWorld} (h : Same w0 w) (p : Nat) (sp : Space) :
    w.firstHole p sp = w0.firstHole p sp := by
  have hc : w.chat? p = w0.chat? p := by simp [HistoryWorld.chat?, h.chats]
  unfold HistoryWorld.firstHole
  rw [h.store p, hc]

theorem Same.hV {w0 w : HistoryWorld} (h : Same w0 w) : hV w = hV w0 := by
  have hm : (w.viewing.map fun v => holeCount (w.store v.1) v.2) =
      w0.viewing.map fun v => holeCount (w0.store v.1) v.2 := by
    rw [h.viewing]
    exact List.map_congr_left fun v _ => by rw [h.store v.1]
  unfold Model.hV
  rw [hm]

/-- Nothing in flight and nothing running: the fill of the first hole has not started. -/
structure Pre (w0 w : HistoryWorld) (s : HState) : Prop where
  reach : HReachable w
  core : w.core = some s
  effects : w.effects = []
  requests : w.requests = []
  confirms : w.confirms = []
  inbox : w.inbox = []
  running : s.running = []
  same : Same w0 w

/-- The fill of `e` started alone: its request is the only thing in flight but timers. -/
structure Started (w0 w : HistoryWorld) (e : Entry) : Prop where
  reach : HReachable w
  same : Same w0 w
  shape : ∃ (s : HState) (f : Fill Token), w.core = some s ∧ s.running = [f] ∧ f.entry = e ∧
    (∃ k, f.stage = .request k) ∧ s.nextToken = f.token.n + 1 ∧
    w.effects = [.send f.token e (bounds e.direction e.count)] ∧ w.requests = [] ∧ w.confirms = [] ∧
    w.inbox = [] ∧ ∀ r ∈ w.answered, r.token ≠ f.token

theorem wanted_of_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry}
    (he : (Source.view, e) ∈ s.wanted) : e ∈ w.wanted := by
  simp only [HistoryWorld.wanted, hc, Option.map_some, Option.getD_some, List.mem_filterMap]
  exact ⟨(.view, e), he, by simp⟩

theorem feed_same (w : HistoryWorld) (x : History.Input Token) : Same w (w.feed x) := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl, rfl, rfl⟩

/-- The world after a row that started `e`'s fill alone. -/
def startedWorld (w1 : HistoryWorld) (S : HState) (src : Source) (e : Entry) : HistoryWorld := { w1 with core := some (startedState S src e), effects := w1.effects ++ [.send S.token e (bounds e.direction e.count)] }

theorem started_mk {w0 w1 : HistoryWorld} {S : HState} {src : Source} {e : Entry} (hS : S.running = [])
    (hreach : HReachable (startedWorld w1 S src e))
    (hsame : Same w0 w1) (he : w1.effects = []) (hr : w1.requests = []) (hc : w1.confirms = []) (hi : w1.inbox = [])
    (ha : ∀ r ∈ w1.answered, r.token.n < S.nextToken) : Started w0 (startedWorld w1 S src e) e where
  reach := hreach
  same := ⟨hsame.stores, hsame.viewing, hsame.chats, hsame.spaces⟩
  shape := by
    refine ⟨startedState S src e, { token := S.token, source := src, entry := e, stage := .request (S.failuresOf e) },
      rfl, by simp [startedState, hS], rfl, ⟨_, rfl⟩, rfl, by simp [startedWorld, he], hr, hc, hi, ?_⟩
    intro r hr' heq
    have := ha r hr'
    rw [heq] at this
    simp [State.token] at this

theorem any_congr_mem {α : Type} (p q : α → Bool) : ∀ l : List α, (∀ x ∈ l, p x = q x) → l.any p = l.any q
  | [], _ => rfl
  | x :: rest, h => by
    simp only [List.any_cons, h x List.mem_cons_self, any_congr_mem p q rest (fun y hy => h y (List.mem_cons_of_mem _ hy))]

theorem ready_congr {s s' : HState} (hr : s'.running = s.running) {e : Entry} (hp : s'.isPaused e = s.isPaused e)
    (hb : s'.backingOff e = s.backingOff e) (src : Source) : s'.ready src e = s.ready src e := by
  unfold State.ready State.busy State.preloading
  rw [hr, hp, hb]

theorem timer_of_empty {w : HistoryWorld} (he : w.effects = []) (hi : w.inbox = []) {t : Token}
    (h : (t.n, 4) ∈ items w) : ∃ j : Nat, w.timers[j]? = some t := by
  rw [mem_items, he, hi] at h
  simp only [List.not_mem_nil, false_and, exists_false, false_or, Prod.mk.injEq] at h
  rcases h with ⟨q, _, h⟩ | ⟨q, _, h⟩ | ⟨t', ht', h1, _⟩
  · omega
  · omega
  · exact timer_index (by rw [← token_ext h1]; exact ht')

theorem start_some {s : HState} {e : Entry} (hready : ∀ x ∈ s.wanted, s.ready x.1 x.2 = true → x.2 = e)
    {src : Source} (hm : (src, e) ∈ s.wanted) (hr : s.ready src e = true) :
    ∃ src', s.start = ⟨startedState s src' e, #[.send s.token e (bounds e.direction e.count)]⟩ := by
  rcases start_only hready with h | h
  · exact h
  · have := start_idle s
    rw [h] at this
    have := not_ready_of_idle this hm
    simp only [Stepped.none] at this
    rw [hr] at this; cases this

/-- The world after a fired timer was delivered, its row having started nothing or the fill. -/
def firedWorld (w : HistoryWorld) (j : Nat) : HistoryWorld := { w with timers := w.timers.eraseIdx j, inbox := [] }

theorem fire_deliver {w : HistoryWorld} {s : HState} (hc : w.core = some s) (hi : w.inbox = []) {j : Nat} {t : Token}
    (ht : w.timers[j]? = some t) :
    HQRun w ((firedWorld w j).feed (.timerFired t)) := by
  have h1 : w.next (.fire j) = some { w with timers := w.timers.eraseIdx j, inbox := w.inbox ++ [.timerFired t] } := by
    simp [HistoryWorld.next, ht]
  have h2 : ({ w with timers := w.timers.eraseIdx j, inbox := w.inbox ++ [.timerFired t] } : HistoryWorld).next
      (.deliver 0) = some ((firedWorld w j).feed (.timerFired t)) := by
    simp [HistoryWorld.next, hc, hi, firedWorld]
  exact .step rfl h1 (.single rfl h2)

/-- The fill's only blocker is its backoff: firing and delivering its timer starts it. -/
theorem phase_backoff {w0 w : HistoryWorld} {s : HState} {e : Entry} (P : Pre w0 w s) {src : Source}
    (hew : (src, e) ∈ s.wanted) (hnp : s.isPaused e = false) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  have hnr := not_ready_of_idle m.facts.idle hew
  have hb : s.backingOff e = true := by
    cases hb : s.backingOff e
    · rw [ready_of_free P.running hnp hb] at hnr; cases hnr
    · rfl
  obtain ⟨y0, hy0, hy0e, hy0t⟩ : ∃ y0 ∈ s.waiting, y0.entry = e ∧ y0.timer.isSome = true := by
    simp only [State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hb
    obtain ⟨y0, hy0, h1, h2⟩ := hb
    exact ⟨y0, hy0, h1, h2⟩
  obtain ⟨t, hy0t'⟩ := Option.isSome_iff_exists.mp hy0t
  obtain ⟨j, hj⟩ := timer_of_empty P.effects P.inbox (m.ev_wait y0 hy0 t hy0t')
  have run := fire_deliver P.core P.inbox hj
  have hfc : (firedWorld w j).core = some s := P.core
  rw [feed_some _ _ hfc] at run
  -- the row: no pause has `t`, the backoff does
  have hnp' : (s.paused.any (·.2 == t)) = false := by
    cases h : s.paused.any (·.2 == t)
    · rfl
    · obtain ⟨q, hq, hqt⟩ := List.any_eq_true.mp h
      simp only [beq_iff_eq] at hqt
      exact absurd (by rw [hqt]; exact hy0t') (paused_waiting_disjoint m.facts.nodup hq hy0)
  have hw' : (s.waiting.any (·.timer == some t)) = true := List.any_eq_true.mpr ⟨y0, hy0, by simp [hy0t']⟩
  let clr : Waiting → Waiting := fun w => if w.timer == some t then { w with timer := none } else w
  let S3 : HState := { s with waiting := s.waiting.map clr }
  have hstep : s.step (.timerFired t) = S3.start := by
    simp only [State.step, State.onTimerFired, hnp', hw']; rfl
  have hback : ∀ e', e' ≠ e → S3.backingOff e' = s.backingOff e' := by
    intro e' hne
    simp only [S3, State.backingOff, List.any_map]
    apply any_congr_mem
    intro w' hw''
    simp only [Function.comp, clr]
    split
    · rename_i htw
      have : w' = y0 := waiting_tok_unique m.facts hw'' hy0 (by simpa using htw) hy0t'
      subst this
      simp [hy0e, Ne.symm hne]
    · rfl
  have hready : ∀ x ∈ S3.wanted, S3.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    refine Classical.byContradiction fun hne => ?_
    rw [ready_congr (s := s) (s' := S3) rfl rfl (hback x.2 hne)] at hrx
    rw [not_ready_of_idle m.facts.idle hx] at hrx
    cases hrx
  have hbe : S3.backingOff e = false := by
    simp only [S3, State.backingOff, List.any_map, List.any_eq_false, Function.comp, Bool.and_eq_true, beq_iff_eq,
      not_and]
    intro w' hw'' hwe
    simp only [clr]
    have hwe' : w'.entry = e := by simp only [clr] at hwe; split at hwe <;> exact hwe
    have : w' = y0 := waiting_entry_unique m.facts hw'' hy0 (by rw [hy0e]; exact hwe')
    subst this
    simp [hy0t']
  obtain ⟨src', hst⟩ := start_some hready hew (ready_of_free (s := S3) P.running hnp hbe src)
  rw [hstep, hst] at run
  refine ⟨_, run, ?_⟩
  exact started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl, rfl⟩) P.effects P.requests P.confirms rfl
    (fun r hr => m.fresh_a r hr)

theorem Same.refl (w : HistoryWorld) : Same w w := ⟨rfl, rfl, rfl, rfl⟩

/-- The fill's pause blocks it: firing and delivering the pause's timer starts it, or leaves only its backoff. -/
theorem phase_pause {w0 w : HistoryWorld} {s : HState} {e : Entry} (P : Pre w0 w s) {src : Source}
    (hew : (src, e) ∈ s.wanted) (hp : s.isPaused e = true) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  obtain ⟨p0, hp0, hp0e⟩ : ∃ p0 ∈ s.paused, p0.1 = e := by
    simp only [State.isPaused, List.any_eq_true, beq_iff_eq] at hp
    exact hp
  obtain ⟨j, hj⟩ := timer_of_empty P.effects P.inbox (m.ev_paused p0 hp0)
  have run := fire_deliver P.core P.inbox hj
  have hfc : (firedWorld w j).core = some s := P.core
  rw [feed_some _ _ hfc] at run
  let S3 : HState := { s with paused := s.paused.filter (·.2 != p0.2) }
  have hany : (s.paused.any (·.2 == p0.2)) = true := List.any_eq_true.mpr ⟨p0, hp0, by simp⟩
  have hstep : s.step (.timerFired p0.2) = S3.start := by
    simp only [State.step, State.onTimerFired, hany, ite_true]; rfl
  have hpaused : ∀ e', e' ≠ e → S3.isPaused e' = s.isPaused e' := by
    intro e' hne
    simp only [S3, State.isPaused]
    apply any_filter_of
    intro q hq hqe
    simp only [beq_iff_eq] at hqe
    simp only [bne_iff_ne, ne_eq]
    intro hqt
    have := paused_tok_unique m.facts hq hp0 hqt
    rw [this, hp0e] at hqe
    exact hne hqe.symm
  have hready : ∀ x ∈ S3.wanted, S3.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    refine Classical.byContradiction fun hne => ?_
    rw [ready_congr (s := s) (s' := S3) rfl (hpaused x.2 hne) rfl] at hrx
    rw [not_ready_of_idle m.facts.idle hx] at hrx
    cases hrx
  have hpe : S3.isPaused e = false := by
    simp only [S3, State.isPaused, List.any_eq_false, List.mem_filter, bne_iff_ne, ne_eq, beq_iff_eq, and_imp]
    intro q hq hqt hqe
    exact hqt (by rw [paused_entry_unique m.facts hq hp0 (by rw [hqe, hp0e])])
  rw [hstep] at run
  rcases start_only hready with ⟨src', hst⟩ | hst
  · rw [hst] at run
    exact ⟨_, run, started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl, rfl⟩) P.effects P.requests
      P.confirms rfl (fun r hr => m.fresh_a r hr)⟩
  · rw [hst] at run
    have P' : Pre w0 { firedWorld w j with core := some S3, effects := (firedWorld w j).effects ++ [] } S3 :=
      { reach := by simpa [Stepped.none] using run.reachable P.reach
        core := rfl
        effects := by simp [firedWorld, P.effects]
        requests := P.requests
        confirms := P.confirms
        inbox := rfl
        running := P.running
        same := P.same.trans ⟨rfl, rfl, rfl, rfl⟩ }
    obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
    exact ⟨w', run.trans (by simpa [Stepped.none] using r'), hst'⟩

/-- A viewed space's first hole not yet wanted: the host wants it, which starts it or leaves it paused or backing off. -/
theorem phase_want {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} {sp : Space} (P : Pre w0 w s)
    (hp : (p, sp) ∈ w.viewing) (hfh : w.firstHole p sp = some e) (hnw : e ∉ w.wanted) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  have hn : w.next (.want p sp) = some (w.feed (.wanted .view e)) := by
    simp [HistoryWorld.next, P.core, hp, hfh, hnw]
  have run := HQRun.single rfl hn
  rw [feed_some _ _ P.core] at run
  have hns : (Source.view, e) ∉ s.wanted := fun h => hnw (wanted_of_mem P.core h)
  let S1 : HState := { s with wanted := (.view, e) :: s.wanted }
  have hstep : s.step (.wanted .view e) = S1.start := by
    simp only [State.step, State.onWanted]
    rw [if_neg (by simpa using hns), if_neg (by decide)]
    -- Nothing runs, so nothing gives way to the want.
    have hpre : S1.preempt .view e = Stepped.none S1 := by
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
    exact ⟨_, run, started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl, rfl⟩) P.effects P.requests
      P.confirms P.inbox (fun r hr => m.fresh_a r hr)⟩
  · rw [hst] at run
    have P' : Pre w0 { w with core := some S1, effects := w.effects ++ [] } S1 :=
      { reach := by simpa [Stepped.none] using run.reachable P.reach
        core := rfl
        effects := by simp [P.effects]
        requests := P.requests
        confirms := P.confirms
        inbox := P.inbox
        running := P.running
        same := P.same.trans ⟨rfl, rfl, rfl, rfl⟩ }
    have run' : HQRun w { w with core := some S1, effects := w.effects ++ [] } := by simpa [Stepped.none] using run
    have hew : (Source.view, e) ∈ S1.wanted := List.mem_cons_self
    cases hpe : S1.isPaused e
    · obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩
    · obtain ⟨w', r', hst'⟩ := phase_pause P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩

/-- Phase 1: from nothing in flight and nothing running, a viewed space's first hole's fill starts alone. -/
theorem phase1 {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} {sp : Space} (P : Pre w0 w s)
    (hp : (p, sp) ∈ w.viewing) (hfh : w.firstHole p sp = some e) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  by_cases hw : e ∈ w.wanted
  · have hew := wanted_mem P.core hw
    cases hpe : s.isPaused e
    · exact phase_backoff P hew hpe
    · exact phase_pause P hew hpe
  · exact phase_want P hp hfh hw

/-! ### Phase 2: the fill's commit drops the measure -/

theorem hole_ids {S : List Nat} {h2 c : Nat} (h1 : 1 ≤ h2) (htop : h2 ≤ topId) :
    ∀ i ∈ pageOf S (.range h2 1) (bounds (.range h2 1) c), 1 ≤ i ∧ i ≤ h2 := by
  have hne : h2 ≠ int32Max := by have := topId_lt; omega
  intro i hi
  unfold pageOf at hi
  simp only at hi
  split at hi
  · rename_i hle
    have := (List.mem_filter.mp (List.mem_of_mem_take hi)).2
    simp only [bounds, hle, ite_true, Bool.and_eq_true, Nat.blt_eq] at this
    split at this <;> omega
  · rename_i hle
    have := (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_reverse.mp hi)))).2
    simp only [bounds, hle, ite_false, Bool.and_eq_true, Nat.blt_eq, ite_true] at this
    simp only [hne, ite_false] at this
    omega

/-- A first hole's page closes from its oldest id (or 1) up to the hole's top, and holds nothing outside. -/
theorem justified_top {S : List Nat} {p h2 : Nat} {sp : Space} {rc : Bool} (h1 : 1 ≤ h2) (htop : h2 ≤ topId) :
    ∃ x, closedBy (holeEntry p sp h2 rc) (bounds (.range h2 1) hCount)
        (pageOf S (.range h2 1) (bounds (.range h2 1) hCount)) none none false = (x, h2) ∧ 1 ≤ x ∧ x ≤ h2 ∧
      ∀ i ∈ pageOf S (.range h2 1) (bounds (.range h2 1) hCount), x ≤ i ∧ i ≤ h2 := by
  have hids := hole_ids (S := S) (c := hCount) h1 htop
  generalize pageOf S (.range h2 1) (bounds (.range h2 1) hCount) = ids at hids ⊢
  unfold closedBy
  cases hmn : listMin ids with
  | none =>
    have : ids = [] := by cases ids; rfl; simp [listMin] at hmn
    subst this
    refine ⟨1, ?_, Nat.le_refl _, h1, by simp⟩
    have hmin : min h2 topId = h2 := Nat.min_eq_left htop
    have hmin1 : min 1 topId = 1 := Nat.min_eq_left (by decide)
    have hocc : (holeEntry p sp h2 rc).shape.occupied = false := rfl
    simp only [hocc, Bool.false_eq_true, ite_false, bounds]
    split
    · rename_i hle; have : h2 = 1 := by omega
      subst this; simp [hmin1]
    · simp [hmin, h1]
  | some mn =>
    cases hmx : listMax ids with
    | none => cases ids; simp [listMin] at hmn; simp [listMax] at hmx
    | some mx =>
      simp only [holeEntry]
      have hmnm := listMin_mem hmn
      have hmxm := listMax_mem hmx
      by_cases hle : h2 ≤ 1
      · have : h2 = 1 := by omega
        subst this
        have := hids mx hmxm
        refine ⟨1, by simp [hle]; omega, Nat.le_refl _, Nat.le_refl _, fun i hi => hids i hi⟩
      · have := hids mn hmnm
        refine ⟨mn, by simp [hle]; omega, this.1, this.2, fun i hi => ⟨listMin_le hmn i hi, (hids i hi).2⟩⟩

theorem perm_insertByDistance (e x : Nat) : ∀ l : List Nat, (insertByDistance e x l).Perm (x :: l)
  | [] => by simp [insertByDistance]
  | y :: rest => by
    unfold insertByDistance
    split
    · exact List.Perm.refl _
    · exact ((perm_insertByDistance e x rest).cons y).trans (List.Perm.swap x y rest)

theorem perm_orderByDistance (e : Nat) : ∀ l : List Nat, (orderByDistance e l).Perm l
  | [] => by simp [orderByDistance]
  | y :: rest => by
    have ih := perm_orderByDistance e rest
    simp only [orderByDistance, List.foldr_cons] at ih ⊢
    exact (perm_insertByDistance e y _).trans (ih.cons y)

theorem dist_self (e : Nat) : dist e e = 0 := by simp [dist]

theorem dist_pos {z e : Nat} (h : z ≠ e) : 0 < dist z e := by unfold dist; split <;> omega

theorem head_orderByDistance (e : Nat) : ∀ l : List Nat, e ∈ l → ∃ rest, orderByDistance e l = e :: rest
  | [], h => by simp at h
  | y :: rest, h => by
    simp only [orderByDistance, List.foldr_cons]
    by_cases hr : e ∈ rest
    · obtain ⟨r', hr'⟩ := head_orderByDistance e rest hr
      simp only [orderByDistance] at hr'
      rw [hr']
      refine ⟨insertByDistance e y r', ?_⟩
      rw [insertByDistance.eq_2]
      have hd : ¬ (dist y e < dist e e) := by rw [dist_self]; omega
      have hd2 : dist y e = dist e e → ¬ y < e := fun h1 h2 => by
        rw [dist_self] at h1; unfold dist at h1; split at h1 <;> omega
      rw [if_neg (by
        simp only [Bool.or_eq_true, decide_eq_true_eq, Bool.and_eq_true, beq_iff_eq]
        exact fun h => h.elim hd (fun h' => hd2 h'.1 h'.2))]
    · have hy : y = e := by
        rcases List.mem_cons.mp h with h | h
        · exact h.symm
        · exact absurd h hr
      subst hy
      have hperm := perm_orderByDistance y rest
      simp only [orderByDistance] at hperm
      generalize rest.foldr (insertByDistance y) [] = O at hperm ⊢
      cases O with
      | nil => exact ⟨[], rfl⟩
      | cons z r' =>
        have hz : z ≠ y := fun hz => hr (hperm.subset (by rw [hz]; exact List.mem_cons_self))
        refine ⟨z :: r', ?_⟩
        rw [insertByDistance.eq_2, if_pos]
        simp [dist_self, dist_pos hz]

/-- The cut of a confirmation over candidates at or below the edge `h2`, each once: it keeps `h2`. -/
theorem cut_keeps_top {cands : List Nat} (hn : cands.Nodup) {x h2 : Nat} (hx : x ≤ h2) (hin : ∀ c ∈ cands, c ≤ h2)
    (limit : Nat) :
    ∃ c1, (((orderByDistance h2 cands).drop (max 1 limit)).foldl (fun (r : Nat × Nat) id =>
      if id < h2 then (max r.1 (id + 1), r.2) else (r.1, min r.2 (id - 1))) (x, h2)) = (c1, h2) ∧ x ≤ c1 ∧ c1 ≤ h2 := by
  have hperm := perm_orderByDistance h2 cands
  have hnO : (orderByDistance h2 cands).Nodup := hperm.nodup_iff.mpr hn
  have hbelow : ∀ id ∈ (orderByDistance h2 cands).drop (max 1 limit), id < h2 := by
    intro id hid
    have hmem := hperm.subset (List.mem_of_mem_drop hid)
    have := hin id hmem
    refine Nat.lt_of_le_of_ne this fun heq => ?_
    subst heq
    obtain ⟨rest, hr⟩ := head_orderByDistance id cands hmem
    rw [hr] at hid hnO
    have hn1 : max 1 limit = (max 1 limit - 1) + 1 := by omega
    rw [hn1, List.drop_succ_cons] at hid
    exact (List.nodup_cons.mp hnO).1 (List.mem_of_mem_drop hid)
  generalize (orderByDistance h2 cands).drop (max 1 limit) = L at hbelow
  have key : ∀ (L : List Nat) (r : Nat × Nat), (∀ id ∈ L, id < h2) → r.2 = h2 → x ≤ r.1 → r.1 ≤ h2 →
      ∃ c1, L.foldl (fun (r : Nat × Nat) id => if id < h2 then (max r.1 (id + 1), r.2) else (r.1, min r.2 (id - 1)))
        r = (c1, h2) ∧ x ≤ c1 ∧ c1 ≤ h2 := by
    intro L
    induction L with
    | nil => intro r _ h2' h3 h4; exact ⟨r.1, by simp [← h2'], h3, h4⟩
    | cons id rest ih =>
      intro r hL h2' h3 h4
      simp only [List.foldl_cons]
      have hid := hL id List.mem_cons_self
      rw [if_pos hid]
      exact ih _ (fun j hj => hL j (List.mem_cons_of_mem _ hj)) h2' (by simp; omega) (by simp; omega)
  exact key L (x, h2) hbelow rfl (Nat.le_refl _) hx

theorem record_app {w : HistoryWorld} {A : List PageRec} {r : PageRec} (hw : w.answered = A ++ [r])
    (hA : ∀ q ∈ A, q.token ≠ r.token) : w.record? r.token = some r := by
  unfold HistoryWorld.record?
  rw [hw, List.find?_append]
  have : A.find? (·.token == r.token) = none := List.find?_eq_none.mpr (fun q hq => by simp [hA q hq])
  simp [this]

theorem setRecord_app {w : HistoryWorld} {A : List PageRec} {r r' : PageRec} (hw : w.answered = A ++ [r])
    (hA : ∀ q ∈ A, q.token ≠ r.token) (ht : r'.token = r.token) : (w.setRecord r').answered = A ++ [r'] := by
  simp only [HistoryWorld.setRecord, hw, List.map_append, List.map_cons, List.map_nil, ht, beq_self_eq_true, ite_true]
  congr 1
  conv => rhs; rw [← List.map_id A]
  apply List.map_congr_left
  intro q hq
  simp [hA q hq]

theorem step_answered {s : HState} {f : Fill Token} (hr : s.running = [f]) {k : Nat} (hk : f.stage = .request k)
    (c : Token) (ids : List Nat) (t o : Option Nat) :
    s.step (.answered f.token (.page c ids t o false)) =
      s.afterPage f (some c) (closedBy f.entry (bounds f.entry.direction f.entry.count) ids t o false) ids k := by
  simp [State.step, State.fill?, hr, hk, State.onAnswer]

theorem step_candidates {s : HState} {f : Fill Token} (hr : s.running = [f]) {c : Option Token} {cl : Nat × Nat}
    {k : Nat} (hk : f.stage = .reading c cl k) (ids : List Nat) :
    s.step (.candidates f.token ids) = s.onCandidates f c cl k ids := by
  simp [State.step, State.fill?, hr, hk]

theorem step_confirmed {s : HState} {f : Fill Token} (hr : s.running = [f]) {c : Option Token} {cl : Nat × Nat}
    {k : Nat} (hk : f.stage = .confirming c cl k) (gone : List Nat) :
    s.step (.confirmed f.token gone) = s.onConfirmed f c cl gone := by
  simp [State.step, State.fill?, hr, hk]

theorem replace_single {s : HState} {f : Fill Token} (hr : s.running = [f]) (st : Stage Token) :
    (s.replace f st).running = [{ f with token := s.token, stage := st }] ∧
      (s.replace f st).nextToken = s.nextToken + 1 := by
  simp [State.replace, hr]

theorem listMax_getD_le {l : List Nat} {B : Nat} (h : ∀ j ∈ l, j ≤ B) : (listMax l).getD 0 ≤ B := by
  cases hm : listMax l with
  | none => simp
  | some m => simpa using h m (listMax_mem hm)

theorem provenIn_main_eq {m : Nat → List Space} (hm : ∀ i, Space.main ∈ m i) (s : HStore) :
    s.provenIn m Space.main = s.proven := by
  have h : s.stored.filter (fun i => (m i).contains Space.main) = s.stored :=
    List.filter_eq_self.mpr fun i _ => by simpa using hm i
  unfold HStore.provenIn HStore.newestIn HStore.proven
  rw [h, markIn_main]
  omega

/-- A main fill's close that stored no new id and raised no anchor: I-2 keeps no window, so the close takes every id
of its range out of the main history. -/
theorem commitMain_close {m : Nat → List Space} {s X4 : HStore} {page gone answer : List Nat}
    {closed : Nat × Nat} {n₀ : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      s2.anchor = (s.storePage page closed).anchor ∧ (∀ i, s2.hole i ↔ (s.storePage page closed).hole i) ∧
      (∀ sp, sp ≠ Space.main → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != Space.main) ∧ s.anchor + 1 ≤ i ∧
          i ≤ closed.1 - 1) ∧
      X4 = (uncovered (clipTo s2.holes (keptBelowNewer s2 answer closed n₀)) closed.1 closed.2).foldl
          (fun t p => t.removeTags p.1 p.2) (s2.closeFill answer closed n₀))
    (hfresh : ∀ j ∈ page, j ∈ s.stored) (hn0 : s.proven ≤ n₀) (hanc : X4.anchor ≤ s.anchor) {i : Nat}
    (hc1 : closed.1 ≤ i) (hc2 : i ≤ closed.2) : ¬ X4.hole i := by
  obtain ⟨s2, hs2s, _, _, _, _, hX4⟩ := hsh
  have hme4 : MainEq X4 (s2.closeFill answer closed n₀) := by rw [hX4]; exact foldl_removeTags_mainEq _ _
  rw [MainEq.hole hme4, hole_closeFill]
  have hs2a : s2.anchor ≤ s.anchor := by
    have h1 : s2.anchor ≤ (s2.closeFill answer closed n₀).anchor := by
      unfold HStore.closeFill
      refine Nat.le_trans (Nat.le_of_eq ?_) (anchor_le_raised _)
      rfl
    have h2 := hme4.anchor
    omega
  have hs2p : s2.proven ≤ n₀ := by
    have h1 : (listMax s2.stored).getD 0 ≤ s.proven := listMax_getD_le fun j hj => by
      rcases ((hs2s j).mp hj).1 with h | h
      · exact stored_le_proven h
      · exact stored_le_proven (hfresh j h)
    have h2 := anchor_le_proven s
    unfold HStore.proven at h1 h2 hn0 ⊢
    omega
  have hk : keptBelowNewer s2 answer closed n₀ = none := by
    unfold keptBelowNewer
    simp only
    rw [if_neg]
    simp only [Bool.and_eq_true, decide_eq_true_eq, not_and]
    intro h
    omega
  rintro ⟨_, hc | ⟨lo, hi, hkk, _⟩⟩
  · exact hc ⟨hc1, hc2⟩
  · rw [hk] at hkk; cases hkk

theorem newestIn_le_of {s t : HStore} {m : Nat → List Space} {sp : Space} (h : ∀ j ∈ t.stored, j ∈ s.stored) :
    t.newestIn m sp ≤ s.newestIn m sp := by
  show (listMax (t.stored.filter fun i => (m i).contains sp)).getD 0 ≤ s.newestIn m sp
  exact listMax_getD_le fun j hj => by
    obtain ⟨hj1, hj2⟩ := List.mem_filter.mp hj
    exact le_newestIn (h j hj1) (by simpa using hj2)

/-- Another space's fill whose close stored no new id and raised no anchor: I-2 keeps no window in its space, so the
close takes every id of its range out of the space. -/
theorem commitOther_close {m : Nat → List Space} {s X : HStore} {spf : Space} (hspf : spf ≠ Space.main) {ch : Bool}
    {page gone answer : List Nat} {closed : Nat × Nat} {n₀ : Nat}
    (hsh : ∃ s2 : HStore,
      (∀ j, j ∈ s2.stored ↔ (j ∈ s.stored ∨ j ∈ page) ∧ j ∉ gone) ∧ s2.marks = s.marks ∧
      (∀ i, s.anchor < i → i ≤ s2.anchor → ¬ s2.hole i) ∧ s.anchor ≤ s2.anchor ∧
      (∀ sp, sp ≠ Space.main → sp ≠ spf → ∀ i, s2.holeIn sp i ↔ s.holeIn sp i ∨
        ∃ j ∈ (page.filter (fun i => !s.stored.contains i)).filter (s.anchor + 1 < ·), sp ∈ (m j).filter (· != spf) ∧ s.anchor + 1 ≤ i ∧
          i ≤ j - 1) ∧
      (∀ i, s2.holeIn spf i ↔ s.holeIn spf i ∨
        ∃ h, listMax page = some h ∧ s.fillFloor m spf + 1 ≤ i ∧ i ≤ provenFrom page closed h - 1) ∧
      X = (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed
        (keptBelowNewerIn s2 m spf answer closed n₀))).markAfter s2 m spf ch answer closed n₀)
    (hfresh : ∀ j ∈ page, j ∈ s.stored) (hn0 : s.provenIn m spf ≤ n₀) (hanc : X.anchor ≤ s.anchor) {i : Nat}
    (hc1 : closed.1 ≤ i) (hc2 : i ≤ closed.2) : ¬ X.holeIn spf i := by
  obtain ⟨s2, hs2s, hs2m, _, _, _, _, hX'⟩ := hsh
  obtain ⟨mk, hmk⟩ := markAfter_shape (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed
    (keptBelowNewerIn s2 m spf answer closed n₀))) s2 m spf ch answer closed n₀
  rw [hmk] at hX'
  have hXa : X.anchor = s2.anchor := by rw [hX']; exact (withHolesIn_mainEq s2 hspf _).anchor
  have hnew : s2.newestIn m spf ≤ s.newestIn m spf := newestIn_le_of fun j hj => by
    rcases ((hs2s j).mp hj).1 with h | h
    · exact h
    · exact hfresh j h
  have hmk2 := markIn_of_marks hs2m spf
  have hk : keptBelowNewerIn s2 m spf answer closed n₀ = none := by
    unfold keptBelowNewerIn
    simp only
    rw [if_neg]
    simp only [Bool.and_eq_true, decide_eq_true_eq, not_and]
    intro h
    unfold HStore.provenIn at h hn0
    omega
  have hX : X.holeIn spf i ↔ (s2.withHolesIn spf (closeSkipping (s2.holesIn spf) closed
      (keptBelowNewerIn s2 m spf answer closed n₀))).holeIn spf i := by rw [hX']; exact Iff.rfl
  rw [hX, holeIn_withHolesIn_same, hk]
  intro h'
  rcases ((inHole_closeSkipping _ closed none (fun lo hi h => by cases h) i).mp h').2 with hc | ⟨lo, hi, hkk, _⟩
  · exact hc ⟨hc1, hc2⟩
  · cases hkk

/-- The fill's commit, sent when its space proved what it proves now (`hn0`), closing a range that holds an id under a
hole of its viewed space: the measure drops. A commit storing a server id the store lacked drops the unstored ids; one
raising the chat's anchor drops the anchors' gap; any other stores no new id and raises nothing, so I-2 keeps no window
(the space proves no more than at the send), the close takes the id out of the space, and nothing else is held anew. -/
theorem commit_progress {W : HistoryWorld} (hh : HolesOk W) (hi : HInv W) (hao : AnchorOk W) {t : Token}
    {plan : Plan Token} {r : PageRec} (hcont : plan.content = some r.token) (hrec : W.record? r.token = some r)
    (hgaps : r.gaps = W.gaps) (hval : r.entry.shape.validates = false) (hok : W.closeOk r plan.closed = true)
    (hp : (r.entry.key.peer, r.entry.sp) ∈ W.viewing)
    (hn0 : (W.store r.entry.key.peer).provenIn W.spacesOf r.entry.sp ≤ r.newest) {i : Nat}
    (hih : (W.store r.entry.key.peer).holeIn r.entry.sp i) (hc1 : plan.closed.1 ≤ i) (hc2 : i ≤ plan.closed.2) :
    MLt (mu (W.commit t plan)) (mu W) := by
  have hrm := (record?_mem hrec).1
  have okR := hi.records r hrm hgaps
  have hW : W.commit t plan = { W.writeStore r.entry.key.peer (W.fillToTop r
      (r.ids.filter fun i => !W.deleted.contains (r.entry.key.peer, i))
      (commitStoreIn W.spacesOf r.entry.sp (!W.reconciles r.entry.key.peer) (W.store r.entry.key.peer)
        (r.ids.filter fun i => !W.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids plan.closed
        r.newest)) with
      answered := W.answered.filter (·.token != r.token),
      inbox := W.inbox ++ [History.Input.committed t .applied] } := by
    unfold HistoryWorld.commit
    simp only [hcont, Option.bind_some, hrec, hval, hgaps, bne_self_eq_false, Bool.false_eq_true, ite_false, hok,
      ite_true]
  rw [hW]
  generalize hpage : r.ids.filter (fun i => !W.deleted.contains (r.entry.key.peer, i)) = page
  generalize hX4 : commitStoreIn W.spacesOf r.entry.sp (!W.reconciles r.entry.key.peer) (W.store r.entry.key.peer)
    page (r.gone.getD []) r.ids plan.closed r.newest = X4
  have hst : ∀ q, ({ W.writeStore r.entry.key.peer (W.fillToTop r page X4) with
      answered := W.answered.filter (·.token != r.token),
      inbox := W.inbox ++ [History.Input.committed t .applied] } : HistoryWorld).store q =
      if q = r.entry.key.peer then (W.fillToTop r page X4).raised else W.store q := fun q => store_setStore _ _ _ _
  have hpageS : ∀ j ∈ page, j ∈ W.serverIds r.entry.key.peer := fun j hj => by
    rw [← hpage] at hj
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hj
    rcases okR.ids j h1 with h' | h'
    · exact h'
    · simp [h'] at h2
  have hgone : ∀ i ∈ W.serverIds r.entry.key.peer, i ∉ r.gone.getD [] := fun i hs hg' => by
    cases hg : r.gone with
    | none => rw [hg] at hg'; cases hg'
    | some g => rw [hg] at hg'; exact (okR.gone g hg i hg').1 hs
  have hpsub : ∀ j ∈ page, j ∈ r.ids := fun j hj => by rw [← hpage] at hj; exact (List.mem_filter.mp hj).1
  have hXs : ∀ j, j ∈ ((W.fillToTop r page X4).raised).stored ↔
      (j ∈ (W.store r.entry.key.peer).stored ∨ j ∈ page) ∧ j ∉ r.gone.getD [] := by
    by_cases hspm : r.entry.sp = Space.main
    · have hsh := commitMain_shape W.spacesOf (!W.reconciles r.entry.key.peer) (W.store r.entry.key.peer) page
        (r.gone.getD []) r.ids plan.closed r.newest
      rw [hspm] at hX4
      rw [hX4] at hsh
      exact (commitMain_post hsh (fillToTop_cases W r page X4)).1
    · have hsh := commitOther_shape W.spacesOf hspm (!W.reconciles r.entry.key.peer) (W.store r.entry.key.peer) page
        (r.gone.getD []) r.ids plan.closed r.newest
      rw [hX4] at hsh
      rw [fillToTop_other W hspm]
      exact (commitOther_post hsh).1
  have hkeep : ∀ c ∈ W.chats, c.peer = r.entry.key.peer → ∀ i ∈ c.server,
      i ∈ (W.store r.entry.key.peer).stored → i ∈ ((W.fillToTop r page X4).raised).stored := fun c hcm hcp i hi' hsi =>
    (hXs i).mpr ⟨Or.inl hsi, hgone i (by rw [← hcp, serverIds_of_mem hi.nodup hcm]; exact hi')⟩
  have hbeh : ((W.fillToTop r page X4).raised).behind = (W.store r.entry.key.peer).behind := by
    rw [raised_behind]
    rcases fillToTop_cases W r page X4 with he | ⟨n, _, he⟩
    · rw [he, ← hX4, commitStoreIn_behind]
    · rw [he]
      obtain ⟨a, ha⟩ := raiseTo_eq (X4.copyMainHoles (X4.anchor + 1) n) page
      rw [ha]; show (X4.copyMainHoles _ _).behind = _
      rw [(copyMainHoles_mainEq _ _ _).behind, ← hX4, commitStoreIn_behind]
  have h4 : (W.store r.entry.key.peer).anchor ≤ X4.anchor := by
    rw [← hX4]; exact commitStoreIn_anchor_ge _ _ _ _ _ _ _ _ _
  have hX4a : X4.anchor ≤ ((W.fillToTop r page X4).raised).anchor :=
    Nat.le_trans (fillToTop_anchor_ge _ _ _ _) (anchor_le_raised _)
  refine commit_write_lt hst rfl rfl rfl rfl rfl (staleRecN_filter_le _ _ _) hbeh hkeep (by omega) ?_
  by_cases hnew : ∃ j ∈ page, j ∉ (W.store r.entry.key.peer).stored
  · obtain ⟨j, hj, hjn⟩ := hnew
    obtain ⟨c, hcm, hcp, hjc⟩ := chat_of_serverIds (hpageS j hj)
    exact Or.inl ⟨c, hcm, hcp, j, hjc, hjn, (hXs j).mpr ⟨Or.inr hj, hgone j (hpageS j hj)⟩⟩
  have hfresh : ∀ j ∈ page, j ∈ (W.store r.entry.key.peer).stored := fun j hj =>
    Classical.byContradiction fun hn => hnew ⟨j, hj, hn⟩
  by_cases hA : (W.store r.entry.key.peer).anchor < ((W.fillToTop r page X4).raised).anchor
  · exact Or.inr (Or.inl ⟨hA, hao.synced _, r.entry.sp, hp⟩)
  have hAe : ((W.fillToTop r page X4).raised).anchor ≤ (W.store r.entry.key.peer).anchor := Nat.le_of_not_lt hA
  have hiT : i ≤ topId := by
    obtain ⟨h0, hm0, _, hi2⟩ := hih
    have := hh.spaces _ _ h0 hm0
    unfold WellHole at this; omega
  by_cases hspm : r.entry.sp = Space.main
  · have hsh := commitMain_shape W.spacesOf (!W.reconciles r.entry.key.peer) (W.store r.entry.key.peer) page
      (r.gone.getD []) r.ids plan.closed r.newest
    rw [hspm] at hX4
    rw [hX4] at hsh
    have hcov := commitMain_cover hsh hfresh
    have hft : ∀ sp' j, ((W.fillToTop r page X4).raised).holeIn sp' j ↔ X4.holeIn sp' j := by
      intro sp' j
      rw [holeIn_raised]
      rcases fillToTop_cases W r page X4 with he | ⟨n, hn, he⟩
      · rw [he]
      · have h5 : n ≤ ((W.fillToTop r page X4).raised).anchor := by
          refine Nat.le_trans ?_ (anchor_le_raised _)
          rw [he, raiseTo_anchor _ hn]; omega
        rw [he, holeIn_raiseTo, copyMainHoles_empty _ (by omega)]
    refine Or.inr (Or.inr ⟨fun sp' j _ h' => hcov sp' j ((hft sp' j).mp h'), r.entry.sp, hp, i, hiT, hih, ?_⟩)
    rw [hft, hspm, holeIn_main]
    rw [hspm, provenIn_main_eq (spacesOf_main W)] at hn0
    exact commitMain_close hsh hfresh hn0 (by omega) hc1 hc2
  · have hsh := commitOther_shape W.spacesOf hspm (!W.reconciles r.entry.key.peer) (W.store r.entry.key.peer) page
      (r.gone.getD []) r.ids plan.closed r.newest
    rw [hX4] at hsh
    have hcov := commitOther_cover hspm hX4.symm hsh hfresh (fun j hj => hh.recSpaces r hrm j (hpsub j hj))
    have hft : ∀ sp' j, ((W.fillToTop r page X4).raised).holeIn sp' j ↔ X4.holeIn sp' j := fun sp' j => by
      rw [holeIn_raised, fillToTop_other W hspm]
    have hXa : X4.anchor ≤ (W.store r.entry.key.peer).anchor := by omega
    refine Or.inr (Or.inr ⟨fun sp' j _ h' => hcov sp' j ((hft sp' j).mp h'), r.entry.sp, hp, i, hiT, hih, ?_⟩)
    rw [hft]
    exact commitOther_close hspm hsh hfresh hn0 hXa hc1 hc2

theorem safeShape_hole (p : Nat) (sp : Space) (h2 : Nat) (rc : Bool) (h1 : 1 ≤ h2) (htop : h2 ≤ topId) :
    safeShape (holeEntry p sp h2 rc) = true := by
  simp only [safeShape, holeEntry, hCount]
  split
  · simp; omega
  · simp; omega

theorem edge_hole {x h2 : Nat} (hx : 1 ≤ x) (hxh : x ≤ h2) : edge (.range h2 1) (x, h2) = h2 := by
  simp only [edge]; split <;> omega

def p2Ids (w : HistoryWorld) (e : Entry) : List Nat := pageOf (w.serverIn e.key.peer e.sp) e.direction (bounds e.direction e.count)

def p2Rec (w : HistoryWorld) (t : Token) (e : Entry) : PageRec := { token := t, gaps := w.gaps, entry := e, b := bounds e.direction e.count, ids := p2Ids w e, total := serverTotal (w.serverIn e.key.peer e.sp), offset := serverOffset (w.serverIn e.key.peer e.sp) e.direction, next := w.nextId, newest := (w.store e.key.peer).provenIn w.spacesOf e.sp }

def p2Answer (w : HistoryWorld) (t : Token) (e : Entry) : History.Input Token := .answered t (.page t (p2Ids w e) (serverTotal (w.serverIn e.key.peer e.sp)) (serverOffset (w.serverIn e.key.peer e.sp) e.direction) false)

def p2World1 (w : HistoryWorld) (t : Token) (e : Entry) : HistoryWorld := { w with effects := [], requests := [(t, e, bounds e.direction e.count, w.gaps)], sentNewest := (t, (w.store e.key.peer).provenIn w.spacesOf e.sp) :: w.sentNewest }

def p2World2 (w : HistoryWorld) (t : Token) (e : Entry) : HistoryWorld := { w with effects := [], requests := [], answered := w.answered ++ [p2Rec w t e], inbox := [p2Answer w t e], sentNewest := (t, (w.store e.key.peer).provenIn w.spacesOf e.sp) :: w.sentNewest }

def p2World3 (w : HistoryWorld) (s : HState) (t : Token) (e : Entry) : HistoryWorld := { w with effects := (s.step (p2Answer w t e)).effects.toList, requests := [], answered := w.answered ++ [p2Rec w t e], inbox := [], core := some (s.step (p2Answer w t e)).state, sentNewest := (t, (w.store e.key.peer).provenIn w.spacesOf e.sp) :: w.sentNewest }

/-- The prefix of Phase 2: the request is sent and answered, and the answer delivered. -/
theorem phase2_prefix {w0 w : HistoryWorld} {e : Entry} (St : Started w0 w e) :
    ∃ (s : HState) (f : Fill Token) (k : Nat), s.running = [f] ∧ f.entry = e ∧ f.stage = .request k ∧
      s.nextToken = f.token.n + 1 ∧ (∀ q ∈ w.answered, q.token ≠ f.token) ∧ w.confirms = [] ∧
      HQRun w (p2World3 w s f.token e) := by
  obtain ⟨s, f, hc, hrun, hfe, ⟨k, hk⟩, hnt, heff, hreq, hcf, hinb, hans⟩ := St.shape
  refine ⟨s, f, k, hrun, hfe, hk, hnt, hans, hcf, ?_⟩
  have h1 : w.next (.perform 0) = some (p2World1 w f.token e) := by
    simp [HistoryWorld.next, heff, HistoryWorld.performEffect, hreq, p2World1]
    rfl
  have h2 : (p2World1 w f.token e).next (.answer 0) = some (p2World2 w f.token e) := by
    simp [HistoryWorld.next, p2World1, p2World2, hinb, p2Rec, p2Answer, p2Ids, HistoryWorld.serverIn,
      HistoryWorld.spacesOf, HistoryWorld.serverIds,
      HistoryWorld.chat?]
  have h3 : (p2World2 w f.token e).next (.deliver 0) = some (p2World3 w s f.token e) := by
    simp only [HistoryWorld.next, p2World2, hc, Option.isSome_some, ite_true, List.getElem?_cons_zero,
      Option.map_some, List.eraseIdx_cons_zero]
    rw [feed_some _ _ rfl]
    simp [p2World3, hc]
  exact .step rfl h1 (.step rfl h2 (.single rfl h3))

/-- The last step of Phase 2: the commit performed. -/
theorem finish_commit {w0 W : HistoryWorld} (hreach : HReachable W) (hs : Same w0 W) {t : Token} {plan : Plan Token}
    (heff : W.effects = [.commit t plan]) {r : PageRec} (hcont : plan.content = some r.token)
    (hrec : W.record? r.token = some r) (hgaps : r.gaps = W.gaps) (hval : r.entry.shape.validates = false)
    (hok : ({ W with effects := [] } : HistoryWorld).closeOk r plan.closed = true) {p : Nat} {sp : Space}
    (hpeer : r.entry.key.peer = p) (hsp : r.entry.sp = sp) (hp : (p, sp) ∈ w0.viewing)
    (hn0 : r.newest = (w0.store p).provenIn w0.spacesOf sp) {hs0 : Nat × Nat} (hhole : hs0 ∈ (W.store p).holesIn sp)
    {i : Nat} (hi1 : hs0.1 ≤ i) (hi2 : i ≤ hs0.2) (hc1 : plan.closed.1 ≤ i) (hc2 : i ≤ plan.closed.2) :
    ∃ w', HQRun W w' ∧ MLt (mu w') (mu W) := by
  have hn : W.next (.perform 0) = some (({ W with effects := [] } : HistoryWorld).commit t plan) := by
    simp [HistoryWorld.next, heff, HistoryWorld.performEffect]
  have hh := holesOk_always hreach
  have hiv := hInvAll_always hreach
  refine ⟨_, .single rfl hn, ?_⟩
  subst hpeer hsp
  have hp' : (r.entry.key.peer, r.entry.sp) ∈ ({ W with effects := [] } : HistoryWorld).viewing := by
    show _ ∈ W.viewing
    rw [hs.viewing]; exact hp
  have hn0' : (({ W with effects := [] } : HistoryWorld).store r.entry.key.peer).provenIn
      ({ W with effects := [] } : HistoryWorld).spacesOf r.entry.sp ≤ r.newest := by
    show (W.store r.entry.key.peer).provenIn W.spacesOf r.entry.sp ≤ r.newest
    rw [hn0, hs.store, hs.spacesOf]
    exact Nat.le_refl _
  have hih : (({ W with effects := [] } : HistoryWorld).store r.entry.key.peer).holeIn r.entry.sp i :=
    ⟨hs0, hhole, hi1, hi2⟩
  have := commit_progress (W := { W with effects := [] }) (t := t)
    ⟨hh.holes, hh.stored, hh.ids, hh.idsTop, hh.spaces, hh.recSpaces⟩ (hiv.1.congr rfl rfl rfl rfl rfl rfl)
    (hiv.2.2.keep rfl rfl rfl hiv.2.2.sent (fun q hq => ⟨q, hq, rfl, rfl, rfl, rfl⟩) rfl)
    hcont hrec hgaps hval hok hp' hn0' hih hc1 hc2
  have he : mu ({ W with effects := [] } : HistoryWorld) = mu W := mu_eq rfl rfl rfl rfl rfl rfl
  rw [he] at this; exact this

def candsOf (W : HistoryWorld) (r : PageRec) : List Nat :=
  (W.store r.entry.key.peer).stored.filter fun i =>
    (W.spacesOf i).contains r.entry.sp && inRange r.justified i && !r.ids.contains i

theorem readCandidates_found {W : HistoryWorld} {t : Token} {r : PageRec} (hr : W.record? t = some r) (tk : Token)
    (entry : Entry) (closed : Nat × Nat) (ids : List Nat) :
    W.performEffect (.readCandidates tk entry closed ids (some t)) =
      { W.setRecord { r with cands := some (candsOf W r) } with
        inbox := W.inbox ++ [.candidates tk ((candsOf W r).filter (inRange closed))] } := by
  simp [HistoryWorld.performEffect, hr, candsOf]

theorem confirm_found {W : HistoryWorld} {t : Token} {r : PageRec} (hr : W.record? t = some r) (tk : Token)
    (entry : Entry) (batch : List Nat) :
    W.performEffect (.confirm tk entry batch (some t)) =
      { W.setRecord { r with batch, gone := none } with
        confirms := W.confirms ++ [(tk, some t, entry.key.peer, batch)] } := by
  simp [HistoryWorld.performEffect, hr]

def goneOf (W : HistoryWorld) (r : PageRec) (batch : List Nat) : List Nat :=
  batch.filter fun id => !(W.serverIds r.entry.key.peer).contains id && (W.store r.entry.key.peer).stored.contains id

def foundOf (W : HistoryWorld) (r : PageRec) (batch : List Nat) : List Nat :=
  batch.filter fun id => (W.serverIds r.entry.key.peer).contains id

/-- A world whose confirmation was answered: the record updated, the answer in the inbox. -/
def answeredWorld (W : HistoryWorld) (r : PageRec) (tk : Token) (G : List Nat) : HistoryWorld := { W.setRecord r with confirms := [], inbox := W.inbox ++ [.confirmed tk G] }

theorem confirmAnswer_found {W : HistoryWorld} {t tk : Token} {r : PageRec} (hr : W.record? t = some r) {peer : Nat}
    {batch : List Nat} (hc : W.confirms = [(tk, some t, peer, batch)]) :
    W.next (.confirmAnswer 0) =
      some (answeredWorld W { r with batch, gone := some (goneOf W r batch), found := some (foundOf W r batch) } tk
        (goneOf W r batch)) := by
  simp [HistoryWorld.next, hc, hr, goneOf, foundOf, answeredWorld]

/-- A world whose only input was delivered to its machine `sm`. -/
def fedWorld (W : HistoryWorld) (sm : HState) (x : History.Input Token) : HistoryWorld := { W with inbox := [], core := some (sm.step x).state, effects := W.effects ++ (sm.step x).effects.toList }

theorem deliver_single {W : HistoryWorld} {sm : HState} {x : History.Input Token} (hc : W.core = some sm)
    (hi : W.inbox = [x]) : W.next (.deliver 0) = some (fedWorld W sm x) := by
  simp only [HistoryWorld.next, hc, Option.isSome_some, ite_true, hi, List.getElem?_cons_zero, Option.map_some,
    List.eraseIdx_cons_zero, Option.some.injEq]
  rw [feed_some _ _ rfl]
  rfl

theorem perform_single {W : HistoryWorld} {E : History.Effect Token} (he : W.effects = [E]) :
    W.next (.perform 0) = some (({ W with effects := [] } : HistoryWorld).performEffect E) := by
  simp [HistoryWorld.next, he]

theorem phase2 {w0 w : HistoryWorld} {p h2 : Nat} {sp : Space} (St : Started w0 w (holeEntry p sp h2 (w0.reconciles p)))
    (hp : (p, sp) ∈ w0.viewing) {hs0 : Nat × Nat} (hhole : hs0 ∈ (w0.store p).holesIn sp) (htop : hs0.2 = h2) :
    ∃ w', HQRun w w' ∧ MLt (mu w') (mu w) := by
  have hh := holesOk_always St.reach
  have hhole' : hs0 ∈ (w.store p).holesIn sp := by rw [St.same.store]; exact hhole
  have hwell := hh.spaces p sp hs0 hhole'
  unfold WellHole at hwell
  have h1 : 1 ≤ h2 := by omega
  have htop' : h2 ≤ topId := by omega
  generalize hrc : w0.reconciles p = rc at St
  obtain ⟨s, f, k, hrun, hfe, hk, hnt, hans, hcf0, run⟩ := phase2_prefix St
  obtain ⟨x, hJ, hx1, hxh, hids⟩ := justified_top (S := w.serverIn p sp) (p := p) (sp := sp) (rc := rc) h1 htop'
  have hstep : s.step (p2Answer w f.token (holeEntry p sp h2 rc)) = s.afterPage f (some f.token)
      (x, h2) (p2Ids w (holeEntry p sp h2 rc)) k := by
    have := step_answered hrun hk f.token (p2Ids w (holeEntry p sp h2 rc)) (serverTotal (w.serverIn (holeEntry p sp h2 rc).key.peer (holeEntry p sp h2 rc).sp))
      (serverOffset (w.serverIn (holeEntry p sp h2 rc).key.peer (holeEntry p sp h2 rc).sp) (holeEntry p sp h2 rc).direction)
    rw [hfe, closedBy_range_counts (holeEntry p sp h2 rc) _ _ _ _ none none rfl] at this
    rw [← hJ]
    exact this
  have hJr : (p2Rec w f.token (holeEntry p sp h2 rc)).justified = (x, h2) := by
    unfold PageRec.justified
    rw [closedBy_range_counts (p2Rec w f.token (holeEntry p sp h2 rc)).entry _ _ _ _ none none rfl]
    exact hJ
  have hrec : (p2World3 w s f.token (holeEntry p sp h2 rc)).record? f.token = some (p2Rec w f.token (holeEntry p sp h2 rc)) :=
    record_app (w := p2World3 w s f.token (holeEntry p sp h2 rc)) (r := p2Rec w f.token (holeEntry p sp h2 rc))
      (A := w.answered) rfl hans
  have hrcw : (p2World3 w s f.token (holeEntry p sp h2 rc)).reconciles p = rc := by
    rw [← hrc]; simp [HistoryWorld.reconciles, HistoryWorld.chat?, p2World3, St.same.chats]
  have hsame3 : Same w0 (p2World3 w s f.token (holeEntry p sp h2 rc)) := St.same.trans ⟨rfl, rfl, rfl, rfl⟩
  have hreach3 := run.reachable St.reach
  cases rc with
  | false =>
    have heff : (p2World3 w s f.token (holeEntry p sp h2 false)).effects = [.commit s.token
        { entry := holeEntry p sp h2 false, content := some f.token, closed := (x, h2), gone := [] }] := by
      simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [holeEntry]
    have hok : ({ p2World3 w s f.token (holeEntry p sp h2 false) with effects := [] } : HistoryWorld).closeOk
        (p2Rec w f.token (holeEntry p sp h2 false)) (x, h2) = true := by
      have : ({ p2World3 w s f.token (holeEntry p sp h2 false) with effects := [] } : HistoryWorld).reconciles p = false :=
        hrcw
      simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]
      refine ⟨⟨⟨⟨⟨⟨⟨safeShape_hole p sp h2 false h1 htop', rfl⟩, by rw [hJr]; exact Nat.le_refl _⟩,
        by rw [hJr]; exact Nat.le_refl _⟩, ?_⟩, hxh⟩, ?_⟩, by show h2 ≤ int32Max; have := topId_lt; omega⟩
      · show (!(({ p2World3 w s f.token (holeEntry p sp h2 false) with effects := [] } : HistoryWorld).reconciles p) || _) =
          true
        rw [this]; rfl
      · simp only [HistoryWorld.fromPage, Bool.or_eq_true, List.all_eq_true, decide_eq_true_eq]
        exact Or.inr fun i hi => (hids i hi).1
    obtain ⟨w', r', hlt⟩ := finish_commit (p := p) (sp := sp) (i := h2) (r := p2Rec w f.token (holeEntry p sp h2 false)) hreach3 hsame3 heff
      rfl hrec rfl rfl hok rfl rfl hp (by show (w.store p).provenIn w.spacesOf sp = _; rw [St.same.store, St.same.spacesOf])
      (by rw [hsame3.store]; exact hhole) (by omega) (by omega) (by simp; omega) (by simp)
    · exact ⟨w', run.trans r', hlt.trans_le (run.measure St.reach).1⟩
  | true =>
    have hW3core : (p2World3 w s f.token (holeEntry p sp h2 true)).core =
        some (s.replace f (.reading (some f.token) (x, h2) k)) := by
      simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [holeEntry]
    have hW3eff : (p2World3 w s f.token (holeEntry p sp h2 true)).effects =
        [.readCandidates s.token (holeEntry p sp h2 true) (x, h2) (p2Ids w (holeEntry p sp h2 true)) (some f.token)] := by
      simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [holeEntry]
    have hrecV3 : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).record? f.token =
        some (p2Rec w f.token (holeEntry p sp h2 true)) := hrec
    have h4 := readCandidates_found hrecV3 s.token (holeEntry p sp h2 true) (x, h2) (p2Ids w (holeEntry p sp h2 true))
    have hn4 : (p2World3 w s f.token (holeEntry p sp h2 true)).next (.perform 0) = some
        (({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).performEffect
          (.readCandidates s.token (holeEntry p sp h2 true) (x, h2) (p2Ids w (holeEntry p sp h2 true)) (some f.token))) := by
      simp [HistoryWorld.next, hW3eff]
    rw [h4] at hn4
    -- name the world before the read and its record
    have hV3same : Same w0 ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld) :=
      hsame3.trans ⟨rfl, rfl, rfl, rfl⟩
    have hV3ans : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).answered =
        w.answered ++ [p2Rec w f.token (holeEntry p sp h2 true)] := rfl
    have hV3core : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).core =
        some (s.replace f (.reading (some f.token) (x, h2) k)) := hW3core
    have hV3gaps : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).gaps = w.gaps :=
      rfl
    have hV3reach : HReachable (({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).performEffect
        (.readCandidates s.token (holeEntry p sp h2 true) (x, h2) (p2Ids w (holeEntry p sp h2 true)) (some f.token))) := by
      rw [h4]; exact HReachable.step hreach3 hn4
    rw [h4] at hV3reach
    have hV3inbox : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).inbox = [] := rfl
    have hV3conf : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).confirms = [] :=
      hcf0
    have hV3eff : ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld).effects = [] := rfl
    generalize ({ p2World3 w s f.token (holeEntry p sp h2 true) with effects := [] } : HistoryWorld) = V3
      at hn4 hV3same hV3ans hV3core hV3gaps hV3reach hrecV3 hV3inbox hV3conf hV3eff
    generalize hR0 : p2Rec w f.token (holeEntry p sp h2 true) = R0 at hn4 hV3ans hrecV3 hV3reach hJr
    have hR0tok : R0.token = f.token := by rw [← hR0]; rfl
    have hR0gaps : R0.gaps = w.gaps := by rw [← hR0]; rfl
    have hR0peer : R0.entry.key.peer = p := by rw [← hR0]; rfl
    have hR0entry : R0.entry = holeEntry p sp h2 true := by rw [← hR0]; rfl
    have hR0b : R0.b = bounds (holeEntry p sp h2 true).direction (holeEntry p sp h2 true).count := by rw [← hR0]; rfl
    have hR0newest : R0.newest = (w0.store p).provenIn w0.spacesOf sp := by
      rw [← hR0]; show (w.store p).provenIn w.spacesOf sp = _; rw [St.same.store, St.same.spacesOf]
    have hR0sp : R0.entry.sp = sp := by rw [← hR0]; rfl
    have hans0 : ∀ q ∈ w.answered, q.token ≠ R0.token := fun q hq => by rw [hR0tok]; exact hans q hq
    have hstV3 : (V3.store p).stored.Nodup := by rw [hV3same.store, ← St.same.store]; exact hh.stored p
    generalize hC : candsOf V3 R0 = C at hn4 hV3reach
    have hCin : ∀ c ∈ C, x ≤ c ∧ c ≤ h2 := by
      intro c hc
      rw [← hC] at hc
      simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq] at hc
      exact hc.2.1.2
    have hCnd : C.Nodup := by
      rw [← hC]; unfold candsOf; rw [hR0peer]; exact hstV3.sublist List.filter_sublist
    have hC' : C.filter (inRange (x, h2)) = C :=
      List.filter_eq_self.mpr (fun c hc => by have := hCin c hc; simp [inRange]; omega)
    rw [hC'] at hn4 hV3reach
    have hs1 := replace_single hrun (.reading (some f.token) (x, h2) k)
    have hW4core : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).core = some (s.replace f (.reading (some f.token) (x, h2) k)) := hV3core
    have hW4inbox : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).inbox = [.candidates s.token C] := by simp [hV3inbox]
    have hW4ans : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).answered = w.answered ++ [{ R0 with cands := some C }] := setRecord_app hV3ans hans0 rfl
    have hW4same : Same w0 ({ V3.setRecord { R0 with cands := some C } with
        inbox := V3.inbox ++ [.candidates s.token C] } : HistoryWorld) := hV3same.trans ⟨rfl, rfl, rfl, rfl⟩
    have hW4eff : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).effects = [] := hV3eff
    have hW4conf : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).confirms = [] := hV3conf
    have hW4gaps : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).gaps = w.gaps := hV3gaps
    generalize ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld) = W4 at hn4 hV3reach hW4core hW4inbox hW4ans hW4same hW4eff hW4conf hW4gaps
    have hn5 := deliver_single hW4core hW4inbox
    have hreach5 := HReachable.step hV3reach hn5
    have hstep5 := step_candidates hs1.1 (rfl : ({ f with token := s.token, stage := .reading (some f.token) (x, h2) k } :
      Fill Token).stage = _) C
    have run5 : HQRun w (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)) :=
      run.trans (.step rfl hn4 (.single rfl hn5))
    have hsame5 : Same w0 (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)) :=
      hW4same.trans ⟨rfl, rfl, rfl, rfl⟩
    have hrc5 : ∀ (W : HistoryWorld), Same w0 W → W.reconciles p = true := fun W hW => by
      rw [← hrc]; simp [HistoryWorld.reconciles, HistoryWorld.chat?, hW.chats]
    have hJR : ∀ (cs : Option (List Nat)) (bt : List Nat) (g fd : Option (List Nat)),
        ({ R0 with cands := cs, batch := bt, gone := g, found := fd } : PageRec).justified = (x, h2) :=
      fun _ _ _ _ => hJr
    have hJR0 : ∀ (cs : Option (List Nat)) (bt : List Nat) (g : Option (List Nat)),
        ({ R0 with cands := cs, batch := bt, gone := g } : PageRec).justified = (x, h2) := fun _ _ _ => hJr
    have hhole5 : hs0 ∈ ((fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k))
        (.candidates s.token C)).store p).holesIn sp := by rw [hsame5.store]; exact hhole
    cases hCe : C with
    | nil =>
      have heff5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token [])).effects =
          [.commit (s.replace f (.reading (some f.token) (x, h2) k)).token
            { entry := holeEntry p sp h2 true, content := some f.token, closed := (x, h2), gone := [] }] := by
        simp only [fedWorld]; rw [hCe] at hstep5; rw [hstep5]; simp [State.onCandidates, hW4eff, hfe]
      have hrec5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token [])).record?
          ({ R0 with cands := some [] } : PageRec).token = some { R0 with cands := some [] } := by
        rw [hCe] at hW4ans; exact record_app hW4ans hans0
      have hok : ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token []) with
          effects := [] } : HistoryWorld).closeOk { R0 with cands := some [] } (x, h2) = true := by
        have hrc' := hrc5 { fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token []) with
          effects := [] } (by rw [hCe] at hsame5; exact hsame5.trans ⟨rfl, rfl, rfl, rfl⟩)
        simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]
        refine ⟨⟨⟨⟨⟨⟨⟨by rw [hR0entry]; exact safeShape_hole p sp h2 true h1 htop', by rw [hR0b, hR0entry]⟩,
          by rw [hJR0]; exact Nat.le_refl _⟩, by rw [hJR0]; exact Nat.le_refl _⟩, ?_⟩, hxh⟩, ?_⟩,
          by show h2 ≤ int32Max; have := topId_lt; omega⟩
        · rw [hR0peer, hrc']; rfl
        · simp only [HistoryWorld.fromPage]; rw [hR0peer, hrc']; rfl
      rw [hCe] at hreach5 hsame5 hhole5 run5
      obtain ⟨w', r', hlt⟩ := finish_commit (p := p) (i := h2) (r := { R0 with cands := some [] }) hreach5 hsame5
        heff5 (by simp [hR0tok]) hrec5 (by rw [← hW4gaps] at hR0gaps; exact hR0gaps) (by simp [hR0entry, holeEntry]) hok hR0peer hR0sp hp hR0newest hhole5
        (by omega) (by omega) (by simp; omega) (by simp)
      exact ⟨w', run5.trans r', hlt.trans_le (run5.measure St.reach).1⟩
    | cons c0 rest =>
      have hCne : C.isEmpty = false := by rw [hCe]; rfl
      have hpos : ∀ c ∈ C, 0 < c := fun c hc => by have := hCin c hc; omega
      have hsafe := confirmPlan_safe (.range h2 1) (x, h2) C confirmationLimit hpos
      obtain ⟨c1, hc1, hxc1, hc1h⟩ := cut_keeps_top hCnd hxh (fun c hc => (hCin c hc).2) confirmationLimit
      have hcut : (confirmPlan (.range h2 1) (x, h2) C confirmationLimit).2 = (c1, h2) := by
        unfold confirmPlan; simp only [edge_hole hx1 hxh]; exact hc1
      generalize hP : confirmPlan (.range h2 1) (x, h2) C confirmationLimit = P at hsafe hcut
      obtain ⟨batch, cut⟩ := P
      simp only at hcut hsafe
      subst hcut
      have heff5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)).effects =
          [.confirm (s.replace f (.reading (some f.token) (x, h2) k)).token (holeEntry p sp h2 true) batch
            (some f.token)] := by
        simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hW4eff, hfe, holeEntry, hP]
      have hcore5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)).core =
          some ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)) := by
        simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hfe, holeEntry, hP]
      -- the confirmation is performed
      have hans1 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C } : PageRec).token := hans0
      have hrecV5 : ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).record? f.token = some { R0 with cands := some C } := by
        have := record_app (w := { fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k))
          (.candidates s.token C) with effects := [] }) hW4ans hans1
        rw [← hR0tok]
        exact this
      have hn6 := perform_single heff5
      rw [confirm_found hrecV5] at hn6
      have hreach6 := HReachable.step hreach5 hn6
      have hW6conf : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld).confirms =
          [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, p, batch)] := by
        simp [fedWorld, hW4conf, holeEntry]
      have hW6ans : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld).answered =
          w.answered ++ [{ R0 with cands := some C, batch := batch, gone := none }] :=
        setRecord_app (w := { fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] }) hW4ans hans1 rfl
      have hW6core : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld).core = some ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)) := hcore5
      have hW6inbox : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld).inbox = [] := rfl
      have hW6same : Same w0 ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld) := hsame5.trans ⟨rfl, rfl, rfl, rfl⟩
      have hW6eff : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld).effects = [] := rfl
      have hW6gaps : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld).gaps = w.gaps := hW4gaps
      generalize ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p sp h2 true).key.peer,
              batch)] } : HistoryWorld) = W6 at hn6 hreach6 hW6conf hW6ans hW6core hW6inbox hW6same hW6gaps hW6eff
      have hans2 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := none } :
          PageRec).token := hans0
      have hrecW6 : W6.record? f.token = some { R0 with cands := some C, batch := batch, gone := none } := by
        have := record_app hW6ans hans2
        rw [← hR0tok]; exact this
      have hn7 := confirmAnswer_found hrecW6 hW6conf
      have hreach7 := HReachable.step hreach6 hn7
      generalize hG : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = G at hn7 hreach7
      generalize foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = FD at hn7 hreach7
      have hW7core : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).core = some ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)) := hW6core
      have hW7inbox : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).inbox = [.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G] := by
        simp [answeredWorld, HistoryWorld.setRecord, hW6inbox]
      have hW7ans : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := some G, found := some FD }] :=
        setRecord_app hW6ans hans2 rfl
      have hW7same : Same w0 (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G) := hW6same.trans ⟨rfl, rfl, rfl, rfl⟩
      have hW7eff : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).effects = [] := hW6eff
      have hW7gaps : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).gaps = w.gaps := hW6gaps
      generalize (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G) = W7 at hn7 hreach7 hW7core hW7inbox hW7ans hW7same hW7eff hW7gaps
      have hn8 := deliver_single hW7core hW7inbox
      have hreach8 := HReachable.step hreach7 hn8
      have hs2 := replace_single hs1.1 (.confirming (some f.token) (c1, h2) k)
      have hstep8 := step_confirmed hs2.1 rfl G
      have heff8 : (fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)).effects =
          [.commit ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)).token
            { entry := holeEntry p sp h2 true, content := some f.token, closed := (c1, h2), gone := G }] := by
        simp only [fedWorld]; rw [hstep8]; simp [State.onConfirmed, hW7eff, hfe]
      have hans3 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := some G, found := some FD } :
          PageRec).token := hans0
      have hrec8 := record_app (w := fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)) hW7ans hans3
      have hsame8 : Same w0 (fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)) := hW7same.trans ⟨rfl, rfl, rfl, rfl⟩
      have hok : ({ fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G) with effects := [] } :
          HistoryWorld).closeOk { R0 with cands := some C, batch := batch, gone := some G, found := some FD } (c1, h2) = true := by
        have hrc' : ({ fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G) with effects := [] } :
          HistoryWorld).reconciles p = true := hrc5 _ (hsame8.trans ⟨rfl, rfl, rfl, rfl⟩)
        simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]
        refine ⟨⟨⟨⟨⟨⟨⟨by rw [hR0entry]; exact safeShape_hole p sp h2 true h1 htop', by rw [hR0b, hR0entry]⟩,
          by rw [hJR]; exact hxc1⟩, by rw [hJR]; exact Nat.le_refl _⟩, ?_⟩, hc1h⟩, ?_⟩,
          by show h2 ≤ int32Max; have := topId_lt; omega⟩
        rotate_left
        · simp only [HistoryWorld.fromPage]; rw [hR0peer, hrc']; rfl
        rw [hR0peer, hrc']
        simp only [Bool.not_true, Bool.false_or, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true',
          Bool.and_eq_true, List.contains_iff_mem, Option.isSome_some, and_true]
        intro c hc
        by_cases hin : inRange (c1, h2) c = true
        · right
          simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
          exact hsafe.2.2 c hc hin.1 hin.2
        · left; simpa using hin
      have hhole8 : hs0 ∈ ((fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)).store p).holesIn sp := by
        rw [hsame8.store]; exact hhole
      obtain ⟨w', r', hlt⟩ := finish_commit (p := p) (i := h2)
        (r := { R0 with cands := some C, batch := batch, gone := some G, found := some FD }) hreach8 hsame8 heff8
        (by simp [hR0tok]) hrec8 (by rw [← hW7gaps] at hR0gaps; exact hR0gaps) (by simp [hR0entry, holeEntry]) hok hR0peer hR0sp hp hR0newest hhole8
        (by omega) (by omega) (by simp; omega) (by simp)
      have run8 := run5.trans (.step rfl hn6 (.step rfl hn7 (HQRun.single rfl hn8)))
      exact ⟨w', run8.trans r', hlt.trans_le (run8.measure St.reach).1⟩

/-! ### The theorem -/

theorem HQRun.core {w w' : HistoryWorld} (r : HQRun w w') (h : w.core.isSome = true) : w'.core.isSome = true := by
  induction r with
  | refl => exact h
  | step _ hn _ ih => exact ih (next_core hn h)

theorem synced_or_hole (w : HistoryWorld) :
    HistorySynced.b w = true ∨ ∃ v ∈ w.viewing, (w.store v.1).holesIn v.2 ≠ [] := by
  unfold HistorySynced.b
  by_cases h : ∀ v ∈ w.viewing, (w.store v.1).holesIn v.2 = []
  · left; simp only [List.all_eq_true, List.isEmpty_iff]; exact h
  · right
    exact Classical.byContradiction fun hn => h fun v hv => Classical.byContradiction fun hne => hn ⟨v, hv, hne⟩

theorem synced_aux (M : Nat × Nat × Nat × Nat × Nat) : ∀ (w : HistoryWorld), mu w = M → HReachable w →
    w.core.isSome = true → ∃ w', HQRun w w' ∧ HistorySynced.b w' = true := by
  induction M using WellFounded.induction mlt_wf with
  | _ M ih =>
    intro w hm h hc
    obtain ⟨w1, r1, hset, hc1⟩ := hDrain (tfCount w + 1) w (Nat.lt_succ_self _) (drainW w + 1) (Nat.lt_succ_self _) h hc
    have h1 := r1.reachable h
    have hm1 := r1.measure h
    rcases synced_or_hole w1 with hs | ⟨⟨p, sp⟩, hp, hne⟩
    · exact ⟨w1, r1, hs⟩
    · obtain ⟨s1, hcs1⟩ := Option.isSome_iff_exists.mp hc1
      have m := (hmInv_always h1).on s1 hcs1
      obtain ⟨hs0, hhole, hfh⟩ := firstHole_spec hne
      have P : Pre w1 w1 s1 := ⟨h1, hcs1, hset.1, hset.2.1, hset.2.2.1, hset.2.2.2.1, settled_running m hset,
        Same.refl w1⟩
      obtain ⟨w2, r2, St⟩ := phase1 P hp hfh
      obtain ⟨w3, r3, hlt⟩ := phase2 St hp hhole rfl
      have r := r1.trans (r2.trans r3)
      have hlt' : MLt (mu w3) M := by
        rw [← hm]
        exact (hlt.trans_le (r2.measure h1).1).trans_le hm1.1
      obtain ⟨w4, r4, hs4⟩ := ih (mu w3) hlt' w3 rfl (r.reachable h) (r.core hc)
      exact ⟨w4, r.trans r4, hs4⟩

/-- History's liveness (M5 Task 4, plan decision 6; per space, Task 3): from every reachable world whose core runs,
quiescent steps (performs, answers, confirmation answers, deliveries, owed deliveries, timers, the host's wants and
withdrawn links) reach one where every viewed space of a chat has no hole. A gap, a failure, a deletion or a new message is not needed for it, and no view changes. -/
theorem history_synced_reachable {w : HistoryWorld} (h : HReachable w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ HistorySynced.b w' = true :=
  synced_aux (mu w) w rfl h hc

end Model

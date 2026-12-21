import Proofs.Index.Upper
import Proofs.History.Liveness

/-!
A fill's decision refines the model (C4a.2, Task 9): the primitives `decideFill` emits for the view of a store, applied to
that store, give exactly the model's store of the page as a fill of its space (`HStore.storePageIn`, after the derived
anchor's raise, as every store of the world is raised): the page's new rows; a main fill's hole below its page and the
raise after; any other fill's hole below its page in its own space, written even where nothing is seeded, and no raise
past R2's hole below a new id; every new id's other spaces holed below it (`fillOthers`). It reads the space's newest
stored id only through the floor (`decideFill_frame`), so Postbox's, exact only above the floor, serves.
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMax listMin)

/-- Every message's thread lies below `customBase` (Postbox's thread ids are message ids, an `Int64`), so a thread's
spaces and a custom tag's (from `customBase` up) never meet. Every store the abstraction produces from Postbox
satisfies it. -/
def ThreadsBelowBase (e : Nat → MsgSpaces) : Prop := ∀ i th, (e i).thread = some th → th < customBase

/-! ### An index space names one model space -/

theorem customBase_pos : 0 < customBase := Nat.two_pow_pos 64

theorem threadOf_mod {th : Nat} (cu : Nat) (h : th < customBase) :
    SyncCore.Index.threadOf th cu % customBase = th := by
  unfold SyncCore.Index.threadOf
  split
  · exact Nat.mod_eq_of_lt h
  · rw [Nat.mul_add_mod]; exact Nat.mod_eq_of_lt h

theorem threadOf_div {th : Nat} (cu : Nat) (h : th < customBase) :
    SyncCore.Index.threadOf th cu / customBase = cu := by
  unfold SyncCore.Index.threadOf
  split
  · rename_i hc; rw [hc]; exact Nat.div_eq_of_lt h
  · rw [Nat.mul_add_div customBase_pos, Nat.div_eq_of_lt h, Nat.add_zero]

/-- Two index spaces below `customBase` name one model space only when they are one. -/
theorem toSpace_inj {x y : SyncCore.Index.Space} (hx : x.thread < customBase) (hy : y.thread < customBase)
    (h : x.toSpace = y.toSpace) : x = y := by
  have key : ∀ T : Nat, (if T = 0 then (none : Option Nat) else some T).getD 0 = T := by
    intro T; split <;> simp_all
  have ht : SyncCore.Index.threadOf x.thread x.custom = SyncCore.Index.threadOf y.thread y.custom := by
    have := congrArg (fun p : Model.Space => p.1.getD 0) h
    simpa only [SyncCore.Index.Space.toSpace, key] using this
  have htag : x.tag = y.tag := by
    have := congrArg Prod.snd h
    simpa only [SyncCore.Index.Space.toSpace] using this
  have h1 : x.thread = y.thread := calc
    x.thread = SyncCore.Index.threadOf x.thread x.custom % customBase := (threadOf_mod _ hx).symm
    _ = SyncCore.Index.threadOf y.thread y.custom % customBase := by rw [ht]
    _ = y.thread := threadOf_mod _ hy
  have h2 : x.custom = y.custom := calc
    x.custom = SyncCore.Index.threadOf x.thread x.custom / customBase := (threadOf_div _ hx).symm
    _ = SyncCore.Index.threadOf y.thread y.custom / customBase := by rw [ht]
    _ = y.custom := threadOf_div _ hy
  obtain ⟨a1, b1, c1⟩ := x
  obtain ⟨a2, b2, c2⟩ := y
  simp only [SyncCore.Index.Space.mk.injEq]
  exact ⟨h1, htag, h2⟩

theorem toSpace_main_iff {sp : SyncCore.Index.Space} (hsp : sp.thread < customBase) :
    sp.toSpace = Model.Space.main ↔ sp = ⟨0, 0, 0⟩ :=
  ⟨fun h => toSpace_inj hsp customBase_pos h, fun h => by rw [h]; rfl⟩

/-- An item's thread references name its thread or none. -/
theorem threadRefs_fst (i : Item) : ∀ r ∈ i.threadRefs, r.1 = i.thread ∨ r.1 = 0 := by
  intro r hr
  unfold Item.threadRefs at hr
  rcases List.mem_append.mp hr with h | h
  · split at h
    · cases h
    · rcases List.mem_singleton.mp h with rfl; exact Or.inl rfl
  · obtain ⟨c, _, h⟩ := List.mem_flatMap.mp h
    rcases List.mem_cons.mp h with rfl | h
    · exact Or.inr rfl
    · split at h
      · cases h
      · rcases List.mem_singleton.mp h with rfl; exact Or.inl rfl

theorem item_thread_lt {e : Nat → MsgSpaces} (hb : ThreadsBelowBase e) (s : HStore) (id : Nat) :
    (s.item e id).thread < customBase := by
  show (e id).thread.getD 0 < customBase
  cases h : (e id).thread with
  | none => exact customBase_pos
  | some th => exact hb id th h

/-- Every space of an item lies below `customBase`. -/
theorem item_spaces_lt {e : Nat → MsgSpaces} (hb : ThreadsBelowBase e) (s : HStore) (id : Nat) :
    ∀ x ∈ (⟨0, 0, 0⟩ : SyncCore.Index.Space) :: (s.item e id).otherSpaces, x.thread < customBase := by
  have ht := item_thread_lt hb s id
  intro x hx
  rcases List.mem_cons.mp hx with rfl | hx
  · exact customBase_pos
  unfold Item.otherSpaces at hx
  rcases List.mem_append.mp hx with hx | hx
  · obtain ⟨r, hr, hx⟩ := List.mem_flatMap.mp hx
    have hr1 : r.1 < customBase := by
      rcases threadRefs_fst _ r hr with h | h <;> rw [h]
      · exact ht
      · exact customBase_pos
    rcases List.mem_cons.mp hx with rfl | hx
    · exact hr1
    · obtain ⟨t, _, rfl⟩ := List.mem_map.mp hx; exact hr1
  · obtain ⟨t, _, rfl⟩ := List.mem_map.mp hx; exact customBase_pos

/-- A message's spaces: the main history, then its item's other spaces. -/
theorem spaces_toSpace (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (id : Nat) :
    ((⟨0, 0, 0⟩ : SyncCore.Index.Space) :: (s.item e id).otherSpaces).map SyncCore.Index.Space.toSpace =
      (e id).spaces := by
  rw [List.map_cons, otherSpaces_toSpace s he id]
  have hT : ∀ t ∈ (e id).tags.filter hTags.contains, t ≠ 0 := fun t ht =>
    hTags_ne_zero t (by simpa using (List.mem_filter.mp ht).2)
  have hrest : ∀ x ∈ ((e id).threads.flatMap fun th => ((some th, 0) : Model.Space) ::
      ((e id).tags.filter hTags.contains).map fun t => ((some th, t) : Model.Space)) ++
      ((e id).tags.filter hTags.contains).map (fun t => ((none, t) : Model.Space)), x ≠ Model.Space.main := by
    intro x hx
    simp only [List.mem_append, List.mem_flatMap, List.mem_cons, List.mem_map] at hx
    rcases hx with ⟨th, _, rfl | ⟨t, _, rfl⟩⟩ | ⟨t, ht, rfl⟩
    · simp [Model.Space.main]
    · simp [Model.Space.main]
    · intro he'
      simp only [Model.Space.main, Prod.mk.injEq, true_and] at he'
      exact hT t ht he'
  unfold MsgSpaces.spaces
  rw [List.filter_cons_of_neg (by simp), List.filter_eq_self.mpr (fun x hx => by simpa using hrest x hx)]
  rfl

/-- The spaces an item's fill skips, as model spaces, are its message's model spaces but the fill's. -/
theorem others_toSpace (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (hb : ThreadsBelowBase e) (id : Nat)
    {sp : SyncCore.Index.Space} (hsp : sp.thread < customBase) :
    (((⟨0, 0, 0⟩ : SyncCore.Index.Space) :: (s.item e id).otherSpaces).filter (· != sp)).map
        SyncCore.Index.Space.toSpace = (e id).spaces.filter (· != sp.toSpace) := by
  rw [← spaces_toSpace s he id, List.filter_map]
  congr 1
  refine List.filter_congr fun x hx => ?_
  have hlt := item_spaces_lt hb s id x hx
  by_cases hxs : x = sp
  · subst hxs; simp
  · have hne : x.toSpace ≠ sp.toSpace := fun h => hxs (toSpace_inj hlt hsp h)
    show (x != sp) = (x.toSpace != sp.toSpace)
    rw [bne_iff_ne.mpr hxs, bne_iff_ne.mpr hne]

/-- The fill's other spaces as the decision writes them, item by item, are the model's `fillOthers` fold. -/
theorem others_apply (s : HStore) {e : Nat → MsgSpaces} (he : NoThreadZero e) (hb : ThreadsBelowBase e)
    {sp : SyncCore.Index.Space} (hsp : sp.thread < customBase) (lo : Nat) (U : Item → Nat) :
    ∀ (ids : List Nat) (t : HStore),
      ((ids.map (s.item e)).flatMap fun i =>
          (((⟨0, 0, 0⟩ : SyncCore.Index.Space) :: i.otherSpaces).filter (· != sp)).map fun x =>
            Prim.add x lo (U i)).foldl Prim.apply t =
        ids.foldl (fun t id => t.addFanAllIn ((e id).spaces.filter (· != sp.toSpace)) lo (U (s.item e id))) t
  | [], _ => rfl
  | id :: rest, t => by
    rw [List.map_cons, List.flatMap_cons, List.foldl_append, List.foldl_cons, others_apply s he hb hsp lo U rest]
    congr 1
    rw [← others_toSpace s he hb id hsp]
    unfold HStore.addFanAllIn
    rw [List.foldl_map, List.foldl_map]
    rfl

/-! ### The holes below the page -/

theorem pageProvenFrom_nil (closed : Nat × Nat) : pageProvenFrom [] closed 0 = 0 := by
  unfold pageProvenFrom
  split
  · omega
  · rfl

/-- A main fill's hole below its page, as the decision computes its upper end. -/
theorem fillHole_eq (t : HStore) (page : List Nat) (closed : Nat × Nat) :
    fillHoleBelowPage t page closed =
      uncovered t.holes (max t.anchor ((listMax t.stored).getD 0) + 1)
        (pageProvenFrom page closed ((listMax page).getD 0) - 1) := by
  unfold fillHoleBelowPage
  cases hp : listMax page with
  | some h => rfl
  | none =>
    have hpe := listMax_none hp
    subst hpe
    simp only [Option.getD_none, pageProvenFrom_nil]
    rw [uncovered_empty _ (by omega)]

/-- Any other fill's store, its own space's hole below the page as the decision computes its upper end. -/
theorem storePageIn_other_below (t : HStore) (m : Nat → List Model.Space) {sp : Model.Space} (hsp : sp ≠ Model.Space.main)
    (page : List Nat) (closed : Nat × Nat) :
    t.storePageIn m sp page closed =
      ((({ t with stored := t.stored ++ page.filter fun i => !t.stored.contains i } : HStore).fillOthers m sp
          (page.filter fun i => !t.stored.contains i) t.anchor closed).withHolesIn sp
        ((({ t with stored := t.stored ++ page.filter fun i => !t.stored.contains i } : HStore).fillOthers m sp
          (page.filter fun i => !t.stored.contains i) t.anchor closed).holesIn sp ++
          uncovered (t.holesIn sp) (t.fillFloor m sp + 1)
            (pageProvenFrom page closed ((listMax page).getD 0) - 1))).raised := by
  unfold HStore.storePageIn
  rw [ite_eq_right hsp]
  cases hp : listMax page with
  | some h => rfl
  | none =>
    have hpe := listMax_none hp
    subst hpe
    simp only [Option.getD_none, pageProvenFrom_nil]
    rw [uncovered_empty _ (by omega)]

/-- The main history's hole as a primitive writes it. -/
theorem apply_add_main (t : HStore) (lo hi : Nat) :
    Prim.apply t (.add ⟨0, 0, 0⟩ lo hi) = { t with holes := t.holes ++ uncovered t.holes lo hi } := by
  have hm : (⟨0, 0, 0⟩ : SyncCore.Index.Space).toSpace = Model.Space.main := rfl
  simp only [Prim.apply, hm, HStore.addFanIn, reaches_main, ite_true, HStore.addIn, HStore.withHolesIn, HStore.holesIn]

/-! ### The raise after a main fill -/

theorem lowest_eq_of_least {holes : List (Nat × Nat)} {a x : Nat} (hax : a < x)
    (hx : ∃ h ∈ holes, h.1 ≤ x ∧ x ≤ h.2) (hmin : ∀ i, a < i → (∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) → x ≤ i) :
    lowestHoledAbove holes a = some x := by
  obtain ⟨l, hl, hlx⟩ := lowest_le hax hx
  have := hmin l (by have := lowest_ge hl; omega) (lowest_attained hl)
  rw [hl, show l = x by omega]

theorem covered_append {H K : List (Nat × Nat)} {i : Nat} :
    (∃ h ∈ H ++ K, h.1 ≤ i ∧ i ≤ h.2) ↔ (∃ h ∈ H, h.1 ≤ i ∧ i ≤ h.2) ∨ (∃ h ∈ K, h.1 ≤ i ∧ i ≤ h.2) := by
  constructor
  · rintro ⟨h, hm, hc⟩
    rcases List.mem_append.mp hm with hm | hm
    · exact Or.inl ⟨h, hm, hc⟩
    · exact Or.inr ⟨h, hm, hc⟩
  · rintro (⟨h, hm, hc⟩ | ⟨h, hm, hc⟩)
    · exact ⟨h, List.mem_append_left _ hm, hc⟩
    · exact ⟨h, List.mem_append_right _ hm, hc⟩

/-- The lowest holed id above `a` once `[lo, hi]` is holed where it was not (`a < lo ≤ hi`): `lo`, or the old lowest
when that is lower. -/
theorem lowest_add {H : List (Nat × Nat)} {a lo hi : Nat} (hal : a < lo) (hle : lo ≤ hi) :
    lowestHoledAbove (H ++ uncovered H lo hi) a = some (((lowestHoledAbove H a).map (min lo)).getD lo) := by
  have hU := inHole_uncovered H lo hi
  apply lowest_eq_of_least
  · cases hL : lowestHoledAbove H a with
    | none => exact hal
    | some l => have := lowest_ge hL; simp only [Option.map_some, Option.getD_some]; omega
  · rw [covered_append]
    cases hL : lowestHoledAbove H a with
    | none =>
      refine Or.inr ((hU lo).mpr ⟨⟨Nat.le_refl _, hle⟩, fun hc => ?_⟩)
      obtain ⟨l, hl, _⟩ := lowest_le hal hc
      rw [hL] at hl; cases hl
    | some l =>
      simp only [Option.map_some, Option.getD_some]
      by_cases hlo : l ≤ lo
      · rw [Nat.min_eq_right hlo]
        exact Or.inl (lowest_attained hL)
      · rw [Nat.min_eq_left (by omega)]
        refine Or.inr ((hU lo).mpr ⟨⟨Nat.le_refl _, hle⟩, fun hc => ?_⟩)
        obtain ⟨l', hl', hle'⟩ := lowest_le hal hc
        rw [hL] at hl'; cases hl'; omega
  · intro i hai hc
    rcases covered_append.mp hc with hc | hc
    · obtain ⟨l, hl, hli⟩ := lowest_le hai hc
      rw [hl]; simp only [Option.map_some, Option.getD_some]; omega
    · have := ((hU i).mp hc).1.1
      cases lowestHoledAbove H a with
      | none => exact this
      | some l => simp only [Option.map_some, Option.getD_some]; omega

/-- A write beside the main history after the raise is the raise after the write. -/
theorem raised_spaceOp {g : HStore → HStore} (hg : SpaceOp g) (Y : HStore) :
    g Y.raised = ((raise Y.synced (listMax Y.stored) (Y.synced.bind (lowestHoledAbove Y.holes))).toList.map
      Prim.setAnchor).foldl Prim.apply (g Y) := by
  rw [raise_view Y]
  cases raise Y.synced (listMax Y.stored) (Y.synced.bind (lowestHoledAbove Y.holes)) with
  | none => rfl
  | some r =>
    simp only [Option.toList_some, List.map_cons, List.map_nil, List.foldl_cons, List.foldl_nil, Prim.apply]
    have h0 := hg Y Y.holes Y.stored Y.synced
    have h1 := hg Y Y.holes Y.stored (some r)
    have hh : (g Y).holes = Y.holes := by have := congrArg HStore.holes h0; exact this
    have hs : (g Y).stored = Y.stored := by have := congrArg HStore.stored h0; exact this
    refine h1.trans ?_
    rw [hh, hs]

theorem spaceOp_fillOthers_main (m : Nat → List Model.Space) (fresh : List Nat) (a : Nat) (closed : Nat × Nat) :
    SpaceOp (fun t => t.fillOthers m Model.Space.main fresh a closed) :=
  spaceOp_foldl _ (fun _ => spaceOp_addFanAllIn (filter_ne_main _) _ _) _

/-- A main fill's other spaces after the raise are the raise after them. -/
theorem raised_fillOthers_main (Y : HStore) (m : Nat → List Model.Space) (fresh : List Nat) (a : Nat)
    (closed : Nat × Nat) :
    Y.raised.fillOthers m Model.Space.main fresh a closed =
      ((raise Y.synced (listMax Y.stored) (Y.synced.bind (lowestHoledAbove Y.holes))).toList.map
        Prim.setAnchor).foldl Prim.apply (Y.fillOthers m Model.Space.main fresh a closed) :=
  raised_spaceOp (spaceOp_fillOthers_main m fresh a closed) Y

/-- Any other fill's other spaces, as `others_apply` leaves them, are the model's `fillOthers`. -/
theorem fold_fillOthers_other (t : HStore) (m : Nat → List Model.Space) {sp : Model.Space} (hsp : sp ≠ Model.Space.main)
    (F : List Nat) (a : Nat) (closed : Nat × Nat) (U : Nat → Nat) (hU : ∀ id, U id = id - 1) :
    (F.filter (a + 1 < ·)).foldl (fun t id => t.addFanAllIn ((m id).filter (· != sp)) (a + 1) (U id)) t =
      t.fillOthers m sp F a closed := by
  unfold HStore.fillOthers
  simp only [ite_eq_right hsp, hU]

theorem withHolesIn_holes_other (t : HStore) {sp : Model.Space} (h : sp ≠ Model.Space.main) (l : List (Nat × Nat)) :
    (t.withHolesIn sp l).holes = t.holes := (withHolesIn_mainEq t h l).holes

theorem holesIn_setStored (t : HStore) (S : List Nat) (sp : Model.Space) :
    ({ t with stored := S } : HStore).holesIn sp = t.holesIn sp := rfl

/-! ### The decision -/

/-- A fill's decision reads the space's newest stored id only through the floor it makes with the derived anchor and
the space's fill mark: any value with the same floor gives the same primitives. -/
theorem decideFill_frame (v : FillView) (n : Option Nat)
    (h : max (max (((raise v.anchor v.newest v.lowestAboveAnchor).or v.anchor).getD 0) (n.getD 0)) v.mark =
      max (max (((raise v.anchor v.newest v.lowestAboveAnchor).or v.anchor).getD 0) (v.spaceNewest.getD 0)) v.mark) :
    decideFill { v with spaceNewest := n } = decideFill v := by
  unfold decideFill
  dsimp only
  rw [h]

/-- A fill's decision refines the model: its primitives, applied to the store whose view it read, are the model's store
of the page as a fill of its space. -/
theorem decideFill_refines (s : HStore) (e : Nat → MsgSpaces) (he : NoThreadZero e) (hb : ThreadsBelowBase e)
    (sp : SyncCore.Index.Space) (hsp : sp.thread < customBase) (page : List Nat) (closed : Nat × Nat) :
    (decideFill (s.fillView e sp page closed)).foldl Prim.apply s =
      s.raised.storePageIn (fun i => (e i).spaces) sp.toSpace page closed := by
  have hfresh : ((page.map (s.item e)).filter fun i => !i.stored) =
      (page.filter fun i => !s.stored.contains i).map (s.item e) := by
    rw [List.filter_map]; rfl
  have hrow : ∀ l : List Nat, ((l.map (s.item e)).map fun i => Prim.noteStored i.id) = l.map Prim.noteStored := by
    intro l; rw [List.map_map]; rfl
  have habove : ∀ (l : List Nat) (b : Nat),
      ((l.map (s.item e)).filter fun i => b + 1 < i.id) = (l.filter (b + 1 < ·)).map (s.item e) := by
    intro l b; rw [List.filter_map]; rfl
  have hstF : (page.filter fun i => !s.raised.stored.contains i) = page.filter fun i => !s.stored.contains i := by
    rw [raised_stored]
  unfold decideFill HStore.fillView
  dsimp only
  rw [hfresh]
  simp only [items_ids]
  generalize hF : page.filter (fun i => !s.stored.contains i) = F
  by_cases hm : sp = ⟨0, 0, 0⟩
  · have hm' : sp.toSpace = Model.Space.main := (toSpace_main_iff hsp).mpr hm
    simp only [ite_eq_left hm]
    rw [List.foldl_append, List.foldl_append, List.foldl_append, List.foldl_append, ← raise_view s,
      ← raised_synced_view s, hrow, fold_noteStored, List.foldl_cons, List.foldl_nil, apply_add_main, habove,
      others_apply s he hb hsp _ (fun _ => closed.1 - 1)]
    simp only [HStore.storePageIn, ite_eq_left hm', HStore.storePage, hstF, hF, fillHole_eq]
    rw [hm', raised_fillOthers_main]
    simp only [raised_stored, raised_holes, HStore.anchor]
    congr 1
    congr 2
    rw [listMax_append]
    cases ha : s.raised.synced with
    | none => rfl
    | some a' =>
      obtain ⟨a0, hs0, hle, hlt⟩ := raised_between ha
      have hlow : s.synced.bind (lowestHoledAbove s.holes) = lowestHoledAbove s.holes a' := by
        rw [hs0, Option.bind_some, lowest_between hle hlt]
      simp only [Option.getD_some, Option.bind_some, hlow]
      split
      · rename_i hlo
        rw [lowest_add (by omega) hlo]
      · rename_i hlo
        rw [uncovered_empty _ (by omega), List.append_nil]
  · have hm' : sp.toSpace ≠ Model.Space.main := mt (toSpace_main_iff hsp).mp hm
    simp only [ite_eq_right hm]
    rw [List.foldl_append, List.foldl_append, List.foldl_append, List.foldl_append, ← raise_view s,
      ← raised_synced_view s, hrow, fold_noteStored, habove, others_apply s he hb hsp _ (fun i => i.id - 1),
      List.foldl_cons, List.foldl_nil, storePageIn_other_below _ _ hm', hstF, hF]
    rw [fold_fillOthers_other _ (fun i => (e i).spaces) hm' _ _ closed (fun id => (s.item e id).id - 1) (fun _ => rfl)]
    simp only [Prim.apply, HStore.addIn, HStore.anchor, holesIn_fillOthers_spf, holesIn_setStored, HStore.fillFloor,
      HStore.newestIn, raised_stored, markIn_of_marks (raised_marks s)]
    rw [raise_view (HStore.withHolesIn _ _ _)]
    congr 3
    simp only [withHolesIn_synced, withHolesIn_stored, fillOthers_synced, fillOthers_stored,
      withHolesIn_holes_other _ hm', listMax_append]
    have hanyF : ∀ b : Nat, ((F.map (s.item e)).any fun i => decide (b + 1 < i.id)) = F.any fun x => decide (b + 1 < x) := by
      intro b; rw [List.any_map]; rfl
    rw [hanyF]
    cases ha : s.raised.synced with
    | none => split <;> rfl
    | some a' =>
      obtain ⟨a0, hs0, hle, hlt⟩ := raised_between ha
      have hlow : s.synced.bind (lowestHoledAbove s.holes) = lowestHoledAbove s.holes a' := by
        rw [hs0, Option.bind_some, lowest_between hle hlt]
      simp only [Option.getD_some, Option.bind_some, hlow]
      by_cases hany : (F.any fun x => decide (a' + 1 < x)) = true
      · simp only [hany, ↓reduceIte]
        obtain ⟨M, hM, hlt'⟩ := List.any_eq_true.mp hany
        have hlt'' := of_decide_eq_true hlt'
        have hmain : Model.Space.main ∈ (fun i => (e i).spaces) M := by
          show Model.Space.main ∈ (e M).spaces
          unfold MsgSpaces.spaces; exact List.mem_cons_self
        rw [raise_covered (fillOthers_hole _ _ _ _ _ _ (a' + 1) (Or.inr ⟨hm', M, hM, hmain, Nat.le_refl _, by omega⟩))]
      · simp only [hany, Bool.false_eq_true, ↓reduceIte]
        have hnil : F.filter (fun x => decide (a' + 1 < x)) = [] :=
          List.filter_eq_nil_iff.mpr fun x hx hp => hany (List.any_eq_true.mpr ⟨x, hx, hp⟩)
        simp only [HStore.fillOthers, hnil, List.foldl_nil, raised_holes]

end Model

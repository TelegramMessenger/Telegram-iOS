import Proofs.One.Stored
import Proofs.History.Liveness

/-!
What history's liveness reads of the finer store's histories beside G (phase C4d, Task 3): each history well formed
(`StoreOk`: its holes ranges inside `[1, topId]`, each id stored once), nothing owed (the one world's channels owe through
M3's machine, never through a history's `behind`) and every unverified id stored (`MainWell`). Kept by every write of the
finer store (`HWell`, one lemma per write).
-/

namespace Proofs

open Model SyncCore SyncCore.History

variable {mp : Nat → List Space}

/-- Nothing owed, every unverified id stored. -/
structure MainWell (s : HStore) : Prop where
  behind : s.behind = []
  unv : ∀ i ∈ s.unverified, i ∈ s.stored

theorem MainWell.of_mainEq {s t : HStore} (e : MainEq t s) (h : MainWell s) : MainWell t :=
  ⟨by rw [e.behind]; exact h.behind, fun i hi => by rw [e.stored]; rw [e.unverified] at hi; exact h.unv i hi⟩

theorem mainWell_empty : MainWell ({} : HStore) := ⟨rfl, fun i hi => by simp at hi⟩

theorem MainWell.raised {s : HStore} (h : MainWell s) : MainWell s.raised :=
  ⟨by rw [raised_behind]; exact h.behind, fun i hi => by rw [raised_stored]; rw [raised_unverified] at hi; exact h.unv i hi⟩

theorem MainWell.deliverAll {s : HStore} (h : MainWell s) (m : Nat → List Space) (xs : List Nat) :
    MainWell (s.deliverAll m xs) :=
  MainWell.of_mainEq (deliverAll_mainEq s m xs)
    ⟨by rw [deliverInOrder_behind]; exact h.behind,
     fun i hi => by rw [deliverInOrder_unverified] at hi; exact (deliverInOrder_stored i).mpr (.inl (h.unv i hi))⟩

theorem MainWell.delete {s : HStore} (h : MainWell s) (id : Nat) :
    MainWell { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) } :=
  ⟨h.behind, fun i hi => by
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hi
    exact List.mem_filter.mpr ⟨h.unv i h1, h2⟩⟩

theorem MainWell.storeOutFresh {s : HStore} (h : MainWell s) (id : Nat) : MainWell (s.storeOutFresh id) :=
  ⟨h.behind, fun i hi => List.mem_append_left _ (h.unv i hi)⟩

theorem MainWell.storeOutAllFresh {s : HStore} (h : MainWell s) (m : Nat → List Space) (id : Nat) :
    MainWell (s.storeOutAllFresh m id) :=
  MainWell.of_mainEq (storeOutAllFresh_mainEq s m id) (h.storeOutFresh id)

theorem MainWell.tooLong {s : HStore} (h : MainWell s) (m : Nat → List Space) (S : List Nat) (n : Nat) :
    MainWell (tooLongStoreAll m s S n) := by
  refine MainWell.of_mainEq (tooLongStoreAll_mainEq_n m s S n) ?_
  have hb : MainWell (tooLongBase s S n) := by
    refine ⟨rfl, fun i hi => ?_⟩
    unfold tooLongBase at hi ⊢
    rcases List.mem_append.mp hi with hi | hi
    · exact List.mem_append_left _ (h.unv i hi)
    · exact List.mem_append_left _ hi
  unfold tooLongStore
  split
  · exact ⟨by rw [clearAboveIf_behind]; exact hb.behind,
      fun i hi => by rw [clearAboveIf_stored]; rw [clearAboveIf_unverified] at hi; exact hb.unv i hi⟩
  · exact hb

/-- The account reset's hole from 1, the anchor dropped (its `s0`). -/
theorem MainWell.resetHoles {s : HStore} (h : MainWell s) (b : List Nat) (hb : b = [] ∨ b = s.behind) :
    MainWell (({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := b } : HStore)
      |>.addOthersEvery 1 topId) :=
  MainWell.of_mainEq (addOthersEvery_mainEq _ _ _)
    ⟨by rcases hb with rfl | rfl
        · rfl
        · exact h.behind, h.unv⟩

theorem MainWell.storeOutIf {s : HStore} (h : MainWell s) (m : Nat → List Space) (top : Nat) :
    MainWell (if s.stored.contains top = true then s else s.storeOutAllFresh m top) := by
  split
  · exact h
  · exact h.storeOutAllFresh m top

theorem MainWell.resetTail {s1 : HStore} (w1 : MainWell s1) (top : Nat) :
    MainWell (({ ({ s1 with stored := s1.stored.filter (· ≤ top), unverified := s1.unverified.filter (· ≤ top) } : HStore)
      with holes := subtractRange s1.holes top topId, synced := some top } : HStore)
      |>.removeTags top topId) :=
  MainWell.of_mainEq (removeTags_mainEq _ _ _) ⟨w1.behind, fun i hi => by
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hi
    exact List.mem_filter.mpr ⟨w1.unv i h1, h2⟩⟩

theorem MainWell.accountReset {s : HStore} (h : MainWell s) (m : Nat → List Space) (S : List Nat) :
    MainWell (accountResetStoreAll m s S) := by
  have h0 := h.resetHoles [] (.inl rfl)
  unfold accountResetStoreAll
  split
  · rename_i top _
    exact (h0.storeOutIf m top).resetTail top
  · exact h0

theorem MainWell.accountResetPast {s : HStore} (h : MainWell s) (m : Nat → List Space) (top : Nat) :
    MainWell (accountResetPastStoreAll m s top) := by
  have w1 := (h.resetHoles s.behind (.inr rfl)).storeOutIf m top
  exact ⟨w1.behind, w1.unv⟩

theorem MainWell.accountResetPastNoTop {s : HStore} (h : MainWell s) : MainWell (accountResetPastNoTopAll s) := by
  have h0 := h.resetHoles s.behind (.inr rfl)
  unfold accountResetPastNoTopAll
  exact ⟨h0.behind, h0.unv⟩

theorem MainWell.channelResetHoles {s : HStore} (h : MainWell s) : MainWell (channelResetHoles s) :=
  MainWell.of_mainEq (addOthersEvery_mainEq _ _ _) ⟨h.behind, h.unv⟩

theorem MainWell.channelResetTop {s : HStore} (h : MainWell s) (m : Nat → List Space) (top : Nat) :
    MainWell (channelResetTop m s top) := by
  unfold Model.channelResetTop; split
  · exact h
  · exact h.storeOutAllFresh m top

theorem MainWell.clearAbove {s : HStore} (h : MainWell s) (x : Nat) : MainWell (s.clearAbove x) :=
  ⟨by rw [clearAbove_behind]; exact h.behind,
   fun i hi => by rw [clearAbove_stored]; rw [clearAbove_unverified] at hi; exact h.unv i hi⟩

theorem MainWell.clearAboveIf {s : HStore} (h : MainWell s) (c : Bool) (x : Nat) : MainWell (s.clearAboveIf c x) :=
  ⟨by rw [clearAboveIf_behind]; exact h.behind,
   fun i hi => by rw [clearAboveIf_stored]; rw [clearAboveIf_unverified] at hi; exact h.unv i hi⟩

theorem MainWell.clearTagsAbove {s : HStore} (h : MainWell s) (x : Nat) : MainWell (s.clearTagsAbove x) :=
  MainWell.of_mainEq (clearTagsAbove_mainEq s x) h

theorem MainWell.clearTagsAboveIf {s : HStore} (h : MainWell s) (c : Bool) (x : Nat) :
    MainWell (s.clearTagsAboveIf c x) :=
  MainWell.of_mainEq (clearTagsAboveIf_mainEq s c x) h

theorem MainWell.channelReset {s : HStore} (h : MainWell s) (m : Nat → List Space) (how : ChannelResetHow)
    (forum : Bool) : MainWell (channelResetWrite m s how forum) := by
  refine MainWell.of_mainEq (channelResetWrite_mainEq m s how forum) ?_
  have h0 := h.channelResetHoles
  cases how with
  | unlisted => exact h0
  | past top => exact ((h0.channelResetTop m top).clearAboveIf _ top).clearTagsAboveIf _ top
  | atAnswer top =>
    have w := ((h0.channelResetTop m top).clearAbove top).clearTagsAbove top
    show MainWell (if _ then _ else _)
    split
    · exact ⟨w.behind, w.unv⟩
    · exact w
  | ahead top =>
    have w := ((h0.channelResetTop m top).clearAbove top).clearTagsAbove top
    refine ⟨by show List.filter _ _ = []; rw [w.behind]; rfl, fun i hi => ?_⟩
    rcases List.mem_append.mp hi with hi | hi
    · exact w.unv i hi
    · exact hi
  | fresh top =>
    have w := ((h0.channelResetTop m top).clearAbove top).clearTagsAbove top
    refine ⟨by show List.filter _ _ = []; rw [w.behind]; rfl, fun i hi => ?_⟩
    simp only [channelResetStoreAll] at hi
    split at hi
    · exact w.unv i hi
    · rcases List.mem_append.mp hi with hi | hi
      · exact w.unv i hi
      · exact hi
  | dropAnchor =>
    refine ⟨h0.behind, fun i hi => ?_⟩
    rcases List.mem_append.mp hi with hi | hi
    · exact h0.unv i hi
    · exact hi

/-! ### The too-long write at any count -/

theorem tooLongStore_eq_n (s : HStore) (server : List Nat) (n : Nat) :
    ∃ h, tooLongStore s server n = { tooLongBase s server n with holes := h } := by
  unfold tooLongStore; split
  · exact clearAboveIf_eq _ _ _
  · exact ⟨_, rfl⟩

/-- `storeOk_tooLongStoreAll` for an answer of ids each once, at any count. -/
theorem storeOk_tooLongStoreAll_n {s : HStore} (h : Model.StoreOk s) (m : Nat → List Space) {S : List Nat} (n : Nat)
    (hnd : S.Nodup) (htopS : ∀ i ∈ S, i ≤ topId) : Model.StoreOk (tooLongStoreAll m s S n) := by
  have hB : ∀ x ∈ (tooLongBase s S n).holes, WellHole x := by
    intro x hx
    simp only [tooLongBase, List.mem_append] at hx
    rcases hx with hx | hx
    · exact h.holes x hx
    · generalize hth : tooLongHole s.synced S = th at hx
      cases th with
      | none => cases hx
      | some y =>
        have hy := tooLongHole_well (x := y) (by rw [hth]; simp)
        simp only [Option.map_some, Option.getD_some] at hx
        exact wellHole_uncovered _ hy.1 hy.2.2 x hx
  have hT : ∀ x ∈ (tooLongStore s S n).holes, WellHole x := by
    unfold tooLongStore; split
    · unfold HStore.clearAboveIf HStore.clearAbove; split
      · split
        · exact wellHole_subtract hB _ _
        · exact hB
      · exact hB
    · exact hB
  have hsh : (tooLongStore s S n).spaceHoles = s.spaceHoles := by
    obtain ⟨_, e⟩ := tooLongStore_eq_n s S n; rw [e]; rfl
  have hTA : AllWell (tooLongStore s S n) := allWell_of_main h.all hsh hT
  have hnew : ∀ id ∈ (S.reverse.take n).filter (fun i => !s.stored.contains i), id - 1 ≤ topId := fun id hid => by
    have := htopS id (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_filter.mp hid).1)); omega
  refine Model.StoreOk.mk2 ?_ ?_
  · unfold tooLongStoreAll; dsimp only
    have hF := allWell_foldl_addFanAllIn _ (fun id => (m id).filter (· != Space.main)) (lo := s.anchor + 1)
      (fun id => id - 1) hTA (by omega) hnew
    have hF2 : AllWell (match listMax S with
        | some top => (List.foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
            (tooLongStore s S n) ((S.reverse.take n).filter fun i => !s.stored.contains i)).clearTagsAboveIf
            (s.clearsAbove top) top
        | none => List.foldl (fun t id => t.addFanAllIn ((m id).filter (· != Space.main)) (s.anchor + 1) (id - 1))
            (tooLongStore s S n) ((S.reverse.take n).filter fun i => !s.stored.contains i)) := by
      split
      · unfold HStore.clearTagsAboveIf HStore.clearTagsAbove; split
        · split
          · exact allWell_removeTags hF _ _
          · exact hF
        · exact hF
      · exact hF
    split
    · rename_i y hy
      have hw := tooLongHole_well (x := y) (by rw [hy]; simp)
      exact allWell_addIn (allWell_addOthersEvery hF2 hw.1 hw.2.2) pinnedSpace (Nat.le_refl 1) hw.2.2
    · exact hF2
  · rw [(tooLongStoreAll_mainEq_n m s S n).stored]
    obtain ⟨_, e⟩ := tooLongStore_eq_n s S n
    rw [e]
    show (s.stored ++ _).Nodup
    rw [List.nodup_append]
    refine ⟨h.stored, (((List.pairwise_reverse.mpr (hnd.imp fun hab => Ne.symm hab)) : List.Nodup _).sublist (List.take_sublist _ _)).filter _, ?_⟩
    intro a ha b hb hab
    subst hab
    simp only [List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hb
    exact hb.2 ha

/-- `storeOk_channelReset` with only the top's bound. -/
theorem storeOk_channelResetTop {s : HStore} (h : Model.StoreOk s) (m : Nat → List Space) {how : ChannelResetHow}
    (ht : ∀ top, (how = .past top ∨ how = .atAnswer top ∨ how = .ahead top ∨ how = .fresh top) → top ≤ topId) :
    Model.StoreOk (channelResetStoreAll m s how) := by
  have h0 := storeOk_channelResetHoles h
  cases how with
  | unlisted => rw [channelResetStoreAll_unlisted]; exact h0
  | dropAnchor => rw [channelResetStoreAll_dropAnchor]; exact ⟨h0.holes, h0.stored, h0.all⟩
  | past top => rw [channelResetStoreAll_past]; exact storeOk_chTopClear h0 m _ (ht top (.inl rfl))
  | atAnswer top =>
    rw [channelResetStoreAll_atAnswer]
    have b := storeOk_chTopClear h0 m true (ht top (.inr (.inl rfl)))
    split
    · exact ⟨b.holes, b.stored, b.all⟩
    · exact b
  | ahead top =>
    rw [channelResetStoreAll_ahead]
    have b := storeOk_chTopClear h0 m true (ht top (.inr (.inr (.inl rfl))))
    exact ⟨b.holes, b.stored, b.all⟩
  | fresh top =>
    rw [channelResetStoreAll_fresh]
    have b := storeOk_chTopClear h0 m true (ht top (.inr (.inr (.inr rfl))))
    exact ⟨b.holes, b.stored, b.all⟩

/-! ### A well-formed history -/

/-- A history history's liveness can read: well formed, nothing owed, every unverified id stored. -/
structure HWell (s : HStore) : Prop where
  ok : Model.StoreOk s
  main : MainWell s

theorem hwell_empty : HWell ({} : HStore) := by
  refine ⟨⟨fun x hx => ?_, by simp, fun sp x hx => ?_⟩, mainWell_empty⟩
  · simp at hx; subst hx; unfold WellHole; decide
  · simp [HStore.holesIn] at hx
    subst hx; unfold WellHole; decide

theorem HWell.raised {s : HStore} (h : HWell s) : HWell s.raised := ⟨storeOk_raised h.ok, h.main.raised⟩

theorem HWell.deliverAll {s : HStore} (h : HWell s) (m : Nat → List Space) {xs : List Nat} (hx : xs.Nodup)
    (ht : ∀ i ∈ xs, i ≤ topId) : HWell (s.deliverAll m xs) :=
  ⟨storeOk_deliverAll h.ok m hx ht, h.main.deliverAll m xs⟩

theorem HWell.delete {s : HStore} (h : HWell s) (id : Nat) :
    HWell { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) } :=
  ⟨⟨h.ok.holes, h.ok.stored.filter _, allWell_of_main h.ok.all rfl h.ok.holes⟩, h.main.delete id⟩

theorem HWell.tooLong {s : HStore} (h : HWell s) (m : Nat → List Space) {S : List Nat} (n : Nat) (hnd : S.Nodup)
    (ht : ∀ i ∈ S, i ≤ topId) : HWell (tooLongStoreAll m s S n) :=
  ⟨storeOk_tooLongStoreAll_n h.ok m n hnd ht, h.main.tooLong m S n⟩

theorem HWell.channelReset {s : HStore} (h : HWell s) (m : Nat → List Space) {how : ChannelResetHow}
    (ht : ∀ top, (how = .past top ∨ how = .atAnswer top ∨ how = .ahead top ∨ how = .fresh top) → top ≤ topId) :
    HWell (channelResetWrite m s how false) :=
  ⟨storeOk_channelResetTop h.ok m ht, h.main.channelReset m how false⟩

/-! ### A chat's writes -/

theorem idsOnce_top {xs : List Nat} (h : ∀ i ∈ xs, i ≤ topId) : ∀ i ∈ idsOnce xs, i ≤ topId :=
  fun i hi => h i (mem_idsOnce.mp hi)

theorem RChat.well_deliver {c : RChat} (h : HWell c.history) (ms : List (Nat × StoredMessage))
    (ht : ∀ x ∈ ms, x.1 ≤ topId) : HWell (c.deliver mp ms).history := by
  unfold RChat.deliver RChat.withHistory
  refine (h.deliverAll _ (idsOnce_nodup _) (idsOnce_top fun i hi => ?_)).raised
  obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hi; exact ht x hx

theorem RChat.well_deliverHistory {c : RChat} (h : HWell c.history) {ids : List Nat} (ht : ∀ i ∈ ids, i ≤ topId) :
    HWell (c.deliverHistory mp ids).history :=
  (h.deliverAll _ (idsOnce_nodup _) (idsOnce_top ht)).raised

theorem RChat.well_edit {c : RChat} (h : HWell c.history) (id : Nat) (m : StoredMessage) : HWell (c.edit id m).history := by
  unfold RChat.edit RChat.putDate; split <;> exact h

theorem RChat.well_delete {c : RChat} (h : HWell c.history) (id : Nat) : HWell (c.delete id).history := h.delete id

theorem RChat.well_tooLong {c : RChat} (h : HWell c.history) (ms : List (Nat × StoredMessage))
    (ht : ∀ x ∈ ms, x.1 ≤ topId) : HWell (c.tooLong mp ms).history := by
  unfold RChat.tooLong RChat.withHistory
  refine (h.tooLong _ _ (idsOnce_nodup _) (idsOnce_top fun i hi => ?_)).raised
  obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hi; exact ht x hx

theorem RChat.well_accountReset {c : RChat} (h : HWell c.history) (t : ResetTop) (past : Bool)
    (ht : ∀ top, t.top = some top → top ≤ topId) : HWell (c.accountReset mp t past).history := by
  unfold RChat.accountReset
  dsimp only
  split
  · rename_i top _ htop
    unfold RChat.withHistory; refine HWell.raised ?_
    split
    · exact ⟨storeOk_accountResetPast h.ok _ (ht top htop), h.main.accountResetPast _ _⟩
    · exact ⟨storeOk_accountReset h.ok _ (by simpa using ht top htop), h.main.accountReset _ _⟩
  · unfold RChat.withHistory; refine HWell.raised ?_
    split
    · exact ⟨storeOk_accountResetPastNoTop h.ok, h.main.accountResetPastNoTop⟩
    · exact ⟨storeOk_accountReset h.ok _ (by simp), h.main.accountReset _ _⟩
  · unfold RChat.withHistory; refine HWell.raised ?_
    exact ⟨storeOk_accountReset h.ok _ (by simp), h.main.accountReset _ _⟩

theorem RChat.well_putDate {c : RChat} (h : HWell c.history) (id : Nat) (m : StoredMessage) :
    HWell (c.putDate id m).history := h

theorem RChat.well_eraseDate {c : RChat} (h : HWell c.history) (id : Nat) : HWell (c.eraseDate id).history := h

end Proofs

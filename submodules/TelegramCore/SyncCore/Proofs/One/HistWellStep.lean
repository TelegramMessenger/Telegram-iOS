import Proofs.One.HistWellStore
import Proofs.One.Agrees

/-!
The finer store's histories well formed across a move of history's machine, and in every reachable one world (phase
C4d, Task 3): the projection is `HolesOk` (its stores are the histories, its records' ids each once and within the
holes' range, `RecWell`), so its move is (`HolesOk.next`), and what the move writes back is a store of it; a commit's
write keeps nothing owed and every unverified id stored (`mainWell_commitKind`). `sw_well_always`.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- The page records' ids: each once, within the holes' range. -/
def RecWell (o : OneHistory) : Prop := ∀ a ∈ o.world.answered, a.ids.Nodup ∧ ∀ i ∈ a.ids, i ≤ topId

/-! ### A commit's write -/

theorem mainWell_commitKind_main_validate {w : HistoryWorld} {a : PageRec} (g : a.gaps = w.gaps)
    (h : MainWell (w.store a.entry.key.peer)) :
    MainWell (validateStoreAll w.spacesOf (w.store a.entry.key.peer) (commitPage w a) (a.gone.getD [])
      (commitFound w a)).raised := by
  refine MainWell.raised (MainWell.of_mainEq (validateStoreAll_mainEq _ _ _ _ _) ⟨by unfold validateStore; exact h.behind,
    fun i hi => ?_⟩)
  obtain ⟨hs, hu, -⟩ := validateStore_facts (w.store a.entry.key.peer) (commitPage w a) (a.gone.getD []) (commitFound w a)
  obtain ⟨h1, -, -, h4⟩ := (hu i).mp hi
  exact (hs i).mpr (.inl ⟨h.unv i h1, h4⟩)

theorem mainWell_commitKind_main {w : HistoryWorld} {a : PageRec} {closed : Nat × Nat} {X : HStore}
    (K : CommitKind w a closed X) (hsp : a.entry.sp = Space.main) (h : MainWell (w.store a.entry.key.peer)) :
    MainWell X.raised := by
  cases K with
  | validate _ =>
    refine MainWell.raised (MainWell.of_mainEq (validateStoreAll_mainEq _ _ _ _ _) ⟨by unfold validateStore; exact h.behind,
      fun i hi => ?_⟩)
    obtain ⟨hs, hu, -⟩ := validateStore_facts (w.store a.entry.key.peer) (commitPage w a) (a.gone.getD []) (commitFound w a)
    obtain ⟨h1, -, -, h4⟩ := (hu i).mp hi
    exact (hs i).mpr (.inl ⟨h.unv i h1, h4⟩)
  | stale _ _ =>
    rw [hsp]
    have e := staleStoreIn_main w.spacesOf (!w.reconciles a.entry.key.peer) (w.store a.entry.key.peer) (commitPage w a)
      (commitPage w a) a.ids closed a.newest
    refine MainWell.raised ⟨?_, fun i hi => ?_⟩
    · rw [fillToTop_behind, e.behind]; simp [staleStore, h.behind]
    · rw [fillToTop_unverified, e.unverified] at hi
      rw [fillToTop_stored, e.stored]
      simp only [staleStore, closeFill_unverified, storePage_unverified, closeFill_stored, storePage_stored,
        List.mem_append, List.mem_filter] at hi ⊢
      rcases hi with hi | hi
      · exact .inl (h.unv i hi)
      · by_cases hs : i ∈ (w.store a.entry.key.peer).stored
        · exact .inl hs
        · exact .inr ⟨hi, by simpa using hs⟩
  | fresh _ _ =>
    rw [hsp]
    obtain ⟨hs, hu, -⟩ := commitFresh_store (w.store a.entry.key.peer) w a (commitPage w a) (a.gone.getD []) closed hsp
      (!w.reconciles a.entry.key.peer) w.spacesOf
    refine ⟨?_, fun i hi => ?_⟩
    · rw [raised_behind, fillToTop_behind, reholeAfter_behind,
        (commitStoreIn_main _ _ _ _ _ _ _ _).behind]
      simp [commitStore, h.behind]
    · obtain ⟨h1, h2⟩ := (hu i).mp hi
      exact (hs i).mpr ⟨.inl (h.unv i h1), h2⟩

theorem mainWell_commitKind {w : HistoryWorld} {a : PageRec} {closed : Nat × Nat} {X : HStore}
    (K : CommitKind w a closed X) (h : MainWell (w.store a.entry.key.peer)) : MainWell X.raised := by
  cases K with
  | validate g => exact mainWell_commitKind_main_validate g h
  | stale g1 g2 =>
    by_cases hsp : a.entry.sp = Space.main
    · exact mainWell_commitKind_main (.stale g1 g2) hsp h
    obtain ⟨hs, hu, hb, -⟩ := storePageIn_other (w.store a.entry.key.peer) w.spacesOf hsp (commitPage w a) closed
    have e := staleStoreIn_other w.spacesOf hsp (!w.reconciles a.entry.key.peer) (w.store a.entry.key.peer)
      (commitPage w a) (commitPage w a) a.ids closed a.newest
    refine MainWell.raised ⟨?_, fun i hi => ?_⟩
    · rw [fillToTop_behind, e.behind]; simp only [HStore.addUnverified]; rw [hb]; exact h.behind
    · rw [fillToTop_unverified, e.unverified] at hi
      rw [fillToTop_stored, e.stored]
      simp only [HStore.addUnverified, List.mem_append] at hi ⊢
      rw [hs]
      rw [hu] at hi
      rcases hi with hi | hi
      · exact List.mem_append_left _ (h.unv i hi)
      · by_cases hst : i ∈ (w.store a.entry.key.peer).stored
        · exact List.mem_append_left _ hst
        · exact List.mem_append_right _ (List.mem_filter.mpr ⟨hi, by simpa using hst⟩)
  | fresh g1 g2 =>
    by_cases hsp : a.entry.sp = Space.main
    · exact mainWell_commitKind_main (.fresh g1 g2) hsp h
    obtain ⟨hs, hu, hb, -⟩ := storePageIn_other (w.store a.entry.key.peer) w.spacesOf hsp (commitPage w a) closed
    have e := commitStoreIn_other w.spacesOf hsp (!w.reconciles a.entry.key.peer) (w.store a.entry.key.peer)
      (commitPage w a) (a.gone.getD []) a.ids closed a.newest
    refine MainWell.raised ⟨?_, fun i hi => ?_⟩
    · rw [fillToTop_behind, reholeAfter_behind, e.behind]; simp only [HStore.dropGone]; rw [hb]; exact h.behind
    · rw [fillToTop_unverified, reholeAfter_unverified, e.unverified] at hi
      rw [fillToTop_stored, reholeAfter_stored, e.stored]
      simp only [HStore.dropGone, List.mem_filter] at hi ⊢
      rw [hu] at hi
      rw [hs]
      exact ⟨List.mem_append_left _ (h.unv i hi.1), hi.2⟩

theorem MainWell.dialogTopAll {s : HStore} (h : MainWell s) (m : Nat → List Space) (cf : Bool) (top : Nat) :
    MainWell (s.dialogTopAll m cf false top).raised := by
  have e := dialogTopAll_mainEq s m cf false top
  obtain ⟨hs, hu, hb, _, _⟩ := dialogTopMain_facts s cf false top
  refine ⟨by rw [raised_behind, e.behind, hb, h.behind], fun i hi => ?_⟩
  rw [raised_unverified, e.unverified, hu] at hi
  rw [raised_stored, e.stored]; exact (hs i).mpr (.inl (h.unv i hi))

/-- A move of history's machine keeps every store with nothing owed and its unverified ids stored. -/
theorem mainWell_next {w W : HistoryWorld} {d : HChoice} (hm : d.ofMachine = true) (hn : w.next d = some W)
    (h : ∀ k, MainWell (w.store k)) : ∀ k, MainWell (W.store k) := by
  rcases stores_next hm hn with ⟨hst, -⟩ | ⟨i, t, plan, rfl, _, hWe⟩ | ⟨peer, c, top, rfl, _, _, rfl⟩ |
      ⟨peer, sp, rfl, -, -, rfl⟩ | ⟨peer, id, e, rfl, -, rfl⟩
  · intro k; rw [store_congr hst]; exact h k
  rotate_left
  · intro k
    rw [HistoryWorld.writeStore, store_setStore]
    split
    · exact (h peer).dialogTopAll _ _ _
    · exact h k
  · intro k
    by_cases hk : k = peer
    · subst hk; rw [store_setStore_same]; exact MainWell.of_mainEq (seedIn_mainEq _ _) (h k)
    · rw [store_setStore_other _ _ hk]; exact h k
  · intro k
    show MainWell ((w.writeStore peer _).store k)
    rw [HistoryWorld.writeStore, store_setStore]
    split
    · exact MainWell.raised (MainWell.of_mainEq (joinSpaces_mainEq _ _ _ _) (h peer))
    · exact h k
  subst hWe
  generalize hw1 : ({ w with effects := w.effects.eraseIdx i } : HistoryWorld) = w1
  have hs1 : ∀ k, w1.store k = w.store k := fun k => by rw [← hw1]; rfl
  rcases commit_cases w1 t plan with hst | ⟨a, ha, X, kind, hst⟩
  · intro k; rw [store_congr hst, hs1]; exact h k
  intro k
  rw [store_congr hst, HistoryWorld.writeStore, store_setStore]
  split
  · exact mainWell_commitKind kind (by rw [hs1]; exact h _)
  · rw [hs1]; exact h k

/-! ### The projection -/

theorem project_store_cases (o : OneHistory) (L : List OneChat) (k : Nat) :
    (o.project L).store k = {} ∨ ∃ c ∈ L, (o.project L).store k = c.history := by
  simp only [HistoryWorld.store, OneHistory.project]
  cases hf : (L.map fun c => (c.chat.peer, c.history)).find? (·.1 == k) with
  | none => exact .inl rfl
  | some x =>
    right
    obtain ⟨c, hc, rfl⟩ := List.mem_map.mp (List.mem_of_find?_eq_some hf)
    exact ⟨c, hc, rfl⟩

/-- A chat of the projection: its history is one `Well` covers. -/
theorem oneChats_well {v : World} (hv : Reachable v) {r : RStore} (w : r.Well (ChanK v.server)) {c : OneChat}
    (hc : c ∈ oneChats r v.server) : HWell c.history := by
  obtain ⟨shape, hnd, hsr⟩ := (inv_of_reachable hv).shape
  rcases oneChats_cases hc with ⟨_, p, hp, rfl⟩ | ⟨ch, hch, hl, rfl⟩
  · exact w.1 _
  · rw [reach_shape hsr, ← reach_ids hsr] at hch
    obtain ⟨cs, hcs, rfl⟩ := List.mem_map.mp hch
    exact w.2 _ ⟨cs, hcs, rfl⟩

/-- A page record's ids each lie in its space. -/
theorem recSpaces {v : World} (hv : Reachable v) (f : Fits v.server) {o : OneHistory} {r : RStore} (g : GInv v r)
    (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r) :
    ∀ a ∈ o.world.answered, ∀ i ∈ a.ids, a.entry.sp ∈ r.spacesOf i := by
  intro a ha i hi
  obtain ⟨_, _, _, _, _, _, _, _, _, _, _, R⟩ := recCtx hv f g H M K ha
  exact R.spaces i hi

theorem holesOk_project {v : World} (hv : Reachable v) {o : OneHistory} {r : RStore} (w : r.Well (ChanK v.server))
    (rw : RecWell o) (hsp : ∀ a ∈ o.world.answered, ∀ i ∈ a.ids, a.entry.sp ∈ r.spacesOf i) :
    HolesOk ((o.at r).project (oneChats r v.server)) := by
  refine HolesOk.of (fun k => ?_) (fun a ha => (rw a ha).1) (fun a ha => (rw a ha).2) (fun a ha i hi => ?_)
  · rcases project_store_cases (o.at r) (oneChats r v.server) k with e | ⟨c, hc, e⟩
    · rw [e]; exact hwell_empty.ok
    · rw [e]; exact (oneChats_well hv w hc).ok
  · rw [project_spacesOf]; exact hsp a ha i hi

/-! ### What a move writes back -/

theorem histOf_chat {x : RStore} {p : PeerId} (hp : ∀ i, p ≠ .channel i) : histOf x p = (x.chat p).history := by
  cases p with
  | user i => rfl
  | chat i => rfl
  | channel i => exact absurd rfl (hp i)

/-- The histories a move writes back, each a store of the moved world. -/
theorem well_adopt {v : World} (hv : Reachable v) {r : RStore} (w : r.Well (ChanK v.server)) {W : HistoryWorld}
    (hW : ∀ c ∈ oneChats r v.server, HWell (W.store c.chat.peer)) :
    (r.adoptHistories (oneChats r v.server) W).Well (ChanK v.server) := by
  have key : ∀ q, (HWell (histOf r q)) → HWell (histOf (r.adoptHistories (oneChats r v.server) W) q) := by
    intro q hq
    rw [adopt_histOf]
    split
    · rename_i c hf; exact hW c (List.mem_of_find?_eq_some hf)
    · exact hq
  refine ⟨fun p => ?_, fun ch k => ?_⟩
  · by_cases hp : ∃ i, p = .channel i
    · obtain ⟨i, rfl⟩ := hp
      unfold RStore.adoptHistories; rw [adoptHistories_chat_channel]; exact w.1 _
    · have hp' : ∀ i, p ≠ .channel i := fun i e => hp ⟨i, e⟩
      have := key p (by rw [histOf_chat hp']; exact w.1 p)
      rwa [histOf_chat hp'] at this
  · exact key (.channel ⟨ch⟩) (w.2 ch k)

/-! ### Every move -/

/-- A move of history's machine keeps the histories and the records well formed. -/
theorem well_hs {v : World} (hv : Reachable v) (f : Fits v.server) {o o' : OneHistory} {r r' : RStore}
    {left : List Nat} {d : HChoice} (g : GInv v r) (H : HeardOk v o r) (M : MachOk v o r) (K : RecordsOk v o r)
    (w : r.Well (ChanK v.server)) (rw : RecWell o) (hn : o.next r v.server left d = some (o', r')) :
    r'.Well (ChanK v.server) ∧ RecWell o' := by
  obtain ⟨hmach, hjoin, hcase⟩ := oneNext_cases hn
  rcases hcase with ⟨hrf, rfl⟩ | ⟨W, hW, rfl, rfl⟩
  · obtain ⟨_, hc⟩ := refused_cases hrf
    refine ⟨w, fun a ha => rw a ?_⟩
    rcases hc with ⟨i, q, _, _, he⟩ | ⟨i, q, _, _, he⟩ <;> rw [he] at ha <;> exact ha
  have hsp := recSpaces hv f g H M K
  have hP := holesOk_project hv w rw hsp
  have hWok : HolesOk W := by
    refine hP.next (fun c hc => ?_) (fun c hc i hi => ?_) (fun h => by rw [hmach] at h; cases h)
      (fun h => by rw [hmach] at h; cases h) (fun h => by rw [hmach] at h; cases h) hW
    · obtain ⟨c', hc', rfl⟩ := List.mem_map.mp hc
      obtain ⟨_, _, _, _, _, _, x⟩ := chatCtx hv f g H hc'
      exact x.sorted
    · obtain ⟨c', hc', rfl⟩ := List.mem_map.mp hc
      obtain ⟨_, _, _, _, _, _, x⟩ := chatCtx hv f g H hc'
      exact (x.L.real i (x.L.curMade i ((x.srv i).mp hi)).2).2
  have hmw := mainWell_next hmach hW fun k => by
    rcases project_store_cases (o.at r) (oneChats r v.server) k with e | ⟨c, hc, e⟩
    · rw [e]; exact mainWell_empty
    · rw [e]; exact (oneChats_well hv w hc).main
  exact ⟨well_adopt hv w fun c _ => ⟨hWok.store _, hmw _⟩, fun a ha => ⟨hWok.ids a ha, hWok.idsTop a ha⟩⟩

/-- An M3 move keeps the records' ids (a gap moves a record's epoch only). -/
theorem recWell_afterMain {o : OneHistory} (rw : RecWell o) (before : World) (c : Choice) (after : World) (r r' : RStore) :
    RecWell (o.afterMain before c after r r') := by
  have gp : ∀ (x : OneHistory) (on : Nat → Bool), RecWell x → RecWell (x.gapped on) := by
    intro x on hx a ha
    simp only [OneHistory.gapped, List.mem_map] at ha
    obtain ⟨b, hb, rfl⟩ := ha
    split
    · exact hx b hb
    · exact hx b hb
  unfold OneHistory.afterMain
  split
  · intro a ha; simp [HistoryWorld.killed] at ha
  · split
    · exact rw
    · exact rw
  · split
    · exact rw
    · exact rw
  · split
    · exact fun a ha => gp o (fun _ => true) rw a ha
    · exact rw
  · split
    · split
      · exact rw
      · exact rw
    · exact rw
  · split
    · split
      · exact rw
      · exact gp o _ rw
    · exact rw
  · split
    · split
      · exact rw
      · split
        · exact gp _ _ rw
        · exact rw
    · exact rw
  · exact rw

/-- The one world's histories and page records well formed. -/
structure SWell (w : SyncWorld) : Prop where
  store : w.rstore.Well (ChanK w.main.server)
  recs : RecWell w.hist

/-- Every reachable one world whose server's ids lie within the holes' range has its finer store's histories well formed
and its page records' ids each once within that range (phase C4d, Task 3). -/
theorem sw_well_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) : SWell w := by
  induction h with
  | initial => exact ⟨well_ofStore _, fun a ha => by cases ha⟩
  | fresh => exact ⟨well_ofStore _, fun a ha => by cases ha⟩
  | @step w0 w1 hr s ih =>
    have hmr := sw_main_reachable hr
    rcases sw_one_moves s with ⟨c, hn, hrs, hhs⟩ | ⟨hm, hrs, hhs⟩ | ⟨⟨d, hd⟩, hm⟩
    · have S := ih (fits_next (inv_of_reachable hmr) hn f)
      refine ⟨?_, ?_⟩
      · rw [hrs]; exact well_chanK (chanGrows_next hn) (well_afterMain hmr S.store hn f)
      · rw [hhs]; exact recWell_afterMain S.recs _ _ _ _ _
    · have S := ih (hm ▸ f)
      refine ⟨?_, ?_⟩
      · rw [hrs, hm]; exact S.store
      · rw [hhs]; exact S.recs
    · have f0 : Fits w0.main.server := by rw [← hm]; exact f
      obtain ⟨g, H, K, M⟩ := sw_oneInv_always hr f0
      have S := ih f0
      simp only [SyncWorld.next] at hd
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hd
      obtain ⟨h1, h2⟩ := well_hs hmr f0 g H M K S.store S.recs hx
      exact ⟨h1, h2⟩

end Proofs

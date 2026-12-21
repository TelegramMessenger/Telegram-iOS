import Proofs.History.Liveness

/-!
What an open view shows (R6, Task 4): in every reachable view world (`HViewWorld`: the history world, every move followed
by every open view's update) each view shows ids the store holds in its space, and no server id of the space between two
ids it shows is left out (`history_views_always`): no view shows messages on both sides of a missing one. A step keeps
the server's ids below the old next id as they were and a stored server id stored (`HKeeps`); with G in every space of the
new world (`history_agrees_in_always`), each part of the update keeps the view contiguous: what it kept lay contiguous
before, an id it adds has no missing message between it and the kept block, and an opened view starts above every hole
of its space.
-/

namespace Model

open SyncCore SyncCore.History

/-- What every open view shows (R6's G of a view): ids the store holds in the view's space, and every server id of the
space between two of them. -/
def ViewsOk (w : HViewWorld) : Prop :=
  ∀ e ∈ w.shown, (∀ i ∈ e.2, i ∈ (w.h.store e.1.1).stored ∧ e.1.2 ∈ w.h.spacesOf i) ∧
    ∀ a ∈ e.2, ∀ b ∈ e.2, ∀ i ∈ w.h.serverIn e.1.1 e.1.2, a < i → i < b → i ∈ e.2

/-- Every run of the view world is a run of the history world. -/
theorem hv_reachable {w : HViewWorld} (h : HVReachable w) : HReachable w.h := by
  induction h with
  | initial chats nextId spaces h1 h2 h3 => exact .initial chats nextId spaces h1 h2 h3
  | step _ hn ih =>
    simp only [HViewWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨h', hn', rfl⟩ := hn
    exact .step ih hn'
  | kill _ ih => exact .kill ih
  | launch _ hc ih => exact .launch ih hc

/-! ### What a history step keeps -/

/-- What a step of the history world keeps that a view relies on: a server id below the old next id was the server's
before, a server id stored before is stored still while the server has it, and a server id not stored keeps its
spaces (a retag changes a stored message's only). -/
structure HKeeps (w w' : HistoryWorld) : Prop where
  server : ∀ p, ∀ i ∈ w'.serverIds p, i < w.nextId → i ∈ w.serverIds p
  stored : ∀ p, ∀ i ∈ w.serverIds p, i ∈ (w.store p).stored → i ∈ w'.serverIds p → i ∈ (w'.store p).stored
  spaces : ∀ p i, i ∈ w'.serverIds p → i ∉ (w'.store p).stored → w'.spacesOf i = w.spacesOf i

theorem HKeeps.same {w w' : HistoryWorld} (hs : w'.stores = w.stores) (hc : w'.chats = w.chats)
    (hsp : w'.spaces = w.spaces) : HKeeps w w' := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  exact ⟨fun p i hi _ => by rw [hsv] at hi; exact hi, fun p i _ hs' _ => by rw [hst]; exact hs',
    fun _ i _ _ => spacesOf_congr hsp i⟩

/-- A step that writes one store and changes the servers only by dropping ids or making the next one. -/
theorem HKeeps.write {w w' : HistoryWorld} {p : Nat} {X : HStore} (hs : w'.stores = (w.setStore p X).stores)
    (hsp : w'.spaces = w.spaces) (hsv : ∀ q, ∀ i ∈ w'.serverIds q, i ∈ w.serverIds q ∨ w.nextId ≤ i)
    (hX : ∀ i ∈ w.serverIds p, i ∈ (w.store p).stored → i ∈ w'.serverIds p → i ∈ X.stored) : HKeeps w w' := by
  have hst : ∀ q, w'.store q = if q = p then X else w.store q := fun q => by
    have : w'.store q = (w.setStore p X).store q := by simp only [HistoryWorld.store, hs]
    rw [this, store_setStore]
  refine ⟨fun q i hi hlt => ?_, fun q i hi hs' hi' => ?_, fun _ i _ _ => spacesOf_congr hsp i⟩
  · rcases hsv q i hi with h | h
    · exact h
    · omega
  · rw [hst]; split
    · rename_i h; subst h; exact hX i hi hs' hi'
    · exact hs'

/-- A step that writes one store and keeps the chats. -/
theorem HKeeps.writeSame {w w' : HistoryWorld} {p : Nat} {X : HStore} (hs : w'.stores = (w.setStore p X).stores)
    (hc : w'.chats = w.chats) (hsp : w'.spaces = w.spaces)
    (hX : ∀ i ∈ w.serverIds p, i ∈ (w.store p).stored → i ∈ X.stored) : HKeeps w w' := by
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  exact HKeeps.write hs hsp (fun q i hi => Or.inl (by rw [hsv] at hi; exact hi))
    (fun i hi hs' _ => hX i hi hs')

theorem HKeeps.congrLeft {v w w' : HistoryWorld} (h : HKeeps v w') (hs : v.stores = w.stores) (hc : v.chats = w.chats)
    (hn : v.nextId = w.nextId) (hsp : v.spaces = w.spaces) : HKeeps w w' := by
  have hst : ∀ p, v.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, v.serverIds p = w.serverIds p := fun p => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  refine ⟨fun p i hi hlt => ?_, fun p i hi hs' hi' => ?_, fun p i h1 h2 => (h.spaces p i h1 h2).trans (spacesOf_congr hsp i)⟩
  · rw [← hsv]; exact h.server p i hi (by rw [hn]; exact hlt)
  · exact h.stored p i (by rw [hsv]; exact hi) (by rw [hst]; exact hs') hi'

theorem serverIds_delChat {w w' : HistoryWorld} {peer id : Nat} (hchats : w'.chats = w.chats.map (delChat peer id))
    (q i : Nat) : i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i = id) := by
  have hg' : ∀ d, (delChat peer id d).peer = d.peer := fun d => by simp only [delChat]; split <;> rfl
  have hch : w'.chat? q = (w.chat? q).map (delChat peer id) := by
    simp only [HistoryWorld.chat?, hchats, List.find?_map]
    congr 1; congr 1; funext d; simp [hg']
  simp only [HistoryWorld.serverIds, hch]
  cases hcq : w.chat? q with
  | none => simp
  | some d =>
    have hdp := (chat?_mem hcq).2
    by_cases hq : q = peer
    · subst hq
      have : (d.peer == q) = true := by simp [hdp]
      simp [delChat, this, List.mem_filter]
    · have : (d.peer == peer) = false := by simp; omega
      simp [delChat, this, hq]

/-- A fresh commit's store keeps every stored id but the gone. -/
theorem commitStoreIn_keeps (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    ∀ i ∈ s.stored, i ∉ gone → i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).stored := by
  intro i hi hg
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).stored]
    simp only [commitStore, HStore.closeFill, HStore.storePage, raised_stored, List.mem_filter, List.mem_append]
    exact ⟨Or.inl hi, by simpa using hg⟩
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).stored]
    simp only [HStore.dropGone, List.mem_filter]
    rw [(storePageIn_other s m hsp page closed).1]
    exact ⟨List.mem_append_left _ hi, by simpa using hg⟩

/-- A stale page's store keeps every stored id. -/
theorem staleStoreIn_keeps (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page ids answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    ∀ i ∈ s.stored, i ∈ (staleStoreIn m sp ch s page ids answer closed n₀).stored := by
  intro i hi
  by_cases hsp : sp = Space.main
  · rw [(staleStoreIn_main' m hsp ch s page ids answer closed n₀).stored]
    simp only [staleStore, HStore.closeFill, HStore.storePage, raised_stored, List.mem_append]
    exact Or.inl hi
  · rw [(staleStoreIn_other m hsp ch s page ids answer closed n₀).stored]
    simp only [HStore.addUnverified]
    rw [(storePageIn_other s m hsp page closed).1]
    exact List.mem_append_left _ hi

theorem hkeeps_perform {w : HistoryWorld} (hi : HInv w) (e : History.Effect Token) : HKeeps w (w.performEffect e) := by
  cases e with
  | send => exact HKeeps.same rfl rfl rfl
  | startTimer => exact HKeeps.same rfl rfl rfl
  | cancel => exact HKeeps.same rfl rfl rfl
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · exact HKeeps.same rfl rfl rfl
    · exact HKeeps.same rfl rfl rfl
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · exact HKeeps.same rfl rfl rfl
    · exact HKeeps.same rfl rfl rfl
  | commit t plan =>
    simp only [HistoryWorld.performEffect]
    unfold HistoryWorld.commit
    split
    · exact HKeeps.same rfl rfl rfl
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      have hrm := (record?_mem hc).1
      have hgone : r.gaps = w.gaps → ∀ i ∈ w.serverIds r.entry.key.peer, i ∉ r.gone.getD [] :=
        fun hgap i hs hg' => by
          cases hk : w.chat? r.entry.key.peer with
          | none => rw [serverIds_unknown hk] at hs; cases hs
          | some _ =>
          have okR := hi.records r hrm hgap (by rw [hk]; rfl)
          cases hg : r.gone with
          | none => rw [hg] at hg'; cases hg'
          | some g => rw [hg] at hg'; exact (okR.gone g hg i hg').1 hs
      dsimp only
      split
      · split
        · exact HKeeps.same rfl rfl rfl
        · rename_i hgap
          have hgap' : r.gaps = w.gaps := by simpa using hgap
          refine HKeeps.writeSame rfl rfl rfl fun i hs hst => ?_
          rw [raised_stored, (validateStoreAll_mainEq _ _ _ _ _).stored, validateStore_stored]
          exact Or.inl ⟨hst, hgone hgap' i hs⟩
      split
      · split
        · refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
          rw [raised_stored, fillToTop_stored]
          exact staleStoreIn_keeps _ _ _ _ _ _ _ _ _ i hst
        · exact HKeeps.same rfl rfl rfl
      · rename_i hgap
        have hgap' : r.gaps = w.gaps := by simpa using hgap
        split
        · refine HKeeps.writeSame rfl rfl rfl fun i hs hst => ?_
          rw [raised_stored, fillToTop_stored, reholeAfter_stored]
          exact commitStoreIn_keeps _ _ _ _ _ _ _ _ _ i hst (hgone hgap' i hs)
        · exact HKeeps.same rfl rfl rfl

/-- The chats after a push of several messages, `ids`, in `peer`'s chat (`c`, its chat). -/
def newMsgsChat (c : HChat) (peer : Nat) (ids : List Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := c.server ++ ids } else d

theorem serverIds_newMsgs {w w' : HistoryWorld} {peer : Nat} {c : HChat} (hc : w.chat? peer = some c) {ids : List Nat}
    (hchats : w'.chats = w.chats.map (newMsgsChat c peer ids)) (q i : Nat) :
    i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∨ (q = peer ∧ i ∈ ids) := by
  obtain ⟨_, hcp⟩ := chat?_mem hc
  have hg : ∀ d, (newMsgsChat c peer ids d).peer = d.peer := fun d => by simp only [newMsgsChat]; split <;> rfl
  have hch : w'.chat? q = (w.chat? q).map (newMsgsChat c peer ids) := by
    simp only [HistoryWorld.chat?, hchats, List.find?_map]
    congr 1; congr 1; funext d; simp [hg]
  simp only [HistoryWorld.serverIds, hch]
  by_cases hq : q = peer
  · subst hq; rw [hc]; simp [newMsgsChat, hcp]
  · cases hcq : w.chat? q with
    | none => simp [hq]
    | some d =>
      have hdp := (chat?_mem hcq).2
      have hne : (d.peer == peer) = false := by simp; omega
      simp [newMsgsChat, hne, hq]

/-- What every step of the history world keeps. -/
theorem hkeeps_next {w w' : HistoryWorld} (hi : HInv w) {c : HChoice} (hn : w.next c = some w') : HKeeps w w' := by
  have hfeed : ∀ (v : HistoryWorld) (x : History.Input Token), v.stores = w.stores → v.chats = w.chats →
      v.spaces = w.spaces → HKeeps w (v.feed x) := fun v x hs hc hsp => by
    unfold HistoryWorld.feed; split
    · exact HKeeps.same hs hc hsp
    · exact HKeeps.same hs hc hsp
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact (hkeeps_perform (w := { w with effects := w.effects.eraseIdx i }) (hi.congr rfl rfl rfl rfl rfl rfl) e).congrLeft
      rfl rfl rfl rfl
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact HKeeps.same rfl rfl rfl
  | fail i | refuse i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact HKeeps.same rfl rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases content.bind w.record? with
    | none => exact HKeeps.same rfl rfl rfl
    | some r => exact HKeeps.same rfl rfl rfl
  | confirmFail i | refuseConfirm i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact HKeeps.same rfl rfl rfl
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
    exact HKeeps.same rfl rfl rfl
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
  | validate peer sp =>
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
    · cases hn; exact HKeeps.same rfl rfl rfl
  | viewOff peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact HKeeps.same rfl rfl rfl
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    have hsv : ∀ (v : HistoryWorld), v.chats = w.chats.map (newMsgChat c peer w.nextId) →
        ∀ q, ∀ i ∈ v.serverIds q, i ∈ w.serverIds q ∨ w.nextId ≤ i := fun v hv q i hi' => by
      rcases (serverIds_newMsg hi hc hv q i).mp hi' with h | ⟨_, h⟩
      · exact Or.inl h
      · exact Or.inr (Nat.le_of_eq h.symm)
    split at hn
    · split at hn
      · cases hn
        refine HKeeps.write rfl rfl (hsv _ rfl) fun i _ hst _ => ?_
        rw [raised_stored, (deliverAll_mainEq _ _ _).stored]
        exact (deliverInOrder_stored i).mpr (Or.inl hst)
      · cases hn
        exact HKeeps.write rfl rfl (hsv _ rfl) fun i _ hst _ => hst
    · cases hn
  | newMessages peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    have hsv : ∀ (v : HistoryWorld), v.chats = w.chats.map (newMsgsChat c peer (List.range' w.nextId (more + 1))) →
        ∀ q, ∀ i ∈ v.serverIds q, i ∈ w.serverIds q ∨ w.nextId ≤ i := fun v hv q i hi' => by
      rcases (serverIds_newMsgs hc hv q i).mp hi' with h | ⟨_, h⟩
      · exact Or.inl h
      · exact Or.inr (List.mem_range'_1.mp h).1
    split at hn
    · split at hn
      · cases hn
        refine HKeeps.write rfl rfl (hsv _ rfl) fun i _ hst _ => ?_
        rw [raised_stored, (deliverAll_mainEq _ _ _).stored]
        exact (deliverInOrder_stored i).mpr (Or.inl hst)
      · cases hn
        exact HKeeps.write rfl rfl (hsv _ rfl) fun i _ hst _ => hst
    · cases hn
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      refine HKeeps.write rfl rfl (fun q i hi' => Or.inl ((serverIds_delChat rfl q i).mp hi').1) fun i _ hst hi' => ?_
      have hne := ((serverIds_delChat (w := w) (peer := peer) (id := id) rfl peer i).mp hi').2
      simp only [raised_stored, List.mem_filter]
      exact ⟨hst, by simpa using fun h => hne ⟨rfl, h⟩⟩
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.write rfl rfl (fun q i hs => Or.inl ((serverIds_gapChat rfl q i).mp hs).1) fun i _ hst _ => ?_
      rw [raised_stored, (gappedAll_mainEq _ _ _ _).stored, gapped_stored]
      exact hst
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.write rfl rfl (fun q i hs => ?_) fun i _ hst _ => hst
      rcases (serverIds_newMsg hi hc rfl q i).mp hs with h | ⟨_, h⟩
      · exact Or.inl h
      · exact Or.inr (Nat.le_of_eq h.symm)
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
      rw [raised_stored, (storeOutAllFresh_mainEq _ _ _).stored]
      simp only [HStore.storeOutFresh, List.mem_append]
      exact Or.inl hst
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.write rfl rfl (fun q i hs => Or.inl ((serverIds_gapChat rfl q i).mp hs).1) fun i _ hst _ => ?_
      rw [raised_stored, (tooLongWrite_mainEq _ _ _ _ _).stored]
      simp only [tooLongStore_stored, tooLongBase, List.mem_append]
      exact Or.inl hst
    · cases hn
      -- a confirming chat's account reset keeps every stored id at or below the server's top
      refine HKeeps.write rfl rfl (fun q i hs => Or.inl ((serverIds_gapChat rfl q i).mp hs).1) fun i _ hst hnew => ?_
      rw [raised_stored]
      have hsv := (serverIds_gapChat rfl peer i).mp hnew
      have hcs : w.serverIds peer = c.server := by simp [HistoryWorld.serverIds, hc]
      have hiS : i ∈ c.server.filter (!drop.contains ·) :=
        List.mem_filter.mpr ⟨hcs ▸ hsv.1, by simpa using fun hd => hsv.2 ⟨rfl, hd⟩⟩
      cases ht : listMax (c.server.filter (!drop.contains ·)) with
      | none => rw [listMax_none ht] at hiS; cases hiS
      | some t => exact ((accountReset_some w.spacesOf (w.store peer) ht).1 i).mpr ⟨Or.inl hst, listMax_ge ht i hiS⟩
  | resetPastNoTop peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
      rw [raised_stored, (accountResetPastNoTop_facts _).1]
      exact hst
    · cases hn
  | resetPast peer top =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
      rw [raised_stored]
      exact ((accountResetPast_facts _ _ _).1 i).mpr (Or.inl hst)
    · cases hn
  | channelReset peer how =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
      rw [raised_stored, (channelResetWrite_mainEq _ _ _ _).stored]
      exact channelResetStoreAll_stored_mem _ _ _ i hst
    · cases hn
  | dialogTop peer ns =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hn
    obtain ⟨c, hc, top, htop, rfl⟩ := hn
    refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
    rw [raised_stored, (dialogTopAll_mainEq _ _ _ _ _).stored]
    exact ((dialogTopMain_facts _ _ _ _).1 i).mpr (Or.inl hst)
  | seed peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn
      refine ⟨fun p i hi _ => hi, fun p i _ hst _ => ?_, fun _ _ _ _ => rfl⟩
      rw [store_setStore]; split
      · rename_i hq; subst hq; rw [(seedIn_mainEq _ _).stored]; exact hst
      · exact hst
  | retag peer id e =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      have hf := retagOk_facts hcond
      have hme := joinSpaces_mainEq w (w.store peer) id e
      have hst1 : ∀ q, ({ w.writeStore peer ((w.store peer).joinSpaces id (w.joinedBy id e)) with
          spaces := (id, e) :: w.spaces } : HistoryWorld).store q =
          if q = peer then ((w.store peer).joinSpaces id (w.joinedBy id e)).raised else w.store q :=
        fun q => store_setStore _ _ _ _
      refine ⟨fun p i hi _ => hi, fun p i _ hst _ => ?_, fun p i hi' hns => ?_⟩
      · rw [hst1]; split
        · rename_i hq; subst hq; rw [raised_stored, hme.stored]; exact hst
        · exact hst
      · by_cases hid : i = id
        · subst hid
          exfalso; apply hns
          rw [hst1]; split
          · rename_i hq; subst hq; rw [raised_stored, hme.stored]; exact hf.stored
          · rename_i hq; exact absurd hi' (hf.otherServer p hq)
        · exact spacesOf_retag_ne w e hid _ rfl
    · cases hn
  | clearedTo peer top =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond; cases hn
      have hf := clearedToOk_facts hcond
      exact HKeeps.writeSame rfl rfl rfl (fun i hi' hs => absurd (hf.stored i hs) (Nat.not_le.mpr (hf.server i hi').1))
    · cases hn
  | clear peer th =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond; cases hn
      have hf := clearOk_facts hcond
      exact HKeeps.writeSame rfl rfl rfl (fun i hi' hs => by
        rw [raised_stored, mem_clearIn_stored]
        exact ⟨hs, fun hd => hf.off i (by rw [clearIds_eq]; exact hd) hi'⟩)
    · cases hn
  | historyStart peer th id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      exact HKeeps.writeSame rfl rfl rfl (fun i _ hs => by rw [raised_stored, startAt_stored]; exact hs)
    · cases hn
  | sentInPlace peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HKeeps.write rfl rfl (fun q i hi' => ?_) fun i _ hst _ => ?_
      · rcases (serverIds_newMsg hi hc rfl q i).mp hi' with h | ⟨_, h⟩
        · exact Or.inl h
        · exact Or.inr (Nat.le_of_eq h.symm)
      · rw [raised_stored]; exact List.mem_append_left _ hst
    · cases hn
  | deliverOwed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
    · cases hn
      refine HKeeps.writeSame rfl rfl rfl fun i _ hst => ?_
      rw [raised_stored, (deliverAll_mainEq _ _ _).stored]
      exact (deliverInOrder_stored i).mpr (Or.inl hst)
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

/-! ### One view's update -/

theorem missingBetween_iff (s : HStore) (sp : Space) (a b : Nat) :
    s.missingBetween sp a b = true ↔ ∃ i, a < i ∧ i < b ∧ s.holeIn sp i ∧ i ∉ s.stored := by
  unfold HStore.missingBetween
  simp only [List.any_eq_true, List.mem_range', Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem,
    decide_eq_false_iff_not, inHoleIn_iff, Nat.one_mul]
  constructor
  · rintro ⟨i, ⟨k, hk, rfl⟩, h1, h2⟩
    exact ⟨a + 1 + k, by omega, by omega, h1, h2⟩
  · rintro ⟨i, h1, h2, h3, h4⟩
    exact ⟨i, ⟨i - (a + 1), by omega, by omega⟩, h3, h4⟩

theorem holdsBack_iff (s : HStore) (sp : Space) (lo hi x : Nat) :
    s.holdsBack sp lo hi x = true ↔
      (hi < x ∧ ∃ i, hi < i ∧ i < x ∧ s.holeIn sp i ∧ i ∉ s.stored) ∨
      (x < lo ∧ ∃ i, x < i ∧ i < lo ∧ s.holeIn sp i ∧ i ∉ s.stored) := by
  unfold HStore.holdsBack
  simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, missingBetween_iff]

theorem mem_openedIn {s : HStore} {m : Nat → List Space} {sp : Space} {i : Nat} :
    i ∈ s.openedIn m sp ↔ i ∈ s.stored ∧ sp ∈ m i ∧ ((s.holesIn sp).map (·.2)).foldl max 0 < i := by
  unfold HStore.openedIn
  simp only [List.mem_mergeSort, List.mem_filter, Bool.and_eq_true, List.contains_eq_mem, decide_eq_true_eq]

theorem foldl_max_ge : ∀ (l : List Nat) (b : Nat), b ≤ l.foldl max b ∧ ∀ x ∈ l, x ≤ l.foldl max b
  | [], b => ⟨Nat.le_refl _, fun x hx => by cases hx⟩
  | y :: rest, b => by
    simp only [List.foldl_cons]
    obtain ⟨h1, h2⟩ := foldl_max_ge rest (max b y)
    refine ⟨by omega, fun x hx => ?_⟩
    rcases List.mem_cons.mp hx with rfl | hx
    · omega
    · exact h2 x hx

/-- An id under a hole of space `sp` is at or below the space's highest hole's top. -/
theorem hole_le_floor {s : HStore} {sp : Space} {i : Nat} (h : s.holeIn sp i) :
    i ≤ ((s.holesIn sp).map (·.2)).foldl max 0 := by
  obtain ⟨x, hx, _, h2⟩ := h
  have := (foldl_max_ge ((s.holesIn sp).map (·.2)) 0).2 x.2 (List.mem_map.mpr ⟨x, hx, rfl⟩)
  omega

theorem mem_viewAfter_kept {s : HStore} {m : Nat → List Space} {sp : Space} {old : List Nat} {lo hi : Nat}
    (hlo : listMin (old.filter (s.stored.filter fun i => (m i).contains sp).contains) = some lo)
    (hhi : listMax (old.filter (s.stored.filter fun i => (m i).contains sp).contains) = some hi) {i : Nat} :
    i ∈ s.viewAfter m sp old ↔ (i ∈ s.stored ∧ sp ∈ m i) ∧ s.holdsBack sp lo hi i = false := by
  unfold HStore.viewAfter
  dsimp only
  rw [hlo, hhi]
  simp only [List.mem_mergeSort, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq]

/-- One view after a step: what `viewAfter` shows in the new world lies in its space and is contiguous in the space's
server ids, given that what it showed before was, the step's `HKeeps`, every old stored id below the old next id, and G in
every space of the new world. -/
theorem viewAfter_ok {w w' : HistoryWorld} (hk : HKeeps w w') (hf : ∀ p, ∀ i ∈ (w.store p).stored, i < w.nextId)
    (hg : ∀ p sp, ∀ i ∈ w'.serverIn p sp, i ∈ (w'.store p).stored ∨ (w'.store p).holeIn sp i ∨
      ∀ j ∈ (w'.store p).stored, sp ∈ w'.spacesOf j → j < i)
    {p : Nat} {sp : Space} {old : List Nat}
    (hin : ∀ i ∈ old, i ∈ (w.store p).stored ∧ sp ∈ w.spacesOf i)
    (hcv : ∀ a ∈ old, ∀ b ∈ old, ∀ i ∈ w.serverIn p sp, a < i → i < b → i ∈ old) :
    (∀ i ∈ (w'.store p).viewAfter w'.spacesOf sp old, i ∈ (w'.store p).stored ∧ sp ∈ w'.spacesOf i) ∧
    ∀ a ∈ (w'.store p).viewAfter w'.spacesOf sp old, ∀ b ∈ (w'.store p).viewAfter w'.spacesOf sp old,
      ∀ i ∈ w'.serverIn p sp, a < i → i < b → i ∈ (w'.store p).viewAfter w'.spacesOf sp old := by
  generalize hs : w'.store p = s at hg ⊢
  have hg' : ∀ i ∈ w'.serverIn p sp, i ∈ s.stored ∨ s.holeIn sp i ∨ ∀ j ∈ s.stored, sp ∈ w'.spacesOf j → j < i := by
    intro i hi; rw [← hs]; exact hg p sp i hi
  cases hlo : listMin (old.filter (s.stored.filter fun i => (w'.spacesOf i).contains sp).contains) with
  | none =>
    have hv : s.viewAfter w'.spacesOf sp old = s.openedIn w'.spacesOf sp := by
      unfold HStore.viewAfter; dsimp only; rw [hlo]
    rw [hv]
    refine ⟨fun i hi => ⟨(mem_openedIn.mp hi).1, (mem_openedIn.mp hi).2.1⟩, fun a ha b hb i hi hai hib => ?_⟩
    have hsp : sp ∈ w'.spacesOf i := by simpa using (List.mem_filter.mp hi).2
    obtain ⟨hbs, hbsp, _⟩ := mem_openedIn.mp hb
    obtain ⟨_, _, haf⟩ := mem_openedIn.mp ha
    rcases hg' i hi with hst | hh | habove
    · exact mem_openedIn.mpr ⟨hst, hsp, by omega⟩
    · have := hole_le_floor hh; omega
    · have := habove b hbs hbsp; omega
  | some lo =>
    cases hhi : listMax (old.filter (s.stored.filter fun i => (w'.spacesOf i).contains sp).contains) with
    | none =>
      have := listMin_mem hlo
      cases hl : old.filter (s.stored.filter fun i => (w'.spacesOf i).contains sp).contains with
      | nil => rw [hl] at this; cases this
      | cons x rest => rw [hl] at hhi; simp [listMax] at hhi
    | some hi =>
      have hlom := List.mem_filter.mp (listMin_mem hlo)
      have himm := List.mem_filter.mp (listMax_mem hhi)
      have hlos : lo ∈ s.stored := by
        have := hlom.2; simp only [List.contains_eq_mem, decide_eq_true_eq, List.mem_filter] at this; exact this.1
      have hhis : hi ∈ s.stored := by
        have := himm.2; simp only [List.contains_eq_mem, decide_eq_true_eq, List.mem_filter] at this; exact this.1
      refine ⟨fun i hi' => ((mem_viewAfter_kept hlo hhi).mp hi').1, fun a ha b hb i hi' hai hib => ?_⟩
      obtain ⟨⟨_, _⟩, hab⟩ := (mem_viewAfter_kept hlo hhi).mp ha
      obtain ⟨⟨hbs, hbsp⟩, hbb⟩ := (mem_viewAfter_kept hlo hhi).mp hb
      have hsp : sp ∈ w'.spacesOf i := by simpa using (List.mem_filter.mp hi').2
      have hna := fun h => (Bool.false_ne_true (hab.symm.trans ((holdsBack_iff s sp lo hi a).mpr h)))
      have hnb := fun h => (Bool.false_ne_true (hbb.symm.trans ((holdsBack_iff s sp lo hi b).mpr h)))
      refine (mem_viewAfter_kept hlo hhi).mpr ⟨?_, ?_⟩
      · rcases hg' i hi' with hst | hh | habove
        · exact ⟨hst, hsp⟩
        · by_cases hst : i ∈ s.stored
          · exact ⟨hst, hsp⟩
          · exfalso
            by_cases h1 : hi < i
            · exact hnb (Or.inl ⟨by omega, i, h1, hib, hh, hst⟩)
            by_cases h2 : i < lo
            · exact hna (Or.inr ⟨by omega, i, hai, h2, hh, hst⟩)
            -- inside the kept block: a server id there was one before, so the old view showed it, stored, still stored
            have hlo_old := (List.mem_filter.mp (listMin_mem hlo)).1
            have hhi_old := (List.mem_filter.mp (listMax_mem hhi)).1
            have hhin := hf p hi (hin hi hhi_old).1
            have hsrv : i ∈ w.serverIds p := hk.server p i (serverIn_sub hi') (by omega)
            have hspw : sp ∈ w.spacesOf i := by
              rw [← hk.spaces p i (serverIn_sub hi') (by rw [hs]; exact hst)]; exact hsp
            have hiw : i ∈ w.serverIn p sp := List.mem_filter.mpr ⟨hsrv, by simpa using hspw⟩
            have hne1 : lo ≠ i := fun h => hst (h ▸ hlos)
            have hne2 : i ≠ hi := fun h => hst (h ▸ hhis)
            have hold := hcv lo hlo_old hi hhi_old i hiw (by omega) (by omega)
            have hstw := (hin i hold).1
            have := hk.stored p i hsrv hstw (serverIn_sub hi')
            rw [hs] at this
            exact hst this
        · exact absurd (habove b hbs hbsp) (by omega)
      · cases hx : s.holdsBack sp lo hi i with
        | false => rfl
        | true =>
          exfalso
          rcases (holdsBack_iff s sp lo hi i).mp hx with ⟨h1, j, hj1, hj2, hjh, hjs⟩ | ⟨h1, j, hj1, hj2, hjh, hjs⟩
          · exact hnb (Or.inl ⟨by omega, j, hj1, by omega, hjh, hjs⟩)
          · exact hna (Or.inr ⟨by omega, j, by omega, hj2, hjh, hjs⟩)

/-! ### The theorem -/

theorem lookup_mem {α β : Type} [BEq α] [LawfulBEq α] {a : α} {b : β} :
    ∀ {l : List (α × β)}, l.lookup a = some b → (a, b) ∈ l
  | [], h => by simp [List.lookup] at h
  | (k, v) :: rest, h => by
    simp only [List.lookup] at h
    split at h
    · rename_i hk
      have : a = k := by simpa using hk
      subst this; cases h; exact List.mem_cons_self
    · exact List.mem_cons_of_mem _ (lookup_mem h)

theorem ViewsOk.next {w w' : HViewWorld} (hv : ViewsOk w) (hr : HReachable w.h) {c : HChoice}
    (hn : w.next c = some w') : ViewsOk w' := by
  simp only [HViewWorld.next, Option.map_eq_some_iff] at hn
  obtain ⟨h', hn', rfl⟩ := hn
  have all := hInvAll_always hr
  have hk := hkeeps_next all.1 hn'
  have hr' : HReachable h' := .step hr hn'
  have hg : ∀ p sp, ∀ i ∈ h'.serverIn p sp, i ∈ (h'.store p).stored ∨ (h'.store p).holeIn sp i ∨
      ∀ j ∈ (h'.store p).stored, sp ∈ h'.spacesOf j → j < i := fun p sp i hi => by
    obtain ⟨c', hcm, hcp, hic⟩ := chat_of_serverIds (serverIn_sub hi)
    have := history_agrees_in_always hr' c' hcm sp i hic (by simpa using (List.mem_filter.mp hi).2)
    rw [hcp] at this; exact this
  intro e he
  simp only [HistoryWorld.updateViews, List.mem_map] at he
  obtain ⟨v, _, rfl⟩ := he
  have hold : ∀ old, (w.shown.lookup v).getD [] = old →
      (∀ i ∈ old, i ∈ (w.h.store v.1).stored ∧ v.2 ∈ w.h.spacesOf i) ∧
      ∀ a ∈ old, ∀ b ∈ old, ∀ i ∈ w.h.serverIn v.1 v.2, a < i → i < b → i ∈ old := by
    intro old hold
    cases hl : w.shown.lookup v with
    | none =>
      rw [hl] at hold; simp only [Option.getD_none] at hold; subst hold
      exact ⟨fun i hi => by simp at hi, fun a ha => by simp at ha⟩
    | some l =>
      rw [hl] at hold; simp only [Option.getD_some] at hold; subst hold
      exact hv (v, l) (lookup_mem hl)
  obtain ⟨hin, hcv⟩ := hold _ rfl
  exact viewAfter_ok hk all.1.storedFresh hg hin hcv

/-- R6's G of a view (Task 4): in every reachable view world each open view shows ids the store holds in its space,
and no server id of the space between two ids it shows is left out. -/
theorem history_views_always {w : HViewWorld} (h : HVReachable w) : ViewsOk w := by
  induction h with
  | initial => intro e he; cases he
  | step hr hn ih => exact ih.next (hv_reachable hr) hn
  | kill _ ih => exact ih
  | launch _ _ ih => exact ih

end Model

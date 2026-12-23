import Proofs.Counters.Rows

/-!
Agreement (unread counters plan 4, Task 7): outside its holes and its exempt ids, while no read-all is stored, a key's
index has as members exactly the server's ids (`CounterWorld.AgreeOk`, `counters_agree_always`). Its two halves: every
member not exempt is the server's (`CtChat.MemOk`, every key, a read-all stored or not), and every id the server counts
that the index knows and that is not exempt is a member (`CtChat.SrvOk`: while no read-all is stored, and while one is
once a read-all's answer cleared the server since the index last zeroed, the ghost `cleared`). A read-all's record keeps
what its commit needs: its key cleared, or every read-all stored since above its version. Agreement and the rows
(`Rows.lean`) are proved by one induction: the rows' answer reads agreement, agreement's writes read the rows.
-/

namespace Model

open SyncCore SyncCore.Counters

/-- The index side of agreement for chat `c`: every member not exempt is the server's. -/
def CtChat.MemOk (w : CounterWorld) (c : CtChat) : Prop :=
  ∀ i, c.index = some i → ∀ id ∈ i.members, ¬ w.exempt c id → id ∈ c.server

/-- The server side: every id the server counts, that the index knows and that is not exempt, is a member. -/
def CtChat.SrvOk (w : CounterWorld) (c : CtChat) : Prop :=
  ∀ i, c.index = some i → ∀ id, i.known id = true → ¬ w.exempt c id → id ∈ c.server → id ∈ i.members

/-- A chat's exempt ids kept: its excused ids, its pending reads and its pushes kept (or their ids excused). -/
theorem exempt_mono {w w' : CounterWorld} {c c' : CtChat} (hkey : c'.key = c.key)
    (hex : ∀ x ∈ c.excused, x ∈ c'.excused) (hreads : ∀ x ∈ c.pendingReads, x ∈ c'.pendingReads)
    (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes ∨ p.id ∈ c'.excused) {id : Nat} (he : w.exempt c id) :
    w'.exempt c' id := by
  rcases he with he | he | he
  · exact Or.inl (hex id he)
  · unfold CounterWorld.inFlight at he
    obtain ⟨p, hp, rfl⟩ := List.mem_map.mp he
    have hp' := List.mem_filter.mp hp
    have hk : p.key = c.key := by simpa using hp'.2
    rcases hpush p hp'.1 hk with hp2 | hp2
    · right; left
      unfold CounterWorld.inFlight
      exact List.mem_map.mpr ⟨p, List.mem_filter.mpr ⟨hp2, by simp [hk, hkey]⟩, rfl⟩
    · exact Or.inl hp2
  · exact Or.inr (Or.inr (hreads id he))

/-- A chat change that keeps the server and the members, makes no id known, and keeps every exemption. -/
theorem CtChat.MemOk.keep {w w' : CounterWorld} {c c' : CtChat} (h : c.MemOk w)
    (hserver : c'.server = c.server)
    (hidx : ∀ i', c'.index = some i' → ∃ i, c.index = some i ∧ ∀ id ∈ i'.members, id ∈ i.members)
    (hexm : ∀ id, w.exempt c id → w'.exempt c' id) : c'.MemOk w' := by
  intro i' hi' id hm hne
  obtain ⟨i, hi, hmm⟩ := hidx i' hi'
  rw [hserver]
  exact h i hi id (hmm id hm) (fun he => hne (hexm id he))

theorem CtChat.SrvOk.keep {w w' : CounterWorld} {c c' : CtChat} (h : c.SrvOk w)
    (hserver : c'.server = c.server)
    (hidx : ∀ i', c'.index = some i' → ∃ i, c.index = some i ∧ (∀ id ∈ i.members, id ∈ i'.members) ∧
      ∀ id, i'.known id = true → i.known id = true)
    (hexm : ∀ id, w.exempt c id → w'.exempt c' id) : c'.SrvOk w' := by
  intro i' hi' id hk hne hs
  obtain ⟨i, hi, hmm, hkn⟩ := hidx i' hi'
  rw [hserver] at hs
  exact hmm id (h i hi id (hkn id hk) (fun he => hne (hexm id he)) hs)

/-- A changed chat (`changeChat`'s write `c1` of `c`): an id the write made known that the server counts and the index
does not is excused (`uncovered`) unless in flight or read locally, so the server side needs only the ids known
before. -/
theorem srvOk_uncovered {w w' : CounterWorld} {c c1 : CtChat}
    (hinf : ∀ p ∈ w.pushes, p.key = c1.key → p ∈ w'.pushes)
    (hold : ∀ i1, c1.index = some i1 → ∀ id, i1.known id = true → (c.index.map (·.known id)).getD false = true →
      ¬ w'.exempt { c1 with excused := excuseAll c1.excused (w.uncovered c c1) } id → id ∈ c1.server →
      id ∈ i1.members) :
    CtChat.SrvOk w' { c1 with excused := excuseAll c1.excused (w.uncovered c c1) } := by
  intro i1 hi1 id hk hne hs
  cases hok : (c.index.map (·.known id)).getD false
  · refine Classical.byContradiction fun hnm => ?_
    apply hne
    by_cases hpd : id ∈ c1.pendingReads
    · exact Or.inr (Or.inr hpd)
    by_cases hif : id ∈ w.inFlight c1.key
    · right; left
      unfold CounterWorld.inFlight at hif ⊢
      obtain ⟨p, hp, rfl⟩ := List.mem_map.mp hif
      have hp' := List.mem_filter.mp hp
      exact List.mem_map.mpr ⟨p, List.mem_filter.mpr ⟨hinf p hp'.1 (by simpa using hp'.2), hp'.2⟩, rfl⟩
    · left
      apply mem_excuseAll_ids
      unfold CounterWorld.uncovered
      split
      · rename_i a ha
        rw [hi1] at ha; cases ha
        refine List.mem_filter.mpr ⟨hs, ?_⟩
        have h1 : i1.members.contains id = false := by simpa using hnm
        have h2 : c1.pendingReads.contains id = false := by simpa using hpd
        have h3 : (w.inFlight c1.key).contains id = false := by simpa using hif
        simp only [hok, hk, h1, h2, h3]; rfl
      · rename_i ha; rw [hi1] at ha; cases ha
  · exact hold i1 hi1 id hk hok hne hs

/-- A server event on id `x` of a chat: the server changed at `x` alone, `x` exempt after, the index kept. -/
theorem CtChat.MemOk.event {w w' : CounterWorld} {c c' : CtChat} (h : c.MemOk w) {x : Nat}
    (hserver : ∀ y, y ≠ x → (y ∈ c'.server ↔ y ∈ c.server)) (hindex : c'.index = c.index)
    (hexm : ∀ id, w.exempt c id → w'.exempt c' id) (hx : w'.exempt c' x) : c'.MemOk w' := by
  intro i hi id hm hne
  by_cases hid : id = x
  · subst hid; exact absurd hx hne
  · rw [hserver id hid]; rw [hindex] at hi
    exact h i hi id hm (fun he => hne (hexm id he))

theorem CtChat.SrvOk.event {w w' : CounterWorld} {c c' : CtChat} (h : c.SrvOk w) {x : Nat}
    (hserver : ∀ y, y ≠ x → (y ∈ c'.server ↔ y ∈ c.server)) (hindex : c'.index = c.index)
    (hexm : ∀ id, w.exempt c id → w'.exempt c' id) (hx : w'.exempt c' x) : c'.SrvOk w' := by
  intro i hi id hk hne hs
  by_cases hid : id = x
  · subst hid; exact absurd hx hne
  · rw [hserver id hid] at hs; rw [hindex] at hi
    exact h i hi id hk (fun he => hne (hexm id he)) hs

/-- An id's exemption kept: its excuse, its local read and every push of it (or the id excused). -/
theorem exempt_mono_id {w w' : CounterWorld} {c c' : CtChat} {id : Nat} (hkey : c'.key = c.key)
    (hex : id ∈ c.excused → id ∈ c'.excused) (hreads : id ∈ c.pendingReads → id ∈ c'.pendingReads)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q.id = id → q ∈ w'.pushes ∨ id ∈ c'.excused) (he : w.exempt c id) :
    w'.exempt c' id := by
  rcases he with he | he | he
  · exact Or.inl (hex he)
  · unfold CounterWorld.inFlight at he
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp he
    have hq' := List.mem_filter.mp hq
    have hk : q.key = c.key := by simpa using hq'.2
    rcases hpush q hq'.1 hk rfl with hq2 | hq2
    · right; left
      unfold CounterWorld.inFlight
      exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨hq2, by simp [hk, hkey]⟩, rfl⟩
    · exact Or.inl hq2
  · exact Or.inr (Or.inr (hreads he))

namespace CounterIndex

theorem write_members' (i : CounterIndex) (count : Nat) (b cm rp : Bool) : (i.write count b cm rp).members = i.members :=
  write_members i count b cm rp

theorem mem_setMember_true (i : CounterIndex) (id : Nat) : id ∈ (i.setMember id true).members := by
  unfold setMember setMemberWith
  cases hp : i.prior id with
  | member => exact mem_of_prior_member hp
  | knownNonMember =>
    dsimp only
    simp only [List.contains_nil, Bool.false_eq_true, ite_false]
    rw [write_members]; exact mem_insertSorted.mpr (Or.inl rfl)
  | unknown =>
    dsimp only
    rw [write_members]; exact mem_insertSorted.mpr (Or.inl rfl)

theorem mem_setMember_of {i : CounterIndex} {id x : Nat} {b : Bool} (hx : x ∈ i.members) (hne : x ≠ id) :
    x ∈ (i.setMember id b).members := by
  unfold setMember setMemberWith
  split
  · exact hx
  · exact hx
  · split <;> (rw [write_members]; exact (List.mem_erase_of_ne hne).mpr hx)
  · split <;> (rw [write_members]; exact mem_insertSorted.mpr (Or.inr hx))
  · rw [write_members]; exact mem_insertSorted.mpr (Or.inr hx)
  · rw [write_members]; exact (List.mem_erase_of_ne hne).mpr hx

theorem mem_delete_of {i : CounterIndex} {id x : Nat} (hx : x ∈ i.members) (hne : x ≠ id) : x ∈ (i.delete id).members := by
  unfold delete
  split
  · rw [write_members]; exact (List.mem_erase_of_ne hne).mpr hx
  · split
    · exact hx
    · split
      · exact hx
      · split <;> (rw [write_members]; exact hx)

theorem not_mem_delete_self {i : CounterIndex} {id : Nat} (hs : i.members.Pairwise (· < ·)) : id ∉ (i.delete id).members := by
  unfold delete
  split
  · rw [write_members]; exact fun h => ((mem_erase_sorted hs).mp h).1 rfl
  · rename_i hm
    have hm' : id ∉ i.members := fun h => hm (List.contains_iff_mem.mpr h)
    split
    · exact hm'
    · split
      · exact hm'
      · split <;> (rw [write_members]; exact hm')

end CounterIndex

theorem pushIdx_mem_sub {p : CtPush} {i : CounterIndex} {x : Nat} (hx : x ∈ (pushIdx p i).members) :
    x ∈ i.members ∨ x = p.id := by
  obtain ⟨k, id, kind, seq⟩ := p
  cases kind with
  | member =>
    rcases CounterIndex.mem_setMemberWith hx with h | ⟨_, h⟩
    · exact Or.inl h
    · exact Or.inr h
  | seen =>
    rcases CounterIndex.mem_setMemberWith hx with h | ⟨h, _⟩
    · exact Or.inl h
    · cases h
  | deleted => exact Or.inl (CounterIndex.mem_delete hx)

theorem pushIdx_mem_of {p : CtPush} {i : CounterIndex} {x : Nat} (hx : x ∈ i.members) (hne : x ≠ p.id) :
    x ∈ (pushIdx p i).members := by
  obtain ⟨k, id, kind, seq⟩ := p
  cases kind with
  | member => exact CounterIndex.mem_setMember_of hx hne
  | seen => exact CounterIndex.mem_setMember_of hx hne
  | deleted => exact CounterIndex.mem_delete_of hx hne

theorem pushIdx_self {p : CtPush} {i : CounterIndex} (hs : i.members.Pairwise (· < ·)) :
    p.id ∈ (pushIdx p i).members ↔ p.kind = .member := by
  obtain ⟨k, id, kind, seq⟩ := p
  cases kind with
  | member => exact ⟨fun _ => rfl, fun _ => CounterIndex.mem_setMember_true i id⟩
  | seen => exact ⟨fun h => absurd h (CounterIndex.not_mem_setMemberWith_false hs), fun h => by cases h⟩
  | deleted => exact ⟨fun h => absurd h (CounterIndex.not_mem_delete_self hs), fun h => by cases h⟩

/-- A push not excused is its id's latest event: the server counts the id exactly as the push says. -/
theorem push_truth_now {c : CtChat} {p : CtPush} (htruth : c.PushTruthAt p) (hev : (c.lastEvent.map (·.1)).Nodup)
    (hns : CounterWorld.staleFor c p = false) : (p.id ∈ c.server ↔ p.kind = .member) := by
  obtain ⟨s, hs, hle, htr⟩ := htruth
  refine htr ?_
  unfold CounterWorld.staleFor at hns
  have hsome : (c.lastEvent.find? (·.1 == p.id)).isSome = true := List.find?_isSome.mpr ⟨(p.id, s), hs, by simp⟩
  obtain ⟨e, he⟩ := Option.isSome_iff_exists.mp hsome
  have he1 : e.1 = p.id := by simpa using List.find?_some he
  have : e = (p.id, s) := CounterWorld.eq_of_nodup_map hev (List.mem_of_find?_eq_some he) hs (by simp [he1])
  rw [he, this] at hns
  simp at hns; omega

/-- `agree_applyPush` for the push's index step `g`: its members are the old ones but the push's id, which is excused,
read here and pending, or as the server has it. -/
theorem agree_applyPush_of {w W w' : CounterWorld} {c : CtChat} {p : CtPush} {g : CounterIndex → CounterIndex}
    (hm : c.MemOk w) (hc0 : CounterWorld.applyPush c p = (CtChat.applyPushPre c p).withIndex g)
    (hsub : ∀ i x, x ∈ (g i).members → x ∈ i.members ∨ x = p.id)
    (hof : ∀ i x, x ∈ i.members → x ≠ p.id → x ∈ (g i).members)
    (hpid0 : ∀ i, c.index = some i → p.id ∈ (CtChat.applyPushPre c p).excused ∨ p.id ∈ c.pendingReads ∨
      (p.id ∈ (g i).members ↔ p.id ∈ c.server))
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ≠ p → q ∈ w'.pushes)
    (hW : ∀ q ∈ W.pushes, q.key = (CounterWorld.applyPush c p).key → q ∈ w'.pushes) :
    let c1 := CounterWorld.applyPush c p
    let c' : CtChat := { c1 with excused := excuseAll c1.excused (W.uncovered c c1) }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  intro c1 c'
  have hc1 : c1 = (CtChat.applyPushPre c p).withIndex g := hc0
  obtain ⟨hk1, hs1, _, he1, hi1, hr1, hx1⟩ := CtChat.applyPushPre_parts c p
  have hkey : c'.key = c.key := by show c1.key = c.key; rw [hc1]; exact hk1
  have hserver : c'.server = c.server := by show c1.server = c.server; rw [hc1]; exact hs1
  have hreads : c'.pendingReads = c.pendingReads := by show c1.pendingReads = c.pendingReads; rw [hc1]; exact hr1
  have hidx : c'.index = c.index.map g := by
    show c1.index = _; rw [hc1]; simp [CtChat.withIndex, hi1]
  have hex : ∀ x ∈ c.excused, x ∈ c'.excused := by
    intro x hx; apply mem_excuseAll; show x ∈ c1.excused; rw [hc1]; exact hx1 x hx
  -- every exemption of another id kept
  have hexm : ∀ id, id ≠ p.id → w.exempt c id → w'.exempt c' id := fun id hne he =>
    exempt_mono_id hkey (hex id) (fun h => by rw [hreads]; exact h)
      (fun q hq hqk hqi => Or.inl (hpush q hq hqk (fun hqp => hne (by rw [← hqi, hqp])))) he
  -- the push's id: excused, read here and pending, or the index has it as the server does
  have hpid : ∀ i, c.index = some i → w'.exempt c' p.id ∨ ((p.id ∈ (g i).members ↔ p.id ∈ c.server)) := by
    intro i hi
    rcases hpid0 i hi with hpre | hpr | hiff
    · left; left; apply mem_excuseAll; show p.id ∈ c1.excused; rw [hc1]; exact hpre
    · left; right; right; rw [hreads]; exact hpr
    · exact Or.inr hiff
  refine ⟨fun i' hi' id hmm hne => ?_, fun hsv => ?_⟩
  · rw [hidx] at hi'
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hi'
    rw [hserver]
    by_cases hid : id = p.id
    · subst hid
      rcases hpid i hi with he | hiff
      · exact absurd he hne
      · exact hiff.mp hmm
    · rcases hsub i id hmm with hm0 | heq
      · exact hm i hi id hm0 (fun he => hne (hexm id hid he))
      · exact absurd heq hid
  · refine srvOk_uncovered hW (fun i' hi' id _ hold hne hs => ?_)
    have hi'' : c1.index = some i' := hi'
    rw [hc1] at hi''
    simp only [CtChat.withIndex, hi1, Option.map_eq_some_iff] at hi''
    obtain ⟨i, hi, rfl⟩ := hi''
    have hs' : id ∈ c.server := by rw [← hs1]; rw [hc1] at hs; exact hs
    by_cases hid : id = p.id
    · subst hid
      rcases hpid i hi with he | hiff
      · exact absurd he hne
      · exact hiff.mpr hs'
    · have hk0 : i.known id = true := by rw [hi] at hold; simpa using hold
      exact hof i id (hsv i hi id hk0 (fun he => hne (hexm id hid he)) hs') hid

theorem keptStep_mem_of {p : CtPush} {i : CounterIndex} {x : Nat} (hx : x ∈ i.members) (hne : x ≠ p.id) :
    x ∈ (CtChat.keptStep p i).members := by
  unfold CtChat.keptStep
  refine CounterIndex.mem_setMember_of ?_ hne
  unfold CounterIndex.touch CounterIndex.setConfirmed
  rw [CounterIndex.write_members]
  exact hx

/-- A push applied (`changeChat`'s write, its `uncovered` ids excused): both sides kept. The push's id is excused (stale,
no stats), read here and pending (a kept-out `member` push), or its push is its latest event and the index takes the
server's membership. -/
theorem agree_applyPush {w W w' : CounterWorld} {c : CtChat} {p : CtPush} (hm : c.MemOk w)
    (hinv : ∀ i, c.index = some i → i.Inv) (htruth : c.PushTruthAt p) (hev : (c.lastEvent.map (·.1)).Nodup)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ≠ p → q ∈ w'.pushes)
    (hW : ∀ q ∈ W.pushes, q.key = (CounterWorld.applyPush c p).key → q ∈ w'.pushes) :
    let c1 := CounterWorld.applyPush c p
    let c' : CtChat := { c1 with excused := excuseAll c1.excused (W.uncovered c c1) }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  cases hkept : CounterWorld.keptOut c p
  case true =>
    have hpr : p.id ∈ c.pendingReads := by
      unfold CounterWorld.keptOut at hkept
      simp only [Bool.and_eq_true] at hkept
      exact List.contains_iff_mem.mp hkept.2
    exact agree_applyPush_of hm (applyPush_kept c p hkept)
      (fun i x hx => Or.inl (CtChat.keptStep_members p i x hx)) (fun i x hx hne => keptStep_mem_of hx hne)
      (fun _ _ => Or.inr (Or.inl hpr)) hpush hW
  refine agree_applyPush_of hm (applyPush_pushIdx c p hkept) (fun i x hx => pushIdx_mem_sub hx)
    (fun i x hx hne => pushIdx_mem_of hx hne) (fun i hi => ?_) hpush hW
  by_cases hpre : p.id ∈ (CtChat.applyPushPre c p).excused
  · exact Or.inl hpre
  · right; right
    have hns : CounterWorld.staleFor c p = false := by
      cases hst : CounterWorld.staleFor c p
      · rfl
      · exfalso; apply hpre
        unfold CtChat.applyPushPre; rw [if_pos (by simp [hst])]
        exact mem_excuseAll_ids (List.mem_singleton_self _)
    rw [pushIdx_self (hinv i hi).2.2.1, push_truth_now htruth hev hns]

/-- A local read acknowledged: the server drops the id the index already has as no member (unless excused). -/
theorem agree_ack {w w' : CounterWorld} {c : CtChat} {id seq : Nat} (hm : c.MemOk w)
    (hpo : c.PendingOk) (hsn : c.server.Nodup) (hid : id ∈ c.pendingReads)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) :
    let c' : CtChat := { (c.touch [id] seq).withIndex CounterIndex.touch with
      pendingReads := c.pendingReads.erase id, server := c.server.erase id }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  intro c'
  have hexm : ∀ x, x ≠ id → w.exempt c x → w'.exempt c' x := fun x hne he =>
    exempt_mono_id (c := c) (c' := c') rfl (fun h => h) (fun h => (List.mem_erase_of_ne hne).mpr h)
      (fun q hq hqk _ => Or.inl (hpush q hq hqk)) he
  have hidx : ∀ i', c'.index = some i' → ∃ i, c.index = some i ∧ i'.members = i.members ∧ i'.known = i.known := by
    intro i' hi'
    simp only [c', CtChat.withIndex, CtChat.touch, Option.map_eq_some_iff] at hi'
    obtain ⟨i, hi, rfl⟩ := hi'
    exact ⟨i, hi, rfl, rfl⟩
  refine ⟨fun i' hi' x hx hne => ?_, fun hsv i' hi' x hk hne hs => ?_⟩
  · obtain ⟨i, hi, hmm, _⟩ := hidx i' hi'
    rw [hmm] at hx
    by_cases hxi : x = id
    · subst hxi
      exact absurd (Or.inl (hpo.2 x hid i hi hx)) hne
    · exact (List.mem_erase_of_ne hxi).mpr (hm i hi x hx (fun he => hne (hexm x hxi he)))
  · obtain ⟨i, hi, hmm, hkk⟩ := hidx i' hi'
    by_cases hxi : x = id
    · subst hxi; exact absurd hs (hsn.not_mem_erase)
    · rw [hmm]
      have hs' : x ∈ c.server := List.mem_of_mem_erase hs
      exact hsv i hi x (by rw [← hkk]; exact hk) (fun he => hne (hexm x hxi he)) hs'

/-- A local read (`changeChat`'s write, its `uncovered` ids excused): the id leaves the members and is pending. -/
theorem agree_readLocal {w W w' : CounterWorld} {c : CtChat} {id : Nat} {i : CounterIndex} (hm : c.MemOk w)
    (hi : c.index = some i) (hinv : i.Inv) (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes)
    (hW : ∀ q ∈ W.pushes, q.key = c.key → q ∈ w'.pushes) :
    let c1 : CtChat := { c.withIndex (·.setMember id false) with pendingReads := c.pendingReads ++ [id] }
    let c' : CtChat := { c1 with excused := excuseAll c1.excused (W.uncovered c c1) }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  intro c1 c'
  have hexm : ∀ x, w.exempt c x → w'.exempt c' x := fun x he =>
    exempt_mono_id (c := c) (c' := c') rfl (fun h => mem_excuseAll h) (fun h => List.mem_append_left _ h)
      (fun q hq hqk _ => Or.inl (hpush q hq hqk)) he
  have hidx : c'.index = some (i.setMember id false) := by
    show c1.index = _; simp [c1, CtChat.withIndex, hi]
  have hpend : w'.exempt c' id := Or.inr (Or.inr (List.mem_append_right _ (List.mem_singleton_self _)))
  refine ⟨fun i' hi' x hx hne => ?_, fun hsv => srvOk_uncovered hW (fun i' hi' x _ hold hne hs => ?_)⟩
  · rw [hidx] at hi'; cases hi'
    have hx' : x ∈ i.members := by
      rcases CounterIndex.mem_setMemberWith hx with h | ⟨h, _⟩
      · exact h
      · cases h
    by_cases hxi : x = id
    · subst hxi; exact absurd hpend hne
    · exact hm i hi x hx' (fun he => hne (hexm x he))
  · have hi'' : c1.index = some i' := hi'
    simp only [c1, CtChat.withIndex, hi, Option.map_some, Option.some.injEq] at hi''
    subst hi''
    by_cases hxi : x = id
    · subst hxi; exact absurd hpend hne
    · have hk0 : i.known x = true := by rw [hi] at hold; simpa using hold
      exact CounterIndex.mem_setMember_of (hsv i hi x hk0 (fun he => hne (hexm x he)) hs) hxi

/-! ### A reset from an answer -/

namespace CounterIndex

theorem resetFrom_none (v top count : Nat) (htop : top = 0 → count = 0) :
    (resetFrom v top count true []).members = [] ∧ (resetFrom v top count true []).nonMembers = [] ∧
    ((resetFrom v top count true []).holes = [] → count = 0) ∧
    ((resetFrom v top count true []).holes = [] ∨ (resetFrom v top count true []).holes = [(1, top)]) := by
  unfold resetFrom finish write bump
  by_cases ht : 1 ≤ top
  · simp [ht]
    split <;> simp_all
  · have h0 : top = 0 := by omega
    simp [h0, htop h0]

theorem resetFrom_top (v top count : Nat) (htop : 1 ≤ top) :
    (resetFrom v top count true [top]).members = [top] ∧ (resetFrom v top count true [top]).nonMembers = [] ∧
    ((resetFrom v top count true [top]).holes = [] → count ≤ 1) ∧
    ((resetFrom v top count true [top]).holes = [] ∨ (resetFrom v top count true [top]).holes = [(1, top)]) := by
  have he : [top].eraseDups = [top] := by simp [List.eraseDups, List.eraseDupsBy, List.eraseDupsBy.loop]
  unfold resetFrom
  dsimp only
  rw [he]
  simp only [List.foldl_cons, List.foldl_nil]
  unfold finish write bump setMemberWith prior addMember inHole inRange
  simp [htop, insertSorted, write, bump]
  split <;> simp_all <;> omega

end CounterIndex

/-! ### Writes from an answer -/

/-- A snapshot `S` of chat `c`'s server answered at `a`, as a live record has it (`LiveOk`), or as an answer taken now. -/
structure Snap (w : CounterWorld) (c : CtChat) (a : Nat) (S : List Nat) : Prop where
  nodup : S.Nodup
  pos : ∀ id ∈ S, 1 ≤ id
  seen : ∀ id, c.seenBy id a = true → (id ∈ S ↔ id ∈ c.server)
  snap : ∀ id, (id ∈ S ↔ id ∈ c.server) ∨ w.exempt c id

/-- The server now, as an answer taken now sees it. -/
theorem snap_now (w : CounterWorld) {c : CtChat} (hso : c.ServerOk) (a : Nat) : Snap w c a c.server :=
  ⟨hso.1, fun id h => (hso.2 id h).1, fun _ _ => Iff.rfl, fun _ => Or.inl Iff.rfl⟩

/-- A live record's snapshot. -/
theorem LiveOk.snapOf {w : CounterWorld} {c : CtChat} {a : Nat} {S : List Nat} (h : LiveOk w c a S) (hn : S.Nodup)
    (hpos : ∀ id ∈ S, 1 ≤ id) : Snap w c a S := ⟨hn, hpos, h.seen, h.snap⟩

/-- An id not exempt after a write that keeps every excuse of an id the answer did not see: the snapshot is the
server's on it. -/
theorem Snap.agree_of {w : CounterWorld} {c : CtChat} {a : Nat} {S : List Nat} (h : Snap w c a S) {id : Nat}
    (hlost : c.seenBy id a = false → ¬ w.exempt c id) : id ∈ S ↔ id ∈ c.server := by
  cases hs : c.seenBy id a
  · rcases h.snap id with h1 | h1
    · exact h1
    · exact absurd h1 (hlost hs)
  · exact h.seen id hs

/-- A reset from snapshot `S` (`resetTo`: its count, its top, the top counted as `S` has it): the new index agrees with
the server on every id not exempt after, the excuses of ids the answer did not see kept. -/
theorem agree_resetTo {w w' : CounterWorld} {c c' : CtChat} {a : Nat} {S : List Nat} (hS : Snap w c a S) {top : Nat}
    (htopS : ∀ id ∈ S, id ≤ top) (hserver : c'.server = c.server)
    (hidx : c'.index = some (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top S.length true
      (if S.contains top then [top] else [])))
    (hz : top = 0 → S.length = 0)
    (hlost : ∀ id, ¬ w'.exempt c' id → c.seenBy id a = false → ¬ w.exempt c id) :
    c'.MemOk w' ∧ c'.SrvOk w' := by
  have hag : ∀ id, ¬ w'.exempt c' id → (id ∈ S ↔ id ∈ c'.server) := fun id hne => by
    rw [hserver]; exact hS.agree_of (hlost id hne)
  -- the reset's structure: its members the counted top alone; no hole left only when the count is its members
  have hst : ∀ j, c'.index = some j → ((j.members = [top] ∧ top ∈ S) ∨ (j.members = [] ∧ top ∉ S)) ∧
      j.nonMembers = [] ∧ (j.holes = [] ∨ j.holes = [(1, top)]) ∧ (j.holes = [] → S.length ≤ j.members.length) := by
    intro j hj
    rw [hidx] at hj; cases hj
    by_cases htc : S.contains top = true
    · have htS : top ∈ S := List.contains_iff_mem.mp htc
      have h1 : 1 ≤ top := (hS.pos top htS)
      simp only [htc, ite_true]
      obtain ⟨hm, hn, hh, hc⟩ := CounterIndex.resetFrom_top ((c.index.map (·.version)).getD 0) top S.length h1
      exact ⟨Or.inl ⟨hm, htS⟩, hn, hc, fun he => by rw [hm]; exact hh he⟩
    · have htc' : S.contains top = false := by simpa using htc
      simp only [htc', Bool.false_eq_true, ite_false]
      obtain ⟨hm, hn, hh, hc⟩ := CounterIndex.resetFrom_none ((c.index.map (·.version)).getD 0) top S.length hz
      exact ⟨Or.inr ⟨hm, fun htS => by rw [List.contains_iff_mem.mpr htS] at htc'; cases htc'⟩, hn, hc,
        fun he => by rw [hm, hh he]; exact Nat.le_refl _⟩
  refine ⟨fun j hj x hx hne => ?_, fun j hj x hk hne hs => ?_⟩
  · obtain ⟨hm, _⟩ := hst j hj
    rcases hm with ⟨hm, htS⟩ | ⟨hm, _⟩
    · rw [hm, List.mem_singleton] at hx; subst hx
      exact (hag _ hne).mp htS
    · rw [hm] at hx; cases hx
  · obtain ⟨hm, hn, hh, hc⟩ := hst j hj
    have hxS : x ∈ S := (hag x hne).mpr hs
    have hx1 := hS.pos x hxS
    have hxt := htopS x hxS
    refine Classical.byContradiction fun hnm => ?_
    -- known, no member, no recorded non-member: outside every hole, so the holes went
    have hkh : j.inHole x = false := by
      unfold CounterIndex.known at hk
      rw [hn] at hk
      have : j.members.contains x = false := by simpa using hnm
      simp only [this, List.contains_nil, Bool.or_false, Bool.not_eq_true'] at hk
      exact hk
    have hnh : j.holes = [] := by
      rcases hh with hh | hh
      · exact hh
      · exfalso
        unfold CounterIndex.inHole at hkh
        rw [hh] at hkh
        simp [CounterIndex.inRange] at hkh; omega
    have hlen := hc hnh
    rcases hm with ⟨hm, htS⟩ | ⟨hm, _⟩
    · rw [hm] at hlen hnm
      have hxt' : x ≠ top := fun he => hnm (by rw [he]; exact List.mem_singleton_self _)
      have h2 : 2 ≤ S.length := by
        have hl := List.length_erase_of_mem htS
        have hpos : 0 < (S.erase top).length := List.length_pos_of_mem ((List.mem_erase_of_ne hxt').mpr hxS)
        simp at hlen; omega
      simp at hlen; omega
    · rw [hm] at hlen
      simp at hlen
      rw [hlen] at hxS; cases hxS

theorem CounterIndex.setConfirmed_members_eq (i : CounterIndex) (b : Bool) : (i.setConfirmed b).members = i.members :=
  CounterIndex.write_members _ _ _ _ _

/-- `MemOk` and `SrvOk` with more exempt: kept. -/
theorem CtChat.MemOk.exempt {w w' : CounterWorld} {c c' : CtChat} (h : c.MemOk w) (hserver : c'.server = c.server)
    (hindex : c'.index = c.index) (hexm : ∀ id, w.exempt c id → w'.exempt c' id) : c'.MemOk w' :=
  h.keep hserver (fun i' hi' => ⟨i', by rw [← hindex]; exact hi', fun _ h => h⟩) hexm

/-- A setConfirmed of the index (a pending write's unconfirm, an equal count's confirm), more excused, its newly known
ids (holes dropped) excused by `uncovered`: both sides kept. -/
theorem agree_setConfirmed {w W w' : CounterWorld} {c c2 : CtChat} (b : Bool) (hm : c.MemOk w)
    (hkey : c2.key = c.key) (hserver : c2.server = c.server) (hreads : c2.pendingReads = c.pendingReads)
    (hindex : c2.index = c.index.map (·.setConfirmed b)) (hex : ∀ x ∈ c.excused, x ∈ c2.excused)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) (hW : ∀ q ∈ W.pushes, q.key = c2.key → q ∈ w'.pushes) :
    let c' : CtChat := { c2 with excused := excuseAll c2.excused (W.uncovered c c2) }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  intro c'
  have hexm : ∀ id, w.exempt c id → w'.exempt c' id := fun id he =>
    exempt_mono_id (c := c) (c' := c') hkey (fun h => mem_excuseAll (hex id h)) (fun h => by
      show id ∈ c2.pendingReads; rw [hreads]; exact h) (fun q hq hqk _ => Or.inl (hpush q hq hqk)) he
  refine ⟨fun i' hi' id hmm hne => ?_, fun hsv => srvOk_uncovered hW (fun i' hi' id _ hold hne hs => ?_)⟩
  · have hi'' : c2.index = some i' := hi'
    rw [hindex] at hi''
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hi''
    show id ∈ c2.server
    rw [hserver]
    exact hm i hi id (by rw [CounterIndex.setConfirmed_members_eq] at hmm; exact hmm) (fun he => hne (hexm id he))
  · rw [hindex] at hi'
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hi'
    have hk0 : i.known id = true := by rw [hi] at hold; simpa using hold
    rw [CounterIndex.setConfirmed_members_eq]
    rw [hserver] at hs
    exact hsv i hi id hk0 (fun he => hne (hexm id he)) hs

/-! ### A fill's members -/

namespace CounterIndex

theorem mem_setMemberWith_true_self (a r : List Nat) (rp : Bool) (i : CounterIndex) (id : Nat) :
    id ∈ (setMemberWith a r rp i id true).members := by
  unfold setMemberWith
  cases hp : i.prior id with
  | member => exact mem_of_prior_member hp
  | knownNonMember =>
    dsimp only
    split <;> (rw [write_members]; exact mem_insertSorted.mpr (Or.inl rfl))
  | unknown =>
    dsimp only
    rw [write_members]; exact mem_insertSorted.mpr (Or.inl rfl)

theorem mem_setMemberWith_true_of {a r : List Nat} {rp : Bool} {i : CounterIndex} {id x : Nat} (hx : x ∈ i.members) :
    x ∈ (setMemberWith a r rp i id true).members := by
  unfold setMemberWith
  cases hp : i.prior id with
  | member => exact hx
  | knownNonMember =>
    dsimp only
    split <;> (rw [write_members]; exact mem_insertSorted.mpr (Or.inr hx))
  | unknown =>
    dsimp only
    rw [write_members]; exact mem_insertSorted.mpr (Or.inr hx)

theorem mem_setMemberWith_false_of {a r : List Nat} {rp : Bool} {i : CounterIndex} {id x : Nat} (hx : x ∈ i.members)
    (hne : x ≠ id) : x ∈ (setMemberWith a r rp i id false).members := by
  unfold setMemberWith
  cases hp : i.prior id with
  | member =>
    dsimp only
    split
    · rw [write_members]; exact (List.mem_erase_of_ne hne).mpr hx
    · rw [write_members]; exact (List.mem_erase_of_ne hne).mpr hx
  | knownNonMember => exact hx
  | unknown =>
    dsimp only
    rw [write_members]; exact (List.mem_erase_of_ne hne).mpr hx

theorem mem_foldl_true_of {a r : List Nat} {rp : Bool} {x : Nat} :
    ∀ (l : List Nat) (j : CounterIndex), x ∈ j.members →
      x ∈ (l.foldl (fun j id => setMemberWith a r rp j id true) j).members
  | [], _, h => h
  | y :: ys, j, h => by
    simp only [List.foldl_cons]
    exact mem_foldl_true_of ys _ (mem_setMemberWith_true_of h)

theorem mem_foldl_true_self {a r : List Nat} {rp : Bool} {x : Nat} :
    ∀ (l : List Nat) (j : CounterIndex), x ∈ l → x ∈ (l.foldl (fun j id => setMemberWith a r rp j id true) j).members
  | [], _, h => absurd h List.not_mem_nil
  | y :: ys, j, h => by
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp h with rfl | h
    · exact mem_foldl_true_of ys _ (mem_setMemberWith_true_self _ _ _ _ _)
    · exact mem_foldl_true_self ys _ h

theorem mem_foldl_false_of {a r : List Nat} {rp : Bool} {x : Nat} :
    ∀ (l : List Nat) (j : CounterIndex), x ∈ j.members → x ∉ l →
      x ∈ (l.foldl (fun j id => setMemberWith a r rp j id false) j).members
  | [], _, h, _ => h
  | y :: ys, j, h, hn => by
    simp only [List.foldl_cons]
    have hne : x ≠ y := fun he => hn (he ▸ List.mem_cons_self ..)
    exact mem_foldl_false_of ys _ (mem_setMemberWith_false_of h hne) (fun h' => hn (List.mem_cons_of_mem _ h'))

/-- A fill: every id its page lists in the range is a member after. -/
theorem fill_page_mem {i : CounterIndex} {lo hi : Nat} {ids : List Nat} {sc : Option Nat} {x : Nat} (hx : x ∈ ids)
    (hr : inRange lo hi x = true) : x ∈ (i.fill lo hi ids sc).members := by
  unfold fill
  split
  · rename_i hlt; unfold inRange at hr; simp at hr; omega
  · dsimp only
    rw [fillStats_members]
    apply mem_foldl_true_self
    exact (mem_foldl_insertSorted _ _).mpr (Or.inl (List.mem_filter.mpr ⟨hx, hr⟩))

/-- A fill: every member outside the range stays one. -/
theorem fill_keep_mem {i : CounterIndex} {lo hi : Nat} {ids : List Nat} {sc : Option Nat} {x : Nat}
    (hx : x ∈ i.members) (hr : inRange lo hi x = false) : x ∈ (i.fill lo hi ids sc).members := by
  unfold fill
  split
  · exact hx
  · dsimp only
    rw [fillStats_members]
    apply mem_foldl_true_of
    apply mem_foldl_false_of _ _ hx
    intro h
    rw [List.mem_filter] at h
    rw [hr] at h
    simp at h

end CounterIndex

/-- A fill's commit (`changeChat`'s write: the page's ids not read locally fill the range, the excused ids in it the
answer saw learned, the write's newly known ids excused by `uncovered`): both sides hold after, from the answer's
snapshot inside the range and the agreement before outside it. -/
theorem agree_commitFill {w W w' : CounterWorld} {c : CtChat} {a : Nat} {S : List Nat} (hS : Snap w c a S)
    (lo hi : Nat) (sc : Option Nat) (hm : c.MemOk w) (hsv : c.SrvOk w) (hinv : ∀ i, c.index = some i → i.Inv)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) (hW : ∀ q ∈ W.pushes, q.key = c.key → q ∈ w'.pushes) :
    let c1 : CtChat := { c.withIndex (·.fill lo hi ((S.filter (CounterIndex.inRange lo hi)).filter (!c.pendingReads.contains ·)) sc) with excused := if c.index.isNone then c.excused else c.excused.filter fun id => !(CounterIndex.inRange lo hi id && c.seenBy id a) }
    let c' : CtChat := { c1 with excused := excuseAll c1.excused (W.uncovered c c1) }
    c'.MemOk w' ∧ c'.SrvOk w' := by
  intro c1 c'
  cases hci : c.index with
  | none =>
    have hn : c'.index = none := by show c1.index = none; simp [c1, CtChat.withIndex, hci]
    exact ⟨fun i' hi' => (by rw [hn] at hi'; cases hi'), fun i' hi' => (by rw [hn] at hi'; cases hi')⟩
  | some i =>
    have hidx : c'.index = some (i.fill lo hi ((S.filter (CounterIndex.inRange lo hi)).filter (!c.pendingReads.contains ·)) sc) := by
      show c1.index = _; simp [c1, CtChat.withIndex, hci]
    have hex1 : c1.excused = c.excused.filter fun id => !(CounterIndex.inRange lo hi id && c.seenBy id a) := by
      show (if c.index.isNone then c.excused else _) = _; rw [hci]; rfl
    -- an id not exempt after: not exempt before, if outside the range or not seen by the answer
    have hlost : ∀ id, ¬ w'.exempt c' id → (CounterIndex.inRange lo hi id = false ∨ c.seenBy id a = false) →
        ¬ w.exempt c id := by
      intro id hne hor he
      apply hne
      rcases he with he | he | he
      · left; apply mem_excuseAll; rw [hex1]
        refine List.mem_filter.mpr ⟨he, ?_⟩
        rcases hor with h | h <;> simp [h]
      · right; left
        unfold CounterWorld.inFlight at he ⊢
        obtain ⟨q, hq, rfl⟩ := List.mem_map.mp he
        have hq' := List.mem_filter.mp hq
        exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨hpush q hq'.1 (by simpa using hq'.2), hq'.2⟩, rfl⟩
      · right; right; exact he
    have hag : ∀ id, ¬ w'.exempt c' id → (id ∈ S ↔ id ∈ c.server) := fun id hne =>
      hS.agree_of (fun hs => hlost id hne (Or.inr hs))
    have hpend : ∀ id, id ∈ c.pendingReads → w'.exempt c' id := fun id h => Or.inr (Or.inr h)
    refine ⟨fun i' hi' x hx hne => ?_, srvOk_uncovered hW (fun i' hi' x hk _ hne hs => ?_)⟩
    · rw [hidx] at hi'; cases hi'
      show x ∈ c.server
      rcases CounterIndex.fill_members (hinv i hci) hx with ⟨hp, _⟩ | ⟨hm0, hr⟩
      · have hxS : x ∈ S := (List.mem_filter.mp (List.mem_filter.mp hp).1).1
        exact (hag x hne).mp hxS
      · exact hm i hci x hm0 (hlost x hne (Or.inl hr))
    · have hi'' : c1.index = some i' := hi'
      have hidx' : c1.index = some (i.fill lo hi ((S.filter (CounterIndex.inRange lo hi)).filter (!c.pendingReads.contains ·)) sc) := hidx
      rw [hidx'] at hi''; cases hi''
      have hs' : x ∈ c.server := hs
      cases hr : CounterIndex.inRange lo hi x
      · have hk0 : i.known x = true := by rw [hci] at *; simpa using ‹(Option.map (fun x_1 => x_1.known x) (some i)).getD false = true›
        exact CounterIndex.fill_keep_mem (hsv i hci x hk0 (hlost x hne (Or.inl hr)) hs') hr
      · have hxS : x ∈ S := (hag x hne).mpr hs'
        have hnp : c.pendingReads.contains x = false := by
          cases hc : c.pendingReads.contains x
          · rfl
          · exact absurd (hpend x (List.contains_iff_mem.mp hc)) hne
        exact CounterIndex.fill_page_mem (List.mem_filter.mpr ⟨List.mem_filter.mpr ⟨hxS, hr⟩, by rw [hnp]; rfl⟩) hr

/-! ### A chat a move leaves -/

theorem CtChat.MemOk.pushes {w w' : CounterWorld} {c : CtChat} (h : c.MemOk w)
    (hp : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) : c.MemOk w' :=
  h.keep rfl (fun i' hi' => ⟨i', hi', fun _ h => h⟩)
    (fun _ he => exempt_mono (c := c) (c' := c) rfl (fun _ h => h) (fun _ h => h) (fun q hq hk => Or.inl (hp q hq hk)) he)

theorem CtChat.SrvOk.pushes {w w' : CounterWorld} {c : CtChat} (h : c.SrvOk w)
    (hp : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) : c.SrvOk w' :=
  h.keep rfl (fun i' hi' => ⟨i', hi', fun _ h => h, fun _ h => h⟩)
    (fun _ he => exempt_mono (c := c) (c' := c) rfl (fun _ h => h) (fun _ h => h) (fun q hq hk => Or.inl (hp q hq hk)) he)

/-- A chat's two sides with more excused ids: kept. -/
theorem CtChat.MemOk.excuse {w w' : CounterWorld} {c : CtChat} (h : c.MemOk w) (ex : List Nat)
    (hp : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) : CtChat.MemOk w' { c with excused := excuseAll c.excused ex } :=
  h.keep rfl (fun i' hi' => ⟨i', hi', fun _ h => h⟩)
    (fun _ he => exempt_mono (c := c) (c' := { c with excused := excuseAll c.excused ex }) rfl (fun _ h => mem_excuseAll h)
      (fun _ h => h) (fun q hq hk => Or.inl (hp q hq hk)) he)

theorem CtChat.SrvOk.excuse {w w' : CounterWorld} {c : CtChat} (h : c.SrvOk w) (ex : List Nat)
    (hp : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) : CtChat.SrvOk w' { c with excused := excuseAll c.excused ex } :=
  h.keep rfl (fun i' hi' => ⟨i', hi', fun _ h => h, fun _ h => h⟩)
    (fun _ he => exempt_mono (c := c) (c' := { c with excused := excuseAll c.excused ex }) rfl (fun _ h => mem_excuseAll h)
      (fun _ h => h) (fun q hq hk => Or.inl (hp q hq hk)) he)

/-! ### Across the world's moves, for any condition on the server side -/

/-- A move that leaves the chats and keeps every push: both sides kept. -/
theorem agree_of_chats {w w' : CounterWorld} (P : CtChat → Prop) (hmem : ∀ c ∈ w.chats, c.MemOk w)
    (hsrv : ∀ c ∈ w.chats, P c → c.SrvOk w) (hch : w'.chats = w.chats) (hpu : ∀ q ∈ w.pushes, q ∈ w'.pushes) :
    (∀ c ∈ w'.chats, c.MemOk w') ∧ (∀ c ∈ w'.chats, P c → c.SrvOk w') := by
  rw [hch]
  exact ⟨fun c hc => (hmem c hc).pushes (fun q hq _ => hpu q hq),
    fun c hc hp => (hsrv c hc hp).pushes (fun q hq _ => hpu q hq)⟩

/-- A move that changes the chats at key `k0` by `F` (`update`), keeping every push of another key: both sides of
another key's chat kept, `k0`'s given. -/
theorem agree_update {w w' : CounterWorld} (P : CtChat → Prop) (hmem : ∀ c ∈ w.chats, c.MemOk w)
    (hsrv : ∀ c ∈ w.chats, P c → c.SrvOk w) (k0 : Key) {F : CtChat → CtChat}
    (hch : w'.chats = (w.update k0 F).chats) (hpu : ∀ q ∈ w.pushes, q.key ≠ k0 → q ∈ w'.pushes)
    (hstep : ∀ c ∈ w.chats, c.key = k0 → (F c).MemOk w' ∧ (P (F c) → (F c).SrvOk w')) :
    (∀ c ∈ w'.chats, c.MemOk w') ∧ (∀ c ∈ w'.chats, P c → c.SrvOk w') := by
  have hcases : ∀ c' ∈ w'.chats, ∃ c ∈ w.chats, (c.key = k0 ∧ c' = F c) ∨ (c.key ≠ k0 ∧ c' = c) := by
    intro c' hc'
    rw [hch] at hc'
    unfold CounterWorld.update at hc'
    obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
    refine ⟨c, hc, ?_⟩
    split
    · rename_i hk; exact Or.inl ⟨by simpa using hk, rfl⟩
    · rename_i hk; exact Or.inr ⟨by simpa using hk, rfl⟩
  have hp : ∀ c : CtChat, c.key ≠ k0 → ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes := fun c hk q hq hqk =>
    hpu q hq (by rw [hqk]; exact hk)
  refine ⟨fun c' hc' => ?_, fun c' hc' hP => ?_⟩
  · obtain ⟨c, hc, h⟩ := hcases c' hc'
    rcases h with ⟨hk, he⟩ | ⟨hk, he⟩
    · rw [he]; exact (hstep c hc hk).1
    · rw [he]; exact (hmem c hc).pushes (hp c hk)
  · obtain ⟨c, hc, h⟩ := hcases c' hc'
    rcases h with ⟨hk, he⟩ | ⟨hk, he⟩
    · rw [he] at hP ⊢; exact (hstep c hc hk).2 hP
    · rw [he] at hP ⊢; exact (hsrv c hc hP).pushes (hp c hk)

/-! ### Agreement's invariant -/

/-- Where a chat's server side is claimed: no read-all stored, or the server cleared by a read-all's answer since the
index last zeroed. -/
def CtChat.SrvClaimed (c : CtChat) : Prop := c.readAll = none ∨ c.cleared = true

/-- What a read-all's record keeps for its commit: its version at most its key's index version; its key cleared since,
or every read-all stored since above its version (an index zeroed again moved past it). -/
def ReadRec (w : CounterWorld) (k : Key) (v : Nat) : Prop :=
  (∃ i, w.idxVer k = some i ∧ v ≤ i) ∧
  ((∃ c, w.chatOf k = some c ∧ c.cleared = true) ∨
    ∃ z, v < z ∧ (∃ i, w.idxVer k = some i ∧ z ≤ i) ∧ ∀ s, w.readAllOf k = some s → z ≤ s)

/-- Agreement's invariant: every chat's index side; its server side where claimed; every read-all record's clause. -/
structure AgreeInv (w : CounterWorld) : Prop where
  mem : ∀ c ∈ w.chats, c.MemOk w
  srv : ∀ c ∈ w.chats, c.SrvClaimed → c.SrvOk w
  reads : ∀ a ∈ w.answered, ∀ k v, a.2 = .read k v → ReadRec w k v

theorem AgreeInv.agreeOk {w : CounterWorld} (h : AgreeInv w) : w.AgreeOk :=
  fun c hc i hi hr id hk hne =>
    ⟨fun hm => h.mem c hc i hi id hm hne, fun hs => h.srv c hc (Or.inl hr) i hi id hk hne hs⟩

/-- A read-all record carried across a move: the key's index version grown, its cleared bit kept, its stored read-all
kept or gone. -/
theorem ReadRec.mono {w w' : CounterWorld} {k : Key} {v : Nat} (h : ReadRec w k v)
    (hiv : ∀ i, w.idxVer k = some i → ∃ i', w'.idxVer k = some i' ∧ i ≤ i')
    (hcl : ∀ c, w.chatOf k = some c → c.cleared = true → ∃ c', w'.chatOf k = some c' ∧ c'.cleared = true)
    (hra : ∀ s, w'.readAllOf k = some s → w.readAllOf k = some s) : ReadRec w' k v := by
  obtain ⟨⟨i, hi, hvi⟩, h2⟩ := h
  obtain ⟨i', hi', hii⟩ := hiv i hi
  refine ⟨⟨i', hi', Nat.le_trans hvi hii⟩, ?_⟩
  rcases h2 with ⟨c, hc, hcl'⟩ | ⟨z, hz, ⟨j, hj, hzj⟩, hs⟩
  · exact Or.inl (hcl c hc hcl')
  · obtain ⟨j', hj', hjj⟩ := hiv j hj
    exact Or.inr ⟨z, hz, ⟨j', hj', Nat.le_trans hzj hjj⟩, fun s hs' => hs s (hra s hs')⟩

/-- A key the move leaves (chats kept at it): its records' clauses kept. -/
theorem ReadRec.same {w w' : CounterWorld} {k : Key} {v : Nat} (h : ReadRec w k v)
    (hc : w'.chatOf k = w.chatOf k) : ReadRec w' k v := by
  have hiv : w'.idxVer k = w.idxVer k := by unfold CounterWorld.idxVer; rw [hc]
  have hra : w'.readAllOf k = w.readAllOf k := by unfold CounterWorld.readAllOf; rw [hc]
  exact h.mono (fun i hi => ⟨i, by rw [hiv]; exact hi, Nat.le_refl _⟩)
    (fun c hc' hcl => ⟨c, by rw [hc]; exact hc', hcl⟩) (fun s hs => by rw [← hra]; exact hs)

/-- A move that keeps the chats and every push, and adds no record. -/
theorem AgreeInv.of_chats {w w' : CounterWorld} (h : AgreeInv w) (hch : w'.chats = w.chats)
    (hpu : ∀ q ∈ w.pushes, q ∈ w'.pushes) (hans : ∀ a ∈ w'.answered, a ∈ w.answered) : AgreeInv w' := by
  obtain ⟨hm, hs⟩ := agree_of_chats CtChat.SrvClaimed h.mem h.srv hch hpu
  exact ⟨hm, hs, fun a ha k v he => (h.reads a (hans a ha) k v he).same (chatOf_of_chats hch k)⟩

/-- A move that changes the chats at key `k0` by `F` (`update`), keeps every push of another key, and adds no record
but read-all records whose clause holds: `k0`'s chat stepped by `F` (both sides) and its records' clauses carried. -/
theorem AgreeInv.update {w w' : CounterWorld} (h : AgreeInv w) (k0 : Key) {F : CtChat → CtChat}
    (hF : ∀ c, (F c).key = c.key) (hch : w'.chats = (w.update k0 F).chats)
    (hpu : ∀ q ∈ w.pushes, q.key ≠ k0 → q ∈ w'.pushes)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ ∀ k v, a.2 = .read k v → ReadRec w' k v)
    (hstep : ∀ c ∈ w.chats, c.key = k0 → (F c).MemOk w' ∧ ((F c).SrvClaimed → (F c).SrvOk w'))
    (hrec : ∀ v, ReadRec w k0 v → ReadRec w' k0 v) : AgreeInv w' := by
  obtain ⟨hm, hs⟩ := agree_update CtChat.SrvClaimed h.mem h.srv k0 hch hpu hstep
  refine ⟨hm, hs, fun a ha k v he => ?_⟩
  rcases hans a ha with ha' | hnew
  · have hr := h.reads a ha' k v he
    by_cases hk : k = k0
    · subst hk; exact hrec v hr
    · exact hr.same (by rw [chatOf_of_chats hch]; exact chatOf_update_other w hF hk)
  · exact hnew k v he

/-! ### Writes, at the world -/

/-- An index map that keeps the members (a confirmation, a touch, nothing), more excused, its newly known ids excused by
`uncovered`: both sides kept. -/
theorem agree_keep {w W w' : CounterWorld} {c c2 : CtChat} (g : CounterIndex → CounterIndex)
    (hg : ∀ i, (g i).members = i.members) (hm : c.MemOk w)
    (hkey : c2.key = c.key) (hserver : c2.server = c.server) (hreads : c2.pendingReads = c.pendingReads)
    (hindex : c2.index = c.index.map g) (hex : ∀ x ∈ c.excused, x ∈ c2.excused)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) (hW : ∀ q ∈ W.pushes, q.key = c2.key → q ∈ w'.pushes) :
    let c' : CtChat := { c2 with excused := excuseAll c2.excused (W.uncovered c c2) }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  intro c'
  have hexm : ∀ id, w.exempt c id → w'.exempt c' id := fun id he =>
    exempt_mono_id (c := c) (c' := c') hkey (fun h => mem_excuseAll (hex id h)) (fun h => by
      show id ∈ c2.pendingReads; rw [hreads]; exact h) (fun q hq hqk _ => Or.inl (hpush q hq hqk)) he
  refine ⟨fun i' hi' id hmm hne => ?_, fun hsv => srvOk_uncovered hW (fun i' hi' id _ hold hne hs => ?_)⟩
  · have hi'' : c2.index = some i' := hi'
    rw [hindex] at hi''
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hi''
    show id ∈ c2.server
    rw [hserver]
    exact hm i hi id (by rw [hg] at hmm; exact hmm) (fun he => hne (hexm id he))
  · rw [hindex] at hi'
    obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hi'
    have hk0 : i.known id = true := by rw [hi] at hold; simpa using hold
    rw [hg]
    rw [hserver] at hs
    exact hsv i hi id hk0 (fun he => hne (hexm id he)) hs

/-- A write from an answer: nothing, a confirmation's flip, or (nothing pending, the count believed) a reset. -/
theorem writeAnswer_cases (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (a : Nat) :
    c.writeAnswer kind count top tc a = c ∨
      (∃ b, c.writeAnswer kind count top tc a = c.withIndex (·.setConfirmed b)) ∨
      (c.pending = false ∧ ¬(top = 0 ∧ 0 < count) ∧ c.writeAnswer kind count top tc a = c.resetTo count top tc a) := by
  unfold CtChat.writeAnswer
  split
  · exact Or.inl rfl
  · rename_i hz
    split
    · exact Or.inr (Or.inl ⟨false, rfl⟩)
    · rename_i hp
      have hp' : c.pending = false := by simpa using hp
      have hz' : ¬(top = 0 ∧ 0 < count) := fun ⟨h1, h2⟩ => hz (by simp [h1, h2])
      split
      · split
        · exact Or.inr (Or.inl ⟨true, rfl⟩)
        · exact Or.inr (Or.inr ⟨hp', hz', rfl⟩)
      · exact Or.inr (Or.inr ⟨hp', hz', rfl⟩)

/-- A write from a snapshot `S` answered at `a` (its count, its top, the top counted as `S` has it), more excused, its
newly known ids excused by `uncovered`: both sides hold after (the server side, where it held before, or always after a
reset). -/
theorem agree_writeAnswer {w W w' : CounterWorld} {c c2 : CtChat} {a : Nat} {S : List Nat} (kind : WriteKind)
    (top : Nat) (hm : c.MemOk w) (hsnap : c.pending = false → Snap w c a S) (htopS : ∀ id ∈ S, id ≤ top)
    (hkey : c2.key = c.key)
    (hserver : c2.server = (c.writeAnswer kind S.length top (S.contains top) a).server)
    (hreads : c2.pendingReads = (c.writeAnswer kind S.length top (S.contains top) a).pendingReads)
    (hindex : c2.index = (c.writeAnswer kind S.length top (S.contains top) a).index)
    (hex : ∀ x ∈ (c.writeAnswer kind S.length top (S.contains top) a).excused, x ∈ c2.excused)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) (hW : ∀ q ∈ W.pushes, q.key = c2.key → q ∈ w'.pushes) :
    let c' : CtChat := { c2 with excused := excuseAll c2.excused (W.uncovered c c2) }
    c'.MemOk w' ∧ (c.SrvOk w → c'.SrvOk w') := by
  intro c'
  rcases writeAnswer_cases c kind S.length top (S.contains top) a with he | ⟨b, he⟩ | ⟨hp, hz, he⟩
  · rw [he] at hserver hreads hindex hex
    exact agree_keep id (fun _ => rfl) hm hkey hserver hreads (by rw [hindex]; cases c.index <;> rfl) hex hpush hW
  · rw [he] at hserver hreads hindex hex
    exact agree_keep (·.setConfirmed b) (fun i => CounterIndex.setConfirmed_members_eq i b) hm hkey hserver hreads
      hindex hex hpush hW
  · rw [he] at hserver hreads hindex hex
    have hS := hsnap hp
    have hr := agree_resetTo (w' := w') (c' := c') hS htopS hserver hindex
      (fun h0 => by
        rcases Nat.eq_zero_or_pos S.length with h | h
        · exact h
        · exact absurd ⟨h0, h⟩ hz)
      (fun id hne hs he => hne (by
        rcases he with he | he | he
        · left; apply mem_excuseAll; apply hex
          refine List.mem_filter.mpr ⟨he, ?_⟩
          simp [hs]
        · right; left
          unfold CounterWorld.inFlight at he ⊢
          obtain ⟨q, hq, rfl⟩ := List.mem_map.mp he
          have hq' := List.mem_filter.mp hq
          exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨hpush q hq'.1 (by simpa using hq'.2),
            by have hk' : c'.key = c.key := hkey; simpa [hk'] using hq'.2⟩, rfl⟩
        · right; right; show id ∈ c2.pendingReads; rw [hreads]; exact he))
    exact ⟨hr.1, fun _ => hr.2⟩

/-- A read-all record across an `update` of its key that grows the index version, keeps the cleared bit (or sets it)
and keeps the stored read-all (or drops it). -/
theorem ReadRec.update {w w' : CounterWorld} {k : Key} {v : Nat} (h : ReadRec w k v) {F : CtChat → CtChat}
    (hF : ∀ c, (F c).key = c.key) (hch : w'.chats = (w.update k F).chats) (hg : ∀ c : CtChat, c.IdxGrow (F c))
    (hcl : ∀ c : CtChat, c.cleared = true → (F c).cleared = true)
    (hra : ∀ c : CtChat, (F c).readAll = c.readAll ∨ (F c).readAll = none) : ReadRec w' k v := by
  have hc : w'.chatOf k = (w.chatOf k).map F := by rw [chatOf_of_chats hch]; exact chatOf_update_self w k hF
  refine h.mono (fun i hi => ?_) (fun c hck hcl' => ⟨F c, by rw [hc, hck]; rfl, hcl c hcl'⟩) (fun s hs => ?_)
  · have hiv : w'.idxVer k = (w.update k F).idxVer k := by unfold CounterWorld.idxVer; rw [chatOf_of_chats hch]
    rw [hiv]; exact idxVer_update_grow w k hF hg k i hi
  · unfold CounterWorld.readAllOf at hs ⊢
    rw [hc] at hs
    cases hck : w.chatOf k with
    | none => rw [hck] at hs; cases hs
    | some c =>
      rw [hck] at hs
      simp only [Option.map_some, Option.bind_some] at hs ⊢
      rcases hra c with he | he
      · rw [← he]; exact hs
      · rw [he] at hs; cases hs

theorem writeAnswer_cleared (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (a : Nat) :
    (c.writeAnswer kind count top tc a).cleared = c.cleared := by
  unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
  split
  · rfl
  · split
    · rfl
    · split
      · split <;> rfl
      · rfl

/-- A page's write of key `k` from snapshot `S` answered at `a` (its count, its top, the top counted as `S` has it), the
snapshot the server's where nothing is pending: agreement kept. -/
theorem AgreeInv.writePage {w : CounterWorld} (h : AgreeInv w) (k : Key) (S : List Nat) (top a : Nat)
    (hsnap : ∀ c ∈ w.chats, c.key = k → c.pending = false → Snap w c a S) (htopS : ∀ id ∈ S, id ≤ top) :
    AgreeInv (w.writePage k S.length top (S.contains top) a) := by
  unfold CounterWorld.writePage
  refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
  · intro c; dsimp only; split <;> (try split) <;> exact (keeps_writeAnswer c .page S.length top (S.contains top) a).key
  · have hk := keeps_writeAnswer c .page S.length top (S.contains top) a
    have hcl := writeAnswer_cleared c .page S.length top (S.contains top) a
    have hclaim : ∀ c2 : CtChat, c2.readAll = c.readAll → c2.cleared = c.cleared → c2.SrvClaimed → c.SrvClaimed :=
      fun c2 hr hc' hs => by unfold CtChat.SrvClaimed at hs ⊢; rw [← hr, ← hc']; exact hs
    have hsr := h.srv c hc
    dsimp only
    split
    · split
      · obtain ⟨hm', hs'⟩ := agree_writeAnswer (W := w)
          (c2 := { c.writeAnswer .page S.length top (S.contains top) a with excused := excuseAll (c.writeAnswer .page S.length top (S.contains top) a).excused ((w.inFlight k).filter (CounterIndex.known ‹CounterIndex›)) })
          .page top (h.mem c hc) (hsnap c hc hck) htopS hk.key rfl rfl rfl (fun x hx => mem_excuseAll hx)
          (fun q hq _ => hq) (fun q hq _ => hq)
        exact ⟨hm', fun hcl' => hs' (hsr (hclaim _ hk.readAll hcl hcl'))⟩
      · obtain ⟨hm', hs'⟩ := agree_writeAnswer (W := w) (c2 := c.writeAnswer .page S.length top (S.contains top) a)
          .page top (h.mem c hc) (hsnap c hc hck) htopS hk.key rfl rfl rfl (fun x hx => hx)
          (fun q hq _ => hq) (fun q hq _ => hq)
        exact ⟨hm', fun hcl' => hs' (hsr (hclaim _ hk.readAll hcl hcl'))⟩
    · obtain ⟨hm', hs'⟩ := agree_writeAnswer (W := w) (c2 := c.writeAnswer .page S.length top (S.contains top) a)
        .page top (h.mem c hc) (hsnap c hc hck) htopS hk.key rfl rfl rfl (fun x hx => hx)
        (fun q hq _ => hq) (fun q hq _ => hq)
      exact ⟨hm', fun hcl' => hs' (hsr (hclaim _ hk.readAll hcl hcl'))⟩
  · refine hr.update (fun c => ?_) rfl (fun c => ?_) (fun c hcl => ?_) (fun c => Or.inl ?_)
    · dsimp only; split <;> (try split) <;> exact (keeps_writeAnswer c .page S.length top (S.contains top) a).key
    · intro i hi
      obtain ⟨i', hi', hle⟩ := CtChat.IdxGrow.writeAnswer c .page S.length top (S.contains top) a i hi
      refine ⟨i', ?_, hle⟩
      dsimp only; split <;> (try split) <;> exact hi'
    · dsimp only; split <;> (try split) <;>
        exact (writeAnswer_cleared c .page S.length top (S.contains top) a).trans hcl
    · dsimp only; split <;> (try split) <;> exact (keeps_writeAnswer c .page S.length top (S.contains top) a).readAll

/-- `ReadRec.update` with the chats' equation first (it fixes the write). -/
theorem ReadRec.update' {w w' : CounterWorld} {k : Key} {v : Nat} {F : CtChat → CtChat}
    (hch : w'.chats = (w.update k F).chats) (h : ReadRec w k v) (hF : ∀ c, (F c).key = c.key)
    (hg : ∀ c : CtChat, c.IdxGrow (F c)) (hcl : ∀ c : CtChat, c.cleared = true → (F c).cleared = true)
    (hra : ∀ c : CtChat, (F c).readAll = c.readAll ∨ (F c).readAll = none) : ReadRec w' k v :=
  h.update hF hch hg hcl hra

/-- A key's reset from the server now (`resetKey`): agreement kept. -/
theorem AgreeInv.resetKey {w : CounterWorld} (h : AgreeInv w) (hb : CtBase w) (k : Key) : AgreeInv (w.resetKey k) := by
  unfold CounterWorld.resetKey
  refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
  · intro c; exact (keeps_writeAnswer c .reset _ _ _ _).key
  · have hk := keeps_writeAnswer c .reset c.server.length c.top (c.server.contains c.top) w.seq
    have hcl := writeAnswer_cleared c .reset c.server.length c.top (c.server.contains c.top) w.seq
    have hso := hb.server c hc
    obtain ⟨hm', hs'⟩ := agree_writeAnswer (W := w) (c2 := c.writeAnswer .reset c.server.length c.top (c.server.contains c.top) w.seq)
      (S := c.server) .reset c.top (h.mem c hc) (fun _ => snap_now w hso w.seq) (fun id hid => (hso.2 id hid).2) hk.key
      rfl rfl rfl (fun x hx => hx) (fun q hq _ => hq) (fun q hq _ => hq)
    refine ⟨hm', fun hcl' => hs' (h.srv c hc ?_)⟩
    unfold CtChat.SrvClaimed at hcl' ⊢
    have h1 : (c.writeAnswer .reset c.server.length c.top (c.server.contains c.top) w.seq).readAll = c.readAll := hk.readAll
    rw [← h1, ← hcl]; exact hcl'
  · refine ReadRec.update' rfl hr ?_ ?_ ?_ ?_
    · intro c; exact (keeps_writeAnswer c .reset _ _ _ _).key
    · intro c i hi; exact CtChat.IdxGrow.writeAnswer c .reset _ _ _ _ i hi
    · intro c hcl; exact (writeAnswer_cleared c .reset _ _ _ _).trans hcl
    · intro c; exact Or.inl (keeps_writeAnswer c .reset _ _ _ _).readAll

theorem AgreeInv.unconfirmKey {w : CounterWorld} (h : AgreeInv w) (k : Key) : AgreeInv (w.unconfirmKey k) := by
  unfold CounterWorld.unconfirmKey
  refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
  · intro c; rfl
  · obtain ⟨hm', hs'⟩ := agree_setConfirmed (W := w) (c2 := c.withIndex (·.setConfirmed false)) false (h.mem c hc)
      rfl rfl rfl rfl (fun x hx => hx) (fun q hq _ => hq) (fun q hq _ => hq)
    exact ⟨hm', fun hcl' => hs' (h.srv c hc hcl')⟩
  · refine ReadRec.update' rfl hr ?_ ?_ ?_ ?_
    · intro c; rfl
    · intro c i hi; exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_setConfirmed i _) i hi
    · intro c hcl; exact hcl
    · intro c; exact Or.inl rfl

theorem AgreeInv.resetListed {w : CounterWorld} (h : AgreeInv w) (hb : CtBase w) (peers : List PeerId) :
    AgreeInv (w.resetListed peers) := by
  unfold CounterWorld.resetListed
  refine (foldl_inv (fun acc : CounterWorld => AgreeInv acc ∧ CtBase acc) _ w.chats
    (fun acc c _ hacc => ?_) w ⟨h, hb⟩).1
  obtain ⟨ha, hba⟩ := hacc
  split
  · exact ⟨ha.resetKey hba _, hba.resetKey _⟩
  · exact ⟨ha.unconfirmKey _, hba.unconfirmKey _⟩

/-- A server event on id `x` of key `k`, delivered as a push or lost: agreement kept. -/
theorem AgreeInv.event {w : CounterWorld} (h : AgreeInv w) (k : Key) (x : Nat) (kind : PushKind) (d : Bool)
    (srv : List Nat → List Nat) (hsrv : ∀ s y, y ≠ x → (y ∈ srv s ↔ y ∈ s)) :
    AgreeInv (w.event k x kind d srv) := by
  unfold CounterWorld.event; dsimp only
  split
  · rename_i hd
    refine h.update k ?_ rfl (fun q hq _ => List.mem_append_left _ hq) (fun a ha => Or.inl ha)
      (fun c hc hck => ?_) (fun v hr => ?_)
    · intro c; rfl
    · refine ⟨(h.mem c hc).event (fun y hy => hsrv _ y hy) rfl (fun id he => ?_) ?_,
        fun hcl => (h.srv c hc hcl).event (fun y hy => hsrv _ y hy) rfl (fun id he => ?_) ?_⟩
      all_goals first
        | (refine exempt_mono_id rfl (fun h => by first | exact h | (simp only [hd, ite_true]; exact h)) (fun h => h)
            (fun q hq _ _ => Or.inl (List.mem_append_left _ hq)) he)
        | (right; left
           unfold CounterWorld.inFlight
           exact List.mem_map.mpr ⟨_, List.mem_filter.mpr ⟨List.mem_append_right _ (List.mem_singleton_self _),
             by simp; exact hck.symm⟩, rfl⟩)
    · exact ReadRec.update' rfl hr (fun c => rfl) (fun c i hi => ⟨i, hi, Nat.le_refl _⟩) (fun c hcl => hcl)
        (fun c => Or.inl rfl)
  · rename_i hd
    refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
    · intro c; rfl
    · refine ⟨(h.mem c hc).event (fun y hy => hsrv _ y hy) rfl (fun id he => ?_) ?_,
        fun hcl => (h.srv c hc hcl).event (fun y hy => hsrv _ y hy) rfl (fun id he => ?_) ?_⟩
      · exact exempt_mono_id (c := c) rfl (fun h => mem_excuseAll h) (fun h => h) (fun q hq _ _ => Or.inl hq) he
      · exact Or.inl (mem_excuseAll_ids (List.mem_singleton_self x))
      · exact exempt_mono_id (c := c) rfl (fun h => mem_excuseAll h) (fun h => h) (fun q hq _ _ => Or.inl hq) he
      · exact Or.inl (mem_excuseAll_ids (List.mem_singleton_self x))
    · exact ReadRec.update' rfl hr (fun c => rfl) (fun c i hi => ⟨i, hi, Nat.le_refl _⟩) (fun c hcl => hcl)
        (fun c => Or.inl rfl)

/-! ### Answers and commits -/

theorem srvClaimed_of {c c' : CtChat} (hr : c'.readAll = c.readAll) (hc : c'.cleared = c.cleared)
    (h : c'.SrvClaimed) : c.SrvClaimed := by
  unfold CtChat.SrvClaimed at h ⊢; rw [← hr, ← hc]; exact h

theorem applyPush_cleared (c : CtChat) (p : CtPush) : (CounterWorld.applyPush c p).cleared = c.cleared := by
  have : (CtChat.applyPushPre c p).cleared = c.cleared := by unfold CtChat.applyPushPre; split <;> rfl
  rw [CtChat.applyPush_eq]
  split
  · simp [CtChat.withIndex, this]
  · split <;> simp [CtChat.withIndex, this]

/-- A record of no read-all added, the chats and pushes kept. -/
theorem AgreeInv.addRecord {w w' : CounterWorld} (h : AgreeInv w) (hch : w'.chats = w.chats)
    (hpu : w'.pushes = w.pushes) (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ ∀ k v, a.2 ≠ .read k v) :
    AgreeInv w' := by
  obtain ⟨hm, hs⟩ := agree_of_chats CtChat.SrvClaimed h.mem h.srv hch (fun q hq => by rw [hpu]; exact hq)
  refine ⟨hm, hs, fun a ha k v he => ?_⟩
  rcases hans a ha with ha' | hn
  · exact (h.reads a ha' k v he).same (chatOf_of_chats hch k)
  · exact absurd he (hn k v)

/-- The server answers a request: a confirmation's or a fill's record joins; a read-all's clears its key's server
(a read-all stored there), excusing the members and member pushes it cleared, and sets `cleared`. -/
theorem AgreeInv.answer {w : CounterWorld} (h : AgreeInv w) (hra : CtRA w)
    (r : Token × Request × List (Key × Option Nat))
    (hraq : ∀ k v, r.2.1 = .readAll k v → ∃ v', w.readAllOf k = some v' ∧ v ≤ v') : AgreeInv (w.answerRequest r) := by
  obtain ⟨t, req, vs⟩ := r
  cases req with
  | confirm keys =>
    refine h.addRecord rfl rfl (fun a ha => ?_)
    rcases List.mem_append.mp ha with ha | ha
    · exact Or.inl ha
    · rw [List.mem_singleton.mp ha]; exact Or.inr (fun k v he => by cases he)
  | fill k lo hi =>
    refine h.addRecord rfl rfl (fun a ha => ?_)
    rcases List.mem_append.mp ha with ha | ha
    · exact Or.inl ha
    · rw [List.mem_singleton.mp ha]; exact Or.inr (fun k v he => by cases he)
  | readAll k v =>
    obtain ⟨v', hv', hvv⟩ := hraq k v rfl
    obtain ⟨i, hi, hvi⟩ := hra.stored k v' hv'
    have hck : ∃ c, w.chatOf k = some c := by
      unfold CounterWorld.readAllOf at hv'
      cases hc : w.chatOf k with
      | none => rw [hc] at hv'; cases hv'
      | some c => exact ⟨c, rfl⟩
    obtain ⟨c0, h0⟩ := hck
    unfold CounterWorld.answerRequest
    dsimp only
    refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => ?_) (fun c hc hck => ?_) (fun v0 hr => ?_)
    · intro c; rfl
    · rcases List.mem_append.mp ha with ha | ha
      · exact Or.inl ha
      · right
        rw [List.mem_singleton.mp ha]
        intro k' v'' he
        cases he
        have hcF := chatOf_update_self w k (f := fun c => { (c.touch c.server w.seq) with server := [], cleared := true, excused := excuseAll c.excused (((c.index.map (·.members)).getD []) ++ w.memberPushes k) }) (fun _ => rfl)
        rw [h0] at hcF
        refine ⟨⟨i, ?_, Nat.le_trans hvv hvi⟩, Or.inl ⟨_, hcF, rfl⟩⟩
        unfold CounterWorld.idxVer at hi ⊢
        erw [hcF]
        rw [h0] at hi
        exact hi
    · refine ⟨fun i' hi' m hm hne => ?_, fun _ i' hi' m _ _ hs => by cases hs⟩
      exfalso; apply hne; left
      apply mem_excuseAll_ids
      refine List.mem_append_left _ ?_
      have hi'' : c.index = some i' := hi'
      rw [hi'']; exact hm
    · exact ReadRec.update' rfl hr (fun c => rfl) (fun c i hi => ⟨i, hi, Nat.le_refl _⟩) (fun c _ => rfl)
        (fun c => Or.inl rfl)

/-- A write's excuses gone: only a reset's, of ids the answer saw. -/
theorem writeAnswer_excused (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (a : Nat) :
    ∀ x ∈ c.excused, x ∉ (c.writeAnswer kind count top tc a).excused → c.seenBy x a = true := by
  intro x hx hn
  unfold CtChat.writeAnswer at hn
  split at hn
  · exact absurd hx hn
  · split at hn
    · exact absurd hx hn
    · have hreset : ∀ (h : CtChat), h = c.resetTo count top tc a → x ∉ h.excused → c.seenBy x a = true := by
        intro h he hn'
        rw [he] at hn'
        unfold CtChat.resetTo at hn'
        have : ¬ ((!(decide (x ≤ top) && c.seenBy x a)) = true) := fun hk => hn' (List.mem_filter.mpr ⟨hx, hk⟩)
        simp at this; exact this.2
      split at hn
      · split at hn
        · exact absurd hx hn
        · exact hreset _ rfl hn
      · exact hreset _ rfl hn

/-- A snapshot carried across a write that keeps the server, the events and the local reads, every push of the key,
and drops only excuses of ids the answer saw. -/
theorem Snap.carry {w w' : CounterWorld} {c c2 : CtChat} {a : Nat} {S : List Nat} (hS : Snap w c a S)
    (hkey : c2.key = c.key) (hserver : c2.server = c.server) (hevents : c2.lastEvent = c.lastEvent)
    (hreads : c2.pendingReads = c.pendingReads) (hex : ∀ x ∈ c.excused, x ∉ c2.excused → c.seenBy x a = true)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ∈ w'.pushes) : Snap w' c2 a S := by
  have hseen : ∀ id, c2.seenBy id a = c.seenBy id a := fun id => by unfold CtChat.seenBy; rw [hevents]
  refine ⟨hS.nodup, hS.pos, fun id hs => by rw [hserver]; exact hS.seen id (by rw [← hseen]; exact hs), fun id => ?_⟩
  rcases hS.snap id with h1 | h1
  · left; rw [hserver]; exact h1
  · by_cases hx : id ∈ c.excused ∧ id ∉ c2.excused
    · left; rw [hserver]; exact hS.seen id (hex id hx.1 hx.2)
    · right
      refine exempt_mono_id hkey (fun h => ?_) (fun h => by rw [hreads]; exact h)
        (fun q hq hqk _ => Or.inl (hpush q hq hqk)) h1
      exact Classical.byContradiction fun hn => hx ⟨h, hn⟩

theorem AgreeInv.committed {w : CounterWorld} (h : AgreeInv w) (t : Token) (r : CommitResult) :
    AgreeInv (w.committed t r) := h.of_chats rfl (fun q hq => hq) (fun a ha => ha)

/-- A fill's commit from its record's snapshot `S` (its page `S`'s ids in the range): agreement kept. -/
theorem AgreeInv.commitFill {w : CounterWorld} (h : AgreeInv w) (hk : (w.chats.map (·.key)).Nodup)
    (hok : CtChatsOk w.chats) (t : Token) (k : Key) (lo hi : Nat) (count at' : Nat) (version : Option Nat)
    (S : List Nat) (hsnap : w.versionOf k = version → w.readAllOf k = none → ∀ c, w.chatOf k = some c → Snap w c at' S) :
    AgreeInv (w.commitFill t k lo hi (S.filter (CounterIndex.inRange lo hi)) count at' version) := by
  unfold CounterWorld.commitFill
  split
  · exact h.committed t _
  · split
    · exact h.committed t _
    · rename_i hv hr
      apply AgreeInv.committed
      have hv' : w.versionOf k = version := by simpa using hv
      have hr' : w.readAllOf k = none := by
        unfold CounterWorld.readAllOf; simpa using hr
      refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hrr => ?_)
      · intro c; rfl
      · have h0 : w.chatOf k = some c := by rw [← hck]; exact CounterWorld.chatOf_of_mem hk hc
        have hcr : c.readAll = none := by unfold CounterWorld.readAllOf at hr'; rw [h0] at hr'; exact hr'
        exact ⟨(agree_commitFill (W := w) (hsnap hv' hr' c h0) lo hi (if c.pending then none else some count)
          (h.mem c hc) (h.srv c hc (Or.inl hcr)) (hok c hc) (fun q hq _ => hq) (fun q hq _ => hq)).1,
          fun _ => (agree_commitFill (W := w) (hsnap hv' hr' c h0) lo hi (if c.pending then none else some count)
          (h.mem c hc) (h.srv c hc (Or.inl hcr)) (hok c hc) (fun q hq _ => hq) (fun q hq _ => hq)).2⟩
      · refine ReadRec.update' rfl hrr ?_ ?_ ?_ ?_
        · intro c; rfl
        · intro c i hi
          exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_fill i _ _ _ _) i hi
        · intro c hcl; exact hcl
        · intro c; exact Or.inl rfl

/-- A read-all's commit, its record's clause given: where it drops the stored read-all, the key's server was cleared
since its index zeroed, so the server side holds after. -/
theorem AgreeInv.commitRead {w : CounterWorld} (h : AgreeInv w) (hk : (w.chats.map (·.key)).Nodup) (t : Token)
    (k : Key) (v : Nat) (hrec : ReadRec w k v) : AgreeInv (w.commitRead t k v) := by
  unfold CounterWorld.commitRead
  split
  · exact h.committed t _
  · rename_i hnew
    apply AgreeInv.committed
    refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v0 hr => ?_)
    · intro c; dsimp only; split <;> rfl
    · have h0 : w.chatOf k = some c := by rw [← hck]; exact CounterWorld.chatOf_of_mem hk hc
      -- the server side before: no read-all stored, or the stored one is `v`'s and its answer cleared the server
      have hclaim : c.SrvClaimed := by
        cases hra : c.readAll with
        | none => exact Or.inl hra
        | some s =>
          right
          have hs : s = v := by
            unfold CounterWorld.newerReadAll at hnew
            rw [h0] at hnew
            simp only [Option.bind_some, hra] at hnew
            simpa using hnew
          subst hs
          rcases hrec.2 with ⟨c', hc', hcl⟩ | ⟨z, hz, _, hzs⟩
          · rw [h0] at hc'; cases hc'; exact hcl
          · have := hzs s (by unfold CounterWorld.readAllOf; rw [h0]; exact hra)
            omega
      have hsv := h.srv c hc hclaim
      have hkeep := agree_keep (W := w) (w' := w.changeChat k fun c => { (if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex CounterIndex.touch with readAll := none })
        (c2 := { (if c.version == some v then c.withIndex (·.setConfirmed true) else c).withIndex CounterIndex.touch with readAll := none })
        (fun i => if c.version == some v then (i.setConfirmed true).touch else i.touch)
        (fun i => by split; exact CounterIndex.setConfirmed_members_eq i true; rfl) (h.mem c hc) (by dsimp only; split <;> rfl) (by dsimp only; split <;> rfl)
        (by dsimp only; split <;> rfl)
        (by
          dsimp only
          split
          · rename_i hv
            rcases hci : c.index with _ | i0 <;> simp [CtChat.withIndex, hci, hv]
          · rename_i hv
            have hv' : (c.version == some v) = false := by simpa using hv
            rcases hci : c.index with _ | i0 <;> simp [CtChat.withIndex, hci, hv'])
        (fun x hx => by dsimp only; split <;> exact hx) (fun q hq _ => hq) (fun q hq _ => hq)
      exact ⟨hkeep.1, fun _ => hkeep.2 hsv⟩
    · refine ReadRec.update' rfl hr ?_ ?_ ?_ ?_
      · intro c; dsimp only; split <;> rfl
      · intro c i hi
        dsimp only
        split
        · exact ⟨_, by simp [CtChat.withIndex, hi], Nat.le_trans (CounterIndex.ver_setConfirmed i true)
            (CounterIndex.ver_touch _)⟩
        · exact ⟨_, by simp [CtChat.withIndex, hi], CounterIndex.ver_touch i⟩
      · intro c hcl; dsimp only; split <;> exact hcl
      · intro c; exact Or.inr rfl

/-- A page's write as an `update` of its key by some `G` that keeps the key, the server, the events, the local reads and
the stored read-all, and drops an excuse only where `writeAnswer` does. -/
theorem writePage_step (W : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    ∃ G : CtChat → CtChat, (W.writePage k count top tc at').chats = (W.update k G).chats ∧ ∀ c, (G c).key = c.key ∧
      (G c).server = c.server ∧ (G c).lastEvent = c.lastEvent ∧ (G c).pendingReads = c.pendingReads ∧
      (G c).readAll = c.readAll ∧
      ∀ x ∈ c.excused, x ∉ (G c).excused → x ∉ (c.writeAnswer .page count top tc at').excused := by
  have hev : ∀ c : CtChat, (c.writeAnswer .page count top tc at').lastEvent = c.lastEvent := by
    intro c; unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
    split
    · rfl
    · split
      · rfl
      · split
        · split <;> rfl
        · rfl
  refine ⟨_, rfl, fun c => ?_⟩
  have hk := keeps_writeAnswer c .page count top tc at'
  dsimp only
  split
  · split
    · exact ⟨hk.key, hk.server, hev c, hk.reads, hk.readAll, fun x _ hn hm => hn (mem_excuseAll (mem_excuseAll hm))⟩
    · exact ⟨hk.key, hk.server, hev c, hk.reads, hk.readAll, fun x _ hn hm => hn (mem_excuseAll hm)⟩
  · exact ⟨hk.key, hk.server, hev c, hk.reads, hk.readAll, fun x _ hn hm => hn (mem_excuseAll hm)⟩

/-- A confirmation's commit: its unraced rows written in turn as pages from their snapshots (a key's rows one row), each
row's snapshot carried across the writes before it. -/
theorem AgreeInv.commitConfirm {w : CounterWorld} (h : AgreeInv w) (hk : (w.chats.map (·.key)).Nodup) (t : Token)
    (rows : List CtRow) (hstat : (CtAnswer.confirm rows).Static)
    (hsnap : ∀ r ∈ rows, w.versionOf r.key = r.version → ∀ c, w.chatOf r.key = some c → c.pending = false →
      Snap w c r.answeredAt r.seen) :
    AgreeInv (w.commitConfirm t rows) := by
  obtain ⟨hst, huniq⟩ := hstat
  unfold CounterWorld.commitConfirm
  dsimp only
  apply AgreeInv.committed
  refine (foldl_inv (fun acc : CounterWorld => AgreeInv acc ∧ acc.pushes = w.pushes ∧ (acc.chats.map (·.key)).Nodup ∧
      ∀ r ∈ rows, w.versionOf r.key = r.version → ∀ c, acc.chatOf r.key = some c → c.pending = false →
        Snap acc c r.answeredAt r.seen) _ rows (fun acc r0 hr0 hacc => ?_) w ⟨h, rfl, hk, hsnap⟩).1
  obtain ⟨ha, hpu, hka, hsn⟩ := hacc
  split
  · exact ⟨ha, hpu, hka, hsn⟩
  · rename_i hnr
    have hv0 : w.versionOf r0.key = r0.version := by
      refine Classical.byContradiction fun hne => hnr ?_
      refine List.contains_iff_mem.mpr (List.mem_map.mpr ⟨r0, List.mem_filter.mpr ⟨hr0, ?_⟩, rfl⟩)
      simpa using hne
    obtain ⟨hc0, htc0, htop0⟩ := hst r0 hr0
    rw [hc0, htc0]
    obtain ⟨G, hG, hGf⟩ := writePage_step acc r0.key r0.seen.length r0.top (r0.seen.contains r0.top) r0.answeredAt
    have hGk : ∀ c, (G c).key = c.key := fun c => (hGf c).1
    refine ⟨ha.writePage r0.key r0.seen r0.top r0.answeredAt (fun c hc hck hp => hsn r0 hr0 hv0 c
      (by rw [← hck]; exact CounterWorld.chatOf_of_mem hka hc) hp) htop0, hpu, ?_, fun r hr hv c' hc' hp' => ?_⟩
    · rw [hG]; unfold CounterWorld.update; rw [List.map_map]
      have : ((·.key) ∘ fun c => if c.key == r0.key then G c else c) = (·.key : CtChat → Key) := by
        funext c; simp only [Function.comp]; split <;> simp [hGk]
      rw [this]; exact hka
    · rw [chatOf_of_chats hG] at hc'
      by_cases hkr : r.key = r0.key
      · have hrr : r = r0 := huniq r hr r0 hr0 hkr
        subst hrr
        rw [chatOf_update_self acc r.key hGk] at hc'
        cases hc0 : acc.chatOf r.key with
        | none => rw [hc0] at hc'; cases hc'
        | some c =>
          rw [hc0] at hc'; cases hc'
          obtain ⟨hgk, hgs, hge, hgr, _, hgx⟩ := hGf c
          have hpc : c.pending = false := by
            unfold CtChat.pending at hp' ⊢; rw [hgr, (hGf c).2.2.2.2.1] at hp'; exact hp'
          exact (hsn r hr hv c hc0 hpc).carry hgk hgs hge hgr
            (fun x hx hn => writeAnswer_excused c .page _ _ _ _ x hx (hgx x hx hn)) (fun q hq _ => hq)
      · rw [chatOf_update_other acc hGk hkr] at hc'
        exact (hsn r hr hv c' hc' hp').carry rfl rfl rfl rfl (fun x hx hn => absurd hx hn) (fun q hq _ => hq)

/-- A live record's snapshot, from the rows' invariant: where its commit writes, nothing pending, the snapshot is the
server's or the id exempt. -/
theorem CtRecOk.snapAt {w : CounterWorld} {k : Key} {V : Option Nat} {a : Nat} {S : List Nat} (h : CtRecOk w k V a S)
    (hv : w.versionOf k = V) {c : CtChat} (hc : w.chatOf k = some c) (hp : c.pending = false) : Snap w c a S := by
  have hra : w.readAllOf k = none := by
    unfold CounterWorld.readAllOf; rw [hc]
    unfold CtChat.pending at hp
    simp only [Bool.or_eq_false_iff, Option.isSome_eq_false_iff, Option.isNone_iff_eq_none] at hp
    exact hp.2
  exact (h.live hv hra c hc).snapOf h.nodup (fun id hid => (h.within c hc id hid).1)

/-- A commit carrying an answer: its record's write (confirmation, fill, read-all), the record gone. -/
theorem AgreeInv.commitAnswer {w : CounterWorld} (h : AgreeInv w) (hrows : RowsInv w)
    (hk : (w.chats.map (·.key)).Nodup) (hok : CtChatsOk w.chats) (t content : Token) :
    AgreeInv (w.commitAnswer t content) := by
  have h0 : AgreeInv { w with answered := w.answered.filter (·.1 != content) } :=
    h.of_chats rfl (fun q hq => hq) (fun a ha => (List.mem_filter.mp ha).1)
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · rename_i c' rows hf
    have hmem := List.mem_of_find?_eq_some hf
    refine h0.commitConfirm hk t rows (hrows.stat _ hmem) (fun r hr hv c hc hp => ?_)
    exact ((hrows.recs _ hmem (r.key, r.version, r.answeredAt, r.seen) (List.mem_map.mpr ⟨r, hr, rfl⟩)).snapAt hv hc
      hp).carry rfl rfl rfl rfl (fun x hx hn => absurd hx hn) (fun q hq _ => hq)
  · rename_i c' k lo hi page count at' version seen hf
    have hmem := List.mem_of_find?_eq_some hf
    have hst : count = seen.length ∧ page = seen.filter (CounterIndex.inRange lo hi) := hrows.stat _ hmem
    rw [hst.2]
    refine h0.commitFill hk hok t k lo hi count at' version seen (fun hv hra c hc => ?_)
    have hrec := hrows.recs _ hmem (k, version, at', seen) (List.mem_singleton_self _)
    exact ((hrec.live hv hra c hc).snapOf hrec.nodup (fun id hid => (hrec.within c hc id hid).1)).carry rfl rfl rfl rfl
      (fun x hx hn => absurd hx hn) (fun q hq _ => hq)
  · rename_i c' k v hf
    have hmem := List.mem_of_find?_eq_some hf
    exact h0.commitRead hk t k v (h.reads _ hmem k v rfl)
  · exact h0.committed t _

theorem AgreeInv.performEffect {w : CounterWorld} (h : AgreeInv w) (hrows : RowsInv w)
    (hk : (w.chats.map (·.key)).Nodup) (hok : CtChatsOk w.chats) (e : Effect Token) : AgreeInv (w.performEffect e) := by
  cases e with
  | send t r => exact h.of_chats rfl (fun q hq => hq) (fun a ha => ha)
  | commit t p =>
    simp only [CounterWorld.performEffect]
    split
    · exact h.commitAnswer hrows hk hok t _
    · exact h.commitAnswer hrows hk hok t _
    · exact h.commitAnswer hrows hk hok t _
    · exact h.committed t _
  | startTimer t d => exact h.of_chats rfl (fun q hq => hq) (fun a ha => ha)
  | cancel t => exact h.of_chats rfl (fun q hq => hq) (fun a ha => ha)

theorem AgreeInv.feed {w : CounterWorld} (h : AgreeInv w) (x : Input Token) : AgreeInv (w.feed x) := by
  unfold CounterWorld.feed
  split
  · exact h.of_chats rfl (fun q hq => hq) (fun a ha => ha)
  · exact h

/-- A read-all record across a local read-all of its key: the index becomes a zero `Z`, the stored read-all `Z`'s
version; `Z` is the old index (a zero key's zero, the cleared bit kept) or above its version. -/
theorem ReadRec.zeroStep {w w' : CounterWorld} {k : Key} {v : Nat} {F : CtChat → CtChat}
    (hch : w'.chats = (w.update k F).chats) (h : ReadRec w k v) (hF : ∀ c, (F c).key = c.key)
    (hz : ∀ c, ∃ Z, (F c).index = some Z ∧ (F c).readAll = some Z.version ∧
      ∀ j, c.index = some j → (Z = j ∧ (F c).cleared = c.cleared) ∨ j.version < Z.version) : ReadRec w' k v := by
  have hc' : w'.chatOf k = (w.chatOf k).map F := by rw [chatOf_of_chats hch]; exact chatOf_update_self w k hF
  obtain ⟨⟨i, hi, hvi⟩, h2⟩ := h
  cases hck : w.chatOf k with
  | none => unfold CounterWorld.idxVer at hi; rw [hck] at hi; cases hi
  | some c =>
    rw [hck] at hc'
    obtain ⟨Z, hZi, hZr, hZc⟩ := hz c
    have hiv' : w'.idxVer k = some Z.version := by unfold CounterWorld.idxVer; rw [hc']; simp [hZi]
    have hra' : w'.readAllOf k = some Z.version := by unfold CounterWorld.readAllOf; rw [hc']; simp [hZr]
    have hj : ∃ j, c.index = some j ∧ j.version = i := by
      unfold CounterWorld.idxVer at hi; rw [hck] at hi
      simp only [Option.bind_some, Option.map_eq_some_iff] at hi
      exact hi
    obtain ⟨j, hj, rfl⟩ := hj
    rcases hZc j hj with ⟨rfl, hcl⟩ | hlt
    · refine ⟨⟨Z.version, hiv', hvi⟩, ?_⟩
      rcases h2 with ⟨c1, hc1, hcl1⟩ | ⟨z, hz', ⟨i1, hi1, hzi⟩, _⟩
      · rw [hck] at hc1; cases hc1
        exact Or.inl ⟨F c, hc', by rw [hcl]; exact hcl1⟩
      · rw [hi] at hi1; cases hi1
        exact Or.inr ⟨z, hz', ⟨Z.version, hiv', hzi⟩, fun s hs => by rw [hra'] at hs; cases hs; exact hzi⟩
    · refine ⟨⟨Z.version, hiv', by omega⟩, Or.inr ⟨Z.version, by omega, ⟨Z.version, hiv', Nat.le_refl _⟩,
        fun s hs => by rw [hra'] at hs; cases hs; exact Nat.le_refl _⟩⟩

/-! ### Every move, and always -/

/-- Every counters move keeps agreement's invariant, the rows' invariant before it given (the commits' snapshots). -/
theorem AgreeInv.next {w w' : CounterWorld} (h : AgreeInv w) (hrows : RowsInv w) (hb : CtBase w) (hra : CtRA w)
    (hL : CtLInv w) (hok : CtChatsOk w.chats) {c : CtChoice} (hn : w.next c = some w') : AgreeInv w' := by
  have hsame : ∀ W : CounterWorld, W.chats = w.chats → W.pushes = w.pushes → W.answered = w.answered →
      AgreeInv W := fun W h1 h2 h3 =>
    h.of_chats h1 (fun q hq => by rw [h2]; exact hq) (fun a ha => by rw [h3] at ha; exact ha)
  cases c with
  | perform i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    refine AgreeInv.performEffect (w := { w with effects := w.effects.eraseIdx i }) ?_ ?_ hb.keys hok e
    · exact hsame _ rfl rfl rfl
    · exact hrows.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
  | answer i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, hr, rfl⟩ := hn
    have hrm : r ∈ w.requests := List.mem_of_getElem? hr
    refine AgreeInv.answer ?_ ?_ r (fun k v hkv => ra_request_held hra hL r hrm k v hkv)
    · exact hsame _ rfl rfl rfl
    · exact hra.of_chats rfl rfl
  | fail i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    exact hsame _ rfl rfl rfl
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      refine AgreeInv.feed ?_ x
      exact hsame _ rfl rfl rfl
    · cases hn
  | fire i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨t, _, rfl⟩ := hn
    exact hsame _ rfl rfl rfl
  | push i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, hp, rfl⟩ := hn
    have hpm : p ∈ w.pushes := List.mem_of_getElem? hp
    obtain ⟨c0, h0, htr⟩ := hb.pushes p hpm
    have hne : ∀ q ∈ w.pushes, q ≠ p → q ∈ w.pushes.eraseIdx i := fun q hq hqp => ct_mem_eraseIdx_of_ne hq hp hqp
    refine h.update p.key ?_ rfl (fun q hq hqk => hne q hq (fun he => hqk (he ▸ rfl))) (fun a ha => Or.inl ha)
      (fun c hc hck => ?_) (fun v hr => ?_)
    · intro c; exact (CtChat.frame_applyPush p).key c
    · have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
      subst hc0
      refine ⟨(agree_applyPush (W := { w with pushes := w.pushes.eraseIdx i }) (h.mem c hc) (hok c hc) htr
          (hb.events c hc).1 (fun q hq _ hqp => hne q hq hqp) (fun q hq _ => hq)).1,
        fun hcl => (agree_applyPush (W := { w with pushes := w.pushes.eraseIdx i }) (h.mem c hc) (hok c hc) htr
          (hb.events c hc).1 (fun q hq _ hqp => hne q hq hqp) (fun q hq _ => hq)).2 (h.srv c hc ?_)⟩
      exact srvClaimed_of (applyPush_readAll c p) (applyPush_cleared c p) hcl
    · refine ReadRec.update' rfl hr ?_ ?_ ?_ ?_
      · intro c; exact (CtChat.frame_applyPush p).key c
      · intro c; exact applyPush_grow c p
      · intro c hcl; exact (applyPush_cleared c p).trans hcl
      · intro c; exact Or.inl (applyPush_readAll c p)
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i hid
        cases hn
        have hid' : id ∈ c0.pendingReads := List.contains_iff_mem.mp hid
        refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
        · intro c; rfl
        · have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
          subst hc0
          exact ⟨(agree_ack (seq := w.seq) (h.mem c hc) (hb.pending c hc) (hb.server c hc).1 hid'
              (fun q hq _ => hq)).1,
            fun hcl => (agree_ack (seq := w.seq) (h.mem c hc) (hb.pending c hc) (hb.server c hc).1 hid'
              (fun q hq _ => hq)).2 (h.srv c hc hcl)⟩
        · refine ReadRec.update' rfl hr ?_ ?_ ?_ ?_
          · intro c; rfl
          · intro c i hi; exact ⟨i.touch, by simp [CtChat.withIndex, CtChat.touch, hi], CounterIndex.ver_touch i⟩
          · intro c hcl; exact hcl
          · intro c; exact Or.inl rfl
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
        · cases hn; exact h.feed _
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
          refine AgreeInv.feed ?_ _
          exact hsame _ rfl rfl rfl
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.event k id .member d _ (fun s y hy => by simp [hy])
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.event k id .seen d _ (fun s y hy => List.mem_erase_of_ne hy)
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.event k id .deleted d _ (fun s y hy => List.mem_erase_of_ne hy)
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i i hi
        split at hn
        · cases hn
          refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
          · intro c; rfl
          · have hc0 : c = c0 := CounterWorld.chatOf_unique hb.keys hc hck h0
            subst hc0
            exact ⟨(agree_readLocal (W := w) (id := id) (h.mem c hc) hi (hok c hc i hi) (fun q hq _ => hq)
                (fun q hq _ => hq)).1,
              fun hcl => (agree_readLocal (W := w) (id := id) (h.mem c hc) hi (hok c hc i hi) (fun q hq _ => hq)
                (fun q hq _ => hq)).2 (h.srv c hc hcl)⟩
          · refine ReadRec.update' rfl hr ?_ ?_ ?_ ?_
            · intro c; rfl
            · intro c; exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_setMember i _ _)
            · intro c hcl; exact hcl
            · intro c; exact Or.inl rfl
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c0, h0, rfl⟩ := hn
    refine h.update k ?_ rfl (fun q hq _ => hq) (fun a ha => Or.inl ha) (fun c hc hck => ?_) (fun v hr => ?_)
    · intro c; rfl
    · refine ⟨fun i' hi' x hx _ => ?_, fun hcl i' hi' x hk hne hs => ?_⟩
      · simp only [Option.some.injEq] at hi'
        subst hi'
        cases hci : c.index with
        | none =>
          simp only [hci] at hx
          rw [CounterIndex.resetFrom_members_nil] at hx; cases hx
        | some i =>
          simp only [hci] at hx
          rw [CounterIndex.zeroed_members] at hx; cases hx
      · -- claimed after: a read-all is stored, so the key was cleared and the zero changed nothing
        have hcl' : (c.cleared && c.index == some (match c.index with
            | some i => i.zeroed
            | none => CounterIndex.resetFrom 0 0 0 false [])) = true := by
          rcases hcl with hcl | hcl
          · cases hcl
          · exact hcl
        simp only [Bool.and_eq_true, beq_iff_eq] at hcl'
        obtain ⟨hc1, hci⟩ := hcl'
        have hsv := h.srv c hc (Or.inr hc1)
        simp only [Option.some.injEq] at hi'
        subst hi'
        exact hsv _ hci x hk (fun he => hne (exempt_mono_id (c := c) rfl (fun h => h) (fun h => h)
          (fun q hq _ _ => Or.inl hq) he)) hs
    · -- the record's clause: an effective zero moves the floor above its version
      refine ReadRec.zeroStep rfl hr (fun c => rfl) (fun c => ⟨_, rfl, rfl, fun j hj => ?_⟩)
      simp only [hj]
      unfold CounterIndex.zeroed
      split
      · rename_i hz
        left
        refine ⟨rfl, ?_⟩
        simp [hj]
      · right
        exact CounterIndex.resetFrom_ver_gt _ _ _ _ _
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn
      refine AgreeInv.feed ?_ _
      exact hsame _ rfl rfl rfl
    · cases hn
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.feed _
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c0, h0, rfl⟩ := hn
    have hso := hb.server c0 (CounterWorld.chatOf_mem h0).1
    refine h.writePage k c0.server c0.top w.seq (fun c hc hck _ => ?_) (fun id hid => (hso.2 id hid).2)
    rw [CounterWorld.chatOf_unique hb.keys hc hck h0]
    exact snap_now w hso w.seq
  | reset k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.resetKey hb k
  | lose i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, hp, rfl⟩ := hn
    have hne : ∀ q ∈ w.pushes, q ≠ p → q ∈ w.pushes.eraseIdx i := fun q hq hqp => ct_mem_eraseIdx_of_ne hq hp hqp
    refine h.update p.key ?_ rfl (fun q hq hqk => hne q hq (fun he => hqk (he ▸ rfl))) (fun a ha => Or.inl ha)
      (fun c hc hck => ?_) (fun v hr => ?_)
    · intro c; rfl
    · have hexm : ∀ id, w.exempt c id → CounterWorld.exempt
          ({ w with pushes := w.pushes.eraseIdx i }.update p.key fun c => { c with excused := excuseAll c.excused [p.id] })
          { c with excused := excuseAll c.excused [p.id] } id := fun id he =>
        exempt_mono_id (c := c) rfl (fun h => mem_excuseAll h) (fun h => h) (fun q hq hqk hqi => by
          by_cases hqp : q = p
          · right; subst hqp; rw [← hqi]; exact mem_excuseAll_ids (List.mem_singleton_self _)
          · left; exact hne q hq hqp) he
      exact ⟨(h.mem c hc).keep rfl (fun i' hi' => ⟨i', hi', fun _ h => h⟩) hexm,
        fun hcl => (h.srv c hc hcl).keep rfl (fun i' hi' => ⟨i', hi', fun _ h => h, fun _ h => h⟩) hexm⟩
    · exact ReadRec.update' rfl hr (fun c => rfl) (fun c i hi => ⟨i, hi, Nat.le_refl _⟩) (fun c hcl => hcl)
        (fun c => Or.inl rfl)

theorem AgreeInv.afterMain {w : CounterWorld} (h : AgreeInv w) (hb : CtBase w) (main : World) (c : Choice) :
    AgreeInv (w.afterMain main c) := by
  have hkill : AgreeInv w.killed := h.of_chats rfl (fun q hq => hq) (fun a ha => by cases ha)
  have hlaunch : ∀ W : CounterWorld, AgreeInv W → AgreeInv W.launched := fun W hW => by
    unfold CounterWorld.launched; dsimp only
    have h0 : AgreeInv { W with core := some Counters.initial } := hW.of_chats rfl (fun q hq => hq) (fun a ha => ha)
    split
    · exact h0
    · exact h0.feed _
  unfold CounterWorld.afterMain
  split
  · exact hkill
  · split
    · exact hlaunch w h
    · exact h
  · split
    · split
      · exact h.resetListed hb _
      · exact h
    · exact h
  · split
    · split
      · exact hlaunch _ (h.resetListed hb _)
      · exact h
    · exact h
  · exact h

/-- Agreement's step: every move of the combined world keeps it, the rows' invariant before it given. -/
theorem agree_step {w w' : UWorld} (hr : UReachable w) (hrows : RowsInv w.ct) (h : AgreeInv w.ct) (hs : UStep w w') :
    AgreeInv w'.ct := by
  have hb := ctBase_always hr
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, _, rfl⟩ := hc
    exact (h.afterMain hb _ _).of_chats rfl (fun q hq => hq) (fun a ha => ha)
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    exact (h.next hrows hb (ctRA_always hr) (ctLInv_always hr) (uInv_always hr).chats hct0).of_chats rfl
      (fun q hq => hq) (fun a ha => ha)

theorem initial_agree {chats : List CtChat} (hc : ∀ c ∈ chats, c.Initial) : AgreeInv { chats } :=
  ⟨fun c h i hi => (by rw [(hc c h).2.2.1] at hi; cases hi),
    fun c h _ i hi => (by rw [(hc c h).2.2.1] at hi; cases hi), fun a ha => (by cases ha)⟩

/-- The rows and agreement, by one induction: the rows' answer reads agreement before it, agreement's commits read the
rows'. -/
theorem ct_rows_agree_always {w : UWorld} (h : UReachable w) : RowsInv w.ct ∧ AgreeInv w.ct := by
  induction h with
  | initial _ _ _ _ _ chats _ _ _ _ hc => exact ⟨initial_rows hc, initial_agree hc⟩
  | fresh _ _ _ _ _ _ chats _ _ _ _ hc => exact ⟨initial_rows hc, initial_agree hc⟩
  | step hr hs ih => exact ⟨rows_step hr ih.2.agreeOk ih.1 hs, agree_step hr ih.1 ih.2 hs⟩

/-- D4 in every reachable world: every recorded answer is the server's at its answer, and where its commit would write
its snapshot is the server's on every id but the exempt ones. -/
theorem ctRows_always {w : UWorld} (h : UReachable w) : w.ct.RowsOk :=
  (ct_rows_agree_always h).1.rowsOk (ctBase_always h)

theorem ctAgree_always {w : UWorld} (h : UReachable w) : w.ct.AgreeOk := (ct_rows_agree_always h).2.agreeOk

/-- The counters agree with the server outside their exceptions: in every reachable world, while no read-all is
stored, every id a key's index knows and that is not exempt (excused, in flight, read locally) is a member exactly when
the server counts it. -/
theorem counters_agree_always {w : UWorld} (h : UReachable w) : ∀ c ∈ w.ct.chats, ∀ i, c.index = some i →
    c.readAll = none → ∀ id, i.known id = true → ¬ w.ct.exempt c id → (id ∈ i.members ↔ id ∈ c.server) :=
  ctAgree_always h

end Model

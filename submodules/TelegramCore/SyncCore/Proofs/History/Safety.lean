import Proofs.History.Confirm

/-!
History's safety (M5 Task 3, Review Focus 1 and 2): every reachable world agrees with the server outside its holes and
unverified ids (`history_agrees_always`). The host's commit is guarded by what it observed itself (its page records:
`closeOk`), so the theorem holds whatever the machine plans: a page sent before a gap writes nothing (H-d), unless on a
chat that does not confirm its range ends below the store's next id when it was answered (`staleCloseOk`: its ids are
then unverified, every record's `StaleOk` justifying the close); a close is justified by its page (`window_down`,
`window_up`, `window_around`) and, on a confirming chat, by its confirmation.
-/

namespace Model

open SyncCore SyncCore.History

/-! ### Lookups -/

theorem store_setStore_same (w : HistoryWorld) (p : Nat) (s : HStore) : (w.setStore p s).store p = s := by
  simp [HistoryWorld.store, HistoryWorld.setStore]

theorem find_filter_ne : ∀ (l : List (Nat × HStore)) {p q : Nat}, q ≠ p →
    (l.filter (·.1 != p)).find? (·.1 == q) = l.find? (·.1 == q)
  | [], _, _, _ => rfl
  | x :: rest, p, q, h => by
    by_cases hx : x.1 = p
    · have hq : (x.1 == q) = false := by simp; omega
      simp [hx, find_filter_ne rest h, show (p == q) = false by simp; omega]
    · simp only [List.filter_cons, show (x.1 != p) = true by simpa using hx, ite_true, List.find?_cons]
      split <;> simp [find_filter_ne rest h]

theorem store_setStore_other (w : HistoryWorld) {p q : Nat} (s : HStore) (h : q ≠ p) :
    (w.setStore p s).store q = w.store q := by
  simp only [HistoryWorld.store, HistoryWorld.setStore, List.find?_cons]
  have : (p == q) = false := by simpa using Ne.symm h
  rw [this]
  rw [find_filter_ne w.stores h]

theorem store_setStore (w : HistoryWorld) (p q : Nat) (s : HStore) :
    (w.setStore p s).store q = if q = p then s else w.store q := by
  by_cases h : q = p
  · subst h; simp [store_setStore_same]
  · simp [h, store_setStore_other w s h]

theorem serverIds_setStore (w : HistoryWorld) (p q : Nat) (s : HStore) :
    (w.setStore p s).serverIds q = w.serverIds q := rfl

theorem chat?_mem {w : HistoryWorld} {p : Nat} {c : HChat} (h : w.chat? p = some c) : c ∈ w.chats ∧ c.peer = p := by
  simp only [HistoryWorld.chat?] at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem find_peer : ∀ {l : List HChat}, (l.map (·.peer)).Nodup → ∀ {c : HChat}, c ∈ l →
    l.find? (·.peer == c.peer) = some c
  | [], _, _, hc => by cases hc
  | d :: rest, hn, c, hc => by
    simp only [List.map_cons, List.nodup_cons] at hn
    rcases List.mem_cons.mp hc with rfl | hc
    · simp
    · have hne : d.peer ≠ c.peer := fun h => hn.1 (h ▸ List.mem_map_of_mem hc)
      simp only [List.find?_cons, show (d.peer == c.peer) = false by simpa using hne]
      exact find_peer hn.2 hc

theorem chat?_of_mem {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {c : HChat} (hc : c ∈ w.chats) :
    w.chat? c.peer = some c := find_peer hn hc

theorem serverIds_of_mem {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {c : HChat} (hc : c ∈ w.chats) :
    w.serverIds c.peer = c.server := by
  simp [HistoryWorld.serverIds, chat?_of_mem hn hc]

theorem inHole_subtract (holes : List (Nat × Nat)) (a b i : Nat) :
    (∃ h ∈ subtractRange holes a b, h.1 ≤ i ∧ i ≤ h.2) ↔ (∃ h ∈ holes, h.1 ≤ i ∧ i ≤ h.2) ∧ ¬ (a ≤ i ∧ i ≤ b) := by
  simp only [subtractRange, List.mem_flatMap]
  constructor
  · rintro ⟨h, ⟨g, hg, hh⟩, hi1, hi2⟩
    split at hh
    · rename_i hd
      simp at hh; subst hh
      refine ⟨⟨h, hg, hi1, hi2⟩, ?_⟩
      simp only [Bool.or_eq_true, decide_eq_true_eq] at hd
      omega
    · rename_i hd
      simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hd
      simp only [List.mem_append] at hh
      rcases hh with hh | hh
      · split at hh
        · simp at hh; subst hh; simp at hi1 hi2; exact ⟨⟨g, hg, hi1, by omega⟩, by omega⟩
        · cases hh
      · split at hh
        · simp at hh; subst hh; simp at hi1 hi2; exact ⟨⟨g, hg, by omega, hi2⟩, by omega⟩
        · cases hh
  · rintro ⟨⟨g, hg, hi1, hi2⟩, hn⟩
    by_cases hd : g.2 < a ∨ b < g.1
    · exact ⟨g, ⟨g, hg, by simp [hd]⟩, hi1, hi2⟩
    · have hd' : (decide (g.2 < a) || decide (b < g.1)) = false := by simp; omega
      by_cases hia : i < a
      · exact ⟨(g.1, a - 1), ⟨g, hg, by simp [hd', show g.1 < a by omega]⟩, by simp; omega, by simp; omega⟩
      · exact ⟨(b + 1, g.2), ⟨g, hg, by simp [hd', show b < g.2 by omega]⟩, by simp; omega, by simp; omega⟩

/-! ### The invariant -/

def HStore.hole (s : HStore) (i : Nat) : Prop := ∃ h ∈ s.holes, h.1 ≤ i ∧ i ≤ h.2

theorem inHole_iff (s : HStore) (i : Nat) : s.inHole i = true ↔ s.hole i := by
  simp [HStore.inHole, HStore.hole, List.any_eq_true]

/-- `HistoryAgrees.b` as a proposition: outside its holes, its unverified ids and the ids its channel's difference still
owes, a chat's store has exactly the server's. -/
def HAgrees (w : HistoryWorld) : Prop :=
  ∀ c ∈ w.chats, ∀ i, ¬ (w.store c.peer).hole i → i ∉ (w.store c.peer).unverified → i ∉ (w.store c.peer).behind →
    (i ∈ c.server ↔ i ∈ (w.store c.peer).stored)

/-- What a page record (sent under the current gaps) keeps true of the world. -/
structure RecOk (w : HistoryWorld) (r : PageRec) : Prop where
  ids : ∀ i ∈ r.ids, i ∈ w.serverIds r.entry.key.peer ∨ (r.entry.key.peer, i) ∈ w.deleted
  window : safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
    ∀ i ∈ w.serverIds r.entry.key.peer, inRange r.justified i = true →
      i ∈ r.ids ∨ i ∈ (w.store r.entry.key.peer).stored ∨ i ∈ (w.store r.entry.key.peer).behind
  cands : ∀ cs, r.cands = some cs → ∀ i ∈ (w.store r.entry.key.peer).stored,
    i ∉ w.serverIds r.entry.key.peer → i ∉ (w.store r.entry.key.peer).unverified → inRange r.justified i = true → i ∈ cs
  gone : ∀ g, r.gone = some g → ∀ i ∈ g, i ∉ w.serverIds r.entry.key.peer ∧ i < w.nextId
  batch : ∀ g, r.gone = some g → ∀ i ∈ r.batch, i ∉ w.serverIds r.entry.key.peer →
    i ∈ (w.store r.entry.key.peer).stored → i ∉ (w.store r.entry.key.peer).unverified → i ∈ g
  /-- What its confirmation found the server still has stays there unless deleted (M5b's revalidation settles it). -/
  found : ∀ f, r.found = some f → ∀ i ∈ f, i ∈ w.serverIds r.entry.key.peer ∨ (r.entry.key.peer, i) ∈ w.deleted

/-- What every page record keeps true, across gaps too (the stale commit's, `staleCloseOk`): its ids are below its `next`,
and every server id below its `next` that its page justifies is in the page or the store. An id the server dropped in a
gap since only leaves the server; an id made since is at or above `next`. -/
structure StaleOk (w : HistoryWorld) (r : PageRec) : Prop where
  ids : ∀ i ∈ r.ids, i < r.next
  next : r.next ≤ w.nextId
  window : safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
    ∀ i ∈ w.serverIds r.entry.key.peer, i < r.next → inRange r.justified i = true →
      i ∈ r.ids ∨ i ∈ (w.store r.entry.key.peer).stored

/-- A step that only adds ids at or above the next id, drops server ids, and keeps every stored id still on the server
keeps a record's `StaleOk`. -/
theorem StaleOk.mono {w w' : HistoryWorld} {r : PageRec} (h : StaleOk w r) (hn : w.nextId ≤ w'.nextId)
    (hsrv : ∀ i ∈ w'.serverIds r.entry.key.peer, i < r.next → i ∈ w.serverIds r.entry.key.peer)
    (hst : ∀ i ∈ w'.serverIds r.entry.key.peer, i ∈ (w.store r.entry.key.peer).stored →
      i ∈ (w'.store r.entry.key.peer).stored) : StaleOk w' r where
  ids := h.ids
  next := Nat.le_trans h.next hn
  window := fun h1 h2 i hi hlt hin => (h.window h1 h2 i (hsrv i hi hlt) hlt hin).imp id (hst i hi)

structure HInv (w : HistoryWorld) : Prop where
  nodup : (w.chats.map (·.peer)).Nodup
  nextPos : 0 < w.nextId
  sorted : ∀ c ∈ w.chats, c.server.Pairwise (· < ·)
  pos : ∀ c ∈ w.chats, ∀ i ∈ c.server, 0 < i
  fresh : ∀ c ∈ w.chats, ∀ i ∈ c.server, i < w.nextId
  storedFresh : ∀ p, ∀ i ∈ (w.store p).stored, i < w.nextId
  deletedOff : ∀ p i, (p, i) ∈ w.deleted → i ∉ w.serverIds p ∧ i ∉ (w.store p).stored ∧ i < w.nextId
  agrees : HAgrees w
  ghosts : ∀ c ∈ w.chats, c.reconciles = false → ∀ i ∈ (w.store c.peer).stored, i ∉ c.server →
    i ∈ (w.store c.peer).unverified
  records : ∀ r ∈ w.answered, r.gaps = w.gaps → RecOk w r
  stale : ∀ r ∈ w.answered, StaleOk w r

/-- A step that leaves the chats, the stores, the deletions, the gaps and the records keeps the invariant. -/
theorem HInv.congr {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps)
    (ha : w'.answered = w.answered) : HInv w' := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  have hrec : ∀ r, RecOk w r → RecOk w' r := fun r h =>
    { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
      window := fun h1 h2 i hi' hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' hin
      cands := fun cs hcs i hi' hns hu hin => by
        rw [hst] at hi' hu; rw [hsv] at hns; exact h.cands cs hcs i hi' hns hu hin
      gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
      batch := fun g hg' i hi' hns hsi hu => by
        rw [hsv] at hns; rw [hst] at hsi hu; exact h.batch g hg' i hi' hns hsi hu
      found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }
  have hstale : ∀ r, StaleOk w r → StaleOk w' r := fun r h =>
    { ids := h.ids, next := by rw [hn]; exact h.next
      window := fun h1 h2 i hi' hlt hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' hlt hin }
  exact { nodup := hc ▸ hi.nodup, nextPos := hn ▸ hi.nextPos, sorted := hc ▸ hi.sorted, pos := hc ▸ hi.pos, fresh := by rw [hc, hn]; exact hi.fresh,
          storedFresh := fun p i h => by rw [hst] at h; rw [hn]; exact hi.storedFresh p i h,
          deletedOff := fun p i h => by rw [hd] at h; rw [hsv, hst, hn]; exact hi.deletedOff p i h,
          agrees := fun c hcm i h1 h2 => by rw [hc] at hcm; rw [hst] at h1 h2 ⊢; exact hi.agrees c hcm i h1 h2,
          ghosts := fun c hcm hr i h1 h2 => by rw [hc] at hcm; rw [hst] at h1 ⊢; exact hi.ghosts c hcm hr i h1 h2,
          records := fun r hr hgr => by rw [ha] at hr; rw [hg] at hgr; exact hrec r (hi.records r hr hgr)
          stale := fun r hr => by rw [ha] at hr; exact hstale r (hi.stale r hr) }

theorem hFeed_fields (w : HistoryWorld) (x : History.Input Token) :
    (w.feed x).chats = w.chats ∧ (w.feed x).nextId = w.nextId ∧ (w.feed x).stores = w.stores ∧
      (w.feed x).deleted = w.deleted ∧ (w.feed x).gaps = w.gaps ∧ (w.feed x).answered = w.answered := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem HInv.feed {w : HistoryWorld} (hi : HInv w) (x : History.Input Token) : HInv (w.feed x) := by
  obtain ⟨h1, h2, h3, h4, h5, h6⟩ := hFeed_fields w x
  exact hi.congr h1 h2 h3 h4 h5 h6

/-- A chat's lookup after a peer-preserving update of the chats. -/
theorem chat?_map {w : HistoryWorld} {g : HChat → HChat} (hg : ∀ d, (g d).peer = d.peer) (q : Nat) :
    ({ w with chats := w.chats.map g } : HistoryWorld).chat? q = (w.chat? q).map g := by
  simp only [HistoryWorld.chat?, List.find?_map]
  congr 1
  congr 1
  funext d
  simp [hg]

theorem nodup_map {l : List HChat} {g : HChat → HChat} (hg : ∀ d, (g d).peer = d.peer) (h : (l.map (·.peer)).Nodup) :
    ((l.map g).map (·.peer)).Nodup := by
  rw [List.map_map]
  have : ((·.peer) ∘ g) = (·.peer : HChat → Nat) := by funext d; simp [hg]
  rw [this]; exact h

/-! ### The steps that change the records or the stores -/

/-- A record's facts read only the chats, the stores, the deletions and the next id. -/
theorem RecOk.transfer {w w' : HistoryWorld} {r : PageRec} (h : RecOk w r) (hc : w'.chats = w.chats)
    (hn : w'.nextId = w.nextId) (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted) : RecOk w' r := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  exact { ids := fun i hi' => by rw [hsv, hd]; exact h.ids i hi'
          window := fun h1 h2 i hi' hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' hin
          cands := fun cs hcs i hi' hns hu hin => by
            rw [hst] at hi' hu; rw [hsv] at hns; exact h.cands cs hcs i hi' hns hu hin
          gone := fun g hg' i hi' => by rw [hsv, hn]; exact h.gone g hg' i hi'
          batch := fun g hg' i hi' hns hsi hu => by
            rw [hsv] at hns; rw [hst] at hsi hu; exact h.batch g hg' i hi' hns hsi hu
          found := fun f hf i hi' => by rw [hsv, hd]; exact h.found f hf i hi' }

theorem StaleOk.transfer {w w' : HistoryWorld} {r : PageRec} (h : StaleOk w r) (hc : w'.chats = w.chats)
    (hn : w'.nextId = w.nextId) (hs : w'.stores = w.stores) : StaleOk w' r := by
  have hst : ∀ p, w'.store p = w.store p := fun p => by simp [HistoryWorld.store, hs]
  have hsv : ∀ p, w'.serverIds p = w.serverIds p := fun p => by simp [HistoryWorld.serverIds, HistoryWorld.chat?, hc]
  exact { ids := h.ids, next := by rw [hn]; exact h.next
          window := fun h1 h2 i hi' hlt hin => by rw [hsv] at hi'; rw [hst]; exact h.window h1 h2 i hi' hlt hin }

theorem pageOf_sub {S : List Nat} {d : Direction} {b : Bounds} {i : Nat} (h : i ∈ pageOf S d b) : i ∈ S := by
  unfold pageOf at h
  split at h
  · split at h
    · exact (List.mem_filter.mp (List.mem_of_mem_take h)).1
    · exact (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_reverse.mp h)))).1
  · rcases List.mem_append.mp h with h | h
    · exact (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_reverse.mp h)))).1
    · exact (List.mem_filter.mp (List.mem_of_mem_take h)).1

theorem HInv.serverIds {w : HistoryWorld} (hi : HInv w) (p : Nat) :
    (w.serverIds p).Pairwise (· < ·) ∧ ∀ i ∈ w.serverIds p, 0 < i ∧ i < w.nextId := by
  unfold HistoryWorld.serverIds
  cases hc : w.chat? p with
  | none => simp
  | some c =>
    have hm := (chat?_mem hc).1
    exact ⟨hi.sorted c hm, fun i h => ⟨hi.pos c hm i h, hi.fresh c hm i h⟩⟩

/-- A fresh page holds every server id of what it justifies. -/
theorem HInv.freshWindow {w : HistoryWorld} (hi : HInv w) (r : PageRec)
    (hids : r.ids = pageOf (w.serverIds r.entry.key.peer) r.entry.direction r.b)
    (htot : r.total = serverTotal (w.serverIds r.entry.key.peer))
    (hoff : r.offset = serverOffset (w.serverIds r.entry.key.peer) r.entry.direction) :
    safeShape r.entry = true → r.b = bounds r.entry.direction r.entry.count →
      ∀ i ∈ w.serverIds r.entry.key.peer, inRange r.justified i = true → i ∈ r.ids := by
    intro hs hb i hiS hin
    obtain ⟨hsort, hpos⟩ := hi.serverIds r.entry.key.peer
    simp only [safeShape, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hs
    obtain ⟨⟨himp, hcount⟩, hdir⟩ := hs
    unfold PageRec.justified at hin
    rw [hids, hb] at hin ⊢
    generalize hd : r.entry.direction = d at hdir hin hoff ⊢
    cases d with
    | around a =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hdir
      rw [htot, hoff] at hin
      simp only [serverTotal, serverOffset] at hin
      simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
      exact window_around hsort r.entry hd himp hdir.1 hdir.2 i hiS hin.1 hin.2
    | range start finish =>
      rw [closedBy_range_counts r.entry _ _ r.total r.offset none none hd] at hin
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hdir
      obtain ⟨h1, hdir⟩ := hdir
      simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
      split at hdir
      · rename_i hle
        exact window_up hsort h1 hle (by simpa using hdir) hcount r.entry hd himp i hiS hin.1 hin.2
      · rename_i hgt
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hdir
        obtain ⟨rfl, htop⟩ := hdir
        exact window_down hsort (fun j hj => (hpos j hj).1) (by omega) htop hcount r.entry hd himp i hiS hin.1 hin.2

/-- A fresh page: what it holds is the server's, and it holds every server id of what it justifies. -/
theorem HInv.freshRecord {w : HistoryWorld} (hi : HInv w) (r : PageRec)
    (hids : r.ids = pageOf (w.serverIds r.entry.key.peer) r.entry.direction r.b)
    (htot : r.total = serverTotal (w.serverIds r.entry.key.peer))
    (hoff : r.offset = serverOffset (w.serverIds r.entry.key.peer) r.entry.direction)
    (hc : r.cands = none) (hg : r.gone = none) (hf : r.found = none) : RecOk w r where
  ids := fun i h => Or.inl (pageOf_sub (hids ▸ h))
  window := fun hs hb i hiS hin => Or.inl (hi.freshWindow r hids htot hoff hs hb i hiS hin)
  cands := by intro cs h; rw [hc] at h; cases h
  gone := by intro g h; rw [hg] at h; cases h
  batch := by intro g h; rw [hg] at h; cases h
  found := by intro f h; rw [hf] at h; cases h

theorem record?_mem {w : HistoryWorld} {t : Token} {r : PageRec} (h : w.record? t = some r) :
    r ∈ w.answered ∧ r.token = t := by
  simp only [HistoryWorld.record?] at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem setRecord_mem {w : HistoryWorld} {r' q : PageRec} (h : q ∈ (w.setRecord r').answered) :
    q = r' ∨ q ∈ w.answered := by
  simp only [HistoryWorld.setRecord, List.mem_map] at h
  obtain ⟨q0, hq0, rfl⟩ := h
  split
  · exact Or.inl rfl
  · exact Or.inr hq0

/-- A record's `StaleOk` reads only its ids, its `next`, its entry, its bounds and what it justifies. -/
theorem StaleOk.same {w : HistoryWorld} {r r' : PageRec} (h : StaleOk w r) (hids : r'.ids = r.ids)
    (hn : r'.next = r.next) (he : r'.entry = r.entry) (hb : r'.b = r.b) (hj : r'.justified = r.justified) :
    StaleOk w r' where
  ids := by rw [hids, hn]; exact h.ids
  next := by rw [hn]; exact h.next
  window := by rw [hids, hn, he, hb, hj]; exact h.window

/-- Replacing a record keeps the invariant when the new one holds. -/
theorem HInv.setRecord {w : HistoryWorld} (hi : HInv w) (r' : PageRec) (hstale : StaleOk w r')
    (hok : r'.gaps = w.gaps → RecOk w r') : HInv (w.setRecord r') := by
  have base : HInv { w with answered := w.answered } := hi.congr rfl rfl rfl rfl rfl rfl
  refine { base with records := fun q hq hg => ?_, stale := fun q hq => ?_ }
  · rcases setRecord_mem hq with rfl | hq
    · exact (hok hg).transfer rfl rfl rfl rfl
    · exact (hi.records q hq hg).transfer rfl rfl rfl rfl
  · rcases setRecord_mem hq with rfl | hq
    · exact hstale.transfer rfl rfl rfl
    · exact (hi.stale q hq).transfer rfl rfl rfl

/-- Dropping records keeps the invariant. -/
theorem HInv.dropRecords {w w' : HistoryWorld} (hi : HInv w) (hc : w'.chats = w.chats) (hn : w'.nextId = w.nextId)
    (hs : w'.stores = w.stores) (hd : w'.deleted = w.deleted) (hg : w'.gaps = w.gaps)
    (ha : ∀ r ∈ w'.answered, r ∈ w.answered) : HInv w' := by
  have base : HInv { w' with answered := w.answered } := hi.congr hc hn hs hd hg rfl
  refine { base with records := fun r hr hgr => ?_, stale := fun r hr => ?_ }
  · exact (hi.records r (ha r hr) (hg ▸ hgr)).transfer hc hn hs hd
  · exact (hi.stale r (ha r hr)).transfer hc hn hs

/-- The commit of a page sent under the current gaps. -/
theorem HInv.commitNow {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps)
    (closed : Nat × Nat) {w' : HistoryWorld}
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : ∀ q ∈ w'.answered, q ∈ w.answered ∧ q.token ≠ r.token)
    (hstores : w'.stores = (w.setStore r.entry.key.peer
      (commitStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.gone.getD []) (w.closeOk r closed) closed)).stores) :
    HInv w' := by
  have ok := hi.records r hrm hgap
  generalize hp : r.entry.key.peer = p at hstores
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hgone : ∀ i ∈ r.gone.getD [], i ∉ w.serverIds p ∧ i < w.nextId := by
    intro i hi'
    cases hg : r.gone with
    | none => rw [hg] at hi'; simp at hi'
    | some g => rw [hg] at hi'; simp at hi'; rw [← hp]; exact ok.gone g hg i hi'
  have hpage : ∀ i ∈ r.ids, (p, i) ∉ w.deleted → i ∈ w.serverIds p := by
    intro i h hd; rcases ok.ids i h with h | h
    · rw [← hp]; exact h
    · rw [hp] at h; exact absurd h hd
  have hst : ∀ q, w'.store q = if q = p then commitStore (w.store p)
      (r.ids.filter fun i => !w.deleted.contains (p, i)) (r.gone.getD []) (w.closeOk r closed) closed
      else w.store q := by
    intro q
    have : w'.store q = (w.setStore p (commitStore (w.store p) (r.ids.filter fun i => !w.deleted.contains (p, i))
        (r.gone.getD []) (w.closeOk r closed) closed)).store q := by simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w p q _
  have hother : ∀ q, q ≠ p → w'.store q = w.store q := fun q h => by rw [hst]; simp [h]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = p <;> simp [h, commitStore]
  have hstm : ∀ i, i ∈ (w'.store p).stored ↔
      (i ∈ (w.store p).stored ∧ i ∉ r.gone.getD []) ∨ (i ∈ r.ids ∧ i ∉ (w.store p).stored ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [commitStore, List.mem_filter]
  have hst_in : ∀ i, i ∈ (w.store p).stored → i ∉ r.gone.getD [] → i ∈ (w'.store p).stored :=
    fun i h1 h2 => (hstm i).mpr (Or.inl ⟨h1, h2⟩)
  have hst_page : ∀ i, i ∈ r.ids → (p, i) ∉ w.deleted → i ∉ r.gone.getD [] → i ∈ (w'.store p).stored := by
    intro i h1 h2 h3
    by_cases h : i ∈ (w.store p).stored
    · exact hst_in i h h3
    · exact (hstm i).mpr (Or.inr ⟨h1, h, h2⟩)
  have hst_out : ∀ i, i ∈ (w'.store p).stored → (i ∈ (w.store p).stored ∧ i ∉ r.gone.getD []) ∨ i ∈ w.serverIds p := by
    intro i h
    rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
    · exact Or.inl h
    · exact Or.inr (hpage i h1 h2)
  have hunvP : ∀ q i, i ∈ (w'.store q).unverified ↔ i ∈ (w.store q).unverified ∧ (q = p → i ∉ r.gone.getD []) := by
    intro q i; rw [hst]; by_cases hq : q = p
    · subst hq; simp [commitStore, List.mem_filter]
    · simp [hq]
  have hholeP : ∀ i, (w'.store p).hole i ↔ (w.store p).hole i ∧
      ¬ (w.closeOk r closed = true ∧ closed.1 ≤ i ∧ i ≤ closed.2) := by
    intro i; rw [hst]; simp only [ite_true, commitStore, HStore.hole]
    split
    · rename_i hok; rw [inHole_subtract]; simp [hok]
    · rename_i hok; simp [hok]
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → (i ∈ (w.store q).stored ∧ (q = p → i ∉ r.gone.getD [])) ∨
      (q = p ∧ i ∈ w.serverIds p) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; rcases hst_out i h with h | h
      · exact Or.inl ⟨h.1, fun _ => h.2⟩
      · exact Or.inr ⟨rfl, h⟩
    · rw [hother q hq] at h; exact Or.inl ⟨h, fun h' => absurd h' hq⟩
  refine { nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with ⟨h, _⟩ | ⟨rfl, h⟩
    · exact hi.storedFresh q i h
    · exact ((hi.serverIds _).2 i h).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with ⟨hm, _⟩ | ⟨rfl, hm⟩
    · exact h2 hm
    · exact h1 hm
  · intro c hc i hh hu hbh
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hbP] at hbh
    by_cases hgi : c.peer = p ∧ i ∈ r.gone.getD []
    · -- what its confirmation found gone: off the server, and no longer stored
      obtain ⟨hq, hg⟩ := hgi
      rw [← hcs, hq]
      have hns := (hgone i hg).1
      refine ⟨fun h => absurd h hns, fun hs => ?_⟩
      rcases hst_out i hs with h | h
      · exact absurd hg h.2
      · exact absurd h hns
    have hu : i ∉ (w.store c.peer).unverified := fun h => hu ((hunvP _ i).mpr ⟨h, fun hq hg => hgi ⟨hq, hg⟩⟩)
    by_cases hq : c.peer = p
    · rw [hq] at hh hu hbh ⊢
      rw [hholeP] at hh
      rw [← hcs, hq]
      have hagree : ¬ (w.store p).hole i → (i ∈ w.serverIds p ↔ i ∈ (w.store p).stored) := fun h0 => by
        have := hi.agrees c hc i (by rw [hq]; exact h0) (by rw [hq]; exact hu) (by rw [hq]; exact hbh)
        rw [← hcs, hq] at this; exact this
      constructor
      · intro hs
        by_cases h0 : (w.store p).hole i
        · -- inside a hole the guarded close opened: the page justifies the range, so the page or the store has it
          have hok : w.closeOk r closed = true ∧ closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hn =>
            hh ⟨h0, hn⟩
          obtain ⟨hk, hc1, hc2⟩ := hok
          simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hk
          obtain ⟨⟨⟨⟨⟨hsafe, hb⟩, hj1⟩, hj2⟩, _⟩, _⟩ := hk
          have hin : inRange r.justified i = true := by simp [inRange]; omega
          have hgo := fun h' => (hgone i h').1 hs
          rcases ok.window hsafe hb i (by rw [hp]; exact hs) hin with h' | h' | h'
          · exact hst_page i h' (fun hd => (hi.deletedOff p i hd).1 hs) hgo
          · rw [hp] at h'; exact hst_in i h' hgo
          · rw [hp] at h'; exact absurd h' hbh
        · exact hst_in i ((hagree h0).mp hs) (fun h' => (hgone i h').1 hs)
      · intro hs
        rcases hst_out i hs with ⟨hs, hng⟩ | hs
        · by_cases h0 : (w.store p).hole i
          · have hok : w.closeOk r closed = true ∧ closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hn =>
              hh ⟨h0, hn⟩
            obtain ⟨hk, hc1, hc2⟩ := hok
            refine Classical.byContradiction fun hns => ?_
            simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hk
            obtain ⟨⟨⟨⟨⟨hsafe, hb⟩, hj1⟩, hj2⟩, hrec⟩, _⟩ := hk
            have hin : inRange r.justified i = true := by simp [inRange]; omega
            have hcr : w.reconciles p = c.reconciles := by
              simp [HistoryWorld.reconciles, ← hq, chat?_of_mem hi.nodup hc]
            cases hrc : c.reconciles with
            | false =>
              exact hu (by have := hi.ghosts c hc hrc i (by rw [hq]; exact hs) (by rw [← hcs, hq]; exact hns)
                           rw [hq] at this; exact this)
            | true =>
              rw [hp, hcr, hrc] at hrec
              simp only [Bool.not_true, Bool.false_or] at hrec
              cases hcs' : r.cands with
              | none => rw [hcs'] at hrec; simp at hrec
              | some cs =>
                rw [hcs'] at hrec
                simp only [List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true', Bool.and_eq_true,
                  Option.isSome_iff_exists] at hrec
                have hic := ok.cands cs hcs' i (by rw [hp]; exact hs) (by rw [hp]; exact hns) (by rw [hp]; exact hu) hin
                rcases hrec i hic with h' | ⟨hb', g, hg⟩
                · simp [inRange] at h'; omega
                · have := ok.batch g hg i (by simpa using hb') (by rw [hp]; exact hns) (by rw [hp]; exact hs)
                    (by rw [hp]; exact hu)
                  rw [hg] at hng; exact hng this
          · exact (hagree h0).mpr hs
        · exact hs
    · rw [hother c.peer hq] at hh ⊢
      rw [← hcs]
      have := hi.agrees c hc i hh hu hbh
      rw [← hcs] at this; exact this
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rcases hstoredQ c.peer i hs with ⟨hs, hng⟩ | ⟨hq, hs⟩
    · exact (hunvP _ i).mpr ⟨hi.ghosts c hc hr i hs hns, hng⟩
    · rw [← hq, hcs] at hs; exact absurd hs hns
  · intro q hq hgq
    obtain ⟨hqm, hqt⟩ := hans q hq
    rw [hgaps] at hgq
    have okq := hi.records q hqm hgq
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact okq.ids i h
    · intro h1 h2 i h hin
      rw [hsv] at h
      rcases okq.window h1 h2 i h hin with h' | h' | h'
      · exact Or.inl h'
      · right; left
        by_cases hpq : q.entry.key.peer = p
        · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
        · rw [hother _ hpq]; exact h'
      · right; right; rw [hbP]; exact h'
    · intro cs hcs i h hns hu hin
      rw [hsv] at hns
      rcases hstoredQ _ i h with ⟨h, hng⟩ | ⟨hpq, h⟩
      · exact okq.cands cs hcs i h hns (fun h' => hu ((hunvP _ i).mpr ⟨h', hng⟩)) hin
      · rw [← hpq] at h; exact absurd h hns
    · intro g hg i h; rw [hsv, hnext]; exact okq.gone g hg i h
    · intro g hg i hb hns hs hu
      rw [hsv] at hns
      rcases hstoredQ _ i hs with ⟨h, hng⟩ | ⟨hpq, h⟩
      · exact okq.batch g hg i hb hns h (fun h' => hu ((hunvP _ i).mpr ⟨h', hng⟩))
      · rw [← hpq] at h; exact absurd h hns
    · intro f hf i h; rw [hsv, hdel]; exact okq.found f hf i h
  · intro q hq
    obtain ⟨hqm, _⟩ := hans q hq
    refine (hi.stale q hqm).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h) ?_
    intro i h h'
    rw [hsv] at h
    by_cases hpq : q.entry.key.peer = p
    · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
    · rw [hother _ hpq]; exact h'

/-- The commit of a page sent before a gap, on a chat that does not confirm (`staleCloseOk`): its ids not deleted since
are stored and every id it holds is unverified, so a gap's ghost it carries is excused (the channel's `invalidatedPts`);
its range closes, which its `StaleOk` justifies for every server id below its `next`, and the range ends below that. -/
theorem HInv.commitStale {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered)
    (closed : Nat × Nat) (hok : w.staleCloseOk r closed = true) {w' : HistoryWorld}
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : ∀ q ∈ w'.answered, q ∈ w.answered)
    (hstores : w'.stores = (w.setStore r.entry.key.peer
      (staleStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) closed)).stores) :
    HInv w' := by
  have ok := hi.stale r hrm
  simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at hok
  obtain ⟨⟨⟨⟨⟨⟨hrc, hsafe⟩, hb⟩, hj1⟩, hj2⟩, hc12⟩, hnx⟩ := hok
  generalize hp : r.entry.key.peer = p at hstores hrc
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hst : ∀ q, w'.store q = if q = p then staleStore (w.store p)
      (r.ids.filter fun i => !w.deleted.contains (p, i)) (r.ids.filter fun i => !w.deleted.contains (p, i)) closed
      else w.store q := by
    intro q
    have : w'.store q = (w.setStore p (staleStore (w.store p) (r.ids.filter fun i => !w.deleted.contains (p, i))
        (r.ids.filter fun i => !w.deleted.contains (p, i)) closed)).store q := by simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w p q _
  have hother : ∀ q, q ≠ p → w'.store q = w.store q := fun q h => by rw [hst]; simp [h]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = p <;> simp [h, staleStore]
  have hstm : ∀ i, i ∈ (w'.store p).stored ↔ i ∈ (w.store p).stored ∨
      (i ∈ r.ids ∧ i ∉ (w.store p).stored ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [staleStore, List.mem_filter]
  have hunvP : ∀ i, i ∈ (w'.store p).unverified ↔ i ∈ (w.store p).unverified ∨ (i ∈ r.ids ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [staleStore, List.mem_filter]
  have hholeP : ∀ i, (w'.store p).hole i ↔ (w.store p).hole i ∧ ¬ (closed.1 ≤ i ∧ i ≤ closed.2) := by
    intro i; rw [hst]; simp only [ite_true, staleStore, HStore.hole]; rw [inHole_subtract]
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → i ∈ (w.store q).stored ∨ (q = p ∧ i ∈ r.ids ∧ (p, i) ∉ w.deleted) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
      · exact Or.inl h
      · exact Or.inr ⟨rfl, h1, h2⟩
    · rw [hother q hq] at h; exact Or.inl h
  have hgrow : ∀ q i, i ∈ (w.store q).stored → i ∈ (w'.store q).stored := by
    intro q i h
    by_cases hq : q = p
    · subst hq; exact (hstm i).mpr (Or.inl h)
    · rw [hother q hq]; exact h
  have hunvQ : ∀ q i, i ∉ (w'.store q).unverified → i ∉ (w.store q).unverified ∧
      (q = p → ¬ (i ∈ r.ids ∧ (p, i) ∉ w.deleted)) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; exact ⟨fun h' => h ((hunvP i).mpr (Or.inl h')), fun _ h' => h ((hunvP i).mpr (Or.inr h'))⟩
    · rw [hother q hq] at h; exact ⟨h, fun h' => absurd h' hq⟩
  refine { nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with h | ⟨_, h, _⟩
    · exact hi.storedFresh q i h
    · exact Nat.lt_of_lt_of_le (ok.ids i h) ok.next
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with hm | ⟨rfl, _, hd⟩
    · exact h2 hm
    · exact hd h
  · intro c hc i hh hu hbh
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hbP] at hbh
    by_cases hq : c.peer = p
    · rw [hq] at hh hu hbh ⊢
      rw [hholeP] at hh
      obtain ⟨hu0, hui⟩ := hunvQ p i hu
      have hui := hui rfl
      have hcr : c.reconciles = false := by
        have : w.reconciles p = c.reconciles := by simp [HistoryWorld.reconciles, ← hq, chat?_of_mem hi.nodup hc]
        rw [← this]; exact hrc
      rw [← hcs, hq]
      constructor
      · intro hs
        by_cases h0 : (w.store p).hole i
        · have hcl : closed.1 ≤ i ∧ i ≤ closed.2 := Classical.byContradiction fun hn => hh ⟨h0, hn⟩
          have hin : inRange r.justified i = true := by simp [inRange]; omega
          rcases ok.window hsafe hb i (by rw [hp]; exact hs) (by omega) hin with h' | h'
          · exact absurd ⟨h', fun hd => (hi.deletedOff p i hd).1 hs⟩ hui
          · rw [hp] at h'; exact hgrow p i h'
        · have := hi.agrees c hc i (by rw [hq]; exact h0) (by rw [hq]; exact hu0) (by rw [hq]; exact hbh)
          rw [← hcs, hq] at this
          exact hgrow p i (this.mp hs)
      · intro hs
        rcases (hstm i).mp hs with hs | ⟨h1, _, h3⟩
        · refine Classical.byContradiction fun hns => ?_
          have := hi.ghosts c hc hcr i (by rw [hq]; exact hs) (by rw [← hcs, hq]; exact hns)
          rw [hq] at this; exact hu0 this
        · exact absurd ⟨h1, h3⟩ hui
    · rw [hother c.peer hq] at hh hu ⊢
      rw [← hcs]
      have := hi.agrees c hc i hh hu hbh
      rw [← hcs] at this; exact this
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    by_cases hq : c.peer = p
    · rw [hq] at hs ⊢
      rw [hunvP]
      rcases (hstm i).mp hs with hs | ⟨h1, _, h3⟩
      · left; have := hi.ghosts c hc hr i (by rw [hq]; exact hs) hns; rw [hq] at this; exact this
      · exact Or.inr ⟨h1, h3⟩
    · rw [hother c.peer hq] at hs ⊢; exact hi.ghosts c hc hr i hs hns
  · intro q hq hgq
    have hqm := hans q hq
    rw [hgaps] at hgq
    have okq := hi.records q hqm hgq
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact okq.ids i h
    · intro h1 h2 i h hin
      rw [hsv] at h
      exact (okq.window h1 h2 i h hin).imp id (Or.imp (hgrow _ i) (fun h' => by rw [hbP]; exact h'))
    · intro cs hcs i h hns hu hin
      rw [hsv] at hns
      obtain ⟨hu0, hui⟩ := hunvQ _ i hu
      rcases hstoredQ _ i h with h | ⟨hpq, h, h3⟩
      · exact okq.cands cs hcs i h hns hu0 hin
      · exact absurd ⟨h, h3⟩ (hui hpq)
    · intro g hg i h; rw [hsv, hnext]; exact okq.gone g hg i h
    · intro g hg i hb' hns hs hu
      rw [hsv] at hns
      obtain ⟨hu0, hui⟩ := hunvQ _ i hu
      rcases hstoredQ _ i hs with h | ⟨hpq, h, h3⟩
      · exact okq.batch g hg i hb' hns h hu0
      · exact absurd ⟨h, h3⟩ (hui hpq)
    · intro f hf i h; rw [hsv, hdel]; exact okq.found f hf i h
  · intro q hq
    exact (hi.stale q (hans q hq)).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h)
      (fun i _ h' => hgrow _ i h')

/-- A revalidation's commit (M5b), sent under the current gaps: its page's ids not deleted since are stored, what its
confirmation found gone is deleted, and the ids it vouches for leave the unverified: the page's, the gone, and the ones its
confirmation found the server still has (not deleted since, still stored). No hole changes. -/
theorem HInv.commitValidate {w : HistoryWorld} (hi : HInv w) {r : PageRec} (hrm : r ∈ w.answered)
    (hgap : r.gaps = w.gaps) {w' : HistoryWorld}
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : ∀ q ∈ w'.answered, q ∈ w.answered)
    (hstores : w'.stores = (w.setStore r.entry.key.peer
      (validateStore (w.store r.entry.key.peer) (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
        (r.gone.getD []) ((r.found.getD []).filter fun i => !w.deleted.contains (r.entry.key.peer, i) &&
          (w.store r.entry.key.peer).stored.contains i && !(r.gone.getD []).contains i))).stores) :
    HInv w' := by
  have ok := hi.records r hrm hgap
  generalize hp : r.entry.key.peer = p at hstores
  generalize hG : r.gone.getD [] = G at hstores
  generalize hF : r.found.getD [] = F at hstores
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hgone : ∀ i ∈ G, i ∉ w.serverIds p ∧ i < w.nextId := by
    intro i hi'
    rw [← hG] at hi'
    cases hg : r.gone with
    | none => rw [hg] at hi'; simp at hi'
    | some g => rw [hg] at hi'; simp at hi'; rw [← hp]; exact ok.gone g hg i hi'
  have hfound : ∀ i ∈ F, (p, i) ∉ w.deleted → i ∈ w.serverIds p := by
    intro i hi' hd
    rw [← hF] at hi'
    cases hf : r.found with
    | none => rw [hf] at hi'; simp at hi'
    | some f =>
      rw [hf] at hi'; simp at hi'
      rcases ok.found f hf i hi' with h | h
      · rw [← hp]; exact h
      · rw [hp] at h; exact absurd h hd
  have hpage : ∀ i ∈ r.ids, (p, i) ∉ w.deleted → i ∈ w.serverIds p := by
    intro i h hd; rcases ok.ids i h with h | h
    · rw [← hp]; exact h
    · rw [hp] at h; exact absurd h hd
  have hst : ∀ q, w'.store q = if q = p then validateStore (w.store p)
      (r.ids.filter fun i => !w.deleted.contains (p, i)) G
      (F.filter fun i => !w.deleted.contains (p, i) && (w.store p).stored.contains i && !G.contains i)
      else w.store q := by
    intro q
    have : w'.store q = (w.setStore p (validateStore (w.store p) (r.ids.filter fun i => !w.deleted.contains (p, i)) G
        (F.filter fun i => !w.deleted.contains (p, i) && (w.store p).stored.contains i && !G.contains i))).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w p q _
  have hother : ∀ q, q ≠ p → w'.store q = w.store q := fun q h => by rw [hst]; simp [h]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = p <;> simp [h, validateStore]
  have hstm : ∀ i, i ∈ (w'.store p).stored ↔
      (i ∈ (w.store p).stored ∧ i ∉ G) ∨ (i ∈ r.ids ∧ i ∉ (w.store p).stored ∧ (p, i) ∉ w.deleted) := by
    intro i; rw [hst]; simp [validateStore, List.mem_filter]
  have hunvP : ∀ i, i ∈ (w'.store p).unverified ↔ i ∈ (w.store p).unverified ∧
      ¬ (i ∈ r.ids ∧ (p, i) ∉ w.deleted) ∧ ¬ (i ∈ F ∧ (p, i) ∉ w.deleted ∧ i ∈ (w.store p).stored ∧ i ∉ G) ∧
      i ∉ G := by
    intro i; rw [hst]
    by_cases a : i ∈ r.ids <;> by_cases d : (p, i) ∈ w.deleted <;> by_cases f : i ∈ F <;>
      by_cases st : i ∈ (w.store p).stored <;> by_cases g : i ∈ G <;> simp [validateStore, List.mem_filter, a, d, f, st, g]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by
    intro q i; simp only [HStore.hole, hholes]
  have hst_in : ∀ i, i ∈ (w.store p).stored → i ∉ G → i ∈ (w'.store p).stored :=
    fun i h1 h2 => (hstm i).mpr (Or.inl ⟨h1, h2⟩)
  have hst_page : ∀ i, i ∈ r.ids → (p, i) ∉ w.deleted → i ∉ G → i ∈ (w'.store p).stored := by
    intro i h1 h2 h3
    by_cases h : i ∈ (w.store p).stored
    · exact hst_in i h h3
    · exact (hstm i).mpr (Or.inr ⟨h1, h, h2⟩)
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → (i ∈ (w.store q).stored ∧ (q = p → i ∉ G)) ∨
      (q = p ∧ i ∈ w.serverIds p) := by
    intro q i h
    by_cases hq : q = p
    · subst hq; rcases (hstm i).mp h with h | ⟨h1, _, h2⟩
      · exact Or.inl ⟨h.1, fun _ => h.2⟩
      · exact Or.inr ⟨rfl, hpage i h1 h2⟩
    · rw [hother q hq] at h; exact Or.inl ⟨h, fun h' => absurd h' hq⟩
  -- A stored id off the server that is now verified was verified before.
  have hunvQ : ∀ q i, i ∈ (w'.store q).stored → i ∉ w.serverIds q → i ∉ (w'.store q).unverified →
      i ∈ (w.store q).stored ∧ i ∉ (w.store q).unverified := by
    intro q i hs hns hu
    by_cases hq : q = p
    · subst hq
      rcases hstoredQ q i hs with ⟨hs, hng⟩ | ⟨_, h⟩
      · refine ⟨hs, fun hu0 => hu ((hunvP i).mpr ⟨hu0, fun h => hns (hpage i h.1 h.2), fun h => hns (hfound i h.1 h.2.1),
          hng rfl⟩)⟩
      · exact absurd h hns
    · rw [hother q hq] at hs hu; exact ⟨hs, hu⟩
  refine { nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with ⟨h, _⟩ | ⟨rfl, h⟩
    · exact hi.storedFresh q i h
    · exact ((hi.serverIds _).2 i h).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with ⟨hm, _⟩ | ⟨rfl, hm⟩
    · exact h2 hm
    · exact h1 hm
  · intro c hc i hh hu hbh
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hhole] at hh
    rw [hbP] at hbh
    by_cases hq : c.peer = p
    · rw [hq] at hh hu hbh ⊢
      rw [← hcs, hq]
      by_cases hu0 : i ∈ (w.store p).unverified
      · have hout := fun h1 h2 h3 => hu ((hunvP i).mpr ⟨hu0, h1, h2, h3⟩)
        by_cases hgi : i ∈ G
        · have hns := (hgone i hgi).1
          refine ⟨fun h => absurd h hns, fun hs => ?_⟩
          rcases (hstm i).mp hs with h | ⟨h1, _, h2⟩
          · exact absurd hgi h.2
          · exact hpage i h1 h2
        · by_cases hpi : i ∈ r.ids ∧ (p, i) ∉ w.deleted
          · exact ⟨fun _ => hst_page i hpi.1 hpi.2 hgi, fun _ => hpage i hpi.1 hpi.2⟩
          · have hfi : i ∈ F ∧ (p, i) ∉ w.deleted ∧ i ∈ (w.store p).stored ∧ i ∉ G :=
              Classical.byContradiction fun hn => hout hpi hn hgi
            exact ⟨fun _ => hst_in i hfi.2.2.1 hgi, fun _ => hfound i hfi.1 hfi.2.1⟩
      · have hagree := hi.agrees c hc i (by rw [hq]; exact hh) (by rw [hq]; exact hu0) (by rw [hq]; exact hbh)
        rw [← hcs, hq] at hagree
        constructor
        · intro hs; exact hst_in i (hagree.mp hs) (fun hg => (hgone i hg).1 hs)
        · intro hs
          rcases (hstm i).mp hs with h | ⟨h1, _, h2⟩
          · exact hagree.mpr h.1
          · exact hpage i h1 h2
    · rw [hother c.peer hq] at hu ⊢
      rw [← hcs]
      have := hi.agrees c hc i hh hu hbh
      rw [← hcs] at this; exact this
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    refine Classical.byContradiction fun hu => ?_
    obtain ⟨h1, h2⟩ := hunvQ c.peer i hs (by rw [hcs]; exact hns) hu
    exact h2 (hi.ghosts c hc hr i h1 hns)
  · intro q hq hgq
    have hqm := hans q hq
    rw [hgaps] at hgq
    have okq := hi.records q hqm hgq
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact okq.ids i h
    · intro h1 h2 i h hin
      rw [hsv] at h
      rcases okq.window h1 h2 i h hin with h' | h' | h'
      · exact Or.inl h'
      · right; left
        by_cases hpq : q.entry.key.peer = p
        · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
        · rw [hother _ hpq]; exact h'
      · right; right; rw [hbP]; exact h'
    · intro cs hcs i h hns hu hin
      rw [hsv] at hns
      obtain ⟨h, hu⟩ := hunvQ _ i h hns hu
      exact okq.cands cs hcs i h hns hu hin
    · intro g hg i h; rw [hsv, hnext]; exact okq.gone g hg i h
    · intro g hg i hb hns hs hu
      rw [hsv] at hns
      obtain ⟨h, hu⟩ := hunvQ _ i hs hns hu
      exact okq.batch g hg i hb hns h hu
    · intro f hf i h; rw [hsv, hdel]; exact okq.found f hf i h
  · intro q hq
    refine (hi.stale q (hans q hq)).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h) ?_
    intro i h h'
    rw [hsv] at h
    by_cases hpq : q.entry.key.peer = p
    · rw [hpq] at h h' ⊢; exact hst_in i h' (fun hg => (hgone i hg).1 h)
    · rw [hother _ hpq]; exact h'

theorem HInv.perform {w : HistoryWorld} (hi : HInv w) (e : History.Effect Token) : HInv (w.performEffect e) := by
  cases e with
  | send t entry b => exact hi.congr rfl rfl rfl rfl rfl rfl
  | startTimer t ms => exact hi.congr rfl rfl rfl rfl rfl rfl
  | cancel t => exact hi.congr rfl rfl rfl rfl rfl rfl
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have h1 := hi.setRecord { r with cands := some ((w.store r.entry.key.peer).stored.filter fun i => inRange r.justified i && !r.ids.contains i) } ((hi.stale r hrm).same rfl rfl rfl rfl rfl) (by
        intro hg
        have ok := hi.records r hrm hg
        refine { ids := ok.ids, window := ok.window, cands := ?_, gone := ok.gone, batch := ok.batch, found := ok.found }
        intro cs hcs i his hns hin
        simp only [Option.some.injEq] at hcs; subst hcs
        dsimp only at his hns hin ⊢
        simp only [PageRec.justified] at hin ⊢
        have hnot : i ∉ r.ids := fun hm => (ok.ids i hm).elim hns (fun h => (hi.deletedOff _ _ h).2.1 his)
        simp [List.mem_filter, his, hin, hnot])
      exact h1.congr rfl rfl rfl rfl rfl rfl
    · exact hi.congr rfl rfl rfl rfl rfl rfl
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have h1 := hi.setRecord { r with batch, gone := none } ((hi.stale r hrm).same rfl rfl rfl rfl rfl) (by
        intro hg
        have ok := hi.records r hrm hg
        exact { ids := ok.ids, window := ok.window, cands := ok.cands,
                gone := (fun g hg' => by cases hg'), batch := (fun g hg' => by cases hg'), found := ok.found })
      exact h1.congr rfl rfl rfl rfl rfl rfl
    · exact hi.congr rfl rfl rfl rfl rfl rfl
  | commit t plan =>
    simp only [HistoryWorld.performEffect, HistoryWorld.commit]
    split
    · exact hi.congr rfl rfl rfl rfl rfl rfl
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      split
      · split
        · exact hi.dropRecords rfl rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1)
        · rename_i hg
          exact hi.commitValidate hrm (by simpa using hg) rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1) rfl
      split
      · split
        · rename_i hok
          exact hi.commitStale hrm plan.closed hok rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1) rfl
        · exact hi.dropRecords rfl rfl rfl rfl rfl (fun q hq => (List.mem_filter.mp hq).1)
      · rename_i hg
        exact hi.commitNow hrm (by simpa using hg) plan.closed rfl rfl rfl rfl
          (fun q hq => ⟨(List.mem_filter.mp hq).1, by simpa using (List.mem_filter.mp hq).2⟩) rfl

theorem chat_unique {w : HistoryWorld} (hn : (w.chats.map (·.peer)).Nodup) {p : Nat} {c d : HChat}
    (hc : w.chat? p = some c) (hd : d ∈ w.chats) (hdp : d.peer = p) : d = c := by
  have := chat?_of_mem hn hd
  rw [hdp, hc] at this
  exact (Option.some.inj this).symm

/-- The chats after a new message in `peer`'s chat (`c`, its chat). -/
def newMsgChat (c : HChat) (peer id : Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := c.server ++ [id] } else d

/-- A new message: the chat's server and store gain the fresh id (and the anchor may move). -/
theorem HInv.newMessage {w w' : HistoryWorld} (hi : HInv w) {peer : Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1) {sy : Option Nat}
    (hstores : w'.stores = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [w.nextId], synced := sy }).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let g := newMsgChat c peer w.nextId
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, newMsgChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∨ (q = peer ∧ i = w.nextId) := by
    intro q i
    have hg' : ∀ d, (newMsgChat c peer w.nextId d).peer = d.peer := hg
    have hch : w'.chat? q = (w.chat? q).map g := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg']
    simp only [HistoryWorld.serverIds, hch]
    by_cases hq : q = peer
    · subst hq; rw [hc]; simp [g, newMsgChat, hcp]
    · cases hcq : w.chat? q with
      | none => simp [hq]
      | some d =>
        have hdp := (chat?_mem hcq).2
        have : (d.peer == peer) = false := by simp; omega
        simp [g, newMsgChat, this, hq]
  have hst : ∀ q, w'.store q = if q = peer then { s with stored := s.stored ++ [w.nextId], synced := sy } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [w.nextId], synced := sy }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hstm : ∀ q i, i ∈ (w'.store q).stored ↔ i ∈ (w.store q).stored ∨ (q = peer ∧ i = w.nextId) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s]
    · simp [hq]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hunv : ∀ q, (w'.store q).unverified = (w.store q).unverified := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, newMsgChat]; split <;> rfl⟩
  have hfresh := fun p i (h : i ∈ w.serverIds p) => ((hi.serverIds p).2 i h).2
  refine { nodup := hnd, nextPos := by omega, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat]
    split
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      refine List.pairwise_append.mpr ⟨hi.sorted d hd, by simp, ?_⟩
      intro a ha b hb; simp at hb; subst hb; exact hi.fresh d hd a ha
    · exact hi.sorted d hd
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · exact hi.pos d hd i h'
      · simp at h'; subst h'; exact hi.nextPos
    · exact hi.pos d hd i hi'
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    rw [hnext]
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · have := hi.fresh d hd i h'; omega
      · simp at h'; omega
    · have := hi.fresh d hd i hi'; omega
  · intro q i h
    rw [hnext]
    rcases (hstm q i).mp h with h | ⟨_, rfl⟩
    · have := hi.storedFresh q i h; omega
    · omega
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨fun hm => ?_, fun hm => ?_, by rw [hnext]; omega⟩
    · rcases (hsrv q i).mp hm with hm | ⟨_, rfl⟩
      · exact h1 hm
      · omega
    · rcases (hstm q i).mp hm with hm | ⟨_, rfl⟩
      · exact h2 hm
      · omega
  · intro c' h i hh hu hbh
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstm, hpd]
    rw [hpd] at hh hu hbh
    rw [hhole] at hh; rw [hunv] at hu; rw [hbP] at hbh
    have := hi.agrees d hd i hh hu hbh
    rw [← serverIds_of_mem hi.nodup hd] at this
    constructor
    · rintro (h' | h')
      · exact Or.inl (this.mp h')
      · exact Or.inr h'
    · rintro (h' | h')
      · exact Or.inl (this.mpr h')
      · exact Or.inr h'
  · intro c' h hr i hi' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstm] at hi'
    rw [hpd, hunv]
    rcases hi' with hi' | hi'
    · have := hi.ghosts d hd (hrd ▸ hr) i hi' (by rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns (Or.inl hm))
      exact this
    · exact absurd (Or.inr hi') hns
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    rotate_left 5
    · intro f hf i h
      rcases ok.found f hf i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
    · intro i h
      rcases ok.ids i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
    · intro h1 h2 i h hin
      rcases (hsrv _ i).mp h with h | h
      · rcases ok.window h1 h2 i h hin with h | h | h
        · exact Or.inl h
        · exact Or.inr (Or.inl ((hstm _ i).mpr (Or.inl h)))
        · exact Or.inr (Or.inr (by rw [hbP]; exact h))
      · exact Or.inr (Or.inl ((hstm _ i).mpr (Or.inr h)))
    · intro cs hcs i h hns hu hin
      rw [hunv] at hu
      rcases (hstm _ i).mp h with h | h
      · exact ok.cands cs hcs i h (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) hu hin
      · exact absurd ((hsrv _ i).mpr (Or.inr h)) hns
    · intro g' hg' i h
      obtain ⟨h1, h2⟩ := ok.gone g' hg' i h
      refine ⟨fun hm => ?_, by rw [hnext]; omega⟩
      rcases (hsrv _ i).mp hm with hm | ⟨_, rfl⟩
      · exact h1 hm
      · omega
    · intro g' hg' i hb hns hst' hu
      rw [hunv] at hu
      rcases (hstm _ i).mp hst' with h | h
      · exact ok.batch g' hg' i hb (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) h hu
      · exact absurd ((hsrv _ i).mpr (Or.inr h)) hns
  · intro r hr
    rw [hans] at hr
    have ok := hi.stale r hr
    refine ok.mono (by rw [hnext]; omega) (fun i h hlt => ?_) (fun i _ h => (hstm _ i).mpr (Or.inl h))
    rcases (hsrv _ i).mp h with h | ⟨_, rfl⟩
    · exact h
    · have := ok.next; omega

/-- The chats after a delivered deletion of `id` in `peer`'s chat. -/
def delChat (peer id : Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := d.server.filter (· != id) } else d

/-- A delivered deletion: the chat's server and store lose the id, and the store records it. -/
theorem HInv.delete {w w' : HistoryWorld} (hi : HInv w) {peer id : Nat} (hid : id ∈ w.serverIds peer)
    (hchats : w'.chats = w.chats.map (delChat peer id)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer { w.store peer with stored := (w.store peer).stored.filter (· != id), unverified := (w.store peer).unverified.filter (· != id) }).stores)
    (hdel : w'.deleted = (peer, id) :: w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) :
    HInv w' := by
  let g := delChat peer id
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, delChat]; split <;> rfl
  have hg' : ∀ d, (delChat peer id d).peer = d.peer := hg
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i = id) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map g := by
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
        simp [g, delChat, this, List.mem_filter]
      · have : (d.peer == peer) = false := by simp; omega
        simp [g, delChat, this, hq]
  have hst : ∀ q, w'.store q = if q = peer then { s with stored := s.stored.filter (· != id), unverified := s.unverified.filter (· != id) } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with stored := (w.store peer).stored.filter (· != id), unverified := (w.store peer).unverified.filter (· != id) }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hstm : ∀ q i, i ∈ (w'.store q).stored ↔ i ∈ (w.store q).stored ∧ ¬ (q = peer ∧ i = id) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s, List.mem_filter]
    · simp [hq]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := by
    intro q; rw [hst]; split
    · rename_i h; subst h; rfl
    · rfl
  have hunvM : ∀ q i, i ∈ (w'.store q).unverified ↔ i ∈ (w.store q).unverified ∧ ¬ (q = peer ∧ i = id) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s, List.mem_filter]
    · simp [hq]
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, delChat]; split <;> rfl⟩
  have hsub : ∀ c' ∈ w'.chats, ∀ i ∈ c'.server, ∃ d ∈ w.chats, i ∈ d.server := by
    intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [delChat] at hi'
    split at hi'
    · exact ⟨d, hd, (List.mem_filter.mp hi').1⟩
    · exact ⟨d, hd, hi'⟩
  refine { nodup := hnd, nextPos := hnext ▸ hi.nextPos, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [delChat]
    split
    · exact (hi.sorted d hd).filter _
    · exact hi.sorted d hd
  · intro c' h i hi'; obtain ⟨d, hd, h'⟩ := hsub c' h i hi'; exact hi.pos d hd i h'
  · intro c' h i hi'; obtain ⟨d, hd, h'⟩ := hsub c' h i hi'; rw [hnext]; exact hi.fresh d hd i h'
  · intro q i h; rw [hnext]; exact hi.storedFresh q i ((hstm q i).mp h).1
  · intro q i h
    rw [hdel] at h
    rcases List.mem_cons.mp h with h | h
    · simp only [Prod.mk.injEq] at h; obtain ⟨rfl, rfl⟩ := h
      exact ⟨fun hm => ((hsrv q i).mp hm).2 ⟨rfl, rfl⟩, fun hm => ((hstm q i).mp hm).2 ⟨rfl, rfl⟩,
        by rw [hnext]; exact ((hi.serverIds q).2 i hid).2⟩
    · obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
      exact ⟨fun hm => h1 ((hsrv q i).mp hm).1, fun hm => h2 ((hstm q i).mp hm).1, by rw [hnext]; exact h3⟩
  · intro c' h i hh hu hbh
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstm, hpd]
    rw [hpd] at hh hu hbh
    rw [hhole] at hh; rw [hbP] at hbh
    by_cases hx : d.peer = peer ∧ i = id
    · exact ⟨fun h => absurd hx h.2, fun h => absurd hx h.2⟩
    have hu : i ∉ (w.store d.peer).unverified := fun h => hu ((hunvM _ i).mpr ⟨h, hx⟩)
    have := hi.agrees d hd i hh hu hbh
    rw [← serverIds_of_mem hi.nodup hd] at this
    exact and_congr_left' this
  · intro c' h hr i hi' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstm] at hi'
    rw [hpd, hunvM]
    exact ⟨hi.ghosts d hd (hrd ▸ hr) i hi'.1 (by
      rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns ⟨hm, hi'.2⟩), hi'.2⟩
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    rotate_left 5
    · intro f hf i h
      rcases ok.found f hf i h with h | h
      · by_cases hx : r.entry.key.peer = peer ∧ i = id
        · obtain ⟨hp, rfl⟩ := hx; right; rw [hdel, hp]; exact List.mem_cons_self
        · exact Or.inl ((hsrv _ i).mpr ⟨h, hx⟩)
      · exact Or.inr (by rw [hdel]; exact List.mem_cons_of_mem _ h)
    · intro i h
      rcases ok.ids i h with h | h
      · by_cases hx : r.entry.key.peer = peer ∧ i = id
        · obtain ⟨hp, rfl⟩ := hx; right; rw [hdel, hp]; exact List.mem_cons_self
        · exact Or.inl ((hsrv _ i).mpr ⟨h, hx⟩)
      · exact Or.inr (by rw [hdel]; exact List.mem_cons_of_mem _ h)
    · intro h1 h2 i h hin
      obtain ⟨h, hx⟩ := (hsrv _ i).mp h
      rcases ok.window h1 h2 i h hin with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl ((hstm _ i).mpr ⟨h, hx⟩))
      · exact Or.inr (Or.inr (by rw [hbP]; exact h))
    · intro cs hcs i h hns hu hin
      obtain ⟨h, hx⟩ := (hstm _ i).mp h
      have hu : i ∉ (w.store r.entry.key.peer).unverified := fun h' => hu ((hunvM _ i).mpr ⟨h', hx⟩)
      exact ok.cands cs hcs i h (fun hm => hns ((hsrv _ i).mpr ⟨hm, hx⟩)) hu hin
    · intro g' hg' i h
      obtain ⟨h1, h2⟩ := ok.gone g' hg' i h
      exact ⟨fun hm => h1 ((hsrv _ i).mp hm).1, by rw [hnext]; exact h2⟩
    · intro g' hg' i hb hns hst' hu
      obtain ⟨h, hx⟩ := (hstm _ i).mp hst'
      have hu : i ∉ (w.store r.entry.key.peer).unverified := fun h' => hu ((hunvM _ i).mpr ⟨h', hx⟩)
      exact ok.batch g' hg' i hb (fun hm => hns ((hsrv _ i).mpr ⟨hm, hx⟩)) h hu
  · intro r hr
    rw [hans] at hr
    refine (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => ((hsrv _ i).mp h).1) ?_
    intro i h h'
    exact (hstm _ i).mpr ⟨h', ((hsrv _ i).mp h).2⟩

/-- Every page record and request carries the gaps when it was sent, never above the world's. -/
structure GapsOk (w : HistoryWorld) : Prop where
  records : ∀ r ∈ w.answered, r.gaps ≤ w.gaps
  requests : ∀ q ∈ w.requests, q.2.2.2 ≤ w.gaps

/-- The chats after a gap in `peer`'s chat that drops `drop`. -/
def gapChat (peer : Nat) (drop : List Nat) (d : HChat) : HChat :=
  if d.peer == peer then { d with server := d.server.filter (!drop.contains ·) } else d

/-- The store after a gap over `[lo, hi]`: the hole, and on a chat that does not confirm its stored ids there unverified. -/
def gapStore (s : HStore) (reconciles : Bool) (lo hi : Nat) : HStore := { s with holes := s.holes ++ [(lo, hi)], unverified := if reconciles then s.unverified else s.unverified ++ s.stored.filter fun i => lo ≤ i && i ≤ hi }

/-- A gap: the server drops ids in `[lo, hi]` the store does not hear of; the store gets a hole over it and, on a chat
that does not confirm, its stored ids there become unverified. Every record is from before it. -/
theorem HInv.gap {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) {peer lo hi' : Nat} {drop : List Nat}
    {c : HChat} (hc : w.chat? peer = some c) (hdrop : ∀ x ∈ drop, lo ≤ x ∧ x ≤ hi')
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer (gapStore (w.store peer) c.reconciles lo hi')).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered) :
    HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let g := gapChat peer drop
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, gapChat]; split <;> rfl
  have hg' : ∀ d, (gapChat peer drop d).peer = d.peer := hg
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = peer ∧ i ∈ drop) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map g := by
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
        simp [g, gapChat, this, List.mem_filter]
      · have : (d.peer == peer) = false := by simp; omega
        simp [g, gapChat, this, hq]
  have hst' : ∀ q, w'.store q = (w.setStore peer (gapStore (w.store peer) c.reconciles lo hi')).store q := by
    intro q; simp [HistoryWorld.store, hstores]
  have hstored : ∀ q, (w'.store q).stored = (w.store q).stored := by
    intro q; rw [hst', store_setStore]; split
    · rename_i h; subst h; simp [gapStore]
    · rfl
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i ∨ (q = peer ∧ lo ≤ i ∧ i ≤ hi') := by
    intro q i; rw [hst', store_setStore]; split
    · rename_i h; subst h; simp [HStore.hole, gapStore]
    · rename_i h; simp [h]
  have hunv : ∀ q i, i ∈ (w.store q).unverified → i ∈ (w'.store q).unverified := by
    intro q i h; rw [hst', store_setStore]; split
    · rename_i hq; subst hq; simp only [gapStore]; split <;> simp [h]
    · exact h
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst', store_setStore]; split
    · rename_i hq; subst hq; simp [gapStore]
    · rfl
  have hunvGap : c.reconciles = false → ∀ i ∈ (w.store peer).stored, lo ≤ i → i ≤ hi' →
      i ∈ (w'.store peer).unverified := by
    intro hr i h1 h2 h3; rw [hst', store_setStore_same]; simp only [gapStore, hr, Bool.false_eq_true, ite_false]
    simp [List.mem_filter, h1, h2, h3]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, gapChat]; split <;> rfl⟩
  have hsub : ∀ c' ∈ w'.chats, ∀ i ∈ c'.server, ∃ d ∈ w.chats, i ∈ d.server := by
    intro c' h i hi''
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat] at hi''
    split at hi''
    · exact ⟨d, hd, (List.mem_filter.mp hi'').1⟩
    · exact ⟨d, hd, hi''⟩
  refine { nodup := hnd, nextPos := hnext ▸ hi.nextPos, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat]
    split
    · exact (hi.sorted d hd).filter _
    · exact hi.sorted d hd
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; exact hi.pos d hd i h'
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; rw [hnext]; exact hi.fresh d hd i h'
  · intro q i h; rw [hnext]; rw [hstored] at h; exact hi.storedFresh q i h
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    exact ⟨fun hm => h1 ((hsrv q i).mp hm).1, by rw [hstored]; exact h2, by rw [hnext]; exact h3⟩
  · intro c' h i hh hu hbh
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstored, hpd]
    rw [hpd, hhole] at hh
    rw [hpd] at hu hbh
    rw [hbP] at hbh
    have hu0 : i ∉ (w.store d.peer).unverified := fun h' => hu (hunv _ i h')
    have := hi.agrees d hd i (fun h' => hh (Or.inl h')) hu0 hbh
    rw [← serverIds_of_mem hi.nodup hd] at this
    rw [← this]
    constructor
    · exact fun h' => h'.1
    · intro h'; refine ⟨h', fun ⟨hq, hx⟩ => hh (Or.inr ⟨hq, hdrop i hx⟩)⟩
  · intro c' h hr i hi'' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstored] at hi''
    rw [hpd]
    by_cases hx : d.peer = peer ∧ i ∈ drop
    · obtain ⟨hq, hx⟩ := hx
      have hdc : d = c := chat_unique hi.nodup hc hd hq
      subst hdc
      rw [hq]
      exact hunvGap (hrd ▸ hr) i (hq ▸ hi'') (hdrop i hx).1 (hdrop i hx).2
    · exact hunv _ i (hi.ghosts d hd (hrd ▸ hr) i hi'' (by
        rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns ⟨hm, hx⟩))
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · intro r hr
    rw [hans] at hr
    refine (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => ((hsrv _ i).mp h).1) ?_
    intro i _ h'
    rw [hstored]; exact h'

/-! ### The anchor (F-1): a channel that fell behind, other fills, its too-long answer -/

/-- The anchor's invariant: every id a channel's difference still owes is above the store's anchor and a real id, and the
anchor is below the next id. -/
structure SyncOk (w : HistoryWorld) : Prop where
  behind : ∀ p, ∀ b ∈ (w.store p).behind, (w.store p).synced.getD 0 < b ∧ b ≤ topId
  synced : ∀ p, (w.store p).synced.getD 0 < w.nextId

/-- A step that keeps every store's anchor and owed ids, and does not lower the next id, keeps `SyncOk`. -/
theorem SyncOk.keep {w w' : HistoryWorld} (h : SyncOk w)
    (hs : ∀ p, (w'.store p).synced = (w.store p).synced ∧ (w'.store p).behind = (w.store p).behind)
    (hn : w.nextId ≤ w'.nextId) : SyncOk w' where
  behind := fun p b hb => by rw [(hs p).1]; rw [(hs p).2] at hb; exact h.behind p b hb
  synced := fun p => by rw [(hs p).1]; exact Nat.lt_of_lt_of_le (h.synced p) hn

theorem setStore_keeps (w : HistoryWorld) (peer : Nat) (s : HStore)
    (hs : s.synced = (w.store peer).synced ∧ s.behind = (w.store peer).behind) (p : Nat) :
    ((w.setStore peer s).store p).synced = (w.store p).synced ∧
      ((w.setStore peer s).store p).behind = (w.store p).behind := by
  rw [store_setStore]; split
  · rename_i h; subst h; exact hs
  · exact ⟨rfl, rfl⟩

theorem keeps_of_stores {w w' : HistoryWorld} (peer : Nat) (s : HStore)
    (hs : s.synced = (w.store peer).synced ∧ s.behind = (w.store peer).behind) (h : w'.stores = (w.setStore peer s).stores)
    (p : Nat) : (w'.store p).synced = (w.store p).synced ∧ (w'.store p).behind = (w.store p).behind := by
  have : w'.store p = (w.setStore peer s).store p := by simp [HistoryWorld.store, h]
  rw [this]; exact setStore_keeps w peer s hs p

/-- A commit leaves the stores, or replaces one store by one with the same anchor and owed ids. -/
theorem commit_stores (w : HistoryWorld) (t : Token) (plan : Plan Token) :
    (w.commit t plan).nextId = w.nextId ∧ ((w.commit t plan).stores = w.stores ∨
      ∃ peer s, (w.commit t plan).stores = (w.setStore peer s).stores ∧
        s.synced = (w.store peer).synced ∧ s.behind = (w.store peer).behind) := by
  unfold HistoryWorld.commit
  split
  · exact ⟨rfl, Or.inl rfl⟩
  · dsimp only
    split
    · split
      · exact ⟨rfl, Or.inl rfl⟩
      · exact ⟨rfl, Or.inr ⟨_, _, rfl, rfl, rfl⟩⟩
    · split
      · split
        · exact ⟨rfl, Or.inr ⟨_, _, rfl, rfl, rfl⟩⟩
        · exact ⟨rfl, Or.inl rfl⟩
      · exact ⟨rfl, Or.inr ⟨_, _, rfl, rfl, rfl⟩⟩

/-- A step that replaces one store, keeping `SyncOk`'s facts about it, keeps `SyncOk`. -/
theorem SyncOk.setStore {w w' : HistoryWorld} (h : SyncOk w) (peer : Nat) (s : HStore)
    (hst : w'.stores = (w.setStore peer s).stores) (hn : w.nextId ≤ w'.nextId)
    (hbeh : ∀ b ∈ s.behind, s.synced.getD 0 < b ∧ b ≤ topId) (hsy : s.synced.getD 0 < w'.nextId) : SyncOk w' := by
  have hs : ∀ q, w'.store q = (w.setStore peer s).store q := fun q => by simp [HistoryWorld.store, hst]
  refine { behind := fun q b hb => ?_, synced := fun q => ?_ }
  · rw [hs, store_setStore] at hb ⊢
    split at hb
    · rename_i hq; subst hq; simp only [ite_true]; exact hbeh b hb
    · rename_i hq; simp only [hq, ite_false]; exact h.behind q b hb
  · rw [hs, store_setStore]
    split
    · exact hsy
    · exact Nat.lt_of_lt_of_le (h.synced q) hn

theorem commit_keeps (w : HistoryWorld) (t : Token) (plan : Plan Token) (p : Nat) :
    ((w.commit t plan).store p).synced = (w.store p).synced ∧
      ((w.commit t plan).store p).behind = (w.store p).behind ∧ (w.commit t plan).nextId = w.nextId := by
  obtain ⟨hn, h | ⟨peer, s, h, hs⟩⟩ := commit_stores w t plan
  · have : (w.commit t plan).store p = w.store p := by simp [HistoryWorld.store, h]
    rw [this]; exact ⟨rfl, rfl, hn⟩
  · exact ⟨(keeps_of_stores peer s hs h p).1, (keeps_of_stores peer s hs h p).2, hn⟩

theorem perform_keeps (w : HistoryWorld) (e : History.Effect Token) (p : Nat) :
    ((w.performEffect e).store p).synced = (w.store p).synced ∧
      ((w.performEffect e).store p).behind = (w.store p).behind ∧ (w.performEffect e).nextId = w.nextId := by
  cases e with
  | send t e b => exact ⟨rfl, rfl, rfl⟩
  | readCandidates t e closed n content =>
    simp only [HistoryWorld.performEffect]
    split <;> exact ⟨rfl, rfl, rfl⟩
  | confirm t e batch content =>
    simp only [HistoryWorld.performEffect]
    split <;> exact ⟨rfl, rfl, rfl⟩
  | commit t plan => exact commit_keeps w t plan p
  | startTimer t d => exact ⟨rfl, rfl, rfl⟩
  | cancel t => exact ⟨rfl, rfl, rfl⟩

theorem feed_keeps (w : HistoryWorld) (x : History.Input Token) (p : Nat) :
    ((w.feed x).store p).synced = (w.store p).synced ∧ ((w.feed x).store p).behind = (w.store p).behind ∧
      (w.feed x).nextId = w.nextId := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl, rfl⟩

theorem listMax_none : ∀ {l : List Nat}, listMax l = none → l = []
  | [], _ => rfl
  | _ :: _, h => by simp [listMax] at h

/-- A sorted list's highest id is among the too-long answer's newest messages. -/
theorem max_mem_newest {l : List Nat} (hs : l.Pairwise (· < ·)) {t : Nat} (ht : listMax l = some t) :
    t ∈ l.reverse.take hCount := by
  have hne : l ≠ [] := by rintro rfl; simp [listMax] at ht
  obtain ⟨l', x, rfl⟩ : ∃ l' x, l = l' ++ [x] :=
    ⟨l.dropLast, l.getLast hne, (List.dropLast_concat_getLast hne).symm⟩
  have hx : ∀ a ∈ l', a < x := fun a ha => (List.pairwise_append.mp hs).2.2 a ha x (by simp)
  have h1 := listMax_mem ht
  have h2 := listMax_ge ht x (by simp)
  have htx : t = x := by
    rcases List.mem_append.mp h1 with h | h
    · have := hx t h; omega
    · simpa using h
  subst htx
  simp [hCount]

/-- The too-long answer's hole covers every id the channel still owed that the server still has, but its top, which
the answer's newest messages hold: each is above the anchor (`SyncOk`), a real id, and at most the server's top. -/
theorem tooLong_covers {s : HStore} {S : List Nat} (hsorted : S.Pairwise (· < ·))
    (hb : ∀ b ∈ s.behind, s.synced.getD 0 < b ∧ b ≤ topId) {b : Nat} (hbb : b ∈ s.behind) (hbS : b ∈ S) :
    b ∈ S.reverse.take hCount ∨ ∃ h ∈ (tooLongHole s.synced S).toList, h.1 ≤ b ∧ b ≤ h.2 := by
  obtain ⟨hlo, htop⟩ := hb b hbb
  cases ht : listMax S with
  | none => rw [listMax_none ht] at hbS; simp at hbS
  | some t =>
    have hbt := listMax_ge ht b hbS
    by_cases heq : b = t
    · subst heq; exact Or.inl (max_mem_newest hsorted ht)
    · right
      have hlob : (s.synced.map (· + 1)).getD 1 ≤ b := by
        cases hsy : s.synced with
        | none => simp [hsy] at hlo; simp; omega
        | some k => simp [hsy] at hlo; simp; omega
      have hh : tooLongHole s.synced S = some ((s.synced.map (· + 1)).getD 1, min (t - 1) topId) := by
        unfold tooLongHole
        simp only [ht, Option.map_some, Option.getD_some]
        split
        · rfl
        · omega
      refine ⟨((s.synced.map (· + 1)).getD 1, min (t - 1) topId), by rw [hh]; simp, hlob, ?_⟩
      show b ≤ min (t - 1) topId
      omega

/-- The chats after a message the store does not hear of (`c`, its chat): the server gains the fresh id. -/
theorem HInv.missed {w w' : HistoryWorld} (hi : HInv w) {peer : Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (newMsgChat c peer w.nextId)) (hnext : w'.nextId = w.nextId + 1)
    (hstores : w'.stores = (w.setStore peer { w.store peer with behind := (w.store peer).behind ++ [w.nextId] }).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) : HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  let g := newMsgChat c peer w.nextId
  let s := w.store peer
  have hg : ∀ d, (g d).peer = d.peer := fun d => by simp only [g, newMsgChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∨ (q = peer ∧ i = w.nextId) := by
    intro q i
    have hg' : ∀ d, (newMsgChat c peer w.nextId d).peer = d.peer := hg
    have hch : w'.chat? q = (w.chat? q).map g := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg']
    simp only [HistoryWorld.serverIds, hch]
    by_cases hq : q = peer
    · subst hq; rw [hc]; simp [g, newMsgChat, hcp]
    · cases hcq : w.chat? q with
      | none => simp [hq]
      | some d =>
        have hdp := (chat?_mem hcq).2
        have : (d.peer == peer) = false := by simp; omega
        simp [g, newMsgChat, this, hq]
  have hst : ∀ q, w'.store q = if q = peer then { s with behind := s.behind ++ [w.nextId] } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with behind := (w.store peer).behind ++ [w.nextId] }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hstm : ∀ q, (w'.store q).stored = (w.store q).stored := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hunv : ∀ q, (w'.store q).unverified = (w.store q).unverified := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hbm : ∀ q i, i ∈ (w'.store q).behind ↔ i ∈ (w.store q).behind ∨ (q = peer ∧ i = w.nextId) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s]
    · simp [hq]
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [g, newMsgChat]; split <;> rfl⟩
  refine { nodup := hnd, nextPos := by omega, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat]
    split
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      refine List.pairwise_append.mpr ⟨hi.sorted d hd, by simp, ?_⟩
      intro a ha b hb; simp at hb; subst hb; exact hi.fresh d hd a ha
    · exact hi.sorted d hd
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · exact hi.pos d hd i h'
      · simp at h'; subst h'; exact hi.nextPos
    · exact hi.pos d hd i hi'
  · intro c' h i hi'
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [g, newMsgChat] at hi'
    rw [hnext]
    split at hi'
    · rename_i hdp
      have := chat_unique hi.nodup hc hd (by simpa using hdp); subst this
      rcases List.mem_append.mp hi' with h' | h'
      · have := hi.fresh d hd i h'; omega
      · simp at h'; omega
    · have := hi.fresh d hd i hi'; omega
  · intro q i h
    rw [hnext]; rw [hstm] at h
    have := hi.storedFresh q i h; omega
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨fun hm => ?_, by rw [hstm]; exact h2, by rw [hnext]; omega⟩
    rcases (hsrv q i).mp hm with hm | ⟨_, rfl⟩
    · exact h1 hm
    · omega
  · intro c' h i hh hu hbh
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hstm, hpd]
    rw [hpd] at hh hu hbh
    rw [hhole] at hh; rw [hunv] at hu
    have hnew : ¬ (d.peer = peer ∧ i = w.nextId) := fun hx => hbh ((hbm _ i).mpr (Or.inr hx))
    have := hi.agrees d hd i hh hu (fun h' => hbh ((hbm _ i).mpr (Or.inl h')))
    rw [← serverIds_of_mem hi.nodup hd] at this
    constructor
    · rintro (h' | h')
      · exact this.mp h'
      · exact absurd h' hnew
    · intro h'; exact Or.inl (this.mpr h')
  · intro c' h hr i hi' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd, hstm] at hi'
    rw [hpd, hunv]
    exact hi.ghosts d hd (hrd ▸ hr) i hi' (by rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns (Or.inl hm))
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h
      rcases ok.ids i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
    · intro h1 h2 i h hin
      rw [hstm]
      rcases (hsrv _ i).mp h with h | h
      · rcases ok.window h1 h2 i h hin with h | h | h
        · exact Or.inl h
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr ((hbm _ i).mpr (Or.inl h)))
      · exact Or.inr (Or.inr ((hbm _ i).mpr (Or.inr h)))
    · intro cs hcs i h hns hu hin
      rw [hstm] at h; rw [hunv] at hu
      exact ok.cands cs hcs i h (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) hu hin
    · intro g' hg' i h
      obtain ⟨h1, h2⟩ := ok.gone g' hg' i h
      refine ⟨fun hm => ?_, by rw [hnext]; omega⟩
      rcases (hsrv _ i).mp hm with hm | ⟨_, rfl⟩
      · exact h1 hm
      · omega
    · intro g' hg' i hb hns hst' hu
      rw [hstm] at hst'; rw [hunv] at hu
      exact ok.batch g' hg' i hb (fun hm => hns ((hsrv _ i).mpr (Or.inl hm))) hst' hu
    · intro f hf i h
      rcases ok.found f hf i h with h | h
      · exact Or.inl ((hsrv _ i).mpr (Or.inl h))
      · exact Or.inr (hdel ▸ h)
  · intro r hr
    rw [hans] at hr
    have ok := hi.stale r hr
    refine ok.mono (by rw [hnext]; omega) (fun i h hlt => ?_) (fun i _ h => by rw [hstm]; exact h)
    rcases (hsrv _ i).mp h with h | ⟨_, rfl⟩
    · exact h
    · have := ok.next; omega

/-- Another fill (a thread's, the pinned list's, a reply target's) stores a server message. -/
theorem HInv.foreignWrite {w w' : HistoryWorld} (hi : HInv w) {peer id : Nat} (hid : id ∈ w.serverIds peer)
    (hstores : w'.stores = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [id] }).stores)
    (hchats : w'.chats = w.chats) (hnext : w'.nextId = w.nextId) (hdel : w'.deleted = w.deleted)
    (hgaps : w'.gaps = w.gaps) (hans : w'.answered = w.answered) : HInv w' := by
  let s := w.store peer
  have hsv : ∀ q, w'.serverIds q = w.serverIds q := fun q => by
    simp [HistoryWorld.serverIds, HistoryWorld.chat?, hchats]
  have hst : ∀ q, w'.store q = if q = peer then { s with stored := s.stored ++ [id] } else w.store q := by
    intro q
    have : w'.store q = (w.setStore peer { w.store peer with stored := (w.store peer).stored ++ [id] }).store q := by
      simp [HistoryWorld.store, hstores]
    rw [this]; exact store_setStore w peer q _
  have hstm : ∀ q i, i ∈ (w'.store q).stored ↔ i ∈ (w.store q).stored ∨ (q = peer ∧ i = id) := by
    intro q i; rw [hst]; by_cases hq : q = peer
    · subst hq; simp [s]
    · simp [hq]
  have hholes : ∀ q, (w'.store q).holes = (w.store q).holes := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hunv : ∀ q, (w'.store q).unverified = (w.store q).unverified := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hbP : ∀ q, (w'.store q).behind = (w.store q).behind := fun q => by
    rw [hst]; by_cases h : q = peer <;> simp [h, s]
  have hhole : ∀ q i, (w'.store q).hole i ↔ (w.store q).hole i := by intro q i; simp [HStore.hole, hholes]
  -- the id it writes is on the server
  have hon : ∀ q i, (q = peer ∧ i = id) → i ∈ w.serverIds q := by rintro q i ⟨rfl, rfl⟩; exact hid
  refine { nodup := hchats ▸ hi.nodup, nextPos := hnext ▸ hi.nextPos, sorted := hchats ▸ hi.sorted,
           pos := hchats ▸ hi.pos, fresh := by rw [hchats, hnext]; exact hi.fresh, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro q i h
    rw [hnext]
    rcases (hstm q i).mp h with h | h
    · exact hi.storedFresh q i h
    · exact ((hi.serverIds q).2 i (hon q i h)).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨by rw [hsv]; exact h1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases (hstm q i).mp hm with hm | hm
    · exact h2 hm
    · exact h1 (hon q i hm)
  · intro c hc i hh hu hbh
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hhole] at hh; rw [hunv] at hu; rw [hbP] at hbh
    have := hi.agrees c hc i hh hu hbh
    rw [hstm]
    constructor
    · intro h'; exact Or.inl (this.mp h')
    · rintro (h' | h')
      · exact this.mpr h'
      · rw [← hcs]; exact hon _ i h'
  · intro c hc hr i hs hns
    rw [hchats] at hc
    have hcs := serverIds_of_mem hi.nodup hc
    rw [hunv]
    rcases (hstm _ i).mp hs with hs | hs
    · exact hi.ghosts c hc hr i hs hns
    · exact absurd (by rw [← hcs]; exact hon _ i hs) hns
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have ok := hi.records r hr hgr
    refine { ids := ?_, window := ?_, cands := ?_, gone := ?_, batch := ?_, found := ?_ }
    · intro i h; rw [hsv, hdel]; exact ok.ids i h
    · intro h1 h2 i h hin
      rw [hsv] at h; rw [hbP]
      rcases ok.window h1 h2 i h hin with h | h | h
      · exact Or.inl h
      · exact Or.inr (Or.inl ((hstm _ i).mpr (Or.inl h)))
      · exact Or.inr (Or.inr h)
    · intro cs hcs i h hns hu hin
      rw [hsv] at hns; rw [hunv] at hu
      rcases (hstm _ i).mp h with h | h
      · exact ok.cands cs hcs i h hns hu hin
      · exact absurd (hon _ i h) hns
    · intro g hg i h; rw [hsv, hnext]; exact ok.gone g hg i h
    · intro g hg i hb hns hs hu
      rw [hsv] at hns; rw [hunv] at hu
      rcases (hstm _ i).mp hs with h | h
      · exact ok.batch g hg i hb hns h hu
      · exact absurd (hon _ i h) hns
    · intro f hf i h; rw [hsv, hdel]; exact ok.found f hf i h
  · intro r hr
    rw [hans] at hr
    exact (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => by rw [hsv] at h; exact h)
      (fun i _ h => (hstm _ i).mpr (Or.inl h))

/-- A channel's too-long answer (F-1): the server dropped `drop` meanwhile; the store gets the newest messages, the
hole from just above its anchor to just below the server's top, every stored message unverified, and owes nothing.
Every id it owed that the server still has is under the hole or among the newest (`tooLong_covers`), so the store
agrees. Every record is from before it. -/
theorem HInv.tooLong {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hso : SyncOk w) {peer : Nat}
    {drop : List Nat} {c : HChat} (hc : w.chat? peer = some c)
    (hchats : w'.chats = w.chats.map (gapChat peer drop)) (hnext : w'.nextId = w.nextId)
    (hstores : w'.stores = (w.setStore peer (tooLongStore (w.store peer) (c.server.filter (!drop.contains ·)))).stores)
    (hdel : w'.deleted = w.deleted) (hgaps : w'.gaps = w.gaps + 1) (hans : w'.answered = w.answered) :
    HInv w' := by
  obtain ⟨hcm, hcp⟩ := chat?_mem hc
  subst hcp
  let S := c.server.filter (!drop.contains ·)
  let s := w.store c.peer
  have hg : ∀ d, (gapChat c.peer drop d).peer = d.peer := fun d => by simp only [gapChat]; split <;> rfl
  have hsrv : ∀ q i, i ∈ w'.serverIds q ↔ i ∈ w.serverIds q ∧ ¬ (q = c.peer ∧ i ∈ drop) := by
    intro q i
    have hch : w'.chat? q = (w.chat? q).map (gapChat c.peer drop) := by
      simp only [HistoryWorld.chat?, hchats, List.find?_map]
      congr 1; congr 1; funext d; simp [hg]
    simp only [HistoryWorld.serverIds, hch]
    cases hcq : w.chat? q with
    | none => simp
    | some d =>
      have hdp := (chat?_mem hcq).2
      by_cases hq : q = c.peer
      · subst hq
        have : (d.peer == c.peer) = true := by simp [hdp]
        simp [gapChat, this, List.mem_filter]
      · have : (d.peer == c.peer) = false := by simp; omega
        simp [gapChat, this, hq]
  have hcs : w.serverIds c.peer = c.server := serverIds_of_mem hi.nodup hcm
  have hst' : ∀ q, w'.store q = (w.setStore c.peer (tooLongStore s S)).store q := by
    intro q; simp [HistoryWorld.store, hstores, s, S]
  have hother : ∀ q, q ≠ c.peer → w'.store q = w.store q := fun q h => by
    rw [hst', store_setStore_other _ _ h]
  have hself : w'.store c.peer = tooLongStore s S := by rw [hst', store_setStore_same]
  have hSsub : ∀ i ∈ S, i ∈ c.server ∧ i ∉ drop := fun i h => by
    simp only [S, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at h; exact h
  have hnewS : ∀ i ∈ S.reverse.take hCount, i ∈ S := fun i h => List.mem_reverse.mp (List.mem_of_mem_take h)
  have hstP : ∀ i, i ∈ (w'.store c.peer).stored ↔ i ∈ s.stored ∨ (i ∈ S.reverse.take hCount ∧ i ∉ s.stored) := by
    intro i; rw [hself]; simp [tooLongStore, List.mem_filter]
  have hunvP : ∀ i, i ∈ (w'.store c.peer).unverified ↔ i ∈ s.unverified ∨ i ∈ s.stored := by
    intro i; rw [hself]; simp [tooLongStore]
  have hholeP : ∀ i, (w'.store c.peer).hole i ↔
      s.hole i ∨ ∃ h ∈ (tooLongHole s.synced S).toList, h.1 ≤ i ∧ i ≤ h.2 := by
    intro i; rw [hself]; simp only [tooLongStore, HStore.hole, List.mem_append]
    constructor
    · rintro ⟨h, hm | hm, h1⟩
      · exact Or.inl ⟨h, hm, h1⟩
      · exact Or.inr ⟨h, hm, h1⟩
    · rintro (⟨h, hm, h1⟩ | ⟨h, hm, h1⟩)
      · exact ⟨h, Or.inl hm, h1⟩
      · exact ⟨h, Or.inr hm, h1⟩
  have hstoredQ : ∀ q i, i ∈ (w'.store q).stored → i ∈ (w.store q).stored ∨ (q = c.peer ∧ i ∈ S) := by
    intro q i h
    by_cases hq : q = c.peer
    · subst hq; rcases (hstP i).mp h with h | ⟨h, _⟩
      · exact Or.inl h
      · exact Or.inr ⟨rfl, hnewS i h⟩
    · rw [hother q hq] at h; exact Or.inl h
  have hgrow : ∀ q i, i ∈ (w.store q).stored → i ∈ (w'.store q).stored := by
    intro q i h
    by_cases hq : q = c.peer
    · subst hq; exact (hstP i).mpr (Or.inl h)
    · rw [hother q hq]; exact h
  have hnd : (w'.chats.map (·.peer)).Nodup := hchats ▸ nodup_map hg hi.nodup
  have hserver : ∀ c' ∈ w'.chats, w'.serverIds c'.peer = c'.server := fun c' h => serverIds_of_mem hnd h
  have hmem' : ∀ c' ∈ w'.chats, ∃ d ∈ w.chats, c'.peer = d.peer ∧ c'.reconciles = d.reconciles := by
    intro c' h; rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    exact ⟨d, hd, hg d, by simp only [gapChat]; split <;> rfl⟩
  have hsub : ∀ c' ∈ w'.chats, ∀ i ∈ c'.server, ∃ d ∈ w.chats, i ∈ d.server := by
    intro c' h i hi''
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat] at hi''
    split at hi''
    · exact ⟨d, hd, (List.mem_filter.mp hi'').1⟩
    · exact ⟨d, hd, hi''⟩
  have hSon : ∀ i ∈ S, i ∈ w.serverIds c.peer := fun i h => by rw [hcs]; exact (hSsub i h).1
  refine { nodup := hnd, nextPos := hnext ▸ hi.nextPos, sorted := ?_, pos := ?_, fresh := ?_, storedFresh := ?_,
           deletedOff := ?_, agrees := ?_, ghosts := ?_, records := ?_, stale := ?_ }
  · intro c' h
    rw [hchats] at h
    obtain ⟨d, hd, rfl⟩ := List.mem_map.mp h
    simp only [gapChat]
    split
    · exact (hi.sorted d hd).filter _
    · exact hi.sorted d hd
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; exact hi.pos d hd i h'
  · intro c' h i hi''; obtain ⟨d, hd, h'⟩ := hsub c' h i hi''; rw [hnext]; exact hi.fresh d hd i h'
  · intro q i h
    rw [hnext]
    rcases hstoredQ q i h with h | ⟨_, h'⟩
    · exact hi.storedFresh _ i h
    · exact ((hi.serverIds _).2 i (hSon i h')).2
  · intro q i h
    rw [hdel] at h
    obtain ⟨h1, h2, h3⟩ := hi.deletedOff q i h
    refine ⟨fun hm => h1 ((hsrv q i).mp hm).1, fun hm => ?_, by rw [hnext]; exact h3⟩
    rcases hstoredQ q i hm with hm | ⟨hq, hm⟩
    · exact h2 hm
    · rw [hq] at h1; exact h1 (hSon i hm)
  · intro c' h i hh hu hbh
    obtain ⟨d, hd, hpd, _⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd]
    rw [hpd] at hh hu hbh
    by_cases hq : d.peer = c.peer
    · have hdc : d = c := chat_unique hi.nodup hc hd hq
      subst hdc
      rw [hholeP] at hh; rw [hunvP] at hu
      have hns : i ∉ s.stored := fun h' => hu (Or.inr h')
      have hnu : i ∉ s.unverified := fun h' => hu (Or.inl h')
      rw [hstP]
      constructor
      · rintro ⟨hic, hid⟩
        have hiS : i ∈ S := by
          simp only [S, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
          exact ⟨by rw [← hcs]; exact hic, fun h' => hid ⟨rfl, h'⟩⟩
        by_cases hb : i ∈ s.behind
        · rcases tooLong_covers ((hi.sorted d hd).filter _) (hso.behind d.peer) hb hiS with h' | h'
          · exact Or.inr ⟨h', hns⟩
          · exact absurd (Or.inr h') hh
        · have := hi.agrees d hd i (fun h' => hh (Or.inl h')) hnu hb
          rw [← hcs] at this
          exact absurd (this.mp hic) hns
      · rintro (h' | ⟨h', _⟩)
        · exact absurd h' hns
        · have := hnewS i h'
          exact ⟨hSon i this, fun ⟨_, hx⟩ => (hSsub i this).2 hx⟩
    · rw [hother _ hq] at hh hu hbh ⊢
      have := hi.agrees d hd i hh hu hbh
      rw [← serverIds_of_mem hi.nodup hd] at this
      rw [← this]
      exact ⟨fun h' => h'.1, fun h' => ⟨h', fun ⟨hq', _⟩ => hq hq'⟩⟩
  · intro c' h hr i hi'' hns
    obtain ⟨d, hd, hpd, hrd⟩ := hmem' c' h
    rw [← hserver c' h, hsrv, hpd] at hns
    rw [hpd]
    rw [hpd] at hi''
    by_cases hq : d.peer = c.peer
    · rw [hq] at hi'' hns ⊢
      rw [hunvP]
      rcases (hstP i).mp hi'' with h' | ⟨h', _⟩
      · exact Or.inr h'
      · have := hnewS i h'
        exact absurd ⟨hSon i this, fun ⟨_, hx⟩ => (hSsub i this).2 hx⟩ hns
    · rw [hother _ hq] at hi'' ⊢
      exact hi.ghosts d hd (hrd ▸ hr) i hi'' (by
        rw [← serverIds_of_mem hi.nodup hd]; exact fun hm => hns ⟨hm, fun ⟨hq', _⟩ => hq hq'⟩)
  · intro r hr hgr
    rw [hans] at hr; rw [hgaps] at hgr
    have := hgo.records r hr
    omega
  · intro r hr
    rw [hans] at hr
    exact (hi.stale r hr).mono (by rw [hnext]; exact Nat.le_refl _) (fun i h _ => ((hsrv _ i).mp h).1)
      (fun i _ h' => hgrow _ i h')

theorem HInv.next {w w' : HistoryWorld} (hi : HInv w) (hgo : GapsOk w) (hso : SyncOk w) {c : HChoice}
    (h : w.next c = some w') : HInv w' := by
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    exact (hi.congr rfl rfl rfl rfl rfl rfl : HInv { w with effects := w.effects.eraseIdx i }).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := h
    have base : HInv { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered token (.page token (pageOf (w.serverIds entry.key.peer) entry.direction b) (serverTotal (w.serverIds entry.key.peer)) (serverOffset (w.serverIds entry.key.peer) entry.direction) false)] } :=
      hi.congr rfl rfl rfl rfl rfl rfl
    have fresh := base.freshRecord { token, gaps := sent, entry, b, ids := pageOf (w.serverIds entry.key.peer) entry.direction b, total := serverTotal (w.serverIds entry.key.peer), offset := serverOffset (w.serverIds entry.key.peer) entry.direction, next := w.nextId } rfl rfl rfl rfl rfl rfl
    have freshW := base.freshWindow { token, gaps := sent, entry, b, ids := pageOf (w.serverIds entry.key.peer) entry.direction b, total := serverTotal (w.serverIds entry.key.peer), offset := serverOffset (w.serverIds entry.key.peer) entry.direction, next := w.nextId } rfl rfl rfl
    refine { base with records := ?_, stale := ?_ }
    · intro r hr hgr
      simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact (hi.records r hr hgr).transfer rfl rfl rfl rfl
      · exact fresh.transfer rfl rfl rfl rfl
    · intro r hr
      simp only [List.mem_append, List.mem_singleton] at hr
      rcases hr with hr | rfl
      · exact (hi.stale r hr).transfer rfl rfl rfl
      · refine { ids := fun i h => ((hi.serverIds _).2 i (pageOf_sub h)).2, next := Nat.le_refl _,
                 window := fun h1 h2 i hi' _ hin => Or.inl (freshW h1 h2 i hi' hin) }
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.congr rfl rfl rfl rfl rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := h
    cases hr : content.bind w.record? with
    | none =>
      simp only [hr]
      exact hi.congr rfl rfl rfl rfl rfl rfl
    | some r =>
      simp only [hr, Option.map_some, Option.getD_some]
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      have h1 := hi.setRecord { r with batch, gone := some (batch.filter fun id => !(w.serverIds r.entry.key.peer).contains id && (w.store r.entry.key.peer).stored.contains id), found := some (batch.filter fun id => (w.serverIds r.entry.key.peer).contains id) } ((hi.stale r hrm).same rfl rfl rfl rfl rfl) (by
        intro hg
        have ok := hi.records r hrm hg
        refine { ids := ok.ids, window := ok.window, cands := ok.cands, gone := ?_, batch := ?_, found := ?_ }
        · intro g hg' j hj
          simp only [Option.some.injEq] at hg'; subst hg'
          dsimp only at hj ⊢
          simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true', List.contains_iff_mem] at hj
          exact ⟨by simpa using hj.2.1, hi.storedFresh r.entry.key.peer j hj.2.2⟩
        · intro g hg' j hj hns hst
          simp only [Option.some.injEq] at hg'; subst hg'
          dsimp only at hj hns hst ⊢
          simp [List.mem_filter, hj, hns, hst]
        · intro f hf j hj
          simp only [Option.some.injEq] at hf; subst hf
          left; simpa [List.mem_filter] using (List.mem_filter.mp hj).2)
      exact h1.congr rfl rfl rfl rfl rfl rfl
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.congr rfl rfl rfl rfl rfl rfl
  | deliver i =>
    simp only [HistoryWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨x, _, rfl⟩ := h
      exact (hi.congr rfl rfl rfl rfl rfl rfl : HInv { w with inbox := w.inbox.eraseIdx i }).feed x
    · cases h
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.congr rfl rfl rfl rfl rfl rfl
  | want peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · simp only [Option.bind_eq_some_iff] at h
      obtain ⟨e, _, h⟩ := h
      split at h
      · cases h
      · cases h; exact hi.feed _
    · cases h
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.feed _
  | validate peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · simp only [Option.bind_eq_some_iff] at h
      obtain ⟨e, _, h⟩ := h
      split at h
      · cases h
      · cases h; exact hi.feed _
    · cases h
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact hi.feed _
  | viewOn peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h
    · cases h; exact hi.congr rfl rfl rfl rfl rfl rfl
  | viewOff peer =>
    simp only [HistoryWorld.next] at h
    split at h
    · cases h; exact hi.congr rfl rfl rfl rfl rfl rfl
    · cases h
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨c, hc, rfl⟩ := h
    exact hi.newMessage hc rfl rfl rfl rfl rfl rfl
  | delete peer id =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hc
      cases h
      exact hi.delete (by simpa using hc) rfl rfl rfl rfl rfl rfl
    · cases h
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · rename_i hcond
      cases h
      simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at hcond
      exact hi.gap hgo hc (fun x hx => by have := hcond.2 x hx; simpa using this) rfl rfl rfl rfl rfl rfl
    · cases h
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · cases h; exact hi.missed hc rfl rfl rfl rfl rfl rfl
    · cases h
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at h
    split at h
    · rename_i hcond
      cases h
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem, decide_eq_true_eq] at hcond
      exact hi.foreignWrite hcond.1 rfl rfl rfl rfl rfl rfl
    · cases h
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at h
    obtain ⟨c, hc, h⟩ := h
    split at h
    · cases h; exact hi.tooLong hgo hso hc rfl rfl rfl rfl rfl rfl
    · cases h

/-! ### Every reachable world -/

theorem GapsOk.of {w w' : HistoryWorld} (h : GapsOk w) (hg : w.gaps ≤ w'.gaps)
    (ha : ∀ r ∈ w'.answered, ∃ q ∈ w.answered, r.gaps = q.gaps) (hr : ∀ q ∈ w'.requests, q ∈ w.requests ∨ q.2.2.2 = w'.gaps) :
    GapsOk w' where
  records := fun r hr' => by obtain ⟨q, hq, he⟩ := ha r hr'; have := h.records q hq; omega
  requests := fun q hq => by rcases hr q hq with hq | hq
                             · have := h.requests q hq; omega
                             · omega

theorem setRecord_gaps {w : HistoryWorld} {r r' : PageRec} (hr : r ∈ w.answered) (hg : r'.gaps = r.gaps) :
    ∀ q ∈ (w.setRecord r').answered, ∃ q0 ∈ w.answered, q.gaps = q0.gaps := by
  intro q hq
  rcases setRecord_mem hq with rfl | hq
  · exact ⟨r, hr, hg⟩
  · exact ⟨q, hq, rfl⟩

theorem GapsOk.perform {w : HistoryWorld} (h : GapsOk w) (e : History.Effect Token) : GapsOk (w.performEffect e) := by
  have same : ∀ r ∈ w.answered, ∃ q ∈ w.answered, r.gaps = q.gaps := fun r hr => ⟨r, hr, rfl⟩
  cases e with
  | send t entry b =>
    refine h.of (Nat.le_refl _) same fun q hq => ?_
    simp only [HistoryWorld.performEffect, List.mem_append, List.mem_singleton] at hq
    rcases hq with hq | rfl
    · exact Or.inl hq
    · exact Or.inr rfl
  | startTimer t ms => exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | cancel t => exact h.of (Nat.le_refl _) same fun q hq => Or.inl (List.mem_filter.mp hq).1
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.of (Nat.le_refl _) (setRecord_gaps hrm rfl) fun q hq => Or.inl hq
    · exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.of (Nat.le_refl _) (setRecord_gaps hrm rfl) fun q hq => Or.inl hq
    · exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | commit t plan =>
    simp only [HistoryWorld.performEffect, HistoryWorld.commit]
    split
    · exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · split
      · split
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
      split
      · split
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
        · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq
      · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, (List.mem_filter.mp hr).1, rfl⟩) fun q hq => Or.inl hq

theorem GapsOk.feed {w : HistoryWorld} (h : GapsOk w) (x : History.Input Token) : GapsOk (w.feed x) := by
  unfold HistoryWorld.feed; split
  · exact h.of (Nat.le_refl _) (fun r hr => ⟨r, hr, rfl⟩) fun q hq => Or.inl hq
  · exact h

theorem GapsOk.next {w w' : HistoryWorld} (h : GapsOk w) {c : HChoice} (hn : w.next c = some w') : GapsOk w' := by
  have same : ∀ r ∈ w.answered, ∃ q ∈ w.answered, r.gaps = q.gaps := fun r hr => ⟨r, hr, rfl⟩
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact (h.of (w' := { w with effects := w.effects.eraseIdx i }) (Nat.le_refl _) same fun q hq => Or.inl hq).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, hq, rfl⟩ := hn
    refine { records := fun r hr => ?_, requests := fun q hq' => h.requests q (List.mem_of_mem_eraseIdx hq') }
    simp only [List.mem_append, List.mem_singleton] at hr
    rcases hr with hr | rfl
    · exact h.records r hr
    · exact h.requests _ (List.mem_of_getElem? hq)
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl (List.mem_of_mem_eraseIdx hq)
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    cases hr : content.bind w.record? with
    | none => simp only [hr]; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    | some r =>
      simp only [hr]
      obtain ⟨hrm, _⟩ := record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)
      exact h.of (Nat.le_refl _) (setRecord_gaps hrm rfl) fun q hq => Or.inl hq
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact (h.of (w' := { w with inbox := w.inbox.eraseIdx i }) (Nat.le_refl _) same fun q hq => Or.inl hq).feed x
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact h.feed _
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.feed _
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact h.feed _
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.feed _
  | viewOn peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | viewOff peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c, _, rfl⟩ := hn
    exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact h.of (Nat.le_refl _) same fun q hq => Or.inl hq
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact h.of (Nat.le_succ _) same fun q hq => Or.inl hq
    · cases hn

/-- Every step keeps the anchor's invariant: in-order delivery moves the anchor only when nothing is owed, a missed
message is owed above it (and a real id), the too-long answer owes nothing and moves it to an id the server has; no
other step touches either. -/
theorem SyncOk.next {w w' : HistoryWorld} (hi : HInv w) (h : SyncOk w) {c : HChoice} (hn : w.next c = some w') :
    SyncOk w' := by
  have same : ∀ {w' : HistoryWorld}, w'.stores = w.stores → w'.nextId = w.nextId → SyncOk w' := fun hs hn' =>
    h.keep (fun p => by simp [HistoryWorld.store, hs]) (by rw [hn']; exact Nat.le_refl _)
  have feed : ∀ (v : HistoryWorld) (x : History.Input Token), v.stores = w.stores → v.nextId = w.nextId →
      SyncOk (v.feed x) := fun v x hs hn' =>
    h.keep (fun p => by rw [(feed_keeps v x p).1, (feed_keeps v x p).2.1]; simp [HistoryWorld.store, hs])
      (by rw [(feed_keeps v x 0).2.2, hn']; exact Nat.le_refl _)
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact h.keep (fun p => ⟨(perform_keeps _ e p).1, (perform_keeps _ e p).2.1⟩)
      (by rw [(perform_keeps _ e 0).2.2]; exact Nat.le_refl _)
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    cases content.bind w.record? <;> exact same rfl rfl
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact feed _ x rfl rfl
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact same rfl rfl
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact feed _ _ rfl rfl
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact feed _ _ rfl rfl
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact feed _ _ rfl rfl
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact feed _ _ rfl rfl
  | viewOn peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact same rfl rfl
  | viewOff peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact same rfl rfl
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c, _, rfl⟩ := hn
    refine h.setStore peer _ rfl (Nat.le_succ _) (fun b hb => ?_) ?_
    · simp only at hb ⊢
      split
      · rename_i he; rw [List.isEmpty_iff.mp he] at hb; simp at hb
      · exact h.behind _ b hb
    · simp only
      split
      · simp
      · have := h.synced peer; omega
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      exact h.setStore peer _ rfl (Nat.le_refl _) (fun b hb => h.behind peer b hb) (h.synced peer)
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      exact h.setStore peer _ rfl (Nat.le_refl _) (fun b hb => h.behind peer b hb) (h.synced peer)
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hcond
      refine h.setStore peer _ rfl (Nat.le_succ _) (fun b hb => ?_) ?_
      · simp only [List.mem_append, List.mem_singleton] at hb ⊢
        rcases hb with hb | rfl
        · exact h.behind _ b hb
        · exact ⟨h.synced _, hcond.2⟩
      · have := h.synced peer; simp only; omega
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      exact h.setStore peer _ rfl (Nat.le_refl _) (fun b hb => h.behind peer b hb) (h.synced peer)
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine h.setStore peer _ rfl (Nat.le_refl _) (fun b hb => by simp [tooLongStore] at hb) ?_
      simp only [tooLongStore]
      cases hm : listMax (c.server.filter (!drop.contains ·)) with
      | none => simp only [Option.none_or]; exact h.synced _
      | some t =>
        simp only [Option.some_or, Option.getD_some]
        have := listMax_mem hm
        exact hi.fresh c (chat?_mem hc).1 t (List.mem_filter.mp this).1
    · cases hn

theorem hInv_initial (chats : List HChat) (nextId : Nat) (hn : (chats.map (·.peer)).Nodup) (hpos : 0 < nextId)
    (hc : ∀ c ∈ chats, c.server.Pairwise (· < ·) ∧ ∀ i ∈ c.server, 0 < i ∧ i < nextId ∧ i ≤ topId) :
    HInv { chats, nextId, stores := [] } := by
  have hst : ∀ p, ({ chats, nextId, stores := [] } : HistoryWorld).store p = {} := fun p => rfl
  refine { nodup := hn, nextPos := hpos, sorted := fun c h => (hc c h).1, pos := fun c h i hi => ((hc c h).2 i hi).1,
           fresh := fun c h i hi => ((hc c h).2 i hi).2.1, storedFresh := ?_, deletedOff := ?_, agrees := ?_,
           ghosts := ?_, records := ?_, stale := ?_ }
  · intro p i h; rw [hst] at h; simp at h
  · intro p i h; simp at h
  · intro c h i hh _ _
    rw [hst] at hh ⊢
    simp only [HStore.hole, List.mem_singleton, exists_eq_left, not_and, Nat.not_le] at hh
    constructor
    · intro hi; have := (hc c h).2 i hi; have := hh this.1; omega
    · intro hi; simp at hi
  · intro c h _ i hi; rw [hst] at hi; simp at hi
  · intro r hr; simp at hr
  · intro r h; simp at h

/-- History's safety (M5 Task 3, Review Focus 1 and 2): every reachable world agrees with the server outside its holes
and unverified ids, whatever the machine plans: the host's guarded commit never reveals a stored id the server does not
have, nor hides one it has. -/

theorem hInvAll_always {w : HistoryWorld} (h : HReachable w) : HInv w ∧ GapsOk w ∧ SyncOk w := by
  induction h with
  | initial chats nextId hn hpos hc =>
    refine ⟨hInv_initial chats nextId hn hpos hc, { records := by simp, requests := by simp }, ?_⟩
    exact { behind := fun p b hb => by simp [HistoryWorld.store] at hb, synced := fun p => by simp [HistoryWorld.store]; exact hpos }
  | step _ hs ih => exact ⟨ih.1.next ih.2.1 ih.2.2 hs, ih.2.1.next hs, ih.2.2.next ih.1 hs⟩
  | kill _ ih =>
    refine ⟨ih.1.dropRecords rfl rfl rfl rfl rfl (fun r hr => by simp [HistoryWorld.killed] at hr),
      { records := by simp [HistoryWorld.killed], requests := by simp [HistoryWorld.killed] },
      ih.2.2.keep (fun p => ⟨rfl, rfl⟩) (Nat.le_refl _)⟩
  | launch _ _ ih =>
    exact ⟨ih.1.congr rfl rfl rfl rfl rfl rfl, ih.2.1.of (Nat.le_refl _) (fun r hr => ⟨r, hr, rfl⟩) fun q hq => Or.inl hq,
      ih.2.2.keep (fun p => ⟨rfl, rfl⟩) (Nat.le_refl _)⟩

theorem hInv_always {w : HistoryWorld} (h : HReachable w) : HInv w ∧ GapsOk w :=
  ⟨(hInvAll_always h).1, (hInvAll_always h).2.1⟩

theorem history_agrees_always {w : HistoryWorld} (h : HReachable w) : HAgrees w := (hInv_always h).1.agrees

end Model

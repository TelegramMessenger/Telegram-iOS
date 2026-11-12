import Proofs.Counters.ReadAlls

/-!
The answers' snapshots (unread counters plan 4, Task 6). A recorded answer keeps the server's ids when it answered
(`seen`, the ghost snapshot); where its commit would write (its key's version still the recorded one, no read-all
stored), the snapshot is still the server's on every id but the exempt ones (D4's `RowsOk`). The form carried from move
to move (`CtRecOk`, `LiveOk`) adds two sides: the server's on every id whose latest event the answer saw, and the index's
on every id it knows unless excused, read locally, or under a push older than the answer. A move either moves the key's
version (`versions_move`: a version never falls, and every change of members, holes or count moves it; a recorded
non-member forgotten by a delete is the one change of the records that keeps it), so the record can never write, or
keeps what the record reads. The answer's step reads agreement before it (`AgreeOk`), so the rows' invariant is proved
step by step here and always with agreement (Task 7's joint induction).
-/

namespace Model

open SyncCore SyncCore.Counters

/-! ### Versions -/

/-- A recorded version at most the key's: none, or at most a version the key has. -/
def VerLe (cur v : Option Nat) : Prop := v = none ∨ ∃ a b, v = some a ∧ cur = some b ∧ a ≤ b

/-- A key's version kept or grown. -/
def VerGrow (old new : Option Nat) : Prop := old = none ∨ ∃ a b, old = some a ∧ new = some b ∧ a ≤ b

/-- A key's version moved: some, above any it had. -/
def VerGt (old new : Option Nat) : Prop := ∃ b, new = some b ∧ ∀ a, old = some a → a < b

theorem VerLe.refl (v : Option Nat) : VerLe v v := by
  cases v with
  | none => exact Or.inl rfl
  | some a => exact Or.inr ⟨a, a, rfl, rfl, Nat.le_refl _⟩

theorem VerLe.grow {cur new v : Option Nat} (h : VerLe cur v) (hg : VerGrow cur new) : VerLe new v := by
  rcases h with rfl | ⟨a, b, rfl, rfl, hab⟩
  · exact Or.inl rfl
  · rcases hg with h | ⟨a', b', ha', rfl, hab'⟩
    · cases h
    · cases ha'; exact Or.inr ⟨a, b', rfl, rfl, Nat.le_trans hab hab'⟩

theorem VerGrow.refl (v : Option Nat) : VerGrow v v := by
  cases v with
  | none => exact Or.inl rfl
  | some a => exact Or.inr ⟨a, a, rfl, rfl, Nat.le_refl _⟩

theorem VerGrow.of_eq {old new : Option Nat} (h : new = old) : VerGrow old new := h ▸ VerGrow.refl old

theorem VerGt.grow {old new : Option Nat} (h : VerGt old new) : VerGrow old new := by
  obtain ⟨b, rfl, hb⟩ := h
  cases old with
  | none => exact Or.inl rfl
  | some a => exact Or.inr ⟨a, b, rfl, rfl, Nat.le_of_lt (hb a rfl)⟩

/-- A moved version is never a recorded one. -/
theorem VerGt.ne {cur new v : Option Nat} (h : VerLe cur v) (hg : VerGt cur new) : new ≠ v := by
  obtain ⟨b, rfl, hb⟩ := hg
  intro he
  rcases h with rfl | ⟨a, c, rfl, rfl, hac⟩
  · cases he
  · cases he; have := hb c rfl; omega

theorem versionOf_eq_idxVer (w : CounterWorld) (k : Key) : w.versionOf k = w.idxVer k := by
  unfold CounterWorld.versionOf CounterWorld.idxVer CtChat.version
  cases w.chatOf k with
  | none => rfl
  | some c => cases c.index <;> rfl

/-- Index versions grown key by key, as `VerGrow`. -/
theorem verGrow_of_idx {w w' : CounterWorld}
    (h : ∀ k i, w.idxVer k = some i → ∃ i', w'.idxVer k = some i' ∧ i ≤ i') (k : Key) :
    VerGrow (w.versionOf k) (w'.versionOf k) := by
  rw [versionOf_eq_idxVer, versionOf_eq_idxVer]
  cases hk : w.idxVer k with
  | none => exact Or.inl rfl
  | some i => obtain ⟨i', h', le⟩ := h k i hk; exact Or.inr ⟨i, i', rfl, h', le⟩

/-! ### The records -/

/-- A record's key, recorded version, answer's place and snapshot: a confirmation's rows, a fill's answer. -/
def CtAnswer.snaps : CtAnswer → List (Key × Option Nat × Nat × List Nat)
  | .confirm rows => rows.map fun r => (r.key, r.version, r.answeredAt, r.seen)
  | .fill k _ _ _ _ at' version seen => [(k, version, at', seen)]
  | .read .. => []

/-- A row is the server's at its answer: its count the snapshot's, its top counted as the snapshot has it, the snapshot
within its top. -/
def CtRow.Static (r : CtRow) : Prop :=
  r.count = r.seen.length ∧ r.topCounted = r.seen.contains r.top ∧ ∀ id ∈ r.seen, id ≤ r.top

/-- A recorded answer is the server's at its answer: a confirmation's rows, a fill's count and page from its snapshot. -/
def CtAnswer.Static : CtAnswer → Prop
  | .confirm rows => (∀ r ∈ rows, r.Static) ∧ ∀ r ∈ rows, ∀ r' ∈ rows, r.key = r'.key → r = r'
  | .fill _ lo hi page count _ _ seen => count = seen.length ∧ page = seen.filter (CounterIndex.inRange lo hi)
  | .read .. => True

/-- What a live record's snapshot `S` (answered at `a`) holds of chat `c`: the server's side on every id whose latest
event the answer saw; the index's on every id it knows, unless excused, read locally or under a push older than the
answer; the snapshot the server's or the id exempt. -/
structure LiveOk (w : CounterWorld) (c : CtChat) (a : Nat) (S : List Nat) : Prop where
  seen : ∀ id, c.seenBy id a = true → (id ∈ S ↔ id ∈ c.server)
  index : ∀ i, c.index = some i → ∀ id, i.known id = true → (id ∈ i.members ↔ id ∈ S) ∨ id ∈ c.excused ∨
    id ∈ c.pendingReads ∨ ∃ p ∈ w.pushes, p.key = c.key ∧ p.id = id ∧ p.seq < a
  snap : ∀ id, (id ∈ S ↔ id ∈ c.server) ∨ w.exempt c id

/-- A record of key `k` (recorded version `V`, answered at `a`, snapshot `S`): its version at most the key's, its ids
once and within the key's top, and where its commit would write, `LiveOk`. -/
structure CtRecOk (w : CounterWorld) (k : Key) (V : Option Nat) (a : Nat) (S : List Nat) : Prop where
  ver : VerLe (w.versionOf k) V
  nodup : S.Nodup
  within : ∀ c, w.chatOf k = some c → ∀ id ∈ S, 1 ≤ id ∧ id ≤ c.top
  live : w.versionOf k = V → w.readAllOf k = none → ∀ c, w.chatOf k = some c → LiveOk w c a S

/-- The rows' invariant: a key with a local read pending has an index; every version a request carries at most its
key's; every recorded answer the server's at its answer, and each of its records `CtRecOk`. -/
structure RowsInv (w : CounterWorld) : Prop where
  pend : ∀ c ∈ w.chats, c.pendingReads ≠ [] → c.index.isSome = true
  reqs : ∀ q ∈ w.requests, ∀ kv ∈ q.2.2, VerLe (w.versionOf kv.1) kv.2
  stat : ∀ a ∈ w.answered, a.2.Static
  recs : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, CtRecOk w x.1 x.2.1 x.2.2.1 x.2.2.2

/-- D4: every recorded answer is the server's at its answer (a confirmation's rows: count and top counted from the
snapshot, the top within the key's; a fill's count and page from it), and where its commit would write (the key's
version still the recorded one, no read-all stored), its snapshot's ids are once, within the key's top, and each the
server's or exempt. -/
def CounterWorld.RowsOk (w : CounterWorld) : Prop :=
  (∀ a ∈ w.answered, a.2.Static) ∧ w.RowTops ∧
  ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, w.versionOf x.1 = x.2.1 → w.readAllOf x.1 = none → ∀ c, w.chatOf x.1 = some c →
    x.2.2.2.Nodup ∧ (∀ id ∈ x.2.2.2, 1 ≤ id ∧ id ≤ c.top) ∧ ∀ id, (id ∈ x.2.2.2 ↔ id ∈ c.server) ∨ w.exempt c id

theorem RowsInv.rowsOk {w : CounterWorld} (h : RowsInv w) (hb : CtBase w) : w.RowsOk :=
  ⟨h.stat, hb.rows, fun a ha x hx hv hr c hc =>
    ⟨(h.recs a ha x hx).nodup, (h.recs a ha x hx).within c hc, ((h.recs a ha x hx).live hv hr c hc).snap⟩⟩

/-! ### Carrying a record across a move -/

/-- A chat change that keeps what a live record reads: the server, the events and the local reads; the index's members
and no id newly known; the excused ids grown; every push of the key kept, or its id excused. -/
theorem LiveOk.keep {w w' : CounterWorld} {c c' : CtChat} {a : Nat} {S : List Nat} (h : LiveOk w c a S)
    (hkey : c'.key = c.key) (hserver : c'.server = c.server) (hevents : c'.lastEvent = c.lastEvent)
    (hreads : c'.pendingReads = c.pendingReads)
    (hidx : ∀ i', c'.index = some i' → ∃ i, c.index = some i ∧ i'.members = i.members ∧
      ∀ id, i'.known id = true → i.known id = true)
    (hex : ∀ x ∈ c.excused, x ∈ c'.excused)
    (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes ∨ p.id ∈ c'.excused) : LiveOk w' c' a S := by
  have hseen : ∀ id, c'.seenBy id a = c.seenBy id a := fun id => by unfold CtChat.seenBy; rw [hevents]
  have hex' : ∀ id, w.exempt c id → w'.exempt c' id := by
    intro id he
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
    · right; right; rw [hreads]; exact he
  refine ⟨fun id hs => ?_, fun i' hi' id hk => ?_, fun id => ?_⟩
  · rw [hserver]; exact h.seen id (by rw [← hseen]; exact hs)
  · obtain ⟨i, hi, hm, hkn⟩ := hidx i' hi'
    rcases h.index i hi id (hkn id hk) with h1 | h1 | h1 | ⟨p, hp, hpk, hpi, hps⟩
    · left; rw [hm]; exact h1
    · right; left; exact hex id h1
    · right; right; left; rw [hreads]; exact h1
    · rcases hpush p hp hpk with hp2 | hp2
      · right; right; right; exact ⟨p, hp2, by rw [hpk, hkey], hpi, hps⟩
      · right; left; rw [← hpi]; exact hp2
  · rcases h.snap id with h1 | h1
    · left; rw [hserver]; exact h1
    · right; exact hex' id h1

/-- The same chat, every push of its key kept. -/
theorem LiveOk.pushes {w w' : CounterWorld} {c : CtChat} {a : Nat} {S : List Nat} (h : LiveOk w c a S)
    (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes) : LiveOk w' c a S :=
  h.keep rfl rfl rfl rfl (fun i' hi' => ⟨i', hi', rfl, fun _ h => h⟩) (fun _ h => h) (fun p hp hk => Or.inl (hpush p hp hk))

/-- A record carried across a move: its key's version grown, its top grown, and where it is live after, live before
with its clauses carried. -/
theorem CtRecOk.step {w w' : CounterWorld} {k : Key} {V : Option Nat} {a : Nat} {S : List Nat} (h : CtRecOk w k V a S)
    (hver : VerGrow (w.versionOf k) (w'.versionOf k))
    (htop : ∀ c', w'.chatOf k = some c' → ∃ c, w.chatOf k = some c ∧ c.top ≤ c'.top)
    (hlive : w'.versionOf k = V → w'.readAllOf k = none → ∀ c', w'.chatOf k = some c' →
      w.versionOf k = V ∧ w.readAllOf k = none ∧ ∃ c, w.chatOf k = some c ∧ (LiveOk w c a S → LiveOk w' c' a S)) :
    CtRecOk w' k V a S := by
  refine ⟨h.ver.grow hver, h.nodup, fun c' hc' id hid => ?_, fun hv hr c' hc' => ?_⟩
  · obtain ⟨c, hc, ht⟩ := htop c' hc'
    have := h.within c hc id hid
    exact ⟨this.1, Nat.le_trans this.2 ht⟩
  · obtain ⟨hv0, hr0, c, hc, hl⟩ := hlive hv hr c' hc'
    exact hl (h.live hv0 hr0 c hc)

/-- A record whose key's version moved: never live again. -/
theorem CtRecOk.moved {w w' : CounterWorld} {k : Key} {V : Option Nat} {a : Nat} {S : List Nat} (h : CtRecOk w k V a S)
    (hgt : VerGt (w.versionOf k) (w'.versionOf k))
    (htop : ∀ c', w'.chatOf k = some c' → ∃ c, w.chatOf k = some c ∧ c.top ≤ c'.top) : CtRecOk w' k V a S :=
  h.step hgt.grow htop (fun hv => absurd hv (VerGt.ne h.ver hgt))

/-! ### What a chat change does to a record -/

/-- What a move does to the chat of a record's key: its top kept or grown; and its version moved, or a read-all stored
after it with its version not fallen, or its version and read-all kept with a live record's clauses carried. -/
def ChatStep (w w' : CounterWorld) (a : Nat) (S : List Nat) (c c' : CtChat) : Prop :=
  c.top ≤ c'.top ∧ (VerGt c.version c'.version ∨ (VerGrow c.version c'.version ∧ c'.readAll.isSome = true) ∨
    (c'.version = c.version ∧ c'.readAll = c.readAll ∧ (LiveOk w c a S → LiveOk w' c' a S)))

theorem ChatStep.grow {w w' : CounterWorld} {a : Nat} {S : List Nat} {c c' : CtChat} (h : ChatStep w w' a S c c') :
    VerGrow c.version c'.version := by
  rcases h.2 with h | ⟨h, _⟩ | ⟨h, _⟩
  · exact h.grow
  · exact h
  · exact VerGrow.of_eq h

/-- A record carried across a move that changes its key's chat by `g` (the identity for a key the move leaves). -/
theorem CtRecOk.chat {w w' : CounterWorld} {k : Key} {V : Option Nat} {a : Nat} {S : List Nat} (h : CtRecOk w k V a S)
    {g : CtChat → CtChat} (hc : w'.chatOf k = (w.chatOf k).map g)
    (hs : ∀ c, w.chatOf k = some c → ChatStep w w' a S c (g c)) : CtRecOk w' k V a S := by
  have hv : ∀ W : CounterWorld, W.versionOf k = (W.chatOf k).bind (·.version) := fun _ => rfl
  have hr : ∀ W : CounterWorld, W.readAllOf k = (W.chatOf k).bind (·.readAll) := fun _ => rfl
  cases hco : w.chatOf k with
  | none =>
    rw [hco] at hc
    refine h.step (VerGrow.of_eq (by rw [hv, hv, hc, hco]; rfl)) (fun c' hc' => by rw [hc] at hc'; cases hc')
      (fun _ _ c' hc' => by rw [hc] at hc'; cases hc')
  | some c =>
    rw [hco] at hc
    have hst := hs c hco
    have hv' : w'.versionOf k = (g c).version := by rw [hv, hc]; rfl
    have hv0 : w.versionOf k = c.version := by rw [hv, hco]; rfl
    have hr' : w'.readAllOf k = (g c).readAll := by rw [hr, hc]; rfl
    have hr0 : w.readAllOf k = c.readAll := by rw [hr, hco]; rfl
    have htop : ∀ c', w'.chatOf k = some c' → ∃ c0, w.chatOf k = some c0 ∧ c0.top ≤ c'.top := by
      intro c' hc'; rw [hc] at hc'; cases hc'; exact ⟨c, hco, hst.1⟩
    rcases hst.2 with hgt | ⟨hg, hra⟩ | ⟨hve, hra, hl⟩
    · rw [← hv0, ← hv'] at hgt; exact h.moved hgt htop
    · refine h.step (by rw [hv0, hv']; exact hg) htop (fun _ hr2 => ?_)
      rw [hr'] at hr2; rw [hr2] at hra; cases hra
    · refine h.step (by rw [hv0, hv', hve]; exact VerGrow.refl _) htop (fun hv2 hr2 c' hc' => ?_)
      rw [hc] at hc'; cases hc'
      refine ⟨by rw [hv0, ← hve, ← hv']; exact hv2, by rw [hr0, ← hra, ← hr']; exact hr2, c, hco, hl⟩

/-- A key the move leaves: its chat, and every push of it, kept. -/
theorem CtRecOk.same {w w' : CounterWorld} {k : Key} {V : Option Nat} {a : Nat} {S : List Nat} (h : CtRecOk w k V a S)
    (hc : w'.chatOf k = w.chatOf k) (hpush : ∀ p ∈ w.pushes, p.key = k → p ∈ w'.pushes) : CtRecOk w' k V a S := by
  refine h.chat (g := id) (by rw [hc]; cases w.chatOf k <;> rfl) (fun c hc0 => ?_)
  have hk := (CounterWorld.chatOf_mem hc0).2
  exact ⟨Nat.le_refl _, Or.inr (Or.inr ⟨rfl, rfl, fun hl => hl.pushes (fun p hp hpk => hpush p hp (hpk.trans hk))⟩)⟩

/-- A chat change that keeps what a live record reads (`LiveOk.keep`'s conditions), its version kept or moved. -/
theorem chatStep_keep {w w' : CounterWorld} {a : Nat} {S : List Nat} {c c' : CtChat}
    (htop : c.top ≤ c'.top) (hver : VerGt c.version c'.version ∨ c'.version = c.version) (hra : c'.readAll = c.readAll)
    (hkey : c'.key = c.key) (hserver : c'.server = c.server) (hevents : c'.lastEvent = c.lastEvent)
    (hreads : c'.pendingReads = c.pendingReads)
    (hidx : c'.version = c.version → ∀ i', c'.index = some i' → ∃ i, c.index = some i ∧ i'.members = i.members ∧
      ∀ id, i'.known id = true → i.known id = true)
    (hex : ∀ x ∈ c.excused, x ∈ c'.excused)
    (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes ∨ p.id ∈ c'.excused) : ChatStep w w' a S c c' := by
  refine ⟨htop, ?_⟩
  rcases hver with hgt | hve
  · exact Or.inl hgt
  · exact Or.inr (Or.inr ⟨hve, hra, fun hl => hl.keep hkey hserver hevents hreads (hidx hve) hex hpush⟩)

/-- More excused ids after a chat step: still one. -/
theorem ChatStep.excuse {w w' : CounterWorld} {a : Nat} {S : List Nat} {c c' : CtChat} (h : ChatStep w w' a S c c')
    (ex : List Nat) : ChatStep w w' a S c { c' with excused := excuseAll c'.excused ex } := by
  refine ⟨h.1, ?_⟩
  rcases h.2 with h2 | h2 | ⟨hve, hra, hl⟩
  · exact Or.inl h2
  · exact Or.inr (Or.inl h2)
  · refine Or.inr (Or.inr ⟨hve, hra, fun hl0 => (hl hl0).keep rfl rfl rfl rfl
      (fun i' hi' => ⟨i', hi', rfl, fun _ h => h⟩) (fun x hx => mem_excuseAll hx) (fun p hp _ => Or.inl hp)⟩)

/-! ### Events, pushes -/

theorem ct_mem_eraseIdx_of_ne {α : Type} {l : List α} {i : Nat} {p q : α} (hq : q ∈ l) (hi : l[i]? = some p)
    (hne : q ≠ p) : q ∈ l.eraseIdx i := by
  obtain ⟨j, hj, rfl⟩ := List.getElem_of_mem hq
  have hij : j ≠ i := by
    intro he; subst he
    rw [List.getElem?_eq_getElem hj] at hi
    exact hne (Option.some.inj hi)
  exact List.mem_eraseIdx_iff_getElem.mpr ⟨j, hj, hij, rfl⟩

/-- An id's latest event, its place: what `seenBy` reads. -/
theorem seenBy_of_mem {c : CtChat} (hev : (c.lastEvent.map (·.1)).Nodup) {x s : Nat} (hm : (x, s) ∈ c.lastEvent)
    (a : Nat) : c.seenBy x a = decide (s < a) := by
  unfold CtChat.seenBy
  have hsome : (c.lastEvent.find? (·.1 == x)).isSome = true := List.find?_isSome.mpr ⟨(x, s), hm, by simp⟩
  obtain ⟨e, he⟩ := Option.isSome_iff_exists.mp hsome
  have he1 : e.1 = x := by simpa using List.find?_some he
  have hem := List.mem_of_find?_eq_some he
  have : e = (x, s) := CounterWorld.eq_of_nodup_map hev hem hm (by simp [he1])
  rw [he, this]

theorem seenBy_touch_self (c : CtChat) (x seq a : Nat) (ha : a ≤ seq) : (c.touch [x] seq).seenBy x a = false := by
  unfold CtChat.seenBy CtChat.touch
  simp only [List.map_cons, List.map_nil, List.cons_append, List.nil_append, List.find?_cons, beq_self_eq_true]
  simp; omega

theorem find?_filter_ne {x y : Nat} (hne : y ≠ x) :
    ∀ l : List (Nat × Nat), (l.filter fun e => !([x].contains e.1)).find? (·.1 == y) = l.find? (·.1 == y)
  | [] => rfl
  | e :: l => by
    by_cases hex : e.1 = x
    · rw [List.filter_cons_of_neg (by simp [hex]), find?_filter_ne hne l,
        List.find?_cons_of_neg (by simp; omega)]
    · rw [List.filter_cons_of_pos (by simp; omega), List.find?_cons, List.find?_cons, find?_filter_ne hne l]

theorem seenBy_touch_other (c : CtChat) {x y : Nat} (hne : y ≠ x) (seq a : Nat) :
    (c.touch [x] seq).seenBy y a = c.seenBy y a := by
  unfold CtChat.seenBy CtChat.touch
  have hxy : (x == y) = false := by simpa using fun h => hne h.symm
  simp only [List.map_cons, List.map_nil, List.cons_append, List.nil_append, List.find?_cons, hxy]
  rw [find?_filter_ne hne]

/-- A server event on id `x` of a record's key: the server changed at `x` alone, `x`'s latest event after the answer, `x`
exempt after it, nothing else the record reads moved. -/
theorem LiveOk.event {w w' : CounterWorld} {c c' : CtChat} {a : Nat} {S : List Nat} (h : LiveOk w c a S) {x : Nat}
    (hkey : c'.key = c.key) (hserver : ∀ y, y ≠ x → (y ∈ c'.server ↔ y ∈ c.server))
    (hseenx : c'.seenBy x a = false) (hseen : ∀ y, y ≠ x → c'.seenBy y a = c.seenBy y a)
    (hreads : c'.pendingReads = c.pendingReads) (hindex : c'.index = c.index)
    (hex : ∀ e ∈ c.excused, e ∈ c'.excused) (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes)
    (hx : w'.exempt c' x) : LiveOk w' c' a S := by
  have hexm : ∀ id, w.exempt c id → w'.exempt c' id := by
    intro id he
    rcases he with he | he | he
    · exact Or.inl (hex id he)
    · unfold CounterWorld.inFlight at he
      obtain ⟨p, hp, rfl⟩ := List.mem_map.mp he
      have hp' := List.mem_filter.mp hp
      have hk : p.key = c.key := by simpa using hp'.2
      right; left
      unfold CounterWorld.inFlight
      exact List.mem_map.mpr ⟨p, List.mem_filter.mpr ⟨hpush p hp'.1 hk, by simp [hk, hkey]⟩, rfl⟩
    · right; right; rw [hreads]; exact he
  refine ⟨fun id hs => ?_, fun i hi id hk => ?_, fun id => ?_⟩
  · by_cases hid : id = x
    · subst hid; rw [hseenx] at hs; cases hs
    · rw [hserver id hid]; exact h.seen id (by rw [← hseen id hid]; exact hs)
  · rw [hindex] at hi
    rcases h.index i hi id hk with h1 | h1 | h1 | ⟨p, hp, hpk, hpi, hps⟩
    · exact Or.inl h1
    · exact Or.inr (Or.inl (hex id h1))
    · exact Or.inr (Or.inr (Or.inl (by rw [hreads]; exact h1)))
    · exact Or.inr (Or.inr (Or.inr ⟨p, hpush p hp hpk, by rw [hpk, hkey], hpi, hps⟩))
  · by_cases hid : id = x
    · subst hid; exact Or.inr hx
    · rcases h.snap id with h1 | h1
      · left; rw [hserver id hid]; exact h1
      · exact Or.inr (hexm id h1)

/-- A push applied that the index takes without moving the version, its id not excused: the push is its id's latest
event (not stale), so the server counts the id as the push says and the index already had it so; the record's clauses
carry with the push gone. -/
theorem LiveOk.pushTrue {w w' : CounterWorld} {c c' : CtChat} {a : Nat} {S : List Nat} (h : LiveOk w c a S)
    {p : CtPush} (htruth : c.PushTruthAt p) (hev : (c.lastEvent.map (·.1)).Nodup)
    (hns : CounterWorld.staleFor c p = false)
    (hkey : c'.key = c.key) (hserver : c'.server = c.server) (hevents : c'.lastEvent = c.lastEvent)
    (hreads : c'.pendingReads = c.pendingReads) (hex : ∀ x ∈ c.excused, x ∈ c'.excused)
    (hidx : ∀ i', c'.index = some i' → ∃ i, c.index = some i ∧ i'.members = i.members ∧
      (∀ id, i'.known id = true → i.known id = true) ∧ i.known p.id = true ∧ (p.id ∈ i.members ↔ p.kind = .member))
    (hsome : c'.index.isSome = true)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ≠ p → q ∈ w'.pushes) : LiveOk w' c' a S := by
  obtain ⟨s, hs, hle, htr⟩ := htruth
  have hseq : s = p.seq := by
    unfold CounterWorld.staleFor at hns
    have hsome' : (c.lastEvent.find? (·.1 == p.id)).isSome = true := List.find?_isSome.mpr ⟨(p.id, s), hs, by simp⟩
    obtain ⟨e, he⟩ := Option.isSome_iff_exists.mp hsome'
    have he1 : e.1 = p.id := by simpa using List.find?_some he
    have : e = (p.id, s) := CounterWorld.eq_of_nodup_map hev (List.mem_of_find?_eq_some he) hs (by simp [he1])
    rw [he, this] at hns
    simp at hns; omega
  have hsrv := htr hseq
  have hsb : c.seenBy p.id a = decide (p.seq < a) := by rw [seenBy_of_mem hev hs, hseq]
  have hseen' : ∀ id, c'.seenBy id a = c.seenBy id a := fun id => by unfold CtChat.seenBy; rw [hevents]
  obtain ⟨i', hi'⟩ := Option.isSome_iff_exists.mp hsome
  obtain ⟨i, hi, hm, hkn, hkp, hmp⟩ := hidx i' hi'
  -- the push's id: the index's side, the snapshot's side
  have hpid : (p.id ∈ S ↔ p.id ∈ c.server) ∨ p.id ∈ c.excused ∨ p.id ∈ c.pendingReads ∨
      ∃ q ∈ w'.pushes, q.key = c'.key ∧ q.id = p.id ∧ q.seq < a := by
    by_cases hsa : p.seq < a
    · left; exact h.seen p.id (by rw [hsb]; simp [hsa])
    · rcases h.index i hi p.id hkp with h1 | h1 | h1 | ⟨q, hq, hqk, hqi, hqs⟩
      · left; rw [hsrv, ← hmp]; exact h1.symm
      · exact Or.inr (Or.inl h1)
      · exact Or.inr (Or.inr (Or.inl h1))
      · have hne : q ≠ p := by rintro rfl; exact hsa hqs
        exact Or.inr (Or.inr (Or.inr ⟨q, hpush q hq hqk hne, by rw [hqk, hkey], hqi, hqs⟩))
  have hinf : ∀ id, id ∈ w.inFlight c.key → id ≠ p.id → id ∈ w'.inFlight c'.key := by
    intro id hid hne
    unfold CounterWorld.inFlight at hid ⊢
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hid
    have hq' := List.mem_filter.mp hq
    have hk : q.key = c.key := by simpa using hq'.2
    have hqp : q ≠ p := by rintro rfl; exact hne rfl
    exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨hpush q hq'.1 hk hqp, by simp [hk, hkey]⟩, rfl⟩
  refine ⟨fun id hsd => ?_, fun j hj id hk => ?_, fun id => ?_⟩
  · rw [hserver]; exact h.seen id (by rw [← hseen' id]; exact hsd)
  · rw [hi'] at hj; cases hj
    by_cases hid : id = p.id
    · subst hid
      rcases hpid with h1 | h1 | h1 | h1
      · left; rw [hm]; exact hmp.trans (hsrv.symm.trans h1.symm)
      · exact Or.inr (Or.inl (hex _ h1))
      · exact Or.inr (Or.inr (Or.inl (by rw [hreads]; exact h1)))
      · exact Or.inr (Or.inr (Or.inr h1))
    · rcases h.index i hi id (hkn id hk) with h1 | h1 | h1 | ⟨q, hq, hqk, hqi, hqs⟩
      · left; rw [hm]; exact h1
      · exact Or.inr (Or.inl (hex id h1))
      · exact Or.inr (Or.inr (Or.inl (by rw [hreads]; exact h1)))
      · have hne : q ≠ p := by rintro rfl; exact hid hqi.symm
        exact Or.inr (Or.inr (Or.inr ⟨q, hpush q hq hqk hne, by rw [hqk, hkey], hqi, hqs⟩))
  · by_cases hid : id = p.id
    · subst hid
      rcases hpid with h1 | h1 | h1 | ⟨q, hq, hqk, hqi, _⟩
      · left; rw [hserver]; exact h1
      · exact Or.inr (Or.inl (hex _ h1))
      · exact Or.inr (Or.inr (Or.inr (by rw [hreads]; exact h1)))
      · right; right; left
        unfold CounterWorld.inFlight
        exact List.mem_map.mpr ⟨q, List.mem_filter.mpr ⟨hq, by simp [hqk]⟩, hqi⟩
    · rcases h.snap id with h1 | h1 | h1 | h1
      · left; rw [hserver]; exact h1
      · exact Or.inr (Or.inl (hex id h1))
      · exact Or.inr (Or.inr (Or.inl (hinf id h1 hid)))
      · exact Or.inr (Or.inr (Or.inr (by rw [hreads]; exact h1)))

/-! ### The index: what it knows kept, or its version moved (`versions_move`) -/

namespace CounterIndex

theorem write_ver_true (i : CounterIndex) (count : Nat) (b rp : Bool) :
    (i.write count b true rp).version = i.version + 1 := by
  unfold write bump; dsimp only; split
  · simp
  · split <;> simp

theorem known_eq {i j : CounterIndex} (hm : j.members = i.members) (hn : j.nonMembers = i.nonMembers)
    (hh : j.holes = i.holes) (id : Nat) : j.known id = i.known id := by
  unfold known inHole; rw [hm, hn, hh]

theorem known_mono {i j : CounterIndex} (hm : j.members = i.members) (hh : j.holes = i.holes)
    (hn : ∀ x ∈ j.nonMembers, x ∈ i.nonMembers) {id : Nat} (hk : j.known id = true) : i.known id = true := by
  unfold known at hk ⊢
  have hin : j.inHole id = i.inHole id := by unfold inHole; rw [hh]
  rw [hin, hm] at hk
  cases hnm : j.nonMembers.contains id
  · rw [hnm, Bool.or_false] at hk
    rw [hk]; rfl
  · have := hn id (List.contains_iff_mem.mp hnm)
    rw [List.contains_iff_mem.mpr this]; simp

theorem known_of_mem {i : CounterIndex} {x : Nat} (h : x ∈ i.members) : i.known x = true := by
  unfold known; rw [List.contains_iff_mem.mpr h]; simp

theorem mem_of_prior_member {i : CounterIndex} {x : Nat} (h : i.prior x = .member) : x ∈ i.members := by
  unfold prior at h
  split at h
  · rename_i hc; exact List.contains_iff_mem.mp hc
  · split at h
    · cases h
    · split at h <;> cases h

theorem known_of_prior_nonMember {i : CounterIndex} {x : Nat} (h : i.prior x = .knownNonMember) :
    i.known x = true := by
  unfold prior at h
  unfold known
  split at h
  · cases h
  · split at h
    · rename_i hn; rw [hn]; simp
    · split at h
      · cases h
      · rename_i hh; simp [hh]

/-- A confirmation keeps what the index knows and its version, or drops the holes and moves it. -/
theorem setConfirmed_cases (i : CounterIndex) (b : Bool) :
    ((i.setConfirmed b).version = i.version ∧ (i.setConfirmed b).members = i.members ∧
      (i.setConfirmed b).nonMembers = i.nonMembers ∧ (i.setConfirmed b).holes = i.holes) ∨
    (i.setConfirmed b).version = i.version + 1 := by
  unfold setConfirmed write bump; dsimp only
  split
  · left; simp
  · split
    · right; simp
    · left; simp

/-- An id's membership kept as it was (the index unchanged, the id known, a member exactly as asked), or the version
moved. -/
theorem setMember_cases (i : CounterIndex) (x : Nat) (b : Bool) :
    (i.setMember x b = i ∧ (x ∈ i.members ↔ b = true) ∧ i.known x = true) ∨
      (i.setMember x b).version = i.version + 1 := by
  unfold setMember setMemberWith
  split
  · rename_i hp; left
    have hm := mem_of_prior_member hp
    exact ⟨rfl, ⟨fun _ => rfl, fun _ => hm⟩, known_of_mem hm⟩
  · rename_i hp; left
    exact ⟨rfl, ⟨fun hm => absurd hm (not_mem_of_prior (by rw [hp]; simp)), fun h => by cases h⟩,
      known_of_prior_nonMember hp⟩
  · right; split
    · exact write_ver_true _ _ _ _
    · exact write_ver_true _ _ _ _
  · right; split
    · exact write_ver_true _ _ _ _
    · exact write_ver_true _ _ _ _
  · right; exact write_ver_true _ _ _ _
  · right; exact write_ver_true _ _ _ _

/-- A delete keeps the members, the holes and the version (the id no member, known; a recorded non-member may be
forgotten), or moves the version. -/
theorem delete_cases (i : CounterIndex) (x : Nat) :
    (x ∉ i.members ∧ i.known x = true ∧ (i.delete x).members = i.members ∧ (i.delete x).version = i.version ∧
      (i.delete x).holes = i.holes ∧ (∀ y ∈ (i.delete x).nonMembers, y ∈ i.nonMembers) ∧
      (i.delete x).count = i.count) ∨
      (i.delete x).version = i.version + 1 := by
  unfold delete
  split
  · right; exact write_ver_true _ _ _ _
  · rename_i hm
    have hm' : x ∉ i.members := fun h => hm (List.contains_iff_mem.mpr h)
    split
    · rename_i hn
      left
      exact ⟨hm', by unfold known; rw [hn]; simp, rfl, rfl, rfl, fun y hy => List.mem_of_mem_erase hy, rfl⟩
    · split
      · rename_i hh
        left
        exact ⟨hm', by unfold known; rw [hh]; rfl, rfl, rfl, rfl, fun y hy => hy, rfl⟩
      · split
        · right; exact write_ver_true _ _ _ _
        · right; exact write_ver_true _ _ _ _

theorem resetFrom_ver_gt (v top count : Nat) (b : Bool) (ids : List Nat) :
    v < (resetFrom v top count b ids).version := by
  unfold resetFrom; dsimp only
  refine Nat.lt_of_lt_of_le ?_ (ver_finish _)
  refine Nat.lt_of_lt_of_le ?_ (ver_foldl_setMemberWith _ _ _ _ _ _)
  rw [write_ver_true]; exact Nat.lt_succ_self _

end CounterIndex

/-! ### Chat steps of the writes -/

theorem chatStep_setConfirmed {w w' : CounterWorld} {a : Nat} {S : List Nat} (c : CtChat) (b : Bool)
    (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes) :
    ChatStep w w' a S c (c.withIndex (·.setConfirmed b)) := by
  cases hi : c.index with
  | none =>
    refine chatStep_keep (Nat.le_refl _) (Or.inr ?_) rfl rfl rfl rfl rfl (fun _ i' hi' => ?_) (fun _ h => h)
      (fun p hp hk => Or.inl (hpush p hp hk))
    · simp [CtChat.version, CtChat.withIndex, hi]
    · simp [CtChat.withIndex, hi] at hi'
  | some i =>
    rcases CounterIndex.setConfirmed_cases i b with ⟨hv, hm, hn, hh⟩ | hv
    · refine chatStep_keep (Nat.le_refl _) (Or.inr ?_) rfl rfl rfl rfl rfl (fun _ i' hi' => ?_) (fun _ h => h)
        (fun p hp hk => Or.inl (hpush p hp hk))
      · simp [CtChat.version, CtChat.withIndex, hi, hv]
      · simp only [CtChat.withIndex, hi, Option.map_some, Option.some.injEq] at hi'
        subst hi'
        exact ⟨i, hi, hm, fun id hk => by rw [CounterIndex.known_eq hm hn hh] at hk; exact hk⟩
    · refine ⟨Nat.le_refl _, Or.inl ⟨(i.setConfirmed b).version,
        by simp [CtChat.version, CtChat.withIndex, hi], fun v hv' => ?_⟩⟩
      simp [CtChat.version, hi] at hv'; omega

theorem chatStep_resetTo {w w' : CounterWorld} {a : Nat} {S : List Nat} (c : CtChat) (count top : Nat) (tc : Bool)
    (at' : Nat) : ChatStep w w' a S c (c.resetTo count top tc at') := by
  refine ⟨Nat.le_refl _, Or.inl ⟨_, rfl, fun v hv => ?_⟩⟩
  unfold CtChat.version at hv
  obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hv
  show i.version < (CounterIndex.resetFrom ((c.index.map (·.version)).getD 0) top count true
    (if tc then [top] else [])).version
  rw [hi]; exact CounterIndex.resetFrom_ver_gt _ _ _ _ _

theorem chatStep_writeAnswer {w w' : CounterWorld} {a : Nat} {S : List Nat} (c : CtChat) (kind : WriteKind)
    (count top : Nat) (tc : Bool) (at' : Nat) (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes) :
    ChatStep w w' a S c (c.writeAnswer kind count top tc at') := by
  unfold CtChat.writeAnswer
  split
  · exact ⟨Nat.le_refl _, Or.inr (Or.inr ⟨rfl, rfl, fun hl => hl.pushes hpush⟩)⟩
  · split
    · exact chatStep_setConfirmed c false hpush
    · split
      · split
        · exact chatStep_setConfirmed c true hpush
        · exact chatStep_resetTo c _ _ _ _
      · exact chatStep_resetTo c _ _ _ _

/-! ### A push applied -/

/-- What a push does to the index. -/
def pushIdx (p : CtPush) (i : CounterIndex) : CounterIndex :=
  match p.kind with
  | .member => i.setMember p.id true
  | .seen => i.setMember p.id false
  | .deleted => i.delete p.id

theorem applyPush_pushIdx (c : CtChat) (p : CtPush) (hk : CounterWorld.keptOut c p = false) :
    CounterWorld.applyPush c p = (CtChat.applyPushPre c p).withIndex (pushIdx p) := by
  obtain ⟨k, x, kind, seq⟩ := p
  rw [CtChat.applyPush_eq, if_neg (by simp [hk])]
  cases kind <;> rfl

/-- A kept-out push (`CounterWorld.keptOut`: a `member` push of an id read here, not yet acknowledged). -/
theorem applyPush_kept (c : CtChat) (p : CtPush) (hk : CounterWorld.keptOut c p = true) :
    CounterWorld.applyPush c p = (CtChat.applyPushPre c p).withIndex (CtChat.keptStep p) := by
  rw [CtChat.applyPush_eq, if_pos hk]

/-- A kept-out push's step moves the version. -/
theorem keptStep_version (p : CtPush) (i : CounterIndex) : i.version < (CtChat.keptStep p i).version := by
  have h1 : (CtChat.keptStep p i).version = (i.setMember p.id false).version + 1 := by
    unfold CtChat.keptStep CounterIndex.setConfirmed CounterIndex.write CounterIndex.touch CounterIndex.bump
    repeat' split
    all_goals simp_all
  rw [h1]
  have := CounterIndex.ver_setMember i p.id false
  omega

theorem pushIdx_cases (p : CtPush) (i : CounterIndex) :
    (pushIdx p i).version = i.version + 1 ∨ ((pushIdx p i).members = i.members ∧ (pushIdx p i).holes = i.holes ∧
      (∀ y ∈ (pushIdx p i).nonMembers, y ∈ i.nonMembers) ∧ (pushIdx p i).version = i.version ∧
      i.known p.id = true ∧ (p.id ∈ i.members ↔ p.kind = .member)) := by
  obtain ⟨k, x, kind, seq⟩ := p
  cases kind with
  | member =>
    simp only [pushIdx]
    rcases CounterIndex.setMember_cases i x true with ⟨he, hm, hk⟩ | hv
    · right; rw [he]; exact ⟨rfl, rfl, fun y hy => hy, rfl, hk, ⟨fun _ => trivial, fun _ => hm.mpr rfl⟩⟩
    · exact Or.inl hv
  | seen =>
    simp only [pushIdx]
    rcases CounterIndex.setMember_cases i x false with ⟨he, hm, hk⟩ | hv
    · right; rw [he]
      exact ⟨rfl, rfl, fun y hy => hy, rfl, hk, ⟨fun h => absurd (hm.mp h) (by simp), fun h => by cases h⟩⟩
    · exact Or.inl hv
  | deleted =>
    simp only [pushIdx]
    rcases CounterIndex.delete_cases i x with ⟨hm, hk, hmm, hv, hh, hn, _⟩ | hv
    · right; exact ⟨hmm, hh, hn, hv, hk, ⟨fun h => absurd h hm, fun h => by cases h⟩⟩
    · exact Or.inl hv

theorem applyPushPre_readAll (c : CtChat) (p : CtPush) : (CtChat.applyPushPre c p).readAll = c.readAll := by
  unfold CtChat.applyPushPre; split <;> rfl

/-- A push applied to its key's chat (`hpush`: every other push of the key stays in flight). -/
theorem chatStep_applyPush {w w' : CounterWorld} {a : Nat} {S : List Nat} {p : CtPush} (c : CtChat)
    (htruth : c.PushTruthAt p) (hev : (c.lastEvent.map (·.1)).Nodup)
    (hpush : ∀ q ∈ w.pushes, q.key = c.key → q ≠ p → q ∈ w'.pushes) :
    ChatStep w w' a S c (CounterWorld.applyPush c p) := by
  cases hkept : CounterWorld.keptOut c p
  case true =>
    -- Kept out: the version moves (or a key without stats ignores it, excused).
    rw [applyPush_kept c p hkept]
    obtain ⟨hk1, hs1, ht1, he1, hi1, hr1, hx1⟩ := CtChat.applyPushPre_parts c p
    have hra1 := applyPushPre_readAll c p
    have htop : c.top ≤ ((CtChat.applyPushPre c p).withIndex (CtChat.keptStep p)).top := Nat.le_of_eq ht1.symm
    cases hci : c.index with
    | none =>
      have hx : p.id ∈ (CtChat.applyPushPre c p).excused := by
        unfold CtChat.applyPushPre; rw [if_pos (by simp [hci])]; exact mem_excuseAll_ids (List.mem_singleton_self _)
      refine chatStep_keep htop (Or.inr ?_) hra1 hk1 hs1 he1 hr1 (fun _ i' hi' => ?_) hx1 ?_
      · simp [CtChat.version, CtChat.withIndex, hi1, hci]
      · simp [CtChat.withIndex, hi1, hci] at hi'
      · intro q hq hqk
        by_cases hqp : q = p
        · right; subst hqp; exact hx
        · left; exact hpush q hq hqk hqp
    | some i =>
      refine ⟨htop, Or.inl ⟨(CtChat.keptStep p i).version, by simp [CtChat.version, CtChat.withIndex, hi1, hci],
        fun v hv' => ?_⟩⟩
      simp [CtChat.version, hci] at hv'
      subst hv'
      exact keptStep_version p i
  rw [applyPush_pushIdx c p hkept]
  obtain ⟨hk1, hs1, ht1, he1, hi1, hr1, hx1⟩ := CtChat.applyPushPre_parts c p
  have hra1 := applyPushPre_readAll c p
  have htop : c.top ≤ ((CtChat.applyPushPre c p).withIndex (pushIdx p)).top := Nat.le_of_eq ht1.symm
  cases hci : c.index with
  | none =>
    have hx : p.id ∈ (CtChat.applyPushPre c p).excused := by
      unfold CtChat.applyPushPre; rw [if_pos (by simp [hci])]; exact mem_excuseAll_ids (List.mem_singleton_self _)
    refine chatStep_keep htop (Or.inr ?_) hra1 hk1 hs1 he1 hr1 (fun _ i' hi' => ?_) hx1 ?_
    · simp [CtChat.version, CtChat.withIndex, hi1, hci]
    · simp [CtChat.withIndex, hi1, hci] at hi'
    · intro q hq hqk
      by_cases hqp : q = p
      · right; subst hqp; exact hx
      · left; exact hpush q hq hqk hqp
  | some i =>
    rcases pushIdx_cases p i with hv | ⟨hm, hh, hn, hv, hkp, hmp⟩
    · refine ⟨htop, Or.inl ⟨(pushIdx p i).version, by simp [CtChat.version, CtChat.withIndex, hi1, hci],
        fun v hv' => ?_⟩⟩
      simp [CtChat.version, hci] at hv'; omega
    · have hver : ((CtChat.applyPushPre c p).withIndex (pushIdx p)).version = c.version := by
        simp [CtChat.version, CtChat.withIndex, hi1, hci, hv]
      have hidx' : ∀ i', ((CtChat.applyPushPre c p).withIndex (pushIdx p)).index = some i' → i' = pushIdx p i := by
        intro i' hi'; simp only [CtChat.withIndex, hi1, hci, Option.map_some, Option.some.injEq] at hi'; exact hi'.symm
      by_cases hpre : p.id ∈ (CtChat.applyPushPre c p).excused
      · refine chatStep_keep htop (Or.inr hver) hra1 hk1 hs1 he1 hr1 (fun _ i' hi' => ?_) hx1 ?_
        · rw [hidx' i' hi']
          exact ⟨i, hci, hm, fun id hk => CounterIndex.known_mono hm hh hn hk⟩
        · intro q hq hqk
          by_cases hqp : q = p
          · right; subst hqp; exact hpre
          · left; exact hpush q hq hqk hqp
      · have hns : CounterWorld.staleFor c p = false := by
          cases hst : CounterWorld.staleFor c p
          · rfl
          · exfalso; apply hpre
            unfold CtChat.applyPushPre; rw [if_pos (by simp [hst])]
            exact mem_excuseAll_ids (List.mem_singleton_self _)
        refine ⟨htop, Or.inr (Or.inr ⟨hver, hra1, fun hl => hl.pushTrue htruth hev hns hk1 hs1 he1 hr1 hx1
          (fun i' hi' => ?_) (by simp [CtChat.withIndex, hi1, hci]) hpush⟩)⟩
        rw [hidx' i' hi']
        exact ⟨i, hci, hm, fun id hk => CounterIndex.known_mono hm hh hn hk, hkp, hmp⟩

/-! ### A server event -/

theorem chatStep_event {w w' : CounterWorld} {a : Nat} {S : List Nat} (c : CtChat) (x seq : Nat) (ha : a ≤ seq)
    (srv : List Nat → List Nat) (hsrv : ∀ y, y ≠ x → (y ∈ srv c.server ↔ y ∈ c.server)) (d : Bool)
    (hpush : ∀ p ∈ w.pushes, p.key = c.key → p ∈ w'.pushes) (hx : d = false ∨ x ∈ w'.inFlight c.key) :
    ChatStep w w' a S c { (c.touch [x] seq) with server := srv c.server, top := max c.top x, excused := if d then c.excused else excuseAll c.excused [x] } := by
  refine ⟨Nat.le_max_left _ _, Or.inr (Or.inr ⟨rfl, rfl, fun hl => hl.event rfl hsrv ?_ ?_ rfl rfl ?_ hpush ?_⟩)⟩
  · exact seenBy_touch_self c x seq a ha
  · intro y hy; exact seenBy_touch_other c hy seq a
  · intro e he; split
    · exact he
    · exact mem_excuseAll he
  · rcases hx with hd | hf
    · left; subst hd; exact mem_excuseAll_ids (List.mem_singleton_self _)
    · right; left; exact hf

/-! ### The rows' invariant across the world's moves -/

/-- Every record's answer is placed at most at the world's next place. -/
theorem snaps_at_le {w : CounterWorld} (hb : CtBase w) : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq := by
  intro a ha x hx
  apply hb.fresh.2
  unfold CounterWorld.answeredAts
  refine List.mem_flatMap.mpr ⟨a, ha, ?_⟩
  obtain ⟨t, ans⟩ := a
  cases ans with
  | confirm rows =>
    obtain ⟨r, hr, rfl⟩ := List.mem_map.mp hx
    exact List.mem_map.mpr ⟨r, hr, rfl⟩
  | fill k lo hi page count at' version seen =>
    simp only [CtAnswer.snaps, List.mem_singleton] at hx
    subst hx; exact List.mem_singleton_self _
  | read k v => simp [CtAnswer.snaps] at hx

/-- A move that keeps the chats and every push, and adds no record (requests kept, or carrying current versions). -/
theorem RowsInv.of_chats {w w' : CounterWorld} (h : RowsInv w) (hch : w'.chats = w.chats)
    (hpu : ∀ p ∈ w.pushes, p ∈ w'.pushes) (hans : ∀ a ∈ w'.answered, a ∈ w.answered)
    (hreq : ∀ q ∈ w'.requests, q ∈ w.requests ∨ ∀ kv ∈ q.2.2, kv.2 = w.versionOf kv.1) : RowsInv w' := by
  have hc : ∀ k, w'.chatOf k = w.chatOf k := chatOf_of_chats hch
  have hv : ∀ k, w'.versionOf k = w.versionOf k := fun k => by unfold CounterWorld.versionOf; rw [hc]
  refine ⟨fun c hc' => h.pend c (by rw [← hch]; exact hc'), fun q hq kv hkv => ?_, fun a ha => h.stat a (hans a ha),
    fun a ha x hx => (h.recs a (hans a ha) x hx).same (hc _) (fun p hp _ => hpu p hp)⟩
  rw [hv]
  rcases hreq q hq with hq | hq
  · exact h.reqs q hq kv hkv
  · rw [hq kv hkv]; exact VerLe.refl _

/-- A move that changes the chats at key `k0` by `F` (as `update`), adds no record and keeps the requests (or adds
ones carrying current versions), keeps every push of another key, and steps `k0`'s chat by `F` (`ChatStep`) for every
record placed at most at the world's next place. -/
theorem RowsInv.update {w w' : CounterWorld} (h : RowsInv w) (k0 : Key) {F : CtChat → CtChat}
    (hF : ∀ c, (F c).key = c.key) (hch : w'.chats = (w.update k0 F).chats)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq)
    (hpu : ∀ p ∈ w.pushes, p.key ≠ k0 → p ∈ w'.pushes)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ (a.2.snaps = [] ∧ a.2.Static))
    (hreq : ∀ q ∈ w'.requests, q ∈ w.requests)
    (hpend : ∀ c ∈ w.chats, c.key = k0 → (F c).pendingReads ≠ [] → (F c).index.isSome = true)
    (hstep : ∀ c, w.chatOf k0 = some c → ∀ a S, a ≤ w.seq → ChatStep w w' a S c (F c)) : RowsInv w' := by
  have hc : ∀ k, w'.chatOf k = (w.update k0 F).chatOf k := chatOf_of_chats hch
  have hc0 : w'.chatOf k0 = (w.chatOf k0).map F := by rw [hc]; exact chatOf_update_self w k0 hF
  have hco : ∀ k, k ≠ k0 → w'.chatOf k = w.chatOf k := fun k hk => by rw [hc]; exact chatOf_update_other w hF hk
  have hgrow : ∀ k, VerGrow (w.versionOf k) (w'.versionOf k) := by
    intro k
    by_cases hk : k = k0
    · subst hk
      unfold CounterWorld.versionOf
      rw [hc0]
      cases hck : w.chatOf k with
      | none => exact Or.inl rfl
      | some c => exact (hstep c hck 0 [] (Nat.zero_le _)).grow
    · exact VerGrow.of_eq (by unfold CounterWorld.versionOf; rw [hco k hk])
  refine ⟨fun c' hc' => ?_, fun q hq kv hkv => (h.reqs q (hreq q hq) kv hkv).grow (hgrow kv.1),
    fun a ha => (hans a ha).elim (h.stat a) (·.2), fun a ha x hx => ?_⟩
  · rw [hch] at hc'
    unfold CounterWorld.update at hc'
    obtain ⟨c, hcm, rfl⟩ := List.mem_map.mp hc'
    split
    · rename_i hk
      exact hpend c hcm (by simpa using hk)
    · exact h.pend c hcm
  · rcases hans a ha with ha' | ⟨hsn, _⟩
    · have hr := h.recs a ha' x hx
      by_cases hk : x.1 = k0
      · rw [hk] at hr ⊢
        exact hr.chat hc0 (fun c hck => hstep c hck _ _ (hfresh a ha' x hx))
      · exact hr.same (hco x.1 hk) (fun p hp hpk => hpu p hp (by rw [hpk]; exact hk))
    · rw [hsn] at hx; cases hx

/-- The same through `changeChat` (its `uncovered` ids excused). -/
theorem RowsInv.changeChat {w w' : CounterWorld} (h : RowsInv w) (k0 : Key) {f : CtChat → CtChat}
    (hf : ∀ c, (f c).key = c.key) (hch : w'.chats = (w.changeChat k0 f).chats)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq)
    (hpu : ∀ p ∈ w.pushes, p.key ≠ k0 → p ∈ w'.pushes)
    (hans : ∀ a ∈ w'.answered, a ∈ w.answered ∨ (a.2.snaps = [] ∧ a.2.Static))
    (hreq : ∀ q ∈ w'.requests, q ∈ w.requests)
    (hpend : ∀ c ∈ w.chats, c.key = k0 → (f c).pendingReads ≠ [] → (f c).index.isSome = true)
    (hstep : ∀ c, w.chatOf k0 = some c → ∀ a S, a ≤ w.seq → ChatStep w w' a S c (f c)) : RowsInv w' :=
  h.update k0 (F := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) }) (fun c => hf c)
    (by rw [hch]; rfl) hfresh hpu hans hreq hpend (fun c hck a S ha => (hstep c hck a S ha).excuse _)

/-! ### The answer: a new record is the server's, and agreement gives its index side -/

/-- Agreement, for every key (Task 7 proves it in every reachable world, jointly with the rows): while no read-all is
stored, every id the index knows and that is not exempt is a member exactly when the server counts it. -/
def CounterWorld.AgreeOk (w : CounterWorld) : Prop :=
  ∀ c ∈ w.chats, ∀ i, c.index = some i → c.readAll = none → ∀ id, i.known id = true → ¬ w.exempt c id →
    (id ∈ i.members ↔ id ∈ c.server)

/-- A record made now (the chats and pushes kept): its snapshot the server's, its version at most the key's. -/
theorem CtRecOk.fresh {w w' : CounterWorld} (hb : CtBase w) (hag : w.AgreeOk) (hch : w'.chats = w.chats)
    (hpu : w'.pushes = w.pushes) (k : Key) (V : Option Nat) (hV : VerLe (w.versionOf k) V) :
    CtRecOk w' k V w.seq ((w.chatOf k).getD { key := k }).server := by
  have hc : ∀ k, w'.chatOf k = w.chatOf k := chatOf_of_chats hch
  have hv : w'.versionOf k = w.versionOf k := by unfold CounterWorld.versionOf; rw [hc]
  refine ⟨by rw [hv]; exact hV, ?_, fun c hc' id hid => ?_, fun _ hr c hc' => ?_⟩
  · cases hck : w.chatOf k with
    | none => exact List.nodup_nil
    | some c => exact (hb.server c (CounterWorld.chatOf_mem hck).1).1
  · rw [hc] at hc'; rw [hc'] at hid
    exact (hb.server c (CounterWorld.chatOf_mem hc').1).2 id hid
  · rw [hc] at hc'
    have hcm := (CounterWorld.chatOf_mem hc').1
    have hr0 : c.readAll = none := by
      unfold CounterWorld.readAllOf at hr; rw [hc, hc'] at hr; exact hr
    rw [hc']
    refine LiveOk.pushes ⟨fun id _ => Iff.rfl, fun i hi id hk => ?_, fun id => Or.inl Iff.rfl⟩
      (fun p hp _ => by rw [hpu]; exact hp)
    by_cases hex : w.exempt c id
    · rcases hex with h1 | h1 | h1
      · exact Or.inr (Or.inl h1)
      · unfold CounterWorld.inFlight at h1
        obtain ⟨p, hp, rfl⟩ := List.mem_map.mp h1
        have hp' := List.mem_filter.mp hp
        exact Or.inr (Or.inr (Or.inr ⟨p, hp'.1, by simpa using hp'.2, rfl, hb.fresh.1 p hp'.1⟩))
      · exact Or.inr (Or.inr (Or.inl h1))
    · exact Or.inl ((hag c hcm i hi hr0 id hk hex).trans Iff.rfl)

theorem sentVersion_le {w : CounterWorld} {vs : List (Key × Option Nat)}
    (hr : ∀ kv ∈ vs, VerLe (w.versionOf kv.1) kv.2) (k : Key) : VerLe (w.versionOf k) (CounterWorld.sentVersion vs k) := by
  unfold CounterWorld.sentVersion
  cases hf : vs.find? (·.1 == k) with
  | none => exact Or.inl rfl
  | some kv =>
    have hk : kv.1 = k := by simpa using List.find?_some hf
    have := hr kv (List.mem_of_find?_eq_some hf)
    rw [hk] at this
    exact this

/-- The server answers a request: a confirmation's rows and a fill's answer are new records; a read-all's clears its
key's server while a read-all is stored there. -/
theorem RowsInv.answer {w : CounterWorld} (h : RowsInv w) (hb : CtBase w) (hag : w.AgreeOk)
    (r : Token × Request × List (Key × Option Nat)) (hr : ∀ kv ∈ r.2.2, VerLe (w.versionOf kv.1) kv.2)
    (hra : ∀ k v, r.2.1 = .readAll k v → ∃ v', w.readAllOf k = some v') : RowsInv (w.answerRequest r) := by
  obtain ⟨t, req, vs⟩ := r
  cases req with
  | confirm keys =>
    refine ⟨h.pend, h.reqs, fun a ha => ?_, fun a ha x hx => ?_⟩
    · rcases List.mem_append.mp ha with ha | ha
      · exact h.stat a ha
      · rw [List.mem_singleton.mp ha]
        refine ⟨fun r hr' => ?_, fun r hr r' hr' hk => ?_⟩
        · obtain ⟨k, _, rfl⟩ := List.mem_map.mp hr'
          refine ⟨rfl, rfl, fun id hid => ?_⟩
          cases hck : w.chatOf k with
          | none =>
            have : ((w.chatOf k).getD { key := k }).server = [] := by rw [hck]; rfl
            simp only [CounterWorld.row] at hid
            rw [this] at hid; cases hid
          | some c =>
            simp only [CounterWorld.row, hck, Option.getD_some] at hid ⊢
            exact ((hb.server c (CounterWorld.chatOf_mem hck).1).2 id hid).2
        · obtain ⟨k, _, rfl⟩ := List.mem_map.mp hr
          obtain ⟨k', _, rfl⟩ := List.mem_map.mp hr'
          have : k = k' := hk
          rw [this]
    · rcases List.mem_append.mp ha with ha | ha
      · exact (h.recs a ha x hx).same rfl (fun p hp _ => hp)
      · rw [List.mem_singleton.mp ha] at hx
        simp only [CtAnswer.snaps, List.map_map] at hx
        obtain ⟨k, _, rfl⟩ := List.mem_map.mp hx
        refine CtRecOk.fresh hb hag ?_ ?_ k _ (sentVersion_le hr k) <;> rfl
  | fill k lo hi =>
    refine ⟨h.pend, h.reqs, fun a ha => ?_, fun a ha x hx => ?_⟩
    · rcases List.mem_append.mp ha with ha | ha
      · exact h.stat a ha
      · rw [List.mem_singleton.mp ha]; exact ⟨rfl, rfl⟩
    · rcases List.mem_append.mp ha with ha | ha
      · exact (h.recs a ha x hx).same rfl (fun p hp _ => hp)
      · rw [List.mem_singleton.mp ha] at hx
        simp only [CtAnswer.snaps, List.mem_singleton] at hx
        subst hx
        refine CtRecOk.fresh hb hag ?_ ?_ k _ (sentVersion_le hr k) <;> rfl
  | readAll k v =>
    obtain ⟨v', hv'⟩ := hra k v rfl
    unfold CounterWorld.answerRequest
    dsimp only
    refine h.update k ?_ rfl (snaps_at_le hb) (fun p hp _ => hp) (fun a ha => ?_) (fun q hq => hq)
      (fun c hc _ hne => h.pend c hc hne) (fun c hck a S _ => ?_)
    · intro c; rfl
    · rcases List.mem_append.mp ha with ha | ha
      · exact Or.inl ha
      · rw [List.mem_singleton.mp ha]; exact Or.inr ⟨rfl, trivial⟩
    · refine ⟨Nat.le_refl _, Or.inr (Or.inl ⟨VerGrow.refl _, ?_⟩)⟩
      unfold CounterWorld.readAllOf at hv'; rw [hck] at hv'
      show c.readAll.isSome = true
      simp only [Option.bind_some] at hv'; rw [hv']; rfl

/-! ### Writes -/

theorem RowsInv.writePage {w : CounterWorld} (h : RowsInv w) (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq)
    (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) : RowsInv (w.writePage k count top tc at') := by
  unfold CounterWorld.writePage
  refine h.changeChat k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq) ?_ ?_
  · intro c; dsimp only; split <;> (try split) <;> exact (keeps_writeAnswer c .page count top tc at').key
  · intro c hc _ hne
    have hk := keeps_writeAnswer c .page count top tc at'
    have hg := CtChat.IdxGrow.writeAnswer c .page count top tc at'
    have hparts : ∀ c' : CtChat, c'.pendingReads = (c.writeAnswer .page count top tc at').pendingReads →
        c'.index = (c.writeAnswer .page count top tc at').index → c'.pendingReads ≠ [] → c'.index.isSome = true := by
      intro c' hr hi hne'
      rw [hr, hk.reads] at hne'
      obtain ⟨i, hi0⟩ := Option.isSome_iff_exists.mp (h.pend c hc hne')
      obtain ⟨i', hi', _⟩ := hg i hi0
      rw [hi, hi']; rfl
    revert hne
    dsimp only
    split
    · split
      · exact hparts _ rfl rfl
      · exact hparts _ rfl rfl
    · exact hparts _ rfl rfl
  · intro c _ a S _
    dsimp only
    split
    · split
      · refine (chatStep_writeAnswer c .page count top tc at' ?_).excuse _
        exact fun p hp _ => hp
      · refine chatStep_writeAnswer c .page count top tc at' ?_
        exact fun p hp _ => hp
    · refine chatStep_writeAnswer c .page count top tc at' ?_
      exact fun p hp _ => hp

theorem RowsInv.resetKey {w : CounterWorld} (h : RowsInv w) (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq)
    (k : Key) : RowsInv (w.resetKey k) := by
  unfold CounterWorld.resetKey
  refine h.changeChat k (fun c => (keeps_writeAnswer c .reset _ _ _ _).key) rfl hfresh (fun p hp _ => hp)
    (fun a ha => Or.inl ha) (fun q hq => hq) (fun c hc _ hne => ?_) (fun c _ a S _ => ?_)
  rotate_left
  · refine chatStep_writeAnswer c .reset _ _ _ _ ?_
    exact fun p hp _ => hp
  have hk := keeps_writeAnswer c .reset c.server.length c.top (c.server.contains c.top) w.seq
  have hne' : c.pendingReads ≠ [] := by
    first
    | exact hne
    | (rw [hk.reads] at hne; exact hne)
  obtain ⟨i, hi0⟩ := Option.isSome_iff_exists.mp (h.pend c hc hne')
  obtain ⟨i', hi', _⟩ := CtChat.IdxGrow.writeAnswer c .reset c.server.length c.top (c.server.contains c.top) w.seq i hi0
  rw [hi']; rfl

theorem RowsInv.unconfirmKey {w : CounterWorld} (h : RowsInv w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (k : Key) : RowsInv (w.unconfirmKey k) := by
  unfold CounterWorld.unconfirmKey
  refine h.changeChat (f := fun c => c.withIndex (·.setConfirmed false)) k (fun _ => rfl) rfl hfresh
    (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
    (fun c hc _ hne => ?_) (fun c _ _ _ _ => chatStep_setConfirmed c false (fun _ hp _ => hp))
  have hs := h.pend c hc hne
  simp only [CtChat.withIndex, Option.isSome_map]
  exact hs

theorem RowsInv.resetListed {w : CounterWorld} (h : RowsInv w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (peers : List PeerId) :
    RowsInv (w.resetListed peers) := by
  unfold CounterWorld.resetListed
  refine (foldl_inv (fun acc : CounterWorld => RowsInv acc ∧ acc.answered = w.answered ∧ acc.seq = w.seq) _ w.chats
    (fun acc c _ hacc => ?_) w ⟨h, rfl, rfl⟩).1
  obtain ⟨ha, hans, hseq⟩ := hacc
  split
  · exact ⟨ha.resetKey (by rw [hans, hseq]; exact hfresh) _, hans, hseq⟩
  · exact ⟨ha.unconfirmKey (by rw [hans, hseq]; exact hfresh) _, hans, hseq⟩

theorem RowsInv.committed {w : CounterWorld} (h : RowsInv w) (t : Token) (r : CommitResult) :
    RowsInv (w.committed t r) :=
  h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)

theorem RowsInv.commitConfirm {w : CounterWorld} (h : RowsInv w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (t : Token) (rows : List CtRow) :
    RowsInv (w.commitConfirm t rows) := by
  unfold CounterWorld.commitConfirm
  dsimp only
  apply RowsInv.committed
  refine (foldl_inv (fun acc : CounterWorld => RowsInv acc ∧ acc.answered = w.answered ∧ acc.seq = w.seq) _ rows
    (fun acc r _ hacc => ?_) w ⟨h, rfl, rfl⟩).1
  obtain ⟨ha, hans, hseq⟩ := hacc
  split
  · exact ⟨ha, hans, hseq⟩
  · exact ⟨ha.writePage (by rw [hans, hseq]; exact hfresh) _ _ _ _ _, hans, hseq⟩

theorem CounterIndex.fillStats_ver (i : CounterIndex) (sc : Option Nat) : (i.fillStats sc).version = i.version + 1 := by
  unfold CounterIndex.fillStats
  split
  · exact CounterIndex.write_ver_true _ _ _ _
  · split
    · exact CounterIndex.write_ver_true _ _ _ _
    · split
      · exact CounterIndex.write_ver_true _ _ _ _
      · exact CounterIndex.write_ver_true _ _ _ _

/-- A fill: an empty range changes nothing, any other moves the version. -/
theorem CounterIndex.fill_cases (i : CounterIndex) (lo hi : Nat) (ids : List Nat) (sc : Option Nat) :
    (hi < lo ∧ i.fill lo hi ids sc = i) ∨ i.version < (i.fill lo hi ids sc).version := by
  unfold CounterIndex.fill
  split
  · rename_i hlt; exact Or.inl ⟨hlt, rfl⟩
  · right; dsimp only
    rw [CounterIndex.fillStats_ver]
    exact Nat.lt_succ_of_le (Nat.le_trans (CounterIndex.ver_foldl_setMemberWith _ _ _ _ _ i)
      (CounterIndex.ver_foldl_setMemberWith _ _ _ _ _ _))

theorem RowsInv.commitFill {w : CounterWorld} (h : RowsInv w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (t : Token) (k : Key) (lo hi : Nat)
    (page : List Nat) (count at' : Nat) (version : Option Nat) :
    RowsInv (w.commitFill t k lo hi page count at' version) := by
  unfold CounterWorld.commitFill
  split
  · exact h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
  · split
    · exact h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
    · apply RowsInv.committed
      refine h.changeChat k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
        (fun c hc _ hne => ?_) (fun c _ a S _ => ?_)
      · intro c; rfl
      · obtain ⟨i, hi⟩ := Option.isSome_iff_exists.mp (h.pend c hc hne)
        simp [CtChat.withIndex, hi]
      · cases hci : c.index with
        | none =>
          refine chatStep_keep (Nat.le_refl _) (Or.inr ?_) rfl rfl rfl rfl rfl (fun _ i' hi' => ?_) ?_
            (fun p hp _ => Or.inl hp)
          · simp [CtChat.version, CtChat.withIndex, hci]
          · simp [CtChat.withIndex, hci] at hi'
          · intro x hx; simp [hci, hx]
        | some i =>
          rcases CounterIndex.fill_cases i lo hi (page.filter (!c.pendingReads.contains ·))
            (if c.pending then none else some count) with ⟨hlt, he⟩ | hlt
          · refine chatStep_keep (Nat.le_refl _) (Or.inr ?_) rfl rfl rfl rfl rfl (fun _ i' hi' => ?_) ?_
              (fun p hp _ => Or.inl hp)
            · simp only [CtChat.version, CtChat.withIndex, hci, Option.map_some]; rw [he]
            · simp only [CtChat.withIndex, hci, Option.map_some, Option.some.injEq, he] at hi'
              subst hi'; exact ⟨_, hci, rfl, fun _ h => h⟩
            · intro x hx
              simp only [hci, Option.isNone_some, Bool.false_eq_true, ite_false]
              refine List.mem_filter.mpr ⟨hx, ?_⟩
              simp [CounterIndex.inRange]; omega
          · refine ⟨Nat.le_refl _, Or.inl ⟨?fillVer, ?fillSome, ?fillGt⟩⟩
            case fillSome => simp only [CtChat.version, CtChat.withIndex, hci, Option.map_some]; rfl
            case fillGt => intro v hv; simp [CtChat.version, hci] at hv; subst hv; exact hlt

theorem RowsInv.commitRead {w : CounterWorld} (h : RowsInv w) (hra : CtRA w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (t : Token) (k : Key) (version : Nat) :
    RowsInv (w.commitRead t k version) := by
  unfold CounterWorld.commitRead
  split
  · exact h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
  · apply RowsInv.committed
    refine h.changeChat k (fun c => by dsimp only; split <;> rfl) rfl hfresh (fun p hp _ => hp)
      (fun a ha => Or.inl ha) (fun q hq => hq) (fun c hc _ hne => ?_) (fun c hck a S _ => ?_)
    · obtain ⟨i, hi⟩ := Option.isSome_iff_exists.mp (h.pend c hc (by dsimp only at hne; split at hne <;> exact hne))
      dsimp only; split <;> simp [CtChat.withIndex, hi]
    · cases hci : c.index with
      | none =>
        have hr0 : c.readAll = none := by
          cases hr : c.readAll with
          | none => rfl
          | some v =>
            obtain ⟨i, hi, _⟩ := hra.stored k v (by unfold CounterWorld.readAllOf; rw [hck]; exact hr)
            unfold CounterWorld.idxVer at hi; rw [hck] at hi; simp [hci] at hi
        have hv : (c.version == some version) = false := by simp [CtChat.version, hci]
        dsimp only
        rw [if_neg (by simp [hv])]
        refine chatStep_keep (Nat.le_refl _) (Or.inr ?_) (by rw [hr0]) rfl rfl rfl rfl (fun _ i' hi' => ?_)
          (fun _ h => h) (fun p hp _ => Or.inl hp)
        · simp [CtChat.version, CtChat.withIndex, hci]
        · simp [CtChat.withIndex, hci] at hi'
      | some i =>
        dsimp only
        split
        · refine ⟨Nat.le_refl _, Or.inl ⟨(i.setConfirmed true).touch.version,
            by simp [CtChat.version, CtChat.withIndex, hci], fun v hv => ?_⟩⟩
          simp [CtChat.version, hci] at hv
          have := CounterIndex.ver_setConfirmed i true
          simp [CounterIndex.touch]; omega
        · refine ⟨Nat.le_refl _, Or.inl ⟨i.touch.version, by simp [CtChat.version, CtChat.withIndex, hci],
            fun v hv => ?_⟩⟩
          simp [CtChat.version, hci] at hv
          simp [CounterIndex.touch]; omega

/-! ### Every move -/

theorem RowsInv.commitAnswer {w : CounterWorld} (h : RowsInv w) (hra : CtRA w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (t content : Token) :
    RowsInv (w.commitAnswer t content) := by
  have h0 : RowsInv { w with answered := w.answered.filter (·.1 != content) } :=
    h.of_chats rfl (fun p hp => hp) (fun a ha => (List.mem_filter.mp ha).1) (fun q hq => Or.inl hq)
  have hf0 : ∀ a ∈ ({ w with answered := w.answered.filter (·.1 != content) } : CounterWorld).answered,
      ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq := fun a ha => hfresh a ((List.mem_filter.mp ha).1)
  have hra0 : CtRA { w with answered := w.answered.filter (·.1 != content) } := hra.of_chats rfl rfl
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · exact h0.commitConfirm hf0 t _
  · exact h0.commitFill hf0 t _ _ _ _ _ _ _
  · exact h0.commitRead hra0 hf0 t _ _
  · exact h0.committed t _

theorem RowsInv.performEffect {w : CounterWorld} (h : RowsInv w) (hra : CtRA w)
    (hfresh : ∀ a ∈ w.answered, ∀ x ∈ a.2.snaps, x.2.2.1 ≤ w.seq) (e : Effect Token) :
    RowsInv (w.performEffect e) := by
  cases e with
  | send t r =>
    refine h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => ?_)
    rcases List.mem_append.mp hq with hq | hq
    · exact Or.inl hq
    · right
      rw [List.mem_singleton.mp hq]
      intro kv hkv
      obtain ⟨k, _, rfl⟩ := List.mem_map.mp hkv
      rfl
  | commit t p =>
    simp only [CounterWorld.performEffect]
    split
    · exact h.commitAnswer hra hfresh t _
    · exact h.commitAnswer hra hfresh t _
    · exact h.commitAnswer hra hfresh t _
    · exact h.committed t _
  | startTimer t d => exact h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
  | cancel t =>
    exact h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl ((List.mem_filter.mp hq).1))

theorem RowsInv.feed {w : CounterWorld} (h : RowsInv w) (x : Input Token) : RowsInv (w.feed x) := by
  unfold CounterWorld.feed
  split
  · exact h.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
  · exact h

/-- Every counters move keeps the rows' invariant, agreement before it given (the answer's index side). -/
theorem RowsInv.next {w w' : CounterWorld} (h : RowsInv w) (hb : CtBase w) (hra : CtRA w) (hL : CtLInv w)
    (hag : w.AgreeOk) {c : CtChoice} (hn : w.next c = some w') : RowsInv w' := by
  have hfresh := snaps_at_le hb
  have hsame : ∀ W : CounterWorld, W.chats = w.chats → W.pushes = w.pushes → W.answered = w.answered →
      (∀ q ∈ W.requests, q ∈ w.requests) → RowsInv W := fun W h1 h2 h3 h4 =>
    h.of_chats h1 (fun p hp => by rw [h2]; exact hp) (fun a ha => by rw [h3] at ha; exact ha)
      (fun q hq => Or.inl (h4 q hq))
  cases c with
  | perform i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    refine RowsInv.performEffect ?_ ?_ ?_ e
    · exact hsame _ rfl rfl rfl (fun q hq => hq)
    · exact hra.of_chats rfl rfl
    · exact hfresh
  | answer i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, hr, rfl⟩ := hn
    have hrm : r ∈ w.requests := List.mem_of_getElem? hr
    refine RowsInv.answer ?_ ?_ ?_ r (h.reqs r hrm) (fun k v hkv => ?_)
    · exact hsame _ rfl rfl rfl (fun q hq => List.mem_of_mem_eraseIdx hq)
    · exact hb.of rfl rfl (fun _ h => h) (fun _ h => h)
    · exact hag
    obtain ⟨v', hv', _⟩ := ra_request_held hra hL r hrm k v hkv
    exact ⟨v', hv'⟩
  | fail i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    exact hsame _ rfl rfl rfl (fun q hq => List.mem_of_mem_eraseIdx hq)
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      refine RowsInv.feed ?_ x
      exact hsame _ rfl rfl rfl (fun q hq => hq)
    · cases hn
  | fire i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨t, _, rfl⟩ := hn
    exact hsame _ rfl rfl rfl (fun q hq => hq)
  | push i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, hp, rfl⟩ := hn
    have hpm : p ∈ w.pushes := List.mem_of_getElem? hp
    obtain ⟨c0, h0, htr⟩ := hb.pushes p hpm
    have hne : ∀ q ∈ w.pushes, q ≠ p → q ∈ w.pushes.eraseIdx i := fun q hq hqp => ct_mem_eraseIdx_of_ne hq hp hqp
    refine h.update p.key ?_ rfl hfresh (fun q hq hqk => hne q hq (fun he => hqk (he ▸ rfl)))
      (fun a ha => Or.inl ha) (fun q hq => hq) (fun c hc _ hne' => ?_) (fun c hck a S _ => ?_)
    · intro c; exact (CtChat.frame_applyPush p).key c
    · have hi1 := (CtChat.applyPushPre_parts c p).2.2.2.2.1
      have hne'' : c.pendingReads ≠ [] := by
        dsimp only at hne'; rw [applyPush_reads] at hne'; exact hne'
      obtain ⟨j, hj⟩ := Option.isSome_iff_exists.mp (h.pend c hc hne'')
      dsimp only; rw [CtChat.applyPush_eq]
      split
      · simp [CtChat.withIndex, hi1, hj]
      · split <;> simp [CtChat.withIndex, hi1, hj]
    · rw [h0] at hck; cases hck
      have hcm := (CounterWorld.chatOf_mem h0).1
      exact (chatStep_applyPush c0 htr (hb.events c0 hcm).1 (fun q hq _ hqp => hne q hq hqp)).excuse _
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i hid
        cases hn
        have hcm := (CounterWorld.chatOf_mem h0).1
        have hnp : c0.pendingReads ≠ [] := fun he => by rw [he] at hid; simp at hid
        obtain ⟨i, hi⟩ := Option.isSome_iff_exists.mp (h.pend c0 hcm hnp)
        refine h.update k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
          (fun c hc hck hne => ?_) (fun c hck a S _ => ?_)
        · intro c; rfl
        · have := CounterWorld.chatOf_unique hb.keys hc hck h0
          subst this
          simp [CtChat.withIndex, CtChat.touch, hi]
        · rw [h0] at hck; cases hck
          refine ⟨Nat.le_refl _, Or.inl ⟨i.touch.version, by simp [CtChat.version, CtChat.withIndex, CtChat.touch, hi],
            fun v hv => ?_⟩⟩
          simp [CtChat.version, hi] at hv; subst hv; simp [CounterIndex.touch]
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
          refine RowsInv.feed ?_ _
          exact hsame _ rfl rfl rfl (fun q hq => hq)
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        unfold CounterWorld.event; dsimp only
        split
        · refine h.update k ?_ rfl hfresh (fun p hp _ => List.mem_append_left _ hp) (fun a ha => Or.inl ha)
            (fun q hq => hq) (fun c hc _ hne => h.pend c hc hne) (fun c hck a S ha => ?_)
          · intro c; rfl
          · have hk := (CounterWorld.chatOf_mem hck).2
            refine chatStep_event c id w.seq ha (· ++ [id]) (fun y hy => by simp [hy]) true
              (fun p hp _ => List.mem_append_left _ hp) (Or.inr ?_)
            unfold CounterWorld.inFlight
            exact List.mem_map.mpr ⟨_, List.mem_filter.mpr ⟨List.mem_append_right _ (List.mem_singleton_self _),
              by simp [hk]⟩, rfl⟩
        · refine h.update k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
            (fun c hc _ hne => h.pend c hc hne) (fun c hck a S ha => ?_)
          · intro c; rfl
          · exact chatStep_event c id w.seq ha (· ++ [id]) (fun y hy => by simp [hy]) false (fun p hp _ => hp)
              (Or.inl rfl)
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        unfold CounterWorld.event; dsimp only
        split
        · refine h.update k ?_ rfl hfresh (fun p hp _ => List.mem_append_left _ hp) (fun a ha => Or.inl ha)
            (fun q hq => hq) (fun c hc _ hne => h.pend c hc hne) (fun c hck a S ha => ?_)
          · intro c; rfl
          · have hk := (CounterWorld.chatOf_mem hck).2
            refine chatStep_event c id w.seq ha (·.erase id) (fun y hy => List.mem_erase_of_ne hy) true (fun p hp _ => List.mem_append_left _ hp) (Or.inr ?_)
            unfold CounterWorld.inFlight
            exact List.mem_map.mpr ⟨_, List.mem_filter.mpr ⟨List.mem_append_right _ (List.mem_singleton_self _),
              by simp [hk]⟩, rfl⟩
        · refine h.update k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
            (fun c hc _ hne => h.pend c hc hne) (fun c hck a S ha => ?_)
          · intro c; rfl
          · exact chatStep_event c id w.seq ha (·.erase id) (fun y hy => List.mem_erase_of_ne hy) false (fun p hp _ => hp) (Or.inl rfl)
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        unfold CounterWorld.event; dsimp only
        split
        · refine h.update k ?_ rfl hfresh (fun p hp _ => List.mem_append_left _ hp) (fun a ha => Or.inl ha)
            (fun q hq => hq) (fun c hc _ hne => h.pend c hc hne) (fun c hck a S ha => ?_)
          · intro c; rfl
          · have hk := (CounterWorld.chatOf_mem hck).2
            refine chatStep_event c id w.seq ha (·.erase id) (fun y hy => List.mem_erase_of_ne hy) true (fun p hp _ => List.mem_append_left _ hp) (Or.inr ?_)
            unfold CounterWorld.inFlight
            exact List.mem_map.mpr ⟨_, List.mem_filter.mpr ⟨List.mem_append_right _ (List.mem_singleton_self _),
              by simp [hk]⟩, rfl⟩
        · refine h.update k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
            (fun c hc _ hne => h.pend c hc hne) (fun c hck a S ha => ?_)
          · intro c; rfl
          · exact chatStep_event c id w.seq ha (·.erase id) (fun y hy => List.mem_erase_of_ne hy) false (fun p hp _ => hp) (Or.inl rfl)
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i c0 h0
      split at hn
      · rename_i i hi
        split at hn
        · rename_i hcond
          cases hn
          simp only [Bool.and_eq_true, Bool.not_eq_true'] at hcond
          have hm : id ∈ i.members := List.contains_iff_mem.mp hcond.1
          refine h.changeChat k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
            (fun c hc hck _ => ?_) (fun c hck a S _ => ?_)
          · intro c; rfl
          · have := CounterWorld.chatOf_unique hb.keys hc hck h0
            subst this
            simp [CtChat.withIndex, hi]
          · rw [h0] at hck; cases hck
            rcases CounterIndex.setMember_cases i id false with ⟨_, hmb, _⟩ | hv
            · exact absurd (hmb.mp hm) (by simp)
            · refine ⟨Nat.le_refl _, Or.inl ⟨(i.setMember id false).version,
                by simp [CtChat.version, CtChat.withIndex, hi], fun v hv' => ?_⟩⟩
              simp [CtChat.version, hi] at hv'; omega
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    refine h.update k ?_ rfl hfresh (fun p hp _ => hp) (fun a ha => Or.inl ha) (fun q hq => hq)
      (fun c _ _ _ => rfl) (fun c _ a S _ => ⟨Nat.le_refl _, Or.inr (Or.inl ⟨?_, rfl⟩)⟩)
    · intro c; rfl
    · cases hci : c.index with
      | none => exact Or.inl (by simp [CtChat.version, hci])
      | some i =>
        refine Or.inr ⟨i.version, _, by simp [CtChat.version, hci], rfl, ?_⟩
        simp only [hci]
        exact CounterIndex.ver_zeroed i
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn
      refine RowsInv.feed ?_ _
      exact hsame _ rfl rfl rfl (fun q hq => hq)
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
    obtain ⟨_, _, rfl⟩ := hn
    exact h.writePage hfresh _ _ _ _ _
  | reset k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.resetKey hfresh _
  | lose i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, hp, rfl⟩ := hn
    refine h.update p.key ?_ rfl hfresh
      (fun q hq hqk => ct_mem_eraseIdx_of_ne hq hp (fun he => hqk (he ▸ rfl))) (fun a ha => Or.inl ha) (fun q hq => hq)
      (fun c hc _ hne => h.pend c hc hne) (fun c hck a S _ => ?_)
    · intro c; rfl
    · refine chatStep_keep (Nat.le_refl _) (Or.inr rfl) rfl rfl rfl rfl rfl
        (fun _ i' hi' => ⟨i', hi', rfl, fun _ h => h⟩) (fun x hx => mem_excuseAll hx) (fun q hq _ => ?_)
      by_cases hqp : q = p
      · right; subst hqp; exact mem_excuseAll_ids (List.mem_singleton_self _)
      · left; exact ct_mem_eraseIdx_of_ne hq hp hqp

theorem RowsInv.afterMain {w : CounterWorld} (h : RowsInv w) (hb : CtBase w) (main : World) (c : Choice) :
    RowsInv (w.afterMain main c) := by
  have hfresh := snaps_at_le hb
  have hkill : RowsInv w.killed :=
    h.of_chats rfl (fun p hp => hp) (fun a ha => by cases ha) (fun q hq => by cases hq)
  have hlaunch : ∀ W : CounterWorld, RowsInv W → RowsInv W.launched := fun W hW => by
    unfold CounterWorld.launched; dsimp only
    have h0 : RowsInv { W with core := some Counters.initial } :=
      hW.of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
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
      · exact h.resetListed hfresh _
      · exact h
    · exact h
  · split
    · split
      · exact hlaunch _ (h.resetListed hfresh _)
      · exact h
    · exact h
  · exact h

/-- The rows' step: every move of the combined world keeps the rows' invariant, agreement before it given. Task 7's
joint induction gives agreement in every reachable world, so the rows always (`ctRows_always` there). -/
theorem rows_step {w w' : UWorld} (hr : UReachable w) (hag : w.ct.AgreeOk) (h : RowsInv w.ct) (hs : UStep w w') :
    RowsInv w'.ct := by
  have hb := ctBase_always hr
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, _, rfl⟩ := hc
    exact (h.afterMain hb _ _).of_chats rfl (fun p hp => hp) (fun a ha => ha) (fun q hq => Or.inl hq)
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    exact (h.next hb (ctRA_always hr) (ctLInv_always hr) hag hct0).of_chats rfl (fun p hp => hp) (fun a ha => ha)
      (fun q hq => Or.inl hq)

theorem initial_rows {chats : List CtChat} (hc : ∀ c ∈ chats, c.Initial) : RowsInv { chats } := by
  refine ⟨fun c h hne => absurd (hc c h).2.2.2.1 hne, fun q hq => (by cases hq), fun a ha => (by cases ha),
    fun a ha => (by cases ha)⟩

/-- `versions_move` (unread counters plan 4, D4): every index operation the world applies keeps the members, the holes
and the count with its version, or moves the version. The keeping cases: a confirmation that keeps the holes (one that
drops them moves the version), a membership the key already had, a delete of an id it knows as no member (a recorded
non-member may be forgotten: the one change of the records that keeps the version), an empty range's fill, a zero
key's zero. A version never falls and never returns to none (`CtChat.IdxGrow`, `RAFrame`). -/
theorem versions_move (i : CounterIndex) :
    (∀ b, ((i.setConfirmed b).version = i.version ∧ (i.setConfirmed b).members = i.members ∧
        (i.setConfirmed b).nonMembers = i.nonMembers ∧ (i.setConfirmed b).holes = i.holes) ∨
      (i.setConfirmed b).version = i.version + 1) ∧
    (∀ x b, i.setMember x b = i ∨ (i.setMember x b).version = i.version + 1) ∧
    (∀ x, ((i.delete x).members = i.members ∧ (i.delete x).holes = i.holes ∧ (i.delete x).count = i.count ∧
        (i.delete x).version = i.version) ∨ (i.delete x).version = i.version + 1) ∧
    (∀ lo hi ids sc, i.fill lo hi ids sc = i ∨ i.version < (i.fill lo hi ids sc).version) ∧
    i.version < i.touch.version ∧
    (∀ top count b ids, i.version < (CounterIndex.resetFrom i.version top count b ids).version) ∧
    (i.zeroed = i ∨ i.version < i.zeroed.version) := by
  refine ⟨CounterIndex.setConfirmed_cases i, fun x b => ?_, fun x => ?_, fun lo hi ids sc => ?_, Nat.lt_succ_self _,
    fun top count b ids => CounterIndex.resetFrom_ver_gt _ _ _ _ _, ?_⟩
  · rcases CounterIndex.setMember_cases i x b with ⟨he, _⟩ | hv
    · exact Or.inl he
    · exact Or.inr hv
  · rcases CounterIndex.delete_cases i x with ⟨_, _, hm, hv, hh, _, hc⟩ | hv
    · exact Or.inl ⟨hm, hh, hc, hv⟩
    · exact Or.inr hv
  · rcases CounterIndex.fill_cases i lo hi ids sc with ⟨_, he⟩ | hlt
    · exact Or.inl he
    · exact Or.inr hlt
  · unfold CounterIndex.zeroed; split
    · exact Or.inl rfl
    · exact Or.inr (CounterIndex.resetFrom_ver_gt _ _ _ _ _)

end Model

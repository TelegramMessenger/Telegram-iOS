import Proofs.One.Chat

/-!
G's invariant of one chat's history against a log (phase C4b.3b): the predicates of `ChatOk` read off the server's log,
and every write's hypotheses proved from the log's laws. `ChatLog` is what one chat's ids owe the log they are in, an
account chat's the account's (`mine`: the ids made in this chat) or a channel's its own; `ChatG` is `ChatOk` over it at a
stored pts; `EarlierLog` relates an answer's server to the current one.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- The log made `i` at or below pts `P`. -/
def MadeBy (log : List LogEntry) (P i : Nat) : Prop := ∃ e ∈ log, e.pts ≤ P ∧ e.creates i = true

/-- No entry above pts `P` touches `i`. -/
def StillAt (log : List LogEntry) (P i : Nat) : Prop := ∀ e ∈ log, P < e.pts → e.touches i = false

def Made (log : List LogEntry) (i : Nat) : Prop := ∃ e ∈ log, e.creates i = true

theorem MadeBy.made {log : List LogEntry} {P i : Nat} (h : MadeBy log P i) : Made log i :=
  let ⟨e, he, _, hc⟩ := h; ⟨e, he, hc⟩

theorem MadeBy.mono {log : List LogEntry} {P Q i : Nat} (h : MadeBy log P i) (hle : P ≤ Q) : MadeBy log Q i :=
  let ⟨e, he, hp, hc⟩ := h; ⟨e, he, Nat.le_trans hp hle, hc⟩

theorem StillAt.mono {log : List LogEntry} {P Q i : Nat} (h : StillAt log P i) (hle : P ≤ Q) : StillAt log Q i :=
  fun e he hp => h e he (Nat.lt_of_le_of_lt hle hp)

theorem createdAtOrBeforeB_iff (log : List LogEntry) (P i : Nat) : createdAtOrBeforeB log P i = true ↔ MadeBy log P i := by
  simp [createdAtOrBeforeB, MadeBy, List.any_eq_true]

theorem untouchedAfterB_iff (log : List LogEntry) (P i : Nat) : untouchedAfterB log P i = true ↔ StillAt log P i := by
  simp only [untouchedAfterB, StillAt, List.all_eq_true, Bool.not_eq_true', Bool.and_eq_false_iff, decide_eq_false_iff_not]
  exact ⟨fun h e he hp => (h e he).resolve_left (fun hn => hn hp), fun h e he => by
    by_cases hp : P < e.pts
    · exact .inr (h e he hp)
    · exact .inl hp⟩

/-- What the ids of one chat owe its log: the server's ids `cur` of it are ids the log made in it (`mine`) and did not
delete, ids rise with their creation, and every id lies within the holes' range. -/
structure ChatLog (log : List LogEntry) (cur mine : Nat → Prop) : Prop where
  chain : ∃ q, LogChain 1 log q
  createdFirst : ∀ e ∈ log, ∀ e' ∈ log, ∀ i, e.creates i = true → e'.pts < e.pts → e'.touches i = false
  deletedLast : ∀ e ∈ log, ∀ e' ∈ log, ∀ i, e.deletes i = true → e.pts < e'.pts → e'.touches i = false
  order : ∀ e ∈ log, ∀ e' ∈ log, ∀ i j, e.creates i = true → e'.creates j = true → e.pts < e'.pts → i < j
  real : ∀ i, Made log i → 1 ≤ i ∧ i ≤ topId
  curMade : ∀ i, cur i → mine i ∧ Made log i
  gone : ∀ i, mine i → Made log i → ¬ cur i → ∃ e ∈ log, e.deletes i = true
  deleted : ∀ e ∈ log, ∀ i, e.deletes i = true → ¬ cur i

/-- G's invariant of one chat at the stored pts `P`. -/
abbrev ChatG (log : List LogEntry) (cur mine cl : Nat → Prop) (P : Nat) (h : HStore) : Prop :=
  ChatOk cur (MadeBy log P) (StillAt log P) cl (fun i => mine i ∧ Made log i) (Made log) h

variable {log log₀ more : List LogEntry} {cur mine cl cur₀ mine₀ cl₀ : Nat → Prop} {h t : HStore} {P R : Nat}

theorem ChatLog.lt_of_made (L : ChatLog log cur mine) {i j : Nat} (hi : MadeBy log P i) (hj : Made log j)
    (hn : ¬ MadeBy log P j) : i < j := by
  obtain ⟨e, he, hp, hc⟩ := hi
  obtain ⟨e', he', hc'⟩ := hj
  exact L.order e he e' he' i j hc hc' (Nat.lt_of_le_of_lt hp (Nat.lt_of_not_le fun hle => hn ⟨e', he', hle, hc'⟩))

/-- An id the log leaves alone after `P` was made by then: its creation touches it. -/
theorem madeBy_of_still {i : Nat} (hm : Made log i) (hs : StillAt log P i) : MadeBy log P i := by
  obtain ⟨e, he, hc⟩ := hm
  refine ⟨e, he, Nat.le_of_not_lt fun hlt => ?_, hc⟩
  have := hs e he hlt; rw [creates_touches hc] at this; cases this

theorem chatG_empty (hcur : ∀ i, ¬ cur i) : ChatG log cur mine cl P {} :=
  ⟨fun i hc => absurd hc (hcur i), fun i hc => absurd hc (hcur i), fun i hi => (by cases hi), fun a ha => (by cases ha),
    fun a ha => (by cases ha), fun i hi => (by cases hi), fun a ha => (by cases ha), fun a ha => (by cases ha)⟩

theorem ChatG.raised (g : ChatG log cur mine cl P h) : ChatG log cur mine cl P h.raised := ChatOk.raised g fun _ hk => hk.2

/-! ### The server moves -/

/-- An answer's log and the current one: the current one's later entries lie above the answer's pts `R`. -/
structure EarlierLog (log₀ log more : List LogEntry) (mine₀ mine : Nat → Prop) (R : Nat) : Prop where
  eq : log = log₀ ++ more
  le : ∀ e ∈ log₀, e.pts ≤ R
  lt : ∀ e ∈ more, R < e.pts
  mine : ∀ i, Made log₀ i → (mine₀ i ↔ mine i)

theorem EarlierLog.made (E : EarlierLog log₀ log more mine₀ mine R) {i : Nat} (hm : Made log₀ i) : MadeBy log R i :=
  let ⟨e, he, hc⟩ := hm; ⟨e, E.eq ▸ List.mem_append_left _ he, E.le e he, hc⟩

theorem EarlierLog.made₀ (E : EarlierLog log₀ log more mine₀ mine R) {i : Nat} (hm : MadeBy log R i) : Made log₀ i := by
  obtain ⟨e, he, hp, hc⟩ := hm
  rw [E.eq] at he
  rcases List.mem_append.mp he with he | he
  · exact ⟨e, he, hc⟩
  · have := E.lt e he; omega

/-- A server id made by the answer was the answer's. -/
theorem EarlierLog.was (E : EarlierLog log₀ log more mine₀ mine R) (L₀ : ChatLog log₀ cur₀ mine₀)
    (L : ChatLog log cur mine) {i : Nat} (hc : cur i) (hm : MadeBy log R i) : cur₀ i := by
  have hm0 := E.made₀ hm
  refine Classical.byContradiction fun hn => ?_
  obtain ⟨e, he, hd⟩ := L₀.gone i ((E.mine i hm0).mpr (L.curMade i hc).1) hm0 hn
  exact L.deleted e (E.eq ▸ List.mem_append_left _ he) i hd hc

/-- An id of the answer's server no entry touched since is the server's. -/
theorem EarlierLog.stays (E : EarlierLog log₀ log more mine₀ mine R) (L₀ : ChatLog log₀ cur₀ mine₀)
    (L : ChatLog log cur mine) {i Q : Nat} (hc : cur₀ i) (hs : StillAt log Q i) (hQ : ∀ e ∈ log, R < e.pts → e.pts ≤ Q → e.touches i = false) :
    cur i := by
  obtain ⟨hmi, hm0⟩ := L₀.curMade i hc
  refine Classical.byContradiction fun hn => ?_
  obtain ⟨e, he, hd⟩ := L.gone i ((E.mine i hm0).mp hmi) (E.made hm0).made hn
  have ht := deletes_touches hd
  have he' := he
  rw [E.eq] at he'
  rcases List.mem_append.mp he' with h1 | h1
  · exact L₀.deleted e h1 i hd hc
  · by_cases hp : Q < e.pts
    · rw [hs e he hp] at ht; cases ht
    · rw [hQ e he (E.lt e h1) (by omega)] at ht; cases ht

theorem EarlierLog.cur_now (E : EarlierLog log₀ log more mine₀ mine R) (L₀ : ChatLog log₀ cur₀ mine₀)
    (L : ChatLog log cur mine) {i : Nat} (hc : cur₀ i) (hs : StillAt log R i) : cur i :=
  E.stays L₀ L hc hs fun _ _ h1 h2 => by omega

/-- The server's log grew above the stored pts. -/
theorem ChatG.extend (g : ChatG log₀ cur₀ mine₀ cl₀ P h) (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine)
    (E : EarlierLog log₀ log more mine₀ mine R) (hP : P ≤ R) (hcl : ∀ i, cl₀ i → cl i) : ChatG log cur mine cl P h := by
  have hnew : ∀ i, cur i → ¬ cur₀ i → ¬ Made log₀ i := fun i hc hn hm => hn (E.was L₀ L hc (E.made hm))
  have hmade : ∀ i, Made log₀ i → Made log i := fun i hm => (E.made hm).made
  refine ChatOk.move g ?_ ?_ ?_ hcl ?_ hmade fun _ hk => hk.2
  · intro i hc
    by_cases h0 : cur₀ i
    · exact .inl h0
    · have hn := hnew i hc h0
      have hnb : ¬ MadeBy log R i := fun hm => hn (E.made₀ hm)
      exact .inr ⟨fun hm => hnb (hm.mono hP), fun j hj => L.lt_of_made (E.made hj) (L.curMade i hc).2 hnb⟩
  · intro i _
    constructor
    · rintro ⟨e, he, hp, hc⟩
      rw [E.eq] at he
      rcases List.mem_append.mp he with he | he
      · exact ⟨e, he, hp, hc⟩
      · have := E.lt e he; omega
    · rintro ⟨e, he, hp, hc⟩; exact ⟨e, E.eq ▸ List.mem_append_left _ he, hp, hc⟩
  · intro i _ hs
    refine ⟨fun e he hp => hs e (E.eq ▸ List.mem_append_left _ he) hp, fun hc => ?_⟩
    exact E.cur_now L₀ L hc (hs.mono hP)
  · exact fun i hk => ⟨(E.mine i hk.2).mp hk.1, hmade i hk.2⟩

/-! ### In-order delivery -/

/-- A batch `xs` and deletions `D` that take the chat from pts `P` to `Q`. -/
structure Batch (log : List LogEntry) (cur mine : Nat → Prop) (P Q : Nat) (xs D : List Nat) : Prop where
  le : P ≤ Q
  made : ∀ i ∈ xs, mine i ∧ MadeBy log Q i ∧ ¬ MadeBy log P i
  all : ∀ i, cur i → MadeBy log Q i → MadeBy log P i ∨ i ∈ xs
  gone : ∀ i ∈ D, ¬ cur i
  deletes : ∀ e ∈ log, P < e.pts → e.pts ≤ Q → ∀ i, e.deletes i = true → mine i → i ∈ D
  del : ∀ i ∈ D, ∃ e ∈ log, P < e.pts ∧ e.pts ≤ Q ∧ e.deletes i = true

/-- A batch with each id once is the same batch. -/
theorem Batch.once {log : List LogEntry} {cur mine : Nat → Prop} {P Q : Nat} {xs D : List Nat}
    (B : Batch log cur mine P Q xs D) : Batch log cur mine P Q (idsOnce xs) D where
  le := B.le
  made := fun i hi => B.made i (mem_idsOnce.mp hi)
  all := fun i hc hm => (B.all i hc hm).imp_right mem_idsOnce.mpr
  gone := B.gone
  deletes := B.deletes
  del := B.del

/-- An id the log leaves alone after `Q`: left alone after `P` too, the server's, or deleted by the batch. -/
theorem Batch.still (L : ChatLog log cur mine) {Q : Nat} {xs D : List Nat} (B : Batch log cur mine P Q xs D) {i : Nat}
    (hmi : mine i) (hm : Made log i) (hs : StillAt log Q i) : StillAt log P i ∨ cur i ∨ i ∈ D := by
  by_cases hc : cur i
  · exact .inr (.inl hc)
  · obtain ⟨e, he, hd⟩ := L.gone i hmi hm hc
    have hle : e.pts ≤ Q := Nat.le_of_not_lt fun hlt => by
      have := hs e he hlt; rw [deletes_touches hd] at this; cases this
    by_cases hp : P < e.pts
    · exact .inr (.inr (B.deletes e he hp hle i hd hmi))
    · exact .inl fun e' he' hp' => L.deletedLast e he e' he' i hd (by omega)

/-- Delivered, the deletions still to come. -/
theorem ChatG.deliverRaw (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {Q : Nat} {xs D : List Nat}
    (B : Batch log cur mine P Q xs D) (m : Nat → List Space) :
    ChatG log cur mine (fun i => cl i ∨ i ∈ D) Q (h.deliverAll m xs) := by
  have key : ∀ i, mine i → Made log i → StillAt log Q i → StillAt log P i ∨ cur i ∨ i ∈ D := by
    intro i hmi hm hs
    by_cases hc : cur i
    · exact .inr (.inl hc)
    · obtain ⟨e, he, hd⟩ := L.gone i hmi hm hc
      have hle : e.pts ≤ Q := Nat.le_of_not_lt fun hlt => by
        have := hs e he hlt; rw [deletes_touches hd] at this; cases this
      by_cases hp : P < e.pts
      · exact .inr (.inr (B.deletes e he hp hle i hd hmi))
      · exact .inl fun e' he' hp' => L.deletedLast e he e' he' i hd (by omega)
  refine ((ChatOk.deliver g B.all (fun i hm => hm.mono B.le) ?_ ?_ ?_ ?_ ?_ (fun _ => .inl) ?_ fun _ hk => hk.2).congr
    (deliverAll_mainEq h m xs))
  · exact fun i hi x hx => L.lt_of_made hi (B.made x hx).2.1.made (B.made x hx).2.2
  · exact fun i hc hn x hx => L.lt_of_made (B.made x hx).2.1 (L.curMade i hc).2 hn
  · intro i hi hs
    obtain ⟨hmi, hm⟩ := g.known i hi
    exact (key i hmi hm hs).imp id (Or.imp id .inr)
  · intro i hi hs
    obtain ⟨hmi, hm, hn⟩ := B.made i hi
    rcases key i hmi hm.made hs with h1 | h1 | h1
    · exact absurd (madeBy_of_still hm.made h1) hn
    · exact .inl h1
    · exact .inr (.inr h1)
  · exact fun i hk hs => madeBy_of_still hk.2 hs
  · exact fun i hi => ⟨(B.made i hi).1, (B.made i hi).2.1.made⟩

/-- Delivered, its anchor raised, the deletions still to come. -/
theorem ChatG.deliver (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {Q : Nat} {xs D : List Nat}
    (B : Batch log cur mine P Q xs D) (m : Nat → List Space) :
    ChatG log cur mine (fun i => cl i ∨ i ∈ D) Q (h.deliverAll m xs).raised := (g.deliverRaw L B m).raised

/-- The deletions applied. -/
theorem ChatG.drop {D : List Nat} (g : ChatG log cur mine (fun i => cl i ∨ i ∈ D) P h) (hD : ∀ i ∈ D, ¬ cur i)
    (hst : ∀ i, i ∈ t.stored ↔ i ∈ h.stored ∧ i ∉ D) (hun : ∀ i, i ∈ t.unverified ↔ i ∈ h.unverified ∧ i ∉ D)
    (hho : t.holes = h.holes) (hsy : t.synced = h.synced) : ChatG log cur mine cl P t :=
  ChatOk.drop g hD (fun _ hx => hx) hst hun hho hsy

/-! ### Resets and the too-long answer -/

/-- A chat whose ids the log did not make in it stores nothing, at any pts. -/
theorem ChatG.unknown (g : ChatG log cur mine cl P h) (hcur : ∀ i, ¬ cur i) (hmine : ∀ i, mine i → ¬ Made log i) (Q : Nat) :
    ChatG log cur mine cl Q h :=
  ChatOk.unknown g hcur (fun i hk => hmine i hk.1 hk.2) fun _ hx => hx

/-- What the answer's top says of the server now. -/
theorem topAt_answer (E : EarlierLog log₀ log more mine₀ mine R) (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine)
    {top : Nat} (hm : mine₀ top ∧ Made log₀ top) (hle : ∀ i, cur₀ i → i ≤ top) (hcl : cur₀ top ∨ cl top) :
    TopAt cur (MadeBy log R) (StillAt log R) cl (fun i => mine i ∧ Made log i) top where
  le := fun _ hc hm' => hle _ (E.was L₀ L hc hm')
  lt := fun i hc hn => L.lt_of_made (E.made hm.2) (L.curMade i hc).2 hn
  un := fun hs => hcl.imp (fun hc => E.cur_now L₀ L hc hs) id
  kn := ⟨(E.mine top hm.2).mp hm.1, (E.made hm.2).made⟩

/-- A channel's too-long answer: `xs` ids of the answer's channel, its newest among them. -/
theorem ChatG.tooLong (g : ChatG log cur mine cl P h) (E : EarlierLog log₀ log more mine₀ mine R)
    (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine) (hP : P ≤ R) {xs : List Nat} (hxs : ∀ i ∈ xs, cur₀ i)
    (hnew : ∀ i, cur₀ i → ∃ x ∈ xs, i ≤ x) (m : Nat → List Space) :
    ChatG log cur mine cl R (tooLongStoreAll m h xs xs.length).raised := by
  refine ChatG.raised ((ChatOk.tooLong g ?_ (fun i hm => hm.mono hP) ?_ ?_ ?_ ?_ fun _ hk => hk.2).congr
    (tooLongStoreAll_mainEq_n m h xs xs.length))
  · exact fun i hc hm => hnew i (E.was L₀ L hc hm)
  · exact fun i hc hn x hx => L.lt_of_made (E.made (L₀.curMade x (hxs x hx)).2) (L.curMade i hc).2 hn
  · exact fun i hi hs => E.cur_now L₀ L (hxs i hi) hs
  · exact fun i hc => L.real i (L.curMade i hc).2
  · intro i hi
    obtain ⟨h1, h2⟩ := L₀.curMade i (hxs i hi)
    exact ⟨(E.mine i h2).mp h1, (E.made h2).made⟩

theorem ChatLog.hreal (L : ChatLog log cur mine) : ∀ i, mine i ∧ Made log i → 1 ≤ i ∧ i ≤ topId := fun i hk => L.real i hk.2

end Proofs

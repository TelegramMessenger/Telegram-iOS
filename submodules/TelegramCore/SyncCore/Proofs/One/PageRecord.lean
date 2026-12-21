import Model.OneHistory
import Proofs.One.ChatAccount

/-!
What an answered page still says of its chat (phase C4b.3b-2): the clauses of `recordClauses` (`Model/OneHistory.lean`)
as propositions over one chat's log, kept by the chat's log growing, by a write of the finer store that moves its pts,
and by a gap. The server deletes before the store hears of it, so what a page holds is the server's, heard deleted, or
touched above the stored pts.
-/

namespace Proofs

open Model SyncCore SyncCore.History

variable {mp : Nat → List Space}

/-- The main history is among every message's spaces. -/
theorem RStore.main_mem_spacesOf (r : RStore) (i : Nat) : Space.main ∈ r.spacesOf i := by
  simp [RStore.spacesOf, MsgSpaces.spaces]

/-- A stored id the server lacks with nothing left to say so: no entry above the stored pts, no mark, no cleared top. -/
def Ghost (log : List LogEntry) (cur cl : Nat → Prop) (P : Nat) (h : HStore) (i : Nat) : Prop :=
  ¬ cur i ∧ StillAt log P i ∧ i ∉ h.unverified ∧ ¬ cl i

/-- The page's range is one its request justifies. -/
def PageRec.Shaped (a : PageRec) : Prop := safeShape a.entry = true ∧ a.b = bounds a.entry.direction a.entry.count

/-- One record against its chat: `heard` what the app's process heard deleted of it, `next` the chat's next id,
`confirms` a private chat or basic group. A clause that begins with `a.gaps = 1` holds until a gap is written over the
chat. `known` has no Boolean in the runs: a page holds what the server had, and the confirmation asks only about stored
ids. -/
structure RecG (log : List LogEntry) (cur mine cl heard : Nat → Prop) (P next : Nat) (confirms : Bool) (h : HStore)
    (M : Nat → List Space) (a : PageRec) : Prop where
  ids : a.gaps = 1 → ∀ i ∈ a.ids, cur i ∨ heard i ∨ ¬ StillAt log P i
  /-- Its page holds every server id of its space it justifies made before its answer (`M` each id's spaces, phase C4k). -/
  window : PageRec.Shaped a → ∀ i, cur i → a.entry.sp ∈ M i → inRange a.justified i = true → i < a.next → i ∈ a.ids
  /-- The page lies in the range it justifies (`pageOf_inJust`). -/
  inJust : PageRec.Shaped a → ∀ i ∈ a.ids, inRange a.justified i = true
  cands : a.gaps = 1 → ∀ cs, a.cands = some cs → ∀ i ∈ h.stored, a.entry.sp ∈ M i → Ghost log cur cl P h i →
    inRange a.justified i = true → i ∈ cs
  gone : a.gaps = 1 → ∀ g, a.gone = some g → ∀ i ∈ g, ¬ cur i
  batch : a.gaps = 1 → ∀ g, a.gone = some g → ∀ i ∈ a.batch, Ghost log cur cl P h i → i ∈ h.stored → i ∈ g
  found : a.gaps = 1 → ∀ g, a.found = some g → ∀ i ∈ g, cur i ∨ heard i ∨ ¬ StillAt log P i
  after : a.gaps = 1 → ∀ i, cur i → a.next ≤ i → MadeBy log P i → i ∈ h.stored
  afterNone : confirms = false → h.synced = none → ∀ i, cur i → a.next ≤ i → MadeBy log P i → i ∈ h.stored
  below : ∀ i ∈ a.ids, i < a.next
  newest : a.newest < a.next
  next : a.next ≤ next
  known : ∀ i, i ∈ a.ids ∨ (∃ g, a.gone = some g ∧ i ∈ g) ∨ (∃ g, a.found = some g ∧ i ∈ g) →
    mine i ∧ Made log i
  /-- Its ids lie in its space (its page is the space's server ids). -/
  spaces : ∀ i ∈ a.ids, a.entry.sp ∈ M i

variable {log log₀ more : List LogEntry} {cur mine cl cur₀ mine₀ cl₀ heard heard' : Nat → Prop} {h t : HStore}
  {P Q R n n' : Nat} {c : Bool} {a : PageRec} {sm : Nat → List Space}

/-- A record whose ghosts need no cleared top's excuse holds with any. -/
theorem RecG.ofBot (r : RecG log cur mine (fun _ => False) heard P n c h sm a) : RecG log cur mine cl heard P n c h sm a :=
  { r with
    cands := fun hg cs hcs i hi hsp ⟨g1, g2, g3, _⟩ hin => r.cands hg cs hcs i hi hsp ⟨g1, g2, g3, id⟩ hin
    batch := fun hg g hgo i hb ⟨g1, g2, g3, _⟩ hs => r.batch hg g hgo i hb ⟨g1, g2, g3, id⟩ hs }

/-- The server's log grew above the stored pts: new ids are at or above the chat's next id. -/
theorem RecG.extend (r : RecG log₀ cur₀ mine₀ cl₀ heard P n c h sm a) (L₀ : ChatLog log₀ cur₀ mine₀) (L : ChatLog log cur mine)
    (E : EarlierLog log₀ log more mine₀ mine R) (hP : P ≤ R) (hcl : ∀ i, cl₀ i → cl i) (hn : n ≤ n')
    (hnew : ∀ i, cur i → ¬ cur₀ i → n ≤ i) : RecG log cur mine cl heard P n' c h sm a := by
  have still : ∀ i, StillAt log P i → StillAt log₀ P i := fun i hs e he hp => hs e (E.eq ▸ List.mem_append_left _ he) hp
  have keep : ∀ i, cur₀ i ∨ heard i ∨ ¬ StillAt log₀ P i → cur i ∨ heard i ∨ ¬ StillAt log P i := by
    intro i hi
    by_cases hs : StillAt log P i
    · rcases hi with hi | hi | hi
      · exact .inl (E.cur_now L₀ L hi (hs.mono hP))
      · exact .inr (.inl hi)
      · exact absurd (still i hs) hi
    · exact .inr (.inr hs)
  have ghost : ∀ i, Ghost log cur cl P h i → Ghost log₀ cur₀ cl₀ P h i := fun i ⟨h1, h2, h3, h4⟩ =>
    ⟨fun hc => h1 (E.cur_now L₀ L hc (h2.mono hP)), still i h2, h3, fun hc => h4 (hcl i hc)⟩
  have before : ∀ i, cur i → MadeBy log P i → cur₀ i ∧ MadeBy log₀ P i := by
    rintro i hc ⟨e, he, hp, hk⟩
    refine ⟨E.was L₀ L hc ⟨e, he, Nat.le_trans hp hP, hk⟩, ?_⟩
    rw [E.eq] at he
    rcases List.mem_append.mp he with he | he
    · exact ⟨e, he, hp, hk⟩
    · have := E.lt e he; omega
  refine ⟨fun hg i hi => keep i (r.ids hg i hi), fun hs i hc hm hr hl => ?_, r.inJust,
    fun hg cs hcs i hi hsp hgh => r.cands hg cs hcs i hi hsp (ghost i hgh), fun hg g hgo i hi hc => ?_,
    fun hg g hgo i hi hgh => r.batch hg g hgo i hi (ghost i hgh), fun hg g hgo i hi => keep i (r.found hg g hgo i hi),
    fun hg i hc hl hm => r.after hg i (before i hc hm).1 hl (before i hc hm).2,
    fun hk hy i hc hl hm => r.afterNone hk hy i (before i hc hm).1 hl (before i hc hm).2, r.below, r.newest,
    Nat.le_trans r.next hn, fun i hi => ?_, r.spaces⟩
  · by_cases h0 : cur₀ i
    · exact r.window hs i h0 hm hr hl
    · have := hnew i hc h0; have := r.next; omega
  · exact r.gone hg g hgo i hi (E.was L₀ L hc (E.made (r.known i (.inr (.inl ⟨g, hgo, hi⟩))).2))
  · obtain ⟨h1, h2⟩ := r.known i hi
    exact ⟨(E.mine i h2).mp h1, (E.made h2).made⟩

/-- What a write from pts `P` to `Q` owes the records of a chat it writes no gap over: what it takes out of the log above
the stored pts is the server's or heard; it adds no ghost; it stores what was made meanwhile and keeps the server's. -/
structure Moves (log : List LogEntry) (cur mine cl heard heard' : Nat → Prop) (P Q : Nat) (h t : HStore) : Prop where
  heard : ∀ i, heard i → heard' i
  touched : ∀ i, mine i → Made log i → ¬ StillAt log P i → StillAt log Q i → cur i ∨ heard' i
  ghost : ∀ i ∈ t.stored, Ghost log cur cl Q t i → i ∈ h.stored ∧ Ghost log cur cl P h i
  stores : ∀ i, cur i → MadeBy log Q i → MadeBy log P i ∧ i ∈ h.stored → i ∈ t.stored
  new : ∀ i, cur i → MadeBy log Q i → ¬ MadeBy log P i → i ∈ t.stored
  synced : t.synced = none → h.synced = none

theorem RecG.write (r : RecG log cur mine cl heard P n c h sm a) (M : Moves log cur mine cl heard heard' P Q h t) :
    RecG log cur mine cl heard' Q n c t sm a := by
  have keep : ∀ i, mine i ∧ Made log i → cur i ∨ heard i ∨ ¬ StillAt log P i → cur i ∨ heard' i ∨ ¬ StillAt log Q i := by
    intro i hm hi
    by_cases hs : StillAt log Q i
    · rcases hi with hi | hi | hi
      · exact .inl hi
      · exact .inr (.inl (M.heard i hi))
      · exact (M.touched i hm.1 hm.2 hi hs).imp id .inl
    · exact .inr (.inr hs)
  have stored : ∀ i, cur i → MadeBy log Q i → (MadeBy log P i → i ∈ h.stored) → i ∈ t.stored := by
    intro i hc hm hi
    by_cases hp : MadeBy log P i
    · exact M.stores i hc hm ⟨hp, hi hp⟩
    · exact M.new i hc hm hp
  exact ⟨fun hg i hi => keep i (r.known i (.inl hi)) (r.ids hg i hi), r.window, r.inJust,
    fun hg cs hcs i hi hsp hgh => r.cands hg cs hcs i (M.ghost i hi hgh).1 hsp (M.ghost i hi hgh).2, r.gone,
    fun hg g hgo i hi hgh hst => r.batch hg g hgo i hi (M.ghost i hst hgh).2 (M.ghost i hst hgh).1,
    fun hg g hgo i hi => keep i (r.known i (.inr (.inr ⟨g, hgo, hi⟩))) (r.found hg g hgo i hi),
    fun hg i hc hl hm => stored i hc hm fun hp => r.after hg i hc hl hp,
    fun hk hy i hc hl hm => stored i hc hm fun hp => r.afterNone hk (M.synced hy) i hc hl hp, r.below, r.newest, r.next,
    r.known, r.spaces⟩

/-- A gap: the record is of an older epoch. What is left is its window and, in a channel without an anchor, what was made
since. A write that leaves an anchor owes the latter nothing. -/
theorem RecG.gap (r : RecG log cur mine cl heard P n c h sm a)
    (hno : c = false → t.synced = none → ∀ i, cur i → a.next ≤ i → MadeBy log Q i → i ∈ t.stored) :
    RecG log cur mine cl heard' Q n c t sm { a with gaps := 0 } :=
  have no : ¬ (0 : Nat) = 1 := by decide
  ⟨(absurd · no), r.window, r.inJust, (absurd · no), (absurd · no), (absurd · no), (absurd · no), (absurd · no), hno, r.below,
    r.newest, r.next, r.known, r.spaces⟩

theorem Moves.refl (hh : ∀ i, heard i → heard' i) : Moves log cur mine cl heard heard' P P h h :=
  ⟨hh, fun _ _ _ hn hs => absurd hs hn, fun _ hi hg => ⟨hi, hg⟩, fun _ _ _ hi => hi.2, fun _ _ hm hn => absurd hm hn, id⟩

theorem Moves.trans {heard'' : Nat → Prop} {u : HStore} (M : Moves log cur mine cl heard heard' P Q h t)
    (N : Moves log cur mine cl heard' heard'' Q R t u) : Moves log cur mine cl heard heard'' P R h u := by
  refine ⟨fun i hi => N.heard i (M.heard i hi), fun i hmi hm hn hs => ?_, fun i hi hg => ?_, fun i hc hm hi => ?_,
    fun i hc hm hn => ?_, fun hs => M.synced (N.synced hs)⟩
  · by_cases hq : StillAt log Q i
    · exact (M.touched i hmi hm hn hq).imp id (N.heard i)
    · exact N.touched i hmi hm hq hs
  · exact M.ghost i (N.ghost i hi hg).1 (N.ghost i hi hg).2
  · by_cases hq : MadeBy log Q i
    · exact N.stores i hc hm ⟨hq, M.stores i hc hq hi⟩
    · exact N.new i hc hm hq
  · by_cases hq : MadeBy log Q i
    · exact N.stores i hc hm ⟨hq, M.new i hc hq hn⟩
    · exact N.new i hc hm hq

/-- A batch keeps a record: its deletions are heard, every id made meanwhile is stored. -/
theorem Moves.writes {m : Nat → List Space} {D : List Nat} (hk : ∀ i ∈ h.stored, mine i ∧ Made log i) (L : ChatLog log cur mine)
    (W : Writes m log cur mine P Q h t D) (hh : ∀ i, heard i → heard' i) (hD : ∀ i ∈ D, heard' i) :
    Moves log cur mine cl heard heard' P Q h t := by
  obtain ⟨xs, d, B, hd, D'⟩ := W
  have hst : ∀ i, i ∈ t.stored ↔ (i ∈ h.stored ∨ i ∈ xs) ∧ i ∉ D := by
    intro i
    rw [D'.stored]
    rcases hd with rfl | ⟨rfl, rfl⟩
    · rw [raised_stored, (deliverAll_mainEq h m xs).stored, deliverInOrder_stored]
    · simp
  have hun : ∀ i, i ∈ h.unverified → i ∉ D → i ∈ t.unverified := by
    intro i hi hn
    refine (D'.unverified i).mpr ⟨?_, hn⟩
    rcases hd with rfl | ⟨_, rfl⟩
    · rw [raised_unverified, (deliverAll_mainEq h m xs).unverified, deliverInOrder_unverified]; exact hi
    · exact hi
  have hsy : t.synced = none → h.synced = none := by
    intro hs
    rw [D'.synced] at hs
    rcases hd with rfl | ⟨_, rfl⟩
    · have h1 := raised_synced_none hs
      rw [(deliverAll_mainEq h m xs).synced] at h1
      cases hlo : listMin xs with
      | none => unfold HStore.deliverInOrder at h1; rw [hlo] at h1; exact h1
      | some lo =>
        obtain ⟨hi, hhi⟩ := listMax_some_of_min hlo
        rw [deliverInOrder_synced hlo hhi] at h1; cases h1
    · exact hs
  have dead : ∀ i, mine i → Made log i → ¬ cur i → StillAt log Q i → i ∈ D ∨ StillAt log P i := by
    intro i hmi hm hc hs
    obtain ⟨e, he, hd⟩ := L.gone i hmi hm hc
    have hle : e.pts ≤ Q := Nat.le_of_not_lt fun hlt => by
      have := hs e he hlt; rw [deletes_touches hd] at this; cases this
    by_cases hp : P < e.pts
    · exact .inl (B.deletes e he hp hle i hd hmi)
    · exact .inr fun e' he' hp' => L.deletedLast e he e' he' i hd (by omega)
  refine ⟨hh, fun i hmi hm hn hs => ?_, fun i hi hg => ?_, fun i hc _ hi => ?_, fun i hc hm hn => ?_, hsy⟩
  · by_cases hc : cur i
    · exact .inl hc
    · exact .inr (hD i ((dead i hmi hm hc hs).resolve_right hn))
  · obtain ⟨hor, hnD⟩ := (hst i).mp hi
    obtain ⟨h1, h2, h3, h4⟩ := hg
    obtain ⟨hmi, hm⟩ : mine i ∧ Made log i :=
      hor.elim (hk i) fun hx => ⟨(B.made i hx).1, (B.made i hx).2.1.made⟩
    have hp := (dead i hmi hm h1 h2).resolve_left hnD
    refine ⟨hor.resolve_right fun hx => (B.made i hx).2.2 (madeBy_of_still hm hp), h1, hp,
      fun hu => h3 (hun i hu hnD), h4⟩
  · exact (hst i).mpr ⟨.inl hi.2, fun hd => B.gone i hd hc⟩
  · exact (hst i).mpr ⟨.inr ((B.all i hc hm).resolve_left hn), fun hd => B.gone i hd hc⟩

/-- What a write from pts `P` to `Q` heard deleted (`D`) and what it keeps of the store: a deleted id stays out, an id
nothing touched after `P` is stored only if it was, nothing becomes unverified. -/
structure Outs (log : List LogEntry) (mine : Nat → Prop) (P Q : Nat) (h t : HStore) (D : List Nat) : Prop where
  le : P ≤ Q
  still : ∀ i ∈ t.stored, StillAt log P i → i ∈ h.stored
  gone : ∀ i ∈ D, (∃ e ∈ log, e.pts ≤ Q ∧ e.deletes i = true) ∧ i ∉ t.stored
  unv : ∀ i ∈ t.unverified, i ∈ h.unverified
  dels : ∀ e ∈ log, P < e.pts → e.pts ≤ Q → ∀ i, e.deletes i = true → mine i → i ∉ t.stored

theorem Outs.refl : Outs log mine P P h h [] :=
  ⟨Nat.le_refl _, fun _ hi _ => hi, fun _ h => absurd h List.not_mem_nil, fun _ h => h,
    fun _ _ h1 h2 => absurd (Nat.lt_of_lt_of_le h1 h2) (Nat.lt_irrefl _)⟩

theorem Outs.raised : Outs log mine P P h h.raised [] :=
  ⟨Nat.le_refl _, fun _ hi _ => by rw [raised_stored] at hi; exact hi, fun _ h => absurd h List.not_mem_nil,
    fun _ hi => by rw [raised_unverified] at hi; exact hi,
    fun _ _ h1 h2 => absurd (Nat.lt_of_lt_of_le h1 h2) (Nat.lt_irrefl _)⟩

theorem Outs.trans {R : Nat} {D₁ D₂ : List Nat} {u : HStore} (L : ChatLog log cur mine) (o₁ : Outs log mine P Q h t D₁)
    (o₂ : Outs log mine Q R t u D₂) : Outs log mine P R h u (D₁ ++ D₂) := by
  refine ⟨Nat.le_trans o₁.le o₂.le, fun i hi hs => o₁.still i (o₂.still i hi (hs.mono o₁.le)) hs, fun i hi => ?_,
    fun i hi => o₁.unv i (o₂.unv i hi), fun e he h1 h2 i hd hm hu => ?_⟩
  rotate_left
  · by_cases hq : e.pts ≤ Q
    · exact o₁.dels e he h1 hq i hd hm (o₂.still i hu fun e' he' hlt => L.deletedLast e he e' he' i hd (by omega))
    · exact o₂.dels e he (by omega) h2 i hd hm hu
  rcases List.mem_append.mp hi with h1 | h2
  · obtain ⟨⟨e, he, hle, hd⟩, hn⟩ := o₁.gone i h1
    refine ⟨⟨e, he, Nat.le_trans hle o₂.le, hd⟩, fun hu => hn (o₂.still i hu fun e' he' hlt => ?_)⟩
    exact L.deletedLast e he e' he' i hd (by omega)
  · exact o₂.gone i h2

theorem Writes.outs {m : Nat → List Space} {D : List Nat} (W : Writes m log cur mine P Q h t D) : Outs log mine P Q h t D := by
  obtain ⟨xs, d, B, hd, D'⟩ := W
  have hst : ∀ i, i ∈ t.stored ↔ (i ∈ h.stored ∨ i ∈ xs) ∧ i ∉ D := by
    intro i
    rw [D'.stored]
    rcases hd with rfl | ⟨rfl, rfl⟩
    · rw [raised_stored, (deliverAll_mainEq h m xs).stored, deliverInOrder_stored]
    · simp
  refine ⟨B.le, fun i hi hs => ?_, fun i hi => ⟨?_, fun ht => ((hst i).mp ht).2 hi⟩, fun i hi => ?_,
    fun e he h1 h2 i hd hm ht => ((hst i).mp ht).2 (B.deletes e he h1 h2 i hd hm)⟩
  · refine ((hst i).mp hi).1.resolve_right fun hx => (B.made i hx).2.2 ?_
    exact madeBy_of_still (B.made i hx).2.1.made hs
  · obtain ⟨e, he, _, h2, hd'⟩ := B.del i hi
    exact ⟨e, he, h2, hd'⟩
  · have := ((D'.unverified i).mp hi).1
    rcases hd with rfl | ⟨_, rfl⟩
    · rw [raised_unverified, (deliverAll_mainEq h m xs).unverified, deliverInOrder_unverified] at this; exact this
    · exact this

/-! ### A record's own life -/

/-- Answered: its page is the server's, whole in its window, and nothing is made at or above its next id yet. -/
theorem RecG.born (hids : ∀ i ∈ a.ids, cur i)
    (hw : PageRec.Shaped a → ∀ i, cur i → a.entry.sp ∈ sm i → inRange a.justified i = true → i ∈ a.ids)
    (hsp : ∀ i ∈ a.ids, a.entry.sp ∈ sm i)
    (hin : PageRec.Shaped a → ∀ i ∈ a.ids, inRange a.justified i = true)
    (hcur : ∀ i, cur i → mine i ∧ Made log i) (hlt : ∀ i, cur i → i < n) (hn : a.next = n) (hnew : a.newest < n)
    (hc : a.cands = none) (hg : a.gone = none) (hf : a.found = none) :
    RecG log cur mine cl heard P n c h sm a where
  ids := fun _ i hi => .inl (hids i hi)
  window := fun hs i hi hm hr _ => hw hs i hi hm hr
  inJust := hin
  cands := fun _ cs h => by rw [hc] at h; cases h
  gone := fun _ g h => by rw [hg] at h; cases h
  batch := fun _ g h => by rw [hg] at h; cases h
  found := fun _ g h => by rw [hf] at h; cases h
  after := fun _ i hi hl => by have := hlt i hi; omega
  afterNone := fun _ _ i hi hl => by have := hlt i hi; omega
  below := fun i hi => hn ▸ hlt i (hids i hi)
  newest := hn ▸ hnew
  next := Nat.le_of_eq hn
  known := fun i hi => by
    rcases hi with hi | ⟨g, h, _⟩ | ⟨g, h, _⟩
    · exact hcur i (hids i hi)
    · rw [hg] at h; cases h
    · rw [hf] at h; cases h
  spaces := hsp

/-- The candidates read off the store as it is. -/
theorem RecG.read (r : RecG log cur mine cl heard P n c h sm a) {cs : List Nat}
    (hcs : a.gaps = 1 → ∀ i ∈ h.stored, a.entry.sp ∈ sm i → Ghost log cur cl P h i → inRange a.justified i = true → i ∈ cs) :
    RecG log cur mine cl heard P n c h sm { a with cands := some cs } :=
  { r with cands := fun hg _ h => by cases h; exact hcs hg }

/-- The batch asked, the old answer dropped. -/
theorem RecG.askAgain (r : RecG log cur mine cl heard P n c h sm a) (ids : List Nat) :
    RecG log cur mine cl heard P n c h sm { a with batch := ids, gone := none } :=
  { r with
    gone := fun _ _ h => by cases h
    batch := fun _ _ h => by cases h
    known := fun i hi => by
      rcases hi with hi | ⟨_, h, _⟩ | hi
      · exact r.known i (.inl hi)
      · cases h
      · exact r.known i (.inr (.inr hi)) }

/-- The batch asked, nothing answered yet. -/
theorem RecG.ask (r : RecG log cur mine cl heard P n c h sm a) {ids : List Nat} (hno : a.gone = none) :
    RecG log cur mine cl heard P n c h sm { a with batch := ids } :=
  { r with batch := fun _ g h => by rw [show a.gone = some g from h] at hno; cases hno }

/-- The confirmation answered by the server as it is, over the batch `B` it asked: gone the stored ids it lacks, found
the ones it has. Both are ids of the chat the log made: a stored one is (`k`, G's `known`), and so is a server id. -/
theorem RecG.confirm (r : RecG log cur mine cl heard P n c h sm a) (k : ∀ i ∈ h.stored, mine i ∧ Made log i)
    (L : ChatLog log cur mine) {B g f : List Nat} (hg : ∀ i ∈ g, ¬ cur i ∧ i ∈ h.stored)
    (hgB : ∀ i ∈ B, ¬ cur i → i ∈ h.stored → i ∈ g) (hf : ∀ i ∈ f, cur i) :
    RecG log cur mine cl heard P n c h sm { a with batch := B, gone := some g, found := some f } :=
  { r with
    gone := fun _ _ h i hi => by cases h; exact (hg i hi).1
    batch := fun _ _ h i hi hgh hs => by cases h; exact hgB i hi hgh.1 hs
    found := fun _ _ h i hi => by cases h; exact .inl (hf i hi)
    known := fun i hi => by
      rcases hi with hi | ⟨_, h, hi⟩ | ⟨_, h, hi⟩
      · exact r.known i (.inl hi)
      · cases h; exact k i (hg i hi).2
      · cases h; exact L.curMade i (hf i hi) }

/-- What the machine's own write of another page leaves a record: no new ghost, nothing of the server's lost, the anchor
not dropped. -/
theorem RecG.store (r : RecG log cur mine cl heard P n c h sm a)
    (hgh : ∀ i ∈ t.stored, Ghost log cur cl P t i → i ∈ h.stored ∧ Ghost log cur cl P h i)
    (hst : ∀ i, cur i → i ∈ h.stored → i ∈ t.stored) (hsy : t.synced = none → h.synced = none) :
    RecG log cur mine cl heard P n c t sm a :=
  r.write ⟨fun _ h => h, fun _ _ _ hn hs => absurd hs hn, hgh, fun i hc _ hi => hst i hc hi.2,
    fun _ _ hm hn => absurd hm hn, hsy⟩

end Proofs

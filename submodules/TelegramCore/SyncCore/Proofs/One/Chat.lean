import Proofs.One.Stored

/-!
G's invariant of one chat's history, and every write the finer store makes to it (phase C4b.3b): `ChatOk`, the seven
clauses `RStore.gClauses` checks on the runs, over predicates of an id, so that one lemma serves an account chat and a
channel. `cur` the server has it in this chat, `mk` the log made it at or below the stored pts, `un` no entry above the
stored pts touches it, `cl` one of the chat's history-clear tops, `kn` the log made it in this chat, `cap` the log made it.
Each write's lemma takes what the server's log says of the ids it writes as hypotheses over these predicates, and the
stored pts' move as new `mk'` and `un'`; `Proofs/One/Agrees.lean` gives them.
-/

namespace Proofs

open Model SyncCore SyncCore.History

structure ChatOk (cur mk un cl kn cap : Nat → Prop) (h : HStore) : Prop where
  made : ∀ i, cur i → mk i → i ∈ h.stored ∨ h.hole i
  later : ∀ i, cur i → ¬ mk i → i ∈ h.stored ∨ h.hole i ∨ ((∀ j ∈ h.stored, j < i) ∧ ∀ a, h.synced = some a → a < i)
  ghost : ∀ i ∈ h.stored, un i → i ∈ h.unverified ∨ cur i ∨ cl i ∨ h.hole i
  anchored : ∀ a, h.synced = some a → ∀ i, cur i → a < i → mk i → i ∈ h.stored
  above : ∀ a, h.synced = some a → ∀ i ∈ h.stored, a < i → un i → i ∈ h.unverified ∨ cur i ∨ cl i
  known : ∀ i ∈ h.stored, kn i
  capped : ∀ a, h.synced = some a → ∃ m, cap m ∧ a ≤ m
  /-- The anchor on a server id made after the stored pts is stored (the history world's `anchorTop`). -/
  top : ∀ a, h.synced = some a → cur a → a ∈ h.stored

variable {cur mk un cl kn cap cur' mk' un' cl' kn' cap' : Nat → Prop} {h t : HStore}

/-- The clauses read a history through its main history's fields only. -/
theorem ChatOk.congr (ok : ChatOk cur mk un cl kn cap h) (e : MainEq t h) : ChatOk cur mk un cl kn cap t := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := ok
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> simp only [e.stored, e.unverified, e.synced, e.hole] <;> assumption

/-- Where Postbox's raise leaves the anchor: where it was, at a stored id, or above the old one under no hole and below a
stored id. -/
theorem raised_anchor_cases (h : HStore) {a' : Nat} (ha' : h.raised.synced = some a') :
    h.synced = some a' ∨ a' ∈ h.stored ∨ (¬ h.hole a' ∧ ∃ n ∈ h.stored, a' < n) := by
  cases hs : h.synced with
  | none => rw [raised_synced_of_none h (.inl hs), hs] at ha'; cases ha'
  | some a =>
    cases hn : listMax h.stored with
    | none => rw [raised_synced_of_none h (.inr hn), hs] at ha'; exact .inl ha'
    | some n =>
      rw [raised_synced_of h hs hn] at ha'
      simp only [Option.some.injEq] at ha'
      subst ha'
      have hnm := listMax_mem hn
      unfold raiseTarget
      cases hl : lowestHoledAbove h.holes a with
      | none =>
        simp only [Option.map_none, Option.getD_none]
        by_cases hle : n ≤ a
        · left; congr 1; omega
        · right; left; rw [show max a n = n by omega]; exact hnm
      | some l =>
        simp only [Option.map_some, Option.getD_some]
        by_cases hle : min n (l - 1) ≤ a
        · left; congr 1; omega
        · by_cases hnl : n ≤ l - 1
          · right; left; rw [show max a (min n (l - 1)) = n by omega]; exact hnm
          · right; right
            rw [show max a (min n (l - 1)) = l - 1 by omega]
            refine ⟨fun hh => ?_, n, hnm, by omega⟩
            obtain ⟨l', hl', hle'⟩ := lowest_le (show a < l - 1 by omega) hh
            rw [hl] at hl'; cases hl'; have := lowest_ge hl; omega

/-- Postbox's raise of the anchor: at most to the newest stored id. -/
theorem ChatOk.raised (ok : ChatOk cur mk un cl kn cap h) (hk : ∀ i, kn i → cap i) : ChatOk cur mk un cl kn cap h.raised := by
  have hh : ∀ i, h.raised.hole i ↔ h.hole i := fun i => by simp [HStore.hole]
  have key : ∀ a', h.raised.synced = some a' → ∃ a, h.synced = some a ∧ a ≤ a' ∧ (a' = a ∨ ∃ n ∈ h.stored, a' ≤ n) := by
    intro a' ha'
    cases hs : h.synced with
    | none => rw [raised_synced_of_none h (.inl hs), hs] at ha'; cases ha'
    | some a =>
      cases hn : listMax h.stored with
      | none => rw [raised_synced_of_none h (.inr hn), hs] at ha'; cases ha'; exact ⟨_, rfl, Nat.le_refl _, .inl rfl⟩
      | some n =>
        rw [raised_synced_of h hs hn] at ha'
        have hr : raiseTarget h.holes a n ≤ n := by
          unfold raiseTarget; cases lowestHoledAbove h.holes a <;> simp <;> omega
        simp only [Option.some.injEq] at ha'
        refine ⟨a, rfl, by omega, ?_⟩
        by_cases hle : raiseTarget h.holes a n ≤ a
        · left; omega
        · right; exact ⟨n, listMax_mem hn, by omega⟩
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try simp only [raised_stored, raised_unverified, hh])
  · exact ok.made
  · intro i hc hm
    rcases ok.later i hc hm with h1 | h1 | ⟨h1, h2⟩
    · exact .inl h1
    · exact .inr (.inl h1)
    · refine .inr (.inr ⟨h1, fun a' ha' => ?_⟩)
      obtain ⟨a, ha, _, e | ⟨n, hn, hle⟩⟩ := key a' ha'
      · rw [e]; exact h2 a ha
      · exact Nat.lt_of_le_of_lt hle (h1 n hn)
  · exact ok.ghost
  · intro a' ha' i hc hlt hm
    obtain ⟨a, ha, hle, _⟩ := key a' ha'
    exact ok.anchored a ha i hc (by omega) hm
  · intro a' ha' i hi hlt hu
    obtain ⟨a, ha, hle, _⟩ := key a' ha'
    exact ok.above a ha i hi (by omega) hu
  · exact ok.known
  · intro a' ha'
    obtain ⟨a, ha, _, e | ⟨n, hn, hle⟩⟩ := key a' ha'
    · rw [e]; exact ok.capped a ha
    · exact ⟨n, hk n (ok.known n hn), hle⟩
  · intro a' ha' hc
    rcases raised_anchor_cases h ha' with e | hs | ⟨hh, n, hn, hlt⟩
    · exact ok.top a' e hc
    · exact hs
    · by_cases hm : mk a'
      · exact (ok.made a' hc hm).resolve_right hh
      · rcases ok.later a' hc hm with h1 | h1 | ⟨h1, _⟩
        · exact h1
        · exact absurd h1 hh
        · have := h1 n hn; omega

/-- The server moved (its log grew above the stored pts): a new id is made after the stored pts, above everything the
log made before; an id gone was touched above them. -/
theorem ChatOk.move (ok : ChatOk cur mk un cl kn cap h)
    (hcur : ∀ i, cur' i → cur i ∨ (¬ mk' i ∧ ∀ j, cap j → j < i)) (hmk : ∀ i, cur i → (mk' i ↔ mk i))
    (hun : ∀ i, kn i → un' i → un i ∧ (cur i → cur' i)) (hcl : ∀ i, cl i → cl' i) (hkn : ∀ i, kn i → kn' i)
    (hcap : ∀ i, cap i → cap' i) (hkc : ∀ i, kn i → cap i) : ChatOk cur' mk' un' cl' kn' cap' h := by
  refine ⟨?_, ?_, ?_, ?_, ?_, fun i hi => hkn i (ok.known i hi), fun a ha => ?_, fun a ha hc => ?_⟩
  · intro i hc hm
    rcases hcur i hc with hc' | ⟨hn, _⟩
    · exact ok.made i hc' ((hmk i hc').mp hm)
    · exact absurd hm hn
  · intro i hc hm
    rcases hcur i hc with hc' | ⟨_, hj⟩
    · exact ok.later i hc' fun x => hm ((hmk i hc').mpr x)
    · refine .inr (.inr ⟨fun j hj' => hj j (hkc j (ok.known j hj')), fun a ha => ?_⟩)
      obtain ⟨m, hm', hle⟩ := ok.capped a ha
      exact Nat.lt_of_le_of_lt hle (hj m hm')
  · intro i hi hu
    obtain ⟨hu', hc'⟩ := hun i (ok.known i hi) hu
    rcases ok.ghost i hi hu' with h1 | h1 | h1 | h1
    · exact .inl h1
    · exact .inr (.inl (hc' h1))
    · exact .inr (.inr (.inl (hcl i h1)))
    · exact .inr (.inr (.inr h1))
  · intro a ha i hc hlt hm
    rcases hcur i hc with hc' | ⟨hn, _⟩
    · exact ok.anchored a ha i hc' hlt ((hmk i hc').mp hm)
    · exact absurd hm hn
  · intro a ha i hi hlt hu
    obtain ⟨hu', hc'⟩ := hun i (ok.known i hi) hu
    rcases ok.above a ha i hi hlt hu' with h1 | h1 | h1
    · exact .inl h1
    · exact .inr (.inl (hc' h1))
    · exact .inr (.inr (hcl i h1))
  · obtain ⟨m, hm, hle⟩ := ok.capped a ha
    exact ⟨m, hcap m hm, hle⟩
  · rcases hcur a hc with hc' | ⟨_, hj⟩
    · exact ok.top a ha hc'
    · obtain ⟨m, hm', hle⟩ := ok.capped a ha
      have := hj m (hcap m hm' |> fun _ => hm'); omega

/-- A chat none of whose ids the log made: its history stores nothing, whatever the pts. -/
theorem ChatOk.unknown (ok : ChatOk cur mk un cl kn cap h) (hcur : ∀ i, ¬ cur' i) (hkn : ∀ i, ¬ kn i)
    (hcap : ∀ i, cap i → cap' i) : ChatOk cur' mk' un' cl' kn' cap' h := by
  have hs : ∀ i, i ∉ h.stored := fun i hi => hkn i (ok.known i hi)
  exact ⟨fun i hc => absurd hc (hcur i), fun i hc => absurd hc (hcur i), fun i hi => absurd hi (hs i),
    fun _ _ i hc => absurd hc (hcur i), fun _ _ i hi => absurd hi (hs i), fun i hi => absurd hi (hs i),
    fun a ha => let ⟨m, hm, hle⟩ := ok.capped a ha; ⟨m, hcap m hm, hle⟩, fun _ _ hc => absurd hc (hcur _)⟩

/-- In-order delivery of a batch made in `(P, P']`, with every server id made there in it: what the deletions of
`(P, P']` took stands in `cl'` until they are applied (`ChatOk.drop`). -/
theorem ChatOk.deliver (ok : ChatOk cur mk un cl kn cap h) {xs : List Nat}
    (hcur : ∀ i, cur i → mk' i → mk i ∨ i ∈ xs) (hmk : ∀ i, mk i → mk' i)
    (hlt : ∀ i, mk i → ∀ x ∈ xs, i < x) (hgt : ∀ i, cur i → ¬ mk' i → ∀ x ∈ xs, x < i)
    (hun : ∀ i ∈ h.stored, un' i → un i ∨ cur i ∨ cl' i) (hunx : ∀ i ∈ xs, un' i → cur i ∨ cl' i)
    (hum : ∀ i, kn i → un i → mk i) (hcl : ∀ i, cl i → cl' i) (hkx : ∀ i ∈ xs, kn i) (hkc : ∀ i, kn i → cap i) :
    ChatOk cur mk' un' cl' kn cap (h.deliverInOrder xs) := by
  cases hlo : listMin xs with
  | none =>
    have hx := listMin_none hlo; subst hx
    rw [deliverInOrder_nil]
    refine ⟨?_, ?_, ?_, ?_, ?_, ok.known, ok.capped, fun a ha hc => ok.top a ha hc⟩
    · intro i hc hm
      rcases hcur i hc hm with hm | hm
      · exact ok.made i hc hm
      · cases hm
    · intro i hc hm; exact ok.later i hc fun x => hm (hmk i x)
    · intro i hi hu
      rcases hun i hi hu with hu | hu | hu
      · rcases ok.ghost i hi hu with h1 | h1 | h1 | h1
        · exact .inl h1
        · exact .inr (.inl h1)
        · exact .inr (.inr (.inl (hcl i h1)))
        · exact .inr (.inr (.inr h1))
      · exact .inr (.inl hu)
      · exact .inr (.inr (.inl hu))
    · intro a ha i hc hl hm
      rcases hcur i hc hm with hm | hm
      · exact ok.anchored a ha i hc hl hm
      · cases hm
    · intro a ha i hi hl hu
      rcases hun i hi hu with hu | hu | hu
      · rcases ok.above a ha i hi hl hu with h1 | h1 | h1
        · exact .inl h1
        · exact .inr (.inl h1)
        · exact .inr (.inr (hcl i h1))
      · exact .inr (.inl hu)
      · exact .inr (.inr hu)
  | some lo =>
    obtain ⟨hi, hhi⟩ := listMax_some_of_min hlo
    have hloM := listMin_mem hlo
    have hhiM := listMax_mem hhi
    have hlh := listMin_le hlo hi hhiM
    have hsy := deliverInOrder_synced (s := h) hlo hhi
    have hst : ∀ i, i ∈ (h.deliverInOrder xs).stored ↔ i ∈ h.stored ∨ i ∈ xs := fun i => deliverInOrder_stored i
    -- a hole goes over `(anchor, hi]`, or from `hi` up with the anchor below it and nothing stored above
    have hcleared : ∀ i, h.hole i → (h.deliverInOrder xs).hole i ∨ (∃ a, h.synced = some a ∧ a < i ∧ i ≤ hi) ∨
        ((∀ j ∈ (h.deliverInOrder xs).stored, j ≤ hi) ∧ hi ≤ i ∧ ∀ a, h.synced = some a → a < hi) := by
      intro i hh
      by_cases hn : (h.deliverInOrder xs).hole i
      · exact .inl hn
      · rcases deliverInOrder_cleared hlo hhi hh hn with h1 | ⟨h1, h2⟩
        · exact .inr (.inl h1)
        · refine .inr (.inr ⟨h1, h2, fun a ha => Nat.lt_of_not_le fun hle => hn ?_⟩)
          unfold HStore.hole
          rw [deliverInOrder_holes_below hlo hhi ha hle]; exact hh
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
    · intro i hc hm
      rcases hcur i hc hm with hm | hm
      · have hil : i < lo := hlt i hm lo hloM
        rcases ok.made i hc hm with h1 | h1
        · exact .inl ((hst i).mpr (.inl h1))
        · rcases hcleared i h1 with h2 | ⟨a, ha, hai, _⟩ | ⟨_, h2, _⟩
          · exact .inr h2
          · exact .inl ((hst i).mpr (.inl (ok.anchored a ha i hc hai hm)))
          · omega
      · exact .inl ((hst i).mpr (.inr hm))
    · intro i hc hm
      have hxi := hgt i hc hm hi hhiM
      have hsyn : ∀ a', (∀ a, h.synced = some a → a < i) → (h.deliverInOrder xs).synced = some a' → a' < i := by
        intro a' hl ha'
        rw [hsy] at ha'; cases ha'
        have : h.anchor < i := by
          unfold HStore.anchor
          cases hs : h.synced with
          | none => simp; omega
          | some a => exact hl a hs
        omega
      rcases ok.later i hc (fun x => hm (hmk i x)) with h1 | h1 | ⟨h1, h2⟩
      · exact .inl ((hst i).mpr (.inl h1))
      · rcases hcleared i h1 with h2 | ⟨a, ha, hai, hle⟩ | ⟨h2, _, h3⟩
        · exact .inr (.inl h2)
        · omega
        · exact .inr (.inr ⟨fun j hj => Nat.lt_of_le_of_lt (h2 j hj) hxi,
            fun a' => hsyn a' fun a ha => Nat.lt_trans (h3 a ha) hxi⟩)
      · refine .inr (.inr ⟨fun j hj => ?_, fun a' => hsyn a' h2⟩)
        rcases (hst j).mp hj with hj | hj
        · exact h1 j hj
        · exact hgt i hc hm j hj
    · intro i hi' hu
      rw [deliverInOrder_unverified]
      have fromX : i ∈ xs → i ∈ h.unverified ∨ cur i ∨ cl' i ∨ (h.deliverInOrder xs).hole i := fun hx =>
        (hunx i hx hu).elim (fun x => .inr (.inl x)) fun x => .inr (.inr (.inl x))
      rcases (hst i).mp hi' with hi' | hx
      · rcases hun i hi' hu with hu | hu | hu
        · rcases ok.ghost i hi' hu with h1 | h1 | h1 | h1
          · exact .inl h1
          · exact .inr (.inl h1)
          · exact .inr (.inr (.inl (hcl i h1)))
          · have hil : i < lo := hlt i (hum i (ok.known i hi') hu) lo hloM
            rcases hcleared i h1 with h2 | ⟨a, ha, hai, _⟩ | ⟨_, h2, _⟩
            · exact .inr (.inr (.inr h2))
            · rcases ok.above a ha i hi' hai hu with h3 | h3 | h3
              · exact .inl h3
              · exact .inr (.inl h3)
              · exact .inr (.inr (.inl (hcl i h3)))
            · omega
        · exact .inr (.inl hu)
        · exact .inr (.inr (.inl hu))
      · exact fromX hx
    · intro a' ha' i hc hl hm
      rw [hsy] at ha'; cases ha'
      rcases hcur i hc hm with hm | hm
      · have := hlt i hm lo hloM; omega
      · exact (hst i).mpr (.inr hm)
    · intro a' ha' i hi' hl hu
      rw [hsy] at ha'; cases ha'
      rw [deliverInOrder_unverified]
      rcases (hst i).mp hi' with hi' | hx
      · rcases hun i hi' hu with hu | hu
        · have := hlt i (hum i (ok.known i hi') hu) lo hloM; omega
        · exact .inr hu
      · exact .inr (hunx i hx hu)
    · intro i hi'
      rcases (hst i).mp hi' with hi' | hx
      · exact ok.known i hi'
      · exact hkx i hx
    · intro a' ha'
      rw [hsy] at ha'; cases ha'
      by_cases hle : h.anchor ≤ hi
      · exact ⟨hi, hkc hi (hkx hi hhiM), by omega⟩
      · cases hs : h.synced with
        | none => simp [HStore.anchor, hs] at hle
        | some a =>
          obtain ⟨m, hm, ham⟩ := ok.capped a hs
          refine ⟨m, hm, ?_⟩
          simp only [HStore.anchor, hs, Option.getD_some] at hle ⊢
          omega
    · intro a' ha' hc
      rw [hsy] at ha'; cases ha'
      by_cases hle : h.anchor ≤ hi
      · exact ((hst _).mpr (.inr (by rw [show max h.anchor hi = hi by omega]; exact hhiM)))
      · cases hs : h.synced with
        | none => simp [HStore.anchor, hs] at hle
        | some a =>
          have ha : max h.anchor hi = a := by simp only [HStore.anchor, hs, Option.getD_some] at hle ⊢; omega
          rw [ha] at hc ⊢
          exact (hst a).mpr (.inl (ok.top a hs hc))

/-- Deleted ids out of the history: none of them is the server's, and the history-clear excuse given them goes. -/
theorem ChatOk.drop (ok : ChatOk cur mk un cl' kn cap h) {D : List Nat} (hD : ∀ i ∈ D, ¬ cur i)
    (hcl : ∀ i, cl' i → cl i ∨ i ∈ D) (hst : ∀ i, i ∈ t.stored ↔ i ∈ h.stored ∧ i ∉ D)
    (hun : ∀ i, i ∈ t.unverified ↔ i ∈ h.unverified ∧ i ∉ D) (hho : t.holes = h.holes) (hsy : t.synced = h.synced) :
    ChatOk cur mk un cl kn cap t := by
  have hh : ∀ i, t.hole i ↔ h.hole i := fun i => by simp [HStore.hole, hho]
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try simp only [hh, hsy])
  · intro i hc hm
    exact (ok.made i hc hm).imp (fun h1 => (hst i).mpr ⟨h1, fun hd => hD i hd hc⟩) id
  · intro i hc hm
    refine (ok.later i hc hm).imp (fun h1 => (hst i).mpr ⟨h1, fun hd => hD i hd hc⟩) (Or.imp id fun h1 => ?_)
    exact ⟨fun j hj => h1.1 j ((hst j).mp hj).1, h1.2⟩
  · intro i hi hu
    obtain ⟨h1, h2⟩ := (hst i).mp hi
    rcases ok.ghost i h1 hu with h3 | h3 | h3 | h3
    · exact .inl ((hun i).mpr ⟨h3, h2⟩)
    · exact .inr (.inl h3)
    · exact .inr (.inr (.inl ((hcl i h3).resolve_right h2)))
    · exact .inr (.inr (.inr h3))
  · intro a ha i hc hl hm
    exact (hst i).mpr ⟨ok.anchored a ha i hc hl hm, fun hd => hD i hd hc⟩
  · intro a ha i hi hl hu
    obtain ⟨h1, h2⟩ := (hst i).mp hi
    rcases ok.above a ha i h1 hl hu with h3 | h3 | h3
    · exact .inl ((hun i).mpr ⟨h3, h2⟩)
    · exact .inr (.inl h3)
    · exact .inr (.inr ((hcl i h3).resolve_right h2))
  · exact fun i hi => ok.known i ((hst i).mp hi).1
  · exact ok.capped
  · exact fun a ha hc => (hst a).mpr ⟨ok.top a ha hc, fun hd => hD a hd hc⟩

/-- `clearAboveIf x` takes a hole only from `x` up, with its condition and nothing stored above `x`. -/
theorem clearAboveIf_cleared {s : HStore} {c : Bool} {x i : Nat} (hh : s.hole i) :
    (s.clearAboveIf c x).hole i ∨ (c = true ∧ x ≤ i ∧ ∀ j ∈ s.stored, j ≤ x) := by
  by_cases hc : c = true
  · by_cases hx : i < x
    · exact .inl (clearAboveIf_hole_keep hh (.inl hx))
    · by_cases ha : ∃ j ∈ s.stored, x < j
      · exact .inl (clearAboveIf_hole_keep hh (.inr ha))
      · exact .inr ⟨hc, by omega, fun j hj => Nat.le_of_not_lt fun hl => ha ⟨j, hj, hl⟩⟩
  · left; unfold HStore.clearAboveIf; rw [ite_eq_right hc]; exact hh

theorem clearsAbove_lt {s : HStore} {x : Nat} (hc : s.clearsAbove x = true) : ∀ a, s.synced = some a → a < x := by
  intro a ha; unfold HStore.clearsAbove at hc; rw [ha] at hc; simpa using hc

/-- A too-long answer over its messages `xs` (every one stored): the server ids the log made at or below its pts are at
or below its newest message, which the answer carries. -/
theorem ChatOk.tooLong (ok : ChatOk cur mk un cl kn cap h) {xs : List Nat}
    (hcur : ∀ i, cur i → mk' i → ∃ x ∈ xs, i ≤ x) (hmk : ∀ i, mk i → mk' i)
    (hgt : ∀ i, cur i → ¬ mk' i → ∀ x ∈ xs, x < i) (hunx : ∀ i ∈ xs, un' i → cur i) (hreal : ∀ i, cur i → 1 ≤ i ∧ i ≤ topId)
    (hkx : ∀ i ∈ xs, kn i) (hkc : ∀ i, kn i → cap i) : ChatOk cur mk' un' cl kn cap (tooLongStore h xs xs.length) := by
  have hbs : ∀ i, i ∈ (tooLongBase h xs xs.length).stored ↔ i ∈ h.stored ∨ i ∈ xs := by
    intro i
    unfold tooLongBase
    simp only [List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
    rw [← List.length_reverse, List.take_length, List.mem_reverse]
    by_cases hs : i ∈ h.stored <;> simp [hs]
  have hbh : ∀ i, h.hole i → (tooLongBase h xs xs.length).hole i := by
    intro i hh
    obtain ⟨r, hr, h1⟩ := hh
    exact ⟨r, by unfold tooLongBase; exact List.mem_append_left _ hr, h1⟩
  cases hM : listMax xs with
  | none =>
    have hx := listMax_none hM; subst hx
    have e : tooLongStore h [] 0 = tooLongBase h [] 0 := rfl
    have hsy : (tooLongBase h [] 0).synced = h.synced := rfl
    have hbs' : ∀ i, i ∈ (tooLongBase h [] 0).stored ↔ i ∈ h.stored := fun i => by simpa using hbs i
    have hno : ∀ i, cur i → ¬ mk' i := fun i hc hm => by obtain ⟨x, hx, _⟩ := hcur i hc hm; cases hx
    have hu : ∀ i ∈ (tooLongBase h [] 0).stored, i ∈ (tooLongBase h [] 0).unverified := fun i hi =>
      List.mem_append_right _ ((hbs' i).mp hi)
    show ChatOk cur mk' un' cl kn cap (tooLongStore h [] 0)
    rw [e]
    refine ⟨fun i hc hm => absurd hm (hno i hc), ?_, fun i hi _ => .inl (hu i hi), fun _ _ i hc _ hm => absurd hm (hno i hc),
      fun _ _ i hi _ _ => .inl (hu i hi), fun i hi => ok.known i ((hbs' i).mp hi), fun a ha => ok.capped a (hsy ▸ ha),
      fun a ha hc => (hbs' a).mpr (ok.top a (hsy ▸ ha) hc)⟩
    intro i hc hm
    rcases ok.later i hc (fun x => hm (hmk i x)) with h1 | h1 | ⟨h1, h2⟩
    · exact .inl ((hbs' i).mpr h1)
    · exact .inr (.inl (hbh i h1))
    · exact .inr (.inr ⟨fun j hj => h1 j ((hbs' j).mp hj), fun a ha => h2 a (hsy ▸ ha)⟩)
  | some top =>
    have htM := listMax_mem hM
    have e : tooLongStore h xs xs.length = (tooLongBase h xs xs.length).clearAboveIf (h.clearsAbove top) top := by
      unfold tooLongStore; rw [hM]
    have hsy : (tooLongBase h xs xs.length).synced = some (max h.anchor top) := by unfold tooLongBase; simp only [hM]
    have hle : ∀ i, cur i → mk' i → i ≤ top := fun i hc hm => by
      obtain ⟨x, hx, hi⟩ := hcur i hc hm; exact Nat.le_trans hi (listMax_ge hM x hx)
    have hu : ∀ i ∈ h.stored, i ∈ (tooLongBase h xs xs.length).unverified := fun i hi => List.mem_append_right _ hi
    have hnew : ∀ i, h.anchor < i → i < top → i ≤ topId → (tooLongBase h xs xs.length).hole i := by
      intro i h1 h2 h3
      have h4 : tooLongHole h.synced xs = some (h.anchor + 1, min (top - 1) topId) := by
        unfold tooLongHole
        have e1 : (h.synced.map (· + 1)).getD 1 = h.anchor + 1 := by
          unfold HStore.anchor; cases h.synced <;> simp
        simp only [e1, hM, Option.map_some, Option.getD_some]
        rw [ite_eq_left (by omega)]
      unfold HStore.hole tooLongBase
      simp only [h4, Option.map_some, Option.getD_some]
      exact (inHole_append_uncovered _ _ _ i).mpr (.inr ⟨by omega, by omega⟩)
    rw [e]
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
      (try simp only [clearAboveIf_stored, clearAboveIf_unverified, clearAboveIf_synced, hsy, Option.some.injEq])
    · intro i hc hm
      rcases Nat.lt_or_ge i top with hlt | hge
      · by_cases hai : h.anchor < i
        · exact .inr (clearAboveIf_hole_keep (hnew i hai hlt (hreal i hc).2) (.inl hlt))
        · have hold : i ∈ h.stored ∨ h.hole i := by
            by_cases hm0 : mk i
            · exact ok.made i hc hm0
            · rcases ok.later i hc hm0 with h1 | h1 | ⟨_, h2⟩
              · exact .inl h1
              · exact .inr h1
              · exfalso
                cases hs : h.synced with
                | none => simp only [HStore.anchor, hs, Option.getD_none] at hai; have := (hreal i hc).1; omega
                | some a => have := h2 a hs; simp only [HStore.anchor, hs, Option.getD_some] at hai; omega
          exact hold.imp (fun x => (hbs i).mpr (.inl x)) fun x => clearAboveIf_hole_keep (hbh i x) (.inl hlt)
      · have : i = top := by have := hle i hc hm; omega
        subst this; exact .inl ((hbs i).mpr (.inr htM))
    · intro i hc hm
      have hti := hgt i hc hm top htM
      rcases ok.later i hc (fun x => hm (hmk i x)) with h1 | h1 | ⟨h1, h2⟩
      · exact .inl ((hbs i).mpr (.inl h1))
      · rcases clearAboveIf_cleared (c := h.clearsAbove top) (x := top) (hbh i h1) with h3 | ⟨h3, _, h4⟩
        · exact .inr (.inl h3)
        · refine .inr (.inr ⟨fun j hj => Nat.lt_of_le_of_lt (h4 j hj) hti, fun a ha => ?_⟩)
          subst ha
          have : h.anchor < top ∨ h.anchor = 0 := by
            cases hs : h.synced with
            | none => right; simp [HStore.anchor, hs]
            | some a => left; have := clearsAbove_lt h3 a hs; simpa [HStore.anchor, hs] using this
          omega
      · refine .inr (.inr ⟨fun j hj => ?_, fun a ha => ?_⟩)
        · rcases (hbs j).mp hj with hj | hj
          · exact h1 j hj
          · exact hgt i hc hm j hj
        · subst ha
          cases hs : h.synced with
          | none => simp only [HStore.anchor, hs, Option.getD_none]; omega
          | some a => have := h2 a hs; simp only [HStore.anchor, hs, Option.getD_some]; omega
    · intro i hi hu'
      rcases (hbs i).mp hi with hi | hi
      · exact .inl (hu i hi)
      · exact .inr (.inl (hunx i hi hu'))
    · intro a ha i hc hl hm; have := hle i hc hm; omega
    · intro a _ i hi _ hu'
      rcases (hbs i).mp hi with hi | hi
      · exact .inl (hu i hi)
      · exact .inr (.inl (hunx i hi hu'))
    · intro i hi
      rcases (hbs i).mp hi with hi | hi
      · exact ok.known i hi
      · exact hkx i hi
    · intro a ha
      subst ha
      by_cases hle' : h.anchor ≤ top
      · exact ⟨top, hkc top (hkx top htM), by omega⟩
      · cases hs : h.synced with
        | none => simp [HStore.anchor, hs] at hle'
        | some a =>
          obtain ⟨m, hm, ham⟩ := ok.capped a hs
          refine ⟨m, hm, ?_⟩
          simp only [HStore.anchor, hs, Option.getD_some] at hle' ⊢
          omega
    · intro a ha hc
      subst ha
      by_cases hle' : h.anchor ≤ top
      · exact ((hbs _).mpr (.inr (by rw [show max h.anchor top = top by omega]; exact htM)))
      · cases hs : h.synced with
        | none => simp [HStore.anchor, hs] at hle'
        | some a =>
          have ha : max h.anchor top = a := by simp only [HStore.anchor, hs, Option.getD_some] at hle' ⊢; omega
          rw [ha] at hc ⊢
          exact (hbs a).mpr (.inl (ok.top a hs hc))

/-- What an account reset says of a listed chat's top `top` at its answer's pts: the server's ids made by then are at or
below it, the later ones above it. -/
structure TopAt (cur mk' un' cl kn : Nat → Prop) (top : Nat) : Prop where
  le : ∀ i, cur i → mk' i → i ≤ top
  lt : ∀ i, cur i → ¬ mk' i → top < i
  un : un' top → cur top ∨ cl top
  kn : kn top

/-- The account reset of a listed chat at its answer. The answer's dialogs may be newer than its pts, so the top may be
an id made after it: every id below the top lies under the reset's hole, every later one above it. -/
theorem chatOk_accountReset {top : Nat} (hkn : ∀ i ∈ h.stored, kn i) (hle : ∀ i, cur i → mk' i → i ≤ top)
    (hun : un' top → cur top ∨ cl top) (hkt : kn top)
    (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i) (hkc : ∀ i, kn i → cap i) (m : Nat → List Space) :
    ChatOk cur mk' un' cl kn cap (accountResetStoreAll m h [top]) := by
  obtain ⟨hs, _, _, hsy, hho⟩ := accountReset_some m h (server := [top]) (top := top) rfl
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try simp only [hsy, Option.some.injEq])
  · intro i hc hm
    have hle := hle i hc hm
    by_cases e : i = top
    · exact .inl ((hs i).mpr ⟨.inr e, hle⟩)
    · exact .inr (hho i (by omega) (.inr (hreal i (hck i hc))))
  · intro i hc _
    rcases Nat.lt_trichotomy i top with hlt | e | hlt
    · exact .inr (.inl (hho i hlt (.inr (hreal i (hck i hc)))))
    · exact .inl ((hs i).mpr ⟨.inr e, Nat.le_of_eq e⟩)
    exact .inr (.inr ⟨fun j hj => Nat.lt_of_le_of_lt ((hs j).mp hj).2 hlt, fun a ha => ha ▸ hlt⟩)
  · intro i hi hu
    obtain ⟨h1, h2⟩ := (hs i).mp hi
    by_cases e : i = top
    · subst e; exact (hun hu).elim (fun x => .inr (.inl x)) fun x => .inr (.inr (.inl x))
    · exact .inr (.inr (.inr (hho i (by omega) (.inr (hreal i (hkn i (h1.resolve_right e)))))))
  · intro a ha i hc hl hm; subst ha; have := hle i hc hm; omega
  · intro a ha i hi hl; subst ha; have := ((hs i).mp hi).2; omega
  · intro i hi
    rcases ((hs i).mp hi).1 with h1 | h1
    · exact hkn i h1
    · exact h1 ▸ hkt
  · intro a ha; subst ha; exact ⟨top, hkc top hkt, Nat.le_refl _⟩
  · intro a ha _; subst ha; exact ((hs _).mpr ⟨.inr rfl, Nat.le_refl _⟩)

/-- A whole hole excuses everything: a chat the reset leaves out, past its answer or not. -/
theorem chatOk_holed (hkn : ∀ i ∈ t.stored, kn i) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i)
    (hho : ∀ i, 1 ≤ i ∧ i ≤ topId → t.hole i) (hsy : t.synced = none) : ChatOk cur mk un cl kn cap t := by
  have hno : ∀ a, t.synced ≠ some a := fun a ha => by rw [hsy] at ha; cases ha
  exact ⟨fun i hc _ => .inr (hho i (hreal i (hck i hc))), fun i hc _ => .inr (.inl (hho i (hreal i (hck i hc)))),
    fun i hi _ => .inr (.inr (.inr (hho i (hreal i (hkn i hi))))), fun a ha => absurd ha (hno a),
    fun a ha => absurd ha (hno a), hkn, fun a ha => absurd ha (hno a), fun a ha => absurd ha (hno a)⟩

theorem chatOk_accountResetNone (hkn : ∀ i ∈ h.stored, kn i) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId)
    (hck : ∀ i, cur i → kn i) (m : Nat → List Space) : ChatOk cur mk un cl kn cap (accountResetStoreAll m h []) := by
  obtain ⟨hs, _, _, hsy, hho⟩ := accountReset_none m h (server := []) rfl
  exact chatOk_holed (fun i hi => hkn i (hs ▸ hi)) hreal hck (fun i hi => (hho i).mpr (.inr hi)) hsy

/-- Past its answer an account reset clears no hole: every id lies under one. -/
theorem accountResetPast_hole (m : Nat → List Space) (h : HStore) (top : Nat) {i : Nat} (hi : 1 ≤ i ∧ i ≤ topId) :
    (accountResetPastStoreAll m h top).hole i := by
  unfold accountResetPastStoreAll
  dsimp only
  have e0 := addOthersEvery_mainEq ({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none } : HStore) 1 topId
  have h0 : HStore.hole (({ h with holes := h.holes ++ uncovered h.holes 1 topId, synced := none } : HStore).addOthersEvery 1 topId) i := by
    rw [e0.hole]; simp only [HStore.hole]; exact (inHole_append_uncovered _ _ _ i).mpr (.inr hi)
  show HStore.hole (if _ then _ else _) i
  split
  · exact h0
  · rw [(storeOutAllFresh_mainEq _ _ _).hole]
    simp only [HStore.hole, HStore.storeOutFresh]
    exact (inHole_append_uncovered _ _ _ i).mpr (.inl h0)

/-- The account reset of a listed chat past its answer: every server id made between the two is stored (`howed`). Its
top may be gone since: it waits under the reset's hole. -/
theorem chatOk_accountResetPast {top : Nat} (hkn : ∀ i ∈ h.stored, kn i)
    (howed : ∀ i, cur i → mk i → top < i → i ∈ h.stored) (hkt : kn top)
    (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i) (hkc : ∀ i, kn i → cap i) (m : Nat → List Space) :
    ChatOk cur mk un cl kn cap (accountResetPastStoreAll m h top) := by
  obtain ⟨hs, _, _, hsy, _⟩ := accountResetPast_facts m h top
  have hho : ∀ i, kn i → (accountResetPastStoreAll m h top).hole i := fun i hk => accountResetPast_hole m h top (hreal i hk)
  have htm : top ∈ (accountResetPastStoreAll m h top).stored := (hs top).mpr (.inr rfl)
  obtain ⟨n, hn⟩ : ∃ n, listMax (accountResetPastStoreAll m h top).stored = some n := by
    cases hM : listMax (accountResetPastStoreAll m h top).stored with
    | none => rw [listMax_none hM] at htm; cases htm
    | some n => exact ⟨n, rfl⟩
  have hnM := listMax_mem hn
  have hnG := listMax_ge hn
  rw [hn, Option.getD_some] at hsy
  have hkn' : ∀ i ∈ (accountResetPastStoreAll m h top).stored, kn i := fun i hi =>
    ((hs i).mp hi).elim (hkn i) fun e => e ▸ hkt
  refine ⟨fun i hc _ => .inr (hho i (hck i hc)), fun i hc _ => .inr (.inl (hho i (hck i hc))),
    fun i hi _ => .inr (.inr (.inr (hho i (hkn' i hi)))), ?_, ?_, hkn', ?_, ?_⟩
  · intro a ha i hc hl hm
    rw [hsy] at ha; cases ha
    exact (hs i).mpr (.inl (howed i hc hm (Nat.lt_of_le_of_lt (hnG top htm) hl)))
  · intro a ha i hi hl; rw [hsy] at ha; cases ha; have := hnG i hi; omega
  · intro a ha; rw [hsy] at ha; cases ha; exact ⟨n, hkc n (hkn' n hnM), Nat.le_refl _⟩
  · intro a ha _; rw [hsy] at ha; cases ha; exact hnM

/-- The same when the answer lists no top: every server id the log made by the stored pts is stored. -/
theorem chatOk_accountResetPastNone (hkn : ∀ i ∈ h.stored, kn i) (howed : ∀ i, cur i → mk i → i ∈ h.stored)
    (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i) (hkc : ∀ i, kn i → cap i) :
    ChatOk cur mk un cl kn cap (accountResetPastNoTopAll h) := by
  obtain ⟨hs, _, _, hsy, hh⟩ := accountResetPastNoTop_facts h
  have hho : ∀ i, kn i → (accountResetPastNoTopAll h).hole i := fun i hk => hh i (.inr (hreal i hk))
  refine ⟨fun i hc _ => .inr (hho i (hck i hc)), fun i hc _ => .inr (.inl (hho i (hck i hc))),
    fun i hi _ => .inr (.inr (.inr (hho i (hkn i (hs ▸ hi))))), fun a _ i hc _ hm => hs ▸ howed i hc hm, ?_,
    fun i hi => hkn i (hs ▸ hi), ?_, ?_⟩
  · intro a ha i hi hl
    rw [hsy] at ha; rw [hs] at hi
    have := listMax_ge ha i hi; omega
  · intro a ha
    rw [hsy] at ha
    exact ⟨a, hkc a (hkn a (listMax_mem ha)), Nat.le_refl _⟩
  · intro a ha _
    rw [hsy] at ha; rw [hs]; exact (listMax_mem ha)

/-! ### A channel's account reset -/

/-- `chTopClear` takes a hole only from the top up, with its condition and nothing left stored above the top. -/
theorem chTopClear_cleared (m : Nat → List Space) (s : HStore) (c : Bool) (top : Nat) {i : Nat} (hh : s.hole i) :
    (chTopClear m s c top).hole i ∨ (c = true ∧ top ≤ i ∧ ∀ j ∈ (chTopClear m s c top).stored, j ≤ top) := by
  have hk : (channelResetTop m s top).hole i := by
    unfold channelResetTop; split
    · exact hh
    · rw [(storeOutAllFresh_mainEq _ _ _).hole]
      simp only [HStore.hole, HStore.storeOutFresh]
      exact (inHole_append_uncovered _ _ _ i).mpr (.inl hh)
  have e : MainEq (chTopClear m s c top) ((channelResetTop m s top).clearAboveIf c top) := clearTagsAboveIf_mainEq _ _ _
  rw [e.hole, e.stored, clearAboveIf_stored]
  exact clearAboveIf_cleared hk

/-- The reset's hole alone (a channel the page leaves out, or whose top the store took a newer write of). -/
theorem ChatOk.channelHoles (ok : ChatOk cur mk un cl kn cap h) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId)
    (hck : ∀ i, cur i → kn i) : ChatOk cur mk un cl kn cap (channelResetHoles h) := by
  obtain ⟨hs, hu, _, hsy, hho⟩ := channelResetHoles_facts h
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try simp only [hs, hu, hsy])
  · exact fun i hc _ => .inr (hho i (.inr (hreal i (hck i hc))))
  · exact fun i hc _ => .inr (.inl (hho i (.inr (hreal i (hck i hc)))))
  · exact fun i hi _ => .inr (.inr (.inr (hho i (.inr (hreal i (ok.known i hi))))))
  · exact ok.anchored
  · exact ok.above
  · exact ok.known
  · exact ok.capped
  · exact ok.top

/-- The four facts a channel reset with a top reads of the top's store. -/
theorem chTop_facts (m : Nat → List Space) (h : HStore) (c : Bool) (top : Nat) :
    (∀ i, i ∈ (chTopClear m (channelResetHoles h) c top).stored ↔ i ∈ h.stored ∨ i = top) ∧
    (chTopClear m (channelResetHoles h) c top).unverified = h.unverified ∧
    (chTopClear m (channelResetHoles h) c top).synced = h.synced ∧
    ∀ i, 1 ≤ i ∧ i ≤ topId → (chTopClear m (channelResetHoles h) c top).hole i ∨
      (c = true ∧ top ≤ i ∧ ∀ j ∈ (chTopClear m (channelResetHoles h) c top).stored, j ≤ top) := by
  obtain ⟨hs, hu, _, hsy, hho⟩ := channelResetHoles_facts h
  have hf := chTopClear_facts m (channelResetHoles h) c top
  refine ⟨fun i => by rw [hf.1, hs], by rw [hf.2.1, hu], by rw [hf.2.2.2.1, hsy], fun i hi => ?_⟩
  exact chTopClear_cleared m _ c top (hho i (.inr hi))

/-- Past the answer: the top, which no entry up to the stored pts touched since, is stored and the anchor kept. `hroot`:
without an anchor the server has no id the log made at or below the stored pts (`Rooted`). -/
theorem ChatOk.channelPast (ok : ChatOk cur mk un cl kn cap h) {top : Nat} (hlt : ∀ i, cur i → ¬ mk i → top < i)
    (hroot : h.synced = none → ∀ i, cur i → ¬ mk i) (hun : un top → cur top)
    (hkt : kn top) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i) (m : Nat → List Space) :
    ChatOk cur mk un cl kn cap (channelResetStoreAll m h (.past top)) := by
  rw [channelResetStoreAll_past]
  have hcA : (channelResetHoles h).clearsAbove top = h.clearsAbove top := by
    unfold HStore.clearsAbove; rw [(channelResetHoles_facts h).2.2.2.1]
  rw [hcA]
  obtain ⟨hs, hu, hsy, hho⟩ := chTop_facts m h (h.clearsAbove top) top
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try simp only [hu, hsy])
  · intro i hc hm
    rcases hho i (hreal i (hck i hc)) with h1 | ⟨h1, h2, _⟩
    · exact .inr h1
    · by_cases e : i = top
      · exact .inl ((hs i).mpr (.inr e))
      · cases hsn : h.synced with
        | none => exact absurd hm (hroot hsn i hc)
        | some a =>
          have := clearsAbove_lt h1 a hsn
          exact .inl ((hs i).mpr (.inl (ok.anchored a hsn i hc (by omega) hm)))
  · intro i hc hm
    rcases hho i (hreal i (hck i hc)) with h1 | ⟨h1, _, h3⟩
    · exact .inr (.inl h1)
    · have h4 := hlt i hc hm
      exact .inr (.inr ⟨fun j hj => Nat.lt_of_le_of_lt (h3 j hj) h4, fun a ha => Nat.lt_trans (clearsAbove_lt h1 a ha) h4⟩)
  · intro i hi hu'
    have hki : kn i := ((hs i).mp hi).elim (ok.known i) fun e => e ▸ hkt
    rcases hho i (hreal i hki) with h1 | ⟨_, h2, h3⟩
    · exact .inr (.inr (.inr h1))
    · have e : i = top := Nat.le_antisymm (h3 i hi) h2
      subst e; exact .inr (.inl (hun hu'))
  · exact fun a ha i hc hl hm => (hs i).mpr (.inl (ok.anchored a ha i hc hl hm))
  · intro a ha i hi hl hu'
    rcases (hs i).mp hi with h1 | h1
    · exact ok.above a ha i h1 hl hu'
    · subst h1; exact .inr (.inl (hun hu'))
  · exact fun i hi => ((hs i).mp hi).elim (ok.known i) fun e => e ▸ hkt
  · exact ok.capped
  · exact fun a ha hc => (hs a).mpr (.inl (ok.top a ha hc))

/-- At the answer: the top stored, the holes from it up cleared and an anchor above it brought down to it when nothing is
stored above it. -/
theorem ChatOk.channelAtAnswer (ok : ChatOk cur mk un cl kn cap h) {top : Nat} (ht : TopAt cur mk un (fun _ => False) kn top)
    (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i) (m : Nat → List Space) :
    ChatOk cur mk un cl kn cap (channelResetStoreAll m h (.atAnswer top)) := by
  rw [channelResetStoreAll_atAnswer]
  obtain ⟨hs, hu, hsy, hho⟩ := chTop_facts m h true top
  have hts : (channelResetTop m (channelResetHoles h) top).stored = (chTopClear m (channelResetHoles h) true top).stored := by
    unfold chTopClear
    rw [(clearTagsAboveIf_mainEq _ _ _).stored, clearAboveIf_stored]
  have hki : ∀ i ∈ (chTopClear m (channelResetHoles h) true top).stored, kn i := fun i hi =>
    ((hs i).mp hi).elim (ok.known i) fun e => e ▸ ht.kn
  have hunT : un top → cur top := fun x => (ht.un x).resolve_right id
  have main : ∀ sy, (∀ a', sy = some a' → ∃ a, h.synced = some a ∧ a' ≤ a ∧
        (a' = a ∨ (a' = top ∧ ∀ j ∈ (chTopClear m (channelResetHoles h) true top).stored, j ≤ top))) →
      ((∀ j ∈ (chTopClear m (channelResetHoles h) true top).stored, j ≤ top) → ∀ a', sy = some a' → a' ≤ top) →
      ChatOk cur mk un cl kn cap { chTopClear m (channelResetHoles h) true top with synced := sy } := by
    intro sy hsyn hlow
    refine ⟨?_, ?_, ?_, ?_, ?_, hki, ?_, ?_⟩
    · intro i hc hm
      rcases hho i (hreal i (hck i hc)) with h1 | ⟨_, h2, _⟩
      · exact .inr h1
      · exact .inl ((hs i).mpr (.inr (Nat.le_antisymm (ht.le i hc hm) h2)))
    · intro i hc hm
      rcases hho i (hreal i (hck i hc)) with h1 | ⟨_, _, h3⟩
      · exact .inr (.inl h1)
      · have h4 := ht.lt i hc hm
        exact .inr (.inr ⟨fun j hj => Nat.lt_of_le_of_lt (h3 j hj) h4, fun a ha => Nat.lt_of_le_of_lt (hlow h3 a ha) h4⟩)
    · intro i hi hu'
      rcases hho i (hreal i (hki i hi)) with h1 | ⟨_, h2, h3⟩
      · exact .inr (.inr (.inr h1))
      · have e : i = top := Nat.le_antisymm (h3 i hi) h2
        subst e; exact .inr (.inl (hunT hu'))
    · intro a' ha' i hc hl hm
      obtain ⟨a, ha, _, e | ⟨e, _⟩⟩ := hsyn a' ha'
      · exact (hs i).mpr (.inl (ok.anchored a ha i hc (e ▸ hl) hm))
      · have := ht.le i hc hm; omega
    · intro a' ha' i hi hl hu'
      obtain ⟨a, ha, _, e | ⟨e, hall⟩⟩ := hsyn a' ha'
      · rcases (hs i).mp hi with h1 | h1
        · rcases ok.above a ha i h1 (e ▸ hl) hu' with h2 | h2
          · left; show i ∈ (chTopClear m (channelResetHoles h) true top).unverified; rw [hu]; exact h2
          · exact .inr h2
        · subst h1; exact .inr (.inl (hunT hu'))
      · have := hall i hi; omega
    · intro a' ha'
      obtain ⟨a, ha, hle, _⟩ := hsyn a' ha'
      obtain ⟨n, hn, han⟩ := ok.capped a ha
      exact ⟨n, hn, Nat.le_trans hle han⟩
    · intro a' ha' hc
      obtain ⟨a, ha, _, e | ⟨e, _⟩⟩ := hsyn a' ha'
      · subst e; exact (hs _).mpr (.inl (ok.top _ ha hc))
      · exact ((hs a').mpr (.inr e))
  rw [hts]
  split
  · rename_i hall
    have hall' : ∀ j ∈ (chTopClear m (channelResetHoles h) true top).stored, j ≤ top := by simpa using hall
    refine main _ (fun a' ha' => ?_) (fun _ a' ha' => ?_)
    · rw [hsy, Option.map_eq_some_iff] at ha'
      obtain ⟨a, ha, e⟩ := ha'
      refine ⟨a, ha, by omega, ?_⟩
      by_cases hle : a ≤ top
      · left; omega
      · exact .inr ⟨by omega, hall'⟩
    · rw [hsy, Option.map_eq_some_iff] at ha'
      obtain ⟨a, _, e⟩ := ha'; omega
  · rename_i hall
    refine main (chTopClear m (channelResetHoles h) true top).synced (fun a' ha' => ⟨a', hsy ▸ ha', Nat.le_refl _, .inl rfl⟩)
      fun hx => absurd ?_ hall
    simpa using hx

/-- The answer's pts jump (`ahead`), or no stored state (`fresh`, over a history that stores nothing): the top is the
anchor, and what was stored before is unverified. -/
theorem chatOk_channelJump {top : Nat} {t : HStore} (m : Nat → List Space) (hkn : ∀ i ∈ h.stored, kn i)
    (ht : TopAt cur mk' un' (fun _ => False) kn top) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i)
    (hkc : ∀ i, kn i → cap i) (hst : t.stored = (chTopClear m (channelResetHoles h) true top).stored)
    (hho : t.holes = (chTopClear m (channelResetHoles h) true top).holes) (hsy : t.synced = some top)
    (hun : ∀ i ∈ h.stored, i ∈ t.unverified) : ChatOk cur mk' un' cl kn cap t := by
  obtain ⟨hs, _, _, hh⟩ := chTop_facts m h true top
  rw [← hst] at hs hh
  have hh' : ∀ i, 1 ≤ i ∧ i ≤ topId → t.hole i ∨ (top ≤ i ∧ ∀ j ∈ t.stored, j ≤ top) := fun i hi =>
    (hh i hi).imp (fun x => by unfold HStore.hole; rw [hho]; exact x) fun x => x.2
  have hex : ∀ i ∈ t.stored, un' i → i ∈ t.unverified ∨ cur i ∨ cl i := fun i hi hu => by
    rcases (hs i).mp hi with h1 | h1
    · exact .inl (hun i h1)
    · subst h1; exact .inr (.inl ((ht.un hu).resolve_right id))
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro i hc hm
    rcases hh' i (hreal i (hck i hc)) with h1 | ⟨h1, _⟩
    · exact .inr h1
    · exact .inl ((hs i).mpr (.inr (Nat.le_antisymm (ht.le i hc hm) h1)))
  · intro i hc hm
    rcases hh' i (hreal i (hck i hc)) with h1 | ⟨_, h2⟩
    · exact .inr (.inl h1)
    · have h3 := ht.lt i hc hm
      refine .inr (.inr ⟨fun j hj => Nat.lt_of_le_of_lt (h2 j hj) h3, fun a ha => ?_⟩)
      rw [hsy] at ha; cases ha; exact h3
  · intro i hi hu
    rcases hex i hi hu with h1 | h1 | h1
    · exact .inl h1
    · exact .inr (.inl h1)
    · exact .inr (.inr (.inl h1))
  · intro a ha i hc hl hm; rw [hsy] at ha; cases ha; have := ht.le i hc hm; omega
  · intro a _ i hi _ hu; exact hex i hi hu
  · exact fun i hi => ((hs i).mp hi).elim (hkn i) fun e => e ▸ ht.kn
  · intro a ha; rw [hsy] at ha; cases ha; exact ⟨top, hkc top ht.kn, Nat.le_refl _⟩
  · intro a ha _; rw [hsy] at ha; cases ha; exact ((hs _).mpr (.inr rfl))

theorem chatOk_channelAhead {top : Nat} (m : Nat → List Space) (hkn : ∀ i ∈ h.stored, kn i)
    (ht : TopAt cur mk' un' (fun _ => False) kn top) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i)
    (hkc : ∀ i, kn i → cap i) : ChatOk cur mk' un' cl kn cap (channelResetStoreAll m h (.ahead top)) := by
  rw [channelResetStoreAll_ahead]
  exact chatOk_channelJump m hkn ht hreal hck hkc rfl rfl rfl fun i hi =>
    List.mem_append_right _ (((chTop_facts m h true top).1 i).mpr (.inl hi))

theorem chatOk_channelFresh {top : Nat} (m : Nat → List Space) (hne : h.stored = [])
    (ht : TopAt cur mk' un' (fun _ => False) kn top) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId) (hck : ∀ i, cur i → kn i)
    (hkc : ∀ i, kn i → cap i) : ChatOk cur mk' un' cl kn cap (channelResetStoreAll m h (.fresh top)) := by
  rw [channelResetStoreAll_fresh]
  refine chatOk_channelJump m ?_ ht hreal hck hkc rfl rfl rfl ?_ <;> (rw [hne]; intro i hi; cases hi)

/-- No top: no anchor over the whole hole. -/
theorem chatOk_channelDrop (m : Nat → List Space) (hkn : ∀ i ∈ h.stored, kn i) (hreal : ∀ i, kn i → 1 ≤ i ∧ i ≤ topId)
    (hck : ∀ i, cur i → kn i) : ChatOk cur mk un cl kn cap (channelResetStoreAll m h .dropAnchor) := by
  rw [channelResetStoreAll_dropAnchor]
  obtain ⟨hs, _, _, _, hho⟩ := channelResetHoles_facts h
  refine chatOk_holed (fun i hi => hkn i ?_) hreal hck (fun i hi => hho i (.inr hi)) rfl
  rw [← hs]; exact hi

end Proofs

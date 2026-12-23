import Model.CounterIndex

/-!
The counter index's invariants hold through every operation the counters world applies (unread counters plan 3, Task 4):
a reset (`resetFrom`), an id's membership (`setMember`), a deletion, a fill, a confirmation, a read-all's zero and a
version's move each turn an index with `Inv` into one with `Inv`. `write` gives the count's two clauses from the other
five (`Shape`), which each operation keeps before it writes.
-/

namespace Model.CounterIndex

/-- `Inv` but its count's clauses: what `write` needs. -/
def Shape (i : CounterIndex) : Prop :=
  i.members.Pairwise (· < ·) ∧ i.nonMembers.Pairwise (· < ·) ∧
    (∀ id ∈ i.nonMembers, i.inHole id = true ∧ id ∉ i.members) ∧
    (∀ h ∈ i.holes, h.1 ≤ h.2) ∧ i.holes.Pairwise (fun a b => a.2 < b.1)

theorem Inv.shape {i : CounterIndex} (h : i.Inv) : i.Shape :=
  ⟨h.2.2.1, h.2.2.2.1, h.2.2.2.2.1, h.2.2.2.2.2.1, h.2.2.2.2.2.2⟩

theorem write_inv {i : CounterIndex} (h : i.Shape) (count : Nat) (confirmed cm rp : Bool) :
    (i.write count confirmed cm rp).Inv := by
  obtain ⟨hm, hn, hnm, hh, hp⟩ := h
  unfold write
  by_cases he : i.holes.isEmpty = true
  · simp only [he, ite_true]
    exact ⟨Nat.le_refl _, fun _ => rfl, hm, hn, hnm, hh, hp⟩
  · simp only [he, Bool.false_eq_true, ite_false]
    by_cases hc : (confirmed && max count i.members.length == 0 && !rp) = true
    · simp only [hc, ite_true]
      refine ⟨Nat.le_max_right _ _, fun _ => ?_, hm, List.Pairwise.nil, by simp, by simp, List.Pairwise.nil⟩
      simp only [Bool.and_eq_true, beq_iff_eq] at hc
      obtain ⟨⟨_, h0⟩, _⟩ := hc
      show max count i.members.length = i.members.length
      have := Nat.le_max_right count i.members.length
      omega
    · simp only [hc, Bool.false_eq_true, ite_false]
      refine ⟨Nat.le_max_right _ _, fun hnil => absurd hnil (by simpa using he), hm, hn, hnm, hh, hp⟩

theorem touch_inv {i : CounterIndex} (h : i.Inv) : i.touch.Inv := h

theorem setConfirmed_inv {i : CounterIndex} (h : i.Inv) (confirmed : Bool) : (i.setConfirmed confirmed).Inv :=
  write_inv h.shape _ _ _ _

/-! ### Sorted lists -/

theorem mem_insertSorted {a x : Nat} : ∀ {l : List Nat}, x ∈ insertSorted a l ↔ x = a ∨ x ∈ l
  | [] => by simp [insertSorted]
  | y :: ys => by
    unfold insertSorted
    by_cases h1 : a < y
    · simp [h1]
    · by_cases h2 : (a == y) = true
      · have : a = y := by simpa using h2
        subst this; simp [h1]
      · simp only [h1, ite_false, h2, Bool.false_eq_true, List.mem_cons, mem_insertSorted (l := ys)]
        exact or_left_comm

theorem insertSorted_pairwise {a : Nat} : ∀ {l : List Nat}, l.Pairwise (· < ·) → (insertSorted a l).Pairwise (· < ·)
  | [], _ => by simp [insertSorted]
  | y :: ys, h => by
    rw [List.pairwise_cons] at h
    unfold insertSorted
    by_cases h1 : a < y
    · simp only [h1, ite_true]
      refine List.pairwise_cons.mpr ⟨fun z hz => ?_, List.pairwise_cons.mpr h⟩
      rcases List.mem_cons.mp hz with hzy | hz
      · rw [hzy]; exact h1
      · exact Nat.lt_trans h1 (h.1 z hz)
    · by_cases h2 : (a == y) = true
      · simp only [h1, ite_false, h2, ite_true]; exact List.pairwise_cons.mpr h
      · simp only [h1, ite_false, h2, Bool.false_eq_true]
        refine List.pairwise_cons.mpr ⟨fun z hz => ?_, insertSorted_pairwise h.2⟩
        rcases mem_insertSorted.mp hz with hza | hz
        · have hne : a ≠ y := by simpa using h2
          rw [hza]; omega
        · exact h.1 z hz

theorem nodup_of_sorted {l : List Nat} (h : l.Pairwise (· < ·)) : l.Nodup := h.imp Nat.ne_of_lt

theorem sorted_erase {l : List Nat} (h : l.Pairwise (· < ·)) (a : Nat) : (l.erase a).Pairwise (· < ·) :=
  h.sublist (List.erase_sublist ..)

theorem mem_erase_sorted {l : List Nat} (h : l.Pairwise (· < ·)) {a b : Nat} : a ∈ l.erase b ↔ a ≠ b ∧ a ∈ l :=
  (nodup_of_sorted h).mem_erase_iff

/-! ### Membership moves -/

theorem removeMember_shape {i : CounterIndex} (h : i.Shape) (id : Nat) : (i.removeMember id).Shape := by
  obtain ⟨hm, hn, hnm, hh, hp⟩ := h
  refine ⟨sorted_erase hm id, hn, fun x hx => ⟨(hnm x hx).1, fun hx' => (hnm x hx).2 (List.mem_of_mem_erase hx')⟩, hh, hp⟩

theorem addMember_shape {i : CounterIndex} (h : i.Shape) (id : Nat) : (i.addMember id).Shape := by
  obtain ⟨hm, hn, hnm, hh, hp⟩ := h
  refine ⟨insertSorted_pairwise hm, sorted_erase hn id, fun x hx => ?_, hh, hp⟩
  obtain ⟨hne, hx⟩ := (mem_erase_sorted hn).mp hx
  refine ⟨(hnm x hx).1, fun hx' => ?_⟩
  rcases mem_insertSorted.mp hx' with h' | h'
  · exact hne h'
  · exact (hnm x hx).2 h'

theorem addNonMember_shape {i : CounterIndex} (h : i.Shape) {id : Nat} (hid : i.inHole id = true) :
    (i.addNonMember id).Shape := by
  obtain ⟨hm, hn, hnm, hh, hp⟩ := h
  refine ⟨sorted_erase hm id, insertSorted_pairwise hn, fun x hx => ?_, hh, hp⟩
  rcases mem_insertSorted.mp hx with rfl | hx
  · exact ⟨hid, fun h' => ((mem_erase_sorted hm).mp h').1 rfl⟩
  · exact ⟨(hnm x hx).1, fun h' => (hnm x hx).2 (List.mem_of_mem_erase h')⟩

theorem prior_unknown {i : CounterIndex} {id : Nat} (h : i.prior id = .unknown) : i.inHole id = true := by
  unfold prior at h
  split at h
  · cases h
  · split at h
    · cases h
    · split at h
      · assumption
      · cases h

theorem setMemberWith_inv {i : CounterIndex} (h : i.Inv) (answerIds resetIds : List Nat) (rp : Bool) (id : Nat)
    (isMember : Bool) (hr : isMember = false → resetIds = []) :
    (setMemberWith answerIds resetIds rp i id isMember).Inv := by
  unfold setMemberWith
  split
  · exact h
  · exact h
  · rename_i hfalse
    have : resetIds = [] := hr rfl
    subst this
    simp only [List.contains_nil, Bool.false_eq_true, ite_false]
    exact write_inv (removeMember_shape h.shape id) _ _ _ _
  · split
    · exact write_inv (addMember_shape h.shape id) _ _ _ _
    · exact write_inv (addMember_shape h.shape id) _ _ _ _
  · exact write_inv (addMember_shape h.shape id) _ _ _ _
  · rename_i hp
    exact write_inv (addNonMember_shape h.shape (prior_unknown hp)) _ _ _ _

theorem setMember_inv {i : CounterIndex} (h : i.Inv) (id : Nat) (isMember : Bool) : (i.setMember id isMember).Inv :=
  setMemberWith_inv h [] [] false id isMember (fun _ => rfl)

theorem delete_inv {i : CounterIndex} (h : i.Inv) (id : Nat) : (i.delete id).Inv := by
  unfold delete
  split
  · exact write_inv (removeMember_shape h.shape id) _ _ _ _
  · split
    · obtain ⟨h1, h2, hm, hn, hnm, hh, hp⟩ := h
      exact ⟨h1, h2, hm, sorted_erase hn id, fun x hx => hnm x (List.mem_of_mem_erase hx), hh, hp⟩
    · split
      · exact h
      · split
        · exact write_inv h.shape _ _ _ _
        · exact write_inv h.shape _ _ _ _

/-! ### Holes taken out of a range -/

theorem mem_subtractRange {lo hi : Nat} {holes : List (Nat × Nat)} {p : Nat × Nat} (hp : p ∈ subtractRange lo hi holes) :
    ∃ h ∈ holes, h.1 ≤ p.1 ∧ p.2 ≤ h.2 ∧ (p.2 < lo ∨ hi < p.1) ∧ (h.1 ≤ h.2 → p.1 ≤ p.2) := by
  unfold subtractRange at hp
  obtain ⟨h, hh, hp⟩ := List.mem_flatMap.mp hp
  refine ⟨h, hh, ?_⟩
  by_cases hc : (h.2 < lo || hi < h.1) = true
  · simp only [hc, ite_true, List.mem_singleton] at hp
    subst hp
    simp only [Bool.or_eq_true, decide_eq_true_eq] at hc
    omega
  · simp only [hc, Bool.false_eq_true, ite_false, List.mem_append] at hp
    simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hc
    rcases hp with hp | hp
    · by_cases h1 : h.1 < lo
      · simp only [h1, ite_true, List.mem_singleton] at hp; subst hp; simp only; omega
      · simp [h1] at hp
    · by_cases h2 : hi < h.2
      · simp only [h2, ite_true, List.mem_singleton] at hp; subst hp; simp only; omega
      · simp [h2] at hp

theorem subtractRange_valid {lo hi : Nat} {holes : List (Nat × Nat)} (hh : ∀ h ∈ holes, h.1 ≤ h.2) :
    ∀ p ∈ subtractRange lo hi holes, p.1 ≤ p.2 := by
  intro p hp
  obtain ⟨h, hmem, -, -, -, hv⟩ := mem_subtractRange hp
  exact hv (hh h hmem)

/-- One hole's pieces: below and above the range, in order. -/
theorem pieces_pairwise (lo hi : Nat) (hlo : lo ≤ hi) (h : Nat × Nat) :
    (if h.2 < lo || hi < h.1 then [h]
      else (if h.1 < lo then [(h.1, lo - 1)] else []) ++ (if hi < h.2 then [(hi + 1, h.2)] else [])).Pairwise
      (fun a b : Nat × Nat => a.2 < b.1) := by
  split
  · exact List.pairwise_singleton _ _
  · rw [List.pairwise_append]
    refine ⟨by split <;> simp, by split <;> simp, fun a ha b hb => ?_⟩
    split at ha <;> split at hb <;> simp at ha hb
    subst ha; subst hb; simp only; omega

theorem subtractRange_pairwise {lo hi : Nat} (hlo : lo ≤ hi) :
    ∀ {holes : List (Nat × Nat)}, (∀ h ∈ holes, h.1 ≤ h.2) → holes.Pairwise (fun a b => a.2 < b.1) →
      (subtractRange lo hi holes).Pairwise (fun a b => a.2 < b.1)
  | [], _, _ => by simp [subtractRange]
  | h :: hs, hv, hp => by
    rw [List.pairwise_cons] at hp
    have hrest : (subtractRange lo hi hs).Pairwise (fun a b => a.2 < b.1) :=
      subtractRange_pairwise hlo (fun x hx => hv x (List.mem_cons_of_mem _ hx)) hp.2
    have hsplit : subtractRange lo hi (h :: hs) =
        (if h.2 < lo || hi < h.1 then [h]
          else (if h.1 < lo then [(h.1, lo - 1)] else []) ++ (if hi < h.2 then [(hi + 1, h.2)] else [])) ++
          subtractRange lo hi hs := by
      simp [subtractRange, List.flatMap_cons]
    rw [hsplit, List.pairwise_append]
    refine ⟨pieces_pairwise lo hi hlo h, hrest, fun a ha b hb => ?_⟩
    have ha' : a ∈ subtractRange lo hi [h] := by simpa [subtractRange] using ha
    obtain ⟨h', hh', -, ha2, -, -⟩ := mem_subtractRange ha'
    obtain ⟨g, hg, hg1, -, -, -⟩ := mem_subtractRange hb
    simp only [List.mem_singleton] at hh'
    subst hh'
    have := hp.1 g hg
    omega

theorem inHole_subtractRange {lo hi id : Nat} {holes : List (Nat × Nat)} (hin : (holes.any fun h => inRange h.1 h.2 id) = true)
    (hout : inRange lo hi id = false) : ((subtractRange lo hi holes).any fun h => inRange h.1 h.2 id) = true := by
  obtain ⟨h, hh, hr⟩ := List.any_eq_true.mp hin
  apply List.any_eq_true.mpr
  simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hr
  simp only [inRange, Bool.and_eq_false_iff, decide_eq_false_iff_not, Nat.not_le] at hout
  unfold subtractRange
  by_cases hc : (h.2 < lo || hi < h.1) = true
  · refine ⟨h, List.mem_flatMap.mpr ⟨h, hh, by simp [hc]⟩, ?_⟩
    simp [inRange]; omega
  · simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hc
    rcases hout with hout | hout
    · refine ⟨(h.1, lo - 1), List.mem_flatMap.mpr ⟨h, hh, ?_⟩, ?_⟩
      · have h1 : h.1 < lo := by omega
        have hc' : ¬ (h.2 < lo ∨ hi < h.1) := by omega
        simp [hc', h1]
      · simp [inRange]; omega
    · refine ⟨(hi + 1, h.2), List.mem_flatMap.mpr ⟨h, hh, ?_⟩, ?_⟩
      · have h2 : hi < h.2 := by omega
        have hc' : ¬ (h.2 < lo ∨ hi < h.1) := by omega
        simp [hc', h2]
      · simp [inRange]; omega

/-! ### Fills, resets, zeros -/

theorem fillStats_inv {i : CounterIndex} (h : i.Shape) (serverCount : Option Nat) : (i.fillStats serverCount).Inv := by
  unfold fillStats
  split
  · exact write_inv h _ _ _ _
  · split
    · exact write_inv h _ _ _ _
    · split
      · exact write_inv h _ _ _ _
      · exact write_inv h _ _ _ _

theorem foldl_setMemberWith_inv (answerIds resetIds : List Nat) (rp isMember : Bool)
    (hr : isMember = false → resetIds = []) :
    ∀ (ids : List Nat) {i : CounterIndex}, i.Inv →
      (ids.foldl (fun j id => setMemberWith answerIds resetIds rp j id isMember) i).Inv
  | [], _, h => h
  | id :: ids, _, h => by
    simp only [List.foldl_cons]
    exact foldl_setMemberWith_inv answerIds resetIds rp isMember hr ids (setMemberWith_inv h _ _ _ _ _ hr)

theorem fill_inv {i : CounterIndex} (h : i.Inv) (lo hi : Nat) (memberIds : List Nat) (serverCount : Option Nat) :
    (i.fill lo hi memberIds serverCount).Inv := by
  unfold fill
  split
  · exact h
  · rename_i hlo
    have hlo : lo ≤ hi := by omega
    simp only
    generalize hpage : (List.filter (inRange lo hi) memberIds).foldl (fun l id => insertSorted id l) [] = page
    have h1 := foldl_setMemberWith_inv page [] false false (fun _ => rfl)
      (i.members.filter fun id => inRange lo hi id && !page.contains id) h
    have h2 := foldl_setMemberWith_inv page [] false true (fun h => by cases h) page h1
    generalize (page.foldl (fun j id => setMemberWith page [] false j id true)
      ((i.members.filter fun id => inRange lo hi id && !page.contains id).foldl
        (fun j id => setMemberWith page [] false j id false) i)) = i2 at h2
    obtain ⟨-, -, hm, hn, hnm, hh, hp⟩ := h2
    apply fillStats_inv
    refine ⟨hm, hn.filter _, fun x hx => ?_, subtractRange_valid hh, subtractRange_pairwise hlo hh hp⟩
    obtain ⟨hx, hr⟩ := List.mem_filter.mp hx
    refine ⟨?_, (hnm x hx).2⟩
    exact inHole_subtractRange (hnm x hx).1 (by simpa using hr)

theorem finish_inv {i : CounterIndex} (h : i.Inv) : i.finish.Inv := by
  unfold finish
  split
  · rename_i hc
    simp only [Bool.and_eq_true, beq_iff_eq] at hc
    have hce : i.count = i.members.length := hc.1.2
    exact ⟨Nat.le_of_eq hce.symm, fun _ => hce, h.2.2.1, List.Pairwise.nil, by simp, by simp, List.Pairwise.nil⟩
  · exact h

theorem resetFrom_inv (version top count : Nat) (confirmed : Bool) (answerMembers : List Nat) :
    (resetFrom version top count confirmed answerMembers).Inv := by
  unfold resetFrom
  simp only
  apply finish_inv
  apply foldl_setMemberWith_inv _ _ _ _ (fun h => by cases h)
  apply write_inv
  refine ⟨List.Pairwise.nil, List.Pairwise.nil, by simp, fun h hh => ?_, ?_⟩
  · split at hh
    · simp only [List.mem_singleton] at hh; subst hh; simp only; omega
    · simp at hh
  · split <;> simp

theorem zeroed_inv {i : CounterIndex} (h : i.Inv) : i.zeroed.Inv := by
  unfold zeroed
  split
  · exact h
  · exact resetFrom_inv _ _ _ _ _

end Model.CounterIndex

import Model.HistoryWorld

/-!
History's window (M5 Task 3): a `getHistory` page holds every server id of the range the page closes. Over a strictly
ascending list of positive ids below `topId`, a downward range asked to 1 and any upward range: the page is a suffix
(downward) or a prefix (upward) of the ids in the request's bounds, and what `closedBy` closes runs from the request's
start to the page's farthest id, or, for an empty page, over the request's whole range, where the server has nothing.
Around an anchor (`window_around`, the final review's M-2), with the server's counts as the world answers them: the
page is the newest ids below the anchor and the oldest at or above it, and every close `closedBy` makes of it (the
span, `aroundHoleFillRange`'s inferences, the sparse rule, an empty page) is covered.
-/

namespace Model

open SyncCore SyncCore.History

theorem listMin_mem : ∀ {l : List Nat} {m : Nat}, listMin l = some m → m ∈ l
  | [], _, h => by simp [listMin] at h
  | x :: rest, m, h => by
    simp only [listMin, Option.some.injEq] at h
    cases hr : listMin rest with
    | none => rw [hr] at h; simp at h; subst h; exact List.mem_cons_self
    | some r =>
      rw [hr] at h; simp only [Option.elim] at h
      rcases Nat.le_total x r with hx | hx
      · rw [Nat.min_eq_left hx] at h; subst h; exact List.mem_cons_self
      · rw [Nat.min_eq_right hx] at h; subst h; exact List.mem_cons_of_mem _ (listMin_mem hr)

theorem listMin_le : ∀ {l : List Nat} {m : Nat}, listMin l = some m → ∀ y ∈ l, m ≤ y
  | [], _, h => by simp [listMin] at h
  | x :: rest, m, h => by
    simp only [listMin, Option.some.injEq] at h
    intro y hy
    cases hr : listMin rest with
    | none =>
      rw [hr] at h; simp at h; subst h
      rcases List.mem_cons.mp hy with rfl | hy
      · exact Nat.le_refl _
      · cases rest with
        | nil => cases hy
        | cons z zs => simp [listMin] at hr
    | some r =>
      rw [hr] at h; simp only [Option.elim] at h; subst h
      rcases List.mem_cons.mp hy with rfl | hy
      · exact Nat.min_le_left _ _
      · exact Nat.le_trans (Nat.min_le_right _ _) (listMin_le hr y hy)

theorem listMax_mem : ∀ {l : List Nat} {m : Nat}, listMax l = some m → m ∈ l
  | [], _, h => by simp [listMax] at h
  | x :: rest, m, h => by
    simp only [listMax, Option.some.injEq] at h
    cases hr : listMax rest with
    | none => rw [hr] at h; simp at h; subst h; exact List.mem_cons_self
    | some r =>
      rw [hr] at h; simp only [Option.elim] at h
      rcases Nat.le_total x r with hx | hx
      · rw [Nat.max_eq_right hx] at h; subst h; exact List.mem_cons_of_mem _ (listMax_mem hr)
      · rw [Nat.max_eq_left hx] at h; subst h; exact List.mem_cons_self

theorem listMax_ge : ∀ {l : List Nat} {m : Nat}, listMax l = some m → ∀ y ∈ l, y ≤ m
  | [], _, h => by simp [listMax] at h
  | x :: rest, m, h => by
    simp only [listMax, Option.some.injEq] at h
    intro y hy
    cases hr : listMax rest with
    | none =>
      rw [hr] at h; simp at h; subst h
      rcases List.mem_cons.mp hy with rfl | hy
      · exact Nat.le_refl _
      · cases rest with
        | nil => cases hy
        | cons z zs => simp [listMax] at hr
    | some r =>
      rw [hr] at h; simp only [Option.elim] at h; subst h
      rcases List.mem_cons.mp hy with rfl | hy
      · exact Nat.le_max_left _ _
      · exact Nat.le_trans (listMax_ge hr y hy) (Nat.le_max_right _ _)

theorem listMin_none : ∀ {l : List Nat}, listMin l = none → l = []
  | [], _ => rfl
  | x :: rest, h => by simp [listMin] at h

theorem listMax_some_of_min {l : List Nat} {m : Nat} (h : listMin l = some m) : ∃ M, listMax l = some M := by
  cases l with
  | nil => simp [listMin] at h
  | cons x rest => exact ⟨_, rfl⟩

/-- In a strictly ascending list, an id at or below the largest of a nonempty prefix is in that prefix. -/
theorem mem_take_of_le {L : List Nat} (hs : L.Pairwise (· < ·)) (n : Nat) {x M : Nat} (hx : x ∈ L)
    (hM : M ∈ L.take n) (hle : x ≤ M) : x ∈ L.take n := by
  have hsplit : L = L.take n ++ L.drop n := (List.take_append_drop n L).symm
  rw [hsplit] at hx hs
  rcases List.mem_append.mp hx with h | h
  · exact h
  · exfalso
    have := (List.pairwise_append.mp hs).2.2 M hM x h
    omega

/-- In a strictly ascending list, an id at or above the smallest of a nonempty suffix is in that suffix. -/
theorem mem_drop_of_ge {L : List Nat} (hs : L.Pairwise (· < ·)) (k : Nat) {x m : Nat} (hx : x ∈ L)
    (hm : m ∈ L.drop k) (hle : m ≤ x) : x ∈ L.drop k := by
  have hsplit : L = L.take k ++ L.drop k := (List.take_append_drop k L).symm
  rw [hsplit] at hx hs
  rcases List.mem_append.mp hx with h | h
  · exfalso
    have := (List.pairwise_append.mp hs).2.2 x h m hm
    omega
  · exact h

/-- A page holds every server id of the range it closes. -/
def CoversRange (S ids : List Nat) (r : Nat × Nat) : Prop := ∀ i ∈ S, r.1 ≤ i → i ≤ r.2 → i ∈ ids

theorem topId_lt : topId < int32Max := by decide

theorem drop_eq_nil {F : List Nat} {k : Nat} (h : F.drop k = []) : F.length ≤ k := by
  have := congrArg List.length h
  simp at this
  omega

theorem take_eq_nil {F : List Nat} {n : Nat} (hn : 0 < n) (h : F.take n = []) : F = [] := by
  cases F with
  | nil => rfl
  | cons x rest => cases n with
    | zero => omega
    | succ n => simp at h

/-- A downward range's bounds to 1 below a top under `Int32.max`. -/
def downBounds (start count : Nat) : Bounds := { offsetId := start + 1, addOffset := 0, limit := min 100 count, maxId := start + 1, minId := 0, lo := 1, hi := start }

/-- A downward range asked to 1 (a view's first hole): the page is the newest ids below the request's top; it closes
from its oldest id up to the top, every server id of which it holds, or, empty, the whole range, where the server has
none. -/
theorem window_down {S : List Nat} (hs : S.Pairwise (· < ·)) (hpos : ∀ i ∈ S, 0 < i) {start count : Nat}
    (h1 : 1 < start) (htop : start ≤ topId) (hc : 0 < count) (e : Entry) (he : e.direction = .range start 1)
    (himp : e.shape.implicit = false) :
    CoversRange S (pageOf S (.range start 1) (bounds (.range start 1) count))
      (closedBy e (bounds (.range start 1) count) (pageOf S (.range start 1) (bounds (.range start 1) count))
        none none false) := by
  have hne : start ≠ int32Max := by have := topId_lt; omega
  have hnle : ¬ start ≤ 1 := by omega
  have hmin : min start topId = start := Nat.min_eq_left htop
  have hb : bounds (.range start 1) count = downBounds start count := by
    unfold bounds downBounds
    simp only [hnle, ite_false, hne, hmin]
    simp [show 1 ≤ start by omega]
  rw [hb]
  generalize hF : S.filter (fun i => Nat.blt 0 i && Nat.blt i (start + 1)) = F
  have hpage : pageOf S (.range start 1) (downBounds start count) = F.drop (F.length - min 100 count) := by
    simp only [pageOf, hnle, ite_false, downBounds]
    rw [hF, List.take_reverse, List.reverse_reverse]
  rw [hpage]
  have hFs : F.Pairwise (· < ·) := hF ▸ hs.filter _
  have hmemF : ∀ i ∈ S, 0 < i → i < start + 1 → i ∈ F := by
    intro i hi h0 h2; rw [← hF]; simp [List.mem_filter, hi, Nat.blt_eq, h0, h2]
  have hFlt : ∀ y ∈ F, y < start + 1 := by
    intro y hy; rw [← hF] at hy; simp [List.mem_filter, Nat.blt_eq] at hy; exact hy.2.2
  intro i hi hlo hhi
  cases hmn : listMin (F.drop (F.length - min 100 count)) with
  | none =>
    have hd := drop_eq_nil (listMin_none hmn)
    have hF0 : F = [] := by
      have : min 100 count > 0 := by omega
      cases F with
      | nil => rfl
      | cons x xs => simp at hd; omega
    simp only [closedBy, hmn, downBounds] at hlo hhi
    cases hoc : e.shape.occupied
    · simp only [hoc, Bool.false_eq_true, ite_false] at hlo hhi
      exfalso
      have := hmemF i hi (hpos i hi) (by omega)
      rw [hF0] at this; cases this
    · simp only [hoc, ite_true] at hlo hhi; omega
  | some mn =>
    obtain ⟨mx, hmx⟩ := listMax_some_of_min hmn
    simp only [closedBy, hmn, hmx, himp, Bool.false_eq_true, ite_false, he, hnle] at hlo hhi
    have hmnmem := listMin_mem hmn
    have hmnlt := hFlt mn (List.mem_of_mem_drop hmnmem)
    have hmin : min mn start = mn := Nat.min_eq_left (by omega)
    have hmax : max mn start = start := Nat.max_eq_right (by omega)
    rw [hmin] at hlo; rw [hmax] at hhi
    exact mem_drop_of_ge hFs _ (hmemF i hi (hpos i hi) (by omega)) hmnmem hlo

/-- An upward range: the page is the oldest ids from the request's start; it closes from the start up to its newest
id, every server id of which it holds, or, empty, the whole range, where the server has none. -/
theorem window_up {S : List Nat} (hs : S.Pairwise (· < ·)) {start finish count : Nat}
    (h1 : 1 ≤ start) (hle : start ≤ finish) (htop : finish ≤ topId) (hc : 0 < count) (e : Entry)
    (he : e.direction = .range start finish) (himp : e.shape.implicit = false) :
    CoversRange S (pageOf S (.range start finish) (bounds (.range start finish) count))
      (closedBy e (bounds (.range start finish) count) (pageOf S (.range start finish)
        (bounds (.range start finish) count)) none none false) := by
  have hne : finish ≠ int32Max := by have := topId_lt; omega
  have hb : (bounds (.range start finish) count).minId = start - 1 ∧
      (bounds (.range start finish) count).maxId = finish + 1 ∧
      (bounds (.range start finish) count).limit = min 100 count ∧
      (bounds (.range start finish) count).lo = start ∧ (bounds (.range start finish) count).hi = finish := by
    simp only [bounds, hle, ite_true, hne, ite_false]
    have : min finish topId = finish := Nat.min_eq_left htop
    simp [this, hle]
  obtain ⟨hmin, hmax, hlim, hlo', hhi'⟩ := hb
  have hpage : pageOf S (.range start finish) (bounds (.range start finish) count) =
      (S.filter (fun i => Nat.blt (start - 1) i && Nat.blt i (finish + 1))).take (min 100 count) := by
    simp only [pageOf, hle, ite_true, hmin, hmax, hlim]
  generalize hF : S.filter (fun i => Nat.blt (start - 1) i && Nat.blt i (finish + 1)) = F at hpage
  rw [hpage]
  have hFs : F.Pairwise (· < ·) := hF ▸ hs.filter _
  have hmemF : ∀ i ∈ S, start - 1 < i → i < finish + 1 → i ∈ F := by
    intro i hi h0 h2; rw [← hF]; simp [List.mem_filter, hi, Nat.blt_eq, h0, h2]
  have hFge : ∀ y ∈ F, start ≤ y := by
    intro y hy; rw [← hF] at hy; simp [List.mem_filter, Nat.blt_eq] at hy; omega
  have hFlt : ∀ y ∈ F, y < finish + 1 := by
    intro y hy; rw [← hF] at hy; simp [List.mem_filter, Nat.blt_eq] at hy; exact hy.2.2
  intro i hi hlo hhi
  cases hmn : listMin (F.take (min 100 count)) with
  | none =>
    have hF0 := take_eq_nil (by omega) (listMin_none hmn)
    simp only [closedBy, hmn, hlo', hhi'] at hlo hhi
    cases hoc : e.shape.occupied
    · simp only [hoc, Bool.false_eq_true, ite_false] at hlo hhi
      exfalso
      have := hmemF i hi (by omega) (by omega)
      rw [hF0] at this; cases this
    · simp only [hoc, ite_true] at hlo hhi; omega
  | some mn =>
    obtain ⟨mx, hmx⟩ := listMax_some_of_min hmn
    simp only [closedBy, hmn, hmx, himp, Bool.false_eq_true, ite_false, he, hle, ite_true] at hlo hhi
    have hmxmem := listMax_mem hmx
    have hmxge := hFge mx (List.mem_of_mem_take hmxmem)
    have hmxlt := hFlt mx (List.mem_of_mem_take hmxmem)
    rw [Nat.min_eq_left hmxge] at hlo; rw [Nat.max_eq_right hmxge] at hhi
    exact mem_take_of_le hFs _ (hmemF i hi (by omega) (by omega)) hmxmem hhi

/-- A range's close does not read the answer's counts. -/
theorem closedBy_range_counts (e : Entry) (b : Bounds) (ids : List Nat) (t o t' o' : Option Nat) {s f : Nat}
    (he : e.direction = .range s f) : closedBy e b ids t o false = closedBy e b ids t' o' false := by
  simp only [closedBy, he]

/-! ### Around an anchor -/

/-- An around page: the newest ids below the anchor (at most the limit's other half), then the oldest at or above it
(at most half the limit). -/
theorem around_page (S : List Nat) (a c : Nat) :
    pageOf S (.around a) (bounds (.around a) c) =
      (S.filter (· < a)).drop ((S.filter (· < a)).length - (min 100 c - min 100 c / 2)) ++
        (S.filter (a ≤ ·)).take (min 100 c / 2) := by
  simp only [pageOf, bounds]
  rw [List.take_reverse, List.reverse_reverse]

theorem filter_lt_ge_length (S : List Nat) (a : Nat) :
    (S.filter (· < a)).length + (S.filter (a ≤ ·)).length = S.length := by
  induction S with
  | nil => rfl
  | cons x rest ih =>
    by_cases h : x < a
    · simp [h, Nat.not_le.mpr h]; omega
    · simp [h, Nat.le_of_not_lt h]; omega

/-- An around page with the server's counts (`count` the chat's total, `offset_id_offset` its ids at or above the
anchor) holds every server id of the range `closedBy` closes from it: the fetched span with the anchor; the whole
history when the counts say it was all fetched, or when a sparse kind got fewer than half the count; up to the top
when every id at or above the anchor came back; and, empty, the whole history, where the server has none. It needs a
count of 2 to 100 (both halves of the limit asked, the limit the count). -/
theorem window_around {S : List Nat} (hs : S.Pairwise (· < ·)) {a : Nat} (e : Entry) (he : e.direction = .around a)
    (himp : e.shape.implicit = false) (hc2 : 2 ≤ e.count) (hc100 : e.count ≤ 100) :
    CoversRange S (pageOf S (.around a) (bounds (.around a) e.count))
      (closedBy e (bounds (.around a) e.count) (pageOf S (.around a) (bounds (.around a) e.count))
        (some S.length) (some (S.filter (a ≤ ·)).length) false) := by
  have hL : min 100 e.count = e.count := Nat.min_eq_right hc100
  generalize hFo : S.filter (· < a) = Fo
  generalize hFn : S.filter (a ≤ ·) = Fn
  have hpage := around_page S a e.count
  rw [hFo, hFn, hL] at hpage
  rw [hpage]
  generalize hh : e.count / 2 = h at hpage ⊢
  have hh1 : 1 ≤ h := by omega
  have hh2 : h ≤ e.count - h := by omega
  have hlen := filter_lt_ge_length S a
  rw [hFo, hFn] at hlen
  have hFos : Fo.Pairwise (· < ·) := hFo ▸ hs.filter _
  have hFns : Fn.Pairwise (· < ·) := hFn ▸ hs.filter _
  have hmemFo : ∀ i ∈ S, i < a → i ∈ Fo := fun i hi hia => by rw [← hFo]; simp [List.mem_filter, hi, hia]
  have hmemFn : ∀ i ∈ S, a ≤ i → i ∈ Fn := fun i hi hia => by rw [← hFn]; simp [List.mem_filter, hi, hia]
  have hFolt : ∀ y ∈ Fo, y < a := fun y hy => by rw [← hFo] at hy; simpa using (List.mem_filter.mp hy).2
  have hFnge : ∀ y ∈ Fn, a ≤ y := fun y hy => by rw [← hFn] at hy; simpa using (List.mem_filter.mp hy).2
  generalize hO : Fo.drop (Fo.length - (e.count - h)) = O
  generalize hN : Fn.take h = N
  have hOlt : ∀ y ∈ O, y < a := fun y hy => by rw [← hO] at hy; exact hFolt y (List.mem_of_mem_drop hy)
  have hNge : ∀ y ∈ N, a ≤ y := fun y hy => by rw [← hN] at hy; exact hFnge y (List.mem_of_mem_take hy)
  have hOlen : O.length = min Fo.length (e.count - h) := by rw [← hO, List.length_drop]; omega
  have hNlen : N.length = min h Fn.length := by rw [← hN, List.length_take]
  -- A half as long as its side is the whole side.
  have hOeq : O.length = Fo.length → O = Fo := by
    intro hl
    rw [← hO]
    have : Fo.length - (e.count - h) = 0 := by omega
    rw [this, List.drop_zero]
  have hNeq : N.length = Fn.length → N = Fn := by
    intro hl
    rw [← hN]
    exact List.take_of_length_le (by omega)
  have hOle : O.length ≤ Fo.length := by omega
  have hNle : N.length ≤ Fn.length := by omega
  -- Either half empty means that side of the server is empty.
  have hOne : O = [] → Fo = [] := by
    intro h0
    have : O.length = 0 := by rw [h0]; rfl
    exact List.length_eq_zero_iff.mp (by omega)
  have hNne : N = [] → Fn = [] := by
    intro h0
    have : N.length = 0 := by rw [h0]; rfl
    exact List.length_eq_zero_iff.mp (by omega)
  -- Both halves whole: the page is the server's whole history.
  have hall : O = Fo → N = Fn → ∀ i ∈ S, i ∈ O ++ N := by
    rintro rfl rfl i hi
    by_cases hia : a ≤ i
    · exact List.mem_append_right _ (hmemFn i hi hia)
    · exact List.mem_append_left _ (hmemFo i hi (by omega))
  -- Below the anchor: every server id from the page's lowest (or the anchor) is in it.
  have hbelow : ∀ mn, listMin (O ++ N) = some mn → ∀ i ∈ S, min a mn ≤ i → i < a → i ∈ O ++ N := by
    intro mn hmn i hi hlo hia
    apply List.mem_append_left
    have hiF := hmemFo i hi hia
    rcases List.mem_append.mp (listMin_mem hmn) with hO' | hN'
    · have hmna := hOlt mn hO'
      rw [Nat.min_eq_right (Nat.le_of_lt hmna)] at hlo
      rw [← hO] at hO' ⊢
      exact mem_drop_of_ge hFos _ hiF hO' hlo
    · have := hNge mn hN'
      rw [Nat.min_eq_left this] at hlo
      omega
  -- The span: every server id between the page's ends (with the anchor) is in it.
  have hspan : ∀ mn mx, listMin (O ++ N) = some mn → listMax (O ++ N) = some mx →
      ∀ i ∈ S, min a mn ≤ i → i ≤ max a mx → i ∈ O ++ N := by
    intro mn mx hmn hmx i hi hlo hhi
    by_cases hia : a ≤ i
    · apply List.mem_append_right
      have hiF := hmemFn i hi hia
      have hy : ∃ y ∈ N, i ≤ y := by
        rcases List.mem_append.mp (listMax_mem hmx) with hO' | hN'
        · have hmxa := hOlt mx hO'
          rw [Nat.max_eq_left (Nat.le_of_lt hmxa)] at hhi
          cases hNc : N with
          | nil => rw [hNne hNc] at hiF; cases hiF
          | cons y ys =>
            have hy := hNge y (by rw [hNc]; exact List.mem_cons_self)
            exact ⟨y, List.mem_cons_self, by omega⟩
        · rw [Nat.max_eq_right (hNge mx hN')] at hhi
          exact ⟨mx, hN', hhi⟩
      obtain ⟨y, hyN, hiy⟩ := hy
      rw [← hN] at hyN ⊢
      exact mem_take_of_le hFns h hiF hyN hiy
    · exact hbelow mn hmn i hi hlo (by omega)
  intro i hi hlo hhi
  cases hmn : listMin (O ++ N) with
  | none =>
    have h0 := listMin_none hmn
    have hO0 : O = [] := (List.append_eq_nil_iff.mp h0).1
    have hN0 : N = [] := (List.append_eq_nil_iff.mp h0).2
    exfalso
    by_cases hia : a ≤ i
    · have := hmemFn i hi hia; rw [hNne hN0] at this; cases this
    · have := hmemFo i hi (by omega); rw [hOne hO0] at this; cases this
  | some mn =>
    obtain ⟨mx, hmx⟩ := listMax_some_of_min hmn
    simp only [closedBy, hmn, hmx, himp, Bool.false_eq_true, ite_false, he] at hlo hhi
    by_cases hsp : (e.shape.sparseAround && decide ((O ++ N).length + 1 ≤ e.count / 2)) = true
    · simp only [Bool.and_eq_true, decide_eq_true_eq] at hsp
      have hl := hsp.2
      rw [hh, List.length_append] at hl
      exact hall (hOeq (by omega)) (hNeq (by omega)) i hi
    · rw [if_neg hsp] at hlo hhi
      cases hinf : e.shape.aroundInfers
      · simp only [hinf, Bool.false_eq_true, ite_false, Option.getD_none] at hlo hhi
        exact hspan mn mx hmn hmx i hi hlo hhi
      · simp only [hinf, ite_true, aroundRange, hmn, hmx, Bool.false_eq_true, ite_false] at hlo hhi
        by_cases htot : S.length = (O ++ N).length
        · rw [List.length_append] at htot
          exact hall (hOeq (by omega)) (hNeq (by omega)) i hi
        · have htot' : ¬ (some S.length = some (O ++ N).length) := by simpa using htot
          rw [if_neg htot'] at hlo hhi
          by_cases hoff : (1 ≤ Fn.length && (O ++ N).contains a && ((O ++ N).filter (· > a)).length + 1 == Fn.length) = true
          · rw [if_pos hoff] at hlo hhi
            simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq, List.contains_iff_mem] at hoff
            obtain ⟨⟨_, haN⟩, hcnt⟩ := hoff
            have haN' : a ∈ N := by
              rcases List.mem_append.mp haN with h' | h'
              · have := hOlt a h'; omega
              · exact h'
            have hfilt : (O ++ N).filter (· > a) = N.filter (· > a) := by
              rw [List.filter_append]
              have : O.filter (· > a) = [] := List.filter_eq_nil_iff.mpr (fun y hy => by have := hOlt y hy; simp; omega)
              rw [this, List.nil_append]
            rw [hfilt] at hcnt
            have hlt : (N.filter (· > a)).length < N.length :=
              List.length_filter_lt_length_iff_exists.mpr ⟨a, haN', by simp⟩
            have hNf := hNeq (by omega)
            by_cases hia : a ≤ i
            · rw [hNf]; exact List.mem_append_right _ (hmemFn i hi hia)
            · exact hbelow mn hmn i hi hlo (by omega)
          · rw [if_neg hoff] at hlo hhi
            exact hspan mn mx hmn hmx i hi hlo hhi

end Model

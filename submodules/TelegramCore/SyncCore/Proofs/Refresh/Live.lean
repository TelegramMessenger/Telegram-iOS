import Proofs.Refresh.Safety

/-!
The refresh machine and world as the liveness proof reads them (launch sync time, Part 4a, Task 5):

- An entry's state by name (`State.of`): what `update`, a map over the entries and `start` do to it (`of_update`,
  `of_map`, `start_spec`: `start` sends an entry only from due and idle, with a fresh token, and changes nothing else).
- `step_trans`: every step, from a state that is `Ok`, is a `Trans`: each request in flight afterwards was in flight
  before (and the input did not clear its token) or has its fresh send among the step's effects; each request within its
  lease afterwards was within it before (and the input did not fire its lease) or has its lease's fresh effect (Part 4e);
  each timer was there before (and the input did not fire it) or has its fresh effect; a due or triggered entry is due
  afterwards or sent; a timer goes only by firing, its entry due or sent; a failure leaves its entry a timer; a due mark
  comes only from a trigger, and a send takes one.
-/

namespace SyncCore.Refresh

theorem pairwise_mem_ne {α : Type} {R : α → α → Prop} : ∀ {l : List α}, l.Pairwise R → ∀ {a b : α}, a ∈ l → b ∈ l →
    a ≠ b → R a b ∨ R b a
  | [], _, _, _, ha, _, _ => by cases ha
  | x :: l, h, a, b, ha, hb, hne => by
    rw [List.pairwise_cons] at h
    rcases List.mem_cons.mp ha with ha1 | ha1 <;> rcases List.mem_cons.mp hb with hb1 | hb1
    · exact absurd (ha1.trans hb1.symm) hne
    · subst ha1; exact .inl (h.1 b hb1)
    · subst hb1; exact .inr (h.1 a ha1)
    · exact pairwise_mem_ne h.2 ha1 hb1 hne

/-! ### An entry's state, by name -/

theorem State.Ok.exists_mem {s : State} (hs : s.Ok) (e : Entry) : ∃ x ∈ s.entries, x.entry = e := by
  have : e ∈ s.entries.map (·.entry) := by rw [hs.entries]; exact Entry.mem_all e
  obtain ⟨x, hx, hxe⟩ := List.mem_map.mp this
  exact ⟨x, hx, hxe⟩

theorem State.Ok.find_of {s : State} (hs : s.Ok) (e : Entry) : s.entries.find? (·.entry == e) = some (s.of e) := by
  obtain ⟨x, hx, hxe⟩ := hs.exists_mem e
  have h := find_entry_unique hs.distinct hx hxe
  unfold State.of; rw [h]; rfl

theorem State.Ok.of_mem {s : State} (hs : s.Ok) (e : Entry) : s.of e ∈ s.entries :=
  List.mem_of_find?_eq_some (hs.find_of e)

theorem State.Ok.of_entry {s : State} (hs : s.Ok) (e : Entry) : (s.of e).entry = e := by
  have := List.find?_some (hs.find_of e); simp only [beq_iff_eq] at this; exact this

theorem State.Ok.of_eq {s : State} (hs : s.Ok) {x : EntryState} (hx : x ∈ s.entries) : s.of x.entry = x := by
  have h := find_entry_unique hs.distinct hx rfl
  unfold State.of; rw [h]; rfl

theorem State.Ok.of_map {s s' : State} (hs : s.Ok) (g : EntryState → EntryState) (hg : ∀ x, (g x).entry = x.entry)
    (he : s'.entries = s.entries.map g) (e : Entry) : s'.of e = g (s.of e) := by
  have hp : ((fun x : EntryState => x.entry == e) ∘ g) = (fun x => x.entry == e) := by
    funext x; simp only [Function.comp, hg]
  show ((s'.entries.find? (·.entry == e)).getD { entry := e }) = g (s.of e)
  rw [he, List.find?_map, hp, hs.find_of e]; rfl

theorem State.Ok.of_update {s : State} (hs : s.Ok) (e : Entry) (f : EntryState → EntryState)
    (hf : ∀ x, (f x).entry = x.entry) (e' : Entry) : (s.update e f).of e' = if e' = e then f (s.of e') else s.of e' := by
  rw [hs.of_map _ (fun x => by (try dsimp only); split; exact hf x; rfl) rfl e']
  simp only [hs.of_entry, beq_iff_eq]

theorem State.of_nextToken (s : State) (n : Nat) (e : Entry) : ({ s with nextToken := n } : State).of e = s.of e := rfl

/-- The tokens in flight are distinct across entries; so are the timers'. -/
theorem State.Ok.inFlight_inj {s : State} (hs : s.Ok) {e e' : Entry} {t : Token} (h : (s.of e).inFlight = some t)
    (h' : (s.of e').inFlight = some t) : e = e' := by
  refine Classical.byContradiction fun hne => ?_
  have hne' : s.of e ≠ s.of e' := fun heq => hne (by rw [← hs.of_entry e, heq, hs.of_entry e'])
  rcases pairwise_mem_ne hs.tokens (hs.of_mem e) (hs.of_mem e') hne' with h1 | h1
  · exact h1 t h h'
  · exact h1 t h' h

theorem State.Ok.timer_inj {s : State} (hs : s.Ok) {e e' : Entry} {t : Token} (h : (s.of e).timer = some t)
    (h' : (s.of e').timer = some t) : e = e' := by
  refine Classical.byContradiction fun hne => ?_
  have hne' : s.of e ≠ s.of e' := fun heq => hne (by rw [← hs.of_entry e, heq, hs.of_entry e'])
  rcases pairwise_mem_ne hs.timers (hs.of_mem e) (hs.of_mem e') hne' with h1 | h1
  · exact h1 t h h'
  · exact h1 t h' h

theorem State.Ok.fresh_of {s : State} (hs : s.Ok) {e : Entry} {t : Token} (h : (s.of e).inFlight = some t) :
    t.n < s.nextToken := hs.fresh _ (hs.of_mem e) t h

theorem State.Ok.timerFresh_of {s : State} (hs : s.Ok) {e : Entry} {t : Token} (h : (s.of e).timer = some t) :
    t.n < s.nextToken := hs.timerFresh _ (hs.of_mem e) t h

theorem State.Ok.running?_iff {s : State} (hs : s.Ok) (t : Token) (e : Entry) :
    s.running? t = some e ↔ (s.of e).inFlight = some t := by
  constructor
  · intro h
    obtain ⟨x, hx, hxe, hxt⟩ := update_running? h
    rw [← hxe, hs.of_eq hx]; exact hxt
  · intro h
    have hfind : s.entries.find? (·.inFlight == some t) = some (s.of e) := by
      cases hf : s.entries.find? (·.inFlight == some t) with
      | none =>
        have := List.find?_eq_none.mp hf (s.of e) (hs.of_mem e); simp [h] at this
      | some y =>
        have hy := List.mem_of_find?_eq_some hf
        have hyt : y.inFlight = some t := by simpa using List.find?_some hf
        rw [← hs.of_eq hy] at hyt ⊢
        rw [hs.inFlight_inj hyt h]
    simp [State.running?, hfind, hs.of_entry]

theorem State.Ok.timed?_iff {s : State} (hs : s.Ok) (t : Token) (e : Entry) :
    s.timed? t = some e ↔ (s.of e).timer = some t := by
  constructor
  · intro h
    unfold State.timed? at h
    simp only [Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    have hm := List.mem_of_find?_eq_some hx
    have := List.find?_some hx
    rw [hs.of_eq hm]; simpa using this
  · intro h
    have hfind : s.entries.find? (·.timer == some t) = some (s.of e) := by
      cases hf : s.entries.find? (·.timer == some t) with
      | none =>
        have := List.find?_eq_none.mp hf (s.of e) (hs.of_mem e); simp [h] at this
      | some y =>
        have hy := List.mem_of_find?_eq_some hf
        have hyt : y.timer = some t := by simpa using List.find?_some hf
        rw [← hs.of_eq hy] at hyt ⊢
        rw [hs.timer_inj hyt h]
    simp [State.timed?, hfind, hs.of_entry]

theorem State.Ok.timed?_none {s : State} (hs : s.Ok) {t : Token} (h : s.timed? t = none) (e : Entry) :
    (s.of e).timer ≠ some t := by
  intro h'; rw [(hs.timed?_iff t e).mpr h'] at h; cases h

theorem State.Ok.running?_none {s : State} (hs : s.Ok) {t : Token} (h : s.running? t = none) (e : Entry) :
    (s.of e).inFlight ≠ some t := by
  intro h'; rw [(hs.running?_iff t e).mpr h'] at h; cases h

/-- A lease fires on the entry whose request runs under its token, within the lease. -/
theorem State.Ok.expiring?_iff {s : State} (hs : s.Ok) (t : Token) (e : Entry) :
    s.expiring? t = some e ↔ (s.of e).inFlight = some t ∧ (s.of e).expired = false := by
  constructor
  · intro h
    obtain ⟨x, hx, hxe, hxt, hxx⟩ := expiring?_some h
    rw [← hxe, hs.of_eq hx]; exact ⟨hxt, hxx⟩
  · intro ⟨h, h'⟩
    have hfind : s.entries.find? (fun x => x.inFlight == some t && !x.expired) = some (s.of e) := by
      cases hf : s.entries.find? (fun x => x.inFlight == some t && !x.expired) with
      | none =>
        have := List.find?_eq_none.mp hf (s.of e) (hs.of_mem e); simp [h, h'] at this
      | some y =>
        have hy := List.mem_of_find?_eq_some hf
        have hyt : y.inFlight = some t := by
          have := List.find?_some hf; simp only [Bool.and_eq_true, beq_iff_eq] at this; exact this.1
        rw [← hs.of_eq hy] at hyt ⊢
        rw [hs.inFlight_inj hyt h]
    simp [State.expiring?, hfind, hs.of_entry]

theorem State.Ok.expiring?_none {s : State} (hs : s.Ok) {t : Token} (h : s.expiring? t = none) (e : Entry)
    (ht : (s.of e).inFlight = some t) : (s.of e).expired = true := by
  cases hx : (s.of e).expired with
  | true => rfl
  | false => rw [(hs.expiring?_iff t e).mpr ⟨ht, hx⟩] at h; cases h

/-- No timer runs under a request's token: a lease's firing is never taken for a timer's. -/
theorem State.Ok.apart_of {s : State} (hs : s.Ok) {e e' : Entry} {T : Token} (h : (s.of e).timer = some T) :
    (s.of e').inFlight ≠ some T :=
  hs.apart _ (hs.of_mem e) _ (hs.of_mem e') T h

/-! ### `start` -/

/-- An entry `start` left as it was, or sent from due and idle with a fresh token. -/
def Sent (s s' : State) (E : List Effect) (e : Entry) : Prop :=
  s'.of e = s.of e ∨ ((s.of e).due = true ∧ (s.of e).inFlight = none ∧
    ∃ t, s'.of e = { s.of e with due := false, inFlight := some t } ∧ (∃ b, Effect.send t e b ∈ E) ∧ s.nextToken ≤ t.n)

def Effect.sendEntry : Effect → Option Entry
  | .send _ e _ => some e
  | .startTimer .. => none

/-- What `start`'s fold keeps: every entry `Sent`; the effects, sends each followed by its lease (`leasePair`); every send
a fresh one of an entry it left in flight and not due; the sends' tokens and entries distinct. -/
structure StartInv (s : State) (acc : Stepped) : Prop where
  ok : acc.state.Ok
  next : s.nextToken ≤ acc.state.nextToken
  held : acc.state.held = s.held
  launched : acc.state.launched = s.launched
  sent : ∀ e, Sent s acc.state acc.effects.toList e
  shape : ∃ L : List (Token × Entry × Bool), acc.effects.toList = L.flatMap leasePair
  effs : ∀ t e b, Effect.send t e b ∈ acc.effects.toList → s.nextToken ≤ t.n ∧ t.n < acc.state.nextToken ∧
    (acc.state.of e).inFlight = some t ∧ (acc.state.of e).due = false
  nodup : (acc.effects.toList.filterMap Effect.sendToken).Nodup
  entries : (acc.effects.toList.filterMap Effect.sendEntry).Nodup

/-- Every send `start` emits has its lease beside it. -/
theorem StartInv.lease {s : State} {acc : Stepped} (I : StartInv s acc) {t : Token} {e : Entry} {b : Bool}
    (h : Effect.send t e b ∈ acc.effects.toList) : Effect.startTimer t leaseMillis ∈ acc.effects.toList := by
  obtain ⟨L, hL⟩ := I.shape
  rw [hL] at h ⊢
  obtain ⟨p, hp, h | h⟩ := mem_leasePairs h
  · cases h; exact List.mem_flatMap.mpr ⟨p, hp, by simp [leasePair]⟩
  · cases h

/-- Every timer `start` starts is the lease of one of its sends. -/
theorem StartInv.timer {s : State} {acc : Stepped} (I : StartInv s acc) {T : Token} {ms : Nat}
    (h : Effect.startTimer T ms ∈ acc.effects.toList) : ms = leaseMillis ∧ ∃ e b, Effect.send T e b ∈ acc.effects.toList := by
  obtain ⟨L, hL⟩ := I.shape
  rw [hL] at h ⊢
  obtain ⟨p, hp, h | h⟩ := mem_leasePairs h
  · cases h
  · cases h; exact ⟨rfl, p.2.1, p.2.2, List.mem_flatMap.mpr ⟨p, hp, by simp [leasePair]⟩⟩

theorem Sent.mono {s s' : State} {E E' : List Effect} {e : Entry} (h : Sent s s' E e) (hE : ∀ x ∈ E, x ∈ E') :
    Sent s s' E' e := by
  rcases h with h | ⟨h1, h2, t, h3, ⟨b, h4⟩, h5⟩
  · exact .inl h
  · exact .inr ⟨h1, h2, t, h3, ⟨b, hE _ h4⟩, h5⟩

theorem Sent.congr {s s1 s2 : State} {E : List Effect} {e : Entry} (h : Sent s s1 E e) (heq : s2.of e = s1.of e) :
    Sent s s2 E e := by
  unfold Sent at h ⊢; rw [heq]; exact h

theorem andThen_none_eq (acc : Stepped) (f : State → Stepped) (h : f acc.state = Stepped.none acc.state) :
    acc.andThen f = acc := by
  simp only [Stepped.andThen, h, Stepped.none, Array.append_empty]

theorem StartInv.startOne {s : State} {acc : Stepped} (I : StartInv s acc) (e' : Entry) :
    StartInv s (acc.andThen fun (x : State) => x.startOne e') := by
  rcases startOne_cases acc.state e' with hc | ⟨x0, hx0, hx0e, hx0d, hx0f, _, hc⟩
  · rw [andThen_none_eq _ _ hc]; exact I
  have hok := I.ok
  have hx0' : acc.state.of e' = x0 := by rw [← hx0e]; exact hok.of_eq hx0
  have hst : (acc.andThen fun (x : State) => x.startOne e').state = (acc.state.startOne e').state := rfl
  have hef : (acc.andThen fun (x : State) => x.startOne e').effects.toList =
      acc.effects.toList ++ leasePair (⟨acc.state.nextToken⟩, e', e'.rule.sendsHash) := by
    simp only [Stepped.andThen, hc, Array.toList_append]; rfl
  have hof : ∀ e, (acc.state.startOne e').state.of e = if e = e' then
      { acc.state.of e with due := false, inFlight := some ⟨acc.state.nextToken⟩ } else acc.state.of e := by
    intro e; rw [hc]; simp only [State.of_nextToken]
    exact hok.of_update e' (fun x => { x with due := false, inFlight := some ⟨acc.state.nextToken⟩ }) (fun _ => rfl) e
  -- the entry `e'` was due and idle, so no earlier send names it
  have hnot : ∀ t e b, Effect.send t e b ∈ acc.effects.toList → e ≠ e' := by
    intro t e b heff hse; subst hse
    have hd := (I.effs t e b heff).2.2.2
    rw [hx0'] at hd; rw [hd] at hx0d; cases hx0d
  have hmemNew : ∀ eff, eff ∈ leasePair (⟨acc.state.nextToken⟩, e', e'.rule.sendsHash) →
      eff = .send ⟨acc.state.nextToken⟩ e' e'.rule.sendsHash ∨ eff = .startTimer ⟨acc.state.nextToken⟩ leaseMillis := by
    intro eff h; simpa [leasePair] using h
  refine { ok := ?_, next := ?_, held := ?_, launched := ?_, sent := ?_, shape := ?_, effs := ?_, nodup := ?_,
           entries := ?_ }
  · rw [hst]; exact hok.startOne e'
  · rw [hst, hc]; exact Nat.le_trans I.next (Nat.le_succ _)
  · rw [hst, startOne_held]; exact I.held
  · rw [hst, startOne_launched]; exact I.launched
  · intro e
    rw [hst, hef]
    by_cases he : e = e'
    · subst he
      rcases I.sent e with h | ⟨_, _, t, h3, _⟩
      · refine .inr ⟨?_, ?_, ⟨acc.state.nextToken⟩, ?_, ⟨_, List.mem_append_right _ (List.mem_cons_self ..)⟩,
          I.next⟩
        · rw [← h, hx0']; exact hx0d
        · rw [← h, hx0']; exact hx0f
        · rw [hof, if_pos rfl, h]
      · exfalso
        have : (acc.state.of e).due = false := by rw [h3]
        rw [hx0', hx0d] at this; cases this
    · have hsame : (acc.state.startOne e').state.of e = acc.state.of e := by rw [hof, if_neg he]
      exact ((I.sent e).mono (fun x hx => List.mem_append_left _ hx)).congr hsame
  · obtain ⟨L, hL⟩ := I.shape
    exact ⟨L ++ [(⟨acc.state.nextToken⟩, e', e'.rule.sendsHash)], by rw [hef, hL, List.flatMap_append]; simp⟩
  · intro t e b heff
    rw [hef] at heff; rw [hst]
    rcases List.mem_append.mp heff with heff | heff
    · obtain ⟨h1, h2, h3, h4⟩ := I.effs t e b heff
      have hne : e ≠ e' := hnot t e b heff
      refine ⟨h1, ?_, ?_, ?_⟩
      · rw [hc]; exact Nat.lt_succ_of_lt h2
      · rw [hof, if_neg hne]; exact h3
      · rw [hof, if_neg hne]; exact h4
    · rcases hmemNew _ heff with heq | heq
      · cases heq
        refine ⟨I.next, ?_, ?_, ?_⟩
        · rw [hc]; exact Nat.lt_succ_self _
        · rw [hof, if_pos rfl]
        · rw [hof, if_pos rfl]
      · cases heq
  · rw [hef, List.filterMap_append]
    have hnew : (leasePair (⟨acc.state.nextToken⟩, e', e'.rule.sendsHash)).filterMap Effect.sendToken =
        [⟨acc.state.nextToken⟩] := rfl
    rw [hnew]
    refine List.nodup_append.mpr ⟨I.nodup, by simp, fun a ha b hb hab => ?_⟩
    simp only [List.mem_singleton] at hb
    subst hb; subst hab
    obtain ⟨eff, heff, hte⟩ := List.mem_filterMap.mp ha
    cases eff with
    | send t e b =>
      simp only [Effect.sendToken, Option.some.injEq] at hte; subst hte
      exact Nat.lt_irrefl _ (I.effs _ e b heff).2.1
    | startTimer _ _ => simp [Effect.sendToken] at hte
  · rw [hef, List.filterMap_append]
    have hnew : (leasePair (⟨acc.state.nextToken⟩, e', e'.rule.sendsHash)).filterMap Effect.sendEntry = [e'] := rfl
    rw [hnew]
    refine List.nodup_append.mpr ⟨I.entries, by simp, fun a ha b hb hab => ?_⟩
    simp only [List.mem_singleton] at hb
    subst hb; subst hab
    obtain ⟨eff, heff, hte⟩ := List.mem_filterMap.mp ha
    cases eff with
    | send t e b =>
      simp only [Effect.sendEntry, Option.some.injEq] at hte; subst hte
      exact hnot t _ b heff rfl
    | startTimer _ _ => simp [Effect.sendEntry] at hte

theorem startFold_inv (s : State) : ∀ (l : List Entry) (acc : Stepped), StartInv s acc → StartInv s (startFold l acc)
  | [], _, h => h
  | e :: l, acc, h => by rw [startFold_cons]; exact startFold_inv s l _ (h.startOne e)

theorem startInv_none {s : State} (hs : s.Ok) : StartInv s (Stepped.none s) where
  ok := hs
  next := Nat.le_refl _
  held := rfl
  launched := rfl
  sent := fun _ => .inl rfl
  shape := ⟨[], rfl⟩
  effs := by simp [Stepped.none]
  nodup := by simp [Stepped.none]
  entries := by simp [Stepped.none]

/-- `start` sends an entry only from due and idle, with a fresh token, and changes nothing else. -/
theorem start_spec {s : State} (hs : s.Ok) : StartInv s s.start := by
  rw [start_eq]
  split
  · exact startInv_none hs
  · exact startFold_inv s _ _ (startInv_none hs)

/-! ### One step, as the world reads it -/

/-- The request an input answers or fails. -/
def Input.clears : Input → Token → Prop
  | .answered t _, t' => t' = t
  | .failed t, t' => t' = t
  | _, _ => False

/-- The timer an input fires. -/
def Input.fires : Input → Token → Prop
  | .timerFired t, t' => t' = t
  | _, _ => False

/-- The entries an input makes due: the launch every one, a trigger its entry, a session reset the push-signalled ones,
a timer the machine takes its entry. -/
def Input.triggers (s : State) : Input → Entry → Prop
  | .launched _, _ => True
  | .due e, e' => e' = e
  | .sessionReset, e => e.rule.pushSignalled = true
  | .timerFired t, e => s.timed? t = some e
  | _, _ => False

/-- The entry whose request an input fails: it gets a retry timer. -/
def Input.retries (s : State) : Input → Entry → Prop
  | .failed t, e => s.running? t = some e
  | _, _ => False

/-- One step of the machine, as the world's invariants read it. -/
structure Trans (s s' : State) (E : List Effect) (clr fire : Token → Prop) (trg tmr : Entry → Prop) : Prop where
  ok : s'.Ok
  next : s.nextToken ≤ s'.nextToken
  sends : ∀ t e b, Effect.send t e b ∈ E →
    s.nextToken ≤ t.n ∧ (s'.of e).inFlight = some t ∧ ((s.of e).due = true ∨ trg e) ∧ (s'.of e).due = false
  timers : ∀ T ms, Effect.startTimer T ms ∈ E → s.nextToken ≤ T.n
  nodup : (E.filterMap Effect.sendToken).Nodup
  flyNew : ∀ e t, (s'.of e).inFlight = some t → ((s.of e).inFlight = some t ∧ ¬ clr t) ∨ ∃ b, Effect.send t e b ∈ E
  flyOld : ∀ e t, (s.of e).inFlight = some t → ¬ clr t → (s'.of e).inFlight = some t
  /-- A request within its lease afterwards was within it before, its lease not fired, or its lease is new. -/
  leaseNew : ∀ e t, (s'.of e).inFlight = some t → (s'.of e).expired = false →
    ((s.of e).inFlight = some t ∧ (s.of e).expired = false ∧ ¬ fire t) ∨ Effect.startTimer t leaseMillis ∈ E
  timerNew : ∀ e T, (s'.of e).timer = some T → ((s.of e).timer = some T ∧ ¬ fire T) ∨ ∃ ms, Effect.startTimer T ms ∈ E
  progress : ∀ e, ((s.of e).due = true ∨ trg e) →
    (s'.of e).due = true ∨ ∃ t, (s'.of e).inFlight = some t ∧ ∃ b, Effect.send t e b ∈ E
  timerKeep : ∀ e, (s.of e).timer.isSome = true → (s'.of e).timer.isSome = true ∨ (s'.of e).due = true ∨
    ∃ t, (s'.of e).inFlight = some t ∧ ∃ b, Effect.send t e b ∈ E
  tmrSet : ∀ e, tmr e → (s'.of e).timer.isSome = true
  dueFrom : ∀ e, (s'.of e).due = true → (s.of e).due = true ∨ trg e

/-- What happens before `start`: an update of the entries, and at most a timer. -/
structure Pre (s s1 : State) (T0 : List Effect) (clr fire : Token → Prop) (trg tmr : Entry → Prop) : Prop where
  ok : s1.Ok
  next : s.nextToken ≤ s1.nextToken
  timers : ∀ eff ∈ T0, ∃ T ms, eff = .startTimer T ms ∧ s.nextToken ≤ T.n
  fly : ∀ e t, (s1.of e).inFlight = some t → (s.of e).inFlight = some t ∧ ¬ clr t
  flyOld : ∀ e t, (s.of e).inFlight = some t → ¬ clr t → (s1.of e).inFlight = some t
  lease : ∀ e t, (s1.of e).inFlight = some t → (s1.of e).expired = false →
    (s.of e).inFlight = some t ∧ (s.of e).expired = false ∧ ¬ fire t
  timerNew : ∀ e T, (s1.of e).timer = some T → ((s.of e).timer = some T ∧ ¬ fire T) ∨ ∃ ms, Effect.startTimer T ms ∈ T0
  due : ∀ e, ((s.of e).due = true ∨ trg e) → (s1.of e).due = true
  dueFrom : ∀ e, (s1.of e).due = true → (s.of e).due = true ∨ trg e
  timerKeep : ∀ e, (s.of e).timer.isSome = true → (s1.of e).timer.isSome = true ∨ (s1.of e).due = true
  tmrSet : ∀ e, tmr e → (s1.of e).timer.isSome = true

theorem Sent.timer {s s' : State} {E : List Effect} {e : Entry} (h : Sent s s' E e) : (s'.of e).timer = (s.of e).timer := by
  rcases h with h | ⟨_, _, t, h, _⟩ <;> rw [h]

theorem Pre.trans {s s1 : State} {T0 : List Effect} {clr fire : Token → Prop} {trg tmr : Entry → Prop}
    (P : Pre s s1 T0 clr fire trg tmr) :
    Trans s s1.start.state (T0 ++ s1.start.effects.toList) clr fire trg tmr := by
  have I := start_spec P.ok
  have noSend : ∀ t e b, Effect.send t e b ∉ T0 := by
    intro t e b h; obtain ⟨T, ms, he, _⟩ := P.timers _ h; cases he
  have sendIn : ∀ t e b, Effect.send t e b ∈ T0 ++ s1.start.effects.toList → Effect.send t e b ∈ s1.start.effects.toList := by
    intro t e b h
    rcases List.mem_append.mp h with h | h
    · exact absurd h (noSend t e b)
    · exact h
  -- an entry `start` sent: due and idle before, its fresh send among the effects
  have sentOf : ∀ t e b, Effect.send t e b ∈ s1.start.effects.toList →
      (s1.of e).due = true ∧ (s1.start.state.of e).inFlight = some t ∧ (s1.start.state.of e).due = false ∧
        s1.nextToken ≤ t.n := by
    intro t e b h
    obtain ⟨h1, _, h3, h4⟩ := I.effs _ _ _ h
    refine ⟨?_, h3, h4, h1⟩
    rcases I.sent e with hs | ⟨hd, _, _, _⟩
    · exfalso; rw [hs] at h3; have := P.ok.fresh_of h3; omega
    · exact hd
  refine { ok := I.ok, next := Nat.le_trans P.next I.next, sends := ?_, timers := ?_, nodup := ?_, flyNew := ?_,
           flyOld := ?_, leaseNew := ?_, timerNew := ?_, progress := ?_, timerKeep := ?_, tmrSet := ?_, dueFrom := ?_ }
  · intro t e b h
    obtain ⟨hd, h1, h2, h3⟩ := sentOf t e b (sendIn t e b h)
    exact ⟨Nat.le_trans P.next h3, h1, P.dueFrom e hd, h2⟩
  · intro T ms h
    rcases List.mem_append.mp h with h | h
    · obtain ⟨T', ms', he, h1⟩ := P.timers _ h; cases he; exact h1
    · obtain ⟨e, b, hb⟩ := (I.timer h).2
      exact Nat.le_trans P.next (I.effs _ _ _ hb).1
  · rw [List.filterMap_append]
    have : T0.filterMap Effect.sendToken = [] := by
      rw [List.filterMap_eq_nil_iff]
      intro eff h; obtain ⟨T, ms, rfl, _⟩ := P.timers _ h; rfl
    rw [this, List.nil_append]; exact I.nodup
  · intro e t h
    rcases I.sent e with hs | ⟨_, _, t', hs, ⟨b, hb⟩, _⟩
    · rw [hs] at h; exact .inl (P.fly e t h)
    · rw [hs] at h; simp only [Option.some.injEq] at h; subst h
      exact .inr ⟨b, List.mem_append_right _ hb⟩
  · intro e t h hc
    have h1 := P.flyOld e t h hc
    rcases I.sent e with hs | ⟨_, hf, _⟩
    · rw [hs]; exact h1
    · rw [h1] at hf; cases hf
  · intro e t h hx
    rcases I.sent e with hs | ⟨_, _, t', hs, ⟨b, hb⟩, _⟩
    · rw [hs] at h hx; exact .inl (P.lease e t h hx)
    · rw [hs] at h; simp only [Option.some.injEq] at h; subst h
      exact .inr (List.mem_append_right _ (I.lease hb))
  · intro e T h
    rw [(I.sent e).timer] at h
    rcases P.timerNew e T h with h | ⟨ms, hm⟩
    · exact .inl h
    · exact .inr ⟨ms, List.mem_append_left _ hm⟩
  · intro e he
    have hd := P.due e he
    rcases I.sent e with hs | ⟨_, _, t, hs, ⟨b, hb⟩, _⟩
    · rw [hs]; exact .inl hd
    · rw [hs]; exact .inr ⟨t, rfl, b, List.mem_append_right _ hb⟩
  · intro e ht
    rcases P.timerKeep e ht with h | hd
    · rw [(I.sent e).timer]; exact .inl h
    · rcases I.sent e with hs | ⟨_, _, t, hs, ⟨b, hb⟩, _⟩
      · rw [hs]; exact .inr (.inl hd)
      · rw [hs]; exact .inr (.inr ⟨t, rfl, b, List.mem_append_right _ hb⟩)
  · intro e ht
    rw [(I.sent e).timer]; exact P.tmrSet e ht
  · intro e hd
    rcases I.sent e with hs | ⟨_, _, t, hs, _⟩
    · rw [hs] at hd; exact P.dueFrom e hd
    · rw [hs] at hd; cases hd

/-- A step that changes nothing. -/
theorem Trans.none {s : State} (hs : s.Ok) {clr fire : Token → Prop} {trg tmr : Entry → Prop}
    (hclr : ∀ e t, (s.of e).inFlight = some t → ¬ clr t) (hfire : ∀ e T, (s.of e).timer = some T → ¬ fire T)
    (hlease : ∀ e t, (s.of e).inFlight = some t → (s.of e).expired = false → ¬ fire t)
    (htrg : ∀ e, ¬ trg e) (htmr : ∀ e, ¬ tmr e) : Trans s s [] clr fire trg tmr where
  ok := hs
  next := Nat.le_refl _
  sends := by simp
  timers := by simp
  nodup := by simp
  flyNew := fun e t h => .inl ⟨h, hclr e t h⟩
  flyOld := fun e t h _ => h
  leaseNew := fun e t h h' => .inl ⟨h, h', hlease e t h h'⟩
  timerNew := fun e T h => .inl ⟨h, hfire e T h⟩
  progress := fun e h => by rcases h with h | h; exact .inl h; exact absurd h (htrg e)
  timerKeep := fun e h => .inl h
  tmrSet := fun e h => absurd h (htmr e)
  dueFrom := fun e h => .inl h

/-- An update of the entries' due marks, then `start`: the launch, a trigger, a session reset, a hold or release. -/
theorem Pre.ofDue {s s1 : State} (hs : s.Ok) (g : EntryState → EntryState) (hg : ∀ x, (g x).entry = x.entry)
    (he : s1.entries = s.entries.map g) (hn : s1.nextToken = s.nextToken)
    (hfl : ∀ x, (g x).inFlight = x.inFlight) (hti : ∀ x, (g x).timer = x.timer) (hex : ∀ x, (g x).expired = x.expired)
    {trg : Entry → Prop} (hdue : ∀ e, (g (s.of e)).due = true ↔ (s.of e).due = true ∨ trg e) :
    Pre s s1 [] (fun _ => False) (fun _ => False) trg (fun _ => False) := by
  have hok : s1.Ok := hs.map g he hn hg (fun x => .inr (hfl x)) (fun x => .inr (hti x))
    (fun x h => by rw [hfl, hex] at h; exact h) (fun x hx h => by rw [hfl]; rw [hex] at h; exact hs.expired x hx h)
  have hof := hs.of_map g hg he
  refine { ok := hok, next := hn ▸ Nat.le_refl _, timers := by simp, fly := ?_, flyOld := ?_, lease := ?_,
           timerNew := ?_, due := ?_, dueFrom := ?_, timerKeep := ?_, tmrSet := fun _ h => h.elim }
  · intro e t h; rw [hof, hfl] at h; exact ⟨h, id⟩
  · intro e t h _; rw [hof, hfl]; exact h
  · intro e t h h'; rw [hof, hfl] at h; rw [hof, hex] at h'; exact ⟨h, h', id⟩
  · intro e T h; rw [hof, hti] at h; exact .inl ⟨h, id⟩
  · intro e h; rw [hof]; exact (hdue e).mpr h
  · intro e h; rw [hof] at h; exact (hdue e).mp h
  · intro e h; rw [hof, hti]; exact .inl h

theorem Pre.mono_tmr {s s1 : State} {T0 : List Effect} {clr fire : Token → Prop} {trg tmr tmr' : Entry → Prop}
    (P : Pre s s1 T0 clr fire trg tmr') (h : ∀ e, tmr e → tmr' e) : Pre s s1 T0 clr fire trg tmr :=
  { P with tmrSet := fun e he => P.tmrSet e (h e he) }

/-- An update that ends a running request `t` (its entry `e0`), keeping due marks and timers. -/
theorem Pre.ofClear {s : State} (hs : s.Ok) (e0 : Entry) (g : EntryState → EntryState) (hg : ∀ x, (g x).entry = x.entry)
    (hfl : ∀ x, (g x).inFlight = none) (hdue : ∀ x, (g x).due = x.due) (hti : ∀ x, (g x).timer = x.timer)
    (hex : ∀ x, (g x).expired = false) {t : Token} (ht : (s.of e0).inFlight = some t) :
    Pre s (s.update e0 g) [] (fun t' => t' = t) (fun _ => False) (fun _ => False) (fun _ => False) := by
  have hok : (s.update e0 g).Ok := hs.update e0 g hg (fun x => .inl (hfl x)) (fun x => .inr (hti x))
    (fun x h => by rw [hfl] at h; cases h) (fun x _ _ h => by rw [hex] at h; cases h)
  have hof := hs.of_update e0 g hg
  refine { ok := hok, next := Nat.le_refl _, timers := by simp, fly := ?_, flyOld := ?_, lease := ?_, timerNew := ?_,
           due := ?_, dueFrom := ?_, timerKeep := ?_, tmrSet := fun _ h => h.elim }
  · intro e t' h
    rw [hof] at h
    split at h
    · rw [hfl] at h; cases h
    · rename_i hne
      exact ⟨h, fun heq => hne (hs.inFlight_inj h (heq ▸ ht))⟩
  · intro e t' h hc
    rw [hof]
    split
    · rename_i heq; subst heq; rw [ht] at h; cases h; exact absurd rfl hc
    · exact h
  · intro e t' h h'
    rw [hof] at h h'
    split at h
    · rw [hfl] at h; cases h
    · rename_i hne
      rw [if_neg hne] at h'
      exact ⟨h, h', id⟩
  · intro e T h
    rw [hof] at h
    split at h
    · rw [hti] at h; exact .inl ⟨h, id⟩
    · exact .inl ⟨h, id⟩
  · intro e h
    rcases h with h | h
    · rw [hof]; split
      · rw [hdue]; exact h
      · exact h
    · exact h.elim
  · intro e h
    rw [hof] at h
    split at h
    · rw [hdue] at h; exact .inl h
    · exact .inl h
  · intro e h
    rw [hof]; split
    · rw [hti]; exact .inl h
    · exact .inl h

/-- A timer started after the update. -/
theorem Pre.startTimer {s s1 : State} {T0 : List Effect} {clr fire : Token → Prop} {trg tmr : Entry → Prop}
    (P : Pre s s1 T0 clr fire trg tmr) (e0 : Entry) (ms : Nat) :
    Pre s (s1.startTimer e0 ms).state (T0 ++ [.startTimer ⟨s1.nextToken⟩ ms]) clr fire trg
      (fun e => tmr e ∨ e = e0) := by
  have hok : (s1.startTimer e0 ms).state.Ok := P.ok.startTimer e0 ms
  have hof : ∀ e, (s1.startTimer e0 ms).state.of e =
      if e = e0 then { s1.of e with timer := some ⟨s1.nextToken⟩ } else s1.of e := by
    intro e
    show (s1.update e0 fun x => { x with timer := some ⟨s1.nextToken⟩ }).of e = _
    exact P.ok.of_update e0 (fun x => { x with timer := some ⟨s1.nextToken⟩ }) (fun _ => rfl) e
  refine { ok := hok, next := Nat.le_trans P.next (Nat.le_succ _), timers := ?_, fly := ?_, flyOld := ?_,
           lease := ?_, timerNew := ?_, due := ?_, dueFrom := ?_, timerKeep := ?_, tmrSet := ?_ }
  · intro eff h
    rcases List.mem_append.mp h with h | h
    · exact P.timers eff h
    · simp only [List.mem_singleton] at h; subst h; exact ⟨_, _, rfl, P.next⟩
  · intro e t h; rw [hof] at h; split at h <;> exact P.fly e t h
  · intro e t h hc; rw [hof]; split <;> exact P.flyOld e t h hc
  · intro e t h h'
    rw [hof] at h h'
    by_cases hc : e = e0
    · rw [if_pos hc] at h h'; exact P.lease e t h h'
    · rw [if_neg hc] at h h'; exact P.lease e t h h'
  · intro e T h
    rw [hof] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact .inr ⟨ms, List.mem_append_right _ (List.mem_singleton_self _)⟩
    · rcases P.timerNew e T h with h | ⟨ms', hm⟩
      · exact .inl h
      · exact .inr ⟨ms', List.mem_append_left _ hm⟩
  · intro e h; rw [hof]; split <;> exact P.due e h
  · intro e h; rw [hof] at h; split at h <;> exact P.dueFrom e h
  · intro e h; rw [hof]; split
    · exact .inl rfl
    · exact P.timerKeep e h
  · intro e h; rw [hof]; split
    · rfl
    · rcases h with h | h
      · exact P.tmrSet e h
      · rename_i hne; exact absurd h hne

theorem trans_of_start {s s1 : State} {st : Stepped} {clr fire : Token → Prop} {trg tmr : Entry → Prop}
    (P : Pre s s1 [] clr fire trg tmr) (h : st = s1.start) : Trans s st.state st.effects.toList clr fire trg tmr := by
  have := P.trans; rw [List.nil_append] at this; subst h; exact this

theorem trans_of_andThen {s : State} {timed : Stepped} {clr fire : Token → Prop} {trg tmr : Entry → Prop}
    (P : Pre s timed.state timed.effects.toList clr fire trg tmr) :
    Trans s (timed.andThen State.start).state (timed.andThen State.start).effects.toList clr fire trg tmr := by
  have := P.trans
  simp only [Stepped.andThen, Array.toList_append]
  exact this

/-- Every step of a machine that is `Ok`, as the world reads it. -/
theorem step_trans {s : State} (hs : s.Ok) (x : Input) :
    Trans s (s.step x).state (s.step x).effects.toList x.clears x.fires (x.triggers s) (x.retries s) := by
  cases x with
  | launched h =>
    exact trans_of_start (Pre.ofDue (s1 := State.mk (s.entries.map fun e => { e with due := true }) h true s.nextToken)
      hs (fun e => { e with due := true }) (fun _ => rfl)
      rfl rfl (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) (fun e => by simp [Input.triggers])) (by simp only [State.step])
  | due e' =>
    refine trans_of_start (Pre.ofDue (s1 := s.update e' fun e => { e with due := true }) hs
      (fun x => if x.entry == e' then { x with due := true } else x)
      (fun x => by (try dsimp only); split <;> rfl) rfl rfl (fun x => by (try dsimp only); split <;> rfl)
      (fun x => by (try dsimp only); split <;> rfl) (fun x => by (try dsimp only); split <;> rfl) (fun e => ?_))
      (by simp only [State.step])
    simp only [hs.of_entry, beq_iff_eq, Input.triggers]
    split
    · rename_i h; simp [h]
    · rename_i h; simp [h]
  | sessionReset =>
    refine trans_of_start (Pre.ofDue (s1 := State.mk (s.entries.map fun e =>
        if e.entry.rule.pushSignalled then { e with due := true } else e) s.held s.launched s.nextToken) hs
      (fun x => if x.entry.rule.pushSignalled then { x with due := true } else x)
      (fun x => by (try dsimp only); split <;> rfl) rfl rfl (fun x => by (try dsimp only); split <;> rfl)
      (fun x => by (try dsimp only); split <;> rfl) (fun x => by (try dsimp only); split <;> rfl) (fun e => ?_))
      (by simp only [State.step])
    simp only [hs.of_entry, Input.triggers]
    split
    · rename_i h; simp [h]
    · rename_i h; simp [h]
  | held on =>
    exact trans_of_start (Pre.ofDue (s1 := State.mk s.entries on s.launched s.nextToken) hs id (fun _ => rfl) (by simp) rfl
      (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) (fun e => by simp [Input.triggers])) (by simp only [State.step])
  | answered t n =>
    cases hr : s.running? t with
    | none =>
      simp only [State.step, hr]
      exact Trans.none hs (fun e t' h hc => hs.running?_none hr e (by simp only [Input.clears] at hc; rw [← hc]; exact h))
        (fun _ _ _ h => h) (fun _ _ _ _ h => h) (fun _ h => h) (fun _ h => h)
    | some e0 =>
      have ht := (hs.running?_iff t e0).mp hr
      have P0 := Pre.ofClear hs e0 (fun e => { e with inFlight := none, failures := 0, expired := false }) (fun _ => rfl)
        (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) ht
      simp only [State.step, hr]
      cases hp : n <|> e0.rule.period with
      | some ms =>
        exact trans_of_andThen ((P0.startTimer e0 ms).mono_tmr (fun e h => h.elim))
      | none =>
        exact trans_of_andThen P0
  | failed t =>
    cases hr : s.running? t with
    | none =>
      simp only [State.step, hr]
      exact Trans.none hs (fun e t' h hc => hs.running?_none hr e (by simp only [Input.clears] at hc; rw [← hc]; exact h))
        (fun _ _ _ h => h) (fun _ _ _ _ h => h) (fun _ h => h)
        (fun e h => by simp only [Input.retries, hr] at h; cases h)
    | some e0 =>
      have ht := (hs.running?_iff t e0).mp hr
      have P0 := Pre.ofClear hs e0 (fun e => { e with inFlight := none, failures := s.failuresOf e0 + 1, expired := false })
        (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) ht
      simp only [State.step, hr]
      exact trans_of_andThen ((P0.startTimer e0 _).mono_tmr (fun e h => by
        simp only [Input.retries, hr, Option.some.injEq] at h; exact .inr h.symm))
  | timerFired T =>
    cases hr : s.timed? T with
    | none =>
      cases hx : s.expiring? T with
      | none =>
        simp only [State.step, hr, hx]
        exact Trans.none hs (fun _ _ _ h => h) (fun e T' h hc => hs.timed?_none hr e (by
            simp only [Input.fires] at hc; rw [← hc]; exact h))
          (fun e t h h' hc => by
            simp only [Input.fires] at hc; subst hc
            rw [hs.expiring?_none hx e h] at h'; cases h')
          (fun e h => by simp only [Input.triggers, hr] at h; cases h) (fun _ h => h)
      | some e0 =>
        -- a lease: its request, still running, no longer counts toward the cap
        have hT := (hs.expiring?_iff T e0).mp hx
        have hof := hs.of_update e0 (fun e => { e with expired := true }) (fun _ => rfl)
        simp only [State.step, hr, hx]
        refine trans_of_start ?_ rfl
        refine { ok := hs.expire hx, next := Nat.le_refl _, timers := by simp, fly := ?_, flyOld := ?_, lease := ?_,
                 timerNew := ?_, due := ?_, dueFrom := ?_, timerKeep := ?_, tmrSet := fun _ h => h.elim }
        · intro e t h; rw [hof] at h; split at h <;> exact ⟨h, id⟩
        · intro e t h _; rw [hof]; split <;> exact h
        · intro e t h h'
          rw [hof] at h h'
          by_cases he : e = e0
          · rw [if_pos he] at h'; cases h'
          · rw [if_neg he] at h h'
            refine ⟨h, h', fun hc => ?_⟩
            simp only [Input.fires] at hc; subst hc
            exact he (hs.inFlight_inj h hT.1)
        · intro e T' h
          rw [hof] at h
          refine .inl ⟨?_, fun hc => ?_⟩
          · split at h <;> exact h
          · simp only [Input.fires] at hc; subst hc
            split at h <;> exact hs.apart_of h hT.1
        · intro e h
          rcases h with h | h
          · rw [hof]; split <;> exact h
          · simp only [Input.triggers, hr] at h; cases h
        · intro e h
          rw [hof] at h; split at h <;> exact .inl h
        · intro e h
          rw [hof]; split <;> exact .inl h
    | some e0 =>
      have ht := (hs.timed?_iff T e0).mp hr
      have hof := hs.of_update e0 (fun e => { e with timer := none, due := true }) (fun _ => rfl)
      simp only [State.step, hr]
      refine trans_of_start ?_ rfl
      refine { ok := hs.takeTimer e0, next := Nat.le_refl _, timers := by simp, fly := ?_, flyOld := ?_, lease := ?_,
               timerNew := ?_, due := ?_, dueFrom := ?_, timerKeep := ?_, tmrSet := fun _ h => h.elim }
      · intro e t h; rw [hof] at h; split at h <;> exact ⟨h, id⟩
      · intro e t h _; rw [hof]; split <;> exact h
      · intro e t h h'
        rw [hof] at h h'
        have h0 : (s.of e).inFlight = some t := by split at h <;> exact h
        refine ⟨h0, by split at h' <;> exact h', fun hc => ?_⟩
        simp only [Input.fires] at hc; subst hc
        exact hs.apart_of ht h0
      · intro e T' h
        rw [hof] at h
        split at h
        · cases h
        · rename_i hne
          exact .inl ⟨h, fun heq => hne (hs.timer_inj h (by simp only [Input.fires] at heq; rw [heq]; exact ht))⟩
      · intro e h
        rw [hof]; split
        · rfl
        · rename_i hne
          rcases h with h | h
          · exact h
          · simp only [Input.triggers, hr, Option.some.injEq] at h; exact absurd h.symm hne
      · intro e h
        rw [hof] at h; split at h
        · rename_i heq; subst heq; exact .inr (by simp [Input.triggers, hr])
        · exact .inl h
      · intro e h
        rw [hof]; split
        · exact .inr rfl
        · exact .inl h

end SyncCore.Refresh

namespace Model

open SyncCore SyncCore.Refresh

/-! ### Lists -/

theorem rx_eraseIdx_perm {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) :
    l.Perm (x :: l.eraseIdx i) := by
  obtain ⟨hi, rfl⟩ := List.getElem?_eq_some_iff.mp h
  have hl : l = l.take i ++ l[i] :: l.drop (i + 1) := by
    rw [List.getElem_cons_drop hi, List.take_append_drop]
  rw [List.eraseIdx_eq_take_drop_succ]
  conv => lhs; rw [hl]
  exact List.perm_middle

theorem rx_filterMap_eraseIdx {α β : Type} (f : α → Option β) {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) :
    (l.filterMap f).Perm ((f x).toList ++ (l.eraseIdx i).filterMap f) := by
  have := (rx_eraseIdx_perm h).filterMap f
  rw [List.filterMap_cons] at this
  cases hfx : f x with
  | none => rw [hfx] at this; simpa using this
  | some b => rw [hfx] at this; simpa using this

theorem rx_mem_eraseIdx {α : Type} {l : List α} {i : Nat} {y : α} (hy : y ∈ l.eraseIdx i) : y ∈ l :=
  List.mem_of_mem_eraseIdx hy

/-! ### The world's entries, by name -/

theorem rx_find_unique {l : List RxEntryWorld} (hd : l.Pairwise fun a b => a.entry ≠ b.entry) {x : RxEntryWorld}
    (hx : x ∈ l) {e : Entry} (hxe : x.entry = e) : l.find? (·.entry == e) = some x := by
  induction l with
  | nil => cases hx
  | cons y l ih =>
    rw [List.pairwise_cons] at hd
    rcases List.mem_cons.mp hx with rfl | hx'
    · simp [hxe]
    · have hy : (y.entry == e) = false := by
        simp only [beq_eq_false_iff_ne]; intro h; exact hd.1 x hx' (h.trans hxe.symm)
      rw [List.find?_cons, hy]; exact ih hd.2 hx'

theorem rx_entry_find {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry) :
    rx.entries.find? (·.entry == e) = some (rx.entry e) := by
  have hm : e ∈ rx.entries.map (·.entry) := by rw [hE]; exact Entry.mem_all e
  obtain ⟨x, hx, hxe⟩ := List.mem_map.mp hm
  have hd : rx.entries.Pairwise fun a b => a.entry ≠ b.entry := by
    have h := entry_all_nodup
    rw [← hE, List.nodup_iff_pairwise_ne, List.pairwise_map] at h
    exact h
  have h := rx_find_unique hd hx hxe
  unfold RefreshWorld.entry; rw [h]; rfl

theorem rx_entry_entry {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry) :
    (rx.entry e).entry = e := by
  have := List.find?_some (rx_entry_find hE e); simp only [beq_iff_eq] at this; exact this

theorem rx_entry_mem {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry) :
    rx.entry e ∈ rx.entries := List.mem_of_find?_eq_some (rx_entry_find hE e)

theorem rx_entry_map {rx rx' : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (g : RxEntryWorld → RxEntryWorld)
    (hg : ∀ x, (g x).entry = x.entry) (he : rx'.entries = rx.entries.map g) (e : Entry) : rx'.entry e = g (rx.entry e) := by
  have hp : ((fun x : RxEntryWorld => x.entry == e) ∘ g) = (fun x => x.entry == e) := by
    funext x; simp only [Function.comp, hg]
  show ((rx'.entries.find? (·.entry == e)).getD { entry := e }) = g (rx.entry e)
  rw [he, List.find?_map, hp, rx_entry_find hE e]; rfl

theorem rx_entries_map {rx rx' : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (g : RxEntryWorld → RxEntryWorld)
    (hg : ∀ x, (g x).entry = x.entry) (he : rx'.entries = rx.entries.map g) : rx'.entries.map (·.entry) = Entry.all := by
  rw [he, List.map_map, ← hE]; congr 1; funext x; exact hg x

theorem rx_entry_update {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry)
    (f : RxEntryWorld → RxEntryWorld) (hf : ∀ x, (f x).entry = x.entry) (e' : Entry) :
    (rx.update e f).entry e' = if e' = e then f (rx.entry e') else rx.entry e' := by
  rw [rx_entry_map hE _ (fun x => by (try dsimp only); split; exact hf x; rfl) rfl e']
  simp only [rx_entry_entry hE, beq_iff_eq]

theorem rx_entries_update {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry)
    (f : RxEntryWorld → RxEntryWorld) (hf : ∀ x, (f x).entry = x.entry) :
    (rx.update e f).entries.map (·.entry) = Entry.all :=
  rx_entries_map hE _ (fun x => by (try dsimp only); split; exact hf x; rfl) rfl

/-! ### The world's evidence while the machine runs -/

/-- A timer's token on its way: its effect, the world's timer, its firing. -/
def RxOnWay (rx : RefreshWorld) (T : Token) : Prop :=
  (∃ ms, Effect.startTimer T ms ∈ rx.effects) ∨ T ∈ rx.timers ∨ RxMsg.timerFired T ∈ rx.inbox

/-- Every answer to request `t` of entry `e` on its way carries a version at least `v`. -/
def RxCovers (rx : RefreshWorld) (t : Token) (e : Entry) (v : Nat) : Prop :=
  ∀ v', RxMsg.answered t e v' ∈ rx.inbox → v ≤ v'

/-- What makes an owed entry's refresh come: due, a timer, a request in flight whose answer (if any) covers it, a change
push on its way, or (push-signalled) a session reset the M3 world owes. -/
def RxObliged (w : RXWorld) (s : State) (e : Entry) (v : Nat) : Prop :=
  (s.of e).due = true ∨ (s.of e).timer.isSome = true ∨ (∃ t, (s.of e).inFlight = some t ∧ RxCovers w.rx t e v) ∨
    e ∈ w.rx.pushes ∨ (e.rule.pushSignalled = true ∧ 0 < w.main.owedResets)

/-- The world's evidence while the machine runs: each request in flight has exactly one item on its way (its send,
the request, its answer or failure), every item on its way is its entry's request in flight, each timer is on its way,
each request within its lease has its lease on its way (a timer under the request's token, Part 4e), and every owed
entry is obliged. -/
structure RxOn (w : RXWorld) (s : State) : Prop where
  nodup : w.rx.flightTokens.Nodup
  fresh : ∀ t ∈ w.rx.flightTokens, t.n < s.nextToken
  sends : ∀ t e b, Effect.send t e b ∈ w.rx.effects → (s.of e).inFlight = some t
  requests : ∀ t e, (t, e) ∈ w.rx.requests → (s.of e).inFlight = some t
  answers : ∀ t e v, RxMsg.answered t e v ∈ w.rx.inbox → (s.of e).inFlight = some t
  flying : ∀ e t, (s.of e).inFlight = some t → t ∈ w.rx.flightTokens
  timers : ∀ e T, (s.of e).timer = some T → RxOnWay w.rx T
  leases : ∀ e t, (s.of e).inFlight = some t → (s.of e).expired = false → RxOnWay w.rx t
  obliged : ∀ e v, (w.rx.entry e).owed = some v → RxObliged w s e v

/-- The liveness invariant: `RxSafe`, the entries by name, pushes of push-signalled entries only, every owed and
stored version and every answer's at most the server's, an answer's at least the stored one, and `RxOn`. -/
structure RxInv (w : RXWorld) : Prop where
  safe : RxSafe w
  entries : w.rx.entries.map (·.entry) = Entry.all
  pushes : ∀ e ∈ w.rx.pushes, e.rule.pushSignalled = true
  owedLe : ∀ e o, (w.rx.entry e).owed = some o → o ≤ (w.rx.entry e).serverVersion
  storedLe : ∀ e, (w.rx.entry e).stored ≤ (w.rx.entry e).serverVersion
  answerLe : ∀ t e v, RxMsg.answered t e v ∈ w.rx.inbox →
    (w.rx.entry e).stored ≤ v ∧ v ≤ (w.rx.entry e).serverVersion
  on : ∀ s, w.rx.core = some s → RxOn w s

/-! ### A feed -/

theorem rx_flightTokens_eq (rx : RefreshWorld) : rx.flightTokens =
    rx.effects.filterMap Effect.sendToken ++ rx.requests.map (·.1) ++ rx.inbox.filterMap RxMsg.flightToken := rfl

theorem rx_mem_flight_send {rx : RefreshWorld} {t : Token} {e : Entry} {b : Bool}
    (h : Effect.send t e b ∈ rx.effects) : t ∈ rx.flightTokens := by
  rw [rx_flightTokens_eq]
  exact List.mem_append_left _ (List.mem_append_left _ (List.mem_filterMap.mpr ⟨_, h, rfl⟩))

theorem rx_mem_flight_request {rx : RefreshWorld} {t : Token} {e : Entry} (h : (t, e) ∈ rx.requests) :
    t ∈ rx.flightTokens := by
  rw [rx_flightTokens_eq]
  exact List.mem_append_left _ (List.mem_append_right _ (List.mem_map.mpr ⟨_, h, rfl⟩))

theorem rx_mem_flight_answer {rx : RefreshWorld} {t : Token} {e : Entry} {v : Nat}
    (h : RxMsg.answered t e v ∈ rx.inbox) : t ∈ rx.flightTokens := by
  rw [rx_flightTokens_eq]
  exact List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, h, rfl⟩)

theorem rx_mem_flight_failed {rx : RefreshWorld} {t : Token} (h : RxMsg.failed t ∈ rx.inbox) : t ∈ rx.flightTokens := by
  rw [rx_flightTokens_eq]
  exact List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, h, rfl⟩)

/-- The machine takes one input: the world's evidence holds afterwards, given what held before of what the input left. -/
theorem rxOn_feed {main : World} {rx0 : RefreshWorld} {s : State} (hs : s.Ok) (hc : rx0.core = some s) (x : Input)
    (hnodup : rx0.flightTokens.Nodup) (hfresh : ∀ t ∈ rx0.flightTokens, t.n < s.nextToken)
    (hsends : ∀ t e b, Effect.send t e b ∈ rx0.effects → (s.of e).inFlight = some t ∧ ¬ x.clears t)
    (hreqs : ∀ t e, (t, e) ∈ rx0.requests → (s.of e).inFlight = some t ∧ ¬ x.clears t)
    (hans : ∀ t e v, RxMsg.answered t e v ∈ rx0.inbox → (s.of e).inFlight = some t ∧ ¬ x.clears t)
    (hfly : ∀ e t, (s.of e).inFlight = some t → ¬ x.clears t → t ∈ rx0.flightTokens)
    (htimers : ∀ e T, (s.of e).timer = some T → ¬ x.fires T → RxOnWay rx0 T)
    (hleases : ∀ e t, (s.of e).inFlight = some t → (s.of e).expired = false → ¬ x.fires t → RxOnWay rx0 t)
    (hobl : ∀ e v, (rx0.entry e).owed = some v →
      (s.of e).due = true ∨ x.triggers s e ∨ (s.of e).timer.isSome = true ∨
        (∃ t, (s.of e).inFlight = some t ∧ ¬ x.clears t ∧ RxCovers rx0 t e v) ∨ x.retries s e ∨
        e ∈ rx0.pushes ∨ (e.rule.pushSignalled = true ∧ 0 < main.owedResets)) :
    RxOn { main, rx := rx0.feed x } (s.step x).state := by
  have T := step_trans hs x
  have hfeed := rx_feed_some hc x
  have hEnew : ∀ t ∈ (s.step x).effects.toList.filterMap Effect.sendToken, s.nextToken ≤ t.n := by
    intro t ht
    obtain ⟨eff, heff, hte⟩ := List.mem_filterMap.mp ht
    cases eff with
    | send t' e b => simp only [Effect.sendToken, Option.some.injEq] at hte; subst hte; exact (T.sends _ _ _ heff).1
    | startTimer _ _ => simp [Effect.sendToken] at hte
  have hflight : (rx0.feed x).flightTokens.Perm
      (rx0.flightTokens ++ (s.step x).effects.toList.filterMap Effect.sendToken) := by
    rw [hfeed, rx_flightTokens_eq, rx_flightTokens_eq]
    simp only [List.filterMap_append, List.append_assoc]
    refine List.Perm.append_left _ ?_
    exact List.perm_append_comm.trans (by simp only [List.append_assoc]; exact List.Perm.refl _)
  have hmemF : ∀ t, t ∈ (rx0.feed x).flightTokens ↔
      t ∈ rx0.flightTokens ∨ t ∈ (s.step x).effects.toList.filterMap Effect.sendToken := by
    intro t; rw [hflight.mem_iff, List.mem_append]
  have hinbox : (rx0.feed x).inbox = rx0.inbox := (rx_feed_fields _ _).2.2.2.1
  have hcov : ∀ t e v, RxCovers rx0 t e v → RxCovers (rx0.feed x) t e v := by
    intro t e v h v' hv; rw [hinbox] at hv; exact h v' hv
  -- a fresh send has no answer on its way
  have hcovNew : ∀ t e v b, Effect.send t e b ∈ (s.step x).effects.toList → RxCovers (rx0.feed x) t e v := by
    intro t e v b hb v' hv
    rw [hinbox] at hv
    have := hfresh t (rx_mem_flight_answer hv)
    have := (T.sends _ _ _ hb).1
    omega
  refine { nodup := ?_, fresh := ?_, sends := ?_, requests := ?_, answers := ?_, flying := ?_, timers := ?_,
           leases := ?_, obliged := ?_ }
  · rw [hflight.nodup_iff]
    refine List.nodup_append.mpr ⟨hnodup, T.nodup, fun a ha b hb hab => ?_⟩
    subst hab
    have := hfresh a ha; have := hEnew a hb; omega
  · intro t ht
    rcases (hmemF t).mp ht with ht | ht
    · exact Nat.lt_of_lt_of_le (hfresh t ht) T.next
    · obtain ⟨eff, heff, hte⟩ := List.mem_filterMap.mp ht
      cases eff with
      | send t' e b =>
        simp only [Effect.sendToken, Option.some.injEq] at hte; subst hte
        exact T.ok.fresh_of (T.sends _ _ _ heff).2.1
      | startTimer _ _ => simp [Effect.sendToken] at hte
  · intro t e b h
    simp only [hfeed, List.mem_append] at h
    rcases h with h | h
    · obtain ⟨h1, h2⟩ := hsends t e b h; exact T.flyOld e t h1 h2
    · exact (T.sends t e b h).2.1
  · intro t e h
    have h' : (t, e) ∈ rx0.requests := by rw [(rx_feed_fields _ _).2.2.1] at h; exact h
    obtain ⟨h1, h2⟩ := hreqs t e h'; exact T.flyOld e t h1 h2
  · intro t e v h
    rw [hinbox] at h
    obtain ⟨h1, h2⟩ := hans t e v h; exact T.flyOld e t h1 h2
  · intro e t h
    rcases T.flyNew e t h with ⟨h1, h2⟩ | ⟨b, hb⟩
    · exact (hmemF t).mpr (.inl (hfly e t h1 h2))
    · exact (hmemF t).mpr (.inr (List.mem_filterMap.mpr ⟨_, hb, rfl⟩))
  · intro e T' h
    rcases T.timerNew e T' h with ⟨h1, h2⟩ | ⟨ms, hm⟩
    · rcases htimers e T' h1 h2 with ⟨ms, hm⟩ | hm | hm
      · exact .inl ⟨ms, by rw [hfeed]; exact List.mem_append_left _ hm⟩
      · exact .inr (.inl (by rw [(rx_feed_fields _ _).2.2.2.2.1]; exact hm))
      · exact .inr (.inr (by rw [hinbox]; exact hm))
    · exact .inl ⟨ms, by rw [hfeed]; exact List.mem_append_right _ hm⟩
  · intro e t h h'
    rcases T.leaseNew e t h h' with ⟨h1, h2, h3⟩ | hm
    · rcases hleases e t h1 h2 h3 with ⟨ms, hm⟩ | hm | hm
      · exact .inl ⟨ms, by rw [hfeed]; exact List.mem_append_left _ hm⟩
      · exact .inr (.inl (by rw [(rx_feed_fields _ _).2.2.2.2.1]; exact hm))
      · exact .inr (.inr (by rw [hinbox]; exact hm))
    · exact .inl ⟨leaseMillis, by rw [hfeed]; exact List.mem_append_right _ hm⟩
  · intro e v h
    have h0 : (rx0.entry e).owed = some v := by
      have : (rx0.feed x).entry e = rx0.entry e := by unfold RefreshWorld.entry; rw [(rx_feed_fields _ _).1]
      rw [← this]; exact h
    have hpush : (rx0.feed x).pushes = rx0.pushes := (rx_feed_fields _ _).2.2.2.2.2
    have sent : ∀ t, (s.step x).state.of e = (s.step x).state.of e → ((s.step x).state.of e).inFlight = some t →
        (∃ b, Effect.send t e b ∈ (s.step x).effects.toList) → RxObliged { main, rx := rx0.feed x } (s.step x).state e v :=
      fun t _ ht ⟨b, hb⟩ => .inr (.inr (.inl ⟨t, ht, hcovNew t e v b hb⟩))
    rcases hobl e v h0 with hd | hd | ht | ⟨t, ht, hc', hcv⟩ | hr | hp | hp
    · rcases T.progress e (.inl hd) with h1 | ⟨t, h1, h2⟩
      · exact .inl h1
      · exact sent t rfl h1 h2
    · rcases T.progress e (.inr hd) with h1 | ⟨t, h1, h2⟩
      · exact .inl h1
      · exact sent t rfl h1 h2
    · rcases T.timerKeep e ht with h1 | h1 | ⟨t, h1, h2⟩
      · exact .inr (.inl h1)
      · exact .inl h1
      · exact sent t rfl h1 h2
    · exact .inr (.inr (.inl ⟨t, T.flyOld e t ht hc', hcov t e v hcv⟩))
    · exact .inr (.inl (T.tmrSet e hr))
    · exact .inr (.inr (.inr (.inl (by rw [hpush]; exact hp))))
    · exact .inr (.inr (.inr (.inr hp)))

/-! ### The M3 world's owed resets: only a drop raises them, only a delivery or a kill lowers them -/

theorem owed_feed (w : World) (i : Account.Input Unit) : (w.feed i).owedResets = w.owedResets := by
  unfold World.feed; split <;> rfl

theorem owed_extFeed (w : World) (i : Account.Input Unit) : (w.extFeed i).owedResets = w.owedResets := by
  unfold World.extFeed; split <;> rfl

theorem owed_chFeed (w : World) (i : Channels.Input Unit) : (w.chFeed i).owedResets = w.owedResets := by
  rw [Proofs.chFeed_acct]

theorem owed_fold_chFeed {α : Type} (l : List α) (f : α → World → World)
    (hf : ∀ a v, (f a v).owedResets = v.owedResets) (w : World) :
    (l.foldl (fun v a => f a v) w).owedResets = w.owedResets := by
  induction l generalizing w with
  | nil => rfl
  | cons a l ih => simp only [List.foldl_cons]; rw [ih, hf]

theorem owed_channelsStarted (w : World) : w.channelsStarted.owedResets = w.owedResets :=
  Proofs.channelsStarted_keeps (fun v : World => v.owedResets = w.owedResets) (fun _ _ h => h) rfl

theorem owed_launched (w : World) : w.launched.owedResets = w.owedResets := by
  obtain ⟨cw, h⟩ := Proofs.launched_shape w
  rw [h]; rfl

theorem owed_mutated (w : World) (m : Mutation) : (w.mutated m).owedResets = w.owedResets := by
  obtain ⟨cw, h⟩ := Proofs.mutated_shape w m
  rw [h]; rfl

theorem owed_performEffect (w : World) (e : Account.Effect Unit) : (w.performEffect e).owedResets = w.owedResets := by
  cases e
  case firstLaunchCommit t b st =>
    obtain ⟨_, _, _, _, _, h⟩ := Proofs.performEffect_firstLaunchCommit_shape w t b st
    rw [h]
  all_goals rfl

theorem owed_chPerformEffect (w : World) (e : Channels.Effect Unit) :
    (w.chPerformEffect e).owedResets = w.owedResets := by
  cases e <;> first | rfl | (simp only [World.chPerformEffect]; rw [owed_feed]) | skip

theorem owed_extPerformEffect (w : World) (e : Account.Effect Unit) :
    (w.extPerformEffect e).owedResets = w.owedResets := by
  cases e <;> first | rfl | skip

theorem owed_commitAccountReset {w w' : World} {i : Nat} (h : w.next (.commitAccountReset i) = some w') :
    w'.owedResets = w.owedResets := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  split
  · exact Proofs.fold_ite_keeps (fun v : World => v.owedResets = w.owedResets) (fun _ _ h => h) _ _ _ rfl
  · rfl

theorem owed_commitFirstLaunch {w w' : World} {i : Nat} (h : w.next (.commitFirstLaunch i) = some w') :
    w'.owedResets = w.owedResets := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  split
  · refine Proofs.fold_ite_keeps (fun v : World => v.owedResets = w.owedResets) (fun _ _ h => h) _ _ _ ?_
    split
    · rfl
    · exact Proofs.channelsStarted_keeps (fun v : World => v.owedResets = w.owedResets) (fun _ _ h => h) rfl
  · rfl

/-- Only a drop, a reset's delivery and a kill move the owed resets; nothing but a delivery and a kill lowers them. -/
theorem owedResets_next {w w' : World} {c : Choice} (h : w.next c = some w') (hk : c ≠ .kill)
    (hr : c ≠ .deliverReset) (hc : c ≠ .deliverCoveredReset) : w.owedResets ≤ w'.owedResets := by
  cases c
  case kill => exact absurd rfl hk
  case deliverReset => exact absurd rfl hr
  case deliverCoveredReset => exact absurd rfl hc
  case commitAccountReset i => exact Nat.le_of_eq (owed_commitAccountReset h).symm
  case commitFirstLaunch i => exact Nat.le_of_eq (owed_commitFirstLaunch h).symm
  case extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; exact Nat.le_refl _
    · cases h
  all_goals simp only [World.next] at h
  all_goals (repeat (split at h))
  all_goals (try simp only [Option.map_eq_some_iff, Option.some.injEq, reduceCtorEq] at h)
  all_goals (try obtain ⟨_, _, h⟩ := h)
  all_goals (try subst h)
  all_goals (try simp only [owed_feed, owed_extFeed, owed_chFeed, owed_performEffect, owed_chPerformEffect,
    owed_extPerformEffect, owed_launched, owed_mutated, Nat.le_refl, Nat.le_succ])
  all_goals (try split)
  all_goals (first | omega | exact Nat.le_refl _)


/-! ### Moves that feed nothing -/

theorem rx_mem_eraseIdx_of_ne {α : Type} {l : List α} {i : Nat} {x y : α} (h : l[i]? = some x) (hy : y ∈ l)
    (hne : y ≠ x) : y ∈ l.eraseIdx i := by
  rcases List.mem_cons.mp ((rx_eraseIdx_perm h).mem_iff.mp hy) with h | h
  · exact absurd h hne
  · exact h

theorem RxObliged.congr {w w' : RXWorld} {s : State} {e : Entry} {v : Nat} (h : RxObliged w s e v)
    (hcov : ∀ t, RxCovers w.rx t e v → RxCovers w'.rx t e v) (hp : e ∈ w.rx.pushes → e ∈ w'.rx.pushes)
    (ho : w.main.owedResets ≤ w'.main.owedResets) : RxObliged w' s e v := by
  rcases h with h | h | ⟨t, h1, h2⟩ | h | ⟨h1, h2⟩
  · exact .inl h
  · exact .inr (.inl h)
  · exact .inr (.inr (.inl ⟨t, h1, hcov t h2⟩))
  · exact .inr (.inr (.inr (.inl (hp h))))
  · exact .inr (.inr (.inr (.inr ⟨h1, Nat.lt_of_lt_of_le h2 ho⟩)))

/-- A move that leaves the machine, the entries and the pushes, and moves items on their way without losing any. -/
theorem RxOn.move {w w' : RXWorld} {s : State} (O : RxOn w s) (hperm : w'.rx.flightTokens.Perm w.rx.flightTokens)
    (hsends : ∀ t e b, Effect.send t e b ∈ w'.rx.effects → (s.of e).inFlight = some t)
    (hreqs : ∀ t e, (t, e) ∈ w'.rx.requests → (s.of e).inFlight = some t)
    (hans : ∀ t e v, RxMsg.answered t e v ∈ w'.rx.inbox → (s.of e).inFlight = some t)
    (hway : ∀ T, RxOnWay w.rx T → RxOnWay w'.rx T)
    (hobl : ∀ e v, (w'.rx.entry e).owed = some v → RxObliged w' s e v) : RxOn w' s where
  nodup := hperm.nodup_iff.mpr O.nodup
  fresh := fun t ht => O.fresh t (hperm.mem_iff.mp ht)
  sends := hsends
  requests := hreqs
  answers := hans
  flying := fun e t h => hperm.mem_iff.mpr (O.flying e t h)
  timers := fun e T h => hway T (O.timers e T h)
  leases := fun e t h h' => hway t (O.leases e t h h')
  obliged := hobl

theorem rx_perm_count {l₁ l₂ : List Token} (h : ∀ a, l₁.count a = l₂.count a) : l₁.Perm l₂ := List.perm_iff_count.mpr h

theorem rx_flight_count (rx : RefreshWorld) (a : Token) : rx.flightTokens.count a =
    (rx.effects.filterMap Effect.sendToken).count a + (rx.requests.map (·.1)).count a +
      (rx.inbox.filterMap RxMsg.flightToken).count a := by
  rw [rx_flightTokens_eq, List.count_append, List.count_append]

theorem rx_count_eraseIdx {α : Type} (f : α → Option Token) {l : List α} {i : Nat} {x : α} (h : l[i]? = some x)
    (a : Token) : (l.filterMap f).count a = (f x).toList.count a + ((l.eraseIdx i).filterMap f).count a := by
  rw [(rx_filterMap_eraseIdx f h).count_eq a, List.count_append]

theorem rx_count_map_eraseIdx {l : List (Token × Entry)} {i : Nat} {x : Token × Entry} (h : l[i]? = some x)
    (a : Token) : (l.map (·.1)).count a = [x.1].count a + ((l.eraseIdx i).map (·.1)).count a := by
  rw [((rx_eraseIdx_perm h).map (·.1)).count_eq a]; simp only [List.map_cons, List.count_cons]
  split <;> simp_all <;> omega


theorem rx_feed_core {rx0 : RefreshWorld} {s : State} (hc : rx0.core = some s) (x : Input) :
    (rx0.feed x).core = some (s.step x).state := by rw [rx_feed_some hc]

theorem rx_feed_entry (rx0 : RefreshWorld) (x : Input) (e : Entry) : (rx0.feed x).entry e = rx0.entry e := by
  unfold RefreshWorld.entry; rw [(rx_feed_fields _ _).1]

/-- What a feed's world keeps of the liveness invariant's other parts. -/
theorem rxInv_of_feed {main : World} {rx0 : RefreshWorld} {s : State} (S : RxSafe { main, rx := rx0.feed x })
    (hc : rx0.core = some s) (hE : rx0.entries.map (·.entry) = Entry.all) (hp : ∀ e ∈ rx0.pushes, e.rule.pushSignalled = true)
    (ho : ∀ e o, (rx0.entry e).owed = some o → o ≤ (rx0.entry e).serverVersion)
    (hst : ∀ e, (rx0.entry e).stored ≤ (rx0.entry e).serverVersion)
    (ha : ∀ t e v, RxMsg.answered t e v ∈ rx0.inbox → (rx0.entry e).stored ≤ v ∧ v ≤ (rx0.entry e).serverVersion)
    (hon : RxOn { main, rx := rx0.feed x } (s.step x).state) : RxInv { main, rx := rx0.feed x } where
  safe := S
  entries := by rw [(rx_feed_fields _ _).1]; exact hE
  pushes := by rw [(rx_feed_fields _ _).2.2.2.2.2]; exact hp
  owedLe := fun e o h => by simp only [rx_feed_entry] at h ⊢; exact ho e o h
  storedLe := fun e => by simp only [rx_feed_entry]; exact hst e
  answerLe := fun t e v h => by
    simp only [rx_feed_entry]; rw [(rx_feed_fields _ _).2.2.2.1] at h; exact ha t e v h
  on := fun s' h => by rw [rx_feed_core hc] at h; cases h; exact hon

/-- A feed whose input consumed no item on its way and whose world before kept them all. -/
theorem rxOn_feed_keep {main : World} {rx rx0 : RefreshWorld} {s : State} (hs : s.Ok) (O : RxOn { main, rx } s)
    (hc : rx0.core = some s) (x : Input) (hclr : ∀ t, ¬ x.clears t)
    (heff : rx0.effects = rx.effects) (hreq : rx0.requests = rx.requests) (hin : rx0.inbox = rx.inbox)
    (hti : rx0.timers = rx.timers)
    (hobl : ∀ e v, (rx0.entry e).owed = some v → x.triggers s e ∨ RxObliged { main, rx } s e v ∧
      (e ∈ rx.pushes → e ∈ rx0.pushes ∨ x.triggers s e)) :
    RxOn { main, rx := rx0.feed x } (s.step x).state := by
  have hft : rx0.flightTokens = rx.flightTokens := by rw [rx_flightTokens_eq, rx_flightTokens_eq, heff, hreq, hin]
  refine rxOn_feed hs hc x (hft ▸ O.nodup) (hft ▸ O.fresh) (fun t e b h => ⟨O.sends t e b (heff ▸ h), hclr t⟩)
    (fun t e h => ⟨O.requests t e (hreq ▸ h), hclr t⟩) (fun t e v h => ⟨O.answers t e v (hin ▸ h), hclr t⟩)
    (fun e t h _ => hft ▸ O.flying e t h) (fun e T h _ => by
      unfold RxOnWay; rw [heff, hti, hin]; exact O.timers e T h) (fun e t h h' _ => by
      unfold RxOnWay; rw [heff, hti, hin]; exact O.leases e t h h') (fun e v hv => ?_)
  rcases hobl e v hv with h | ⟨h, hp⟩
  · exact .inr (.inl h)
  · rcases h with h | h | ⟨t, h1, h2⟩ | h | h
    · exact .inl h
    · exact .inr (.inr (.inl h))
    · exact .inr (.inr (.inr (.inl ⟨t, h1, hclr t, fun v' hv' => h2 v' (hin ▸ hv')⟩)))
    · rcases hp h with h | h
      · exact .inr (.inr (.inr (.inr (.inr (.inl h)))))
      · exact .inr (.inl h)
    · exact .inr (.inr (.inr (.inr (.inr (.inr h)))))


/-- A feed of an input that consumes nothing on its way, the world before it the same but for triggered entries, a
taken push and the hold. -/
theorem RxInv.feedKeep {main : World} {rx rx0 : RefreshWorld} (I : RxInv { main, rx }) (x : Input)
    (S : RxSafe { main, rx := rx0.feed x }) (hc : rx0.core = rx.core) (heff : rx0.effects = rx.effects)
    (hreq : rx0.requests = rx.requests) (hin : rx0.inbox = rx.inbox) (hti : rx0.timers = rx.timers)
    (hE0 : rx0.entries.map (·.entry) = Entry.all) (hpush : ∀ p ∈ rx0.pushes, p ∈ rx.pushes)
    (hent : ∀ e, rx0.entry e = rx.entry e ∨
      (rx0.entry e = (rx.entry e).trigger ∧ ∀ s, rx.core = some s → x.triggers s e))
    (hclr : ∀ t, ¬ x.clears t)
    (hpushes : ∀ e s, rx.core = some s → e ∈ rx.pushes → e ∈ rx0.pushes ∨ x.triggers s e) :
    RxInv { main, rx := rx0.feed x } := by
  have hO : ∀ e o, (rx0.entry e).owed = some o → o ≤ (rx0.entry e).serverVersion := by
    intro e o ho
    rcases hent e with h | ⟨h, _⟩ <;> rw [h] at ho ⊢
    · exact I.owedLe e o ho
    · simp only [RxEntryWorld.trigger, Option.some.injEq] at ho ⊢; omega
  have hSt : ∀ e, (rx0.entry e).stored ≤ (rx0.entry e).serverVersion := by
    intro e; rcases hent e with h | ⟨h, _⟩ <;> rw [h]
    · exact I.storedLe e
    · exact I.storedLe e
  have hA : ∀ t e v, RxMsg.answered t e v ∈ rx0.inbox → (rx0.entry e).stored ≤ v ∧ v ≤ (rx0.entry e).serverVersion := by
    intro t e v hv; rw [hin] at hv
    rcases hent e with h | ⟨h, _⟩ <;> rw [h]
    · exact I.answerLe t e v hv
    · exact I.answerLe t e v hv
  rcases Option.eq_none_or_eq_some rx.core with hn | ⟨s, hs⟩
  · rw [rx_feed_none (hc.trans hn)]
    rw [rx_feed_none (hc.trans hn)] at S
    exact { safe := S, entries := hE0, pushes := fun p hp => I.pushes p (hpush p hp), owedLe := hO, storedLe := hSt,
            answerLe := hA, on := fun s h => by rw [hc, hn] at h; cases h }
  · have O := I.on s hs
    have hok : s.Ok := ((I.safe.core s hs).1).ok
    refine rxInv_of_feed S (hc.trans hs) hE0 (fun p hp => I.pushes p (hpush p hp)) hO hSt hA ?_
    refine rxOn_feed_keep hok O (hc.trans hs) x hclr heff hreq hin hti (fun e v hv => ?_)
    rcases hent e with h | ⟨_, ht⟩
    · rw [h] at hv
      exact .inr ⟨O.obliged e v hv, fun hp => hpushes e s hs hp⟩
    · exact .inl (ht s hs)

theorem rx_owe_entry {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e e' : Entry) :
    (rx.owe e).entry e' = if e' = e then (rx.entry e').trigger else rx.entry e' :=
  rx_entry_update hE e RxEntryWorld.trigger (fun _ => rfl) e'

theorem rx_owe_entries {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry) :
    (rx.owe e).entries.map (·.entry) = Entry.all := rx_entries_update hE e RxEntryWorld.trigger (fun _ => rfl)


theorem storeAt_owed {x : RxEntryWorld} {v o : Nat} (h : (x.storeAt v).owed = some o) : x.owed = some o ∧ ¬ o ≤ v := by
  unfold RxEntryWorld.storeAt at h
  simp only at h
  split at h
  · cases h
  · rename_i hn
    refine ⟨h, fun hle => hn ?_⟩
    rw [h]; simpa using hle

theorem rx_oweTimed_entry {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) {s : State}
    (hc : rx.core = some s) (T : Token) (e : Entry) :
    (rx.oweTimed T).entry e = rx.entry e ∨ ((rx.oweTimed T).entry e = (rx.entry e).trigger ∧ s.timed? T = some e) := by
  unfold RefreshWorld.oweTimed
  simp only [hc, Option.bind_some]
  split
  · rename_i e0 he0
    rw [rx_owe_entry hE e0 e]
    by_cases he : e = e0
    · subst he; rw [if_pos rfl]; exact .inr ⟨rfl, he0⟩
    · rw [if_neg he]; exact .inl rfl
  · exact .inl rfl

theorem rx_oweTimed_entries {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (T : Token) :
    (rx.oweTimed T).entries.map (·.entry) = Entry.all := by
  unfold RefreshWorld.oweTimed; split
  · exact rx_owe_entries hE _
  · exact hE

theorem rx_oweTimed_fields (rx : RefreshWorld) (T : Token) :
    (rx.oweTimed T).core = rx.core ∧ (rx.oweTimed T).effects = rx.effects ∧ (rx.oweTimed T).requests = rx.requests ∧
      (rx.oweTimed T).inbox = rx.inbox ∧ (rx.oweTimed T).timers = rx.timers ∧ (rx.oweTimed T).pushes = rx.pushes ∧
      (rx.oweTimed T).held = rx.held := by
  unfold RefreshWorld.oweTimed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- Every refresh move keeps the liveness invariant. -/
theorem RxInv.rxNext {main : World} {rx rx' : RefreshWorld} (I : RxInv { main, rx }) {c : RxChoice}
    (h : rx.next c = some rx') : RxInv { main, rx := rx' } := by
  have S' := I.safe.rxNext h
  have hE := I.entries
  have hO : ∀ e o, (rx.entry e).owed = some o → o ≤ (rx.entry e).serverVersion := I.owedLe
  have hSt : ∀ e, (rx.entry e).stored ≤ (rx.entry e).serverVersion := I.storedLe
  have hA : ∀ t e v, RxMsg.answered t e v ∈ rx.inbox → (rx.entry e).stored ≤ v ∧ v ≤ (rx.entry e).serverVersion :=
    I.answerLe
  cases c with
  | perform i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨eff, he, rfl⟩ := h
    have hmem := List.mem_of_getElem? he
    cases eff with
    | send t e b =>
      refine { safe := S', entries := hE, pushes := I.pushes, owedLe := I.owedLe, storedLe := I.storedLe,
               answerLe := I.answerLe, on := fun s hs => ?_ }
      have O := I.on s hs
      refine O.move ?_ ?_ ?_ (fun t' e' v h => O.answers t' e' v h) ?_ ?_
      · refine rx_perm_count fun a => ?_
        have h1 := rx_count_eraseIdx Effect.sendToken he a
        simp only [rx_flight_count, RefreshWorld.performEffect, List.map_append, List.count_append, h1,
          Effect.sendToken, Option.toList, List.map_cons, List.map_nil]
        omega
      · intro t' e' b' h'
        exact O.sends t' e' b' (rx_mem_eraseIdx h')
      · intro t' e' h'
        simp only [RefreshWorld.performEffect, List.mem_append, List.mem_singleton] at h'
        rcases h' with h' | h'
        · exact O.requests t' e' h'
        · simp only [Prod.mk.injEq] at h'; obtain ⟨rfl, rfl⟩ := h'; exact O.sends t' e' b hmem
      · intro T hw
        rcases hw with ⟨ms, hm⟩ | hm | hm
        · exact .inl ⟨ms, rx_mem_eraseIdx_of_ne he hm (by intro h; cases h)⟩
        · exact .inr (.inl hm)
        · exact .inr (.inr hm)
      · intro e' v hv
        exact (O.obliged e' v hv).congr (fun t h => h) id (Nat.le_refl _)
    | startTimer T ms =>
      refine { safe := S', entries := hE, pushes := I.pushes, owedLe := I.owedLe, storedLe := I.storedLe,
               answerLe := I.answerLe, on := fun s hs => ?_ }
      have O := I.on s hs
      refine O.move ?_ ?_ (fun t' e' h => O.requests t' e' h) (fun t' e' v h => O.answers t' e' v h) ?_ ?_
      · refine rx_perm_count fun a => ?_
        have h1 := rx_count_eraseIdx Effect.sendToken he a
        simp only [rx_flight_count, RefreshWorld.performEffect, h1, Effect.sendToken, Option.toList]
        simp
      · intro t' e' b' h'
        exact O.sends t' e' b' (rx_mem_eraseIdx h')
      · intro T' hw
        rcases hw with ⟨ms', hm⟩ | hm | hm
        · by_cases hT : T' = T
          · subst hT; exact .inr (.inl (List.mem_append_right _ (List.mem_singleton_self _)))
          · exact .inl ⟨ms', rx_mem_eraseIdx_of_ne he hm (by intro h; cases h; exact hT rfl)⟩
        · exact .inr (.inl (List.mem_append_left _ hm))
        · exact .inr (.inr hm)
      · intro e' v hv
        exact (O.obliged e' v hv).congr (fun t h => h) id (Nat.le_refl _)
  | answer i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, e⟩, hr, rfl⟩ := h
    have hmem := List.mem_of_getElem? hr
    have hentry : ∀ e', ({ rx with requests := rx.requests.eraseIdx i } : RefreshWorld).entry e' = rx.entry e' :=
      fun _ => rfl
    refine { safe := S', entries := hE, pushes := I.pushes, owedLe := I.owedLe, storedLe := I.storedLe,
             answerLe := ?_, on := fun s hs => ?_ }
    · intro t' e' v h'
      simp only [RefreshWorld.answerRequest, List.mem_append, List.mem_singleton] at h'
      rcases h' with h' | h'
      · exact I.answerLe t' e' v h'
      · simp only [RxMsg.answered.injEq] at h'; obtain ⟨rfl, rfl, rfl⟩ := h'
        exact ⟨I.storedLe e', Nat.le_refl _⟩
    · have O := I.on s hs
      refine O.move ?_ (fun t' e' b h => O.sends t' e' b h) (fun t' e' h => O.requests t' e' (rx_mem_eraseIdx h)) ?_
        ?_ ?_
      · refine rx_perm_count fun a => ?_
        have h1 := rx_count_map_eraseIdx hr a
        simp only [rx_flight_count, RefreshWorld.answerRequest, List.filterMap_append, List.count_append, h1,
          RxMsg.flightToken, List.filterMap_cons, List.filterMap_nil]
        omega
      · intro t' e' v h'
        simp only [RefreshWorld.answerRequest, List.mem_append, List.mem_singleton] at h'
        rcases h' with h' | h'
        · exact O.answers t' e' v h'
        · simp only [RxMsg.answered.injEq] at h'; obtain ⟨rfl, rfl, rfl⟩ := h'; exact O.requests t' e' hmem
      · intro T hw
        rcases hw with hm | hm | hm
        · exact .inl hm
        · exact .inr (.inl hm)
        · exact .inr (.inr (List.mem_append_left _ hm))
      · intro e' v hv
        refine (O.obliged e' v hv).congr (fun t' hc v' hv' => ?_) id (Nat.le_refl _)
        simp only [RefreshWorld.answerRequest, List.mem_append, List.mem_singleton] at hv'
        rcases hv' with hv' | hv'
        · exact hc v' hv'
        · simp only [RxMsg.answered.injEq] at hv'; obtain ⟨rfl, rfl, rfl⟩ := hv'
          exact I.owedLe e' v hv
  | fail i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, e⟩, hr, rfl⟩ := h
    refine { safe := S', entries := hE, pushes := I.pushes, owedLe := I.owedLe, storedLe := I.storedLe,
             answerLe := ?_, on := fun s hs => ?_ }
    · intro t' e' v h'
      simp only [List.mem_append, List.mem_singleton] at h'
      rcases h' with h' | h'
      · exact I.answerLe t' e' v h'
      · cases h'
    · have O := I.on s hs
      refine O.move ?_ (fun t' e' b h => O.sends t' e' b h) (fun t' e' h => O.requests t' e' (rx_mem_eraseIdx h)) ?_
        ?_ ?_
      · refine rx_perm_count fun a => ?_
        have h1 := rx_count_map_eraseIdx hr a
        simp only [rx_flight_count, List.filterMap_append, List.count_append, h1, RxMsg.flightToken,
          List.filterMap_cons, List.filterMap_nil]
        omega
      · intro t' e' v h'
        simp only [List.mem_append, List.mem_singleton] at h'
        rcases h' with h' | h'
        · exact O.answers t' e' v h'
        · cases h'
      · intro T hw
        rcases hw with hm | hm | hm
        · exact .inl hm
        · exact .inr (.inl hm)
        · exact .inr (.inr (List.mem_append_left _ hm))
      · intro e' v hv
        refine (O.obliged e' v hv).congr (fun t' hc v' hv' => ?_) id (Nat.le_refl _)
        simp only [List.mem_append, List.mem_singleton] at hv'
        rcases hv' with hv' | hv'
        · exact hc v' hv'
        · cases hv'
  | fire i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨T, hT, rfl⟩ := h
    refine { safe := S', entries := hE, pushes := I.pushes, owedLe := I.owedLe, storedLe := I.storedLe,
             answerLe := ?_, on := fun s hs => ?_ }
    · intro t' e' v h'
      simp only [List.mem_append, List.mem_singleton] at h'
      rcases h' with h' | h'
      · exact I.answerLe t' e' v h'
      · cases h'
    · have O := I.on s hs
      refine O.move ?_ (fun t' e' b h => O.sends t' e' b h) (fun t' e' h => O.requests t' e' h) ?_ ?_ ?_
      · refine rx_perm_count fun a => ?_
        simp [rx_flight_count, List.filterMap_append, List.count_append, List.filterMap_cons, RxMsg.flightToken]
      · intro t' e' v h'
        simp only [List.mem_append, List.mem_singleton] at h'
        rcases h' with h' | h'
        · exact O.answers t' e' v h'
        · cases h'
      · intro T' hw
        rcases hw with hm | hm | hm
        · exact .inl hm
        · by_cases hT' : T' = T
          · subst hT'; exact .inr (.inr (List.mem_append_right _ (List.mem_singleton_self _)))
          · exact .inr (.inl (rx_mem_eraseIdx_of_ne hT hm hT'))
        · exact .inr (.inr (List.mem_append_left _ hm))
      · intro e' v hv
        refine (O.obliged e' v hv).congr (fun t' hc v' hv' => ?_) id (Nat.le_refl _)
        simp only [List.mem_append, List.mem_singleton] at hv'
        rcases hv' with hv' | hv'
        · exact hc v' hv'
        · cases hv'
  | serverChange e sig =>
    simp only [RefreshWorld.next] at h
    have hraise : ∀ e', (rx.raise e).entry e' =
        if e' = e then { rx.entry e' with serverVersion := (rx.entry e').serverVersion + 1 } else rx.entry e' :=
      rx_entry_update hE e (fun x => { x with serverVersion := x.serverVersion + 1 }) (fun _ => rfl)
    have hEr : (rx.raise e).entries.map (·.entry) = Entry.all :=
      rx_entries_update hE e (fun x => { x with serverVersion := x.serverVersion + 1 }) (fun _ => rfl)
    -- the moves keep everything on its way; the pushes only grow
    have keepOn : ∀ rx' : RefreshWorld, rx'.core = rx.core → rx'.effects = rx.effects → rx'.requests = rx.requests →
        rx'.inbox = rx.inbox → rx'.timers = rx.timers → (∀ p ∈ rx.pushes, p ∈ rx'.pushes) →
        (∀ e' v, (rx'.entry e').owed = some v → (rx.entry e').owed = some v ∨ e' ∈ rx'.pushes) →
        ∀ s, rx'.core = some s → RxOn { main, rx := rx' } s := by
      intro rx' hc he hr hi ht hp ho s hs
      have O := I.on s (hc ▸ hs)
      have hft : rx'.flightTokens = rx.flightTokens := by rw [rx_flightTokens_eq, rx_flightTokens_eq, he, hr, hi]
      refine O.move (by rw [hft]) (fun t e b h => O.sends t e b (he ▸ h)) (fun t e h => O.requests t e (hr ▸ h))
        (fun t e v h => O.answers t e v (hi ▸ h)) (fun T hw => by unfold RxOnWay at hw ⊢; rw [he, ht, hi]; exact hw)
        (fun e' v hv => ?_)
      rcases ho e' v hv with h | h
      · exact (O.obliged e' v h).congr (fun t hc v' hv' => hc v' (hi ▸ hv')) (hp e') (Nat.le_refl _)
      · exact .inr (.inr (.inr (.inl h)))
    split at h
    · rename_i hsig
      simp only [Bool.and_eq_true] at hsig
      simp only [Option.some.injEq] at h; subst h
      have hEs : ({ rx.raise e with pushes := (rx.raise e).pushes ++ [e] } : RefreshWorld).entries.map (·.entry) =
          Entry.all := hEr
      have hent : ∀ e', ((rx.raise e).signal e).entry e' =
          if e' = e then RxEntryWorld.trigger { rx.entry e with serverVersion := (rx.entry e).serverVersion + 1 }
          else rx.entry e' := by
        intro e'
        unfold RefreshWorld.signal RefreshWorld.owe
        rw [rx_entry_update hEs e RxEntryWorld.trigger (fun _ => rfl) e']
        have h2 : ({ rx.raise e with pushes := (rx.raise e).pushes ++ [e] } : RefreshWorld).entry e' =
            (rx.raise e).entry e' := rfl
        rw [h2, hraise]
        by_cases he' : e' = e
        · subst he'; simp
        · simp [he']
      have hpush : ((rx.raise e).signal e).pushes = rx.pushes ++ [e] := rfl
      refine { safe := S', entries := rx_entries_update hEs e _ (fun _ => rfl), pushes := ?_, owedLe := ?_,
               storedLe := ?_, answerLe := ?_, on := ?_ }
      · intro p hp
        simp only [hpush, List.mem_append, List.mem_singleton] at hp
        rcases hp with hp | rfl
        · exact I.pushes p hp
        · exact hsig.2
      · intro e' o ho
        simp only at ho ⊢
        by_cases he' : e' = e
        · subst he'; simp only [hent, ite_true, RxEntryWorld.trigger, Option.some.injEq] at ho ⊢; omega
        · simp only [hent, he', ite_false] at ho ⊢; exact hO e' o ho
      · intro e'
        simp only
        by_cases he' : e' = e
        · subst he'; simp only [hent, ite_true, RxEntryWorld.trigger]; have := hSt e'; omega
        · simp only [hent, he', ite_false]; exact hSt e'
      · intro t e' v hv
        simp only
        by_cases he' : e' = e
        · subst he'; simp only [hent, ite_true, RxEntryWorld.trigger]; have := hA t e' v hv; omega
        · simp only [hent, he', ite_false]; exact hA t e' v hv
      · refine keepOn _ rfl rfl rfl rfl rfl (fun p hp => ?_) (fun e' v hv => ?_)
        · rw [hpush]; exact List.mem_append_left _ hp
        · rw [hent] at hv
          split at hv
          · rename_i heq; subst heq
            exact .inr (by rw [hpush]; exact List.mem_append_right _ (List.mem_singleton_self _))
          · exact .inl hv
    · simp only [Option.some.injEq] at h; subst h
      refine { safe := S', entries := hEr, pushes := I.pushes, owedLe := ?_, storedLe := ?_, answerLe := ?_, on := ?_ }
      · intro e' o ho
        simp only at ho ⊢
        by_cases he' : e' = e
        · subst he'; simp only [hraise, ite_true] at ho ⊢; have := hO e' o ho; omega
        · simp only [hraise, he', ite_false] at ho ⊢; exact hO e' o ho
      · intro e'
        simp only
        by_cases he' : e' = e
        · subst he'; simp only [hraise, ite_true]; have := hSt e'; omega
        · simp only [hraise, he', ite_false]; exact hSt e'
      · intro t e' v hv
        simp only
        by_cases he' : e' = e
        · subst he'; simp only [hraise, ite_true]; have := hA t e' v hv; omega
        · simp only [hraise, he', ite_false]; exact hA t e' v hv
      · refine keepOn _ rfl rfl rfl rfl rfl (fun p hp => hp) (fun e' v hv => ?_)
        rw [hraise] at hv
        split at hv
        · exact .inl hv
        · exact .inl hv
  | deliver i =>
    simp only [RefreshWorld.next] at h
    split at h
    · rename_i hsome
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
      have O := I.on s hs
      have hok : s.Ok := ((I.safe.core s hs).1).ok
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨m, hm, rfl⟩ := h
      have hmem := List.mem_of_getElem? hm
      have hcount := rx_count_eraseIdx RxMsg.flightToken hm
      -- the world with the item taken
      have hEI : ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).entries.map (·.entry) = Entry.all := hE
      have hwayI : ∀ T', RxOnWay rx T' → RxMsg.timerFired T' ≠ m → RxOnWay { rx with inbox := rx.inbox.eraseIdx i } T' := by
        intro T' hw hne
        rcases hw with hw | hw | hw
        · exact .inl hw
        · exact .inr (.inl hw)
        · exact .inr (.inr (rx_mem_eraseIdx_of_ne hm hw hne))
      cases m with
      | answered t e v =>
        have htok : (s.of e).inFlight = some t := O.answers t e v hmem
        have hperm : rx.flightTokens.Perm (t :: ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens) := by
          refine rx_perm_count fun a => ?_
          have := hcount a
          simp only [rx_flight_count, RxMsg.flightToken, Option.toList, List.count_cons, List.count_nil] at this ⊢
          omega
        have hnd := hperm.nodup_iff.mp O.nodup
        have hnotin : t ∉ ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens := (List.nodup_cons.mp hnd).1
        have hent := rx_entry_update hEI e (fun x => x.storeAt v) (fun _ => rfl)
        have hc0 : (({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).update e (·.storeAt v)).core = some s := hs
        have hft0 : (({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).update e (·.storeAt v)).flightTokens =
            ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens := rfl
        have hne : ∀ t', t' ∈ ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens →
            ¬ (Input.answered t (rxExecutorNext e)).clears t' := by
          intro t' ht' hc'; simp only [Input.clears] at hc'; subst hc'; exact hnotin ht'
        -- no other answer of `e` is on its way
        have hother : ∀ t' v', RxMsg.answered t' e v' ∈ rx.inbox.eraseIdx i → False := by
          intro t' v' hv'
          have h1 := O.answers t' e v' (rx_mem_eraseIdx hv')
          rw [htok] at h1; cases h1
          exact hnotin (rx_mem_flight_answer (rx := { rx with inbox := rx.inbox.eraseIdx i }) hv')
        refine rxInv_of_feed S' hc0 (rx_entries_update hEI e _ (fun _ => rfl)) I.pushes ?_ ?_ ?_ ?_
        · intro e' o ho
          rw [hent] at ho ⊢
          split at ho
          · rename_i heq; subst heq; simp only [ite_true]
            exact hO e' o (storeAt_owed ho).1
          · rename_i hne'; simp only [hne', ite_false]; exact hO e' o ho
        · intro e'
          rw [hent]; split
          · rename_i heq; subst heq; exact (hA t e' v hmem).2
          · exact hSt e'
        · intro t' e' v' hv'
          rw [hent]; split
          · rename_i heq; subst heq; exact (hother t' v' hv').elim
          · exact hA t' e' v' (rx_mem_eraseIdx hv')
        · refine rxOn_feed hok hc0 _ (hft0 ▸ hnd.of_cons) (fun t' h' => O.fresh t' (hperm.mem_iff.mpr (.tail _ h')))
            (fun t' e' b h' => ⟨O.sends t' e' b h', hne t' (rx_mem_flight_send h')⟩)
            (fun t' e' h' => ⟨O.requests t' e' h', hne t' (rx_mem_flight_request h')⟩)
            (fun t' e' v' h' => ⟨O.answers t' e' v' (rx_mem_eraseIdx h'), hne t' (rx_mem_flight_answer
              (rx := { rx with inbox := rx.inbox.eraseIdx i }) h')⟩)
            (fun e' t' h' hc' => ?_) (fun e' T' h' _ => hwayI T' (O.timers e' T' h') (by intro h; cases h))
            (fun e' t' h' h'' _ => hwayI t' (O.leases e' t' h' h'') (by intro h; cases h))
            (fun e' v' hv' => ?_)
          · have := hperm.mem_iff.mp (O.flying e' t' h')
            rcases List.mem_cons.mp this with h1 | h1
            · subst h1; exact absurd rfl hc'
            · exact h1
          · rw [hent] at hv'
            split at hv'
            · rename_i heq; subst heq
              obtain ⟨hv0, hlt⟩ := storeAt_owed hv'
              rcases O.obliged e' v' hv0 with h1 | h1 | ⟨t'', h1, h2⟩ | h1 | h1
              · exact .inl h1
              · exact .inr (.inr (.inl h1))
              · rw [htok] at h1; cases h1; exact absurd (h2 v hmem) hlt
              · exact .inr (.inr (.inr (.inr (.inr (.inl h1)))))
              · exact .inr (.inr (.inr (.inr (.inr (.inr h1)))))
            · rename_i hne'
              rcases O.obliged e' v' hv' with h1 | h1 | ⟨t'', h1, h2⟩ | h1 | h1
              · exact .inl h1
              · exact .inr (.inr (.inl h1))
              · refine .inr (.inr (.inr (.inl ⟨t'', h1, fun hc' => ?_, fun v'' h'' => h2 v'' (rx_mem_eraseIdx h'')⟩)))
                simp only [Input.clears] at hc'; subst hc'
                exact hne' (hok.inFlight_inj h1 htok)
              · exact .inr (.inr (.inr (.inr (.inr (.inl h1)))))
              · exact .inr (.inr (.inr (.inr (.inr (.inr h1)))))
      | failed t =>
        have hperm : rx.flightTokens.Perm (t :: ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens) := by
          refine rx_perm_count fun a => ?_
          have := hcount a
          simp only [rx_flight_count, RxMsg.flightToken, Option.toList, List.count_cons, List.count_nil] at this ⊢
          omega
        have hnd := hperm.nodup_iff.mp O.nodup
        have hnotin : t ∉ ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens := (List.nodup_cons.mp hnd).1
        have hc0 : ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).core = some s := hs
        have hne : ∀ t', t' ∈ ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens →
            ¬ (Input.failed t).clears t' := by
          intro t' ht' hc'; simp only [Input.clears] at hc'; subst hc'; exact hnotin ht'
        refine rxInv_of_feed S' hc0 hEI I.pushes hO hSt (fun t' e' v' h' => hA t' e' v' (rx_mem_eraseIdx h')) ?_
        refine rxOn_feed hok hc0 _ hnd.of_cons (fun t' h' => O.fresh t' (hperm.mem_iff.mpr (.tail _ h')))
          (fun t' e' b h' => ⟨O.sends t' e' b h', hne t' (rx_mem_flight_send h')⟩)
          (fun t' e' h' => ⟨O.requests t' e' h', hne t' (rx_mem_flight_request h')⟩)
          (fun t' e' v' h' => ⟨O.answers t' e' v' (rx_mem_eraseIdx h'), hne t' (rx_mem_flight_answer
            (rx := { rx with inbox := rx.inbox.eraseIdx i }) h')⟩)
          (fun e' t' h' hc' => ?_) (fun e' T' h' _ => hwayI T' (O.timers e' T' h') (by intro h; cases h))
          (fun e' t' h' h'' _ => hwayI t' (O.leases e' t' h' h'') (by intro h; cases h))
          (fun e' v' hv' => ?_)
        · have := hperm.mem_iff.mp (O.flying e' t' h')
          rcases List.mem_cons.mp this with h1 | h1
          · subst h1; exact absurd rfl hc'
          · exact h1
        · rcases O.obliged e' v' hv' with h1 | h1 | ⟨t'', h1, h2⟩ | h1 | h1
          · exact .inl h1
          · exact .inr (.inr (.inl h1))
          · by_cases ht : t'' = t
            · subst ht; exact .inr (.inr (.inr (.inr (.inl ((hok.running?_iff t'' e').mpr h1)))))
            · exact .inr (.inr (.inr (.inl ⟨t'', h1, fun hc' => ht hc', fun v'' h'' => h2 v'' (rx_mem_eraseIdx h'')⟩)))
          · exact .inr (.inr (.inr (.inr (.inr (.inl h1)))))
          · exact .inr (.inr (.inr (.inr (.inr (.inr h1)))))
      | timerFired T =>
        have hperm : rx.flightTokens.Perm ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens := by
          refine rx_perm_count fun a => ?_
          have := hcount a
          simp only [rx_flight_count, RxMsg.flightToken, Option.toList, List.count_nil] at this ⊢
          omega
        have hcI : ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).core = some s := hs
        obtain ⟨hf1, hf2, hf3, hf4, hf5, hf6, _⟩ := rx_oweTimed_fields ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld) T
        have hc0 : (({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).oweTimed T).core = some s := hf1.trans hcI
        have hft0 : (({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).oweTimed T).flightTokens =
            ({ rx with inbox := rx.inbox.eraseIdx i } : RefreshWorld).flightTokens := by
          rw [rx_flightTokens_eq, rx_flightTokens_eq, hf2, hf3, hf4]
        have hentT := rx_oweTimed_entry hEI hcI T
        refine rxInv_of_feed S' hc0 (rx_oweTimed_entries hEI T) (by rw [hf6]; exact I.pushes) ?_ ?_ ?_ ?_
        · intro e' o ho
          rcases hentT e' with h1 | ⟨h1, _⟩ <;> rw [h1] at ho ⊢
          · exact hO e' o ho
          · simp only [RxEntryWorld.trigger, Option.some.injEq] at ho ⊢; omega
        · intro e'
          rcases hentT e' with h1 | ⟨h1, _⟩ <;> rw [h1]
          · exact hSt e'
          · exact hSt e'
        · intro t' e' v' hv'
          rw [hf4] at hv'
          rcases hentT e' with h1 | ⟨h1, _⟩ <;> rw [h1]
          · exact hA t' e' v' (rx_mem_eraseIdx hv')
          · exact hA t' e' v' (rx_mem_eraseIdx hv')
        · refine rxOn_feed hok hc0 _ (by rw [hft0]; exact hperm.nodup_iff.mp O.nodup)
            (fun t' h' => O.fresh t' (hperm.mem_iff.mpr (hft0 ▸ h')))
            (fun t' e' b h' => ⟨O.sends t' e' b (hf2 ▸ h'), fun h => h.elim⟩)
            (fun t' e' h' => ⟨O.requests t' e' (hf3 ▸ h'), fun h => h.elim⟩)
            (fun t' e' v' h' => ⟨O.answers t' e' v' (rx_mem_eraseIdx (hf4 ▸ h')), fun h => h.elim⟩)
            (fun e' t' h' _ => hft0 ▸ hperm.mem_iff.mp (O.flying e' t' h'))
            (fun e' T' h' hT' => ?_) (fun e' t' h' h'' hT' => ?_) (fun e' v' hv' => ?_)
          · have hw := hwayI T' (O.timers e' T' h') (by
              intro h; simp only [RxMsg.timerFired.injEq] at h; subst h; exact hT' rfl)
            unfold RxOnWay at hw ⊢; rw [hf2, hf5, hf4]; exact hw
          · have hw := hwayI t' (O.leases e' t' h' h'') (by
              intro h; simp only [RxMsg.timerFired.injEq] at h; subst h; exact hT' rfl)
            unfold RxOnWay at hw ⊢; rw [hf2, hf5, hf4]; exact hw
          · rcases hentT e' with h1 | ⟨h1, h2⟩
            · rw [h1] at hv'
              rcases O.obliged e' v' hv' with h3 | h3 | ⟨t'', h3, h4⟩ | h3 | h3
              · exact .inl h3
              · exact .inr (.inr (.inl h3))
              · exact .inr (.inr (.inr (.inl ⟨t'', h3, fun h => h.elim, fun v'' h'' => h4 v''
                  (rx_mem_eraseIdx (hf4 ▸ h''))⟩)))
              · exact .inr (.inr (.inr (.inr (.inr (.inl (by rw [hf6]; exact h3))))))
              · exact .inr (.inr (.inr (.inr (.inr (.inr h3)))))
            · exact .inr (.inl h2)
    · cases h
  | deliverPush i =>
    simp only [RefreshWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨e, he, rfl⟩ := h
      have hE' : ({ rx with pushes := rx.pushes.eraseIdx i } : RefreshWorld).entries.map (·.entry) = Entry.all := hE
      refine I.feedKeep (.due e) S' rfl rfl rfl rfl rfl (rx_owe_entries hE' e)
        (fun p hp => rx_mem_eraseIdx hp) (fun e' => ?_) (fun t h => h.elim) (fun e' s _ hp => ?_)
      · rw [rx_owe_entry hE' e e']
        by_cases he' : e' = e
        · subst he'; exact .inr ⟨by simp only [ite_true]; rfl, fun _ _ => rfl⟩
        · exact .inl (by simp only [he', ite_false]; rfl)
      · by_cases he' : e' = e
        · exact .inr he'
        · exact .inl (rx_mem_eraseIdx_of_ne he hp he')
    · cases h
  | hold =>
    simp only [RefreshWorld.next] at h
    split at h
    · cases h
    · simp only [Option.some.injEq] at h; subst h
      exact I.feedKeep (.held true) S' rfl rfl rfl rfl rfl hE (fun p hp => hp) (fun e => .inl rfl)
        (fun t h => h.elim) (fun e s _ hp => .inl hp)
  | release =>
    simp only [RefreshWorld.next, Option.some.injEq] at h; subst h
    exact I.feedKeep (.held false) S' rfl rfl rfl rfl rfl hE (fun p hp => hp) (fun e => .inl rfl)
      (fun t h => h.elim) (fun e s _ hp => .inl hp)
  | refreshRequested e =>
    simp only [RefreshWorld.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      refine I.feedKeep (.due e) S' rfl rfl rfl rfl rfl (rx_owe_entries hE e) (fun p hp => hp) (fun e' => ?_)
        (fun t h => h.elim) (fun e' s _ hp => .inl hp)
      rw [rx_owe_entry hE e e']
      by_cases he' : e' = e
      · subst he'; exact .inr ⟨by simp, fun _ _ => rfl⟩
      · exact .inl (by simp [he'])
    · cases h

/-! ### The M3 world's moves -/

theorem RxOn.mono_main {main main' : World} {rx : RefreshWorld} {s : State} (O : RxOn { main, rx } s)
    (h : main.owedResets ≤ main'.owedResets) : RxOn { main := main', rx } s :=
  O.move (w' := { main := main', rx }) (List.Perm.refl _) O.sends O.requests O.answers (fun _ hw => hw)
    (fun e v hv => (O.obliged e v hv).congr (fun _ hc => hc) id h)

theorem initial_of (e : Entry) : (Refresh.initial : State).of e = { entry := e } := by
  cases e <;> rfl

/-- The machine starts where none ran, every entry triggered. -/
theorem RxInv.launchedOf {main main' : World} {rx : RefreshWorld} (I : RxInv { main, rx })
    (S : RxSafe { main := main', rx := rx.launched }) (hn : rx.core = none) : RxInv { main := main', rx := rx.launched } := by
  obtain ⟨h1, h2, h3, h4⟩ := I.safe.off hn
  have hE := I.entries
  have hc0 : ({ rx with core := some Refresh.initial, entries := rx.entries.map RxEntryWorld.trigger } : RefreshWorld).core
      = some Refresh.initial := rfl
  have hent : ∀ e, ({ rx with core := some Refresh.initial, entries := rx.entries.map RxEntryWorld.trigger } :
      RefreshWorld).entry e = (rx.entry e).trigger := rx_entry_map hE RxEntryWorld.trigger (fun _ => rfl) rfl
  have hft : ({ rx with core := some Refresh.initial, entries := rx.entries.map RxEntryWorld.trigger } :
      RefreshWorld).flightTokens = [] := by
    rw [rx_flightTokens_eq]; simp only; rw [h1, h2, h3]; rfl
  unfold RefreshWorld.launched at S ⊢
  refine rxInv_of_feed S hc0 (rx_entries_map hE RxEntryWorld.trigger (fun _ => rfl) rfl) I.pushes ?_ ?_ ?_ ?_
  · intro e o ho; rw [hent] at ho ⊢; simp only [RxEntryWorld.trigger, Option.some.injEq] at ho ⊢; omega
  · intro e; rw [hent]; exact I.storedLe e
  · intro t e v hv; simp only at hv; rw [h3] at hv; cases hv
  · refine rxOn_feed ok_initial hc0 _ (by rw [hft]; exact List.nodup_nil) (by rw [hft]; intro t h; cases h)
      (fun t e b h => by simp only at h; rw [h1] at h; cases h) (fun t e h => by simp only at h; rw [h2] at h; cases h)
      (fun t e v h => by simp only at h; rw [h3] at h; cases h) (fun e t h _ => by rw [initial_of] at h; cases h)
      (fun e T h _ => by rw [initial_of] at h; cases h) (fun e t h _ _ => by rw [initial_of] at h; cases h)
      (fun e v _ => .inr (.inl trivial))

/-- Every M3 step keeps the liveness invariant, the refresh world following it. -/
theorem RxInv.mainNext {main : World} {rx : RefreshWorld} (I : RxInv { main, rx }) (inv : Proofs.Inv main)
    {c : Choice} {m : World} (hm : main.next c = some m) : RxInv { main := m, rx := rx.afterMain main c } := by
  have S' := I.safe.mainNext inv hm
  have hE := I.entries
  have same : rx.afterMain main c = rx → main.owedResets ≤ m.owedResets → RxInv { main := m, rx := rx.afterMain main c } := by
    intro h ho
    rw [h] at S' ⊢
    exact { safe := S', entries := hE, pushes := I.pushes, owedLe := I.owedLe, storedLe := I.storedLe,
            answerLe := I.answerLe, on := fun s hs => (I.on s hs).mono_main ho }
  by_cases hk : c = .kill
  · subst hk
    simp only [RefreshWorld.afterMain] at S' ⊢
    exact { safe := S', entries := hE, pushes := (by intro p hp; cases hp), owedLe := I.owedLe, storedLe := I.storedLe,
            answerLe := (by intro t e v hv; cases hv), on := (by intro s hs; cases hs) }
  by_cases hl : c = .launch
  · subst hl
    simp only [World.next] at hm
    split at hm
    · rename_i hnone
      have hcn : rx.core = none := by
        have := I.safe.link; simp only at this; rw [Option.isNone_iff_eq_none.mp hnone] at this; simpa using this
      by_cases hst : main.store.state.isSome = true
      · simp only [RefreshWorld.afterMain, hst, ite_true] at S' ⊢
        exact I.launchedOf S' hcn
      · refine same (by simp [RefreshWorld.afterMain, hst]) ?_
        simp only [Option.some.injEq] at hm; subst hm; rw [owed_launched]; exact Nat.le_refl _
    · cases hm
  by_cases hf : ∃ i, c = .commitFirstLaunch i
  · obtain ⟨i, rfl⟩ := hf
    obtain ⟨hx, _, _⟩ := commitFirstLaunch_state hm
    by_cases hn : main.store.state = none
    · have hcn : rx.core = none := by have := I.safe.link; simp only at this; rw [hn] at this; simpa using this
      simp only [RefreshWorld.afterMain, hx, hn, Option.isNone_none, Bool.and_self, ite_true] at S' ⊢
      exact I.launchedOf S' hcn
    · exact same (by simp [RefreshWorld.afterMain, hn]) (Nat.le_of_eq (owed_commitFirstLaunch hm).symm)
  by_cases hrs : c = .deliverReset ∨ c = .deliverCoveredReset
  · -- a session reset's delivery: every push-signalled entry triggered
    have h : rx.afterMain main c = rx.sessionReset := by rcases hrs with rfl | rfl <;> rfl
    rw [h] at S' ⊢
    unfold RefreshWorld.sessionReset at S' ⊢
    have hent : ∀ e, ({ rx with entries := rx.entries.map fun x => if x.entry.rule.pushSignalled then x.trigger else x } :
        RefreshWorld).entry e = if e.rule.pushSignalled then (rx.entry e).trigger else rx.entry e := by
      intro e
      rw [rx_entry_map hE _ (fun x => by (try dsimp only); split <;> rfl) rfl e, rx_entry_entry hE]
    have hE0 := rx_entries_map hE (fun x => if x.entry.rule.pushSignalled then x.trigger else x)
      (fun x => by (try dsimp only); split <;> rfl) (rx' := { rx with entries := rx.entries.map fun x =>
        if x.entry.rule.pushSignalled then x.trigger else x }) rfl
    have hO : ∀ e o, (({ rx with entries := rx.entries.map fun x => if x.entry.rule.pushSignalled then x.trigger else x } :
        RefreshWorld).entry e).owed = some o → o ≤ (({ rx with entries := rx.entries.map fun x =>
          if x.entry.rule.pushSignalled then x.trigger else x } : RefreshWorld).entry e).serverVersion := by
      intro e o ho; rw [hent] at ho ⊢; split at ho
      · simp only [RxEntryWorld.trigger, Option.some.injEq] at ho; rename_i hp; simp only [hp, ite_true, RxEntryWorld.trigger]
        omega
      · rename_i hp; simp only [hp, Bool.false_eq_true, ite_false]; exact I.owedLe e o ho
    have hSt : ∀ e, (({ rx with entries := rx.entries.map fun x => if x.entry.rule.pushSignalled then x.trigger else x } :
        RefreshWorld).entry e).stored ≤ (({ rx with entries := rx.entries.map fun x =>
          if x.entry.rule.pushSignalled then x.trigger else x } : RefreshWorld).entry e).serverVersion := by
      intro e; rw [hent]; split
      · exact I.storedLe e
      · exact I.storedLe e
    have hA : ∀ t e v, RxMsg.answered t e v ∈ rx.inbox → (({ rx with entries := rx.entries.map fun x =>
        if x.entry.rule.pushSignalled then x.trigger else x } : RefreshWorld).entry e).stored ≤ v ∧
        v ≤ (({ rx with entries := rx.entries.map fun x => if x.entry.rule.pushSignalled then x.trigger else x } :
          RefreshWorld).entry e).serverVersion := by
      intro t e v hv; rw [hent]; split
      · exact I.answerLe t e v hv
      · exact I.answerLe t e v hv
    rcases Option.eq_none_or_eq_some rx.core with hn | ⟨s, hs⟩
    · rw [rx_feed_none (by exact hn)] at S' ⊢
      exact { safe := S', entries := hE0, pushes := I.pushes, owedLe := hO, storedLe := hSt, answerLe := hA,
              on := fun s h => by simp only at h; rw [hn] at h; cases h }
    · have O := I.on s hs
      have hok : s.Ok := ((I.safe.core s hs).1).ok
      refine rxInv_of_feed S' hs hE0 I.pushes hO hSt hA ?_
      refine rxOn_feed (main := m) (rx0 := ({ rx with entries := rx.entries.map fun x =>
          if x.entry.rule.pushSignalled then x.trigger else x } : RefreshWorld)) hok hs .sessionReset O.nodup O.fresh
        (fun t e b h => ⟨O.sends t e b h, fun h => h.elim⟩)
        (fun t e h => ⟨O.requests t e h, fun h => h.elim⟩) (fun t e v h => ⟨O.answers t e v h, fun h => h.elim⟩)
        (fun e t h _ => O.flying e t h) (fun e T h _ => O.timers e T h) (fun e t h h' _ => O.leases e t h h')
        (fun e v hv => ?_)
      rw [hent] at hv
      split at hv
      · rename_i hp; exact .inr (.inl hp)
      · rename_i hp
        rcases O.obliged e v hv with h1 | h1 | ⟨t, h1, h2⟩ | h1 | ⟨h1, _⟩
        · exact .inl h1
        · exact .inr (.inr (.inl h1))
        · exact .inr (.inr (.inr (.inl ⟨t, h1, fun h => h.elim, h2⟩)))
        · exact .inr (.inr (.inr (.inr (.inr (.inl h1)))))
        · simp [h1] at hp
  by_cases hdo : ∃ i, c = .dropOther i
  · -- a refresh push lost: it owes the M3 world's session reset
    obtain ⟨i, rfl⟩ := hdo
    have h : rx.afterMain main (.dropOther i) = { rx with pushes := rx.pushes.eraseIdx i } := rfl
    rw [h] at S' ⊢
    have hm' : m.owedResets = main.owedResets + 1 := by
      simp only [World.next, Option.some.injEq] at hm; subst hm; rfl
    refine { safe := S', entries := hE, pushes := fun p hp => I.pushes p (rx_mem_eraseIdx hp), owedLe := I.owedLe,
             storedLe := I.storedLe, answerLe := I.answerLe, on := fun s hs => ?_ }
    have O := I.on s hs
    refine O.move (w' := { main := m, rx := { rx with pushes := rx.pushes.eraseIdx i } }) (List.Perm.refl _) O.sends
      O.requests O.answers (fun _ hw => hw) (fun e v hv => ?_)
    rcases O.obliged e v hv with h1 | h1 | h1 | h1 | ⟨h1, h2⟩
    · exact .inl h1
    · exact .inr (.inl h1)
    · exact .inr (.inr (.inl h1))
    · cases hp : rx.pushes[i]? with
      | none =>
        have : rx.pushes.eraseIdx i = rx.pushes := List.eraseIdx_of_length_le (by
          rw [List.getElem?_eq_none_iff] at hp; exact hp)
        exact .inr (.inr (.inr (.inl (by simp only; rw [this]; exact h1))))
      | some p =>
        by_cases hep : e = p
        · subst hep; exact .inr (.inr (.inr (.inr ⟨I.pushes e h1, by rw [hm']; omega⟩)))
        · exact .inr (.inr (.inr (.inl (rx_mem_eraseIdx_of_ne hp h1 hep))))
    · exact .inr (.inr (.inr (.inr ⟨h1, by rw [hm']; omega⟩)))
  -- the rest leave the refresh world, and lower no owed reset
  have h : rx.afterMain main c = rx := by
    rcases afterMain_cases rx main c with h | h | h | ⟨hc, _⟩ | ⟨i, hci, _⟩ | h
    · exact absurd h hk
    · exact absurd h hl
    · exact absurd h hf
    · exact absurd hc hrs
    · exact absurd ⟨i, hci⟩ hdo
    · exact h
  exact same h (owedResets_next hm hk (fun h' => hrs (.inl h')) (fun h' => hrs (.inr h')))

theorem RxInv.step {w w' : RXWorld} (I : RxInv w) (inv : Proofs.Inv w.main) (hs : RXStep w w') : RxInv w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [RXWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    exact RxInv.mainNext I inv hm
  | rx c =>
    simp only [RXWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨rx', hrx, rfl⟩ := hc
    exact RxInv.rxNext I hrx

theorem rx_start_entry (e : Entry) : RefreshWorld.start.entry e = { entry := e } := by cases e <;> rfl

theorem rxInv_initial (main : World) (hc : main.core = none) : RxInv { main, rx := RefreshWorld.start } where
  safe := rxSafe_initial main hc
  entries := by simp [RefreshWorld.start, Entry.all]
  pushes := by intro p hp; cases hp
  owedLe := by intro e o h; simp only [rx_start_entry] at h; cases h
  storedLe := by intro e; simp only [rx_start_entry]; exact Nat.le_refl _
  answerLe := by intro t e v h; cases h
  on := by intro s h; cases h

/-- The liveness invariant holds in every reachable world. -/
theorem rxInv_always {w : RXWorld} (h : RXReachable w) : RxInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit => exact rxInv_initial _ rfl
  | fresh shape baseDate limits policy ptsTotalLimit resetPage => exact rxInv_initial _ rfl
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (rx_main_reachable hr)) hs

end Model

namespace SyncCore.Refresh

/-- Only an answer or a failure starts a timer other than a lease, and at most one; every lease (Part 4e) is the timer of a
send beside it, so a step that sends nothing emits at most one effect. -/
theorem step_effects (s : State) (x : Input) :
    (∀ T ms, Effect.startTimer T ms ∈ (s.step x).effects.toList → (∃ t n, x = .answered t n) ∨ (∃ t, x = .failed t) ∨
      (ms = leaseMillis ∧ ∃ e b, Effect.send T e b ∈ (s.step x).effects.toList)) ∧
      ((∀ eff ∈ (s.step x).effects.toList, eff.isSend = false) →
        ((s.step x).effects.toList.filter (fun e => !e.isSend)).length ≤ 1) := by
  -- `start` emits sends and their leases: with no send, nothing
  have startT : ∀ (s' : State) T ms, Effect.startTimer T ms ∈ s'.start.effects.toList →
      ms = leaseMillis ∧ ∃ e b, Effect.send T e b ∈ s'.start.effects.toList := by
    intro s' T ms h
    rcases start_sends s' _ h with h1 | ⟨t, h1, h2⟩
    · simp [Effect.isSend] at h1
    · cases h1; exact ⟨rfl, h2⟩
  have startN : ∀ s' : State, (∀ eff ∈ s'.start.effects.toList, eff.isSend = false) → s'.start.effects.toList = [] := by
    intro s' hns
    obtain ⟨L, hL⟩ := start_shape s'
    cases L with
    | nil => rw [hL]; rfl
    | cons p L =>
      have := hns (.send p.1 p.2.1 p.2.2) (by rw [hL]; simp [leasePair])
      simp [Effect.isSend] at this
  cases x with
  | answered t n =>
    refine ⟨fun _ _ _ => .inl ⟨t, n, rfl⟩, ?_⟩
    simp only [State.step]
    split
    · simp [Stepped.none]
    · split
      · simp only [Stepped.andThen, Array.toList_append, startTimer_effects]
        intro hns
        rw [startN _ (fun eff h => hns eff (List.mem_append_right _ h))]
        simp [Effect.isSend]
      · simp only [Stepped.andThen, Array.toList_append]
        intro hns
        rw [startN _ (fun eff h => hns eff (List.mem_append_right _ h))]
        simp [Stepped.none]
  | failed t =>
    refine ⟨fun _ _ _ => .inr (.inl ⟨t, rfl⟩), ?_⟩
    simp only [State.step]
    split
    · simp [Stepped.none]
    · simp only [Stepped.andThen, Array.toList_append, startTimer_effects]
      intro hns
      rw [startN _ (fun eff h => hns eff (List.mem_append_right _ h))]
      simp [Effect.isSend]
  | launched h =>
    refine ⟨fun T ms hm => .inr (.inr (startT _ T ms hm)), fun hns => ?_⟩
    have h0 : (s.step (.launched h)).effects.toList = [] := startN _ hns
    rw [h0]; simp
  | due e =>
    refine ⟨fun T ms hm => .inr (.inr (startT _ T ms hm)), fun hns => ?_⟩
    have h0 : (s.step (.due e)).effects.toList = [] := startN _ hns
    rw [h0]; simp
  | sessionReset =>
    refine ⟨fun T ms hm => .inr (.inr (startT _ T ms hm)), fun hns => ?_⟩
    have h0 : (s.step .sessionReset).effects.toList = [] := startN _ hns
    rw [h0]; simp
  | held on =>
    refine ⟨fun T ms hm => .inr (.inr (startT _ T ms hm)), fun hns => ?_⟩
    have h0 : (s.step (.held on)).effects.toList = [] := startN _ hns
    rw [h0]; simp
  | timerFired T =>
    simp only [State.step]
    split
    · exact ⟨fun T' ms hm => .inr (.inr (startT _ T' ms hm)), fun hns => by rw [startN _ hns]; simp⟩
    · split
      · exact ⟨fun T' ms hm => .inr (.inr (startT _ T' ms hm)), fun hns => by rw [startN _ hns]; simp⟩
      · exact ⟨fun T' ms hm => by simp [Stepped.none] at hm, fun _ => by simp [Stepped.none]⟩

end SyncCore.Refresh

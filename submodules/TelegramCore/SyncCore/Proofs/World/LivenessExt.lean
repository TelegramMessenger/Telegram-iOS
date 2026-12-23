import Proofs.World.LivenessStep

/-! The notification extension's part of the liveness invariant (`LExt`), which the measure needs: its queue is empty
or one poll, running a read, a request, a retry or a difference's commit; the one item on its way for it is that
head's; a slice's plan lands above its basis. Only the extension's moves touch it. -/

namespace Proofs

open Model SyncCore SyncCore.Account

def _root_.Model.World.extItems (w : World) : List (Token × Cls) :=
  w.extEffects.filterMap Effect.item? ++ w.extRequests.map (fun r => (r.1, Cls.req)) ++
    w.extInbox.filterMap Input.item? ++ w.extTimers.map (fun t => (t, Cls.timer))

/-- What the extension's poll head runs. -/
def ExtRun : Running Unit → Prop
  | .readInputs _ => True
  | .request _ (.getDifference ..) _ => True
  | .retry _ (.getDifference ..) _ => True
  | .commit _ (.difference ..) => True
  | _ => False

/-- A slice's plan: guarded by its basis, landing above it. -/
def SliceUp (p : WritePlan Unit) : Prop := ∃ b x, p.guard = .state b ∧ p.state = some x ∧ b.pts < x.pts

def ExtShape (c : State Unit) (items : List (Token × Cls)) : Prop :=
  (c.queue = [] ∧ items = []) ∨
    ∃ ev ρ, c.queue = [⟨.fetchDifference ev, some ρ⟩] ∧ ExtRun ρ ∧ items = [(ρ.token, ρ.cls)]

/-- What the extension's core emits. -/
def ExtEff : Effect Unit → Prop
  | .readPollInputs _ | .send .. | .commit .. | .startTimer .. | .status _ => True
  | _ => False

structure LExt (w : World) : Prop where
  shape : ∀ c, w.ext = some c → ExtShape c w.extItems
  advance : ∀ c, w.ext = some c → ∀ t p, Effect.commit t p ∈ w.extEffects → ∀ ev st,
    c.running? = some (.commit t (.difference true ev st)) → SliceUp p
  effs : ∀ e ∈ w.extEffects, ExtEff e

/-- Without an extension, nothing is on its way for it. -/
theorem extItems_nil_of_down {w : World} (inv : Inv w) (h : w.ext = none) : w.extItems = [] := by
  have pr := inv.ext; rw [h] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  simp [World.extItems, he, hr, hi, ht]

/-- A move that leaves the extension's fields as they are. -/
theorem lext_congr {w w' : World} (X : LExt w) (hc : w'.ext = w.ext) (he : w'.extEffects = w.extEffects)
    (hr : w'.extRequests = w.extRequests) (hi : w'.extInbox = w.extInbox) (ht : w'.extTimers = w.extTimers) :
    LExt w' := by
  have hit : w'.extItems = w.extItems := by simp only [World.extItems, he, hr, hi, ht]
  exact ⟨fun c h => hit ▸ X.shape c (hc ▸ h), fun c h t p hm => X.advance c (hc ▸ h) t p (he ▸ hm),
    fun e hm => X.effs e (he ▸ hm)⟩

/-! ### The extension's items move between its lists -/

/-- The one item is in the effects: the other lists are empty, and every other effect has no token. -/
theorem extItems_single {w : World} {x : Token × Cls} (h : w.extItems = [x]) :
    (w.extEffects.filterMap Effect.item? = [x] ∧ w.extRequests = [] ∧ w.extInbox.filterMap Input.item? = [] ∧
      w.extTimers = []) ∨
    (w.extEffects.filterMap Effect.item? = [] ∧ w.extRequests.map (fun r => (r.1, Cls.req)) = [x] ∧
      w.extInbox.filterMap Input.item? = [] ∧ w.extTimers = []) ∨
    (w.extEffects.filterMap Effect.item? = [] ∧ w.extRequests = [] ∧ w.extInbox.filterMap Input.item? = [x] ∧
      w.extTimers = []) ∨
    (w.extEffects.filterMap Effect.item? = [] ∧ w.extRequests = [] ∧ w.extInbox.filterMap Input.item? = [] ∧
      w.extTimers.map (fun t => (t, Cls.timer)) = [x]) := by
  unfold World.extItems at h
  generalize w.extEffects.filterMap Effect.item? = A at h ⊢
  generalize hB : w.extRequests.map (fun r => (r.1, Cls.req)) = B at h ⊢
  generalize w.extInbox.filterMap Input.item? = C at h ⊢
  generalize hD : w.extTimers.map (fun t => (t, Cls.timer)) = D at h ⊢
  have hB' : w.extRequests = [] ↔ B = [] := by rw [← hB]; simp
  have hD' : w.extTimers = [] ↔ D = [] := by rw [← hD]; simp
  rw [hB', hD']
  rcases A with _ | ⟨a, A⟩ <;> rcases B with _ | ⟨b, B⟩ <;> rcases C with _ | ⟨c, C⟩ <;> rcases D with _ | ⟨d, D⟩ <;>
    simp_all

theorem extShape_items {c : State Unit} {a b : List (Token × Cls)} (h : ExtShape c a) (hab : a = b) : ExtShape c b :=
  hab ▸ h

theorem list_eq_of_len_mem {α : Type} {l l' : List α} (h1 : l.length ≤ 1) (hlen : l'.length = l.length)
    (hmem : ∀ x, x ∈ l' ↔ x ∈ l) : l' = l := by
  rcases l with _ | ⟨a, _ | ⟨b, l⟩⟩
  · exact List.eq_nil_of_length_eq_zero hlen
  · rcases l' with _ | ⟨a', _ | ⟨b', l'⟩⟩
    · simp at hlen
    · have := (hmem a').mp (List.mem_singleton_self _); simp at this; rw [this]
    · simp at hlen
  · simp at h1

theorem mem_extItems {w : World} {x : Token × Cls} : x ∈ w.extItems ↔
    x ∈ w.extEffects.filterMap Effect.item? ∨ x ∈ w.extRequests.map (fun r => (r.1, Cls.req)) ∨
    x ∈ w.extInbox.filterMap Input.item? ∨ x ∈ w.extTimers.map (fun t => (t, Cls.timer)) := by
  simp only [World.extItems, List.mem_append, or_assoc]

theorem extShape_len {c : State Unit} {l : List (Token × Cls)} (h : ExtShape c l) : l.length ≤ 1 := by
  rcases h with ⟨_, rfl⟩ | ⟨_, _, _, _, rfl⟩ <;> simp

/-- The extension performs an effect: its item moves between the lists, the same one. -/
theorem extItems_perform {w : World} (X : LExt w) {i : Nat} {e : Effect Unit} (he : w.extEffects[i]? = some e)
    (hlen : w.extItems.length ≤ 1) :
    ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect e).extItems = w.extItems := by
  have hx := X.effs e (List.mem_of_getElem? he)
  apply list_eq_of_len_mem hlen
  · obtain ⟨l1, l2, h1, h2⟩ := split_at he
    have hl := length_filterMap_split l1 l2 e Effect.item?
    cases e <;> simp only [ExtEff] at hx <;>
      simp only [World.extPerformEffect, World.extItems, List.length_append, List.length_map, List.filterMap_append,
        List.filterMap_cons, List.filterMap_nil, Input.item?] <;> rw [h2, h1] <;>
      simp only [Effect.item?, Option.isSome_some, Option.isSome_none, ite_true, Bool.false_eq_true, ite_false] at hl <;>
      (try simp only [List.length_append, List.length_cons, List.length_nil, List.length_map]) <;> omega
  · intro x
    have hE := mem_filterMap_erase he Effect.item? x
    rw [mem_extItems, mem_extItems, hE]
    cases e <;> simp only [ExtEff] at hx <;> simp only [World.extPerformEffect, List.filterMap_append,
      List.filterMap_cons, List.filterMap_nil, List.map_append, List.map_cons, List.map_nil, List.mem_append,
      List.mem_cons, List.not_mem_nil, or_false, Effect.item?, Input.item?, Option.some.injEq, reduceCtorEq] <;>
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

theorem extPerformEffect_ext (w : World) (e : Effect Unit) : (w.extPerformEffect e).ext = w.ext := by cases e <;> rfl

theorem extPerformEffect_effects (w : World) (e : Effect Unit) : (w.extPerformEffect e).extEffects = w.extEffects := by
  cases e <;> rfl

theorem lext_perform {w : World} (inv : Inv w) (X : LExt w) {i : Nat} {e : Effect Unit}
    (he : w.extEffects[i]? = some e) : LExt ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect e) := by
  have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
  obtain ⟨c, hext⟩ := core_of_mem inv.ext hmem
  have hlen := extShape_len (X.shape c hext)
  have hit := extItems_perform X he hlen
  have hsub : ∀ x ∈ ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect e).extEffects,
      x ∈ w.extEffects := by
    intro x hx; rw [extPerformEffect_effects] at hx; exact mem_eraseIdx hx
  refine ⟨fun c' h => ?_, fun c' h t p hm => ?_, fun x hx => X.effs x (hsub x hx)⟩
  · rw [extPerformEffect_ext] at h; rw [hit]; exact X.shape c' h
  · rw [extPerformEffect_ext] at h; exact X.advance c' h t p (hsub _ hm)

/-- The world after the server answers (or the network fails) the extension's request `i` with `a`. -/
def extReplied (w : World) (s' : Server) (i : Nat) (t : Token) (a : Answer Unit) : World :=
  { w with server := s', extRequests := w.extRequests.eraseIdx i, extInbox := w.extInbox ++ [Input.answered t a] }

theorem lext_reply {w : World} (inv : Inv w) (X : LExt w) {i : Nat} {t : Token} {r : Request}
    (hr : w.extRequests[i]? = some (t, r)) (s' : Server) (a : Answer Unit) : LExt (extReplied w s' i t a) := by
  obtain ⟨c, hc⟩ : ∃ c, w.ext = some c := by
    cases hc : w.ext with
    | some c => exact ⟨c, rfl⟩
    | none =>
      have pr := inv.ext; rw [hc] at pr
      have := (pr.idle rfl).2.1; rw [this] at hr; simp at hr
  have hit : (extReplied w s' i t a).extItems = w.extItems := by
    apply list_eq_of_len_mem (extShape_len (X.shape c hc))
    · have hlt := lt_of_getElem? hr
      simp only [extReplied, World.extItems, List.length_append, List.length_map, List.filterMap_append,
        List.filterMap_cons, List.filterMap_nil, Input.item?, List.length_cons, List.length_nil,
        List.length_eraseIdx_of_lt hlt]
      omega
    · intro x
      have hR := mem_map_erase hr (fun r => (r.1, Cls.req)) x
      rw [mem_extItems, mem_extItems, hR]
      simp only [extReplied, List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append,
        Input.item?, List.mem_cons, List.not_mem_nil, or_false]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
  exact ⟨fun c h => hit ▸ X.shape c h, fun c h t' p hm => X.advance c h t' p hm, X.effs⟩

/-- The world after the extension's timer `i` fires. -/
def extFired (w : World) (i : Nat) (t : Token) : World :=
  { w with extTimers := w.extTimers.eraseIdx i, extInbox := w.extInbox ++ [Input.timerFired t] }

theorem lext_fire {w : World} (inv : Inv w) (X : LExt w) {i : Nat} {t : Token} (ht : w.extTimers[i]? = some t) :
    LExt (extFired w i t) := by
  obtain ⟨c, hc⟩ : ∃ c, w.ext = some c := by
    cases hc : w.ext with
    | some c => exact ⟨c, rfl⟩
    | none =>
      have pr := inv.ext; rw [hc] at pr
      have := (pr.idle rfl).2.2.2; rw [this] at ht; simp at ht
  have hit : (extFired w i t).extItems = w.extItems := by
    apply list_eq_of_len_mem (extShape_len (X.shape c hc))
    · have hlt := lt_of_getElem? ht
      simp only [extFired, World.extItems, List.length_append, List.length_map, List.filterMap_append,
        List.filterMap_cons, List.filterMap_nil, Input.item?, List.length_cons, List.length_nil,
        List.length_eraseIdx_of_lt hlt]
      omega
    · intro x
      have hT := mem_map_erase ht (fun t => (t, Cls.timer)) x
      rw [mem_extItems, mem_extItems, hT]
      simp only [extFired, List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append,
        Input.item?, List.mem_cons, List.not_mem_nil, or_false]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
  exact ⟨fun c h => hit ▸ X.shape c h, fun c h t' p hm => X.advance c h t' p hm, X.effs⟩

theorem lext_kill {w : World} : LExt w.extKilled :=
  ⟨fun c h => by simp [World.extKilled] at h, fun c h => by simp [World.extKilled] at h,
    fun e h => by simp [World.extKilled] at h⟩

/-! ### The extension's core takes an input -/

/-- After the extension's core stepped with no item left on its way: its items are the step's effects'. -/
theorem lext_after {w W : World} {c' : State Unit} {E : List (Effect Unit)} (hw : w.extItems = [])
    (heffs : ∀ e ∈ w.extEffects, ExtEff e) (heff : W.extEffects = w.extEffects ++ E)
    (hr : W.extRequests = w.extRequests) (hi : W.extInbox = w.extInbox) (ht : W.extTimers = w.extTimers)
    (hext : W.ext = some c') (hshape : ExtShape c' (E.filterMap Effect.item?))
    (hadv : ∀ t p, Effect.commit t p ∈ E → ∀ ev st, c'.running? = some (.commit t (.difference true ev st)) →
      SliceUp p)
    (hE : ∀ e ∈ E, ExtEff e) : LExt W := by
  have hparts : w.extEffects.filterMap Effect.item? = [] ∧ w.extRequests = [] ∧
      w.extInbox.filterMap Input.item? = [] ∧ w.extTimers = [] := by
    unfold World.extItems at hw
    simp only [List.append_eq_nil_iff, List.map_eq_nil_iff] at hw
    exact ⟨hw.1.1.1, hw.1.1.2, hw.1.2, hw.2⟩
  have hit : W.extItems = E.filterMap Effect.item? := by
    simp only [World.extItems, heff, hr, hi, ht, List.filterMap_append, hparts.1, hparts.2.1, hparts.2.2.1,
      hparts.2.2.2, List.nil_append, List.map_nil, List.append_nil]
  refine ⟨fun c h => ?_, fun c h t p hm => ?_, fun e hm => ?_⟩
  · rw [hext] at h; cases h; rw [hit]; exact hshape
  · rw [hext] at h; cases h
    rw [heff] at hm
    rcases List.mem_append.mp hm with hm | hm
    · have := List.filterMap_eq_nil_iff.mp hparts.1 _ hm; simp [Effect.item?] at this
    · exact hadv t p hm
  · rw [heff] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact heffs e hm
    · exact hE e hm

/-- A poll from an idle head: the read goes out (and the status, if the core was idle). -/
theorem start_poll_single {s : State Unit} {ev : Array Unit} (hq : s.queue = [⟨.fetchDifference ev, none⟩]) :
    s.start.state.queue = [⟨.fetchDifference ev, some (.readInputs ⟨s.nextToken⟩)⟩] ∧
      s.start.effects.toList.filterMap Effect.item? = [(⟨s.nextToken⟩, Cls.read)] ∧
      (∀ e ∈ s.start.effects.toList, ExtEff e) ∧ ∀ t p, Effect.commit t p ∉ s.start.effects.toList := by
  rw [start_plain hq (.inl rfl), startPlain_fetch hq]
  refine ⟨rfl, ?_, ?_, ?_⟩
  · unfold announce; split <;> simp [Effect.item?, List.filterMap_cons]
  · intro e he; unfold announce at he; split at he <;> simp at he <;> rcases he with rfl | rfl <;> trivial
  · intro t p he; unfold announce at he; split at he <;> simp at he

/-- The extension's poll ends: the queue empties, the status goes idle. -/
theorem extensionEnd_single {c : State Unit} {x : Entry Unit} (hq : c.queue = [x]) :
    c.extensionEnd.state.queue = [] ∧ c.extensionEnd.effects.toList = [.status .idle] := by
  have hp : ({ c.pop with resets := 0 } : State Unit).queue = [] := by simp [State.pop, State.rest, hq]
  have hfin : (({ c.pop with resets := 0 } : State Unit).finish #[]).state.queue = [] := by
    simp [State.finish, State.insertEvents, hp]
  unfold State.extensionEnd Stepped.andThen
  rw [start_nil hfin]
  exact ⟨hfin, by simp [State.finish, Stepped.none]⟩

/-- The world after the extension's core took input `i`, its inbox `I'`. -/
def extFedWorld (w : World) (I' : List (Input Unit)) (st : Stepped Unit) : World :=
  { w with extInbox := I', ext := some st.state, extEffects := w.extEffects ++ st.effects.toList }

theorem effectForHead_single {c : State Unit} {op : Op Unit} {r : Option (Running Unit)} (hq : c.queue = [⟨op, r⟩])
    (ρ : Running Unit) (e : Effect Unit) :
    (c.effectForHead ρ e).state.queue = [⟨op, some ρ⟩] ∧ (c.effectForHead ρ e).effects.toList = [e] := by
  simp [State.effectForHead, State.runHead, State.bump, hq]

theorem extRun_cls {ρ : Running Unit} (h : ExtRun ρ) :
    ρ.cls = .read ∨ ρ.cls = .req ∨ ρ.cls = .timer ∨ ρ.cls = .commit := by
  cases ρ <;> simp [ExtRun] at h <;> simp [Running.cls]

/-- The extension's poll ends: nothing on its way. -/
theorem lext_end {w' : World} {c : State Unit} {x : Entry Unit} (hq : c.queue = [x]) (hw : w'.extItems = [])
    (heffs : ∀ e ∈ w'.extEffects, ExtEff e) : LExt (extFedWorld w' w'.extInbox c.extensionEnd) := by
  obtain ⟨h1, h2⟩ := extensionEnd_single hq
  refine lext_after (E := c.extensionEnd.effects.toList) hw heffs rfl rfl rfl rfl rfl ?_ ?_ ?_
  · left; exact ⟨h1, by rw [h2]; rfl⟩
  · intro t p hm; rw [h2] at hm; simp at hm
  · intro e he; rw [h2] at he; simp at he; subst he; trivial

theorem lext_launch {w : World} (inv : Inv w) (X : LExt w) (hext : w.ext = none) :
    LExt ({ w with ext := some (Account.initial { kind := .notificationExtension }) }.extFeed .launched) := by
  have pr := inv.ext; rw [hext] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  let c0 : State Unit := Account.initial { kind := .notificationExtension }
  have hstep : c0.stepExtension .launched = (c0.replaceWith (.fetchDifference #[])).start := rfl
  have hq : (c0.replaceWith (.fetchDifference #[])).queue = [⟨.fetchDifference #[], none⟩] := by
    simp [c0, State.replaceWith, Account.initial, mergedBarrier]
  obtain ⟨q1, q2, q3, q4⟩ := start_poll_single hq
  have hw : ({ w with ext := some c0 } : World).extItems = [] := by simp [World.extItems, he, hr, hi, ht]
  have hfeed : ({ w with ext := some c0 } : World).extFeed .launched =
      extFedWorld { w with ext := some c0 } w.extInbox (c0.stepExtension .launched) := rfl
  rw [hfeed]
  refine lext_after hw (by intro e h; rw [he] at h; cases h) rfl rfl rfl rfl rfl ?_ ?_ ?_
  · right; exact ⟨#[], .readInputs ⟨c0.nextToken⟩, by rw [hstep]; exact q1, trivial, by rw [hstep]; exact q2⟩
  · intro t p hm; rw [hstep] at hm; exact absurd hm (q4 t p)
  · intro e h; rw [hstep] at h; exact q3 e h

/-- A new poll from an empty queue (`restart`'s replace, a slice's push): a read goes out. -/
theorem lext_poll {w' : World} {s : State Unit} {ev : Array Unit} (hq : s.queue = [⟨.fetchDifference ev, none⟩])
    (hw : w'.extItems = []) (heffs : ∀ e ∈ w'.extEffects, ExtEff e) : LExt (extFedWorld w' w'.extInbox s.start) := by
  obtain ⟨q1, q2, q3, q4⟩ := start_poll_single hq
  refine lext_after (E := s.start.effects.toList) hw heffs rfl rfl rfl rfl rfl ?_ ?_ q3
  · right; exact ⟨ev, .readInputs ⟨s.nextToken⟩, q1, trivial, q2⟩
  · intro t p hm; exact absurd hm (q4 t p)

/-- A head that goes on running `ρ'`, its effect `e` out. -/
theorem lext_head {w' : World} {c : State Unit} {ev : Array Unit} {r : Option (Running Unit)}
    (hq : c.queue = [⟨.fetchDifference ev, r⟩]) (hw : w'.extItems = []) (heffs : ∀ e ∈ w'.extEffects, ExtEff e)
    (ρ' : Running Unit) (e : Effect Unit) (hρ : ExtRun ρ') (he : ExtEff e) (hitem : e.item? = some (ρ'.token, ρ'.cls))
    (hadv : ∀ t p, e = .commit t p → ∀ ev st, ρ' = .commit t (.difference true ev st) → SliceUp p) :
    LExt (extFedWorld w' w'.extInbox (c.effectForHead ρ' e)) := by
  obtain ⟨q1, q2⟩ := effectForHead_single hq ρ' e
  have hrun : (c.effectForHead ρ' e).state.running? = some ρ' := by unfold State.running?; rw [q1]; rfl
  refine lext_after (E := (c.effectForHead ρ' e).effects.toList) hw heffs rfl rfl rfl rfl rfl ?_ ?_ ?_
  · right; exact ⟨ev, ρ', q1, hρ, by rw [q2]; simp [hitem]⟩
  · intro t p hm ev' st h; rw [q2] at hm; simp only [List.mem_singleton] at hm
    rw [hrun] at h; exact hadv t p hm.symm ev' st (Option.some.inj h)
  · intro x hx; rw [q2] at hx; simp only [List.mem_singleton] at hx; subst hx; exact he

theorem extItems_deliver {w : World} {k : Nat} {inp : Input Unit} (hk : w.extInbox[k]? = some inp) {x : Token × Cls}
    (hx : inp.item? = some x) :
    ({ w with extInbox := w.extInbox.eraseIdx k } : World).extItems.length + 1 = w.extItems.length := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at hk
  have hl := length_filterMap_split l1 l2 inp Input.item?
  rw [hx] at hl; simp only [Option.isSome_some, ite_true] at hl
  simp only [World.extItems, List.length_append]
  rw [h2, h1, hl]; omega

/-- The extension's core takes an input from its inbox: its head's item. -/
theorem lext_deliver {w : World} (inv : Inv w) (X : LExt w) (hsl : 0 < w.limits.differenceSlice) {c : State Unit}
    (hext : w.ext = some c) {k : Nat} {inp : Input Unit} (hk : w.extInbox[k]? = some inp) :
    LExt ({ w with extInbox := w.extInbox.eraseIdx k }.extFeed inp) := by
  have hmem : inp ∈ w.extInbox := List.mem_of_getElem? hk
  have ci := inv.ext.inv c hext
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (inv.ext.tokens inp hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hin : (t, cls) ∈ w.extItems := mem_extItems.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨inp, hmem, hitem⟩))))
  rcases X.shape c hext with ⟨_, hnil⟩ | ⟨ev, ρ, hq, hρ, hits⟩
  · rw [hnil] at hin; cases hin
  rw [hits] at hin; simp only [List.mem_singleton, Prod.mk.injEq] at hin; obtain ⟨rfl, rfl⟩ := hin
  have hw : ({ w with extInbox := w.extInbox.eraseIdx k } : World).extItems = [] := by
    have := extItems_deliver hk hitem; rw [hits] at this
    exact List.eq_nil_of_length_eq_zero (by simpa using this)
  have heffs : ∀ e ∈ ({ w with extInbox := w.extInbox.eraseIdx k } : World).extEffects, ExtEff e := X.effs
  have hrun : c.running? = some ρ := by unfold State.running?; rw [hq]; rfl
  have haw := awaits_of_running hrun
  have hfeed : ({ w with extInbox := w.extInbox.eraseIdx k }.extFeed inp) =
      extFedWorld { w with extInbox := w.extInbox.eraseIdx k } (w.extInbox.eraseIdx k) (c.stepExtension inp) := by
    simp only [World.extFeed, hext, extFedWorld]
  rw [hfeed]
  have hcls := extRun_cls hρ
  cases inp with
  | pollInputs t' inputs =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .readInputs t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    have heq : c.stepExtension (.pollInputs t' inputs) = c.extensionOnPollInputs inputs := by
      simp only [State.stepExtension, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    cases hs : inputs.stored with
    | some st =>
      have h2 : c.extensionOnPollInputs inputs = ({ c with stored := some st } : State Unit).effectForHead
          (.request ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit) 0)
          (.send ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit)) := by
        unfold State.extensionOnPollInputs; rw [hq]; simp only [hs]; rfl
      rw [h2]
      exact lext_head (c := { c with stored := some st }) hq hw heffs
        (.request ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit) 0)
        (.send ⟨c.nextToken⟩ (.getDifference st inputs.ptsTotalLimit)) trivial trivial rfl (fun _ _ h => by cases h)
    | none =>
      have h2 : c.extensionOnPollInputs inputs = ({ c with stored := none } : State Unit).extensionEnd := by
        unfold State.extensionOnPollInputs; rw [hq]; simp only [hs]
      rw [h2]
      exact lext_end (c := { c with stored := none }) hq hw heffs
  | answered t' a =>
    obtain ⟨t0, r, f, rfl⟩ : ∃ t0 r f, ρ = .request t0 r f := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨b, l, rfl⟩ : ∃ b l, r = .getDifference b l := by cases r <;> simp [ExtRun] at hρ ⊢
    have heq : c.stepExtension (.answered t' a) = c.extensionOnDifferenceAnswer b l f a := by
      simp only [State.stepExtension, Running.token] at haw ⊢; simp only [haw, ite_true]
      unfold State.extensionOnAnswered; rw [hq]
    rw [heq]
    by_cases htl : ∃ P, a = .differenceTooLong P
    · obtain ⟨P, rfl⟩ := htl
      exact lext_end hq hw heffs
    · have hntl : ∀ P, a ≠ .differenceTooLong P := fun P h => htl ⟨P, h⟩
      cases hdp : extensionDifferencePlan b a with
      | some plan =>
        have h2 : c.extensionOnDifferenceAnswer b l f a =
            c.commitForHead plan (.difference a.isSlice #[] ((plan.state).getD b)) := by
          unfold State.extensionOnDifferenceAnswer; split
          · rename_i P; exact absurd rfl (hntl P)
          · rw [hdp]
        rw [h2]
        refine lext_head hq hw heffs (.commit ⟨c.nextToken⟩ (.difference a.isSlice #[] ((plan.state).getD b)))
          (.commit ⟨c.nextToken⟩ plan) trivial trivial rfl ?_
        intro t p hp ev' st hst
        cases hp
        simp only [Running.commit.injEq, AfterCommit.difference.injEq] at hst
        obtain ⟨_, hsl', _, hst'⟩ := hst
        cases a with
        | differenceSlice m u st0 c0 =>
          simp only [extensionDifferencePlan, differencePlan, Option.map_some, Option.some.injEq] at hdp; subst hdp
          refine ⟨b, { st0 with date := b.date, seq := b.seq }, rfl, rfl, ?_⟩
          rcases ci.answers t' _ hmem b l f hrun with (⟨e, he⟩ | ⟨_, he⟩) | ⟨shape, s₀, _, _, hd⟩
          · cases he
          · cases he
          · have := slice_advances hsl hd; simpa using this
        | _ => simp [Answer.isSlice] at hsl'
      | none =>
        by_cases hdup : a.isAuthKeyDuplicated = true
        · have h2 : c.extensionOnDifferenceAnswer b l f a = c.extensionEnd := by
            unfold State.extensionOnDifferenceAnswer; split
            · rename_i P; exact absurd rfl (hntl P)
            · rw [hdp]; simp [hdup]
          rw [h2]; exact lext_end hq hw heffs
        · have h2 : c.extensionOnDifferenceAnswer b l f a = c.retryForHead (.getDifference b l) (f + 1) := by
            unfold State.extensionOnDifferenceAnswer; split
            · rename_i P; exact absurd rfl (hntl P)
            · rw [hdp]; simp [hdup]
          rw [h2]
          exact lext_head hq hw heffs (.retry ⟨c.nextToken⟩ (.getDifference b l) (f + 1))
            (.startTimer ⟨c.nextToken⟩ (retryDelay (f + 1))) trivial trivial rfl (fun _ _ h => by cases h)
  | committed t' r =>
    obtain ⟨t0, after, rfl⟩ : ∃ t0 after, ρ = .commit t0 after := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨isSlice, gathered, st, rfl⟩ : ∃ i g st, after = .difference i g st := by
      cases after <;> simp [ExtRun] at hρ ⊢
    have heq : c.stepExtension (.committed t' r) = c.extensionOnCommitted r := by
      simp only [State.stepExtension, Running.token] at haw ⊢; simp [haw]
    rw [heq]
    have hpop : c.pop.queue = [] := by simp [State.pop, State.rest, hq]
    cases r with
    | applied ev2 fp =>
      cases isSlice with
      | true =>
        have h2 : c.extensionOnCommitted (.applied ev2 fp) =
            (({ c with stored := some st, resets := 0 } : State Unit).pop.pushFront (.fetchDifference #[])).start := by
          unfold State.extensionOnCommitted; rw [hq]; rfl
        rw [h2]
        exact lext_poll (ev := #[]) (by simp [State.pushFront, State.pop, State.rest, hq]) hw heffs
      | false =>
        have h2 : c.extensionOnCommitted (.applied ev2 fp) =
            ({ c with stored := some st, resets := 0 } : State Unit).extensionEnd := by
          unfold State.extensionOnCommitted; rw [hq]; rfl
        rw [h2]
        exact lext_end (c := { c with stored := some st, resets := 0 }) hq hw heffs
    | rejected found =>
      have h2 : c.extensionOnCommitted (.rejected found) =
          ((({ c.pop with stored := found, resets := 0 } : State Unit).insertEvents #[]).replaceWith
            (.fetchDifference #[])).start := by
        unfold State.extensionOnCommitted; rw [hq]; rfl
      rw [h2]
      exact lext_poll (ev := #[]) (by simp [State.insertEvents, State.replaceWith, State.pop, State.rest, hq, mergedBarrier])
        hw heffs
    | discarded =>
      have h2 : c.extensionOnCommitted .discarded =
          ((({ c.pop with resets := 0 } : State Unit).insertEvents #[]).replaceWith (.fetchDifference #[])).start := by
        unfold State.extensionOnCommitted; rw [hq]; rfl
      rw [h2]
      exact lext_poll (ev := #[]) (by simp [State.insertEvents, State.replaceWith, State.pop, State.rest, hq, mergedBarrier])
        hw heffs
  | timerFired t' =>
    obtain ⟨t0, r, f, rfl⟩ : ∃ t0 r f, ρ = .retry t0 r f := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢ <;> simp [ExtRun] at hρ
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    obtain ⟨b, l, rfl⟩ : ∃ b l, r = .getDifference b l := by cases r <;> simp [ExtRun] at hρ ⊢
    have heq : c.stepExtension (.timerFired t') = c.sendForHead (.getDifference b l) f := by
      simp only [State.stepExtension, State.step, Running.token] at haw ⊢; simp only [haw, ite_true]
      unfold State.onTimer; rw [hq]
    rw [heq]
    exact lext_head hq hw heffs (.request ⟨c.nextToken⟩ (.getDifference b l) f)
      (.send ⟨c.nextToken⟩ (.getDifference b l)) trivial trivial rfl (fun _ _ h => by cases h)
  | _ => simp [Input.token?] at ht <;> simp [Input.item?] at hitem <;> rcases hcls with h | h | h | h <;> simp_all

/-! ### Every move keeps it -/

theorem feed_extFields (w : World) (i : Input Unit) : (w.feed i).ext = w.ext ∧ (w.feed i).extEffects = w.extEffects ∧
    (w.feed i).extRequests = w.extRequests ∧ (w.feed i).extInbox = w.extInbox ∧ (w.feed i).extTimers = w.extTimers := by
  unfold World.feed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl⟩

/-- The extension's fields, which no move of the app's or of the channels' changes. -/
def _root_.Model.World.extPart (w : World) :=
  (w.ext, w.extEffects, w.extRequests, w.extInbox, w.extTimers)

theorem feed_extPart (w : World) (i : Input Unit) : (w.feed i).extPart = w.extPart := by
  unfold World.feed; split <;> rfl

theorem chFeed_extPart (w : World) (i : Channels.Input Unit) : (w.chFeed i).extPart = w.extPart := by
  rw [chFeed_chan]; rfl

theorem chFeed_fold_extPart {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => w.chFeed (f d)) w).extPart = w.extPart := by
  induction l generalizing w with
  | nil => rfl
  | cons d l ih => simp only [List.foldl_cons]; rw [ih, chFeed_extPart]

theorem performEffect_extPart (w : World) (e : Effect Unit) : (w.performEffect e).extPart = w.extPart := by
  cases e
  case endChain t ev => obtain ⟨b, cs, cw, h⟩ := endChain_shape w t ev; rw [h]; rfl
  case firstLaunchCommit t b st => simp only [World.performEffect]; split <;> rfl
  all_goals rfl

theorem chPerformEffect_extPart (w : World) (e : Channels.Effect Unit) : (w.chPerformEffect e).extPart = w.extPart := by
  cases e
  case resetsSettled => exact feed_extPart _ _
  all_goals rfl

theorem mutated_extPart (w : World) (m : Mutation) : (w.mutated m).extPart = w.extPart := by
  obtain ⟨cw, h⟩ := mutated_shape w m; rw [h]; rfl

theorem launched_extPart (w : World) : w.launched.extPart = w.extPart := by
  obtain ⟨cw, h⟩ := launched_shape w; rw [h]; rfl

theorem lext_feed {w : World} (X : LExt w) (w0 : World) (h0 : w0.ext = w.ext ∧ w0.extEffects = w.extEffects ∧
    w0.extRequests = w.extRequests ∧ w0.extInbox = w.extInbox ∧ w0.extTimers = w.extTimers) (i : Input Unit) :
    LExt (w0.feed i) := by
  obtain ⟨a1, a2, a3, a4, a5⟩ := feed_extFields w0 i
  exact lext_congr X (a1.trans h0.1) (a2.trans h0.2.1) (a3.trans h0.2.2.1) (a4.trans h0.2.2.2.1) (a5.trans h0.2.2.2.2)

theorem lext_step {w w' : World} (inv : Inv w) (X : LExt w) (hsl : 0 < w.limits.differenceSlice) (s : Step w w') :
    LExt w' := by
  obtain ⟨ch, h⟩ := s
  have same : ∀ (w0 : World), w0.ext = w.ext → w0.extEffects = w.extEffects → w0.extRequests = w.extRequests →
      w0.extInbox = w.extInbox → w0.extTimers = w.extTimers → LExt w0 := fun w0 a b c d e => lext_congr X a b c d e
  have same' : ∀ (w0 : World), w0.extPart = w.extPart → LExt w0 := by
    intro w0 h0
    simp only [World.extPart, Prod.mk.injEq] at h0
    exact same w0 h0.1 h0.2.1 h0.2.2.1 h0.2.2.2.1 h0.2.2.2.2
  cases ch with
  | duplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl rfl
  | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl rfl
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h; subst h; exact same _ rfl rfl rfl rfl rfl
  | deliverPush i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | deliverReset =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | answer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; split <;> exact same _ rfl rfl rfl rfl rfl
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl rfl
  | deliver i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl rfl
  | kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact same _ rfl rfl rfl rfl rfl
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h; exact same _ rfl rfl rfl rfl rfl
  | extLaunch =>
    simp only [World.next] at h; split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h; exact lext_launch inv X (by simpa using hcn)
    · cases h
  | extKill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact lext_kill
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, he, rfl⟩ := h; exact lext_perform inv X he
  | extAnswer i =>
    simp only [World.next] at h; split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h; obtain ⟨⟨s', a⟩, _, rfl⟩ := h; exact lext_reply inv X hr s' a
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨⟨t, r⟩, hr, rfl⟩ := h
    exact lext_reply inv X hr w.server _
  | extDeliver i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hext⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨input, hinput, rfl⟩ := h
      exact lext_deliver inv X hsl hext hinput
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨t, ht, rfl⟩ := h; exact lext_fire inv X ht
  | foreground =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | addCustom =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | addBarrier =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; refine lext_feed X _ ⟨?_, ?_, ?_, ?_, ?_⟩ _ <;> rfl
    · cases h
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    apply same'
    split
    · exact fold_ite_keeps (fun v : World => v.extPart = w.extPart) (fun _ _ h => h) _ _ _ rfl
    · rfl
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    apply same'
    split
    · refine fold_ite_keeps (fun v : World => v.extPart = w.extPart) (fun _ _ h => h) _ _ _ ?_
      split
      · rfl
      · exact channelsStarted_keeps (fun v : World => v.extPart = w.extPart) (fun _ _ h => h) rfl
    · rfl
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; apply same'; simp only [feed_extPart, chFeed_extPart, chFeed_fold_extPart, performEffect_extPart,
          chPerformEffect_extPart, mutated_extPart, launched_extPart]; done)
      | (subst h; apply same'; simp only [feed_extPart, chFeed_extPart, chFeed_fold_extPart, performEffect_extPart,
          chPerformEffect_extPart, mutated_extPart, launched_extPart]; rfl)
      | (subst h; exact same' _ rfl)
      | cases h

theorem lext_of_reachable {w : World} (h : Reachable w) : LExt w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit _ _ _ =>
    exact ⟨fun c h => by simp [World.initial] at h, fun c h => by simp [World.initial] at h,
      fun e h => by simp [World.initial] at h⟩
  | fresh =>
    exact ⟨fun c h => by simp [World.fresh, World.initial] at h, fun c h => by simp [World.fresh, World.initial] at h,
      fun e h => by simp [World.fresh, World.initial] at h⟩
  | step hr s ih => exact lext_step (inv_of_reachable hr) ih (slicePos_of_reachable hr) s

end Proofs

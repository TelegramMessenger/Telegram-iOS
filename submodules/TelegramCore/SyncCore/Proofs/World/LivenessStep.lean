import Proofs.World.LivenessRows
import Proofs.Account.ReplyQ

/-! Every move keeps the liveness invariant (`linv_step`): the rows of `LivenessRows.lean` for the app's core, the
list moves of `LivenessCover.lean`, the extension's moves, which only raise the stored pts. So every reachable world
has it (`linv_of_reachable`), and a terminal world, where nothing is pending to cover an entry, is synced
(`terminal_synced`). -/

namespace Proofs

open Model SyncCore SyncCore.Account SyncCore.Account.ReplyProofs SyncCore.Account.ReplyQProofs

theorem tokenCount_items (E : Array (Effect Unit)) : (E.toList.filterMap Effect.item?).length = tokenCount E := by
  unfold tokenCount
  induction E.toList with
  | nil => rfl
  | cons e rest ih =>
    simp only [List.filterMap_cons, List.filter_cons]
    cases e <;> simp [Effect.item?, Effect.token?, ih]

theorem itemsLen_after {w W : World} {E : List (Effect Unit)} (A : After w W E) :
    W.items.length = w.items.length + (E.filterMap Effect.item?).length := by
  simp only [World.items, A.effects, A.requests, A.inbox, A.timers, A.resets, A.answers, A.firsts, A.firstAnswers, List.filterMap_append,
    List.length_append]
  omega

/-- The world after the app's core took an input, with the inbox, pushes, owed resets and legacy id it leaves. -/
def fedWorld (w : World) (I' : List (Input Unit)) (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (st : Stepped Unit) : World :=
  { w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n, core := some st.state,
           effects := w.effects ++ st.effects.toList }

/-- What the app's core reading an input leaves: the rows give its part, and this the rest of the invariant. -/
theorem linv_feed {w : World} (L : LInv w) (B : LInbox w) {c : State Unit} (hcore : w.core = some c)
    (i : Input Unit) (I' : List (Input Unit)) (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (inv' : Inv ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i))
    (hsub : ∀ x ∈ I', x ∈ w.inbox) (htc : tokenCount (c.step i).effects ≤ 1)
    (hone : ({ w with inbox := I' } : World).items = [] ∨ (I' = w.inbox ∧ tokenCount (c.step i).effects = 0))
    (htl : ∀ t P, i = .answered t (.differenceTooLong P) → 1 ≤ P)
    (hts : ∀ t st, i = .answered t (.firstPage st) → 1 ≤ st.pts)
    (hem : ∀ e ∈ (c.step i).effects, e.token?.isSome → ∃ ρ, (c.step i).state.running? = some ρ ∧ Matches ρ e)
    (hlc : LCore (fedWorld w I' P' o n (c.step i)) (c.step i).state)
    (hcov : ∀ e, w.store.pts < e.pts → Covered w e → (0 < o ∧ e.pts ≤ w.dropMark) ∨
      (∃ p ∈ P', e.group ∈ p ∨ UpdateGroup.reset ∈ p) ∨
      ∃ x ∈ (c.step i).state.queue, EntryCovers I' (c.step i).state x e) :
    LInv ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) ∧
      LInbox ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
  have hfeed : ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) =
      fedWorld w I' P' o n (c.step i) := by
    simp only [World.feed, hcore, fedWorld]
  rw [hfeed] at inv' ⊢
  -- the reply pts of the new state and effects are at least 1
  have hRQ : RQ (fun P => 1 ≤ P) c := by
    intro x hx r hr P hP
    cases r with
    | resetWait t P' =>
      simp only [Running.replyPts?, Option.some.injEq] at hP; subst hP
      exact L.replyPos _ (.inl ⟨c, hcore, x, hx, t, .inl hr⟩)
    | reset t P' =>
      simp only [Running.replyPts?, Option.some.injEq] at hP; subst hP
      exact L.replyPos _ (.inl ⟨c, hcore, x, hx, t, .inr hr⟩)
    | firstLaunchCommit t b st f =>
      simp only [Running.replyPts?, Option.some.injEq] at hP; subst hP
      exact L.firstPos _ ⟨t, st, rfl, .inr (.inr (.inr (.inr ⟨c, hcore, x, hx, b, f, hr⟩)))⟩
    | _ => simp [Running.replyPts?] at hP
  have cq := cq_step (Q := fun P => 1 ≤ P) c i (fun t P h _ _ _ _ _ => htl t P h) hts hRQ
  have A : After ({ w with inbox := I' } : World) (fedWorld w I' P' o n (c.step i)) (c.step i).effects.toList :=
    ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  refine ⟨⟨inv', L.ptsPos, fun c' h => ?_, fun e he hlt => ?_, fun t a h => L.noAuthDup t a (hsub _ h),
    fun P h => ?_, fun P h => ?_, L.dropLe, fun t a h => L.dropCovers t a (hsub _ h)⟩,
    ⟨?_, fun x hx => B.ok x (hsub x hx)⟩⟩
  · have h' : some (c.step i).state = some c' := h; cases h'; exact hlc
  · rcases hcov e hlt (L.covered e he hlt) with h | h | ⟨x, hx, hc⟩
    · exact .inr (.inl h)
    · exact .inr (.inr (.inl h))
    · exact .inr (.inr (.inr ⟨_, rfl, x, hx, hc⟩))
  · rcases h with ⟨c', hc', x, hx, t, hr⟩ | ⟨t, hm⟩ | ⟨t, hm⟩ | ⟨t, hm⟩ | ⟨t, tops, hm⟩
    · have h' : some (c.step i).state = some c' := hc'; cases h'
      rcases hr with hr | hr
      · exact cq.1 x hx _ hr P rfl
      · exact cq.1 x hx _ hr P rfl
    · rcases List.mem_append.mp hm with hm | hm
      · exact L.replyPos P (.inr (.inl ⟨t, hm⟩))
      · exact cq.2 _ (Array.mem_toList_iff.mp hm) t P rfl
    · exact L.replyPos P (.inr (.inr (.inl ⟨t, hsub _ hm⟩)))
    · exact L.replyPos P (.inr (.inr (.inr (.inl ⟨t, hm⟩))))
    · exact L.replyPos P (.inr (.inr (.inr (.inr ⟨t, tops, hm⟩))))
  · -- a first launch's state: one that was on its way, or the stepped core's head's
    obtain ⟨t, st, rfl, hm | ⟨b, hm⟩ | hm | ⟨tops, hm⟩ | ⟨c', hc', x, hx, b, f, hr⟩⟩ := h
    · exact L.firstPos _ ⟨t, st, rfl, .inl (hsub _ hm)⟩
    · rcases List.mem_append.mp hm with hm | hm
      · exact L.firstPos _ ⟨t, st, rfl, .inr (.inl ⟨b, hm⟩)⟩
      · obtain ⟨ρ, hρ, hmt⟩ := hem _ (Array.mem_toList_iff.mp hm) (by simp [Effect.token?])
        cases ρ with
        | firstLaunchCommit t' b' st' f' =>
          obtain ⟨_, _, rfl⟩ := hmt
          obtain ⟨op, rest, hq⟩ := head_of_running hρ
          exact cq.1 _ (by rw [hq]; exact List.mem_cons_self ..) _ rfl _ rfl
        | _ => simp [Matches] at hmt
    · exact L.firstPos _ ⟨t, st, rfl, .inr (.inr (.inl hm))⟩
    · exact L.firstPos _ ⟨t, st, rfl, .inr (.inr (.inr (.inl ⟨tops, hm⟩)))⟩
    · have h' : some (c.step i).state = some c' := hc'; cases h'
      exact cq.1 x hx _ hr _ rfl
  · rw [itemsLen_after A, tokenCount_items]
    rcases hone with h | ⟨rfl, h⟩
    · rw [h]; simpa using htc
    · rw [h]; exact B.one

theorem awaits_of_running {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) : c.awaits ρ.token = true := by
  obtain ⟨op, rest, hq⟩ := head_of_running h
  unfold State.awaits; rw [hq]; simp

theorem item_of_token {i : Input Unit} {t : Token} (h : i.token? = some t) : ∃ k, i.item? = some (t, k) := by
  cases i <;> simp [Input.token?] at h <;> subst h <;> exact ⟨_, rfl⟩

theorem itemsLen_deliver {w : World} {k : Nat} {inp : Input Unit} (hk : w.inbox[k]? = some inp) {x : Token × Cls}
    (hx : inp.item? = some x) : ({ w with inbox := w.inbox.eraseIdx k } : World).items.length + 1 = w.items.length := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at hk
  have hl := length_filterMap_split l1 l2 inp Input.item?
  rw [hx] at hl; simp only [Option.isSome_some, ite_true] at hl
  simp only [World.items, List.length_append]
  rw [h2, h1, hl]; omega

/-- The rows' cover, as `linv_feed` takes it: owed resets and pushes as they were. -/
theorem cover_of_row {w : World} {c : State Unit} (hcore : w.core = some c) {I' : List (Input Unit)}
    {st : State Unit} (hrow : ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC I' st e) :
    ∀ e, w.store.pts < e.pts → Covered w e → (0 < w.owedResets ∧ e.pts ≤ w.dropMark) ∨
      (∃ p ∈ w.pushes, e.group ∈ p ∨ UpdateGroup.reset ∈ p) ∨ ∃ x ∈ st.queue, EntryCovers I' st x e := by
  intro e hlt h
  rcases h with h | h | h | ⟨c', hc', h⟩
  · rw [hcore] at h; cases h
  · exact .inl h
  · exact .inr (.inl h)
  · rw [hcore] at hc'; cases hc'; exact .inr (.inr (hrow e hlt h))

/-- The app's core takes an input from its inbox: the one item on its way, the running head's. -/
theorem linv_deliver {w : World} (L : LInv w) (B : LInbox w) (hsl : 0 < w.limits.differenceSlice) {c : State Unit}
    (hcore : w.core = some c) {k : Nat}
    {inp : Input Unit} (hk : w.inbox[k]? = some inp)
    (inv' : Inv ({ w with inbox := w.inbox.eraseIdx k }.feed inp)) :
    LInv ({ w with inbox := w.inbox.eraseIdx k }.feed inp) ∧ LInbox ({ w with inbox := w.inbox.eraseIdx k }.feed inp) := by
  have hmem : inp ∈ w.inbox := List.mem_of_getElem? hk
  have ci := L.inv.app.inv c hcore
  have lc := L.core c hcore
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens inp hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hin : (t, cls) ∈ w.items := mem_items.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨inp, hmem, hitem⟩))))
  obtain ⟨ρ, hrun, hρ⟩ := lc.items _ hin
  simp only [Prod.mk.injEq] at hρ; obtain ⟨rfl, rfl⟩ := hρ
  have hnoItems : ({ w with inbox := w.inbox.eraseIdx k } : World).items = [] := by
    have := itemsLen_deliver hk hitem; have := B.one
    exact List.eq_nil_of_length_eq_zero (by omega)
  have haw := awaits_of_running hrun
  have em := emits_step ci.queue ci.wf inp (fun gs src h => by subst h; simp [Input.token?] at ht)
  have htc : tokenCount (c.step inp).effects ≤ 1 := em.one
  have htl : ∀ t P, inp = .answered t (.differenceTooLong P) → 1 ≤ P :=
    fun t P h => L.replyPos P (.inr (.inr (.inl ⟨t, h ▸ hmem⟩)))
  have hts : ∀ t st, inp = .answered t (.firstPage st) → 1 ≤ st.pts :=
    fun t st h => L.firstPos _ ⟨t, st, rfl, .inl (h ▸ hmem)⟩
  have hok := B.ok inp hmem
  have feed := linv_feed L B hcore inp (w.inbox.eraseIdx k) w.pushes w.owedResets w.nextLegacyId inv'
    (fun x hx => mem_eraseIdx hx) htc (.inl hnoItems) htl hts em.running
  have A : ∀ E : List (Effect Unit), E = (c.step inp).effects.toList →
      After ({ w with inbox := w.inbox.eraseIdx k } : World) (fedWorld w (w.inbox.eraseIdx k) w.pushes w.owedResets
        w.nextLegacyId (c.step inp)) E := fun E hE => hE ▸ ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  have hcovf := fun {st : State Unit} (h : ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC (w.inbox.eraseIdx k) st e) =>
    cover_of_row hcore h
  cases inp with
  | pollInputs t' inputs =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .readInputs t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.pollInputs t' inputs) = c.onPollInputs inputs := by simp only [State.step, haw, ite_true]
    have r := row_read (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun hok (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | answered t' a =>
    obtain ⟨t0, req, f, rfl⟩ : ∃ t0 req f, ρ = .request t0 req f := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.answered t' a) = c.onAnswered a := by simp only [State.step, haw, ite_true]
    have r := row_answered (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun hmem
      (L.noAuthDup _ a hmem) hsl (fun b l h => ci.answers _ a hmem b l f (by rw [hrun, h])) (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | committed t' res =>
    obtain ⟨t0, after, rfl⟩ : ∃ t0 after, ρ = .commit t0 after := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.committed t' res) = c.onCommitted res := by simp only [State.step, haw, ite_true]
    have r := row_committed (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun hmem hok (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | timerFired t' =>
    have hcls : ρ.cls = .timer := by
      simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hitem; exact hitem.2.symm
    simp only [Input.token?, Option.some.injEq] at ht; subst ht
    have heq : c.step (.timerFired ρ.token) = c.onTimer := by simp only [State.step, haw, ite_true]
    have r := row_timer (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun hcls (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | resetDone t' st =>
    -- the head runs the reset or a first launch's (M8a): `resetDone` answers both
    have hcls : ρ.cls = .reset := by
      simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hitem; exact hitem.2.symm
    cases ρ with
    | reset t0 P =>
      simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
      simp only [Running.token] at haw
      have heq : c.step (.resetDone t' st) = c.onResetDone st := by simp only [State.step, haw, ite_true]
      have r := row_resetDone (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun hok
        (A _ (by rw [heq]))
      rw [← heq] at r
      exact feed r.1 (hcovf r.2)
    | firstLaunchCommit t0 st0 f0 =>
      simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
      simp only [Running.token] at haw
      have heq : c.step (.resetDone t' st) = c.onResetDone st := by simp only [State.step, haw, ite_true]
      have r := row_firstLaunchDone (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun hok
        (A _ (by rw [heq]))
      rw [← heq] at r
      exact feed r.1 (hcovf r.2)
    | _ => simp [Running.cls] at hcls
  | dispatched t' inc =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .dispatch t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.dispatched t' inc) = c.onDispatched inc := by simp only [State.step, haw, ite_true]
    have r := row_dispatched (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun inc (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | chainEnded t' taken =>
    obtain ⟨t0, evs, rfl⟩ : ∃ t0 evs, ρ = .endChain t0 evs := by
      cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.chainEnded t' taken) = c.onChainEnded taken := by simp only [State.step, haw, ite_true]
    have r := row_chainEnded (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun taken (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | customDone t' =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .custom t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.customDone t') = c.onCustomDone := by simp only [State.step, haw, ite_true]
    have r := row_customDone (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | probed t' =>
    obtain ⟨t0, rfl⟩ : ∃ t0, ρ = .probe t0 := by cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
    simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
    simp only [Running.token] at haw
    have heq : c.step (.probed t') = c.onProbed := by simp only [State.step, haw, ite_true]
    have r := row_probed (w' := { w with inbox := w.inbox.eraseIdx k }) lc ci.wf rfl hnoItems hrun (A _ (by rw [heq]))
    rw [← heq] at r
    exact feed r.1 (hcovf r.2)
  | _ => simp [Input.token?] at ht

/-- Without a core, nothing is on its way for the app. -/
theorem items_nil_of_down {w : World} (inv : Inv w) (h : w.core = none) : w.items = [] := by
  have pr := inv.app; rw [h] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  have ri := inv.resets; rw [h] at ri
  obtain ⟨h1, h2⟩ := ri.idle rfl
  obtain ⟨h3, h4⟩ := ri.firstIdle rfl
  simp [World.items, he, hr, hi, ht, h1, h2, h3, h4]

/-- A world with another channel world. -/
def withChan (w : World) (cw : ChannelWorld) : World := { w with chan := cw }

/-- The launch: the app's core takes `launched`; the channel machine starts beside it (and resets the owed channels). -/
theorem launched_shape (w : World) : ∃ cw, w.launched =
    withChan (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched)) cw := by
  have hf : ({ w with core := some (Account.initial w.policy) } : World).feed .launched =
      fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched) := by
    simp only [World.feed, fedWorld]
  unfold World.launched
  dsimp only
  rw [hf]
  split
  · exact channelsStarted_keeps (fun v => ∃ cw, v = withChan (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId
      ((Account.initial w.policy : State Unit).step .launched)) cw)
      (fun v cw ⟨cw', h⟩ => ⟨cw, by rw [h]; rfl⟩) ⟨_, rfl⟩
  · exact ⟨_, rfl⟩

/-- The launch's account side: a fresh core polls, which covers every entry. -/
theorem linv_launchFed {w : World} (L : LInv w) (B : LInbox w) (hcore : w.core = none)
    (inv' : Inv (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched))) :
    LInv (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched)) ∧
      LInbox (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched)) := by
  have hnoItems := items_nil_of_down L.inv hcore
  have pr := L.inv.app; rw [hcore] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  let c0 : State Unit := Account.initial w.policy
  have hl : fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId ((Account.initial w.policy : State Unit).step .launched) =
      fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId (c0.step .launched) := rfl
  have A : After w (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId (c0.step .launched))
      (c0.onLaunched).effects.toList := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  obtain ⟨lc, cov⟩ := row_launched hnoItems w.policy A
  have cq := cq_step (Q := fun P => 1 ≤ P) c0 .launched (fun _ _ h => by cases h) (fun _ _ h => by cases h)
    (fun x hx => by simp [c0, Account.initial] at hx)
  have hfl : w.firstLaunches = [] ∧ w.firstLaunchAnswers = [] := L.inv.resets.firstIdle hcore
  have htc : tokenCount (c0.step .launched).effects ≤ 1 :=
    (emits_step (s := w.server) (by simp [c0, Account.initial, QueueGenuine]) (by simp [c0, Account.initial, WF, QueueWF])
      .launched (fun _ _ h => by cases h)).one
  rw [hl] at inv' ⊢
  refine ⟨⟨inv', L.ptsPos, fun c h => ?_, fun e _ hlt => ?_, fun t a h => ?_, fun P h => ?_, fun P h => ?_, L.dropLe,
    fun t a h => by have : Input.answered t a ∈ w.inbox := h; rw [hi] at this; cases this⟩, ⟨?_, fun x hx => ?_⟩⟩
  · have h' : some (c0.step .launched).state = some c := h; cases h'; exact lc
  · obtain ⟨y, hy, hc⟩ := cov e hlt
    exact .inr (.inr (.inr ⟨_, rfl, y, hy, hc⟩))
  · have : Input.answered t a ∈ w.inbox := h; rw [hi] at this; cases this
  · rcases h with ⟨c', hc', x, hx, t, hr⟩ | ⟨t, hm⟩ | ⟨t, hm⟩ | ⟨t, hm⟩ | ⟨t, tops, hm⟩
    · have h' : some (c0.step .launched).state = some c' := hc'; cases h'
      rcases hr with hr | hr
      · exact cq.1 x hx _ hr P rfl
      · exact cq.1 x hx _ hr P rfl
    · rcases List.mem_append.mp hm with hm | hm
      · rw [he] at hm; cases hm
      · exact cq.2 _ (Array.mem_toList_iff.mp hm) t P rfl
    · have : Input.answered t (.differenceTooLong P) ∈ w.inbox := hm; rw [hi] at this; cases this
    · exact L.replyPos P (.inr (.inr (.inr (.inl ⟨t, hm⟩))))
    · exact L.replyPos P (.inr (.inr (.inr (.inr ⟨t, tops, hm⟩))))
  · obtain ⟨t, st, rfl, hm | ⟨b, hm⟩ | hm | ⟨tops, hm⟩ | ⟨c', hc', x, hx, b, f, hr⟩⟩ := h
    · have : Input.answered t (.firstPage st) ∈ w.inbox := hm; rw [hi] at this; cases this
    · rcases List.mem_append.mp hm with hm | hm
      · rw [he] at hm; cases hm
      · obtain ⟨ρ, hρ, hmt⟩ := (emits_step (s := w.server) (by simp [c0, Account.initial, QueueGenuine])
          (by simp [c0, Account.initial, WF, QueueWF]) .launched (fun _ _ h => by cases h)).running _
          (Array.mem_toList_iff.mp hm) (by simp [Effect.token?])
        cases ρ with
        | firstLaunchCommit t' b' st' f' =>
          obtain ⟨_, _, rfl⟩ := hmt
          obtain ⟨op, rest, hq⟩ := head_of_running hρ
          exact cq.1 _ (by rw [hq]; exact List.mem_cons_self ..) _ rfl _ rfl
        | _ => simp [Matches] at hmt
    · have : (t, st) ∈ w.firstLaunches := hm; rw [hfl.1] at this; cases this
    · have : (t, st, tops) ∈ w.firstLaunchAnswers := hm; rw [hfl.2] at this; cases this
    · have h' : some (c0.step .launched).state = some c' := hc'; cases h'
      exact cq.1 x hx _ hr _ rfl
  · rw [itemsLen_after A, tokenCount_items, hnoItems]; exact Nat.le_trans (Nat.le_of_eq (Nat.zero_add _)) htc
  · have : x ∈ w.inbox := hx; rw [hi] at this; cases this

/-- An input no running head waits for (a push, a legacy input, the foreground): what was on its way still is, and the
step sends nothing new while a head runs. -/
theorem linv_feedOther {w : World} (L : LInv w) (B : LInbox w) {c : State Unit} (hcore : w.core = some c)
    (i : Input Unit) (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (inv' : Inv ({ w with inbox := w.inbox, pushes := P', owedResets := o, nextLegacyId := n }.feed i))
    (hna : ∀ ρ, ¬ Addressed ρ i) (hpush : ∀ gs src, i = .pushed gs src → Genuine w.server gs)
    (hans : ∀ t a, i ≠ .answered t a)
    (hlc : LCore (fedWorld w w.inbox P' o n (c.step i)) (c.step i).state)
    (hcov : ∀ e, w.store.pts < e.pts → Covered w e → (0 < o ∧ e.pts ≤ w.dropMark) ∨
      (∃ p ∈ P', e.group ∈ p ∨ UpdateGroup.reset ∈ p) ∨
      ∃ x ∈ (c.step i).state.queue, EntryCovers w.inbox (c.step i).state x e) :
    LInv ({ w with inbox := w.inbox, pushes := P', owedResets := o, nextLegacyId := n }.feed i) ∧
      LInbox ({ w with inbox := w.inbox, pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
  have ci := L.inv.app.inv c hcore
  have so := stepOk_app ci i hpush (fun t P h => absurd h (hans t _)) (fun t st h => absurd h (hans t _))
  refine linv_feed L B hcore i w.inbox P' o n inv' (fun x hx => hx) so.emits.one ?_ (fun t P h => absurd h (hans t _))
    (fun t st h => absurd h (hans t _)) so.emits.running hlc hcov
  cases hr : c.running? with
  | none => exact .inl (items_nil_of_idle (L.core c hcore) hr)
  | some ρ =>
    exact .inr ⟨rfl, tokenCount_zero (fun e he => (so.keeps ρ hr (hna ρ)).2 e he)⟩

/-- A move that leaves the app's side as it is and the stored pts no lower (the extension's). -/
theorem linv_extSame {w w' : World} (L : LInv w) (B : LInbox w) (inv' : Inv w') (hc : w'.core = w.core)
    (he : w'.effects = w.effects) (hr : w'.requests = w.requests) (hi : w'.inbox = w.inbox) (ht : w'.timers = w.timers)
    (hrs : w'.accountResets = w.accountResets) (has : w'.accountResetAnswers = w.accountResetAnswers)
    (hs : w'.server.accountLog = w.server.accountLog) (hpts : w.store.pts ≤ w'.store.pts) (hp : w'.pushes = w.pushes)
    (ho : w'.owedResets = w.owedResets) (hfl : w'.firstLaunches = w.firstLaunches := by rfl)
    (hfa : w'.firstLaunchAnswers = w.firstLaunchAnswers := by rfl)
    (hS : w'.store.state.isSome = w.store.state.isSome := by rfl) (hdt : w'.dropToken = w.dropToken := by rfl)
    (hdm : w'.dropMark = w.dropMark := by rfl) : LInv w' ∧ LInbox w' :=
  ⟨linv_ext L inv' hc he hr hi ht hrs has hs hpts hp ho hfl hfa hS hdt hdm,
    linbox_congr B (by simp only [World.items, he, hr, hi, ht, hrs, has, hfl, hfa]; exact Nat.le_refl _)
      (fun x hx => hi ▸ hx) hpts⟩

theorem linv_launch {w : World} (L : LInv w) (B : LInbox w) (hcore : w.core = none) (inv' : Inv w.launched) :
    LInv w.launched ∧ LInbox w.launched := by
  obtain ⟨cw, hl⟩ := launched_shape w
  rw [hl] at inv' ⊢
  unfold withChan at inv' ⊢
  have F := linv_launchFed L B hcore (inv_chan inv' _)
  exact linv_extSame F.1 F.2 inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl

theorem extFeed_app (w : World) (i : Input Unit) : (w.extFeed i).core = w.core ∧ (w.extFeed i).effects = w.effects ∧
    (w.extFeed i).requests = w.requests ∧ (w.extFeed i).inbox = w.inbox ∧ (w.extFeed i).timers = w.timers ∧
    (w.extFeed i).accountResets = w.accountResets ∧ (w.extFeed i).accountResetAnswers = w.accountResetAnswers ∧
    (w.extFeed i).server = w.server ∧ (w.extFeed i).store = w.store ∧ (w.extFeed i).pushes = w.pushes ∧
    (w.extFeed i).owedResets = w.owedResets := by
  unfold World.extFeed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem extFeed_firsts (w : World) (i : Input Unit) :
    (w.extFeed i).firstLaunches = w.firstLaunches ∧ (w.extFeed i).firstLaunchAnswers = w.firstLaunchAnswers := by
  unfold World.extFeed; split <;> exact ⟨rfl, rfl⟩

theorem extFeed_drops (w : World) (i : Input Unit) :
    (w.extFeed i).dropToken = w.dropToken ∧ (w.extFeed i).dropMark = w.dropMark := by
  unfold World.extFeed; split <;> exact ⟨rfl, rfl⟩

theorem mem_eraseIdx_or {α : Type} {l : List α} {i : Nat} {x q : α} (h : l[i]? = some x) (hq : q ∈ l) :
    q ∈ l.eraseIdx i ∨ q = x := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2]; rw [h1] at hq
  simp only [List.mem_append, List.mem_cons] at hq ⊢
  rcases hq with hq | rfl | hq
  · exact .inl (.inl hq)
  · exact .inr rfl
  · exact .inl (.inr hq)

/-- With a request on its way, no answer to its token is in the inbox: both would be items on their way (`LInbox.one`).
So a running poll whose request the server has not answered yet covers every entry for now, whenever it was sent. -/
theorem noAnswer_of_request {w : World} (B : LInbox w) {t : Token} {r : Request} (hr : (t, r) ∈ w.requests) :
    ∀ a, Input.answered t a ∉ w.inbox := by
  intro a ha
  have h1 : (t, Cls.req) ∈ w.requests.map (fun r => (r.1, Cls.req)) := List.mem_map.mpr ⟨_, hr, rfl⟩
  have h2 : (t, Cls.req) ∈ w.inbox.filterMap Input.item? := List.mem_filterMap.mpr ⟨_, ha, rfl⟩
  have hone := B.one
  simp only [World.items, List.length_append] at hone
  have l1 := List.length_pos_of_mem h1
  have l2 := List.length_pos_of_mem h2
  omega

/-- Every move keeps the liveness invariant. -/
theorem linv_step {w w' : World} (L : LInv w) (B : LInbox w) (hsl : 0 < w.limits.differenceSlice) (s : Step w w') :
    LInv w' ∧ LInbox w' := by
  have inv' := inv_step L.inv s
  obtain ⟨ch, h⟩ := s
  cases ch with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    refine ⟨linv_mutate L m, ?_⟩
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; unfold mutatedAs
    exact linbox_congr B (Nat.le_refl _) (fun x hx => hx) (Nat.le_refl _)
  | duplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨p, hp, rfl⟩ := h
    exact ⟨linv_appSame L inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) (fun q hq => List.mem_append_left _ hq)
      (Nat.le_refl _) rfl rfl rfl, linbox_congr B (Nat.le_refl _) (fun x hx => hx) (Nat.le_refl _)⟩
  | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨p, _, rfl⟩ := h
    exact ⟨linv_dropped L inv' rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl,
      linbox_congr B (Nat.le_refl _) (fun x hx => hx) (Nat.le_refl _)⟩
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h
    subst h
    exact ⟨linv_dropped L inv' rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl,
      linbox_congr B (Nat.le_refl _) (fun x hx => hx) (Nat.le_refl _)⟩
  | deliverPush i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨p, hp, rfl⟩ := h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox (w.pushes.eraseIdx i) w.owedResets w.nextLegacyId (c.step (.pushed p ())))
          (c.onPushed p ()).effects.toList := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_pushed lc p () A
      refine linv_feedOther L B hcore (.pushed p ()) (w.pushes.eraseIdx i) w.owedResets w.nextLegacyId inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h)
        (fun gs src h => by cases h; exact L.inv.pushes p (List.mem_of_getElem? hp)) (fun _ _ h => by cases h) lc' ?_
      intro e hlt hcv
      rcases hcv with h | h | ⟨q, hq, hg⟩ | ⟨c', hc', hx⟩
      · rw [hcore] at h; cases h
      · exact .inl h
      · rcases mem_eraseIdx_or hp hq with hq | rfl
        · exact .inr (.inl ⟨q, hq, hg⟩)
        · exact .inr (.inr (cov e hlt (.inr hg)))
      · rw [hcore] at hc'; cases hc'; exact .inr (.inr (cov e hlt (.inl hx)))
    · cases h
  | deliverReset =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes (w.owedResets - 1) w.nextLegacyId (c.step (.pushed #[.reset] ())))
          (c.onPushed #[.reset] ()).effects.toList := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_pushed lc #[.reset] () A
      refine linv_feedOther L B hcore (.pushed #[.reset] ()) w.pushes (w.owedResets - 1) w.nextLegacyId inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h)
        (fun gs src h => by cases h; intro g hg; simp at hg; exact .inl hg) (fun _ _ h => by cases h) lc' ?_
      intro e hlt hcv
      rcases hcv with h | h | h | ⟨c', hc', hx⟩
      · rw [hcore] at h; cases h
      · exact .inr (.inr (cov e hlt (.inr (.inr (by simp)))))
      · exact .inr (.inl h)
      · rw [hcore] at hc'; cases hc'; exact .inr (.inr (cov e hlt (.inl hx)))
    · cases h
  | deliverCoveredReset =>
    -- the head runs a getDifference answered after the latest drop: unanswered yet (its answer to come covers every
    -- entry), or sent after the drop (`dropCovers`)
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨_, c, t, b, l, f, hcore, hrun, hcase⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes (w.owedResets - 1) w.nextLegacyId
          (c.step (.pushed #[.coveredReset] ()))) (c.onPushed #[.coveredReset] ()).effects.toList :=
        ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_pushed lc #[.coveredReset] () A
      refine linv_feedOther L B hcore (.pushed #[.coveredReset] ()) w.pushes (w.owedResets - 1) w.nextLegacyId inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h)
        (fun gs src h => by cases h; intro g hg; simp at hg; exact .inr (.inl hg)) (fun _ _ h => by cases h) lc' ?_
      intro e hlt hcv
      rcases hcv with h | ⟨_, hle⟩ | h | ⟨c', hc', hx⟩
      · rw [hcore] at h; cases h
      · obtain ⟨op, rest, hq⟩ := head_of_running hrun
        have hv := lc.valid ⟨op, some (.request t (.getDifference b l) f)⟩ (by rw [hq]; exact List.mem_cons_self ..)
        cases op with
        | fetchDifference ev =>
          refine .inr (.inr (cov e hlt (.inl ⟨_, by rw [hq]; exact List.mem_cons_self .., ?_⟩)))
          simp only [EntryCovers]
          rcases hcase with ⟨r, hr⟩ | hdrop
          · exact fun a ha => absurd ha (noAnswer_of_request B hr a)
          · exact fun a ha => L.dropCovers t a ha hdrop e hlt hle
        | _ => simp [Entry.valid] at hv
      · exact .inr (.inl h)
      · rw [hcore] at hc'; cases hc'; exact .inr (.inr (cov e hlt (.inl hx)))
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact ⟨linv_perform L he inv', linbox_perform L B he⟩
  | answer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, h⟩ := h
      split at h
      · -- the batch's state (M8b): it waits for its pages
        rename_i st _ ha
        subst h
        dsimp only at ha
        subst ha
        exact ⟨linv_answerBatch L hr hans inv', linbox_answerBatch B hr s' st⟩
      · subst h
        have L0 := linv_answer L hr hans (inv_chan inv' w.chan)
        have B0 := linbox_reply B hr s' a
        exact linv_extSame L0 B0 inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, r⟩, hr, rfl⟩ := h
    exact ⟨linv_fail L hr inv', linbox_reply B hr _ _⟩
  | deliver i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hinput, rfl⟩ := h
      exact linv_deliver L B hsl hcore hinput inv'
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    exact ⟨linv_fire L ht inv', linbox_fire B ht⟩
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨linv_kill L inv', linbox_kill⟩
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      exact linv_launch L B (by simpa using hcn) inv'
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    exact ⟨linv_answerReset L hx (marks_setDelivered_listed _ _).1.log _ inv', linbox_answerReset B hx _ _ _⟩
  | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    exact ⟨linv_answerFirstPages L hx _ (marks_setDelivered_listed _ _).1.log inv',
      linbox_answerFirstPages B hx _ _⟩
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    by_cases hst : w.store.state.isSome = true
    · rw [if_pos hst] at inv' ⊢
      let S : Store := { w.store.accountResetWrite x.2.2 x.2.1 with
        channels := w.store.channels.resetDialogs w.server (((w.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) }
      have key : ∀ v, (∃ cw, v = commitResetW w i x S cw) → Inv v → LInv v ∧ LInbox v := by
        rintro v ⟨cw, rfl⟩ inv''
        exact ⟨linv_commitReset (S := S) L hx rfl hst cw inv'', linbox_commitReset (S := S) L B hx rfl cw⟩
      exact key _ (fold_ite_keeps (fun v => ∃ cw, v = commitResetW w i x S cw)
        (fun v cw ⟨cw', h⟩ => ⟨cw, by rw [h]; rfl⟩) _ _ _ ⟨_, rfl⟩) inv'
    · rw [if_neg hst] at inv' ⊢
      exact ⟨linv_commitResetSkip L hx _ inv', linbox_commitResetSkip L B hx _⟩
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    by_cases hc : w.store.state.isNone = true
    · rw [if_pos hc] at inv' ⊢
      have hn : w.store.state = none := Option.isNone_iff_eq_none.mp hc
      let S : Store := { w.store.firstLaunchTo x.2.2 x.2.1 with
        channels := w.store.channels.resetDialogs w.server (((w.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD []) }
      have key : ∀ v, (∃ cw, v = commitFirstW w i x S cw) → Inv v → LInv v ∧ LInbox v := by
        rintro v ⟨cw, rfl⟩ inv''
        refine ⟨linv_commitFirstLaunch (S := S) L hx hn rfl rfl cw inv'', linbox_commitFirstW (S := S) L B hx (fun _ => ?_) cw⟩
        exact L.firstPos _ ⟨x.1, x.2.1, rfl, .inr (.inr (.inr (.inl ⟨x.2.2, List.mem_of_getElem? hx⟩)))⟩
      refine key _ (fold_ite_keeps (fun v => ∃ cw, v = commitFirstW w i x S cw)
        (fun v cw ⟨cw', h⟩ => ⟨cw, by rw [h]; rfl⟩) _ _ _ ?_) inv'
      split
      · exact ⟨_, rfl⟩
      · exact channelsStarted_keeps (fun v => ∃ cw, v = commitFirstW w i x S cw)
          (fun v cw ⟨cw', h⟩ => ⟨cw, by rw [h]; rfl⟩) ⟨_, rfl⟩
    · rw [if_neg hc] at inv' ⊢
      exact ⟨linv_commitFirstLaunchSkip L hx _ inv', linbox_commitFirstW L B hx L.ptsPos _⟩
  | extLaunch =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩ := extFeed_app { w with ext := some (Account.initial _) } .launched
      exact linv_extSame L B inv' h1 h2 h3 h4 h5 h6 h7 (by rw [h8]) (by rw [h9]; exact Nat.le_refl _) h10 h11
        (extFeed_firsts _ _).1 (extFeed_firsts _ _).2 (by rw [h9]) (extFeed_drops _ _).1 (extFeed_drops _ _).2
    · cases h
  | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
    cases e with
    | commit t p =>
      obtain ⟨c, hext⟩ := core_of_mem L.inv.ext hmem
      obtain ⟨shape, _, hreach⟩ := L.inv.shape
      have hpok := ((L.inv.ext.inv c hext).commitHead t p hmem).2
      have facts := commit_ok hreach L.inv.store hpok
      exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl facts.2.2.2.2.1 rfl rfl (hS := by
        show ((w.store.commit p).store.state).isSome = w.store.state.isSome
        cases hn : w.store.state with
        | none => rw [commit_state_none hpok hn]
        | some s0 =>
          cases hc' : (w.store.commit p).store.state with
          | some _ => rfl
          | none => have := (store_commit_frame w.store p).2 hc'; rw [hn] at this; cases this)
    | _ => exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      obtain ⟨hs, _⟩ := answerOf_spec hans
      exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl (by rw [hs]) (Nat.le_refl _) rfl rfl
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, r⟩, hr, rfl⟩ := h
    exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
  | extDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hinput, rfl⟩ := h
      obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩ :=
        extFeed_app { w with extInbox := w.extInbox.eraseIdx i } input
      exact linv_extSame L B inv' h1 h2 h3 h4 h5 h6 h7 (by rw [h8]) (by rw [h9]; exact Nat.le_refl _) h10 h11
        (extFeed_firsts _ _).1 (extFeed_firsts _ _).2 (by rw [h9]) (extFeed_drops _ _).1 (extFeed_drops _ _).2
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
  | foreground =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId (c.step (.storeChanged w.store.state)))
          [] := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      by_cases hs : w.store.state = none
      · obtain ⟨lc', cov⟩ := row_storeChanged_none lc hs A
        exact linv_feedOther L B hcore _ w.pushes w.owedResets w.nextLegacyId inv'
          (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
          (cover_of_row hcore cov)
      · obtain ⟨st, hst⟩ : ∃ st, w.store.state = some st := by
          cases h' : w.store.state with
          | none => exact absurd h' hs
          | some st => exact ⟨st, rfl⟩
        have hpts : st.pts = w.store.pts := (pts_of_state hst).symm
        obtain ⟨lc', cov⟩ := row_storeChanged lc (L.inv.app.inv c hcore).wf hst hpts A
        exact linv_feedOther L B hcore _ w.pushes w.owedResets w.nextLegacyId inv'
          (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
          (cover_of_row hcore cov)
    · cases h
  | addCustom =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes w.owedResets (w.nextLegacyId + 1)
          (c.step (.customAdded w.nextLegacyId))) (c.append (.custom w.nextLegacyId)).start.effects.toList :=
        ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_append lc (.custom w.nextLegacyId) (by rw [barrierCount_append _ _ rfl]; exact lc.barriers) A
      exact linv_feedOther L B hcore _ w.pushes w.owedResets _ inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
        (cover_of_row hcore cov)
    · cases h
  | addBarrier =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes w.owedResets (w.nextLegacyId + 1)
          (c.step (.barrierAdded w.nextLegacyId))) (c.onBarrierAdded w.nextLegacyId).effects.toList :=
        ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_barrierAdded lc w.nextLegacyId A
      exact linv_feedOther L B hcore _ w.pushes w.owedResets _ inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
        (cover_of_row hcore cov)
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId (c.step (.barrierRemoved sub))) [] :=
        ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_barrierRemoved lc sub A
      exact linv_feedOther L B hcore _ w.pushes w.owedResets w.nextLegacyId inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
        (cover_of_row hcore cov)
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.some.injEq] at h; subst h
      have lc := L.core c hcore
      have A : After w (fedWorld w w.inbox w.pushes w.owedResets w.nextLegacyId (c.step (.prebuiltAdded ())))
          (c.append (.replayPrebuilt ())).start.effects.toList := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      obtain ⟨lc', cov⟩ := row_append lc (.replayPrebuilt ()) (by rw [barrierCount_append _ _ rfl]; exact lc.barriers) A
      exact linv_feedOther L B hcore _ w.pushes w.owedResets w.nextLegacyId inv'
        (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
        (cover_of_row hcore cov)
    · cases h
  | chDropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ⟨linv_dropped L inv' rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl,
      linbox_congr B (Nat.le_refl _) (fun x hx => hx) (Nat.le_refl _)⟩
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      rw [chFeed_chan] at inv' ⊢
      exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
    · cases h
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl (marks_chAnswerOf hans).1.log (Nat.le_refl _) rfl rfl
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled =>
      let W0 : World := { w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } }
      have L0 : LInv W0 ∧ LInbox W0 :=
        linv_extSame L B (inv_chan L.inv _) rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
      show LInv (W0.feed (.channelResetsEnded none)) ∧ LInbox (W0.feed (.channelResetsEnded none))
      cases hcore : w.core with
      | none =>
        have hf : W0.feed (.channelResetsEnded none) = W0 := by simp only [World.feed, W0, hcore]
        rw [hf]; exact L0
      | some c =>
        have hcore0 : W0.core = some c := hcore
        have lc := L0.1.core c hcore0
        have A : After W0 (fedWorld W0 W0.inbox W0.pushes W0.owedResets W0.nextLegacyId
            (c.step (.channelResetsEnded none))) (c.onChannelResetsEnded none).effects.toList :=
          ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
        obtain ⟨lc', cov⟩ := row_channelResetsEnded lc A
        exact linv_feedOther L0.1 L0.2 hcore0 _ W0.pushes W0.owedResets W0.nextLegacyId inv'
          (fun ρ h => by cases ρ <;> simp [Addressed] at h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) lc'
          (cover_of_row hcore0 cov)
    | _ => exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; rw [chFeed_chan] at inv' ⊢;
         exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl)
      | (subst h; exact linv_extSame L B inv' rfl rfl rfl rfl rfl rfl rfl rfl (Nat.le_refl _) rfl rfl)
      | cases h

theorem linv_of_reachable {w : World} (h : Reachable w) : LInv w ∧ LInbox w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit hnd _ _ =>
    exact ⟨linv_initial hnd baseDate limits policy ptsTotalLimit, linbox_initial baseDate limits policy ptsTotalLimit⟩
  | fresh shape baseDate limits policy ptsTotalLimit resetPage hnd _ _ =>
    exact ⟨linv_fresh hnd baseDate limits policy ptsTotalLimit resetPage,
      linbox_fresh baseDate limits policy ptsTotalLimit resetPage⟩
  | step hr s ih => exact linv_step ih.1 ih.2 (slicePos_of_reachable hr) s

/-! ### A terminal world is synced -/

/-- A terminal world watches nothing: an unwatch would be a quiescent step. -/
theorem terminal_watches {w : World} (t : Terminal w) : w.chan.watches = [] := by
  cases hw : w.chan.watches with
  | nil => rfl
  | cons x rest =>
    exfalso
    have hn : w.next (.unwatch 0) = some ({ w with chan := { w.chan with watches := w.chan.watches.eraseIdx 0 } }.chFeed
        (.unwatched ⟨x⟩)) := by simp [World.next, hw]
    exact t _ (quiescent_of (.unwatch 0) rfl (.inr rfl) hn)

/-- A world with no quiescent step left: the app's core is up, its queue empty, no push on its way. -/
theorem terminal_idle {w : World} (h : Reachable w) (t : Terminal w) :
    ∃ c, w.core = some c ∧ c.queue = [] ∧ w.pushes = [] ∧ w.owedResets = 0 := by
  have L := (linv_of_reachable h).1
  have hwat := terminal_watches t
  have no : ∀ c, c.quiescent = true → w.next c = none := by
    intro c hq
    cases hn : w.next c with
    | none => rfl
    | some w' => exact absurd (quiescent_of c hq (.inl hwat) hn) (t w')
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | some c => exact ⟨c, rfl⟩
    | none => have := no .launch rfl; simp [World.next, hc] at this
  have hpush : w.pushes = [] := by
    cases hp : w.pushes with
    | nil => rfl
    | cons p _ => have := no (.deliverPush 0) rfl; simp [World.next, hcore, hp] at this
  have hreset : w.owedResets = 0 := by
    have := no .deliverReset rfl; simp [World.next, hcore] at this; omega
  have heff : w.effects = [] := by
    cases he : w.effects with
    | nil => rfl
    | cons e _ => have := no (.perform 0) rfl; simp [World.next, he] at this
  have hreq : w.requests = [] := by
    cases hr : w.requests with
    | nil => rfl
    | cons r _ =>
      have := no (.answer 0) rfl
      simp only [World.next, hr, List.getElem?_cons_zero] at this
      have hs := answerOf_some w r.2
      rw [Option.map_eq_none_iff] at this; rw [this] at hs; cases hs
  have hinbox : w.inbox = [] := by
    cases hi : w.inbox with
    | nil => rfl
    | cons i _ => have := no (.deliver 0) rfl; simp [World.next, hcore, hi] at this
  have htimers : w.timers = [] := by
    cases ht : w.timers with
    | nil => rfl
    | cons t _ => have := no (.fire 0) rfl; simp [World.next, ht] at this
  have hresets : w.accountResets = [] := by
    cases hr : w.accountResets with
    | nil => rfl
    | cons r _ => have := no (.answerAccountReset 0) rfl; simp [World.next, hr] at this
  have hanswers : w.accountResetAnswers = [] := by
    cases ha : w.accountResetAnswers with
    | nil => rfl
    | cons a _ => have := no (.commitAccountReset 0) rfl; simp [World.next, ha] at this
  have hfirsts : w.firstLaunches = [] := by
    cases hr : w.firstLaunches with
    | nil => rfl
    | cons r _ => have := no (.answerFirstPages 0) rfl; simp [World.next, hr] at this
  have hfanswers : w.firstLaunchAnswers = [] := by
    cases ha : w.firstLaunchAnswers with
    | nil => rfl
    | cons a _ => have := no (.commitFirstLaunch 0) rfl; simp [World.next, ha] at this
  have hitems : w.items = [] := by
    simp [World.items, heff, hreq, hinbox, htimers, hresets, hanswers, hfirsts, hfanswers]
  have lc := L.core c hcore
  have hqueue : c.queue = [] := by
    cases hq : c.queue with
    | nil => rfl
    | cons x rest =>
      obtain ⟨ρ, hρ⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hq]; simp))
      have := lc.pending ρ hρ; rw [hitems] at this; cases this
  exact ⟨c, hcore, hqueue, hpush, hreset⟩

/-- A world with no quiescent step left has a state stored: an idle core has a projection (M8a). -/
theorem terminal_state {w : World} (h : Reachable w) (t : Terminal w) : w.store.state.isSome = true := by
  have L := (linv_of_reachable h).1
  obtain ⟨c, hcore, hqueue, -, -⟩ := terminal_idle h t
  have lc := L.core c hcore
  cases hs : w.store.state with
  | some _ => rfl
  | none => exact absurd hqueue (lc.storedQueued (lc.projNone hs))

/-- A world with no quiescent step left is synced: nothing is pending, so the app's queue is empty and no entry above
the stored pts is covered, so there is none. -/
theorem terminal_synced {w : World} (h : Reachable w) (t : Terminal w) : Synced w := by
  have L := (linv_of_reachable h).1
  obtain ⟨c, hcore, hqueue, hpush, hreset⟩ := terminal_idle h t
  have hnone : ∀ e ∈ w.server.accountLog, ¬ w.store.pts < e.pts := by
    intro e he hlt
    rcases L.covered e he hlt with hn | ⟨ho, _⟩ | ⟨p, hp, _⟩ | ⟨c', hc', x, hx, _⟩
    · rw [hcore] at hn; cases hn
    · omega
    · rw [hpush] at hp; cases hp
    · rw [hcore] at hc'; cases hc'; rw [hqueue] at hx; cases hx
  apply synced_of_agrees L.inv
  obtain ⟨shape, _, hreach⟩ := L.inv.shape
  have hle := L.inv.store.ptsLe
  rcases Nat.lt_or_ge w.store.pts w.server.pts with hlt | hge
  · -- an idle core has a projection, so the store has a state
    obtain ⟨e, he, hlt'⟩ := (log_chain hreach).above (L.ptsPos (terminal_state h t)) hlt
    exact absurd hlt' (hnone e he)
  · omega

/-! ### A session reset the running poll will answer adds no poll (launch sync time, Part 2) -/

/-- A group that gives a kind nothing leaves the kind's items as they are, wherever it sits in a batch. -/
theorem flatMap_coveredReset {β : Type} (f : UpdateGroup Unit → List β) (hf : f .coveredReset = [])
    (a b : Array (UpdateGroup Unit)) :
    (a ++ #[UpdateGroup.coveredReset] ++ b).toList.flatMap f = (a ++ b).toList.flatMap f := by
  simp [List.flatMap_append, hf]

/-- A covered reset sequences as nothing: a batch holding one, wherever it sits, sequences as the batch without it
(no span, not `isReset`). -/
theorem sequence_coveredReset (st : AccountState) (a b : Array (UpdateGroup Unit)) :
    sequence st (a ++ #[UpdateGroup.coveredReset] ++ b) = sequence st (a ++ b) := by
  have hp := flatMap_coveredReset groupPtsSpans rfl a b
  have hq := flatMap_coveredReset groupQtsSpans rfl a b
  have hc := flatMap_coveredReset groupContainers rfl a b
  have hd := flatMap_coveredReset groupDated rfl a b
  have hr : (a ++ #[UpdateGroup.coveredReset] ++ b).any UpdateGroup.isReset = (a ++ b).any UpdateGroup.isReset := by
    simp [UpdateGroup.isReset]
  unfold sequence ptsSpans qtsSpans containers datedUpdates datedPeers firstDate datedGroups
  rw [hp, hq, hc, hd, hr]

/-- So the batch's follow-up is the one it has without the covered reset: no poll after the chain for it. -/
theorem followUp_coveredReset (st : AccountState) (a b : Array (UpdateGroup Unit)) :
    (sequence st (a ++ #[UpdateGroup.coveredReset] ++ b)).followUp = (sequence st (a ++ b)).followUp := by
  rw [sequence_coveredReset]

/-- Absorbing a push adds no getDifference: every one in the queue after it was in the queue before. -/
theorem absorb_fetch (gs : Array (UpdateGroup Unit)) (src : Unit) {ev : Array Unit} :
    ∀ (q : List (Entry Unit)) (x : Entry Unit), x ∈ absorb q gs src → x.op = .fetchDifference ev → x ∈ q
  | [], x, hx, hop => by
    simp only [absorb, List.mem_singleton] at hx; subst hx; cases hop
  | [e], x, hx, hop => by
    rw [absorb_single] at hx
    obtain ⟨op, r⟩ := e
    cases op <;> simp only [List.mem_singleton, List.mem_cons, List.not_mem_nil, or_false] at hx <;>
      first
      | (subst hx; exact List.mem_singleton_self _)
      | (subst hx; cases hop)
      | (rcases hx with rfl | rfl; exact List.mem_singleton_self _; cases hop)
  | e :: e' :: rest, x, hx, hop => by
    rw [absorb_cons_cons] at hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact List.mem_cons_self ..
    · exact List.mem_cons_of_mem _ (absorb_fetch gs src (e' :: rest) x hx hop)

/-- A session reset the running poll will answer adds no poll (launch sync time, Part 2): after `deliverCoveredReset`
every getDifference the app's core holds is one it held before, and the batch the reset joins sequences as without it
(`sequence_coveredReset`), so its commit is followed by no poll either. -/
theorem covered_reset_no_poll {w w' : World} (h : w.next .deliverCoveredReset = some w') :
    ∃ c c', w.core = some c ∧ w'.core = some c' ∧
      ∀ x ∈ c'.queue, ∀ ev, x.op = .fetchDifference ev → x ∈ c.queue := by
  simp only [World.next] at h
  split at h
  · rename_i hcs
    obtain ⟨_, c, t, b, l, f, hcore, hrun, _⟩ := coveredResetReady_spec hcs
    simp only [Option.some.injEq] at h; subst h
    -- the head runs: the reset is absorbed behind it and nothing starts
    have hrun' : ({ c with queue := absorb c.queue #[.coveredReset] () } : State Unit).running? =
        some (.request t (.getDifference b l) f) := by
      unfold State.running?; rw [running_absorb]; exact hrun
    have hstep : (c.step (.pushed #[.coveredReset] ())).state =
        ({ c with queue := absorb c.queue #[.coveredReset] () } : State Unit) := by
      show ({ c with queue := absorb c.queue #[.coveredReset] () } : State Unit).start.state = _
      rw [start_running hrun']; rfl
    refine ⟨c, (c.step (.pushed #[.coveredReset] ())).state, hcore, by simp only [World.feed, hcore], ?_⟩
    intro x hx ev hop
    rw [hstep] at hx
    exact absorb_fetch _ _ c.queue x hx hop
  · cases h

end Proofs

import Proofs.World.LivenessMeasure
import Proofs.World.ChannelLatent

/-! The account's measure with the channel-reset context's latent unit (M3 Task 4, `task4-design.md`): `World.acct`
is `World.measure` and one unit while the app's core awaits the context. Every quiescent step of the account lowers
it (`acct_step`); a channel step never raises it (`acct_channel`): the context's end spends the latent unit on its
status effect. -/

namespace Proofs

open Model SyncCore SyncCore.Account

def _root_.Model.World.latent (w : World) : Nat :=
  match w.core with
  | some c => if c.channelResets = .awaiting then 1 else 0
  | none => 0

def _root_.Model.World.acct (w : World) : Nat := w.measure + w.latent

/-- The account's measure reads the app's core through its queue only. -/
theorem measure_queue {w W : World} (hq : W.core.map (·.queue) = w.core.map (·.queue)) (he : W.effects = w.effects)
    (hr : W.requests = w.requests) (hi : W.inbox = w.inbox) (ht : W.timers = w.timers) (hp : W.pushes = w.pushes)
    (ho : W.owedResets = w.owedResets) (hrs : W.accountResets = w.accountResets)
    (has : W.accountResetAnswers = w.accountResetAnswers) (hfs : W.firstLaunches = w.firstLaunches)
    (hfa : W.firstLaunchAnswers = w.firstLaunchAnswers) (hx : W.ext = w.ext) (hxe : W.extEffects = w.extEffects)
    (hxr : W.extRequests = w.extRequests) (hxi : W.extInbox = w.extInbox) (hxt : W.extTimers = w.extTimers)
    (hs : W.store.state = w.store.state) (hv : W.server.pts = w.server.pts) : W.measure = w.measure := by
  have hfl : W.floor = w.floor := by
    simp only [World.floor]
    have : (W.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts) =
        w.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts := by
      have h1 : (W.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts) =
          (W.core.map (·.queue)).map fun q => q.filterMap fun e => e.running.bind runningReplyPts := by
        cases W.core <;> rfl
      have h2 : (w.core.map fun c => c.queue.filterMap fun e => e.running.bind runningReplyPts) =
          (w.core.map (·.queue)).map fun q => q.filterMap fun e => e.running.bind runningReplyPts := by
        cases w.core <;> rfl
      rw [h1, h2, hq]
    simp only [this, he, hi, hrs, has, hfs, hfa, Store.pts, hs]
  have hap : W.appCost = w.appCost := by
    cases hW : W.core with
    | none =>
      cases hw : w.core with
      | none => simp only [World.appCost, World.gapF, hW, hw, hfl, hv]
      | some c => rw [hW, hw] at hq; cases hq
    | some c' =>
      cases hw : w.core with
      | none => rw [hW, hw] at hq; cases hq
      | some c =>
        have : c'.queue = c.queue := by rw [hW, hw] at hq; simpa using hq
        simp only [World.appCost, World.gapF, World.appItem, hW, hw, hfl, hv, hs, he, hr, hi, ht, hrs, has, hfs, hfa,
          this]
  simp only [World.measure, World.extCost, World.gapS, World.extItem, Store.pts, hap, hv, hp, ho, he, hx, hxe, hxr, hxi,
    hxt, hs, World.gapF, hfl]

def fedC (W : World) (s : Account.Stepped Unit) : World :=
  { W with core := some s.state, effects := W.effects ++ s.effects.toList }

/-- The app's core took an input that left its queue and emitted only statuses. -/
theorem measure_fedC {W : World} {c : State Unit} (hcore : W.core = some c) (s : Account.Stepped Unit)
    (hq : s.state.queue = c.queue) (hE : ∀ e ∈ s.effects.toList, ∃ st, e = .status st) :
    (fedC W s).measure = W.measure + quiet s.effects.toList := by
  have hfl : (fedC W s).floor = W.floor := by
    simp only [World.floor, fedC, Option.map_some, hcore, hq, List.filterMap_append]
    have : s.effects.toList.filterMap effectReplyPts = [] := by
      apply List.filterMap_eq_nil_iff.mpr; intro e he; obtain ⟨st, rfl⟩ := hE e he; rfl
    rw [this, List.append_nil]
  have hit : (fedC W s).appItem = W.appItem := by
    simp only [World.appItem, fedC, itemOf, List.find?_append]
    have : s.effects.toList.find? (·.token?.isSome) = none := by
      apply List.find?_eq_none.mpr; intro e he; obtain ⟨st, rfl⟩ := hE e he; simp [Effect.token?]
    cases W.effects.find? (·.token?.isSome) <;> simp [this]
  have hap : (fedC W s).appCost = W.appCost := by
    simp only [World.appCost, World.gapF, hfl, hit, hcore, hq]
    simp only [fedC, hq]
  simp only [World.measure, World.extCost, World.gapS, World.extItem, World.gapF, hfl, hap]
  simp only [fedC, quiet_append]
  omega

theorem resetsEnded_shape {W : World} {c : State Unit} (lc : LCore W c) :
    (c.onChannelResetsEnded none).state.queue = c.queue ∧
      (∀ e ∈ (c.onChannelResetsEnded none).effects.toList, ∃ st, e = .status st) ∧
      quiet (c.onChannelResetsEnded none).effects.toList +
          (if (c.onChannelResetsEnded none).state.channelResets = .awaiting then 1 else 0) ≤
        (if c.channelResets = .awaiting then 1 else 0) := by
  unfold State.onChannelResetsEnded
  split
  · simp [Stepped.none, quiet]
  · split
    · rename_i hcr
      rw [finish_andThen]
      have hst := start_idleOrRunning lc (c' := { ({ c with channelResets := .none } : State Unit).insertEvents
        (none : Option Unit).toArray with status := .idle }) (by simp [State.insertEvents])
      rw [hst]
      simp [Stepped.none, quiet, Effect.token?, hcr, State.insertEvents]
    · simp [Stepped.none, quiet]; exact Nat.le_refl _

/-- The context's end (the channel machine's `resetsSettled`): a waiting cycle ends with a status, which the latent
unit pays. -/
theorem acct_resetsEnded {W w0 : World} (L : LInv w0) (hw : W.core = w0.core) :
    (W.feed (.channelResetsEnded none)).acct ≤ W.acct := by
  cases hcore : W.core with
  | none => simp [World.feed, hcore]
  | some c =>
    have lc := L.core c (hw ▸ hcore)
    have hfeed : W.feed (.channelResetsEnded none) = fedC W (c.step (.channelResetsEnded none)) := by
      simp only [World.feed, hcore, fedC]
    rw [hfeed]
    have hstep : c.step (.channelResetsEnded none) = c.onChannelResetsEnded none := rfl
    rw [hstep]
    obtain ⟨hq, hE, hle⟩ := resetsEnded_shape lc
    unfold World.acct
    rw [measure_fedC hcore _ hq hE]
    have h1 : (fedC W (c.onChannelResetsEnded none)).latent =
        if (c.onChannelResetsEnded none).state.channelResets = .awaiting then 1 else 0 := rfl
    have h2 : W.latent = if c.channelResets = .awaiting then 1 else 0 := by simp [World.latent, hcore]
    rw [h1, h2]
    omega

/-! ### The chain's end taken pays the latent unit -/

theorem rowc_chainEnded1 {c : State Unit} (hwf : WF c) {ev0 evs : Array Unit} {t : Token} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev0, some (.endChain t evs)⟩ :: rest)
    (hbar : (c.queue.filter Entry.isBarrier).length ≤ 1) (hsome : ∃ b, c.stored = some b) (taken : Bool) (X spts : Nat)
    (store : Option AccountState) :
    qcost X spts store (itemOfE (c.onChainEnded taken).effects.toList) (c.onChainEnded taken).state.queue +
      quiet (c.onChainEnded taken).effects.toList + 1 < qcost X spts store (.inp (.chainEnded t taken)) c.queue := by
  have hidle := idle_rest hwf hq
  have hpq := pop_queue hq
  have hbar' := barrierCount_pop hq hbar
  rw [qcost_head X spts store _ hq hidle]
  have hhead : appEntry X spts store (.inp (.chainEnded t taken)) ⟨.fetchDifference ev0, some (.endChain t evs)⟩ = 16 := by
    simp [appEntry, pollCost, backItem]
  rw [hhead]
  -- the cycle ends: its events go in, the status goes idle, the next starts
  have finishCost : ∀ (s0 : State Unit) (ev : Array Unit), s0.queue = rest → (∃ b, s0.stored = some b) →
      qcost X spts store (itemOfE ((s0.finish ev).andThen State.start).effects.toList)
        ((s0.finish ev).andThen State.start).state.queue + quiet ((s0.finish ev).andThen State.start).effects.toList ≤
        isum X rest + 13 := by
    intro s0 ev hs0 hs0st
    rw [finish_andThen]
    obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue s0 ev
    have hidle' := idle_insertEvents s0 ev (hs0 ▸ hidle)
    have hst := start_cost' (s := ({ s0.insertEvents ev with status := .idle } : State Unit)) X spts store hidle'
      (by simp only; rw [hcnt, hs0]; exact hbar') (by simp only; rw [hsst]; exact hs0st)
    have hqe : ({ s0.insertEvents ev with status := .idle } : State Unit).queue = (s0.insertEvents ev).queue := rfl
    rw [hqe] at hst
    have hins := isum_insertEvents X s0 ev
    rw [hs0] at hins
    have hl : (#[Effect.status SyncStatus.idle] ++
        ({ s0.insertEvents ev with status := .idle } : State Unit).start.effects).toList =
        Effect.status .idle :: ({ s0.insertEvents ev with status := .idle } : State Unit).start.effects.toList := by
      simp
    rw [hl, itemOfE_status_cons, quiet_status_cons]
    dsimp only at hst ⊢
    omega
  obtain ⟨b, hb⟩ := hsome
  cases taken with
  | false =>
    have heq : c.onChainEnded false = (c.pop.finish evs).andThen State.start := by unfold State.onChainEnded; rw [hq]; rfl
    rw [heq]
    exact Nat.lt_of_le_of_lt (Nat.add_le_add_right (finishCost c.pop evs hpq ⟨b, by simpa [State.pop] using hb⟩) 1)
      (by omega)
  | true =>
    cases hcr : c.channelResets with
    | endedEarly ended =>
      have heq : c.onChainEnded true =
          (({ c.pop with channelResets := .none } : State Unit).finish (evs ++ ended.toArray)).andThen State.start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq]
      exact Nat.lt_of_le_of_lt (Nat.add_le_add_right (finishCost ({ c.pop with channelResets := .none } : State Unit)
        (evs ++ ended.toArray) hpq ⟨b, by simpa [State.pop] using hb⟩) 1) (by omega)
    | none =>
      -- the chain's events go in now; the cycle ends when the context does
      have heq : c.onChainEnded true = (({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs).start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq]
      obtain ⟨_, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have := start_cost' (s := ({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs) X spts store
        (idle_insertEvents _ evs (by simpa [hpq] using hidle)) (by rw [hcnt]; simpa [hpq] using hbar')
        (by rw [hsst]; exact ⟨b, by simpa [State.pop] using hb⟩)
      have hins := isum_insertEvents X ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have hqe : ({ c.pop with channelResets := .awaiting } : State Unit).queue = rest := by simp [hpq]
      rw [hqe] at hins
      omega
    | awaiting =>
      -- the chain's events go in now; the cycle ends when the context does
      have heq : c.onChainEnded true = (({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs).start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq]
      obtain ⟨_, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have := start_cost' (s := ({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs) X spts store
        (idle_insertEvents _ evs (by simpa [hpq] using hidle)) (by rw [hcnt]; simpa [hpq] using hbar')
        (by rw [hsst]; exact ⟨b, by simpa [State.pop] using hb⟩)
      have hins := isum_insertEvents X ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have hqe : ({ c.pop with channelResets := .awaiting } : State Unit).queue = rest := by simp [hpq]
      rw [hqe] at hins
      omega

theorem measure_core_step1 {w : World} {c : State Unit} (hcore : w.core = some c) (i : Input Unit)
    (I' : List (Input Unit)) (P' : List (Array (UpdateGroup Unit))) (o n : Nat) (it : Item)
    (hitem : (fedWorld w I' P' o n (c.step i)).appItem = it)
    (hfloor : w.floor ≤ (fedWorld w I' P' o n (c.step i)).floor)
    (hcost : qcost (64 * w.gapF) w.server.pts w.store.state it (c.step i).state.queue +
      quiet (c.step i).effects.toList + (P'.length + o) * (64 * w.gapF + 144) + 1 <
      w.appCost + (w.pushes.length + w.owedResets) * (64 * w.gapF + 144)) :
    (fedWorld w I' P' o n (c.step i)).measure + 1 < w.measure := by
  have hg : (fedWorld w I' P' o n (c.step i)).gapF ≤ w.gapF := gapF_le rfl hfloor
  have happ : (fedWorld w I' P' o n (c.step i)).appCost ≤
      qcost (64 * w.gapF) w.server.pts w.store.state it (c.step i).state.queue := by
    rw [appCost_some (c := (c.step i).state) rfl, hitem]
    exact qcost_mono (Nat.mul_le_mul_left _ hg) _ _ _ _
  have hext : (fedWorld w I' P' o n (c.step i)).extCost = w.extCost := rfl
  have hpush : (P'.length + o) * (64 * (fedWorld w I' P' o n (c.step i)).gapF + 144) ≤
      (P'.length + o) * (64 * w.gapF + 144) := Nat.mul_le_mul_left _ (by omega)
  unfold World.measure
  simp only [hext]
  show _ + _ + (P'.length + o) * _ + quiet (w.effects ++ (c.step i).effects.toList) + quiet w.extEffects + 1 < _
  rw [quiet_fed]
  omega

theorem measure_deliver1 {w : World} (L : LInv w) (B : LInbox w) {c : State Unit} (hcore : w.core = some c) {k : Nat}
    {inp : Input Unit} (hk : w.inbox[k]? = some inp)
    (hP : ∀ P ∈ queueReplies (c.step inp).state.queue ++ (c.step inp).effects.toList.filterMap effectReplyPts,
      w.floor ≤ P)
    (hcost : qcost (64 * w.gapF) w.server.pts w.store.state (itemOfE (c.step inp).effects.toList)
      (c.step inp).state.queue + quiet (c.step inp).effects.toList + 1 <
      qcost (64 * w.gapF) w.server.pts w.store.state (.inp inp) c.queue) :
    ({ w with inbox := w.inbox.eraseIdx k }.feed inp).measure + 1 < w.measure := by
  have hmem : inp ∈ w.inbox := List.mem_of_getElem? hk
  have hfeed : ({ w with inbox := w.inbox.eraseIdx k }.feed inp) =
      fedWorld w (w.inbox.eraseIdx k) w.pushes w.owedResets w.nextLegacyId (c.step inp) := by
    simp only [World.feed, hcore, fedWorld]
  rw [hfeed]
  obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens inp hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hnil : ({ w with inbox := w.inbox.eraseIdx k } : World).items = [] := by
    have := itemsLen_deliver hk hitem; have := B.one
    exact List.eq_nil_of_length_eq_zero (by omega)
  have hsub : ∀ x ∈ w.inbox.eraseIdx k, x ∈ w.inbox := fun x hx => mem_eraseIdx hx
  refine measure_core_step1 hcore inp _ _ _ _ _ (appItem_fed L.inv hsub hnil _ _ _ _) (floor_fed hsub _ _ _ hP) ?_
  rw [appCost_some hcore, (appItem_inp L.inv B hmem).1]
  omega


/-- The chain's end delivered: one unit below what the measure needs. -/
theorem measure_deliver_chainEnded {w : World} (L : LInv w) (B : LInbox w) {c : State Unit} (hcore : w.core = some c)
    {k : Nat} {t : Token} {taken : Bool} (hk : w.inbox[k]? = some (.chainEnded t taken)) :
    ({ w with inbox := w.inbox.eraseIdx k }.feed (.chainEnded t taken)).measure + 1 < w.measure := by
  have hmem : Input.chainEnded t taken ∈ w.inbox := List.mem_of_getElem? hk
  have ci := L.inv.app.inv c hcore
  have lc := L.core c hcore
  refine measure_deliver1 L B hcore hk (step_replies_floor L.inv hcore (fun _ _ _ => hmem)
    (fun gs src h => by cases h)) ?_
  obtain ⟨t1, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens _ hmem)
  obtain ⟨cls, hitem⟩ := item_of_token ht
  have hin : (t1, cls) ∈ w.items := mem_items.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hmem, hitem⟩))))
  obtain ⟨ρ, hrun, hρ⟩ := lc.items _ hin
  simp only [Prod.mk.injEq] at hρ; obtain ⟨rfl, rfl⟩ := hρ
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  have haw := awaits_of_running hrun
  have hbar := lc.barriers
  have hwf := ci.wf
  obtain ⟨t0, evs, rfl⟩ : ∃ t0 evs, ρ = .endChain t0 evs := by
    cases ρ <;> simp [Input.item?, Running.cls] at hitem ⊢
  simp only [Input.token?, Running.token, Option.some.injEq] at ht; subst ht
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have heq : c.step (.chainEnded t taken) = c.onChainEnded taken := by
    simp only [State.step, Running.token] at haw ⊢; simp [haw]
  rw [heq]; exact rowc_chainEnded1 hwf hq hbar (stored_of_basis lc hq (by simp [NoBasis])) taken _ _ _

theorem latent_feed (w : World) (i : Input Unit) (h1 : ∀ t tk, i ≠ .chainEnded t tk)
    (h2 : ∀ e, i ≠ .channelResetsEnded e) : (w.feed i).latent = w.latent := by
  unfold World.feed World.latent
  cases hc : w.core with
  | none => simp [hc]
  | some c => simp only; rw [cr_step c i h1 h2]

theorem perform_core (w : World) (e : Effect Unit) : (w.performEffect e).core = w.core := by
  cases e <;> simp only [World.performEffect] <;> (try split) <;> (try rw [chFeed_acct]) <;> rfl

theorem chFeed_fold_core {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => w.chFeed (f d)) w).core = w.core := by
  rw [chFeed_fold_acct]

/-- Every quiescent step of the account lowers its measure and the latent unit together. -/
theorem acct_step {w w' : World} (h : Reachable w) {ch : Choice} (hqs : ch.quiescent = true) (hc : ch.chq = false)
    (hn : w.next ch = some w') : w'.acct < w.acct := by
  obtain ⟨L, B⟩ := linv_of_reachable h
  have hm := measure_step h hqs hc hn
  have same : w'.latent ≤ w.latent → w'.acct < w.acct := fun hl => by unfold World.acct; omega
  have samec : w'.core = w.core → w'.acct < w.acct := fun hcr => same (by simp [World.latent, hcr])
  cases ch <;> simp only [Choice.quiescent, Choice.chq, Bool.false_eq_true] at hqs hc
  · -- deliverPush
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨p, hp, rfl⟩ := hn
      exact same (Nat.le_of_eq (latent_feed _ _ (fun _ _ h => by cases h) (fun _ h => by cases h)))
    · cases hn
  · -- deliverReset
    simp only [World.next] at hn; split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      exact same (Nat.le_of_eq (latent_feed _ _ (fun _ _ h => by cases h) (fun _ h => by cases h)))
    · cases hn
  · -- perform
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, he, rfl⟩ := hn
    exact samec (perform_core _ _)
  · -- answer
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, hn⟩ := hn
      split at hn <;> (subst hn; exact samec rfl)
    · cases hn
  · -- deliver
    simp only [World.next] at hn; split at hn
    · rename_i k hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at hn; obtain ⟨inp, hinp, rfl⟩ := hn
      have hmem : inp ∈ w.inbox := List.mem_of_getElem? hinp
      cases inp with
      | chainEnded t taken =>
        have := measure_deliver_chainEnded L B hcore hinp
        have hl : ({ w with inbox := w.inbox.eraseIdx k }.feed (.chainEnded t taken)).latent ≤ 1 := by
          unfold World.latent; split <;> (try split) <;> omega
        unfold World.acct; omega
      | channelResetsEnded e =>
        have := L.inv.app.tokens _ hmem; simp [Input.token?] at this
      | _ => exact same (Nat.le_of_eq (latent_feed _ _ (fun _ _ h => by cases h) (fun _ h => by cases h)))
    · cases hn
  · -- fire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact samec rfl
  · -- launch
    simp only [World.next] at hn; split at hn
    · rename_i hcn
      simp only [Option.some.injEq] at hn; subst hn
      apply same
      have : w.latent = 0 := by simp [World.latent, (by simpa using hcn : w.core = none)]
      rw [this]
      unfold World.launched; dsimp only
      have hl : ({ w with core := some (Account.initial w.policy) }.feed .launched).latent = 0 := by
        rw [latent_feed _ _ (fun _ _ h => by cases h) (fun _ h => by cases h)]
        simp [World.latent, Account.initial]
      split
      · exact Nat.le_of_eq (channelsStarted_keeps (fun v : World => v.latent = 0) (fun _ _ h => h) hl)
      · exact Nat.le_of_eq hl
    · cases hn
  · -- answerAccountReset
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact samec rfl
  · -- commitAccountReset
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    apply samec
    split
    · exact fold_ite_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) _ _ _ rfl
    · rfl
  · -- answerFirstPages
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact samec rfl
  · -- commitFirstLaunch
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    apply samec
    split
    · refine fold_ite_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) _ _ _ ?_
      split
      · rfl
      · exact channelsStarted_keeps (fun v : World => v.core = w.core) (fun _ _ h => h) rfl
    · rfl
  · -- extPerform
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, _, rfl⟩ := hn
    apply samec; cases e <;> simp only [World.extPerformEffect] <;> rfl
  · -- extAnswer
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact samec rfl
    · cases hn
  · -- extDeliver
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
      apply samec; unfold World.extFeed; split <;> rfl
    · cases hn
  · -- extFire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact samec rfl
  case deliverCoveredReset =>
    simp only [World.next] at hn; split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      exact same (Nat.le_of_eq (latent_feed _ _ (fun _ _ h => by cases h) (fun _ h => by cases h)))
    · cases hn
  all_goals exact absurd hc (by simp)

/-- A world that differs from `w` in the server's channel part, the store's channel part and the channel machine only. -/
theorem acct_of_shape {w W : World} (s' : Server) (cs' : ChannelStore) (ch' : ChannelWorld)
    (hW : W = { w with server := s', store := { w.store with channels := cs' }, chan := ch' }) (hp : s'.pts = w.server.pts) :
    W.acct = w.acct := by
  subst hW
  unfold World.acct
  congr 1
  exact measure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl hp

/-- No channel step raises the account's measure with its latent unit. -/
theorem acct_channel {w w' : World} (h : Reachable w) {ch : Choice} (hc : ch.chq = true) (hn : w.next ch = some w') :
    w'.acct ≤ w.acct := by
  obtain ⟨L, -⟩ := linv_of_reachable h
  have hpts : w'.server.pts = w.server.pts := by
    rcases next_server hn with ⟨m, rfl⟩ | hm
    · simp [Choice.chq] at hc
    · exact hm.1.pts
  cases ch <;> simp only [Choice.chq, Bool.false_eq_true] at hc
  · -- chDeliverPush
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨p, _, rfl⟩ := hn
      rw [chFeed_acct] at hpts ⊢
      exact Nat.le_of_eq (acct_of_shape _ w.store.channels _ rfl hpts)
    · cases hn
  · -- chPerform
    rename_i i
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, _, rfl⟩ := hn
    cases e with
    | resetsSettled =>
      simp only [World.chPerformEffect]
      have := acct_resetsEnded (W := { w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } }) L rfl
      exact Nat.le_trans this (Nat.le_of_eq (acct_of_shape w.server w.store.channels _ rfl rfl))
    | commit t p =>
      exact Nat.le_of_eq (acct_of_shape w.server _ _ rfl rfl)
    | _ => exact Nat.le_of_eq (acct_of_shape w.server w.store.channels _ rfl rfl)
  · -- chAnswer
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨⟨s', a⟩, _, rfl⟩ := hn
      exact Nat.le_of_eq (acct_of_shape s' w.store.channels _ rfl hpts)
    · cases hn
  · -- chDeliver
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨x, _, rfl⟩ := hn
      rw [chFeed_acct]
      exact Nat.le_of_eq (acct_of_shape w.server w.store.channels _ rfl rfl)
    · cases hn
  · -- chFire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    exact Nat.le_of_eq (acct_of_shape w.server w.store.channels _ rfl rfl)
  · -- unwatch
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    rw [chFeed_acct]
    exact Nat.le_of_eq (acct_of_shape w.server w.store.channels _ rfl rfl)
  · -- openChannel
    simp only [World.next] at hn; split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      rw [chFeed_acct]
      exact Nat.le_of_eq (acct_of_shape w.server w.store.channels _ rfl rfl)
    · cases hn

end Proofs

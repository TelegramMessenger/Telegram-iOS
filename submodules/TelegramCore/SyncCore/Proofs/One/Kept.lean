import Proofs.One.World

/-! A reset's read the one step keeps waits at its read (phase B, Task 10). The one step keeps the start of a reset of
a channel off the first page while held (`holdsChannelEffect`): the channel machine's `readState t c`, whose channel
runs `read t true`. The world does not perform it until it is handed back; every other move keeps the channel at that
read, since no input, request, timer or other effect carries its token (`CM.tok`): the M3 world's moves feed the
channel machine only inputs from its inbox or inputs that carry no token, and the machine keeps every running stage
an input does not answer (`Channels.keeps_step`). So until the release, or a first page it is on, no request of that
reset has gone out (`sw_kept_waits`); the release hands every kept read back (`sw_kept_held`: kept only while held),
and a first page's run hands back every kept read of a channel on it (`sw_page_hands_back`). -/

namespace Proofs

open Model SyncCore SyncCore.One

/-! ### An M3 move keeps a listed effect's channel at its running stage -/

/-- `e` is listed, and `ch`'s entry runs `ρ` on a live channel core. -/
def KR (e : Channels.Effect Unit) (ch : ChannelId) (ρ : Channels.Running) (v : World) : Prop :=
  e ∈ v.chan.effects ∧ ∃ cs, v.chan.core = some cs ∧ Channels.Live cs ∧ (cs.get ch).running = some ρ

theorem KR.congr {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v v' : World} (h : KR e ch ρ v)
    (hc : v'.chan.core = v.chan.core) (he : ∀ x ∈ v.chan.effects, x ∈ v'.chan.effects) : KR e ch ρ v' := by
  obtain ⟨hm, cs, hcs, hl, hr⟩ := h
  exact ⟨he _ hm, cs, hc.trans hcs, hl, hr⟩

theorem KR.same {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v v' : World} (h : KR e ch ρ v)
    (hch : v'.chan = v.chan) : KR e ch ρ v' :=
  h.congr (by rw [hch]) (fun x hx => by rw [hch]; exact hx)

/-- The channel core takes an input that does not answer `ρ`: `ch` still runs it, `e` still listed. -/
theorem KR.feed {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v : World} (h : KR e ch ρ v)
    (i : Channels.Input Unit) (hreach : ∀ g src, i = .pushed g src → g.reach = true)
    (ht : ∀ y, i.item? = some y → y.1 ≠ ρ.token) : KR e ch ρ (v.chFeed i) := by
  obtain ⟨hm, cs, hcs, hl, hr⟩ := h
  unfold World.chFeed
  rw [hcs]
  dsimp only
  refine ⟨List.mem_append_left _ hm, (cs.step i).state, rfl, (Channels.liveR_step hl i hreach).1, ?_⟩
  have hk := Channels.keeps_step hl i
  obtain ⟨e', he', hid, hrun⟩ := hk _ (Channels.mem_of_get_running hr) ρ hr ht
  have hl' := (Channels.liveR_step hl i hreach).1
  obtain ⟨a, b⟩ := e'
  simp only at hid hrun
  subst hid
  rw [Channels.get_of_mem hl' he']
  exact hrun

theorem KR.feedPlain {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v : World} (h : KR e ch ρ v)
    (i : Channels.Input Unit) (hk : i.item? = none) (hp : ∀ g src, i ≠ .pushed g src) : KR e ch ρ (v.chFeed i) :=
  h.feed i (fun g src hi => absurd hi (hp g src)) (fun y hy => by rw [hk] at hy; cases hy)

theorem KR.foldIte {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {α : Type} (l : List α)
    (p : α → Bool) (f : α → ChannelId) (g : α → Option Channels.ChannelState) :
    ∀ v, KR e ch ρ v → KR e ch ρ (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) v) := by
  induction l with
  | nil => intro v h; exact h
  | cons d rest ih =>
    intro v h
    simp only [List.foldl]
    apply ih
    split
    · exact h.feedPlain (.storeChanged (f d) (g d)) rfl (fun g' src h' => by cases h')
    · exact h

theorem KR.ask {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v : World} (h : KR e ch ρ v) :
    KR e ch ρ v.askNamedResets := by
  unfold World.askNamedResets
  split
  · exact h
  · refine KR.feedPlain ?_ _ rfl ?_
    · exact h.congr rfl (fun x hx => hx)
    · intro g' src h'; cases h'

theorem KR.askAfterCommit {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v : World}
    (h : KR e ch ρ v) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) : KR e ch ρ (v.askAfterCommit p r) := by
  unfold World.askAfterCommit
  split
  · split
    · exact h.ask
    · exact h
  · exact h

theorem KR.withChannelsOf {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {w v : World}
    (h : KR e ch ρ v) : KR e ch ρ (w.withChannelsOf v) := h.same rfl

theorem KR.feedAcct {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v : World} (h : KR e ch ρ v)
    (i : Account.Input Unit) : KR e ch ρ (v.feed i) := h.same (feed_chan v i).1

theorem KR.extFeed {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running} {v : World} (h : KR e ch ρ v)
    (i : Account.Input Unit) : KR e ch ρ (v.extFeed i) := h.same (extFeed_chan v i).1

/-- Two items of a world with one token, one an effect's and one an inbox input's, contradict `CM.tok`. -/
theorem tok_effect_inbox {w : World} (M : CM w) {e : Channels.Effect Unit} (he : e ∈ w.chan.effects)
    {x : Channels.Input Unit} (hx : x ∈ w.chan.inbox) {y z : Token × Channels.Cls} (hy : e.item? = some y)
    (hz : x.item? = some z) (heq : y.1 = z.1) : False := by
  have h := M.tok
  simp only [World.chItems, List.map_append, List.append_assoc] at h
  have hA : y.1 ∈ (w.chan.effects.filterMap Channels.Effect.item?).map (·.1) :=
    List.mem_map.mpr ⟨y, List.mem_filterMap.mpr ⟨e, he, hy⟩, rfl⟩
  have hC : z.1 ∈ (w.chan.inbox.filterMap Channels.Input.item?).map (·.1) :=
    List.mem_map.mpr ⟨z, List.mem_filterMap.mpr ⟨x, hx, hz⟩, rfl⟩
  rw [List.nodup_append] at h
  obtain ⟨_, _, hd⟩ := h
  exact hd _ hA _ (List.mem_append_right _ (List.mem_append_left _ hC)) heq

theorem listed_mem_eraseIdx {α : Type} {l : List α} {i : Nat} {a b : α} (ha : a ∈ l) (hi : l[i]? = some b) (hne : b ≠ a) :
    a ∈ l.eraseIdx i := by
  induction l generalizing i with
  | nil => cases ha
  | cons x rest ih =>
    cases i with
    | zero =>
      simp only [List.getElem?_cons_zero, Option.some.injEq] at hi
      subst hi
      simp only [List.eraseIdx_cons_zero]
      rcases List.mem_cons.mp ha with h | h
      · exact absurd h.symm hne
      · exact h
    | succ n =>
      simp only [List.getElem?_cons_succ] at hi
      simp only [List.eraseIdx_cons_succ]
      rcases List.mem_cons.mp ha with h | h
      · subst h; exact List.mem_cons_self
      · exact List.mem_cons_of_mem _ (ih h hi)

/-- Every M3 move but a kill and the perform of `e` keeps `e` listed and `ch` at `ρ`, when no inbox input carries
`ρ`'s token: the one effect that does is `e` (`CM.tok`). -/
theorem listed_keeps {w w' : World} (L : CL w) (M : CM w) (P : ∀ x ∈ w.chan.inbox, ∀ g src, x ≠ .pushed g src)
    {c : Choice} (hn : w.next c = some w') {e : Channels.Effect Unit} {ch : ChannelId} {ρ : Channels.Running}
    (h : KR e ch ρ w) (hi : e.item? = some (ρ.token, ρ.cls))
    (hnp : ∀ i, c = .chPerform i → w.chan.effects[i]? ≠ some e) (hk : c ≠ .kill) : KR e ch ρ w' := by
  cases c with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at hn; subst hn
    rcases (mutated_parts w m).2.2 with hc | ⟨c, e', _, _, hc⟩
    · exact h.same hc
    · exact h.congr (by rw [hc]) (fun x hx => by rw [hc]; exact hx)
  | duplicatePush i | dropPush i | fail i | fire i | answerAccountReset i | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl (fun x hx => hx)
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at hn; subst hn; exact h.congr rfl (fun x hx => hx)
  | recordPage _ => obtain ⟨rfl, -⟩ := next_recordPage hn; exact h.congr rfl (fun x hx => hx)
  | observe i =>
    obtain ⟨p, -, hr, -, rfl⟩ := next_observe hn
    exact (h.congr (v' := { w with pages := w.pages.eraseIdx i }) rfl (fun x hx => hx)).feed _
      (fun g src hg => by simp only [observeInput, Channels.Input.pushed.injEq] at hg; obtain ⟨rfl, -⟩ := hg; exact hr)
      (fun y hy => by cases hy)
  | deliverPush i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact (by refine KR.feedAcct ?_ _; exact h.congr rfl (fun x hx => hx))
    · cases hn
  | deliverReset | deliverCoveredReset =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact (by refine KR.feedAcct ?_ _; exact h.congr rfl (fun x hx => hx))
    · cases hn
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨x, _, rfl⟩ := hn
    have h0 : KR e ch ρ { w with effects := w.effects.eraseIdx i } := h.congr rfl (fun x hx => hx)
    cases x with
    | endChain t ev =>
      rw [performEffect_endChain_def]
      have ha := KR.withChannelsOf (w := { w with effects := w.effects.eraseIdx i }) h0.ask
      exact ha.congr rfl (fun x hx => hx)
    | commit t p =>
      rw [performEffect_commit_def]
      have hm : KR e ch ρ ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) := h0.congr rfl (fun x hx => hx)
      exact KR.withChannelsOf (hm.askAfterCommit _ _)
    | firstLaunchCommit t b st =>
      obtain ⟨tops, ps, s', rd, _, heq⟩ :=
        performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      rw [heq]
      exact h0.congr rfl (fun x hx => hx)
    | _ => exact h0.congr rfl (fun x hx => hx)
  | answer i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨_, _, rfl⟩ := hn
      split <;> exact h.congr rfl (fun x hx => hx)
    · cases hn
  | deliver i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact (by refine KR.feedAcct ?_ _; exact h.congr rfl (fun x hx => hx))
    · cases hn
  | kill => exact absurd rfl hk
  | launch =>
    exfalso
    simp only [World.next] at hn
    split at hn
    · rename_i hcn
      obtain ⟨_, cs, hcs, _, _⟩ := h
      have := L.cores
      rw [hcs] at this
      simp only [Option.isSome_some] at this
      rw [Option.isNone_iff_eq_none.mp hcn] at this
      simp at this
    · cases hn
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨x, _, rfl⟩ := hn
    split
    · exact KR.foldIte _ _ _ _ _ (h.congr rfl (fun x hx => hx))
    · exact h.congr rfl (fun x hx => hx)
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨x, _, rfl⟩ := hn
    split
    · apply KR.foldIte
      split
      · exact h.congr rfl (fun x hx => hx)
      · rename_i hnone
        obtain ⟨_, cs, hcs, _, _⟩ := h
        exfalso; apply hnone; show w.chan.core.isSome = true; rw [hcs]; rfl
    · exact h.congr rfl (fun x hx => hx)
  | extLaunch =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact (by refine KR.extFeed ?_ _; exact h.congr rfl (fun x hx => hx))
    · cases hn
  | extKill =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact h.congr rfl (fun x hx => hx)
    · cases hn
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨x, _, rfl⟩ := hn
    have h0 : KR e ch ρ { w with extEffects := w.extEffects.eraseIdx i } := h.congr rfl (fun x hx => hx)
    unfold World.extPerformEffect
    split <;> exact h0.congr rfl (fun x hx => hx)
  | extAnswer i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl (fun x hx => hx)
    · cases hn
  | extFail i | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact h.congr rfl (fun x hx => hx)
  | extDeliver i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn; exact (by refine KR.extFeed ?_ _; exact h.congr rfl (fun x hx => hx))
    · cases hn
  | foreground | addCustom | addBarrier | addPrebuilt =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact (by refine KR.feedAcct ?_ _; exact h.congr rfl (fun x hx => hx))
    · cases hn
  | removeBarrier s =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact h.feedAcct _
    · cases hn
  | chDuplicatePush i | chDropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.congr rfl (fun x hx => hx)
  | chDeliverPush i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨_, _, rfl⟩ := hn
      refine KR.feed ?_ _ (fun g src hg => by
        simp only [Channels.Input.pushed.injEq] at hg; obtain ⟨rfl, -⟩ := hg; rfl) (fun y hy => by cases hy)
      exact h.congr rfl (fun x hx => hx)
    · cases hn
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨x, hx, rfl⟩ := hn
    have hne : x ≠ e := fun hxe => hnp i rfl (hxe ▸ hx)
    have h0 : KR e ch ρ { w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } } :=
      ⟨listed_mem_eraseIdx h.1 hx hne, h.2⟩
    unfold World.chPerformEffect
    split
    · exact h0.congr rfl (fun x hx => hx)
    · exact h0.congr rfl (fun x hx => hx)
    · exact h0.congr rfl (fun x hx => hx)
    · exact h0.congr rfl (fun x hx => hx)
    · exact h0.feedAcct _
  | chAnswer i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨_, _, rfl⟩ := hn
      exact h.congr rfl (fun x hx => hx)
    · cases hn
  | chFail i | chFire i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.congr rfl (fun x hx => hx)
  | chDeliver i =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, hx, rfl⟩ := hn
      have hxm := List.mem_of_getElem? hx
      refine KR.feed ?_ x (fun g src hg => absurd hg (P x hxm g src)) ?_
      · exact h.congr rfl (fun y hy => hy)
      · intro y hy hyt
        exact tok_effect_inbox M h.1 hxm hi hy hyt.symm
    · cases hn
  | watch c' | openChannel c' | rejoin c' =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      refine KR.feedPlain ?_ _ rfl ?_
      · exact h.congr rfl (fun x hx => hx)
      · intro g' src h'; cases h'
    · cases hn
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    refine KR.feedPlain ?_ _ rfl ?_
    · exact h.congr rfl (fun x hx => hx)
    · intro g' src h'; cases h'
  | leave c' =>
    simp only [World.next] at hn
    split at hn
    · simp only [Option.some.injEq] at hn; subst hn; exact h.congr rfl (fun x hx => hx)
    · cases hn

/-! ### The one step's glue keeps only reset reads it holds -/

/-- Every channel effect `t` keeps `s` kept, or is one of `added` that starts its channel's reset on `chs`. -/
def KeptFrom (chs : Channels.State Unit) (added : List (Channels.Effect Unit)) (s t : One.State Unit) : Prop :=
  ∀ e ∈ t.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects ∨
    (e ∈ added ∧ ∃ tk c, e = .readState tk c ∧ (chs.get c).running = some (.read tk true))

theorem KeptFrom.refl (chs : Channels.State Unit) (added : List (Channels.Effect Unit)) (s : One.State Unit) :
    KeptFrom chs added s s := fun _ h => .inl h

theorem KeptFrom.trans {chs : Channels.State Unit} {added : List (Channels.Effect Unit)} {s t u : One.State Unit}
    (h1 : KeptFrom chs added s t) (h2 : KeptFrom chs added t u) : KeptFrom chs added s u := by
  intro e he
  rcases h2 e he with h | h
  · exact h1 e h
  · exact .inr h

theorem KeptFrom.ofSub {chs : Channels.State Unit} {added : List (Channels.Effect Unit)} {s t : One.State Unit}
    (h : ∀ e ∈ t.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects) : KeptFrom chs added s t :=
  fun e he => .inl (h e he)

theorem KeptFrom.ofEq {chs : Channels.State Unit} {added : List (Channels.Effect Unit)} {s t : One.State Unit}
    (h : t.glue.kept.channelEffects = s.glue.kept.channelEffects) : KeptFrom chs added s t :=
  KeptFrom.ofSub (fun e he => h ▸ he)

theorem KeptFrom.widen {chs : Channels.State Unit} {a b : List (Channels.Effect Unit)} {s t : One.State Unit}
    (h : KeptFrom chs a s t) (hab : ∀ x ∈ a, x ∈ b) : KeptFrom chs b s t := by
  intro e he
  rcases h e he with h | ⟨hm, h⟩
  · exact .inl h
  · exact .inr ⟨hab _ hm, h⟩

theorem handBack_sub (s : One.State Unit) :
    ∀ e ∈ s.handBack.state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  intro e he
  simp only [One.State.handBack, One.State.withKept, List.mem_filter] at he
  exact he.1

theorem release_sub (s : One.State Unit) (capped : Bool) :
    ∀ e ∈ (s.release capped).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  intro e he
  simp only [One.State.release, One.State.handBack, One.State.withKept, List.mem_filter] at he
  exact he.1

theorem priorityGlue_sub (s : One.State Unit) (pe : Priority.Effect) :
    ∀ e ∈ (s.priorityGlue pe).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.priorityGlue
  split
  · exact fun e h => h
  · rename_i c capped; exact release_sub _ capped
  · exact fun e h => h

theorem fold_keptFrom {α : Type} (l : List α) (f : One.State Unit → α → One.Stepped Unit) (chs : Channels.State Unit)
    (added : List (Channels.Effect Unit)) (hf : ∀ t a, a ∈ l → KeptFrom chs added t (f t a).state) (acc : One.Stepped Unit) :
    KeptFrom chs added acc.state
      (l.foldl (fun acc x => { state := (f acc.state x).state, effects := acc.effects ++ (f acc.state x).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact KeptFrom.refl _ _ _
  | cons x l ih =>
    simp only [List.foldl]
    exact (hf acc.state x List.mem_cons_self).trans (ih (fun t a ha => hf t a (List.mem_cons_of_mem _ ha)) _)

theorem stepPriority_sub (s : One.State Unit) (y : Priority.Input) :
    ∀ e ∈ (s.stepPriority y).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  intro e he
  have h := fold_keptFrom (s.sync.priority.step y).effects.toList (fun t pe => t.priorityGlue pe)
    s.sync.channels [] (fun t a _ => KeptFrom.ofSub (priorityGlue_sub t a))
    { state := { s with sync := { s.sync with priority := (s.sync.priority.step y).state } }, effects := #[] }
  unfold One.State.stepPriority at he
  dsimp only at he
  rw [← Array.foldl_toList] at he
  rcases h e he with h | ⟨h, _⟩
  · exact h
  · cases h

theorem refreshPending_sub (s : One.State Unit) (force : Bool) :
    ∀ e ∈ (s.refreshPending force).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.refreshPending
  split
  · exact fun e h => h
  · dsimp only
    split
    · exact stepPriority_sub _ _
    · exact fun e h => h

theorem preScan_sub (s : One.State Unit) (ae : Account.Effect Unit) :
    ∀ e ∈ (s.preScan ae).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.preScan
  split
  · exact stepPriority_sub _ _
  · split
    · exact fun e h => h
    · unfold One.State.startChain; dsimp only; exact stepPriority_sub _ _
  · exact fun e h => h
  · exact fun e h => h

theorem glueOne_keptFrom (s : One.State Unit) (x : Sync.Effect Unit) :
    KeptFrom s.sync.channels (match x with | .channels ce => [ce] | _ => []) s (s.glueOne x).state := by
  cases x with
  | channels ce =>
    simp only [One.State.glueOne]
    split
    · rename_i hh
      intro e he
      simp only [One.State.withKept, List.mem_append, List.mem_singleton] at he
      rcases he with he | rfl
      · exact .inl he
      · right
        refine ⟨List.mem_singleton_self _, ?_⟩
        simp only [One.State.holdsChannelEffect] at hh
        split at hh
        · rename_i t c
          simp only [Bool.and_eq_true] at hh
          have hs := hh.2
          simp only [Priority.startsReset] at hs
          split at hs
          · rename_i hr
            exact ⟨t, c, rfl, by simpa using hr⟩
          · cases hs
        · cases hh
    · exact KeptFrom.refl _ _ _
  | priority pe => exact KeptFrom.ofSub (priorityGlue_sub s pe)
  | account ae =>
    cases ae with
    | status st =>
      apply KeptFrom.ofEq
      show (s.statusGlue st).state.glue.kept.channelEffects = s.glue.kept.channelEffects
      unfold One.State.statusGlue
      split <;> rfl
    | _ => exact KeptFrom.refl _ _ _
  | _ => exact KeptFrom.refl _ _ _

theorem fold_keptFrom_inv {α : Type} (l : List α) (f : One.State Unit → α → One.Stepped Unit)
    (chs : Channels.State Unit) (added : List (Channels.Effect Unit)) (Q : One.State Unit → Prop)
    (hq : ∀ t a, Q t → Q (f t a).state) (hf : ∀ t a, a ∈ l → Q t → KeptFrom chs added t (f t a).state)
    (acc : One.Stepped Unit) (hi : Q acc.state) :
    KeptFrom chs added acc.state
      (l.foldl (fun acc x => { state := (f acc.state x).state, effects := acc.effects ++ (f acc.state x).effects }) acc).state := by
  induction l generalizing acc with
  | nil => exact KeptFrom.refl _ _ _
  | cons x l ih =>
    simp only [List.foldl]
    exact (hf acc.state x List.mem_cons_self hi).trans
      (ih (fun t a ha hq' => hf t a (List.mem_cons_of_mem _ ha) hq') _ (hq _ _ hi))

theorem preScanAll_sub (s : One.State Unit) (effects : Array (Account.Effect Unit)) :
    ∀ e ∈ (s.preScanAll effects).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  intro e he
  have h := fold_keptFrom effects.toList (fun t ae => t.preScan ae) s.sync.channels []
    (fun t a _ => KeptFrom.ofSub (preScan_sub t a)) { state := s, effects := #[] }
  unfold One.State.preScanAll at he
  rw [← Array.foldl_toList] at he
  rcases h e he with h | ⟨h, _⟩
  · exact h
  · cases h

/-- The channel effects among `effects`. -/
def channelEffectsOf (effects : Array (Sync.Effect Unit)) : List (Channels.Effect Unit) :=
  effects.toList.filterMap fun
    | .channels ce => some ce
    | _ => none

theorem channelEffectsOf_map (effects : Array (Channels.Effect Unit)) :
    channelEffectsOf (effects.map .channels) = effects.toList := by
  simp [channelEffectsOf, List.filterMap_map, Function.comp_def]

theorem preRun_sub (s : One.State Unit) (x : Sync.Input Unit) (effects : Array (Sync.Effect Unit)) :
    ∀ e ∈ (s.preRun x effects).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.preRun
  split
  · split
    · exact preScanAll_sub _ _
    · exact fun e h => h
  · exact fun e h => h

theorem afterRun_sub (s : One.State Unit) (x : Sync.Input Unit) :
    ∀ e ∈ (s.afterRun x).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.afterRun
  split
  · exact refreshPending_sub _ _
  · exact handBack_sub _
  · exact fun e h => h

/-- What runs after a machine's step keeps what it kept, and the reset reads among the step's effects that it holds,
judged on the channels as they are. -/
theorem afterMachine_keptFrom (s : One.State Unit) (x : Sync.Input Unit) (effects : Array (Sync.Effect Unit)) :
    KeptFrom s.sync.channels (channelEffectsOf effects) s (s.afterMachine x effects).state := by
  have hpre := preRun_sub s x effects
  have hch : (s.preRun x effects).state.sync.channels = s.sync.channels := Moves.channels (preRun_moves s x effects)
  have hfold := fold_keptFrom_inv effects.toList (fun t e => t.glueOne e) s.sync.channels (channelEffectsOf effects)
    (fun t => t.sync.channels = s.sync.channels) (fun t a h => by show (t.glueOne a).state.sync.channels = _; rw [glueOne_sync]; exact h)
    (fun t a ha hq => by
      have := glueOne_keptFrom t a
      rw [hq] at this
      apply this.widen
      intro ce hce
      cases a with
      | channels ce' =>
        simp only [List.mem_singleton] at hce; subst hce
        exact List.mem_filterMap.mpr ⟨_, ha, rfl⟩
      | _ => cases hce)
    { state := (s.preRun x effects).state, effects := #[] } hch
  unfold One.State.afterMachine
  dsimp only
  rw [← Array.foldl_toList]
  exact (KeptFrom.ofSub hpre).trans (hfold.trans (KeptFrom.ofSub (afterRun_sub _ x)))

theorem afterChannels_keptFrom (s : One.State Unit) (effects : Array (Channels.Effect Unit)) :
    KeptFrom s.sync.channels effects.toList s (s.afterChannels effects).state := by
  have := afterMachine_keptFrom s (.channels (.sighted ⟨0⟩)) (effects.map .channels)
  rw [channelEffectsOf_map] at this
  exact this

theorem afterAccount_sub (s : One.State Unit) (effects : Array (Account.Effect Unit)) :
    ∀ e ∈ (s.afterAccount effects).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  intro e he
  have h := afterMachine_keptFrom s (.account .launched) (effects.map .account)
  rcases h e he with h | ⟨h, _⟩
  · exact h
  · simp [channelEffectsOf, List.filterMap_map, Function.comp_def] at h

theorem stepNow_priority_sub (t : One.State Unit) (y : Priority.Input) :
    ∀ e ∈ (t.stepNow (.priority y)).state.glue.kept.channelEffects, e ∈ t.glue.kept.channelEffects := by
  intro e he
  rw [stepNow_afterMachine] at he
  dsimp only at he
  have h := afterMachine_keptFrom { (t.beforeRun (.priority y)).state with
    sync := ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).state } (.priority y)
    ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).effects
  rcases h e he with h | ⟨h, _⟩
  · exact (show ∀ e ∈ (t.beforeRun (.priority y)).state.glue.kept.channelEffects, e ∈ t.glue.kept.channelEffects by
      unfold One.State.beforeRun; split
      · exact refreshPending_sub _ _
      · exact fun e h => h) e h
  · simp [channelEffectsOf, One.State.stepMachine, Sync.State.step, List.filterMap_map, Function.comp_def] at h

theorem launchGlue_sub (s : One.State Unit) :
    ∀ e ∈ s.launchGlue.state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.launchGlue
  exact stepNow_priority_sub _ _

/-! ### The glue's steps on the world -/

theorem run_sub (s : One.State Unit) (hpri : ∀ p, s.next = some p → ∃ y, p.input = .priority y) :
    ∀ e ∈ s.run.state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.run
  split
  · intro e he; simp only [One.Stepped.then] at he; rw [fire_kept] at he; exact he
  · rename_i p hn
    obtain ⟨y, hy⟩ := hpri p hn
    dsimp only
    have hk : (s.dropNext.fire.state.asRun p.input).1.glue.kept = s.glue.kept := by
      rw [asRun_kept, fire_kept, dropNext_kept]
    have hpr : ∃ z, (s.dropNext.fire.state.asRun p.input).2 = .priority z := by
      rw [hy]; unfold One.State.asRun; split
      · exact ⟨_, rfl⟩
      · exact ⟨_, rfl⟩
      · exact ⟨y, rfl⟩
    obtain ⟨z, hz⟩ := hpr
    rw [hz]
    intro e he
    have := stepNow_priority_sub _ z e he
    rw [hk] at this; exact this

theorem glueStep_kept (s : One.State Unit) (c : One.Clock) (x : One.HostInput Unit) :
    (s.step c (.host x)).state.glue.kept = s.glue.kept := by
  unfold One.State.step
  dsimp only
  rw [withWake_kept, absorb_kept]
  simp only [One.State.stepInput, One.Stepped.then]
  rw [fire_kept, onHost_kept]; rfl

theorem runStep_sub (s : One.State Unit) (c : One.Clock) (hpri : ∀ p, s.next = some p → ∃ y, p.input = .priority y) :
    ∀ e ∈ (s.step c .run).state.glue.kept.channelEffects, e ∈ s.glue.kept.channelEffects := by
  unfold One.State.step
  dsimp only
  rw [withWake_kept, absorb_kept]
  simp only [One.State.stepInput]
  intro e he
  exact run_sub (s.takeClock c) (by rw [next_takeClock]; exact hpri) e he

theorem startOthers_kept (m : World) (st : One.Stepped Unit) :
    (startOthers m st).state.glue.kept = st.state.glue.kept := by
  unfold startOthers; split
  · simp only [One.Stepped.then]; exact onStoredStateRead_kept _ _ _
  · rfl

theorem settle_kept (w : SyncWorld) (st : One.Stepped Unit) : (w.settle st).glue.kept = st.state.glue.kept := by
  simp only [SyncWorld.settle, SyncWorld.adopt]
  rw [withWake_kept, absorb_kept]

/-- A main move's glue keeps what the world kept, and the reset reads among the move's new channel effects that it
holds, judged on the channels after the move. -/
theorem mainGlue_keptFrom (w : SyncWorld) (c : Choice) (m : World) :
    KeptFrom ({ w with main := m } : SyncWorld).view.sync.channels (newChannelEffects c w.main m).toList
      ({ w with main := m } : SyncWorld).view (w.mainGlue c m).state := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : (∀ e ∈ (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
        else ({ w with main := m } : SyncWorld).view.unchanged).state.glue.kept.channelEffects,
        e ∈ ({ w with main := m } : SyncWorld).view.glue.kept.channelEffects) ∧
      (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
        else ({ w with main := m } : SyncWorld).view.unchanged).state.sync.channels =
        ({ w with main := m } : SyncWorld).view.sync.channels := by
    split
    · exact ⟨launchGlue_sub _, Moves.channels (launchGlue_moves _)⟩
    · exact ⟨fun e h => h, rfl⟩
  generalize (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
      else ({ w with main := m } : SyncWorld).view.unchanged) = L at hl ⊢
  have ha := afterAccount_sub L.state (newAccountEffects c w.main m)
  split
  · simp only [One.Stepped.then]
    refine (KeptFrom.ofSub hl.1).trans ((KeptFrom.ofSub ha).trans ?_)
    have hc := afterChannels_keptFrom (L.state.afterAccount (newAccountEffects c w.main m)).state
      (newChannelEffects c w.main m)
    have hch : (L.state.afterAccount (newAccountEffects c w.main m)).state.sync.channels = L.state.sync.channels :=
      Moves.channels (afterMachine_moves L.state _ _)
    rw [hch, hl.2] at hc
    exact hc
  · simp only [One.Stepped.then]
    exact (KeptFrom.ofSub hl.1).trans (KeptFrom.ofSub ha)

/-! ### Kept only while held -/

theorem launchGlue_clear (s : One.State Unit) (hm : s.isMainApp = true) : HeldOrClear s.launchGlue.state := by
  unfold One.State.launchGlue
  apply stepNow_clear
  left; simp [One.State.held, hm]

theorem afterMachine_clear (s : One.State Unit) (x : Sync.Input Unit) (effects : Array (Sync.Effect Unit))
    (h : HeldOrClear s) : HeldOrClear (s.afterMachine x effects).state := by
  unfold One.State.afterMachine
  dsimp only
  apply afterRun_clear
  rw [← Array.foldl_toList]
  exact glueFold_clear _ _ (.inl (preRun_clear s x effects h))

theorem then_clear {a : One.Stepped Unit} {b : One.State Unit → One.Stepped Unit} (ha : HeldOrClear a.state)
    (hb : ∀ t, HeldOrClear t → HeldOrClear (b t).state) : HeldOrClear (a.then b).state := by
  simp only [One.Stepped.then]; exact hb _ ha

theorem mainGlue_clear (w : SyncWorld) (c : Choice) (m : World) (h : HeldOrClear ({ w with main := m } : SyncWorld).view) :
    HeldOrClear (w.mainGlue c m).state := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : HeldOrClear (if (c == .launch) = true then ({ w with main := m } : SyncWorld).view.launchGlue
      else ({ w with main := m } : SyncWorld).view.unchanged).state := by
    split
    · exact launchGlue_clear _ rfl
    · exact h
  split
  · exact then_clear (then_clear hl (fun t ht => afterMachine_clear _ _ _ ht)) (fun t ht => afterMachine_clear _ _ _ ht)
  · exact then_clear hl (fun t ht => afterMachine_clear _ _ _ ht)

theorem startOthers_launchHold (m : World) (st : One.Stepped Unit) :
    (startOthers m st).state.glue.launchHold = st.state.glue.launchHold := by
  unfold startOthers; split
  · simp only [One.Stepped.then, One.State.onStoredStateRead]; split <;> rfl
  · rfl

theorem settle_clear (v : SyncWorld) (st : One.Stepped Unit) (h : HeldOrClear st.state) :
    HeldOrClear (v.settle st).view := by
  refine HeldOrClear.ofSame h ?_ ?_
  · show ((v.settle st).prio.held || (v.settle st).glue.launchHold) = (st.state.sync.priority.held || st.state.glue.launchHold)
    rw [settle_prio]
    simp only [SyncWorld.settle, SyncWorld.adopt]
    rw [withWake_launchHold, absorb_launchHold]
  · exact settle_kept v st

theorem adopt_clear (v : SyncWorld) (st : One.Stepped Unit) (h : HeldOrClear st.state) : HeldOrClear (v.adopt st).view :=
  HeldOrClear.ofSame h rfl rfl

theorem onHost_glue_launchHold (s : One.State Unit) (x : One.HostInput Unit)
    (hx : (∃ es h, x = .firstPage es h) ∨ (∃ g, x = .firstPageChainEnd g) ∨ x = .wake) :
    (s.onHost x).state.glue.launchHold = s.glue.launchHold := by
  rcases hx with ⟨es, h, rfl⟩ | ⟨g, rfl⟩ | rfl
  · unfold One.State.onHost; dsimp only
    split
    · rfl
    · rw [post_launchHold]; rfl
  · unfold One.State.onHost; dsimp only
    split
    · rw [post_launchHold]
    · rfl
  · rfl

theorem glueStep_clear (s : One.State Unit) (c : One.Clock) (x : One.HostInput Unit)
    (hx : (∃ es h, x = .firstPage es h) ∨ (∃ g, x = .firstPageChainEnd g) ∨ x = .wake) (h : HeldOrClear s) :
    HeldOrClear (s.step c (.host x)).state := by
  refine HeldOrClear.ofSame h ?_ (glueStep_kept s c x)
  show ((s.step c (.host x)).state.sync.priority.held || (s.step c (.host x)).state.glue.launchHold) =
    (s.sync.priority.held || s.glue.launchHold)
  rw [hostStep_sync]
  unfold One.State.step
  dsimp only
  rw [withWake_launchHold, absorb_launchHold]
  simp only [One.State.stepInput, One.Stepped.then]
  rw [fire_launchHold, onHost_glue_launchHold _ _ hx]
  rfl

theorem clear_step {w w' : SyncWorld} (h : HeldOrClear w.view) (s : SStep w w') : HeldOrClear w'.view := by
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      by_cases hk : c = .kill
      · subst hk; rw [afterMain_kill]
        right; exact ⟨rfl, rfl, rfl, rfl, rfl⟩
      · cases hext : c.isExt
        · rw [afterMain_glue w c m hk hext]
          apply settle_clear
          refine HeldOrClear.ofSame (mainGlue_clear w c m h) ?_ (startOthers_kept _ _)
          show ((startOthers m (w.mainGlue c m)).state.sync.priority.held ||
              (startOthers m (w.mainGlue c m)).state.glue.launchHold) =
            ((w.mainGlue c m).state.sync.priority.held || (w.mainGlue c m).state.glue.launchHold)
          rw [startOthers_sync, startOthers_launchHold]
        · rw [afterMain_ext w c m hext]; exact h
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact adopt_clear _ _ (glueStep_clear _ _ _ (.inl ⟨_, _, rfl⟩) h)
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact adopt_clear _ _ (glueStep_clear _ _ _ (.inr (.inl ⟨_, rfl⟩)) h)
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact adopt_clear _ _ (glueStep_clear _ _ _ (.inr (.inr rfl)) h)
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact adopt_clear _ _ (step_run_clear _ _ h)
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact h
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact settle_clear _ _ (afterMachine_clear _ _ _ h)
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ => rw [sw_domain_eq rfl hn]; exact h
  | hs _ => rw [sw_hist_eq hn]; exact h

theorem clear_reaches {w : SyncWorld} (h : SReachable w) : HeldOrClear w.view := by
  induction h with
  | initial | fresh => right; exact ⟨rfl, rfl, rfl, rfl, rfl⟩
  | step _ s ih => exact clear_step ih s

/-- A reset's read the one step keeps is kept only while held: the release hands every kept read back. -/
theorem sw_kept_held {w : SyncWorld} (h : SReachable w) (hk : w.glue.kept.channelEffects ≠ []) :
    w.prio.held = true ∨ w.glue.launchHold = true := by
  rcases clear_reaches h with h' | h'
  · simp only [One.State.held, SyncWorld.view, Bool.or_eq_true] at h'; exact h'
  · exact absurd h'.2.2.2.2 hk

/-! ### A kept reset waits at its read -/

/-- Every channel effect the one step keeps is a reset's read, listed, its channel running it. -/
def _root_.Model.SyncWorld.KeptOk (w : SyncWorld) : Prop :=
  ∀ e ∈ w.glue.kept.channelEffects, ∃ tk c, e = .readState tk c ∧ KR e c (.read tk true) w.main

/-- A read the glue newly keeps, judged on the channels after a move, is listed and its channel runs it. -/
theorem new_kept_KR {m : World} (L : CL m) {e : Channels.Effect Unit} {added : List (Channels.Effect Unit)}
    (hadd : ∀ x ∈ added, x ∈ m.chan.effects) (hm : e ∈ added)
    (h : ∃ tk c, e = .readState tk c ∧
      ((m.chan.core.getD (One.initial (oneConfig m) : One.State Unit).sync.channels).get c).running = some (.read tk true)) :
    ∃ tk c, e = .readState tk c ∧ KR e c (.read tk true) m := by
  obtain ⟨tk, c, rfl, hr⟩ := h
  cases hcs : m.chan.core with
  | none =>
    rw [hcs] at hr
    simp [One.initial, Channels.initial, Channels.State.get] at hr
  | some cs =>
    rw [hcs] at hr
    exact ⟨tk, c, rfl, hadd _ hm, cs, hcs, L.live cs hcs, hr⟩

theorem newChannelEffects_sub (c : Choice) (before after : World) :
    ∀ x ∈ (newChannelEffects c before after).toList, x ∈ after.chan.effects := by
  intro x hx
  unfold newChannelEffects at hx
  split at hx
  · simp at hx
  · simp at hx
  · simp only [List.toList_toArray] at hx; exact List.mem_of_mem_drop hx

theorem keptOk_step {w w' : SyncWorld} (I : SInv w) (hk : w.KeptOk) (s : SStep w w') : w'.KeptOk := by
  have I' := sInv_step I s
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · rename_i hheld
      obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      have hLm : CL m := by have := I'.cl; rwa [afterMain_main] at this
      have old : ∀ e ∈ w.glue.kept.channelEffects, c ≠ .kill → ∃ tk ch, e = .readState tk ch ∧ KR e ch (.read tk true) m := by
        intro e he hck
        obtain ⟨tk, ch, rfl, hkr⟩ := hk _ he
        refine ⟨tk, ch, rfl, listed_keeps I.cl I.cm I.chInv.plain hm hkr rfl ?_ hck⟩
        intro i hi hei
        subst hi
        apply hheld
        simp only [SyncWorld.holds, hei]
        exact List.elem_eq_true_of_mem he
      by_cases hkill : c = .kill
      · subst hkill; rw [afterMain_kill]; intro e he; cases he
      · cases hext : c.isExt
        · rw [afterMain_glue w c m hkill hext]
          intro e he
          rw [settle_kept, startOthers_kept] at he
          rcases mainGlue_keptFrom w c m e he with h1 | ⟨h1, h2⟩
          · obtain ⟨tk, ch, heq, hkr⟩ := old e h1 hkill
            exact ⟨tk, ch, heq, hkr⟩
          · exact new_kept_KR hLm (newChannelEffects_sub c w.main m) h1 h2
        · rw [afterMain_ext w c m hext]
          intro e he
          exact old e he hkill
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      intro e he
      rw [adopt_main]
      have he' : e ∈ w.glue.kept.channelEffects := by
        have := glueStep_kept w.view w.clock (.firstPage (pageEntries cs) hole)
        simp only [SyncWorld.adopt] at he
        rw [this] at he; exact he
      exact hk e he'
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      intro e he
      rw [adopt_main]
      have he' : e ∈ w.glue.kept.channelEffects := by
        have := glueStep_kept w.view w.clock (.firstPageChainEnd g)
        simp only [SyncWorld.adopt] at he
        rw [this] at he; exact he
      exact hk e he'
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      intro e he
      rw [adopt_main]
      have he' : e ∈ w.glue.kept.channelEffects := by
        have := glueStep_kept w.view c .wake
        simp only [SyncWorld.adopt] at he
        rw [this] at he; exact he
      exact hk e he'
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      have hpri : ∀ p, w.view.next = some p → ∃ y, p.input = .priority y := by
        intro p hp'
        have hr : w.runsPriority = true := by simp only [Bool.and_eq_true] at hcond; exact hcond.2
        unfold SyncWorld.runsPriority at hr
        rw [hp'] at hr
        dsimp only at hr
        split at hr
        · exact ⟨_, ‹_›⟩
        · cases hr
      intro e he
      rw [adopt_main]
      exact hk e (runStep_sub w.view w.clock hpri e he)
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    obtain ⟨rfl, -⟩ := next_recordPage hm
    intro e he
    obtain ⟨tk, ch, he', hkr⟩ := hk e he
    exact ⟨tk, ch, he', hkr.congr rfl (fun x hx => hx)⟩
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    obtain ⟨p, -, hr, -, rfl⟩ := next_observe hm
    let v : World := { w.main with pages := w.main.pages.eraseIdx i }
    have hL' : CL (v.chFeed (observeInput p)) := cl_observe (cl_same (w' := v) I.cl rfl rfl) p hr
    intro e he
    simp only [SyncWorld.observed] at he
    rw [settle_kept] at he
    rcases afterChannels_keptFrom _ _ e he with h1 | ⟨h1, h2⟩
    · obtain ⟨tk, ch, rfl, hkr⟩ := hk _ h1
      refine ⟨tk, ch, rfl, ?_⟩
      rw [observed_main]
      exact (hkr.congr (v' := v) rfl (fun x hx => hx)).feed _ (fun g src hg => by
        simp only [observeInput, Channels.Input.pushed.injEq] at hg; obtain ⟨rfl, -⟩ := hg; exact hr)
        (fun y hy => by cases hy)
    · rw [observed_main]
      refine new_kept_KR hL' (fun x hx => ?_) h1 h2
      simp only at hx; exact List.mem_of_mem_drop hx
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ => rw [sw_domain_eq rfl hn]; exact hk
  | hs _ => rw [sw_hist_eq hn]; exact hk

theorem keptOk_reaches {w : SyncWorld} (h : SReachable w) : w.KeptOk := by
  induction h with
  | initial | fresh => intro e he; cases he
  | step hr s ih => exact keptOk_step (sw_inv hr) ih s

/-- Until the one step hands it back, a reset's read it keeps is listed and its channel still runs that read: no
request of that reset has gone out. -/
theorem sw_kept_waits {w : SyncWorld} (h : SReachable w) {e : Channels.Effect Unit} (he : e ∈ w.glue.kept.channelEffects) :
    ∃ t c core, e = .readState t c ∧ w.main.chan.core = some core ∧ (core.get c).running = some (.read t true) ∧
      e ∈ w.main.chan.effects := by
  obtain ⟨tk, c, heq, hm, cs, hcs, _, hr⟩ := keptOk_reaches h e he
  exact ⟨tk, c, cs, heq, hcs, hr, hm⟩

/-! ### A first page hands back the reads of its channels -/

theorem handBack_off_page (G : One.State Unit) :
    ∀ e ∈ G.handBack.state.glue.kept.channelEffects, ∃ t c, e = .readState t c ∧ c ∉ G.handBack.state.glue.page.channels := by
  intro e he
  simp only [One.State.handBack, One.State.withKept, List.mem_filter] at he ⊢
  obtain ⟨_, hh⟩ := he
  simp only [One.State.holdsChannelEffect] at hh
  split at hh
  · simp only [Bool.and_eq_true, Bool.not_eq_true'] at hh
    refine ⟨_, _, rfl, fun hc => ?_⟩
    have := hh.1.2
    simp [List.contains_iff_mem, hc] at this
  · cases hh

theorem stepNow_firstPage_off_page (t : One.State Unit) (cs : List ChannelId) (hole : Bool) (q : List ChannelId) :
    ∀ e ∈ (t.stepNow (.priority (.firstPage cs hole q))).state.glue.kept.channelEffects,
      ∃ tk c, e = .readState tk c ∧ c ∉ (t.stepNow (.priority (.firstPage cs hole q))).state.glue.page.channels := by
  rw [stepNow_afterMachine]
  dsimp only
  unfold One.State.afterMachine
  dsimp only
  simp only [One.State.afterRun]
  exact handBack_off_page _

theorem dropNext_page (s : One.State Unit) : s.dropNext.glue.page = s.glue.page := by
  unfold One.State.dropNext; split
  · rfl
  · split <;> rfl

theorem fire_page (s : One.State Unit) : s.fire.state.glue.page.known = s.glue.page.known := by
  have := fire_ck s
  simp only [One.State.ck, Prod.mk.injEq] at this
  exact this.2.1

/-- A run of a first page's report (the page read) hands back every kept read of a channel on it. -/
theorem sw_page_hands_back {w w' : SyncWorld} (hn : w.next .run = some w') (hk : w.glue.page.known = true)
    {cs : List ChannelId} {hole : Bool} {q : List ChannelId} {tag : Option Unit}
    (hhead : w.view.next = some { input := .priority (.firstPage cs hole q), tag }) :
    ∀ e ∈ w'.glue.kept.channelEffects, ∃ t c, e = .readState t c ∧ c ∉ w'.glue.page.channels := by
  simp only [SyncWorld.next] at hn
  split at hn
  · cases hn
    simp only [SyncWorld.adopt]
    unfold One.State.step
    dsimp only
    rw [withWake_kept, absorb_kept, withWake_page, absorb_page]
    simp only [One.State.stepInput]
    unfold One.State.run
    rw [next_takeClock, hhead]
    dsimp only
    have hkn : (w.view.takeClock w.clock).dropNext.fire.state.glue.page.known = true := by
      rw [fire_page, dropNext_page]; exact hk
    unfold One.State.asRun
    simp only [One.State.pageReport, hkn, ite_true]
    exact stepNow_firstPage_off_page _ _ _ _
  · cases hn

end Proofs

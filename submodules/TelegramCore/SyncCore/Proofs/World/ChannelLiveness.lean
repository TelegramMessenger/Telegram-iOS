import Proofs.World.LivenessExt
import Proofs.Channels.Emit

/-! The channel half of liveness (M3 Task 4). The world's channel invariant `CL`: the channel core lives with the
app's once the store has a state (M8a); without it nothing is on its way for it; its machine is `Live`; every item on its way (an effect, a request,
an input or a timer) carries a token below the counter, and the channel that awaits that token awaits it in the item's
kind; and a busy channel's item is on its way. Every move keeps it (`cl_step`). A terminal world's member channels are
then idle and settled, so not behind (else the user opens them), so synced (`channel_terminal_synced`). -/

namespace Proofs

open Model SyncCore

/-- The channel items on their way, with their kinds. -/
def _root_.Model.World.chItems (w : World) : List (Token × Channels.Cls) :=
  w.chan.effects.filterMap Channels.Effect.item? ++ w.chan.requests.map (fun r => (r.1, Channels.Cls.req r.2)) ++
    w.chan.inbox.filterMap Channels.Input.item? ++ w.chan.timers.map (fun t => (t, Channels.Cls.timer))

structure CL (w : World) : Prop where
  /-- The channel core runs with the app's once the store has a state (M8a: a first launch's write starts it). -/
  cores : w.chan.core.isSome = (w.core.isSome && w.store.state.isSome)
  idle : w.chan.core = none → w.chan.effects = [] ∧ w.chan.requests = [] ∧ w.chan.inbox = [] ∧ w.chan.timers = []
  live : ∀ cs, w.chan.core = some cs → Channels.Live cs
  lt : ∀ cs, w.chan.core = some cs → ∀ x ∈ w.chItems, x.1.n < cs.nextToken
  kinds : ∀ cs, w.chan.core = some cs → ∀ x ∈ w.chItems, ∀ e ∈ cs.channels, e.2.awaits x.1 = true →
    Channels.Matches e.2 x
  pending : ∀ cs, w.chan.core = some cs → ∀ e ∈ cs.channels, ∀ ρ, e.2.running = some ρ → (ρ.token, ρ.cls) ∈ w.chItems

/-! ### A channel request is answered -/

theorem toChannelAnswer_channelDifference (s : Server) (l : Limits) (c p k : Nat) :
    ((s.channelDifference l c p k).answer.toChannelAnswer c).isSome := by
  unfold Server.channelDifference
  dsimp only
  split
  · rfl
  · split <;> rfl

/-- The server answers a request for one of its channels (`chAnswer` is enabled for it). -/
theorem chAnswerOf_isSome {w : World} {r : Channels.Request} (h : (w.server.channelPts? r.channel.id).isSome) :
    (w.chAnswerOf r).isSome := by
  unfold World.chAnswerOf
  dsimp only
  split
  · rfl
  · cases r with
    | difference c p k =>
      have := toChannelAnswer_channelDifference w.server w.limits c.id p k
      simp only [Channels.Request.wire, Channels.Request.channel, Server.answer, answered, Option.bind_some]
      cases hx : (w.server.channelDifference w.limits c.id p k).answer.toChannelAnswer c.id with
      | none => rw [hx] at this; cases this
      | some a => rfl
    | dialog c =>
      simp only [Channels.Request.wire, Server.answer, Option.bind_some]
      split
      · rfl
      · split
        · rfl
        · rename_i hn
          exfalso
          obtain ⟨pts, hp⟩ := Option.isSome_iff_exists.mp h
          exact hn c pts rfl (by simpa [Channels.Request.channel] using hp)

/-! ### Moves that keep the items -/

theorem cl_congr {w w' : World} (L : CL w) (hc : w'.chan.core = w.chan.core) (hcore : w'.core.isSome = w.core.isSome)
    (hitems : ∀ x, x ∈ w'.chItems ↔ x ∈ w.chItems)
    (hidle : w'.chan.core = none → w'.chan.effects = [] ∧ w'.chan.requests = [] ∧ w'.chan.inbox = [] ∧
      w'.chan.timers = []) (hst : w'.store.state.isSome = w.store.state.isSome := by rfl) : CL w' :=
  ⟨by rw [hc, hcore, hst]; exact L.cores, hidle, fun cs h => L.live cs (hc ▸ h),
    fun cs h x hx => L.lt cs (hc ▸ h) x ((hitems x).mp hx),
    fun cs h x hx e he ha => L.kinds cs (hc ▸ h) x ((hitems x).mp hx) e he ha,
    fun cs h e he ρ hr => (hitems _).mpr (L.pending cs (hc ▸ h) e he ρ hr)⟩

/-- An entry that awaits an item's token in its running stage awaits it in the stage's kind. -/
theorem matches_run {c : Channels.Channel Unit} (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token)
    {x : Token × Channels.Cls} (hm : Channels.Matches c x) {ρ : Channels.Running} (hr : c.running = some ρ)
    (ht : ρ.token = x.1) : ρ.cls = x.2 := by
  rcases hm with ⟨ρ', h1, _, h3⟩ | ⟨h1, _⟩
  · rw [hr] at h1; cases h1; exact h3
  · exact absurd (by rw [h1, ht]) (hown ρ hr)

theorem matches_view {c : Channels.Channel Unit} (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token)
    {x : Token × Channels.Cls} (hm : Channels.Matches c x) (hv : c.viewTimer = some x.1) : x.2 = .timer := by
  rcases hm with ⟨ρ, h1, h2, _⟩ | ⟨_, h2⟩
  · exact absurd (by rw [hv, h2]) (hown ρ h1)
  · exact h2

/-- Two entries of a live state awaiting one token are one entry. -/
theorem entry_unique {cs : Channels.State Unit} (hs : Channels.Live cs) {e e' : ChannelId × Channels.Channel Unit}
    (he : e ∈ cs.channels) (he' : e' ∈ cs.channels) {t : Token} (h : e.2.awaits t = true) (h' : e'.2.awaits t = true) :
    e = e' := by
  have hid := hs.uniq e he e' he' t h h'
  have g1 := Channels.get_of_mem hs (show (e.1, e.2) ∈ cs.channels from he)
  have g2 := Channels.get_of_mem hs (show (e'.1, e'.2) ∈ cs.channels from he')
  obtain ⟨a, b⟩ := e; obtain ⟨a', b'⟩ := e'
  simp only at hid g1 g2; subst hid; rw [g1] at g2; rw [g2]

/-- The world after the channel core's step `r`. -/
def chFed (W0 : World) (r : Channels.Stepped Unit) : World :=
  { W0 with chan := { W0.chan with core := some r.state, effects := W0.chan.effects ++ r.effects.toList } }

/-- The channel core takes `i` (an input from the inbox, its item removed, or one that carries none). -/
theorem cl_feed {w W0 : World} (L : CL w) (hc : W0.chan.core = w.chan.core) (hcore : W0.core.isSome = w.core.isSome)
    (i : Channels.Input Unit) (hsub : ∀ x ∈ W0.chItems, x ∈ w.chItems)
    (hkeep : ∀ x ∈ w.chItems, (∀ y, i.item? = some y → y.1 ≠ x.1) → x ∈ W0.chItems)
    (hidle : W0.chan.core = none → W0.chan.effects = [] ∧ W0.chan.requests = [] ∧ W0.chan.inbox = [] ∧
      W0.chan.timers = [])
    (hpre : ∀ cs, w.chan.core = some cs → Channels.Pre cs i)
    (hreach : ∀ g src, i = .pushed g src → g.reach = true)
    (hst : W0.store.state.isSome = w.store.state.isSome := by rfl) : CL (W0.chFeed i) := by
  unfold World.chFeed
  split
  · rename_i cs hcs
    have hcs' : w.chan.core = some cs := hc ▸ hcs
    have hs := L.live cs hcs'
    have lr := Channels.liveR_step hs i hreach
    have em := Channels.emit_step hs i (hpre cs hcs')
    have hitems : ∀ x, x ∈ (chFed W0 (cs.step i)).chItems ↔ x ∈ W0.chItems ∨ x ∈ Channels.items (cs.step i) := by
      intro x
      simp only [chFed, World.chItems, Channels.items, List.filterMap_append, List.mem_append]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc] at h ⊢ <;> exact h
    show CL (chFed W0 (cs.step i))
    refine ⟨?_, fun h => (by cases h), fun cs' h => ?_, fun cs' h x hx => ?_, fun cs' h x hx e he ha => ?_,
      fun cs' h e he ρ hr => ?_⟩
    · show true = (W0.core.isSome && W0.store.state.isSome)
      rw [hcore, hst, ← L.cores, hcs']; rfl
    · cases h; exact lr.1
    · cases h
      rcases (hitems x).mp hx with hx | hx
      · exact Nat.lt_of_lt_of_le (L.lt cs hcs' x (hsub x hx)) lr.2
      · obtain ⟨_, e', he', hm⟩ := em.effs x hx
        exact lr.1.lt e' he' _ (Channels.matches_awaits hm)
    · cases h
      rcases (hitems x).mp hx with hx | hx
      · have hxw := hsub x hx
        have hlt := L.lt cs hcs' x hxw
        simp only [Channels.Channel.awaits, Bool.or_eq_true, beq_iff_eq] at ha
        rcases ha with ha | ha
        · cases hr : e.2.running with
          | none => rw [hr] at ha; simp at ha
          | some ρ =>
            rw [hr] at ha; simp only [Option.map_some, Option.getD_some, beq_iff_eq] at ha
            rcases em.run e he ρ hr with ⟨_, ⟨e0, he0, -, hr0⟩, _⟩ | ⟨hle, _⟩
            · have hm0 := L.kinds cs hcs' x hxw e0 he0 (by simp [Channels.Channel.awaits, hr0, ha])
              exact .inl ⟨ρ, hr, ha, matches_run (hs.own e0 he0) hm0 hr0 ha⟩
            · rw [ha] at hle; omega
        · rcases em.view e he x.1 ha with ⟨_, e0, he0, -, hv0⟩ | ⟨hle, _⟩
          · have hm0 := L.kinds cs hcs' x hxw e0 he0 (by simp [Channels.Channel.awaits, hv0])
            exact .inr ⟨ha, matches_view (hs.own e0 he0) hm0 hv0⟩
          · omega
      · obtain ⟨_, e', he', hm⟩ := em.effs x hx
        have := entry_unique lr.1 he he' ha (Channels.matches_awaits hm)
        rw [this]; exact hm
    · cases h
      rcases em.run e he ρ hr with ⟨_, ⟨e0, he0, -, hr0⟩, hne⟩ | ⟨_, hm⟩
      · exact (hitems _).mpr (.inl (hkeep _ (L.pending cs hcs' e0 he0 ρ hr0) fun y hy => (hne y hy)))
      · exact (hitems _).mpr (.inr hm)
  · rename_i hn
    exact cl_congr (w := W0) ⟨by rw [hc, hcore, hst]; exact L.cores, hidle, fun cs h => L.live cs (hc ▸ h),
        fun cs h x hx => L.lt cs (hc ▸ h) x (hsub x hx), fun cs h x hx e he ha => L.kinds cs (hc ▸ h) x (hsub x hx) e he ha,
        fun cs h => (by rw [hn] at h; cases h)⟩ rfl rfl (fun x => Iff.rfl) hidle

/-! ### Every move keeps it -/

theorem feed_chan (w : World) (i : Account.Input Unit) : (w.feed i).chan = w.chan ∧
    (w.feed i).core.isSome = w.core.isSome := by
  unfold World.feed; split <;> exact ⟨rfl, by simp_all⟩

theorem extFeed_chan (w : World) (i : Account.Input Unit) : (w.extFeed i).chan = w.chan ∧ (w.extFeed i).core = w.core := by
  unfold World.extFeed; split <;> exact ⟨rfl, rfl⟩

theorem askNamedResets_state (w : World) : w.askNamedResets.store.state = w.store.state := by
  obtain ⟨o, cw, h⟩ := askNamedResets_eq w; rw [h]

theorem askAfterCommit_state (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).store.state = w.store.state := by
  obtain ⟨o, cw, h⟩ := askAfterCommit_eq w p r; rw [h]

theorem cl_same {w w' : World} (L : CL w) (hch : w'.chan = w.chan) (hcore : w'.core.isSome = w.core.isSome)
    (hst : w'.store.state.isSome = w.store.state.isSome := by rfl) : CL w' :=
  cl_congr L (by rw [hch]) hcore (fun x => by simp only [World.chItems, hch]) (fun h => by rw [hch] at h ⊢; exact L.idle h)
    hst

/-- A page's observation (phase C3, O1): the channel machine takes a pushed too-long group of a reachable channel. -/
theorem cl_observe {v : World} (L : CL v) (p : SyncCore.One.Position Unit) (hr : p.reachable = true) :
    CL (v.chFeed (observeInput p)) := by
  apply cl_feed L rfl rfl (observeInput p) (fun x hx => hx) (fun x hx _ => hx) L.idle
  · intro cs _ y hy; cases hy
  · intro g src h
    simp only [observeInput, Channels.Input.pushed.injEq] at h
    obtain ⟨rfl, _⟩ := h
    exact hr

/-- The channel core takes an input that carries no item. -/
theorem cl_feedPlain {w W0 : World} (L : CL w) (hch : W0.chan.core = w.chan.core) (he : W0.chan.effects = w.chan.effects)
    (hr : W0.chan.requests = w.chan.requests) (hi : W0.chan.inbox = w.chan.inbox) (ht : W0.chan.timers = w.chan.timers)
    (hcore : W0.core.isSome = w.core.isSome) (i : Channels.Input Unit) (hk : i.item? = none)
    (hreach : ∀ g src, i = .pushed g src → g.reach = true)
    (hst : W0.store.state.isSome = w.store.state.isSome := by rfl) : CL (W0.chFeed i) := by
  have hit : ∀ x, x ∈ W0.chItems ↔ x ∈ w.chItems := fun x => by simp only [World.chItems, he, hr, hi, ht]
  refine cl_feed L hch hcore i (fun x hx => (hit x).mp hx) (fun x hx _ => (hit x).mpr hx)
    (fun h => by rw [he, hr, hi, ht]; exact L.idle (hch ▸ h)) (fun cs _ y hy => by rw [hk] at hy; cases hy) hreach hst

theorem cl_foldStoreChanged {α : Type} (l : List α) (f : α → ChannelId) (g : α → Option Channels.ChannelState) :
    ∀ w, CL w → CL (l.foldl (fun w d => w.chFeed (.storeChanged (f d) (g d))) w) := by
  induction l with
  | nil => intro w L; exact L
  | cons d rest ih =>
    intro w L
    exact ih _ (cl_feedPlain L rfl rfl rfl rfl rfl rfl (.storeChanged (f d) (g d)) rfl (fun _ _ h => by cases h))

/-- The host tells the channel machine about the channels its write set (the listed ones). -/
theorem cl_foldIte {α : Type} (l : List α) (p : α → Bool) (f : α → ChannelId) (g : α → Option Channels.ChannelState) :
    ∀ w, CL w → CL (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) w) := by
  induction l with
  | nil => intro w L; exact L
  | cons d rest ih =>
    intro w L
    simp only [List.foldl_cons]
    have L' : CL (if p d then w.chFeed (.storeChanged (f d) (g d)) else w) := by
      split
      · exact cl_feedPlain L rfl rfl rfl rfl rfl rfl (.storeChanged (f d) (g d)) rfl (fun _ _ h => by cases h)
      · exact L
    exact ih _ L'

/-- The channel machine's initial state over a world whose channel part is idle, the app's core up, a state stored. -/
theorem cl_init {v : World} (hcore : v.core.isSome = true) (hst : v.store.state.isSome = true)
    (he : v.chan.effects = []) (hr : v.chan.requests = []) (hi : v.chan.inbox = []) (ht : v.chan.timers = []) :
    CL { v with chan := { v.chan with core := some (Channels.initial { limit := v.limits.differenceSlice }) } } := by
  refine ⟨by simp [hcore, hst], fun h => (by cases h), fun cs h => ?_, fun cs h x hx => ?_, fun cs h x hx => ?_,
    fun cs h e he' => ?_⟩
  · cases h; exact Channels.live_initial _
  · simp [World.chItems, he, hr, hi, ht] at hx
  · simp [World.chItems, he, hr, hi, ht] at hx
  · cases h; simp [Channels.initial] at he'

/-- The channel machine started over a world whose channel part is idle, the app's core up and a state stored. -/
theorem cl_started {v : World} (hcore : v.core.isSome = true) (hst : v.store.state.isSome = true)
    (hch : v.chan.core = none) (he : v.chan.effects = []) (hr : v.chan.requests = []) (hi : v.chan.inbox = [])
    (ht : v.chan.timers = []) : CL v.channelsStarted := by
  have L1 := cl_init hcore hst he hr hi ht
  unfold World.channelsStarted
  dsimp only
  split
  · exact L1
  · refine cl_feedPlain L1 ?_ ?_ ?_ ?_ ?_ ?_ _ ?_ ?_ <;> first | rfl | (intro g src h; cases h)

theorem cl_ask {w : World} (L : CL w) : CL w.askNamedResets := by
  unfold World.askNamedResets
  split
  · exact L
  · refine cl_feedPlain L ?_ ?_ ?_ ?_ ?_ ?_ _ ?_ ?_ <;> first | rfl | (intro g src h; cases h)

theorem cl_askAfterCommit {w : World} (L : CL w) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    CL (w.askAfterCommit p r) := by
  unfold World.askAfterCommit
  split
  · split
    · exact cl_ask L
    · exact L
  · exact L

theorem cl_step {w w' : World} (L : CL w) (inv : Inv w) (P : ∀ x ∈ w.chan.inbox, ∀ g src, x ≠ .pushed g src)
    (s : Step w w') : CL w' := by
  obtain ⟨ch, h⟩ := s
  have feedSame : ∀ (v : World) (i : Account.Input Unit), v.chan = w.chan → v.core.isSome = w.core.isSome →
      v.store.state.isSome = w.store.state.isSome → CL (v.feed i) := fun v i hv hc hs =>
    cl_same L (by rw [(feed_chan v i).1, hv]) (by rw [(feed_chan v i).2, hc]) (by rw [feed_store, hs])
  have extSame : ∀ (v : World) (i : Account.Input Unit), v.chan = w.chan → v.core = w.core →
      v.store.state.isSome = w.store.state.isSome → CL (v.extFeed i) := fun v i hv hc hs =>
    cl_same L (by rw [(extFeed_chan v i).1, hv]) (by rw [(extFeed_chan v i).2, hc]) (by rw [extFeed_store, hs])
  cases ch with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    rcases (mutated_parts w m).2.2 with hc | ⟨c, e, _, _, hc⟩
    · exact cl_same L hc (by obtain ⟨cw, heq⟩ := mutated_shape w m; rw [heq]; rfl) (by rw [(mutated_store w m).1])
    · refine cl_congr L (by rw [hc]) (by obtain ⟨cw, heq⟩ := mutated_shape w m; rw [heq]; rfl)
        (fun x => by simp only [World.chItems, hc]) (fun h' => by rw [hc] at h' ⊢; exact L.idle h')
        (by rw [(mutated_store w m).1])
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | endChain t ev =>
      rw [performEffect_endChain_def]
      exact cl_same (cl_ask (cl_same (w' := { w with effects := w.effects.eraseIdx i }) L rfl rfl)) rfl
        (by rw [askNamedResets_core]; rfl) (by simp only [askNamedResets_state, World.withChannelsOf])
    | commit t p =>
      rw [performEffect_commit_def]
      have hmem := List.mem_of_getElem? he
      obtain ⟨c, hcore⟩ := core_of_mem inv.app hmem
      have hok := ((inv.app.inv c hcore).commitHead t p hmem).2
      exact cl_same (cl_askAfterCommit (cl_same (w' := { w with effects := w.effects.eraseIdx i }.commitMoved t p)
        L rfl rfl (commit_isSome hok w.store)) _ _) rfl (by rw [askAfterCommit_core]; rfl)
        (by simp only [askAfterCommit_state, World.withChannelsOf])
    | firstLaunchCommit t b st =>
      -- Only the reset's dialogs move in the channel world (M8b), which carries no item of them.
      obtain ⟨tops, ps, s', rd, _, heq⟩ :=
        performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      rw [heq]
      exact cl_congr L rfl rfl (fun x => by simp only [World.chItems]) (fun h => L.idle h)
    | _ => exact cl_same L rfl rfl
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨rfl, fun _ => (⟨rfl, rfl, rfl, rfl⟩), fun cs h => (by cases h), fun cs h => (by cases h),
        fun cs h => (by cases h), fun cs h => (by cases h)⟩
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      have hcn' : w.core = none := by simpa using hcn
      have hchn : w.chan.core = none := by
        have := L.cores; rw [hcn'] at this; simpa using this
      obtain ⟨he, hr, hi, ht⟩ := L.idle hchn
      have hfc := feed_chan { w with core := some (Account.initial w.policy) } .launched
      have hfs := feed_store { w with core := some (Account.initial w.policy) } .launched
      unfold World.launched
      dsimp only
      split
      · rename_i hst
        exact cl_started (by rw [hfc.2]; rfl) (by rw [hfs]; exact hst) (by rw [hfc.1]; exact hchn)
          (by rw [hfc.1]; exact he) (by rw [hfc.1]; exact hr) (by rw [hfc.1]; exact hi) (by rw [hfc.1]; exact ht)
      · rename_i hst
        refine ⟨by simp only [hfc.1, hfc.2, hfs]; simp [hchn, hst], fun h' => ?_, fun cs h' => ?_, fun cs h' => ?_,
          fun cs h' => ?_, fun cs h' => ?_⟩
        · rw [hfc.1]; exact L.idle (by rw [hfc.1] at h'; exact h')
        all_goals (rw [hfc.1] at h'; simp only [hchn] at h'; cases h')
    · cases h
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · refine cl_foldIte _ _ _ _ _ ?_
      exact cl_congr L rfl rfl (fun x => Iff.rfl) (fun h' => L.idle h') (accountResetWrite_isSome w.store x.2.2 x.2.1)
    · exact cl_congr L rfl rfl (fun x => Iff.rfl) (fun h' => L.idle h')
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · rename_i hn
      have hn' : w.store.state = none := Option.isNone_iff_eq_none.mp hn
      have hcs : w.core.isSome = true := by
        cases hc : w.core with
        | some _ => rfl
        | none => rw [(inv.resets.firstIdle hc).2] at hx; simp at hx
      have hchn : w.chan.core = none := by
        have := L.cores; rw [hn'] at this; simpa using this
      obtain ⟨he, hr, hi, ht⟩ := L.idle hchn
      refine cl_foldIte _ _ _ _ _ ?_
      split
      · rename_i hsome; simp [hchn] at hsome
      · exact cl_started hcs rfl hchn he hr hi ht
    · exact cl_congr L rfl rfl (fun x => Iff.rfl) (fun h' => L.idle h')
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    have hE := fun x => mem_filterMap_erase he Channels.Effect.item? x
    have hcs : w.chan.core.isSome = true := by
      cases hc : w.chan.core with
      | some _ => rfl
      | none => rw [(L.idle hc).1] at he; simp at he
    have moved : ∀ (W : World), W.chan.core = w.chan.core → W.core.isSome = w.core.isSome →
        W.store.state.isSome = w.store.state.isSome → (∀ x, x ∈ W.chItems ↔ x ∈ w.chItems) → CL W :=
      fun W hc hcore hst hit => cl_congr L hc hcore hit (fun h' => by rw [hc] at h'; rw [h'] at hcs; cases hcs) hst
    cases e with
    | readState t c =>
      refine moved _ rfl rfl rfl fun x => ?_
      simp only [World.chItems, World.chPerformEffect, List.filterMap_append, List.mem_append, List.filterMap_cons,
        List.filterMap_nil, Channels.Input.item?, List.mem_cons, List.not_mem_nil, or_false, hE, Channels.Effect.item?,
        Option.some.injEq]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
    | send t r =>
      refine moved _ rfl rfl rfl fun x => ?_
      simp only [World.chItems, World.chPerformEffect, List.map_append, List.mem_append, List.map_cons, List.map_nil,
        List.mem_cons, List.not_mem_nil, or_false, hE, Channels.Effect.item?, Option.some.injEq]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
    | commit t p =>
      refine moved _ rfl rfl rfl fun x => ?_
      simp only [World.chItems, World.chPerformEffect, List.filterMap_append, List.mem_append, List.filterMap_cons,
        List.filterMap_nil, Channels.Input.item?, List.mem_cons, List.not_mem_nil, or_false, hE, Channels.Effect.item?,
        Option.some.injEq]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
    | startTimer t m =>
      refine moved _ rfl rfl rfl fun x => ?_
      simp only [World.chItems, World.chPerformEffect, List.map_append, List.mem_append, List.map_cons, List.map_nil,
        List.mem_cons, List.not_mem_nil, or_false, hE, Channels.Effect.item?, Option.some.injEq]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
    | resetsSettled =>
      show CL (World.feed _ _)
      refine cl_congr L (by rw [(feed_chan _ _).1]) (by rw [(feed_chan _ _).2]) (fun x => ?_)
        (fun h' => by rw [(feed_chan _ _).1] at h'; rw [h'] at hcs; cases hcs) (by rw [feed_store])
      simp only [World.chItems, (feed_chan _ _).1, List.mem_append, hE, Channels.Effect.item?, reduceCtorEq, or_false]
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, _, rfl⟩ := h
      have hR := fun x => mem_map_erase hr (fun r => (r.1, Channels.Cls.req r.2)) x
      refine cl_congr L rfl rfl (fun x => ?_) (fun h' => ?_)
      · simp only [World.chItems, List.filterMap_append, List.mem_append, List.filterMap_cons, List.filterMap_nil,
          Channels.Input.item?, List.mem_cons, List.not_mem_nil, or_false, hR]
        constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
      · have := (L.idle h').2.1; rw [this] at hr; cases hr
    · cases h
  | chFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨request, hr, rfl⟩ := h
    have hR := fun x => mem_map_erase hr (fun r => (r.1, Channels.Cls.req r.2)) x
    refine cl_congr L rfl rfl (fun x => ?_) (fun h' => ?_)
    · simp only [World.chItems, List.filterMap_append, List.mem_append, List.filterMap_cons, List.filterMap_nil,
        Channels.Input.item?, List.mem_cons, List.not_mem_nil, or_false, hR]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
    · have := (L.idle h').2.1; rw [this] at hr; cases hr
  | chFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    have hT := fun x => mem_map_erase ht (fun t => (t, Channels.Cls.timer)) x
    refine cl_congr L rfl rfl (fun x => ?_) (fun h' => ?_)
    · simp only [World.chItems, List.filterMap_append, List.mem_append, List.filterMap_cons, List.filterMap_nil,
        Channels.Input.item?, List.mem_cons, List.not_mem_nil, or_false, hT]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
    · have := (L.idle h').2.2.2; rw [this] at ht; cases ht
  | chDeliver i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hin, rfl⟩ := h
      have hI := fun x => mem_filterMap_erase hin Channels.Input.item? x
      refine cl_feed (W0 := { w with chan := { w.chan with inbox := w.chan.inbox.eraseIdx i } }) L rfl rfl input
        (fun x hx => ?_) (fun x hx hne => ?_) (fun h' => ?_) (fun cs hc y hy e he ha => ?_)
        (fun g src h' => absurd h' (P input (List.mem_of_getElem? hin) g src))
      · simp only [World.chItems, List.mem_append] at hx ⊢
        rcases hx with ((hx | hx) | hx) | hx
        · exact .inl (.inl (.inl hx))
        · exact .inl (.inl (.inr hx))
        · exact .inl (.inr ((hI x).mpr (.inl hx)))
        · exact .inr hx
      · simp only [World.chItems, List.mem_append] at hx ⊢
        rcases hx with ((hx | hx) | hx) | hx
        · exact .inl (.inl (.inl hx))
        · exact .inl (.inl (.inr hx))
        · rcases (hI x).mp hx with hx | hx
          · exact .inl (.inr hx)
          · exact absurd rfl (hne x hx)
        · exact .inr hx
      · rw [h'] at hcs; cases hcs
      · exact L.kinds cs hc y (by
          simp only [World.chItems, List.mem_append]
          exact .inl (.inr ((hI y).mpr (.inr hy)))) e he ha
    · cases h
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      refine cl_feedPlain L ?_ ?_ ?_ ?_ ?_ ?_ _ ?_ ?_ <;> first | rfl | (intro g src h'; simp only [Channels.Input.pushed.injEq] at h'; obtain ⟨rfl, -⟩ := h'; rfl)
    · cases h
  | watch c | rejoin c | openChannel c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      refine cl_feedPlain L ?_ ?_ ?_ ?_ ?_ ?_ _ ?_ ?_ <;> first | rfl | (intro g src h; cases h)
    · cases h
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    refine cl_feedPlain L ?_ ?_ ?_ ?_ ?_ ?_ _ ?_ ?_ <;> first | rfl | (intro g src h; cases h)
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | commit t p =>
      have hmem := List.mem_of_getElem? he
      obtain ⟨c, hext⟩ := core_of_mem inv.ext hmem
      have hok := ((inv.ext.inv c hext).commitHead t p hmem).2
      exact cl_same L rfl rfl (commit_isSome hok w.store)
    | _ => exact cl_same L rfl rfl
  | extLaunch | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      first | exact extSame _ _ rfl rfl rfl | exact cl_same L rfl rfl
    · cases h
  | recordPage _ => obtain ⟨rfl, -⟩ := next_recordPage h; exact cl_same L rfl rfl
  | observe i =>
    obtain ⟨p, -, hr, -, rfl⟩ := next_observe h
    exact cl_observe (cl_same (w' := { w with pages := w.pages.eraseIdx i }) L rfl rfl) p hr
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; exact feedSame _ _ rfl rfl rfl)
      | (subst h; exact extSame _ _ rfl rfl rfl)
      | (subst h; exact cl_same L rfl rfl)
      | (subst h; exact cl_congr L rfl rfl (fun x => Iff.rfl) (fun h' => L.idle h'))
      | cases h

theorem cl_of_reachable {w : World} (h : Reachable w) : CL w := by
  induction h with
  | initial =>
    exact ⟨rfl, fun _ => (⟨rfl, rfl, rfl, rfl⟩), fun cs h => (by cases h), fun cs h => (by cases h),
      fun cs h => (by cases h), fun cs h => (by cases h)⟩
  | fresh =>
    exact ⟨rfl, fun _ => (⟨rfl, rfl, rfl, rfl⟩), fun cs h => (by cases h), fun cs h => (by cases h),
      fun cs h => (by cases h), fun cs h => (by cases h)⟩
  | step hr s ih => exact cl_step ih (inv_of_reachable hr) (chInv_of_reachable hr).plain s

/-! ### A terminal world: every member channel is synced -/

/-- Every entry of a channel's log is at most its pts. -/
theorem log_le {c : ChannelState} (gc : GoodChan c) {e : LogEntry} (he : e ∈ c.log) : e.pts ≤ c.pts :=
  (gc.chain.bounds.2 e he).2

/-- A world with no quiescent step left has every channel of the server synced (a channel the account left aside): no
channel item is on its way, so no member channel is busy (a request for it would be answered), its idle entry wants
nothing, and the user would open it if it were behind. -/
theorem channel_terminal_synced {w : World} (h : Reachable w) (t : Terminal w) {c : ChannelState}
    (hc : c ∈ w.server.channels) : ChannelSynced w c.id := by
  intro hleft
  obtain ⟨inv, cinv⟩ := inv_chInv_of_reachable h
  have hg := good_of_inv inv
  have L := cl_of_reachable h
  have hwat := terminal_watches t
  have no : ∀ ch, ch.quiescent = true → w.next ch = none := by
    intro ch hq
    cases hn : w.next ch with
    | none => rfl
    | some w' => exact absurd (quiescent_of ch hq (.inl hwat) hn) (t w')
  have hch := channel?_of_mem hg hc
  have hpts := channelPts?_of hch
  obtain ⟨ac, hac⟩ : ∃ ac, w.core = some ac := by
    cases hco : w.core with
    | some c => exact ⟨c, rfl⟩
    | none => have := no .launch rfl; simp [World.next, hco] at this
  obtain ⟨cs, hcs⟩ : ∃ cs, w.chan.core = some cs := by
    have := L.cores; rw [hac, terminal_state h t] at this
    exact Option.isSome_iff_exists.mp (by simpa using this)
  have he : w.chan.effects = [] := by
    cases hx : w.chan.effects with
    | nil => rfl
    | cons e _ => have := no (.chPerform 0) rfl; simp [World.next, hx] at this
  have hi : w.chan.inbox = [] := by
    cases hx : w.chan.inbox with
    | nil => rfl
    | cons e _ => have := no (.chDeliver 0) rfl; simp [World.next, hx, hcs] at this
  have ht : w.chan.timers = [] := by
    cases hx : w.chan.timers with
    | nil => rfl
    | cons e _ => have := no (.chFire 0) rfl; simp [World.next, hx] at this
  have hs := L.live cs hcs
  -- the channel's entry is idle: a busy one's item would be a request, which the server answers
  have hidle : (cs.get ⟨c.id⟩).running = none := by
    cases hr : (cs.get ⟨c.id⟩).running with
    | none => rfl
    | some ρ =>
      exfalso
      have hm := Channels.mem_of_get_running hr
      have hp := L.pending cs hcs _ hm ρ hr
      simp only [World.chItems, he, hi, ht, List.filterMap_nil, List.nil_append, List.map_nil, List.append_nil,
        List.mem_map] at hp
      obtain ⟨⟨tk, req⟩, hreq, hx⟩ := hp
      simp only [Prod.mk.injEq] at hx
      obtain ⟨-, hcls⟩ := hx
      obtain ⟨tk', req', basis, f, rfl⟩ : ∃ tk req' basis f, ρ = .request tk req' basis f := by
        cases ρ <;> simp [Channels.Running.cls] at hcls ⊢
      simp only [Channels.Running.cls, Channels.Cls.req.injEq] at hcls; subst hcls
      have hok := ((cinv.core cs hcs) _ hm).run tk' req basis f (.inl hr)
      have hcid : req.channel = ⟨c.id⟩ := by
        unfold Channels.ReqOk at hok
        cases req with
        | difference ch p l => exact hok.1
        | dialog ch => exact hok
      obtain ⟨i, hi'⟩ := List.getElem?_of_mem hreq
      have hsome := chAnswerOf_isSome (w := w) (r := req) (by rw [hcid, hpts]; rfl)
      have := no (.chAnswer i) rfl
      simp only [World.next, hi', Option.map_eq_none_iff] at this
      rw [this] at hsome; cases hsome
  have hcalm := (Channels.calm_get hs ⟨c.id⟩).settled hidle
  -- not behind, else the user opens it (a channel without a state is at 0, below its pts)
  have hnb : ¬ ((w.store.channels.state c.id).map (·.pts)).getD 0 < c.pts := by
    intro hlt
    have := no (.openChannel c.id) rfl
    simp only [World.next] at this
    split at this
    · cases this
    · rename_i hnot
      apply hnot
      simp only [World.channelBehind, hcs, hpts, Option.isSome_some, Bool.true_and, Channels.Channel.idle, hidle,
        Option.isNone_none, hcalm.1, hcalm.2.1, hcalm.2.2, Array.isEmpty_empty, Option.getD_some,
        Bool.and_true, Bool.not_false, Bool.and_eq_true, decide_eq_true_eq]
      exact ⟨by simpa using hleft, by simpa using hlt⟩
  rcases cinv.store c hc with ⟨hnone, -⟩ | ⟨st, hst, hle, hcl⟩
  · rw [hnone] at hnb; have : 1 ≤ c.pts := (hg.each c hc).chain.bounds.1; simp at hnb; omega
  rw [hst] at hnb; simp only [Option.map_some, Option.getD_some] at hnb
  have heq : st.pts = c.pts := by omega
  refine ⟨by rw [hst, hpts]; simp [heq], fun id => ?_⟩
  rcases hcl id with hh | hcl
  · exact .inr hh
  · left
    rw [channelRecord_of hg hc]
    exact hcl.1 (fun e he hlt => by have := log_le (hg.each c hc) he; omega)

end Proofs

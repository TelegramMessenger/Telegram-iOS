import Proofs.World.ChannelDecrease
import Proofs.World.LivenessMeasure

/-! What an account step adds to the channel measure (M3 Task 4): at most `World.delta`, which reads the server's
channels' pts only. The chain's end taken asks the channel machine for resets, the reset's write moves channels' stored
states and tells the machine, a launch starts the machine and asks for the owed resets; each touches one channel at a
time, by at most `dPer` of its pts. -/

namespace Proofs

open Model SyncCore Channels

/-! ### One channel's step, bounded -/

theorem chFed_andThen (W : World) (r : Stepped Unit) (next : State Unit → Stepped Unit) :
    chFed W (r.andThen next) = chFed (chFed W r) (next r.state) := by
  simp [chFed, Stepped.andThen, List.append_assoc]

/-- The channel machine's step for `id` costs at most `K` more than `id`'s part was. -/
theorem fed_bound {W : World} (hg : GoodChannels W.server) {s : State Unit} {r : Stepped Unit} {id : ChannelId}
    (hcs : W.chan.core = some s) (live : Live s) (live' : Live r.state) (hloc : Local s id r)
    (hfr : ∀ e ∈ r.effects, ∀ t', e.token? = some t' → s.nextToken ≤ t'.n) {K : Nat}
    (hpot : pot (W.env id) ((chFed W r).facts id) id r ≤
      locC (W.env id) (W.facts id) (s.get id) + s.accountAsked.length + K) :
    (chFed W r).chMeasure ≤ W.chMeasure + K := by
  have := fed_split (W1 := chFed W r) (D := 0) hg hcs live live' rfl hloc rfl hg (fun _ => rfl) rfl
    (fun e he _ ρ hρ => facts_fed _ _ hfr e.1 (live.lt e he ρ.token (by simp [Channel.awaits, hρ])))
    (by rw [itemsCost_fed _ _ hloc]; rfl)
  omega

/-- A wanted reset or poll added to an entry costs at most its flag. -/
theorem locC_flag (E : Env) (F : Token → Facts) (c c' : Channel Unit) (hr : c'.running = c.running)
    (hp : c.wantPoll = true → c'.wantPoll = true) (hres : c.wantReset = true → c'.wantReset = true) (hh : c'.held = c.held)
    (hflag : c'.wantPoll = true ∨ c'.wantReset = true) :
    locC E F c' ≤ locC E F c + Qc + Rc + Kp * E.S := by
  have hb : behC E c' = 0 := behC_flag E c' (by simp [hasFlag]; rcases hflag with h | h <;> simp [h])
  have hfl : flagC E c' ≤ flagC E c + Qc + Rc + Kp * E.S := by
    unfold flagC; rw [hh]
    have h1 : (if c'.wantPoll = true then Qc else 0) ≤ (if c.wantPoll = true then Qc else 0) + Qc := by
      split <;> split <;> omega
    have h2 : (if c'.wantReset = true then Rc + Kp * E.S else 0) ≤ (if c.wantReset = true then Rc + Kp * E.S else 0) +
        (Rc + Kp * E.S) := by split <;> split <;> omega
    omega
  unfold locC entC; rw [hb, hr]
  omega

theorem local_askReset (s : State Unit) (id : ChannelId) : Local s id (s.askReset id) := by
  unfold State.askReset; dsimp only; split
  · exact local_none s id
  · exact local_next ..

theorem local_storeChanged (s : State Unit) (id : ChannelId) (st : Option Channels.ChannelState) :
    Local s id (s.onStoreChanged id st) := by
  unfold State.onStoreChanged; dsimp only; split
  · exact local_none s id
  · exact local_next ..

theorem locC_facts (E : Env) {F G : Token → Facts} (c : Channel Unit)
    (h : ∀ ρ, c.running = some ρ → F ρ.token = G ρ.token) : locC E F c = locC E G c := by
  unfold locC; rw [entC_congr E c h]

/-- A reset asked for one channel costs at most its flag. -/
theorem pot_askReset (E : Env) (F G : Token → Facts) (s : State Unit) (id : ChannelId)
    (hreach : (s.get id).reachable = true) (hw : (s.get id).watchers = 0) (hrs : (F s.token).rs = false)
    (hFG : ∀ ρ, (s.get id).running = some ρ → F ρ.token = G ρ.token) :
    pot E F id (s.askReset id) ≤ locC E G (s.get id) + s.accountAsked.length + (Qc + Rc + Kp * E.S) := by
  rw [← locC_facts E (s.get id) hFG]
  unfold State.askReset; dsimp only; split
  · rw [pot_none]; omega
  · have h1 := pot_next E F s id { s.get id with wantReset := true } hreach hw hrs
    have h2 := locC_flag E F (s.get id) { s.get id with wantReset := true } rfl (fun h => h) (fun _ => rfl) rfl (.inr rfl)
    exact Nat.le_trans (Nat.le_trans (Nat.le_add_right _ _) h1) (by omega)

/-- Another writer moved one channel: its poll costs at most its flag. -/
theorem pot_storeChanged (E : Env) (F G : Token → Facts) (s : State Unit) (id : ChannelId)
    (st : Option Channels.ChannelState)
    (hreach : (s.get id).reachable = true) (hw : (s.get id).watchers = 0) (hrs : (F s.token).rs = false)
    (hFG : ∀ ρ, (s.get id).running = some ρ → F ρ.token = G ρ.token) :
    pot E F id (s.onStoreChanged id st) ≤ locC E G (s.get id) + s.accountAsked.length + (Qc + Rc + Kp * E.S) := by
  rw [← locC_facts E (s.get id) hFG]
  unfold State.onStoreChanged; dsimp only; split
  · rw [pot_none]; omega
  · have h1 := pot_next E F s id { s.get id with stored := st, wantPoll := true } hreach hw hrs
    have h2 := locC_flag E F (s.get id) { s.get id with stored := st, wantPoll := true } rfl (fun _ => rfl) (fun h => h)
      rfl (.inl rfl)
    exact Nat.le_trans (Nat.le_trans (Nat.le_add_right _ _) h1) (by omega)

/-! ### Folds of one-channel steps -/

/-- What a fed world needs for the one-channel bounds: the core, live, its inbox's tokens older than its counter, no
view watching, the server's channels good. -/
structure FedOk (W : World) (s : State Unit) : Prop where
  core : W.chan.core = some s
  live : Live s
  inLt : ∀ x ∈ W.chan.inbox, ∀ (τ : Token) k, x.item? = some (τ, k) → τ.n < s.nextToken
  watch : ∀ x, (s.get x).watchers = 0
  good : GoodChannels W.server

theorem FedOk.rs {W : World} {s : State Unit} (h : FedOk W s) {s' : State Unit} (hn : s.nextToken ≤ s'.nextToken)
    (n : ChannelId) (W' : World) (hin : W'.chan.inbox = W.chan.inbox) : (W'.facts n s'.token).rs = false :=
  rs_new (fun x hx k hk => by
    rw [hin] at hx
    have := h.inLt x hx _ k hk; simp [State.token] at this; omega) n

/-- One channel's step under `FedOk`: the bound, and `FedOk` again. -/
theorem fedOk_step {W : World} {s : State Unit} (h : FedOk W s) {r : Stepped Unit} {id : ChannelId}
    (hloc : Local s id r) (hlive : LiveR s r) (hfr : Fresh s r) (hwat : WatchSame s r) {K : Nat}
    (hpot : pot (W.env id) ((chFed W r).facts id) id r ≤
      locC (W.env id) (W.facts id) (s.get id) + s.accountAsked.length + K) :
    FedOk (chFed W r) r.state ∧ (chFed W r).chMeasure ≤ W.chMeasure + K := by
  refine ⟨⟨rfl, hlive.1, fun x hx τ k hk => Nat.lt_of_lt_of_le (h.inLt x hx τ k hk) hlive.2,
    fun x => by rw [hwat.2 x]; exact h.watch x, h.good⟩, ?_⟩
  exact fed_bound h.good h.core h.live hlive.1 hloc (fun e he t' ht => (hfr.2 e he t' ht).1) hpot

theorem fresh_askReset (s : State Unit) (id : ChannelId) : Fresh s (s.askReset id) := by
  unfold State.askReset; dsimp only; split
  · exact fresh_none s s rfl
  · exact fresh_next ..

/-- An asked reset under `FedOk`. -/
theorem fedOk_askReset {W : World} {s : State Unit} (h : FedOk W s) (id : ChannelId) :
    FedOk (chFed W (s.askReset id)) (s.askReset id).state ∧
      (chFed W (s.askReset id)).chMeasure ≤ W.chMeasure + (Qc + Rc + Kp * W.sPts id) := by
  refine fedOk_step h (local_askReset s id) (liveR_askReset h.live id) (fresh_askReset s id) (watch_askReset s id) ?_
  exact pot_askReset (W.env id) _ (W.facts id) s id (calm_get h.live id).reach (h.watch id)
    (h.rs (Nat.le_refl _) id _ rfl)
    (fun ρ hρ => facts_fed _ _ (fun e he t' ht => ((fresh_askReset s id).2 e he t' ht).1) id
      (h.live.lt _ (mem_of_get_running hρ) ρ.token (by simp [Channel.awaits, hρ])))

/-- The asked resets' fold costs at most each asked channel's flag. -/
theorem fedOk_askFold (ids : List ChannelId) : ∀ {W : World} (acc : Stepped Unit), FedOk (chFed W acc) acc.state →
    FedOk (chFed W (ids.foldl (fun acc id => acc.andThen (·.askReset id)) acc))
        (ids.foldl (fun acc id => acc.andThen (·.askReset id)) acc).state ∧
      (chFed W (ids.foldl (fun acc id => acc.andThen (·.askReset id)) acc)).chMeasure ≤
        (chFed W acc).chMeasure + (ids.map fun id => Qc + Rc + Kp * W.sPts id).sum := by
  induction ids with
  | nil => intro W acc h; exact ⟨h, by simp⟩
  | cons id rest ih =>
    intro W acc h
    simp only [List.foldl_cons]
    have h1 := fedOk_askReset h id
    have hf : FedOk (chFed W (acc.andThen (·.askReset id))) (acc.andThen (·.askReset id)).state := by
      rw [chFed_andThen]; exact h1.1
    have hm : (chFed W (acc.andThen (·.askReset id))).chMeasure ≤ (chFed W acc).chMeasure + (Qc + Rc + Kp * W.sPts id) := by
      rw [chFed_andThen]; exact h1.2
    obtain ⟨h2, h3⟩ := ih (acc.andThen (·.askReset id)) hf
    refine ⟨h2, ?_⟩
    simp only [List.map_cons, List.sum_cons]
    omega

/-- The context's asked channels change: the core's part changes by their count. -/
theorem chMeasure_asked {W : World} {s : State Unit} (hc : W.chan.core = some s) (a : List ChannelId) :
    (chFed W (Stepped.none { s with accountAsked := a })).chMeasure + s.accountAsked.length =
      W.chMeasure + a.length := by
  have hW : chFed W (Stepped.none { s with accountAsked := a }) =
      { W with chan := { W.chan with core := some { s with accountAsked := a } } } := by
    simp [chFed, Stepped.none]
  rw [hW]
  have hf : ∀ n t, World.facts { W with chan := { W.chan with core := some { s with accountAsked := a } } } n t =
      W.facts n t := facts_congr rfl rfl rfl
  have hs : serverCost { W with chan := { W.chan with core := some { s with accountAsked := a } } } = serverCost W := by
    unfold serverCost World.channelBehind; rw [hc]; rfl
  have hco : coreCost { W with chan := { W.chan with core := some { s with accountAsked := a } } } + s.accountAsked.length
      = coreCost W + a.length := by
    have hf' : ∀ n, World.facts { W with chan := { W.chan with core := some { s with accountAsked := a } } } n =
        W.facts n := fun n => funext (hf n)
    unfold coreCost entryCost; rw [hc]; simp only [Option.map_some, Option.getD_some, hf']
    have : World.env { W with chan := { W.chan with core := some { s with accountAsked := a } } } = W.env := rfl
    rw [this]; omega
  have hi : itemsCost { W with chan := { W.chan with core := some { s with accountAsked := a } } } = itemsCost W := rfl
  unfold World.chMeasure; omega

theorem length_eraseDups_le {α : Type} [BEq α] : (l : List α) → l.eraseDups.length ≤ l.length
  | [] => by simp
  | a :: as => by
    rw [List.eraseDups_cons, List.length_cons]
    have h1 := length_eraseDups_le (as.filter (fun b => !b == a))
    have h2 := List.length_filter_le (fun b => !b == a) as
    have h3 : (a :: as).length = as.length + 1 := rfl
    omega
termination_by l => l.length
decreasing_by
  have := List.length_filter_le (fun b => !b == a) as
  simp only [List.length_cons]; omega

/-- The context's end emitted with nothing to wait for: one effect more. -/
theorem chMeasure_settled (W : World) (r : Stepped Unit) :
    (chFed W { r with effects := r.effects.push .resetsSettled }).chMeasure = (chFed W r).chMeasure + 1 := by
  have hf : ∀ n t, (chFed W { r with effects := r.effects.push .resetsSettled }).facts n t = (chFed W r).facts n t :=
    facts_congr rfl rfl (by simp [chFed, List.filter_append, isCommitE])
  have hs : serverCost (chFed W { r with effects := r.effects.push .resetsSettled }) = serverCost (chFed W r) := rfl
  have hc : coreCost (chFed W { r with effects := r.effects.push .resetsSettled }) = coreCost (chFed W r) :=
    coreCost_congr rfl hf rfl
  have hi : itemsCost (chFed W { r with effects := r.effects.push .resetsSettled }) = itemsCost (chFed W r) + 1 := by
    unfold itemsCost
    have h1 : effCost (chFed W { r with effects := r.effects.push .resetsSettled }) = effCost (chFed W r) := rfl
    have h2 : inCost (chFed W { r with effects := r.effects.push .resetsSettled }) = inCost (chFed W r) := rfl
    have h3 : (chFed W { r with effects := r.effects.push .resetsSettled }).env = (chFed W r).env := rfl
    rw [h1, h2, h3]
    simp only [chFed, Array.toList_push, List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons,
      List.sum_nil, List.append_assoc]
    simp [effCost, effC]
    omega
  unfold World.chMeasure; rw [hs, hc, hi]; omega

/-- Resets asked for: each asked channel's flag and its place in the context, and the context's end. -/
theorem fedOk_resetAsked {W : World} {s : State Unit} (h : FedOk W s) (ids : List ChannelId) (fa : Bool) :
    FedOk (chFed W (s.onResetAsked ids fa)) (s.onResetAsked ids fa).state ∧
      (chFed W (s.onResetAsked ids fa)).chMeasure ≤ W.chMeasure + ids.eraseDups.length +
        (ids.eraseDups.map fun id => Qc + Rc + Kp * W.sPts id).sum + 1 := by
  generalize ha : (s.accountAsked ++ (if fa then ids.eraseDups.filter (fun id => !(s.get id).excluded) else [])).eraseDups = a
  have hlen : a.length ≤ s.accountAsked.length + ids.eraseDups.length := by
    rw [← ha]
    refine Nat.le_trans (length_eraseDups_le _) ?_
    rw [List.length_append]
    split
    · exact Nat.add_le_add_left (List.length_filter_le _ _) _
    · simp
  have h0 : FedOk (chFed W (Stepped.none { s with accountAsked := a })) { s with accountAsked := a } :=
    ⟨rfl, live_congr h.live rfl rfl, h.inLt, h.watch, h.good⟩
  have hm0 := chMeasure_asked h.core a
  obtain ⟨hF, hM⟩ := fedOk_askFold ids.eraseDups (W := W) (Stepped.none { s with accountAsked := a }) h0
  unfold State.onResetAsked
  simp only [ha]
  split
  · refine ⟨⟨rfl, hF.live, hF.inLt, hF.watch, hF.good⟩, ?_⟩
    rw [chMeasure_settled]
    omega
  · exact ⟨hF, by omega⟩

/-- Another writer's change told to the machine, under `FedOk`. -/
theorem fedOk_storeChanged {W : World} {s : State Unit} (h : FedOk W s) (id : ChannelId)
    (st : Option Channels.ChannelState) :
    FedOk (W.chFeed (.storeChanged id st)) (s.onStoreChanged id st).state ∧
      (W.chFeed (.storeChanged id st)).chMeasure ≤ W.chMeasure + (Qc + Rc + Kp * W.sPts id) := by
  have hstep : s.step (.storeChanged id st) = s.onStoreChanged id st := rfl
  have hfr : Fresh s (s.onStoreChanged id st) := hstep ▸ fresh_step s (.storeChanged id st)
  rw [chFeed_fed h.core]
  rw [hstep]
  refine fedOk_step h (local_storeChanged s id st) (hstep ▸ liveR_step h.live _ (fun _ _ hp => by cases hp)) hfr
    (hstep ▸ watch_step h.live _ (fun _ hp => by cases hp) (fun _ hp => by cases hp)) ?_
  exact pot_storeChanged (W.env id) _ (W.facts id) s id st (calm_get h.live id).reach (h.watch id)
    (h.rs (Nat.le_refl _) id _ rfl)
    (fun ρ hρ => facts_fed _ _ (fun e he t' ht => (hfr.2 e he t' ht).1) id
      (h.live.lt _ (mem_of_get_running hρ) ρ.token (by simp [Channel.awaits, hρ])))

/-- The changes told for a list of channels. -/
theorem fedOk_storeFold {α : Type} (l : List α) (f : α → ChannelId) (g : α → Option Channels.ChannelState) :
    ∀ {W : World} {s : State Unit}, FedOk W s →
      ∃ s', FedOk (l.foldl (fun w d => w.chFeed (.storeChanged (f d) (g d))) W) s' ∧
        (l.foldl (fun w d => w.chFeed (.storeChanged (f d) (g d))) W).chMeasure ≤
          W.chMeasure + (l.map fun d => Qc + Rc + Kp * W.sPts (f d)).sum := by
  induction l with
  | nil => intro W s h; exact ⟨s, h, by simp⟩
  | cons d rest ih =>
    intro W s h
    simp only [List.foldl_cons]
    obtain ⟨h1, h2⟩ := fedOk_storeChanged h (f d) (g d)
    obtain ⟨s', h3, h4⟩ := ih h1
    have hS : ∀ x, (W.chFeed (.storeChanged (f d) (g d))).sPts x = W.sPts x := fun x => by
      unfold World.sPts; rw [chFeed_server]
    simp only [hS] at h4
    refine ⟨s', h3, ?_⟩
    simp only [List.map_cons, List.sum_cons]
    omega

/-- The changes told for a list of channels, bounded. -/
theorem fedOk_storeFold_le {α : Type} (l : List α) (f : α → ChannelId) (g : α → Option Channels.ChannelState)
    {W : World} {s : State Unit} (h : FedOk W s) (S : ChannelId → Nat) (hS : ∀ y, W.sPts y = S y) :
    (l.foldl (fun w d => w.chFeed (.storeChanged (f d) (g d))) W).chMeasure ≤
      W.chMeasure + (l.map fun d => Qc + Rc + Kp * S (f d)).sum := by
  obtain ⟨_, _, hb⟩ := fedOk_storeFold l f g h; simp only [hS] at hb; exact hb

/-- The changes told for the listed channels of a list. -/
theorem fedOk_storeFoldIte {α : Type} (l : List α) (p : α → Bool) (f : α → ChannelId)
    (g : α → Option Channels.ChannelState) :
    ∀ {W : World} {s : State Unit}, FedOk W s →
      ∃ s', FedOk (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) W) s' ∧
        (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) W).chMeasure ≤
          W.chMeasure + (l.map fun d => Qc + Rc + Kp * W.sPts (f d)).sum := by
  induction l with
  | nil => intro W s h; exact ⟨s, h, by simp⟩
  | cons d rest ih =>
    intro W s h
    simp only [List.foldl_cons]
    by_cases hp : p d = true
    · rw [if_pos hp]
      obtain ⟨h1, h2⟩ := fedOk_storeChanged h (f d) (g d)
      obtain ⟨s', h3, h4⟩ := ih h1
      have hS : ∀ x, (W.chFeed (.storeChanged (f d) (g d))).sPts x = W.sPts x := fun x => by
        unfold World.sPts; rw [chFeed_server]
      simp only [hS] at h4
      refine ⟨s', h3, ?_⟩
      simp only [List.map_cons, List.sum_cons]
      omega
    · rw [if_neg hp]
      obtain ⟨s', h3, h4⟩ := ih h
      refine ⟨s', h3, ?_⟩
      simp only [List.map_cons, List.sum_cons]
      omega

theorem fedOk_storeFoldIte_le {α : Type} (l : List α) (p : α → Bool) (f : α → ChannelId)
    (g : α → Option Channels.ChannelState) {W : World} {s : State Unit} (h : FedOk W s) (S : ChannelId → Nat)
    (hS : ∀ y, W.sPts y = S y) :
    (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) W).chMeasure ≤
      W.chMeasure + (l.map fun d => Qc + Rc + Kp * S (f d)).sum := by
  obtain ⟨_, _, hb⟩ := fedOk_storeFoldIte l p f g h; simp only [hS] at hb; exact hb

/-! ### Another writer moves a channel's stored state -/

theorem runC_st_le (E E' : Env) (F F' : Token → Facts) (ρ : Running) (hS : E'.S = E.S)
    (hca : (F' ρ.token).ca = (F ρ.token).ca) : runC E' F' ρ ≤ runC E F ρ + E.z + Lc := by
  have hz : E'.z = E.z := by simp [Env.z, hS]
  cases ρ with
  | read t reset =>
    simp only [runC, hS, hz]
    have : (if (F' t).rs = true then E.z + Lc else 0) ≤ E.z + Lc := by split <;> omega
    omega
  | request t req b f =>
    simp only [runC]
    have h1 : reserve E' req = reserve E req := by cases req <;> simp [reserve, hS]
    have h2 : (if (b != E'.st) = true then E'.z else 0) ≤ E.z := by rw [hz]; split <;> omega
    omega
  | retry t req b f =>
    simp only [runC]
    have h1 : reserve E' req = reserve E req := by cases req <;> simp [reserve, hS]
    have h3 : zeroP E' req = zeroP E req := by unfold zeroP; rw [hS]
    have h2 : (if (b != E'.st) = true then E'.z else 0) ≤ E.z := by rw [hz]; split <;> omega
    omega
  | commit t pl after =>
    simp only [Running.token] at hca
    simp only [runC]
    rw [hca, hS]
    have k1 := ite_zero_le ((finalAfter after && decide ((if (F t).ca = true then E'.stPts else pl.pts) < E.S)) = true) Lc
    have k2 : (if (F' t).cs = true then E'.z else 0) ≤ E.z := by rw [hz]; split <;> omega
    omega

/-- Another writer moved channel `ch`'s stored state: its gap, its being behind and its stale reads and guards. -/
theorem store_one {W W' : World} (hg : GoodChannels W.server) {s : State Unit} (hcs : W.chan.core = some s)
    (live : Live s) (ch : Nat) (hsv : W'.server = W.server) (hchan : W'.chan = W.chan)
    (hother : ∀ x, x ≠ ch → W'.store.channels.state x = W.store.channels.state x) :
    W'.chMeasure ≤ W.chMeasure + (Kp * W.sPts ⟨ch⟩ + (W.env ⟨ch⟩).z + 2 * Lc) := by
  have hcs' : W'.chan.core = some s := by rw [hchan]; exact hcs
  have hgW : GoodChannels W'.server := hsv ▸ hg
  have hpairs : W'.pairs = W.pairs := by unfold World.pairs; rw [hsv]
  have henv : ∀ m : ChannelId, m ≠ ⟨ch⟩ → W'.env m = W.env m := fun m hm => by
    have : m.id ≠ ch := fun h => hm (by cases m; simp_all)
    simp [World.env, World.sPts, World.stState, hsv, hchan, hother _ this]
  rw [measure_split hcs live hg.ids ⟨ch⟩, measure_split hcs' live hgW.ids ⟨ch⟩, gap_split hg ⟨ch⟩,
    gap_split hgW ⟨ch⟩, hpairs]
  have hgap : ((W.pairs.filter (fun q => q.1 != ch)).map fun q => q.2 - W'.stPts q.1) =
      (W.pairs.filter (fun q => q.1 != ch)).map fun q => q.2 - W.stPts q.1 := by
    apply List.map_congr_left; intro q hq
    have : q.1 ≠ ch := by simpa using (List.mem_filter.mp hq).2
    simp [World.stPts, hother _ this]
  have hbeh : ((W.pairs.filter (fun q => q.1 != ch)).map fun q => behC (W'.env ⟨q.1⟩) (s.get ⟨q.1⟩)) =
      (W.pairs.filter (fun q => q.1 != ch)).map fun q => behC (W.env ⟨q.1⟩) (s.get ⟨q.1⟩) := by
    apply List.map_congr_left; intro q hq
    have : q.1 ≠ ch := by simpa using (List.mem_filter.mp hq).2
    rw [henv ⟨q.1⟩ (fun h => this (by cases h; rfl))]
  have hent : ((s.channels.filter (·.1 != ⟨ch⟩)).map (entryCost W')) = (s.channels.filter (·.1 != ⟨ch⟩)).map (entryCost W) := by
    apply List.map_congr_left; intro e he
    have hne : e.1 ≠ ⟨ch⟩ := by simpa using (List.mem_filter.mp he).2
    have hid : e.1.id ≠ ch := cid_ne hne
    unfold entryCost; rw [henv _ hne]
    apply entC_congr; intro ρ _
    simp only [World.facts, readStale, commitStale, commitApplied, World.stState, hchan, hother _ hid]
  rw [hgap, hbeh, hent]
  have hi : itemsCost W' = itemsCost W := itemsCost_SM (fun m => by simp [World.env, World.sPts, hsv])
    (fun m => by simp [World.env, hchan]) hchan
  have hS : W'.sPts ⟨ch⟩ = W.sPts ⟨ch⟩ := by simp [World.sPts, hsv]
  have hz : (W'.env ⟨ch⟩).z = (W.env ⟨ch⟩).z := by simp [Env.z, World.env, hS]
  -- the stepped channel
  have hloc : locC (W'.env ⟨ch⟩) (W'.facts ⟨ch⟩) (s.get ⟨ch⟩) ≤
      locC (W.env ⟨ch⟩) (W.facts ⟨ch⟩) (s.get ⟨ch⟩) + (W.env ⟨ch⟩).z + 2 * Lc := by
    unfold locC entC
    have hfl : flagC (W'.env ⟨ch⟩) (s.get ⟨ch⟩) = flagC (W.env ⟨ch⟩) (s.get ⟨ch⟩) := by
      simp [flagC, Env.z, World.env, hS]
    have hb := behC_le (W'.env ⟨ch⟩) (s.get ⟨ch⟩)
    have hL := Lb_le (W'.env ⟨ch⟩)
    have hrun : ((s.get ⟨ch⟩).running.map (runC (W'.env ⟨ch⟩) (W'.facts ⟨ch⟩))).getD 0 ≤
        ((s.get ⟨ch⟩).running.map (runC (W.env ⟨ch⟩) (W.facts ⟨ch⟩))).getD 0 + (W.env ⟨ch⟩).z + Lc := by
      cases (s.get ⟨ch⟩).running with
      | none => simp
      | some ρ =>
        simp only [Option.map_some, Option.getD_some]
        exact runC_st_le _ _ _ _ ρ (by simp [World.env, World.sPts, hsv])
          (by simp [World.facts, commitApplied, hchan])
    rw [hfl]; omega
  have hgapc : W'.sPts ⟨ch⟩ - W'.stPts ch ≤ W.sPts ⟨ch⟩ := by rw [hS]; omega
  have hk : Kp * (W'.sPts ⟨ch⟩ - W'.stPts ch) ≤ Kp * W.sPts ⟨ch⟩ := Nat.mul_le_mul_left _ hgapc
  rw [hi]
  simp only [Nat.mul_add] at *
  omega

/-! ### The account reset's channel dialogs: each lists distinct server channels -/

def DialogsOk (w : World) : Prop :=
  ∀ x ∈ w.chan.resetDialogs, (x.2.map (·.1)).Nodup ∧ ∀ d ∈ x.2, d.1 ∈ w.chIds

theorem chFeed_rd (w : World) (i : Channels.Input Unit) : (w.chFeed i).chan.resetDialogs = w.chan.resetDialogs := by
  unfold World.chFeed; split <;> rfl

theorem chFeed_fold_rd {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => w.chFeed (f d)) w).chan.resetDialogs = w.chan.resetDialogs := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih => simp only [List.foldl_cons]; rw [ih, chFeed_rd]

theorem askNamedResets_rd (w : World) : w.askNamedResets.chan.resetDialogs = w.chan.resetDialogs := by
  unfold World.askNamedResets
  split
  · rfl
  · dsimp only; rw [chFeed_rd]

theorem askAfterCommit_rd (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).chan.resetDialogs = w.chan.resetDialogs := by
  unfold World.askAfterCommit
  split
  · split
    · exact askNamedResets_rd w
    · rfl
  · rfl

theorem performEffect_rd (w : World) (e : Account.Effect Unit) (hne : ∀ t b st, e ≠ .firstLaunchCommit t b st) :
    (w.performEffect e).chan.resetDialogs = w.chan.resetDialogs := by
  cases e with
  | commit t p =>
    rw [performEffect_commit_def]; exact askAfterCommit_rd _ _ _
  | endChain t ev =>
    rw [performEffect_endChain_def]; exact askNamedResets_rd _
  | firstLaunchCommit t b st => exact absurd rfl (hne t b st)
  | _ => rfl

theorem channelsStarted_rd (w : World) : w.channelsStarted.chan.resetDialogs = w.chan.resetDialogs := by
  unfold World.channelsStarted; dsimp only; split
  · rfl
  · rw [chFeed_rd]

theorem launched_rd (w : World) : w.launched.chan.resetDialogs = w.chan.resetDialogs := by
  unfold World.launched; dsimp only; split
  · rw [channelsStarted_rd, (feed_chan _ _).1]
  · rw [(feed_chan _ _).1]

theorem chFeedIte_fold_rd {α : Type} (l : List α) (p : α → Bool) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => if p d then w.chFeed (f d) else w) w).chan.resetDialogs = w.chan.resetDialogs := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.foldl_cons]; rw [ih]
    split
    · rw [chFeed_rd]
    · rfl

theorem commitAccountReset_rd {w w' : World} {i : Nat} (h : w.next (.commitAccountReset i) = some w') :
    ∃ t, w'.chan.resetDialogs = w.chan.resetDialogs.filter (·.1 != t) := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  refine ⟨x.1, ?_⟩
  split
  · simp only [chFeedIte_fold_rd]
  · rfl

theorem commitFirstLaunch_rd {w w' : World} {i : Nat} (h : w.next (.commitFirstLaunch i) = some w') :
    ∃ t, w'.chan.resetDialogs = w.chan.resetDialogs.filter (·.1 != t) := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  refine ⟨x.1, ?_⟩
  split
  · simp only [chFeedIte_fold_rd]
    split
    · rfl
    · simp only [channelsStarted_rd]
  · rfl

theorem mutated_rd (w : World) (m : Mutation) : (w.mutated m).chan.resetDialogs = w.chan.resetDialogs := by
  unfold World.mutated; dsimp only; split <;> (try split) <;> rfl

theorem chPerformEffect_rd (w : World) (e : Channels.Effect Unit) :
    (w.chPerformEffect e).chan.resetDialogs = w.chan.resetDialogs := by
  cases e <;> simp only [World.chPerformEffect] <;> (try rw [(feed_chan _ _).1]) <;> rfl

/-- What a step does to the dialogs: nothing, one answer's added, one answer's written, all gone, or a batch's
held pages' added (M8b). -/
theorem next_rd {w w' : World} {c : Choice} (h : w.next c = some w') :
    w'.chan.resetDialogs = w.chan.resetDialogs ∨
      (∃ t, w'.chan.resetDialogs = w.chan.resetDialogs ++ [(t, w.resetChannelDialogs)]) ∨
      (∃ t, w'.chan.resetDialogs = w.chan.resetDialogs.filter (·.1 != t)) ∨ w'.chan.resetDialogs = [] ∨
      (∃ t x, x ∈ w.batchPages ∧ w'.chan.resetDialogs = w.chan.resetDialogs ++ [(t, x.2.2.2)]) := by
  have hext : ∀ (v : World) (e : Account.Effect Unit), (v.extPerformEffect e).chan = v.chan := by
    intro v e; cases e <;> rfl
  cases c
  case commitAccountReset i => exact .inr (.inr (.inl (commitAccountReset_rd h)))
  case commitFirstLaunch i => exact .inr (.inr (.inl (commitFirstLaunch_rd h)))
  case perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | firstLaunchCommit t b st =>
      simp only [World.performEffect]
      split
      · rename_i page hfind
        exact .inr (.inr (.inr (.inr ⟨t, page, List.mem_of_find?_eq_some hfind, rfl⟩)))
      · exact .inr (.inl ⟨t, rfl⟩)
    | _ => exact .inl (performEffect_rd _ _ (fun _ _ _ h => by cases h))
  case answer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; exact .inl rfl)
    · cases h
  case recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact .inl rfl
  case observe i => obtain ⟨p, -, -, -, rfl⟩ := next_observe h; exact .inl (chFeed_rd _ _)
  all_goals simp only [World.next] at h
  all_goals first
    | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h)
    | (split at h <;> (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;>
        (try obtain ⟨_, _, rfl⟩ := h) <;> (try subst h))
    | (simp only [Option.some.injEq] at h; subst h)
    | skip
  all_goals first
    | exact .inl rfl
    | (apply Or.inl; simp only [mutated_rd, chFeed_rd, launched_rd, chPerformEffect_rd,
        (feed_chan _ _).1, (extFeed_chan _ _).1, hext]; done)
    | exact .inr (.inr (.inr (.inl rfl)))
    | (cases h)
    | exact .inr (.inl ⟨_, rfl⟩)
    | (apply Or.inr; apply Or.inr; apply Or.inl; exact ⟨_, by rw [chFeed_fold_rd]⟩)

theorem chFeed_bp (w : World) (i : Channels.Input Unit) : (w.chFeed i).batchPages = w.batchPages := by
  unfold World.chFeed; split <;> rfl

theorem channelsStarted_bp (w : World) : w.channelsStarted.batchPages = w.batchPages := by
  unfold World.channelsStarted; dsimp only; split
  · rfl
  · rw [chFeed_bp]

theorem launched_bp (w : World) : w.launched.batchPages = w.batchPages := by
  unfold World.launched; dsimp only; split
  · rw [channelsStarted_bp, (feed_parts _ _).2.2.2]
  · rw [(feed_parts _ _).2.2.2]

theorem chFeedIte_fold_bp {α : Type} (l : List α) (p : α → Bool) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => if p d then w.chFeed (f d) else w) w).batchPages = w.batchPages := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.foldl_cons]; rw [ih]
    split
    · rw [chFeed_bp]
    · rfl

theorem chFeed_fold_bp {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => w.chFeed (f d)) w).batchPages = w.batchPages := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih => simp only [List.foldl_cons]; rw [ih, chFeed_bp]

theorem chPerformEffect_bp (w : World) (e : Channels.Effect Unit) :
    (w.chPerformEffect e).batchPages = w.batchPages := by
  cases e <;> simp only [World.chPerformEffect] <;> (try rw [(feed_parts _ _).2.2.2]) <;> rfl

/-- What a step does to the batches' held pages (M8b): each one after it was there before, or is the batch's
just answered, with the server's dialogs as of the step. -/
theorem next_pages {w w' : World} {c : Choice} (h : w.next c = some w') :
    ∀ x ∈ w'.batchPages, x ∈ w.batchPages ∨ x.2.2.2 = w.resetChannelDialogs := by
  suffices H : w'.batchPages = w.batchPages ∨
      (∃ y, w'.batchPages = w.batchPages ++ [y] ∧ y.2.2.2 = w.resetChannelDialogs) ∨
      (∀ x ∈ w'.batchPages, x ∈ w.batchPages) by
    intro x hx
    rcases H with he | ⟨y, he, hy⟩ | hs
    · rw [he] at hx; exact .inl hx
    · rw [he] at hx
      rcases List.mem_append.mp hx with hx | hx
      · exact .inl hx
      · simp only [List.mem_singleton] at hx; subst hx; exact .inr hy
    · exact .inl (hs x hx)
  have hext : ∀ (v : World) (e : Account.Effect Unit), (v.extPerformEffect e).batchPages = v.batchPages := by
    intro v e; cases e <;> rfl
  cases c
  case perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | firstLaunchCommit t b st =>
      refine .inr (.inr fun x hx => ?_)
      simp only [World.performEffect] at hx
      split at hx
      · exact (List.mem_filter.mp hx).1
      · exact hx
    | _ => exact .inl rfl
  case answer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; exact .inl rfl)
    · cases h
  case answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h
    exact .inr (.inl ⟨_, rfl, rfl⟩)
  case kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      exact .inr (.inr fun x hx => by simp [World.killed] at hx)
    · cases h
  case commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    refine .inl ?_
    split
    · simp only [chFeedIte_fold_bp]
    · rfl
  case commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    refine .inl ?_
    split
    · simp only [chFeedIte_fold_bp]
      split
      · rfl
      · simp only [channelsStarted_bp]
    · rfl
  case recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact .inl rfl
  case observe i => obtain ⟨p, -, -, -, rfl⟩ := next_observe h; exact .inl (chFeed_bp _ _)
  all_goals simp only [World.next] at h
  all_goals first
    | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h)
    | (split at h <;> (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;>
        (try obtain ⟨_, _, rfl⟩ := h) <;> (try subst h))
    | (simp only [Option.some.injEq] at h; subst h)
    | skip
  all_goals first
    | exact .inl rfl
    | (apply Or.inl; simp only [mutated_pages, chFeed_bp, launched_bp, chPerformEffect_bp, channelsStarted_bp,
        (feed_parts _ _).2.2.2, (extFeed_parts _ _).2.2.2, hext, chFeed_fold_bp]; done)
    | (cases h)

/-! ### The recorded pages' positions (phase C3, O1) -/

theorem feed_pg (w : World) (i : Account.Input Unit) : (w.feed i).pages = w.pages := by
  unfold World.feed; split <;> rfl

theorem extFeed_pg (w : World) (i : Account.Input Unit) : (w.extFeed i).pages = w.pages := by
  unfold World.extFeed; split <;> rfl

theorem chFeed_pg (w : World) (i : Channels.Input Unit) : (w.chFeed i).pages = w.pages := by
  unfold World.chFeed; split <;> rfl

theorem mutated_pg (w : World) (m : Mutation) : (w.mutated m).pages = w.pages := by
  unfold World.mutated; dsimp only; split <;> (try split) <;> rfl

theorem channelsStarted_pg (w : World) : w.channelsStarted.pages = w.pages := by
  unfold World.channelsStarted; dsimp only; split
  · rfl
  · rw [chFeed_pg]

theorem launched_pg (w : World) : w.launched.pages = w.pages := by
  unfold World.launched; dsimp only; split
  · rw [channelsStarted_pg, feed_pg]
  · rw [feed_pg]

theorem chFeedIte_fold_pg {α : Type} (l : List α) (p : α → Bool) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => if p d then w.chFeed (f d) else w) w).pages = w.pages := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.foldl_cons]; rw [ih]
    split
    · rw [chFeed_pg]
    · rfl

theorem chFeed_fold_pg {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => w.chFeed (f d)) w).pages = w.pages := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih => simp only [List.foldl_cons]; rw [ih, chFeed_pg]

theorem chPerformEffect_pg (w : World) (e : Channels.Effect Unit) : (w.chPerformEffect e).pages = w.pages := by
  cases e <;> simp only [World.chPerformEffect] <;> (try rw [feed_pg]) <;> rfl

/-- What a step does to the recorded positions: none added but a page's (`recordPage`), each kept one there before. -/
theorem next_pg {w w' : World} {c : Choice} (h : w.next c = some w') :
    w'.pages = w.pages ∨ (∃ ch, w'.pages = w.pages ++ [w.positionOf ch]) ∨ (∀ x ∈ w'.pages, x ∈ w.pages) := by
  have hext : ∀ (v : World) (e : Account.Effect Unit), (v.extPerformEffect e).pages = v.pages := by
    intro v e; cases e <;> rfl
  have hperf : ∀ (v : World) (e : Account.Effect Unit), (v.performEffect e).pages = v.pages := by
    intro v e; cases e <;> simp only [World.performEffect] <;> (try split) <;> rfl
  cases c
  case kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      exact .inr (.inr fun x hx => by simp [World.killed] at hx)
    · cases h
  case commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    refine .inl ?_
    split
    · simp only [chFeedIte_fold_pg]
    · rfl
  case commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    refine .inl ?_
    split
    · simp only [chFeedIte_fold_pg]
      split
      · rfl
      · simp only [channelsStarted_pg]
    · rfl
  case answer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; exact .inl rfl)
    · cases h
  case recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact .inr (.inl ⟨c, rfl⟩)
  case observe i =>
    obtain ⟨p, -, -, -, rfl⟩ := next_observe h
    exact .inr (.inr fun x hx => by rw [chFeed_pg] at hx; exact List.mem_of_mem_eraseIdx hx)
  all_goals simp only [World.next] at h
  all_goals first
    | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, rfl⟩ := h)
    | (split at h <;> (try simp only [Option.map_eq_some_iff, Option.some.injEq] at h) <;>
        (try obtain ⟨_, _, rfl⟩ := h) <;> (try subst h))
    | (simp only [Option.some.injEq] at h; subst h)
    | skip
  all_goals first
    | exact .inl rfl
    | (apply Or.inl; simp only [mutated_pg, chFeed_pg, launched_pg, chPerformEffect_pg, channelsStarted_pg,
        feed_pg, extFeed_pg, hext, hperf, chFeed_fold_pg]; done)
    | (cases h)

/-- Every recorded position is reachable (the store has the peer): `positionOf` records it so. -/
theorem pages_reachable {w : World} (h : Reachable w) : ∀ p ∈ w.pages, p.reachable = true := by
  induction h with
  | initial => intro p hp; cases hp
  | fresh => intro p hp; cases hp
  | step _ s ih =>
    obtain ⟨c, hn⟩ := s
    rcases next_pg hn with he | ⟨ch, he⟩ | hs
    · rw [he]; exact ih
    · rw [he]; intro p hp
      rcases List.mem_append.mp hp with hp | hp
      · exact ih p hp
      · simp only [List.mem_singleton] at hp; subst hp; rfl
    · exact fun p hp => ih p (hs p hp)

theorem resetChannelDialogs_keys (w : World) :
    w.resetChannelDialogs.map (·.1) =
      w.server.shape.channels.filter fun c => !w.chan.left.contains c && (w.server.channelPts? c).isSome := by
  unfold World.resetChannelDialogs
  induction w.server.shape.channels with
  | nil => rfl
  | cons c rest ih =>
    simp only [List.filterMap_cons, List.filter_cons]
    cases hl : w.chan.left.contains c
    · cases hp : w.server.channelPts? c with
      | none =>
        simp only [Bool.false_eq_true, ↓reduceIte, hp, Option.map_none, Bool.not_false, Option.isSome_none,
          Bool.and_false]
        exact ih
      | some p =>
        simp only [Bool.false_eq_true, ↓reduceIte, hp, Option.map_some, Bool.not_false, Option.isSome_some,
          Bool.and_self, List.map_cons]
        rw [ih]
    · simp only [↓reduceIte, Bool.not_true, Bool.false_and, Bool.false_eq_true]
      exact ih

/-- The server's dialogs as a reset takes them: distinct server channels. -/
theorem resetChannelDialogs_ok {w : World} (inv : Inv w) :
    (w.resetChannelDialogs.map (·.1)).Nodup ∧ ∀ d ∈ w.resetChannelDialogs, d.1 ∈ w.chIds := by
  have hg := good_of_inv inv
  have hk := resetChannelDialogs_keys w
  refine ⟨?_, fun d hd => ?_⟩
  · rw [hk]
    have : w.server.shape.channels.Nodup := by rw [shape_chIds inv]; exact hg.ids
    exact this.sublist List.filter_sublist
  · have hm : d.1 ∈ w.resetChannelDialogs.map (·.1) := List.mem_map.mpr ⟨d, hd, rfl⟩
    rw [hk] at hm
    have hp := (List.mem_filter.mp hm).2
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hp
    apply Classical.byContradiction; intro hn'
    have : w.server.channelPts? d.1 = none := by
      apply channelPts?_none_of
      intro q hq hq1
      apply hn'
      obtain ⟨c', hc', he'⟩ := List.mem_map.mp hq
      exact List.mem_map.mpr ⟨c', hc', by rw [← hq1, ← he']⟩
    rw [this] at hp; simp at hp

/-- The batches' held pages' dialogs (M8b), as the reset's: distinct server channels. -/
def PagesOk (w : World) : Prop :=
  ∀ x ∈ w.batchPages, (x.2.2.2.map (·.1)).Nodup ∧ ∀ d ∈ x.2.2.2, d.1 ∈ w.chIds

theorem dialogsPagesOk_of_reachable {w : World} (h : Reachable w) : DialogsOk w ∧ PagesOk w := by
  induction h with
  | initial => exact ⟨fun x hx => by simp [World.initial] at hx, fun x hx => by simp [World.initial] at hx⟩
  | fresh =>
    exact ⟨fun x hx => by simp [World.fresh, World.initial] at hx, fun x hx => by simp [World.fresh, World.initial] at hx⟩
  | step hr s ih =>
    rename_i w0 w1
    have hids := step_chIds hr s
    have F := resetChannelDialogs_ok (inv_of_reachable hr)
    obtain ⟨c, hn⟩ := s
    have keep : ∀ x ∈ w0.chan.resetDialogs, (x.2.map (·.1)).Nodup ∧ ∀ d ∈ x.2, d.1 ∈ w1.chIds := fun x hx => by
      rw [hids]; exact ih.1 x hx
    have keepP : ∀ x ∈ w0.batchPages, (x.2.2.2.map (·.1)).Nodup ∧ ∀ d ∈ x.2.2.2, d.1 ∈ w1.chIds := fun x hx => by
      rw [hids]; exact ih.2 x hx
    have fresh : (w0.resetChannelDialogs.map (·.1)).Nodup ∧ ∀ d ∈ w0.resetChannelDialogs, d.1 ∈ w1.chIds := by
      rw [hids]; exact F
    refine ⟨?_, fun x hx => ?_⟩
    · rcases next_rd hn with he | ⟨t, he⟩ | ⟨t, he⟩ | he | ⟨t, y, hy, he⟩
      · intro x hx; rw [he] at hx; exact keep x hx
      · intro x hx
        rw [he] at hx
        rcases List.mem_append.mp hx with hx | hx
        · exact keep x hx
        · simp only [List.mem_singleton] at hx; subst hx; exact fresh
      · intro x hx; rw [he] at hx; exact keep x (List.mem_filter.mp hx).1
      · intro x hx; rw [he] at hx; cases hx
      · intro x hx
        rw [he] at hx
        rcases List.mem_append.mp hx with hx | hx
        · exact keep x hx
        · simp only [List.mem_singleton] at hx; subst hx; exact keepP y hy
    · rcases next_pages hn x hx with hx | hx
      · exact keepP x hx
      · rw [hx]; exact fresh

theorem dialogsOk_of_reachable {w : World} (h : Reachable w) : DialogsOk w := (dialogsPagesOk_of_reachable h).1

/-! ### Sums over distinct server channels -/

theorem sum_le_of_nodup_sub : ∀ {l1 l2 : List Nat}, l1.Nodup → (∀ x ∈ l1, x ∈ l2) → ∀ (f : Nat → Nat),
    (l1.map f).sum ≤ (l2.map f).sum
  | [], _, _, _, _ => by simp
  | x :: rest, l2, hn, hs, f => by
    have hx : x ∈ l2 := hs x (List.mem_cons_self ..)
    have hp := List.perm_cons_erase hx
    have hrest : ∀ y ∈ rest, y ∈ l2.erase x := by
      intro y hy
      have hne : y ≠ x := fun h => (List.nodup_cons.mp hn).1 (h ▸ hy)
      exact (List.mem_erase_of_ne hne).mpr (hs y (List.mem_cons_of_mem _ hy))
    have ih := sum_le_of_nodup_sub (List.nodup_cons.mp hn).2 hrest f
    have hsum : (l2.map f).sum = f x + ((l2.erase x).map f).sum := by
      rw [(hp.map f).sum_nat]; simp
    simp only [List.map_cons, List.sum_cons]
    omega

/-- Distinct channels of the server cost at most what all its channels do. -/
theorem sum_server {w : World} (hg : GoodChannels w.server) (l : List ChannelId) (hn : l.Nodup)
    (hs : ∀ x ∈ l, x.id ∈ w.chIds) (f : Nat → Nat) :
    (l.map fun x => f (w.sPts x)).sum ≤ (w.server.channels.map fun c => f c.pts).sum := by
  have h1 : (l.map fun x => f (w.sPts x)) = (l.map (·.id)).map fun n => f (w.sPts ⟨n⟩) := by
    simp [List.map_map, Function.comp_def]
  have hn' : (l.map (·.id)).Nodup :=
    List.Pairwise.map (R := fun a b : ChannelId => a ≠ b) (S := fun a b : Nat => a ≠ b) (·.id)
      (fun a b h h' => h (by cases a; cases b; simp_all)) hn
  have h2 := sum_le_of_nodup_sub hn' (fun n hm => by
    obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hm; exact hs x hx) (fun n => f (w.sPts ⟨n⟩))
  have h3 : (w.chIds.map fun n => f (w.sPts ⟨n⟩)) = w.server.channels.map fun c => f c.pts := by
    unfold World.chIds; rw [List.map_map]
    apply List.map_congr_left; intro c hc
    simp [World.sPts, channelPts?_of (channel?_of_mem hg hc)]
  rw [h1]; rw [← h3]; exact h2

/-- The channel measure reads the server's channels' pts, the store's channel states and these parts of the channel
machine only. -/
theorem chMeasure_congr {w w' : World} (hp : PtsKeep w.server w'.server)
    (hst : w'.store.channels.states = w.store.channels.states) (hc : w'.chan.core = w.chan.core)
    (he : w'.chan.effects = w.chan.effects) (hr : w'.chan.requests = w.chan.requests)
    (hi : w'.chan.inbox = w.chan.inbox) (ht : w'.chan.timers = w.chan.timers) (hpu : w'.chan.pushes = w.chan.pushes)
    (hw : w'.chan.watches = w.chan.watches) (hl : w'.chan.left = w.chan.left) : w'.chMeasure = w.chMeasure := by
  have henv := env_congr hp hst hl
  have hf : ∀ n t, w'.facts n t = w.facts n t := facts_congr hst (by rw [hi]) (by rw [he])
  have hs := serverCost_congr hp hst hl hc
  have hco := coreCost_congr henv hf hc
  have hit : itemsCost w' = itemsCost w := by
    unfold itemsCost
    have h1 : effCost w' = effCost w := by unfold effCost; rw [henv]
    have h2 : inCost w' = inCost w := by unfold inCost; rw [henv]
    rw [h1, h2, henv, he, hr, hi, ht, hpu, hw]
  unfold World.chMeasure; rw [hs, hco, hit]

/-! ### The account reset's write of the channels -/

theorem cs_putTopIn_state (cs : ChannelStore) (ch : Nat) (top : Option Nat) (m : Option StoredMessage) (x : Nat) :
    (cs.putTopIn ch top m).state x = cs.state x := by
  unfold ChannelStore.putTopIn; split <;> rfl

theorem resetChannel_other (cs : ChannelStore) (ch pts : Nat) (top : Option Nat) (m : Option StoredMessage)
    (touched : Nat → Nat → Nat → Bool) {x : Nat}
    (hx : x ≠ ch) : (cs.resetChannel ch pts top m touched).state x = cs.state x := by
  have hset : ∀ (y : ChannelStore) (st : Channels.ChannelState), (y.setState ch st).state x = y.state x := by
    intro y st; rw [cs_setState_state]; simp [hx]
  unfold ChannelStore.resetChannel
  split
  · split
    · -- past its answer: a hole and maybe the top, the state kept
      dsimp only; split
      · rfl
      · exact cs_putTopIn_state ..
    · dsimp only; split
      · exact cs_putTopIn_state ..
      · rw [hset]; exact cs_putTopIn_state ..
  · dsimp only
    rw [hset]; exact cs_putTopIn_state ..

def withChannels (V : World) (cs : ChannelStore) : World := { V with store := { V.store with channels := cs } }

/-- One dialog of the reset's write: a listed channel's state, top and hole; one the page left out, a hole. -/
def chResetStep (server : Server) (cs : ChannelStore) (d : Nat × Nat × ResetTop) : ChannelStore :=
  if d.2.2.listed then cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (server.touchedBetween d.1)
  else cs.resetUnlisted d.1 d.2.2.top

def chResetFold (server : Server) (cs : ChannelStore) (dialogs : List (Nat × Nat × ResetTop)) : ChannelStore :=
  dialogs.foldl (chResetStep server) cs

theorem chResetStep_other (server : Server) (cs : ChannelStore) (d : Nat × Nat × ResetTop) {x : Nat} (hx : x ≠ d.1) :
    (chResetStep server cs d).state x = cs.state x := by
  unfold chResetStep; split
  · exact resetChannel_other _ _ _ _ _ _ hx
  · rfl

/-- The reset's write of its dialogs' channels, one channel at a time. -/
theorem resetFold_bound (dialogs : List (Nat × Nat × ResetTop)) :
    ∀ {V : World} {s : State Unit}, GoodChannels V.server → V.chan.core = some s → Live s →
      (withChannels V (chResetFold V.server V.store.channels dialogs)).chMeasure ≤
        V.chMeasure + (dialogs.map fun d => Kp * V.sPts ⟨d.1⟩ + (V.env ⟨d.1⟩).z + 2 * Lc).sum := by
  induction dialogs with
  | nil => intro V s _ _ _; simp [chResetFold, withChannels]
  | cons d rest ih =>
    intro V s hg hcs live
    simp only [List.map_cons, List.sum_cons]
    have h1 := store_one (W := V) (W' := withChannels V (chResetStep V.server V.store.channels d))
      hg hcs live d.1 rfl rfl (fun x hx => chResetStep_other _ _ _ hx)
    have h2 := ih (V := withChannels V (chResetStep V.server V.store.channels d)) hg hcs live
    have hs : ∀ n, (withChannels V (chResetStep V.server V.store.channels d)).sPts n =
        V.sPts n := fun _ => rfl
    have hz : ∀ n, ((withChannels V (chResetStep V.server V.store.channels d)).env n).z =
        (V.env n).z := fun _ => rfl
    simp only [hs, hz] at h2
    have he : (withChannels (withChannels V (chResetStep V.server V.store.channels d))
        (chResetFold (withChannels V (chResetStep V.server V.store.channels d)).server
          (withChannels V (chResetStep V.server V.store.channels d)).store.channels
          rest)).chMeasure = (withChannels V (chResetFold V.server V.store.channels (d :: rest))).chMeasure := rfl
    rw [he] at h2
    exact Nat.le_trans h2 (by omega)

/-! ### What an account step adds -/

theorem nodup_eraseDups_gen {α : Type} [BEq α] [LawfulBEq α] : (l : List α) → l.eraseDups.Nodup
  | [] => by simp
  | a :: as => by
    rw [List.eraseDups_cons, List.nodup_cons]
    refine ⟨fun hm => ?_, nodup_eraseDups_gen _⟩
    have := (List.mem_filter.mp (List.mem_eraseDups.mp hm)).2
    simp at this
termination_by l => l.length
decreasing_by
  have := List.length_filter_le (fun b => !b == a) as
  simp only [List.length_cons]; omega

theorem fedOk_of {w : World} (L : CL w) (M : CM w) (hg : GoodChannels w.server) (hwat : w.chan.watches = [])
    {cs : State Unit} (hcs : w.chan.core = some cs) : FedOk w cs :=
  ⟨hcs, L.live cs hcs, fun x hx τ k hk => L.lt cs hcs (τ, k) (by
    simp only [World.chItems, List.mem_append]
    exact .inl (.inr (List.mem_filterMap.mpr ⟨x, hx, hk⟩))), watchers_zero M hcs hwat, hg⟩

theorem fedOk_congr {W W' : World} {s : State Unit} (h : FedOk W s) (hc : W'.chan.core = W.chan.core)
    (hi : W'.chan.inbox = W.chan.inbox) (hs : W'.server = W.server) : FedOk W' s :=
  ⟨hc ▸ h.core, h.live, fun x hx => h.inLt x (hi ▸ hx), h.watch, hs ▸ h.good⟩

theorem sum_map_le {α : Type} (l : List α) (f g : α → Nat) (h : ∀ x ∈ l, f x ≤ g x) :
    (l.map f).sum ≤ (l.map g).sum := by
  induction l with
  | nil => simp
  | cons a rest ih =>
    simp only [List.map_cons, List.sum_cons]
    have := ih (fun x hx => h x (List.mem_cons_of_mem _ hx))
    have := h a (List.mem_cons_self ..)
    omega

theorem sum_one_add {α : Type} (l : List α) (g : α → Nat) :
    (l.map fun a => 1 + g a).sum = l.length + (l.map g).sum := by
  induction l with
  | nil => simp
  | cons a rest ih => simp only [List.map_cons, List.sum_cons, List.length_cons]; omega

theorem dPer_ge (S : Nat) : 1 + Qc + Rc + Kp * S ≤ dPer S := by simp only [dPer, Qc, Rc, Lc, Kp]; omega

/-- Resets asked for distinct server channels cost at most what an account step may add. -/
theorem asked_le_delta {w : World} (hg : GoodChannels w.server) (ids : List ChannelId) (hn : ids.Nodup)
    (hs : ∀ x ∈ ids, x.id ∈ w.chIds) :
    ids.length + (ids.map fun id => Qc + Rc + Kp * w.sPts id).sum + 1 ≤ w.delta := by
  have h1 := sum_server hg ids hn hs (fun S => 1 + Qc + Rc + Kp * S)
  have h2 : (w.server.channels.map fun c => 1 + Qc + Rc + Kp * c.pts).sum ≤
      (w.server.channels.map fun c => dPer c.pts).sum :=
    sum_map_le _ _ _ (fun c _ => dPer_ge c.pts)
  have h3 : (ids.map fun x => 1 + Qc + Rc + Kp * w.sPts x).sum = ids.length + (ids.map fun id => Qc + Rc + Kp * w.sPts id).sum := by
    have := sum_one_add ids (fun x => Qc + Rc + Kp * w.sPts x)
    simp only [← Nat.add_assoc] at this ⊢
    exact this
  unfold World.delta; omega

/-- An ask: the context's resets asked for the channels the differences named. -/
theorem ask_delta {w : World} (L : CL w) (M : CM w) (hg : GoodChannels w.server) (hwat : w.chan.watches = []) :
    w.askNamedResets.chMeasure ≤ w.chMeasure + w.delta := by
  unfold World.askNamedResets
  split
  · exact Nat.le_add_right _ _
  · show ((askTaken w).chFeed (.resetAsked (w.chan.asked.eraseDups.map (⟨·⟩)) true)).chMeasure ≤ _
    have hC : (askTaken w).chMeasure = w.chMeasure := chMeasure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl
    cases hcs : w.chan.core with
    | none =>
      have : (askTaken w).chFeed (.resetAsked (w.chan.asked.eraseDups.map (⟨·⟩)) true) = askTaken w := by
        unfold World.chFeed; simp [askTaken, hcs]
      rw [this, hC]; exact Nat.le_add_right _ _
    | some cs =>
      have hcs1 : (askTaken w).chan.core = some cs := hcs
      have hF : FedOk (askTaken w) cs := fedOk_congr (fedOk_of L M hg hwat hcs) rfl rfl rfl
      rw [chFeed_fed hcs1]
      have hstep : cs.step (.resetAsked (w.chan.asked.eraseDups.map (⟨·⟩)) true) =
        cs.onResetAsked (w.chan.asked.eraseDups.map (⟨·⟩)) true := rfl
      rw [hstep]
      have hb := (fedOk_resetAsked hF (w.chan.asked.eraseDups.map (⟨·⟩)) true).2
      have hS : ∀ x, (askTaken w).sPts x = w.sPts x := fun _ => rfl
      simp only [hS] at hb
      have hd := asked_le_delta hg (w.chan.asked.eraseDups.map (⟨·⟩)).eraseDups (nodup_eraseDups_gen _)
        (fun x hx => by
          have hm := List.mem_eraseDups.mp hx
          obtain ⟨n, hn, rfl⟩ := List.mem_map.mp hm
          exact M.asked n (List.mem_eraseDups.mp hn))
      rw [hC] at hb
      omega

theorem askAfterCommit_delta {w : World} (L : CL w) (M : CM w) (hg : GoodChannels w.server)
    (hwat : w.chan.watches = []) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).chMeasure ≤ w.chMeasure + w.delta := by
  unfold World.askAfterCommit
  split
  · split
    · exact ask_delta L M hg hwat
    · exact Nat.le_add_right _ _
  · exact Nat.le_add_right _ _

/-- The chain's end performed: the context's resets asked for the channels the differences named. -/
theorem endChain_delta {w : World} (h : Reachable w) (hwat : w.chan.watches = []) {i : Nat} (t : Token)
    (ev : Array Unit) :
    ({ w with effects := w.effects.eraseIdx i }.performEffect (.endChain t ev)).chMeasure ≤ w.chMeasure + w.delta := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  have hA := ask_delta (w := { w with effects := w.effects.eraseIdx i }) (cl_same L rfl rfl) (cm_same M rfl rfl rfl)
    hg hwat
  rw [performEffect_endChain_def]
  obtain ⟨o, cw, heq⟩ := askNamedResets_eq { w with effects := w.effects.eraseIdx i }
  rw [heq] at hA ⊢
  exact Nat.le_trans (Nat.le_of_eq (chMeasure_eq_of rfl rfl rfl)) hA

/-- A commit performed: a difference slice's resets asked for the channels its answer named. -/
theorem commit_delta {w : World} (h : Reachable w) (hwat : w.chan.watches = []) {i : Nat} (t : Token)
    (p : Account.WritePlan Unit) (he : w.effects[i]? = some (.commit t p)) :
    ({ w with effects := w.effects.eraseIdx i }.performEffect (.commit t p)).chMeasure ≤ w.chMeasure + w.delta := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have inv := inv_of_reachable h
  have hg := good_of_inv inv
  have hmem := List.mem_of_getElem? he
  obtain ⟨c, hcore⟩ := core_of_mem inv.app hmem
  have hpok := ((inv.app.inv c hcore).commitHead t p hmem).2
  have M1 : CM ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) :=
    cm_same M rfl (by show (w.store.commit p).store.channels.owed = _; rw [store_commit_channels]) rfl
  have hC : ({ w with effects := w.effects.eraseIdx i }.commitMoved t p).chMeasure = w.chMeasure :=
    chMeasure_congr rfl (by show (w.store.commit p).store.channels.states = _; rw [store_commit_channels])
      rfl rfl rfl rfl rfl rfl rfl rfl
  have hA := askAfterCommit_delta (w := { w with effects := w.effects.eraseIdx i }.commitMoved t p)
    (cl_same L rfl rfl (commit_isSome hpok w.store)) M1 hg hwat p (w.store.commit p).result
  rw [hC] at hA
  rw [performEffect_commit_def]
  obtain ⟨o, cw, heq⟩ := askAfterCommit_eq ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) p
    (w.store.commit p).result
  rw [heq] at hA ⊢
  exact Nat.le_trans (Nat.le_of_eq (chMeasure_eq_of rfl rfl rfl)) hA

theorem sum_map_add {α : Type} (l : List α) (f g : α → Nat) :
    (l.map fun a => f a + g a).sum = (l.map f).sum + (l.map g).sum := by
  induction l with
  | nil => simp
  | cons a rest ih => simp only [List.map_cons, List.sum_cons]; omega

/-- The world with the channel machine's initial state. -/
def startedPre (V : World) : World :=
  { V with chan := { V.chan with core := some (Channels.initial { limit := V.limits.differenceSlice }) } }

theorem channelsStarted_eq (V : World) : V.channelsStarted =
    if V.store.channels.owed.isEmpty then startedPre V
    else (startedPre V).chFeed (.resetAsked (V.store.channels.owed.map (⟨·⟩)) false) := rfl

/-- The channel machine started over an idle channel part (a launch over a stored state, a first launch's write):
every channel may be behind, and the owed resets are asked for. -/
theorem started_delta {V : World} (hg : GoodChannels V.server) (hch : V.chan.core = none) (hi : V.chan.inbox = [])
    (howed : ∀ n ∈ V.store.channels.owed, n ∈ V.chIds) :
    ∃ s, FedOk V.channelsStarted s ∧ V.channelsStarted.chMeasure ≤
      V.chMeasure + (V.server.channels.map fun c => Lc + (1 + Qc + Rc + Kp * c.pts)).sum + 1 := by
  rw [channelsStarted_eq]
  generalize hpre : startedPre V = pre
  -- the machine started: each channel at most behind
  have hpreC : pre.chMeasure ≤ V.chMeasure + (V.server.channels.map fun _ => Lc).sum := by
    have hs : serverCost pre ≤ serverCost V + (V.server.channels.map fun _ => Lc).sum := by
      rw [serverCost_pairs, serverCost_pairs]
      have hp : pre.pairs = V.pairs := by rw [← hpre]; rfl
      have hsp : ∀ n, pre.stPts n = V.stPts n := fun n => by rw [← hpre]; rfl
      have hbw : ∀ n, V.channelBehind n = false := fun n => by simp [World.channelBehind, hch]
      simp only [hp, hsp, hbw]
      have hb : (V.pairs.map fun q => if pre.channelBehind q.1 = true then Lc else 0).sum ≤
          (V.server.channels.map fun _ => Lc).sum := by
        have : (V.server.channels.map fun _ => Lc) = V.pairs.map fun _ => Lc := by
          simp [World.pairs, List.map_map, Function.comp_def]
        rw [this]; exact sum_map_le _ _ _ (fun q _ => ite_zero_le _ _)
      have hz : ∀ l : List (Nat × Nat), (l.map fun _ => (0 : Nat)).sum = 0 := by
        intro l; induction l <;> simp_all
      simp only [Bool.false_eq_true, ↓reduceIte, hz, Nat.add_zero]
      omega
    have hc : coreCost pre = coreCost V := by
      unfold coreCost; rw [hch, ← hpre]; simp [startedPre, Channels.initial]
    have hi' : itemsCost pre = itemsCost V := by
      rw [← hpre]; rfl
    unfold World.chMeasure; omega
  have hcore : pre.chan.core = some (Channels.initial { limit := V.limits.differenceSlice }) := by rw [← hpre]; rfl
  have hF : FedOk pre (Channels.initial { limit := V.limits.differenceSlice }) :=
    ⟨hcore, live_initial _, fun x hx => by rw [← hpre] at hx; simp [startedPre, hi] at hx, fun x => rfl,
      by rw [← hpre]; exact hg⟩
  have h4 := sum_map_add V.server.channels (fun _ => Lc) (fun c => 1 + Qc + Rc + Kp * c.pts)
  simp only [← Nat.add_assoc] at h4
  split
  · refine ⟨_, hF, ?_⟩
    simp only [← Nat.add_assoc]
    omega
  · rw [chFeed_fed hcore]
    have hstep : (Channels.initial { limit := V.limits.differenceSlice } : State Unit).step
        (.resetAsked (V.store.channels.owed.map (⟨·⟩)) false) =
        (Channels.initial { limit := V.limits.differenceSlice } : State Unit).onResetAsked
          (V.store.channels.owed.map (⟨·⟩)) false := rfl
    rw [hstep]
    obtain ⟨hF', hb⟩ := fedOk_resetAsked hF (V.store.channels.owed.map (⟨·⟩)) false
    refine ⟨_, hF', ?_⟩
    have hS : ∀ x, pre.sPts x = V.sPts x := fun x => by rw [← hpre]; rfl
    simp only [hS] at hb
    have hn : ((V.store.channels.owed.map (⟨·⟩) : List ChannelId)).eraseDups.Nodup := nodup_eraseDups_gen _
    have hsub : ∀ x ∈ ((V.store.channels.owed.map (⟨·⟩) : List ChannelId)).eraseDups, x.id ∈ V.chIds := by
      intro x hx
      obtain ⟨n, hn', rfl⟩ := List.mem_map.mp (List.mem_eraseDups.mp hx)
      exact howed n hn'
    have h1 := sum_server hg _ hn hsub (fun S => 1 + Qc + Rc + Kp * S)
    have h2 := sum_one_add ((V.store.channels.owed.map (⟨·⟩) : List ChannelId)).eraseDups
      (fun x => Qc + Rc + Kp * V.sPts x)
    simp only [← Nat.add_assoc] at h1 h2
    simp only [← Nat.add_assoc]
    omega

/-- The started machine then told about the listed channels a write set. -/
theorem startedFold_delta {α : Type} {V : World} (l : List α) (p : α → Bool) (f : α → ChannelId)
    (g : α → Option Channels.ChannelState) (hg : GoodChannels V.server) (hch : V.chan.core = none)
    (hi : V.chan.inbox = []) (howed : ∀ n ∈ V.store.channels.owed, n ∈ V.chIds) :
    (l.foldl (fun w d => if p d then w.chFeed (.storeChanged (f d) (g d)) else w) V.channelsStarted).chMeasure ≤
      V.chMeasure + (V.server.channels.map fun c => Lc + (1 + Qc + Rc + Kp * c.pts)).sum + 1 +
        (l.map fun d => Qc + Rc + Kp * V.sPts (f d)).sum := by
  obtain ⟨s, hF, hb⟩ := started_delta hg hch hi howed
  have h2 := fedOk_storeFoldIte_le l p f g hF V.sPts (fun y => by unfold World.sPts; rw [channelsStarted_server])
  omega

/-- A launch: without a state stored the channel machine waits (M8a); with one it starts. -/
theorem launch_delta {w : World} (h : Reachable w) (hwat : w.chan.watches = []) (hcn : w.core = none) :
    w.launched.chMeasure ≤ w.chMeasure + w.delta := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  have hch : w.chan.core = none := by
    have := L.cores; rw [hcn] at this; simpa using this
  obtain ⟨he, hr, hi, ht⟩ := L.idle hch
  have hfc := feed_chan ({ w with core := some (Account.initial w.policy) } : World) .launched
  have hfeed : (({ w with core := some (Account.initial w.policy) } : World).feed .launched).chMeasure = w.chMeasure :=
    chMeasure_eq_of (feed_server _ _) (feed_store _ _) hfc.1
  have hdel : (w.server.channels.map fun c => Lc + (1 + Qc + Rc + Kp * c.pts)).sum + 1 ≤ w.delta := by
    unfold World.delta
    have := sum_map_le w.server.channels (fun c => Lc + (1 + Qc + Rc + Kp * c.pts)) (fun c => dPer c.pts)
      (fun c _ => by simp only [dPer, Qc, Rc, Lc, Kp]; omega)
    omega
  unfold World.launched
  dsimp only
  split
  · obtain ⟨_, _, hb⟩ := started_delta (V := ({ w with core := some (Account.initial w.policy) } : World).feed .launched)
      (by rw [feed_server]; exact hg) (by rw [hfc.1]; exact hch) (by rw [hfc.1]; exact hi)
      (fun n hn => by rw [feed_store] at hn; unfold World.chIds; rw [feed_server]; exact M.owed n hn)
    simp only [hfeed, feed_server] at hb
    omega
  · rw [hfeed]; omega

/-- The written channels of a first launch, before its machine starts: no machine, so only the gaps move, and they only
drop (the store held no channel state, `first_launch_atomic`). -/
theorem chMeasure_written {w W : World} (hsv : W.server = w.server) (hch : w.chan.core = none)
    (hc : W.chan.core = none) (he : W.chan.effects = []) (hr : W.chan.requests = []) (hi : W.chan.inbox = [])
    (he' : w.chan.effects = []) (hr' : w.chan.requests = []) (hi' : w.chan.inbox = [])
    (ht : W.chan.timers = w.chan.timers) (hpu : W.chan.pushes = w.chan.pushes) (hw : W.chan.watches = w.chan.watches)
    (hst : w.store.channels.states = []) : W.chMeasure ≤ w.chMeasure := by
  unfold World.chMeasure
  have hco : coreCost W = coreCost w := by unfold coreCost; rw [hc, hch]; rfl
  have hit : itemsCost W = itemsCost w := by
    unfold itemsCost
    rw [he, hr, hi, he', hr', hi', ht, hpu, hw]
    have hp : ∀ n : ChannelId, pushC (W.env n) = pushC (w.env n) := fun n => by
      simp only [pushC, Env.z, World.env, World.sPts, hsv]
    simp only [hp, List.map_nil]
  have hs : serverCost W ≤ serverCost w := by
    unfold serverCost
    have hbW : ∀ n, W.channelBehind n = false := fun n => by simp [World.channelBehind, hc]
    have hbw : ∀ n, w.channelBehind n = false := fun n => by simp [World.channelBehind, hch]
    have hstw : ∀ n, w.stPts n = 0 := fun n => by simp [World.stPts, ChannelStore.state, hst]
    have hz : ∀ l : List Model.ChannelState, (l.map fun _ => (0 : Nat)).sum = 0 := by
      intro l; induction l <;> simp_all
    have h1 : (W.server.channels.map fun c => c.pts - W.stPts c.id).sum ≤
        (w.server.channels.map fun c => c.pts - w.stPts c.id).sum := by
      rw [hsv]; exact sum_map_le _ _ _ (fun c _ => by rw [hstw]; omega)
    simp only [hbW, hbw, Bool.false_eq_true, ↓reduceIte, hz]
    have := Nat.mul_le_mul_left Kp h1
    omega
  omega

/-- The account reset's write: its dialogs' channels move and the machine is told. -/
theorem commitReset_delta {w w' : World} (h : Reachable w) (hwat : w.chan.watches = []) {i : Nat}
    (hn : w.next (.commitAccountReset i) = some w') : w'.chMeasure ≤ w.chMeasure + w.delta := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  have D := dialogsOk_of_reachable h
  obtain ⟨LI, -⟩ := linv_of_reachable h
  simp only [World.next, Option.map_eq_some_iff] at hn
  obtain ⟨x, hx, rfl⟩ := hn
  split
  rotate_left
  · -- a record without a state: the reset writes nothing
    exact Nat.le_trans (Nat.le_of_eq (chMeasure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl)) (Nat.le_add_right _ _)
  rename_i hsome
  have hmem : x ∈ w.accountResetAnswers := List.mem_of_getElem? hx
  have hin : (x.1, Proofs.Cls.reset) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩)))))))
  obtain ⟨c, hcore⟩ := core_of_item LI.inv hin
  obtain ⟨cs, hcs⟩ : ∃ cs, w.chan.core = some cs := by
    have := L.cores; rw [hcore, hsome] at this; exact Option.isSome_iff_exists.mp (by simpa using this)
  have live := L.live cs hcs
  generalize hdl : ((w.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD [] = dialogs
  -- the dialogs list distinct server channels
  have hdk : (dialogs.map (·.1)).Nodup ∧ ∀ d ∈ dialogs, d.1 ∈ w.chIds := by
    rw [← hdl]
    cases hf : w.chan.resetDialogs.find? (·.1 == x.1) with
    | none => simp
    | some y => exact D y (List.mem_of_find?_eq_some hf)
  -- the machine told of each, after the write of all
  refine Nat.le_trans (fedOk_storeFoldIte_le dialogs (fun d => d.2.2.listed) (fun d => ⟨d.1⟩) _ (s := cs) ?hF w.sPts
    ?hS) ?_
  case hF =>
    exact ⟨hcs, live, fun y hy τ k hk => L.lt cs hcs (τ, k) (by
      simp only [World.chItems, List.mem_append]
      exact .inl (.inr (List.mem_filterMap.mpr ⟨y, hy, hk⟩))), watchers_zero M hcs hwat, hg⟩
  case hS => intro _; rfl
  refine Nat.le_trans (Nat.add_le_add_right (Nat.le_of_eq (chMeasure_congr
    (w := withChannels w (chResetFold w.server w.store.channels dialogs)) rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl)) _) ?_
  have hb := resetFold_bound dialogs hg hcs live
  -- what the dialogs cost, per distinct server channel
  have hz : ∀ y : ChannelId, (w.env y).z = Qc + Rc + Lc + Kp * w.sPts y := fun _ => rfl
  simp only [hz] at hb
  have hl : (dialogs.map fun d => (⟨d.1⟩ : ChannelId)).Nodup := by
    have := List.Pairwise.map (R := fun a b : Nat => a ≠ b) (S := fun a b : ChannelId => a ≠ b) (fun n => (⟨n⟩ : ChannelId))
      (fun a b h h' => h (by cases h'; rfl)) hdk.1
    rw [List.map_map] at this; exact this
  have hsub : ∀ y ∈ dialogs.map fun d => (⟨d.1⟩ : ChannelId), y.id ∈ w.chIds := by
    intro y hy; obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hy; exact hdk.2 d hd
  have h1 := sum_server hg _ hl hsub
    (fun S => (Qc + Rc + Kp * S) + (Kp * S + (Qc + Rc + Lc + Kp * S) + 2 * Lc))
  have h2 : ((dialogs.map fun d => (⟨d.1⟩ : ChannelId)).map fun y =>
      (Qc + Rc + Kp * w.sPts y) + (Kp * w.sPts y + (Qc + Rc + Lc + Kp * w.sPts y) + 2 * Lc)).sum =
      (dialogs.map fun d => Qc + Rc + Kp * w.sPts ⟨d.1⟩).sum +
        (dialogs.map fun d => Kp * w.sPts ⟨d.1⟩ + (Qc + Rc + Lc + Kp * w.sPts ⟨d.1⟩) + 2 * Lc).sum := by
    rw [List.map_map]; exact sum_map_add _ _ _
  have h3 := sum_map_le w.server.channels
    (fun c => (Qc + Rc + Kp * c.pts) + (Kp * c.pts + (Qc + Rc + Lc + Kp * c.pts) + 2 * Lc)) (fun c => dPer c.pts)
    (fun c _ => by simp only [dPer]; omega)
  unfold World.delta
  omega

theorem le_of_written {a a' A B C : Nat} (h : a ≤ a') (hC : A + 1 + B ≤ C) : a + A + 1 + B ≤ a' + C := by omega

/-- A first launch's write: the channel machine starts over the written channels (their gaps only drop: the store had
none), then hears about the listed ones. -/
theorem commitFirst_delta {w w' : World} (h : Reachable w) (hwat : w.chan.watches = []) {i : Nat}
    (hn : w.next (.commitFirstLaunch i) = some w') : w'.chMeasure ≤ w.chMeasure + w.delta := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  have D := dialogsOk_of_reachable h
  simp only [World.next, Option.map_eq_some_iff] at hn
  obtain ⟨x, hx, rfl⟩ := hn
  split
  rotate_left
  · -- another writer stored a state first: nothing is written
    exact Nat.le_trans (Nat.le_of_eq (chMeasure_congr rfl rfl rfl rfl rfl rfl rfl rfl rfl rfl)) (Nat.le_add_right _ _)
  rename_i hn0
  have hn' : w.store.state = none := Option.isNone_iff_eq_none.mp hn0
  have hchn : w.chan.core = none := by have := L.cores; rw [hn'] at this; simpa using this
  obtain ⟨he, hr, hi, ht⟩ := L.idle hchn
  have hstates : w.store.channels.states = [] := (first_launch_atomic h hn').2.2.1
  generalize hdl : ((w.chan.resetDialogs.find? (·.1 == x.1)).map (·.2)).getD [] = dialogs
  have hdk : (dialogs.map (·.1)).Nodup ∧ ∀ d ∈ dialogs, d.1 ∈ w.chIds := by
    rw [← hdl]
    cases hf : w.chan.resetDialogs.find? (·.1 == x.1) with
    | none => simp
    | some y => exact D y (List.mem_of_find?_eq_some hf)
  split
  · rename_i hsome; simp [hchn] at hsome
  refine Nat.le_trans (startedFold_delta _ _ _ _ hg hchn hi (fun n hn => by
    simp only [resetDialogs_owed] at hn; exact M.owed n hn)) (le_of_written ?_ ?_)
  · exact chMeasure_written rfl hchn hchn he hr hi he hr hi rfl rfl rfl hstates
  have hl : (dialogs.map fun d => (⟨d.1⟩ : ChannelId)).Nodup := by
    have := List.Pairwise.map (R := fun a b : Nat => a ≠ b) (S := fun a b : ChannelId => a ≠ b) (fun n => (⟨n⟩ : ChannelId))
      (fun a b h h' => h (by cases h'; rfl)) hdk.1
    rw [List.map_map] at this; exact this
  have hsub : ∀ y ∈ dialogs.map fun d => (⟨d.1⟩ : ChannelId), y.id ∈ w.chIds := by
    intro y hy; obtain ⟨d, hd, rfl⟩ := List.mem_map.mp hy; exact hdk.2 d hd
  have h1 := sum_server hg _ hl hsub (fun S => Qc + Rc + Kp * S)
  rw [List.map_map] at h1
  have h3 := sum_map_le w.server.channels
    (fun c => Lc + (1 + Qc + Rc + Kp * c.pts) + (Qc + Rc + Kp * c.pts)) (fun c => dPer c.pts)
    (fun c _ => by simp only [dPer, Qc, Rc, Lc, Kp]; omega)
  have h4 := sum_map_add w.server.channels (fun c => Lc + (1 + Qc + Rc + Kp * c.pts)) (fun c => Qc + Rc + Kp * c.pts)
  simp only [Function.comp_def] at h1
  simp only [World.sPts] at h1 ⊢
  unfold World.delta
  omega

/-- The server's delivery marks the reset's answer sets leave its channels' pts. -/
theorem pts_setDelivered_foldIte (s : Server) (l : List (Nat × Nat × ResetTop)) :
    PtsKeep s (l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) s) := by
  induction l generalizing s with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.foldl_cons]
    split
    · exact PtsKeep.trans (pts_setDelivered s d.1 d.2.1) (ih _)
    · exact ih _

theorem pts_answerOf {w : World} {r : Account.Request} {s' : Server} {a : Account.Answer Unit}
    (h : w.answerOf r = some (s', a)) : PtsKeep w.server s' := by
  unfold World.answerOf at h
  simp only [Option.map_eq_some_iff] at h
  obtain ⟨_, _, he⟩ := h
  simp only [Prod.mk.injEq] at he
  rw [← he.1]; exact pts_answer _ _ _

/-- An account step adds at most `delta` to the channel measure. -/
theorem delta_step {w w' : World} (h : Reachable w) (hwat : w.chan.watches = []) {ch : Choice}
    (hqs : ch.quiescent = true) (hc : ch.chq = false) (hn : w.next ch = some w') :
    w'.chMeasure ≤ w.chMeasure + w.delta := by
  have same : w'.chMeasure = w.chMeasure → w'.chMeasure ≤ w.chMeasure + w.delta := fun he => by omega
  cases ch <;> simp only [Choice.quiescent, Choice.chq, Bool.false_eq_true] at hqs hc
  · -- deliverPush
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
      exact same (chMeasure_eq_of (by rw [feed_server]) (by rw [feed_store]) (by rw [(feed_chan _ _).1]))
    · cases hn
  · -- deliverReset
    simp only [World.next] at hn; split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      exact same (chMeasure_eq_of (by rw [feed_server]) (by rw [feed_store]) (by rw [(feed_chan _ _).1]))
    · cases hn
  · -- perform
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, he, rfl⟩ := hn
    cases e with
    | endChain t ev => exact endChain_delta h hwat t ev
    | commit t p => exact commit_delta h hwat t p he
    | firstLaunchCommit t b st =>
      -- the batch's commit (M8b): the reset's dialogs (not priced) and the server's delivery marks
      rename_i i
      have hp : PtsKeep w.server
          ({ w with effects := w.effects.eraseIdx i }.performEffect (.firstLaunchCommit t b st)).server := by
        rcases performEffect_server_cases { w with effects := w.effects.eraseIdx i } (.firstLaunchCommit t b st) with
          hs | ⟨l, hs⟩
        · rw [hs]; try rfl
        · rw [hs]; exact pts_setDelivered_foldIte _ _
      obtain ⟨tops, ps, s', rd, _, heq⟩ :=
        performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
      have hm : ({ w with effects := w.effects.eraseIdx i }.performEffect (.firstLaunchCommit t b st)).chMeasure =
          w.chMeasure := by
        rw [heq] at hp ⊢; exact chMeasure_congr hp rfl rfl rfl rfl rfl rfl rfl rfl rfl
      exact same hm
    | _ => exact same (chMeasure_eq_of rfl rfl rfl)
  · -- answer
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨⟨s', a⟩, ha, hn⟩ := hn
      split at hn <;> (subst hn; exact same (chMeasure_congr (pts_answerOf ha) rfl rfl rfl rfl rfl rfl rfl rfl rfl))
    · cases hn
  · -- deliver
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
      exact same (chMeasure_eq_of (by rw [feed_server]) (by rw [feed_store]) (by rw [(feed_chan _ _).1]))
    · cases hn
  · -- fire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    exact same (chMeasure_eq_of rfl rfl rfl)
  · -- launch
    simp only [World.next] at hn; split at hn
    · rename_i hcn
      simp only [Option.some.injEq] at hn; subst hn
      exact launch_delta h hwat (by simpa using hcn)
    · cases hn
  · -- answerAccountReset
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    exact same (chMeasure_congr (pts_setDelivered_foldIte _ _) rfl rfl rfl rfl rfl rfl rfl rfl rfl)
  · -- commitAccountReset
    exact commitReset_delta h hwat hn
  · -- answerFirstPages
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    exact same (chMeasure_congr (pts_setDelivered_foldIte _ _) rfl rfl rfl rfl rfl rfl rfl rfl rfl)
  · -- commitFirstLaunch
    exact commitFirst_delta h hwat hn
  · -- extPerform
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, _, rfl⟩ := hn
    cases e with
    | commit t p =>
      exact same (chMeasure_congr rfl (by simp [World.extPerformEffect, store_commit_channels]) rfl rfl rfl rfl rfl
        rfl rfl rfl)
    | _ => exact same (chMeasure_eq_of rfl rfl rfl)
  · -- extAnswer
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨⟨s', a⟩, ha, rfl⟩ := hn
      exact same (chMeasure_congr (pts_answerOf ha) rfl rfl rfl rfl rfl rfl rfl rfl rfl)
    · cases hn
  · -- extDeliver
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
      exact same (chMeasure_eq_of (by rw [extFeed_server]) (by rw [extFeed_store]) (by rw [(extFeed_chan _ _).1]))
    · cases hn
  · -- extFire
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn
    exact same (chMeasure_eq_of rfl rfl rfl)
  case deliverCoveredReset =>
    simp only [World.next] at hn; split at hn
    · simp only [Option.some.injEq] at hn; subst hn
      exact same (chMeasure_eq_of (by rw [feed_server]) (by rw [feed_store]) (by rw [(feed_chan _ _).1]))
    · cases hn
  all_goals exact absurd hc (by simp)

end Proofs

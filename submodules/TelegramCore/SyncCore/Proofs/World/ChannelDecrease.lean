import Proofs.World.ChannelCost
import Proofs.World.ChannelServer

/-! Every channel quiescent step lowers the channel measure (M3 Task 4). The measure splits into the stepped channel's
part (`locC`, which the core's lemmas in `ChannelCost` bound) and the rest, which the step leaves as it was. -/

namespace Proofs

open Model SyncCore Channels

/-! ### Sums over keyed lists -/

theorem sum_split_key {α K : Type} [DecidableEq K] (l : List α) (key : α → K) (hn : (l.map key).Nodup) (k : K)
    (f : α → Nat) (v : Nat) (hv : ∀ a ∈ l, key a = k → f a = v) (h0 : (∀ a ∈ l, key a ≠ k) → v = 0) :
    (l.map f).sum = v + ((l.filter (fun a => key a != k)).map f).sum := by
  induction l with
  | nil => simp [h0 (fun a ha => by cases ha)]
  | cons a rest ih =>
    rw [List.map_cons, List.nodup_cons] at hn
    by_cases ha : key a = k
    · have hrest : ∀ b ∈ rest, key b ≠ k := by
        intro b hb hbk; exact hn.1 (List.mem_map.mpr ⟨b, hb, hbk.trans ha.symm⟩)
      have hf : rest.filter (fun a => key a != k) = rest := List.filter_eq_self.mpr (fun b hb => by simpa using hrest b hb)
      simp only [List.map_cons, List.sum_cons, List.filter_cons, ha, bne_self_eq_false, Bool.false_eq_true,
        ↓reduceIte, hf, hv a (List.mem_cons_self ..) ha]
    · have ih' := ih hn.2 (fun b hb hbk => hv b (List.mem_cons_of_mem _ hb) hbk)
        (fun hall => h0 (fun b hb => by
          rcases List.mem_cons.mp hb with rfl | hb
          · exact ha
          · exact hall b hb))
      have hne : (key a != k) = true := by simpa using ha
      simp only [List.map_cons, List.sum_cons, List.filter_cons, hne, ↓reduceIte, ih']
      omega

theorem sum_eraseIdx {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) (f : α → Nat) :
    ((l.eraseIdx i).map f).sum + f x = (l.map f).sum := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]; simp; omega

theorem any_eraseIdx {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) (p : α → Bool) (hx : p x = false) :
    (l.eraseIdx i).any p = l.any p := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]; simp [List.any_append, hx]

/-! ### The measure around one channel -/

def _root_.Model.World.pairs (w : World) : List (Nat × Nat) := w.server.channels.map fun c => (c.id, c.pts)

theorem serverCost_pairs (w : World) : serverCost w =
    Kp * (w.pairs.map fun p => p.2 - w.stPts p.1).sum +
      (w.pairs.map fun p => if w.channelBehind p.1 then Lc else 0).sum := by
  simp [serverCost, World.pairs, List.map_map, Function.comp_def]

theorem behind_eq {w : World} {cs : State Unit} (hc : w.chan.core = some cs) (n : Nat) :
    (if w.channelBehind n then Lc else 0) = behC (w.env ⟨n⟩) (cs.get ⟨n⟩) := by
  unfold World.channelBehind behC World.env Env.stPts World.sPts World.stState
  rw [hc]
  cases hp : w.server.channelPts? n <;> simp [hp]

theorem channelPts?_none_of {w : World} {n : Nat} (h : ∀ p ∈ w.pairs, p.1 ≠ n) : w.server.channelPts? n = none := by
  unfold Server.channelPts? Server.channel?
  cases hf : w.server.channels.find? (·.id == n) with
  | none => rfl
  | some c =>
    have hm := List.mem_of_find?_eq_some hf
    have hid : c.id = n := by simpa using List.find?_some hf
    exact absurd hid (h (c.id, c.pts) (List.mem_map.mpr ⟨c, hm, rfl⟩))

theorem entryCost_default (w : World) (id : ChannelId) : entryCost w (id, ({} : Channel Unit)) = 0 := by
  simp [entryCost, entC, flagC]

theorem measure_split {w : World} {cs : State Unit} (hc : w.chan.core = some cs) (live : Live cs)
    (hg : (w.server.channels.map (·.id)).Nodup) (id : ChannelId) :
    w.chMeasure = Kp * (w.pairs.map fun p => p.2 - w.stPts p.1).sum +
      ((w.pairs.filter (fun p => p.1 != id.id)).map fun p => behC (w.env ⟨p.1⟩) (cs.get ⟨p.1⟩)).sum +
      ((cs.channels.filter (·.1 != id)).map (entryCost w)).sum +
      locC (w.env id) (w.facts id) (cs.get id) + cs.accountAsked.length + itemsCost w := by
  unfold World.chMeasure
  rw [serverCost_pairs]
  have hb : (w.pairs.map fun p => if w.channelBehind p.1 then Lc else 0) =
      w.pairs.map fun p => behC (w.env ⟨p.1⟩) (cs.get ⟨p.1⟩) := List.map_congr_left (fun p _ => behind_eq hc p.1)
  have hpn : (w.pairs.map (·.1)).Nodup := by simpa [World.pairs, List.map_map, Function.comp_def] using hg
  have hsb := sum_split_key w.pairs (·.1) hpn id.id (fun p => behC (w.env ⟨p.1⟩) (cs.get ⟨p.1⟩))
    (behC (w.env id) (cs.get id)) (fun p _ hp => by rw [hp])
    (fun hall => by
      have hn := channelPts?_none_of (w := w) (n := id.id) hall
      simp [behC, World.env, World.sPts, hn])
  have hse := sum_split_key cs.channels (·.1) live.nodup id (entryCost w) (entryCost w (id, cs.get id))
    (fun e he hid => by
      have := get_of_mem live he
      obtain ⟨a, b⟩ := e; simp only at hid this; subst hid; rw [this])
    (fun hall => by
      have : cs.get id = {} := by
        unfold State.get
        cases hl : cs.channels.lookup id with
        | none => rfl
        | some c => exact absurd rfl (hall _ (mem_of_lookup hl))
      rw [this]; exact entryCost_default w id)
  rw [hb, hsb]
  unfold coreCost; rw [hc]; simp only [Option.map_some, Option.getD_some]
  rw [hse]
  simp only [locC, entryCost]
  omega

/-! ### What the facts read -/

def isRC : Input Unit → Bool
  | .stateRead .. | .committed .. => true
  | _ => false

def isCommitE : Effect Unit → Bool
  | .commit .. => true
  | _ => false

theorem any_filter_of {α : Type} (l : List α) (p q : α → Bool) (h : ∀ x, p x = true → q x = true) :
    l.any p = (l.filter q).any p := by
  induction l with
  | nil => rfl
  | cons x rest ih =>
    simp only [List.any_cons, List.filter_cons]
    cases hq : q x
    · have : p x = false := by cases hp : p x; rfl; exact absurd (h x hp) (by simp [hq])
      simp [this, ih]
    · simp [ih]

theorem any_filter_eq {α : Type} {l l' : List α} {q : α → Bool} (hf : l'.filter q = l.filter q) (p : α → Bool)
    (h : ∀ x, p x = true → q x = true) : l'.any p = l.any p := by
  rw [any_filter_of l' p q h, any_filter_of l p q h, hf]

theorem facts_congr {w w' : World} (hst : w'.store.channels.states = w.store.channels.states)
    (hi : w'.chan.inbox.filter isRC = w.chan.inbox.filter isRC)
    (he : w'.chan.effects.filter isCommitE = w.chan.effects.filter isCommitE) (n : ChannelId) (t : Token) :
    w'.facts n t = w.facts n t := by
  have hs : w'.stState n = w.stState n := by unfold World.stState ChannelStore.state; rw [hst]
  simp only [World.facts, readStale, commitStale, commitApplied, Facts.mk.injEq, hs]
  refine ⟨?_, ?_, ?_⟩
  · exact any_filter_eq hi _ (fun x hx => by cases x <;> simp_all [isRC])
  · rw [any_filter_eq he _ (fun x hx => by cases x <;> simp_all [isCommitE]),
      any_filter_eq hi _ (fun x hx => by cases x <;> simp_all [isRC])]
  · exact any_filter_eq hi _ (fun x hx => by cases x <;> simp_all [isRC])

theorem entC_congr (E : Env) {F F' : Token → Facts} (c : Channel Unit)
    (h : ∀ ρ, c.running = some ρ → F ρ.token = F' ρ.token) : entC E F c = entC E F' c := by
  unfold entC
  cases hr : c.running with
  | none => rfl
  | some ρ =>
    have := h ρ hr
    simp only [Option.map_some, Option.getD_some]
    cases ρ <;> simp_all [runC, Running.token]

/-! ### A timer fires -/

theorem filter_append_none {α : Type} (l m : List α) (q : α → Bool) (h : ∀ x ∈ m, q x = false) :
    (l ++ m).filter q = l.filter q := by
  rw [List.filter_append]
  have : m.filter q = [] := List.filter_eq_nil_iff.mpr (fun x hx => by simp [h x hx])
  rw [this, List.append_nil]

def fireW (w : World) (i : Nat) (t : Token) : World :=
  { w with chan := { w.chan with timers := w.chan.timers.eraseIdx i, inbox := w.chan.inbox ++ [.timerFired t] } }

theorem chFire_measure {w w' : World} {i : Nat} (h : w.next (.chFire i) = some w') : w'.chMeasure + 1 ≤ w.chMeasure := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨t, ht, rfl⟩ := h
  show (fireW w i t).chMeasure + 1 ≤ w.chMeasure
  have hf : ∀ n t', (fireW w i t).facts n t' = w.facts n t' :=
    facts_congr rfl (filter_append_none _ _ _ (fun x hx => by simp at hx; subst hx; rfl)) rfl
  have hs : serverCost (fireW w i t) = serverCost w := rfl
  have hf' : ∀ n, (fireW w i t).facts n = w.facts n := fun n => funext (hf n)
  have hc : coreCost (fireW w i t) = coreCost w := by
    unfold coreCost entryCost
    simp only [hf']
    rfl
  have hlen : (w.chan.timers.eraseIdx i).length + 1 = w.chan.timers.length := by
    rw [List.length_eraseIdx]; have := (List.getElem?_eq_some_iff.mp ht).1; split <;> omega
  unfold World.chMeasure
  rw [hs, hc]
  unfold itemsCost
  have h1 : effCost (fireW w i t) = effCost w := rfl
  have h2 : inCost (fireW w i t) = inCost w := rfl
  have h3 : (fireW w i t).env = w.env := rfl
  rw [h1, h2, h3]
  have h4 : (fireW w i t).chan.inbox = w.chan.inbox ++ [.timerFired t] := rfl
  have h5 : (fireW w i t).chan.timers = w.chan.timers.eraseIdx i := rfl
  have h6 : (fireW w i t).chan.effects = w.chan.effects := rfl
  have h7 : (fireW w i t).chan.requests = w.chan.requests := rfl
  have h8 : (fireW w i t).chan.pushes = w.chan.pushes := rfl
  have h9 : (fireW w i t).chan.watches = w.chan.watches := rfl
  rw [h4, h5, h6, h7, h8, h9]
  simp only [List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, inCost, inC]
  have : (Tc + 2) * (w.chan.timers.eraseIdx i).length + (Tc + 2) = (Tc + 2) * w.chan.timers.length := by
    rw [← hlen, Nat.mul_succ]
  simp only [Tc] at *
  omega

/-! ### Steps that leave the channel machine and the store alone -/

theorem env_congr {w w' : World} (hp : PtsKeep w.server w'.server)
    (hst : w'.store.channels.states = w.store.channels.states) (hl : w'.chan.left = w.chan.left) : w'.env = w.env := by
  funext n
  simp only [World.env, World.sPts, channelPts?_keep hp, World.stState, ChannelStore.state, hst, hl]

theorem serverCost_congr {w w' : World} (hp : PtsKeep w.server w'.server)
    (hst : w'.store.channels.states = w.store.channels.states) (hl : w'.chan.left = w.chan.left)
    (hc : w'.chan.core = w.chan.core) : serverCost w' = serverCost w := by
  rw [serverCost_pairs, serverCost_pairs]
  have hpairs : w'.pairs = w.pairs := hp
  have hsp : ∀ n, w'.stPts n = w.stPts n := fun n => by simp [World.stPts, ChannelStore.state, hst]
  have hb : ∀ n, w'.channelBehind n = w.channelBehind n := fun n => by
    unfold World.channelBehind; rw [hc]
    cases w.chan.core <;> simp [channelPts?_keep hp, hl, ChannelStore.state, hst] <;> rfl
  simp only [hpairs, hsp, hb]

theorem coreCost_congr {w w' : World} (he : w'.env = w.env) (hf : ∀ n t, w'.facts n t = w.facts n t)
    (hc : w'.chan.core = w.chan.core) : coreCost w' = coreCost w := by
  have hf' : ∀ n, w'.facts n = w.facts n := fun n => funext (hf n)
  unfold coreCost entryCost; rw [hc, he]; simp only [hf']

def answerW (w : World) (s' : Server) (i : Nat) (r : Token × Request) (a : Answer Unit) : World :=
  { w with server := s', chan := { w.chan with requests := w.chan.requests.eraseIdx i,
                                               inbox := w.chan.inbox ++ [.answered r.1 r.2 a] } }

/-- The server answers a channel request. -/
theorem chAnswer_measure {w w' : World} (h : Reachable w) {i : Nat} (hs : w.next (.chAnswer i) = some w') :
    w'.chMeasure + 1 ≤ w.chMeasure := by
  have hg := good_of_inv (inv_of_reachable h)
  simp only [World.next] at hs
  cases hr : w.chan.requests[i]? with
  | none => rw [hr] at hs; cases hs
  | some r =>
    rw [hr] at hs
    simp only [Option.map_eq_some_iff] at hs
    obtain ⟨⟨s', a⟩, ha, rfl⟩ := hs
    have hp := pts_chAnswerOf ha
    have hon := chAnswerOf_honest hg ha
    show (answerW w s' i r a).chMeasure + 1 ≤ w.chMeasure
    generalize hW : answerW w s' i r a = W'
    have hsv : W'.server = s' := by rw [← hW]; rfl
    have hP : PtsKeep w.server W'.server := by rw [hsv]; exact hp
    have hst : W'.store.channels.states = w.store.channels.states := by rw [← hW]; rfl
    have hl : W'.chan.left = w.chan.left := by rw [← hW]; rfl
    have hc : W'.chan.core = w.chan.core := by rw [← hW]; rfl
    have he := env_congr hP hst hl
    have hf : ∀ n t, W'.facts n t = w.facts n t := facts_congr hst
      (by rw [← hW]; exact filter_append_none _ _ _ (fun x hx => by simp at hx; subst hx; rfl)) (by rw [← hW]; rfl)
    unfold World.chMeasure
    rw [serverCost_congr hP hst hl hc, coreCost_congr he hf hc]
    unfold itemsCost
    have h1 : effCost W' = effCost w := by unfold effCost; rw [he]
    have h2 : inCost W' = inCost w := by unfold inCost; rw [he]
    rw [h1, h2, he]
    have h4 : W'.chan.inbox = w.chan.inbox ++ [.answered r.1 r.2 a] := by rw [← hW]; rfl
    have h5 : W'.chan.timers = w.chan.timers := by rw [← hW]; rfl
    have h6 : W'.chan.effects = w.chan.effects := by rw [← hW]; rfl
    have h7 : W'.chan.requests = w.chan.requests.eraseIdx i := by rw [← hW]; rfl
    have h8 : W'.chan.pushes = w.chan.pushes := by rw [← hW]; rfl
    have h9 : W'.chan.watches = w.chan.watches := by rw [← hW]; rfl
    rw [h4, h5, h6, h7, h8, h9]
    have hsum := sum_eraseIdx hr (fun r => reqC (w.env r.2.channel) r.2)
    simp only [List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, inCost, inC,
      inChan] at *
    have hz : ∀ r : Token × Request, reqC (w.env r.2.channel) r.2 = 4 + zeroP (w.env r.2.channel) r.2 := fun _ => rfl
    simp only [hz] at hsum ⊢
    omega

theorem coreCost_congr2 {w w' : World} (he : w'.env = w.env) (hc : w'.chan.core = w.chan.core)
    (hf : ∀ cs, w.chan.core = some cs → ∀ e ∈ cs.channels, ∀ ρ, e.2.running = some ρ →
      w'.facts e.1 ρ.token = w.facts e.1 ρ.token) : coreCost w' = coreCost w := by
  unfold coreCost; rw [hc]
  cases hcs : w.chan.core with
  | none => rfl
  | some cs =>
    simp only [Option.map_some, Option.getD_some]
    congr 2
    apply List.map_congr_left
    intro e he'
    unfold entryCost; rw [he]
    exact entC_congr _ _ (fun ρ hr => hf cs hcs e he' ρ hr)

/-- The measure reads the server, the store and the channel machine only. -/
theorem chMeasure_eq_of {w w' : World} (hs : w'.server = w.server) (hst : w'.store = w.store) (hc : w'.chan = w.chan) :
    w'.chMeasure = w.chMeasure := by
  cases w; cases w'
  simp only at hs hst hc
  subst hs hst hc
  rfl

/-! ### The host performs a channel effect -/

def effOut (w : World) (i : Nat) : World := { w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } }

theorem effOut_eq (w : World) (i : Nat) :
    ({ w with chan := { w.chan with effects := w.chan.effects.eraseIdx i } } : World) = effOut w i := rfl

/-- Removing an effect lowers the measure by its cost, when the effect is not a commit. -/
theorem effOut_measure {w : World} {i : Nat} {e : Effect Unit} (h : w.chan.effects[i]? = some e)
    (hne : isCommitE e = false) : (effOut w i).chMeasure + effCost w e = w.chMeasure := by
  have hst : (effOut w i).store.channels.states = w.store.channels.states := rfl
  have he : (effOut w i).env = w.env := rfl
  have hf : ∀ n t, (effOut w i).facts n t = w.facts n t := facts_congr hst rfl (by
    show (w.chan.effects.eraseIdx i).filter isCommitE = _
    obtain ⟨l1, l2, h1, h2⟩ := split_at h
    rw [h2, h1]; simp [List.filter_append, List.filter_cons, hne])
  unfold World.chMeasure
  rw [serverCost_congr (w := w) (w' := effOut w i) rfl hst rfl rfl, coreCost_congr he hf rfl]
  unfold itemsCost
  have h1 : effCost (effOut w i) = effCost w := rfl
  have h2 : inCost (effOut w i) = inCost w := rfl
  rw [h1, h2, he]
  have := sum_eraseIdx h (effCost w)
  simp only [effOut]
  omega

def reqIn (w : World) (r : Token × Request) : World := { w with chan := { w.chan with requests := w.chan.requests ++ [r] } }
def timerIn (w : World) (t : Token) : World := { w with chan := { w.chan with timers := w.chan.timers ++ [t] } }
def inIn (w : World) (x : Input Unit) : World := { w with chan := { w.chan with inbox := w.chan.inbox ++ [x] } }

theorem reqIn_measure (w : World) (r : Token × Request) :
    (reqIn w r).chMeasure = w.chMeasure + reqC (w.env r.2.channel) r.2 := by
  have hf : ∀ n t, (reqIn w r).facts n t = w.facts n t := facts_congr rfl rfl rfl
  have hs : serverCost (reqIn w r) = serverCost w := serverCost_congr rfl rfl rfl rfl
  have hc : coreCost (reqIn w r) = coreCost w := coreCost_congr rfl hf rfl
  have hi : itemsCost (reqIn w r) = itemsCost w + reqC (w.env r.2.channel) r.2 := by
    unfold itemsCost
    have h1 : effCost (reqIn w r) = effCost w := rfl
    have h2 : inCost (reqIn w r) = inCost w := rfl
    have h3 : (reqIn w r).env = w.env := rfl
    rw [h1, h2, h3]
    simp only [reqIn, List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
    omega
  unfold World.chMeasure; rw [hs, hc, hi]; omega

theorem timerIn_measure (w : World) (t : Token) : (timerIn w t).chMeasure = w.chMeasure + (Tc + 2) := by
  have hf : ∀ n t', (timerIn w t).facts n t' = w.facts n t' := facts_congr rfl rfl rfl
  have hs : serverCost (timerIn w t) = serverCost w := serverCost_congr rfl rfl rfl rfl
  have hc : coreCost (timerIn w t) = coreCost w := coreCost_congr rfl hf rfl
  have hi : itemsCost (timerIn w t) = itemsCost w + (Tc + 2) := by
    unfold itemsCost
    have h1 : effCost (timerIn w t) = effCost w := rfl
    have h2 : inCost (timerIn w t) = inCost w := rfl
    have h3 : (timerIn w t).env = w.env := rfl
    rw [h1, h2, h3]
    simp only [timerIn, List.length_append, List.length_cons, List.length_nil]
    rw [Nat.mul_add]; omega
  unfold World.chMeasure; rw [hs, hc, hi]; omega

theorem readStale_inIn (w : World) (x : Input Unit) (n : ChannelId) (t : Token) :
    readStale (inIn w x) n t = (readStale w n t || match x with
      | .stateRead t' st => t' == t && st != w.stState n
      | _ => false) := by
  unfold readStale; simp only [inIn, List.any_append, List.any_cons, List.any_nil, Bool.or_false]; rfl

/-- A read state arrives for the token's entry: it is that channel's state, so nothing it costs moves. -/
theorem inIn_stateRead_measure {w : World} {t : Token} {ch : ChannelId}
    (hm : ∀ cs, w.chan.core = some cs → ∀ e ∈ cs.channels, e.2.awaits t = true → e.1 = ch) :
    (inIn w (.stateRead t (w.stState ch))).chMeasure = w.chMeasure + 6 := by
  have he : (inIn w (.stateRead t (w.stState ch))).env = w.env := rfl
  have hcore : coreCost (inIn w (.stateRead t (w.stState ch))) = coreCost w := by
    refine coreCost_congr2 he rfl (fun cs hcs e hem ρ hr => ?_)
    simp only [World.facts, Facts.mk.injEq]
    refine ⟨?_, ?_, ?_⟩
    · rw [readStale_inIn]
      by_cases ht : ρ.token = t
      · have hid := hm cs hcs e hem (by simp [Channel.awaits, hr, ht])
        have : w.stState ch = w.stState e.1 := by rw [hid]
        simp [this]
      · have : (t == ρ.token) = false := by simpa using (Ne.symm ht)
        simp [this]
    · unfold commitStale; simp only [inIn, List.any_append, List.any_cons, List.any_nil, Bool.or_false]; rfl
    · unfold commitApplied; simp only [inIn, List.any_append, List.any_cons, List.any_nil, Bool.or_false]
  have hs : serverCost (inIn w (.stateRead t (w.stState ch))) = serverCost w := serverCost_congr rfl rfl rfl rfl
  have hi : itemsCost (inIn w (.stateRead t (w.stState ch))) = itemsCost w + 6 := by
    unfold itemsCost
    have h1 : effCost (inIn w (.stateRead t (w.stState ch))) = effCost w := rfl
    have h2 : inCost (inIn w (.stateRead t (w.stState ch))) = inCost w := rfl
    rw [h1, h2, he]
    simp only [inIn, List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil,
      inCost, inC]
    omega
  unfold World.chMeasure; rw [hs, hcore, hi]; omega

/-! ### Item costs read the server's pts and membership only -/

theorem itemsCost_SM {w w' : World} (hS : ∀ n, (w'.env n).S = (w.env n).S) (hm : ∀ n, (w'.env n).mem = (w.env n).mem)
    (hch : w'.chan = w.chan) : itemsCost w' = itemsCost w := by
  have hE : ∀ n, w'.env n = { w.env n with st := (w'.env n).st } := fun n => by
    cases h1 : w'.env n; cases h2 : w.env n; have := hS n; have := hm n; simp_all
  have he : ∀ e, effCost w' e = effCost w e := fun e => by
    unfold effCost; rw [hE]; cases e <;> simp [effC, zeroP] <;> split <;> simp_all
  have hr : ∀ r : Request, reqC (w'.env r.channel) r = reqC (w.env r.channel) r := fun r => by
    rw [hE]; cases r <;> simp [reqC, zeroP] <;> split <;> simp_all
  have hi : ∀ x, inCost w' x = inCost w x := fun x => by
    unfold inCost; rw [hE]
    cases x <;> simp only [inC]
    all_goals (try (rename_i t req a; cases a <;> cases req <;> rfl))
  have hp : ∀ n : ChannelId, pushC (w'.env n) = pushC (w.env n) := fun n => by
    simp [pushC, Env.z, hS n]
  have he' : effCost w' = effCost w := funext he
  have hi' : inCost w' = inCost w := funext hi
  unfold itemsCost
  rw [hch, he', hi']
  simp only [hr, hp]

theorem itemsCost_inIn (w : World) (x : Input Unit) : itemsCost (inIn w x) = itemsCost w + inCost w x := by
  unfold itemsCost
  have h1 : effCost (inIn w x) = effCost w := rfl
  have h2 : inCost (inIn w x) = inCost w := rfl
  have h3 : (inIn w x).env = w.env := rfl
  rw [h1, h2, h3]
  simp only [inIn, List.map_append, List.sum_append, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
  omega

theorem itemsCost_effOut {w : World} {i : Nat} {e : Effect Unit} (h : w.chan.effects[i]? = some e) :
    itemsCost (effOut w i) + effCost w e = itemsCost w := by
  unfold itemsCost
  have h1 : effCost (effOut w i) = effCost w := rfl
  have h2 : inCost (effOut w i) = inCost w := rfl
  have h3 : (effOut w i).env = w.env := rfl
  rw [h1, h2, h3]
  have := sum_eraseIdx h (effCost w)
  simp only [effOut]
  omega

theorem pairs_pts {w : World} (hg : GoodChannels w.server) {k v : Nat} (h : (k, v) ∈ w.pairs) :
    w.server.channelPts? k = some v := by
  obtain ⟨c, hc, he⟩ := List.mem_map.mp h
  simp only [Prod.mk.injEq] at he
  rw [← he.1, ← he.2]
  exact channelPts?_of (channel?_of_mem hg hc)

theorem gap_split {w : World} (hg : GoodChannels w.server) (n : ChannelId) :
    (w.pairs.map fun p => p.2 - w.stPts p.1).sum =
      (w.sPts n - w.stPts n.id) + ((w.pairs.filter (fun p => p.1 != n.id)).map fun p => p.2 - w.stPts p.1).sum := by
  have hpn : (w.pairs.map (·.1)).Nodup := by simpa [World.pairs, List.map_map, Function.comp_def] using hg.ids
  refine sum_split_key w.pairs (·.1) hpn n.id _ _ (fun p hp hk => ?_) (fun hall => ?_)
  · obtain ⟨k, v⟩ := p
    simp only at hk; subst hk
    simp [World.sPts, pairs_pts hg hp]
  · simp [World.sPts, channelPts?_none_of hall]

/-! ### A commit is performed -/

theorem nodup_mid {α : Type} {X Y : List α} {a : α} (h : (X ++ a :: Y).Nodup) : a ∉ X ∧ a ∉ Y := by
  rw [List.nodup_append] at h
  refine ⟨fun hx => h.2.2 a hx a (List.mem_cons_self ..) rfl, (List.nodup_cons.mp h.2.1).1⟩

/-- The item an effect's token takes in `chItems`, the token's only one. -/
theorem effect_tok_unique {w : World} (M : CM w) {i : Nat} {e : Effect Unit} (h : w.chan.effects[i]? = some e)
    {t : Token} {k : Channels.Cls} (hk : e.item? = some (t, k)) :
    (∀ e' ∈ w.chan.effects.eraseIdx i, ∀ k', e'.item? ≠ some (t, k')) ∧
      ∀ x ∈ w.chan.inbox, ∀ k', x.item? ≠ some (t, k') := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  have hT : w.chItems.map (·.1) = (l1.filterMap Effect.item?).map (·.1) ++ t ::
      ((l2.filterMap Effect.item?).map (·.1) ++ ((w.chan.requests.map (fun r => (r.1, Channels.Cls.req r.2))).map (·.1) ++
        ((w.chan.inbox.filterMap Input.item?).map (·.1) ++
          (w.chan.timers.map (fun t => (t, Channels.Cls.timer))).map (·.1)))) := by
    simp [World.chItems, h1, List.filterMap_append, List.filterMap_cons, hk, List.map_append, List.append_assoc]
  have hn := nodup_mid (hT ▸ M.tok)
  refine ⟨fun e' he' k' hk' => ?_, fun x hx k' hk' => ?_⟩
  · rw [h2] at he'
    rcases List.mem_append.mp he' with he' | he'
    · exact hn.1 (List.mem_map.mpr ⟨(t, k'), List.mem_filterMap.mpr ⟨e', he', hk'⟩, rfl⟩)
    · exact hn.2 (List.mem_append_left _ (List.mem_map.mpr ⟨(t, k'), List.mem_filterMap.mpr ⟨e', he', hk'⟩, rfl⟩))
  · exact hn.2 (List.mem_append_right _ (List.mem_append_right _ (List.mem_append_left _
      (List.mem_map.mpr ⟨(t, k'), List.mem_filterMap.mpr ⟨x, hx, hk'⟩, rfl⟩))))

theorem readStale_iff (W : World) (n : ChannelId) (t : Token) :
    readStale W n t = true ↔ ∃ st, Input.stateRead t st ∈ W.chan.inbox ∧ st ≠ W.stState n := by
  unfold readStale; rw [List.any_eq_true]
  constructor
  · rintro ⟨x, hx, hp⟩
    cases x <;> try (simp at hp; done)
    simp only [Bool.and_eq_true, beq_iff_eq, bne_iff_ne, ne_eq] at hp
    obtain ⟨rfl, h⟩ := hp; exact ⟨_, hx, h⟩
  · rintro ⟨st, hx, h⟩; exact ⟨_, hx, by simp [h]⟩

theorem commitStale_iff (W : World) (n : ChannelId) (t : Token) :
    commitStale W n t = true ↔ (∃ p, Effect.commit t p ∈ W.chan.effects ∧ p.guard ≠ W.stState n) ∨
      ∃ f, Input.committed t (.rejected f) ∈ W.chan.inbox := by
  unfold commitStale; rw [Bool.or_eq_true, List.any_eq_true, List.any_eq_true]
  constructor
  · rintro (⟨x, hx, hp⟩ | ⟨x, hx, hp⟩)
    · cases x <;> try (simp at hp; done)
      simp only [Bool.and_eq_true, beq_iff_eq, bne_iff_ne, ne_eq] at hp
      obtain ⟨rfl, h⟩ := hp; exact .inl ⟨_, hx, h⟩
    · cases x <;> try (simp at hp; done)
      rename_i t' r; cases r <;> try (simp at hp; done)
      simp only [beq_iff_eq] at hp; subst hp; exact .inr ⟨_, hx⟩
  · rintro (⟨p, hx, h⟩ | ⟨f, hx⟩)
    · exact .inl ⟨_, hx, by simp [h]⟩
    · exact .inr ⟨_, hx, by simp⟩

theorem commitApplied_iff (W : World) (t : Token) :
    commitApplied W t = true ↔ Input.committed t .applied ∈ W.chan.inbox := by
  unfold commitApplied; rw [List.any_eq_true]
  constructor
  · rintro ⟨x, hx, hp⟩
    cases x <;> try (simp at hp; done)
    rename_i t' r; cases r <;> try (simp at hp; done)
    simp only [beq_iff_eq] at hp; subst hp; exact hx
  · intro hx; exact ⟨_, hx, by simp⟩

def commitW (w : World) (i : Nat) (t : Token) (p : WritePlan Unit) : World :=
  { effOut w i with
    store := { (effOut w i).store with channels := ((effOut w i).store.channels.commit p).1 },
    chan := { (effOut w i).chan with
      inbox := (effOut w i).chan.inbox ++ [.committed t ((effOut w i).store.channels.commit p).2] } }

theorem commit_state_other (cs : ChannelStore) (p : WritePlan Unit) {x : Nat} (hx : x ≠ p.channel.id) :
    (cs.commit p).1.state x = cs.state x := by
  unfold ChannelStore.commit; split
  · exact cs_apply_other_state cs p hx
  · rfl

theorem commit_result (cs : ChannelStore) (p : WritePlan Unit) :
    ((cs.commit p).2 = .applied ∧ (cs.commit p).1.state p.channel.id = some p.state ∧ cs.state p.channel.id = p.guard) ∨
      ((cs.commit p).2 = .rejected (cs.state p.channel.id) ∧ (cs.commit p).1 = cs ∧ cs.state p.channel.id ≠ p.guard) := by
  unfold ChannelStore.commit; split
  · rename_i hg; exact .inl ⟨rfl, cs_apply_state cs p, by simpa using hg⟩
  · rename_i hg; exact .inr ⟨rfl, rfl, by simpa using hg⟩

theorem cid_ne {a b : ChannelId} (h : a ≠ b) : a.id ≠ b.id := fun h' => h (by cases a; cases b; simp_all)

theorem flagC_st (E : Env) (x : Option Channels.ChannelState) (c : Channel Unit) :
    flagC { E with st := x } c = flagC E c := by simp [flagC, Env.z]

theorem commit_measure {w : World} (h : Reachable w) {i : Nat} {t : Token} {p : WritePlan Unit}
    (he : w.chan.effects[i]? = some (.commit t p)) (h' : Reachable (commitW w i t p)) :
    (commitW w i t p).chMeasure + 1 ≤ w.chMeasure := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  have cinv' := chInv_of_reachable h'
  have hmem : Effect.commit t p ∈ w.chan.effects := List.mem_of_getElem? he
  cases hcs : w.chan.core with
  | none => rw [(L.idle hcs).1] at he; simp at he
  | some cs =>
  have live := L.live cs hcs
  obtain ⟨e, hem, hid, after, hrun, hok⟩ := M.commits cs hcs t p hmem
  have hcn : cs.get p.channel = e.2 := by rw [← hid]; exact (get_of_mem live hem).symm ▸ rfl
  obtain ⟨huE, huI⟩ := effect_tok_unique M he (k := .commit) rfl
  generalize hW : commitW w i t p = W' at cinv'
  have hWc : W'.chan.core = some cs := by rw [← hW, ← hcs]; rfl
  have hWs : W'.server = w.server := by rw [← hW]; rfl
  have hWl : W'.chan.left = w.chan.left := by rw [← hW]; rfl
  have hWst : W'.store.channels = (w.store.channels.commit p).1 := by rw [← hW]; rfl
  have hWin : W'.chan.inbox = w.chan.inbox ++ [.committed t (w.store.channels.commit p).2] := by rw [← hW]; rfl
  have hWef : W'.chan.effects = w.chan.effects.eraseIdx i := by rw [← hW]; rfl
  have hgW : GoodChannels W'.server := hWs ▸ hg
  have hpairs : W'.pairs = w.pairs := by unfold World.pairs; rw [hWs]
  have hother : ∀ x, x ≠ p.channel.id → W'.store.channels.state x = w.store.channels.state x := fun x hx => by
    rw [hWst]; exact commit_state_other _ _ hx
  have henv : ∀ m : ChannelId, m ≠ p.channel → W'.env m = w.env m := fun m hm => by
    have : m.id ≠ p.channel.id := cid_ne hm
    simp [World.env, World.sPts, World.stState, hWs, hWl, hother _ this]
  rw [measure_split hcs live hg.ids p.channel, measure_split hWc live hgW.ids p.channel, gap_split hg p.channel,
    gap_split hgW p.channel, hpairs]
  -- the rest of the server's channels
  have hgap : ((w.pairs.filter (fun q => q.1 != p.channel.id)).map fun q => q.2 - W'.stPts q.1) =
      (w.pairs.filter (fun q => q.1 != p.channel.id)).map fun q => q.2 - w.stPts q.1 := by
    apply List.map_congr_left; intro q hq
    have : q.1 ≠ p.channel.id := by simpa using (List.mem_filter.mp hq).2
    simp [World.stPts, hother _ this]
  have hbeh : ((w.pairs.filter (fun q => q.1 != p.channel.id)).map fun q => behC (W'.env ⟨q.1⟩) (cs.get ⟨q.1⟩)) =
      (w.pairs.filter (fun q => q.1 != p.channel.id)).map fun q => behC (w.env ⟨q.1⟩) (cs.get ⟨q.1⟩) := by
    apply List.map_congr_left; intro q hq
    have : q.1 ≠ p.channel.id := by simpa using (List.mem_filter.mp hq).2
    rw [henv ⟨q.1⟩ (fun h => this (by rw [← h]))]
  -- the rest of the channel machine's entries
  have hent : ((cs.channels.filter (·.1 != p.channel)).map (entryCost W')) =
      (cs.channels.filter (·.1 != p.channel)).map (entryCost w) := by
    apply List.map_congr_left; intro e' he'
    obtain ⟨he'm, hne⟩ := List.mem_filter.mp he'
    have hne : e'.1 ≠ p.channel := by simpa using hne
    unfold entryCost; rw [henv _ hne]
    apply entC_congr; intro ρ hρ
    have hτ : ρ.token ≠ t := by
      intro hτ
      have h1 : e'.2.awaits t = true := by simp [Channel.awaits, hρ, hτ]
      have h2 : e.2.awaits t = true := by simp [Channel.awaits, hrun, Running.token]
      exact hne ((live.uniq _ he'm _ hem t h1 h2).trans hid)
    have hs : W'.stState e'.1 = w.stState e'.1 := by
      have : e'.1.id ≠ p.channel.id := cid_ne hne
      simp [World.stState, hother _ this]
    have hτ' : (t == ρ.token) = false := by simpa using (Ne.symm hτ)
    simp only [World.facts, readStale, commitStale, commitApplied, hWin, hWef, hs, List.any_append, List.any_cons,
      List.any_nil, Bool.or_false, hτ', Bool.false_and]
    rw [any_eraseIdx he _ (by simp [hτ'])]
    cases (w.store.channels.commit p).2 <;> simp [hτ']
  rw [hgap, hbeh, hent]
  -- the items: the commit goes, its result arrives
  have hI : itemsCost W' + effCost w (.commit t p) = itemsCost w + 1 := by
    have h1 : itemsCost W' = itemsCost (inIn (effOut w i) (.committed t (w.store.channels.commit p).2)) := by
      refine itemsCost_SM (fun m => ?_) (fun m => ?_) (by rw [← hW]; rfl)
      · simp [World.env, World.sPts, hWs]; rfl
      · simp [World.env, hWl]; rfl
    rw [h1, itemsCost_inIn]
    have := itemsCost_effOut he
    simp only [inCost, inC] at *
    omega
  have hE : effCost w (.commit t p) = 2 + (if p.origin = .reset then Kp * w.sPts p.channel else 0) := rfl
  -- the stepped channel: its entry runs the commit
  rw [hcn]
  have hbusy : ∀ E : Env, behC E e.2 = 0 := fun E => by simp [behC, Channel.idle, hrun]
  simp only [locC, entC, hrun, hbusy, Option.map_some, Option.getD_some, Nat.add_zero]
  have hflag : flagC (W'.env p.channel) e.2 = flagC (w.env p.channel) e.2 := by
    simp [flagC, Env.z, World.env, World.sPts, hWs]
  rw [hflag]
  have hSW : (W'.env p.channel).S = w.sPts p.channel := by simp [World.env, World.sPts, hWs]
  have hSw : (w.env p.channel).S = w.sPts p.channel := rfl
  have hsP : W'.sPts p.channel = w.sPts p.channel := by simp [World.sPts, hWs]
  rw [hsP]
  -- what is on its way for the commit's token, before and after
  have inNo : ∀ x ∈ w.chan.inbox, ∀ k', x.item? ≠ some (t, k') := huI
  have hFw : w.facts p.channel t = ⟨false, p.guard != w.stState p.channel, false⟩ := by
    simp only [World.facts, Facts.mk.injEq]
    refine ⟨?_, ?_, ?_⟩
    · apply Bool.eq_false_iff.mpr; intro hc
      obtain ⟨st, hx, -⟩ := (readStale_iff _ _ _).mp hc; exact inNo _ hx .read rfl
    · apply Bool.eq_iff_iff.mpr; rw [commitStale_iff]
      constructor
      · rintro (⟨p', hx, hne⟩ | ⟨f, hx⟩)
        · have : p' = p := by
            apply Classical.byContradiction; intro hpp
            obtain ⟨l1, l2, h1, h2⟩ := split_at he
            rw [h1] at hx
            have hx' : Effect.commit t p' ∈ w.chan.effects.eraseIdx i := by
              rw [h2]; rcases List.mem_append.mp hx with hx | hx
              · exact List.mem_append_left _ hx
              · rcases List.mem_cons.mp hx with hx | hx
                · cases hx; exact absurd rfl hpp
                · exact List.mem_append_right _ hx
            exact huE _ hx' .commit rfl
          subst this; simpa using hne
        · exact absurd rfl (inNo _ hx .commit)
      · intro hne; exact .inl ⟨p, hmem, by simpa using hne⟩
    · apply Bool.eq_false_iff.mpr; intro hc
      exact inNo _ ((commitApplied_iff _ _).mp hc) .commit rfl
  have hW'facts : ∀ r : CommitResult, W'.chan.inbox = w.chan.inbox ++ [.committed t r] →
      W'.facts p.channel t = ⟨false, r != .applied, r == .applied⟩ := by
    intro r hin
    simp only [World.facts, Facts.mk.injEq]
    refine ⟨?_, ?_, ?_⟩
    · apply Bool.eq_false_iff.mpr; intro hc
      obtain ⟨st, hx, -⟩ := (readStale_iff _ _ _).mp hc
      rw [hin] at hx; rcases List.mem_append.mp hx with hx | hx
      · exact inNo _ hx .read rfl
      · simp at hx
    · apply Bool.eq_iff_iff.mpr; rw [commitStale_iff]
      constructor
      · rintro (⟨p', hx, -⟩ | ⟨f, hx⟩)
        · rw [hWef] at hx; exact absurd rfl (huE _ hx .commit)
        · rw [hin] at hx; rcases List.mem_append.mp hx with hx | hx
          · exact absurd rfl (inNo _ hx .commit)
          · simp at hx; subst hx; simp
      · intro hr; cases r with
        | applied => simp at hr
        | rejected f => exact .inr ⟨f, by rw [hin]; simp⟩
    · apply Bool.eq_iff_iff.mpr; rw [commitApplied_iff, hin]
      constructor
      · intro hx; rcases List.mem_append.mp hx with hx | hx
        · exact absurd rfl (inNo _ hx .commit)
        · simp at hx; subst hx; simp
      · intro hr; cases r with
        | applied => simp
        | rejected f => simp at hr
  have hWin' : ∀ x ∈ w.chan.inbox, ∀ k', x.item? ≠ some (t, k') := huI
  rcases commit_result w.store.channels p with ⟨hr, hst', hgd⟩ | ⟨hr, hsame, hgd⟩
  · -- applied: the stored pts moves to the plan's
    have hFW : W'.facts p.channel t = ⟨false, false, true⟩ := by
      rw [hW'facts _ (by rw [hWin, hr])]; rfl
    simp only [runC]
    rw [hFw, hFW]
    have hstW : W'.stState p.channel = some p.state := by simp [World.stState, hWst, hst']
    have hspW : W'.stPts p.channel.id = p.state.pts := by simp [World.stPts, hWst, hst']
    have hspw : w.stPts p.channel.id = (p.guard.map (·.pts)).getD 0 := by simp [World.stPts, hgd]
    have hstw : w.stState p.channel = p.guard := hgd
    have hEstW : (W'.env p.channel).stPts = p.state.pts := by simp [World.env, Env.stPts, hstW]
    simp only [hSW, hSw, hEstW, hstw, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte, Bool.true_or,
      Bool.false_or, Nat.add_zero, hE]
    rw [hspW, hspw]
    -- the plan's pts against the server's
    have hle : w.sPts p.channel ≠ 0 → p.state.pts ≤ w.sPts p.channel := by
      intro hS0
      cases hc : w.server.channel? p.channel.id with
      | none => simp [World.sPts, Server.channelPts?, hc] at hS0
      | some c =>
        have hcm : c ∈ w.server.channels := List.mem_of_find?_eq_some hc
        have hcid : c.id = p.channel.id := by simpa using List.find?_some hc
        rcases cinv'.store c (hWs ▸ hcm) with ⟨h1, -⟩ | ⟨st'', h1, h2⟩
        · rw [hcid, hWst, hst'] at h1; cases h1
        rw [hcid, hWst, hst'] at h1; cases h1
        simp [World.sPts, Server.channelPts?, hc]; exact h2.1
    have hplan : p.origin ≠ .reset → (p.guard.map (·.pts)).getD 0 ≤ p.state.pts := M.plans t p hmem
    unfold AfterOk at hok
    simp only [Kp, Qc] at *
    by_cases hd : after = .difference true
    · have hlt := hok hd
      by_cases hS0 : w.sPts p.channel = 0
      · simp [hd, hS0]; omega
      · have hle' := hle hS0
        simp [hd, hS0]
        split <;> omega
    · by_cases ho : p.origin = .reset
      · have hb : (if p.origin = PlanOrigin.reset then 12 * w.sPts p.channel else 0) = 12 * w.sPts p.channel :=
          if_pos ho
        have hsub := Nat.sub_le (w.sPts p.channel) p.state.pts
        simp [hd]; omega
      · have hpl := hplan ho
        simp [hd, ho]; omega
  · -- rejected: nothing moves
    have hFW : W'.facts p.channel t = ⟨false, true, false⟩ := by
      rw [hW'facts _ (by rw [hWin, hr])]; rfl
    have hstW : W'.store.channels = w.store.channels := by rw [hWst, hsame]
    have hst : W'.stState p.channel = w.stState p.channel := by simp [World.stState, hstW]
    have hsp : W'.stPts p.channel.id = w.stPts p.channel.id := by simp [World.stPts, hstW]
    have hne : (p.guard != w.stState p.channel) = true := by
      simp only [bne_iff_ne, ne_eq]; intro h0; exact hgd (by simp only [World.stState] at h0; exact h0.symm)
    simp only [runC]
    rw [hFW, hFw, hne, hsp]
    have hEst : (W'.env p.channel).stPts = (w.env p.channel).stPts := by simp [World.env, Env.stPts, hst]
    have hEz : (W'.env p.channel).z = (w.env p.channel).z := by simp [Env.z, hSW, hSw]
    simp only [hSW, hSw, hEst, hEz, Bool.false_eq_true, ↓reduceIte, Bool.false_or, hE]
    omega

theorem chPerform_measure {w w' : World} (h : Reachable w) {i : Nat} (hs : w.next (.chPerform i) = some w') :
    w'.chMeasure + 1 ≤ w.chMeasure := by
  have h' : Reachable w' := .step h ⟨_, hs⟩
  simp only [World.next, Option.map_eq_some_iff] at hs
  obtain ⟨e, he, rfl⟩ := hs
  rw [effOut_eq]
  cases e with
  | readState t ch =>
    have h1 := effOut_measure he rfl
    have M := cm_of_reachable h
    have hmem : Effect.readState t ch ∈ w.chan.effects := List.mem_of_getElem? he
    have h2 := inIn_stateRead_measure (w := effOut w i) (t := t) (ch := ch)
      (fun cs hcs e hem haw => M.reads cs hcs t ch hmem e hem haw)
    show (inIn (effOut w i) (.stateRead t ((effOut w i).stState ch))).chMeasure + 1 ≤ w.chMeasure
    rw [h2]
    have : effCost w (.readState t ch) = 7 := rfl
    omega
  | send t req =>
    have h1 := effOut_measure he rfl
    simp only [World.chPerformEffect]
    have h2 := reqIn_measure (effOut w i) (t, req)
    simp only [reqIn] at h2
    rw [h2]
    have : effCost w (.send t req) = 5 + zeroP (w.env req.channel) req := rfl
    have h3 : (effOut w i).env = w.env := rfl
    simp only [reqC, h3] at *
    omega
  | commit t p => exact commit_measure h he h'
  | startTimer t m =>
    have h1 := effOut_measure he rfl
    simp only [World.chPerformEffect]
    have h2 := timerIn_measure (effOut w i) t
    simp only [timerIn] at h2
    rw [h2]
    have : effCost w (.startTimer t m) = Tc + 3 := rfl
    omega
  | resetsSettled =>
    have := effOut_measure he rfl
    simp only [World.chPerformEffect]
    have hc : ((effOut w i).feed (.channelResetsEnded none)).chMeasure = (effOut w i).chMeasure :=
      chMeasure_eq_of (feed_server _ _) (feed_store _ _) (feed_chan _ _).1
    rw [hc]
    simp [effCost, effC] at this
    omega

/-! ### The channel machine takes an input -/

theorem local_get {s : State Unit} {id : ChannelId} {r : Stepped Unit} (h : Local s id r) (x : ChannelId) (hx : x ≠ id) :
    r.state.get x = s.get x := by
  unfold State.get
  rw [← lookup_filter_ne' (id := id) hx, h.1, lookup_filter_ne' hx]

theorem effs_cost {w : World} {r : Stepped Unit} {s : State Unit} {id : ChannelId} (h : Local s id r) :
    (r.effects.toList.map (effCost w)).sum = (r.effects.toList.map (effC (w.env id))).sum := by
  congr 1; apply List.map_congr_left; intro e he
  unfold effCost
  cases hf : effFor e with
  | none => exact effC_indep hf _ _
  | some n =>
    have := h.2 e (by simpa using he) n hf
    cases e <;> simp [effFor, effChan] at hf ⊢ <;> subst hf <;> rw [this]

/-- The measure after the channel machine took an input for `id`: the rest of the measure as it was, and the stepped
channel's part (`pot`) in place of what it was. -/
theorem fed_split {w W1 : World} (hg : GoodChannels w.server) {cs : State Unit} {r : Stepped Unit} {id : ChannelId}
    (hcs : w.chan.core = some cs) (live : Live cs) (live' : Live r.state) (hW1 : W1.chan.core = some r.state)
    (hloc : Local cs id r) (hsv : W1.pairs = w.pairs) (hgW : GoodChannels W1.server) (hstp : ∀ n, W1.stPts n = w.stPts n)
    (henv : W1.env = w.env)
    (hfo : ∀ e ∈ cs.channels, e.1 ≠ id → ∀ ρ, e.2.running = some ρ → W1.facts e.1 ρ.token = w.facts e.1 ρ.token)
    {D : Nat} (hitems : itemsCost W1 + D = itemsCost w + (r.effects.toList.map (effC (w.env id))).sum) :
    W1.chMeasure + locC (w.env id) (w.facts id) (cs.get id) + cs.accountAsked.length + D =
      w.chMeasure + pot (w.env id) (W1.facts id) id r := by
  rw [measure_split hcs live hg.ids id, measure_split hW1 live' hgW.ids id, hsv]
  have hgap : (w.pairs.map fun q => q.2 - W1.stPts q.1) = w.pairs.map fun q => q.2 - w.stPts q.1 := by
    apply List.map_congr_left; intro q _; rw [hstp]
  have hbeh : ((w.pairs.filter (fun q => q.1 != id.id)).map fun q => behC (W1.env ⟨q.1⟩) (r.state.get ⟨q.1⟩)) =
      (w.pairs.filter (fun q => q.1 != id.id)).map fun q => behC (w.env ⟨q.1⟩) (cs.get ⟨q.1⟩) := by
    apply List.map_congr_left; intro q hq
    have : q.1 ≠ id.id := by simpa using (List.mem_filter.mp hq).2
    rw [henv, local_get hloc ⟨q.1⟩ (fun h => this (by rw [← h]))]
  have hent : ((r.state.channels.filter (·.1 != id)).map (entryCost W1)) =
      (cs.channels.filter (·.1 != id)).map (entryCost w) := by
    rw [hloc.1]
    apply List.map_congr_left; intro e he
    obtain ⟨hem, hne⟩ := List.mem_filter.mp he
    have hne : e.1 ≠ id := by simpa using hne
    unfold entryCost; rw [henv]
    exact entC_congr _ _ (fun ρ hρ => hfo e hem hne ρ hρ)
  rw [hgap, hbeh, hent]
  unfold pot
  rw [henv]
  omega

def watchOut (w : World) (i : Nat) : World := { w with chan := { w.chan with watches := w.chan.watches.eraseIdx i } }

/-- A view stops watching: one watch fewer, nothing else the measure counts moves. -/
theorem unwatch_measure {w w' : World} (h : Reachable w) {i : Nat} (hs : w.next (.unwatch i) = some w') :
    w'.chMeasure + 1 ≤ w.chMeasure := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  simp only [World.next, Option.map_eq_some_iff] at hs
  obtain ⟨c, hc, rfl⟩ := hs
  have hlen : (w.chan.watches.eraseIdx i).length + 1 = w.chan.watches.length := by
    rw [List.length_eraseIdx]; have := (List.getElem?_eq_some_iff.mp hc).1; split <;> omega
  show ((watchOut w i).chFeed (.unwatched ⟨c⟩)).chMeasure + 1 ≤ w.chMeasure
  cases hcs : w.chan.core with
  | none =>
    -- no channel machine: only the watch goes
    have : (watchOut w i).chFeed (.unwatched ⟨c⟩) = watchOut w i := by
      unfold World.chFeed; simp [watchOut, hcs]
    rw [this]
    have hf : ∀ n t, (watchOut w i).facts n t = w.facts n t := facts_congr rfl rfl rfl
    have hsc : serverCost (watchOut w i) = serverCost w := serverCost_congr rfl rfl rfl rfl
    have hcc : coreCost (watchOut w i) = coreCost w := coreCost_congr rfl hf rfl
    have hic : itemsCost (watchOut w i) + 1 = itemsCost w := by
      unfold itemsCost
      have h1 : effCost (watchOut w i) = effCost w := rfl
      have h2 : inCost (watchOut w i) = inCost w := rfl
      have h3 : (watchOut w i).env = w.env := rfl
      rw [h1, h2, h3]; simp only [watchOut]; omega
    unfold World.chMeasure; omega
  | some cs =>
    have live := L.live cs hcs
    have hpol : (cs.policy.kind == .mainApp) = true := by simp [M.policy cs hcs]
    have hr : cs.step (.unwatched ⟨c⟩) = cs.onUnwatched ⟨c⟩ := by simp [State.step, hpol]
    have live' : Live (cs.onUnwatched ⟨c⟩).state := by
      have := (liveR_step live (.unwatched ⟨c⟩) (fun _ _ h => by cases h)).1; rwa [hr] at this
    have hW : (watchOut w i).chFeed (.unwatched ⟨c⟩) = chFed (watchOut w i) (cs.onUnwatched ⟨c⟩) := by
      unfold World.chFeed chFed; simp [watchOut, hcs, hr]
    rw [hW]
    have hf : ∀ n t, (chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)).facts n t = w.facts n t := by
      intro n t
      refine facts_congr (w := w) (w' := chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)) rfl rfl ?_ n t
      show (w.chan.effects ++ (cs.onUnwatched ⟨c⟩).effects.toList).filter isCommitE = _
      simp [State.onUnwatched, Stepped.none]
    have hsplit := fed_split (W1 := chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)) (D := 1) hg hcs live live' rfl
      (local_onUnwatched cs ⟨c⟩) rfl hg (fun _ => rfl) rfl
      (fun e _ _ ρ _ => hf e.1 ρ.token)
      (by
        unfold itemsCost
        have h1 : effCost (chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)) = effCost w := rfl
        have h2 : inCost (chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)) = inCost w := rfl
        have h3 : (chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)).env = w.env := rfl
        rw [h1, h2, h3]
        simp [chFed, watchOut, State.onUnwatched, Stepped.none]
        omega)
    have hp := pot_onUnwatched (w.env ⟨c⟩) ((chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)).facts ⟨c⟩) cs ⟨c⟩
    have hl : locC (w.env ⟨c⟩) ((chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)).facts ⟨c⟩) (cs.get ⟨c⟩) =
        locC (w.env ⟨c⟩) (w.facts ⟨c⟩) (cs.get ⟨c⟩) := by
      have : (chFed (watchOut w i) (cs.onUnwatched ⟨c⟩)).facts ⟨c⟩ = w.facts ⟨c⟩ := funext (hf ⟨c⟩)
      rw [this]
    omega

/-! ### Fed worlds -/

theorem itemsCost_fed (W0 : World) (r : Stepped Unit) {s : State Unit} {id : ChannelId} (hl : Local s id r) :
    itemsCost (chFed W0 r) = itemsCost W0 + (r.effects.toList.map (effC (W0.env id))).sum := by
  unfold itemsCost
  have h1 : effCost (chFed W0 r) = effCost W0 := rfl
  have h2 : inCost (chFed W0 r) = inCost W0 := rfl
  have h3 : (chFed W0 r).env = W0.env := rfl
  rw [h1, h2, h3]
  simp only [chFed, List.map_append, List.sum_append]
  rw [effs_cost hl]
  omega

/-- Facts of a token older than the step's: the new effects carry newer tokens. -/
theorem facts_fed (W0 : World) (r : Stepped Unit) {N : Nat}
    (hfr : ∀ e ∈ r.effects, ∀ t', e.token? = some t' → N ≤ t'.n) (n : ChannelId) {τ : Token} (hτ : τ.n < N) :
    (chFed W0 r).facts n τ = W0.facts n τ := by
  simp only [World.facts, Facts.mk.injEq]
  refine ⟨rfl, ?_, rfl⟩
  apply Bool.eq_iff_iff.mpr
  rw [commitStale_iff, commitStale_iff]
  have hs : (chFed W0 r).stState n = W0.stState n := rfl
  rw [hs]
  constructor
  · rintro (⟨p, hp, hne⟩ | ⟨f, hf⟩)
    · simp only [chFed, List.mem_append] at hp
      rcases hp with hp | hp
      · exact .inl ⟨p, hp, hne⟩
      · have := hfr _ (by simpa using hp) τ rfl; omega
    · exact .inr ⟨f, hf⟩
  · rintro (⟨p, hp, hne⟩ | ⟨f, hf⟩)
    · exact .inl ⟨p, by simp [chFed, hp], hne⟩
    · exact .inr ⟨f, hf⟩

/-- A token no item on its way carries: nothing stale was read for it. -/
theorem rs_new {W : World} {τ : Token} (hl : ∀ x ∈ W.chan.inbox, ∀ k, x.item? ≠ some (τ, k)) (n : ChannelId) :
    (W.facts n τ).rs = false := by
  simp only [World.facts]
  apply Bool.eq_false_iff.mpr; intro hc
  obtain ⟨st, hx, -⟩ := (readStale_iff _ _ _).mp hc
  exact hl _ hx .read rfl

theorem ca_new {W : World} {τ : Token} (hl : ∀ x ∈ W.chan.inbox, ∀ k, x.item? ≠ some (τ, k)) (n : ChannelId) :
    (W.facts n τ).ca = false := by
  simp only [World.facts]
  apply Bool.eq_false_iff.mpr; intro hc
  exact hl _ ((commitApplied_iff _ _).mp hc) .commit rfl

/-- The inbox's items carry tokens older than the core's counter. -/
theorem inbox_lt {w : World} (L : CL w) {cs : State Unit} (hcs : w.chan.core = some cs) :
    ∀ x ∈ w.chan.inbox, ∀ k, x.item? ≠ some (cs.token, k) := by
  intro x hx k hk
  have hm : (cs.token, k) ∈ w.chItems := by
    simp only [World.chItems, List.mem_append]
    exact .inl (.inr (List.mem_filterMap.mpr ⟨x, hx, hk⟩))
  have := L.lt cs hcs _ hm
  simp [State.token] at this

theorem chFeed_fed {w : World} {cs : State Unit} (hcs : w.chan.core = some cs) (i : Input Unit) :
    w.chFeed i = chFed w (cs.step i) := by
  unfold World.chFeed chFed; rw [hcs]

theorem locC_idle_facts (E : Env) (F G : Token → Facts) (c : Channel Unit) (hi : c.running = none) :
    locC E F c = locC E G c := by
  simp [locC, entC, hi]

/-- A chat opened on a channel that is behind: its poll. -/
theorem openChannel_measure {w w' : World} (h : Reachable w) {n : Nat} (hs : w.next (.openChannel n) = some w') :
    w'.chMeasure + 1 ≤ w.chMeasure := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  simp only [World.next] at hs
  split at hs
  · rename_i hb
    cases hs
    cases hcs : w.chan.core with
    | none => simp [World.channelBehind, hcs] at hb
    | some cs =>
      have hb2 : w.channelBehind n = true := by simp only [Bool.and_eq_true] at hb; exact hb.2
      have live := L.live cs hcs
      have hbe := behind_eq hcs n
      rw [hb2] at hbe; simp only [↓reduceIte] at hbe
      have hb' := hb2
      simp only [World.channelBehind, hcs, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hb'
      obtain ⟨⟨⟨⟨⟨⟨_, _⟩, hidle⟩, hp⟩, hr⟩, hh⟩, _⟩ := hb'
      have hi : (cs.get ⟨n⟩).running = none := by simpa [Channel.idle] using hidle
      have hpol : (cs.policy.kind == .mainApp) = true := by simp [M.policy cs hcs]
      have hstep : cs.step (.opened ⟨n⟩) = cs.onOpened ⟨n⟩ := by simp [State.step, hpol]
      have live' : Live (cs.onOpened ⟨n⟩).state := by
        have := (liveR_step live (.opened ⟨n⟩) (fun _ _ h => by cases h)).1; rwa [hstep] at this
      rw [chFeed_fed hcs, hstep]
      have hfr0 := (fresh_step cs (.opened ⟨n⟩)).2
      rw [hstep] at hfr0
      have hfr : ∀ e ∈ (cs.onOpened ⟨n⟩).effects, ∀ t', e.token? = some t' → cs.nextToken ≤ t'.n :=
        fun e he t' ht => (hfr0 e he t' ht).1
      have hloc := local_onOpened cs ⟨n⟩
      have hsplit := fed_split (W1 := chFed w (cs.onOpened ⟨n⟩)) (D := 0) hg hcs live live' rfl hloc rfl hg
        (fun _ => rfl) rfl
        (fun e he _ ρ hρ => facts_fed w _ hfr e.1 (live.lt e he ρ.token (by simp [Channel.awaits, hρ])))
        (by rw [itemsCost_fed w _ hloc]; rfl)
      have hpot := pot_onOpened (w.env ⟨n⟩) ((chFed w (cs.onOpened ⟨n⟩)).facts ⟨n⟩) cs ⟨n⟩ (cs.get ⟨n⟩) rfl hi
        (calm_get live ⟨n⟩).reach (by simpa using hp) (by simpa using hr) (by simpa using hh) hbe.symm
        (rs_new (W := chFed w (cs.onOpened ⟨n⟩)) (inbox_lt L hcs) ⟨n⟩)
      rw [locC_idle_facts _ _ (w.facts ⟨n⟩) _ hi] at hpot
      omega
  · cases hs

/-! ### Delivering the inbox's input -/

theorem mem_eraseIdx_of_ne {α : Type} {l : List α} {i : Nat} {x y : α} (h : l[i]? = some x) (hy : y ∈ l) (hne : y ≠ x) :
    y ∈ l.eraseIdx i := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2]; rw [h1] at hy
  rcases List.mem_append.mp hy with hy | hy
  · exact List.mem_append_left _ hy
  · rcases List.mem_cons.mp hy with hy | hy
    · exact absurd hy hne
    · exact List.mem_append_right _ hy

theorem mem_of_mem_eraseIdx' {α : Type} {l : List α} {i : Nat} {y : α} (hy : y ∈ l.eraseIdx i) : y ∈ l :=
  List.mem_of_mem_eraseIdx hy

theorem inbox_tok_unique {w : World} (M : CM w) {i : Nat} {x : Input Unit} (h : w.chan.inbox[i]? = some x)
    {t : Token} {k : Channels.Cls} (hk : x.item? = some (t, k)) :
    (∀ x' ∈ w.chan.inbox.eraseIdx i, ∀ k', x'.item? ≠ some (t, k')) ∧
      ∀ e ∈ w.chan.effects, ∀ k', e.item? ≠ some (t, k') := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  have hT : w.chItems.map (·.1) = ((w.chan.effects.filterMap Effect.item?).map (·.1) ++
      ((w.chan.requests.map (fun r => (r.1, Channels.Cls.req r.2))).map (·.1) ++ (l1.filterMap Input.item?).map (·.1))) ++
      t :: ((l2.filterMap Input.item?).map (·.1) ++ (w.chan.timers.map (fun t => (t, Channels.Cls.timer))).map (·.1)) := by
    simp [World.chItems, h1, List.filterMap_append, List.filterMap_cons, hk, List.map_append, List.append_assoc]
  have hn := nodup_mid (hT ▸ M.tok)
  refine ⟨fun x' hx' k' hk' => ?_, fun e he k' hk' => ?_⟩
  · rw [h2] at hx'
    rcases List.mem_append.mp hx' with hx' | hx'
    · exact hn.1 (List.mem_append_right _ (List.mem_append_right _
        (List.mem_map.mpr ⟨(t, k'), List.mem_filterMap.mpr ⟨x', hx', hk'⟩, rfl⟩)))
    · exact hn.2 (List.mem_append_left _ (List.mem_map.mpr ⟨(t, k'), List.mem_filterMap.mpr ⟨x', hx', hk'⟩, rfl⟩))
  · exact hn.1 (List.mem_append_left _ (List.mem_map.mpr ⟨(t, k'), List.mem_filterMap.mpr ⟨e, he, hk'⟩, rfl⟩))

/-- Taking an input out of the inbox keeps the facts of every other token. -/
theorem facts_inboxOut {w : World} {i : Nat} {x : Input Unit} (h : w.chan.inbox[i]? = some x) {τ : Token}
    (hx : ∀ k, x.item? ≠ some (τ, k)) (n : ChannelId) : (inboxOut w i).facts n τ = w.facts n τ := by
  have hs : (inboxOut w i).stState n = w.stState n := rfl
  have hin : ∀ y, (∃ k, y.item? = some (τ, k)) → (y ∈ (inboxOut w i).chan.inbox ↔ y ∈ w.chan.inbox) := by
    intro y ⟨k, hk⟩
    constructor
    · exact mem_of_mem_eraseIdx'
    · intro hy; exact mem_eraseIdx_of_ne h hy (fun he => hx k (he ▸ hk))
  simp only [World.facts, Facts.mk.injEq]
  refine ⟨?_, ?_, ?_⟩
  · apply Bool.eq_iff_iff.mpr; rw [readStale_iff, readStale_iff, hs]
    exact ⟨fun ⟨st, h1, h2⟩ => ⟨st, (hin _ ⟨_, rfl⟩).mp h1, h2⟩, fun ⟨st, h1, h2⟩ => ⟨st, (hin _ ⟨_, rfl⟩).mpr h1, h2⟩⟩
  · apply Bool.eq_iff_iff.mpr; rw [commitStale_iff, commitStale_iff, hs]
    have he : (inboxOut w i).chan.effects = w.chan.effects := rfl
    rw [he]
    exact ⟨fun hh => hh.imp id (fun ⟨f, hf⟩ => ⟨f, (hin _ ⟨_, rfl⟩).mp hf⟩),
      fun hh => hh.imp id (fun ⟨f, hf⟩ => ⟨f, (hin _ ⟨_, rfl⟩).mpr hf⟩)⟩
  · apply Bool.eq_iff_iff.mpr; rw [commitApplied_iff, commitApplied_iff]
    exact hin _ ⟨_, rfl⟩

theorem filterMap_eq_of_nodup {α β : Type} {f : α → Option β} {l : List α} (hn : (l.filterMap f).Nodup) {a b : α}
    (ha : a ∈ l) (hb : b ∈ l) {v : β} (hfa : f a = some v) (hfb : f b = some v) : a = b := by
  induction l with
  | nil => cases ha
  | cons y rest ih =>
    cases hy : f y with
    | none =>
      rw [List.filterMap_cons, hy] at hn
      rcases List.mem_cons.mp ha with rfl | ha
      · rw [hfa] at hy; cases hy
      rcases List.mem_cons.mp hb with rfl | hb
      · rw [hfb] at hy; cases hy
      exact ih hn ha hb
    | some u =>
      rw [List.filterMap_cons, hy, List.nodup_cons] at hn
      rcases List.mem_cons.mp ha with rfl | ha'
      · rcases List.mem_cons.mp hb with rfl | hb'
        · rfl
        · rw [hfa] at hy; cases hy; exact absurd (List.mem_filterMap.mpr ⟨b, hb', hfb⟩) hn.1
      · rcases List.mem_cons.mp hb with rfl | hb'
        · rw [hfb] at hy; cases hy; exact absurd (List.mem_filterMap.mpr ⟨a, ha', hfa⟩) hn.1
        · exact ih hn.2 ha' hb'

theorem itemsCost_inboxOut {w : World} {i : Nat} {x : Input Unit} (h : w.chan.inbox[i]? = some x) :
    itemsCost (inboxOut w i) + inCost w x = itemsCost w := by
  unfold itemsCost
  have h1 : effCost (inboxOut w i) = effCost w := rfl
  have h2 : inCost (inboxOut w i) = inCost w := rfl
  have h3 : (inboxOut w i).env = w.env := rfl
  rw [h1, h2, h3]
  have := sum_eraseIdx h (inCost w)
  simp only [inboxOut]
  omega

/-- The measure after the channel machine took the inbox's input for `id`. -/
theorem deliver_split {w : World} (L : CL w) (M : CM w) (hg : GoodChannels w.server) {cs : State Unit}
    (hcs : w.chan.core = some cs) {i : Nat} {x : Input Unit} (hx : w.chan.inbox[i]? = some x) {t : Token}
    {k : Channels.Cls} (hk : x.item? = some (t, k)) {id : ChannelId} (hloc : Local cs id (cs.step x))
    (live' : Live (cs.step x).state)
    (hothers : ∀ e ∈ cs.channels, e.1 ≠ id → ∀ ρ, e.2.running = some ρ → ρ.token ≠ t) :
    (chFed (inboxOut w i) (cs.step x)).chMeasure + locC (w.env id) (w.facts id) (cs.get id) + cs.accountAsked.length +
        inCost w x = w.chMeasure + pot (w.env id) ((chFed (inboxOut w i) (cs.step x)).facts id) id (cs.step x) := by
  have live := L.live cs hcs
  have hfr : ∀ e ∈ (cs.step x).effects, ∀ t', e.token? = some t' → cs.nextToken ≤ t'.n :=
    fun e he t' ht => ((fresh_step cs x).2 e he t' ht).1
  refine fed_split (W1 := chFed (inboxOut w i) (cs.step x)) hg hcs live live' rfl hloc rfl hg (fun _ => rfl) rfl ?_ ?_
  · intro e he hne ρ hρ
    have hlt := live.lt e he ρ.token (by simp [Channel.awaits, hρ])
    rw [facts_fed _ _ hfr e.1 hlt]
    exact facts_inboxOut hx (fun k' hk' => hothers e he hne ρ hρ (by rw [hk] at hk'; cases hk'; rfl)) e.1
  · rw [itemsCost_fed _ _ hloc]
    have := itemsCost_inboxOut hx
    have h3 : (inboxOut w i).env = w.env := rfl
    rw [h3]; omega

theorem locC_busy (E : Env) (F : Token → Facts) (c : Channel Unit) {ρ : Running} (h : c.running = some ρ) :
    locC E F c = flagC E c + runC E F ρ := by
  simp [locC, entC, behC, Channel.idle, h]

theorem pot_none (E : Env) (F : Token → Facts) (s : State Unit) (id : ChannelId) :
    pot E F id (Stepped.none s) = locC E F (s.get id) + s.accountAsked.length := by
  simp [pot, Stepped.none]

theorem inCost_pos {w : World} {x : Input Unit} {t : Token} {k : Channels.Cls} (hk : x.item? = some (t, k)) :
    1 ≤ inCost w x := by
  cases x <;> simp [Input.item?] at hk <;> simp [inCost, inC, Tc] <;> omega

theorem pos_env {w : World} (P : StorePos w) (id : ChannelId) :
    0 < (w.env id).S → ∀ x, (w.env id).st = some x → 1 ≤ x.pts := by
  intro hS x hx
  simp only [World.env, World.sPts] at hS
  cases hc : w.server.channel? id.id with
  | none => simp [Server.channelPts?, hc] at hS
  | some c =>
    have hcm : c ∈ w.server.channels := List.mem_of_find?_eq_some hc
    have hcid : c.id = id.id := by simpa using List.find?_some hc
    exact P c hcm x (by rw [hcid]; exact hx)

/-- The commit a step makes with its fresh token is the only thing on its way for that token. -/
theorem cs_new {W0 : World} {cs : State Unit} {r : Stepped Unit} (hr : FreshS cs r)
    (hE : ∀ e ∈ W0.chan.effects, ∀ k, e.item? ≠ some (cs.token, k))
    (hI : ∀ x ∈ W0.chan.inbox, ∀ k, x.item? ≠ some (cs.token, k)) (n : ChannelId) (p : WritePlan Unit)
    (hp : Effect.commit cs.token p ∈ r.effects) :
    ((chFed W0 r).facts n cs.token).cs = (p.guard != (chFed W0 r).stState n) := by
  simp only [World.facts]
  apply Bool.eq_iff_iff.mpr; rw [commitStale_iff]
  constructor
  · rintro (⟨p', hp', hne⟩ | ⟨f, hf⟩)
    · simp only [chFed, List.mem_append] at hp'
      rcases hp' with hp' | hp'
      · exact absurd rfl (hE _ hp' .commit)
      · have hn : (r.effects.toList.filterMap fun (e : Effect Unit) => e.token?.map (·.n)).Nodup :=
          hr.2.imp (fun h => Nat.ne_of_lt h)
        have h1 : Effect.commit cs.token p' ∈ r.effects.toList := by simpa using hp'
        have h2 : Effect.commit cs.token p ∈ r.effects.toList := by simpa using hp
        have := filterMap_eq_of_nodup (f := fun (e : Effect Unit) => e.token?.map (·.n)) (v := cs.token.n) hn h1 h2
          rfl rfl
        cases this; simpa using hne
    · exact absurd rfl (hI _ hf .commit)
  · intro hne; exact .inl ⟨p, by simp [chFed, hp], by simpa using hne⟩

theorem inbox_only {w : World} {i : Nat} {x : Input Unit} (hx : w.chan.inbox[i]? = some x) {t : Token}
    (huI : ∀ x' ∈ w.chan.inbox.eraseIdx i, ∀ k', x'.item? ≠ some (t, k')) {y : Input Unit} (hy : y ∈ w.chan.inbox)
    {k : Channels.Cls} (hk : y.item? = some (t, k)) : y = x := by
  apply Classical.byContradiction; intro hne
  exact huI y (mem_eraseIdx_of_ne hx hy hne) k hk

theorem watchers_zero {w : World} (M : CM w) {cs : State Unit} (hcs : w.chan.core = some cs)
    (hwat : w.chan.watches = []) (id : ChannelId) : (cs.get id).watchers = 0 := by
  have := M.watch cs hcs id; rw [hwat] at this; simpa using this

theorem reqOk_of {w : World} (cinv : ChInv w) {cs : State Unit} (hcs : w.chan.core = some cs)
    {e : ChannelId × Channel Unit} (he : e ∈ cs.channels) {t : Token} {req : Request} {b : Option Channels.ChannelState}
    {f : Nat} (hr : e.2.running = some (.request t req b f) ∨ e.2.running = some (.retry t req b f)) :
    ReqOk e.1 req b :=
  (cinv.core cs hcs e he).run t req b f hr

/-- The channel machine takes the inbox's input. -/
theorem chDeliver_measure {w w' : World} (h : Reachable w) (hwat : w.chan.watches = []) {i : Nat}
    (hs : w.next (.chDeliver i) = some w') : w'.chMeasure + 1 ≤ w.chMeasure := by
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have cinv := chInv_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  simp only [World.next] at hs
  split at hs
  · rename_i hsome
    simp only [Option.map_eq_some_iff] at hs
    obtain ⟨x, hx, rfl⟩ := hs
    obtain ⟨cs, hcs⟩ := Option.isSome_iff_exists.mp hsome
    have live := L.live cs hcs
    have hxm : x ∈ w.chan.inbox := List.mem_of_getElem? hx
    show ((inboxOut w i).chFeed x).chMeasure + 1 ≤ w.chMeasure
    rw [chFeed_fed (w := inboxOut w i) hcs]
    obtain ⟨⟨t, k⟩, hk⟩ := Option.isSome_iff_exists.mp (M.inboxItems x hxm)
    obtain ⟨huI, huE⟩ := inbox_tok_unique M hx hk
    have live' : Live (cs.step x).state :=
      (liveR_step live x (fun g src hp => absurd hp (cinv.plain x hxm g src))).1
    have hin1 : ∀ y ∈ (chFed (inboxOut w i) (cs.step x)).chan.inbox, ∀ k', y.item? ≠ some (cs.token, k') :=
      fun y hy k' => inbox_lt L hcs y (mem_of_mem_eraseIdx' hy) k'
    have hrs := rs_new hin1
    have hca := ca_new hin1
    have hfr : ∀ e ∈ (cs.step x).effects, ∀ t', e.token? = some t' → cs.nextToken ≤ t'.n :=
      fun e he t' ht => ((fresh_step cs x).2 e he t' ht).1
    -- the facts of a running token other than the input's
    have hF : ∀ (n : ChannelId) (τ : Token), τ ≠ t → τ.n < cs.nextToken →
        (chFed (inboxOut w i) (cs.step x)).facts n τ = w.facts n τ := by
      intro n τ hτ hlt
      rw [facts_fed _ _ hfr n hlt]
      exact facts_inboxOut hx (fun k' hk' => hτ (by rw [hk] at hk'; cases hk'; rfl)) n
    have hpos := inCost_pos (w := w) hk
    cases haw : cs.awaiting t with
    | none =>
      have hoth : ∀ e ∈ cs.channels, ∀ ρ, e.2.running = some ρ → ρ.token ≠ t := by
        intro e he ρ hρ hτ
        have : e.2.awaits t = true := by simp [Channel.awaits, hρ, hτ]
        unfold State.awaiting at haw
        exact absurd this (by simpa using List.find?_eq_none.mp haw e he)
      have hr : cs.step x = Stepped.none cs := by
        cases x <;> simp [Input.item?] at hk <;> obtain ⟨rfl, -⟩ := hk <;> simp [State.step, haw]
      have hloc : Local cs ⟨0⟩ (cs.step x) := by rw [hr]; exact local_none cs _
      have hsplit := deliver_split L M hg hcs hx hk hloc live' (fun e he _ ρ hρ => hoth e he ρ hρ)
      have hpot : pot (w.env ⟨0⟩) ((chFed (inboxOut w i) (cs.step x)).facts ⟨0⟩) ⟨0⟩ (cs.step x) =
          locC (w.env ⟨0⟩) (w.facts ⟨0⟩) (cs.get ⟨0⟩) + cs.accountAsked.length := by
        have hF' := hF
        rw [hr] at hF' ⊢
        rw [pot_none]
        congr 1
        unfold locC; congr 1
        apply entC_congr; intro ρ hρ
        have hm := mem_of_get_running hρ
        exact hF' _ _ (hoth _ hm ρ hρ) (live.lt _ hm ρ.token (by simp [Channel.awaits, hρ]))
      omega
    | some ic =>
      obtain ⟨id, c⟩ := ic
      obtain ⟨hmem, haws⟩ := awaiting_mem haw
      have hgc : cs.get id = c := get_of_mem live hmem
      have hitem : (t, k) ∈ w.chItems := by
        simp only [World.chItems, List.mem_append]
        exact .inl (.inr (List.mem_filterMap.mpr ⟨x, hxm, hk⟩))
      have hmatch := L.kinds cs hcs (t, k) hitem (id, c) hmem haws
      have hoth : ∀ e ∈ cs.channels, e.1 ≠ id → ∀ ρ, e.2.running = some ρ → ρ.token ≠ t := by
        intro e he hne ρ hρ hτ
        exact hne (live.uniq e he (id, c) hmem t (by simp [Channel.awaits, hρ, hτ]) haws)
      have hreach : c.reachable = true := hgc ▸ (calm_get live id).reach
      have hw : c.watchers = 0 := hgc ▸ watchers_zero M hcs hwat id
      have hk0 := hk
      have hE0 : ∀ e ∈ (inboxOut w i).chan.effects, ∀ k', e.item? ≠ some (cs.token, k') := by
        intro e he k' hk'
        have hm : (cs.token, k') ∈ w.chItems := by
          simp only [World.chItems, List.mem_append]
          exact .inl (.inl (.inl (List.mem_filterMap.mpr ⟨e, he, hk'⟩)))
        have := L.lt cs hcs _ hm; simp [State.token] at this
      have hI0 : ∀ y ∈ (inboxOut w i).chan.inbox, ∀ k', y.item? ≠ some (cs.token, k') :=
        fun y hy k' => inbox_lt L hcs y (mem_of_mem_eraseIdx' hy) k'
      have hst1 : ∀ n, (chFed (inboxOut w i) (cs.step x)).stState n = (w.env n).st := fun _ => rfl
      cases x with
      | stateRead t' st =>
        simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hk
        obtain ⟨rfl, rfl⟩ := hk
        rcases hmatch with ⟨ρ, hρ, hτ, hcl⟩ | ⟨_, hcl⟩
        · cases ρ with
          | read tk reset =>
            simp only [Running.token] at hτ; subst hτ
            have hr : cs.step (.stateRead tk st) = cs.onStateRead id c reset st := by simp [State.step, haw, show c.running = _ from hρ]
            have hloc : Local cs id (cs.step (.stateRead tk st)) := by rw [hr]; exact local_onStateRead ..
            have hsplit := deliver_split L M hg hcs hx hk0 hloc live' hoth
            have hG : (w.facts id tk).rs = (st != (w.env id).st) := by
              simp only [World.facts]
              apply Bool.eq_iff_iff.mpr; rw [readStale_iff]
              constructor
              · rintro ⟨st', hm, hne⟩
                have := inbox_only hx huI hm (k := .read) rfl
                cases this; simpa [World.env] using hne
              · intro hne; exact ⟨st, hxm, by simpa [World.env] using hne⟩
            have hcore := pot_onStateRead (w.env id) ((chFed (inboxOut w i) (cs.step (.stateRead tk st))).facts id)
              cs id c reset st tk (w.facts id) hG (pos_env (storePos_of_reachable h) id)
            rw [← hr] at hcore
            rw [hgc, locC_busy _ _ c hρ] at hsplit
            have : inCost w (.stateRead tk st) = 6 := rfl
            omega
          | _ => simp [Running.cls] at hcl
        · simp at hcl
      | answered t' req' a =>
        simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hk
        obtain ⟨rfl, rfl⟩ := hk
        rcases hmatch with ⟨ρ, hρ, hτ, hcl⟩ | ⟨_, hcl⟩
        · cases ρ with
          | request tk req basis f =>
            simp only [Running.token] at hτ; subst hτ
            simp only [Running.cls, Cls.req.injEq] at hcl; subst hcl
            have hr : cs.step (.answered tk req a) = cs.onAnswer id c req basis f a := by simp [State.step, haw, show c.running = _ from hρ]
            have hloc : Local cs id (cs.step (.answered tk req a)) := by rw [hr]; exact local_onAnswer ..
            have hsplit := deliver_split L M hg hcs hx hk0 hloc live' hoth
            have hreq : ReqOk id req basis := reqOk_of cinv hcs hmem (.inl hρ)
            have hch : req.channel = id := ReqOk.channel hreq
            have hfs := freshS_step cs (.answered tk req a)
            rw [hr] at hfs
            have hcore := pot_onAnswer (w.env id) ((chFed (inboxOut w i) (cs.step (.answered tk req a))).facts id)
              cs id c req basis f a hreach hw (rs_new hin1 id) (ca_new hin1 id)
              (fun p hp => by
                have := cs_new (W0 := inboxOut w i) (r := cs.step (.answered tk req a)) (by rw [hr]; exact hfs)
                  hE0 hI0 id p (by rw [hr]; exact hp)
                rw [this, hst1])
              hreq
            rw [← hr] at hcore
            rw [hgc, locC_busy _ _ c hρ] at hsplit
            have : inCost w (.answered tk req a) = 3 + chAnsExtra (w.env id) req a := by
              simp [inCost, inC, inChan, hch]
            simp only [runC] at hsplit
            omega
          | _ => simp [Running.cls] at hcl
        · simp at hcl
      | committed t' res =>
        simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hk
        obtain ⟨rfl, rfl⟩ := hk
        rcases hmatch with ⟨ρ, hρ, hτ, hcl⟩ | ⟨_, hcl⟩
        · cases ρ with
          | commit tk planned after =>
            simp only [Running.token] at hτ; subst hτ
            have hr : cs.step (.committed tk res) = cs.onCommitted id c planned after res := by
              simp [State.step, haw, show c.running = _ from hρ]
            have hloc : Local cs id (cs.step (.committed tk res)) := by rw [hr]; exact local_onCommitted ..
            have hsplit := deliver_split L M hg hcs hx hk0 hloc live' hoth
            have hca : (w.facts id tk).ca = res.applied? := by
              simp only [World.facts]
              apply Bool.eq_iff_iff.mpr; rw [commitApplied_iff]
              constructor
              · intro hm; have := inbox_only hx huI hm (k := .commit) rfl; cases this; rfl
              · intro ha; cases res with
                | applied => exact hxm
                | rejected f => simp [CommitResult.applied?] at ha
            have hcs' : (w.facts id tk).cs = !res.applied? := by
              simp only [World.facts]
              apply Bool.eq_iff_iff.mpr; rw [commitStale_iff]
              constructor
              · rintro (⟨p, hp, -⟩ | ⟨f, hm⟩)
                · exact absurd rfl (huE _ hp .commit)
                · have := inbox_only hx huI hm (k := .commit) rfl; cases this; rfl
              · intro ha; cases res with
                | applied => simp [CommitResult.applied?] at ha
                | rejected f => exact .inr ⟨f, hxm⟩
            have hcore := pot_onCommitted (w.env id) ((chFed (inboxOut w i) (cs.step (.committed tk res))).facts id)
              (w.facts id) cs id c tk planned after res hreach hw (rs_new hin1 id) hca hcs'
            rw [← hr] at hcore
            rw [hgc, locC_busy _ _ c hρ] at hsplit
            have : inCost w (.committed tk res) = 1 := rfl
            omega
          | _ => simp [Running.cls] at hcl
        · simp at hcl
      | timerFired t' =>
        simp only [Input.item?, Option.some.injEq, Prod.mk.injEq] at hk
        obtain ⟨rfl, rfl⟩ := hk
        have hr : cs.step (.timerFired t') = cs.onTimerFired id c t' := by simp [State.step, haw]
        have hretry : ∀ token req b f, c.running = some (.retry token req b f) → req.channel = id :=
          fun token req b f h => ReqOk.channel (reqOk_of cinv hcs hmem (.inr h))
        have hloc : Local cs id (cs.step (.timerFired t')) := by rw [hr]; exact local_onTimerFired _ _ _ _ hretry
        have hsplit := deliver_split L M hg hcs hx hk0 hloc live' hoth
        have hcore := pot_onTimerFired (w.env id) ((chFed (inboxOut w i) (cs.step (.timerFired t'))).facts id)
          cs id c t' hgc hreach hw (rs_new hin1 id)
        rw [← hr] at hcore
        -- the entry's cost reads the same facts, but for a consumed retry, whose cost reads none
        have hl : locC (w.env id) ((chFed (inboxOut w i) (cs.step (.timerFired t'))).facts id) c =
            locC (w.env id) (w.facts id) c := by
          cases hρ : c.running with
          | none => exact locC_idle_facts _ _ _ _ hρ
          | some ρ =>
            rw [locC_busy _ _ c hρ, locC_busy _ _ c hρ]
            by_cases hτ : ρ.token = t'
            · rcases hmatch with ⟨ρ', hρ', hτ', hcl⟩ | ⟨hv, _⟩
              · rw [hρ] at hρ'; cases hρ'
                cases ρ with
                | retry => rfl
                | _ => simp [Running.cls] at hcl
              · exact absurd (hτ ▸ hv) (live.own (id, c) hmem ρ hρ)
            · have hfe := hF id ρ.token hτ (live.lt (id, c) hmem ρ.token (by simp [Channel.awaits, hρ]))
              cases ρ <;> simp only [runC, Running.token] at hfe ⊢ <;> rw [hfe]
        rw [hgc] at hsplit
        have : inCost w (.timerFired t') = Tc + 1 := rfl
        omega
      | _ => simp [Input.item?] at hk
  · cases hs

/-- The channel machine takes a pushed update. -/
theorem chDeliverPush_measure {w w' : World} (h : Reachable w) (hwat : w.chan.watches = []) {i : Nat}
    (hs : w.next (.chDeliverPush i) = some w') : w'.chMeasure + 1 ≤ w.chMeasure := by
  have h' : Reachable w' := .step h ⟨_, hs⟩
  have L := cl_of_reachable h
  have M := cm_of_reachable h
  have hg := good_of_inv (inv_of_reachable h)
  have hgW := good_of_inv (inv_of_reachable h')
  simp only [World.next] at hs
  split at hs
  · rename_i hsome
    simp only [Option.map_eq_some_iff] at hs
    obtain ⟨⟨c, e⟩, hpu, hw'⟩ := hs
    obtain ⟨cs, hcs⟩ := Option.isSome_iff_exists.mp hsome
    have live := L.live cs hcs
    have hP : PtsKeep w.server (pushOut w i c e.pts).server := pts_noteDelivered _ _ _
    have hW : w' = chFed (pushOut w i c e.pts) (cs.step (.pushed (.updates ⟨c⟩ (w.store.channels.state c) true
        #[e.update]) ())) := by
      rw [← hw']; exact chFeed_fed (w := pushOut w i c e.pts) hcs _
    subst hW
    have hstep : cs.step (.pushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ()) =
        cs.onPushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) () := rfl
    rw [hstep] at hgW h' ⊢
    have live' : Live (cs.onPushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ()).state := by
      have := (liveR_step live (.pushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ())
        (fun g src hp => by cases hp; rfl)).1
      rwa [hstep] at this
    have hfr : ∀ e' ∈ (cs.onPushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ()).effects, ∀ t',
        e'.token? = some t' → cs.nextToken ≤ t'.n := fun e' he' t' ht => by
      have := ((fresh_step cs (.pushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ())).2 e'
        (by rw [hstep]; exact he') t' ht).1
      exact this
    have hloc := local_onPushed cs (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ()
    have henv0 : (pushOut w i c e.pts).env = w.env := env_congr hP rfl rfl
    have hf0 : ∀ n t, (pushOut w i c e.pts).facts n t = w.facts n t := facts_congr rfl rfl rfl
    have hsplit := fed_split (W1 := chFed (pushOut w i c e.pts)
        (cs.onPushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ()))
      (D := pushC (w.env ⟨c⟩)) hg hcs live live' rfl hloc hP hgW (fun _ => rfl) henv0
      (fun e' he' _ ρ hρ => by
        rw [facts_fed _ _ hfr e'.1 (live.lt e' he' ρ.token (by simp [Channel.awaits, hρ])), hf0])
      (by
        rw [itemsCost_fed _ _ hloc, henv0]
        have : itemsCost (pushOut w i c e.pts) + pushC (w.env ⟨c⟩) = itemsCost w := by
          unfold itemsCost
          have h1 : effCost (pushOut w i c e.pts) = effCost w := by unfold effCost; rw [henv0]
          have h2 : inCost (pushOut w i c e.pts) = inCost w := by unfold inCost; rw [henv0]
          rw [h1, h2, henv0]
          have := sum_eraseIdx hpu (fun p => pushC (w.env ⟨p.1⟩))
          simp only [pushOut] at this ⊢
          omega
        simp only [ChannelGroup.channel] at *
        omega)
    have hcore := pot_onPushed (w.env ⟨c⟩) ((chFed (pushOut w i c e.pts)
        (cs.onPushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ())).facts ⟨c⟩) cs ⟨c⟩
      (w.store.channels.state c) #[e.update] () (watchers_zero M hcs hwat ⟨c⟩)
      (rs_new (fun y hy k => inbox_lt L hcs y hy k) ⟨c⟩)
    have hl : locC (w.env ⟨c⟩) ((chFed (pushOut w i c e.pts)
        (cs.onPushed (.updates ⟨c⟩ (w.store.channels.state c) true #[e.update]) ())).facts ⟨c⟩) (cs.get ⟨c⟩) =
        locC (w.env ⟨c⟩) (w.facts ⟨c⟩) (cs.get ⟨c⟩) := by
      unfold locC; congr 1
      apply entC_congr; intro ρ hρ
      have hm := mem_of_get_running hρ
      rw [facts_fed _ _ hfr _ (live.lt _ hm ρ.token (by simp [Channel.awaits, hρ])), hf0]
    simp only [ChannelGroup.channel] at hsplit
    omega
  · cases hs

end Proofs

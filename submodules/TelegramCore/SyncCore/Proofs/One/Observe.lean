import Model.SyncWorld
import Proofs.World.ChannelLiveness
import Proofs.World.ChannelSafety
import Proofs.Channels.Watch
import Proofs.World.ChannelMeasure
import Proofs.World.ChannelDelta

/-! The one step's first world keeps the M3 world's invariants (phase B, Task 10): every move of a `SyncWorld` is an M3
move of its `main`, leaves `main` alone, or observes a page's position, which feeds the channel machine a too-long
push carrying no record (`observeInput`). The M3 world's `Inv`, `ChInv`, `CL` and `CM` hold of every reachable
world's `main` (`sw_inv`), so its safety theorems hold of it as they are (`Proofs/One/World.lean`). Its liveness
theorems are proved over `Reachable` and do not transfer: an observation is not an M3 move.

An observation moves no stored pts (`sw_observe_keeps_pts`), and gives its channel work exactly when its position is
above the state the channel machine compares it with, or the channel had work, was excluded, or an idle channel's view
asked for a poll (`sw_observe_behind`). -/

namespace Proofs

open Model SyncCore Channels

/-! ### The moves' parts -/

theorem adopt_main (w : SyncWorld) (st : One.Stepped Unit) : (w.adopt st).main = w.main := rfl

theorem settle_main (w : SyncWorld) (st : One.Stepped Unit) : (w.settle st).main = w.main := rfl

theorem afterMain_main (w : SyncWorld) (c : Choice) (m : World) : (w.afterMain c m).main = m := by
  unfold SyncWorld.afterMain
  split
  · rfl
  · split <;> rfl

theorem observed_main (w : SyncWorld) (m : World) : (w.observed m).main = m := rfl

/-! The queue domains' update after an M3 move touches nothing else (phase C3, O2). -/

@[simp] theorem domainsAfterMain_main (w v : SyncWorld) (c : Choice) : (w.domainsAfterMain c v).main = v.main := rfl
@[simp] theorem domainsAfterMain_glue (w v : SyncWorld) (c : Choice) : (w.domainsAfterMain c v).glue = v.glue := rfl
@[simp] theorem domainsAfterMain_prio (w v : SyncWorld) (c : Choice) : (w.domainsAfterMain c v).prio = v.prio := rfl
@[simp] theorem domainsAfterMain_clock (w v : SyncWorld) (c : Choice) : (w.domainsAfterMain c v).clock = v.clock := rfl
@[simp] theorem domainsAfterMain_chainEnds (w v : SyncWorld) (c : Choice) :
    (w.domainsAfterMain c v).chainEnds = v.chainEnds := rfl

/-- A queue domain's move changes nothing but the domains (phase C3, O2). -/
theorem sw_domain_eq {w w' : SyncWorld} {c : SChoice} (hc : c.domain = true) (hn : w.next c = some w') :
    w' = { w with cl := w'.cl, tl := w'.tl, rs := w'.rs, ob := w'.ob, rf := w'.rf, rx := w'.rx, ct := w'.ct } := by
  cases c with
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ =>
    simp only [SyncWorld.next] at hn
    obtain ⟨_, -, rfl⟩ := Option.map_eq_some_iff.mp hn
    rfl
  | _ => simp [SChoice.domain] at hc

/-- A queue domain's move leaves `main`, the glue, the priority machine, the clocks and the chain ends as they were. -/
theorem sw_domain_frame {w w' : SyncWorld} {c : SChoice} (hc : c.domain = true) (hn : w.next c = some w') :
    w'.main = w.main ∧ w'.glue = w.glue ∧ w'.prio = w.prio ∧ w'.clock = w.clock ∧ w'.chainEnds = w.chainEnds := by
  rw [sw_domain_eq hc hn]; exact ⟨rfl, rfl, rfl, rfl, rfl⟩

/-- A move of history's machine changes nothing but its own part and the finer store (phase C4b.3b-2). -/
theorem sw_hist_eq {w w' : SyncWorld} {d : HChoice} (hn : w.next (.hs d) = some w') :
    w' = { w with hist := w'.hist, rstore := w'.rstore } := by
  simp only [SyncWorld.next] at hn
  obtain ⟨_, -, rfl⟩ := Option.map_eq_some_iff.mp hn
  rfl

/-- What a move does to `main`: an M3 move (a page's record and its observation among them, phase C3), or nothing. -/
theorem next_main {w w' : SyncWorld} {c : SChoice} (hn : w.next c = some w') :
    (∃ c', w.main.next c' = some w'.main) ∨ w'.main = w.main := by
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact .inl ⟨c, by rw [afterMain_main]; exact hm⟩
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact .inr rfl
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn; exact .inr rfl
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact .inr rfl
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact .inr rfl
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inl ⟨.recordPage ch, hm⟩
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact .inl ⟨.observe i, by rw [observed_main]; exact hm⟩
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ => exact .inr (sw_domain_frame rfl hn).1
  | hs _ => exact .inr (by rw [sw_hist_eq hn])

/-- Every reachable world's M3 part is M3-reachable (phase C3, O1): so every M3 theorem holds of it. -/
theorem sw_main_reachable {w : SyncWorld} (h : SReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit _ hnd hd hlim =>
    exact .initial shape baseDate limits policy ptsTotalLimit hnd hd hlim
  | fresh shape baseDate limits policy ptsTotalLimit resetPage _ hnd hd hlim =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage hnd hd hlim
  | step _ s ih =>
    obtain ⟨c, hn⟩ := s
    rcases next_main hn with ⟨c', hm⟩ | hm
    · exact .step ih (.next c' hm)
    · rw [hm]; exact ih

/-- A move's M3 part: a step of `main`, or `main` unchanged. -/
theorem sstep_main' {w w' : SyncWorld} (s : SStep w w') : Step w.main w'.main ∨ w'.main = w.main := by
  obtain ⟨c, hn⟩ := s
  rcases next_main hn with ⟨c', hm⟩ | hm
  · exact .inl (.next c' hm)
  · exact .inr hm

/-! ### An observation keeps the M3 invariants -/

theorem observeInput_item (p : One.Position Unit) : (observeInput p).item? = none := rfl

theorem inv_observe {v : World} (inv : Inv v) (p : One.Position Unit) : Inv (v.chFeed (observeInput p)) :=
  inv_chFeed inv _

theorem chInv_observe {v : World} (inv : Inv v) (cinv : ChInv v) (p : One.Position Unit) :
    ChInv (v.chFeed (observeInput p)) := by
  apply chInv_chFeed (good_of_inv inv) cinv
  · intro g src h u hu
    simp only [observeInput, Channels.Input.pushed.injEq] at h
    obtain ⟨rfl, _⟩ := h
    simp [Channels.ChannelGroup.records] at hu
  · intro t req a h; cases h

/-! ### The invariants of every reachable world -/

/-- The M3 world's invariants of `main`, and the recorded positions reachable. -/
structure SInv (w : SyncWorld) : Prop where
  inv : Inv w.main
  chInv : ChInv w.main
  cl : CL w.main
  cm : CM w.main
  lim : 0 < w.main.limits.channelTooLongMessages
  pages : ∀ p ∈ w.main.pages, p.reachable = true

theorem cl_base {v : World} (hc : v.chan.core = none) (he : v.chan.effects = []) (hr : v.chan.requests = [])
    (hi : v.chan.inbox = []) (ht : v.chan.timers = []) (hcore : v.core = none) : CL v :=
  ⟨by rw [hc, hcore]; rfl, fun _ => ⟨he, hr, hi, ht⟩, fun cs h => (by rw [hc] at h; cases h),
    fun cs h => (by rw [hc] at h; cases h), fun cs h => (by rw [hc] at h; cases h),
    fun cs h => (by rw [hc] at h; cases h)⟩

theorem sInv_step {w w' : SyncWorld} (I : SInv w) (s : SStep w w') : SInv w' := by
  rcases sstep_main' s with st | hmain
  · obtain ⟨c', hm⟩ := st
    have st : Step w.main w'.main := .next c' hm
    refine ⟨inv_step I.inv st, chInv_step I.inv I.chInv I.lim st, cl_step I.cl I.inv I.chInv.plain st,
      cm_step I.cl I.cm I.chInv I.inv st,
      (show 0 < w'.main.limits.channelTooLongMessages by rw [next_limits hm]; exact I.lim), ?_⟩
    rcases next_pg hm with he | ⟨ch, he⟩ | hs
    · rw [he]; exact I.pages
    · rw [he]; intro p hp
      rcases List.mem_append.mp hp with hp | hp
      · exact I.pages p hp
      · simp only [List.mem_singleton] at hp; subst hp; rfl
    · exact fun p hp => I.pages p (hs p hp)
  · refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hmain]
    · exact I.inv
    · exact I.chInv
    · exact I.cl
    · exact I.cm
    · exact I.lim
    · exact I.pages

theorem sw_inv {w : SyncWorld} (h : SReachable w) : SInv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit _ hnd _ hlim =>
    exact ⟨inv_initial hnd baseDate limits policy ptsTotalLimit, chInv_initial baseDate limits policy ptsTotalLimit,
      cl_base rfl rfl rfl rfl rfl rfl,
      ⟨by simp [World.chItems, World.initial], fun cs h => (by cases h), fun cs h => (by cases h),
        fun cs h => (by cases h), fun cs h => (by cases h), fun _ _ _ _ _ _ _ h => (by cases h),
        fun _ _ h => (by cases h), fun _ h => (by cases h), fun _ h => (by simp [World.initial] at h),
        by simp [World.initial], fun _ h => (by cases h)⟩, hlim, fun p h => (by cases h)⟩
  | fresh shape baseDate limits policy ptsTotalLimit resetPage _ hnd _ hlim =>
    exact ⟨inv_fresh hnd baseDate limits policy ptsTotalLimit resetPage,
      chInv_fresh baseDate limits policy ptsTotalLimit resetPage, cl_base rfl rfl rfl rfl rfl rfl,
      ⟨by simp [World.chItems, World.fresh, World.initial], fun cs h => (by cases h), fun cs h => (by cases h),
        fun cs h => (by cases h), fun cs h => (by cases h), fun _ _ _ _ _ _ _ h => (by cases h),
        fun _ _ h => (by cases h), fun _ h => (by cases h), fun _ h => (by simp [World.fresh, World.initial] at h),
        by simp [World.fresh, World.initial], fun _ h => (by cases h)⟩, hlim,
      fun p h => (by cases h)⟩
  | step _ s ih => exact sInv_step ih s

/-! ### What an observation does -/

/-- An observation moves no stored pts: the store is as it was. -/
theorem sw_observe_keeps_pts {w w' : SyncWorld} {i : Nat} (hn : w.next (.observe i) = some w') :
    w'.main.store = w.main.store := by
  simp only [SyncWorld.next] at hn
  obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
  obtain ⟨p, -, -, -, rfl⟩ := next_observe hm
  rw [observed_main, chFeed_store]

/-- An included channel's work after the machine's next step for it: running, or a poll it wants or a view asks for
(an idle one has no reset or held push to start). -/
theorem work_next (s : State Unit) (id : ChannelId) (c : Channel Unit) (hx : c.excluded = false)
    (hcalm : c.running = none → c.wantReset = false ∧ c.held = #[]) (hreach : c.reachable = true) :
    Priority.channelHasWork ((s.next id c).state.get id) =
      (c.running.isSome || c.wantPoll || (c.viewWant && decide (0 < c.watchers))) := by
  cases hrun : c.running with
  | some ρ =>
    simp [State.next, Channel.idle, hrun, get_set, Priority.channelHasWork, hx, Stepped.none]
  | none =>
    obtain ⟨hrs, hh⟩ := hcalm hrun
    simp only [State.next, Channel.idle, hrun, Option.isNone_none, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hx,
      hrs, hh, Array.isEmpty_empty, State.pollOrWait, hreach, Bool.not_false, Bool.and_true, Option.isSome_none,
      Bool.false_or]
    split
    · rename_i hp
      simp [State.poll, State.run, get_set, Priority.channelHasWork, hx]
      simpa using hp
    · rename_i hp
      simp only [Bool.not_eq_true] at hp
      rw [hp]
      unfold State.viewTimer
      split <;> simp [get_set, Priority.channelHasWork, Stepped.none]

/-- An observation's push to its channel (`observeInput`), on the machine: the channel has work after it exactly when it
had, or was excluded, or the position is above the state it is compared with, or an idle channel's view asked for a
poll. -/
theorem observe_work (s : State Unit) (hs : Live s) (p : One.Position Unit) (hr : p.reachable = true) :
    Priority.channelHasWork ((s.step (observeInput p)).state.get p.channel) =
      (Priority.channelHasWork (s.get p.channel) || (s.get p.channel).excluded ||
        !pastHint (if (s.get p.channel).idle then p.stored else (s.get p.channel).stored) p.pts ||
        ((s.get p.channel).idle && (s.get p.channel).viewWant && decide (0 < (s.get p.channel).watchers))) := by
  have hc := calm_get hs p.channel
  show Priority.channelHasWork ((s.onPushed (.tooLong p.channel p.stored p.reachable p.pts) p.source).state.get
    p.channel) = _
  unfold State.onPushed
  simp only [ChannelGroup.channel, hr, Bool.and_true]
  obtain ⟨c, hcg⟩ : ∃ c, s.get p.channel = c := ⟨_, rfl⟩
  simp only [hcg] at hc ⊢
  obtain ⟨stored, running, held, sources, wantPoll, wantReset, reachable, watchers, viewWant, viewOnly, timeout,
    viewTimer, excluded⟩ := c
  have hreach : reachable = true := hc.reach
  subst hreach
  cases running with
  | some ρ =>
    rw [work_next] <;> cases excluded <;> simp [Channel.idle, Priority.channelHasWork]
  | none =>
    obtain ⟨hw, hrs, hh⟩ := hc.settled rfl
    simp only at hw hrs hh
    subst hw hrs hh
    rw [work_next] <;> cases excluded <;> simp [Channel.idle, Priority.channelHasWork]

/-- After an observation of `p`, its channel has work exactly when it had, or was excluded (a push includes it again,
polling), or the position is above the state the channel machine compares it with (`observedBasis`: the position's
own when the channel is idle, else the one it runs with), or an idle channel's view had asked for a poll. -/
theorem sw_observe_behind {w w' : SyncWorld} (h : SReachable w) {i : Nat} {p : One.Position Unit}
    (hp : w.main.pages[i]? = some p) (hn : w.next (.observe i) = some w') :
    w'.work p.channel = (w.work p.channel || w.excluded p.channel || !Channels.pastHint (w.observedBasis p) p.pts ||
      w.viewAsks p.channel) := by
  have I := sw_inv h
  simp only [SyncWorld.next] at hn
  obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
  obtain ⟨p', hp', hr, hc, rfl⟩ := next_observe hm
  rw [hp] at hp'; cases hp'
  obtain ⟨core, hcore⟩ := Option.isSome_iff_exists.mp hc
  have hl := I.cl.live core hcore
  have := observe_work core hl p hr
  simp only [SyncWorld.work, SyncWorld.excluded, SyncWorld.observedBasis, SyncWorld.viewAsks, observed_main,
    World.chFeed, hcore] at this ⊢
  exact this

end Proofs

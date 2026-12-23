import SyncCore.Channels.Step

/-! Where the channel machine's writes come from (M3): every commit plan a step emits is a pushed prefix of records the
channel held or was pushed, or the write of the answer the step took, for the request the channel ran
(`step_sound`); a channel's held records stay ones it was pushed, and a request it runs asks from the state it was read
for. The world's channel invariant reads these to know a plan's provenance. -/

namespace SyncCore.Channels

variable {H : Type}

/-- A difference request asks from the state it was read for (1 without one); a reset asks for the channel's dialog. -/
def ReqOk (id : ChannelId) (req : Request) (basis : Option ChannelState) : Prop :=
  match req with
  | .difference c pts _ => c = id ∧ pts = (basis.map (·.pts)).getD 1
  | .dialog c => c = id

def RunOk (id : ChannelId) (r : Option Running) : Prop :=
  ∀ t req basis f, (r = some (.request t req basis f) ∨ r = some (.retry t req basis f)) → ReqOk id req basis

/-- A channel's held records are good ones (`P`), and what it asks it asks for its read state. -/
structure ChanOk (P : ChannelId → UpdateRecord H → Prop) (id : ChannelId) (c : Channel H) : Prop where
  held : ∀ u ∈ c.held, P id u
  run : RunOk id c.running

def StateOk (P : ChannelId → UpdateRecord H → Prop) (s : State H) : Prop := ∀ e ∈ s.channels, ChanOk P e.1 e.2

/-- A commit plan the machine may emit: a pushed prefix of good records, or an answer's write for the request the
channel ran (`A` says which answers the step had). -/
def PlanShape (P : ChannelId → UpdateRecord H → Prop) (A : ChannelId → Request → Option ChannelState → Answer H → Prop)
    (p : WritePlan H) : Prop :=
  (∃ g recs, p.origin = .push ∧ p.guard = some g ∧ p.hole = none ∧ p.messages = #[] ∧ (∀ u ∈ recs, P p.channel u) ∧
     p.updates = (sequenceRecords g.pts recs).kept ∧ p.state = { g with pts := (sequenceRecords g.pts recs).pts }) ∨
  (∃ req basis a, A p.channel req basis a ∧ ReqOk p.channel req basis ∧
     ((∃ pts final timeout msgs upd content, a = .difference pts final timeout msgs upd content ∧
        (basis.map (·.pts)).getD 0 < pts ∧ p = differencePlan p.channel basis pts msgs upd content) ∨
      (∃ pts top timeout msgs content, a = .tooLong (some pts) top timeout msgs content ∧
        p = tooLongPlan p.channel basis pts top msgs content) ∨
      (∃ pts top msgs content, a = .dialog (some pts) top msgs content ∧ p = resetPlan p.channel basis pts top msgs content)))

structure Sound (P : ChannelId → UpdateRecord H → Prop) (A : ChannelId → Request → Option ChannelState → Answer H → Prop)
    (r : Stepped H) : Prop where
  state : StateOk P r.state
  plans : ∀ t p, Effect.commit t p ∈ r.effects → PlanShape P A p

variable {P : ChannelId → UpdateRecord H → Prop} {A : ChannelId → Request → Option ChannelState → Answer H → Prop}

/-! ### Building blocks -/

theorem mem_of_lookup {l : List (ChannelId × Channel H)} {id : ChannelId} {c : Channel H} (h : l.lookup id = some c) :
    (id, c) ∈ l := by
  induction l with
  | nil => cases h
  | cons x rest ih =>
    obtain ⟨k, v⟩ := x
    unfold List.lookup at h
    split at h
    · rename_i heq; cases h; have : id = k := by simpa using heq
      subst this; exact List.mem_cons_self ..
    · exact List.mem_cons_of_mem _ (ih h)

theorem chanOk_get {s : State H} (hs : StateOk P s) (id : ChannelId) : ChanOk P id (s.get id) := by
  unfold State.get
  cases h : s.channels.lookup id with
  | none => exact ⟨by simp, fun _ _ _ _ hr => by simp at hr⟩
  | some c => exact hs (id, c) (mem_of_lookup h)

theorem stateOk_set {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hc : ChanOk P id c) :
    StateOk P (s.set id c) := by
  intro e he
  simp only [State.set, List.mem_cons, List.mem_filter] at he
  rcases he with rfl | ⟨he, _⟩
  · exact hc
  · exact hs e he

theorem runOk_idle (id : ChannelId) : RunOk id none := fun _ _ _ _ hr => by simp at hr

theorem sound_none {s : State H} (hs : StateOk P s) : Sound P A (Stepped.none s) :=
  ⟨hs, fun _ _ h => by simp [Stepped.none] at h⟩

theorem sound_andThen {r : Stepped H} {next : State H → Stepped H} (h1 : Sound P A r) (h2 : Sound P A (next r.state)) :
    Sound P A (r.andThen next) := by
  refine ⟨h2.state, fun t p hp => ?_⟩
  simp only [Stepped.andThen, Array.mem_append] at hp
  rcases hp with hp | hp
  · exact h1.plans t p hp
  · exact h2.plans t p hp

theorem sound_run {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} {running : Token → Running}
    {effect : Token → Effect H} (hc : ChanOk P id { c with running := some (running s.token) })
    (he : ∀ t p, effect s.token = .commit t p → PlanShape P A p) : Sound P A (s.run id c running effect) := by
  refine ⟨stateOk_set (s := { s with nextToken := s.nextToken + 1 }) hs hc, fun t p hp => ?_⟩
  have : Effect.commit t p = effect s.token := by simpa [State.run] using hp
  exact he t p this.symm

theorem sound_send {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u)
    {req : Request} {basis : Option ChannelState} {f : Nat} (hreq : ReqOk id req basis) :
    Sound P A (s.send id c req basis f) :=
  sound_run hs ⟨hh, fun t r b g hr => by
    rcases hr with hr | hr <;> simp at hr
    obtain ⟨_, rfl, rfl, _⟩ := hr; exact hreq⟩ (fun t p h => by cases h)

theorem sound_poll {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u) :
    Sound P A (s.poll id c) :=
  sound_run hs ⟨hh, fun t r b g hr => by rcases hr with hr | hr <;> simp at hr⟩ (fun t p h => by cases h)

theorem sound_reset {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u) :
    Sound P A (s.reset id c) :=
  sound_run hs ⟨hh, fun t r b g hr => by rcases hr with hr | hr <;> simp at hr⟩ (fun t p h => by cases h)

theorem sound_onStateRead {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u)
    (reset : Bool) (stored : Option ChannelState) : Sound P A (s.onStateRead id c reset stored) := by
  unfold State.onStateRead
  dsimp only
  split
  · exact sound_send hs (by exact hh) (show ReqOk id (.dialog id) stored from rfl)
  · exact sound_send hs (by exact hh) (show ReqOk id (.difference id _ _) stored from ⟨rfl, rfl⟩)

theorem sound_commit {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u)
    {plan : WritePlan H} {after : After} (hp : PlanShape P A plan) : Sound P A (s.commit id c plan after) :=
  sound_run hs ⟨hh, fun t r b g hr => by rcases hr with hr | hr <;> simp at hr⟩
    (fun t p h => by simp only [Effect.commit.injEq] at h; obtain ⟨_, rfl⟩ := h; exact hp)

theorem sound_retry {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u)
    {req : Request} {basis : Option ChannelState} {f : Nat} (hreq : ReqOk id req basis) :
    Sound P A (s.retry id c req basis f) :=
  sound_run hs ⟨hh, fun t r b g hr => by
    rcases hr with hr | hr <;> simp at hr
    obtain ⟨_, rfl, rfl, _⟩ := hr; exact hreq⟩ (fun t p h => by cases h)

theorem sound_settle {s : State H} (hs : StateOk P s) (id : ChannelId) : Sound P A (s.settle id) := by
  unfold State.settle
  split
  · refine ⟨hs, fun t p hp => ?_⟩
    dsimp only at hp
    split at hp <;> simp at hp
  · exact sound_none hs

theorem sound_viewTimer {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hc : ChanOk P id c)
    (m : Nat) : Sound P A (s.viewTimer id c m) := by
  unfold State.viewTimer
  split
  · refine ⟨stateOk_set (s := { s with nextToken := s.nextToken + 1 }) hs ⟨hc.held, hc.run⟩, fun t p hp => ?_⟩
    simp at hp
  · exact sound_none (stateOk_set hs hc)

theorem sound_pollOrWait {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hc : ChanOk P id c) :
    Sound P A (s.pollOrWait id c) := by
  unfold State.pollOrWait; split
  · exact sound_poll hs (by exact hc.held)
  · exact sound_viewTimer (A := A) hs ⟨by exact hc.held, by exact hc.run⟩ _

theorem sound_sequenceHeld {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hc : ChanOk P id c) :
    Sound P A (s.sequenceHeld id c) := by
  have hnil : ∀ u ∈ (#[] : Array (UpdateRecord H)), P id u := fun u hu => by simp at hu
  unfold State.sequenceHeld
  split
  · exact sound_pollOrWait hs ⟨hnil, hc.run⟩
  · rename_i stored _
    dsimp only
    split
    · exact sound_pollOrWait hs ⟨hnil, hc.run⟩
    · exact sound_commit hs hnil (.inl ⟨stored, c.held, rfl, rfl, rfl, rfl, hc.held, rfl, rfl⟩)

theorem sound_next {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hc : ChanOk P id c) :
    Sound P A (s.next id c) := by
  unfold State.next
  split
  · exact sound_none (stateOk_set hs hc)
  split
  · exact sound_settle (stateOk_set hs ⟨by intro u hu; simp at hu, by exact hc.run⟩) _
  split
  · exact sound_reset hs (by exact hc.held)
  split
  · exact sound_sequenceHeld hs hc
  · exact sound_pollOrWait hs hc

theorem sound_exclude {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u) :
    Sound P A (s.exclude id c) := sound_next hs ⟨by exact hh, by exact runOk_idle id⟩

theorem planShape_difference {id : ChannelId} {req : Request} {basis : Option ChannelState} {pts : Nat} {final : Bool}
    {timeout : Option Nat} {msgs : Array (MessageRecord H)} {upd : Array (UpdateRecord H)} {content : H}
    (hA : A id req basis (.difference pts final timeout msgs upd content)) (hreq : ReqOk id req basis)
    (hlt : (basis.map (·.pts)).getD 0 < pts) : PlanShape P A (differencePlan id basis pts msgs upd content) :=
  .inr ⟨req, basis, _, hA, hreq, .inl ⟨pts, final, timeout, msgs, upd, content, rfl, hlt, rfl⟩⟩

theorem planShape_tooLong {id : ChannelId} {req : Request} {basis : Option ChannelState} {pts : Nat} {top : Option Nat}
    {timeout : Option Nat} {msgs : Array (MessageRecord H)} {content : H}
    (hA : A id req basis (.tooLong (some pts) top timeout msgs content)) (hreq : ReqOk id req basis) :
    PlanShape P A (tooLongPlan id basis pts top msgs content) :=
  .inr ⟨req, basis, _, hA, hreq, .inr (.inl ⟨pts, top, timeout, msgs, content, rfl, rfl⟩)⟩

theorem planShape_reset {id : ChannelId} {req : Request} {basis : Option ChannelState} {pts : Nat} {top : Option Nat}
    {msgs : Array (MessageRecord H)} {content : H}
    (hA : A id req basis (.dialog (some pts) top msgs content)) (hreq : ReqOk id req basis) :
    PlanShape P A (resetPlan id basis pts top msgs content) :=
  .inr ⟨req, basis, _, hA, hreq, .inr (.inr ⟨pts, top, msgs, content, rfl, rfl⟩)⟩

theorem sound_onAnswer {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hh : ∀ u ∈ c.held, P id u)
    {req : Request} {basis : Option ChannelState} {f : Nat} {a : Answer H} (hreq : ReqOk id req basis)
    (hA : A id req basis a) : Sound P A (s.onAnswer id c req basis f a) := by
  unfold State.onAnswer
  dsimp only
  split
  · split
    · rename_i hlt
      exact sound_commit hs (by exact hh) (planShape_difference hA hreq (by simpa using hlt))
    · exact sound_next hs ⟨by exact hh, by exact runOk_idle id⟩
  · exact sound_commit hs (by exact hh) (planShape_tooLong hA hreq)
  · exact sound_commit hs (by exact hh) (planShape_reset hA hreq)
  · exact sound_exclude hs (by exact hh)
  · exact sound_exclude hs (by exact hh)
  · split
    · exact sound_next hs ⟨by exact hh, by exact runOk_idle id⟩
    · exact sound_retry hs (by exact hh) hreq

theorem sound_onCommitted {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H}
    (hh : ∀ u ∈ c.held, P id u) (planned : ChannelState) (after : After) (result : CommitResult) :
    Sound P A (s.onCommitted id c planned after result) := by
  unfold State.onCommitted
  dsimp only
  split
  all_goals first
    | exact sound_next hs ⟨by exact hh, by exact runOk_idle id⟩
    | exact sound_andThen (sound_settle (stateOk_set hs ⟨by exact hh, by exact runOk_idle id⟩) _) (sound_next (A := A) (by
        intro e he
        unfold State.settle at he
        split at he
        · exact stateOk_set hs ⟨by exact hh, by exact runOk_idle id⟩ e he
        · exact stateOk_set hs ⟨by exact hh, by exact runOk_idle id⟩ e he) ⟨by exact hh, by exact runOk_idle id⟩)

theorem sound_onTimerFired {s : State H} (hs : StateOk P s) {id : ChannelId} {c : Channel H} (hc : ChanOk P id c)
    (t : Token) : Sound P A (s.onTimerFired id c t) := by
  unfold State.onTimerFired
  split
  · rename_i token request basis failures hrun
    split
    · split
      · exact sound_next hs ⟨by exact hc.held, by exact runOk_idle id⟩
      · exact sound_send hs (by exact hc.held) (hc.run token request basis failures (.inr hrun))
    · exact sound_none hs
  · split
    · dsimp only
      split
      · exact sound_next hs ⟨by exact hc.held, by exact hc.run⟩
      · exact sound_none (stateOk_set hs ⟨by exact hc.held, by exact hc.run⟩)
    · exact sound_none hs

/-- The records a push carries for its channel. -/
def _root_.SyncCore.Channels.ChannelGroup.records : ChannelGroup H → Array (UpdateRecord H)
  | .updates _ _ _ records => records
  | .tooLong .. => #[]

theorem sound_onPushed {s : State H} (hs : StateOk P s) (group : ChannelGroup H) (source : H)
    (hg : ∀ u ∈ group.records, P group.channel u) : Sound P A (s.onPushed group source) := by
  have hc := chanOk_get hs group.channel
  have hc' : ChanOk P group.channel (if (s.get group.channel).excluded then
      { s.get group.channel with excluded := false, wantPoll := true } else s.get group.channel) := by
    split
    · exact ⟨by exact hc.held, by exact hc.run⟩
    · exact hc
  unfold State.onPushed
  dsimp only
  generalize (if (s.get group.channel).excluded then
      { s.get group.channel with excluded := false, wantPoll := true } else s.get group.channel) = c at hc'
  cases group with
  | updates ch stored reachable records =>
    exact sound_next hs ⟨by
      intro u hu
      rcases Array.mem_append.mp hu with hu | hu
      · exact hc'.held u hu
      · exact hg u hu, by exact hc'.run⟩
  | tooLong ch stored reachable pts => exact sound_next hs ⟨by exact hc'.held, by exact hc'.run⟩

theorem sound_askReset {s : State H} (hs : StateOk P s) (id : ChannelId) : Sound P A (s.askReset id) := by
  have hc := chanOk_get hs id
  unfold State.askReset
  dsimp only
  split
  · exact sound_none hs
  · exact sound_next hs ⟨by exact hc.held, by exact hc.run⟩

theorem sound_ite {c : Prop} [Decidable c] {a b : Stepped H} (ha : Sound P A a) (hb : Sound P A b) :
    Sound P A (if c then a else b) := by
  split
  · exact ha
  · exact hb

theorem sound_settled {r : Stepped H} (h : Sound P A r) : Sound P A { r with effects := r.effects.push .resetsSettled } :=
  ⟨h.state, fun t p hp => by
    rw [Array.mem_push] at hp
    rcases hp with hp | hp
    · exact h.plans t p hp
    · cases hp⟩

theorem sound_onResetAsked {s : State H} (hs : StateOk P s) (ids : List ChannelId) (fromAccount : Bool) :
    Sound P A (s.onResetAsked ids fromAccount) := by
  have hfold : ∀ (l : List ChannelId) (acc : Stepped H), Sound P A acc →
      Sound P A (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
    intro l; induction l with
    | nil => intro acc h; exact h
    | cons x xs ih => intro acc h; exact ih _ (sound_andThen h (sound_askReset h.state x))
  simp only [State.onResetAsked]
  apply sound_ite
  · apply sound_settled; apply hfold; exact sound_none hs
  · apply hfold; exact sound_none hs

theorem sound_step {s : State H} (hs : StateOk P s) (i : Input H)
    (hpush : ∀ group source, i = .pushed group source → ∀ u ∈ group.records, P group.channel u) :
    Sound P (fun _ req _ a => ∃ t, i = .answered t req a) (s.step i) := by
  have get := chanOk_get hs
  have awaitOk : ∀ t id c, s.awaiting t = some (id, c) → ChanOk P id c := fun t id c h =>
    hs (id, c) (List.mem_of_find?_eq_some h)
  cases i with
  | pushed group source => exact sound_onPushed hs group source (hpush group source rfl)
  | resetAsked ids fromAccount => exact sound_onResetAsked hs ids fromAccount
  | sighted id =>
    simp only [State.step, State.onSighted]
    split
    · exact sound_next hs ⟨by exact (get id).held, by exact (get id).run⟩
    · exact sound_none hs
  | watched id =>
    simp only [State.step]
    split
    · simp only [State.onWatched]
      split
      · exact sound_viewTimer hs ⟨by exact (get id).held, by exact (get id).run⟩ _
      · exact sound_none (stateOk_set hs ⟨by exact (get id).held, by exact (get id).run⟩)
    · exact sound_none hs
  | unwatched id =>
    simp only [State.step]
    split
    · exact sound_none (stateOk_set hs ⟨by exact (get id).held, by exact (get id).run⟩)
    · exact sound_none hs
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged]
    split
    · exact sound_none hs
    · exact sound_next hs ⟨by exact (get id).held, by exact (get id).run⟩
  | opened id =>
    simp only [State.step]
    split
    · exact sound_next hs ⟨by exact (get id).held, by exact (get id).run⟩
    · exact sound_none hs
  | stateRead t st =>
    simp only [State.step]
    split
    · rename_i id c hw
      split
      · split
        · exact sound_onStateRead hs (by exact (awaitOk t id c hw).held) _ _
        · exact sound_none hs
      · exact sound_none hs
    · exact sound_none hs
  | answered t answered a =>
    simp only [State.step]
    split
    · rename_i id c hw
      split
      · rename_i token request basis failures hrun
        split
        · rename_i hcond
          simp only [Bool.and_eq_true, beq_iff_eq] at hcond
          obtain ⟨rfl, rfl⟩ := hcond
          exact sound_onAnswer hs (by exact (awaitOk token id c hw).held)
            ((awaitOk token id c hw).run token request basis failures (.inl hrun)) ⟨token, rfl⟩
        · exact sound_none hs
      · exact sound_none hs
    · exact sound_none hs
  | committed t r =>
    simp only [State.step]
    split
    · rename_i id c hw
      split
      · split
        · exact sound_onCommitted hs (by exact (awaitOk t id c hw).held) _ _ _
        · exact sound_none hs
      · exact sound_none hs
    · exact sound_none hs
  | timerFired t =>
    simp only [State.step]
    split
    · rename_i id c hw
      exact sound_onTimerFired hs (awaitOk t id c hw) t
    · exact sound_none hs

end SyncCore.Channels

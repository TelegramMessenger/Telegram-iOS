import Proofs.World.Reset
import Proofs.Account.ReplyBound
import Proofs.Account.ExtensionWF
import Proofs.Account.Step

/-! The world's invariant (the M1b plan's Task 7, extended in M2a): what one core step emits (`emits_step`, through
`EmitsFrom`), the queue's batches staying genuine, the core's invariant `CoreInv` (tokens below `nextToken`, requests
and answers for the running head's request, at most one commit in flight and it the head's, its plan built from the
stored state) and the world's `Inv`. Every transition keeps it (`inv_step`) and the initial world has it
(`inv_initial`), so every reachable world does (`inv_of_reachable`). -/

namespace Proofs

open Model SyncCore SyncCore.Account SyncCore.Account.ReplyProofs

/-! ### What one core step emits -/

/-- The head's running state. -/
def _root_.SyncCore.Account.State.running? (c : State H) : Option (Running H) := (c.queue.head?).bind (·.running)

/-- A covered reset's guard, its sent-after-the-drop half (`World.pollAfterDrop`): the app's core runs a getDifference
whose token is at or above `dropToken`. -/
theorem pollAfterDrop_spec {w : World} (h : w.pollAfterDrop = true) :
    ∃ c t b l f, w.core = some c ∧ c.running? = some (.request t (.getDifference b l) f) ∧ w.dropToken ≤ t.n := by
  unfold World.pollAfterDrop at h
  split at h
  · rename_i c hc
    split at h
    · rename_i t b l f hr
      exact ⟨c, t, b, l, f, hc, hr, by simpa using h⟩
    · cases h
  · cases h

/-- Its unanswered half (`World.pollUnanswered`): the app's core runs a getDifference whose request is on its way. -/
theorem pollUnanswered_spec {w : World} (h : w.pollUnanswered = true) :
    ∃ c t b l f r, w.core = some c ∧ c.running? = some (.request t (.getDifference b l) f) ∧ (t, r) ∈ w.requests := by
  unfold World.pollUnanswered at h
  split at h
  · rename_i c hc
    split at h
    · rename_i t b l f hr
      simp only [List.any_eq_true, beq_iff_eq] at h
      obtain ⟨x, hx, hxt⟩ := h
      subst hxt
      exact ⟨c, x.1, b, l, f, x.2, hc, hr, hx⟩
    · cases h
  · cases h

/-- A covered reset's guard (`World.coveredResetReady`): a reset is owed, and the app's core runs a getDifference whose
request is on its way or whose token is at or above `dropToken`. -/
theorem coveredResetReady_spec {w : World} (h : w.coveredResetReady = true) :
    0 < w.owedResets ∧ ∃ c t b l f, w.core = some c ∧ c.running? = some (.request t (.getDifference b l) f) ∧
      ((∃ r, (t, r) ∈ w.requests) ∨ w.dropToken ≤ t.n) := by
  unfold World.coveredResetReady at h
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at h
  obtain ⟨h1 | h1, h2⟩ := h
  · obtain ⟨c, t, b, l, f, r, hc, hr, hm⟩ := pollUnanswered_spec h1
    exact ⟨h2, c, t, b, l, f, hc, hr, .inl ⟨r, hm⟩⟩
  · obtain ⟨c, t, b, l, f, hc, hr, hd⟩ := pollAfterDrop_spec h1
    exact ⟨h2, c, t, b, l, f, hc, hr, .inr hd⟩

/-- The groups a queue holds, in batches waiting or being processed. -/
def Entry.groups? (e : Entry Unit) : Option (Array (UpdateGroup Unit)) :=
  match e.op with
  | .batchUpdates gs _ | .processBatch gs _ => some gs
  | _ => none

def QueueGenuine (s : Server) (q : List (Entry Unit)) : Prop := ∀ e ∈ q, ∀ gs, Entry.groups? e = some gs → Genuine s gs

/-- An effect and the running state its token is waiting in. -/
def Matches : Running Unit → Effect Unit → Prop
  | .readInputs t, .readPollInputs t' => t = t'
  | .request t r _, .send t' r' => t = t' ∧ r = r'
  | .timer t, .startTimer t' _ => t = t'
  | .retry t _ _, .startTimer t' _ => t = t'
  | .commit t _, .commit t' _ => t = t'
  | .commit t _, .replayPrebuilt t' _ => t = t'
  | .resetWait t _, .waitBeforeReset t' _ => t = t'
  | .reset t P, .resetAccount t' P' => t = t' ∧ P = P'
  | .firstLaunchCommit t b st _, .firstLaunchCommit t' b' st' => t = t' ∧ b = b' ∧ st = st'
  | .endChain t _, .endChain t' _ => t = t'
  | .dispatch t, .dispatch t' _ => t = t'
  | .custom t, .runCustom t' _ => t = t'
  | .probe t, .probe t' => t = t'
  | _, _ => False

/-- Where a commit's plan came from. -/
def PlanSource (s : Server) (c : State Unit) (i : Input Unit) (p : WritePlan Unit) : Prop :=
  (∃ st gs src, p = batchPlan st gs src ∧ Genuine s gs) ∨
  (∃ t a basis limit f, i = .answered t a ∧ c.running? = some (.request t (.getDifference basis limit) f) ∧
    (differencePlan basis a = some p ∨ extensionDifferencePlan basis a = some p))

def tokenCount (es : Array (Effect Unit)) : Nat := (es.toList.filter (fun e => e.token?.isSome)).length

theorem tokenCount_nil : tokenCount (#[] : Array (Effect Unit)) = 0 := rfl

theorem tokenCount_single (e : Effect Unit) : tokenCount #[e] = if e.token?.isSome then 1 else 0 := by
  unfold tokenCount; split <;> simp_all

theorem tokenCount_append (a b : Array (Effect Unit)) : tokenCount (a ++ b) = tokenCount a + tokenCount b := by
  unfold tokenCount; simp [List.filter_append]

theorem tokenCount_zero {es : Array (Effect Unit)} (h : ∀ e ∈ es, e.token? = none) : tokenCount es = 0 := by
  unfold tokenCount
  rw [List.length_eq_zero_iff, List.filter_eq_nil_iff]
  intro e he; simp [h e (Array.mem_toList_iff.mp he)]

/-- `Emits`, from an intermediate state whose running state was `src`, with commits satisfying `P`. -/
structure EmitsFrom (s : Server) (src : Option (Running Unit)) (P : WritePlan Unit → Prop) (r : Stepped Unit) : Prop where
  queue : QueueGenuine s r.state.queue
  one : tokenCount r.effects ≤ 1
  running : ∀ e ∈ r.effects, e.token?.isSome → ∃ ρ, r.state.running? = some ρ ∧ Matches ρ e
  quiet : tokenCount r.effects = 0 → r.state.running? = src ∨ r.state.running? = none
  commits : ∀ t p, Effect.commit t p ∈ r.effects → P p

theorem queueGenuine_runHead {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (ρ : Running Unit) :
    QueueGenuine s (c.runHead ρ).queue := by
  unfold State.runHead
  split
  · rename_i e rest hq
    intro x hx gs hgs
    rcases List.mem_cons.mp hx with rfl | hx
    · exact h e (by rw [hq]; simp) gs hgs
    · exact h x (by rw [hq]; simp [hx]) gs hgs
  · exact h

theorem running_runHead (c : State Unit) (ρ : Running Unit) (hne : c.queue ≠ []) :
    (c.runHead ρ).running? = some ρ := by
  unfold State.runHead State.running?
  split
  · rfl
  · rename_i h; exact absurd h hne

theorem emits_none {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (h : QueueGenuine s c.queue) :
    EmitsFrom s c.running? P (Stepped.none c) :=
  ⟨h, by simp [Stepped.none, tokenCount_nil], by simp [Stepped.none], fun _ => .inl rfl, by simp [Stepped.none]⟩

/-- A head-setting effect: the one token effect, its running state set on the head. -/
theorem emits_forHead {s : Server} {c : State Unit} {src : Option (Running Unit)} {P : WritePlan Unit → Prop}
    (h : QueueGenuine s c.queue) (hne : c.queue ≠ []) (ρ : Running Unit) (e : Effect Unit) (he : e.token?.isSome)
    (hm : Matches ρ e) (hP : ∀ t p, e = .commit t p → P p) :
    EmitsFrom s src P { state := (c.runHead ρ).bump, effects := #[e] } := by
  refine ⟨queueGenuine_runHead h ρ, by simp [tokenCount_single, he], ?_, ?_, ?_⟩
  · intro x hx _
    simp at hx; subst hx
    exact ⟨ρ, by unfold State.bump; exact running_runHead c ρ hne, hm⟩
  · intro h0; simp [tokenCount_single, he] at h0
  · intro t p hx; simp at hx; exact hP t p hx.symm

/-- `effectForHead` with an effect that is not a commit. -/
theorem emits_effectForHead {s : Server} {c : State Unit} {src : Option (Running Unit)} {P : WritePlan Unit → Prop}
    (h : QueueGenuine s c.queue) (hne : c.queue ≠ []) (ρ : Running Unit) (e : Effect Unit) (he : e.token?.isSome)
    (hm : Matches ρ e) (hc : ∀ t p, e ≠ .commit t p) : EmitsFrom s src P (c.effectForHead ρ e) :=
  emits_forHead h hne ρ e he hm (fun t p hp => absurd hp (hc t p))

/-- A first part with no token effect, then the rest from the state it reached. -/
theorem emits_andThen {s : Server} {src : Option (Running Unit)} {P : WritePlan Unit → Prop} {r : Stepped Unit}
    {next : State Unit → Stepped Unit} (h0 : ∀ e ∈ r.effects, e.token? = none)
    (hsrc : r.state.running? = src ∨ r.state.running? = none)
    (hn : EmitsFrom s r.state.running? P (next r.state)) : EmitsFrom s src P (r.andThen next) := by
  have hc0 : tokenCount r.effects = 0 := tokenCount_zero h0
  refine ⟨hn.queue, ?_, ?_, ?_, ?_⟩
  · simp only [Stepped.andThen, tokenCount_append, hc0, Nat.zero_add]; exact hn.one
  · intro e he het
    simp only [Stepped.andThen, Array.mem_append] at he
    rcases he with he | he
    · rw [h0 e he] at het; cases het
    · exact hn.running e he het
  · intro hz
    simp only [Stepped.andThen, tokenCount_append, hc0, Nat.zero_add] at hz
    rcases hn.quiet hz with h | h
    · rcases hsrc with h' | h'
      · exact .inl (h.trans h')
      · exact .inr (h.trans h')
    · exact .inr h
  · intro t p hp
    simp only [Stepped.andThen, Array.mem_append] at hp
    rcases hp with hp | hp
    · have := h0 _ hp; simp [Effect.token?] at this
    · exact hn.commits t p hp

theorem emits_mono {s : Server} {src : Option (Running Unit)} {P Q : WritePlan Unit → Prop} {r : Stepped Unit}
    (h : EmitsFrom s src P r) (hPQ : ∀ p, P p → Q p) : EmitsFrom s src Q r :=
  ⟨h.queue, h.one, h.running, h.quiet, fun t p hp => hPQ p (h.commits t p hp)⟩

theorem emits_src_none {s : Server} {src : Option (Running Unit)} {P : WritePlan Unit → Prop} {r : Stepped Unit}
    (h : EmitsFrom s none P r) : EmitsFrom s src P r :=
  ⟨h.queue, h.one, h.running, fun hz => .inr ((h.quiet hz).elim id id), h.commits⟩

theorem emits_src_eq {s : Server} {src src' : Option (Running Unit)} {P : WritePlan Unit → Prop} {r : Stepped Unit}
    (h : EmitsFrom s src' P r) (he : src' = src) : EmitsFrom s src P r := he ▸ h

/-! Queue operations keep the batches genuine. -/

theorem queueGenuine_pop {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) : QueueGenuine s c.pop.queue :=
  fun e he => h e (List.mem_of_mem_drop he)

theorem queueGenuine_pushFront {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (op : Op Unit)
    (hop : ∀ gs, Entry.groups? ⟨op, none⟩ = some gs → Genuine s gs) : QueueGenuine s (c.pushFront op).queue := by
  intro e he gs hgs
  rcases List.mem_cons.mp he with rfl | he
  · exact hop gs hgs
  · exact h e he gs hgs

theorem queueGenuine_append {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (op : Op Unit)
    (hop : ∀ gs, Entry.groups? ⟨op, none⟩ = some gs → Genuine s gs) : QueueGenuine s (c.append op).queue := by
  intro e he gs hgs
  rcases List.mem_append.mp he with he | he
  · exact h e he gs hgs
  · simp at he; subst he; exact hop gs hgs

theorem groups_mergedBarrier {q : List (Entry Unit)} {e : Entry Unit} (he : e ∈ mergedBarrier q) : Entry.groups? e = none := by
  unfold mergedBarrier at he
  dsimp only at he
  split at he
  · cases he
  · simp at he; subst he; rfl

theorem queueGenuine_replace {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) :
    QueueGenuine s (c.replaceWith (.fetchDifference #[])).queue := by
  intro e he gs hgs
  simp only [State.replaceWith, List.mem_append, List.mem_filter, List.mem_singleton] at he
  rcases he with (((((⟨he, _⟩ | ⟨he, _⟩) | rfl) | he) | ⟨he, _⟩) | ⟨he, _⟩) | ⟨he, _⟩
  · exact h e he gs hgs
  · exact h e he gs hgs
  · simp [Entry.groups?] at hgs
  · rw [groups_mergedBarrier he] at hgs; cases hgs
  · exact h e he gs hgs
  · exact h e he gs hgs
  · exact h e he gs hgs

theorem mem_insertBefore {entry x : Entry Unit} : ∀ {q : List (Entry Unit)}, x ∈ insertBefore entry q → x = entry ∨ x ∈ q
  | [], hx => by simp [insertBefore] at hx; exact .inl hx
  | e :: rest, hx => by
    unfold insertBefore at hx
    split at hx
    · rcases List.mem_cons.mp hx with rfl | hx
      · exact .inr (by simp)
      · rcases mem_insertBefore hx with h | h
        · exact .inl h
        · exact .inr (List.mem_cons_of_mem e h)
    · rcases List.mem_cons.mp hx with rfl | hx
      · exact .inl rfl
      · exact .inr hx

theorem queueGenuine_insertEvents {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (ev : Array Unit) :
    QueueGenuine s (c.insertEvents ev).queue := by
  unfold State.insertEvents
  split
  · exact h
  · intro e he gs hgs
    rcases mem_insertBefore he with rfl | he
    · simp [Entry.groups?] at hgs
    · exact h e he gs hgs

theorem groups_withIncoming (inc : Array Unit) (e : Entry Unit) : Entry.groups? (e.withIncoming inc) = Entry.groups? e := by
  unfold Entry.withIncoming; split <;> rename_i h <;> simp [Entry.groups?, h]

theorem groups_withoutSubscriber (sub : Nat) (e : Entry Unit) :
    Entry.groups? (e.withoutSubscriber sub) = Entry.groups? e := by
  unfold Entry.withoutSubscriber; split <;> rename_i h <;> simp [Entry.groups?, h]

theorem queueGenuine_map {s : Server} {q : List (Entry Unit)} (h : QueueGenuine s q) (f : Entry Unit → Entry Unit)
    (hf : ∀ e, Entry.groups? (f e) = Entry.groups? e) : QueueGenuine s (q.map f) := by
  intro x hx gs hgs
  obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
  rw [hf] at hgs
  exact h y hy gs hgs

theorem queueGenuine_joinBarrier {s : Server} (sub : Nat) :
    ∀ {q q' : List (Entry Unit)}, joinBarrier sub q = some q' → QueueGenuine s q → QueueGenuine s q'
  | [], _, hj, _ => by simp [joinBarrier] at hj
  | e :: rest, q', hj, h => by
    unfold joinBarrier at hj
    split at hj
    · rename_i subs inc hop
      simp only [Option.some.injEq] at hj; subst hj
      intro x hx gs hgs
      rcases List.mem_cons.mp hx with rfl | hx
      · simp [Entry.groups?] at hgs
      · exact h x (List.mem_cons_of_mem e hx) gs hgs
    · cases hr : joinBarrier sub rest with
      | none => simp [hr] at hj
      | some r =>
        rw [hr] at hj
        simp only [Option.map_some, Option.some.injEq] at hj
        subst hj
        intro x hx gs hgs
        rcases List.mem_cons.mp hx with rfl | hx
        · exact h x (by simp) gs hgs
        · exact queueGenuine_joinBarrier sub hr (fun y hy => h y (List.mem_cons_of_mem e hy)) x hx gs hgs

theorem genuine_append {s : Server} {a b : Array (UpdateGroup Unit)} (ha : Genuine s a) (hb : Genuine s b) :
    Genuine s (a ++ b) := by
  intro g hg
  rcases Array.mem_append.mp hg with hg | hg
  · exact ha g hg
  · exact hb g hg

theorem queueGenuine_absorb {s : Server} {q : List (Entry Unit)} (h : QueueGenuine s q) {groups : Array (UpdateGroup Unit)}
    (source : Unit) (hg : Genuine s groups) : QueueGenuine s (absorb q groups source) := by
  induction q with
  | nil =>
    intro e he gs hgs
    simp [absorb] at he; subst he; simp [Entry.groups?] at hgs; subst hgs; exact hg
  | cons x rest ih =>
    cases rest with
    | nil =>
      unfold absorb
      split
      · rename_i queued sources hop
        intro e he gs hgs
        simp at he; subst he
        simp only [Entry.groups?] at hgs
        cases hgs
        exact genuine_append (h x (by simp) queued (by simp [Entry.groups?, hop])) hg
      · exact h
      · intro e he gs hgs
        rcases List.mem_cons.mp he with rfl | he
        · exact h e (by simp) gs hgs
        · simp at he; subst he; simp [Entry.groups?] at hgs; subst hgs; exact hg
    | cons y ys =>
      simp only [absorb]
      intro e he gs hgs
      rcases List.mem_cons.mp he with rfl | he
      · exact h e (by simp) gs hgs
      · exact ih (fun z hz => h z (List.mem_cons_of_mem x hz)) e he gs hgs

/-! The running head through queue operations. -/

theorem running_pop {c : State Unit} (hwf : WF c) : c.pop.running? = none := by
  unfold State.running? State.pop State.rest
  unfold WF QueueWF at hwf
  split at hwf
  · simp [*]
  · rename_i e rest hq
    rw [hq]
    cases rest with
    | nil => rfl
    | cons x xs => simp [hwf x (by simp)]

theorem head_idle {l : List (Entry Unit)} (h : Idle l) : (l.head?).bind (·.running) = none := by
  cases l with
  | nil => rfl
  | cons x xs => simp [h x (List.mem_cons_self ..)]

theorem running_replace {c : State Unit} (hwf : WF c) (op : Op Unit) : (c.replaceWith op).running? = c.running? := by
  unfold State.running? State.replaceWith
  unfold WF at hwf
  cases hq : c.queue with
  | nil => simp [mergedBarrier]
  | cons e rest =>
    rw [hq] at hwf
    have hrest : Idle rest := hwf
    have hrun : (e :: rest).filter (·.running.isSome) = if e.running.isSome then [e] else [] := by
      rw [List.filter_cons, filter_running_of_idle hrest]
    have tail := idle_replaced_tail (e :: rest) op
    simp only
    rw [hrun]
    cases he : e.running with
    | none =>
      simp only [he, Option.isSome_none, Bool.false_eq_true, ↓reduceIte, List.nil_append, List.head?_cons,
        Option.bind_some]
      exact head_idle tail
    | some ρ => simp [he]

theorem running_insertEvents (c : State Unit) (ev : Array Unit) : (c.insertEvents ev).running? = c.running? := by
  unfold State.insertEvents State.running?
  split
  · rfl
  · cases hq : c.queue with
    | nil => simp [insertBefore]
    | cons e rest =>
      unfold insertBefore
      split
      · rfl
      · rename_i hp
        have : e.running = none := by
          unfold Entry.passedByEvents at hp
          cases hr : e.running with
          | none => rfl
          | some _ => simp [hr] at hp
        simp [this]

theorem running_finish (c : State Unit) (ev : Array Unit) : (c.finish ev).state.running? = c.running? :=
  running_insertEvents c ev

theorem running_absorb (q : List (Entry Unit)) (groups : Array (UpdateGroup Unit)) (source : Unit) :
    ((absorb q groups source).head?).bind (·.running) = (q.head?).bind (·.running) := by
  cases q with
  | nil => simp [absorb]
  | cons e rest =>
    cases rest with
    | nil =>
      unfold absorb
      split <;> simp
    | cons x xs => simp [absorb]

theorem running_pushFront (c : State Unit) (op : Op Unit) : (c.pushFront op).running? = none := by
  simp [State.running?, State.pushFront]

theorem running_append (c : State Unit) (op : Op Unit) : (c.append op).running? = c.running? := by
  unfold State.running? State.append
  cases c.queue with
  | nil => simp
  | cons e rest => simp

theorem running_append_idle {c : State Unit} (hidle : c.running? = none) (op : Op Unit) :
    (c.append op).running? = none := by
  rw [running_append]; exact hidle

theorem running_map (c : State Unit) (f : Entry Unit → Entry Unit) (hf : ∀ e, (f e).running = e.running) :
    ({ c with queue := c.queue.map f } : State Unit).running? = c.running? := by
  unfold State.running?
  cases c.queue with
  | nil => rfl
  | cons e rest => simp [hf]

theorem running_joinBarrier (sub : Nat) : ∀ {q q' : List (Entry Unit)}, joinBarrier sub q = some q' →
    (q'.head?).bind (·.running) = (q.head?).bind (·.running)
  | [], _, hj => by simp [joinBarrier] at hj
  | e :: rest, q', hj => by
    unfold joinBarrier at hj
    split at hj
    · simp only [Option.some.injEq] at hj; subst hj; rfl
    · cases hr : joinBarrier sub rest with
      | none => simp [hr] at hj
      | some r => rw [hr] at hj; simp only [Option.map_some, Option.some.injEq] at hj; subst hj; rfl

/-! ### Each handler's emissions -/

/-- A batch plan from genuine groups: the first kind of `PlanSource`. -/
def BatchOk (s : Server) (P : WritePlan Unit → Prop) : Prop :=
  ∀ st gs src, Genuine s gs → P (batchPlan st gs src)

theorem emits_runPoll {s : Server} {c : State Unit} {src : Option (Running Unit)} {P : WritePlan Unit → Prop}
    (h : QueueGenuine s c.queue) (hne : c.queue ≠ []) : EmitsFrom s src P c.runPoll := by
  have hm := emits_forHead (P := P) (src := src) (c := { c with status := .catchingUp }) h hne
    (.readInputs ⟨c.nextToken⟩) (.readPollInputs ⟨c.nextToken⟩) (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
  have hann : ∀ e ∈ (if c.status == .idle then #[Effect.status .catchingUp] else (#[] : Array (Effect Unit))),
      e.token? = none := by
    intro e he; split at he <;> simp_all [Effect.token?]
  refine ⟨hm.queue, ?_, ?_, ?_, ?_⟩
  · unfold State.runPoll
    simp only [tokenCount_append, tokenCount_zero hann, Nat.zero_add]
    exact hm.one
  · intro e he het
    unfold State.runPoll at he ⊢
    simp only [Array.mem_append] at he
    rcases he with he | he
    · rw [hann e he] at het; cases het
    · exact hm.running e he het
  · intro hz
    unfold State.runPoll at hz
    simp only [tokenCount_append, tokenCount_zero hann, Nat.zero_add] at hz
    simp [State.effectForHead, tokenCount_single, Effect.token?] at hz
  · intro t p hp
    unfold State.runPoll at hp
    simp only [Array.mem_append] at hp
    rcases hp with hp | hp
    · have := hann _ hp; simp [Effect.token?] at this
    · simp [State.effectForHead] at hp

theorem queueGenuine_head {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) {gs : Array (UpdateGroup Unit)}
    {srcs : Array Unit} {rest : List (Entry Unit)} (hq : c.queue = { op := .processBatch gs srcs, running := none } :: rest) :
    Genuine s gs :=
  h ⟨.processBatch gs srcs, none⟩ (by rw [hq]; simp) gs rfl

theorem emits_runBatch {s : Server} {c : State Unit} {src : Option (Running Unit)} {P : WritePlan Unit → Prop}
    (hP : BatchOk s P) (h : QueueGenuine s c.queue) {gs : Array (UpdateGroup Unit)} {srcs : Array Unit}
    {rest : List (Entry Unit)} (hq : c.queue = { op := .processBatch gs srcs, running := none } :: rest) :
    EmitsFrom s src P (c.runBatch gs srcs) := by
  unfold State.runBatch
  split
  · rename_i stored _
    exact emits_forHead h (by rw [hq]; simp) _ (.commit ⟨c.nextToken⟩ (batchPlan stored gs srcs)) (by simp [Effect.token?])
      rfl (by intro t p hp; cases hp; exact hP stored gs srcs (queueGenuine_head h hq))
  · exact emits_runPoll (queueGenuine_replace (queueGenuine_pop h)) (by simp [State.replaceWith])

theorem emits_startPlain {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) : EmitsFrom s c.running? P c.startPlain := by
  unfold State.startPlain
  split
  · rename_i op rest hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    split
    · exact emits_runPoll h hne
    · exact emits_forHead h hne _ (.startTimer ⟨c.nextToken⟩ 0) (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
    · exact emits_forHead h hne _ (.startTimer ⟨c.nextToken⟩ c.policy.gapWaitMillis) (by simp [Effect.token?]) rfl
        (by intro t p hp; cases hp)
    · exact emits_runBatch hP h hq
    · exact emits_effectForHead h hne _ _ (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
    · exact emits_effectForHead h hne _ _ (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
    · exact emits_effectForHead h hne _ _ (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
    · exact emits_none h
  · exact emits_none h

theorem emits_start {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) : EmitsFrom s c.running? P c.start := by
  unfold State.start
  split
  · rename_i subs inc rest hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    split
    · exact emits_effectForHead h hne _ _ (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
    · have hidle : c.running? = none := by simp [State.running?, hq]
      have hpr : (c.pop.append (.stateBarrier subs inc)).running? = none := by
        rw [running_append]; exact running_pop hwf
      refine emits_src_eq (emits_startPlain hP (queueGenuine_append (queueGenuine_pop h) _ (by simp [Entry.groups?]))) ?_
      rw [hpr, hidle]
  · exact emits_startPlain hP h

theorem emits_finish_andThen {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (events : Array Unit) (src : Option (Running Unit))
    (hsrc : c.running? = src ∨ c.running? = none) : EmitsFrom s src P ((c.finish events).andThen State.start) :=
  emits_andThen (by
      intro e he
      simp only [State.finish, Array.mem_singleton] at he
      subst he; rfl)
    (by rw [running_finish]; exact hsrc)
    (emits_start hP (queueGenuine_insertEvents h events) (wf_insertEvents c events hwf))

theorem emits_restart {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (events : Array Unit) (src : Option (Running Unit))
    (hsrc : c.running? = src ∨ c.running? = none) : EmitsFrom s src P (c.restart events) := by
  unfold State.restart
  have hr : ((c.insertEvents events).replaceWith (.fetchDifference #[])).running? = c.running? := by
    rw [running_replace (wf_insertEvents c events hwf), running_insertEvents]
  have em := emits_start hP (queueGenuine_replace (queueGenuine_insertEvents h events))
    (wf_replaceWith _ _ (wf_insertEvents c events hwf))
  rw [hr] at em
  rcases hsrc with hs | hs
  · exact emits_src_eq em hs
  · exact emits_src_none (emits_src_eq em hs)

theorem emits_afterBatch {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (hidle : c.running? = none) (f : FollowUp) :
    EmitsFrom s c.running? P (c.afterBatch f) := by
  unfold State.afterBatch
  split
  · exact emits_start hP h hwf
  · exact emits_src_eq (emits_start hP (queueGenuine_append h .gapWait (by simp [Entry.groups?])) (wf_append c _ hwf))
      (by rw [running_append_idle hidle, hidle])
  · exact emits_src_eq (emits_start hP (queueGenuine_replace h) (wf_replaceWith c _ hwf)) (running_replace hwf _)

theorem batchOk_planSource (s : Server) (c : State Unit) (i : Input Unit) : BatchOk s (PlanSource s c i) :=
  fun st gs src hg => .inl ⟨st, gs, src, rfl, hg⟩

theorem emits_onLaunched {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) : EmitsFrom s c.running? P c.onLaunched := by
  unfold State.onLaunched
  exact emits_src_eq (emits_start hP (queueGenuine_replace h) (wf_replaceWith c _ hwf)) (running_replace hwf _)

theorem emits_onPushed {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) {groups : Array (UpdateGroup Unit)} (source : Unit) (hg : Genuine s groups) :
    EmitsFrom s c.running? P (c.onPushed groups source) := by
  unfold State.onPushed
  exact emits_src_eq (emits_start hP (queueGenuine_absorb h source hg) (wf_absorb c groups source hwf))
    (running_absorb c.queue groups source)

theorem emits_onPollInputs {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (h : QueueGenuine s c.queue)
    (i : PollInputs) : EmitsFrom s c.running? P (c.onPollInputs i) := by
  unfold State.onPollInputs
  split
  · rename_i op t rest hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    split
    · exact emits_forHead (c := { c with stored := i.stored }) h hne _ (.send ⟨c.nextToken⟩ _) (by simp [Effect.token?])
        ⟨rfl, rfl⟩ (by intro t p hp; cases hp)
    · exact emits_forHead (c := { c with stored := i.stored }) h hne _ (.send ⟨c.nextToken⟩ _) (by simp [Effect.token?])
        ⟨rfl, rfl⟩ (by intro t p hp; cases hp)
  · exact emits_none h

theorem emits_onTimer {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) : EmitsFrom s c.running? P c.onTimer := by
  unfold State.onTimer
  split
  · rename_i gs srcs t rest hq
    apply emits_src_none
    refine emits_src_eq (emits_start hP (queueGenuine_pushFront (queueGenuine_pop h) _ ?_) (wf_pushFront_pop c _ hwf))
      (running_pushFront _ _)
    intro gs' hgs'
    simp only [Entry.groups?, Option.some.injEq] at hgs'
    subst hgs'
    exact h ⟨.batchUpdates gs srcs, some (.timer t)⟩ (by rw [hq]; simp) gs rfl
  · apply emits_src_none
    exact emits_src_eq (emits_start hP (queueGenuine_replace (queueGenuine_pop h)) (wf_replaceWith _ _ (wf_pop c hwf)))
      (by rw [running_replace (wf_pop c hwf), running_pop hwf])
  · rename_i op t request failures rest hq
    exact emits_forHead h (by rw [hq]; simp) _ (.send ⟨c.nextToken⟩ request) (by simp [Effect.token?]) ⟨rfl, rfl⟩
      (by intro t p hp; cases hp)
  · rename_i op t pts rest hq
    exact emits_effectForHead h (by rw [hq]; simp) _ _ (by simp [Effect.token?]) ⟨rfl, rfl⟩ (by intro t p hp; cases hp)
  · exact emits_none h

theorem emits_onAnswered {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (_hwf : WF c) {t : Token}
    (ht : c.awaits t = true) (a : Answer Unit) :
    EmitsFrom s c.running? (PlanSource s c (.answered t a)) (c.onAnswered a) := by
  unfold State.onAnswered
  split
  · rename_i op t' basis limit failures rest hq
    have htt : t' = t := by
      unfold State.awaits at ht; rw [hq] at ht; simpa [Running.token] using ht
    subst htt
    have hrun : c.running? = some (.request t' (.getDifference basis limit) failures) := by simp [State.running?, hq]
    have hne : c.queue ≠ [] := by rw [hq]; simp
    unfold State.onDifferenceAnswer
    split
    · unfold State.onTooLong
      exact emits_effectForHead (c := { c with resets := c.resets + 1 }) h hne _ _ (by simp [Effect.token?]) rfl
        (by intro t p hp; cases hp)
    · split
      · rename_i plan hplan
        exact emits_forHead h hne _ (.commit ⟨c.nextToken⟩ plan) (by simp [Effect.token?]) rfl
          (by intro t p hp; cases hp; exact .inr ⟨t', a, basis, limit, failures, rfl, hrun, .inl hplan⟩)
      · split
        · unfold State.endChain
          exact emits_effectForHead (c := { c with resets := 0 }) h hne _ _ (by simp [Effect.token?]) rfl
            (by intro t p hp; cases hp)
        · exact emits_forHead h hne _ (.startTimer ⟨c.nextToken⟩ (retryDelay (failures + 1))) (by simp [Effect.token?])
            rfl (by intro t p hp; cases hp)
  · rename_i op t' _ _ failures rest hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    unfold State.onFirstPageAnswer
    split
    · rename_i st
      exact emits_effectForHead h hne _ (.firstLaunchCommit ⟨c.nextToken⟩ t' st) (by simp [Effect.token?])
        ⟨rfl, rfl, rfl⟩
        (by intro t p hp; cases hp)
    · exact emits_forHead h hne _ (.startTimer ⟨c.nextToken⟩ (retryDelay (failures + 1))) (by simp [Effect.token?])
        rfl (by intro t p hp; cases hp)
  · exact emits_none h

theorem emits_onResetDone {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (st : Option AccountState) : EmitsFrom s c.running? P (c.onResetDone st) := by
  unfold State.onResetDone
  split
  · apply emits_src_none
    exact emits_src_eq (emits_start hP (queueGenuine_pushFront (c := { c.pop with stored := st }) (queueGenuine_pop h) _
      (by simp [Entry.groups?])) (wf_pushFront_pop c _ hwf)) (running_pushFront _ _)
  · rename_i op t st0 f rest hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    unfold State.onFirstLaunchCommitDone
    split
    · rename_i x
      apply emits_src_none
      exact emits_src_eq (emits_start hP (queueGenuine_pushFront (c := { c.pop with stored := some x, resets := 0 })
        (queueGenuine_pop h) _ (by simp [Entry.groups?])) (wf_pushFront_pop c _ hwf)) (running_pushFront _ _)
    · exact emits_forHead (c := { c with stored := none }) h hne _ (.startTimer ⟨c.nextToken⟩ (retryDelay (f + 1)))
        (by simp [Effect.token?]) rfl (by intro t p hp; cases hp)
  · exact emits_none h

theorem emits_onCommitted {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (r : CommitResult Unit) :
    EmitsFrom s c.running? P (c.onCommitted r) := by
  have hpq : QueueGenuine s c.pop.queue := queueGenuine_pop h
  have hpw : WF c.pop := wf_pop c hwf
  have hpr : c.pop.running? = none := running_pop hwf
  have notWritten : ∀ after found, EmitsFrom s c.running? P (c.onNotWritten after found) := by
    intro after found
    unfold State.onNotWritten
    dsimp only
    split
    · exact emits_restart (c := { c.pop with stored := found }) hP hpq hpw _ _ (.inr hpr)
    · exact emits_restart (c := { c.pop with stored := found, resets := 0 }) hP hpq hpw _ _ (.inr hpr)
    · exact emits_src_none (emits_src_eq (emits_start (c := { c.pop with stored := found }) hP hpq hpw) hpr)
  unfold State.onCommitted
  split
  · rename_i op t after rest events fp hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    unfold State.onApplied
    split
    · rename_i followUp state
      have hq' := queueGenuine_insertEvents (c := { c.pop with stored := state.or c.stored }) hpq events.toArray
      have hw' := wf_insertEvents { c.pop with stored := state.or c.stored } events.toArray hpw
      have hr' : (({ c.pop with stored := state.or c.stored } : State Unit).insertEvents events.toArray).running? = none := by
        rw [running_insertEvents]; exact hpr
      exact emits_src_none (emits_src_eq (emits_afterBatch hP hq' hw' hr' _) hr')
    · rename_i isSlice gathered state
      dsimp only
      split
      · exact emits_src_none (emits_src_eq (emits_start (c := ({ c with stored := some state, resets := 0 } : State Unit).pop.pushFront
          (.fetchDifference (gathered ++ events.toArray))) hP (queueGenuine_pushFront (c := ({ c with stored := some state, resets := 0 } : State Unit).pop)
          hpq _ (by simp [Entry.groups?])) (wf_pushFront_pop c _ hwf)) (running_pushFront _ _))
      · unfold State.endChain
        exact emits_effectForHead (c := { c with stored := some state, resets := 0 }) h hne _ _ (by simp [Effect.token?])
          rfl (by intro t p hp; cases hp)
    · have hq' := queueGenuine_insertEvents hpq events.toArray
      have hr' : (c.pop.insertEvents events.toArray).running? = none := by rw [running_insertEvents]; exact hpr
      exact emits_src_none (emits_src_eq (emits_start hP hq' (wf_insertEvents _ _ hpw)) hr')
  · exact notWritten _ _
  · exact notWritten _ _
  · exact emits_none h

theorem emits_onChainEnded {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (taken : Bool) : EmitsFrom s c.running? P (c.onChainEnded taken) := by
  have hpq : QueueGenuine s c.pop.queue := queueGenuine_pop h
  have hpr : c.pop.running? = none := running_pop hwf
  unfold State.onChainEnded
  split
  · split
    · split
      · exact emits_finish_andThen (c := { c.pop with channelResets := .none }) hP hpq (wf_pop c hwf) _ _ (.inr hpr)
      · exact emits_src_none (emits_src_eq (emits_start hP
          (queueGenuine_insertEvents (c := { c.pop with channelResets := .awaiting }) hpq _)
          (wf_insertEvents _ _ (wf_pop c hwf))) (by rw [running_insertEvents]; exact hpr))
    · exact emits_finish_andThen hP hpq (wf_pop c hwf) _ _ (.inr hpr)
  · exact emits_none h

theorem emits_onChannelResetsEnded {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (ev : Option Unit) : EmitsFrom s c.running? P (c.onChannelResetsEnded ev) := by
  unfold State.onChannelResetsEnded
  split
  · exact emits_none (c := { c with channelResets := .endedEarly ev }) h
  · split
    · exact emits_finish_andThen (c := { c with channelResets := .none }) hP h hwf _ _ (.inl rfl)
    · exact emits_none h

theorem emits_onDispatched {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (inc : Option Unit) : EmitsFrom s c.running? P (c.onDispatched inc) := by
  unfold State.onDispatched
  split
  · have hq' := queueGenuine_map (queueGenuine_pop h) (Entry.withIncoming inc.toArray) (groups_withIncoming _)
    have hr' : ({ c.pop with queue := c.pop.queue.map (Entry.withIncoming inc.toArray) } : State Unit).running? = none := by
      rw [running_map c.pop _ (withIncoming_running _)]; exact running_pop hwf
    exact emits_src_none (emits_src_eq (emits_start (c := { c.pop with queue := c.pop.queue.map (Entry.withIncoming inc.toArray) })
      hP hq' (queueWF_map _ (withIncoming_running _) _ (wf_pop c hwf))) hr')
  · exact emits_none h

theorem emits_onCustomDone {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) : EmitsFrom s c.running? P c.onCustomDone := by
  unfold State.onCustomDone
  split
  · exact emits_src_none (emits_src_eq (emits_start hP (queueGenuine_pop h) (wf_pop c hwf)) (running_pop hwf))
  · exact emits_none h

theorem emits_appendStart {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (op : Op Unit) (hop : Entry.groups? ⟨op, none⟩ = none) :
    EmitsFrom s c.running? P (c.append op).start :=
  emits_src_eq (emits_start hP (queueGenuine_append h op (by rw [hop]; intro gs hgs; cases hgs)) (wf_append c op hwf))
    (running_append c op)

theorem emits_onBarrierAdded {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (sub : Nat) : EmitsFrom s c.running? P (c.onBarrierAdded sub) := by
  unfold State.onBarrierAdded
  split
  · rename_i q hj
    exact emits_src_eq (emits_none (c := { c with queue := q }) (queueGenuine_joinBarrier sub hj h))
      (by unfold State.running?; exact running_joinBarrier sub hj)
  · exact emits_appendStart hP h hwf _ rfl

theorem emits_onProbed {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) : EmitsFrom s c.running? P c.onProbed := by
  have hpr : c.pop.running? = none := running_pop hwf
  unfold State.onProbed
  split
  · split
    · refine ⟨queueGenuine_pop h, by simp [tokenCount_single, Effect.token?], ?_, fun _ => .inr hpr, ?_⟩
      · intro e he het; simp at he; subst he; simp [Effect.token?] at het
      · intro t p hp; simp at hp
    · exact emits_src_none (emits_src_eq (emits_start hP (queueGenuine_append (queueGenuine_pop h) _
        (by simp [Entry.groups?])) (wf_append _ _ (wf_pop c hwf))) (by rw [running_append]; exact hpr))
  · exact emits_none h

/-- What one core step emits and leaves. -/
theorem emits_step {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (hwf : WF c) (i : Input Unit)
    (hi : ∀ gs src, i = .pushed gs src → Genuine s gs) : EmitsFrom s c.running? (PlanSource s c i) (c.step i) := by
  have hP := batchOk_planSource s c i
  unfold State.step
  split
  · exact emits_onLaunched hP h hwf
  · exact emits_src_eq (emits_none (c := { c with stored := _ }) h) rfl
  · rename_i groups source
    exact emits_onPushed hP h hwf source (hi groups source rfl)
  · split
    · exact emits_onPollInputs h _
    · exact emits_none h
  · rename_i t a
    split
    · rename_i ht
      exact emits_onAnswered h hwf ht a
    · exact emits_none h
  · split
    · exact emits_onCommitted hP h hwf _
    · exact emits_none h
  · split
    · exact emits_onTimer hP h hwf
    · exact emits_none h
  · split
    · exact emits_onResetDone hP h hwf _
    · exact emits_none h
  · split
    · exact emits_onDispatched hP h hwf _
    · exact emits_none h
  · split
    · exact emits_onChainEnded hP h hwf _
    · exact emits_none h
  · exact emits_onChannelResetsEnded hP h hwf _
  · exact emits_appendStart hP h hwf _ rfl
  · split
    · exact emits_onCustomDone hP h hwf
    · exact emits_none h
  · exact emits_onBarrierAdded hP h hwf _
  · exact emits_src_eq (emits_none (c := { c with queue := c.queue.map (Entry.withoutSubscriber _) })
      (queueGenuine_map h _ (groups_withoutSubscriber _))) (running_map c _ (withoutSubscriber_running _))
  · split
    · exact emits_onProbed hP h hwf
    · exact emits_none h
  · exact emits_appendStart hP h hwf _ rfl

/-! ### The extension's rows -/

theorem emits_extensionEnd {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (src : Option (Running Unit)) : EmitsFrom s src P c.extensionEnd :=
  emits_finish_andThen (c := { c.pop with resets := 0 }) hP (queueGenuine_pop h) (wf_pop c hwf) #[] src
    (.inr (running_pop hwf))

theorem emits_extensionOnPollInputs {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (i : PollInputs) : EmitsFrom s c.running? P (c.extensionOnPollInputs i) := by
  unfold State.extensionOnPollInputs
  split
  · rename_i op t rest hq
    have hne : c.queue ≠ [] := by rw [hq]; simp
    split
    · exact emits_forHead (c := { c with stored := i.stored }) h hne _ (.send ⟨c.nextToken⟩ _) (by simp [Effect.token?])
        ⟨rfl, rfl⟩ (by intro t p hp; cases hp)
    · exact emits_extensionEnd (c := { c with stored := i.stored }) hP h hwf _
  · exact emits_none h

theorem emits_extensionOnAnswered {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (hwf : WF c) {t : Token}
    (ht : c.awaits t = true) (a : Answer Unit) :
    EmitsFrom s c.running? (PlanSource s c (.answered t a)) (c.extensionOnAnswered a) := by
  have hP := batchOk_planSource s c (.answered t a)
  unfold State.extensionOnAnswered
  split
  · rename_i op t' basis limit failures rest hq
    have htt : t' = t := by
      unfold State.awaits at ht; rw [hq] at ht; simpa [Running.token] using ht
    subst htt
    have hrun : c.running? = some (.request t' (.getDifference basis limit) failures) := by simp [State.running?, hq]
    have hne : c.queue ≠ [] := by rw [hq]; simp
    unfold State.extensionOnDifferenceAnswer
    split
    · exact emits_extensionEnd hP h hwf _
    · split
      · rename_i plan hplan
        exact emits_forHead h hne _ (.commit ⟨c.nextToken⟩ plan) (by simp [Effect.token?]) rfl
          (by intro t p hp; cases hp; exact .inr ⟨t', a, basis, limit, failures, rfl, hrun, .inr hplan⟩)
      · split
        · exact emits_extensionEnd hP h hwf _
        · exact emits_forHead h hne _ (.startTimer ⟨c.nextToken⟩ (retryDelay (failures + 1))) (by simp [Effect.token?])
            rfl (by intro t p hp; cases hp)
  · exact emits_extensionEnd hP h hwf _
  · exact emits_none h

theorem emits_extensionOnCommitted {s : Server} {c : State Unit} {P : WritePlan Unit → Prop} (hP : BatchOk s P)
    (h : QueueGenuine s c.queue) (hwf : WF c) (r : CommitResult Unit) :
    EmitsFrom s c.running? P (c.extensionOnCommitted r) := by
  have hpq : QueueGenuine s c.pop.queue := queueGenuine_pop h
  have hpw : WF c.pop := wf_pop c hwf
  have hpr : c.pop.running? = none := running_pop hwf
  unfold State.extensionOnCommitted
  split
  · rename_i hq
    split
    · exact emits_src_none (emits_src_eq (emits_start (c := ({ c with stored := some _, resets := 0 } : State Unit).pop.pushFront
        (.fetchDifference #[])) hP (queueGenuine_pushFront (c := ({ c with stored := some _, resets := 0 } : State Unit).pop)
        hpq _ (by simp [Entry.groups?])) (wf_pushFront_pop c _ hwf)) (running_pushFront _ _))
    · exact emits_extensionEnd (c := { c with stored := some _, resets := 0 }) hP h hwf _
  · exact emits_restart (c := { c.pop with stored := _, resets := 0 }) hP hpq hpw _ _ (.inr hpr)
  · exact emits_restart (c := { c.pop with resets := 0 }) hP hpq hpw _ _ (.inr hpr)
  · exact emits_onCommitted hP h hwf _

theorem emits_stepExtension {s : Server} {c : State Unit} (h : QueueGenuine s c.queue) (hwf : WF c) (i : Input Unit)
    (hi : ∀ gs src, i = .pushed gs src → Genuine s gs) :
    EmitsFrom s c.running? (PlanSource s c i) (c.stepExtension i) := by
  have hP := batchOk_planSource s c i
  unfold State.stepExtension
  split
  · split
    · exact emits_extensionOnPollInputs hP h hwf _
    · exact emits_none h
  · rename_i t a
    split
    · rename_i ht; exact emits_extensionOnAnswered h hwf ht a
    · exact emits_none h
  · split
    · exact emits_extensionOnCommitted hP h hwf _
    · exact emits_none h
  · exact emits_step h hwf _ hi

/-- The input the running head waits for. -/
def Addressed : Running Unit → Input Unit → Prop
  | .readInputs t, .pollInputs t' _ => t = t'
  | .request t _ _, .answered t' _ => t = t'
  | .commit t _, .committed t' _ => t = t'
  | .timer t, .timerFired t' => t = t'
  | .retry t _ _, .timerFired t' => t = t'
  | .resetWait t _, .timerFired t' => t = t'
  | .reset t _, .resetDone t' _ => t = t'
  | .firstLaunchCommit t _ _ _, .resetDone t' _ => t = t'
  | .endChain t _, .chainEnded t' _ => t = t'
  | .dispatch t, .dispatched t' _ => t = t'
  | .custom t, .customDone t' => t = t'
  | .probe t, .probed t' => t = t'
  | _, _ => False

theorem startPlain_running {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) :
    c.startPlain = Stepped.none c := by
  unfold State.startPlain
  unfold State.running? at h
  split
  · rename_i op rest hq; rw [hq] at h; simp at h
  · rfl

theorem start_running {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) : c.start = Stepped.none c := by
  unfold State.start
  split
  · rename_i subs inc rest hq; unfold State.running? at h; rw [hq] at h; simp at h
  · exact startPlain_running h

theorem awaits_token {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) {t : Token}
    (ht : c.awaits t = true) : ρ.token = t := by
  unfold State.awaits at ht; unfold State.running? at h
  split at ht
  · rename_i r rest hq; rw [hq] at h; simp at h; subst h; simpa using ht
  · cases ht

/-- No token effect, the head running as it was. -/
def KeepsRunning (ρ : Running Unit) (r : Stepped Unit) : Prop :=
  r.state.running? = some ρ ∧ ∀ e ∈ r.effects, e.token? = none

theorem keeps_none {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) : KeepsRunning ρ (Stepped.none c) :=
  ⟨h, by simp [Stepped.none]⟩

theorem keeps_start {c' : State Unit} {ρ : Running Unit} (h : c'.running? = some ρ) : KeepsRunning ρ c'.start := by
  rw [start_running h]; exact ⟨h, by simp [Stepped.none]⟩

theorem keeps_finish_start {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) (ev : Array Unit) :
    KeepsRunning ρ ((c.finish ev).andThen State.start) := by
  have hf : (c.finish ev).state.running? = some ρ := by rw [running_finish]; exact h
  refine ⟨?_, ?_⟩
  · simp only [Stepped.andThen]; rw [start_running hf]; exact hf
  · intro x hx
    simp only [Stepped.andThen, Array.mem_append] at hx
    rcases hx with hx | hx
    · simp [State.finish] at hx; subst hx; rfl
    · rw [start_running hf] at hx; simp [Stepped.none] at hx

/-- An input not addressed to the running head leaves it running and emits no token effect. -/
theorem step_keeps_running {c : State Unit} (hwf : WF c) {ρ : Running Unit} (h : c.running? = some ρ)
    (i : Input Unit) (hna : ¬ Addressed ρ i) :
    (c.step i).state.running? = some ρ ∧ ∀ e ∈ (c.step i).effects, e.token? = none := by
  have hq : ∃ e rest, c.queue = e :: rest ∧ e.running = some ρ := by
    unfold State.running? at h
    cases hq : c.queue with
    | nil => rw [hq] at h; simp at h
    | cons e rest => rw [hq] at h; exact ⟨e, rest, rfl, by simpa using h⟩
  obtain ⟨e, rest, hq, he⟩ := hq
  have none_keeps : KeepsRunning ρ (Stepped.none c) := keeps_none h
  unfold State.step
  split
  · unfold State.onLaunched
    exact keeps_start (by rw [running_replace hwf]; exact h)
  · exact keeps_none (c := { c with stored := _ }) h
  · unfold State.onPushed
    exact keeps_start (by unfold State.running?; rw [running_absorb]; exact h)
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.onPollInputs
      rw [hq]
      split
      · rename_i op' t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.onAnswered
      rw [hq]
      split
      · rename_i op' t' basis l f rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' f rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.onCommitted
      rw [hq]
      split
      · rename_i op' t' after rest' events fp hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' after rest' found hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' after rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t ht
      have htok := awaits_token h ht
      unfold State.onTimer
      rw [hq]
      split
      · rename_i gs srcs t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' req f rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' pts rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.onResetDone
      rw [hq]
      split
      · rename_i op' t' pts rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' st' f rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.onDispatched
      rw [hq]
      split
      · rename_i op' t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.onChainEnded
      rw [hq]
      split
      · rename_i op' t' events rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · unfold State.onChannelResetsEnded
    split
    · exact keeps_none (c := { c with channelResets := _ }) h
    · split
      · exact keeps_finish_start (c := { c with channelResets := .none }) h _
      · exact none_keeps
  · exact keeps_start (by rw [running_append]; exact h)
  · split
    · rename_i t ht
      have htok := awaits_token h ht
      unfold State.onCustomDone
      rw [hq]
      split
      · rename_i op' t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · unfold State.onBarrierAdded
    split
    · rename_i q hj
      exact keeps_none (c := { c with queue := q }) (by unfold State.running?; rw [running_joinBarrier _ hj]; exact h)
    · exact keeps_start (by rw [running_append]; exact h)
  · exact keeps_none (c := { c with queue := _ }) (by rw [running_map c _ (withoutSubscriber_running _)]; exact h)
  · split
    · rename_i t ht
      have htok := awaits_token h ht
      unfold State.onProbed
      rw [hq]
      split
      · rename_i subs inc t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · exact keeps_start (by rw [running_append]; exact h)

/-- The extension's step, likewise. -/
theorem stepExtension_keeps_running {c : State Unit} (hwf : WF c) {ρ : Running Unit} (h : c.running? = some ρ)
    (i : Input Unit) (hna : ¬ Addressed ρ i) :
    (c.stepExtension i).state.running? = some ρ ∧ ∀ e ∈ (c.stepExtension i).effects, e.token? = none := by
  have hq : ∃ e rest, c.queue = e :: rest ∧ e.running = some ρ := by
    unfold State.running? at h
    cases hq : c.queue with
    | nil => rw [hq] at h; simp at h
    | cons e rest => rw [hq] at h; exact ⟨e, rest, rfl, by simpa using h⟩
  obtain ⟨e, rest, hq, he⟩ := hq
  have none_keeps : KeepsRunning ρ (Stepped.none c) := keeps_none h
  unfold State.stepExtension
  split
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.extensionOnPollInputs
      rw [hq]
      split
      · rename_i op' t' rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      unfold State.extensionOnAnswered
      rw [hq]
      split
      · rename_i op' t' basis l f rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · rename_i op' t' f rest' hq'
        cases hq'; cases he
        exact absurd (by simp [Running.token] at htok; exact htok) hna
      · exact none_keeps
    · exact none_keeps
  · split
    · rename_i t _ ht
      have htok := awaits_token h ht
      have hnc : ∀ t' a, ρ = .commit t' a → False := by
        intro t' a hρ; subst hρ
        exact hna (by simp [Running.token] at htok; simp [Addressed, htok])
      unfold State.extensionOnCommitted
      rw [hq]
      split
      · rename_i hq'; cases hq'; exact (hnc _ _ (Option.some.inj he).symm).elim
      · rename_i hq'; cases hq'; exact (hnc _ _ (Option.some.inj he).symm).elim
      · rename_i hq'; cases hq'; exact (hnc _ _ (Option.some.inj he).symm).elim
      · unfold State.onCommitted
        split
        · exfalso; simp_all; obtain ⟨h1, _⟩ := hq; subst h1; exact hnc _ _ (Option.some.inj he).symm
        · exfalso; simp_all; obtain ⟨h1, _⟩ := hq; subst h1; exact hnc _ _ (Option.some.inj he).symm
        · exfalso; simp_all; obtain ⟨h1, _⟩ := hq; subst h1; exact hnc _ _ (Option.some.inj he).symm
        · exact none_keeps
    · exact none_keeps
  · exact step_keeps_running hwf h _ hna

/-- The running head's reply pts is at most the bound. -/
theorem rb_running {B : Nat} {c : State Unit} (h : ReplyProofs.RB B c) {ρ : Running Unit} (hr : c.running? = some ρ) :
    ∀ P, ρ.replyPts? = some P → P ≤ B := by
  intro P hP
  unfold State.running? at hr
  cases hq : c.queue with
  | nil => rw [hq] at hr; cases hr
  | cons e rest =>
    rw [hq] at hr
    exact h e (by rw [hq]; exact List.mem_cons_self ..) ρ hr P hP

/-! ### The world's invariant

In parts, so that each move proves only the parts it changes: a core's clauses over the lists that hold what it has
in flight (`CoreInv`, `Proc`: the app's and the extension's are the same clauses), the store's (`StoreInv`), and the
account resets in flight (`ResetsInv`). -/


section

def _root_.SyncCore.Account.Effect.isCommit : Effect Unit → Bool
  | .commit _ _ | .replayPrebuilt _ _ => true
  | _ => false

def _root_.SyncCore.Account.Input.isCommitted : Input Unit → Bool
  | .committed _ _ => true
  | _ => false

def _root_.SyncCore.Account.Input.token? : Input Unit → Option Token
  | .pollInputs t _ | .answered t _ | .committed t _ | .timerFired t | .resetDone t _ | .dispatched t _
  | .chainEnded t _ | .customDone t | .probed t => some t
  | _ => none

/-- Commits on their way: emitted and not performed, or performed with their result not yet delivered. -/
def inFlight (effects : List (Effect Unit)) (inbox : List (Input Unit)) : Nat :=
  (effects.filter Effect.isCommit).length + (inbox.filter Input.isCommitted).length

/-- An answer to a getDifference from `basis` with `limit`: a failure or a first launch's batch's answer (no plan comes
of either, M8b), or the answer of a server the current one extends. -/
def AnswerOk (s : Server) (limits : Limits) (basis : AccountState) (limit : Option Nat) (a : Answer Unit) : Prop :=
  ((∃ e, a = .failed e) ∨ ∃ st, a = .firstPage st) ∨
  ∃ shape s₀, ServerReachable shape s₀ ∧ Extends s₀ s ∧
    (s₀.difference limits basis.pts limit).toAnswer = some a

/-- A plan the store can take: a genuine batch, or an answer's (the app's plan or the extension's). A first launch writes
through its reset, not a plan (M8a). -/
def PlanOk (s : Server) (limits : Limits) (p : WritePlan Unit) : Prop :=
  (∃ st gs src, p = batchPlan st gs src ∧ Genuine s gs) ∨
  (∃ basis limit a, (differencePlan basis a = some p ∨ extensionDifferencePlan basis a = some p) ∧
    AnswerOk s limits basis limit a)

/-- A core's clauses, given the lists that hold what it has in flight. -/
structure CoreInv (s : Server) (limits : Limits) (E : List (Effect Unit)) (R : List (Token × Request))
    (I : List (Input Unit)) (T : List Token) (c : State Unit) : Prop where
  wf : WF c
  queue : QueueGenuine s c.queue
  freshEffects : ∀ e ∈ E, ∀ t, e.token? = some t → t.n < c.nextToken
  freshRequests : ∀ r ∈ R, r.1.n < c.nextToken
  freshInbox : ∀ i ∈ I, ∀ t, i.token? = some t → t.n < c.nextToken
  freshTimers : ∀ t ∈ T, t.n < c.nextToken
  sends : ∀ t r, Effect.send t r ∈ E → ∀ r' f, c.running? = some (.request t r' f) → r = r'
  requests : ∀ t r, (t, r) ∈ R → ∀ r' f, c.running? = some (.request t r' f) → r = r'
  answers : ∀ t a, Input.answered t a ∈ I → ∀ basis limit f,
    c.running? = some (.request t (.getDifference basis limit) f) → AnswerOk s limits basis limit a
  inFlight : inFlight E I ≤ 1
  commitHead : ∀ t p, Effect.commit t p ∈ E → (∃ a, c.running? = some (.commit t a)) ∧ PlanOk s limits p
  prebuiltHead : ∀ t f, Effect.replayPrebuilt t f ∈ E → ∃ a, c.running? = some (.commit t a)
  committedHead : ∀ t r, Input.committed t r ∈ I → ∃ a, c.running? = some (.commit t a)
  replyBound : RB s.pts c
  resetEffects : ∀ t P, Effect.resetAccount t P ∈ E → P ≤ s.pts
  tooLong : ∀ t P, Input.answered t (.differenceTooLong P) ∈ I → P ≤ s.pts
  /-- A first launch's commit's state, and the batches' answers, are at most the server's (M8a). -/
  firstEffects : ∀ t b st, Effect.firstLaunchCommit t b st ∈ E → st.pts ≤ s.pts
  stateAnswers : ∀ t st, Input.answered t (.firstPage st) ∈ I → st.pts ≤ s.pts

/-- A process (the app or the extension): its inbox holds results, nothing is in flight without its core. -/
structure Proc (s : Server) (limits : Limits) (core : Option (State Unit)) (E : List (Effect Unit))
    (R : List (Token × Request)) (I : List (Input Unit)) (T : List Token) : Prop where
  tokens : ∀ x ∈ I, x.token?.isSome
  idle : core = none → E = [] ∧ R = [] ∧ I = [] ∧ T = []
  inv : ∀ c, core = some c → CoreInv s limits E R I T c

structure StoreInv (store : Store) (s : Server) : Prop where
  agrees : AgreesH store s
  peers : PeersTrue store s
  keys : KeysNodup store
  ptsLe : store.pts ≤ s.pts

/-- An answered account reset: the dialogs of a server the current one extends, at or past its reply pts, with a page
of them listed (M8a). -/
def ResetAnswerOk (s : Server) (x : Token × Nat × List ResetTop) : Prop :=
  ∃ shape sa, shape.chats.Nodup ∧ ServerReachable shape sa ∧ ServerReachable shape s ∧
    Extends sa s ∧ x.2.1 ≤ sa.pts ∧ ∃ listed, x.2.2 = pageTops sa listed

/-- An answered first launch's reset (M8a): the dialogs of a server the current one extends, at or past getState's
pts, with a page of them listed. -/
def FirstAnswerOk (s : Server) (x : Token × AccountState × List ResetTop) : Prop :=
  ∃ shape sa, shape.chats.Nodup ∧ ServerReachable shape sa ∧ ServerReachable shape s ∧
    Extends sa s ∧ x.2.1.pts ≤ sa.pts ∧ ∃ listed, x.2.2 = pageTops sa listed

structure ResetsInv (s : Server) (core : Option (State Unit)) (resets : List (Token × Nat))
    (answers : List (Token × Nat × List ResetTop)) (firsts : List (Token × AccountState))
    (firstAnswers : List (Token × AccountState × List ResetTop))
    (pages : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop))) : Prop where
  idle : core = none → resets = [] ∧ answers = []
  freshResets : ∀ c, core = some c → ∀ x ∈ resets, x.1.n < c.nextToken
  freshAnswers : ∀ c, core = some c → ∀ x ∈ answers, x.1.n < c.nextToken
  replyLe : ∀ x ∈ resets, x.2 ≤ s.pts
  answersOk : ∀ x ∈ answers, ResetAnswerOk s x
  /-- The first launches' resets in flight (M8a), as the account resets'. -/
  firstIdle : core = none → firsts = [] ∧ firstAnswers = []
  freshFirsts : ∀ c, core = some c → ∀ x ∈ firsts, x.1.n < c.nextToken
  freshFirstAnswers : ∀ c, core = some c → ∀ x ∈ firstAnswers, x.1.n < c.nextToken
  firstLe : ∀ x ∈ firsts, x.2.pts ≤ s.pts
  firstAnswersOk : ∀ x ∈ firstAnswers, FirstAnswerOk s x
  /-- The pages a batch's answer holds (M8b): computed after its state, as a first launch's commit takes them. -/
  pagesOk : ∀ x ∈ pages, FirstAnswerOk s (x.1, x.2.1, x.2.2.1)

structure Inv (w : World) : Prop where
  shape : ∃ shape, shape.chats.Nodup ∧ ServerReachable shape w.server
  store : StoreInv w.store w.server
  pushes : ∀ p ∈ w.pushes, Genuine w.server p
  app : Proc w.server w.limits w.core w.effects w.requests w.inbox w.timers
  ext : Proc w.server w.limits w.ext w.extEffects w.extRequests w.extInbox w.extTimers
  resets : ResetsInv w.server w.core w.accountResets w.accountResetAnswers w.firstLaunches w.firstLaunchAnswers
    w.batchPages

theorem Inv.agrees {w : World} (inv : Inv w) : Agrees w.store w.server := by
  obtain ⟨shape, _, h⟩ := inv.shape
  exact agrees_of_agreesH h inv.store.agrees inv.store.peers

theorem inFlight_zero {effects : List (Effect Unit)} {inbox : List (Input Unit)}
    (he : ∀ e ∈ effects, e.isCommit = false) (hi : ∀ i ∈ inbox, i.isCommitted = false) : inFlight effects inbox = 0 := by
  unfold inFlight
  rw [List.length_eq_zero_iff.mpr (List.filter_eq_nil_iff.mpr (fun e h => by simp [he e h])),
    List.length_eq_zero_iff.mpr (List.filter_eq_nil_iff.mpr (fun e h => by simp [hi e h]))]

/-- Without a commit at the head, nothing is in flight. -/
theorem inFlight_idle {s : Server} {l : Limits} {E R I T} {c : State Unit} (ci : CoreInv s l E R I T c)
    (h : ∀ t a, c.running? ≠ some (.commit t a)) : inFlight E I = 0 := by
  apply inFlight_zero
  · intro e he
    cases e with
    | commit t p => obtain ⟨⟨a, ha⟩, _⟩ := ci.commitHead t p he; exact absurd ha (h t a)
    | replayPrebuilt t f => obtain ⟨a, ha⟩ := ci.prebuiltHead t f he; exact absurd ha (h t a)
    | _ => rfl
  · intro i hi
    cases i with
    | committed t r => obtain ⟨a, ha⟩ := ci.committedHead t r hi; exact absurd ha (h t a)
    | _ => rfl

theorem Matches.token {ρ : Running Unit} {e : Effect Unit} (h : Matches ρ e) : e.token? = some ρ.token := by
  cases ρ <;> cases e <;> simp_all [Matches, Effect.token?, Running.token]

theorem filter_length_append_zero {α : Type} (l m : List α) (p : α → Bool) (hm : ∀ x ∈ m, p x = false) :
    ((l ++ m).filter p).length = (l.filter p).length := by
  have : m.filter p = [] := List.filter_eq_nil_iff.mpr (fun x hx => by simp [hm x hx])
  simp [List.filter_append, this]

theorem commits_le_tokens (l : List (Effect Unit)) :
    (l.filter Effect.isCommit).length ≤ (l.filter (fun e => e.token?.isSome)).length := by
  rw [← List.countP_eq_length_filter, ← List.countP_eq_length_filter]
  apply List.countP_mono_left
  intro e _ h
  cases e <;> simp_all [Effect.isCommit, Effect.token?]

/-- A core step keeps the core's clauses, given the input (taken from the inbox, or a push) and what is left. `st` is
the step (the app's `step`, the extension's `stepExtension`), with the facts both steps have. -/
theorem coreInv_step {s : Server} {l : Limits} {E R I T : _} {I' : List (Input Unit)} {c : State Unit}
    (ci : CoreInv s l E R I T c) (i : Input Unit) (st : Stepped Unit)
    (em : EmitsFrom s c.running? (PlanSource s c i) st) (fr : FreshFrom c.nextToken st) (wf' : WF st.state)
    (keeps : ∀ ρ, c.running? = some ρ → ¬ Addressed ρ i →
      st.state.running? = some ρ ∧ ∀ e ∈ st.effects, e.token? = none)
    (cb : CB s.pts st)
    (hans : ∀ t a, i = .answered t a → ∀ basis limit f,
      c.running? = some (.request t (.getDifference basis limit) f) → AnswerOk s l basis limit a)
    (hsub : ∀ x ∈ I', x ∈ I)
    (hcount : (I'.filter Input.isCommitted).length + (if i.isCommitted then 1 else 0) ≤
      (I.filter Input.isCommitted).length) :
    CoreInv s l (E ++ st.effects.toList) R I' T st.state := by
  have hnext : c.nextToken ≤ st.state.nextToken := fr.1
  have oldToken : ∀ t, t.n < c.nextToken → ∀ ρ', st.state.running? = some ρ' → ρ'.token = t →
      st.state.running? = c.running? := by
    intro t ht ρ' hρ' htok
    by_cases hz : tokenCount st.effects = 0
    · rcases em.quiet hz with h | h
      · exact h
      · rw [h] at hρ'; cases hρ'
    · have : ∃ e ∈ st.effects, e.token?.isSome := by
        have hne : st.effects.toList.filter (fun e => e.token?.isSome) ≠ [] := by
          intro h; apply hz; unfold tokenCount; rw [h]; rfl
        obtain ⟨e, he⟩ := List.exists_mem_of_ne_nil _ hne
        have he' := List.mem_filter.mp he
        exact ⟨e, Array.mem_toList_iff.mp he'.1, he'.2⟩
      obtain ⟨e, he, het⟩ := this
      obtain ⟨ρ'', hρ'', hm⟩ := em.running e he het
      rw [hρ''] at hρ'; cases hρ'
      have := fr.2 e he ρ'.token hm.token
      rw [htok] at this
      omega
  have memEff : ∀ e, e ∈ E ++ st.effects.toList ↔ e ∈ E ∨ e ∈ st.effects := by intro e; simp
  have freshAll : ∀ e ∈ E ++ st.effects.toList, ∀ t, e.token? = some t → t.n < st.state.nextToken := by
    intro e he t ht
    rcases (memEff e).mp he with he | he
    · have := ci.freshEffects e he t ht; omega
    · exact (fr.2 e he t ht).2
  have freshReq : ∀ r ∈ R, r.1.n < st.state.nextToken := by
    intro r hr; have := ci.freshRequests r hr; omega
  have freshIn : ∀ x ∈ I', ∀ t, x.token? = some t → t.n < st.state.nextToken := by
    intro x hx t ht; have := ci.freshInbox x (hsub x hx) t ht; omega
  have freshTim : ∀ t ∈ T, t.n < st.state.nextToken := by
    intro t ht; have := ci.freshTimers t ht; omega
  have resetEff : ∀ t P, Effect.resetAccount t P ∈ E ++ st.effects.toList → P ≤ s.pts := by
    intro t P he
    rcases (memEff _).mp he with he | he
    · exact ci.resetEffects t P he
    · exact cb.2 _ he t P rfl
  -- a first launch's reset the step emits is the stepped core's head, whose pts the reply bound bounds
  have firstEff : ∀ t b x, Effect.firstLaunchCommit t b x ∈ E ++ st.effects.toList → x.pts ≤ s.pts := by
    intro t b x he
    rcases (memEff _).mp he with he | he
    · exact ci.firstEffects t b x he
    · obtain ⟨ρ'', hρ'', hm⟩ := em.running _ he (by simp [Effect.token?])
      cases ρ'' with
      | firstLaunchCommit t' b' x' f' =>
        obtain ⟨_, _, rfl⟩ := hm
        exact rb_running cb.1 hρ'' _ rfl
      | _ => simp [Matches] at hm
  by_cases hcase : ∃ ρ, c.running? = some ρ ∧ ¬ Addressed ρ i
  · obtain ⟨ρ, hρ, hna⟩ := hcase
    obtain ⟨hrun, hnoTok⟩ := keeps ρ hρ hna
    have hrun' : st.state.running? = c.running? := by rw [hrun, hρ]
    have newNoCommit : ∀ e ∈ st.effects, e.isCommit = false := by
      intro e he; have := hnoTok e he; cases e <;> simp_all [Effect.token?, Effect.isCommit]
    refine ⟨wf', em.queue, freshAll, freshReq, freshIn, freshTim, ?_, ?_, ?_, ?_, ?_, ?_, ?_, cb.1, resetEff,
      fun t P hx => ci.tooLong t P (hsub _ hx), firstEff, fun t x hx => ci.stateAnswers t x (hsub _ hx)⟩
    · intro t r he r' f hr
      rcases (memEff _).mp he with he | he
      · exact ci.sends t r he r' f (hrun' ▸ hr)
      · have := hnoTok _ he; simp [Effect.token?] at this
    · intro t r hr r' f hr'
      exact ci.requests t r hr r' f (hrun' ▸ hr')
    · intro t a hx basis limit f hr
      exact ci.answers t a (hsub _ hx) basis limit f (hrun' ▸ hr)
    · have hfl := ci.inFlight
      unfold inFlight at hfl ⊢
      rw [filter_length_append_zero _ _ _ (fun e he => newNoCommit e (Array.mem_toList_iff.mp he))]
      split at hcount <;> omega
    · intro t p he
      rcases (memEff _).mp he with he | he
      · obtain ⟨hh, hp⟩ := ci.commitHead t p he
        exact ⟨hrun' ▸ hh, hp⟩
      · have := hnoTok _ he; simp [Effect.token?] at this
    · intro t f he
      rcases (memEff _).mp he with he | he
      · exact hrun' ▸ ci.prebuiltHead t f he
      · have := hnoTok _ he; simp [Effect.token?] at this
    · intro t r hx
      exact hrun' ▸ ci.committedHead t r (hsub _ hx)
  · have hgone : (∀ e ∈ E, e.isCommit = false) ∧ (∀ x ∈ I', x.isCommitted = false) := by
      cases hr : c.running? with
      | none =>
        have h0 := inFlight_idle ci (fun t a h => by rw [hr] at h; cases h)
        unfold inFlight at h0
        refine ⟨fun e he => ?_, fun x hx => ?_⟩
        · cases hc : e.isCommit
          · rfl
          · have : e ∈ E.filter Effect.isCommit := List.mem_filter.mpr ⟨he, hc⟩
            have := List.length_pos_of_mem this; omega
        · cases hc : x.isCommitted
          · rfl
          · have : x ∈ I.filter Input.isCommitted := List.mem_filter.mpr ⟨hsub x hx, hc⟩
            have := List.length_pos_of_mem this; omega
      | some ρ =>
        have had : Addressed ρ i := Classical.byContradiction (fun hna => hcase ⟨ρ, hr, hna⟩)
        by_cases hcm : ∃ t a, ρ = .commit t a
        · obtain ⟨t, a, rfl⟩ := hcm
          have hic : i.isCommitted = true := by
            cases i <;> simp_all [Addressed, Input.isCommitted]
          rw [hic] at hcount
          have := ci.inFlight
          unfold inFlight at this
          refine ⟨fun e he => ?_, fun x hx => ?_⟩
          · cases hc : e.isCommit
            · rfl
            · have : e ∈ E.filter Effect.isCommit := List.mem_filter.mpr ⟨he, hc⟩
              have := List.length_pos_of_mem this; simp at hcount; omega
          · cases hc : x.isCommitted
            · rfl
            · have : x ∈ I'.filter Input.isCommitted := List.mem_filter.mpr ⟨hx, hc⟩
              have := List.length_pos_of_mem this; simp at hcount; omega
        · have h0 := inFlight_idle ci (fun t a h => by rw [hr] at h; cases h; exact hcm ⟨t, a, rfl⟩)
          unfold inFlight at h0
          refine ⟨fun e he => ?_, fun x hx => ?_⟩
          · cases hc : e.isCommit
            · rfl
            · have : e ∈ E.filter Effect.isCommit := List.mem_filter.mpr ⟨he, hc⟩
              have := List.length_pos_of_mem this; omega
          · cases hc : x.isCommitted
            · rfl
            · have : x ∈ I.filter Input.isCommitted := List.mem_filter.mpr ⟨hsub x hx, hc⟩
              have := List.length_pos_of_mem this; omega
    refine ⟨wf', em.queue, freshAll, freshReq, freshIn, freshTim, ?_, ?_, ?_, ?_, ?_, ?_, ?_, cb.1, resetEff,
      fun t P hx => ci.tooLong t P (hsub _ hx), firstEff, fun t x hx => ci.stateAnswers t x (hsub _ hx)⟩
    · intro t r he r' f hr
      rcases (memEff _).mp he with he | he
      · have := oldToken t (ci.freshEffects _ he t rfl) _ hr rfl
        exact ci.sends t r he r' f (this ▸ hr)
      · obtain ⟨ρ'', hρ'', hm⟩ := em.running _ he (by simp [Effect.token?])
        rw [hr] at hρ''; cases hρ''
        exact hm.2.symm
    · intro t r hr r' f hr'
      have := oldToken t (ci.freshRequests (t, r) hr) _ hr' rfl
      exact ci.requests t r hr r' f (this ▸ hr')
    · intro t a hx basis limit f hr
      have := oldToken t (ci.freshInbox _ (hsub _ hx) t rfl) _ hr rfl
      exact ci.answers t a (hsub _ hx) basis limit f (this ▸ hr)
    · unfold inFlight
      rw [List.filter_append, List.length_append]
      have hold : (E.filter Effect.isCommit).length = 0 :=
        List.length_eq_zero_iff.mpr (List.filter_eq_nil_iff.mpr (fun e he => by simp [hgone.1 e he]))
      have hin : (I'.filter Input.isCommitted).length = 0 :=
        List.length_eq_zero_iff.mpr (List.filter_eq_nil_iff.mpr (fun x hx => by simp [hgone.2 x hx]))
      have hnew : (st.effects.toList.filter Effect.isCommit).length ≤ tokenCount st.effects :=
        commits_le_tokens _
      have := em.one
      omega
    · intro t p he
      rcases (memEff _).mp he with he | he
      · have := hgone.1 _ he; simp [Effect.isCommit] at this
      · obtain ⟨ρ'', hρ'', hm⟩ := em.running _ he (by simp [Effect.token?])
        refine ⟨?_, ?_⟩
        · cases ρ'' with
          | commit t' a => exact ⟨a, by rw [hρ'']; simp [Matches] at hm; rw [hm]⟩
          | _ => simp [Matches] at hm
        rcases em.commits t p he with ⟨st, gs, src, hp, hg⟩ | ⟨t', a, basis, limit, f, hia, hrun, hp⟩
        · exact .inl ⟨st, gs, src, hp, hg⟩
        · exact .inr ⟨basis, limit, a, hp, hans t' a hia basis limit f hrun⟩
    · intro t f he
      rcases (memEff _).mp he with he | he
      · have := hgone.1 _ he; simp [Effect.isCommit] at this
      · obtain ⟨ρ'', hρ'', hm⟩ := em.running _ he (by simp [Effect.token?])
        cases ρ'' with
        | commit t' a => exact ⟨a, by rw [hρ'']; simp [Matches] at hm; rw [hm]⟩
        | _ => simp [Matches] at hm
    · intro t r hx
      have := hgone.2 _ hx; simp [Input.isCommitted] at this

end

/-! ### The server growing -/

theorem Extends.refl (s : Server) : Extends s s := ⟨[], by simp⟩

theorem Extends.trans {a b c : Server} (h1 : Extends a b) (h2 : Extends b c) : Extends a c := by
  obtain ⟨m1, h1⟩ := h1; obtain ⟨m2, h2⟩ := h2
  exact ⟨m1 ++ m2, by rw [h2, h1, List.append_assoc]⟩

theorem genuine_extend {s s' : Server} {gs : Array (UpdateGroup Unit)} (h : Genuine s gs) (he : Extends s s') :
    Genuine s' gs := by
  obtain ⟨more, hm⟩ := he
  intro g hg
  rcases h g hg with h | h | ⟨e, he, rfl⟩
  · exact .inl h
  · exact .inr (.inl h)
  · exact .inr (.inr ⟨e, by rw [hm]; simp [he], rfl⟩)

theorem LogChain.split_append {p q : Nat} {l1 l2 : List LogEntry} (h : LogChain p (l1 ++ l2) q) :
    ∃ q1, LogChain p l1 q1 ∧ LogChain q1 l2 q := by
  induction l1 generalizing p with
  | nil => exact ⟨p, .nil p, h⟩
  | cons e rest ih =>
    have ht := h.tail
    obtain ⟨q1, h1, h2⟩ := ih ht
    cases h with
    | cons hc hep _ => exact ⟨q1, .cons hc hep h1, h2⟩

theorem LogChain.end_unique {p q q' : Nat} {log : List LogEntry} (h : LogChain p log q) (h' : LogChain p log q') :
    q = q' := by
  induction log generalizing p with
  | nil => rw [← h.nil_eq, ← h'.nil_eq]
  | cons e rest ih => exact ih h.tail h'.tail

theorem pts_le_of_extends {shape shape' : Shape} {s s' : Server}     (h : ServerReachable shape s) (h' : ServerReachable shape' s') (he : Extends s s') :
    s.pts ≤ s'.pts := by
  obtain ⟨more, hm⟩ := he
  have c' := log_chain h'
  rw [hm] at c'
  obtain ⟨q1, h1, h2⟩ := c'.split_append
  rw [(log_chain h).end_unique h1]
  exact h2.bounds.1

theorem extends_mutate {shape : Shape} {s : Server} (h : ServerReachable shape s)
    (m : Mutation) : Extends s (s.mutate m).1 :=
  ⟨_, mutate_log m⟩

/-! ### A commit on the store -/

theorem commit_store (store : Store) (p : WritePlan Unit) :
    (store.commit p).store = if p.guard.holds store.state then store.apply p else store := by
  unfold Store.commit; split <;> rfl

theorem holds_state {g : StateGuard} {st : Option AccountState} (h : g.holds st = true) :
    g = .unguarded ∨ (g = .noState ∧ st = none) ∨ ∃ s, g = .state s ∧ st = some s := by
  cases g with
  | unguarded => exact .inl rfl
  | noState => exact .inr (.inl ⟨rfl, by simpa [StateGuard.holds] using h⟩)
  | state s => exact .inr (.inr ⟨s, rfl, by simpa [StateGuard.holds] using h⟩)

/-! ### The pts fold of a genuine batch: its value is an entry's, nothing collected unless it advanced -/

def RunShape (s : Server) (P : Nat) (r : Run Unit) : Prop :=
  (r.value = P ∨ ∃ e ∈ s.accountLog, r.value = e.pts) ∧ (r.advanced = false → r.collected = #[])

theorem runShape_step {s : Server} {P : Nat} {r : Run Unit} {x : Spanned Unit} (h : RunShape s P r)
    (gx : GenuineSpanned s x) : RunShape s P (r.ptsStep x) := by
  obtain ⟨e, he, hspan, hup⟩ := gx
  obtain ⟨hv, hc⟩ := h
  unfold Run.ptsStep
  rw [hspan, hup]
  match hcl : classify r.value r.afterHole ⟨e.pts, e.ptsCount⟩ with
  | .alreadyApplied =>
    simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
    exact ⟨hv, hc⟩
  | .apply =>
    simp only [Run.applySpan]
    exact ⟨.inr ⟨e, he, rfl⟩, by simp⟩
  | .gap => exact ⟨hv, hc⟩

theorem runShape_fold {s : Server} {P : Nat} {l : List (Spanned Unit)} (hl : ∀ x ∈ l, GenuineSpanned s x) :
    ∀ r, RunShape s P r → RunShape s P (l.foldl Run.ptsStep r) := by
  induction l with
  | nil => intro r h; exact h
  | cons x rest ih =>
    intro r h
    exact ih (fun y hy => hl y (List.mem_cons_of_mem x hy)) _ (runShape_step h (hl x (List.mem_cons_self ..)))

theorem ptsRun_shape {s : Server} {st : AccountState} {groups : Array (UpdateGroup Unit)} (hg : Genuine s groups) :
    RunShape s st.pts (ptsRun st groups) :=
  runShape_fold (ptsSpans_genuine hg) _ ⟨.inl rfl, fun _ => rfl⟩

/-- A difference plan's pts: the server's, its last taken entry's, or the basis'. -/
theorem difference_deletes_entry {shape : Shape} {s : Server}     (h : ServerReachable shape s) {limits : Limits} {P : Nat} {st : AccountState} {a : Answer Unit}
    {plan : WritePlan Unit} {store : Store} {id : Nat}
    (hans : (s.difference limits P none).toAnswer = some a) (hplan : differencePlan st a = some plan)
    (before : (store.message id).isSome) (after : (store.apply plan).message id = none) :
    ∃ e ∈ s.accountLog, e.deletes id = true := by
  have g := good_of_reachable h
  rw [apply_message] at after
  rcases difference_plan_shape h hans hplan with ⟨hm, hu⟩ | ⟨T, inLog, hm, hu⟩
  · rw [hm, hu] at after
    simp only [Array.foldl_empty] at after
    rw [after] at before; cases before
  · rw [hm, hu, ← Array.foldl_toList, update_fold, ← Array.foldl_toList, put_fold] at after
    apply Classical.byContradiction
    intro hno
    have hkeep := fold_keeps_some ((gatheredOf s T).otherUpdates.map WireUpdate.record).toList id (fun u hu' => by
      rcases updates_for_id g hu' id with hn | ⟨v, _, he, _⟩ | ⟨_, e, he, hdel⟩
      · exact .inl hn
      · exact .inr ⟨_, he⟩
      · exact absurd ⟨e, inLog e he, hdel⟩ hno)
      _ (puts_keep_some ((gatheredOf s T).newMessages.map WireMessage.record).toList id _ before)
    rw [after] at hkeep; cases hkeep

theorem differencePlan_guard {basis : AccountState} {a : Answer Unit} {p : WritePlan Unit}
    (h : differencePlan basis a = some p) : p.guard = .state basis := by
  unfold differencePlan at h
  split at h <;> simp at h <;> subst h <;> rfl

theorem apply_same {store : Store} {p : WritePlan Unit} (hm : p.messages = #[]) (hu : p.updates = #[])
    (hs : p.state = none) : store.apply p = store := by
  unfold Store.apply; rw [hs, hu, hm]; rfl

/-- An answer with a plan is the one the request without a limit gets: a limit only adds `differenceTooLong`. -/
theorem difference_limit_free {s : Server} {limits : Limits} {p : Nat} {limit : Option Nat} {a : Answer Unit}
    {basis : AccountState} {plan : WritePlan Unit} (hans : (s.difference limits p limit).toAnswer = some a)
    (hplan : differencePlan basis a = some plan) : (s.difference limits p none).toAnswer = some a := by
  unfold Server.difference at hans ⊢
  by_cases hge : p ≥ s.pts
  · rw [ite_true_of hge] at hans ⊢; exact hans
  · rw [ite_false_of hge] at hans ⊢
    by_cases htl : isTooLong (s.pts - p) limit = true
    · rw [ite_true_of htl] at hans
      simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans
      subst hans
      simp [differencePlan] at hplan
    · rw [ite_false_of htl] at hans
      simpa [isTooLong] using hans

/-- Performing a plan the store may take keeps Agrees, moves the stored pts only up and not past the server's, and
deletes only what the server no longer has. -/
theorem split_at {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) :
    ∃ l1 l2, l = l1 ++ x :: l2 ∧ l.eraseIdx i = l1 ++ l2 := by
  induction l generalizing i with
  | nil => simp at h
  | cons y rest ih =>
    cases i with
    | zero => simp at h; subst h; exact ⟨[], rest, rfl, rfl⟩
    | succ i =>
      simp at h
      obtain ⟨l1, l2, h1, h2⟩ := ih h
      exact ⟨y :: l1, l2, by rw [h1]; rfl, by simp [List.eraseIdx_cons_succ, h2]⟩

theorem mem_eraseIdx {α : Type} {l : List α} {i : Nat} {y : α} (hy : y ∈ l.eraseIdx i) : y ∈ l :=
  (List.eraseIdx_sublist l i).subset hy

theorem count_eraseIdx {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) (p : α → Bool) :
    ((l.eraseIdx i).filter p).length + (if p x then 1 else 0) = (l.filter p).length := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]
  simp only [List.filter_append, List.filter_cons, List.length_append]
  split <;> simp <;> omega

theorem answerOf_spec {w : World} {r : Request} {s' : Server} {a : Answer Unit} (h : w.answerOf r = some (s', a)) :
    s' = w.server ∧ ∀ basis limit, r = .getDifference basis limit →
      (w.server.difference w.limits basis.pts limit).toAnswer = some a := by
  unfold World.answerOf at h
  simp only [Option.map_eq_some_iff] at h
  obtain ⟨a', ha', heq⟩ := h
  simp only [Prod.mk.injEq] at heq
  obtain ⟨hs, ha⟩ := heq
  subst ha
  refine ⟨by rw [← hs]; exact account_answers_keep_server _ r, ?_⟩
  intro basis limit hr
  subst hr
  simpa [Request.wire, Server.answer] using ha'


/-! ### What a commit writes: records in their chats -/

def RunRecords (s : Server) (r : Run Unit) : Prop := ∀ u ∈ r.collected.toList, ∃ e ∈ s.accountLog, u = e.update

theorem runRecords_fold {s : Server} {l : List (Spanned Unit)} (hl : ∀ x ∈ l, GenuineSpanned s x) :
    ∀ r, RunRecords s r → RunRecords s (l.foldl Run.ptsStep r) := by
  induction l with
  | nil => intro r h; exact h
  | cons x rest ih =>
    intro r h
    apply ih (fun y hy => hl y (List.mem_cons_of_mem x hy))
    obtain ⟨e, he, hspan, hup⟩ := hl x (List.mem_cons_self ..)
    unfold Run.ptsStep
    rw [hspan, hup]
    match classify r.value r.afterHole ⟨e.pts, e.ptsCount⟩ with
    | .alreadyApplied =>
      simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
      exact h
    | .apply =>
      intro u hu
      simp only [Run.applySpan, Array.toList_append, List.mem_append] at hu
      rcases hu with hu | hu
      · exact h u hu
      · simp at hu; exact ⟨e, he, hu⟩
    | .gap => exact h

theorem recordTrue_wire {s : Server} {m : Message} (h : creationChat s.accountLog m.id = some m.chat) :
    RecordTrue s m.wire.record := ⟨m.chat, h, rfl⟩

theorem recordTrue_update {s : Server} (hl : LogChats s) {e : LogEntry} (he : e ∈ s.accountLog) {r : MessageRecord Unit}
    (hk : e.update.kind = .newMessage r ∨ e.update.kind = .edit r) : RecordTrue s r := by
  have hkind : e.update.kind = e.event.kind := rfl
  rw [hkind] at hk
  cases hev : e.event with
  | newMessage m =>
    rw [hev] at hk
    have hr : r = m.wire.record := by rcases hk with hk | hk <;> simp [LogEvent.kind] at hk; exact hk.symm
    subst hr
    exact recordTrue_wire (hl e he m (by simp [LogEntry.message?, hev]))
  | edit m =>
    rw [hev] at hk
    have hr : r = m.wire.record := by rcases hk with hk | hk <;> simp [LogEvent.kind] at hk; exact hk.symm
    subst hr
    exact recordTrue_wire (hl e he m (by simp [LogEntry.message?, hev]))
  | delete c ids =>
    rw [hev] at hk; rcases hk with hk | hk <;> simp [LogEvent.kind] at hk

theorem recordsTrue_batch {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {st : AccountState} {gs : Array (UpdateGroup Unit)} {src : Array Unit} (hg : Genuine s gs) :
    RecordsTrue s (batchPlan st gs src) := by
  have hrec : RunRecords s (ptsRun st gs) := runRecords_fold (ptsSpans_genuine hg) _ (by intro u hu; simp [Run.start] at hu)
  have hplanEq : batchPlan st gs src =
      { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
        merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected, updatesDate := none,
        state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
    unfold batchPlan; rw [sequence_genuine hg]
  rw [hplanEq]
  refine ⟨fun r hr => by simp at hr, fun u hu r hk => ?_⟩
  obtain ⟨e, he, rfl⟩ := hrec u hu
  exact recordTrue_update (logChats_of_reachable h) he hk

theorem recordsTrue_difference {shape₀ : Shape} {s₀ s : Server}     (h₀ : ServerReachable shape₀ s₀) (hext : Extends s₀ s) {limits : Limits} {P : Nat} {st : AccountState}
    {a : Answer Unit} {plan : WritePlan Unit} (hans : (s₀.difference limits P none).toAnswer = some a)
    (hplan : differencePlan st a = some plan) : RecordsTrue s plan := by
  have g := good_of_reachable h₀
  obtain ⟨more, hmore⟩ := hext
  have fromNow : ∀ (m now : Message), s₀.accountMessage? m.id = some now → RecordTrue s now.wire.record := by
    intro m now hcur
    have hnid := accountMessage?_id g hcur
    rw [← hnid] at hcur
    apply recordTrue_wire
    rw [hmore]; exact creationChat_append (creationChat_of_record h₀ hcur) more
  rcases difference_plan_shape h₀ hans hplan with ⟨hm, hu⟩ | ⟨T, _, hm, hu⟩
  · unfold RecordsTrue; rw [hm, hu]; exact ⟨fun r hr => by simp at hr, fun u hu => by simp at hu⟩
  · unfold RecordsTrue; rw [hm, hu]
    refine ⟨fun r hr => ?_, fun u hu r hk => ?_⟩
    · simp only [Array.toList_map, List.mem_map] at hr
      obtain ⟨w, hw, rfl⟩ := hr
      rcases mem_new s₀.accountMessage? (T := T) (g := Gathered.empty)
          (by unfold gatheredOf at hw; exact Array.mem_toList_iff.mp hw) with hw | ⟨e, _, m, now, _, hcur, rfl⟩
      · simp [Gathered.empty] at hw
      · exact fromNow m now hcur
    · simp only [Array.toList_map, List.mem_map] at hu
      obtain ⟨wu, hwu, rfl⟩ := hu
      rcases mem_other s₀.accountMessage? (T := T) (g := Gathered.empty)
          (by unfold gatheredOf at hwu; exact Array.mem_toList_iff.mp hwu) with hwu | ⟨e, _, m, now, _, hcur, rfl⟩ |
          ⟨e, _, c, ids, _, rfl⟩
      · simp [Gathered.empty] at hwu
      · have : r = now.wire.record := by
          rcases hk with hk | hk <;> simp [WireUpdate.record] at hk; exact hk.symm
        subst this; exact fromNow m now hcur
      · rcases hk with hk | hk <;> simp [WireUpdate.record] at hk

/-! ### A commit keeps the store's part -/

theorem putStep_isSome (id : Nat) {a b : Option StoredMessage} (h : a.isSome = b.isSome) (r : MessageRecord Unit) :
    (putStep id a r).isSome = (putStep id b r).isSome := by
  unfold putStep; split <;> simp_all

theorem stepU_isSome (id : Nat) {a b : Option StoredMessage} (h : a.isSome = b.isSome) (u : UpdateRecord Unit) :
    (stepU id a u).isSome = (stepU id b u).isSome := by
  unfold stepU
  cases u.kind with
  | newMessage r => by_cases hk : r.key.id = id <;> simp [hk, h]
  | edit r =>
    by_cases hk : r.key.id = id
    · cases a <;> cases b <;> simp_all
    · simp [hk, h]
  | delete ids => by_cases hk : id ∈ ids.toList <;> simp_all
  | _ => exact h

theorem apply_isSome_congr {a b : Store} (p : WritePlan Unit) {id : Nat}
    (h : (a.message id).isSome = (b.message id).isSome) :
    ((a.apply p).message id).isSome = ((b.apply p).message id).isSome := by
  rw [message_apply, message_apply]
  have hp : ∀ (rs : List (MessageRecord Unit)) (x y : Option StoredMessage), x.isSome = y.isSome →
      (rs.foldl (putStep id) x).isSome = (rs.foldl (putStep id) y).isSome := by
    intro rs; induction rs with
    | nil => intro x y h; exact h
    | cons r rest ih => intro x y h; exact ih _ _ (putStep_isSome id h r)
  have hu : ∀ (us : List (UpdateRecord Unit)) (x y : Option StoredMessage), x.isSome = y.isSome →
      (us.foldl (stepU id) x).isSome = (us.foldl (stepU id) y).isSome := by
    intro us; induction us with
    | nil => intro x y h; exact h
    | cons u rest ih => intro x y h; exact ih _ _ (stepU_isSome id h u)
  exact hu _ _ _ (hp _ _ _ h)

/-- What a commit leaves: the store's part, the stored pts not lowered, nothing deleted the server still has. -/
def CommitFacts (store : Store) (s : Server) (X : Store) : Prop :=
  AgreesH X s ∧ PeersTrue X s ∧ KeysNodup X ∧ X.pts ≤ s.pts ∧ store.pts ≤ X.pts ∧
    ∀ id, (store.message id).isSome → X.message id = none → s.record id = none

theorem commitFacts_congr {store X Y : Store} {s : Server} (h : CommitFacts store s X)
    (hm : ∀ id, Y.message id = X.message id) (hp : Y.pts = X.pts) (hh : Y.holes = X.holes)
    (hs : Y.state.isSome = X.state.isSome) (hk : KeysNodup Y) : CommitFacts store s Y := by
  obtain ⟨ha, hpe, _, h1, h2, h3⟩ := h
  refine ⟨agreesH_congr (fun id => (hm id).symm) hp.symm hh.symm hs.symm ha, fun id m hm' => hpe id m (by rw [← hm]; exact hm'),
    hk, by rw [hp]; exact h1, by rw [hp]; exact h2, fun id h4 h5 => h3 id h4 (by rw [← hm]; exact h5)⟩

theorem commitFacts_same {store : Store} {s : Server} (si : StoreInv store s) : CommitFacts store s store :=
  ⟨si.agrees, si.peers, si.keys, si.ptsLe, Nat.le_refl _, fun id h1 h2 => by rw [h2] at h1; cases h1⟩

theorem apply_empty_message (store : Store) {p : WritePlan Unit} (hm : p.messages = #[]) (hu : p.updates = #[])
    (id : Nat) : (store.apply p).message id = store.message id := by
  rw [apply_message, hm, hu]; rfl

theorem storeInv_of_facts {store X : Store} {s : Server} (h : CommitFacts store s X) : StoreInv X s :=
  ⟨h.1, h.2.1, h.2.2.1, h.2.2.2.1⟩

theorem commit_ok {shape : Shape} {s : Server} (h : ServerReachable shape s) {store : Store}
    (si : StoreInv store s) {limits : Limits} {p : WritePlan Unit} (hp : PlanOk s limits p) :
    CommitFacts store s (store.commit p).store := by
  rw [commit_store]
  split
  · rename_i hh
    rcases hp with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hpl, ha⟩
    · have hshape := ptsRun_shape (st := st) hg
      have hplanEq : batchPlan st gs src =
          { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
            merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected, updatesDate := none,
            state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
        unfold batchPlan; rw [sequence_genuine hg]
      cases hadv : (ptsRun st gs).advanced
      · have hcol := hshape.2 hadv
        rw [apply_same (by rw [hplanEq]) (by rw [hplanEq, hcol]) (by rw [hplanEq, hadv]; rfl)]
        exact commitFacts_same si
      · have hst : store.state = some st := by
          rw [hplanEq, hadv] at hh; simpa [StateGuard.holds] using hh
        obtain ⟨hag, hle⟩ := batchH h si.agrees hst hg src
        refine ⟨hag, peersTrue_apply si.peers (recordsTrue_batch h hg), keysNodup_apply si.keys _, ?_, hle, ?_⟩
        · have hpts : (store.apply (batchPlan st gs src)).pts = (ptsRun st gs).value := by
            unfold Store.pts; rw [apply_state, hplanEq, hadv]; rfl
          rw [hpts]
          rcases hshape.1 with hv | ⟨e, he, hv⟩
          · rw [hv, ← pts_of_state hst]; exact si.ptsLe
          · rw [hv]; exact ((log_chain h).bounds.2 e he).2
        · intro id h1 h2
          cases hr : s.record id with
          | none => rfl
          | some v =>
            exfalso
            have hsh : ((shadow store s).message id).isSome := by
              rw [shadow_message]; split
              · rw [hr]; rfl
              · exact h1
            have hsh' : ((shadow store s).apply (batchPlan st gs src)).message id = none := by
              have := apply_isSome_congr (batchPlan st gs src) (show ((shadow store s).message id).isSome =
                (store.message id).isSome by rw [hsh, h1])
              rw [h2] at this; simpa using this
            have := batch_deletes_only_gone h (shadow_strict si.agrees (by rw [hst]; rfl)) (by rw [shadow_state]; exact hst) hg hsh hsh'
            rw [hr] at this; cases this
    · -- an answer's plan: the app's (`q`) or the extension's (`q` redated)
      have hq : ∃ q, differencePlan basis a = some q ∧ (∀ id, (store.apply p).message id = (store.apply q).message id) ∧
          (store.apply p).pts = (store.apply q).pts ∧ (store.apply p).holes = (store.apply q).holes ∧
          q.guard = p.guard := by
        rcases hpl with hpl | hpl
        · exact ⟨p, hpl, fun _ => rfl, rfl, rfl, rfl⟩
        · obtain ⟨q, hq, rfl⟩ := extensionDifferencePlan_eq hpl
          obtain ⟨h1, h2, h3⟩ := apply_redate store q basis.date basis.seq
          exact ⟨q, hq, h1, h2, h3, rfl⟩
      obtain ⟨q, hq, hqm, hqp, hqh, hqg⟩ := hq
      have hst : store.state = some basis := by
        rw [← hqg, differencePlan_guard hq] at hh; simpa [StateGuard.holds] using hh
      have hsome : ∀ r : WritePlan Unit, (store.apply r).state.isSome = true := by
        intro r; rw [apply_state, hst]; cases r.state <;> rfl
      apply commitFacts_congr (X := store.apply q) _ hqm hqp hqh (by rw [hsome, hsome]) (keysNodup_apply si.keys _)
      rcases ha with (⟨e, rfl⟩ | ⟨_, rfl⟩) | ⟨shape0, s₀, hr0, hext, hans⟩
      · simp [differencePlan] at hq
      · simp [differencePlan] at hq
      · have hans := difference_limit_free hans hq
        have hs0 : s₀.pts ≤ s.pts := pts_le_of_extends hr0 h hext
        by_cases hle : basis.pts ≤ s₀.pts
        · obtain ⟨more, hmore⟩ := hext
          obtain ⟨hag, hup⟩ := differenceH hr0 h hmore si.agrees hst hle hans hq
          obtain ⟨st', hst', hle', _⟩ := difference_plan_pts hr0 hle hans hq
          have hpts : (store.apply q).pts = st'.pts := by unfold Store.pts; rw [apply_state, hst']; rfl
          refine ⟨hag, peersTrue_apply si.peers (recordsTrue_difference hr0 ⟨more, hmore⟩ hans hq),
            keysNodup_apply si.keys _, by rw [hpts]; omega, by rw [pts_of_state hst]; exact hup, ?_⟩
          intro id h1 h2
          obtain ⟨e, he, hdel⟩ := difference_deletes_entry hr0 hans hq h1 h2
          exact record_none_of_deletes h (by rw [hmore]; simp [he]) hdel
        · -- above the answering server's pts: an empty difference, which moves nothing
          have ha : a = .differenceEmpty s₀.date s₀.seq () := by
            unfold Server.difference at hans
            rw [ite_true_of (by omega)] at hans
            simp [WireAnswer.toAnswer] at hans; exact hans.symm
          subst ha
          simp only [differencePlan, Option.some.injEq] at hq
          subst hq
          apply commitFacts_congr (commitFacts_same si) (apply_empty_message store rfl rfl) ?_ (apply_holes _ _)
            (by rw [hsome, hst]; rfl) (keysNodup_apply si.keys _)
          unfold Store.pts; rw [apply_state, hst]; rfl
  · exact commitFacts_same si


/-! ### What a reset's write deletes: the ghost tails, and what the server no longer has -/

theorem resetFold_deletes (L : List ResetTop) (id : Nat) (p : PeerId)
    (hpeer : ∀ t ∈ L, ∀ v, t.top = some id → t.message = some v → v.peer = p) :
    ∀ X : Store, KeysNodup X → ∀ m, X.message id = some m → m.peer = p →
      (L.foldl (fun st t => (st.dropGhostTail t).putTop t) X).message id = none →
      ∃ t ∈ L, (t.peer = p ∧ t.top.all (· < id) = true) ∨ (t.top = some id ∧ t.message = none) := by
  induction L with
  | nil => intro X _ m hm _ hfin; simp at hfin; rw [hfin] at hm; cases hm
  | cons t rest ih =>
    intro X hn m hm hmp hfin
    by_cases hw : (t.peer = p ∧ t.top.all (· < id) = true) ∨ (t.top = some id ∧ t.message = none)
    · exact ⟨t, List.mem_cons_self .., hw⟩
    have hn1 := keysNodup_putTop (keysNodup_dropGhostTail hn t) t
    have hD : (X.dropGhostTail t).message id = some m := by
      rw [message_dropGhostTail hn, hm]
      have : ¬ ((m.peer == t.peer && t.top.all (· < id)) = true) := by
        intro hc
        simp only [Bool.and_eq_true, beq_iff_eq] at hc
        exact hw (.inl ⟨by rw [← hc.1, hmp], hc.2⟩)
      simp only [this, Bool.false_eq_true, ↓reduceIte]
    have hX1 : ∃ m', ((X.dropGhostTail t).putTop t).message id = some m' ∧ m'.peer = p := by
      rw [message_putTop]
      cases htop : t.top with
      | none => exact ⟨m, hD, hmp⟩
      | some k =>
        cases hmsg : t.message with
        | none =>
          simp only
          by_cases hk : k = id
          · exact absurd (.inr ⟨by rw [htop, hk], hmsg⟩) hw
          · rw [if_neg hk]; exact ⟨m, hD, hmp⟩
        | some v =>
          simp only
          by_cases hk : k = id
          · rw [if_pos hk]; exact ⟨v, rfl, hpeer t (List.mem_cons_self ..) v (by rw [htop, hk]) hmsg⟩
          · rw [if_neg hk]; exact ⟨m, hD, hmp⟩
    obtain ⟨m', h1, h2⟩ := hX1
    obtain ⟨t', ht', hw'⟩ := ih (fun t' h => hpeer t' (List.mem_cons_of_mem t h)) _ hn1 m' h1 h2
      (by simpa only [List.foldl_cons] using hfin)
    exact ⟨t', List.mem_cons_of_mem t ht', hw'⟩

theorem resetTop_chat {shape : Shape} {sa : Server} (hnd : shape.chats.Nodup)
    (ha : ServerReachable shape sa) {st : ChatState} (hst : st ∈ sa.chats) {id : Nat}
    (htop : (sa.resetTop st.peer).top = some id) : creationChat sa.accountLog id = some st.peer := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  unfold Server.resetTop at htop; simp only [Option.map_eq_some_iff] at htop
  obtain ⟨T, hT, rfl⟩ := htop
  rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (sortedChats_of_reachable ha st hst) hT with
    ⟨m, hm, _, hid, _⟩ | ⟨_, c, hcl, hid, _⟩
  · rw [hid]; exact (chatsTrue_of_reachable ha st hst m hm).2
  · rw [hid]; exact clearedTrue_of_reachable ha st hst c hcl

theorem resetTop_message {shape : Shape} {sa : Server} (hnd : shape.chats.Nodup)
    (ha : ServerReachable shape sa) {st : ChatState} (hst : st ∈ sa.chats) {v : StoredMessage}
    (hv : (sa.resetTop st.peer).message = some v) : v.peer = st.peer.toPeerId := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  unfold Server.resetTop at hv
  simp only [Option.bind_eq_some_iff] at hv
  obtain ⟨T, hT, hv⟩ := hv
  rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (sortedChats_of_reachable ha st hst) hT with
    ⟨m, hm, hmsg, _, _⟩ | ⟨_, c, _, _, hmsg⟩
  · rw [hmsg] at hv; simp only [Option.some.injEq] at hv
    rw [← hv, ofRecord_wire]; show m.chat.toPeerId = _; rw [(chatsTrue_of_reachable ha st hst m hm).1]
  · rw [hmsg] at hv; cases hv

/-- A reset's write deletes a stored message only in its chat's ghost tail (above the chat's top), or when the server
no longer has it. -/
theorem reset_deletes {shape : Shape} (hnd : shape.chats.Nodup) {sa s : Server}
    (ha : ServerReachable shape sa) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = sa.accountLog ++ more) {P : Nat} {store : Store} (hp : PeersTrue store s)
    (hn : KeysNodup store) {id : Nat} {m : StoredMessage} (hm : store.message id = some m) (listed : Peer → Bool)
    (hafter : (store.resetTo (pageTops sa listed) P).message id = none) :
    s.record id = none ∨
      ∃ t ∈ sa.chats.map (fun st => sa.resetTop st.peer), t.peer = m.peer ∧ t.top.all (· < id) = true := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  obtain ⟨c, hcc, hcp⟩ := hp id m hm
  have hafter' : (((pageTops sa listed).filter (·.listed)).foldl (fun st t => (st.dropGhostTail t).putTop t)
      store).message id = none := by
    rw [← fold_listed]; exact hafter
  have hpeer : ∀ t ∈ (pageTops sa listed).filter (·.listed), ∀ v, t.top = some id → t.message = some v →
      v.peer = m.peer := by
    intro t ht v htop hv
    obtain ⟨st, hst, _, rfl⟩ := mem_listedTops.mp ht
    change (sa.resetTop st.peer).top = some id at htop
    change (sa.resetTop st.peer).message = some v at hv
    have h1 := resetTop_chat hnd ha hst htop
    have h2 : creationChat s.accountLog id = some st.peer := by rw [hmore]; exact creationChat_append h1 more
    rw [hcc] at h2; cases h2
    rw [resetTop_message hnd ha hst hv, hcp]
  obtain ⟨t, ht, hw⟩ := resetFold_deletes _ id m.peer hpeer store hn m hm rfl hafter'
  obtain ⟨st, hst, _, rfl⟩ := mem_listedTops.mp ht
  rcases hw with hw | ⟨htop, hmsg⟩
  · exact .inr ⟨sa.resetTop st.peer, List.mem_map.mpr ⟨st, hst, rfl⟩, hw⟩
  · left
    change (sa.resetTop st.peer).top = some id at htop
    change (sa.resetTop st.peer).message = none at hmsg
    have hcr := resetTop_chat hnd ha hst htop
    -- a top without a message is a cleared chat's: its chat holds no message
    have hempty : st.messages = [] := by
      unfold Server.resetTop at htop hmsg
      simp only [Option.map_eq_some_iff] at htop
      obtain ⟨T, hT, _⟩ := htop
      rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (sortedChats_of_reachable ha st hst) hT with
        ⟨m', _, hTm, _, _⟩ | ⟨he, _⟩
      · simp [hT, hTm] at hmsg
      · exact he
    have hra : sa.record id = none := by
      cases hrr : sa.accountMessage? id with
      | none => unfold Server.record; rw [hrr]; rfl
      | some m' =>
        exfalso
        obtain ⟨st', hst', hpeer', hm'mem, _⟩ := record_in_chat ha hrr
        have hch : st.peer = m'.chat := by
          have := creationChat_of_record ha hrr; rw [hcr] at this; exact Option.some.inj this
        have : st' = st := chat_unique hnda hst' hst (by rw [hpeer', hch])
        subst this; rw [hempty] at hm'mem; cases hm'mem
    obtain ⟨c₀, hc₀, hc₀cr, _⟩ := creation_entry hcr
    exact record_none_extend ha h hmore hra ⟨c₀, hc₀, hc₀cr⟩

/-- The account reset's write past its answer (`Store.resetPastTo`, phase C2) deletes only a cleared chat's top: a
listed chat's top whose answer carries no message, which the server no longer has. -/
theorem resetPast_deletes {shape : Shape} (hnd : shape.chats.Nodup) {sa s : Server}
    (ha : ServerReachable shape sa) (h : ServerReachable shape s) {more : List LogEntry}
    (hmore : s.accountLog = sa.accountLog ++ more) {store : Store} {id : Nat} {m : StoredMessage}
    (hm : store.message id = some m) (listed : Peer → Bool)
    (hafter : (store.resetPastTo (pageTops sa listed)).message id = none) : s.record id = none := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  have hafter' : (((pageTops sa listed).filter (·.listed)).foldl (fun st t => st.putTop t) store).message id = none := by
    have heq : (store.resetPastTo (pageTops sa listed)).message id =
        (((pageTops sa listed).filter (·.listed)).foldl (fun st t => st.putTop t) store).message id := by
      show ((pageTops sa listed).foldl (fun st t => if t.listed then st.putTop t else st) store).message id = _
      rw [topsFold_listed]
    rw [← heq]; exact hafter
  obtain ⟨t, ht, htop, hmsg⟩ := topsFold_none _ id store m hm hafter'
  obtain ⟨st, hst, _, rfl⟩ := mem_listedTops.mp ht
  change (sa.resetTop st.peer).top = some id at htop
  change (sa.resetTop st.peer).message = none at hmsg
  have hcr := resetTop_chat hnd ha hst htop
  have hempty : st.messages = [] := by
    unfold Server.resetTop at htop hmsg
    simp only [Option.map_eq_some_iff] at htop
    obtain ⟨T, hT, _⟩ := htop
    rcases top_cases (chat?_of_mem ga.noChannels hnda hst) (sortedChats_of_reachable ha st hst) hT with
      ⟨m', _, hTm, _, _⟩ | ⟨he, _⟩
    · simp [hT, hTm] at hmsg
    · exact he
  have hra : sa.record id = none := by
    cases hrr : sa.accountMessage? id with
    | none => unfold Server.record; rw [hrr]; rfl
    | some m' =>
      exfalso
      obtain ⟨st', hst', hpeer', hm'mem, _⟩ := record_in_chat ha hrr
      have hch : st.peer = m'.chat := by
        have := creationChat_of_record ha hrr; rw [hcr] at this; exact Option.some.inj this
      have : st' = st := chat_unique hnda hst' hst (by rw [hpeer', hch])
      subst this; rw [hempty] at hm'mem; cases hm'mem
  obtain ⟨c₀, hc₀, hc₀cr, _⟩ := creation_entry hcr
  exact record_none_extend ha h hmore hra ⟨c₀, hc₀, hc₀cr⟩

/-! ### A core's clauses under list changes, and the server growing -/

theorem coreInv_lists {s : Server} {l : Limits} {E R I T} {c : State Unit} (ci : CoreInv s l E R I T c)
    (E' : List (Effect Unit)) (R' : List (Token × Request)) (I' : List (Input Unit)) (T' : List Token)
    (hE : ∀ x ∈ E', x ∈ E)
    (hR : ∀ r ∈ R', r ∈ R ∨ Effect.send r.1 r.2 ∈ E)
    (hI : ∀ x ∈ I', x ∈ I ∨ ((∀ t, x.token? = some t → t.n < c.nextToken) ∧
      ∀ t a, x = .answered t a → (∀ basis limit f, c.running? = some (.request t (.getDifference basis limit) f) →
        AnswerOk s l basis limit a) ∧ (∀ P, a = .differenceTooLong P → P ≤ s.pts) ∧
        ∀ st, a = .firstPage st → st.pts ≤ s.pts))
    (hT : ∀ t ∈ T', t ∈ T ∨ t.n < c.nextToken)
    (hcount : inFlight E' I' ≤ inFlight E I)
    (hcd : ∀ t r, Input.committed t r ∈ I' → Input.committed t r ∈ I ∨ ∃ a, c.running? = some (.commit t a)) :
    CoreInv s l E' R' I' T' c := by
  refine ⟨ci.wf, ci.queue, fun e he => ci.freshEffects e (hE e he), ?_, ?_, ?_, fun t r he => ci.sends t r (hE _ he),
    ?_, ?_, Nat.le_trans hcount ci.inFlight, fun t p he => ci.commitHead t p (hE _ he),
    fun t f he => ci.prebuiltHead t f (hE _ he), ?_, ci.replyBound, fun t P he => ci.resetEffects t P (hE _ he), ?_,
    fun t b x he => ci.firstEffects t b x (hE _ he), ?_⟩
  · intro r hr
    rcases hR r hr with h | h
    · exact ci.freshRequests r h
    · exact ci.freshEffects _ h r.1 rfl
  · intro x hx t ht
    rcases hI x hx with h | h
    · exact ci.freshInbox x h t ht
    · exact h.1 t ht
  · intro t ht
    rcases hT t ht with h | h
    · exact ci.freshTimers t h
    · exact h
  · intro t r hr r' f hrun
    rcases hR (t, r) hr with h | h
    · exact ci.requests t r h r' f hrun
    · exact ci.sends t r h r' f hrun
  · intro t a hx basis limit f hrun
    rcases hI _ hx with h | h
    · exact ci.answers t a h basis limit f hrun
    · exact (h.2 t a rfl).1 basis limit f hrun
  · intro t r hx
    rcases hcd t r hx with h | h
    · exact ci.committedHead t r h
    · exact h
  · intro t P hx
    rcases hI _ hx with h | h
    · exact ci.tooLong t P h
    · exact (h.2 t _ rfl).2.1 P rfl
  · intro t x hx
    rcases hI _ hx with h | h
    · exact ci.stateAnswers t x h
    · exact (h.2 t _ rfl).2.2 x rfl

theorem answerOk_extend {s s' : Server} {l : Limits} {basis : AccountState} {limit : Option Nat} {a : Answer Unit}
    (h : AnswerOk s l basis limit a) (hext : Extends s s') : AnswerOk s' l basis limit a := by
  rcases h with h | ⟨shape0, s₀, hr0, he0, hans⟩
  · exact .inl h
  · exact .inr ⟨shape0, s₀, hr0, he0.trans hext, hans⟩

theorem planOk_extend {s s' : Server} {l : Limits} {p : WritePlan Unit} (h : PlanOk s l p) (hext : Extends s s') :
    PlanOk s' l p := by
  rcases h with ⟨st, gs, src, hp, hg⟩ | ⟨basis, limit, a, hp, ha⟩
  · exact .inl ⟨st, gs, src, hp, genuine_extend hg hext⟩
  · exact .inr ⟨basis, limit, a, hp, answerOk_extend ha hext⟩

theorem coreInv_extend {s s' : Server} {l : Limits} {E R I T} {c : State Unit} (ci : CoreInv s l E R I T c)
    (hext : Extends s s') (hle : s.pts ≤ s'.pts) : CoreInv s' l E R I T c :=
  ⟨ci.wf, fun e he gs hgs => genuine_extend (ci.queue e he gs hgs) hext, ci.freshEffects, ci.freshRequests,
    ci.freshInbox, ci.freshTimers, ci.sends, ci.requests,
    fun t a hx basis limit f hrun => answerOk_extend (ci.answers t a hx basis limit f hrun) hext, ci.inFlight,
    fun t p he => ⟨(ci.commitHead t p he).1, planOk_extend (ci.commitHead t p he).2 hext⟩, ci.prebuiltHead,
    ci.committedHead, fun x hx r hr P hP => Nat.le_trans (ci.replyBound x hx r hr P hP) hle,
    fun t P he => Nat.le_trans (ci.resetEffects t P he) hle, fun t P hx => Nat.le_trans (ci.tooLong t P hx) hle,
    fun t b x he => Nat.le_trans (ci.firstEffects t b x he) hle,
    fun t x hx => Nat.le_trans (ci.stateAnswers t x hx) hle⟩

theorem proc_extend {s s' : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) (hext : Extends s s') (hle : s.pts ≤ s'.pts) : Proc s' l core E R I T :=
  ⟨pr.tokens, pr.idle, fun c h => coreInv_extend (pr.inv c h) hext hle⟩

/-- A store holding no message, at pts 0 (before a first launch's reset, M8a), agrees with every server: nothing is
created at or below pts 0, and an id no log entry touches the server does not have. -/
theorem clauses_empty {shape : Shape} {s : Server} (h : ServerReachable shape s) {store : Store}
    (hm : ∀ id, store.message id = none) (hp : store.pts = 0) (id : Nat) : ClausesAt store store.pts s id := by
  rw [hp]
  refine ⟨fun hun => ?_, fun _ hcr => ?_⟩
  · rw [hm id]
    cases hrr : s.accountMessage? id with
    | none => unfold Server.record; rw [hrr]; rfl
    | some m =>
      exfalso
      obtain ⟨e, he, hecr, _⟩ := creation_entry (creationChat_of_record h hrr)
      have hpos := (log_chain h).start_le he
      have := hun e he (by omega)
      rw [creates_touches hecr] at this; cases this
  · obtain ⟨e, he, hle, _⟩ := hcr
    have := (log_chain h).start_le he; omega

theorem pts_of_none {store : Store} (h : store.state = none) : store.pts = 0 := by
  unfold Store.pts; rw [h]; rfl

theorem agreesH_extend {shape : Shape} {s s' : Server} (h : ServerReachable shape s)
    (h' : ServerReachable shape s') (hext : Extends s s') {store : Store} (ha : AgreesH store s)
    (hle : store.pts ≤ s.pts) : AgreesH store s' := by
  cases hstate : store.state with
  | none => exact ⟨ha.1, fun id => .inr (clauses_empty h' (ha.1 hstate) (pts_of_none hstate) id)⟩
  | some _ =>
  have hst' := agrees_extend h h' (shadow_strict ha (by rw [hstate]; rfl)) (by rw [shadow_pts]; exact hle) hext
  obtain ⟨more, hmore⟩ := hext
  refine ⟨ha.1, fun id => ?_⟩
  by_cases hh : hiddenB store s' id = true
  · exact .inl hh
  right
  have hh0 : hiddenB store s id = false := by
    cases hcc : creationChat s.accountLog id with
    | none => unfold hiddenB; rw [hcc]
    | some c =>
      have h2 : creationChat s'.accountLog id = some c := by rw [hmore]; exact creationChat_append hcc more
      have : hiddenB store s id = hiddenB store s' id := by unfold hiddenB; rw [hcc, h2]
      rw [this]; simpa using hh
  have hcl := clauses_of_agreesAt hst'.2 id
  unfold ClausesAt at hcl ⊢
  rw [shadow_agrees_visible store s hh0] at hcl
  exact hcl

theorem storeInv_extend {shape : Shape} {s s' : Server} (h : ServerReachable shape s)
    (h' : ServerReachable shape s') (hext : Extends s s') {store : Store} (si : StoreInv store s) : StoreInv store s' :=
  ⟨agreesH_extend h h' hext si.agrees si.ptsLe, peersTrue_extend si.peers hext, si.keys,
    Nat.le_trans si.ptsLe (pts_le_of_extends h h' hext)⟩

theorem resetsInv_extend {s s' : Server} {core : Option (State Unit)} {resets : List (Token × Nat)}
    {answers : List (Token × Nat × List ResetTop)} {firsts : List (Token × AccountState)}
    {firstAnswers : List (Token × AccountState × List ResetTop)}
    {pages : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop))}
    (ri : ResetsInv s core resets answers firsts firstAnswers pages)
    (hext : Extends s s') (hle : s.pts ≤ s'.pts) (hstep : ∀ shape, ServerReachable shape s → ServerReachable shape s') :
    ResetsInv s' core resets answers firsts firstAnswers pages :=
  ⟨ri.idle, ri.freshResets, ri.freshAnswers, fun x hx => Nat.le_trans (ri.replyLe x hx) hle, fun x hx => by
    obtain ⟨shape, sa, hnd, ha, hs, he, hP, ht⟩ := ri.answersOk x hx
    exact ⟨shape, sa, hnd, ha, hstep shape hs, he.trans hext, hP, ht⟩,
    ri.firstIdle, ri.freshFirsts, ri.freshFirstAnswers, fun x hx => Nat.le_trans (ri.firstLe x hx) hle, fun x hx => by
    obtain ⟨shape, sa, hnd, ha, hs, he, hP, ht⟩ := ri.firstAnswersOk x hx
    exact ⟨shape, sa, hnd, ha, hstep shape hs, he.trans hext, hP, ht⟩, fun x hx => by
    obtain ⟨shape, sa, hnd, ha, hs, he, hP, ht⟩ := ri.pagesOk x hx
    exact ⟨shape, sa, hnd, ha, hstep shape hs, he.trans hext, hP, ht⟩⟩

theorem resetsInv_advance {s : Server} {c c' : State Unit} {resets : List (Token × Nat)}
    {answers : List (Token × Nat × List ResetTop)} {firsts : List (Token × AccountState)}
    {firstAnswers : List (Token × AccountState × List ResetTop)}
    {pages : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop))}
    (ri : ResetsInv s (some c) resets answers firsts firstAnswers pages)
    (h : c.nextToken ≤ c'.nextToken) : ResetsInv s (some c') resets answers firsts firstAnswers pages :=
  ⟨fun h' => (by cases h'), fun c'' hc x hx => (by cases hc; exact Nat.lt_of_lt_of_le (ri.freshResets c rfl x hx) h),
    fun c'' hc x hx => by cases hc; exact Nat.lt_of_lt_of_le (ri.freshAnswers c rfl x hx) h, ri.replyLe, ri.answersOk,
    fun h' => (by cases h'), fun c'' hc x hx => (by cases hc; exact Nat.lt_of_lt_of_le (ri.freshFirsts c rfl x hx) h),
    fun c'' hc x hx => by cases hc; exact Nat.lt_of_lt_of_le (ri.freshFirstAnswers c rfl x hx) h, ri.firstLe,
    ri.firstAnswersOk, ri.pagesOk⟩

/-! ### A core's step, as the app and the extension take it -/

structure StepOk (s : Server) (c : State Unit) (i : Input Unit) (st : Stepped Unit) : Prop where
  emits : EmitsFrom s c.running? (PlanSource s c i) st
  fresh : FreshFrom c.nextToken st
  wf : WF st.state
  keeps : ∀ ρ, c.running? = some ρ → ¬ Addressed ρ i →
    st.state.running? = some ρ ∧ ∀ e ∈ st.effects, e.token? = none
  cb : CB s.pts st

theorem stepOk_app {s : Server} {l : Limits} {E R I T} {c : State Unit} (ci : CoreInv s l E R I T c)
    (i : Input Unit) (hi : ∀ gs src, i = .pushed gs src → Genuine s gs)
    (htl : ∀ t P, i = .answered t (.differenceTooLong P) → P ≤ s.pts)
    (hst : ∀ t st, i = .answered t (.firstPage st) → st.pts ≤ s.pts) : StepOk s c i (c.step i) :=
  ⟨emits_step ci.queue ci.wf i hi, freshFrom_step c i, wf_step c i ci.wf,
    fun _ h hna => step_keeps_running ci.wf h i hna, cb_step c i (fun t P h _ _ _ _ _ => htl t P h) hst ci.replyBound⟩

theorem stepOk_ext {s : Server} {l : Limits} {E R I T} {c : State Unit} (ci : CoreInv s l E R I T c)
    (i : Input Unit) (hi : ∀ gs src, i = .pushed gs src → Genuine s gs) : StepOk s c i (c.stepExtension i) :=
  ⟨emits_stepExtension ci.queue ci.wf i hi, freshFrom_stepExtension c i, wf_stepExtension c i ci.wf,
    fun _ h hna => stepExtension_keeps_running ci.wf h i hna, cb_stepExtension c i ci.replyBound⟩

theorem coreInv_initial {s : Server} {l : Limits} (policy : Policy) :
    CoreInv s l [] [] [] [] (Account.initial policy) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, rb_initial policy, ?_, ?_, ?_, ?_⟩
  all_goals simp [Account.initial, WF, QueueWF, QueueGenuine, inFlight, State.running?]

/-! ### A process's moves -/

theorem proc_feed {s : Server} {l : Limits} {E R I T} {c : State Unit} (pr : Proc s l (some c) E R I T)
    (i : Input Unit) {st : Stepped Unit} (so : StepOk s c i st)
    (hans : ∀ t a, i = .answered t a → ∀ basis limit f,
      c.running? = some (.request t (.getDifference basis limit) f) → AnswerOk s l basis limit a)
    {I' : List (Input Unit)} (hsub : ∀ x ∈ I', x ∈ I)
    (hcount : (I'.filter Input.isCommitted).length + (if i.isCommitted then 1 else 0) ≤
      (I.filter Input.isCommitted).length) :
    Proc s l (some st.state) (E ++ st.effects.toList) R I' T :=
  ⟨fun x hx => pr.tokens x (hsub x hx), fun h => (by cases h), fun c' h => by
    cases h; exact coreInv_step (pr.inv c rfl) i st so.emits so.fresh so.wf so.keeps so.cb hans hsub hcount⟩

theorem inFlight_perform {E : List (Effect Unit)} {I I' : List (Input Unit)} {i : Nat} {e : Effect Unit}
    (he : E[i]? = some e)
    (hI : (I'.filter Input.isCommitted).length ≤ (I.filter Input.isCommitted).length + (if e.isCommit then 1 else 0)) :
    inFlight (E.eraseIdx i) I' ≤ inFlight E I := by
  have := count_eraseIdx he Effect.isCommit
  unfold inFlight
  cases hc : e.isCommit <;> simp only [hc] at this hI <;> simp at this hI <;> omega

theorem proc_perform {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {e : Effect Unit} (he : E[i]? = some e)
    (R' : List (Token × Request)) (I' : List (Input Unit)) (T' : List Token)
    (hR : ∀ r ∈ R', r ∈ R ∨ Effect.send r.1 r.2 = e)
    (hI : ∀ x ∈ I', x ∈ I ∨ (x.token? = e.token? ∧ x.token?.isSome ∧ ∀ t a, x ≠ .answered t a))
    (hT : ∀ t ∈ T', t ∈ T ∨ e.token? = some t)
    (hcount : (I'.filter Input.isCommitted).length ≤ (I.filter Input.isCommitted).length + (if e.isCommit then 1 else 0))
    (hcd : ∀ t r, Input.committed t r ∈ I' →
      Input.committed t r ∈ I ∨ (∃ p, e = .commit t p) ∨ ∃ f, e = .replayPrebuilt t f) :
    Proc s l core (E.eraseIdx i) R' I' T' := by
  have hmem : e ∈ E := List.mem_of_getElem? he
  cases hc : core with
  | none => rw [hc] at pr; rw [(pr.idle rfl).1] at hmem; cases hmem
  | some c =>
    rw [hc] at pr
    have ci := pr.inv c rfl
    refine ⟨fun x hx => ?_, fun h => (by cases h), fun c' h => ?_⟩
    · rcases hI x hx with h | h
      · exact pr.tokens x h
      · exact h.2.1
    cases h
    apply coreInv_lists ci _ R' I' T' (fun x hx => mem_eraseIdx hx)
    · intro r hr
      rcases hR r hr with h | h
      · exact .inl h
      · exact .inr (h ▸ hmem)
    · intro x hx
      rcases hI x hx with h | ⟨htok, _, hna⟩
      · exact .inl h
      · exact .inr ⟨fun t ht => ci.freshEffects e hmem t (by rw [← htok]; exact ht),
          fun t a hx' => absurd hx' (hna t a)⟩
    · intro t ht
      rcases hT t ht with h | h
      · exact .inl h
      · exact .inr (ci.freshEffects e hmem t h)
    · exact inFlight_perform he hcount
    · intro t r hx
      rcases hcd t r hx with h | ⟨p, rfl⟩ | ⟨f, rfl⟩
      · exact .inl h
      · exact .inr (ci.commitHead t p hmem).1
      · exact .inr (ci.prebuiltHead t f hmem)

theorem proc_reply {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {t : Token} {r : Request} (hr : R[i]? = some (t, r)) (a : Answer Unit)
    (hok : ∀ basis limit, r = .getDifference basis limit → AnswerOk s l basis limit a)
    (htl : ∀ P, a = .differenceTooLong P → P ≤ s.pts) (hst : ∀ x, a = .firstPage x → x.pts ≤ s.pts) :
    Proc s l core E (R.eraseIdx i) (I ++ [.answered t a]) T := by
  have hmem : (t, r) ∈ R := List.mem_of_getElem? hr
  cases hc : core with
  | none => rw [hc] at pr; rw [(pr.idle rfl).2.1] at hmem; cases hmem
  | some c =>
    rw [hc] at pr
    have ci := pr.inv c rfl
    refine ⟨fun x hx => ?_, fun h => (by cases h), fun c' h => ?_⟩
    · rcases List.mem_append.mp hx with hx | hx
      · exact pr.tokens x hx
      · simp at hx; subst hx; rfl
    cases h
    apply coreInv_lists ci E _ _ T (fun x hx => hx) (fun x hx => .inl (mem_eraseIdx hx))
    · intro x hx
      rcases List.mem_append.mp hx with hx | hx
      · exact .inl hx
      · simp at hx; subst hx
        refine .inr ⟨fun t' ht' => ?_, fun t' a' h => ?_⟩
        · simp [Input.token?] at ht'; subst ht'; exact ci.freshRequests _ hmem
        · simp at h; obtain ⟨rfl, rfl⟩ := h
          exact ⟨fun basis limit f hrun => hok basis limit (ci.requests _ r hmem _ f hrun), htl, hst⟩
    · exact fun t h => .inl h
    · unfold inFlight; simp [List.filter_append, Input.isCommitted]
    · intro t' r' hx; simp at hx; exact .inl hx

/-- A first launch's batch's answer goes in (M8b), with its pages computed: its token is fresh, its state at most the
server's, and no plan comes of it. -/
theorem proc_batchAnswer {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {c : State Unit} (hc : core = some c) {t : Token} {st : AccountState}
    (hfresh : t.n < c.nextToken) (hst : st.pts ≤ s.pts) :
    Proc s l core E R (I ++ [.answered t (.firstPage st)]) T := by
  subst hc
  have ci := pr.inv c rfl
  refine ⟨fun x hx => ?_, fun h => (by cases h), fun c' h => ?_⟩
  · rcases List.mem_append.mp hx with hx | hx
    · exact pr.tokens x hx
    · simp at hx; subst hx; rfl
  cases h
  apply coreInv_lists ci E R _ T (fun x hx => hx) (fun x hx => .inl hx)
  · intro x hx
    rcases List.mem_append.mp hx with hx | hx
    · exact .inl hx
    · simp at hx; subst hx
      refine .inr ⟨fun t' ht' => ?_, fun t' a' h => ?_⟩
      · simp [Input.token?] at ht'; subst ht'; exact hfresh
      · simp at h; obtain ⟨rfl, rfl⟩ := h
        exact ⟨fun _ _ _ _ => .inl (.inr ⟨st, rfl⟩), fun P h => (by cases h), fun x h => by cases h; exact hst⟩
  · exact fun t h => .inl h
  · unfold inFlight; simp [List.filter_append, Input.isCommitted]
  · intro t' r' hx; simp at hx; exact .inl hx

theorem proc_fire {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {t : Token} (ht : T[i]? = some t) :
    Proc s l core E R (I ++ [.timerFired t]) (T.eraseIdx i) := by
  have hmem : t ∈ T := List.mem_of_getElem? ht
  cases hc : core with
  | none => rw [hc] at pr; rw [(pr.idle rfl).2.2.2] at hmem; cases hmem
  | some c =>
    rw [hc] at pr
    have ci := pr.inv c rfl
    refine ⟨fun x hx => ?_, fun h => (by cases h), fun c' h => ?_⟩
    · rcases List.mem_append.mp hx with hx | hx
      · exact pr.tokens x hx
      · simp at hx; subst hx; rfl
    cases h
    apply coreInv_lists ci E R _ _ (fun x hx => hx) (fun x hx => .inl hx)
    · intro x hx
      rcases List.mem_append.mp hx with hx | hx
      · exact .inl hx
      · simp at hx; subst hx
        refine .inr ⟨fun t' ht' => ?_, fun t' a' h => by cases h⟩
        simp [Input.token?] at ht'; subst ht'; exact ci.freshTimers _ hmem
    · exact fun t' h => .inl (mem_eraseIdx h)
    · unfold inFlight; simp [List.filter_append, Input.isCommitted]
    · intro t' r' hx; simp at hx; exact .inl hx

/-- An input with a token the core has given out joins its inbox (a reset's write's result). -/
theorem proc_addInput {s : Server} {l : Limits} {c : State Unit} {E R I T} (pr : Proc s l (some c) E R I T)
    (x : Input Unit) (hx : ∀ t, x.token? = some t → t.n < c.nextToken) (hsome : x.token?.isSome)
    (hna : ∀ t a, x ≠ .answered t a) (hnc : x.isCommitted = false) : Proc s l (some c) E R (I ++ [x]) T := by
  have ci := pr.inv c rfl
  refine ⟨fun y hy => ?_, fun h => (by cases h), fun c' h => ?_⟩
  · rcases List.mem_append.mp hy with hy | hy
    · exact pr.tokens y hy
    · simp at hy; subst hy; exact hsome
  cases h
  apply coreInv_lists ci E R _ T (fun y hy => hy) (fun y hy => .inl hy)
  · intro y hy
    rcases List.mem_append.mp hy with hy | hy
    · exact .inl hy
    · simp at hy; subst hy; exact .inr ⟨hx, fun t a h => absurd h (hna t a)⟩
  · exact fun t h => .inl h
  · unfold inFlight; simp [List.filter_append, hnc]
  · intro t r hy
    rcases List.mem_append.mp hy with hy | hy
    · exact .inl hy
    · simp at hy; subst hy; simp [Input.isCommitted] at hnc

theorem proc_none {s : Server} {l : Limits} : Proc s l none [] [] [] [] :=
  ⟨fun x hx => (by cases hx), fun _ => ⟨rfl, rfl, rfl, rfl⟩, fun c h => by cases h⟩

theorem answerOf_tooLong {w : World} {r : Request} {s' : Server} {P : Nat}
    (h : w.answerOf r = some (s', .differenceTooLong P)) : P ≤ w.server.pts := by
  unfold World.answerOf at h
  simp only [Option.map_eq_some_iff, Prod.mk.injEq] at h
  obtain ⟨a', ha', _, rfl⟩ := h
  cases r with
  | firstPage _ _ => simp [Request.wire, Server.answer, WireAnswer.toAnswer] at ha'
  | getDifference basis limit =>
    simp only [Request.wire, Server.answer, Option.bind_some] at ha'
    unfold Server.difference at ha'
    split at ha'
    · simp [WireAnswer.toAnswer] at ha'
    · split at ha'
      · simp [WireAnswer.toAnswer] at ha'; omega
      · dsimp only at ha'; split at ha' <;> simp [WireAnswer.toAnswer] at ha'

/-- getState's answer is the server's state: at most its pts (M8a). -/
theorem answerOf_state {w : World} {r : Request} {s' : Server} {st : AccountState}
    (h : w.answerOf r = some (s', .firstPage st)) : st.pts ≤ w.server.pts := by
  unfold World.answerOf at h
  simp only [Option.map_eq_some_iff, Prod.mk.injEq] at h
  obtain ⟨a', ha', _, rfl⟩ := h
  cases r with
  | firstPage _ _ =>
    simp only [Request.wire, Server.answer, Option.bind_some] at ha'
    simp [WireAnswer.toAnswer] at ha'
    rw [← ha']; simp [WireState.toState, Server.state]
  | getDifference basis limit =>
    simp only [Request.wire, Server.answer, Option.bind_some] at ha'
    unfold Server.difference at ha'
    split at ha'
    · simp [WireAnswer.toAnswer] at ha'
    · split at ha'
      · simp [WireAnswer.toAnswer] at ha'
      · dsimp only at ha'; split at ha' <;> simp [WireAnswer.toAnswer] at ha'

theorem proc_perform_input {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {e : Effect Unit} (he : E[i]? = some e) (x : Input Unit)
    (htok : x.token? = e.token?) (hsome : x.token?.isSome) (hna : ∀ t a, x ≠ .answered t a)
    (hnc : x.isCommitted = false) : Proc s l core (E.eraseIdx i) R (I ++ [x]) T :=
  proc_perform pr he R (I ++ [x]) T (fun r h => .inl h)
    (fun y hy => by
      rcases List.mem_append.mp hy with hy | hy
      · exact .inl hy
      · simp at hy; subst hy; exact .inr ⟨htok, hsome, hna⟩)
    (fun t h => .inl h)
    (by simp [List.filter_append, hnc])
    (fun t r hy => by
      rcases List.mem_append.mp hy with hy | hy
      · exact .inl hy
      · simp at hy; subst hy; simp [Input.isCommitted] at hnc)

theorem proc_perform_drop {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {e : Effect Unit} (he : E[i]? = some e) :
    Proc s l core (E.eraseIdx i) R I T :=
  proc_perform pr he R I T (fun r h => .inl h) (fun y h => .inl h) (fun t h => .inl h) (Nat.le_add_right _ _)
    (fun t r h => .inl h)

theorem proc_perform_send {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {t : Token} {r : Request} (he : E[i]? = some (.send t r)) :
    Proc s l core (E.eraseIdx i) (R ++ [(t, r)]) I T :=
  proc_perform pr he _ I T
    (fun x hx => by
      rcases List.mem_append.mp hx with hx | hx
      · exact .inl hx
      · simp at hx; subst hx; exact .inr rfl)
    (fun y h => .inl h) (fun t h => .inl h) (Nat.le_add_right _ _) (fun t r h => .inl h)

theorem proc_perform_timer {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {e : Effect Unit} (he : E[i]? = some e) {t : Token}
    (ht : e.token? = some t) : Proc s l core (E.eraseIdx i) R I (T ++ [t]) :=
  proc_perform pr he R I _ (fun r h => .inl h) (fun y h => .inl h)
    (fun t' h => by
      rcases List.mem_append.mp h with h | h
      · exact .inl h
      · simp at h; subst h; exact .inr ht)
    (Nat.le_add_right _ _) (fun t r h => .inl h)

theorem proc_perform_committed {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) {i : Nat} {e : Effect Unit} (he : E[i]? = some e) {t : Token}
    (res : CommitResult Unit) (hc : (∃ p, e = .commit t p) ∨ ∃ f, e = .replayPrebuilt t f) :
    Proc s l core (E.eraseIdx i) R (I ++ [.committed t res]) T :=
  proc_perform pr he R _ T (fun r h => .inl h)
    (fun y hy => by
      rcases List.mem_append.mp hy with hy | hy
      · exact .inl hy
      · simp at hy; subst hy
        refine .inr ⟨?_, rfl, fun _ _ h => by cases h⟩
        rcases hc with ⟨p, rfl⟩ | ⟨f, rfl⟩ <;> rfl)
    (fun t h => .inl h)
    (by rcases hc with ⟨p, rfl⟩ | ⟨f, rfl⟩ <;> simp [List.filter_append, List.filter_cons, Input.isCommitted, Effect.isCommit])
    (fun t' r' hy => by
      rcases List.mem_append.mp hy with hy | hy
      · exact .inl hy
      · simp at hy; obtain ⟨rfl, rfl⟩ := hy; exact .inr hc)

/-! ### The channel part of the world

`Inv` is the account's: the channel machine's part of the world (`chan`) and of the store (`store.channels`) are not in
it, and a delivery mark (a channel's push or answer) changes nothing the account reads of the server. -/

theorem inv_chan {w : World} (inv : Inv w) (cw : ChannelWorld) : Inv { w with chan := cw } :=
  ⟨inv.shape, inv.store, inv.pushes, inv.app, inv.ext, inv.resets⟩

theorem inv_pages {w : World} (inv : Inv w) (ps : List (SyncCore.One.Position Unit)) : Inv { w with pages := ps } :=
  ⟨inv.shape, inv.store, inv.pushes, inv.app, inv.ext, inv.resets⟩

/-! ### A page's moves (phase C3, O1) -/

/-- `recordPage` records the channel's position and changes nothing else. -/
theorem next_recordPage {w w' : World} {c : Nat} (h : w.next (.recordPage c) = some w') :
    w' = { w with pages := w.pages ++ [w.positionOf c] } ∧ w.chan.core.isSome = true := by
  simp only [World.next] at h
  split at h
  · rename_i hc
    simp only [Option.some.injEq] at h
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hc
    exact ⟨h.symm, hc.1.1⟩
  · cases h

/-- `observe` feeds the channel machine a reachable recorded position and drops it from the list. -/
theorem next_observe {w w' : World} {i : Nat} (h : w.next (.observe i) = some w') :
    ∃ p, w.pages[i]? = some p ∧ p.reachable = true ∧ w.chan.core.isSome = true ∧
      w' = { w with pages := w.pages.eraseIdx i }.chFeed (observeInput p) := by
  simp only [World.next] at h
  split at h
  · rename_i hc
    split at h
    · rename_i p hp
      split at h
      · rename_i hr
        simp only [Option.some.injEq] at h
        exact ⟨p, hp, hr, hc, h.symm⟩
      · cases h
    · cases h
  · cases h

theorem storeInv_channels {store : Store} {s : Server} (h : StoreInv store s) (x : ChannelStore) :
    StoreInv { store with channels := x } s :=
  ⟨h.agrees, h.peers, h.keys, h.ptsLe⟩

theorem inv_storeChannels {w : World} (inv : Inv w) (x : ChannelStore) :
    Inv { w with store := { w.store with channels := x } } :=
  ⟨inv.shape, storeInv_channels inv.store x, inv.pushes, inv.app, inv.ext, inv.resets⟩

theorem chFeed_eq (w : World) (i : Channels.Input Unit) : ∃ cw, w.chFeed i = { w with chan := cw } := by
  unfold World.chFeed
  split
  · exact ⟨_, rfl⟩
  · exact ⟨w.chan, rfl⟩

theorem inv_chFeed {w : World} (inv : Inv w) (i : Channels.Input Unit) : Inv (w.chFeed i) := by
  obtain ⟨cw, h⟩ := chFeed_eq w i; rw [h]; exact inv_chan inv cw

theorem inv_askNamedResets {w : World} (inv : Inv w) : Inv w.askNamedResets := by
  obtain ⟨x, cw, h⟩ := askNamedResets_eq w; rw [h]; exact inv_chan (inv_storeChannels inv { w.store.channels with owed := x }) cw

theorem inv_askAfterCommit {w : World} (inv : Inv w) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    Inv (w.askAfterCommit p r) := by
  obtain ⟨x, cw, h⟩ := askAfterCommit_eq w p r; rw [h]; exact inv_chan (inv_storeChannels inv { w.store.channels with owed := x }) cw

theorem inv_chFeed_fold {α : Type} {w : World} (inv : Inv w) (l : List α) (f : α → Channels.Input Unit) :
    Inv (l.foldl (fun w x => w.chFeed (f x)) w) := by
  induction l generalizing w with
  | nil => exact inv
  | cons x rest ih => exact ih (inv_chFeed inv (f x))

/-- The server moves only by delivery marks: the account's view is the same, and it is as reachable. -/
def Marks (s s' : Server) : Prop := AcctSame s s' ∧ ∀ shape, ServerReachable shape s → ServerReachable shape s'

theorem Marks.refl (s : Server) : Marks s s := ⟨AcctSame.refl s, fun _ h => h⟩

theorem Marks.trans {a b c : Server} (h1 : Marks a b) (h2 : Marks b c) : Marks a c :=
  ⟨h1.1.trans h2.1, fun sh h => h2.2 sh (h1.2 sh h)⟩

theorem marks_setDelivered (s : Server) (c p : Nat) : Marks s (s.setDelivered c p) :=
  ⟨acctSame_setDelivered s c p, fun _ h => .setDelivered c p h⟩

theorem marks_noteDelivered (s : Server) (c p : Nat) : Marks s (s.noteDelivered c p) :=
  ⟨acctSame_noteDelivered s c p, fun _ h => .noteDelivered c p h⟩

theorem marks_setDelivered_fold (s : Server) (l : List (Nat × Nat × ResetTop)) :
    Marks s (l.foldl (fun server d => server.setDelivered d.1 d.2.1) s) := by
  induction l generalizing s with
  | nil => exact Marks.refl s
  | cons d rest ih => exact (marks_setDelivered s d.1 d.2.1).trans (ih _)

/-- A fold that skips the items `p` leaves out is the fold over the items it keeps. -/
theorem foldl_ite_filter {α β : Type} (l : List α) (p : α → Bool) (f : β → α → β) (init : β) :
    l.foldl (fun x a => if p a then f x a else x) init = (l.filter p).foldl f init := by
  induction l generalizing init with
  | nil => rfl
  | cons a rest ih =>
    cases h : p a with
    | true => rw [List.filter_cons_of_pos (by simp [h])]; simp only [List.foldl_cons, h, ↓reduceIte]; exact ih _
    | false => rw [List.filter_cons_of_neg (by simp [h])]; simp only [List.foldl_cons, h, Bool.false_eq_true, ↓reduceIte]; exact ih _

/-- A reset's answer marks delivered only its listed channels' pts (M8a). -/
theorem marks_setDelivered_listed (s : Server) (l : List (Nat × Nat × ResetTop)) :
    Marks s (l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) s) := by
  induction l generalizing s with
  | nil => exact Marks.refl s
  | cons d rest ih =>
    simp only [List.foldl_cons]
    split
    · exact (marks_setDelivered s d.1 d.2.1).trans (ih _)
    · exact ih s

theorem inv_chFeed_fold_ite {α : Type} {w : World} (inv : Inv w) (l : List α) (p : α → Bool)
    (f : α → Channels.Input Unit) : Inv (l.foldl (fun w x => if p x then w.chFeed (f x) else w) w) := by
  induction l generalizing w with
  | nil => exact inv
  | cons x rest ih =>
    simp only [List.foldl_cons]
    split
    · exact ih (inv_chFeed inv (f x))
    · exact ih inv

theorem marks_dialog (s : Server) (chat : Peer) (top : Nat) : Marks s (s.dialog chat top).server := by
  unfold Server.dialog
  dsimp only
  split
  · exact marks_setDelivered _ _ _
  · exact Marks.refl s

theorem marks_dialogsOf (s : Server) (chats : List Peer) : Marks s (s.dialogsOf chats).server := by
  unfold Server.dialogsOf
  suffices ∀ (acc : Dialogs), Marks s acc.server → Marks s (chats.foldl Dialogs.add acc).server from
    this _ (Marks.refl s)
  induction chats with
  | nil => intro acc h; exact h
  | cons c rest ih =>
    intro acc h
    apply ih
    unfold Dialogs.add
    split
    · exact h
    · exact h.trans (marks_dialog _ _ 0)

theorem marks_channelDifference (s : Server) (l : Limits) (c p k : Nat) :
    Marks s (s.channelDifference l c p k).server := by
  unfold Server.channelDifference
  dsimp only
  split
  · exact marks_setDelivered _ _ _
  · split
    · exact marks_dialog _ _ 0
    · exact marks_noteDelivered _ _ _

theorem marks_chAnswerOf {w : World} {r : Channels.Request} {s' : Server} {a : Channels.Answer Unit}
    (h : w.chAnswerOf r = some (s', a)) : Marks w.server s' := by
  have hans : Marks w.server (w.server.answer w.limits r.wire).1 := by
    cases r with
    | difference c p k => exact marks_channelDifference _ _ _ _ _
    | dialog c => exact marks_dialogsOf _ _
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact Marks.refl _
  · split at h
    · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact hans
    · split at h
      · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h
        exact hans.trans (marks_setDelivered _ _ _)
      · cases h

/-- A server moved by delivery marks keeps the invariant: it extends the old one by nothing. -/
theorem inv_marks {w : World} (inv : Inv w) {s' : Server} (hm : Marks w.server s') : Inv { w with server := s' } := by
  obtain ⟨shape, hnd, h⟩ := inv.shape
  have h' := hm.2 shape h
  have hext : Extends w.server s' := ⟨[], by rw [hm.1.log, List.append_nil]⟩
  have hle : w.server.pts ≤ s'.pts := by rw [hm.1.pts]; exact Nat.le_refl _
  exact ⟨⟨shape, hnd, h'⟩, storeInv_extend h h' hext inv.store, fun p hp => genuine_extend (inv.pushes p hp) hext,
    proc_extend inv.app hext hle, proc_extend inv.ext hext hle, resetsInv_extend inv.resets hext hle hm.2⟩

/-! ### The world's moves -/

theorem Mutation.isChannel_of_channel? {m : Mutation} (h : m.channel? = none) : m.isChannel = false := by
  unfold Mutation.channel? at h; unfold Mutation.isChannel
  cases hc : m.chat? with
  | none => simp
  | some c => rw [hc] at h; cases c <;> simp_all [Peer.isChannel]

/-- A mutation: the server's new entry is pushed to the app as an account group when the mutation acts on an account
chat; a channel's goes to the channel's pushes, which `Inv` does not read. -/
theorem inv_mutate {w : World} (inv : Inv w) (m : Mutation) : Inv (w.mutated m) := by
  obtain ⟨shape, hnd, hreach⟩ := inv.shape
  have hreach' : ServerReachable shape (w.server.mutate m).1 := .mutate m hreach
  have hext : Extends w.server (w.server.mutate m).1 := extends_mutate hreach m
  have hle := pts_le_of_extends hreach hreach' hext
  have hlog := mutate_log (s := w.server) m
  have base : Inv { w with server := (w.server.mutate m).1 } :=
    ⟨⟨shape, hnd, hreach'⟩, storeInv_extend hreach hreach' hext inv.store,
      fun p hp => genuine_extend (inv.pushes p hp) hext, proc_extend inv.app hext hle, proc_extend inv.ext hext hle,
      resetsInv_extend inv.resets hext hle (fun _ h => .mutate m h)⟩
  unfold World.mutated
  dsimp only
  split
  · split
    · exact base
    · exact inv_chan base _
  · rename_i e he hch
    have hacc := Mutation.isChannel_of_channel? hch
    refine ⟨base.shape, base.store, ?_, base.app, base.ext, base.resets⟩
    intro p hp
    rcases List.mem_append.mp hp with hp | hp
    · exact base.pushes p hp
    · simp only [List.mem_singleton] at hp
      subst hp
      intro g hg
      have hg' : g = e.group := by simpa using hg
      subst hg'
      exact .inr (.inr ⟨e, by
        show e ∈ (w.server.mutate m).1.accountLog
        rw [hlog]; simp [Mutation.accountEntry, hacc, he], rfl⟩)
  · exact base

theorem inv_feed {w : World} (inv : Inv w) {c : State Unit} (hcore : w.core = some c) (i : Input Unit)
    (I' : List (Input Unit)) (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (hi : ∀ gs src, i = .pushed gs src → Genuine w.server gs)
    (htl : ∀ t P, i = .answered t (.differenceTooLong P) → P ≤ w.server.pts)
    (hst : ∀ t st, i = .answered t (.firstPage st) → st.pts ≤ w.server.pts)
    (hans : ∀ t a, i = .answered t a → ∀ basis limit f,
      c.running? = some (.request t (.getDifference basis limit) f) → AnswerOk w.server w.limits basis limit a)
    (hsub : ∀ x ∈ I', x ∈ w.inbox)
    (hcount : (I'.filter Input.isCommitted).length + (if i.isCommitted then 1 else 0) ≤
      (w.inbox.filter Input.isCommitted).length)
    (hp : ∀ p ∈ P', p ∈ w.pushes) :
    Inv ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
  have pr := inv.app
  rw [hcore] at pr
  have so := stepOk_app (pr.inv c rfl) i hi htl hst
  have ri := inv.resets
  rw [hcore] at ri
  have hfeed : ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) =
      { w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n, core := some (c.step i).state,
               effects := w.effects ++ (c.step i).effects.toList } := by
    simp only [World.feed, hcore]
  rw [hfeed]
  exact ⟨inv.shape, inv.store, fun p h => inv.pushes p (hp p h), proc_feed pr i so hans hsub hcount, inv.ext,
    resetsInv_advance ri so.fresh.1⟩

/-- Feeding an input that is neither a push nor an answer nor a commit's result (the legacy inputs, a foreground). -/
theorem inv_feedPlain {w : World} (inv : Inv w) (hcs : w.core.isSome = true) (i : Input Unit) (n : Nat)
    (hp : ∀ gs src, i ≠ .pushed gs src) (ha : ∀ t a, i ≠ .answered t a) (hc : i.isCommitted = false) :
    Inv ({ w with nextLegacyId := n }.feed i) := by
  obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
  exact inv_feed inv hcore i w.inbox w.pushes w.owedResets n (fun gs src h => absurd h (hp gs src))
    (fun t P h => absurd h (ha t _)) (fun t x h => absurd h (ha t _)) (fun t a h => absurd h (ha t a)) (fun x hx => hx) (by simp [hc])
    (fun p hp => hp)

theorem inv_appInit {w : World} (inv : Inv w) (hcore : w.core = none) :
    Inv { w with core := some (Account.initial w.policy) } := by
  have pr := inv.app
  rw [hcore] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  have ri := inv.resets
  rw [hcore] at ri
  obtain ⟨h1, h2⟩ := ri.idle rfl
  obtain ⟨f1, f2⟩ := ri.firstIdle rfl
  refine ⟨inv.shape, inv.store, inv.pushes, ⟨pr.tokens, fun h => (by cases h), fun c h => ?_⟩, inv.ext,
    ⟨fun h => (by cases h), fun c _ x hx => ?_, fun c _ x hx => ?_, ri.replyLe, ri.answersOk,
      fun h => (by cases h), fun c _ x hx => ?_, fun c _ x hx => ?_, ri.firstLe, ri.firstAnswersOk, ri.pagesOk⟩⟩
  · cases h
    show CoreInv _ _ w.effects w.requests w.inbox w.timers _
    rw [he, hr, hi, ht]; exact coreInv_initial _
  · have hx' : x ∈ w.accountResets := hx
    rw [h1] at hx'; cases hx'
  · have hx' : x ∈ w.accountResetAnswers := hx
    rw [h2] at hx'; cases hx'
  · have hx' : x ∈ w.firstLaunches := hx
    rw [f1] at hx'; cases hx'
  · have hx' : x ∈ w.firstLaunchAnswers := hx
    rw [f2] at hx'; cases hx'

theorem feed_none (w : World) (hc : w.core = none) (i : Input Unit) : w.feed i = w := by
  unfold World.feed; rw [hc]

/-- The channel machine starts; its first inputs (the owed resets) are its own. -/
theorem inv_channelsStarted {w : World} (inv : Inv w) : Inv w.channelsStarted := by
  unfold World.channelsStarted
  dsimp only
  split
  · exact inv_chan inv _
  · exact inv_chFeed (inv_chan inv _) _

/-- A launch starts the account machine, and the channel machine once the store has a state (M8a). -/
theorem inv_launch {w : World} (inv : Inv w) (hcore : w.core = none) : Inv w.launched := by
  have hstart := inv_feed (inv_appInit inv hcore) rfl .launched w.inbox w.pushes
    w.owedResets w.nextLegacyId (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun _ _ h => by cases h)
    (fun _ _ h => by cases h) (fun x hx => hx) (by simp [Input.isCommitted]) (fun p hp => hp)
  unfold World.launched
  dsimp only
  split
  · exact inv_channelsStarted hstart
  · exact hstart

theorem inv_extFeed {w : World} (inv : Inv w) {c : State Unit} (hext : w.ext = some c) (i : Input Unit)
    (I' : List (Input Unit)) (hi : ∀ gs src, i = .pushed gs src → Genuine w.server gs)
    (hans : ∀ t a, i = .answered t a → ∀ basis limit f,
      c.running? = some (.request t (.getDifference basis limit) f) → AnswerOk w.server w.limits basis limit a)
    (hsub : ∀ x ∈ I', x ∈ w.extInbox)
    (hcount : (I'.filter Input.isCommitted).length + (if i.isCommitted then 1 else 0) ≤
      (w.extInbox.filter Input.isCommitted).length) :
    Inv ({ w with extInbox := I' }.extFeed i) := by
  have pr := inv.ext
  rw [hext] at pr
  have so := stepOk_ext (pr.inv c rfl) i hi
  have hfeed : ({ w with extInbox := I' }.extFeed i) =
      { w with extInbox := I', ext := some (c.stepExtension i).state,
               extEffects := w.extEffects ++ (c.stepExtension i).effects.toList } := by
    simp only [World.extFeed, hext]
  rw [hfeed]
  exact ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_feed pr i so hans hsub hcount, inv.resets⟩

theorem inv_extInit {w : World} (inv : Inv w) (hext : w.ext = none) :
    Inv { w with ext := some (Account.initial { kind := .notificationExtension }) } := by
  have pr := inv.ext
  rw [hext] at pr
  obtain ⟨he, hr, hi, ht⟩ := pr.idle rfl
  refine ⟨inv.shape, inv.store, inv.pushes, inv.app, ⟨pr.tokens, fun h => (by cases h), fun c h => ?_⟩, inv.resets⟩
  cases h
  show CoreInv _ _ w.extEffects w.extRequests w.extInbox w.extTimers _
  rw [he, hr, hi, ht]; exact coreInv_initial _

theorem core_of_mem {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T} (pr : Proc s l core E R I T)
    {e : Effect Unit} (he : e ∈ E) : ∃ c, core = some c := by
  cases hc : core with
  | none => rw [hc] at pr; rw [(pr.idle rfl).1] at he; cases he
  | some c => exact ⟨c, rfl⟩

/-- Dropping held pages keeps the invariant (M8b). -/
theorem inv_filterPages {w : World} (inv : Inv w)
    (f : Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop) → Bool) :
    Inv { w with batchPages := w.batchPages.filter f } :=
  ⟨inv.shape, inv.store, inv.pushes, inv.app, inv.ext,
    ⟨inv.resets.idle, inv.resets.freshResets, inv.resets.freshAnswers, inv.resets.replyLe, inv.resets.answersOk,
      inv.resets.firstIdle, inv.resets.freshFirsts, inv.resets.freshFirstAnswers, inv.resets.firstLe,
      inv.resets.firstAnswersOk, fun y hy => inv.resets.pagesOk y (List.mem_filter.mp hy).1⟩⟩

theorem inv_perform {w : World} (inv : Inv w) {i : Nat} {e : Effect Unit} (he : w.effects[i]? = some e) :
    Inv ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  obtain ⟨c, hcore⟩ := core_of_mem inv.app hmem
  have ci := inv.app.inv c hcore
  cases e with
  | readPollInputs t =>
    exact ⟨inv.shape, inv.store, inv.pushes,
      proc_perform_input inv.app he _ rfl rfl (fun _ _ h => by cases h) rfl, inv.ext, inv.resets⟩
  | send t r => exact ⟨inv.shape, inv.store, inv.pushes, proc_perform_send inv.app he, inv.ext, inv.resets⟩
  | commit t p =>
    obtain ⟨shape, _, hreach⟩ := inv.shape
    have moved : Inv ({ w with effects := w.effects.eraseIdx i }.commitMoved t p) :=
      ⟨inv.shape, storeInv_of_facts (commit_ok hreach inv.store (ci.commitHead t p hmem).2),
        inv.pushes, proc_perform_committed inv.app he _ (.inl ⟨p, rfl⟩), inv.ext, inv.resets⟩
    obtain ⟨o, cw, heq⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
    rw [heq]
    exact inv_chan (inv_storeChannels moved { (w.store.commit p).store.channels with owed := o }) cw
  | startTimer t d =>
    exact ⟨inv.shape, inv.store, inv.pushes, proc_perform_timer inv.app he rfl, inv.ext, inv.resets⟩
  | waitBeforeReset t d =>
    exact ⟨inv.shape, inv.store, inv.pushes, proc_perform_timer inv.app he rfl, inv.ext, inv.resets⟩
  | resetAccount t P =>
    have ri := inv.resets
    refine ⟨inv.shape, inv.store, inv.pushes, proc_perform_drop inv.app he, inv.ext,
      ⟨fun h => ?_, fun c' h x hx => ?_, ri.freshAnswers, fun x hx => ?_, ri.answersOk,
        ri.firstIdle, ri.freshFirsts, ri.freshFirstAnswers, ri.firstLe, ri.firstAnswersOk, ri.pagesOk⟩⟩
    · rw [hcore] at h; cases h
    · rcases List.mem_append.mp hx with hx | hx
      · exact ri.freshResets c' h x hx
      · simp at hx; subst hx; rw [hcore] at h; cases h; exact ci.freshEffects _ hmem t rfl
    · rcases List.mem_append.mp hx with hx | hx
      · exact ri.replyLe x hx
      · simp at hx; subst hx; exact ci.resetEffects t P hmem
  | firstLaunchCommit t b st =>
    have ri := inv.resets
    obtain ⟨shape, hnd, hreach⟩ := inv.shape
    have hfresh : ∀ c', w.core = some c' → t.n < c'.nextToken := fun c' h => by
      rw [hcore] at h; cases h; exact ci.freshEffects _ hmem t rfl
    have hle : st.pts ≤ w.server.pts := ci.firstEffects t b st hmem
    -- The commit with pages `tops` whose answer is fine.
    have commit : ∀ tops, FirstAnswerOk w.server (t, st, tops) →
        Inv { w with effects := w.effects.eraseIdx i, firstLaunchAnswers := w.firstLaunchAnswers ++ [(t, st, tops)] } :=
      fun tops hok => ⟨inv.shape, inv.store, inv.pushes, proc_perform_drop inv.app he, inv.ext,
        ⟨ri.idle, ri.freshResets, ri.freshAnswers, ri.replyLe, ri.answersOk,
          fun h => (by rw [hcore] at h; cases h), ri.freshFirsts, fun c' h y hy => by
            rcases List.mem_append.mp hy with hy | hy
            · exact ri.freshFirstAnswers c' h y hy
            · simp at hy; subst hy; exact hfresh c' h,
          ri.firstLe, fun y hy => by
            rcases List.mem_append.mp hy with hy | hy
            · exact ri.firstAnswersOk y hy
            · simp at hy; subst hy; exact hok, ri.pagesOk⟩⟩
    show Inv (World.performEffect _ (.firstLaunchCommit t b st))
    simp only [World.performEffect]
    split
    · rename_i page hfind
      have hpage := List.mem_of_find?_eq_some hfind
      have hst : page.2.1 = st := by
        have := List.find?_some hfind
        simp only [Bool.and_eq_true, beq_iff_eq] at this
        exact this.2
      have hok : FirstAnswerOk w.server (t, st, page.2.2.1) := by
        obtain ⟨shape', sa, hnd', ha, hs, hext, hP, ht⟩ := ri.pagesOk page hpage
        exact ⟨shape', sa, hnd', ha, hs, hext, hst ▸ hP, ht⟩
      exact inv_chan (inv_filterPages (commit page.2.2.1 hok) _) _
    · exact inv_chan (inv_marks (commit _ ⟨shape, w.server, hnd, hreach, hreach, Extends.refl _, hle, _, rfl⟩)
        (marks_setDelivered_listed _ _)) _
  | dispatch t ev =>
    exact ⟨inv.shape, inv.store, inv.pushes,
      proc_perform_input inv.app he _ rfl rfl (fun _ _ h => by cases h) rfl, inv.ext, inv.resets⟩
  | endChain t ev =>
    have base : ∀ b, Inv { w with effects := w.effects.eraseIdx i, inbox := w.inbox ++ [.chainEnded t b] } := fun b =>
      ⟨inv.shape, inv.store, inv.pushes,
        proc_perform_input inv.app he (.chainEnded t b) rfl rfl (fun _ _ h => by cases h) rfl, inv.ext, inv.resets⟩
    show Inv (World.performEffect _ (.endChain t ev))
    unfold World.performEffect
    dsimp only
    obtain ⟨x, cw, h⟩ := askNamedResets_eq { w with effects := w.effects.eraseIdx i }
    rw [h]
    exact inv_chan (inv_storeChannels (base _) { w.store.channels with owed := x }) cw
  | runCustom t id =>
    exact ⟨inv.shape, inv.store, inv.pushes,
      proc_perform_input inv.app he _ rfl rfl (fun _ _ h => by cases h) rfl, inv.ext, inv.resets⟩
  | probe t =>
    exact ⟨inv.shape, inv.store, inv.pushes,
      proc_perform_input inv.app he _ rfl rfl (fun _ _ h => by cases h) rfl, inv.ext, inv.resets⟩
  | replayPrebuilt t f =>
    exact ⟨inv.shape, inv.store, inv.pushes, proc_perform_committed inv.app he _ (.inr ⟨f, rfl⟩), inv.ext,
      inv.resets⟩
  | barrierPassed subs inc =>
    exact ⟨inv.shape, inv.store, inv.pushes, proc_perform_drop inv.app he, inv.ext, inv.resets⟩
  | status st =>
    exact ⟨inv.shape, inv.store, inv.pushes, proc_perform_drop inv.app he, inv.ext, inv.resets⟩

theorem inv_extPerform {w : World} (inv : Inv w) {i : Nat} {e : Effect Unit} (he : w.extEffects[i]? = some e) :
    Inv ({ w with extEffects := w.extEffects.eraseIdx i }.extPerformEffect e) := by
  have hmem : e ∈ w.extEffects := List.mem_of_getElem? he
  obtain ⟨c, hext⟩ := core_of_mem inv.ext hmem
  have ci := inv.ext.inv c hext
  have drop : Inv { w with extEffects := w.extEffects.eraseIdx i } :=
    ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_perform_drop inv.ext he, inv.resets⟩
  cases e with
  | readPollInputs t =>
    exact ⟨inv.shape, inv.store, inv.pushes, inv.app,
      proc_perform_input inv.ext he _ rfl rfl (fun _ _ h => by cases h) rfl, inv.resets⟩
  | send t r => exact ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_perform_send inv.ext he, inv.resets⟩
  | commit t p =>
    obtain ⟨shape, _, hreach⟩ := inv.shape
    exact ⟨inv.shape, storeInv_of_facts (commit_ok hreach inv.store (ci.commitHead t p hmem).2), inv.pushes,
      inv.app, proc_perform_committed inv.ext he _ (.inl ⟨p, rfl⟩), inv.resets⟩
  | startTimer t d =>
    exact ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_perform_timer inv.ext he rfl, inv.resets⟩
  | waitBeforeReset t d => exact drop
  | resetAccount t P => exact drop
  | firstLaunchCommit t st => exact drop
  | dispatch t ev => exact drop
  | endChain t ev => exact drop
  | runCustom t id => exact drop
  | probe t => exact drop
  | replayPrebuilt t f => exact drop
  | barrierPassed subs inc => exact drop
  | status st => exact drop

theorem inv_answer {w : World} (inv : Inv w) {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    {s' : Server} {a : Answer Unit} (hans : w.answerOf r = some (s', a)) :
    Inv { w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t a] } := by
  obtain ⟨hs, hdiff⟩ := answerOf_spec hans
  subst hs
  obtain ⟨shape, _, hreach⟩ := inv.shape
  exact ⟨inv.shape, inv.store, inv.pushes,
    proc_reply inv.app hr a (fun basis limit hreq =>
      .inr ⟨shape, w.server, hreach, Extends.refl _, hdiff basis limit hreq⟩)
      (fun P hP => answerOf_tooLong (by subst hP; exact hans))
      (fun x hx => answerOf_state (by subst hx; exact hans)), inv.ext, inv.resets⟩

/-- A request leaves without an answer for the core yet (M8b: the batch's state waits for its pages). -/
theorem proc_dropRequest {s : Server} {l : Limits} {core : Option (State Unit)} {E R I T}
    (pr : Proc s l core E R I T) (i : Nat) : Proc s l core E (R.eraseIdx i) I T := by
  cases hc : core with
  | none =>
    rw [hc] at pr
    obtain ⟨h1, h2, h3, h4⟩ := pr.idle rfl
    exact ⟨pr.tokens, fun _ => ⟨h1, by rw [h2]; simp, h3, h4⟩, fun c h => by cases h⟩
  | some c =>
    rw [hc] at pr
    have ci := pr.inv c rfl
    refine ⟨pr.tokens, fun h => (by cases h), fun c' h => ?_⟩
    cases h
    exact coreInv_lists ci E _ I T (fun x hx => hx) (fun x hx => .inl (mem_eraseIdx hx)) (fun x hx => .inl hx)
      (fun t h => .inl h) (Nat.le_refl _) (fun t r hx => .inl hx)

/-- The batch's state (M8b): its request leaves, and the state waits for the pages the server computes after it. -/
theorem inv_answerBatch {w : World} (inv : Inv w) {i : Nat} {t : Token} {r : Request}
    (hr : w.requests[i]? = some (t, r)) {s' : Server} {st : AccountState}
    (hans : w.answerOf r = some (s', .firstPage st)) :
    Inv { w with server := s', requests := w.requests.eraseIdx i, firstLaunches := w.firstLaunches ++ [(t, st)] } := by
  have hle := answerOf_state hans
  obtain ⟨hs, _⟩ := answerOf_spec hans
  subst hs
  have hmem : (t, r) ∈ w.requests := List.mem_of_getElem? hr
  have ri := inv.resets
  have hc : ∃ c, w.core = some c := by
    cases h : w.core with
    | none => have pr := inv.app; rw [h] at pr; rw [(pr.idle rfl).2.1] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  obtain ⟨c, hcore⟩ := hc
  have ci := inv.app.inv c hcore
  refine ⟨inv.shape, inv.store, inv.pushes, proc_dropRequest inv.app i, inv.ext,
    ⟨ri.idle, ri.freshResets, ri.freshAnswers, ri.replyLe, ri.answersOk,
      fun h => (by rw [hcore] at h; cases h), fun c' h y hy => ?_, ri.freshFirstAnswers,
      fun y hy => ?_, ri.firstAnswersOk, ri.pagesOk⟩⟩
  · rcases List.mem_append.mp hy with hy | hy
    · exact ri.freshFirsts c' h y hy
    · simp at hy; subst hy; rw [hcore] at h; cases h; exact ci.freshRequests _ hmem
  · rcases List.mem_append.mp hy with hy | hy
    · exact ri.firstLe y hy
    · simp at hy; subst hy; exact hle

theorem inv_extAnswer {w : World} (inv : Inv w) {i : Nat} {t : Token} {r : Request}
    (hr : w.extRequests[i]? = some (t, r)) {s' : Server} {a : Answer Unit} (hans : w.answerOf r = some (s', a)) :
    Inv { w with server := s', extRequests := w.extRequests.eraseIdx i, extInbox := w.extInbox ++ [.answered t a] } := by
  obtain ⟨hs, hdiff⟩ := answerOf_spec hans
  subst hs
  obtain ⟨shape, _, hreach⟩ := inv.shape
  exact ⟨inv.shape, inv.store, inv.pushes, inv.app,
    proc_reply inv.ext hr a (fun basis limit hreq =>
      .inr ⟨shape, w.server, hreach, Extends.refl _, hdiff basis limit hreq⟩)
      (fun P hP => answerOf_tooLong (by subst hP; exact hans))
      (fun x hx => answerOf_state (by subst hx; exact hans)), inv.resets⟩

theorem inv_answerReset {w : World} (inv : Inv w) {i : Nat} {x : Token × Nat} (hx : w.accountResets[i]? = some x) :
    Inv { w with accountResets := w.accountResets.eraseIdx i,
                 accountResetAnswers := w.accountResetAnswers ++ [(x.1, x.2, w.resetTops)] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨shape, hnd, hreach⟩ := inv.shape
  refine ⟨inv.shape, inv.store, inv.pushes, inv.app, inv.ext,
    ⟨fun h => ?_, fun c h y hy => ri.freshResets c h y (mem_eraseIdx hy), fun c h y hy => ?_,
      fun y hy => ri.replyLe y (mem_eraseIdx hy), fun y hy => ?_,
      ri.firstIdle, ri.freshFirsts, ri.freshFirstAnswers, ri.firstLe, ri.firstAnswersOk, ri.pagesOk⟩⟩
  · rw [(ri.idle h).1] at hmem; cases hmem
  · rcases List.mem_append.mp hy with hy | hy
    · exact ri.freshAnswers c h y hy
    · simp at hy; subst hy; exact ri.freshResets c h x hmem
  · rcases List.mem_append.mp hy with hy | hy
    · exact ri.answersOk y hy
    · simp at hy; subst hy
      exact ⟨shape, w.server, hnd, hreach, hreach, Extends.refl _, ri.replyLe x hmem, _, rfl⟩

theorem inv_commitReset {w : World} (inv : Inv w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (hst : w.store.state.isSome = true) :
    Inv { w with store := w.store.resetTo x.2.2 x.2.1, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
                 inbox := w.inbox ++ [.resetDone x.1 (w.store.resetTo x.2.2 x.2.1).state] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(ri.idle hc).2] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  obtain ⟨shape, sa, hnd, ha, hs, ⟨more, hmore⟩, hP, listed, htops⟩ := ri.answersOk x hmem
  obtain ⟨hag, hpe, hkn, hpts⟩ := resetH hnd ha hs hmore hP hst inv.store.peers inv.store.keys listed
  rw [← htops] at hag hpe hkn hpts
  have hle := pts_le_of_extends ha hs ⟨more, hmore⟩
  have pr := inv.app
  rw [hcore] at pr
  have pr' := proc_addInput pr (.resetDone x.1 (w.store.resetTo x.2.2 x.2.1).state)
    (fun t ht => by simp [Input.token?] at ht; subst ht; exact ri.freshAnswers c hcore x hmem) rfl
    (fun _ _ h => by cases h) rfl
  refine ⟨inv.shape, ⟨hag, hpe, hkn, ?_⟩, inv.pushes, ?_, inv.ext, ?_⟩
  · show (w.store.resetTo x.2.2 x.2.1).pts ≤ w.server.pts
    rw [hpts]; omega
  · show Proc _ _ w.core _ _ _ _
    rw [hcore]; exact pr'
  · exact ⟨fun h => (by rw [hcore] at h; cases h), fun c' h y hy => ri.freshResets c' h y hy,
      fun c' h y hy => ri.freshAnswers c' h y (mem_eraseIdx hy), ri.replyLe,
      fun y hy => ri.answersOk y (mem_eraseIdx hy),
      ri.firstIdle, ri.freshFirsts, ri.freshFirstAnswers, ri.firstLe, ri.firstAnswersOk, ri.pagesOk⟩

/-- An account reset past its answer (phase C2, `Store.resetPastTo`: another writer moved the account past the answer):
the stored pts kept, so `Inv` holds as for `inv_commitReset`, the store by `resetPastH`. -/
theorem inv_commitResetPast {w : World} (inv : Inv w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (hst : w.store.state.isSome = true) :
    Inv { w with store := w.store.resetPastTo x.2.2, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
                 inbox := w.inbox ++ [.resetDone x.1 (w.store.resetPastTo x.2.2).state] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(ri.idle hc).2] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  obtain ⟨shape, sa, hnd, ha, hs, ⟨more, hmore⟩, _, listed, htops⟩ := ri.answersOk x hmem
  obtain ⟨hag, hpe, hkn, hpts⟩ := resetPastH hnd ha hs hmore hst inv.store.agrees inv.store.peers inv.store.keys listed
  rw [← htops] at hag hpe hkn hpts
  have pr := inv.app
  rw [hcore] at pr
  have pr' := proc_addInput pr (.resetDone x.1 (w.store.resetPastTo x.2.2).state)
    (fun t ht => by simp [Input.token?] at ht; subst ht; exact ri.freshAnswers c hcore x hmem) rfl
    (fun _ _ h => by cases h) rfl
  refine ⟨inv.shape, ⟨hag, hpe, hkn, ?_⟩, inv.pushes, ?_, inv.ext, ?_⟩
  · show (w.store.resetPastTo x.2.2).pts ≤ w.server.pts
    rw [hpts]; exact inv.store.ptsLe
  · show Proc _ _ w.core _ _ _ _
    rw [hcore]; exact pr'
  · exact ⟨fun h => (by rw [hcore] at h; cases h), fun c' h y hy => ri.freshResets c' h y hy,
      fun c' h y hy => ri.freshAnswers c' h y (mem_eraseIdx hy), ri.replyLe,
      fun y hy => ri.answersOk y (mem_eraseIdx hy),
      ri.firstIdle, ri.freshFirsts, ri.freshFirstAnswers, ri.firstLe, ri.firstAnswersOk, ri.pagesOk⟩

/-- The account reset's write of the account's part, past its answer or not (`Store.accountResetWrite`). -/
theorem inv_commitResetWrite {w : World} (inv : Inv w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (hst : w.store.state.isSome = true) :
    Inv { w with store := w.store.accountResetWrite x.2.2 x.2.1, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
                 inbox := w.inbox ++ [.resetDone x.1 (w.store.accountResetWrite x.2.2 x.2.1).state] } := by
  by_cases hpast : x.2.1 < w.store.pts
  · have he : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetPastTo x.2.2 := if_pos hpast
    rw [he]; exact inv_commitResetPast inv hx hst
  · have he : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetTo x.2.2 x.2.1 := if_neg hpast
    rw [he]; exact inv_commitReset inv hx hst

/-- An account reset over a store without a state writes nothing (M8a): the core hears what is stored. -/
theorem inv_commitResetSkip {w : World} (inv : Inv w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) :
    Inv { w with accountResetAnswers := w.accountResetAnswers.eraseIdx i,
                 inbox := w.inbox ++ [.resetDone x.1 w.store.state] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(ri.idle hc).2] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  have pr := inv.app
  rw [hcore] at pr
  have pr' := proc_addInput pr (.resetDone x.1 w.store.state)
    (fun t ht => by simp [Input.token?] at ht; subst ht; exact ri.freshAnswers c hcore x hmem) rfl
    (fun _ _ h => by cases h) rfl
  refine ⟨inv.shape, inv.store, inv.pushes, ?_, inv.ext, ?_⟩
  · show Proc _ _ w.core _ _ _ _
    rw [hcore]; exact pr'
  · exact ⟨fun h => (by rw [hcore] at h; cases h), fun c' h y hy => ri.freshResets c' h y hy,
      fun c' h y hy => ri.freshAnswers c' h y (mem_eraseIdx hy), ri.replyLe,
      fun y hy => ri.answersOk y (mem_eraseIdx hy),
      ri.firstIdle, ri.freshFirsts, ri.freshFirstAnswers, ri.firstLe, ri.firstAnswersOk, ri.pagesOk⟩

/-- A batch's pages (M8b), computed after its state: held with it, and its answer goes in. -/
theorem inv_answerFirstPages {w : World} (inv : Inv w) {i : Nat} {x : Token × AccountState}
    (hx : w.firstLaunches[i]? = some x) :
    Inv { w with firstLaunches := w.firstLaunches.eraseIdx i,
                 batchPages := w.batchPages ++ [(x.1, x.2, w.resetTops, w.resetChannelDialogs)],
                 inbox := w.inbox ++ [.answered x.1 (.firstPage x.2)] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨shape, hnd, hreach⟩ := inv.shape
  have hc : ∃ c, w.core = some c := by
    cases h : w.core with
    | none => rw [(ri.firstIdle h).1] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  obtain ⟨c, hcore⟩ := hc
  refine ⟨inv.shape, inv.store, inv.pushes,
    proc_batchAnswer inv.app hcore (ri.freshFirsts c hcore x hmem) (ri.firstLe x hmem), inv.ext,
    ⟨ri.idle, ri.freshResets, ri.freshAnswers, ri.replyLe, ri.answersOk,
      fun h => ?_, fun c h y hy => ri.freshFirsts c h y (mem_eraseIdx hy), ri.freshFirstAnswers,
      fun y hy => ri.firstLe y (mem_eraseIdx hy), ri.firstAnswersOk, fun y hy => ?_⟩⟩
  · rw [hcore] at h; cases h
  · rcases List.mem_append.mp hy with hy | hy
    · exact ri.pagesOk y hy
    · simp at hy; subst hy
      exact ⟨shape, w.server, hnd, hreach, hreach, Extends.refl _, ri.firstLe x hmem, _, rfl⟩

/-- A first launch's write (M8a), into a store without a state: getState's whole state with the page. -/
theorem inv_commitFirstLaunch {w : World} (inv : Inv w) {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) :
    Inv { w with store := w.store.firstLaunchTo x.2.2 x.2.1, firstLaunchAnswers := w.firstLaunchAnswers.eraseIdx i,
                 inbox := w.inbox ++ [.resetDone x.1 (w.store.firstLaunchTo x.2.2 x.2.1).state] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(ri.firstIdle hc).2] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  obtain ⟨shape, sa, hnd, ha, hs, ⟨more, hmore⟩, hP, listed, htops⟩ := ri.firstAnswersOk x hmem
  obtain ⟨hag, hpe, hkn, hpts⟩ := firstLaunchH hnd ha hs hmore hP inv.store.peers inv.store.keys listed
  rw [← htops] at hag hpe hkn hpts
  have hle := pts_le_of_extends ha hs ⟨more, hmore⟩
  have pr := inv.app
  rw [hcore] at pr
  have pr' := proc_addInput pr (.resetDone x.1 (w.store.firstLaunchTo x.2.2 x.2.1).state)
    (fun t ht => by simp [Input.token?] at ht; subst ht; exact ri.freshFirstAnswers c hcore x hmem) rfl
    (fun _ _ h => by cases h) rfl
  refine ⟨inv.shape, ⟨hag, hpe, hkn, ?_⟩, inv.pushes, ?_, inv.ext, ?_⟩
  · show (w.store.firstLaunchTo x.2.2 x.2.1).pts ≤ w.server.pts
    rw [hpts]; omega
  · show Proc _ _ w.core _ _ _ _
    rw [hcore]; exact pr'
  · exact ⟨ri.idle, ri.freshResets, ri.freshAnswers, ri.replyLe, ri.answersOk,
      fun h => (by rw [hcore] at h; cases h), ri.freshFirsts,
      fun c' h y hy => ri.freshFirstAnswers c' h y (mem_eraseIdx hy), ri.firstLe,
      fun y hy => ri.firstAnswersOk y (mem_eraseIdx hy), ri.pagesOk⟩

/-- A first launch's reset that finds a state stored writes nothing (M8a): the core hears what is stored. -/
theorem inv_commitFirstLaunchSkip {w : World} (inv : Inv w) {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) :
    Inv { w with firstLaunchAnswers := w.firstLaunchAnswers.eraseIdx i,
                 inbox := w.inbox ++ [.resetDone x.1 w.store.state] } := by
  have hmem := List.mem_of_getElem? hx
  have ri := inv.resets
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(ri.firstIdle hc).2] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  have pr := inv.app
  rw [hcore] at pr
  have pr' := proc_addInput pr (.resetDone x.1 w.store.state)
    (fun t ht => by simp [Input.token?] at ht; subst ht; exact ri.freshFirstAnswers c hcore x hmem) rfl
    (fun _ _ h => by cases h) rfl
  refine ⟨inv.shape, inv.store, inv.pushes, ?_, inv.ext, ?_⟩
  · show Proc _ _ w.core _ _ _ _
    rw [hcore]; exact pr'
  · exact ⟨ri.idle, ri.freshResets, ri.freshAnswers, ri.replyLe, ri.answersOk,
      fun h => (by rw [hcore] at h; cases h), ri.freshFirsts,
      fun c' h y hy => ri.freshFirstAnswers c' h y (mem_eraseIdx hy), ri.firstLe,
      fun y hy => ri.firstAnswersOk y (mem_eraseIdx hy), ri.pagesOk⟩


theorem inv_step {w w' : World} (inv : Inv w) (s : Step w w') : Inv w' := by
  obtain ⟨c, h⟩ := s
  cases c with
  | mutate m => simp only [World.next, Option.some.injEq] at h; subst h; exact inv_mutate inv m
  | duplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨p, hp, rfl⟩ := h
    refine ⟨inv.shape, inv.store, fun q hq => ?_, inv.app, inv.ext, inv.resets⟩
    rcases List.mem_append.mp hq with hq | hq
    · exact inv.pushes q hq
    · simp at hq; subst hq; exact inv.pushes _ (List.mem_of_getElem? hp)
  | dropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨p, _, rfl⟩ := h
    exact ⟨inv.shape, inv.store, fun q hq => inv.pushes q (mem_eraseIdx hq), inv.app, inv.ext, inv.resets⟩
  | deliverPush i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨p, hp, rfl⟩ := h
      exact inv_feed inv hcore (.pushed p ()) w.inbox (w.pushes.eraseIdx i) w.owedResets w.nextLegacyId
        (fun gs src hgs => by cases hgs; exact inv.pushes p (List.mem_of_getElem? hp))
        (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun x hx => hx)
        (by simp [Input.isCommitted])
        (fun q hq => mem_eraseIdx hq)
    · cases h
  | deliverReset =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs'
      simp only [Option.some.injEq] at h
      subst h
      exact inv_feed inv hcore (.pushed #[.reset] ()) w.inbox w.pushes (w.owedResets - 1) w.nextLegacyId
        (fun gs src hgs => by cases hgs; intro g hg; simp at hg; exact .inl hg)
        (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun x hx => hx)
        (by simp [Input.isCommitted])
        (fun q hq => hq)
    · cases h
  | deliverCoveredReset =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨_, c, _, _, _, _, hcore, _, _⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at h
      subst h
      exact inv_feed inv hcore (.pushed #[.coveredReset] ()) w.inbox w.pushes (w.owedResets - 1) w.nextLegacyId
        (fun gs src hgs => by cases hgs; intro g hg; simp at hg; exact .inr (.inl hg))
        (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun x hx => hx)
        (by simp [Input.isCommitted])
        (fun q hq => hq)
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact inv_perform inv he
  | answer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, h⟩ := h
      split at h
      · rename_i st _ ha
        subst h
        dsimp only at ha
        subst ha
        exact inv_answerBatch inv hr hans
      · subst h
        exact inv_chan (inv_answer inv hr hans) _
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, r⟩, hr, rfl⟩ := h
    exact ⟨inv.shape, inv.store, inv.pushes, proc_reply inv.app hr _ (fun _ _ _ => .inl (.inl ⟨_, rfl⟩))
      (fun P h => by cases h) (fun x h => by cases h), inv.ext, inv.resets⟩
  | deliver i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hinput, rfl⟩ := h
      have hmem : input ∈ w.inbox := List.mem_of_getElem? hinput
      have ci := inv.app.inv c hcore
      exact inv_feed inv hcore input (w.inbox.eraseIdx i) w.pushes w.owedResets w.nextLegacyId
        (fun gs src hgs => by have := inv.app.tokens _ hmem; subst hgs; simp [Input.token?] at this)
        (fun t P hia => ci.tooLong t P (hia ▸ hmem))
        (fun t x hia => ci.stateAnswers t x (hia ▸ hmem))
        (fun t a hia basis limit f hrun => ci.answers t a (hia ▸ hmem) basis limit f hrun)
        (fun x hx => mem_eraseIdx hx) (Nat.le_of_eq (count_eraseIdx hinput Input.isCommitted)) (fun q hq => hq)
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    exact ⟨inv.shape, inv.store, inv.pushes, proc_fire inv.app ht, inv.ext, inv.resets⟩
  | kill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨inv.shape, inv.store, fun p hp => (by cases hp), proc_none, inv.ext,
        ⟨fun _ => ⟨rfl, rfl⟩, fun c h => (by cases h), fun c h => (by cases h), fun x hx => (by cases hx),
          fun x hx => (by cases hx), fun _ => ⟨rfl, rfl⟩, fun c h => (by cases h), fun c h => (by cases h),
          fun x hx => (by cases hx), fun x hx => (by cases hx), fun x hx => (by cases hx)⟩⟩
    · cases h
  | launch =>
    simp only [World.next] at h
    split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      exact inv_launch inv (by simpa using hcn)
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    exact inv_chan (inv_marks (inv_answerReset inv hx) (marks_setDelivered_listed _ _)) _
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · rename_i hst
      exact inv_chFeed_fold_ite (inv_chan (inv_storeChannels (inv_commitResetWrite inv hx hst) _) _) _ _ _
    · exact inv_chan (inv_commitResetSkip inv hx) _
  | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    exact inv_chan (inv_marks (inv_answerFirstPages inv hx) (marks_setDelivered_listed _ _)) _
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, hx, rfl⟩ := h
    split
    · apply inv_chFeed_fold_ite _ _ _ _
      split
      · exact inv_chan (inv_storeChannels (inv_commitFirstLaunch inv hx) _) _
      · exact inv_channelsStarted (inv_chan (inv_storeChannels (inv_commitFirstLaunch inv hx) _) _)
    · exact inv_chan (inv_commitFirstLaunchSkip inv hx) _
  | extLaunch =>
    simp only [World.next] at h
    split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      exact inv_extFeed (inv_extInit inv (by simpa using hcn)) rfl .launched w.extInbox (fun _ _ h => by cases h)
        (fun _ _ h => by cases h) (fun x hx => hx) (by simp [Input.isCommitted])
    · cases h
  | extKill =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_none, inv.resets⟩
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    exact inv_extPerform inv he
  | extAnswer i =>
    simp only [World.next] at h
    split at h
    · rename_i request hr
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      exact inv_extAnswer inv hr hans
    · cases h
  | extFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨⟨t, r⟩, hr, rfl⟩ := h
    exact ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_reply inv.ext hr _ (fun _ _ _ => .inl (.inl ⟨_, rfl⟩))
      (fun P h => by cases h) (fun x h => by cases h), inv.resets⟩
  | extDeliver i =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      obtain ⟨c, hext⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨input, hinput, rfl⟩ := h
      have hmem : input ∈ w.extInbox := List.mem_of_getElem? hinput
      have ci := inv.ext.inv c hext
      exact inv_extFeed inv hext input (w.extInbox.eraseIdx i)
        (fun gs src hgs => by have := inv.ext.tokens _ hmem; subst hgs; simp [Input.token?] at this)
        (fun t a hia basis limit f hrun => ci.answers t a (hia ▸ hmem) basis limit f hrun)
        (fun x hx => mem_eraseIdx hx) (Nat.le_of_eq (count_eraseIdx hinput Input.isCommitted))
    · cases h
  | extFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨t, ht, rfl⟩ := h
    exact ⟨inv.shape, inv.store, inv.pushes, inv.app, proc_fire inv.ext ht, inv.resets⟩
  | foreground =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact inv_feedPlain inv hcs _ w.nextLegacyId (fun _ _ h => by cases h) (fun _ _ h => by cases h) rfl
    · cases h
  | addCustom =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact inv_feedPlain inv hcs _ _ (fun _ _ h => by cases h) (fun _ _ h => by cases h) rfl
    · cases h
  | addBarrier =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact inv_feedPlain inv hcs _ _ (fun _ _ h => by cases h) (fun _ _ h => by cases h) rfl
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      have hcs' : w.core.isSome = true := by simp at hcs; exact hcs.1
      simp only [Option.some.injEq] at h; subst h
      exact inv_feedPlain inv hcs' _ w.nextLegacyId (fun _ _ h => by cases h) (fun _ _ h => by cases h) rfl
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h
    split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact inv_feedPlain inv hcs _ w.nextLegacyId (fun _ _ h => by cases h) (fun _ _ h => by cases h) rfl
    · cases h
  | chDuplicatePush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact inv_chan inv _
  | chDropPush i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact ⟨inv.shape, inv.store, inv.pushes, inv.app, inv.ext, inv.resets⟩
  | dropOther i =>
    simp only [World.next, Option.some.injEq] at h
    subst h
    exact ⟨inv.shape, inv.store, inv.pushes, inv.app, inv.ext, inv.resets⟩
  | chDeliverPush i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      exact inv_chFeed (inv_chan (inv_marks inv (marks_noteDelivered _ _ _)) _) _
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    have inv0 := inv_chan inv { w.chan with effects := w.chan.effects.eraseIdx i }
    cases e with
    | readState t c => exact inv_chan inv0 _
    | send t r => exact inv_chan inv0 _
    | commit t p =>
      exact ⟨inv0.shape, storeInv_channels inv0.store _, inv0.pushes, inv0.app, inv0.ext, inv0.resets⟩
    | startTimer t d => exact inv_chan inv0 _
    | resetsSettled =>
      show Inv (World.feed _ _)
      by_cases hcs : w.core.isSome = true
      · exact inv_feedPlain inv0 hcs (.channelResetsEnded none) w.nextLegacyId (fun _ _ h => by cases h)
          (fun _ _ h => by cases h) rfl
      · rw [feed_none _ (by simpa using hcs)]; exact inv0
  | chAnswer i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      exact inv_chan (inv_marks inv (marks_chAnswerOf hans)) _
    · cases h
  | chFail i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact inv_chan inv _
  | chDeliver i =>
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      exact inv_chFeed (inv_chan inv _) _
    · cases h
  | chFire i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact inv_chan inv _
  | watch c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact inv_chFeed (inv_chan inv _) _
    · cases h
  | unwatch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact inv_chFeed (inv_chan inv _) _
  | leave c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact inv_chan inv _
    · cases h
  | rejoin c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact inv_chFeed (inv_chan inv _) _
    · cases h
  | openChannel c =>
    simp only [World.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h
      exact inv_chFeed inv _
    · cases h
  | recordPage c => obtain ⟨rfl, -⟩ := next_recordPage h; exact inv_pages inv _
  | observe i =>
    obtain ⟨p, -, -, -, rfl⟩ := next_observe h
    exact inv_chFeed (inv_pages inv _) _

theorem inv_initial {shape : Shape} (hnd : shape.chats.Nodup) (baseDate : Nat)
    (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) :
    Inv (World.initial shape baseDate limits policy ptsTotalLimit) := by
  have g := good_make shape baseDate
  have hrec : ∀ id, (Server.make shape baseDate).record id = none := by
    intro id
    simp only [Server.record]
    rw [g.record id]
    simp [lastMessage, Server.make]
  refine ⟨⟨shape, hnd, .make baseDate⟩, ⟨⟨fun h => by simp [World.initial] at h, fun id => .inr ⟨fun _ => ?_, fun h => ?_⟩⟩,
    fun id m h => ?_, by simp [World.initial, KeysNodup], by simp [World.initial, Store.pts, Server.make]⟩,
    fun p hp => (by cases hp), proc_none, proc_none,
    ⟨fun _ => ⟨rfl, rfl⟩, fun c h => (by cases h), fun c h => (by cases h), fun x hx => (by cases hx),
      fun x hx => (by cases hx), fun _ => ⟨rfl, rfl⟩, fun c h => (by cases h), fun c h => (by cases h),
      fun x hx => (by cases hx), fun x hx => (by cases hx), fun x hx => (by cases hx)⟩⟩
  · show Store.message (World.initial shape baseDate limits policy ptsTotalLimit).store id = (Server.make shape baseDate).record id
    rw [hrec]; rfl
  · have h' : ((Server.make shape baseDate).record id).isSome = true := h
    rw [hrec] at h'; cases h'
  · have h' : Store.message (World.initial shape baseDate limits policy ptsTotalLimit).store id = some m := h
    simp [Store.message, World.initial] at h'

/-- A fresh login's world (M8a): a store with no state holds nothing, so it agrees with any server. -/
theorem inv_fresh {shape : Shape} (hnd : shape.chats.Nodup) (baseDate : Nat)
    (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) (resetPage : Nat) :
    Inv (World.fresh shape baseDate limits policy ptsTotalLimit resetPage) := by
  have hm : ∀ id, (World.fresh shape baseDate limits policy ptsTotalLimit resetPage).store.message id = none := by
    intro id; simp [World.fresh, Store.message]
  have hp0 : (World.fresh shape baseDate limits policy ptsTotalLimit resetPage).store.pts = 0 := by
    simp [World.fresh, Store.pts]
  refine ⟨⟨shape, hnd, .make baseDate⟩,
    ⟨⟨fun _ => hm, fun id => .inr (clauses_empty (.make baseDate) hm hp0 id)⟩,
      fun id m h => (by rw [hm id] at h; cases h), (by simp [World.fresh, KeysNodup]),
      (by rw [hp0]; exact Nat.zero_le _)⟩,
    fun p hp => (by cases hp), proc_none, proc_none,
    ⟨fun _ => ⟨rfl, rfl⟩, fun c h => (by cases h), fun c h => (by cases h), fun x hx => (by cases hx),
      fun x hx => (by cases hx), fun _ => ⟨rfl, rfl⟩, fun c h => (by cases h), fun c h => (by cases h),
      fun x hx => (by cases hx), fun x hx => (by cases hx), fun x hx => (by cases hx)⟩⟩

theorem inv_of_reachable {w : World} (h : Reachable w) : Inv w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit hnd _ _ =>
    exact inv_initial hnd baseDate limits policy ptsTotalLimit
  | fresh shape baseDate limits policy ptsTotalLimit resetPage hnd _ _ =>
    exact inv_fresh hnd baseDate limits policy ptsTotalLimit resetPage
  | step _ s ih => exact inv_step ih s

/-! ### The limits never change -/

theorem feed_limits (w : World) (i : Input Unit) : (w.feed i).limits = w.limits := by
  unfold World.feed; split <;> rfl

theorem extFeed_limits (w : World) (i : Input Unit) : (w.extFeed i).limits = w.limits := by
  unfold World.extFeed; split <;> rfl

theorem chFeed_limits (w : World) (i : Channels.Input Unit) : (w.chFeed i).limits = w.limits := by
  unfold World.chFeed; split <;> rfl

theorem chFeed_fold_limits {α : Type} (l : List α) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => w.chFeed (f d)) w).limits = w.limits := by
  induction l generalizing w with
  | nil => rfl
  | cons d l ih => simp only [List.foldl_cons]; rw [ih, chFeed_limits]

theorem chFeed_fold_ite_limits {α : Type} (l : List α) (p : α → Bool) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => if p d then w.chFeed (f d) else w) w).limits = w.limits := by
  induction l generalizing w with
  | nil => rfl
  | cons d l ih => simp only [List.foldl_cons]; split <;> simp [ih, chFeed_limits]

theorem askNamedResets_limits (w : World) : w.askNamedResets.limits = w.limits := by
  obtain ⟨x, cw, h⟩ := askNamedResets_eq w; rw [h]

theorem askAfterCommit_limits (w : World) (p : Account.WritePlan Unit) (r : Account.CommitResult Unit) :
    (w.askAfterCommit p r).limits = w.limits := by
  obtain ⟨x, cw, h⟩ := askAfterCommit_eq w p r; rw [h]

theorem performEffect_limits (w : World) (e : Effect Unit) : (w.performEffect e).limits = w.limits := by
  cases e <;> first | rfl | (simp only [World.performEffect]; split <;> rfl)

theorem extPerformEffect_limits (w : World) (e : Effect Unit) : (w.extPerformEffect e).limits = w.limits := by
  cases e <;> rfl

theorem chPerformEffect_limits (w : World) (e : Channels.Effect Unit) : (w.chPerformEffect e).limits = w.limits := by
  cases e <;> first | rfl | exact feed_limits _ _

theorem mutated_limits (w : World) (m : Mutation) : (w.mutated m).limits = w.limits := by
  unfold World.mutated; dsimp only; split <;> (try split) <;> rfl

theorem channelsStarted_limits (w : World) : w.channelsStarted.limits = w.limits := by
  unfold World.channelsStarted; dsimp only; split <;> simp [chFeed_limits]

theorem launched_limits (w : World) : w.launched.limits = w.limits := by
  unfold World.launched; dsimp only; split <;> simp [channelsStarted_limits, feed_limits]

theorem next_limits {w w' : World} {c : Choice} (h : w.next c = some w') : w'.limits = w.limits := by
  cases c <;> simp only [World.next] at h
  all_goals
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
  all_goals first
    | (subst h; simp [feed_limits, extFeed_limits, chFeed_limits, chFeed_fold_limits, chFeed_fold_ite_limits,
        performEffect_limits, extPerformEffect_limits, chPerformEffect_limits, mutated_limits, launched_limits,
        channelsStarted_limits, World.killed, World.extKilled])
    | cases h

theorem slicePos_of_reachable {w : World} (h : Reachable w) : 0 < w.limits.differenceSlice := by
  induction h with
  | initial _ _ _ _ _ _ hn _ => exact hn
  | fresh _ _ _ _ _ _ _ hn _ => exact hn
  | step _ s ih => obtain ⟨c, hc⟩ := s; rw [next_limits hc]; exact ih

theorem tooLongPos_of_reachable {w : World} (h : Reachable w) : 0 < w.limits.channelTooLongMessages := by
  induction h with
  | initial _ _ _ _ _ _ _ hn => exact hn
  | fresh _ _ _ _ _ _ _ _ hn => exact hn
  | step _ s ih => obtain ⟨c, hc⟩ := s; rw [next_limits hc]; exact ih

end Proofs

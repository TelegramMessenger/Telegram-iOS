import Proofs.World.LivenessMeasure

/-! The first page in one round trip (M8b; the first-launch design's theorem). From a fresh login until the first
launch's write the app's core sends nothing but the first launch's batch (`Request.firstPage`, getState with the root
list's and the archive's top pages chained to it), one at a time, and the write takes a state with a page the server
computed at or after it. Safety: it may not trail. -/

namespace Proofs

open Model SyncCore Account

/-- Without a stored state the app's core has no projection, and its running head needs none: the launch's read, the
batch or its commit (`LCore.projNone`, `LCore.storedPoll`). -/
theorem head_noBasis {w : World} (L : LInv w) (hn : w.store.state = none) {c : State Unit} (hc : w.core = some c)
    {ρ : Running Unit} (hr : c.running? = some ρ) : NoBasis (some ρ) := by
  have lc := L.core c hc
  cases hq : c.queue with
  | nil => simp [State.running?, hq] at hr
  | cons x rest =>
    obtain ⟨_, _, hnb⟩ := lc.storedPoll (lc.projNone hn) x rest hq
    have hx : x.running = some ρ := by simpa [State.running?, hq] using hr
    rw [hx] at hnb; exact hnb

/-- A request's item is the running head's, a request: without a stored state, the batch's. -/
theorem request_of_item {w : World} (L : LInv w) (hn : w.store.state = none) {t : Token}
    (hin : (t, Cls.req) ∈ w.items) :
    ∃ c, w.core = some c ∧ ∃ rl al f, c.running? = some (.request t (.firstPage rl al) f) := by
  obtain ⟨c, hc⟩ := core_of_item L.inv hin
  obtain ⟨ρ, hr, he⟩ := (L.core c hc).items _ hin
  have hnb := head_noBasis L hn hc hr
  cases ρ with
  | request t0 r f =>
    simp only [Running.token, Running.cls, Prod.mk.injEq] at he
    obtain ⟨rfl, -⟩ := he
    cases r with
    | firstPage rl al => exact ⟨c, hc, rl, al, f, hr⟩
    | getDifference b l => simp [NoBasis] at hnb
  | _ => simp [Running.cls] at he

/-- M8b: in every reachable world whose store has no state (a fresh login, until the first launch's write):
(1) every request the app's core has sent or is sending is the first launch's batch;
(2) its running head is the launch's read, the batch (sent, or waiting to be sent again) or the batch's commit: never a
getDifference, an account reset or a plan's commit;
(3) one batch at a time: at most one is in flight, sent, held as its state or as its answered page;
(4) a batch is sent only when nothing of another is left: no request, no input, no timer, no state and no page.
A failed batch is sent again only after its failure was delivered (its answer is the only input then, (4)), and nothing
waits before the write: the head goes from the batch's answer straight to its commit, (2). -/
theorem first_page_one_round_trip {w : World} (h : Reachable w) (hn : w.store.state = none) :
    (∀ x ∈ w.requests, ∃ rl al, x.2 = .firstPage rl al) ∧
    (∀ t r, Effect.send t r ∈ w.effects → ∃ rl al, r = .firstPage rl al) ∧
    (∀ c, w.core = some c → ∀ ρ, c.running? = some ρ → NoBasis (some ρ)) ∧
    w.requests.length + w.firstLaunches.length + w.firstLaunchAnswers.length ≤ 1 ∧
    (∀ t r, Effect.send t r ∈ w.effects →
      w.requests = [] ∧ w.inbox = [] ∧ w.timers = [] ∧ w.firstLaunches = [] ∧ w.firstLaunchAnswers = []) := by
  obtain ⟨L, B⟩ := linv_of_reachable h
  have h1 := B.one
  rw [items_len] at h1
  have hI := inbox_items_len L.inv
  refine ⟨fun x hx => ?_, fun t r he => ?_, fun c hc ρ hr => head_noBasis L hn hc hr, by omega, fun t r he => ?_⟩
  · have hin : (x.1, Cls.req) ∈ w.items := mem_items.mpr (.inr (.inl (List.mem_map.mpr ⟨x, hx, rfl⟩)))
    obtain ⟨c, hc, rl, al, f, hr⟩ := request_of_item L hn hin
    exact ⟨rl, al, (L.inv.app.inv c hc).requests x.1 x.2 hx _ f hr⟩
  · have hin : (t, Cls.req) ∈ w.items := mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, he, rfl⟩))
    obtain ⟨c, hc, rl, al, f, hr⟩ := request_of_item L hn hin
    exact ⟨rl, al, (L.inv.app.inv c hc).sends t r he _ f hr⟩
  · have hE := one_le_length (List.mem_filterMap.mpr ⟨_, he, (rfl : Effect.item? (.send t r) = some (t, Cls.req))⟩)
    refine ⟨List.eq_nil_of_length_eq_zero (by omega), List.eq_nil_of_length_eq_zero (by omega),
      List.eq_nil_of_length_eq_zero (by omega), List.eq_nil_of_length_eq_zero (by omega),
      List.eq_nil_of_length_eq_zero (by omega)⟩

/-- M8b, the batch's row: with the batch running, its state goes straight to its commit, one effect and nothing before
it (no wait, no other request before the write); any other answer, a failure, sends the batch again after the
backoff. With `first_page_one_round_trip`'s (2) and (4), a new batch is sent only after the previous one failed. -/
theorem batch_answer_commits {c : State Unit} {t : Token} {rl al f : Nat} {op : Op Unit} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨op, some (.request t (.firstPage rl al) f)⟩ :: rest) :
    (∀ st, (c.step (.answered t (.firstPage st))).effects = #[.firstLaunchCommit c.token t st] ∧
      (c.step (.answered t (.firstPage st))).state.running? = some (.firstLaunchCommit c.token t st f)) ∧
    ∀ a, (∀ st, a ≠ .firstPage st) → c.step (.answered t a) = c.retryForHead .firstLaunchBatch (f + 1) := by
  have hstep : ∀ a, c.step (.answered t a) = c.onFirstPageAnswer t f a := by
    intro a
    simp only [State.step, State.awaits, hq, Running.token, beq_self_eq_true, ite_true]
    unfold State.onAnswered; rw [hq]
  refine ⟨fun st => ?_, fun a ha => ?_⟩
  · rw [hstep]
    simp [State.onFirstPageAnswer, State.effectForHead, State.runHead, State.bump, State.running?, hq]
  · rw [hstep]
    unfold State.onFirstPageAnswer
    split
    · rename_i st; exact absurd rfl (ha st)
    · rfl

/-! ### The commit takes its batch's pages -/

/-- What a first launch's commit will take is held (M8b): every pending `firstLaunchCommit t b st` and every answer of
the batch `b` with the state `st` waiting in the inbox has the batch's pages held under `(b, st)`. -/
def BatchHeld (w : World) : Prop :=
  (∀ t b st, Effect.firstLaunchCommit t b st ∈ w.effects → ∃ p ∈ w.batchPages, p.1 = b ∧ p.2.1 = st) ∧
  ∀ b st, Input.answered b (.firstPage st) ∈ w.inbox → ∃ p ∈ w.batchPages, p.1 = b ∧ p.2.1 = st

theorem batchHeld_sub {w W : World} (h : BatchHeld w)
    (hE : ∀ t b st, Effect.firstLaunchCommit t b st ∈ W.effects → Effect.firstLaunchCommit t b st ∈ w.effects)
    (hI : ∀ b st, Input.answered b (.firstPage st) ∈ W.inbox → Input.answered b (.firstPage st) ∈ w.inbox)
    (hP : ∀ p ∈ w.batchPages, p ∈ W.batchPages) : BatchHeld W :=
  ⟨fun t b st he => by obtain ⟨p, hp, h1, h2⟩ := h.1 t b st (hE t b st he); exact ⟨p, hP p hp, h1, h2⟩,
   fun b st hi => by obtain ⟨p, hp, h1, h2⟩ := h.2 b st (hI b st hi); exact ⟨p, hP p hp, h1, h2⟩⟩

/-- An input appended that is not a batch's answer. -/
theorem answered_of_append {I : List (Input Unit)} {x : Input Unit} (hx : ∀ b st, x ≠ .answered b (.firstPage st)) :
    ∀ b st, Input.answered b (.firstPage st) ∈ I ++ [x] → Input.answered b (.firstPage st) ∈ I := by
  intro b st h
  rcases List.mem_append.mp h with h | h
  · exact h
  · simp only [List.mem_singleton] at h; exact absurd h.symm (hx b st)

/-- Without a stored state the app's core emits a first launch's commit only on its batch's answer, for that batch and
that state: its head is the read, the batch, its retry or its commit (`head_noBasis`), and only the batch's answer
leads to a commit (`batch_answer_commits`); an input not addressed to the head emits no effect with a token. -/
theorem commit_source {w : World} (L : LInv w) (hn : w.store.state = none) {c : State Unit} (hc : w.core = some c)
    (i : Input Unit) {t' b x : _} (he : Effect.firstLaunchCommit t' b x ∈ (c.step i).effects) :
    i = .answered b (.firstPage x) := by
  have lc := L.core c hc
  have hwf := (L.inv.app.inv c hc).wf
  obtain ⟨x0, rest, hq⟩ : ∃ x0 rest, c.queue = x0 :: rest := by
    cases hq : c.queue with
    | nil => exact absurd hq (lc.storedQueued (lc.projNone hn))
    | cons x0 rest => exact ⟨x0, rest, rfl⟩
  obtain ⟨ρ, hρ⟩ : ∃ ρ, c.running? = some ρ :=
    Option.isSome_iff_exists.mp (lc.started (by rw [hq]; exact List.cons_ne_nil _ _))
  have hnb := head_noBasis L hn hc hρ
  by_cases hna : ¬ Addressed ρ i
  · have := (step_keeps_running hwf hρ i hna).2 _ he; simp [Effect.token?] at this
  have ha : Addressed ρ i := Classical.not_not.mp hna
  obtain ⟨op, r0⟩ := x0
  have hr0 : r0 = some ρ := by simpa [State.running?, hq] using hρ
  subst hr0
  cases ρ with
  | readInputs t =>
    cases i <;> simp only [Addressed] at ha
    rename_i t'' inp
    subst ha
    cases hs : inp.stored <;>
      simp [State.step, State.awaits, hq, Running.token, State.onPollInputs, hs, State.sendForHead,
        State.effectForHead] at he
  | request t r f =>
    cases r with
    | getDifference _ _ => simp [NoBasis] at hnb
    | firstPage rl al =>
      cases i <;> simp only [Addressed] at ha
      rename_i t'' a
      subst ha
      have hbc := batch_answer_commits (c := c) hq
      by_cases hfp : ∃ st, a = .firstPage st
      · obtain ⟨st, rfl⟩ := hfp
        rw [(hbc.1 st).1] at he
        simp only [List.mem_toArray, List.mem_singleton, Array.mem_toArray, Effect.firstLaunchCommit.injEq] at he
        simp_all
      · rw [hbc.2 a (fun st h => hfp ⟨st, h⟩)] at he
        simp [State.retryForHead, State.effectForHead] at he
  | retry t r f =>
    cases r with
    | getDifference _ _ => simp [NoBasis] at hnb
    | firstPage rl al =>
      cases i <;> simp only [Addressed] at ha
      rename_i t''
      subst ha
      cases op <;> simp [State.step, State.awaits, hq, Running.token, State.onTimer, State.sendForHead,
        State.effectForHead] at he
  | firstLaunchCommit t b0 st0 f =>
    cases i <;> simp only [Addressed] at ha
    rename_i t'' stored
    subst ha
    cases stored <;> simp [State.step, State.awaits, hq, Running.token, State.onResetDone,
      State.onFirstLaunchCommitDone, State.retryForHead, State.effectForHead, State.start, State.startPlain,
      State.runPoll, State.pushFront, State.pop, State.rest] at he
  | _ => simp [NoBasis] at hnb

/-- The app's core takes an input: a commit it emits is for a batch whose answer the inbox held. -/
theorem batchHeld_feed {w v : World} (L : LInv w) (hn : w.store.state = none) (H : BatchHeld w)
    (hc : v.core = w.core) (he : v.effects = w.effects) (hp : v.batchPages = w.batchPages)
    (hI : ∀ b st, Input.answered b (.firstPage st) ∈ v.inbox → Input.answered b (.firstPage st) ∈ w.inbox)
    (i : Input Unit) (hi : ∀ b st, i = .answered b (.firstPage st) → Input.answered b (.firstPage st) ∈ w.inbox) :
    BatchHeld (v.feed i) := by
  unfold World.feed
  rw [hc]
  cases hcw : w.core with
  | none =>
    exact batchHeld_sub H (fun t b st h => he ▸ h) hI (fun p h => hp ▸ h)
  | some c =>
    refine ⟨fun t b st hm => ?_, fun b st hm => ?_⟩
    · rcases List.mem_append.mp hm with hm | hm
      · obtain ⟨p, hpm, h1, h2⟩ := H.1 t b st (he ▸ hm)
        exact ⟨p, hp ▸ hpm, h1, h2⟩
      · have hsrc := commit_source L hn hcw i (Array.mem_toList_iff.mp hm)
        obtain ⟨p, hpm, h1, h2⟩ := H.2 b st (hi b st hsrc)
        exact ⟨p, hp ▸ hpm, h1, h2⟩
    · obtain ⟨p, hpm, h1, h2⟩ := H.2 b st (hI b st hm)
      exact ⟨p, hp ▸ hpm, h1, h2⟩

theorem mutated_app (w : World) (m : Mutation) :
    (w.mutated m).effects = w.effects ∧ (w.mutated m).inbox = w.inbox ∧ (w.mutated m).batchPages = w.batchPages := by
  unfold World.mutated; dsimp only; split <;> (try split) <;> exact ⟨rfl, rfl, rfl⟩

theorem extFeed_appFields (w : World) (i : Input Unit) :
    (w.extFeed i).effects = w.effects ∧ (w.extFeed i).inbox = w.inbox ∧ (w.extFeed i).batchPages = w.batchPages := by
  unfold World.extFeed; split <;> exact ⟨rfl, rfl, rfl⟩

theorem batchHeld_extFeed {v : World} (H : BatchHeld v) (i : Input Unit) : BatchHeld (v.extFeed i) := by
  obtain ⟨he, hi, hp⟩ := extFeed_appFields v i
  exact batchHeld_sub H (fun t b st h => he ▸ h) (fun b st h => hi ▸ h) (fun p h => hp ▸ h)

theorem batchHeld_chFeed {v : World} (H : BatchHeld v) (hc : v.chan.core = none) (i : Channels.Input Unit) :
    BatchHeld (v.chFeed i) := by
  rw [chFeed_of_none hc]; exact H

/-- A first launch's commit performed: it was the one item on its way, so nothing else of a batch is left. -/
theorem batchHeld_perform_first {w : World} (B : LInbox w) (inv : Inv w) {i : Nat} {t b st : _}
    (he : w.effects[i]? = some (Effect.firstLaunchCommit t b st)) {W : World}
    (hE : W.effects = w.effects.eraseIdx i) (hI : W.inbox = w.inbox) : BatchHeld W := by
  have h1 := B.one
  rw [items_len] at h1
  have hI' := inbox_items_len inv
  obtain ⟨l1, l2, h1', h2'⟩ := split_at he
  have hlen : (w.effects.filterMap Effect.item?).length = ((w.effects.eraseIdx i).filterMap Effect.item?).length + 1 := by
    rw [h2', h1']; simp [List.filterMap_append, Effect.item?]; omega
  refine ⟨fun t' b' st' hm => ?_, fun b' st' hm => ?_⟩
  · rw [hE] at hm
    have := one_le_length (List.mem_filterMap.mpr ⟨_, hm, (rfl : Effect.item? (.firstLaunchCommit t' b' st') = _)⟩)
    omega
  · rw [hI] at hm
    have := one_le_length hm
    omega

theorem batchHeld_of_reachable {w : World} (h : Reachable w) : w.store.state = none → BatchHeld w := by
  induction h with
  | initial => intro hn; simp [World.initial] at hn
  | fresh => intro _; exact ⟨fun _ _ _ h => by simp [World.fresh, World.initial] at h,
      fun _ _ h => by simp [World.fresh, World.initial] at h⟩
  | @step w w' hreach s ih =>
    intro hn'
    have hn := state_none_of_step (inv_of_reachable hreach) s hn'
    have H := ih hn
    obtain ⟨L, B⟩ := linv_of_reachable hreach
    have hs := silent_of_reachable hreach hn
    obtain ⟨ch, hstep⟩ := s
    cases ch with
    | mutate m =>
      simp only [World.next, Option.some.injEq] at hstep; subst hstep
      obtain ⟨he, hi, hp⟩ := mutated_app w m
      exact batchHeld_sub H (fun t b st h => he ▸ h) (fun b st h => hi ▸ h) (fun p h => hp ▸ h)
    | duplicatePush _ | dropPush _ | answerAccountReset _ | extFail _ | extFire _ | chDuplicatePush _
      | chDropPush _ | chFail _ | chFire _ =>
      simp only [World.next, Option.map_eq_some_iff] at hstep; obtain ⟨_, _, rfl⟩ := hstep; exact H
    | dropOther _ => simp only [World.next, Option.some.injEq] at hstep; subst hstep; exact H
    | recordPage _ => obtain ⟨-, hc⟩ := next_recordPage hstep; rw [hs.1] at hc; cases hc
    | observe _ => obtain ⟨p, -, -, hc, -⟩ := next_observe hstep; rw [hs.1] at hc; cases hc
    | fail _ | fire _ =>
      simp only [World.next, Option.map_eq_some_iff] at hstep; obtain ⟨_, _, rfl⟩ := hstep
      exact batchHeld_sub H (fun t b st h => h) (answered_of_append (fun b st h => by cases h)) (fun p h => h)
    | answerFirstPages _ =>
      simp only [World.next, Option.map_eq_some_iff] at hstep; obtain ⟨x, _, rfl⟩ := hstep
      refine ⟨fun t b st hm => ?_, fun b st hm => ?_⟩
      · obtain ⟨p, hp, h1, h2⟩ := H.1 t b st hm
        exact ⟨p, List.mem_append_left _ hp, h1, h2⟩
      · rcases List.mem_append.mp hm with hm | hm
        · obtain ⟨p, hp, h1, h2⟩ := H.2 b st hm
          exact ⟨p, List.mem_append_left _ hp, h1, h2⟩
        · simp only [List.mem_singleton, Input.answered.injEq, Answer.firstPage.injEq] at hm
          obtain ⟨rfl, rfl⟩ := hm
          exact ⟨_, List.mem_append_right _ (List.mem_singleton_self _), rfl, rfl⟩
    | answer _ =>
      simp only [World.next] at hstep
      split at hstep
      · rename_i request hr
        simp only [Option.map_eq_some_iff] at hstep
        obtain ⟨⟨s', a⟩, hans, hstep⟩ := hstep
        split at hstep
        · subst hstep; exact H
        · rename_i hno
          subst hstep
          -- every request without a stored state is the batch, whose answer took the branch above
          obtain ⟨rl, al, hrq⟩ := (first_page_one_round_trip hreach hn).1 request (List.mem_of_getElem? hr)
          refine batchHeld_sub H (fun t b st h => h) (answered_of_append (fun b st h => ?_)) (fun p h => h)
          simp only [Input.answered.injEq] at h
          exact hno rl al st hrq h.2
      · cases hstep
    | extAnswer _ | chAnswer _ =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.map_eq_some_iff] at hstep; obtain ⟨_, _, rfl⟩ := hstep; exact H
      · cases hstep
    | deliverPush _ =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.map_eq_some_iff] at hstep; obtain ⟨_, _, rfl⟩ := hstep
        apply batchHeld_feed L hn H
        all_goals first | rfl | (intro b st h; exact h) | (intro b st h; cases h)
      · cases hstep
    | deliver _ =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.map_eq_some_iff] at hstep; obtain ⟨input, hinput, rfl⟩ := hstep
        apply batchHeld_feed L hn H
        all_goals first
          | rfl
          | (intro b st h; exact mem_eraseIdx h)
          | (intro b st h; exact h ▸ List.mem_of_getElem? hinput)
      · cases hstep
    | deliverReset | deliverCoveredReset | foreground | addCustom | addBarrier | removeBarrier _ | addPrebuilt =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.some.injEq] at hstep; subst hstep
        apply batchHeld_feed L hn H
        all_goals first | rfl | (intro b st h; exact h) | (intro b st h; cases h)
      · cases hstep
    | extLaunch | extDeliver _ =>
      simp only [World.next] at hstep
      split at hstep
      · first
        | (simp only [Option.some.injEq] at hstep; subst hstep; (apply batchHeld_extFeed; exact H))
        | (simp only [Option.map_eq_some_iff] at hstep; obtain ⟨_, _, rfl⟩ := hstep; (apply batchHeld_extFeed; exact H))
      · cases hstep
    | extKill | leave _ =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.some.injEq] at hstep; subst hstep; exact H
      · cases hstep
    | kill =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.some.injEq] at hstep; subst hstep
        exact ⟨fun _ _ _ h => by simp [World.killed] at h, fun _ _ h => by simp [World.killed] at h⟩
      · cases hstep
    | perform i =>
      simp only [World.next, Option.map_eq_some_iff] at hstep
      obtain ⟨e, he, rfl⟩ := hstep
      cases e with
      | firstLaunchCommit t b st =>
        obtain ⟨tops, ps, s', rd, _, heq⟩ :=
          performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
        rw [heq]
        exact batchHeld_perform_first B L.inv he rfl rfl
      | commit t p =>
        rw [performEffect_commit_def]
        exact batchHeld_sub H (fun t b st h => mem_eraseIdx h) (answered_of_append (fun b st h => by cases h))
          (fun p h => h)
      | endChain t ev =>
        rw [performEffect_endChain_def]
        exact batchHeld_sub H (fun t b st h => mem_eraseIdx h) (answered_of_append (fun b st h => by cases h))
          (fun p h => h)
      | readPollInputs _ | dispatch _ _ | runCustom _ _ | probe _ | replayPrebuilt _ _ =>
        exact batchHeld_sub H (fun t b st h => mem_eraseIdx h) (answered_of_append (fun b st h => by cases h))
          (fun p h => h)
      | _ => exact batchHeld_sub H (fun t b st h => mem_eraseIdx h) (fun b st h => h) (fun p h => h)
    | extPerform i =>
      simp only [World.next, Option.map_eq_some_iff] at hstep
      obtain ⟨e, _, rfl⟩ := hstep
      cases e <;> exact H
    | launch =>
      simp only [World.next] at hstep
      split at hstep
      · rename_i hcn
        simp only [Option.some.injEq] at hstep; subst hstep
        have hcore : w.core = none := by simpa using hcn
        have pr := L.inv.app; rw [hcore] at pr
        obtain ⟨hE0, -, hI0, -⟩ := pr.idle rfl
        obtain ⟨cw, hl⟩ := launched_shape w
        rw [hl]
        refine ⟨fun t b st hm => ?_, fun b st hm => ?_⟩
        · have hm' : Effect.firstLaunchCommit t b st ∈
              w.effects ++ ((Account.initial w.policy : State Unit).step .launched).effects.toList := hm
          rw [hE0, (launched_step w.policy).2] at hm'
          simp at hm'
        · have hm' : Input.answered b (.firstPage st) ∈ w.inbox := hm
          rw [hI0] at hm'; cases hm'
      · cases hstep
    | commitAccountReset _ =>
      simp only [World.next, Option.map_eq_some_iff] at hstep
      obtain ⟨x, _, rfl⟩ := hstep
      split
      · rename_i hsome; rw [hn] at hsome; cases hsome
      · exact batchHeld_sub H (fun t b st h => h) (answered_of_append (fun b st h => by cases h)) (fun p h => h)
    | commitFirstLaunch _ =>
      simp only [World.next, Option.map_eq_some_iff] at hstep
      obtain ⟨x, _, rfl⟩ := hstep
      by_cases hc : w.store.state.isNone = true
      · exfalso
        rw [if_pos hc] at hn'
        revert hn'
        refine fold_ite_keeps (fun v : World => v.store.state ≠ none) (fun _ _ h => h) _ _ _ ?_
        split
        · exact fun h => by cases h
        · exact channelsStarted_keeps (fun v : World => v.store.state ≠ none) (fun _ _ h => h) (fun h => by cases h)
      · rw [hn] at hc; simp at hc
    | chDeliverPush _ | chDeliver _ | watch _ | openChannel _ =>
      simp only [World.next] at hstep
      split at hstep
      · rename_i hc
        first
        | (rw [hs.1] at hc; cases hc)
        | (simp only [Bool.and_eq_true] at hc; rw [hs.1] at hc; cases hc.1)
      · cases hstep
    | chPerform i =>
      simp only [World.next, Option.map_eq_some_iff] at hstep
      obtain ⟨e, he, _⟩ := hstep
      rw [hs.2.1] at he; simp at he
    | unwatch i =>
      simp only [World.next, Option.map_eq_some_iff] at hstep
      obtain ⟨_, _, rfl⟩ := hstep
      (apply batchHeld_chFeed; exact H; exact hs.1)
    | rejoin _ =>
      simp only [World.next] at hstep
      split at hstep
      · simp only [Option.some.injEq] at hstep; subst hstep; (apply batchHeld_chFeed; exact H; exact hs.1)
      · cases hstep

/-- M8b: the first launch's commit is built from its batch's answers. In every reachable world whose store has no
state, every pending `firstLaunchCommit t b st` finds the pages its batch `b` was answered with, held under `(b, st)`:
the commit takes them (`performEffect`'s `some` arm), and never computes or fetches a page of its own. -/
theorem first_commit_takes_its_batch {w : World} (h : Reachable w) (hn : w.store.state = none) :
    ∀ t b st, Effect.firstLaunchCommit t b st ∈ w.effects →
      (w.batchPages.find? (fun p => p.1 == b && p.2.1 == st)).isSome := by
  intro t b st he
  obtain ⟨p, hp, h1, h2⟩ := (batchHeld_of_reachable h hn).1 t b st he
  rw [List.find?_isSome]
  exact ⟨p, hp, by simp [h1, h2]⟩

/-- M8b, the companion: every page a batch holds and every first launch's answer the write takes
(`commitFirstLaunch`) is one state with a page the server computed at or after that state (S-1: the pages are computed
after the state), the server since grown from there; so `agrees_always` covers what was created in between, which the
difference from the installed state delivers again. -/
theorem first_commit_from_one_batch {w : World} (h : Reachable w) :
    (∀ x ∈ w.batchPages, FirstAnswerOk w.server (x.1, x.2.1, x.2.2.1)) ∧
      ∀ x ∈ w.firstLaunchAnswers, FirstAnswerOk w.server x := by
  have ri := (inv_of_reachable h).resets
  exact ⟨ri.pagesOk, ri.firstAnswersOk⟩

end Proofs

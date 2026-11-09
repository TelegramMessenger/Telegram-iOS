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

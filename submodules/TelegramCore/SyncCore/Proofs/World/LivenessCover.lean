import Proofs.World.LivenessInvariant
import Proofs.World.FirstLaunch

/-! The liveness invariant over the M2b world (`LInv`): for the app's core, a non-empty queue's head runs, at most one
barrier is queued, and the running head's token is carried by an item of its kind in the world and by none of another
(`Waits`); a request asks from at most the stored pts, a commit result that applied left the store at or past the
state the core takes; and every log entry above the stored pts is covered by the app's pending work (`Covered`: the
core down, an owed reset (for an entry at or below the latest drop's mark, which is all a drop can lose), a push
holding its group, or a queue entry that reaches it). A poll whose request is still on its way covers every entry for
now, and an answer to a request sent after the latest drop covers every entry the drop left owed (`dropCovers`), which
is why a covered reset may stand in for the owed one while such a poll runs. The notification
extension only raises the stored pts, so what it does never uncovers an entry. Every transition keeps `LInv`
(`linv_step`), so a terminal world, where nothing is pending to cover an entry, is synced (`terminal_synced`). -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-! ### What a running head waits for, and the items that carry it -/

/-- What an item answers: a poll's read, a request, a timer (a retry's or a reset's wait too), a commit (a prebuilt
replay's too), the reset's write, the chain's end, an event delivery, a custom operation, the barrier's probe. -/
inductive Cls where
  | read
  | req
  | timer
  | commit
  | reset
  | endChain
  | dispatch
  | custom
  | probe
  deriving DecidableEq

def _root_.SyncCore.Account.Running.cls : Running Unit → Cls
  | .readInputs _ => .read
  | .request .. => .req
  | .timer _ | .retry .. | .resetWait .. => .timer
  | .commit .. => .commit
  | .reset .. | .firstLaunchCommit .. => .reset
  | .endChain .. => .endChain
  | .dispatch _ => .dispatch
  | .custom _ => .custom
  | .probe _ => .probe

def _root_.SyncCore.Account.Effect.item? : Effect Unit → Option (Token × Cls)
  | .readPollInputs t => some (t, .read)
  | .send t _ => some (t, .req)
  | .startTimer t _ | .waitBeforeReset t _ => some (t, .timer)
  | .commit t _ | .replayPrebuilt t _ => some (t, .commit)
  | .resetAccount t _ | .firstLaunchCommit t _ _ => some (t, .reset)
  | .endChain t _ => some (t, .endChain)
  | .dispatch t _ => some (t, .dispatch)
  | .runCustom t _ => some (t, .custom)
  | .probe t => some (t, .probe)
  | .barrierPassed .. | .status _ => none

def _root_.SyncCore.Account.Input.item? : Input Unit → Option (Token × Cls)
  | .pollInputs t _ => some (t, .read)
  | .answered t _ => some (t, .req)
  | .committed t _ => some (t, .commit)
  | .timerFired t => some (t, .timer)
  | .resetDone t _ => some (t, .reset)
  | .chainEnded t _ => some (t, .endChain)
  | .dispatched t _ => some (t, .dispatch)
  | .customDone t => some (t, .custom)
  | .probed t => some (t, .probe)
  | _ => none

/-- Every token the world carries for the app's core, with what it answers. A batch whose state the server answered
(M8b) still answers its request; the pages held with its answer (`batchPages`) are no item. -/
def _root_.Model.World.items (w : World) : List (Token × Cls) :=
  w.effects.filterMap Effect.item? ++ w.requests.map (fun r => (r.1, Cls.req)) ++ w.inbox.filterMap Input.item? ++
    w.timers.map (fun t => (t, Cls.timer)) ++ w.accountResets.map (fun r => (r.1, Cls.reset)) ++
    w.accountResetAnswers.map (fun r => (r.1, Cls.reset)) ++ w.firstLaunches.map (fun r => (r.1, Cls.req)) ++
    w.firstLaunchAnswers.map (fun r => (r.1, Cls.reset))

/-- The running head's token is carried by an item of its kind, and by none of another. -/
def Waits (w : World) (ρ : Running Unit) : Prop :=
  (ρ.token, ρ.cls) ∈ w.items ∧ ∀ k, (ρ.token, k) ∈ w.items → k = ρ.cls

def _root_.SyncCore.Account.Entry.isBarrier (x : Entry Unit) : Bool :=
  match x.op with
  | .stateBarrier .. => true
  | _ => false

/-- The head runs neither a reset's wait nor the reset, nor a first launch's commit (M8a). -/
def NoResetRunning (c : State Unit) : Prop :=
  ∀ t P, c.running? ≠ some (.resetWait t P) ∧ c.running? ≠ some (.reset t P) ∧
    ∀ b st f, c.running? ≠ some (.firstLaunchCommit t b st f)

/-- The stored state the core takes on its commit's result. -/
def _root_.SyncCore.Account.AfterCommit.stored (after : AfterCommit Unit) (stored : Option AccountState) :
    Option AccountState :=
  match after with
  | .batch _ state => state.or stored
  | .difference _ _ state => some state
  | .prebuilt => stored

/-! ### What covers a log entry above the stored pts -/

/-- An answer covers an entry it reaches, or the poll goes on (a slice, a retry, a reset). An empty difference
reaches nothing: it answers a request from at or past the server's pts. -/
def AnswerCovers (a : Answer Unit) (e : LogEntry) : Prop :=
  match a with
  | .differenceEmpty .. => False
  | .difference _ _ st _ => e.pts ≤ st.pts
  | .differenceSlice .. | .differenceTooLong _ | .failed _ | .firstPage _ => True

/-- A running difference commit covers an entry its state reaches, or the chain goes on; one not written restarts the
poll (getState's too). -/
def _root_.SyncCore.Account.AfterCommit.diffCovers (after : AfterCommit Unit) (e : LogEntry) : Prop :=
  match after with
  | .difference isSlice _ st => isSlice = true ∨ e.pts ≤ st.pts
  | _ => True

/-- A running batch commit covers an entry its state reaches, or it is followed by a gap wait or a poll. -/
def _root_.SyncCore.Account.AfterCommit.batchCovers (after : AfterCommit Unit) (stored : Option AccountState)
    (e : LogEntry) : Prop :=
  match after with
  | .batch fu st => fu ≠ .apply ∨ ∃ s', st.or stored = some s' ∧ e.pts ≤ s'.pts
  | _ => False

def EntryCovers (inbox : List (Input Unit)) (c : State Unit) (x : Entry Unit) (e : LogEntry) : Prop :=
  match x.op, x.running with
  | .fetchDifference _, some (.request t _ _) => ∀ a, Input.answered t a ∈ inbox → AnswerCovers a e
  | .fetchDifference _, some (.commit _ after) => after.diffCovers e
  | .fetchDifference _, some (.endChain ..) => False
  | .fetchDifference _, _ => True
  | .gapWait, _ => True
  | .batchUpdates gs _, _ => e.group ∈ gs ∨ UpdateGroup.reset ∈ gs
  | .processBatch gs _, none => e.group ∈ gs ∨ UpdateGroup.reset ∈ gs
  | .processBatch _ _, some (.commit _ after) => after.batchCovers c.stored e
  | _, _ => False

/-- An owed reset covers what a drop can have lost: an entry at or below the latest drop's mark. -/
def Covered (w : World) (e : LogEntry) : Prop :=
  w.core = none ∨ (0 < w.owedResets ∧ e.pts ≤ w.dropMark) ∨ (∃ p ∈ w.pushes, e.group ∈ p ∨ UpdateGroup.reset ∈ p) ∨
    ∃ c, w.core = some c ∧ ∃ x ∈ c.queue, EntryCovers w.inbox c x e

/-! ### The invariant -/

/-- A slice from `b` (of any server whose slices take at least one entry) ends above `b`. -/
theorem slice_advances {s₀ : Server} {limits : Limits} (hn : 0 < limits.differenceSlice) {b : Nat} {l : Option Nat}
    {m : Array (MessageRecord Unit)} {u : Array (UpdateRecord Unit)} {st : AccountState} {c : Unit}
    (h : (s₀.difference limits b l).toAnswer = some (.differenceSlice m u st c)) : b < st.pts := by
  unfold Server.difference at h
  by_cases hge : b ≥ s₀.pts
  · rw [ite_true_of hge] at h; simp [WireAnswer.toAnswer] at h
  · rw [ite_false_of hge] at h
    by_cases htl : isTooLong (s₀.pts - b) l = true
    · rw [if_pos htl] at h; simp [WireAnswer.toAnswer] at h
    · rw [if_neg htl] at h
      dsimp only at h
      generalize hE : s₀.accountLog.filter (fun x => decide (x.pts > b)) = E at h
      generalize hTk : E.take limits.differenceSlice = T at h
      by_cases hlt : T.length < E.length
      · rw [ite_true_of hlt] at h
        simp only [WireAnswer.toAnswer, Option.some.injEq, Answer.differenceSlice.injEq] at h
        obtain ⟨_, _, rfl, _⟩ := h
        have hne : T ≠ [] := by
          intro hT; rw [hT] at hTk
          have hEne : E ≠ [] := by intro hE'; rw [hE'] at hlt; simp at hlt
          obtain ⟨x, xs, rfl⟩ := List.exists_cons_of_ne_nil hEne
          rw [List.take_cons hn] at hTk; cases hTk
        obtain ⟨y, hy⟩ := Option.isSome_iff_exists.mp (List.getLast?_isSome.mpr hne)
        have hyT : y ∈ T := List.mem_of_getLast? hy
        rw [← hTk, ← hE] at hyT
        have := (List.mem_filter.mp (List.mem_of_mem_take hyT)).2
        simp only [WireState.toState, hy, Option.map_some, Option.getD_some]
        simpa using this
      · rw [ite_false_of hlt] at h; simp [WireAnswer.toAnswer] at h

/-- A whole difference from `b` ends above `b`. -/
theorem difference_above {s₀ : Server} {limits : Limits} {b : Nat} {l : Option Nat}
    {m : Array (MessageRecord Unit)} {u : Array (UpdateRecord Unit)} {st : AccountState} {c : Unit}
    (h : (s₀.difference limits b l).toAnswer = some (.difference m u st c)) : b < st.pts := by
  unfold Server.difference at h
  by_cases hge : b ≥ s₀.pts
  · rw [ite_true_of hge] at h; simp [WireAnswer.toAnswer] at h
  · rw [ite_false_of hge] at h
    by_cases htl : isTooLong (s₀.pts - b) l = true
    · rw [if_pos htl] at h; simp [WireAnswer.toAnswer] at h
    · rw [if_neg htl] at h
      dsimp only at h
      split at h
      · simp [WireAnswer.toAnswer] at h
      · simp only [WireAnswer.toAnswer, Option.some.injEq, Answer.difference.injEq] at h
        obtain ⟨_, _, rfl, _⟩ := h
        simp [WireState.toState, Server.state]; omega

/-- What a commit's plan leaves for the state the core takes: the plan's state, or, without one, the projection,
whatever the projection is by then; a difference's plan, guarded by its basis, lands at or above it (a slice's
above); a batch's plan is a batch's. -/
def PlanMatches (p : WritePlan Unit) (after : AfterCommit Unit) : Prop :=
  (∀ stored, after.stored stored = p.state.or stored) ∧
    (∀ isSlice ev st, after = .difference isSlice ev st → ∃ b, p.guard = .state b ∧ p.state = some st ∧
      b.pts ≤ st.pts ∧ (isSlice = true → b.pts < st.pts)) ∧
    ∀ fu st, after = .batch fu st → p.origin = .batch

/-- The (op, running) pairs the machine makes. -/
def _root_.SyncCore.Account.Entry.valid (x : Entry Unit) : Prop :=
  match x.op, x.running with
  | _, none => True
  | .fetchDifference _, some (.readInputs _) | .fetchDifference _, some (.request ..)
  | .fetchDifference _, some (.retry ..) | .fetchDifference _, some (.commit _ (.difference ..))
  | .fetchDifference _, some (.firstLaunchCommit ..) | .fetchDifference _, some (.resetWait ..)
  | .fetchDifference _, some (.reset ..) | .fetchDifference _, some (.endChain ..) => True
  | .batchUpdates .., some (.timer _) | .gapWait, some (.timer _) => True
  | .processBatch .., some (.commit _ (.batch ..)) => True
  | .dispatchEvents _, some (.dispatch _) | .custom _, some (.custom _) | .stateBarrier .., some (.probe _) => True
  | .replayPrebuilt _, some (.commit _ .prebuilt) => True
  | _, _ => False

/-- A poll that has not asked from a state: not started, reading its inputs, sending or retrying the first launch's
batch, or running its commit (M8a, M8b). -/
def NoBasis : Option (Running Unit) → Prop
  | none | some (.readInputs _) | some (.request _ (.firstPage ..) _) | some (.retry _ (.firstPage ..) _)
  | some (.firstLaunchCommit ..) => True
  | _ => False

/-- The app's core's part. -/
structure LCore (w : World) (c : State Unit) : Prop where
  valid : ∀ x ∈ c.queue, x.valid
  started : c.queue ≠ [] → c.running?.isSome
  /-- Every item the world carries for the app is the running head's, of its kind. -/
  items : ∀ x ∈ w.items, ∃ ρ, c.running? = some ρ ∧ x = (ρ.token, ρ.cls)
  /-- The running head's item is on its way. -/
  pending : ∀ ρ, c.running? = some ρ → (ρ.token, ρ.cls) ∈ w.items
  barriers : (c.queue.filter Entry.isBarrier).length ≤ 1
  /-- The projection is at most the store's, but while a reset runs (its write installs the reply pts, which the
  store may have passed). -/
  projLe : ∀ p, c.stored = some p → NoResetRunning c → p.pts ≤ w.store.pts
  /-- A poll asks from at most the stored pts: the store only rises while the app polls. -/
  basisLe : ∀ t b l f, (c.running? = some (.request t (.getDifference b l) f) ∨
    c.running? = some (.retry t (.getDifference b l) f)) → b.pts ≤ w.store.pts
  /-- A commit not performed leaves, if written, the state the core takes on it. -/
  planMatches : ∀ t p, Effect.commit t p ∈ w.effects → ∃ after, c.running? = some (.commit t after) ∧
    PlanMatches p after
  /-- A prebuilt replay not performed is the head's. -/
  prebuiltHead : ∀ t f, Effect.replayPrebuilt t f ∈ w.effects → c.running? = some (.commit t .prebuilt)
  /-- Without a projection (a launch's poll before the initial state is written), the head is that poll. -/
  storedPoll : c.stored = none → ∀ x rest, c.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev ∧ NoBasis x.running
  /-- A commit result that applied left the store at or past the state the core takes on it. -/
  appliedLe : ∀ t ev fp, Input.committed t (.applied ev fp) ∈ w.inbox → ∀ after, c.running? = some (.commit t after) →
    ∀ s', after.stored c.stored = some s' → s'.pts ≤ w.store.pts
  /-- Without a projection, that poll is queued: a push never meets an empty queue without one. -/
  storedQueued : c.stored = none → c.queue ≠ []
  /-- A store without a state (before a first launch's write, M8a) means a core without a projection: it has only read
  the store's none. -/
  projNone : w.store.state = none → c.stored = none

/-- The reply pts an account reset in flight will install, wherever it is: the app's reset's wait or run, its effect,
an answered differenceTooLong, the reset's request or its answer. -/
def ReplyPts (w : World) (P : Nat) : Prop :=
  (∃ c, w.core = some c ∧ ∃ x ∈ c.queue, ∃ t, x.running = some (.resetWait t P) ∨ x.running = some (.reset t P)) ∨
  (∃ t, Effect.resetAccount t P ∈ w.effects) ∨ (∃ t, Input.answered t (.differenceTooLong P) ∈ w.inbox) ∨
  (∃ t, (t, P) ∈ w.accountResets) ∨ (∃ t tops, (t, P, tops) ∈ w.accountResetAnswers)

/-- A first launch's state on its way, from the batch's state to the commit's run (M8a, M8b): the state its write
installs. -/
def FirstSrc (w : World) (P : Nat) : Prop :=
  ∃ t st, st.pts = P ∧ (Input.answered t (.firstPage st) ∈ w.inbox ∨ (∃ b, Effect.firstLaunchCommit t b st ∈ w.effects) ∨
    (t, st) ∈ w.firstLaunches ∨ (∃ tops, (t, st, tops) ∈ w.firstLaunchAnswers) ∨
    ∃ c, w.core = some c ∧ ∃ x ∈ c.queue, ∃ b f, x.running = some (.firstLaunchCommit t b st f))

structure LInv (w : World) : Prop where
  inv : Inv w
  /-- A store with a state is at pts 1 at least (one without, a first launch's, is at 0). -/
  ptsPos : w.store.state.isSome = true → 1 ≤ w.store.pts
  core : ∀ c, w.core = some c → LCore w c
  covered : ∀ e ∈ w.server.accountLog, w.store.pts < e.pts → Covered w e
  /-- Only the network fails a request, and transiently. -/
  noAuthDup : ∀ t a, Input.answered t a ∈ w.inbox → a.isAuthKeyDuplicated = false
  /-- A reply pts is the server's pts when it answered, so at least 1: the stored pts a reset installs. -/
  replyPos : ∀ P, ReplyPts w P → 1 ≤ P
  /-- So is a first launch's state's: getState answers the server's (M8a). -/
  firstPos : ∀ P, FirstSrc w P → 1 ≤ P
  /-- The latest drop's mark is a pts the server had: its pts only rises. -/
  dropLe : w.dropMark ≤ w.server.pts
  /-- An answer to a request sent after the latest drop (its token at or above `dropToken`) was computed after the
  drop, so it covers every entry the drop can have lost above the stored pts (launch sync time, Part 2). -/
  dropCovers : ∀ t a, Input.answered t a ∈ w.inbox → w.dropToken ≤ t.n → ∀ e : LogEntry, w.store.pts < e.pts →
    e.pts ≤ w.dropMark → AnswerCovers a e

/-! ### Moves that leave the app's core as it is -/

/-- Two reachable worlds whose servers have one account log have one account pts. -/
theorem serverPts_eq {w w' : World} (inv : Inv w) (inv' : Inv w') (hs : w'.server.accountLog = w.server.accountLog) :
    w'.server.pts = w.server.pts := by
  obtain ⟨_, _, h⟩ := inv.shape
  obtain ⟨_, _, h'⟩ := inv'.shape
  have c' := log_chain h'
  rw [hs] at c'
  exact (LogChain.end_unique (log_chain h) c').symm

/-- An inbox with no answer the other lacks: what an entry covered, it still covers. -/
theorem entryCovers_answers {i i' : List (Input Unit)} (hi : ∀ t a, Input.answered t a ∈ i' → Input.answered t a ∈ i)
    {c : State Unit} {x : Entry Unit} {e : LogEntry} (h : EntryCovers i c x e) : EntryCovers i' c x e := by
  obtain ⟨op, _ | ρ⟩ := x
  · cases op <;> simp only [EntryCovers] at h ⊢ <;> exact h
  · cases op <;> cases ρ <;> simp only [EntryCovers] at h ⊢ <;> first | exact h | exact fun a ha => h a (hi _ _ ha)

theorem none_of_isSome_eq {a b : Option AccountState} (h : a.isSome = b.isSome) (ha : a = none) : b = none := by
  cases b with
  | none => rfl
  | some _ => rw [ha] at h; cases h

theorem lcore_congr {w w' : World} {c : State Unit} (lc : LCore w c) (hitems : w'.items = w.items)
    (he : w'.effects = w.effects) (hi : w'.inbox = w.inbox) (hpts : w.store.pts ≤ w'.store.pts)
    (hnone : w'.store.state = none → w.store.state = none) : LCore w' c :=
  ⟨lc.valid, lc.started, fun x hx => lc.items x (hitems ▸ hx), fun ρ h => hitems ▸ lc.pending ρ h, lc.barriers,
    fun p hp hn => Nat.le_trans (lc.projLe p hp hn) hpts, fun t b l f h => Nat.le_trans (lc.basisLe t b l f h) hpts,
    fun t p hm => lc.planMatches t p (he ▸ hm), fun t f hm => lc.prebuiltHead t f (he ▸ hm), lc.storedPoll,
    fun t ev fp hm after h s' hs' => Nat.le_trans (lc.appliedLe t ev fp (hi ▸ hm) after h s' hs') hpts,
    lc.storedQueued, fun h => lc.projNone (hnone h)⟩

/-- A move that leaves the app's core and its items alone, the server as it is and the stored pts no lower. -/
theorem linv_appSame {w w' : World} (L : LInv w) (inv' : Inv w') (hc : w'.core = w.core)
    (he : w'.effects = w.effects) (hr : w'.requests = w.requests) (hi : w'.inbox = w.inbox) (ht : w'.timers = w.timers)
    (hrs : w'.accountResets = w.accountResets) (has : w'.accountResetAnswers = w.accountResetAnswers)
    (hs : w'.server.accountLog = w.server.accountLog) (hpts : w.store.pts ≤ w'.store.pts)
    (hp : ∀ p ∈ w.pushes, p ∈ w'.pushes) (ho : w.owedResets ≤ w'.owedResets)
    (hfl : w'.firstLaunches = w.firstLaunches) (hfa : w'.firstLaunchAnswers = w.firstLaunchAnswers)
    (hS : w'.store.state.isSome = w.store.state.isSome) (hdt : w'.dropToken = w.dropToken := by rfl)
    (hdm : w'.dropMark = w.dropMark := by rfl) : LInv w' where
  inv := inv'
  ptsPos h := Nat.le_trans (L.ptsPos (hS ▸ h)) hpts
  core c h := lcore_congr (L.core c (hc ▸ h)) (by simp only [World.items, he, hr, hi, ht, hrs, has, hfl, hfa]) he hi
    hpts (none_of_isSome_eq hS)
  covered e he' hlt := by
    rcases L.covered e (hs ▸ he') (by omega) with h | h | ⟨q, hq, h⟩ | ⟨c, hcore, x, hx, h⟩
    · exact .inl (hc.trans h)
    · exact .inr (.inl ⟨by omega, by rw [hdm]; exact h.2⟩)
    · exact .inr (.inr (.inl ⟨q, hp q hq, h⟩))
    · exact .inr (.inr (.inr ⟨c, hc.trans hcore, x, hx, hi ▸ h⟩))
  noAuthDup t a h := L.noAuthDup t a (hi ▸ h)
  replyPos P h := L.replyPos P (by unfold ReplyPts at h ⊢; rw [hc, he, hi, hrs, has] at h; exact h)
  firstPos P h := L.firstPos P (by unfold FirstSrc at h ⊢; rw [hc, he, hi, hfl, hfa] at h; exact h)
  dropLe := by rw [hdm, serverPts_eq L.inv inv' hs]; exact L.dropLe
  dropCovers t a h ht e hlt hle :=
    L.dropCovers t a (hi ▸ h) (hdt ▸ ht) e (Nat.lt_of_le_of_lt hpts hlt) (hdm ▸ hle)

theorem linv_initial {shape : Shape} (hnd : shape.chats.Nodup) (baseDate : Nat)
    (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) :
    LInv (World.initial shape baseDate limits policy ptsTotalLimit) where
  inv := inv_initial hnd baseDate limits policy ptsTotalLimit
  ptsPos _ := by simp [World.initial, Store.pts, Server.make]
  core c h := by simp [World.initial] at h
  covered e he _ := by simp [World.initial, Server.make] at he
  noAuthDup t a h := by simp [World.initial] at h
  replyPos P h := by simp [ReplyPts, World.initial] at h
  firstPos P h := by simp [FirstSrc, World.initial] at h
  dropLe := Nat.zero_le _
  dropCovers t a h := by simp [World.initial] at h

/-- A fresh login's world (M8a): no state, no core, nothing on its way. -/
theorem linv_fresh {shape : Shape} (hnd : shape.chats.Nodup) (baseDate : Nat)
    (limits : Limits) (policy : Account.Policy) (ptsTotalLimit : Option Nat) (resetPage : Nat) :
    LInv (World.fresh shape baseDate limits policy ptsTotalLimit resetPage) where
  inv := inv_fresh hnd baseDate limits policy ptsTotalLimit resetPage
  ptsPos h := by simp [World.fresh] at h
  core c h := by simp [World.fresh, World.initial] at h
  covered _ _ _ := .inl rfl
  noAuthDup t a h := by simp [World.fresh, World.initial] at h
  replyPos P h := by simp [ReplyPts, World.fresh, World.initial] at h
  firstPos P h := by simp [FirstSrc, World.fresh, World.initial] at h
  dropLe := Nat.zero_le _
  dropCovers t a h := by simp [World.fresh, World.initial] at h

theorem linv_kill {w : World} (L : LInv w) (inv' : Inv w.killed) : LInv w.killed where
  inv := inv'
  ptsPos := L.ptsPos
  core c h := by simp [World.killed] at h
  covered _ _ _ := .inl rfl
  noAuthDup t a h := by simp [World.killed] at h
  replyPos P h := by simp [ReplyPts, World.killed] at h
  firstPos P h := by simp [FirstSrc, World.killed] at h
  dropLe := Nat.zero_le _
  dropCovers t a h := by simp [World.killed] at h

theorem Mutation.isChannel_of_channel?_some {m : Mutation} {c : Nat} (h : m.channel? = some c) :
    m.isChannel = true := by
  unfold Mutation.channel? at h; unfold Mutation.isChannel
  cases hc : m.chat? with
  | none => rw [hc] at h; cases h
  | some p => rw [hc] at h; cases p <;> simp_all [Peer.isChannel]

/-- A mutation's world: the account's fields as before but the server and, for an account entry, its push. -/
def mutatedAs (w : World) (m : Mutation) (cw : ChannelWorld) : World :=
  { w with server := (w.server.mutate m).1, pushes := w.pushes ++ (m.accountEntry w.server).map (fun e => #[e.group]),
           chan := cw }

theorem mutated_shape (w : World) (m : Mutation) : ∃ cw, w.mutated m = mutatedAs w m cw := by
  unfold mutatedAs
  unfold World.mutated; dsimp only
  split
  · rename_i e c he hc
    have hacc := Mutation.isChannel_of_channel?_some hc
    split
    · exact ⟨w.chan, by simp [Mutation.accountEntry, hacc]⟩
    · exact ⟨{ w.chan with pushes := w.chan.pushes ++ [(c, e)] }, by simp [Mutation.accountEntry, hacc]⟩
  · rename_i e he hch
    have hacc := Mutation.isChannel_of_channel? hch
    exact ⟨w.chan, by simp [Mutation.accountEntry, hacc, he]⟩
  · rename_i hn
    exact ⟨w.chan, by simp [Mutation.accountEntry, hn]⟩

theorem linv_mutate {w : World} (L : LInv w) (m : Mutation) : LInv (w.mutated m) := by
  have inv' := inv_mutate L.inv m
  have hlog := mutate_log (s := w.server) m
  obtain ⟨cw, heq⟩ := mutated_shape w m
  rw [heq] at inv' ⊢
  unfold mutatedAs at inv' ⊢
  exact {
    inv := inv'
    ptsPos := L.ptsPos
    core := fun c h => lcore_congr (L.core c h) rfl rfl rfl (Nat.le_refl _) id
    covered := fun e he hlt => by
      simp only at he
      rw [hlog] at he
      rcases List.mem_append.mp he with he | he
      · rcases L.covered e he hlt with h | h | ⟨q, hq, h⟩ | h
        · exact .inl h
        · exact .inr (.inl h)
        · exact .inr (.inr (.inl ⟨q, List.mem_append_left _ hq, h⟩))
        · exact .inr (.inr (.inr h))
      · exact .inr (.inr (.inl ⟨#[e.group], List.mem_append_right _ (List.mem_map_of_mem he), .inl (by simp)⟩))
    noAuthDup := L.noAuthDup
    replyPos := L.replyPos
    firstPos := L.firstPos
    dropLe := by
      obtain ⟨_, _, h⟩ := L.inv.shape
      exact Nat.le_trans L.dropLe (pts_le_of_extends h (.mutate m h) (extends_mutate h m))
    dropCovers := L.dropCovers }

/-! ### Items move between the world's lists -/

theorem mem_items {w : World} {x : Token × Cls} : x ∈ w.items ↔
    x ∈ w.effects.filterMap Effect.item? ∨ x ∈ w.requests.map (fun r => (r.1, Cls.req)) ∨
    x ∈ w.inbox.filterMap Input.item? ∨ x ∈ w.timers.map (fun t => (t, Cls.timer)) ∨
    x ∈ w.accountResets.map (fun r => (r.1, Cls.reset)) ∨ x ∈ w.accountResetAnswers.map (fun r => (r.1, Cls.reset)) ∨
    x ∈ w.firstLaunches.map (fun r => (r.1, Cls.req)) ∨ x ∈ w.firstLaunchAnswers.map (fun r => (r.1, Cls.reset)) := by
  simp only [World.items, List.mem_append, or_assoc]

theorem mem_filterMap_erase {α β : Type} {l : List α} {i : Nat} {e : α} (h : l[i]? = some e) (f : α → Option β)
    (x : β) : x ∈ l.filterMap f ↔ x ∈ (l.eraseIdx i).filterMap f ∨ f e = some x := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]
  simp only [List.filterMap_append, List.filterMap_cons, List.mem_append]
  cases hf : f e with
  | none => simp
  | some y =>
    simp only [List.mem_cons, Option.some.injEq]
    constructor
    · rintro (h | rfl | h)
      · exact .inl (.inl h)
      · exact .inr rfl
      · exact .inl (.inr h)
    · rintro ((h | h) | rfl)
      · exact .inl h
      · exact .inr (.inr h)
      · exact .inr (.inl rfl)

theorem mem_map_erase {α β : Type} {l : List α} {i : Nat} {e : α} (h : l[i]? = some e) (f : α → β) (x : β) :
    x ∈ l.map f ↔ x ∈ (l.eraseIdx i).map f ∨ f e = x := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at h
  rw [h2, h1]
  simp only [List.map_append, List.map_cons, List.mem_append, List.mem_cons]
  constructor
  · rintro (h | rfl | h)
    · exact .inl (.inl h)
    · exact .inr rfl
    · exact .inl (.inr h)
  · rintro ((h | h) | rfl)
    · exact .inl h
    · exact .inr (.inr h)
    · exact .inr (.inl rfl)

/-- The chain's end: the account's fields as before but the inbox's `chainEnded`; the store's channel part (the owed
resets) and the channel world may move. -/
def endChainAs (w : World) (t : Token) (b : Bool) (cs : ChannelStore) (cw : ChannelWorld) : World :=
  { w with inbox := w.inbox ++ [.chainEnded t b], store := { w.store with channels := cs }, chan := cw }

theorem chFeed_chan (w : World) (i : Channels.Input Unit) : w.chFeed i = { w with chan := (w.chFeed i).chan } := by
  unfold World.chFeed; split <;> rfl

theorem endChain_shape (w : World) (t : Token) (ev : Array Unit) :
    ∃ b cs cw, w.performEffect (.endChain t ev) = endChainAs w t b cs cw := by
  obtain ⟨b, o, cw, h⟩ := performEffect_endChain w t ev
  exact ⟨b, _, cw, h⟩

set_option maxHeartbeats 4000000 in
theorem items_perform {w : World} {i : Nat} {e : Effect Unit} (he : w.effects[i]? = some e) :
    ∀ x, x ∈ ({ w with effects := w.effects.eraseIdx i }.performEffect e).items ↔ x ∈ w.items := by
  intro x
  have hE := mem_filterMap_erase he Effect.item? x
  rw [mem_items, mem_items, hE]
  cases e
  case endChain t ev =>
    obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
    rw [heq]; unfold endChainAs
    simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil,
      List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false,
      Effect.item?, Input.item?, Option.some.injEq, reduceCtorEq]
    constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
  case commit t p =>
    obtain ⟨o, cw, heq⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
    rw [heq]; unfold World.commitMoved
    simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil,
      List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false,
      Effect.item?, Input.item?, Option.some.injEq, reduceCtorEq]
    constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
  case firstLaunchCommit t b st =>
    -- The commit's item moves from its effect to the commit's answers (M8b), whichever pages it takes.
    simp only [World.performEffect]
    split <;>
    · simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil,
        List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false,
        Effect.item?, Input.item?, Option.some.injEq, reduceCtorEq]
      constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h
  all_goals simp only [World.performEffect, List.filterMap_append, List.filterMap_cons, List.filterMap_nil,
    List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false,
    Effect.item?, Input.item?, Option.some.injEq, reduceCtorEq] <;>
    constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

theorem items_reply {w : World} {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    (s' : Server) (a : Answer Unit) :
    ∀ x, x ∈ { w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [Input.answered t a] }.items ↔
      x ∈ w.items := by
  intro x
  have hR := mem_map_erase hr (fun r => (r.1, Cls.req)) x
  rw [mem_items, mem_items, hR]
  simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append, Input.item?,
    List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

theorem items_fire {w : World} {i : Nat} {t : Token} (ht : w.timers[i]? = some t) :
    ∀ x, x ∈ { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [Input.timerFired t] }.items ↔ x ∈ w.items := by
  intro x
  have hT := mem_map_erase ht (fun t => (t, Cls.timer)) x
  rw [mem_items, mem_items, hT]
  simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append, Input.item?,
    List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

theorem items_answerReset {w : World} {i : Nat} {x : Token × Nat} (hx : w.accountResets[i]? = some x)
    (tops : List ResetTop) :
    ∀ y, y ∈ ({ w with accountResets := w.accountResets.eraseIdx i, accountResetAnswers := w.accountResetAnswers ++ [(x.1, x.2, tops)] } : World).items ↔ y ∈ w.items := by
  intro y
  have hR := mem_map_erase hx (fun r => (r.1, Cls.reset)) y
  rw [mem_items, mem_items, hR]
  simp only [List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

theorem items_commitReset {w : World} {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (store : Store) (stored : Option AccountState) :
    ∀ y, y ∈ ({ w with store := store, accountResetAnswers := w.accountResetAnswers.eraseIdx i, inbox := w.inbox ++ [Input.resetDone x.1 stored] } : World).items ↔ y ∈ w.items := by
  intro y
  have hR := mem_map_erase hx (fun r => (r.1, Cls.reset)) y
  rw [mem_items, mem_items, hR]
  simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append, Input.item?,
    List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

/-- Where a reply pts can be after a list move, from where it was. -/
theorem replyPts_lists {w w' : World} (P : Nat) (h : ReplyPts w' P) (hc : w'.core = w.core)
    (he : ∀ t P, Effect.resetAccount t P ∈ w'.effects → Effect.resetAccount t P ∈ w.effects)
    (hi : ∀ t P, Input.answered t (.differenceTooLong P) ∈ w'.inbox →
      Input.answered t (.differenceTooLong P) ∈ w.inbox ∨ 1 ≤ P)
    (hr : ∀ t P, (t, P) ∈ w'.accountResets → (t, P) ∈ w.accountResets ∨ Effect.resetAccount t P ∈ w.effects)
    (ha : ∀ t P tops, (t, P, tops) ∈ w'.accountResetAnswers →
      (t, P, tops) ∈ w.accountResetAnswers ∨ (t, P) ∈ w.accountResets) :
    ReplyPts w P ∨ 1 ≤ P := by
  rcases h with ⟨c, hcore, x, hx, t, hr'⟩ | ⟨t, hm⟩ | ⟨t, hm⟩ | ⟨t, hm⟩ | ⟨t, tops, hm⟩
  · exact .inl (.inl ⟨c, hc ▸ hcore, x, hx, t, hr'⟩)
  · exact .inl (.inr (.inl ⟨t, he t P hm⟩))
  · rcases hi t P hm with h | h
    · exact .inl (.inr (.inr (.inl ⟨t, h⟩)))
    · exact .inr h
  · rcases hr t P hm with h | h
    · exact .inl (.inr (.inr (.inr (.inl ⟨t, h⟩))))
    · exact .inl (.inr (.inl ⟨t, h⟩))
  · rcases ha t P tops hm with h | h
    · exact .inl (.inr (.inr (.inr (.inr ⟨t, tops, h⟩))))
    · exact .inl (.inr (.inr (.inr (.inl ⟨t, h⟩))))

/-- Where a first launch's state can be after a list move, from where it was (M8b: a batch's state comes from the
server's answer, its answer from the batch's state, the commit's answers from its effect). -/
theorem firstSrc_lists {w w' : World} {P : Nat} (h : FirstSrc w' P) (hc : w'.core = w.core)
    (hi : ∀ t st, Input.answered t (.firstPage st) ∈ w'.inbox →
      Input.answered t (.firstPage st) ∈ w.inbox ∨ (t, st) ∈ w.firstLaunches ∨ 1 ≤ st.pts)
    (he : ∀ t b st, Effect.firstLaunchCommit t b st ∈ w'.effects → Effect.firstLaunchCommit t b st ∈ w.effects)
    (hl : ∀ t st, (t, st) ∈ w'.firstLaunches → (t, st) ∈ w.firstLaunches ∨ 1 ≤ st.pts)
    (ha : ∀ t st tops, (t, st, tops) ∈ w'.firstLaunchAnswers →
      (t, st, tops) ∈ w.firstLaunchAnswers ∨ ∃ b, Effect.firstLaunchCommit t b st ∈ w.effects) :
    FirstSrc w P ∨ 1 ≤ P := by
  obtain ⟨t, st, rfl, hm | ⟨b, hm⟩ | hm | ⟨tops, hm⟩ | ⟨c, hcore, x, hx, b, f, hr⟩⟩ := h
  · rcases hi t st hm with hm | hm | hp
    · exact .inl ⟨t, st, rfl, .inl hm⟩
    · exact .inl ⟨t, st, rfl, .inr (.inr (.inl hm))⟩
    · exact .inr hp
  · exact .inl ⟨t, st, rfl, .inr (.inl ⟨b, he t b st hm⟩)⟩
  · rcases hl t st hm with hm | hp
    · exact .inl ⟨t, st, rfl, .inr (.inr (.inl hm))⟩
    · exact .inr hp
  · rcases ha t st tops hm with hm | ⟨b, hm⟩
    · exact .inl ⟨t, st, rfl, .inr (.inr (.inr (.inl ⟨tops, hm⟩)))⟩
    · exact .inl ⟨t, st, rfl, .inr (.inl ⟨b, hm⟩)⟩
  · exact .inl ⟨t, st, rfl, .inr (.inr (.inr (.inr ⟨c, hc ▸ hcore, x, hx, b, f, hr⟩)))⟩

/-- A first launch's state after a move that only erases effects and adds inputs other than answers. -/
theorem firstSrc_sub {w w' : World} {P : Nat} (h : FirstSrc w' P) (hc : w'.core = w.core)
    (hi : ∀ x ∈ w'.inbox, x ∈ w.inbox ∨ ∀ t a, x ≠ .answered t a) (he : ∀ e ∈ w'.effects, e ∈ w.effects)
    (hl : w'.firstLaunches = w.firstLaunches) (ha : w'.firstLaunchAnswers = w.firstLaunchAnswers) :
    FirstSrc w P ∨ 1 ≤ P :=
  firstSrc_lists h hc (fun t st hm => (hi _ hm).elim .inl (fun hn => absurd rfl (hn t _))) (fun t b st hm => he _ hm)
    (fun t st hm => .inl (hl ▸ hm)) (fun t st tops hm => .inl (ha ▸ hm))

/-- A list move, with what the stored pts is after it. -/
theorem linv_lists' {w w' : World} (L : LInv w) (inv' : Inv w') (hc : w'.core = w.core)
    (hitems : ∀ x, x ∈ w'.items ↔ x ∈ w.items) (hs : w'.server.accountLog = w.server.accountLog) (hpts : w.store.pts ≤ w'.store.pts)
    (hp : w'.pushes = w.pushes) (ho : w'.owedResets = w.owedResets)
    (heff : ∀ e, e ∈ w'.effects → e ∈ w.effects)
    (hcommitted : ∀ c, w.core = some c → ∀ t ev fp, Input.committed t (.applied ev fp) ∈ w'.inbox →
      ∀ after, c.running? = some (.commit t after) → ∀ s', after.stored c.stored = some s' → s'.pts ≤ w'.store.pts)
    (hans : ∀ t a, Input.answered t a ∈ w'.inbox → Input.answered t a ∈ w.inbox ∨
      (a.isAuthKeyDuplicated = false ∧
        (w.dropToken ≤ t.n → ∀ e : LogEntry, w'.store.pts < e.pts → e.pts ≤ w.dropMark → AnswerCovers a e) ∧
        ∀ c, w.core = some c → ∀ e ∈ w.server.accountLog, w'.store.pts < e.pts →
          (∃ x ∈ c.queue, EntryCovers w.inbox c x e) → ∃ x ∈ c.queue, EntryCovers w'.inbox c x e))
    (hreply : ∀ P, ReplyPts w' P → ReplyPts w P ∨ 1 ≤ P) (hfirst : ∀ P, FirstSrc w' P → FirstSrc w P ∨ 1 ≤ P)
    (hpos : w'.store.state.isSome = true → 1 ≤ w'.store.pts)
    (hnone : w'.store.state = none → w.store.state = none) (hdt : w'.dropToken = w.dropToken := by rfl)
    (hdm : w'.dropMark = w.dropMark := by rfl) : LInv w' where
  inv := inv'
  ptsPos := hpos
  core c h := by
    have lc := L.core c (hc ▸ h)
    exact ⟨lc.valid, lc.started, fun x hx => lc.items x ((hitems x).mp hx), fun ρ hρ => (hitems _).mpr (lc.pending ρ hρ),
      lc.barriers, fun p hp' hn => Nat.le_trans (lc.projLe p hp' hn) hpts,
      fun t b l f h' => Nat.le_trans (lc.basisLe t b l f h') hpts, fun t p hm => lc.planMatches t p (heff _ hm),
      fun t f hm => lc.prebuiltHead t f (heff _ hm), lc.storedPoll, hcommitted c (hc ▸ h), lc.storedQueued,
      fun h' => lc.projNone (hnone h')⟩
  covered e he' hlt := by
    have hlt0 : w.store.pts < e.pts := by omega
    rcases L.covered e (hs ▸ he') hlt0 with h | h | ⟨q, hq, h⟩ | ⟨c, hcore, x, hx, h⟩
    · exact .inl (hc.trans h)
    · exact .inr (.inl ⟨by rw [ho]; exact h.1, by rw [hdm]; exact h.2⟩)
    · exact .inr (.inr (.inl ⟨q, hp ▸ hq, h⟩))
    · refine .inr (.inr (.inr ⟨c, hc.trans hcore, ?_⟩))
      by_cases hnew : ∀ t a, Input.answered t a ∈ w'.inbox → Input.answered t a ∈ w.inbox
      · exact ⟨x, hx, entryCovers_answers hnew h⟩
      · have : ∃ t a, Input.answered t a ∈ w'.inbox ∧ Input.answered t a ∉ w.inbox :=
          Classical.byContradiction fun hno => hnew fun t a hm =>
            Classical.byContradiction fun hn => hno ⟨t, a, hm, hn⟩
        obtain ⟨t, a, hm, hn⟩ := this
        rcases hans t a hm with h' | ⟨_, _, hcov⟩
        · exact absurd h' hn
        · exact hcov c hcore e (hs ▸ he') hlt ⟨x, hx, h⟩
  noAuthDup t a h := by
    rcases hans t a h with h' | ⟨h', _⟩
    · exact L.noAuthDup t a h'
    · exact h'
  replyPos P h := (hreply P h).elim (L.replyPos P) id
  firstPos P h := (hfirst P h).elim (L.firstPos P) id
  dropLe := by rw [hdm, serverPts_eq L.inv inv' hs]; exact L.dropLe
  dropCovers t a h ht e hlt hle := by
    rcases hans t a h with h' | ⟨_, hd, _⟩
    · exact L.dropCovers t a h' (hdt ▸ ht) e (Nat.lt_of_le_of_lt hpts hlt) (hdm ▸ hle)
    · exact hd (hdt ▸ ht) e hlt (hdm ▸ hle)

/-- A list move: the app's core, its plans and the stored pts as they were (or higher), the items the same, and no
answer added but what `hans` says covers. -/
theorem linv_lists {w w' : World} (L : LInv w) (inv' : Inv w') (hc : w'.core = w.core)
    (hitems : ∀ x, x ∈ w'.items ↔ x ∈ w.items) (hs : w'.server.accountLog = w.server.accountLog) (hpts : w.store.pts ≤ w'.store.pts)
    (hp : w'.pushes = w.pushes) (ho : w'.owedResets = w.owedResets)
    (heff : ∀ e, e ∈ w'.effects → e ∈ w.effects)
    (hcommitted : ∀ c, w.core = some c → ∀ t ev fp, Input.committed t (.applied ev fp) ∈ w'.inbox →
      ∀ after, c.running? = some (.commit t after) → ∀ s', after.stored c.stored = some s' → s'.pts ≤ w'.store.pts)
    (hans : ∀ t a, Input.answered t a ∈ w'.inbox → Input.answered t a ∈ w.inbox ∨
      (a.isAuthKeyDuplicated = false ∧
        (w.dropToken ≤ t.n → ∀ e : LogEntry, w'.store.pts < e.pts → e.pts ≤ w.dropMark → AnswerCovers a e) ∧
        ∀ c, w.core = some c → ∀ e ∈ w.server.accountLog, w'.store.pts < e.pts →
          (∃ x ∈ c.queue, EntryCovers w.inbox c x e) → ∃ x ∈ c.queue, EntryCovers w'.inbox c x e))
    (hreply : ∀ P, ReplyPts w' P → ReplyPts w P ∨ 1 ≤ P) (hfirst : ∀ P, FirstSrc w' P → FirstSrc w P ∨ 1 ≤ P)
    (hS : w'.store.state.isSome = w.store.state.isSome) (hdt : w'.dropToken = w.dropToken := by rfl)
    (hdm : w'.dropMark = w.dropMark := by rfl) : LInv w' :=
  linv_lists' L inv' hc hitems hs hpts hp ho heff hcommitted hans hreply hfirst
    (fun h => Nat.le_trans (L.ptsPos (hS ▸ h)) hpts) (none_of_isSome_eq hS) hdt hdm

theorem mem_append_one {α : Type} {l : List α} {x y : α} (h : x ∈ l ++ [y]) : x ∈ l ∨ x = y := by simpa using h

theorem noReset_commit {c : State Unit} {t : Token} {after : AfterCommit Unit} (h : c.running? = some (.commit t after)) :
    NoResetRunning c :=
  fun t' P => ⟨by rw [h]; simp, by rw [h]; simp, fun st f => by rw [h]; simp⟩

/-- A first launch's commit's perform (M8b): its answers gain the commit's, the held pages lose the batch's, and the
server at most marks the page's channels delivered. -/
theorem performEffect_firstLaunchCommit_shape (w : World) (t b : Token) (st : AccountState) :
    ∃ tops ps s' rd, s'.accountLog = w.server.accountLog ∧
      w.performEffect (.firstLaunchCommit t b st) =
        { w with batchPages := ps, firstLaunchAnswers := w.firstLaunchAnswers ++ [(t, st, tops)], server := s',
                 chan := { w.chan with resetDialogs := rd } } := by
  simp only [World.performEffect]
  split
  · exact ⟨_, _, _, _, rfl, rfl⟩
  · exact ⟨_, _, _, _, (marks_setDelivered_listed _ _).1.log, rfl⟩

/-- Performing an effect leaves the drop's ghosts. -/
theorem performEffect_drops (w : World) (e : Effect Unit) :
    (w.performEffect e).dropToken = w.dropToken ∧ (w.performEffect e).dropMark = w.dropMark := by
  cases e
  case firstLaunchCommit t b st =>
    obtain ⟨_, _, _, _, _, h⟩ := performEffect_firstLaunchCommit_shape w t b st
    rw [h]; exact ⟨rfl, rfl⟩
  all_goals exact ⟨rfl, rfl⟩

/-- The app performs an effect: its item moves, and a commit raises the stored pts or leaves it. -/
theorem linv_perform {w : World} (L : LInv w) {i : Nat} {e : Effect Unit} (he : w.effects[i]? = some e)
    (inv' : Inv ({ w with effects := w.effects.eraseIdx i }.performEffect e)) :
    LInv ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  have hsub : ∀ x ∈ w.effects.eraseIdx i, x ∈ w.effects := fun x hx => mem_eraseIdx hx
  have hitems := items_perform he
  -- an effect whose result is no commit's and no answer
  have plain : ∀ (W : World), W = { w with effects := w.effects.eraseIdx i }.performEffect e →
      W.core = w.core → W.server.accountLog = w.server.accountLog → W.store.pts = w.store.pts → W.pushes = w.pushes →
      W.owedResets = w.owedResets → W.effects = w.effects.eraseIdx i →
      (∀ x ∈ W.inbox, x ∈ w.inbox ∨ ((∀ t r, x ≠ .committed t r) ∧ ∀ t a, x ≠ .answered t a)) →
      (∀ t P, (t, P) ∈ W.accountResets → (t, P) ∈ w.accountResets ∨ Effect.resetAccount t P ∈ w.effects) →
      W.accountResetAnswers = w.accountResetAnswers → W.store.state = w.store.state →
      W.firstLaunches = w.firstLaunches →
      (∀ t st tops, (t, st, tops) ∈ W.firstLaunchAnswers →
        (t, st, tops) ∈ w.firstLaunchAnswers ∨ ∃ b, Effect.firstLaunchCommit t b st ∈ w.effects) → LInv W := by
    intro W hW hc hs hst hp ho hE hI hR hA hS hFL hFA
    subst hW
    refine linv_lists L inv' hc hitems hs (by rw [hst]; exact Nat.le_refl _) hp ho (fun x hx => hsub x (hE ▸ hx)) ?_ ?_
      (fun P h => replyPts_lists P h hc (fun t P h => hsub _ (hE ▸ h)) (fun t P h => ?_) hR (fun t P tops h => .inl (hA ▸ h)))
      (fun P h => firstSrc_lists h hc
        (fun t st hm => (hI _ hm).elim .inl (fun hn => absurd rfl (hn.2 t _)))
        (fun t b st hm => hsub _ (hE ▸ hm)) (fun t st hm => .inl (hFL ▸ hm))
        (fun t st tops hm => (hFA t st tops hm).elim .inl (fun ⟨b, h⟩ => .inr ⟨b, h⟩)))
      (by rw [hS]) (performEffect_drops _ e).1 (performEffect_drops _ e).2
    · intro c hc' t ev fp hm after h s' hs'
      rcases hI _ hm with hm | ⟨hn, _⟩
      · rw [hst]; exact (L.core c hc').appliedLe t ev fp hm after h s' hs'
      · exact absurd rfl (hn t _)
    · intro t a hm
      rcases hI _ hm with hm | ⟨_, hn⟩
      · exact .inl hm
      · exact absurd rfl (hn t a)
    · rcases hI _ h with h | ⟨_, hn⟩
      · exact .inl h
      · exact absurd rfl (hn t _)
  have noAns : ∀ (x : Input Unit), (∀ t r, x ≠ .committed t r) → (∀ t a, x ≠ .answered t a) →
      ∀ y ∈ w.inbox ++ [x], y ∈ w.inbox ∨ ((∀ t r, y ≠ .committed t r) ∧ ∀ t a, y ≠ .answered t a) := by
    intro x h1 h2 y hy
    rcases mem_append_one hy with hy | rfl
    · exact .inl hy
    · exact .inr ⟨h1, h2⟩
  have keepFL : ∀ t st tops, (t, st, tops) ∈ w.firstLaunchAnswers →
      (t, st, tops) ∈ w.firstLaunchAnswers ∨ ∃ b, Effect.firstLaunchCommit t b st ∈ w.effects :=
    fun t st tops h => .inl h
  cases e with
  | readPollInputs t =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (noAns _ (fun _ _ h => by cases h) (fun _ _ h => by cases h)) (fun t P h => .inl h) rfl
      rfl rfl keepFL
  | send t r => exact plain _ rfl rfl rfl rfl rfl rfl rfl (fun x hx => .inl hx) (fun t P h => .inl h) rfl rfl rfl keepFL
  | startTimer t ms => exact plain _ rfl rfl rfl rfl rfl rfl rfl (fun x hx => .inl hx) (fun t P h => .inl h) rfl rfl rfl keepFL
  | waitBeforeReset t n =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (fun x hx => .inl hx) (fun t P h => .inl h) rfl rfl rfl keepFL
  | resetAccount t P =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (fun x hx => .inl hx) (fun t' P' h => by
      rcases mem_append_one h with h | h
      · exact .inl h
      · simp only [Prod.mk.injEq] at h; obtain ⟨rfl, rfl⟩ := h; exact .inr hmem) rfl rfl rfl keepFL
  | firstLaunchCommit t b st =>
    obtain ⟨tops, ps, s', cw, hlog, heq⟩ :=
      performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
    rw [heq] at inv' hitems ⊢
    exact plain _ heq.symm rfl hlog rfl rfl rfl rfl (fun x hx => .inl hx) (fun t P h => .inl h) rfl rfl rfl
      (fun t' st' tops' h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · simp only [Prod.mk.injEq] at h; obtain ⟨rfl, rfl, rfl⟩ := h; exact .inr ⟨b, hmem⟩)
  | dispatch t ev =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (noAns _ (fun _ _ h => by cases h) (fun _ _ h => by cases h)) (fun t P h => .inl h) rfl
      rfl rfl keepFL
  | endChain t ev =>
    obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
    exact plain _ rfl (by rw [heq]; rfl) (by rw [heq]; rfl) (by rw [heq]; rfl) (by rw [heq]; rfl) (by rw [heq]; rfl)
      (by rw [heq]; rfl) (by rw [heq]; exact noAns _ (fun _ _ h => by cases h) (fun _ _ h => by cases h))
      (by rw [heq]; exact fun t P h => .inl h) (by rw [heq]; rfl) (by rw [heq]; rfl) (by rw [heq]; rfl)
      (by rw [heq]; exact keepFL)
  | runCustom t id =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (noAns _ (fun _ _ h => by cases h) (fun _ _ h => by cases h)) (fun t P h => .inl h) rfl
      rfl rfl keepFL
  | probe t =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (noAns _ (fun _ _ h => by cases h) (fun _ _ h => by cases h)) (fun t P h => .inl h) rfl
      rfl rfl keepFL
  | barrierPassed subs inc =>
    exact plain _ rfl rfl rfl rfl rfl rfl rfl (fun x hx => .inl hx) (fun t P h => .inl h) rfl rfl rfl keepFL
  | status st => exact plain _ rfl rfl rfl rfl rfl rfl rfl (fun x hx => .inl hx) (fun t P h => .inl h) rfl rfl rfl keepFL
  | replayPrebuilt t f =>
    refine linv_lists L inv' rfl hitems rfl (Nat.le_refl _) rfl rfl (fun x hx => hsub x hx) ?_ (fun t a hm => ?_)
      (fun P h => replyPts_lists P h rfl (fun t P h => hsub _ h) (fun t P h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · cases h) (fun t P h => .inl h) (fun t P tops h => .inl h))
      (fun P h => firstSrc_sub h rfl (fun x hx => by
        rcases mem_append_one hx with hx | hx
        · exact .inl hx
        · subst hx; exact .inr (fun _ _ h => by cases h)) (fun x hx => hsub x hx) rfl rfl) rfl
    · intro c hc t' ev fp hm after h s' hs'
      rcases mem_append_one hm with hm | hm
      · exact (L.core c hc).appliedLe t' ev fp hm after h s' hs'
      · simp only [Input.committed.injEq] at hm; obtain ⟨rfl, _⟩ := hm
        have lc := L.core c hc
        have hp := lc.prebuiltHead _ _ hmem
        rw [hp] at h; cases h
        exact lc.projLe s' hs' (noReset_commit hp)
    · rcases mem_append_one hm with hm | hm
      · exact .inl hm
      · cases hm
  | commit t p =>
    obtain ⟨o, cw, heq⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
    rw [heq] at inv' hitems ⊢
    unfold World.commitMoved at inv' hitems ⊢
    obtain ⟨c, hcore⟩ := core_of_mem L.inv.app hmem
    have lc := L.core c hcore
    obtain ⟨shape, _, hreach⟩ := L.inv.shape
    have facts := commit_ok hreach L.inv.store ((L.inv.app.inv c hcore).commitHead t p hmem).2
    have hup : w.store.pts ≤ (w.store.commit p).store.pts := facts.2.2.2.2.1
    obtain ⟨after, hrun, hpm⟩ := lc.planMatches t p hmem
    have hpok := ((L.inv.app.inv c hcore).commitHead t p hmem).2
    refine linv_lists L inv' rfl hitems rfl hup rfl rfl (fun x hx => hsub x hx) ?_ (fun t' a hm => ?_)
      (fun P h => replyPts_lists P h rfl (fun t P h => hsub _ h) (fun t P h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · cases h) (fun t P h => .inl h) (fun t P tops h => .inl h))
      (fun P h => firstSrc_sub h rfl (fun x hx => by
        rcases mem_append_one hx with hx | hx
        · exact .inl hx
        · subst hx; exact .inr (fun _ _ h => by cases h)) (fun x hx => hsub x hx) rfl rfl)
      (by
        show ((w.store.commit p).store.state).isSome = w.store.state.isSome
        cases hn : w.store.state with
        | none => rw [commit_state_none hpok hn]
        | some s0 =>
          cases hc' : (w.store.commit p).store.state with
          | some _ => rfl
          | none => have := (store_commit_frame w.store p).2 hc'; rw [hn] at this; cases this)
    · intro c' hc' t' ev fp hm after' h s' hs'
      rw [hcore] at hc'; cases hc'
      rcases mem_append_one hm with hm | hm
      · exact Nat.le_trans (lc.appliedLe t' ev fp hm after' h s' hs') hup
      · simp only [Input.committed.injEq] at hm
        obtain ⟨rfl, hres⟩ := hm
        rw [hrun] at h; cases h
        rw [hpm.1] at hs'
        by_cases hg : p.guard.holds w.store.state = true
        · have hcommit : (w.store.commit p).store = w.store.apply p := by simp [Store.commit, hg]
          show s'.pts ≤ (w.store.commit p).store.pts
          rw [hcommit]
          cases hps : p.state with
          | some s0 =>
            rw [hps] at hs'; simp only [Option.some_or, Option.some.injEq] at hs'; subst hs'
            unfold Store.pts; rw [apply_state, hps]; exact Nat.le_refl _
          | none =>
            rw [hps] at hs'; simp only [Option.none_or] at hs'
            have := lc.projLe s' hs' (noReset_commit hrun)
            have hpts : (w.store.apply p).pts = w.store.pts := by unfold Store.pts; rw [apply_state, hps]; rfl
            omega
        · have : (w.store.commit p).result = .rejected w.store.state := by simp [Store.commit, hg]
          rw [this] at hres; cases hres
    · rcases mem_append_one hm with hm | hm
      · exact .inl hm
      · cases hm

/-- The server's answer to a getDifference from `b` reaches every entry above `b` up to the server's pts, whatever
the log holds by then, or the poll goes on. -/
theorem answer_covers_upTo {s : Server} {limits : Limits} {b : AccountState} {l : Option Nat} {a : Answer Unit}
    (hans : (s.difference limits b.pts l).toAnswer = some a) {e : LogEntry} (hle : e.pts ≤ s.pts)
    (hb : b.pts < e.pts) : AnswerCovers a e := by
  unfold Server.difference at hans
  split at hans
  · omega
  · split at hans
    · simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans; subst hans; trivial
    · dsimp only at hans
      split at hans
      · simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans; subst hans; trivial
      · simp only [WireAnswer.toAnswer, accountUpdates_difference, Option.some.injEq] at hans; subst hans
        show e.pts ≤ s.state.pts
        exact hle

/-- The server's answer to a getDifference from `b` reaches every entry above `b`, or the poll goes on. -/
theorem answer_covers {shape : Shape} {s : Server} (h : ServerReachable shape s)
    {limits : Limits} {b : AccountState} {l : Option Nat} {a : Answer Unit}
    (hans : (s.difference limits b.pts l).toAnswer = some a) {e : LogEntry} (he : e ∈ s.accountLog)
    (hb : b.pts < e.pts) : AnswerCovers a e :=
  answer_covers_upTo hans ((log_chain h).bounds.2 e he).2 hb

/-- A getDifference on its way is the running head's request, so it asks from at most the stored pts. -/
theorem request_basisLe {w : World} (L : LInv w) {t : Token} {b : AccountState} {l : Option Nat}
    (hmem : (t, Request.getDifference b l) ∈ w.requests) : b.pts ≤ w.store.pts := by
  obtain ⟨c, hc⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(L.inv.app.idle hc).2.1] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  have lc := L.core c hc
  obtain ⟨ρ, hrun, hρ⟩ := lc.items (t, .req) (mem_items.mpr (.inr (.inl (List.mem_map.mpr ⟨_, hmem, rfl⟩))))
  cases ρ with
  | request t' r' f =>
    simp only [Running.token, Running.cls, Prod.mk.injEq] at hρ
    obtain ⟨rfl, -⟩ := hρ
    have hr := (L.inv.app.inv c hc).requests t _ hmem r' f hrun
    subst hr
    exact lc.basisLe t b l f (.inl hrun)
  | _ => simp [Running.cls] at hρ

theorem toAnswer_auth {x : WireAnswer} {a : Answer Unit} (h : x.toAnswer = some a) : a.isAuthKeyDuplicated = false := by
  cases x <;> simp [WireAnswer.toAnswer] at h <;> subst h <;> rfl

theorem answers_add {i : List (Input Unit)} {t t' : Token} {a : Answer Unit} {e : LogEntry}
    (h : ∀ a', Input.answered t' a' ∈ i → AnswerCovers a' e) (hnew : t' = t → AnswerCovers a e) :
    ∀ a', Input.answered t' a' ∈ i ++ [.answered t a] → AnswerCovers a' e := by
  intro a' ha'
  rcases mem_append_one ha' with ha' | ha'
  · exact h a' ha'
  · simp only [Input.answered.injEq] at ha'; obtain ⟨h1, rfl⟩ := ha'; exact hnew h1

theorem entryCovers_addAnswer {i : List (Input Unit)} {c : State Unit} {x : Entry Unit} {e : LogEntry} {t : Token}
    {a : Answer Unit} (h : EntryCovers i c x e)
    (hnew : ∀ ev r f, x = ⟨.fetchDifference ev, some (.request t r f)⟩ → AnswerCovers a e) :
    EntryCovers (i ++ [.answered t a]) c x e := by
  obtain ⟨op, _ | ρ⟩ := x
  · cases op <;> simp only [EntryCovers] at h ⊢ <;> exact h
  · cases op <;> cases ρ <;> simp only [EntryCovers] at h ⊢ <;> first
      | exact h
      | exact answers_add h (fun ht => hnew _ _ _ (by rw [ht]))

/-- A running entry is the head. -/
theorem running_head {c : State Unit} (hwf : WF c) {x : Entry Unit} (hx : x ∈ c.queue) {ρ : Running Unit}
    (hr : x.running = some ρ) : c.running? = some ρ := by
  cases hq : c.queue with
  | nil => rw [hq] at hx; cases hx
  | cons y rest =>
    rw [hq] at hx
    rcases List.mem_cons.mp hx with rfl | hx
    · unfold State.running?; rw [hq]; simp [hr]
    · have hidle : Idle rest := by unfold WF QueueWF at hwf; rw [hq] at hwf; exact hwf
      rw [hidle x hx] at hr; cases hr

theorem answerOf_state_eq {w : World} {r : Request} {s' : Server} {st : AccountState}
    (h : w.answerOf r = some (s', .firstPage st)) : st.pts = w.server.pts := by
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

/-- A request answered by the server. -/
theorem linv_answer {w : World} (L : LInv w) {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    {s' : Server} {a : Answer Unit} (hans : w.answerOf r = some (s', a))
    (inv' : Inv { w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t a] }) :
    LInv { w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t a] } := by
  obtain ⟨hs, hdiff⟩ := answerOf_spec hans
  subst hs
  have hmem : (t, r) ∈ w.requests := List.mem_of_getElem? hr
  have hauth : a.isAuthKeyDuplicated = false := by
    unfold World.answerOf at hans
    simp only [Option.map_eq_some_iff, Prod.mk.injEq] at hans
    obtain ⟨a', ha', _, rfl⟩ := hans
    cases hx : (w.server.answer w.limits r.wire).2 with
    | none => rw [hx] at ha'; cases ha'
    | some x => rw [hx] at ha'; exact toAnswer_auth ha'
  have hpos : ∀ P, a = .differenceTooLong P → 1 ≤ P := by
    intro P hP
    subst hP
    obtain ⟨shape, _, hreach⟩ := L.inv.shape
    have h1 := (log_chain hreach).bounds.1
    unfold World.answerOf at hans
    simp only [Option.map_eq_some_iff, Prod.mk.injEq] at hans
    obtain ⟨a', ha', _, rfl⟩ := hans
    cases r with
    | firstPage _ _ => simp [Request.wire, Server.answer, WireAnswer.toAnswer] at ha'
    | getDifference b l =>
      simp only [Request.wire, Server.answer, Option.bind_some] at ha'
      unfold Server.difference at ha'
      split at ha'
      · simp [WireAnswer.toAnswer] at ha'
      · split at ha'
        · simp only [WireAnswer.toAnswer, Option.some.injEq, Answer.differenceTooLong.injEq] at ha'; omega
        · dsimp only at ha'; split at ha' <;> simp [WireAnswer.toAnswer] at ha'
  have hposS : ∀ st, a = .firstPage st → 1 ≤ st.pts := by
    intro st hst
    subst hst
    obtain ⟨shape, _, hreach⟩ := L.inv.shape
    have h1 := (log_chain hreach).bounds.1
    have := answerOf_state_eq hans
    omega
  refine linv_lists L inv' rfl (items_reply hr _ a) rfl (Nat.le_refl _) rfl rfl (fun x hx => hx) ?_ (fun t' a' hm => ?_)
    (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t' P h => by
      rcases mem_append_one h with h | h
      · exact .inl h
      · simp only [Input.answered.injEq] at h; exact .inr (hpos P h.2.symm)) (fun t P h => .inl h)
      (fun t P tops h => .inl h))
    (fun P h => firstSrc_lists h rfl (fun t' st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · simp only [Input.answered.injEq] at hm; exact .inr (.inr (hposS st hm.2.symm)))
      (fun t b st hm => hm) (fun t st hm => .inl hm) (fun t st tops hm => .inl hm)) rfl
  · intro c hc t' ev fp hm after h s'' hs''
    rcases mem_append_one hm with hm | hm
    · exact (L.core c hc).appliedLe t' ev fp hm after h s'' hs''
    · cases hm
  · rcases mem_append_one hm with hm | hm
    · exact .inl hm
    · simp only [Input.answered.injEq] at hm
      obtain ⟨rfl, rfl⟩ := hm
      refine .inr ⟨hauth, fun _ e hlt hle => ?_,
        fun c hc e he hlt ⟨x, hx, hcov⟩ => ⟨x, hx, entryCovers_addAnswer hcov ?_⟩⟩
      · -- computed now, after the drop: it reaches every entry up to the server's pts, the drop's mark among them
        cases r with
        | firstPage _ _ =>
          unfold World.answerOf at hans
          simp [Request.wire, Server.answer, WireAnswer.toAnswer] at hans
          obtain ⟨_, rfl⟩ := hans; trivial
        | getDifference b l =>
          exact answer_covers_upTo (hdiff b l rfl) (Nat.le_trans hle L.dropLe)
            (Nat.lt_of_le_of_lt (request_basisLe L hmem) hlt)
      intro ev r' f hxeq
      subst hxeq
      have lc := L.core c hc
      have ci := L.inv.app.inv c hc
      have hrun := running_head ci.wf hx rfl
      have hreq := ci.requests _ r hmem r' f hrun
      subst hreq
      cases r with
      | firstPage _ _ =>
        unfold World.answerOf at hans
        simp [Request.wire, Server.answer, WireAnswer.toAnswer] at hans
        obtain ⟨_, rfl⟩ := hans; trivial
      | getDifference b l =>
        obtain ⟨shape, _, hreach⟩ := L.inv.shape
        have hb := lc.basisLe _ b l f (.inl hrun)
        exact answer_covers hreach (hdiff b l rfl) he (by simp only at hlt; omega)

set_option maxHeartbeats 2000000 in
theorem items_answerBatch {w : World} {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    (s' : Server) (st : AccountState) :
    ∀ x, x ∈ { w with server := s', requests := w.requests.eraseIdx i,
                      firstLaunches := w.firstLaunches ++ [(t, st)] }.items ↔ x ∈ w.items := by
  intro x
  have hR := mem_map_erase hr (fun r => (r.1, Cls.req)) x
  rw [mem_items, mem_items, hR]
  simp only [List.map_append, List.map_cons, List.map_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

/-- The batch's state (M8b): the server answers it, and it waits for its pages; the request's item moves to it. -/
theorem linv_answerBatch {w : World} (L : LInv w) {i : Nat} {t : Token} {r : Request}
    (hr : w.requests[i]? = some (t, r)) {s' : Server} {st : AccountState}
    (hans : w.answerOf r = some (s', .firstPage st))
    (inv' : Inv { w with server := s', requests := w.requests.eraseIdx i,
                         firstLaunches := w.firstLaunches ++ [(t, st)] }) :
    LInv { w with server := s', requests := w.requests.eraseIdx i, firstLaunches := w.firstLaunches ++ [(t, st)] } := by
  have hpos : 1 ≤ st.pts := by
    obtain ⟨shape, _, hreach⟩ := L.inv.shape
    have h1 := (log_chain hreach).bounds.1
    have := answerOf_state_eq hans
    omega
  obtain ⟨hs, _⟩ := answerOf_spec hans
  subst hs
  exact linv_lists L inv' rfl (items_answerBatch hr _ st) rfl (Nat.le_refl _) rfl rfl (fun x hx => hx)
    (fun c hc t ev fp hm after h s'' hs'' => (L.core c hc).appliedLe t ev fp hm after h s'' hs'') (fun t a hm => .inl hm)
    (fun P h => .inl h)
    (fun P h => firstSrc_lists h rfl (fun t st hm => .inl hm) (fun t b st hm => hm) (fun t' st' hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · simp only [Prod.mk.injEq] at hm; obtain ⟨rfl, rfl⟩ := hm; exact .inr hpos)
      (fun t st tops hm => .inl hm))
    rfl

/-- A request failed (transiently). -/
theorem linv_fail {w : World} (L : LInv w) {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    (inv' : Inv { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t (.failed .transient)] }) :
    LInv { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t (.failed .transient)] } := by
  refine linv_lists L inv' rfl (items_reply hr w.server _) rfl (Nat.le_refl _) rfl rfl (fun x hx => hx) ?_
    (fun t' a' hm => ?_) (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t' P h => by
      rcases mem_append_one h with h | h
      · exact .inl h
      · simp only [Input.answered.injEq] at h; cases h.2) (fun t P h => .inl h) (fun t P tops h => .inl h))
    (fun P h => firstSrc_lists h rfl (fun t' st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · simp only [Input.answered.injEq] at hm; cases hm.2)
      (fun t b st hm => hm) (fun t st hm => .inl hm) (fun t st tops hm => .inl hm)) rfl
  · intro c hc t' ev fp hm after h s'' hs''
    rcases mem_append_one hm with hm | hm
    · exact (L.core c hc).appliedLe t' ev fp hm after h s'' hs''
    · cases hm
  · rcases mem_append_one hm with hm | hm
    · exact .inl hm
    · simp only [Input.answered.injEq] at hm
      obtain ⟨rfl, rfl⟩ := hm
      exact .inr ⟨rfl, fun _ _ _ _ => trivial, fun c hc e he hlt ⟨x, hx, hcov⟩ =>
        ⟨x, hx, entryCovers_addAnswer hcov (fun _ _ _ _ => trivial)⟩⟩

theorem linv_fire {w : World} (L : LInv w) {i : Nat} {t : Token} (ht : w.timers[i]? = some t)
    (inv' : Inv { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] }) :
    LInv { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] } := by
  refine linv_lists L inv' rfl (items_fire ht) rfl (Nat.le_refl _) rfl rfl (fun x hx => hx) ?_ (fun t' a' hm => ?_)
    (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t' P h => by
      rcases mem_append_one h with h | h
      · exact .inl h
      · cases h) (fun t P h => .inl h) (fun t P tops h => .inl h))
    (fun P h => firstSrc_lists h rfl (fun t' st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · cases hm)
      (fun t b st hm => hm) (fun t st hm => .inl hm) (fun t st tops hm => .inl hm)) rfl
  · intro c hc t' ev fp hm after h s'' hs''
    rcases mem_append_one hm with hm | hm
    · exact (L.core c hc).appliedLe t' ev fp hm after h s'' hs''
    · cases hm
  · rcases mem_append_one hm with hm | hm
    · exact .inl hm
    · cases hm

/-- The world after an account reset's answer: its dialogs wait, and the server and the channel world may move (the
channels' delivery marks, the channel dialogs). -/
def answerResetW (w : World) (i : Nat) (x : Token × Nat) (tops : List ResetTop) (s' : Server) (cw : ChannelWorld) :
    World :=
  { w with accountResets := w.accountResets.eraseIdx i, accountResetAnswers := w.accountResetAnswers ++ [(x.1, x.2, tops)],
           server := s', chan := cw }

theorem linv_answerReset {w : World} (L : LInv w) {i : Nat} {x : Token × Nat} (hx : w.accountResets[i]? = some x)
    {s' : Server} (hs : s'.accountLog = w.server.accountLog) (cw : ChannelWorld)
    (inv' : Inv (answerResetW w i x w.resetTops s' cw)) : LInv (answerResetW w i x w.resetTops s' cw) :=
  linv_lists L inv' rfl (items_answerReset hx _) hs (Nat.le_refl _) rfl rfl (fun x hx => hx)
    (fun c hc t ev fp hm after h s' hs' => (L.core c hc).appliedLe t ev fp hm after h s' hs') (fun t a hm => .inl hm)
    (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t P h => .inl h) (fun t P h => .inl (mem_eraseIdx h))
      (fun t P tops h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · simp only [Prod.mk.injEq] at h; obtain ⟨rfl, rfl, rfl⟩ := h; exact .inr (List.mem_of_getElem? hx)))
    (fun P h => .inl h) rfl

/-- A push dropped, the account's or a channel's: it owes a reset, which covers every entry (all at or below the
server's pts, the drop's mark); every answer on its way is to a request sent before it (`freshInbox`). -/
theorem linv_dropped {w w' : World} (L : LInv w) (inv' : Inv w') (hc : w'.core = w.core)
    (he : w'.effects = w.effects) (hr : w'.requests = w.requests) (hi : w'.inbox = w.inbox) (ht : w'.timers = w.timers)
    (hrs : w'.accountResets = w.accountResets) (has : w'.accountResetAnswers = w.accountResetAnswers)
    (hsv : w'.server = w.server) (hst : w'.store = w.store) (ho : w'.owedResets = w.owedResets + 1)
    (hfl : w'.firstLaunches = w.firstLaunches) (hfa : w'.firstLaunchAnswers = w.firstLaunchAnswers)
    (hdt : w'.dropToken = w.coreToken) (hdm : w'.dropMark = w.server.pts) : LInv w' where
  inv := inv'
  ptsPos := by rw [hst]; exact L.ptsPos
  core c h := lcore_congr (L.core c (hc ▸ h)) (by simp only [World.items, he, hr, hi, ht, hrs, has, hfl, hfa]) he hi
    (by simp [hst]) (fun h => by rw [hst] at h; exact h)
  covered e he' _ := by
    obtain ⟨_, _, h⟩ := L.inv.shape
    rw [hsv] at he'
    exact .inr (.inl ⟨by omega, by rw [hdm]; exact ((log_chain h).bounds.2 e he').2⟩)
  noAuthDup t a h := L.noAuthDup t a (hi ▸ h)
  replyPos P h := L.replyPos P (by unfold ReplyPts at h ⊢; rw [hc, he, hi, hrs, has] at h; exact h)
  firstPos P h := L.firstPos P (by unfold FirstSrc at h ⊢; rw [hc, he, hi, hfl, hfa] at h; exact h)
  dropLe := by rw [hdm, hsv]; exact Nat.le_refl _
  dropCovers t a h ht := by
    exfalso
    rw [hi] at h
    rw [hdt] at ht
    cases hcore : w.core with
    | none => rw [(L.inv.app.idle hcore).2.2.1] at h; cases h
    | some c =>
      have := (L.inv.app.inv c hcore).freshInbox _ h t rfl
      simp only [World.coreToken, hcore, Option.map_some, Option.getD_some] at ht
      omega

theorem cls_reset {ρ : Running Unit} (h : ρ.cls = .reset) :
    (∃ P, ρ = .reset ρ.token P) ∨ ∃ b st f, ρ = .firstLaunchCommit ρ.token b st f := by
  cases ρ <;> simp_all [Running.cls, Running.token]

/-- An item of the head's token has the head's kind. -/
theorem item_cls {w : World} {c : State Unit} (lc : LCore w c) {ρ : Running Unit} (hrun : c.running? = some ρ)
    {t : Token} {k : Cls} (h : (t, k) ∈ w.items) : t = ρ.token ∧ k = ρ.cls := by
  obtain ⟨ρ', hρ', heq⟩ := lc.items _ h
  rw [hrun] at hρ'; cases hρ'
  simp only [Prod.mk.injEq] at heq
  exact heq

/-- The world after the reset's write: `S` the store written (the account part's reset and the channels'), and the
channel world may move. -/
def commitResetW (w : World) (i : Nat) (x : Token × Nat × List ResetTop) (S : Store) (cw : ChannelWorld) : World :=
  { w with store := S, accountResetAnswers := w.accountResetAnswers.eraseIdx i, inbox := w.inbox ++ [.resetDone x.1 S.state],
           chan := cw }

/-- The reset's write: the head runs the reset on its poll's entry, which covers every entry above the reply pts the
write installs. -/
theorem linv_commitReset {w : World} (L : LInv w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) {S : Store} (hS : S.state = (w.store.accountResetWrite x.2.2 x.2.1).state)
    (hst : w.store.state.isSome = true)
    (cw : ChannelWorld) (inv' : Inv (commitResetW w i x S cw)) : LInv (commitResetW w i x S cw) := by
  have hmem : x ∈ w.accountResetAnswers := List.mem_of_getElem? hx
  have hitems := items_commitReset hx S S.state
  have hitem : (x.1, Cls.reset) ∈ w.items :=
    mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨x, hmem, rfl⟩)))))))
  obtain ⟨c, hcore⟩ : ∃ c, w.core = some c := by
    cases hc : w.core with
    | none => rw [(L.inv.resets.idle hc).2] at hmem; cases hmem
    | some c => exact ⟨c, rfl⟩
  have lc := L.core c hcore
  obtain ⟨ρ, hrun, hρ⟩ := lc.items _ hitem
  simp only [Prod.mk.injEq] at hρ
  -- the head runs the reset, or a first launch's (both are answered by `resetDone`)
  have hhead : (∃ P0, c.running? = some (.reset x.1 P0)) ∨ ∃ b st f, c.running? = some (.firstLaunchCommit x.1 b st f) := by
    rcases cls_reset hρ.2.symm with ⟨P0, hP0⟩ | ⟨b, st, f, hP0⟩
    · exact .inl ⟨P0, by rw [hrun, hP0, ← hρ.1]⟩
    · exact .inr ⟨b, st, f, by rw [hrun, hP0, ← hρ.1]⟩
  have hP : 1 ≤ x.2.1 := L.replyPos _ (.inr (.inr (.inr (.inr ⟨x.1, x.2.2, by simpa using hmem⟩))))
  have hwrite := accountResetWrite_state hst x.2.2 x.2.1
  have hpos : 1 ≤ S.pts := by
    have hSpts : S.pts = (w.store.accountResetWrite x.2.2 x.2.1).pts := by unfold Store.pts; rw [hS]
    rw [hSpts, hwrite.2]
    split
    · exact L.ptsPos hst
    · exact hP
  have notCommit : ∀ t, (t, Cls.commit) ∉ w.items := by
    intro t h
    have := (item_cls lc hrun h).2
    rw [← hρ.2] at this; cases this
  refine ⟨inv', fun _ => by show 1 ≤ S.pts; exact hpos, ?_, ?_, ?_, ?_, ?_, L.dropLe, ?_⟩
  · intro c' h
    have h' : w.core = some c' := h
    rw [hcore] at h'; cases h'
    refine ⟨lc.valid, lc.started, fun y hy => lc.items y ((hitems y).mp hy),
      fun ρ' hρ' => (hitems _).mpr (lc.pending ρ' hρ'), lc.barriers, ?_, ?_, ?_, ?_, lc.storedPoll, ?_, lc.storedQueued,
      fun h => ?_⟩
    rotate_right
    · exfalso
      have h' : S.state = none := h
      have := hwrite.1
      rw [hS] at h'; rw [h'] at this; cases this
    · intro p _ hn
      rcases hhead with ⟨P0, h0⟩ | ⟨b, st, f, h0⟩
      · exact absurd h0 (hn x.1 P0).2.1
      · exact absurd h0 ((hn x.1 0).2.2 b st f)
    · intro t b l f h
      rcases h with h | h <;> rw [hrun] at h <;> cases h <;> cases hρ.2
    · intro t p hm
      exact absurd (mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, (show Effect.commit t p ∈ w.effects from hm), rfl⟩)))
        (notCommit t)
    · intro t f hm
      exact absurd (mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, (show Effect.replayPrebuilt t f ∈ w.effects from hm),
        rfl⟩))) (notCommit t)
    · intro t ev fp hm after h
      rw [hrun] at h; cases h; cases hρ.2
  · intro e he hlt
    obtain ⟨y, rest, hq, hy⟩ : ∃ y rest, c.queue = y :: rest ∧ y.running = some ρ := by
      unfold State.running? at hrun
      cases hq : c.queue with
      | nil => rw [hq] at hrun; cases hrun
      | cons y rest => rw [hq] at hrun; exact ⟨y, rest, rfl, by simpa using hrun⟩
    have hvalid := lc.valid y (by rw [hq]; exact List.mem_cons_self ..)
    refine .inr (.inr (.inr ⟨c, hcore, y, by rw [hq]; exact List.mem_cons_self .., ?_⟩))
    obtain ⟨op, r⟩ := y
    simp only at hy; subst hy
    rcases cls_reset hρ.2.symm with ⟨P0, hP0⟩ | ⟨b, st, f, hP0⟩ <;> rw [hP0] at hvalid ⊢ <;>
      cases op <;> simp [Entry.valid] at hvalid <;> simp [EntryCovers]
  · intro t a hm
    rcases mem_append_one hm with hm | hm
    · exact L.noAuthDup t a hm
    · cases hm
  · intro P h
    rcases replyPts_lists (w := w) P h rfl (fun t P h => h) (fun t P h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · cases h) (fun t P h => .inl h) (fun t P tops h => .inl (mem_eraseIdx h)) with h | h
    · exact L.replyPos P h
    · exact h
  · intro P h
    rcases firstSrc_lists (w := w) h rfl (fun t st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · cases hm) (fun t b st hm => hm) (fun t st hm => .inl hm) (fun t st tops hm => .inl hm) with h | h
    · exact L.firstPos P h
    · exact h
  · -- the head runs the reset: no request's answer is on its way
    intro t a hm
    rcases mem_append_one hm with hm | hm
    · have := (item_cls lc hrun (mem_items.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨_, hm, rfl⟩)))))).2
      rw [← hρ.2] at this; cases this
    · cases hm

/-! ### The first launch's moves (M8a) -/

set_option maxHeartbeats 2000000 in
theorem items_answerFirstPages {w : World} {i : Nat} {x : Token × AccountState} (hx : w.firstLaunches[i]? = some x)
    (ps : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop))) (s' : Server) :
    ∀ y, y ∈ ({ w with firstLaunches := w.firstLaunches.eraseIdx i, batchPages := ps,
                       inbox := w.inbox ++ [.answered x.1 (.firstPage x.2)], server := s' } : World).items ↔
      y ∈ w.items := by
  intro y
  have hR := mem_map_erase hx (fun r => (r.1, Cls.req)) y
  rw [mem_items, mem_items, hR]
  simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append, Input.item?,
    List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

set_option maxHeartbeats 2000000 in
theorem items_commitFirstLaunch {w : World} {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) (store : Store) (stored : Option AccountState) :
    ∀ y, y ∈ ({ w with store := store, firstLaunchAnswers := w.firstLaunchAnswers.eraseIdx i,
                       inbox := w.inbox ++ [Input.resetDone x.1 stored] } : World).items ↔ y ∈ w.items := by
  intro y
  have hR := mem_map_erase hx (fun r => (r.1, Cls.reset)) y
  rw [mem_items, mem_items, hR]
  simp only [List.filterMap_append, List.filterMap_cons, List.filterMap_nil, List.mem_append, Input.item?,
    List.mem_cons, List.not_mem_nil, or_false]
  constructor <;> intro h <;> simp only [or_comm, or_left_comm, or_assoc, eq_comm] at h ⊢ <;> exact h

/-- The world after a batch's pages (M8b): held with its answer, which goes in; the server may mark deliveries. -/
def answerFirstW (w : World) (i : Nat) (x : Token × AccountState)
    (ps : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop))) (s' : Server) : World :=
  { w with firstLaunches := w.firstLaunches.eraseIdx i, batchPages := ps,
           inbox := w.inbox ++ [.answered x.1 (.firstPage x.2)], server := s' }

theorem linv_answerFirstPages {w : World} (L : LInv w) {i : Nat} {x : Token × AccountState}
    (hx : w.firstLaunches[i]? = some x) (ps : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop)))
    {s' : Server} (hs : s'.accountLog = w.server.accountLog)
    (inv' : Inv (answerFirstW w i x ps s')) : LInv (answerFirstW w i x ps s') :=
  linv_lists L inv' rfl (items_answerFirstPages hx ps s') hs (Nat.le_refl _) rfl rfl (fun x hx => hx)
    (fun c hc t ev fp hm after h s' hs' => by
      rcases mem_append_one hm with hm | hm
      · exact (L.core c hc).appliedLe t ev fp hm after h s' hs'
      · cases hm)
    (fun t a hm => by
      rcases mem_append_one hm with hm | hm
      · exact .inl hm
      · simp only [Input.answered.injEq] at hm
        obtain ⟨rfl, rfl⟩ := hm
        exact .inr ⟨rfl, fun _ _ _ _ => trivial, fun c hc e he hlt ⟨y, hy, hcov⟩ =>
          ⟨y, hy, entryCovers_addAnswer hcov (fun _ _ _ _ => trivial)⟩⟩)
    (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t' P h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · simp only [Input.answered.injEq] at h; cases h.2) (fun t P h => .inl h) (fun t P tops h => .inl h))
    (fun P h => firstSrc_lists h rfl (fun t st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · simp only [Input.answered.injEq, Answer.firstPage.injEq] at hm
          obtain ⟨rfl, rfl⟩ := hm
          exact .inr (.inl (List.mem_of_getElem? hx)))
      (fun t b st hm => hm) (fun t st hm => .inl (mem_eraseIdx hm)) (fun t st tops hm => .inl hm))
    rfl

/-- The world after a first launch's reset is taken: `S` the store (the write, or the store as it was when another
writer stored a state first), and the channel world may move. -/
def commitFirstW (w : World) (i : Nat) (x : Token × AccountState × List ResetTop) (S : Store) (cw : ChannelWorld) :
    World :=
  { w with store := S, firstLaunchAnswers := w.firstLaunchAnswers.eraseIdx i, inbox := w.inbox ++ [.resetDone x.1 S.state],
           chan := cw }

/-- A first launch's reset taken, written or not: the head runs it on its poll's entry, which covers every entry. -/
theorem linv_commitFirstW {w : World} (L : LInv w) {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) {S : Store} (hpts : w.store.pts ≤ S.pts)
    (hpos : S.state.isSome = true → 1 ≤ S.pts) (hnone : S.state = none → w.store.state = none) (cw : ChannelWorld)
    (inv' : Inv (commitFirstW w i x S cw)) : LInv (commitFirstW w i x S cw) :=
  linv_lists' L inv' rfl (items_commitFirstLaunch hx S S.state) rfl hpts rfl rfl (fun x hx => hx)
    (fun c hc t ev fp hm after h s' hs' => by
      rcases mem_append_one hm with hm | hm
      · exact Nat.le_trans ((L.core c hc).appliedLe t ev fp hm after h s' hs') hpts
      · cases hm)
    (fun t a hm => by
      rcases mem_append_one hm with hm | hm
      · exact .inl hm
      · cases hm)
    (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t P h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · cases h) (fun t P h => .inl h) (fun t P tops h => .inl h))
    (fun P h => firstSrc_lists h rfl (fun t st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · cases hm) (fun t b st hm => hm) (fun t st hm => .inl hm) (fun t st tops hm => .inl (mem_eraseIdx hm)))
    hpos hnone

/-- The first launch's write into a store without a state: getState's state, at pts 1 at least. -/
theorem linv_commitFirstLaunch {w : World} (L : LInv w) {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) (hn : w.store.state = none) {S : Store} (hS : S.state = some x.2.1)
    (hSp : S.pts = x.2.1.pts) (cw : ChannelWorld) (inv' : Inv (commitFirstW w i x S cw)) :
    LInv (commitFirstW w i x S cw) :=
  linv_commitFirstW L hx (by rw [pts_of_none hn]; exact Nat.zero_le _)
    (fun _ => by
      rw [hSp]
      exact L.firstPos _ ⟨x.1, x.2.1, rfl, .inr (.inr (.inr (.inl ⟨x.2.2, List.mem_of_getElem? hx⟩)))⟩)
    (fun h => by rw [hS] at h; cases h) cw inv'

/-- A first launch's reset that finds a state stored writes nothing. -/
theorem linv_commitFirstLaunchSkip {w : World} (L : LInv w) {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) (cw : ChannelWorld) (inv' : Inv (commitFirstW w i x w.store cw)) :
    LInv (commitFirstW w i x w.store cw) :=
  linv_commitFirstW L hx (Nat.le_refl _) L.ptsPos id cw inv'

/-- An account reset over a store without a state writes nothing (`requiresInnerState`, M8a). -/
theorem linv_commitResetSkip {w : World} (L : LInv w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (cw : ChannelWorld) (inv' : Inv (commitResetW w i x w.store cw)) :
    LInv (commitResetW w i x w.store cw) :=
  linv_lists L inv' rfl (items_commitReset hx w.store w.store.state) rfl (Nat.le_refl _) rfl rfl (fun x hx => hx)
    (fun c hc t ev fp hm after h s' hs' => by
      rcases mem_append_one hm with hm | hm
      · exact (L.core c hc).appliedLe t ev fp hm after h s' hs'
      · cases hm)
    (fun t a hm => by
      rcases mem_append_one hm with hm | hm
      · exact .inl hm
      · cases hm)
    (fun P h => replyPts_lists P h rfl (fun t P h => h) (fun t P h => by
        rcases mem_append_one h with h | h
        · exact .inl h
        · cases h) (fun t P h => .inl h) (fun t P tops h => .inl (mem_eraseIdx h)))
    (fun P h => firstSrc_lists h rfl (fun t st hm => by
        rcases mem_append_one hm with hm | hm
        · exact .inl hm
        · cases hm) (fun t b st hm => hm) (fun t st hm => .inl hm) (fun t st tops hm => .inl hm))
    rfl

/-! ### The extension's moves -/

/-- The extension's move: the app's core and its items as they were, the server too, the stored pts no lower. -/
theorem linv_ext {w w' : World} (L : LInv w) (inv' : Inv w') (hc : w'.core = w.core)
    (he : w'.effects = w.effects) (hr : w'.requests = w.requests) (hi : w'.inbox = w.inbox) (ht : w'.timers = w.timers)
    (hrs : w'.accountResets = w.accountResets) (has : w'.accountResetAnswers = w.accountResetAnswers)
    (hs : w'.server.accountLog = w.server.accountLog) (hpts : w.store.pts ≤ w'.store.pts) (hp : w'.pushes = w.pushes)
    (ho : w'.owedResets = w.owedResets) (hfl : w'.firstLaunches = w.firstLaunches)
    (hfa : w'.firstLaunchAnswers = w.firstLaunchAnswers)
    (hS : w'.store.state.isSome = w.store.state.isSome) (hdt : w'.dropToken = w.dropToken := by rfl)
    (hdm : w'.dropMark = w.dropMark := by rfl) : LInv w' :=
  linv_appSame L inv' hc he hr hi ht hrs has hs hpts (fun p h => hp ▸ h) (by rw [ho]; exact Nat.le_refl _) hfl hfa hS
    hdt hdm

end Proofs

import Proofs.Counters.Live

/-!
The counters' liveness invariant in the world (unread counters plan 4, Task 4), the Props of `CounterWorld.liveOnB`:
while the machine runs (`CtLInv`),

- `CtFlight`: the machine's own clauses (`State.Ok`); every operation's item on its way and once (`opToks`, `CtEv`): at
  its request its send, its request out, or its answer in the inbox, an answer with the record its commit will look up;
  committing, its commit (naming its record) or its `committed` input; the records each fitting the request of the
  operation that will look it up (`recs`, `contents`); every awaited timer on its way; no cancel; the inbox's inputs
  as the world gives them (transient failures, commits that end no key);
- `CtScreen`: the machine's screen the world's; every shown key confirmed, fed by the host, or covered; and a
  confirmation's keys at its `committed` input asked again, confirmed, fed, or asked other than by it.

When no machine runs, nothing of one is in flight (`CounterWorld.Idle`). `ctLInv_always`: every reachable world has it.
-/

namespace Model

open SyncCore SyncCore.Counters

/-! ### Lists -/

theorem split_at {α : Type} {l : List α} {i : Nat} {a : α} (h : l[i]? = some a) :
    ∃ l1 l2, l = l1 ++ a :: l2 ∧ l.eraseIdx i = l1 ++ l2 := by
  induction l generalizing i with
  | nil => simp at h
  | cons b l ih =>
    cases i with
    | zero =>
      simp only [List.getElem?_cons_zero, Option.some.injEq] at h
      subst h
      exact ⟨[], l, rfl, rfl⟩
    | succ i =>
      simp only [List.getElem?_cons_succ] at h
      obtain ⟨l1, l2, h1, h2⟩ := ih h
      exact ⟨b :: l1, l2, by rw [h1]; rfl, by rw [List.eraseIdx_cons_succ, h2]; rfl⟩

/-- Two members of a list with the same image under a map whose images are distinct are one. -/
theorem ct_eq_of_nodup_filterMap {α β : Type} {f : α → Option β} :
    ∀ {l : List α}, (l.filterMap f).Nodup → ∀ {x y : α} {b : β}, x ∈ l → y ∈ l → f x = some b → f y = some b → x = y
  | [], _, _, _, _, hx, _, _, _ => by cases hx
  | a :: l, hn, x, y, b, hx, hy, hfx, hfy => by
    rw [List.filterMap_cons] at hn
    rcases List.mem_cons.mp hx with rfl | hx' <;> rcases List.mem_cons.mp hy with rfl | hy'
    · rfl
    · rw [hfx] at hn
      exact absurd (List.mem_filterMap.mpr ⟨y, hy', hfy⟩) (List.nodup_cons.mp hn).1
    · rw [hfy] at hn
      exact absurd (List.mem_filterMap.mpr ⟨x, hx', hfx⟩) (List.nodup_cons.mp hn).1
    · cases hfa : f a with
      | none => rw [hfa] at hn; exact ct_eq_of_nodup_filterMap hn hx' hy' hfx hfy
      | some c => rw [hfa] at hn; exact ct_eq_of_nodup_filterMap (List.nodup_cons.mp hn).2 hx' hy' hfx hfy

/-! ### Items in flight -/

/-- The token of an operation's item among the effects: its send or its commit. -/
def effOpTok : Effect Token → Option Token
  | .send t _ | .commit t _ => some t
  | _ => none

/-- The token of an operation's item in the inbox: its answer or its commit's end. -/
def inOpTok : Input Token → Option Token
  | .answered t _ | .committed t _ => some t
  | _ => none

/-- The answer record a commit to perform looks up. -/
def effContent : Effect Token → Option Token
  | .commit _ (.confirmed _ c) | .commit _ (.filled _ _ _ c) | .commit _ (.read _ _ c) => some c
  | _ => none

@[simp] theorem effOpTok_send (t : Token) (r : Request) : effOpTok (.send t r) = some t := rfl
@[simp] theorem effOpTok_commit (t : Token) (p : Plan Token) : effOpTok (.commit t p) = some t := rfl
@[simp] theorem effOpTok_startTimer (t : Token) (ms : Nat) : effOpTok (.startTimer t ms) = none := rfl
@[simp] theorem effOpTok_cancel (t : Token) : effOpTok (.cancel t) = none := rfl
@[simp] theorem inOpTok_answered (t : Token) (a : Answer Token) : inOpTok (.answered t a) = some t := rfl
@[simp] theorem inOpTok_committed (t : Token) (r : CommitResult) : inOpTok (.committed t r) = some t := rfl
@[simp] theorem inOpTok_timerFired (t : Token) : inOpTok (.timerFired t) = none := rfl
@[simp] theorem inOpTok_visible (keys : List Key) : inOpTok (.visible keys) = none := rfl
@[simp] theorem inOpTok_stats (k : Key) (b : Bool) : inOpTok (.stats k b) = none := rfl
@[simp] theorem inOpTok_jump (k : Key) (lo hi : Nat) : inOpTok (.jump k lo hi) = none := rfl
@[simp] theorem inOpTok_readAll (k : Key) (v : Nat) : inOpTok (.readAll k v) = none := rfl
@[simp] theorem effContent_send (t : Token) (r : Request) : effContent (.send t r) = none := rfl
@[simp] theorem effContent_startTimer (t : Token) (ms : Nat) : effContent (.startTimer t ms) = none := rfl
@[simp] theorem effContent_cancel (t : Token) : effContent (.cancel t) = none := rfl
@[simp] theorem effContent_rejected (t : Token) (r : Request) (e : RequestError) :
    effContent (.commit t (.rejected r e)) = none := rfl
@[simp] theorem effContent_plan (t c : Token) (r : Request) : effContent (.commit t (r.plan c)) = some c := by
  cases r <;> rfl

namespace CounterWorld

/-- Every operation's item in flight, by its token: sends and commits to perform, requests out, answers and commits'
ends in the inbox. -/
def opToks (w : CounterWorld) : List Token :=
  w.effects.filterMap effOpTok ++ w.requests.map (·.1) ++ w.inbox.filterMap inOpTok

/-- The answer records the commits to perform will look up. -/
def contents (w : CounterWorld) : List Token := w.effects.filterMap effContent

/-- Nothing of a machine in flight, nothing told. -/
def Idle (w : CounterWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.answered = [] ∧ w.inbox = [] ∧ w.timers = [] ∧ w.told = []

end CounterWorld

/-- An input as the world puts it in the inbox: an answer (its content its own token, a failure transient), a commit's
end (ending no key), a timer's firing. -/
def InboxOk : Input Token → Prop
  | .answered t (.answered c) => c = t
  | .answered _ (.failed e) => e.isDefinite = false
  | .committed _ r => ∃ ag, r = .done ag []
  | .timerFired _ => True
  | _ => False

theorem InboxOk.benign {x : Input Token} (h : InboxOk x) : x.benign := by
  cases x with
  | answered t a => cases a <;> simp [Input.benign] at h ⊢; exact h
  | committed t r => exact h
  | _ => trivial

theorem InboxOk.content {x : Input Token} (h : InboxOk x) : ∀ t c, x = .answered t (.answered c) → c = t := by
  intro t c hx; subst hx; exact h

/-- A recorded answer fits a request: a confirmation's rows are its keys'; a fill's answer is its key's (its range the
key's hole at the send, `fillRange`); a read-all's is its key's at its version. -/
def AnsFits : Request → CtAnswer → Prop
  | .confirm keys, a => ∃ rows, a = .confirm rows ∧ rows.map (·.key) = keys
  | .fill k _ _, a => ∃ lo hi page count at' version seen, a = .fill k lo hi page count at' version seen
  | .readAll k v, a => a = .read k v

/-- Operation `o`'s item on its way, and the answer record its commit will find. -/
def CtEv (w : CounterWorld) (o : Op) : Prop :=
  match o.stage with
  | .request =>
    Effect.send o.token o.request ∈ w.effects ∨ (∃ vs, (o.token, o.request, vs) ∈ w.requests) ∨
      (∃ e, Input.answered o.token (.failed e) ∈ w.inbox) ∨
      (Input.answered o.token (.answered o.token) ∈ w.inbox ∧ ∃ a, (o.token, a) ∈ w.answered)
  | .committing =>
    (∃ c, Effect.commit o.token (o.request.plan c) ∈ w.effects ∧ ∃ a, (c, a) ∈ w.answered) ∨
      ∃ r, Input.committed o.token r ∈ w.inbox

/-- Everything in flight belongs to a running operation: a send and a request to one at its request, a commit to one
committing, an answer or a commit's end in the inbox to the one of its token; an answer record to the operation whose
answer waits in the inbox, or to the commit that names it. -/
structure CtOwned (w : CounterWorld) (s : State) : Prop where
  sends : ∀ t r, Effect.send t r ∈ w.effects → ∃ o ∈ s.running, o.token = t ∧ o.stage = .request
  commits : ∀ t p, Effect.commit t p ∈ w.effects → ∃ o ∈ s.running, o.token = t ∧ o.stage = .committing
  requests : ∀ q ∈ w.requests, ∃ o ∈ s.running, o.token = q.1 ∧ o.stage = .request
  inbox : ∀ x ∈ w.inbox, ∀ t, inOpTok x = some t → ∃ o ∈ s.running, o.token = t
  records : ∀ a ∈ w.answered, (∃ o ∈ s.running, o.token = a.1 ∧ o.stage = .request ∧
    Input.answered a.1 (.answered a.1) ∈ w.inbox) ∨ a.1 ∈ w.contents

/-- What is in flight for the machine `s`: its own clauses; every item's token below the next, each operation's item
once and on its way, and every item an operation's; the answer records the commits will look up, each fitting its
operation's request; every awaited timer on its way; no cancel; the inbox's inputs as the world gives them. -/
structure CtFlight (w : CounterWorld) (s : State) : Prop where
  ok : s.Ok
  fresh : (∀ t ∈ w.opToks, t.n < s.nextToken) ∧ (∀ c ∈ w.contents, c.n < s.nextToken) ∧
    ∀ a ∈ w.answered, a.1.n < s.nextToken
  nodup : w.opToks.Nodup
  ev : ∀ o ∈ s.running, CtEv w o
  contents : w.contents.Nodup ∧ (∀ c ∈ w.contents, ∀ o ∈ s.running, o.token ≠ c) ∧ ∀ c ∈ w.contents, c ∉ w.opToks
  recs : ∀ a ∈ w.answered, ∀ o ∈ s.running,
    (o.stage = .request → o.token = a.1 → AnsFits o.request a.2) ∧
    (Effect.commit o.token (o.request.plan a.1) ∈ w.effects → AnsFits o.request a.2)
  timers : ∀ t, s.HasTimer t → w.timerOnWay t = true
  noCancel : ∀ e ∈ w.effects, ∀ t, e ≠ .cancel t
  inbox : ∀ x ∈ w.inbox, InboxOk x
  owned : CtOwned w s

/-- The machine's screen: the world's; every shown key confirmed, fed, or covered; and a confirmation's keys at its
`committed` input asked again, confirmed, fed, or asked other than by it. -/
structure CtScreen (w : CounterWorld) (s : State) : Prop where
  vis : s.visible = w.visible
  cover : ∀ k ∈ w.visible, w.confirmedOf k = true ∨ w.statsEnabled k = true ∨ s.Covers k
  commit : ∀ o ∈ s.running, ∀ keys, o.request = .confirm keys → ∀ again ended,
    Input.committed o.token (.done again ended) ∈ w.inbox → ∀ k ∈ keys, k ∈ w.visible →
      k ∈ again ∨ w.confirmedOf k = true ∨ w.statsEnabled k = true ∨ s.CCov k

/-- The counters' liveness invariant: while the machine runs, its flight and its screen; else nothing in flight. -/
def CtLInv (w : CounterWorld) : Prop :=
  match w.core with
  | some s => CtFlight w s ∧ CtScreen w s
  | none => w.Idle

/-- The plan's name for the clauses while the machine runs: the flight and the screen. -/
def CtLOn (w : CounterWorld) (s : State) : Prop := CtFlight w s ∧ CtScreen w s

theorem CtLInv.on {w : CounterWorld} (h : CtLInv w) : ∀ s, w.core = some s → CtLOn w s := fun s hc => by
  unfold CtLInv at h; rw [hc] at h; exact h

/-! ### Basic facts -/

theorem ct_initial_ok : (Counters.initial : State).Ok := by
  refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩, ?_, ?_⟩ <;> simp [Counters.initial, State.TimersFresh, State.HasTimer,
    State.UnsettledOk,
    State.Apart, State.reAskToks, State.settleToks, State.waitToks, State.arrivalToks, State.Backoff,
    State.backingOff, State.sat, State.nextRequest, State.confirmRequest]

theorem idle_flight {w : CounterWorld} (h : w.Idle) {s : State} (ho : s.Ok) (hr : s.running = [])
    (ht : ∀ t, ¬ s.HasTimer t) : CtFlight w s := by
  obtain ⟨he, hq, ha, hi, htm, _⟩ := h
  refine ⟨ho, ⟨?_, ?_, ?_⟩, ?_, ?_, ⟨?_, ?_, ?_⟩, ?_, ?_, ?_, ?_, ⟨?_, ?_, ?_, ?_, ?_⟩⟩ <;>
    simp_all [CounterWorld.opToks, CounterWorld.contents]

/-! ### Chat changes: what they keep -/

/-- What a change of the chats keeps: everything the machine's part reads but the chats. -/
structure KeepsParts (w w' : CounterWorld) : Prop where
  core : w'.core = w.core
  effects : w'.effects = w.effects
  requests : w'.requests = w.requests
  answered : w'.answered = w.answered
  inbox : w'.inbox = w.inbox
  timers : w'.timers = w.timers
  visible : w'.visible = w.visible
  told : w'.told = w.told

theorem KeepsParts.refl (w : CounterWorld) : KeepsParts w w := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem KeepsParts.trans {w1 w2 w3 : CounterWorld} (h1 : KeepsParts w1 w2) (h2 : KeepsParts w2 w3) :
    KeepsParts w1 w3 :=
  ⟨h2.core.trans h1.core, h2.effects.trans h1.effects, h2.requests.trans h1.requests, h2.answered.trans h1.answered,
    h2.inbox.trans h1.inbox, h2.timers.trans h1.timers, h2.visible.trans h1.visible, h2.told.trans h1.told⟩

theorem keeps_update (w : CounterWorld) (k : Key) (f : CtChat → CtChat) : KeepsParts w (w.update k f) :=
  ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem keeps_changeChat (w : CounterWorld) (k : Key) (f : CtChat → CtChat) : KeepsParts w (w.changeChat k f) :=
  ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem keeps_writePage (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    KeepsParts w (w.writePage k count top tc at') := keeps_changeChat _ _ _

theorem keeps_foldl {α : Type} (f : CounterWorld → α → CounterWorld) (hf : ∀ acc x, KeepsParts acc (f acc x)) :
    ∀ (l : List α) (acc : CounterWorld), KeepsParts acc (l.foldl f acc)
  | [], acc => KeepsParts.refl acc
  | x :: xs, acc => by simp only [List.foldl_cons]; exact (hf acc x).trans (keeps_foldl f hf xs _)

/-- A commit to perform: the record it names goes, its `committed` input joins the inbox (it ends no key). -/
theorem commitAnswer_parts (w : CounterWorld) (t c : Token) :
    (w.commitAnswer t c).core = w.core ∧ (w.commitAnswer t c).effects = w.effects ∧
      (w.commitAnswer t c).requests = w.requests ∧
      (w.commitAnswer t c).answered = w.answered.filter (·.1 != c) ∧
      (∃ ag, (w.commitAnswer t c).inbox = w.inbox ++ [.committed t (.done ag [])]) ∧
      (w.commitAnswer t c).timers = w.timers ∧ (w.commitAnswer t c).visible = w.visible ∧
      (w.commitAnswer t c).told = w.told := by
  have hc : ∀ (w1 : CounterWorld) ag, KeepsParts { w with answered := w.answered.filter (·.1 != c) } w1 →
      (w1.committed t (.done ag [])).core = w.core ∧ (w1.committed t (.done ag [])).effects = w.effects ∧
      (w1.committed t (.done ag [])).requests = w.requests ∧
      (w1.committed t (.done ag [])).answered = w.answered.filter (·.1 != c) ∧
      (∃ ag', (w1.committed t (.done ag [])).inbox = w.inbox ++ [.committed t (.done ag' [])]) ∧
      (w1.committed t (.done ag [])).timers = w.timers ∧ (w1.committed t (.done ag [])).visible = w.visible ∧
      (w1.committed t (.done ag [])).told = w.told := by
    intro w1 ag h
    exact ⟨h.core, h.effects, h.requests, h.answered, ⟨ag, by simp [CounterWorld.committed, h.inbox]⟩, h.timers,
      h.visible, h.told⟩
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · unfold CounterWorld.commitConfirm
    dsimp only
    exact hc _ _ (keeps_foldl _ (fun acc r => by split <;> first | exact KeepsParts.refl _ | exact keeps_writePage ..)
      _ _)
  · unfold CounterWorld.commitFill
    split
    · exact hc _ _ (KeepsParts.refl _)
    · split
      · exact hc _ _ (KeepsParts.refl _)
      · exact hc _ _ (keeps_changeChat _ _ _)
  · unfold CounterWorld.commitRead
    split
    · exact hc _ _ (KeepsParts.refl _)
    · exact hc _ _ (keeps_changeChat _ _ _)
  · exact hc _ _ (KeepsParts.refl _)

/-! ### The flight clauses under the world's moves -/

theorem CtFlight.of_eq {w w' : CounterWorld} {s : State} (h : CtFlight w s) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (ha : w'.answered = w.answered) (hi : w'.inbox = w.inbox)
    (ht : w'.timers = w.timers) : CtFlight w' s := by
  have hop : w'.opToks = w.opToks := by simp only [CounterWorld.opToks, he, hr, hi]
  have hco : w'.contents = w.contents := by simp only [CounterWorld.contents, he]
  have hev : ∀ o, CtEv w o → CtEv w' o := fun o h => by
    unfold CtEv at h ⊢; rw [he, hr, ha, hi]; exact h
  have htw : ∀ t, w.timerOnWay t = true → w'.timerOnWay t = true := fun t h => by
    unfold CounterWorld.timerOnWay at h ⊢; rw [he, ht, hi]; exact h
  have hown : CtOwned w' s := by
    obtain ⟨h1, h2, h3, h4, h5⟩ := h.owned
    exact ⟨by rw [he]; exact h1, by rw [he]; exact h2, by rw [hr]; exact h3, by rw [hi]; exact h4,
      by rw [ha, hi, hco]; exact h5⟩
  exact ⟨h.ok, by rw [hop, hco, ha]; exact h.fresh, by rw [hop]; exact h.nodup, fun o ho => hev o (h.ev o ho),
    by rw [hco, hop]; exact h.contents, by rw [ha, he]; exact h.recs, fun t ht' => htw t (h.timers t ht'),
    by rw [he]; exact h.noCancel, by rw [hi]; exact h.inbox, hown⟩

theorem CtFlight.of_keeps {w w' : CounterWorld} {s : State} (h : CtFlight w s) (hk : KeepsParts w w') : CtFlight w' s :=
  h.of_eq hk.effects hk.requests hk.answered hk.inbox hk.timers

theorem perm_of_count {l l' : List Token} (h : ∀ a, l.count a = l'.count a) : l.Perm l' := List.perm_iff_count.mpr h

theorem mem_split {α : Type} {l1 l2 : List α} {e y : α} (h : y ∈ l1 ++ e :: l2) : y = e ∨ y ∈ l1 ++ l2 := by
  simp only [List.mem_append, List.mem_cons] at h ⊢
  rcases h with h | h | h
  · exact Or.inr (Or.inl h)
  · exact Or.inl h
  · exact Or.inr (Or.inr h)

theorem mem_split_of {α : Type} {l1 l2 : List α} {e y : α} (h : y ∈ l1 ++ l2) : y ∈ l1 ++ e :: l2 := by
  simp only [List.mem_append, List.mem_cons] at h ⊢
  rcases h with h | h
  · exact Or.inl h
  · exact Or.inr (Or.inr h)

theorem timerOnWay_iff (w : CounterWorld) (t : Token) : w.timerOnWay t = true ↔
    (∃ ms, Effect.startTimer t ms ∈ w.effects) ∨ t ∈ w.timers ∨ Input.timerFired t ∈ w.inbox := by
  unfold CounterWorld.timerOnWay
  simp only [Bool.or_eq_true, List.any_eq_true, List.contains_iff_mem]
  constructor
  · rintro ((⟨e, he, h⟩ | h) | ⟨x, hx, h⟩)
    · cases e <;> simp at h
      subst h; exact Or.inl ⟨_, he⟩
    · exact Or.inr (Or.inl h)
    · cases x <;> simp at h
      subst h; exact Or.inr (Or.inr hx)
  · rintro (⟨ms, h⟩ | h | h)
    · exact Or.inl (Or.inl ⟨_, h, by simp⟩)
    · exact Or.inl (Or.inr h)
    · exact Or.inr ⟨_, h, by simp⟩

/-- A send performed: its request goes out. -/
theorem flight_send {w : CounterWorld} {s : State} (h : CtFlight w s) {l1 l2 : List (Effect Token)} {t : Token}
    {r : Request} (he : w.effects = l1 ++ .send t r :: l2) : CtFlight ({ w with effects := l1 ++ l2 }.sent t r) s := by
  have hop : ({ w with effects := l1 ++ l2 }.sent t r).opToks.Perm w.opToks := by
    apply perm_of_count
    intro a
    simp [CounterWorld.opToks, CounterWorld.sent, he, List.count_append, List.count_cons]
    omega
  have hco : ({ w with effects := l1 ++ l2 }.sent t r).contents = w.contents := by
    simp [CounterWorld.contents, CounterWorld.sent, he, List.filterMap_cons]
  refine ⟨h.ok, ⟨fun x hx => h.fresh.1 x (hop.mem_iff.mp hx), by rw [hco]; exact h.fresh.2.1,
    fun a ha => h.fresh.2.2 a ha⟩, hop.nodup_iff.mpr h.nodup, ?_, ⟨by rw [hco]; exact h.contents.1,
    by rw [hco]; exact h.contents.2.1, fun c hc hm => h.contents.2.2 c (by rw [← hco]; exact hc) (hop.mem_iff.mp hm)⟩,
    ?_, ?_, ?_, h.inbox, ?_⟩
  · intro o ho
    have hv := h.ev o ho
    unfold CtEv at hv ⊢
    simp only [CounterWorld.sent] at hv ⊢
    rw [he] at hv
    cases hst : o.stage <;> simp only [hst] at hv ⊢
    · rcases hv with hv | hv | hv | hv
      · rcases mem_split hv with hv | hv
        · injection hv with h1 h2
          exact Or.inr (Or.inl ⟨_, List.mem_append_right _ (by rw [h1, h2]; exact List.mem_singleton_self _)⟩)
        · exact Or.inl hv
      · obtain ⟨vs, hvs⟩ := hv; exact Or.inr (Or.inl ⟨vs, List.mem_append_left _ hvs⟩)
      · exact Or.inr (Or.inr (Or.inl hv))
      · exact Or.inr (Or.inr (Or.inr hv))
    · rcases hv with ⟨c, hc, ha⟩ | hv
      · rcases mem_split hc with hc | hc
        · cases hc
        · exact Or.inl ⟨c, hc, ha⟩
      · exact Or.inr hv
  · intro a ha o ho
    refine ⟨(h.recs a ha o ho).1, fun hc => (h.recs a ha o ho).2 ?_⟩
    rw [he]; exact mem_split_of hc
  · intro t' ht'
    have := (timerOnWay_iff w t').mp (h.timers t' ht')
    refine (timerOnWay_iff _ t').mpr ?_
    rw [he] at this
    rcases this with ⟨ms, hm⟩ | hm | hm
    · rcases mem_split hm with hm | hm
      · cases hm
      · exact Or.inl ⟨ms, hm⟩
    · exact Or.inr (Or.inl hm)
    · exact Or.inr (Or.inr hm)
  · intro e' he' t' heq
    exact h.noCancel e' (by rw [he]; exact mem_split_of he') t' heq
  · obtain ⟨o1, o2, o3, o4, o5⟩ := h.owned
    have hsend := o1 t r (by rw [he]; simp)
    refine ⟨fun t' r' hm => o1 t' r' (by rw [he]; exact mem_split_of hm),
      fun t' p hm => o2 t' p (by rw [he]; exact mem_split_of hm), ?_, o4, fun a ha => ?_⟩
    · intro q hq
      simp only [CounterWorld.sent, List.mem_append, List.mem_singleton] at hq
      rcases hq with hq | rfl
      · exact o3 q hq
      · exact hsend
    · rcases o5 a ha with h5 | h5
      · exact Or.inl h5
      · right; rw [hco]; exact h5

/-- A timer started. -/
theorem flight_startTimer {w : CounterWorld} {s : State} (h : CtFlight w s) {l1 l2 : List (Effect Token)} {t : Token}
    {ms : Nat} (he : w.effects = l1 ++ .startTimer t ms :: l2) :
    CtFlight ({ w with effects := l1 ++ l2, timers := w.timers ++ [t] }) s := by
  have hop : ({ w with effects := l1 ++ l2, timers := w.timers ++ [t] } : CounterWorld).opToks = w.opToks := by
    simp [CounterWorld.opToks, he, List.filterMap_cons]
  have hco : ({ w with effects := l1 ++ l2, timers := w.timers ++ [t] } : CounterWorld).contents = w.contents := by
    simp [CounterWorld.contents, he, List.filterMap_cons]
  refine ⟨h.ok, by rw [hop, hco]; exact h.fresh, by rw [hop]; exact h.nodup, ?_, by rw [hco, hop]; exact h.contents,
    ?_, ?_, ?_, h.inbox, ?_⟩
  · intro o ho
    have hv := h.ev o ho
    unfold CtEv at hv ⊢
    rw [he] at hv
    cases hst : o.stage <;> simp only [hst] at hv ⊢
    · rcases hv with hv | hv
      · rcases mem_split hv with hv | hv
        · cases hv
        · exact Or.inl hv
      · exact Or.inr hv
    · rcases hv with ⟨c, hc, ha⟩ | hv
      · rcases mem_split hc with hc | hc
        · cases hc
        · exact Or.inl ⟨c, hc, ha⟩
      · exact Or.inr hv
  · intro a ha o ho
    refine ⟨(h.recs a ha o ho).1, fun hc => (h.recs a ha o ho).2 ?_⟩
    rw [he]; exact mem_split_of hc
  · intro t' ht'
    have := (timerOnWay_iff w t').mp (h.timers t' ht')
    refine (timerOnWay_iff _ t').mpr ?_
    rw [he] at this
    rcases this with ⟨ms', hm⟩ | hm | hm
    · rcases mem_split hm with hm | hm
      · injection hm with h1; subst h1
        exact Or.inr (Or.inl (List.mem_append_right _ (List.mem_singleton_self _)))
      · exact Or.inl ⟨ms', hm⟩
    · exact Or.inr (Or.inl (List.mem_append_left _ hm))
    · exact Or.inr (Or.inr hm)
  · intro e' he' t' heq
    exact h.noCancel e' (by rw [he]; exact mem_split_of he') t' heq
  · obtain ⟨o1, o2, o3, o4, o5⟩ := h.owned
    refine ⟨fun t' r' hm => o1 t' r' (by rw [he]; exact mem_split_of hm),
      fun t' p hm => o2 t' p (by rw [he]; exact mem_split_of hm), o3, o4, fun a ha => ?_⟩
    rcases o5 a ha with h5 | h5
    · exact Or.inl h5
    · right; rw [hco]; exact h5

theorem opToks_parts {w : CounterWorld} (h : w.opToks.Nodup) :
    (w.effects.filterMap effOpTok).Nodup ∧ (w.requests.map (·.1)).Nodup ∧ (w.inbox.filterMap inOpTok).Nodup ∧
      (∀ t ∈ w.effects.filterMap effOpTok, t ∉ w.requests.map (·.1)) ∧
      (∀ t ∈ w.effects.filterMap effOpTok, t ∉ w.inbox.filterMap inOpTok) ∧
      (∀ t ∈ w.requests.map (·.1), t ∉ w.inbox.filterMap inOpTok) := by
  unfold CounterWorld.opToks at h
  obtain ⟨h12, h3, hd⟩ := List.nodup_append.mp h
  obtain ⟨h1, h2, hd12⟩ := List.nodup_append.mp h12
  exact ⟨h1, h2, h3, fun t ht ht' => hd12 t ht t ht' rfl,
    fun t ht ht' => hd t (List.mem_append_left _ ht) t ht' rfl,
    fun t ht ht' => hd t (List.mem_append_right _ ht) t ht' rfl⟩

theorem not_mem_of_nodup_middle {α : Type} {A B : List α} {x : α} (h : (A ++ x :: B).Nodup) : x ∉ A ++ B :=
  (List.nodup_cons.mp (List.perm_middle.nodup_iff.mp h)).1

theorem contents_parts {w : CounterWorld} {l1 l2 : List (Effect Token)} {e : Effect Token}
    (he : w.effects = l1 ++ e :: l2) :
    w.contents = l1.filterMap effContent ++ (effContent e).toList ++ l2.filterMap effContent := by
  simp only [CounterWorld.contents, he, List.filterMap_append, List.filterMap_cons]
  cases effContent e <;> simp

/-- A commit performed: its `committed` input joins the inbox, the record it names may go. -/
theorem flight_commit {w W : CounterWorld} {s : State} (h : CtFlight w s) {l1 l2 : List (Effect Token)} {t : Token}
    {p : Plan Token} (he : w.effects = l1 ++ .commit t p :: l2) (hWe : W.effects = l1 ++ l2)
    (hWr : W.requests = w.requests) (hWa : ∀ a ∈ W.answered, a ∈ w.answered)
    (hWa' : ∀ a ∈ w.answered, effContent (.commit t p) ≠ some a.1 → a ∈ W.answered)
    (hWa2 : ∀ a ∈ W.answered, effContent (.commit t p) ≠ some a.1) (ag : List Key)
    (hWi : W.inbox = w.inbox ++ [.committed t (.done ag [])]) (hWt : W.timers = w.timers) : CtFlight W s := by
  have hop : W.opToks.Perm w.opToks := by
    apply perm_of_count
    intro a
    simp [CounterWorld.opToks, he, hWe, hWr, hWi, List.filterMap_cons, List.count_append, List.count_cons]
    omega
  have hcw := contents_parts he
  have hco : W.contents = l1.filterMap effContent ++ l2.filterMap effContent := by
    simp [CounterWorld.contents, hWe]
  have hcsub : ∀ c ∈ W.contents, c ∈ w.contents := fun c hc => by
    rw [hco] at hc; rw [hcw]
    rcases List.mem_append.mp hc with hc | hc
    · exact List.mem_append_left _ (List.mem_append_left _ hc)
    · exact List.mem_append_right _ hc
  -- a content of the commit performed is no other commit's
  have honly : ∀ c, effContent (.commit t p) = some c → c ∉ l1.filterMap effContent ++ l2.filterMap effContent := by
    intro c hc
    have hn := h.contents.1
    rw [hcw, hc] at hn
    simp only [Option.toList_some, List.append_assoc, List.singleton_append] at hn
    exact not_mem_of_nodup_middle hn
  refine ⟨h.ok, ⟨fun x hx => h.fresh.1 x (hop.mem_iff.mp hx), fun c hc => h.fresh.2.1 c (hcsub c hc),
    fun a ha => h.fresh.2.2 a (hWa a ha)⟩, hop.nodup_iff.mpr h.nodup, ?_, ⟨?_, fun c hc => h.contents.2.1 c (hcsub c hc),
    fun c hc hm => h.contents.2.2 c (hcsub c hc) (hop.mem_iff.mp hm)⟩, ?_, ?_, ?_, ?_, ?_⟩
  · intro o ho
    have hv := h.ev o ho
    unfold CtEv at hv ⊢
    rw [hWe, hWr, hWi]
    rw [he] at hv
    cases hst : o.stage <;> simp only [hst] at hv ⊢
    · rcases hv with hv | hv | ⟨e', hv⟩ | ⟨hv, a, ha⟩
      · rcases mem_split hv with hv | hv
        · cases hv
        · exact Or.inl hv
      · exact Or.inr (Or.inl hv)
      · exact Or.inr (Or.inr (Or.inl ⟨e', List.mem_append_left _ hv⟩))
      · refine Or.inr (Or.inr (Or.inr ⟨List.mem_append_left _ hv, a, hWa' _ ha fun hc => ?_⟩))
        exact h.contents.2.1 o.token (by rw [hcw, hc]; simp) o ho rfl
    · rcases hv with ⟨c, hc, a, ha⟩ | ⟨r, hr⟩
      · rcases mem_split hc with hc | hc
        · injection hc with h1
          exact Or.inr ⟨.done ag [], by rw [h1]; exact List.mem_append_right _ (List.mem_singleton_self _)⟩
        · refine Or.inl ⟨c, hc, a, hWa' _ ha fun hcc => ?_⟩
          have hm : c ∈ l1.filterMap effContent ++ l2.filterMap effContent := by
            rcases List.mem_append.mp hc with hc | hc
            · exact List.mem_append_left _ (List.mem_filterMap.mpr ⟨_, hc, effContent_plan _ _ _⟩)
            · exact List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, hc, effContent_plan _ _ _⟩)
          exact honly c hcc hm
      · exact Or.inr ⟨r, List.mem_append_left _ hr⟩
  · rw [hco]
    have hn := h.contents.1
    rw [hcw] at hn
    exact hn.sublist (List.Sublist.append (List.sublist_append_left _ _) (List.Sublist.refl _))
  · intro a ha o ho
    have ha' := hWa a ha
    refine ⟨(h.recs a ha' o ho).1, fun hc => (h.recs a ha' o ho).2 ?_⟩
    rw [hWe] at hc; rw [he]; exact mem_split_of hc
  · intro t' ht'
    have := (timerOnWay_iff w t').mp (h.timers t' ht')
    refine (timerOnWay_iff _ t').mpr ?_
    rw [hWe, hWt, hWi]
    rw [he] at this
    rcases this with ⟨ms, hm⟩ | hm | hm
    · rcases mem_split hm with hm | hm
      · cases hm
      · exact Or.inl ⟨ms, hm⟩
    · exact Or.inr (Or.inl hm)
    · exact Or.inr (Or.inr (List.mem_append_left _ hm))
  · intro e' he' t' heq
    rw [hWe] at he'
    exact h.noCancel e' (by rw [he]; exact mem_split_of he') t' heq
  · intro x hx
    rw [hWi] at hx
    rcases List.mem_append.mp hx with hx | hx
    · exact h.inbox x hx
    · rw [List.mem_singleton.mp hx]
      exact ⟨ag, rfl⟩
  · obtain ⟨o1, o2, o3, o4, o5⟩ := h.owned
    obtain ⟨oc, hoc, hoct, _⟩ := o2 t p (by rw [he]; simp)
    refine ⟨fun t' r' hm => o1 t' r' (by rw [hWe] at hm; rw [he]; exact mem_split_of hm),
      fun t' p' hm => o2 t' p' (by rw [hWe] at hm; rw [he]; exact mem_split_of hm),
      fun q hq => o3 q (by rw [hWr] at hq; exact hq), ?_, fun a ha => ?_⟩
    · intro x hx t' ht'
      rw [hWi] at hx
      rcases List.mem_append.mp hx with hx | hx
      · exact o4 x hx t' ht'
      · rw [List.mem_singleton.mp hx] at ht'
        simp only [inOpTok_committed, Option.some.injEq] at ht'
        exact ⟨oc, hoc, hoct.trans ht'⟩
    · rcases o5 a (hWa a ha) with ⟨o, ho, h1, h2, h3⟩ | h5
      · exact Or.inl ⟨o, ho, h1, h2, by rw [hWi]; exact List.mem_append_left _ h3⟩
      · right
        rw [hcw] at h5
        rw [hco]
        rcases List.mem_append.mp h5 with h5 | h5
        · rcases List.mem_append.mp h5 with h5 | h5
          · exact List.mem_append_left _ h5
          · exfalso
            apply hWa2 a ha
            cases hcc : effContent (.commit t p) with
            | none => rw [hcc] at h5; cases h5
            | some c => rw [hcc] at h5; simp at h5; rw [h5]
        · exact List.mem_append_right _ h5

theorem flight_perform {w : CounterWorld} {s : State} (h : CtFlight w s) {i : Nat} {e : Effect Token}
    (hi : w.effects[i]? = some e) : CtFlight ({ w with effects := w.effects.eraseIdx i }.performEffect e) s := by
  obtain ⟨l1, l2, he, hei⟩ := split_at hi
  rw [hei]
  have hcom : ∀ t c, CtFlight ({ w with effects := l1 ++ l2 }.commitAnswer t c) s → True := fun _ _ _ => trivial
  clear hcom
  cases e with
  | send t r => exact flight_send h he
  | startTimer t ms => exact flight_startTimer h he
  | cancel t => exact absurd rfl (h.noCancel _ (by rw [he]; simp) t)
  | commit t p =>
    have hca : ∀ c, effContent (.commit t p) = some c →
        CtFlight ({ w with effects := l1 ++ l2 }.commitAnswer t c) s := by
      intro c hc
      obtain ⟨h1, h2, h3, h4, ⟨ag, h5⟩, h6, _, _⟩ := commitAnswer_parts ({ w with effects := l1 ++ l2 }) t c
      refine flight_commit h he h2 h3 (fun a ha => by rw [h4] at ha; exact (List.mem_filter.mp ha).1) ?_
        (fun a ha he' => by
          rw [h4] at ha
          have h7 := (List.mem_filter.mp ha).2
          rw [hc] at he'
          injection he' with he'
          subst he'
          simp at h7) ag h5 h6
      intro a ha hne
      rw [h4]
      refine List.mem_filter.mpr ⟨ha, ?_⟩
      simp only [bne_iff_ne, ne_eq]
      intro heq; exact hne (by rw [hc, heq])
    cases p with
    | rejected r er =>
      exact flight_commit h he rfl rfl (fun a ha => ha) (fun a ha _ => ha) (fun a _ h => by simp at h) [] rfl rfl
    | confirmed keys c => exact hca c rfl
    | filled k lo hi c => exact hca c rfl
    | read k v c => exact hca c rfl

theorem answerRequest_parts (w : CounterWorld) (q : Token × Request × List (Key × Option Nat)) :
    ∃ ans, AnsFits q.2.1 ans ∧ (w.answerRequest q).answered = w.answered ++ [(q.1, ans)] ∧
      (w.answerRequest q).inbox = w.inbox ++ [.answered q.1 (.answered q.1)] ∧
      (w.answerRequest q).effects = w.effects ∧ (w.answerRequest q).requests = w.requests ∧
      (w.answerRequest q).timers = w.timers ∧ (w.answerRequest q).core = w.core ∧
      (w.answerRequest q).visible = w.visible ∧ (w.answerRequest q).told = w.told := by
  obtain ⟨t, r, vs⟩ := q
  cases r with
  | confirm keys =>
    have hk : ((fun x : CtRow => x.key) ∘ w.row vs) = id := by funext k; rfl
    exact ⟨_, ⟨_, rfl, by rw [List.map_map, hk, List.map_id]⟩, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | fill k lo hi => exact ⟨_, ⟨_, _, _, _, _, _, _, rfl⟩, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | readAll k v => exact ⟨_, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- A request answered or failed: its answer joins the inbox, an answer's record the records. -/
theorem flight_answer {w : CounterWorld} {s : State} (h : CtFlight w s)
    {q1 q2 : List (Token × Request × List (Key × Option Nat))} {t : Token} {r : Request} {vs : List (Key × Option Nat)}
    (hq : w.requests = q1 ++ (t, r, vs) :: q2) (a0 : Answer Token) (recs : List (Token × CtAnswer))
    (hrecs : ∀ b ∈ recs, b.1 = t ∧ AnsFits r b.2) (hrec : a0 = .answered t → ∃ b ∈ recs, b.1 = t)
    (hrecs2 : ∀ b ∈ recs, a0 = .answered t) (hok : InboxOk (.answered t a0))
    {W : CounterWorld} (hWe : W.effects = w.effects) (hWr : W.requests = q1 ++ q2)
    (hWa : W.answered = w.answered ++ recs) (hWi : W.inbox = w.inbox ++ [.answered t a0]) (hWt : W.timers = w.timers) :
    CtFlight W s := by
  have hparts := opToks_parts h.nodup
  have htq : t ∈ w.requests.map (·.1) := List.mem_map.mpr ⟨(t, r, vs), by rw [hq]; simp, rfl⟩
  have hop : W.opToks.Perm w.opToks := by
    apply perm_of_count
    intro a
    simp [CounterWorld.opToks, hq, hWe, hWr, hWi, List.count_append, List.count_cons]
    omega
  have hco : W.contents = w.contents := by simp only [CounterWorld.contents, hWe]
  have htop : t ∈ w.opToks := List.mem_append_left _ (List.mem_append_right _ htq)
  -- the operation with token `t` at its request is the request's
  have hown : ∀ o ∈ s.running, o.stage = .request → o.token = t → o.request = r := by
    intro o ho hst htok
    have hv := h.ev o ho
    unfold CtEv at hv
    rw [hst] at hv
    simp only at hv
    rcases hv with hv | ⟨vs', hv⟩ | ⟨e', hv⟩ | ⟨hv, _⟩
    · exact absurd htq (hparts.2.2.2.1 t (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩))
    · have := Model.CounterWorld.eq_of_nodup_map hparts.2.1 hv (by rw [hq]; simp : (t, r, vs) ∈ w.requests)
        (by simp [htok])
      injection this with _ h2; injection h2
    · exact absurd (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩) (hparts.2.2.2.2.2 t htq)
    · exact absurd (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩) (hparts.2.2.2.2.2 t htq)
  refine ⟨h.ok, ⟨fun x hx => h.fresh.1 x (hop.mem_iff.mp hx), by rw [hco]; exact h.fresh.2.1, ?_⟩,
    hop.nodup_iff.mpr h.nodup, ?_, ⟨by rw [hco]; exact h.contents.1, by rw [hco]; exact h.contents.2.1,
    fun c hc hm => h.contents.2.2 c (by rw [← hco]; exact hc) (hop.mem_iff.mp hm)⟩, ?_, ?_, ?_, ?_, ?_⟩
  · intro b hb
    rw [hWa] at hb
    rcases List.mem_append.mp hb with hb | hb
    · exact h.fresh.2.2 b hb
    · rw [(hrecs b hb).1]; exact h.fresh.1 t htop
  · intro o ho
    have hv := h.ev o ho
    unfold CtEv at hv ⊢
    rw [hWe, hWr, hWa, hWi]
    rw [hq] at hv
    cases hst : o.stage <;> simp only [hst] at hv ⊢
    · rcases hv with hv | ⟨vs', hv⟩ | ⟨e', hv⟩ | ⟨hv, b, hb⟩
      · exact Or.inl hv
      · rcases mem_split hv with hv | hv
        · injection hv with h1 h2
          injection h2 with h2 _
          cases a0 with
          | failed e' => exact Or.inr (Or.inr (Or.inl ⟨e', by rw [h1]; simp⟩))
          | answered c =>
            have hc : c = t := hok
            subst hc
            obtain ⟨b, hb, hbt⟩ := hrec rfl
            refine Or.inr (Or.inr (Or.inr ⟨by rw [h1]; simp, b.2, ?_⟩))
            rw [h1, ← hbt]; exact List.mem_append_right _ hb
        · exact Or.inr (Or.inl ⟨vs', hv⟩)
      · exact Or.inr (Or.inr (Or.inl ⟨e', List.mem_append_left _ hv⟩))
      · exact Or.inr (Or.inr (Or.inr ⟨List.mem_append_left _ hv, b, List.mem_append_left _ hb⟩))
    · rcases hv with ⟨c, hc, b, hb⟩ | ⟨r', hr⟩
      · exact Or.inl ⟨c, hc, b, List.mem_append_left _ hb⟩
      · exact Or.inr ⟨r', List.mem_append_left _ hr⟩
  · intro b hb o ho
    rw [hWa] at hb
    rw [hWe]
    rcases List.mem_append.mp hb with hb | hb
    · exact h.recs b hb o ho
    · obtain ⟨hbt, hfit⟩ := hrecs b hb
      refine ⟨fun hst htok => ?_, fun hc => ?_⟩
      · rw [hown o ho hst (htok.trans hbt)]; exact hfit
      · exfalso
        have hcm : b.1 ∈ w.contents := List.mem_filterMap.mpr ⟨_, hc, effContent_plan _ _ _⟩
        exact h.contents.2.2 b.1 hcm (by rw [hbt]; exact htop)
  · intro t' ht'
    have := (timerOnWay_iff w t').mp (h.timers t' ht')
    refine (timerOnWay_iff _ t').mpr ?_
    rw [hWe, hWt, hWi]
    rcases this with hm | hm | hm
    · exact Or.inl hm
    · exact Or.inr (Or.inl hm)
    · exact Or.inr (Or.inr (List.mem_append_left _ hm))
  · rw [hWe]; exact h.noCancel
  · intro x hx
    rw [hWi] at hx
    rcases List.mem_append.mp hx with hx | hx
    · exact h.inbox x hx
    · rw [List.mem_singleton.mp hx]
      exact hok
  · obtain ⟨o1, o2, o3, o4, o5⟩ := h.owned
    obtain ⟨oq, hoq, hoqt, hoqs⟩ := o3 (t, r, vs) (by rw [hq]; simp)
    refine ⟨fun t' r' hm => o1 t' r' (by rw [hWe] at hm; exact hm), fun t' p hm => o2 t' p (by rw [hWe] at hm; exact hm),
      fun q hq' => o3 q (by rw [hWr] at hq'; rw [hq]; exact mem_split_of hq'), ?_, fun b hb => ?_⟩
    · intro x hx t' ht'
      rw [hWi] at hx
      rcases List.mem_append.mp hx with hx | hx
      · exact o4 x hx t' ht'
      · rw [List.mem_singleton.mp hx] at ht'
        simp only [inOpTok_answered, Option.some.injEq] at ht'
        exact ⟨oq, hoq, hoqt.trans ht'⟩
    · rw [hWa] at hb
      rcases List.mem_append.mp hb with hb | hb
      · rcases o5 b hb with ⟨o, ho, h1, h2, h3⟩ | h5
        · exact Or.inl ⟨o, ho, h1, h2, by rw [hWi]; exact List.mem_append_left _ h3⟩
        · exact Or.inr (by rw [hco]; exact h5)
      · obtain ⟨hbt, _⟩ := hrecs b hb
        have ha0 := hrecs2 b hb
        left
        refine ⟨oq, hoq, by rw [hbt]; exact hoqt, hoqs, ?_⟩
        rw [hWi, hbt, ha0]
        exact List.mem_append_right _ (List.mem_singleton_self _)

theorem flight_fire {w : CounterWorld} {s : State} (h : CtFlight w s) {i : Nat} {t : Token} (hi : w.timers[i]? = some t) :
    CtFlight { w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [.timerFired t] } s := by
  obtain ⟨m1, m2, hm, hmi⟩ := split_at hi
  rw [hmi]
  have hop : ({ w with timers := m1 ++ m2, inbox := w.inbox ++ [.timerFired t] } : CounterWorld).opToks = w.opToks := by
    simp [CounterWorld.opToks]
  refine ⟨h.ok, by rw [hop]; exact h.fresh, by rw [hop]; exact h.nodup, ?_, by rw [hop]; exact h.contents, h.recs, ?_,
    h.noCancel, ?_, ?_⟩
  · intro o ho
    have hv := h.ev o ho
    unfold CtEv at hv ⊢
    cases hst : o.stage <;> simp only [hst] at hv ⊢
    · rcases hv with hv | hv | ⟨e', hv⟩ | ⟨hv, b, hb⟩
      · exact Or.inl hv
      · exact Or.inr (Or.inl hv)
      · exact Or.inr (Or.inr (Or.inl ⟨e', List.mem_append_left _ hv⟩))
      · exact Or.inr (Or.inr (Or.inr ⟨List.mem_append_left _ hv, b, hb⟩))
    · rcases hv with hv | ⟨r', hr⟩
      · exact Or.inl hv
      · exact Or.inr ⟨r', List.mem_append_left _ hr⟩
  · intro t' ht'
    have := (timerOnWay_iff w t').mp (h.timers t' ht')
    refine (timerOnWay_iff _ t').mpr ?_
    rw [hm] at this
    rcases this with hx | hx | hx
    · exact Or.inl hx
    · rcases mem_split hx with hx | hx
      · subst hx; exact Or.inr (Or.inr (List.mem_append_right _ (List.mem_singleton_self _)))
      · exact Or.inr (Or.inl hx)
    · exact Or.inr (Or.inr (List.mem_append_left _ hx))
  · intro x hx
    rcases List.mem_append.mp hx with hx | hx
    · exact h.inbox x hx
    · rw [List.mem_singleton.mp hx]; trivial
  · obtain ⟨o1, o2, o3, o4, o5⟩ := h.owned
    refine ⟨o1, o2, o3, ?_, fun a ha => ?_⟩
    · intro x hx t' ht'
      rcases List.mem_append.mp hx with hx | hx
      · exact o4 x hx t' ht'
      · rw [List.mem_singleton.mp hx] at ht'; cases ht'
    · rcases o5 a ha with ⟨o, ho, h1, h2, h3⟩ | h5
      · exact Or.inl ⟨o, ho, h1, h2, List.mem_append_left _ h3⟩
      · exact Or.inr h5

theorem filterMap_opTok_sublist : ∀ (l : List (Effect Token)), (l.filterMap effOpTok).Sublist (l.map Effect.tok)
  | [] => .slnil
  | e :: l => by
    cases e with
    | send t r => exact (filterMap_opTok_sublist l).cons₂ _
    | commit t p => exact (filterMap_opTok_sublist l).cons₂ _
    | startTimer t ms => exact (filterMap_opTok_sublist l).cons _
    | cancel t => exact (filterMap_opTok_sublist l).cons _

theorem mem_filterMap_opTok {l : List (Effect Token)} {t : Token} (h : t ∈ l.filterMap effOpTok) :
    ∃ e ∈ l, e.tok = t := by
  obtain ⟨e, he, het⟩ := List.mem_filterMap.mp h
  refine ⟨e, he, ?_⟩
  cases e <;> simp [effOpTok] at het <;> simp [Effect.tok, het]

theorem mem_filterMap_content {l : List (Effect Token)} {c : Token} (h : c ∈ l.filterMap effContent) :
    ∃ t p, Effect.commit t p ∈ l ∧ effContent (.commit t p) = some c := by
  obtain ⟨e, he, hec⟩ := List.mem_filterMap.mp h
  cases e with
  | commit t p => exact ⟨t, p, he, hec⟩
  | send => simp at hec
  | startTimer => simp at hec
  | cancel => simp at hec

theorem plan_inj {r : Request} {c c' : Token} (h : (r.plan c : Plan Token) = r.plan c') : c = c' := by
  cases r <;> simp [Request.plan] at h <;> exact h

theorem mem_advance {s : State} {o0 g : Op} (hnd : (s.running.map (·.token)).Nodup) (ho0 : o0 ∈ s.running)
    (hg : g ∈ (s.advance o0).running) :
    (g ∈ s.running ∧ g.token ≠ o0.token) ∨ (g.token = s.token ∧ g.request = o0.request ∧ g.stage = .committing) := by
  simp only [State.advance, List.mem_map] at hg
  obtain ⟨g0, hg0, hgeq⟩ := hg
  split at hgeq
  · rename_i heq
    have : g0 = o0 := Model.CounterWorld.eq_of_nodup_map hnd hg0 ho0 (by simpa using heq)
    subst this
    right; rw [← hgeq]; exact ⟨rfl, rfl, rfl⟩
  · rename_i hne
    subst hgeq
    left; exact ⟨hg0, by simpa using hne⟩

/-- An answer to an operation at its request: its commit. -/
theorem ct_step_answered (s : State) (o : Op) (c : Token) (ho : o ∈ s.running) (hst : o.stage = .request)
    (hnd : (s.running.map (·.token)).Nodup) :
    s.step (.answered o.token (.answered c)) = s.commit o (o.request.plan c) := by
  unfold State.step
  dsimp only
  cases hfind : s.running.find? (·.token == o.token) with
  | none => exact absurd (List.find?_eq_none.mp hfind o ho) (by simp)
  | some g =>
    have hg := List.mem_of_find?_eq_some hfind
    have hgt : g.token = o.token := by simpa using List.find?_some hfind
    have : g = o := Model.CounterWorld.eq_of_nodup_map hnd hg ho hgt
    subst this
    dsimp only
    rw [hst]
    rfl

/-- The machine takes `x` (an input in the inbox, or the host's): what it consumed leaves the inbox (`inbox'`), its
effects join the ones to perform. -/
theorem flight_step {w : CounterWorld} {s : State} (h : CtFlight w s) (x : Input Token) (hb : x.benign)
    (hcx : ∀ t c, x = .answered t (.answered c) → c = t) (inbox' : List (Input Token))
    (hsub : inbox'.Sublist w.inbox) (hkeep : ∀ y ∈ w.inbox, y ≠ x → y ∈ inbox')
    (hgone : ∀ t, inOpTok x = some t → ∀ y ∈ inbox', inOpTok y ≠ some t)
    (hxin : ∀ t, inOpTok x = some t → x ∈ w.inbox) {W : CounterWorld}
    (hWe : W.effects = w.effects ++ (s.step x).effects.toList) (hWr : W.requests = w.requests)
    (hWa : W.answered = w.answered) (hWi : W.inbox = inbox') (hWt : W.timers = w.timers) :
    CtFlight W (s.step x).state := by
  have sl := ct_step_live s x h.ok hb
  have hparts := opToks_parts h.nodup
  have hmono := sl.mono
  -- every old item's token is below the old next, every new effect's at or above it
  have hold : ∀ t ∈ w.opToks, t.n < s.nextToken := h.fresh.1
  have hnew : ∀ e ∈ (s.step x).effects.toList, s.nextToken ≤ e.tok.n ∧ e.tok.n < (s.step x).state.nextToken :=
    fun e he => (sl.effs e he).2
  have hinb : ∀ t ∈ inbox'.filterMap inOpTok, t ∈ w.inbox.filterMap inOpTok := fun t ht =>
    (hsub.filterMap _).subset ht
  have hWop : ∀ t ∈ W.opToks, t ∈ w.opToks ∨ t ∈ (s.step x).effects.toList.filterMap effOpTok := by
    intro t ht
    simp only [CounterWorld.opToks, hWe, hWr, hWi, List.filterMap_append, List.mem_append] at ht
    rcases ht with ((ht | ht) | ht) | ht
    · exact Or.inl (List.mem_append_left _ (List.mem_append_left _ ht))
    · exact Or.inr ht
    · exact Or.inl (List.mem_append_left _ (List.mem_append_right _ ht))
    · exact Or.inl (List.mem_append_right _ (hinb t ht))
  -- the commit an answer makes: its content is the answered operation's token, whose only item was the answer
  have hcom : ∀ c ∈ ((s.step x).effects.toList.filterMap effContent), ∃ o0 ∈ s.running, o0.stage = .request ∧
      x = .answered o0.token (.answered o0.token) ∧ c = o0.token ∧ (s.step x).state = s.advance o0 ∧
      (s.step x).effects.toList = [.commit s.token (o0.request.plan o0.token)] := by
    intro c hc
    obtain ⟨t, p, hp, hpc⟩ := mem_filterMap_content hc
    rcases sl.commits with hn | ⟨o0, ho0, c0, hst, hx, heff, hstate⟩
    · exact absurd rfl (hn _ hp t p)
    · have hc0 := hcx _ _ hx
      subst hc0
      refine ⟨o0, ho0, hst, hx, ?_, hstate, heff⟩
      rw [heff] at hp
      simp only [List.mem_singleton] at hp
      injection hp with _ hp2
      rw [hp2] at hpc
      simp at hpc
      exact hpc.symm
  -- the answered operation's record
  have hrec : ∀ o0 ∈ s.running, o0.stage = .request → x = .answered o0.token (.answered o0.token) →
      ∃ a, (o0.token, a) ∈ w.answered := by
    intro o0 ho0 hst hx
    have hxw : x ∈ w.inbox := hxin o0.token (by rw [hx]; rfl)
    have htx : o0.token ∈ w.inbox.filterMap inOpTok := List.mem_filterMap.mpr ⟨x, hxw, by rw [hx]; rfl⟩
    have hv := h.ev o0 ho0
    unfold CtEv at hv
    rw [hst] at hv
    simp only at hv
    rcases hv with hv | ⟨vs, hv⟩ | ⟨e, hv⟩ | ⟨_, a, ha⟩
    · exact absurd htx (hparts.2.2.2.2.1 _ (List.mem_filterMap.mpr ⟨_, hv, rfl⟩))
    · exact absurd htx (hparts.2.2.2.2.2 _ (List.mem_map.mpr ⟨_, hv, rfl⟩))
    · have := ct_eq_of_nodup_filterMap hparts.2.2.1 hxw hv (by rw [hx]; rfl) rfl
      rw [hx] at this; cases this
    · exact ⟨a, ha⟩
  refine ⟨sl.ok, ⟨?_, ?_, ?_⟩, ?_, ?_, ⟨?_, ?_, ?_⟩, ?_, ?_, ?_, ?_, ?_⟩
  -- fresh
  · intro t ht
    rcases hWop t ht with ht | ht
    · exact Nat.lt_of_lt_of_le (hold t ht) hmono
    · obtain ⟨e, he, rfl⟩ := mem_filterMap_opTok ht
      exact (hnew e he).2
  · intro c hc
    simp only [CounterWorld.contents, hWe, List.filterMap_append, List.mem_append] at hc
    rcases hc with hc | hc
    · exact Nat.lt_of_lt_of_le (h.fresh.2.1 c hc) hmono
    · obtain ⟨o0, ho0, _, _, rfl, _⟩ := hcom c hc
      exact Nat.lt_of_lt_of_le (h.ok.base.fresh o0 ho0) hmono
  · intro a ha
    rw [hWa] at ha
    exact Nat.lt_of_lt_of_le (h.fresh.2.2 a ha) hmono
  -- nodup
  · have hp : W.opToks.Perm ((w.effects.filterMap effOpTok ++ w.requests.map (·.1) ++ inbox'.filterMap inOpTok) ++
        (s.step x).effects.toList.filterMap effOpTok) := by
      apply perm_of_count
      intro a
      simp [CounterWorld.opToks, hWe, hWr, hWi, List.count_append]
      omega
    refine hp.nodup_iff.mpr (List.nodup_append.mpr ⟨?_, ?_, ?_⟩)
    · refine h.nodup.sublist ?_
      exact List.Sublist.append (List.Sublist.refl _) (hsub.filterMap _)
    · exact sl.effNodup.sublist (filterMap_opTok_sublist _)
    · intro a ha b hb hab
      subst hab
      obtain ⟨e, he, het⟩ := mem_filterMap_opTok hb
      have h1 := (hnew e he).1
      rw [het] at h1
      have h2 : a ∈ w.opToks := by
        rcases List.mem_append.mp ha with ha | ha
        · exact List.mem_append_left _ ha
        · exact List.mem_append_right _ (hinb a ha)
      exact absurd (hold a h2) (Nat.not_lt.mpr h1)
  -- ev
  · intro o ho
    rcases sl.run o ho with ⟨ho', hnev⟩ | ⟨h1, _, hevin⟩
    · have hv := h.ev o ho'
      have hk : ∀ y ∈ w.inbox, o.evBy y → y ∈ inbox' → True := fun _ _ _ _ => trivial
      clear hk
      unfold CtEv at hv ⊢
      rw [hWe, hWr, hWa, hWi]
      cases hst : o.stage <;> simp only [hst] at hv ⊢
      · rcases hv with hv | hv | ⟨e, hv⟩ | ⟨hv, a, ha⟩
        · exact Or.inl (List.mem_append_left _ hv)
        · exact Or.inr (Or.inl hv)
        · refine Or.inr (Or.inr (Or.inl ⟨e, hkeep _ hv fun hx => hnev ?_⟩))
          exact (evBy_iff o x).mpr (Or.inl ⟨hst, _, hx.symm⟩)
        · refine Or.inr (Or.inr (Or.inr ⟨hkeep _ hv fun hx => hnev ?_, a, ha⟩))
          exact (evBy_iff o x).mpr (Or.inl ⟨hst, _, hx.symm⟩)
      · rcases hv with ⟨c, hc, a, ha⟩ | ⟨r, hr⟩
        · exact Or.inl ⟨c, List.mem_append_left _ hc, a, ha⟩
        · refine Or.inr ⟨r, hkeep _ hr fun hx => hnev ?_⟩
          exact (evBy_iff o x).mpr (Or.inr ⟨hst, _, hx.symm⟩)
    · have hno : o ∉ s.running := fun hm => absurd (h.ok.base.fresh o hm) (Nat.not_lt.mpr h1)
      unfold CtEv
      rw [hWe, hWa]
      cases hst : o.stage
      · unfold Op.evIn at hevin
        rw [hst] at hevin
        exact Or.inl (List.mem_append_right _ hevin)
      · rcases sl.newOps o ho hno with hr | ⟨o0, ho0, c, hst0, hx, hreq, heff⟩
        · rw [hst] at hr; cases hr
        · have hc := hcx _ _ hx
          subst hc
          obtain ⟨a, ha⟩ := hrec o0 ho0 hst0 hx
          exact Or.inl ⟨o0.token, List.mem_append_right _ (by rw [hreq]; exact heff), a, ha⟩
  -- contents
  · simp only [CounterWorld.contents, hWe, List.filterMap_append]
    refine List.nodup_append.mpr ⟨h.contents.1, ?_, ?_⟩
    · rcases sl.commits with hn | ⟨o0, _, c0, _, _, heff, _⟩
      · have : (s.step x).effects.toList.filterMap effContent = [] := by
          apply List.filterMap_eq_nil_iff.mpr
          intro e he
          cases e with
          | commit t p => exact absurd rfl (hn _ he t p)
          | send => rfl
          | startTimer => rfl
          | cancel => rfl
        rw [this]; exact List.nodup_nil
      · rw [heff]; simp
    · intro a ha b hb hab
      subst hab
      obtain ⟨o0, ho0, _, _, rfl, _⟩ := hcom _ hb
      exact h.contents.2.1 _ ha o0 ho0 rfl
  · intro c hc o ho
    simp only [CounterWorld.contents, hWe, List.filterMap_append, List.mem_append] at hc
    rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
    · rcases hc with hc | hc
      · exact h.contents.2.1 c hc o ho'
      · obtain ⟨o0, ho0, _, _, rfl, hstate, _⟩ := hcom c hc
        intro heq
        have := h.ok.base.nodup
        exact absurd (Model.CounterWorld.eq_of_nodup_map this ho' ho0 heq) (by
          intro e; subst e
          rw [hstate] at ho
          rcases mem_advance h.ok.base.nodup ho' ho with ⟨_, hne⟩ | ⟨ht, _⟩
          · exact hne rfl
          · have := h.ok.base.fresh o ho'
            rw [ht] at this; exact Nat.lt_irrefl _ this)
    · intro heq
      rcases hc with hc | hc
      · have := h.fresh.2.1 c hc
        rw [← heq] at this
        exact absurd this (Nat.not_lt.mpr h1)
      · obtain ⟨o0, ho0, _, _, rfl, _⟩ := hcom c hc
        have := h.ok.base.fresh o0 ho0
        rw [← heq] at this
        exact absurd this (Nat.not_lt.mpr h1)
  · intro c hc hm
    simp only [CounterWorld.contents, hWe, List.filterMap_append, List.mem_append] at hc
    rcases hc with hc | hc
    · rcases hWop c hm with hm | hm
      · exact h.contents.2.2 c hc hm
      · obtain ⟨e, he, het⟩ := mem_filterMap_opTok hm
        have h1 := (hnew e he).1
        rw [het] at h1
        exact absurd (h.fresh.2.1 c hc) (Nat.not_lt.mpr h1)
    · obtain ⟨o0, ho0, _, hx, rfl, _⟩ := hcom _ hc
      -- the answered operation's only item was `x`, gone from the inbox
      have hxw : x ∈ w.inbox := hxin o0.token (by rw [hx]; rfl)
      have htx : o0.token ∈ w.inbox.filterMap inOpTok := List.mem_filterMap.mpr ⟨x, hxw, by rw [hx]; rfl⟩
      simp only [CounterWorld.opToks, hWe, hWr, hWi, List.filterMap_append, List.mem_append] at hm
      rcases hm with ((hm | hm) | hm) | hm
      · exact hparts.2.2.2.2.1 _ hm htx
      · obtain ⟨e, he, het⟩ := mem_filterMap_opTok hm
        have h1 := (hnew e he).1
        rw [het] at h1
        exact absurd (h.ok.base.fresh o0 ho0) (Nat.not_lt.mpr h1)
      · exact hparts.2.2.2.2.2 _ hm htx
      · obtain ⟨y, hy, hyt⟩ := List.mem_filterMap.mp hm
        exact hgone o0.token (by rw [hx]; rfl) y hy hyt
  -- recs
  · intro a ha o ho
    rw [hWa] at ha
    rw [hWe]
    rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
    · refine ⟨(h.recs a ha o ho').1, fun hc => ?_⟩
      rcases List.mem_append.mp hc with hc | hc
      · exact (h.recs a ha o ho').2 hc
      · obtain ⟨o0, ho0, hst0, hx, _, hstate, heff⟩ := hcom a.1 (List.mem_filterMap.mpr ⟨_, hc, effContent_plan _ _ _⟩)
        rw [heff] at hc
        simp only [List.mem_singleton] at hc
        injection hc with ht _
        have := h.ok.base.fresh o ho'
        rw [ht] at this; exact absurd this (Nat.lt_irrefl _)
    · refine ⟨fun _ htok => ?_, fun hc => ?_⟩
      · have := h.fresh.2.2 a ha
        rw [← htok] at this
        exact absurd this (Nat.not_lt.mpr h1)
      · rcases List.mem_append.mp hc with hc | hc
        · have := hold o.token (List.mem_append_left _ (List.mem_append_left _
            (List.mem_filterMap.mpr ⟨_, hc, rfl⟩)))
          exact absurd this (Nat.not_lt.mpr h1)
        · obtain ⟨o0, ho0, hst0, hx, hac, hstate, heff⟩ :=
            hcom a.1 (List.mem_filterMap.mpr ⟨_, hc, effContent_plan _ _ _⟩)
          rw [heff] at hc
          simp only [List.mem_singleton] at hc
          injection hc with ht hp
          rw [hstate] at ho
          rcases mem_advance h.ok.base.nodup ho0 ho with ⟨hm, _⟩ | ⟨_, hreq, _⟩
          · exact absurd (h.ok.base.fresh o hm) (by rw [ht]; exact Nat.lt_irrefl _)
          · rw [hreq] at hp ⊢
            have := plan_inj hp
            exact (h.recs a ha o0 ho0).1 hst0 this.symm
  -- timers
  · intro t ht
    refine (timerOnWay_iff W t).mpr ?_
    rw [hWe, hWt, hWi]
    rcases sl.timer t ht with ⟨ht', hne⟩ | ⟨_, _, ms, hm⟩
    · rcases (timerOnWay_iff w t).mp (h.timers t ht') with ⟨ms, hm⟩ | hm | hm
      · exact Or.inl ⟨ms, List.mem_append_left _ hm⟩
      · exact Or.inr (Or.inl hm)
      · exact Or.inr (Or.inr (hkeep _ hm fun hx => hne (by rw [← hx]; rfl)))
    · exact Or.inl ⟨ms, List.mem_append_right _ hm⟩
  · intro e he t
    rw [hWe] at he
    rcases List.mem_append.mp he with he | he
    · exact h.noCancel e he t
    · exact (sl.effs e he).1 t
  · intro y hy
    rw [hWi] at hy
    exact h.inbox y (hsub.subset hy)
  · obtain ⟨o1, o2, o3, o4, o5⟩ := h.owned
    -- an operation none of whose items is `x` stays
    have hstay : ∀ o ∈ s.running, (∀ t, inOpTok x = some t → o.token ≠ t) → o ∈ (s.step x).state.running := by
      intro o ho hne
      apply ct_step_keep s x h.ok hb o ho
      intro hev
      rcases (evBy_iff o x).mp hev with ⟨_, a, e⟩ | ⟨_, r, e⟩
      · exact hne o.token (by rw [e]; rfl) rfl
      · exact hne o.token (by rw [e]; rfl) rfl
    have hxtok : ∀ t, inOpTok x = some t → t ∈ w.inbox.filterMap inOpTok := fun t ht =>
      List.mem_filterMap.mpr ⟨x, hxin t ht, ht⟩
    have hWc : ∀ c ∈ w.contents, c ∈ W.contents := fun c hc => by
      simp only [CounterWorld.contents, hWe, List.filterMap_append, List.mem_append]
      exact Or.inl hc
    refine ⟨?_, ?_, ?_, ?_, ?_⟩
    · intro t r hm
      rw [hWe] at hm
      rcases List.mem_append.mp hm with hm | hm
      · obtain ⟨o, ho, hot, hos⟩ := o1 t r hm
        refine ⟨o, hstay o ho fun t' ht' he => ?_, hot, hos⟩
        exact hparts.2.2.2.2.1 t' (List.mem_filterMap.mpr ⟨_, hm, by rw [← he, hot]; rfl⟩) (hxtok t' ht')
      · exact ct_step_sends s x t r hm
    · intro t p hm
      rw [hWe] at hm
      rcases List.mem_append.mp hm with hm | hm
      · obtain ⟨o, ho, hot, hos⟩ := o2 t p hm
        refine ⟨o, hstay o ho fun t' ht' he => ?_, hot, hos⟩
        exact hparts.2.2.2.2.1 t' (List.mem_filterMap.mpr ⟨_, hm, by rw [← he, hot]; rfl⟩) (hxtok t' ht')
      · rcases sl.commits with hn | ⟨o0, ho0, c, hst0, hx, heff, hstate⟩
        · exact absurd rfl (hn _ hm t p)
        · rw [heff] at hm
          simp only [List.mem_singleton, Effect.commit.injEq] at hm
          obtain ⟨rfl, _⟩ := hm
          rw [hstate]
          exact ⟨{ o0 with token := s.token, stage := .committing },
            List.mem_map.mpr ⟨o0, ho0, by simp⟩, rfl, rfl⟩
    · intro q hq
      rw [hWr] at hq
      obtain ⟨o, ho, hot, hos⟩ := o3 q hq
      refine ⟨o, hstay o ho fun t' ht' he => ?_, hot, hos⟩
      exact hparts.2.2.2.2.2 t' (List.mem_map.mpr ⟨q, hq, by rw [← he, hot]⟩) (hxtok t' ht')
    · intro y hy t hyt
      rw [hWi] at hy
      obtain ⟨o, ho, hot⟩ := o4 y (hsub.subset hy) t hyt
      refine ⟨o, hstay o ho fun t' ht' he => ?_, hot⟩
      exact hgone t' ht' y hy (by rw [hyt, ← hot, he])
    · intro a ha
      rw [hWa] at ha
      rcases o5 a ha with ⟨o, ho, hot, hos, hin⟩ | h5
      · by_cases hx : x = .answered a.1 (.answered a.1)
        · right
          have hstep := ct_step_answered s o a.1 ho hos h.ok.base.nodup
          rw [hot] at hstep
          rw [← hx] at hstep
          simp only [CounterWorld.contents, hWe, List.filterMap_append, List.mem_append, hstep]
          right
          simp [State.commit]
        · left
          refine ⟨o, hstay o ho fun t' ht' he => ?_, hot, hos, by rw [hWi]; exact hkeep _ hin fun e => hx e.symm⟩
          have hxw := hxin t' ht'
          have hy : inOpTok (Input.answered a.1 (.answered a.1) : Input Token) = some t' := by
            rw [← he, hot]; rfl
          exact hx (ct_eq_of_nodup_filterMap hparts.2.2.1 hxw hin ht' hy)
      · exact Or.inr (hWc _ h5)

/-! ### The screen: confirmed bits, fed bits -/

theorem confirmedOf_iff (w : CounterWorld) (k : Key) : w.confirmedOf k = true ↔
    ∃ c i, w.chatOf k = some c ∧ c.index = some i ∧ i.confirmed = true := by
  unfold CounterWorld.confirmedOf CtChat.confirmed
  constructor
  · intro h
    cases hc : w.chatOf k with
    | none => rw [hc] at h; cases h
    | some c =>
      rw [hc] at h
      cases hi : c.index with
      | none => simp [hi] at h
      | some i => simp [hi] at h; exact ⟨c, i, rfl, hi, h⟩
  · rintro ⟨c, i, hc, hi, h⟩
    simp [hc, hi, h]

theorem statsEnabled_iff (w : CounterWorld) (k : Key) : w.statsEnabled k = true ↔
    ∃ c i, w.chatOf k = some c ∧ c.index = some i ∧ k ∈ w.visible ∧ w.told.find? (·.1 == k) ≠ some (k, i.confirmed) := by
  unfold CounterWorld.statsEnabled
  constructor
  · intro h
    split at h
    · rename_i c hc
      split at h
      · rename_i i hi
        simp only [Bool.and_eq_true, List.contains_iff_mem, bne_iff_ne, ne_eq] at h
        exact ⟨c, i, hc, hi, h.1, h.2⟩
      · cases h
    · cases h
  · rintro ⟨c, i, hc, hi, hk, ht⟩
    simp only [hc, hi, Bool.and_eq_true, List.contains_iff_mem, bne_iff_ne, ne_eq]
    exact ⟨hk, ht⟩

/-- The chats' indexes only appear: a key's index, once there, stays. -/
def IdxMono (w w' : CounterWorld) : Prop :=
  ∀ k c i, w.chatOf k = some c → c.index = some i → ∃ c' i', w'.chatOf k = some c' ∧ c'.index = some i'

theorem IdxMono.refl (w : CounterWorld) : IdxMono w w := fun _ c i hc hi => ⟨c, i, hc, hi⟩

theorem IdxMono.trans {w1 w2 w3 : CounterWorld} (h1 : IdxMono w1 w2) (h2 : IdxMono w2 w3) : IdxMono w1 w3 :=
  fun k c i hc hi => by
    obtain ⟨c', i', hc', hi'⟩ := h1 k c i hc hi
    exact h2 k c' i' hc' hi'

theorem IdxMono.of_chats {w w' : CounterWorld} (h : w'.chats = w.chats) : IdxMono w w' := fun k c i hc hi =>
  ⟨c, i, by unfold CounterWorld.chatOf; rw [h]; exact hc, hi⟩

/-- A change of a chat that keeps its key and its index once there. -/
def IdxF (f : CtChat → CtChat) : Prop := ∀ c, (f c).key = c.key ∧ ∀ i, c.index = some i → ∃ i', (f c).index = some i'

theorem idx_update (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hf : IdxF f) : IdxMono w (w.update k f) := by
  intro k' c i hc hi
  rw [CounterWorld.chatOf_update w k (fun c => (hf c).1) k', hc]
  simp only [Option.map_some]
  split
  · obtain ⟨i', hi'⟩ := (hf c).2 i hi
    exact ⟨_, i', rfl, hi'⟩
  · exact ⟨c, i, rfl, hi⟩

theorem idx_changeChat (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hf : IdxF f) :
    IdxMono w (w.changeChat k f) := by
  have h := idx_update w k (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) })
    (fun c => ⟨(hf c).1, fun i hi => (hf c).2 i hi⟩)
  intro k' c i hc hi
  obtain ⟨c', i', hc', hi'⟩ := h k' c i hc hi
  exact ⟨c', i', by unfold CounterWorld.chatOf at hc' ⊢; rw [(CounterWorld.changeChat_parts w k f).2.1]; exact hc', hi'⟩

theorem idxF_withIndex (g : CounterIndex → CounterIndex) : IdxF (fun c => c.withIndex g) :=
  fun c => ⟨rfl, fun i hi => ⟨g i, by simp [CtChat.withIndex, hi]⟩⟩

theorem idxF_writeAnswer (kind : WriteKind) (count top : Nat) (tc : Bool) (at' : Nat) :
    IdxF (fun c => c.writeAnswer kind count top tc at') := by
  intro c
  refine ⟨?_, fun i hi => ?_⟩
  · unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
    dsimp only
    split
    · rfl
    · split
      · rfl
      · split
        · split <;> rfl
        · rfl
  · unfold CtChat.writeAnswer CtChat.resetTo CtChat.withIndex
    dsimp only
    split
    · exact ⟨i, hi⟩
    · split
      · exact ⟨_, by rw [hi]; rfl⟩
      · split
        · split
          · exact ⟨_, by rw [hi]; rfl⟩
          · exact ⟨_, rfl⟩
        · exact ⟨_, rfl⟩

/-- Keeping what the find of a key's entry reads. -/
theorem find?_filter_of {α : Type} {p q : α → Bool} : ∀ {l : List α}, (∀ x ∈ l, q x = true → p x = true) →
    (l.filter p).find? q = l.find? q
  | [], _ => rfl
  | a :: l, h => by
    simp only [List.filter_cons, List.find?_cons]
    cases hq : q a with
    | true =>
      rw [h a (List.mem_cons_self ..) hq]
      simp [hq]
    | false =>
      cases hp : p a with
      | true => simp [hq, find?_filter_of (fun x hx => h x (List.mem_cons_of_mem _ hx))]
      | false => simp [find?_filter_of (fun x hx => h x (List.mem_cons_of_mem _ hx))]

theorem noteStats_chats (w w' : CounterWorld) : (CounterWorld.noteStats w w').chats = w'.chats := rfl

theorem noteStats_confirmedOf (w w' : CounterWorld) (k : Key) :
    (CounterWorld.noteStats w w').confirmedOf k = w'.confirmedOf k := rfl

theorem noteStats_id {w w' : CounterWorld} (h : w'.chats = w.chats) : CounterWorld.noteStats w w' = w' := by
  unfold CounterWorld.noteStats
  have : w'.told.filter (fun e => w.confirmedOf e.1 == w'.confirmedOf e.1) = w'.told := by
    apply List.filter_eq_self.mpr
    intro e _
    simp [CounterWorld.confirmedOf, CounterWorld.chatOf, h]
  rw [this]

/-- A shown key confirmed or fed stays so across a change of the chats (with the host's stats view): its index stays,
and a bit that moved is fed again. -/
theorem stats_transfer {w w' : CounterWorld} (hv : w'.visible = w.visible) (htold : w'.told = w.told)
    (hidx : IdxMono w w') {k : Key} (hk : k ∈ w.visible) (h : w.confirmedOf k = true ∨ w.statsEnabled k = true) :
    w'.confirmedOf k = true ∨ (CounterWorld.noteStats w w').statsEnabled k = true := by
  cases hc' : w'.confirmedOf k with
  | true => exact Or.inl rfl
  | false =>
    right
    -- the key's index in `w`
    have hidx0 : ∃ c i, w.chatOf k = some c ∧ c.index = some i := by
      rcases h with h | h
      · obtain ⟨c, i, hc, hi, _⟩ := (confirmedOf_iff w k).mp h; exact ⟨c, i, hc, hi⟩
      · obtain ⟨c, i, hc, hi, _⟩ := (statsEnabled_iff w k).mp h; exact ⟨c, i, hc, hi⟩
    obtain ⟨c, i, hc, hi⟩ := hidx0
    obtain ⟨c', i', hc'', hi'⟩ := hidx k c i hc hi
    have hconf' : i'.confirmed = false := by
      cases hb : i'.confirmed with
      | false => rfl
      | true => rw [(confirmedOf_iff w' k).mpr ⟨c', i', hc'', hi', hb⟩] at hc'; cases hc'
    refine (statsEnabled_iff _ k).mpr ⟨c', i', hc'', hi', (by
      rw [show (CounterWorld.noteStats w w').visible = w'.visible from rfl, hv]; exact hk), ?_⟩
    show (w'.told.filter fun e => w.confirmedOf e.1 == w'.confirmedOf e.1).find? (·.1 == k) ≠ some (k, i'.confirmed)
    rw [hconf', htold]
    cases hcw : w.confirmedOf k with
    | true =>
      -- the bit moved: its entry is gone
      have : (w.told.filter fun e => w.confirmedOf e.1 == w'.confirmedOf e.1).find? (·.1 == k) = none := by
        apply List.find?_eq_none.mpr
        intro e he hek
        simp only [beq_iff_eq] at hek
        have := (List.mem_filter.mp he).2
        rw [hek, hcw, hc'] at this
        cases this
      rw [this]; simp
    | false =>
      rw [find?_filter_of (fun e _ hek => by simp only [beq_iff_eq] at hek; rw [hek, hcw, hc']; rfl)]
      rcases h with h | h
      · rw [hcw] at h; cases h
      · obtain ⟨c0, i0, hc0, hi0, _, hne⟩ := (statsEnabled_iff w k).mp h
        rw [hc] at hc0; injection hc0 with hc0; subst hc0
        rw [hi] at hi0; injection hi0 with hi0; subst hi0
        have hic : i.confirmed = false := by
          cases hb : i.confirmed with
          | false => rfl
          | true => rw [(confirmedOf_iff w k).mpr ⟨c, i, hc, hi, hb⟩] at hcw; cases hcw
        rw [hic] at hne; exact hne

/-- The screen across a move that keeps the machine and the screen and changes only chats (and the inbox but for
commits' ends). -/
theorem screen_transfer {w w' : CounterWorld} {s : State} (h : CtScreen w s) (hv : w'.visible = w.visible)
    (htold : w'.told = w.told) (hidx : IdxMono w w')
    (hin : ∀ t again ended, Input.committed t (.done again ended) ∈ w'.inbox →
      Input.committed t (.done again ended) ∈ w.inbox) :
    CtScreen (CounterWorld.noteStats w w') s := by
  refine ⟨by rw [h.vis]; exact hv.symm, ?_, ?_⟩
  · intro k hk
    have hk' : k ∈ w.visible := by rw [← hv]; exact hk
    rcases h.cover k hk' with hc | hc | hc
    · exact (stats_transfer hv htold hidx hk' (Or.inl hc)).elim Or.inl (fun h => Or.inr (Or.inl h))
    · exact (stats_transfer hv htold hidx hk' (Or.inr hc)).elim Or.inl (fun h => Or.inr (Or.inl h))
    · exact Or.inr (Or.inr hc)
  · intro o ho keys hreq again ended hin' k hk hkv
    have hkv' : k ∈ w.visible := by rw [← hv]; exact hkv
    rcases h.commit o ho keys hreq again ended (hin _ _ _ hin') k hk hkv' with hc | hc | hc | hc
    · exact Or.inl hc
    · exact (stats_transfer hv htold hidx hkv' (Or.inl hc)).elim (fun h => Or.inr (Or.inl h))
        (fun h => Or.inr (Or.inr (Or.inl h)))
    · exact (stats_transfer hv htold hidx hkv' (Or.inr hc)).elim (fun h => Or.inr (Or.inl h))
        (fun h => Or.inr (Or.inr (Or.inl h)))
    · exact Or.inr (Or.inr (Or.inr hc))

/-! ### The machine's screen across its steps -/

theorem advance_covers (s : State) (o : Op) (k : Key) (h : s.Covers k) : (s.advance o).Covers k :=
  h.mono id id (fun h => by rw [busy_advance]; exact h) id id

/-- A step on an input other than the screen keeps the machine's screen; on an input that ends nothing, every shown
key covered stays covered. -/
theorem ct_step_visible (s : State) (x : Input Token) (ho : s.Ok) (hb : x.benign) (hx : ∀ keys, x ≠ .visible keys) :
    (s.step x).state.visible = s.visible ∧
      ((∀ k, x ≠ .stats k true) → (∀ t r, x ≠ .committed t r) →
        ∀ k ∈ s.visible, s.Covers k → (s.step x).state.Covers k) := by
  cases x with
  | visible keys => exact absurd rfl (hx keys)
  | stats k b =>
    cases b with
    | false => exact ⟨(onStatsFalse_tr (H := Token) s k).visible, fun _ _ k' hk h => (onStatsFalse_tr s k).cover k' hk h⟩
    | true => exact ⟨(onStatsTrue_trx (H := Token) s k).visible, fun h _ => absurd rfl (h k)⟩
  | jump k lo hi => exact ⟨(onJump_tr (H := Token) s k lo hi).visible, fun _ _ k' hk h => (onJump_tr s k lo hi).cover k' hk h⟩
  | readAll k v => exact ⟨(onReadAll_tr (H := Token) s k v).visible, fun _ _ k' hk h => (onReadAll_tr s k v).cover k' hk h⟩
  | timerFired t =>
    exact ⟨(onTimerFired_tr (H := Token) s t ho.base).visible,
      fun _ _ k' hk h => (onTimerFired_tr s t ho.base).cover k' hk h⟩
  | answered t a =>
    unfold State.step
    dsimp only
    split
    · rename_i o hfind
      have hmem := List.mem_of_find?_eq_some hfind
      split
      · cases a with
        | answered c => exact ⟨rfl, fun _ _ k hk h => advance_covers s o k h⟩
        | failed e =>
          have he : e.isDefinite = false := hb
          exact ⟨(onAnswer_tr (H := Token) s o e ho.base.nodup hmem he).visible,
            fun _ _ k hk h => (onAnswer_tr s o e ho.base.nodup hmem he).cover k hk h⟩
      · exact ⟨rfl, fun _ _ _ _ h => h⟩
    · exact ⟨rfl, fun _ _ _ _ h => h⟩
  | committed t r =>
    have hr : ∀ again ended, r = .done again ended → ended = [] := fun _ _ he => by
      obtain ⟨ag, hag⟩ := (hb : ∃ ag, r = .done ag [])
      rw [hag] at he; injection he with _ h; exact h.symm
    unfold State.step
    dsimp only
    split
    · split
      · exact ⟨(onCommitted_trx (H := Token) s _ r hr).visible, fun _ h => absurd rfl (h t r)⟩
      · exact ⟨rfl, fun _ _ _ _ h => h⟩
    · exact ⟨rfl, fun _ _ _ _ h => h⟩

/-- An inbox input's step: its committed input's confirmation is covered as the commit clause says. -/
theorem screen_deliver {w : CounterWorld} {s : State} (hf : CtFlight w s) (h : CtScreen w s) (x : Input Token)
    (hxw : x ∈ w.inbox) (inbox' : List (Input Token)) (hsub : inbox'.Sublist w.inbox) {W : CounterWorld}
    (hWv : W.visible = w.visible) (hWt : W.told = w.told) (hWc : W.chats = w.chats) (hWi : W.inbox = inbox') :
    CtScreen W (s.step x).state := by
  have hok := hf.inbox x hxw
  have hb := hok.benign
  have sl := ct_step_live s x hf.ok hb
  have hnv : ∀ keys, x ≠ .visible keys := fun keys e => by rw [e] at hok; exact hok
  have hns : ∀ k b, x ≠ .stats k b := fun k b e => by rw [e] at hok; exact hok
  obtain ⟨hvis, hcov⟩ := ct_step_visible s x hf.ok hb hnv
  have hconf : ∀ k, W.confirmedOf k = w.confirmedOf k := fun k => by
    simp [CounterWorld.confirmedOf, CounterWorld.chatOf, hWc]
  have hst : ∀ k, W.statsEnabled k = w.statsEnabled k := fun k => by
    simp [CounterWorld.statsEnabled, CounterWorld.chatOf, hWc, hWv, hWt]
  refine ⟨by rw [hvis, h.vis, hWv], ?_, ?_⟩
  · intro k hk
    rw [hWv] at hk
    rw [hconf, hst]
    have hk' : k ∈ s.visible := by rw [h.vis]; exact hk
    rcases h.cover k hk with hc | hc | hc
    · exact Or.inl hc
    · exact Or.inr (Or.inl hc)
    · by_cases hcm : ∃ t r, x = .committed t r
      · obtain ⟨t, r, rfl⟩ := hcm
        obtain ⟨ag, hag⟩ := hok
        subst hag
        unfold State.step
        dsimp only
        split
        · rename_i o hfind
          have hmem := List.mem_of_find?_eq_some hfind
          have htok : o.token = t := by simpa using List.find?_some hfind
          have hr : ∀ again ended, CommitResult.done ag [] = .done again ended → ended = [] :=
            fun _ _ he => by injection he with _ he; exact he.symm
          split
          · cases hhold : o.request.slots.contains (.confirm k)
            · exact Or.inr (Or.inr (onCommitted_covers s o _ hf.ok.base hmem hr k hk' (Or.inl ⟨hc, hhold⟩)))
            · have hkk := confirm_of_slots hhold
              cases hreq : o.request with
              | confirm keys =>
                rw [hreq] at hkk
                have hk3 : k ∈ keys := by simpa [Request.wants] using hkk
                rcases h.commit o hmem keys hreq ag [] (by rw [htok]; exact hxw) k hk3 hk with h1 | h1 | h1 | h1
                · exact Or.inr (Or.inr (onCommitted_covers s o _ hf.ok.base hmem hr k hk'
                    (Or.inr (Or.inl ⟨keys, ag, [], hreq, rfl, h1⟩))))
                · exact Or.inl h1
                · exact Or.inr (Or.inl h1)
                · refine Or.inr (Or.inr (onCommitted_covers s o _ hf.ok.base hmem hr k hk' (Or.inr (Or.inr ?_))))
                  rcases h1 with h1 | h1 | h1 | h1
                  · exact Or.inr (Or.inl h1)
                  · exact Or.inr (Or.inr (Or.inl h1))
                  · exact Or.inr (Or.inr (Or.inr h1))
                  · exact Or.inl h1
              | fill => rw [hreq] at hkk; simp [Request.wants] at hkk
              | readAll => rw [hreq] at hkk; simp [Request.wants] at hkk
          · exact Or.inr (Or.inr hc)
        · exact Or.inr (Or.inr hc)
      · exact Or.inr (Or.inr (hcov (fun k e => hns k true e) (fun t r e => hcm ⟨t, r, e⟩) k hk' hc))
  · intro o ho keys hreq again ended hin k hk hkv
    rw [hWv] at hkv
    rw [hconf, hst]
    rw [hWi] at hin
    have hin' := hsub.subset hin
    rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
    · rcases h.commit o ho' keys hreq again ended hin' k hk hkv with hc | hc | hc | hc
      · exact Or.inl hc
      · exact Or.inr (Or.inl hc)
      · exact Or.inr (Or.inr (Or.inl hc))
      · right; right; right
        have hhold : o.request.slots.contains (.confirm k) = true := by
          rw [hreq]; simp [Request.slots, Request.wants, Want.slot, hk]
        rcases sl.held o ho' ho k (by rw [hvis, h.vis]; exact hkv) hhold hc with hc' | hc'
        · exact hc'
        · exact absurd hc' (hns k true)
    · have := hf.fresh.1 o.token (List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, hin', rfl⟩))
      exact absurd this (Nat.not_lt.mpr h1)

/-! ### The host's feeds -/

theorem onVisible_arriving (s : State) (keys : List Key) (k : Key) (hk : k ∈ keys) (ha : k ∉ s.asked) :
    k ∈ (s.onVisible keys : Stepped Token).state.arriving := by
  obtain ⟨_, _, _, _, _, _, _, hk1, _, _, _, _, _, _, _, _⟩ := shown_fields s keys
  obtain ⟨q, c, n, hF⟩ := onVisible_state (H := Token) s keys
  by_cases h1 : k ∈ (s.shown keys).arriving
  · rw [hF]; exact List.mem_append_left _ h1
  · rw [hF]
    exact List.mem_append_right _ (mem_coming.mpr ⟨hk, fun h => ha ((hk1 k).mp h).1, h1⟩)

theorem onVisible_visible (s : State) (keys : List Key) : (s.onVisible keys : Stepped Token).state.visible = keys := by
  obtain ⟨hv1, _⟩ := shown_fields s keys
  obtain ⟨q, c, n, hF⟩ := onVisible_state (H := Token) s keys
  rw [hF]; exact hv1

/-- The commit clause for a step that adds no operation's item to the inbox: an operation committing with its
`committed` input in the inbox ran before; its keys stay asked other than by it. -/
theorem commit_step {w : CounterWorld} {s : State} (hf : CtFlight w s) (h : CtScreen w s) (x : Input Token)
    (sl : StepLive s x (s.step x)) {W : CounterWorld} (hWi : ∀ y ∈ W.inbox, y ∈ w.inbox)
    (hT : ∀ k, k ∈ W.visible → k ∈ w.visible →
      (w.confirmedOf k = true → W.confirmedOf k = true) ∧ (w.statsEnabled k = true → W.statsEnabled k = true ∨
        (s.step x).state.CCov k ∨ W.confirmedOf k = true))
    (hnew : ∀ k, k ∈ W.visible → k ∉ w.visible → (s.step x).state.CCov k)
    (hstats : ∀ k, x = .stats k true → W.confirmedOf k = true)
    (hheld : ∀ o ∈ s.running, ∀ k, k ∈ W.visible → k ∈ (s.step x).state.visible) :
    ∀ o ∈ (s.step x).state.running, ∀ keys, o.request = .confirm keys → ∀ again ended,
      Input.committed o.token (.done again ended) ∈ W.inbox → ∀ k ∈ keys, k ∈ W.visible →
        k ∈ again ∨ W.confirmedOf k = true ∨ W.statsEnabled k = true ∨ (s.step x).state.CCov k := by
  intro o ho keys hreq again ended hin k hk hkv
  have hin' := hWi _ hin
  rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
  · have hhold : o.request.slots.contains (.confirm k) = true := by
      rw [hreq]; simp [Request.slots, Request.wants, Want.slot, hk]
    by_cases hkw : k ∈ w.visible
    · rcases h.commit o ho' keys hreq again ended hin' k hk hkw with hc | hc | hc | hc
      · exact Or.inl hc
      · exact Or.inr (Or.inl ((hT k hkv hkw).1 hc))
      · rcases (hT k hkv hkw).2 hc with hc | hc | hc
        · exact Or.inr (Or.inr (Or.inl hc))
        · exact Or.inr (Or.inr (Or.inr hc))
        · exact Or.inr (Or.inl hc)
      · rcases sl.held o ho' ho k (hheld o ho' k hkv) hhold hc with hc' | hc'
        · exact Or.inr (Or.inr (Or.inr hc'))
        · exact Or.inr (Or.inl (hstats k hc'))
    · exact Or.inr (Or.inr (Or.inr (hnew k hkv hkw)))
  · have := hf.fresh.1 o.token (List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, hin', rfl⟩))
    exact absurd this (Nat.not_lt.mpr h1)

/-- A jump or a stored read-all fed: nothing of the screen moves. -/
theorem screen_feed {w : CounterWorld} {s : State} (hf : CtFlight w s) (h : CtScreen w s) (x : Input Token)
    (hb : x.benign) (hnv : ∀ keys, x ≠ .visible keys) (hns : ∀ k b, x ≠ .stats k b) (hnc : ∀ t r, x ≠ .committed t r)
    {W : CounterWorld} (hWv : W.visible = w.visible) (hWt : W.told = w.told) (hWc : W.chats = w.chats)
    (hWi : W.inbox = w.inbox) : CtScreen W (s.step x).state := by
  have sl := ct_step_live s x hf.ok hb
  obtain ⟨hvis, hcov⟩ := ct_step_visible s x hf.ok hb hnv
  have hconf : ∀ k, W.confirmedOf k = w.confirmedOf k := fun k => by
    simp [CounterWorld.confirmedOf, CounterWorld.chatOf, hWc]
  have hst : ∀ k, W.statsEnabled k = w.statsEnabled k := fun k => by
    simp [CounterWorld.statsEnabled, CounterWorld.chatOf, hWc, hWv, hWt]
  refine ⟨by rw [hvis, h.vis, hWv], ?_, ?_⟩
  · intro k hk
    rw [hWv] at hk
    rw [hconf, hst]
    rcases h.cover k hk with hc | hc | hc
    · exact Or.inl hc
    · exact Or.inr (Or.inl hc)
    · exact Or.inr (Or.inr (hcov (fun k e => hns k true e) hnc k (by rw [h.vis]; exact hk) hc))
  · exact commit_step hf h x sl (fun y hy => by rw [hWi] at hy; exact hy)
      (fun k _ _ => ⟨fun hc => by rw [hconf]; exact hc, fun hc => Or.inl (by rw [hst]; exact hc)⟩)
      (fun k hk hkw => absurd (by rw [hWv] at hk; exact hk) hkw) (fun k e => absurd e (hns k true))
      (fun o _ k hk => by rw [hvis, h.vis, ← hWv]; exact hk)

/-- A changed confirmed bit fed: the key is confirmed, or asked again (unsettled while a confirmation holds it). -/
theorem screen_stats {w : CounterWorld} {s : State} (hf : CtFlight w s) (h : CtScreen w s) (k : Key) (c : CtChat)
    (i : CounterIndex) (hc : w.chatOf k = some c) (hi : c.index = some i) (hkv : k ∈ w.visible) {W : CounterWorld}
    (hWv : W.visible = w.visible) (hWt : W.told = (k, i.confirmed) :: w.told.filter (·.1 != k))
    (hWc : W.chats = w.chats) (hWi : W.inbox = w.inbox) :
    CtScreen W (s.step (.stats k i.confirmed : Input Token)).state := by
  have hb : (Input.stats k i.confirmed : Input Token).benign := trivial
  have sl := ct_step_live s (.stats k i.confirmed) hf.ok hb
  obtain ⟨hvis, _⟩ := ct_step_visible s (.stats k i.confirmed) hf.ok hb (fun _ e => by cases e)
  have hconf : ∀ k, W.confirmedOf k = w.confirmedOf k := fun k => by
    simp [CounterWorld.confirmedOf, CounterWorld.chatOf, hWc]
  have hck : w.confirmedOf k = i.confirmed := by
    simp [CounterWorld.confirmedOf, hc, CtChat.confirmed, hi]
  have hst : ∀ k', k' ≠ k → W.statsEnabled k' = w.statsEnabled k' := fun k' hne => by
    have hf' : W.told.find? (·.1 == k') = w.told.find? (·.1 == k') := by
      rw [hWt, List.find?_cons]
      have : ((k, i.confirmed).1 == k') = false := by simp [Ne.symm hne]
      rw [this]
      exact find?_filter_of (fun e _ hek => by simp only [beq_iff_eq] at hek; simp [hek, hne])
    simp [CounterWorld.statsEnabled, CounterWorld.chatOf, hWc, hWv, hf']
  have hks : k ∈ s.visible := by rw [h.vis]; exact hkv
  refine ⟨by rw [hvis, h.vis, hWv], ?_, ?_⟩
  · intro k' hk'
    rw [hWv] at hk'
    rw [hconf]
    by_cases hkk : k' = k
    · subst hkk
      cases hb' : i.confirmed with
      | true => exact Or.inl (by rw [hck, hb'])
      | false =>
        right; right
        exact reAskLater_covers (H := Token) s k' hks hf.ok.base.ended hf.ok.base.backoff
    · rw [hst k' hkk]
      rcases h.cover k' hk' with hc' | hc' | hc'
      · exact Or.inl hc'
      · exact Or.inr (Or.inl hc')
      · right; right
        have hk's : k' ∈ s.visible := by rw [h.vis]; exact hk'
        cases i.confirmed with
        | true => exact onStatsTrue_covers (H := Token) s k k' hkk hk's hc'
        | false => exact (onStatsFalse_tr (H := Token) s k).cover k' hk's hc'
  · intro o ho keys hreq again ended hin k' hk' hkv'
    rw [hconf]
    rw [hWv] at hkv'
    by_cases hkk : k' = k
    · subst hkk
      cases hb' : i.confirmed with
      | true => exact Or.inr (Or.inl (by rw [hck, hb']))
      | false =>
        right; right; right
        rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
        · have hbusy : s.busy (.confirm k') = true := List.any_eq_true.mpr ⟨o, ho', by
            rw [hreq]; simp [Request.slots, Request.wants, Want.slot, hk']⟩
          exact reAskLater_ccov (H := Token) s k' hks hf.ok.base.ended hbusy
        · rw [hWi] at hin
          have := hf.fresh.1 o.token (List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, hin, rfl⟩))
          exact absurd this (Nat.not_lt.mpr h1)
    · rw [hst k' hkk]
      rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
      · rw [hWi] at hin
        rcases h.commit o ho' keys hreq again ended hin k' hk' hkv' with hc | hc | hc | hc
        · exact Or.inl hc
        · exact Or.inr (Or.inl hc)
        · exact Or.inr (Or.inr (Or.inl hc))
        · have hhold : o.request.slots.contains (.confirm k') = true := by
            rw [hreq]; simp [Request.slots, Request.wants, Want.slot, hk']
          rcases sl.held o ho' ho k' (by rw [hvis, h.vis]; exact hkv') hhold hc with hc' | hc'
          · exact Or.inr (Or.inr (Or.inr hc'))
          · injection hc' with e1; exact absurd e1.symm hkk
      · rw [hWi] at hin
        have := hf.fresh.1 o.token (List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, hin, rfl⟩))
        exact absurd this (Nat.not_lt.mpr h1)

/-- The screen changed: a key shown again keeps what it had, a key newly shown arrives. -/
theorem screen_show {w : CounterWorld} {s : State} (hf : CtFlight w s) (h : CtScreen w s) (keys : List Key)
    {W : CounterWorld} (hWv : W.visible = keys) (hWt : W.told = w.told) (hWc : W.chats = w.chats)
    (hWi : W.inbox = w.inbox) : CtScreen W (s.step (.visible keys : Input Token)).state := by
  have hb : (Input.visible keys : Input Token).benign := trivial
  have sl := ct_step_live s (.visible keys) hf.ok hb
  have hvis : (s.step (.visible keys : Input Token)).state.visible = keys := onVisible_visible s keys
  have hconf : ∀ k, W.confirmedOf k = w.confirmedOf k := fun k => by
    simp [CounterWorld.confirmedOf, CounterWorld.chatOf, hWc]
  have hst : ∀ k, k ∈ keys → w.statsEnabled k = true → W.statsEnabled k = true := fun k hk h' => by
    obtain ⟨c, i, hc, hi, _, hne⟩ := (statsEnabled_iff w k).mp h'
    refine (statsEnabled_iff W k).mpr ⟨c, i, by unfold CounterWorld.chatOf; rw [hWc]; exact hc, hi,
      by rw [hWv]; exact hk, by rw [hWt]; exact hne⟩
  refine ⟨by rw [hvis, hWv], ?_, ?_⟩
  · intro k hk
    rw [hWv] at hk
    rw [hconf]
    by_cases ha : k ∈ s.asked
    · have hkw : k ∈ w.visible := by rw [← h.vis]; exact hf.ok.base.asked k ha
      rcases h.cover k hkw with hc | hc | hc
      · exact Or.inl hc
      · exact Or.inr (Or.inl (hst k hk hc))
      · exact Or.inr (Or.inr (onVisible_covers s keys k hk fun _ => hc))
    · exact Or.inr (Or.inr (onVisible_covers s keys k hk fun h' => absurd h' ha))
  · intro o ho keys' hreq again ended hin k hk hkv
    rw [hconf]
    rw [hWi] at hin
    rw [hWv] at hkv
    rcases sl.run o ho with ⟨ho', _⟩ | ⟨h1, _, _⟩
    · by_cases hkw : k ∈ w.visible
      · rcases h.commit o ho' keys' hreq again ended hin k hk hkw with hc | hc | hc | hc
        · exact Or.inl hc
        · exact Or.inr (Or.inl hc)
        · exact Or.inr (Or.inr (Or.inl (hst k hkv hc)))
        · exact Or.inr (Or.inr (Or.inr (onVisible_ccov s keys k hkv hc)))
      · have ha : k ∉ s.asked := fun ha => hkw (by rw [← h.vis]; exact hf.ok.base.asked k ha)
        exact Or.inr (Or.inr (Or.inr (Or.inl (onVisible_arriving s keys k hkv ha))))
    · have := hf.fresh.1 o.token (List.mem_append_right _ (List.mem_filterMap.mpr ⟨_, hin, rfl⟩))
      exact absurd this (Nat.not_lt.mpr h1)

/-! ### A commit performed -/

theorem idx_foldl {α : Type} (f : CounterWorld → α → CounterWorld) (hf : ∀ acc x, IdxMono acc (f acc x)) :
    ∀ (l : List α) (acc : CounterWorld), IdxMono acc (l.foldl f acc)
  | [], acc => IdxMono.refl acc
  | x :: xs, acc => by simp only [List.foldl_cons]; exact (hf acc x).trans (idx_foldl f hf xs _)

theorem idx_writePage (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    IdxMono w (w.writePage k count top tc at') := by
  unfold CounterWorld.writePage
  apply idx_changeChat
  intro c
  have hw := idxF_writeAnswer .page count top tc at' c
  dsimp only
  split
  · split
    · exact ⟨hw.1, fun i hi => hw.2 i hi⟩
    · exact hw
  · exact hw

theorem idx_commitAnswer (w : CounterWorld) (t c : Token) : IdxMono w (w.commitAnswer t c) := by
  have h0 : IdxMono w { w with answered := w.answered.filter (·.1 != c) } := IdxMono.of_chats rfl
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · unfold CounterWorld.commitConfirm
    dsimp only
    exact h0.trans ((idx_foldl _ (fun acc r => by
      split
      · exact IdxMono.refl _
      · exact idx_writePage _ _ _ _ _ _) _ _).trans (IdxMono.of_chats rfl))
  · unfold CounterWorld.commitFill
    split
    · exact h0.trans (IdxMono.of_chats rfl)
    · split
      · exact h0.trans (IdxMono.of_chats rfl)
      · refine h0.trans ((idx_changeChat _ _ ?_).trans (IdxMono.of_chats rfl))
        intro c
        exact ⟨rfl, fun i hi => ⟨_, by simp only [CtChat.withIndex]; rw [hi]; rfl⟩⟩
  · unfold CounterWorld.commitRead
    split
    · exact h0.trans (IdxMono.of_chats rfl)
    · refine h0.trans ((idx_changeChat _ _ ?_).trans (IdxMono.of_chats rfl))
      intro c
      dsimp only
      refine ⟨by split <;> rfl, fun i hi => ?_⟩
      split
      · exact ⟨_, by simp only [CtChat.withIndex]; rw [hi]; rfl⟩
      · exact ⟨_, by simp only [CtChat.withIndex]; rw [hi]; rfl⟩
  · exact h0.trans (IdxMono.of_chats rfl)

theorem commitConfirm_shape (w : CounterWorld) (t : Token) (rows : List CtRow) :
    ∃ (W' : CounterWorld) (raced : List Key), KeepsParts w W' ∧
      w.commitConfirm t rows = W'.committed t (.done (raced ++ (rows.filter fun r =>
        !raced.contains r.key && !((W'.chatOf r.key).map (·.confirmed)).getD false).map (·.key)) []) := by
  refine ⟨_, _, keeps_foldl _ ?_ _ _, rfl⟩
  intro acc r
  split
  · exact KeepsParts.refl _
  · exact keeps_writePage ..

/-- A confirmation's commit: every key of its rows is asked again or confirmed. -/
theorem commitConfirm_covers (w : CounterWorld) (t : Token) (rows : List CtRow) :
    ∃ again, (w.commitConfirm t rows).inbox = w.inbox ++ [.committed t (.done again [])] ∧
      ∀ r ∈ rows, r.key ∈ again ∨ (w.commitConfirm t rows).confirmedOf r.key = true := by
  obtain ⟨W', raced, hk, heq⟩ := commitConfirm_shape w t rows
  rw [heq]
  refine ⟨raced ++ (rows.filter fun r =>
    !raced.contains r.key && !((W'.chatOf r.key).map (·.confirmed)).getD false).map (·.key), ?_, ?_⟩
  · show W'.inbox ++ _ = _
    rw [hk.inbox]
  intro r hr
  by_cases hrc : raced.contains r.key = true
  · exact Or.inl (List.mem_append_left _ (List.contains_iff_mem.mp hrc))
  · by_cases hcf : ((W'.chatOf r.key).map (·.confirmed)).getD false = true
    · exact Or.inr hcf
    · left
      apply List.mem_append_right
      rw [Bool.not_eq_true] at hrc hcf
      exact List.mem_map.mpr ⟨r, List.mem_filter.mpr ⟨hr, by rw [hrc, hcf]; rfl⟩, rfl⟩

theorem commitAnswer_eq_confirm {w : CounterWorld} {t c c' : Token} {rows : List CtRow}
    (hf : w.answered.find? (·.1 == c) = some (c', .confirm rows)) :
    w.commitAnswer t c = ({ w with answered := w.answered.filter (·.1 != c) } : CounterWorld).commitConfirm t rows := by
  unfold CounterWorld.commitAnswer
  rw [hf]

/-- The commit of a confirmation performed: its keys are asked again or confirmed by what it wrote. -/
theorem perform_commit_confirm {w : CounterWorld} {s : State} (hf : CtFlight w s) {l1 l2 : List (Effect Token)}
    {t : Token} {p : Plan Token} (he : w.effects = l1 ++ .commit t p :: l2) {o : Op} (ho : o ∈ s.running)
    (htok : o.token = t) {keys : List Key} (hreq : o.request = .confirm keys) :
    ∃ ag, ({ w with effects := l1 ++ l2 }.performEffect (.commit t p)).inbox = w.inbox ++ [.committed t (.done ag [])] ∧
      ∀ k ∈ keys, k ∈ ag ∨ ({ w with effects := l1 ++ l2 }.performEffect (.commit t p)).confirmedOf k = true := by
  have parts := opToks_parts hf.nodup
  have hew : Effect.commit t p ∈ w.effects := by rw [he]; simp
  have hte : t ∈ w.effects.filterMap effOpTok := List.mem_filterMap.mpr ⟨_, hew, rfl⟩
  have hv := hf.ev o ho
  unfold CtEv at hv
  -- the operation commits, and this is its commit
  have hpc : ∃ c, p = o.request.plan c ∧ ∃ a, (c, a) ∈ w.answered := by
    cases hst : o.stage <;> simp only [hst] at hv
    · rcases hv with hv | ⟨vs, hv⟩ | ⟨e', hv⟩ | ⟨hv, _⟩
      · have := ct_eq_of_nodup_filterMap parts.1 hv hew (by rw [htok]; rfl) rfl
        cases this
      · exact absurd (List.mem_map.mpr ⟨_, hv, htok⟩) (parts.2.2.2.1 t hte)
      · exact absurd (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩) (parts.2.2.2.2.1 t hte)
      · exact absurd (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩) (parts.2.2.2.2.1 t hte)
    · rcases hv with ⟨c, hc, a, ha⟩ | ⟨r, hr⟩
      · have := ct_eq_of_nodup_filterMap parts.1 hc hew (by rw [htok]; rfl) rfl
        injection this with _ h2
        exact ⟨c, h2.symm, a, ha⟩
      · exact absurd (List.mem_filterMap.mpr ⟨_, hr, by rw [htok]; rfl⟩) (parts.2.2.2.2.1 t hte)
  obtain ⟨c, hp, a, ha⟩ := hpc
  have hew' := hew
  rw [hp] at hew'
  rw [hreq] at hp
  subst hp
  -- its record
  have hfind : (w.answered.find? (·.1 == c)).isSome = true :=
    List.find?_isSome.mpr ⟨(c, a), ha, by simp⟩
  obtain ⟨b, hb⟩ := Option.isSome_iff_exists.mp hfind
  have hb1 : b.1 = c := by simpa using List.find?_some hb
  have hbm := List.mem_of_find?_eq_some hb
  have hfit := (hf.recs b hbm o ho).2 (by rw [hb1, htok]; exact hew')
  rw [hreq] at hfit
  obtain ⟨rows, hrows, hkeys⟩ := hfit
  obtain ⟨c', a'⟩ := b
  simp only at hb1 hrows
  subst hb1 hrows
  show ∃ ag, (({ w with effects := l1 ++ l2 } : CounterWorld).commitAnswer t c').inbox = _ ∧
    ∀ k ∈ keys, k ∈ ag ∨ (({ w with effects := l1 ++ l2 } : CounterWorld).commitAnswer t c').confirmedOf k = true
  rw [commitAnswer_eq_confirm (w := { w with effects := l1 ++ l2 }) hb]
  obtain ⟨ag, hin, hcov⟩ := commitConfirm_covers
    ({ w with effects := l1 ++ l2, answered := w.answered.filter (·.1 != c') }) t rows
  refine ⟨ag, hin, ?_⟩
  intro k hk
  rw [← hkeys] at hk
  obtain ⟨r, hr, rfl⟩ := List.mem_map.mp hk
  exact hcov r hr

theorem screen_transfer' {w w' : CounterWorld} {s : State} (h : CtScreen w s) (hv : w'.visible = w.visible)
    (htold : w'.told = w.told) (hidx : IdxMono w w')
    (hin : ∀ o ∈ s.running, ∀ keys, o.request = .confirm keys → ∀ again ended,
      Input.committed o.token (.done again ended) ∈ w'.inbox → Input.committed o.token (.done again ended) ∈ w.inbox ∨
        ∀ k ∈ keys, k ∈ again ∨ w'.confirmedOf k = true) :
    CtScreen (CounterWorld.noteStats w w') s := by
  refine ⟨by rw [h.vis]; exact hv.symm, ?_, ?_⟩
  · intro k hk
    have hk' : k ∈ w.visible := by rw [← hv]; exact hk
    rcases h.cover k hk' with hc | hc | hc
    · exact (stats_transfer hv htold hidx hk' (Or.inl hc)).elim Or.inl (fun h => Or.inr (Or.inl h))
    · exact (stats_transfer hv htold hidx hk' (Or.inr hc)).elim Or.inl (fun h => Or.inr (Or.inl h))
    · exact Or.inr (Or.inr hc)
  · intro o ho keys hreq again ended hin' k hk hkv
    have hkv' : k ∈ w.visible := by rw [← hv]; exact hkv
    rcases hin o ho keys hreq again ended hin' with hold | hnew
    · rcases h.commit o ho keys hreq again ended hold k hk hkv' with hc | hc | hc | hc
      · exact Or.inl hc
      · exact (stats_transfer hv htold hidx hkv' (Or.inl hc)).elim (fun h => Or.inr (Or.inl h))
          (fun h => Or.inr (Or.inr (Or.inl h)))
      · exact (stats_transfer hv htold hidx hkv' (Or.inr hc)).elim (fun h => Or.inr (Or.inl h))
          (fun h => Or.inr (Or.inr (Or.inl h)))
      · exact Or.inr (Or.inr (Or.inr hc))
    · rcases hnew k hk with hc | hc
      · exact Or.inl hc
      · exact Or.inr (Or.inl hc)

theorem screen_perform {w : CounterWorld} {s : State} (hf : CtFlight w s) (h : CtScreen w s) {i : Nat}
    {e : Effect Token} (hi : w.effects[i]? = some e) :
    CtScreen (CounterWorld.noteStats w ({ w with effects := w.effects.eraseIdx i }.performEffect e)) s := by
  obtain ⟨l1, l2, he, hei⟩ := split_at hi
  rw [hei]
  cases e with
  | send t r => exact screen_transfer h rfl rfl (IdxMono.of_chats rfl) (fun _ _ _ hm => hm)
  | startTimer t ms => exact screen_transfer h rfl rfl (IdxMono.of_chats rfl) (fun _ _ _ hm => hm)
  | cancel t => exact absurd rfl (hf.noCancel _ (by rw [he]; simp) t)
  | commit t p =>
    have hparts : (({ w with effects := l1 ++ l2 } : CounterWorld).performEffect (.commit t p)).visible = w.visible ∧
        (({ w with effects := l1 ++ l2 } : CounterWorld).performEffect (.commit t p)).told = w.told ∧
        IdxMono w (({ w with effects := l1 ++ l2 } : CounterWorld).performEffect (.commit t p)) ∧
        ∃ ag, (({ w with effects := l1 ++ l2 } : CounterWorld).performEffect (.commit t p)).inbox =
          w.inbox ++ [.committed t (.done ag [])] := by
      have hc : ∀ c, (({ w with effects := l1 ++ l2 } : CounterWorld).commitAnswer t c).visible = w.visible ∧
          (({ w with effects := l1 ++ l2 } : CounterWorld).commitAnswer t c).told = w.told ∧
          IdxMono w (({ w with effects := l1 ++ l2 } : CounterWorld).commitAnswer t c) ∧
          ∃ ag, (({ w with effects := l1 ++ l2 } : CounterWorld).commitAnswer t c).inbox =
            w.inbox ++ [.committed t (.done ag [])] := by
        intro c
        obtain ⟨_, _, _, _, hin, _, hv, ht⟩ := commitAnswer_parts ({ w with effects := l1 ++ l2 }) t c
        exact ⟨hv, ht, (IdxMono.of_chats (w' := { w with effects := l1 ++ l2 }) rfl).trans
          (idx_commitAnswer { w with effects := l1 ++ l2 } t c), hin⟩
      cases p with
      | confirmed keys c => exact hc c
      | filled k lo hi c => exact hc c
      | read k v c => exact hc c
      | rejected r er => exact ⟨rfl, rfl, IdxMono.of_chats rfl, [], rfl⟩
    obtain ⟨hv, ht, hidx, ag, hin⟩ := hparts
    refine screen_transfer' h hv ht hidx ?_
    intro o ho keys hreq again ended hm
    rw [hin] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact Or.inl hm
    · right
      simp only [List.mem_singleton, Input.committed.injEq, CommitResult.done.injEq] at hm
      obtain ⟨htok, hag, _⟩ := hm
      obtain ⟨ag', hin', hcov⟩ := perform_commit_confirm hf he ho htok hreq
      rw [hin] at hin'
      have : ag = ag' := by
        have := List.append_cancel_left hin'
        simp only [List.cons.injEq, Input.committed.injEq, CommitResult.done.injEq] at this
        exact this.1.2.1
      rw [hag, this]
      exact hcov

/-! ### Changes of the chats alone; the launch and the kill -/

theorem idxF_of {f : CtChat → CtChat}
    (h : ∀ c, (f c).key = c.key ∧ ((f c).index.isSome = true ∨ (f c).index = c.index ∨
      ∃ g : CounterIndex → CounterIndex, (f c).index = c.index.map g)) : IdxF f := by
  intro c
  refine ⟨(h c).1, fun i hi => ?_⟩
  rcases (h c).2 with h1 | h1 | ⟨g, h1⟩
  · exact Option.isSome_iff_exists.mp h1
  · exact ⟨i, by rw [h1, hi]⟩
  · exact ⟨g i, by rw [h1, hi]; rfl⟩

theorem idxF_applyPush (p : CtPush) : IdxF (fun c => CounterWorld.applyPush c p) := by
  apply idxF_of
  intro c
  obtain ⟨hk, _, _, _, hi, _, _⟩ := CtChat.applyPushPre_parts c p
  rw [CtChat.applyPush_eq]
  split
  · exact ⟨by simp [CtChat.withIndex, hk], Or.inr (Or.inr ⟨CtChat.keptStep p, by simp [CtChat.withIndex, hi]⟩)⟩
  · split
    · exact ⟨by simp [CtChat.withIndex, hk], Or.inr (Or.inr ⟨(·.setMember p.id true), by simp [CtChat.withIndex, hi]⟩)⟩
    · exact ⟨by simp [CtChat.withIndex, hk], Or.inr (Or.inr ⟨(·.setMember p.id false), by simp [CtChat.withIndex, hi]⟩)⟩
    · exact ⟨by simp [CtChat.withIndex, hk], Or.inr (Or.inr ⟨(·.delete p.id), by simp [CtChat.withIndex, hi]⟩)⟩

theorem noteStats_nil {w X : CounterWorld} (h : X.told = []) : CounterWorld.noteStats w X = X := by
  unfold CounterWorld.noteStats
  cases X
  simp only at h
  subst h
  rfl

/-- A move of the chats alone keeps the invariant: the host's stats view feeds a bit that moved. -/
theorem lInv_chats {w w1 : CounterWorld} (h : CtLInv w) (hk : KeepsParts w w1) (hidx : IdxMono w w1) :
    CtLInv (CounterWorld.noteStats w w1) := by
  unfold CtLInv at h ⊢
  show match w1.core with
    | some s => CtFlight (CounterWorld.noteStats w w1) s ∧ CtScreen (CounterWorld.noteStats w w1) s
    | none => (CounterWorld.noteStats w w1).Idle
  rw [hk.core]
  cases hc : w.core with
  | none =>
    rw [hc] at h
    obtain ⟨he, hr, ha, hi, ht, htold⟩ := h
    exact ⟨by rw [← he]; exact hk.effects, by rw [← hr]; exact hk.requests, by rw [← ha]; exact hk.answered,
      by rw [← hi]; exact hk.inbox, by rw [← ht]; exact hk.timers,
      by show w1.told.filter _ = []; rw [hk.told, htold]; rfl⟩
  | some s =>
    rw [hc] at h
    exact ⟨h.1.of_eq hk.effects hk.requests hk.answered hk.inbox hk.timers,
      screen_transfer h.2 hk.visible hk.told hidx (fun _ _ _ hm => by rw [← hk.inbox]; exact hm)⟩

theorem idle_killed (w : CounterWorld) : CtLInv w.killed := ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem initial_noTimer (t : Token) : ¬ (Counters.initial : State).HasTimer t := by
  simp [State.HasTimer, Counters.initial]

/-- A machine launched over nothing in flight: the keys shown before its start arrive. -/
theorem lInv_launched {w : CounterWorld} (h : w.Idle) : CtLInv w.launched := by
  unfold CounterWorld.launched
  dsimp only
  have hf0 : CtFlight { w with core := some Counters.initial } Counters.initial :=
    (idle_flight h ct_initial_ok rfl initial_noTimer).of_eq rfl rfl rfl rfl rfl
  split
  · rename_i hemp
    show CtFlight _ _ ∧ CtScreen _ _
    refine ⟨hf0, ⟨?_, ?_, ?_⟩⟩
    · show [] = w.visible; exact (List.isEmpty_iff.mp hemp).symm
    · intro k hk; rw [List.isEmpty_iff.mp hemp] at hk; cases hk
    · intro o ho; cases ho
  · show CtFlight _ _ ∧ CtScreen _ _
    have hi : w.inbox = [] := h.2.2.2.1
    refine ⟨flight_step hf0 (.visible w.visible) trivial (fun _ _ e => by cases e) w.inbox (List.Sublist.refl _)
      (fun y hy _ => hy) (fun _ e => by cases e) (fun _ e => by cases e) rfl rfl rfl rfl rfl, ⟨?_, ?_, ?_⟩⟩
    · exact onVisible_visible _ _
    · intro k hk
      exact Or.inr (Or.inr (onVisible_covers _ w.visible k hk fun ha => by simp [Counters.initial] at ha))
    · intro o ho
      have : (Counters.initial.step (.visible w.visible : Input Token)).state.running = [] := by
        obtain ⟨q, c, n, hF⟩ := onVisible_state (H := Token) Counters.initial w.visible
        show (Counters.initial.onVisible w.visible : Stepped Token).state.running = []
        rw [hF]; rfl
      rw [this] at ho; cases ho

/-! ### Every move -/

theorem lInv_of {w : CounterWorld} {s : State} (hc : w.core = some s) (hf : CtFlight w s) (hs : CtScreen w s) :
    CtLInv w := by
  unfold CtLInv; rw [hc]; exact ⟨hf, hs⟩

theorem CtFlight.note {X : CounterWorld} {s : State} (h : CtFlight X s) (w : CounterWorld) :
    CtFlight (CounterWorld.noteStats w X) s := h.of_eq rfl rfl rfl rfl rfl

theorem ct_feed_some {w : CounterWorld} {s : State} (hc : w.core = some s) (x : Input Token) :
    w.feed x = { w with core := some (s.step x).state, effects := w.effects ++ (s.step x).effects.toList } := by
  unfold CounterWorld.feed; rw [hc]

theorem idx_answerRequest (w : CounterWorld) (q : Token × Request × List (Key × Option Nat)) :
    IdxMono w (w.answerRequest q) := by
  unfold CounterWorld.answerRequest
  split
  · exact IdxMono.of_chats (by rfl)
  · exact IdxMono.of_chats (by rfl)
  · refine (idx_update w _ ?_).trans (IdxMono.of_chats (by rfl))
    exact idxF_of fun c => ⟨rfl, Or.inr (Or.inl rfl)⟩

theorem keeps_event (w : CounterWorld) (k : Key) (id : Nat) (kind : PushKind) (d : Bool) (f : List Nat → List Nat) :
    KeepsParts w (w.event k id kind d f) ∧ IdxMono w (w.event k id kind d f) := by
  unfold CounterWorld.event
  dsimp only
  split
  · refine ⟨⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩, (idx_update w k ?_).trans (IdxMono.of_chats (by rfl))⟩
    exact idxF_of fun c => ⟨rfl, Or.inr (Or.inl rfl)⟩
  · refine ⟨⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩, (idx_update w k ?_).trans (IdxMono.of_chats (by rfl))⟩
    exact idxF_of fun c => ⟨rfl, Or.inr (Or.inl rfl)⟩

theorem keeps_resetKey (w : CounterWorld) (k : Key) : KeepsParts w (w.resetKey k) ∧ IdxMono w (w.resetKey k) := by
  unfold CounterWorld.resetKey
  exact ⟨keeps_changeChat _ _ _, idx_changeChat _ _
    (fun c => idxF_writeAnswer .reset c.server.length c.top (c.server.contains c.top) w.seq c)⟩

theorem keeps_unconfirmKey (w : CounterWorld) (k : Key) :
    KeepsParts w (w.unconfirmKey k) ∧ IdxMono w (w.unconfirmKey k) := by
  unfold CounterWorld.unconfirmKey
  exact ⟨keeps_changeChat _ _ _, idx_changeChat _ _ (idxF_withIndex _)⟩

theorem keeps_resetListed (w : CounterWorld) (peers : List PeerId) :
    KeepsParts w (w.resetListed peers) ∧ IdxMono w (w.resetListed peers) := by
  unfold CounterWorld.resetListed
  refine ⟨keeps_foldl _ (fun acc c => ?_) _ _, idx_foldl _ (fun acc c => ?_) _ _⟩
  · split
    · exact (keeps_resetKey _ _).1
    · exact (keeps_unconfirmKey _ _).1
  · split
    · exact (keeps_resetKey _ _).2
    · exact (keeps_unconfirmKey _ _).2

theorem idle_keeps {w w1 : CounterWorld} (h : w.Idle) (hk : KeepsParts w w1) : w1.Idle := by
  obtain ⟨he, hr, ha, hi, ht, htold⟩ := h
  exact ⟨hk.effects.trans he, hk.requests.trans hr, hk.answered.trans ha, hk.inbox.trans hi, hk.timers.trans ht,
    hk.told.trans htold⟩

theorem inbox_hgone {w : CounterWorld} (hn : w.opToks.Nodup) {i : Nat} {x : Input Token} (hi : w.inbox[i]? = some x) :
    ∀ t, inOpTok x = some t → ∀ y ∈ w.inbox.eraseIdx i, inOpTok y ≠ some t := by
  intro t ht y hy hyt
  obtain ⟨l1, l2, hl, hle⟩ := split_at hi
  have hnd := (opToks_parts hn).2.2.1
  rw [hl] at hnd
  simp only [List.filterMap_append, List.filterMap_cons, ht] at hnd
  rw [hle] at hy
  have hm : t ∈ l1.filterMap inOpTok ++ l2.filterMap inOpTok := by
    rcases List.mem_append.mp hy with hy | hy
    · exact List.mem_append_left _ (List.mem_filterMap.mpr ⟨y, hy, hyt⟩)
    · exact List.mem_append_right _ (List.mem_filterMap.mpr ⟨y, hy, hyt⟩)
  exact not_mem_of_nodup_middle hnd hm

theorem inbox_hkeep {l : List (Input Token)} {i : Nat} {x : Input Token} (hi : l[i]? = some x) :
    ∀ y ∈ l, y ≠ x → y ∈ l.eraseIdx i := by
  intro y hy hne
  obtain ⟨l1, l2, hl, hle⟩ := split_at hi
  rw [hle]; rw [hl] at hy
  rcases mem_split hy with h | h
  · exact absurd h hne
  · exact h

theorem commit_append_left {l : List (Input Token)} {y : Input Token} (hy : ∀ t r, y ≠ .committed t r) :
    ∀ t again ended, Input.committed t (.done again ended) ∈ l ++ [y] → Input.committed t (.done again ended) ∈ l := by
  intro t again ended hm
  rcases List.mem_append.mp hm with hm | hm
  · exact hm
  · exact absurd (List.mem_singleton.mp hm).symm (hy t _)

/-- A move of the machine's host on input `x` (not from the inbox): a feed. -/
theorem lInv_feed {w w0 : CounterWorld} {s : State} (hc : w0.core = some s) (hf : CtFlight w0 s)
    (hch : w0.chats = w.chats) (x : Input Token) (hb : x.benign) (hnx : inOpTok x = none)
    (hcx : ∀ t c, x ≠ .answered t (.answered c))
    (hs : CtScreen { w0 with core := some (s.step x).state, effects := w0.effects ++ (s.step x).effects.toList }
      (s.step x).state) : CtLInv (CounterWorld.noteStats w (w0.feed x)) := by
  rw [ct_feed_some hc x, noteStats_id (by exact hch)]
  refine lInv_of rfl ?_ hs
  exact flight_step hf x hb (fun t c e => absurd e (hcx t c)) w0.inbox (List.Sublist.refl _) (fun y hy _ => hy)
    (fun t ht => by rw [hnx] at ht; cases ht) (fun t ht => by rw [hnx] at ht; cases ht) rfl rfl rfl rfl rfl

theorem lInv_noteStats_id {w W : CounterWorld} (h : CtLInv W) (hc : W.chats = w.chats) :
    CtLInv (CounterWorld.noteStats w W) := by
  rw [noteStats_id hc]; exact h

/-- Every move of the counters' world keeps the invariant. -/
theorem ctLInv_next {w w1 : CounterWorld} (hL : CtLInv w) {c : CtChoice} (hn : w.next c = some w1) :
    CtLInv (CounterWorld.noteStats w w1) := by
  have run : ∀ s, w.core = some s → CtFlight w s ∧ CtScreen w s := fun s hc => by
    unfold CtLInv at hL; rw [hc] at hL; exact hL
  have idle : w.core = none → w.Idle := fun hc => by unfold CtLInv at hL; rw [hc] at hL; exact hL
  cases c with
  | perform i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, hi, rfl⟩ := hn
    rcases Option.eq_none_or_eq_some w.core with hcore | ⟨s, hcore⟩
    · rw [(idle hcore).1] at hi; simp at hi
    · obtain ⟨hf, hs⟩ := run s hcore
      exact lInv_of (by exact (CounterWorld.performEffect_core _ e).trans hcore) ((flight_perform hf hi).note w)
        (screen_perform hf hs hi)
  | answer i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨q, hi, rfl⟩ := hn
    rcases Option.eq_none_or_eq_some w.core with hcore | ⟨s, hcore⟩
    · rw [(idle hcore).2.1] at hi; simp at hi
    · obtain ⟨hf, hs⟩ := run s hcore
      obtain ⟨q1, q2, hq, hqe⟩ := split_at hi
      obtain ⟨t, r, vs⟩ := q
      obtain ⟨ans, hfit, ha, hin, he, hr, ht, hc, hv, htold⟩ :=
        answerRequest_parts ({ w with requests := w.requests.eraseIdx i }) (t, r, vs)
      refine lInv_of (by exact hc.trans hcore) ((flight_answer hf hq (.answered t) [(t, ans)] ?_ ?_ (fun _ _ => rfl) rfl he
        (hr.trans hqe) ha hin
        ht).note w) ?_
      · intro b hb
        rw [List.mem_singleton.mp hb]; exact ⟨rfl, hfit⟩
      · intro _; exact ⟨(t, ans), List.mem_singleton_self _, rfl⟩
      · refine screen_transfer hs hv htold ((IdxMono.of_chats (by rfl)).trans (idx_answerRequest _ _)) ?_
        intro t' ag en hm
        rw [hin] at hm
        exact commit_append_left (fun _ _ e => by cases e) t' ag en hm
  | fail i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨q, hi, rfl⟩ := hn
    rcases Option.eq_none_or_eq_some w.core with hcore | ⟨s, hcore⟩
    · rw [(idle hcore).2.1] at hi; simp at hi
    · obtain ⟨hf, hs⟩ := run s hcore
      obtain ⟨q1, q2, hq, hqe⟩ := split_at hi
      obtain ⟨t, r, vs⟩ := q
      have hfl : CtFlight
          { w with requests := w.requests.eraseIdx i, inbox := w.inbox ++ [.answered t (.failed .transient)] } s :=
        flight_answer hf hq (.failed .transient) [] (fun b hb => by cases hb) (fun e => by cases e)
          (fun b hb => by cases hb) (by rfl) rfl hqe
          (List.append_nil _).symm rfl rfl
      refine lInv_of (by exact hcore) (hfl.note w) ?_
      exact screen_transfer hs rfl rfl (IdxMono.of_chats (by rfl)) (commit_append_left (fun _ _ e => by cases e))
  | deliver i =>
    simp only [CounterWorld.next] at hn
    rcases Option.eq_none_or_eq_some w.core with hcore | ⟨s, hcore⟩
    · rw [if_neg (by rw [hcore]; simp)] at hn; cases hn
    · obtain ⟨hf, hs⟩ := run s hcore
      rw [if_pos (by rw [hcore]; rfl)] at hn
      simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, hi, rfl⟩ := hn
      have hxw : x ∈ w.inbox := List.mem_of_getElem? hi
      have hok := hf.inbox x hxw
      rw [ct_feed_some (w := { w with inbox := w.inbox.eraseIdx i }) (s := s) hcore x]
      refine lInv_noteStats_id ?_ (by rfl)
      refine lInv_of rfl ?_ ?_
      · exact flight_step hf x hok.benign hok.content (w.inbox.eraseIdx i) (List.eraseIdx_sublist _ _)
          (inbox_hkeep hi) (inbox_hgone hf.nodup hi) (fun _ _ => hxw) rfl rfl rfl rfl rfl
      · exact screen_deliver hf hs x hxw (w.inbox.eraseIdx i) (List.eraseIdx_sublist _ _) rfl rfl rfl rfl
  | fire i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨t, hi, rfl⟩ := hn
    rcases Option.eq_none_or_eq_some w.core with hcore | ⟨s, hcore⟩
    · rw [(idle hcore).2.2.2.2.1] at hi; simp at hi
    · obtain ⟨hf, hs⟩ := run s hcore
      exact lInv_of (by exact hcore) ((flight_fire hf hi).note w)
        (screen_transfer hs rfl rfl (IdxMono.of_chats (by rfl)) (commit_append_left (fun _ _ e => by cases e)))
  | push i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, _, rfl⟩ := hn
    exact lInv_chats hL ((⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩ :
      KeepsParts w { w with pushes := w.pushes.eraseIdx i }).trans (keeps_changeChat _ _ _))
      ((IdxMono.of_chats (by rfl)).trans (idx_changeChat _ _ (idxF_applyPush p)))
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        refine lInv_chats hL ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
          ((idx_update w k ?_).trans (IdxMono.of_chats (by rfl)))
        exact idxF_of fun c => ⟨rfl, Or.inr (Or.inr ⟨_, rfl⟩)⟩
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i core c0 hcore _
      split at hn
      · rename_i v _
        split at hn
        · cases hn
        · cases hn
          obtain ⟨hf, hs⟩ := run core hcore
          exact lInv_feed hcore hf rfl (.readAll k v) trivial rfl (fun _ _ e => by cases e)
            (screen_feed hf hs (.readAll k v) trivial (fun _ e => by cases e) (fun _ _ e => by cases e)
              (fun _ _ e => by cases e) rfl rfl rfl rfl)
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i core c0 hcore hc0
      split at hn
      · rename_i i hi
        split at hn
        · rename_i hcond
          cases hn
          obtain ⟨hf, hs⟩ := run core hcore
          simp only [Bool.and_eq_true, List.contains_iff_mem] at hcond
          exact lInv_feed (w0 := { w with told := (k, i.confirmed) :: w.told.filter (·.1 != k) }) hcore
            (hf.of_eq rfl rfl rfl rfl rfl) rfl (.stats k i.confirmed) trivial rfl (fun _ _ e => by cases e)
            (screen_stats hf hs k c0 i hc0 hi hcond.1 rfl rfl rfl rfl)
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact lInv_chats hL (keeps_event ..).1 (keeps_event ..).2
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact lInv_chats hL (keeps_event ..).1 (keeps_event ..).2
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact lInv_chats hL (keeps_event ..).1 (keeps_event ..).2
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
          refine lInv_chats hL (keeps_changeChat _ _ _) (idx_changeChat _ _ ?_)
          exact idxF_of fun c => ⟨rfl, Or.inr (Or.inr ⟨_, rfl⟩)⟩
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    refine lInv_chats hL (keeps_update _ _ _) (idx_update _ _ ?_)
    exact idxF_of fun c => ⟨rfl, Or.inl rfl⟩
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn
      rcases Option.eq_none_or_eq_some w.core with hcore | ⟨s, hcore⟩
      · have hI := idle hcore
        have hfe : ({ w with visible := keys } : CounterWorld).feed (.visible keys) = { w with visible := keys } := by
          unfold CounterWorld.feed
          rw [show ({ w with visible := keys } : CounterWorld).core = none from hcore]
        rw [hfe]
        unfold CtLInv
        show match w.core with
          | some s => CtFlight (CounterWorld.noteStats w { w with visible := keys }) s ∧
              CtScreen (CounterWorld.noteStats w { w with visible := keys }) s
          | none => (CounterWorld.noteStats w { w with visible := keys }).Idle
        rw [hcore]
        exact ⟨hI.1, hI.2.1, hI.2.2.1, hI.2.2.2.1, hI.2.2.2.2.1,
          by show w.told.filter _ = []; rw [hI.2.2.2.2.2]; rfl⟩
      · obtain ⟨hf, hs⟩ := run s hcore
        exact lInv_feed (w0 := { w with visible := keys }) hcore (hf.of_eq rfl rfl rfl rfl rfl) rfl (.visible keys)
          trivial rfl (fun _ _ e => by cases e) (screen_show hf hs keys rfl rfl rfl rfl)
    · cases hn
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i core c0 hcore _
      split at hn
      · rename_i h0 _
        cases hn
        obtain ⟨hf, hs⟩ := run core hcore
        exact lInv_feed hcore hf rfl (.jump k h0.1 h0.2) trivial rfl (fun _ _ e => by cases e)
          (screen_feed hf hs (.jump k h0.1 h0.2) trivial (fun _ e => by cases e) (fun _ _ e => by cases e)
            (fun _ _ e => by cases e) rfl rfl rfl rfl)
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact lInv_chats hL (keeps_writePage ..) (idx_writePage _ _ _ _ _ _)
  | reset k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact lInv_chats hL (keeps_resetKey ..).1 (keeps_resetKey ..).2
  | lose i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, _, rfl⟩ := hn
    refine lInv_chats hL ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      ((IdxMono.of_chats (by rfl)).trans (idx_update _ _ ?_))
    exact idxF_of fun c => ⟨rfl, Or.inr (Or.inl rfl)⟩

/-! ### The M3 moves; every reachable world -/

theorem idle_of_core {w : CounterWorld} (hL : CtLInv w) (hc : w.core = none) : w.Idle := by
  unfold CtLInv at hL; rw [hc] at hL; exact hL

theorem lInv_launched_noted {w X : CounterWorld} (hI : X.Idle) : CtLInv (CounterWorld.noteStats w X.launched) := by
  have ht : X.launched.told = [] := by
    unfold CounterWorld.launched
    dsimp only
    split
    · exact hI.2.2.2.2.2
    · unfold CounterWorld.feed; exact hI.2.2.2.2.2
  rw [noteStats_nil ht]
  exact lInv_launched hI

/-- What an M3 move does to the counters keeps the invariant: a kill drops the machine and everything in flight; a launch
starts one over nothing in flight; the resets write chats. -/
theorem ctLInv_afterMain {w : UWorld} (ti : UInv w) (hL : CtLInv w.ct) {c : Choice} {m : World}
    (hm : w.main.next c = some m) : CtLInv (w.ct.noteStats (w.ct.afterMain w.main c)) := by
  unfold CounterWorld.afterMain
  split
  · rw [noteStats_nil rfl]; exact idle_killed _
  · split
    · rename_i hst
      have hcn : w.ct.core = none := by
        simp only [World.next] at hm
        split at hm
        · rename_i hnone'
          have := ti.link
          rw [Option.isNone_iff_eq_none.mp hnone'] at this
          simpa using this
        · cases hm
      exact lInv_launched_noted (idle_of_core hL hcn)
    · rw [noteStats_id rfl]; exact hL
  · split
    · split
      · exact lInv_chats hL (keeps_resetListed _ _).1 (keeps_resetListed _ _).2
      · rw [noteStats_id rfl]; exact hL
    · rw [noteStats_id rfl]; exact hL
  · split
    · split
      · rename_i hn
        have hcn : w.ct.core = none := by
          have := ti.link
          rw [Option.isNone_iff_eq_none.mp hn] at this
          simpa using this
        exact lInv_launched_noted (idle_keeps (idle_of_core hL hcn) (keeps_resetListed _ _).1)
      · rw [noteStats_id rfl]; exact hL
    · rw [noteStats_id rfl]; exact hL
  · rw [noteStats_id rfl]; exact hL

theorem ctLInv_step {w w' : UWorld} (ti : UInv w) (hL : CtLInv w.ct) (hs : UStep w w') : CtLInv w'.ct := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    exact ctLInv_afterMain ti hL hm
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    exact ctLInv_next hL hct0

/-- The counters' liveness invariant holds of every reachable world. -/
theorem ctLInv_always {w : UWorld} (h : UReachable w) : CtLInv w.ct := by
  induction h with
  | initial _ _ _ _ _ chats => exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
  | fresh _ _ _ _ _ _ chats => exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
  | step hr hs ih => exact ctLInv_step (uInv_always hr) ih hs

end Model

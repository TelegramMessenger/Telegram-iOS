import Proofs.Counters.Liveness

/-!
The read-alls held (unread counters plan 4, Task 6): a read-all of a key is asked only while the store holds one, so its
answer, which clears the key's server, never meets a snapshot of the key its commit could still write (the snapshots wait
for the read-all's commit, which moves the version). The machine's side (`RAM`): every read-all it wants or runs at its
request at most the stored version, a committing one too, its running read-alls one per key and each at most its key's
index version, its read-all wants one per key, each newer than a running read-all of its key. The world's (`CtRA`): a
stored read-all at most its key's index version. `ctRA_always`: every reachable world has both.
-/

namespace Model

open SyncCore SyncCore.Counters

def raKeyW : Want → Option Key
  | .readAll k _ => some k
  | _ => none

def raKeyR : Request → Option Key
  | .readAll k _ => some k
  | _ => none

/-- The machine's read-alls against the stored versions `ra` and the index versions `iv`. -/
structure RAM (s : State) (ra iv : Key → Option Nat) : Prop where
  wants : ∀ k v, Want.readAll k v ∈ s.wanted → ∃ v', ra k = some v' ∧ v ≤ v'
  req : ∀ o ∈ s.running, ∀ k v, o.request = .readAll k v → o.stage = .request → ∃ v', ra k = some v' ∧ v ≤ v'
  com : ∀ o ∈ s.running, ∀ k v, o.request = .readAll k v → ∀ v', ra k = some v' → v ≤ v'
  ver : ∀ o ∈ s.running, ∀ k v, o.request = .readAll k v → ∃ i, iv k = some i ∧ v ≤ i
  oneOp : (s.running.filterMap fun o => raKeyR o.request).Nodup
  oneWant : (s.wanted.filterMap raKeyW).Nodup
  newer : ∀ k v v0, Want.readAll k v ∈ s.wanted → ∀ o ∈ s.running, o.request = .readAll k v0 → v0 < v

theorem RAM.congr {s t : State} {ra iv : Key → Option Nat} (h : RAM s ra iv) (hw : t.wanted = s.wanted)
    (hr : t.running = s.running) : RAM t ra iv := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (try rw [hw]) <;> (try rw [hr]) <;> assumption

/-- Fewer wants and operations, as sublists: a drop, the screen's filter. -/
theorem RAM.sub {s t : State} {ra iv : Key → Option Nat} (h : RAM s ra iv) (hw : t.wanted.Sublist s.wanted)
    (hr : t.running.Sublist s.running) : RAM t ra iv := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  refine ⟨fun k v hm => h1 k v (hw.subset hm), fun o ho => h2 o (hr.subset ho), fun o ho => h3 o (hr.subset ho),
    fun o ho => h4 o (hr.subset ho), (hr.filterMap _).nodup h5, (hw.filterMap _).nodup h6,
    fun k v v0 hm o ho => h7 k v v0 (hw.subset hm) o (hr.subset ho)⟩

/-- The operations moved on, each keeping its request (a commit's advance). -/
theorem RAM.map {s t : State} {ra iv : Key → Option Nat} (h : RAM s ra iv) (hw : t.wanted = s.wanted) (f : Op → Op)
    (hr : t.running = s.running.map f) (hf : ∀ o, (f o).request = o.request)
    (hs : ∀ o, (f o).stage = .request → o.stage = .request) : RAM t ra iv := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  refine ⟨by rw [hw]; exact h1, fun o ho k v he hst => ?_, fun o ho k v he => ?_, fun o ho k v he => ?_, ?_,
    by rw [hw]; exact h6, fun k v v0 hm o ho he => ?_⟩
  · rw [hr] at ho; obtain ⟨o0, ho0, rfl⟩ := List.mem_map.mp ho
    exact h2 o0 ho0 k v (by rw [← hf]; exact he) (hs o0 hst)
  · rw [hr] at ho; obtain ⟨o0, ho0, rfl⟩ := List.mem_map.mp ho
    exact h3 o0 ho0 k v (by rw [← hf]; exact he)
  · rw [hr] at ho; obtain ⟨o0, ho0, rfl⟩ := List.mem_map.mp ho
    exact h4 o0 ho0 k v (by rw [← hf]; exact he)
  · rw [hr, List.filterMap_map]
    have : ((fun o => raKeyR o.request) ∘ f) = fun o => raKeyR o.request := by funext o; simp [Function.comp, hf]
    rw [this]; exact h5
  · rw [hw] at hm; rw [hr] at ho; obtain ⟨o0, ho0, rfl⟩ := List.mem_map.mp ho
    exact h7 k v v0 hm o0 ho0 (by rw [← hf]; exact he)

/-- A want that is no read-all added. -/
theorem RAM.addWant {s t : State} {ra iv : Key → Option Nat} (h : RAM s ra iv) {x : Want} (hx : raKeyW x = none)
    (hw : t.wanted = s.wanted ++ [x]) (hr : t.running = s.running) : RAM t ra iv := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  have hne : ∀ k v, x ≠ .readAll k v := by intro k v he; rw [he] at hx; cases hx
  refine ⟨fun k v hm => ?_, by rw [hr]; exact h2, by rw [hr]; exact h3, by rw [hr]; exact h4, by rw [hr]; exact h5, ?_,
    fun k v v0 hm o ho he => ?_⟩
  · rw [hw] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact h1 k v hm
    · exact absurd (List.mem_singleton.mp hm).symm (hne k v)
  · rw [hw, List.filterMap_append]; simp [hx, h6]
  · rw [hw] at hm; rw [hr] at ho
    rcases List.mem_append.mp hm with hm | hm
    · exact h7 k v v0 hm o ho he
    · exact absurd (List.mem_singleton.mp hm).symm (hne k v)

theorem wantConfirm_RAM {s : State} {ra iv : Key → Option Nat} (h : RAM s ra iv) (k : Key) :
    RAM (s.wantConfirm k) ra iv := by
  unfold State.wantConfirm
  split
  · exact h
  · exact h.addWant (x := .confirm k) rfl rfl rfl

theorem foldl_wantConfirm_RAM {ra iv : Key → Option Nat} :
    ∀ (l : List Key) (s : State), RAM s ra iv → RAM (l.foldl State.wantConfirm s) ra iv
  | [], s, h => h
  | k :: l, s, h => by simp only [List.foldl_cons]; exact foldl_wantConfirm_RAM l _ (wantConfirm_RAM h k)

/-- A want put back: a read-all only at most the stored version and with no read-all of its key running. -/
theorem putBack_RAM {s : State} {ra iv : Key → Option Nat} (h : RAM s ra iv) (w : Want)
    (hw : ∀ k v, w = .readAll k v → (∃ v', ra k = some v' ∧ v ≤ v') ∧ ∀ o ∈ s.running, ∀ v0, o.request ≠ .readAll k v0) :
    RAM (s.putBack w) ra iv := by
  unfold State.putBack
  split
  · rename_i hc
    simp only [Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false] at hc
    cases w with
    | readAll k v =>
      obtain ⟨hv, hno⟩ := hw k v rfl
      obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
      refine ⟨fun k' v' hm => ?_, h2, h3, h4, h5, ?_, fun k' v' v0 hm o ho he => ?_⟩
      · rcases List.mem_append.mp hm with hm | hm
        · exact h1 k' v' hm
        · cases List.mem_singleton.mp hm; exact hv
      · rw [List.filterMap_append]
        simp only [raKeyW, List.filterMap_cons, List.filterMap_nil]
        apply List.nodup_append.mpr
        refine ⟨h6, (by simp), fun a ha b hb => ?_⟩
        rw [List.mem_singleton.mp hb]
        intro he; subst he
        obtain ⟨x, hx, hxk⟩ := List.mem_filterMap.mp ha
        cases x with
        | readAll k'' v'' =>
          simp [raKeyW] at hxk; subst hxk
          exact hc.2 _ hx (by simp [Want.slot])
        | _ => simp [raKeyW] at hxk
      · rcases List.mem_append.mp hm with hm | hm
        · exact h7 k' v' v0 hm o ho he
        · cases List.mem_singleton.mp hm; exact absurd he (hno o ho v0)
    | _ => exact h.addWant rfl rfl rfl
  · exact h

theorem putBackAll_RAM {ra iv : Key → Option Nat} :
    ∀ (ws : List Want) (s : State), RAM s ra iv →
      (∀ w ∈ ws, ∀ k v, w = .readAll k v → (∃ v', ra k = some v' ∧ v ≤ v') ∧ ∀ o ∈ s.running, ∀ v0, o.request ≠ .readAll k v0) →
      RAM (s.putBackAll ws) ra iv
  | [], s, h, _ => h
  | w :: ws, s, h, hw => by
    unfold State.putBackAll
    simp only [List.foldl_cons]
    have hr : (s.putBack w).running = s.running := by unfold State.putBack; split <;> rfl
    exact putBackAll_RAM ws _ (putBack_RAM h w (hw w List.mem_cons_self))
      (fun w' hw' k v he => by rw [hr]; exact hw w' (List.mem_cons_of_mem _ hw') k v he)

/-- A read-all the next request: wanted and ready. -/
theorem nextRequest_readAll {s : State} {k : Key} {v : Nat} (h : s.nextRequest = some (.readAll k v)) :
    Want.readAll k v ∈ s.wanted ∧ s.ready (.readAll k v) = true := by
  unfold State.nextRequest at h
  split at h
  · cases h
  · split at h
    · rename_i k' v' hf
      cases h
      have := List.find?_some hf
      simp only [Bool.and_eq_true] at this
      exact ⟨List.mem_of_find?_eq_some hf, this.2⟩
    · split at h
      · rename_i r hr
        cases h
        unfold State.confirmRequest at hr; split at hr <;> cases hr
      · unfold State.confirmRequest at h; split at h <;> cases h

theorem started_RAM {s : State} {ra iv : Key → Option Nat} (h : RAM s ra iv)
    (hst : ∀ k v, ra k = some v → ∃ i, iv k = some i ∧ v ≤ i) (r : Request)
    (hr : ∀ k v, r = .readAll k v → Want.readAll k v ∈ s.wanted ∧ s.ready (.readAll k v) = true) :
    RAM (s.started r) ra iv := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  have hsub : (s.wanted.filter fun w => !r.wants.contains w).Sublist s.wanted := List.filter_sublist
  -- the new operation's read-all facts
  have hnew : ∀ k v, r = .readAll k v →
      (∃ v', ra k = some v' ∧ v ≤ v') ∧ (∀ o ∈ s.running, ∀ v0, o.request ≠ .readAll k v0) ∧
        (∀ v', Want.readAll k v' ∉ s.wanted.filter fun w => !r.wants.contains w) := by
    intro k v hrk
    obtain ⟨hw, hrdy⟩ := hr k v hrk
    refine ⟨h1 k v hw, fun o ho v0 he => ?_, fun v' hm => ?_⟩
    · unfold State.ready State.busy at hrdy
      simp only [Want.slot, Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false] at hrdy
      exact hrdy.2 o ho (by rw [he]; simp [Request.slots, Request.wants, Want.slot])
    · have hm' := (List.mem_filter.mp hm).1
      have : Want.readAll k v' = .readAll k v :=
        ct_eq_of_nodup_filterMap h6 hm' hw (by rfl) (by rfl)
      cases this
      have := (List.mem_filter.mp hm).2
      rw [hrk] at this; simp [Request.wants] at this
  refine ⟨fun k v hm => h1 k v (hsub.subset hm), fun o ho k v he hst' => ?_, fun o ho k v he => ?_,
    fun o ho k v he => ?_, ?_, (hsub.filterMap _).nodup h6, fun k v v0 hm o ho he => ?_⟩
  · simp only [State.started, List.mem_append, List.mem_singleton] at ho
    rcases ho with ho | rfl
    · exact h2 o ho k v he hst'
    · exact (hnew k v he).1
  · simp only [State.started, List.mem_append, List.mem_singleton] at ho
    rcases ho with ho | rfl
    · exact h3 o ho k v he
    · obtain ⟨⟨v', hv', hle⟩, _⟩ := hnew k v he
      intro v'' hv''; rw [hv'] at hv''; cases hv''; exact hle
  · simp only [State.started, List.mem_append, List.mem_singleton] at ho
    rcases ho with ho | rfl
    · exact h4 o ho k v he
    · obtain ⟨⟨v', hv', hle⟩, _⟩ := hnew k v he
      obtain ⟨i, hi, hvi⟩ := hst k v' hv'
      exact ⟨i, hi, Nat.le_trans hle hvi⟩
  · simp only [State.started, List.filterMap_append, List.filterMap_cons, List.filterMap_nil]
    cases hrk : raKeyR r with
    | none => simp only [List.append_nil]; exact h5
    | some k =>
      cases r with
      | readAll k' v =>
        simp [raKeyR] at hrk; subst hrk
        obtain ⟨_, hno, _⟩ := hnew k' v rfl
        apply List.nodup_append.mpr
        refine ⟨h5, (by simp), fun a ha b hb => ?_⟩
        rw [List.mem_singleton.mp hb]
        intro he; subst he
        obtain ⟨o, ho, hok⟩ := List.mem_filterMap.mp ha
        cases hq : o.request with
        | readAll k'' v'' =>
          rw [hq] at hok; simp [raKeyR] at hok; subst hok
          exact hno o ho v'' hq
        | _ => rw [hq] at hok; simp [raKeyR] at hok
      | _ => simp [raKeyR] at hrk
  · simp only [State.started, List.mem_append, List.mem_singleton] at ho
    rcases ho with ho | rfl
    · exact h7 k v v0 (hsub.subset hm) o ho he
    · exact absurd hm ((hnew k v0 he).2.2 v)

theorem startAll_RAM {ra iv : Key → Option Nat} (hst : ∀ k v, ra k = some v → ∃ i, iv k = some i ∧ v ≤ i) :
    ∀ (fuel : Nat) (s : State), RAM s ra iv → RAM (s.startAll (H := Token) fuel).state ra iv
  | 0, s, h => h
  | fuel + 1, s, h => by
    simp only [State.startAll]
    split
    · rename_i st hst'
      obtain ⟨r, _, hnr, rfl⟩ := ct_startOne_some hst'
      simp only [Stepped.andThen]
      refine startAll_RAM hst fuel _ (started_RAM h hst r ?_)
      intro k v hrk; subst hrk; exact nextRequest_readAll hnr
    · exact h

theorem start_RAM {s : State} {ra iv : Key → Option Nat} (h : RAM s ra iv)
    (hst : ∀ k v, ra k = some v → ∃ i, iv k = some i ∧ v ≤ i) : RAM (s.start (H := Token)).state ra iv :=
  startAll_RAM hst _ s h

section Steps

variable {ra iv : Key → Option Nat} (hst : ∀ k v, ra k = some v → ∃ i, iv k = some i ∧ v ≤ i)
include hst

theorem onReadAll_RAM {s : State} (h : RAM s ra iv) {k : Key} {v : Nat} (hk : ra k = some v) :
    RAM (s.onReadAll (H := Token) k v).state ra iv := by
  unfold State.onReadAll
  split
  · exact h
  · rename_i hc
    simp only [Bool.or_eq_true, not_or] at hc
    apply start_RAM _ hst
    obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
    have hsub : (s.wanted.filter fun w => w.slot != Slot.readAll k).Sublist s.wanted := List.filter_sublist
    refine ⟨fun k' v' hm => ?_, h2, h3, h4, h5, ?_, fun k' v' v0 hm o ho he => ?_⟩
    · rcases List.mem_append.mp hm with hm | hm
      · exact h1 k' v' (hsub.subset hm)
      · cases List.mem_singleton.mp hm; exact ⟨v, hk, Nat.le_refl _⟩
    · rw [List.filterMap_append]
      simp only [raKeyW, List.filterMap_cons, List.filterMap_nil]
      apply List.nodup_append.mpr
      refine ⟨(hsub.filterMap _).nodup h6, (by simp), fun a ha b hb => ?_⟩
      rw [List.mem_singleton.mp hb]
      intro he; subst he
      obtain ⟨x, hx, hxk⟩ := List.mem_filterMap.mp ha
      cases x with
      | readAll k'' v'' =>
        simp [raKeyW] at hxk; subst hxk
        have := (List.mem_filter.mp hx).2
        simp [Want.slot] at this
      | _ => simp [raKeyW] at hxk
    · rcases List.mem_append.mp hm with hm | hm
      · exact h7 k' v' v0 (hsub.subset hm) o ho he
      · have hkv := List.mem_singleton.mp hm
        simp only [Want.readAll.injEq] at hkv
        obtain ⟨rfl, rfl⟩ := hkv
        have hle := h3 o ho _ _ he _ hk
        have hne : v0 ≠ v' := by
          intro e
          apply hc.1
          exact List.any_eq_true.mpr ⟨o, ho, by rw [he, e]; simp⟩
        omega

theorem backOff_RAM {s : State} (h : RAM s ra iv) {o : Op} (ho : o ∈ s.running) (hst' : o.stage = .request)
    (n : Nat) : RAM (s.backOff (H := Token) o n).state ra iv := by
  unfold State.backOff
  simp only [Stepped.andThen]
  apply start_RAM _ hst
  have hd : RAM (s.drop o.token) ra iv := h.sub (List.Sublist.refl _) List.filter_sublist
  apply putBackAll_RAM
  · exact hd.congr rfl rfl
  · intro w hw k v hwk
    cases hq : o.request with
    | readAll k' v' =>
      rw [hq] at hw; simp [Request.wants] at hw; subst hw; cases hwk
      refine ⟨h.req o ho k v hq hst', fun g hg v0 he => ?_⟩
      have hg' := (List.mem_filter.mp hg).1
      have hgo : g = o := ct_eq_of_nodup_filterMap h.oneOp hg' ho (b := k) (by simp [he, raKeyR]) (by simp [hq, raKeyR])
      subst hgo
      have := (List.mem_filter.mp hg).2
      simp at this
    | confirm keys =>
      rw [hq] at hw; simp [Request.wants] at hw; obtain ⟨k'', _, rfl⟩ := hw; cases hwk
    | fill k' lo hi =>
      rw [hq] at hw; simp [Request.wants] at hw; subst hw; cases hwk

theorem onCommitted_RAM {s : State} (h : RAM s ra iv) (o : Op) (ag : List Key) :
    RAM (s.onCommitted (H := Token) o (.done ag [])).state ra iv := by
  have hd : RAM ({ s.drop o.token with waiting := s.waiting.filter fun w => !o.request.slots.contains w.slot } : State)
      ra iv := h.sub (List.Sublist.refl _) List.filter_sublist
  obtain ⟨t, rq, fl, st⟩ := o
  cases rq with
  | fill k lo hi =>
    simp only [State.onCommitted]
    split
    · exact start_RAM (putBack_RAM hd _ (fun k v he => by cases he)) hst
    · exact start_RAM hd hst
  | readAll k v =>
    simp only [State.onCommitted]
    exact start_RAM hd hst
  | confirm keys =>
    simp only [State.onCommitted, Stepped.andThen, State.reAskAll]
    apply start_RAM _ hst
    obtain ⟨p1, p2, _⟩ := reAskAll_parts _ (Stepped.none (H := Token) ((({ s.drop t with waiting := s.waiting.filter fun w => !(Request.confirm keys).slots.contains w.slot } : State) |> fun s2 => ({ s2 with unsettled := s2.unsettled.filter (!keys.contains ·) } : State)).endKeys []))
    exact hd.congr p1 p2

theorem onTimerFired_RAM {s : State} (h : RAM s ra iv) (t : Token) : RAM (s.onTimerFired (H := Token) t).state ra iv := by
  unfold State.onTimerFired
  split
  · unfold State.onArrival
    exact start_RAM (foldl_wantConfirm_RAM _ _ (h.congr rfl rfl)) hst
  · split
    · refine start_RAM (wantConfirm_RAM ?_ _) hst
      exact h.congr rfl rfl
    · split
      · exact h.congr rfl rfl
      · split
        · exact start_RAM (h.congr rfl rfl) hst
        · exact h

omit hst in
theorem onVisible_RAM {s : State} (h : RAM s ra iv) (keys : List Key) : RAM (s.onVisible (H := Token) keys).state ra iv := by
  have hs : RAM (s.shown keys) ra iv := by
    unfold State.shown
    dsimp only
    split
    · exact h.sub List.filter_sublist (List.Sublist.refl _)
    · exact h.sub List.filter_sublist (List.Sublist.refl _)
  unfold State.onVisible
  dsimp only
  split
  · exact hs
  · unfold State.arrive; split <;> exact hs.congr rfl rfl

omit hst in
theorem onStats_RAM {s : State} (h : RAM s ra iv) (k : Key) (b : Bool) : RAM (s.onStats (H := Token) k b).state ra iv := by
  unfold State.onStats
  split
  · unfold State.settleLater; split <;> exact h.congr rfl rfl
  · obtain ⟨p1, p2, _⟩ := reAskLater_parts s k
    exact h.congr p1 p2

theorem onJump_RAM {s : State} (h : RAM s ra iv) (k : Key) (lo hi : Nat) : RAM (s.onJump (H := Token) k lo hi).state ra iv := by
  unfold State.onJump
  split
  · exact h
  · exact start_RAM (h.addWant (x := .fill k lo hi) rfl rfl rfl) hst

omit hst in
theorem advance_RAM {s : State} (h : RAM s ra iv) (o : Op) : RAM (s.advance o) ra iv :=
  h.map rfl _ rfl (fun g => by split <;> rfl) (fun g hg => by
    split at hg
    · cases hg
    · exact hg)

/-- Every input the world gives keeps the machine's read-alls, a stored read-all fed at its stored version. -/
theorem ram_step {s : State} (h : RAM s ra iv) (x : Input Token) (hb : x.benign)
    (hx : ∀ k v, x = .readAll k v → ra k = some v) : RAM (s.step x).state ra iv := by
  cases x with
  | visible keys => exact onVisible_RAM h keys
  | stats k b => exact onStats_RAM h k b
  | jump k lo hi => exact onJump_RAM hst h k lo hi
  | readAll k v => exact onReadAll_RAM hst h (hx k v rfl)
  | answered t a =>
    simp only [State.step]
    split
    · rename_i o hf
      have ho := List.mem_of_find?_eq_some hf
      split
      · rename_i hstage
        cases a with
        | answered c => exact advance_RAM h o
        | failed e =>
          simp only [State.onAnswer]
          split
          · split
            · exact advance_RAM (RAM.congr (t := s.endKeys _) h rfl rfl) o
            · exact advance_RAM h o
          · exact backOff_RAM hst h ho hstage _
      · exact h
    · exact h
  | committed t r =>
    obtain ⟨ag, rfl⟩ := hb
    simp only [State.step]
    split
    · rename_i o hf
      split
      · exact onCommitted_RAM hst h o ag
      · exact h
    · exact h
  | timerFired t => exact onTimerFired_RAM hst h t

end Steps

/-! ### Index versions only grow -/

namespace CounterIndex

theorem ver_write (i : CounterIndex) (count : Nat) (b cm rp : Bool) : i.version ≤ (i.write count b cm rp).version := by
  have hb : ∀ c, i.version ≤ i.bump c := fun c => by unfold bump; split <;> omega
  unfold write; dsimp only; split
  · exact hb cm
  · split
    · exact hb true
    · exact hb cm

theorem ver_setMemberWith (a r : List Nat) (rp : Bool) (i : CounterIndex) (id : Nat) (b : Bool) :
    i.version ≤ (setMemberWith a r rp i id b).version := by
  unfold setMemberWith
  split
  · exact Nat.le_refl _
  · exact Nat.le_refl _
  · split
    · exact ver_write (i.addNonMember id) _ _ _ _
    · exact ver_write (i.removeMember id) _ _ _ _
  · split
    · exact ver_write (i.addMember id) _ _ _ _
    · exact ver_write (i.addMember id) _ _ _ _
  · exact ver_write (i.addMember id) _ _ _ _
  · exact ver_write (i.addNonMember id) _ _ _ _

theorem ver_foldl_setMemberWith (a r : List Nat) (rp : Bool) (b : Bool) :
    ∀ (l : List Nat) (i : CounterIndex), i.version ≤ (l.foldl (fun j id => setMemberWith a r rp j id b) i).version
  | [], i => Nat.le_refl _
  | x :: l, i => by
    simp only [List.foldl_cons]
    exact Nat.le_trans (ver_setMemberWith a r rp i x b) (ver_foldl_setMemberWith a r rp b l _)

theorem ver_setMember (i : CounterIndex) (id : Nat) (b : Bool) : i.version ≤ (i.setMember id b).version :=
  ver_setMemberWith _ _ _ i id b

theorem ver_delete (i : CounterIndex) (id : Nat) : i.version ≤ (i.delete id).version := by
  unfold delete
  split
  · exact ver_write (i.removeMember id) _ _ _ _
  · split
    · exact Nat.le_refl _
    · split
      · exact Nat.le_refl _
      · split
        · exact ver_write i _ _ _ _
        · exact ver_write i _ _ _ _

theorem ver_fillStats (i : CounterIndex) (sc : Option Nat) : i.version ≤ (i.fillStats sc).version := by
  unfold fillStats
  split
  · exact ver_write i _ _ _ _
  · split
    · exact ver_write i _ _ _ _
    · split
      · exact ver_write i _ _ _ _
      · exact ver_write i _ _ _ _

theorem ver_fill (i : CounterIndex) (lo hi : Nat) (ids : List Nat) (sc : Option Nat) :
    i.version ≤ (i.fill lo hi ids sc).version := by
  unfold fill
  split
  · exact Nat.le_refl _
  · dsimp only
    refine Nat.le_trans ?_ (ver_fillStats _ sc)
    exact Nat.le_trans (ver_foldl_setMemberWith _ _ _ _ _ i) (ver_foldl_setMemberWith _ _ _ _ _ _)

theorem ver_setConfirmed (i : CounterIndex) (b : Bool) : i.version ≤ (i.setConfirmed b).version := ver_write i _ _ _ _

theorem ver_touch (i : CounterIndex) : i.version ≤ i.touch.version := Nat.le_succ _

theorem ver_finish (i : CounterIndex) : i.version ≤ i.finish.version := by
  unfold finish; split
  · exact Nat.le_succ _
  · exact Nat.le_refl _

theorem ver_resetFrom (v top count : Nat) (b : Bool) (ids : List Nat) : v ≤ (resetFrom v top count b ids).version := by
  unfold resetFrom
  dsimp only
  refine Nat.le_trans ?_ (ver_finish _)
  refine Nat.le_trans ?_ (ver_foldl_setMemberWith _ _ _ _ _ _)
  exact ver_write ({ members := [], nonMembers := [], holes := if 1 ≤ top then [(1, top)] else [], count := 0, confirmed := b, version := v } : CounterIndex) _ _ _ _

theorem ver_zeroed (i : CounterIndex) : i.version ≤ i.zeroed.version := by
  unfold zeroed; split
  · exact Nat.le_refl _
  · exact ver_resetFrom _ _ _ _ _

end CounterIndex

/-- Key `c`'s index, once there, stays, its version not lower. -/
def CtChat.IdxGrow (c c' : CtChat) : Prop := ∀ i, c.index = some i → ∃ i', c'.index = some i' ∧ i.version ≤ i'.version

theorem CtChat.IdxGrow.refl (c : CtChat) : c.IdxGrow c := fun i h => ⟨i, h, Nat.le_refl _⟩

theorem CtChat.IdxGrow.withIndex (c : CtChat) {g : CounterIndex → CounterIndex} (hg : ∀ i, i.version ≤ (g i).version) :
    c.IdxGrow (c.withIndex g) := fun i hi => ⟨g i, by simp [CtChat.withIndex, hi], hg i⟩

theorem CtChat.IdxGrow.resetTo (c : CtChat) (count top : Nat) (tc : Bool) (at' : Nat) :
    c.IdxGrow (c.resetTo count top tc at') := fun i hi =>
  ⟨_, rfl, by simp only [hi, Option.map_some, Option.getD_some]; exact CounterIndex.ver_resetFrom _ _ _ _ _⟩

theorem CtChat.IdxGrow.writeAnswer (c : CtChat) (kind : WriteKind) (count top : Nat) (tc : Bool) (at' : Nat) :
    c.IdxGrow (c.writeAnswer kind count top tc at') := by
  unfold CtChat.writeAnswer
  split
  · exact CtChat.IdxGrow.refl c
  · split
    · exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_setConfirmed i _)
    · split
      · split
        · exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_setConfirmed i _)
        · exact CtChat.IdxGrow.resetTo c _ _ _ _
      · exact CtChat.IdxGrow.resetTo c _ _ _ _

/-! ### The world's frame: stored read-alls kept, index versions grown -/

def CounterWorld.idxVer (w : CounterWorld) (k : Key) : Option Nat := ((w.chatOf k).bind (·.index)).map (·.version)

/-- A move that keeps every stored read-all and lets no index version fall. -/
def RAFrame (w w' : CounterWorld) : Prop :=
  (∀ k, w'.readAllOf k = w.readAllOf k) ∧ ∀ k i, w.idxVer k = some i → ∃ i', w'.idxVer k = some i' ∧ i ≤ i'

theorem RAFrame.refl (w : CounterWorld) : RAFrame w w := ⟨fun _ => rfl, fun _ i h => ⟨i, h, Nat.le_refl _⟩⟩

theorem RAFrame.trans {a b c : CounterWorld} (h1 : RAFrame a b) (h2 : RAFrame b c) : RAFrame a c :=
  ⟨fun k => (h2.1 k).trans (h1.1 k), fun k i hi => by
    obtain ⟨i1, h1', le1⟩ := h1.2 k i hi
    obtain ⟨i2, h2', le2⟩ := h2.2 k i1 h1'
    exact ⟨i2, h2', Nat.le_trans le1 le2⟩⟩

theorem RAFrame.of_chats {w w' : CounterWorld} (h : w'.chats = w.chats) : RAFrame w w' := by
  refine ⟨fun k => ?_, fun k i hi => ⟨i, ?_, Nat.le_refl _⟩⟩
  · unfold CounterWorld.readAllOf; rw [chatOf_of_chats h]
  · unfold CounterWorld.idxVer at hi ⊢; rw [chatOf_of_chats h]; exact hi

theorem raf_update (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).readAll = c.readAll) (hg : ∀ c : CtChat, c.IdxGrow (f c)) : RAFrame w (w.update k f) := by
  have hc := CounterWorld.chatOf_update w k hk
  refine ⟨fun k' => ?_, fun k' i hi => ?_⟩
  · unfold CounterWorld.readAllOf; rw [hc k']
    cases w.chatOf k' with
    | none => rfl
    | some c => simp only [Option.map_some, Option.bind_some]; split <;> simp [hr]
  · unfold CounterWorld.idxVer at hi ⊢; rw [hc k']
    cases hco : w.chatOf k' with
    | none => rw [hco] at hi; cases hi
    | some c =>
      rw [hco] at hi
      simp only [Option.bind_some] at hi
      obtain ⟨i0, hi0, rfl⟩ := Option.map_eq_some_iff.mp hi
      simp only [Option.map_some, Option.bind_some]
      split
      · obtain ⟨i', h', le⟩ := hg c i0 hi0
        exact ⟨i'.version, by simp [h'], le⟩
      · exact ⟨i0.version, by simp [hi0], Nat.le_refl _⟩

theorem raf_changeChat (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).readAll = c.readAll) (hg : ∀ c : CtChat, c.IdxGrow (f c)) : RAFrame w (w.changeChat k f) := by
  have h := raf_update w k (f := fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) })
    (fun c => hk c) (fun c => hr c) (fun c i hi => hg c i hi)
  exact ⟨h.1, h.2⟩

/-! ### The world's read-alls -/

theorem RAM.frame {s : State} {ra iv ra' iv' : Key → Option Nat} (h : RAM s ra iv) (hra : ∀ k, ra' k = ra k)
    (hiv : ∀ k i, iv k = some i → ∃ i', iv' k = some i' ∧ i ≤ i') : RAM s ra' iv' := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  refine ⟨fun k v hm => by rw [hra]; exact h1 k v hm, fun o ho k v he hs => by rw [hra]; exact h2 o ho k v he hs,
    fun o ho k v he v' hv' => h3 o ho k v he v' (by rw [← hra]; exact hv'), fun o ho k v he => ?_, h5, h6, h7⟩
  obtain ⟨i, hi, hle⟩ := h4 o ho k v he
  obtain ⟨i', hi', hle'⟩ := hiv k i hi
  exact ⟨i', hi', Nat.le_trans hle hle'⟩

/-- The stored read-all of one key `k` changed, every index version kept or grown: the key's own clauses given. -/
theorem RAM.adjust {s : State} {ra iv ra' iv' : Key → Option Nat} (h : RAM s ra iv) (k : Key)
    (hra : ∀ k', k' ≠ k → ra' k' = ra k') (hiv : ∀ k i, iv k = some i → ∃ i', iv' k = some i' ∧ i ≤ i')
    (hw : ∀ v, Want.readAll k v ∈ s.wanted → ∃ v', ra' k = some v' ∧ v ≤ v')
    (hq : ∀ o ∈ s.running, ∀ v, o.request = .readAll k v → o.stage = .request → ∃ v', ra' k = some v' ∧ v ≤ v')
    (hc : ∀ o ∈ s.running, ∀ v, o.request = .readAll k v → ∀ v', ra' k = some v' → v ≤ v') : RAM s ra' iv' := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7⟩ := h
  refine ⟨fun k' v hm => ?_, fun o ho k' v he hs => ?_, fun o ho k' v he v' hv' => ?_, fun o ho k' v he => ?_, h5, h6,
    h7⟩
  · by_cases hk : k' = k
    · subst hk; exact hw v hm
    · rw [hra k' hk]; exact h1 k' v hm
  · by_cases hk : k' = k
    · subst hk; exact hq o ho v he hs
    · rw [hra k' hk]; exact h2 o ho k' v he hs
  · by_cases hk : k' = k
    · subst hk; exact hc o ho v he v' hv'
    · rw [hra k' hk] at hv'; exact h3 o ho k' v he v' hv'
  · obtain ⟨i, hi, hle⟩ := h4 o ho k' v he
    obtain ⟨i', hi', hle'⟩ := hiv k' i hi
    exact ⟨i', hi', Nat.le_trans hle hle'⟩

theorem ram_initial {ra iv : Key → Option Nat} : RAM (Counters.initial : State) ra iv := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> simp [Counters.initial]

/-- The world's read-alls: each stored one at most its key's index version, and the machine's (`RAM`). -/
structure CtRA (w : CounterWorld) : Prop where
  stored : ∀ k v, w.readAllOf k = some v → ∃ i, w.idxVer k = some i ∧ v ≤ i
  machine : ∀ s, w.core = some s → RAM s w.readAllOf w.idxVer

theorem CtRA.stored_frame {w w' : CounterWorld} (h : CtRA w) (hf : RAFrame w w') :
    ∀ k v, w'.readAllOf k = some v → ∃ i, w'.idxVer k = some i ∧ v ≤ i := by
  intro k v hv
  obtain ⟨i, hi, hle⟩ := h.stored k v (by rw [← hf.1 k]; exact hv)
  obtain ⟨i', hi', hle'⟩ := hf.2 k i hi
  exact ⟨i', hi', Nat.le_trans hle hle'⟩

theorem CtRA.frame {w w' : CounterWorld} (h : CtRA w) (hf : RAFrame w w') (hc : w'.core = w.core) : CtRA w' :=
  ⟨h.stored_frame hf, fun s hs => (h.machine s (by rw [← hc]; exact hs)).frame hf.1 hf.2⟩

theorem CtRA.of_chats {w w' : CounterWorld} (h : CtRA w) (hch : w'.chats = w.chats) (hc : w'.core = w.core) :
    CtRA w' := h.frame (RAFrame.of_chats hch) hc

/-- No machine: the stored clause alone. -/
theorem CtRA.of_none {w w' : CounterWorld} (h : CtRA w) (hch : w'.chats = w.chats) (hc : w'.core = none) : CtRA w' :=
  ⟨h.stored_frame (RAFrame.of_chats hch), fun s hs => by rw [hc] at hs; cases hs⟩

theorem CtRA.committed {w : CounterWorld} (h : CtRA w) (t : Token) (r : CommitResult) : CtRA (w.committed t r) :=
  h.of_chats rfl rfl

/-- The machine fed an input the world gives, a stored read-all at its stored version. -/
theorem CtRA.feed {w : CounterWorld} (h : CtRA w) (x : Input Token) (hb : x.benign)
    (hx : ∀ k v, x = .readAll k v → w.readAllOf k = some v) : CtRA (w.feed x) := by
  have hf : RAFrame w (w.feed x) := RAFrame.of_chats (CounterWorld.feed_parts w x).1
  refine ⟨h.stored_frame hf, fun s hs => ?_⟩
  cases hc : w.core with
  | none =>
    have : w.feed x = w := by unfold CounterWorld.feed; rw [hc]
    rw [this, hc] at hs; cases hs
  | some s0 =>
    have : (w.feed x).core = some (s0.step x).state := by unfold CounterWorld.feed; rw [hc]
    rw [this] at hs
    cases hs
    exact (ram_step h.stored (h.machine s0 hc) x hb hx).frame hf.1 hf.2

theorem readAllOf_update (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key) (k' : Key) :
    (w.update k f).readAllOf k' = (w.chatOf k').bind fun c => if k' == k then (f c).readAll else c.readAll := by
  unfold CounterWorld.readAllOf
  rw [CounterWorld.chatOf_update w k hk k']
  cases w.chatOf k' with
  | none => rfl
  | some c => simp only [Option.map_some, Option.bind_some]; split <;> rfl

theorem readAllOf_update_ne (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key) {k' : Key}
    (hne : k' ≠ k) : (w.update k f).readAllOf k' = w.readAllOf k' := by
  unfold CounterWorld.readAllOf; rw [chatOf_update_other w hk hne]

theorem readAllOf_update_self (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key) :
    (w.update k f).readAllOf k = (w.chatOf k).bind fun c => (f c).readAll := by
  unfold CounterWorld.readAllOf; rw [chatOf_update_self w k hk]; cases w.chatOf k <;> rfl

theorem idxVer_update_self (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key) :
    (w.update k f).idxVer k = ((w.chatOf k).bind fun c => (f c).index).map (·.version) := by
  unfold CounterWorld.idxVer; rw [chatOf_update_self w k hk]; cases w.chatOf k <;> rfl

theorem idxVer_update_grow (w : CounterWorld) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hg : ∀ c : CtChat, c.IdxGrow (f c)) : ∀ k' i, w.idxVer k' = some i → ∃ i', (w.update k f).idxVer k' = some i' ∧ i ≤ i' :=
  by
  intro k' i hi
  have hc := CounterWorld.chatOf_update w k hk
  unfold CounterWorld.idxVer at hi ⊢; rw [hc k']
  cases hco : w.chatOf k' with
  | none => rw [hco] at hi; cases hi
  | some c =>
    rw [hco] at hi
    simp only [Option.bind_some] at hi
    obtain ⟨i0, hi0, rfl⟩ := Option.map_eq_some_iff.mp hi
    simp only [Option.map_some, Option.bind_some]
    split
    · obtain ⟨i', h', le⟩ := hg c i0 hi0
      exact ⟨i'.version, by simp [h'], le⟩
    · exact ⟨i0.version, by simp [hi0], Nat.le_refl _⟩

/-- A changed chat's write, as its `update`. -/
theorem changeChat_chats (w : CounterWorld) (k : Key) (f : CtChat → CtChat) :
    (w.changeChat k f).chats =
      (w.update k fun c => { f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) }).chats := rfl

/-- A write of key `k` that drops its stored read-all, its operation committing: the stored read-all it covered goes, so
no other of its key may be wanted or asked (they are no newer than the stored one, and newer than the running one; one
operation per key). -/
theorem CtRA.clear {w : CounterWorld} (h : CtRA w) {s : State} (hs : w.core = some s) {o : Op}
    (ho : o ∈ s.running) {k : Key} {v : Nat} (hreq : o.request = .readAll k v) (hst : o.stage = .committing)
    (hnew : w.newerReadAll k v = false) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).readAll = none) (hg : ∀ c : CtChat, c.IdxGrow (f c)) : CtRA (w.changeChat k f) := by
  have hch := changeChat_chats w k f
  have hk' : ∀ c, ({ f c with excused := excuseAll (f c).excused (w.uncovered c (f c)) } : CtChat).key = c.key :=
    fun c => hk c
  have hfr := RAFrame.of_chats hch
  have hra_ne : ∀ k', k' ≠ k → (w.changeChat k f).readAllOf k' = w.readAllOf k' := fun k' hne => by
    rw [hfr.1 k']; exact readAllOf_update_ne w k hk' hne
  have hra_k : (w.changeChat k f).readAllOf k = none := by
    rw [hfr.1 k, readAllOf_update_self w k hk']
    cases w.chatOf k with
    | none => rfl
    | some c => simp only [Option.bind_some]; exact hr c
  have hiv : ∀ k' i, w.idxVer k' = some i → ∃ i', (w.changeChat k f).idxVer k' = some i' ∧ i ≤ i' := by
    intro k' i hi
    obtain ⟨i1, h1, le1⟩ := idxVer_update_grow w k hk' (fun c i hi => hg c i hi) k' i hi
    obtain ⟨i2, h2, le2⟩ := hfr.2 k' i1 h1
    exact ⟨i2, h2, Nat.le_trans le1 le2⟩
  have hold : ∀ v0, w.readAllOf k = some v0 → v0 = v := by
    intro v0 hv0
    unfold CounterWorld.newerReadAll at hnew
    unfold CounterWorld.readAllOf at hv0
    rw [hv0] at hnew
    simpa using hnew
  have hm := h.machine s hs
  refine ⟨fun k' v' hv' => ?_, fun s' hs' => ?_⟩
  · by_cases hkk : k' = k
    · subst hkk; rw [hra_k] at hv'; cases hv'
    · rw [hra_ne k' hkk] at hv'
      obtain ⟨i, hi, hle⟩ := h.stored k' v' hv'
      obtain ⟨i', hi', hle'⟩ := hiv k' i hi
      exact ⟨i', hi', Nat.le_trans hle hle'⟩
  · have hss : s' = s := by
      have : (w.changeChat k f).core = w.core := rfl
      rw [this, hs] at hs'; cases hs'; rfl
    subst hss
    refine hm.adjust k hra_ne hiv (fun v'' hw => ?_) (fun o' ho' v'' he hst' => ?_) (fun o' _ v'' _ v' hv' => ?_)
    · exfalso
      obtain ⟨v0, hv0, hle⟩ := hm.wants k v'' hw
      have h1 := hold v0 hv0
      have h2 := hm.newer k v'' v hw o ho hreq
      omega
    · exfalso
      have : o' = o := ct_eq_of_nodup_filterMap hm.oneOp ho' ho (f := fun o => raKeyR o.request)
        (by show raKeyR o'.request = some k; rw [he]; rfl) (by show raKeyR o.request = some k; rw [hreq]; rfl)
      subst this
      rw [hst] at hst'; cases hst'
    · rw [hra_k] at hv'; cases hv'

/-- A key zeroed with its stored read-all at the new index version (`readAllLocal`): every read-all of the key wanted
or running is at most the old version, so at most the new. -/
theorem CtRA.zero {w : CounterWorld} (h : CtRA w) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hz : ∀ c, ∃ j, (f c).index = some j ∧ (f c).readAll = some j.version) (hg : ∀ c : CtChat, c.IdxGrow (f c)) :
    CtRA (w.update k f) := by
  have hra_ne : ∀ k', k' ≠ k → (w.update k f).readAllOf k' = w.readAllOf k' := fun k' hne =>
    readAllOf_update_ne w k hk hne
  have hiv := idxVer_update_grow w k hk hg
  cases hco : w.chatOf k with
  | none =>
    have hn' : (w.update k f).readAllOf k = none := by rw [readAllOf_update_self w k hk, hco]; rfl
    have hn : w.readAllOf k = none := by unfold CounterWorld.readAllOf; rw [hco]; rfl
    refine ⟨fun k' v' hv' => ?_, fun s hs => ?_⟩
    · by_cases hkk : k' = k
      · subst hkk; rw [hn'] at hv'; cases hv'
      · rw [hra_ne k' hkk] at hv'
        obtain ⟨i, hi, hle⟩ := h.stored k' v' hv'
        obtain ⟨i', hi', hle'⟩ := hiv k' i hi
        exact ⟨i', hi', Nat.le_trans hle hle'⟩
    · have hm := h.machine s hs
      refine hm.adjust k hra_ne hiv (fun v'' hw => ?_) (fun o ho v'' he hst => ?_) (fun o _ v'' _ v' hv' => ?_)
      · obtain ⟨v0, hv0, _⟩ := hm.wants k v'' hw; rw [hn] at hv0; cases hv0
      · obtain ⟨v0, hv0, _⟩ := hm.req o ho k v'' he hst; rw [hn] at hv0; cases hv0
      · rw [hn'] at hv'; cases hv'
  | some c =>
    obtain ⟨j, hj, hjr⟩ := hz c
    have hk_ra : (w.update k f).readAllOf k = some j.version := by
      rw [readAllOf_update_self w k hk, hco]; exact hjr
    have hk_iv : (w.update k f).idxVer k = some j.version := by
      rw [idxVer_update_self w k hk, hco]; simp [hj]
    have hle_old : ∀ i, w.idxVer k = some i → i ≤ j.version := by
      intro i hi
      unfold CounterWorld.idxVer at hi
      rw [hco] at hi
      simp only [Option.bind_some, Option.map_eq_some_iff] at hi
      obtain ⟨i0, hi0, rfl⟩ := hi
      obtain ⟨i', h', le⟩ := hg c i0 hi0
      rw [hj] at h'; cases h'; exact le
    refine ⟨fun k' v' hv' => ?_, fun s hs => ?_⟩
    · by_cases hkk : k' = k
      · subst hkk; rw [hk_ra] at hv'; cases hv'; exact ⟨j.version, hk_iv, Nat.le_refl _⟩
      · rw [hra_ne k' hkk] at hv'
        obtain ⟨i, hi, hle⟩ := h.stored k' v' hv'
        obtain ⟨i', hi', hle'⟩ := hiv k' i hi
        exact ⟨i', hi', Nat.le_trans hle hle'⟩
    · have hm := h.machine s hs
      refine hm.adjust k hra_ne hiv (fun v'' hw => ?_) (fun o ho v'' he hst => ?_) (fun o ho v'' he v' hv' => ?_)
      · obtain ⟨v0, hv0, hle⟩ := hm.wants k v'' hw
        obtain ⟨i, hi, hle'⟩ := h.stored k v0 hv0
        exact ⟨j.version, hk_ra, Nat.le_trans hle (Nat.le_trans hle' (hle_old i hi))⟩
      · obtain ⟨v0, hv0, hle⟩ := hm.req o ho k v'' he hst
        obtain ⟨i, hi, hle'⟩ := h.stored k v0 hv0
        exact ⟨j.version, hk_ra, Nat.le_trans hle (Nat.le_trans hle' (hle_old i hi))⟩
      · rw [hk_ra] at hv'; cases hv'
        obtain ⟨i, hi, hle⟩ := hm.ver o ho k v'' he
        exact Nat.le_trans hle (hle_old i hi)

/-- A read-all's commit, its operation committing: what it drops is `CtRA.clear`'s, what it keeps a frame. -/
theorem CtRA.commitRead {w : CounterWorld} (h : CtRA w) {s : State} (hs : w.core = some s) {o : Op}
    (ho : o ∈ s.running) {k : Key} {v : Nat} (hreq : o.request = .readAll k v) (hst : o.stage = .committing)
    (t : Token) : CtRA (w.commitRead t k v) := by
  unfold CounterWorld.commitRead
  split
  · exact h.committed t _
  · rename_i hnew
    apply CtRA.committed
    refine CtRA.clear h hs ho hreq hst (by simpa using hnew) ?_ ?_ ?_
    · intro c; dsimp only; split <;> rfl
    · intro c; rfl
    intro c
    dsimp only
    split
    · exact fun i hi => ⟨(i.setConfirmed true).touch, by simp [CtChat.withIndex, hi],
        Nat.le_trans (CounterIndex.ver_setConfirmed i true) (CounterIndex.ver_touch _)⟩
    · exact fun i hi => ⟨i.touch, by simp [CtChat.withIndex, hi], CounterIndex.ver_touch i⟩

theorem RAFrame.committed_right {w w' : CounterWorld} (h : RAFrame w w') (t : Token) (r : CommitResult) :
    RAFrame w (w'.committed t r) := h.trans (RAFrame.of_chats rfl)

theorem raf_foldl {α : Type} (g : CounterWorld → α → CounterWorld) (hg : ∀ acc x, RAFrame acc (g acc x)) :
    ∀ (l : List α) (acc : CounterWorld), RAFrame acc (l.foldl g acc)
  | [], acc => RAFrame.refl acc
  | x :: xs, acc => by simp only [List.foldl_cons]; exact (hg acc x).trans (raf_foldl g hg xs _)

theorem raf_writePage (w : CounterWorld) (k : Key) (count top : Nat) (tc : Bool) (at' : Nat) :
    RAFrame w (w.writePage k count top tc at') := by
  unfold CounterWorld.writePage
  apply raf_changeChat
  · intro c; dsimp only; split <;> (try split) <;> exact (keeps_writeAnswer c .page count top tc at').key
  · intro c; dsimp only; split <;> (try split) <;> exact (keeps_writeAnswer c .page count top tc at').readAll
  · intro c; dsimp only; split <;> (try split) <;>
      exact fun i hi => CtChat.IdxGrow.writeAnswer c .page count top tc at' i hi

theorem raf_resetKey (w : CounterWorld) (k : Key) : RAFrame w (w.resetKey k) := by
  unfold CounterWorld.resetKey
  apply raf_changeChat
  · intro c; exact (keeps_writeAnswer c .reset _ _ _ _).key
  · intro c; exact (keeps_writeAnswer c .reset _ _ _ _).readAll
  · intro c; exact CtChat.IdxGrow.writeAnswer c .reset _ _ _ _

theorem raf_unconfirmKey (w : CounterWorld) (k : Key) : RAFrame w (w.unconfirmKey k) := by
  unfold CounterWorld.unconfirmKey
  apply raf_changeChat
  · intro c; rfl
  · intro c; rfl
  · intro c; exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_setConfirmed i _)

theorem raf_resetListed (w : CounterWorld) (peers : List PeerId) : RAFrame w (w.resetListed peers) := by
  unfold CounterWorld.resetListed
  apply raf_foldl
  intro acc c
  split
  · exact raf_resetKey _ _
  · exact raf_unconfirmKey _ _

theorem raf_commitConfirm (w : CounterWorld) (t : Token) (rows : List CtRow) : RAFrame w (w.commitConfirm t rows) := by
  unfold CounterWorld.commitConfirm
  dsimp only
  apply RAFrame.committed_right
  apply raf_foldl
  intro acc r
  split
  · exact RAFrame.refl _
  · exact raf_writePage _ _ _ _ _ _

theorem raf_commitFill (w : CounterWorld) (t : Token) (k : Key) (lo hi : Nat) (page : List Nat) (count at' : Nat)
    (version : Option Nat) : RAFrame w (w.commitFill t k lo hi page count at' version) := by
  unfold CounterWorld.commitFill
  split
  · exact RAFrame.of_chats rfl
  · split
    · exact RAFrame.of_chats rfl
    · apply RAFrame.committed_right
      apply raf_changeChat
      · intro c; rfl
      · intro c; rfl
      · intro c
        exact CtChat.IdxGrow.withIndex c (fun i => CounterIndex.ver_fill i _ _ _ _)

theorem raf_update' {w w' : CounterWorld} {k : Key} {f : CtChat → CtChat} (he : w'.chats = (w.update k f).chats)
    (hk : ∀ c, (f c).key = c.key) (hr : ∀ c, (f c).readAll = c.readAll) (hg : ∀ c : CtChat, c.IdxGrow (f c)) :
    RAFrame w w' := (raf_update w k hk hr hg).trans (RAFrame.of_chats he)

theorem raf_answerRequest (w : CounterWorld) (r : Token × Request × List (Key × Option Nat)) :
    RAFrame w (w.answerRequest r) := by
  unfold CounterWorld.answerRequest
  split
  · exact RAFrame.of_chats rfl
  · exact RAFrame.of_chats rfl
  · dsimp only
    refine raf_update' rfl ?_ ?_ ?_
    · intro c; rfl
    · intro c; rfl
    · intro c i hi; exact ⟨i, hi, Nat.le_refl _⟩

theorem CtRA.update {w : CounterWorld} (h : CtRA w) (k : Key) {f : CtChat → CtChat} (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).readAll = c.readAll) (hg : ∀ c : CtChat, c.IdxGrow (f c)) : CtRA (w.update k f) :=
  h.frame (raf_update w k hk hr hg) rfl

theorem CtRA.changeChat {w : CounterWorld} (h : CtRA w) (k : Key) {f : CtChat → CtChat}
    (hk : ∀ c, (f c).key = c.key) (hr : ∀ c, (f c).readAll = c.readAll) (hg : ∀ c : CtChat, c.IdxGrow (f c)) :
    CtRA (w.changeChat k f) :=
  h.frame (raf_changeChat w k hk hr hg) rfl

theorem applyPush_readAll (c : CtChat) (p : CtPush) : (CounterWorld.applyPush c p).readAll = c.readAll := by
  have : (CtChat.applyPushPre c p).readAll = c.readAll := by unfold CtChat.applyPushPre; split <;> rfl
  rw [CtChat.applyPush_eq]
  split
  · simp [CtChat.withIndex, this]
  · split <;> simp [CtChat.withIndex, this]

theorem applyPush_grow (c : CtChat) (p : CtPush) : c.IdxGrow (CounterWorld.applyPush c p) := by
  have hi := (CtChat.applyPushPre_parts c p).2.2.2.2.1
  rw [CtChat.applyPush_eq]
  split
  · exact fun i h => ⟨CtChat.keptStep p i, by simp [CtChat.withIndex, hi, h],
      Nat.le_trans (CounterIndex.ver_setMember i p.id false) (Nat.le_trans (Nat.le_succ _)
        (CounterIndex.ver_setConfirmed (i.setMember p.id false).touch false))⟩
  split
  · exact fun i h => ⟨i.setMember p.id true, by simp [CtChat.withIndex, hi, h], CounterIndex.ver_setMember i _ _⟩
  · exact fun i h => ⟨i.setMember p.id false, by simp [CtChat.withIndex, hi, h], CounterIndex.ver_setMember i _ _⟩
  · exact fun i h => ⟨i.delete p.id, by simp [CtChat.withIndex, hi, h], CounterIndex.ver_delete i _⟩

theorem CtRA.update' {w w' : CounterWorld} (h : CtRA w) {k : Key} {f : CtChat → CtChat}
    (he : w'.chats = (w.update k f).chats) (hc : w'.core = w.core) (hk : ∀ c, (f c).key = c.key)
    (hr : ∀ c, (f c).readAll = c.readAll) (hg : ∀ c : CtChat, c.IdxGrow (f c)) : CtRA w' :=
  (h.update k hk hr hg).of_chats he hc

theorem CtRA.event {w : CounterWorld} (h : CtRA w) (k : Key) (id : Nat) (kind : PushKind) (d : Bool)
    (server : List Nat → List Nat) : CtRA (w.event k id kind d server) := by
  unfold CounterWorld.event
  dsimp only
  split <;>
  · refine h.update' rfl rfl ?_ ?_ ?_
    · intro c; rfl
    · intro c; rfl
    · intro c i hi; exact ⟨i, hi, Nat.le_refl _⟩

theorem CtRA.killed {w : CounterWorld} (h : CtRA w) : CtRA w.killed := h.of_none rfl rfl

theorem CtRA.launched {w : CounterWorld} (h : CtRA w) : CtRA w.launched := by
  have h0 : CtRA { w with core := some Counters.initial } :=
    ⟨h.stored_frame (RAFrame.of_chats rfl), fun s hs => by cases hs; exact ram_initial⟩
  unfold CounterWorld.launched
  dsimp only
  split
  · exact h0
  · exact h0.feed _ trivial (fun k v hx => by cases hx)

theorem CtRA.afterMain {w : CounterWorld} (h : CtRA w) (main : World) (c : Choice) : CtRA (w.afterMain main c) := by
  unfold CounterWorld.afterMain
  split
  · exact h.killed
  · split
    · exact h.launched
    · exact h
  · split
    · split
      · exact h.frame (raf_resetListed _ _) (keeps_resetListed _ _).1.core
      · exact h
    · exact h
  · split
    · split
      · exact (h.frame (raf_resetListed _ _) (keeps_resetListed _ _).1.core).launched
      · exact h
    · exact h
  · exact h

/-- The operation behind a commit to perform: committing, the commit its own, its answer record there. -/
theorem commit_owner {w : CounterWorld} {s : State} (hf : CtFlight w s) {t : Token} {p : Plan Token}
    (hew : Effect.commit t p ∈ w.effects) :
    ∃ o ∈ s.running, o.token = t ∧ o.stage = .committing ∧ ∃ c, p = o.request.plan c ∧ ∃ a, (c, a) ∈ w.answered := by
  obtain ⟨o, ho, htok, hst⟩ := hf.owned.commits t p hew
  have parts := opToks_parts hf.nodup
  have hte : t ∈ w.effects.filterMap effOpTok := List.mem_filterMap.mpr ⟨_, hew, rfl⟩
  have hv := hf.ev o ho
  unfold CtEv at hv
  rw [hst] at hv
  simp only at hv
  rcases hv with ⟨c, hc, a, ha⟩ | ⟨r, hr⟩
  · have := ct_eq_of_nodup_filterMap parts.1 hc hew (by rw [htok]; rfl) rfl
    injection this with _ h2
    exact ⟨o, ho, htok, hst, c, h2.symm, a, ha⟩
  · exact absurd (List.mem_filterMap.mpr ⟨_, hr, by rw [htok]; rfl⟩) (parts.2.2.2.2.1 t hte)

/-- A commit carrying an answer: a frame, but a read-all's, whose operation is committing. -/
theorem CtRA.commitAnswer {w : CounterWorld} (h : CtRA w) {s : State} (hs : w.core = some s) (t content : Token)
    (hrec : ∀ c' k v, w.answered.find? (·.1 == content) = some (c', .read k v) →
      ∃ o ∈ s.running, o.request = .readAll k v ∧ o.stage = .committing) : CtRA (w.commitAnswer t content) := by
  have hcore := (commitAnswer_parts w t content).1
  suffices hfr : RAFrame w (w.commitAnswer t content) ∨ CtRA (w.commitAnswer t content) by
    rcases hfr with hfr | hfr
    · exact h.frame hfr hcore
    · exact hfr
  unfold CounterWorld.commitAnswer
  dsimp only
  split
  · left; exact (RAFrame.of_chats rfl).trans (raf_commitConfirm _ _ _)
  · left; exact (RAFrame.of_chats rfl).trans (raf_commitFill _ _ _ _ _ _ _ _ _)
  · rename_i c' k v hfind
    right
    obtain ⟨o, ho, hreq, hst⟩ := hrec c' k v hfind
    exact CtRA.commitRead (w := { w with answered := w.answered.filter (·.1 != content) }) (h.of_chats rfl rfl) hs ho
      hreq hst t
  · left; exact RAFrame.of_chats rfl

theorem CtRA.performEffect {w : CounterWorld} (h : CtRA w) (hL : CtLInv w) {i : Nat} {e : Effect Token}
    (he : w.effects[i]? = some e) : CtRA ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  have h0 : CtRA { w with effects := w.effects.eraseIdx i } := h.of_chats rfl rfl
  have hew : e ∈ w.effects := List.mem_of_getElem? he
  cases e with
  | send t r => exact h0.of_chats rfl rfl
  | startTimer t d => exact h0.of_chats rfl rfl
  | cancel t => exact h0.of_chats rfl rfl
  | commit t p =>
    have hcs : ∃ s, w.core = some s := by
      cases hc : w.core with
      | none =>
        have hidle : w.Idle := by unfold CtLInv at hL; rw [hc] at hL; exact hL
        rw [hidle.1] at hew; cases hew
      | some s => exact ⟨s, rfl⟩
    obtain ⟨s, hc⟩ := hcs
    · have hf := (hL.on s hc).1
      obtain ⟨o, ho, htok, hst, c, hp, a, ha⟩ := commit_owner hf hew
      have hew' : Effect.commit o.token (o.request.plan c) ∈ w.effects := by rw [htok, ← hp]; exact hew
      have hrec : ∀ c' k v, w.answered.find? (·.1 == c) = some (c', .read k v) →
          ∃ o ∈ s.running, o.request = .readAll k v ∧ o.stage = .committing := by
        intro c' k v hfind
        have hmem := List.mem_of_find?_eq_some hfind
        have hc' : c' = c := by simpa using List.find?_some hfind
        subst hc'
        have hfit := (hf.recs (c', .read k v) hmem o ho).2 hew'
        refine ⟨o, ho, ?_, hst⟩
        revert hfit
        cases o.request with
        | confirm keys => intro hfit; obtain ⟨rows, hr, _⟩ := hfit; cases hr
        | fill k' lo hi => intro hfit; obtain ⟨_, _, _, _, _, _, _, hr⟩ := hfit; cases hr
        | readAll k' v' => intro hfit; cases hfit; rfl
      have hs0 : ({ w with effects := w.effects.eraseIdx i } : CounterWorld).core = some s := hc
      rw [hp]
      cases o.request with
      | confirm keys => exact h0.commitAnswer hs0 t c hrec
      | fill k lo hi => exact h0.commitAnswer hs0 t c hrec
      | readAll k v => exact h0.commitAnswer hs0 t c hrec

/-- Every counters move keeps the read-alls. -/
theorem CtRA.next {w w' : CounterWorld} (h : CtRA w) (hL : CtLInv w) {c : CtChoice} (hn : w.next c = some w') :
    CtRA w' := by
  cases c with
  | perform i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, he, rfl⟩ := hn
    exact h.performEffect hL he
  | answer i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    obtain ⟨_, _, _, _, _, _, _, hcore, _, _⟩ := answerRequest_parts { w with requests := w.requests.eraseIdx i } r
    exact (h.of_chats rfl rfl).frame (raf_answerRequest _ r) hcore
  | fail i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨r, _, rfl⟩ := hn
    exact h.of_chats rfl rfl
  | deliver i =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i hcs
      simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, hx, rfl⟩ := hn
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hcs
      have hok : InboxOk x := (hL.on s hs).1.inbox x (List.mem_of_getElem? hx)
      refine CtRA.feed ?_ x hok.benign (fun k v hxe => by subst hxe; simp [InboxOk] at hok)
      exact h.of_chats rfl rfl
    · cases hn
  | fire i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨t, _, rfl⟩ := hn
    exact h.of_chats rfl rfl
  | push i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, _, rfl⟩ := hn
    refine CtRA.changeChat ?_ p.key ?_ ?_ ?_
    · exact h.of_chats rfl rfl
    · intro c; exact (CtChat.frame_applyPush p).key c
    · intro c; exact applyPush_readAll c p
    · intro c; exact applyPush_grow c p
  | ack k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn
        refine h.update' rfl rfl ?_ ?_ ?_
        · intro c; rfl
        · intro c; rfl
        · intro c i hi
          exact ⟨i.touch, by simp [CtChat.withIndex, CtChat.touch, hi], CounterIndex.ver_touch i⟩
      · cases hn
    · cases hn
  | wantReadAll k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · rename_i core c0 _ h0
      split at hn
      · rename_i v hv
        split at hn
        · cases hn
        · cases hn
          exact h.feed _ trivial (fun k' v' hx => by
            cases hx; unfold CounterWorld.readAllOf; rw [h0]; exact hv)
      · cases hn
    · cases hn
  | stats k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
          refine CtRA.feed ?_ _ trivial (fun k v hx => by cases hx)
          exact h.of_chats rfl rfl
        · cases hn
      · cases hn
    · cases hn
  | member k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.event _ _ _ _ _
      · cases hn
    · cases hn
  | seen k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.event _ _ _ _ _
      · cases hn
    · cases hn
  | delete k id d =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.event _ _ _ _ _
      · cases hn
    · cases hn
  | readLocal k id =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · split at hn
        · cases hn
          refine CtRA.changeChat h k ?_ ?_ ?_
          · intro c; rfl
          · intro c; rfl
          · intro c i hi
            exact ⟨i.setMember id false, by simp [CtChat.withIndex, hi], CounterIndex.ver_setMember i id false⟩
        · cases hn
      · cases hn
    · cases hn
  | readAllLocal k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    refine h.zero k ?_ ?_ ?_
    · intro c; rfl
    · intro c; exact ⟨_, rfl, rfl⟩
    · intro c i hi
      refine ⟨_, rfl, ?_⟩
      rw [hi]
      exact CounterIndex.ver_zeroed i
  | «show» keys =>
    simp only [CounterWorld.next] at hn
    split at hn
    · cases hn
      refine CtRA.feed ?_ _ trivial (fun k v hx => by cases hx)
      exact h.of_chats rfl rfl
    · cases hn
  | jump k =>
    simp only [CounterWorld.next] at hn
    split at hn
    · split at hn
      · cases hn; exact h.feed _ trivial (fun k v hx => by cases hx)
      · cases hn
    · cases hn
  | page k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.frame (raf_writePage _ _ _ _ _ _) rfl
  | reset k =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact h.frame (raf_resetKey _ _) rfl
  | lose i =>
    simp only [CounterWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨p, _, rfl⟩ := hn
    refine CtRA.update ?_ p.key ?_ ?_ ?_
    · exact h.of_chats rfl rfl
    · intro c; rfl
    · intro c; rfl
    · intro c i hi; exact ⟨i, hi, Nat.le_refl _⟩

theorem ctRA_step {w w' : UWorld} (hL : CtLInv w.ct) (h : CtRA w.ct) (hs : UStep w w') : CtRA w'.ct := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, _, rfl⟩ := hc
    exact (h.afterMain _ _).of_chats rfl rfl
  | ct c =>
    simp only [UWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨ct, hct, rfl⟩ := hc
    simp only [CounterWorld.move, Option.map_eq_some_iff] at hct
    obtain ⟨ct0, hct0, rfl⟩ := hct
    exact (h.next hL hct0).of_chats rfl rfl

theorem initial_ra {chats : List CtChat} (hc : ∀ c ∈ chats, c.Initial) : CtRA { chats } := by
  refine ⟨fun k v hv => ?_, fun s hs => by cases hs⟩
  unfold CounterWorld.readAllOf at hv
  cases h0 : ({ chats } : CounterWorld).chatOf k with
  | none => rw [h0] at hv; cases hv
  | some c =>
    rw [h0] at hv
    have hm := (CounterWorld.chatOf_mem h0).1
    have hr := (hc c hm).2.2.2.2.1
    simp only [Option.bind_some, hr] at hv
    cases hv

/-- Every reachable world's read-alls are held. -/
theorem ctRA_always {w : UWorld} (h : UReachable w) : CtRA w.ct := by
  induction h with
  | initial _ _ _ _ _ chats _ _ _ _ hc => exact initial_ra hc
  | fresh _ _ _ _ _ _ chats _ _ _ _ hc => exact initial_ra hc
  | step hr hs ih => exact ctRA_step (ctLInv_always hr) ih hs

/-- A read-all request out has its key's read-all stored, at least its version (its operation is at its request). -/
theorem ra_request_held {w : CounterWorld} (h : CtRA w) (hL : CtLInv w) :
    ∀ q ∈ w.requests, ∀ k v, q.2.1 = .readAll k v → ∃ v', w.readAllOf k = some v' ∧ v ≤ v' := by
  intro q hq k v hqr
  cases hc : w.core with
  | none =>
    have hidle : w.Idle := by unfold CtLInv at hL; rw [hc] at hL; exact hL
    rw [hidle.2.1] at hq; cases hq
  | some s =>
    have hf := (hL.on s hc).1
    have parts := opToks_parts hf.nodup
    obtain ⟨o, ho, htok, hst⟩ := hf.owned.requests q hq
    have htq : q.1 ∈ w.requests.map (·.1) := List.mem_map.mpr ⟨q, hq, rfl⟩
    have hv := hf.ev o ho
    unfold CtEv at hv
    rw [hst] at hv
    simp only at hv
    have hreq : o.request = q.2.1 := by
      rcases hv with hv | ⟨vs, hv⟩ | ⟨e', hv⟩ | ⟨hv, _⟩
      · exact absurd htq (parts.2.2.2.1 _ (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩))
      · have := CounterWorld.eq_of_nodup_map parts.2.1 hv hq (by simp [htok])
        rw [← this]
      · exact absurd (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩) (parts.2.2.2.2.2 _ htq)
      · exact absurd (List.mem_filterMap.mpr ⟨_, hv, by rw [htok]; rfl⟩) (parts.2.2.2.2.2 _ htq)
    exact (h.machine s hc).req o ho k v (by rw [hreq, hqr]) hst

end Model

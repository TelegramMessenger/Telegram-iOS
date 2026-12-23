import Proofs.Refresh.Live

/-!
The refresh world's liveness (launch sync time, Part 4a, Task 5; nothing trails, no hypothesis beyond reachability):

- `rx_refreshed_reachable`: from every reachable world, quiescent steps reach one where the account and every channel
  are synced (M3's run to a terminal world comes first: it delivers every session reset the M3 world owes, a lost
  refresh push's among them, so no push-signalled entry is left owed by a loss) and every trigger so far has been
  followed by a stored answer computed after it (`RxSynced`), through lost pushes, failures and the hold. After the M3
  run: the release (the cap), every change push delivered, a drain of what is on its way (`rx_drain`: perform, answer,
  deliver, under a lexicographic measure: the fired timers in the inbox, the due marks, the items' weights), and from the
  settled world one cycle per owed entry (`rx_cycle`: its retry timer fired and taken, its send and the send's lease
  performed, the request answered and stored), each lowering the owed entries. The drain and the cycles fire no lease:
  a lease left in the world's timers changes nothing here (`Proofs/Refresh/Stall.lean` fires them).
- `rx_not_starved`: an owed version is stored on some quiescent run: the version owed only grows until an answer at
  least as new is stored (`RxCovered`, kept by every step).
-/

namespace Model

open SyncCore SyncCore.Refresh

/-! ### Quiescent runs -/

theorem RXQuiescentRun.trans {a b c : RXWorld} (r1 : RXQuiescentRun a b) (r2 : RXQuiescentRun b c) : RXQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem RXQuiescentStep.rxstep {w w' : RXWorld} (s : RXQuiescentStep w w') : RXStep w w' := by
  cases s with
  | main c _ _ hn => exact .next _ hn
  | rx c _ hn => exact .next _ hn

theorem RXQuiescentRun.reachable {w w' : RXWorld} (h : RXReachable w) (r : RXQuiescentRun w w') : RXReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (.step h s.rxstep)

theorem rx_qstep {W : RXWorld} {c : RxChoice} (hq : c.quiescent = true) {rx' : RefreshWorld}
    (hn : W.rx.next c = some rx') : RXQuiescentStep W { W with rx := rx' } :=
  .rx c hq (by simp [RXWorld.next, hn])

theorem rx_qrun1 {W : RXWorld} {c : RxChoice} (hq : c.quiescent = true) {rx' : RefreshWorld}
    (hn : W.rx.next c = some rx') : RXQuiescentRun W { W with rx := rx' } := .step (rx_qstep hq hn) (.refl _)

/-- An M3 quiescent run, lifted: the refresh world follows it. -/
theorem rx_lift_main {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : RXWorld, W.main = m → ∃ W', RXQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => intro W hm; exact ⟨W, .refl W, hm⟩
  | @step w0 m1 nn m2 s _ ih =>
    intro W hm
    obtain ⟨c, hq, hwat, hn⟩ := s
    subst hm
    have st : RXQuiescentStep W { main := m1, rx := W.rx.afterMain W.main c } :=
      .main c hq hwat (by simp [RXWorld.next, hn])
    obtain ⟨W', r', hm'⟩ := ih { main := m1, rx := W.rx.afterMain W.main c } rfl
    exact ⟨W', .step st r', hm'⟩

/-! ### The M3 phase, the release, the pushes -/

/-- The M3 run to a terminal world, lifted: the M3 world synced with nothing owed, the machine running. -/
theorem rx_main_phase {w : RXWorld} (h : RXReachable w) :
    ∃ W1, RXQuiescentRun w W1 ∧ W1.rx.core.isSome = true ∧ Reachable W1.main ∧ Terminal W1.main := by
  have hm := rx_main_reachable h
  obtain ⟨_, m', r, ht⟩ := Proofs.run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1⟩ := rx_lift_main r w rfl
  have h1 := r1.reachable h
  obtain ⟨c, hcore, _⟩ := Proofs.terminal_idle hm' ht
  have hst := Proofs.terminal_state hm' ht
  refine ⟨W1, r1, ?_, hm1 ▸ hm', hm1 ▸ ht⟩
  rw [(rxSafe_always h1).link, hm1]; simp [hcore, hst]

/-- The release: the world's word and the machine's hold off. -/
theorem rx_release {W : RXWorld} (h : RXReachable W) (hc : W.rx.core.isSome = true) :
    ∃ W', RXQuiescentRun W W' ∧ W'.main = W.main ∧ W'.rx.core.isSome = true ∧ W'.rx.held = false := by
  have hn : W.rx.next .release = some (({ W.rx with held := false } : RefreshWorld).feed (.held false)) := rfl
  exact ⟨_, rx_qrun1 rfl hn, rfl, by simp only; rw [rx_feed_core_isSome]; exact hc,
    by simp only; rw [(rx_feed_fields _ _).2.1]⟩

/-- Every change push on its way delivered. -/
theorem rx_push_phase : ∀ n (W : RXWorld), RXReachable W → W.rx.core.isSome = true → W.rx.held = false →
    W.rx.pushes.length = n →
    ∃ W', RXQuiescentRun W W' ∧ W'.main = W.main ∧ W'.rx.core.isSome = true ∧ W'.rx.held = false ∧ W'.rx.pushes = [] := by
  intro n
  induction n with
  | zero => intro W _ hc hh hn; exact ⟨W, .refl W, rfl, hc, hh, List.eq_nil_of_length_eq_zero hn⟩
  | succ n ih =>
    intro W h hc hh hn
    cases hp : W.rx.pushes with
    | nil => rw [hp] at hn; cases hn
    | cons e rest =>
      have hnext : W.rx.next (.deliverPush 0) =
          some (({ W.rx with pushes := W.rx.pushes.eraseIdx 0 } : RefreshWorld).owe e |>.feed (.due e)) := by
        simp [RefreshWorld.next, hc, hp]
      have st := rx_qstep (W := W) (by rfl) hnext
      obtain ⟨W', r', hm', hc', hh', hp'⟩ := ih _ (.step h st.rxstep)
        (by simp only; rw [rx_feed_core_isSome]; exact hc) (by simp only; rw [(rx_feed_fields _ _).2.1]; exact hh)
        (by simp only; rw [(rx_feed_fields _ _).2.2.2.2.2]; simp [RefreshWorld.owe, RefreshWorld.update, hp]
            rw [hp] at hn; simpa using hn)
      exact ⟨W', .step st r', hm', hc', hh', hp'⟩

/-! ### The drain -/

def rxTF (rx : RefreshWorld) : Nat :=
  (rx.inbox.filter fun m => match m with | .timerFired _ => true | _ => false).length

def rxDue (rx : RefreshWorld) : Nat :=
  match rx.core with
  | some s => (Entry.all.filter fun e => (s.of e).due).length
  | none => 0

def rxEffW (e : Effect) : Nat := if e.isSend then 4 else 1

def rxMsgW (m : RxMsg) : Nat :=
  match m with
  | .timerFired _ => 0
  | _ => 2

/-- The weight of what is on its way: a send four, a timer's effect one, a request three, an answer or failure two. -/
def rxW (rx : RefreshWorld) : Nat := (rx.effects.map rxEffW).sum + 3 * rx.requests.length + (rx.inbox.map rxMsgW).sum

/-- Nothing on its way but the world's timers. -/
def RxSettled (rx : RefreshWorld) : Prop := rx.effects = [] ∧ rx.requests = [] ∧ rx.inbox = []

theorem filter_len_mono {α : Type} (l : List α) {p q : α → Bool} (h : ∀ a, q a = true → p a = true) :
    (l.filter q).length ≤ (l.filter p).length := by
  induction l with
  | nil => simp
  | cons a l ih =>
    simp only [List.filter_cons]
    by_cases hq : q a = true
    · simp only [hq, h a hq, ite_true, List.length_cons]; omega
    · simp only [hq, Bool.false_eq_true, ite_false]; split <;> (try simp only [List.length_cons]) <;> omega

theorem filter_len_lt {α : Type} (l : List α) {p q : α → Bool} (h : ∀ a, q a = true → p a = true)
    {x : α} (hx : x ∈ l) (hpx : p x = true) (hqx : q x = false) : (l.filter q).length < (l.filter p).length := by
  induction l with
  | nil => cases hx
  | cons a l ih =>
    simp only [List.filter_cons]
    rcases List.mem_cons.mp hx with rfl | hx'
    · simp only [hpx, hqx, ite_true, Bool.false_eq_true, ite_false, List.length_cons]
      have := filter_len_mono l h; omega
    · have := ih hx'
      by_cases hq : q a = true
      · simp only [hq, h a hq, ite_true, List.length_cons]; omega
      · simp only [hq, Bool.false_eq_true, ite_false]; split <;> (try simp only [List.length_cons]) <;> omega

theorem sum_effW_of_noSend (E : List Effect) (h : ∀ e ∈ E, e.isSend = false) :
    (E.map rxEffW).sum = (E.filter fun e => !e.isSend).length := by
  induction E with
  | nil => rfl
  | cons a l ih =>
    have ha := h a (List.mem_cons_self ..)
    simp only [List.map_cons, List.sum_cons, List.filter_cons, rxEffW, ha, Bool.not_false, ite_true,
      List.length_cons, Bool.false_eq_true, ite_false]
    rw [ih (fun e he => h e (List.mem_cons_of_mem _ he))]; omega

theorem rx_due_step {s : State} (hs : s.Ok) (x : Input) (htrg : ∀ e, ¬ x.triggers s e) :
    (Entry.all.filter fun e => ((s.step x).state.of e).due).length ≤ (Entry.all.filter fun e => (s.of e).due).length ∧
      ((∃ t e b, Effect.send t e b ∈ (s.step x).effects.toList) →
        (Entry.all.filter fun e => ((s.step x).state.of e).due).length <
          (Entry.all.filter fun e => (s.of e).due).length) := by
  have T := step_trans hs x
  have hmono : ∀ e, ((s.step x).state.of e).due = true → (s.of e).due = true := by
    intro e h; rcases T.dueFrom e h with h | h
    · exact h
    · exact absurd h (htrg e)
  refine ⟨filter_len_mono _ hmono, fun ⟨t, e, b, hb⟩ => ?_⟩
  obtain ⟨_, _, hd, hd'⟩ := T.sends t e b hb
  have hd0 : (s.of e).due = true := by rcases hd with h | h; exact h; exact absurd h (htrg e)
  exact filter_len_lt _ hmono (Entry.mem_all e) hd0 hd'

/-- One drain move: perform, answer or deliver the first item, lowering the measure lexicographically. -/
theorem rx_drain_step {W : RXWorld} (h : RXReachable W) {s : State} (hc : W.rx.core = some s)
    (hh : W.rx.held = false) (hns : ¬ RxSettled W.rx) :
    ∃ W1, RXQuiescentStep W W1 ∧ W1.main = W.main ∧ W1.rx.core.isSome = true ∧ W1.rx.held = false ∧
      W1.rx.pushes = W.rx.pushes ∧
      (rxTF W1.rx < rxTF W.rx ∨ (rxTF W1.rx = rxTF W.rx ∧
        (rxDue W1.rx < rxDue W.rx ∨ (rxDue W1.rx ≤ rxDue W.rx ∧ rxW W1.rx < rxW W.rx)))) := by
  have I := rxInv_always h
  have hok : s.Ok := ((I.safe.core s hc).1).ok
  have hsome : W.rx.core.isSome = true := by rw [hc]; rfl
  cases he : W.rx.effects with
  | cons eff rest =>
    have hn : W.rx.next (.perform 0) = some ({ W.rx with effects := rest }.performEffect eff) := by
      simp [RefreshWorld.next, he]
    refine ⟨_, rx_qstep rfl hn, rfl, by simp only; rw [(rx_performEffect_fields _ _).1]; exact hsome,
      by simp only; rw [(rx_performEffect_fields _ _).2.2.1]; exact hh, by cases eff <;> rfl, .inr ⟨?_, .inr ⟨?_, ?_⟩⟩⟩
    · cases eff <;> rfl
    · simp only [rxDue, (rx_performEffect_fields _ _).1]; exact Nat.le_refl _
    · cases eff with
      | send t e b =>
        simp only [rxW, RefreshWorld.performEffect, he, List.map_cons, List.sum_cons, rxEffW, Effect.isSend, ite_true,
          List.length_append, List.length_cons, List.length_nil]
        omega
      | startTimer T ms =>
        simp only [rxW, RefreshWorld.performEffect, he, List.map_cons, List.sum_cons, rxEffW, Effect.isSend,
          Bool.false_eq_true, ite_false]
        omega
  | nil =>
    cases hr : W.rx.requests with
    | cons r rest =>
      have hn : W.rx.next (.answer 0) = some ({ W.rx with requests := rest }.answerRequest r) := by
        simp [RefreshWorld.next, hr]
      refine ⟨_, rx_qstep rfl hn, rfl, hsome, hh, rfl, .inr ⟨?_, .inr ⟨Nat.le_refl _, ?_⟩⟩⟩
      · simp [rxTF, RefreshWorld.answerRequest, List.filter_append]
      · simp only [rxW, RefreshWorld.answerRequest, he, hr, List.map_append, List.sum_append, List.length_cons,
          List.map_cons, List.map_nil, List.sum_cons, List.sum_nil, rxMsgW]
        omega
    | nil =>
      cases hi : W.rx.inbox with
      | nil => exact absurd ⟨he, hr, hi⟩ hns
      | cons m rest =>
        have hn : W.rx.next (.deliver 0) = some ({ W.rx with inbox := rest }.deliverMsg m) := by
          simp [RefreshWorld.next, hsome, hi]
        have hcore1 : ({ W.rx with inbox := rest } : RefreshWorld).core = some s := hc
        -- an answer or a failure: the machine's step, its effects the world's only ones
        have fedLex : ∀ (rx0 : RefreshWorld) (x : Input), rx0.core = some s → rx0.effects = [] → rx0.requests = [] →
            rx0.inbox = rest → rx0.held = false → rx0.pushes = W.rx.pushes → (∀ e, ¬ x.triggers s e) →
            (∀ T, m ≠ .timerFired T) →
            rxTF (rx0.feed x) = rxTF W.rx ∧ (rxDue (rx0.feed x) < rxDue W.rx ∨
              (rxDue (rx0.feed x) ≤ rxDue W.rx ∧ rxW (rx0.feed x) < rxW W.rx)) := by
          intro rx0 x h0 he0 hr0 hi0 _ _ htrg hm
          rw [rx_feed_some h0]
          obtain ⟨hdle, hdlt⟩ := rx_due_step hok x htrg
          refine ⟨?_, ?_⟩
          · simp only [rxTF, hi0, hi, List.filter_cons]
            cases m with
            | timerFired T => exact absurd rfl (hm T)
            | answered _ _ _ => rfl
            | failed _ => rfl
          · by_cases hsend : ∃ t e b, Effect.send t e b ∈ (s.step x).effects.toList
            · exact .inl (by simp only [rxDue, hc]; exact hdlt hsend)
            · refine .inr ⟨by simp only [rxDue, hc]; exact hdle, ?_⟩
              have hns : ∀ e ∈ (s.step x).effects.toList, e.isSend = false := by
                intro e hm'
                cases e with
                | send t e' b => exact absurd ⟨t, e', b, hm'⟩ hsend
                | startTimer _ _ => rfl
              have hsum := sum_effW_of_noSend _ hns
              have hle := (step_effects s x).2 hns
              simp only [rxW, he0, hr0, hi0, he, hr, hi, List.nil_append, hsum, List.length_nil, List.map_cons,
                List.sum_cons]
              cases m with
              | timerFired T => exact absurd rfl (hm T)
              | answered _ _ _ => simp only [rxMsgW]; omega
              | failed _ => simp only [rxMsgW]; omega
        cases m with
        | answered t e v =>
          obtain ⟨h1, h2⟩ := fedLex (({ W.rx with inbox := rest } : RefreshWorld).update e (·.storeAt v))
            (.answered t (rxExecutorNext e)) hcore1 he hr rfl hh rfl (fun _ h => h) (fun _ h => by cases h)
          exact ⟨_, rx_qstep rfl hn, rfl, by rw [rx_next_core_isSome hn]; exact hsome,
            by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.1]; exact hh,
            by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.2.2.2.2]; rfl, .inr ⟨h1, h2⟩⟩
        | failed t =>
          obtain ⟨h1, h2⟩ := fedLex ({ W.rx with inbox := rest } : RefreshWorld) (.failed t) hcore1 he hr rfl hh rfl
            (fun _ h => h) (fun _ h => by cases h)
          exact ⟨_, rx_qstep rfl hn, rfl, by rw [rx_next_core_isSome hn]; exact hsome,
            by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.1]; exact hh,
            by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.2.2.2.2], .inr ⟨h1, h2⟩⟩
        | timerFired T =>
          obtain ⟨_, _, _, hf4, _, hf6, hf7⟩ := rx_oweTimed_fields ({ W.rx with inbox := rest } : RefreshWorld) T
          refine ⟨_, rx_qstep rfl hn, rfl, by rw [rx_next_core_isSome hn]; exact hsome,
            by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.1, hf7]; exact hh,
            by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.2.2.2.2, hf6], .inl ?_⟩
          simp only [rxTF, RefreshWorld.deliverMsg, (rx_feed_fields _ _).2.2.2.1, hf4, hi, List.filter_cons, ite_true,
            List.length_cons]
          omega

/-- The drain: from a reachable world whose machine runs, released, refresh moves reach a settled world. -/
theorem rx_drain : ∀ a b c (W : RXWorld), RXReachable W → W.rx.core.isSome = true → W.rx.held = false →
    rxTF W.rx = a → rxDue W.rx = b → rxW W.rx = c →
    ∃ W', RXQuiescentRun W W' ∧ W'.main = W.main ∧ W'.rx.core.isSome = true ∧ W'.rx.held = false ∧
      W'.rx.pushes = W.rx.pushes ∧ RxSettled W'.rx := by
  intro a
  induction a using Nat.strongRecOn with
  | _ a iha =>
  intro b
  induction b using Nat.strongRecOn with
  | _ b ihb =>
  intro c
  induction c using Nat.strongRecOn with
  | _ c ihc =>
  intro W h hc hh ha hb hcc
  by_cases hs : RxSettled W.rx
  · exact ⟨W, .refl W, rfl, hc, hh, rfl, hs⟩
  obtain ⟨s, hs'⟩ := Option.isSome_iff_exists.mp hc
  obtain ⟨W1, st, hm, hc1, hh1, hp1, hlex⟩ := rx_drain_step h hs' hh hs
  have h1 := RXReachable.step h st.rxstep
  have glue : ∀ W2 : RXWorld, RXQuiescentRun W1 W2 → W2.main = W1.main → W2.rx.core.isSome = true →
      W2.rx.held = false → W2.rx.pushes = W1.rx.pushes → RxSettled W2.rx →
      ∃ W', RXQuiescentRun W W' ∧ W'.main = W.main ∧ W'.rx.core.isSome = true ∧ W'.rx.held = false ∧
        W'.rx.pushes = W.rx.pushes ∧ RxSettled W'.rx :=
    fun W2 r2 hm2 hc2 hh2 hp2 hs2 => ⟨W2, .step st r2, hm2.trans hm, hc2, hh2, hp2.trans hp1, hs2⟩
  rcases hlex with hlt | ⟨heq, hlt | ⟨hle, hlt⟩⟩
  · obtain ⟨W2, r2, hm2, hc2, hh2, hp2, hs2⟩ := iha _ (ha ▸ hlt) _ _ W1 h1 hc1 hh1 rfl rfl rfl
    exact glue W2 r2 hm2 hc2 hh2 hp2 hs2
  · obtain ⟨W2, r2, hm2, hc2, hh2, hp2, hs2⟩ := ihb _ (hb ▸ hlt) _ W1 h1 hc1 hh1 (heq.trans ha) rfl rfl
    exact glue W2 r2 hm2 hc2 hh2 hp2 hs2
  · rcases Nat.lt_or_eq_of_le hle with hlt' | heq'
    · obtain ⟨W2, r2, hm2, hc2, hh2, hp2, hs2⟩ := ihb _ (hb ▸ hlt') _ W1 h1 hc1 hh1 (heq.trans ha) rfl rfl
      exact glue W2 r2 hm2 hc2 hh2 hp2 hs2
    · obtain ⟨W2, r2, hm2, hc2, hh2, hp2, hs2⟩ := ihc _ (hcc ▸ hlt) W1 h1 hc1 hh1 (heq.trans ha) (heq'.trans hb) rfl
      exact glue W2 r2 hm2 hc2 hh2 hp2 hs2

/-! ### One cycle per owed entry -/

theorem filter_len_mono_mem {α : Type} (l : List α) {p q : α → Bool} (h : ∀ a ∈ l, q a = true → p a = true) :
    (l.filter q).length ≤ (l.filter p).length := by
  induction l with
  | nil => simp
  | cons a l ih =>
    have ih' := ih (fun x hx => h x (List.mem_cons_of_mem _ hx))
    simp only [List.filter_cons]
    by_cases hq : q a = true
    · simp only [hq, h a (List.mem_cons_self ..) hq, ite_true, List.length_cons]; omega
    · simp only [hq, Bool.false_eq_true, ite_false]; split <;> (try simp only [List.length_cons]) <;> omega

/-- A settled world whose machine runs released: nothing in flight, nothing due. -/
theorem rx_settled_idle {W : RXWorld} (h : RXReachable W) {s : State} (hc : W.rx.core = some s)
    (hh : W.rx.held = false) (hs : RxSettled W.rx) : ∀ e, (s.of e).inFlight = none ∧ (s.of e).due = false := by
  have I := rxInv_always h
  have O := I.on s hc
  obtain ⟨hr, hl, hheld⟩ := I.safe.core s hc
  have hok := hr.ok
  have hft : W.rx.flightTokens = [] := by rw [rx_flightTokens_eq, hs.1, hs.2.1, hs.2.2]; rfl
  have hnf : ∀ e, (s.of e).inFlight = none := by
    intro e; cases h' : (s.of e).inFlight with
    | none => rfl
    | some t => have := O.flying e t h'; rw [hft] at this; cases this
  have hcount : s.active = 0 := by
    unfold State.active
    rw [List.length_eq_zero_iff, List.filter_eq_nil_iff]
    intro x hx; rw [← hok.of_eq hx, hnf]; simp
  intro e
  refine ⟨hnf e, ?_⟩
  cases hd : (s.of e).due with
  | false => rfl
  | true =>
    have := idle_always hr (hheld.trans hh) hl (s.of e) (hok.of_mem e) hd
    rw [hnf, hcount] at this; simp [cap] at this

/-- In flight: at most the one entry that may be. -/
theorem rx_count_inFlight_le_one {s : State} (hs : s.Ok) (e : Entry) (h : ∀ e', e' ≠ e → (s.of e').inFlight = none) :
    s.inFlight ≤ 1 := by
  unfold State.inFlight
  refine Nat.le_trans (filter_len_mono_mem _ (fun x hx hfl => ?_)) (filter_entry_le_one hs.distinct e)
  by_cases hxe : x.entry = e
  · simp [hxe]
  · have := h x.entry hxe; rw [hs.of_eq hx] at this; rw [this] at hfl; cases hfl

/-- What counts toward the cap is in flight. -/
theorem active_le_inFlight (s : State) : s.active ≤ s.inFlight :=
  filter_len_mono _ (fun x h => by simp only [Bool.and_eq_true] at h; exact h.1)

theorem rx_list_single {α : Type} {l : List α} {x : α} (hx : x ∈ l) (hl : l.length ≤ 1) : l = [x] := by
  match l, hx with
  | [y], hx => simp at hx; rw [hx]
  | _ :: _ :: _, _ => simp at hl

/-- Sends each with its lease, all under one token, the sends' tokens distinct: at most one pair. -/
theorem rx_pairs_one {L : List (Token × Entry × Bool)} {t : Token} (hall : ∀ p ∈ L, p.1 = t)
    (hnd : ((L.flatMap leasePair).filterMap Effect.sendToken).Nodup) : L.length ≤ 1 := by
  match L, hall, hnd with
  | [], _, _ => simp
  | [_], _, _ => simp
  | a :: b :: rest, hall, hnd =>
    have ha := hall a (List.mem_cons_self ..)
    have hb := hall b (List.mem_cons_of_mem _ (List.mem_cons_self ..))
    simp [List.flatMap_cons, leasePair, Effect.sendToken, ha, hb] at hnd

/-- An idle, released machine takes its entry's fired timer: it sends that entry, and only it, with the send's lease. -/
theorem rx_timer_taken {s : State} (hr : Reaches s) (hh : s.held = false) (hl : s.launched = true)
    (hidle : ∀ e, (s.of e).inFlight = none ∧ (s.of e).due = false) {e : Entry} {T : Token} (hT : (s.of e).timer = some T) :
    ∃ t b, (s.step (.timerFired T)).effects.toList = [.send t e b, .startTimer t leaseMillis] ∧
      ((s.step (.timerFired T)).state.of e).inFlight = some t ∧
      (∀ e', ((s.step (.timerFired T)).state.of e').due = false) ∧
      (∀ e', e' ≠ e → ((s.step (.timerFired T)).state.of e').inFlight = none) := by
  have hok := hr.ok
  have T2 := step_trans hok (.timerFired T)
  have htrg : ∀ e', Input.triggers s (.timerFired T) e' ↔ e' = e := by
    intro e'
    simp only [Input.triggers]
    constructor
    · intro h; exact hok.timer_inj ((hok.timed?_iff T e').mp h) hT
    · intro h; subst h; exact (hok.timed?_iff T e').mpr hT
  have hr2 : Reaches (s.step (.timerFired T)).state := .step _ hr
  have hidle2 := idle_always hr2
  have hheld2 : (s.step (.timerFired T)).state.held = false := by
    rw [step_held s _ (fun _ h => by cases h) (fun _ h => by cases h)]; exact hh
  have hl2 := step_launched s (.timerFired T) hl
  -- no other entry is in flight afterwards
  have hother : ∀ e', e' ≠ e → ((s.step (.timerFired T)).state.of e').inFlight = none := by
    intro e' hne
    cases hf : ((s.step (.timerFired T)).state.of e').inFlight with
    | none => rfl
    | some t =>
      rcases T2.flyNew e' t hf with ⟨h1, _⟩ | ⟨b, hb⟩
      · rw [(hidle e').1] at h1; cases h1
      · obtain ⟨_, _, hd, _⟩ := T2.sends t e' b hb
        rcases hd with hd | hd
        · rw [(hidle e').2] at hd; cases hd
        · exact absurd ((htrg e').mp hd) hne
  -- the entry is sent
  have hsent : ∃ t, ((s.step (.timerFired T)).state.of e).inFlight = some t ∧
      ∃ b, Effect.send t e b ∈ (s.step (.timerFired T)).effects.toList := by
    rcases T2.progress e (.inr ((htrg e).mpr rfl)) with hd | h
    · have hc1 := Nat.le_trans (active_le_inFlight _) (rx_count_inFlight_le_one T2.ok e hother)
      rcases hidle2 hheld2 hl2 _ (T2.ok.of_mem e) hd with hf | hf
      · obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp hf
        rcases T2.flyNew e t ht with ⟨h1, _⟩ | hb
        · rw [(hidle e).1] at h1; cases h1
        · exact ⟨t, ht, hb⟩
      · unfold cap at hf; omega
    · exact h
  obtain ⟨t, ht, b, hb⟩ := hsent
  have hdue : ∀ e', ((s.step (.timerFired T)).state.of e').due = false := by
    intro e'
    cases hd : ((s.step (.timerFired T)).state.of e').due with
    | false => rfl
    | true =>
      rcases T2.dueFrom e' hd with h | h
      · rw [(hidle e').2] at h; cases h
      · have := (htrg e').mp h; subst this
        rw [(T2.sends t e' b hb).2.2.2] at hd; cases hd
  refine ⟨t, b, ?_, ht, hdue, hother⟩
  -- the effects are `start`'s: sends each with its lease, every send of `e` under `t`, so one pair
  have hstart : (s.step (.timerFired T)).effects.toList =
      (s.update e fun x => { x with timer := none, due := true }).start.effects.toList := by
    have htimed : s.timed? T = some e := (hok.timed?_iff T e).mpr hT
    simp only [State.step, htimed]
  obtain ⟨L, hL⟩ := start_shape (s.update e fun x => { x with timer := none, due := true })
  rw [← hstart] at hL
  have hall : ∀ p ∈ L, p.1 = t := by
    intro p hp
    have hm : Effect.send p.1 p.2.1 p.2.2 ∈ (s.step (.timerFired T)).effects.toList := by
      rw [hL]; exact List.mem_flatMap.mpr ⟨p, hp, by simp [leasePair]⟩
    obtain ⟨_, ht', hd', _⟩ := T2.sends _ _ _ hm
    have he' : p.2.1 = e := by
      rcases hd' with hd' | hd'
      · rw [(hidle _).2] at hd'; cases hd'
      · exact (htrg _).mp hd'
    rw [he', ht] at ht'
    exact (Option.some.inj ht').symm
  have hlen := rx_pairs_one hall (hL ▸ T2.nodup)
  rw [hL] at hb ⊢
  obtain ⟨p, hp, hbp | hbp⟩ := mem_leasePairs hb
  · rw [rx_list_single hp hlen]; cases hbp; simp [leasePair]
  · cases hbp

/-- A machine with nothing due takes an answer: it sends nothing, and starts at most a timer. -/
theorem rx_answer_taken {s : State} (hs : s.Ok) (hdue : ∀ e, (s.of e).due = false) (t : Token) (n : Option Nat) :
    (∀ eff ∈ (s.step (.answered t n)).effects.toList, eff.isSend = false) ∧
      (s.step (.answered t n)).effects.toList.length ≤ 1 := by
  have T3 := step_trans hs (.answered t n)
  have hns : ∀ eff ∈ (s.step (.answered t n)).effects.toList, eff.isSend = false := by
    intro eff heff
    cases eff with
    | send t' e' b' =>
      obtain ⟨_, _, hd, _⟩ := T3.sends t' e' b' heff
      rcases hd with hd | hd
      · rw [hdue e'] at hd; cases hd
      · exact hd.elim
    | startTimer _ _ => rfl
  refine ⟨hns, ?_⟩
  have h1 := (step_effects s (.answered t n)).2 hns
  have : ((s.step (.answered t n)).effects.toList.filter fun e => !e.isSend) = (s.step (.answered t n)).effects.toList := by
    rw [List.filter_eq_self]; intro a ha; simp [hns a ha]
  rw [this] at h1; exact h1

theorem rx_entry_of_entries {rx rx' : RefreshWorld} (h : rx'.entries = rx.entries) (e : Entry) :
    rx'.entry e = rx.entry e := by unfold RefreshWorld.entry; rw [h]

/-- One cycle from a settled world: an owed entry's retry timer fired and taken, its send and the send's lease performed,
the request answered and the answer stored; settled again, the entry no longer owed and every other's owed version as it
was. -/
theorem rx_cycle {W : RXWorld} (h : RXReachable W) {s : State} (hc : W.rx.core = some s) (hh : W.rx.held = false)
    (hs : RxSettled W.rx) (hp : W.rx.pushes = []) (ho : W.main.owedResets = 0) {e : Entry} {v : Nat}
    (hv : (W.rx.entry e).owed = some v) :
    ∃ W', RXQuiescentRun W W' ∧ W'.main = W.main ∧ W'.rx.core.isSome = true ∧ W'.rx.held = false ∧ RxSettled W'.rx ∧
      W'.rx.pushes = [] ∧ (W'.rx.entry e).owed = none ∧ ∀ e', e' ≠ e → (W'.rx.entry e').owed = (W.rx.entry e').owed := by
  have I := rxInv_always h
  have O := I.on s hc
  obtain ⟨hr, hl, hheld⟩ := I.safe.core s hc
  have hok := hr.ok
  have hsh : s.held = false := hheld.trans hh
  have idle := rx_settled_idle h hc hh hs
  have hE := I.entries
  -- the entry's retry timer, in the world's list
  obtain ⟨T, hT⟩ : ∃ T, (s.of e).timer = some T := by
    rcases O.obliged e v hv with hd | ht | ⟨t, hf, _⟩ | hpu | ⟨_, hres⟩
    · rw [(idle e).2] at hd; cases hd
    · exact Option.isSome_iff_exists.mp ht
    · rw [(idle e).1] at hf; cases hf
    · have : e ∈ W.rx.pushes := hpu
      rw [hp] at this; cases this
    · have : 0 < W.main.owedResets := hres
      omega
  obtain ⟨j, hj⟩ : ∃ j, W.rx.timers[j]? = some T := by
    rcases O.timers e T hT with ⟨ms, hm⟩ | hm | hm
    · have : Effect.startTimer T ms ∈ W.rx.effects := hm
      rw [hs.1] at this; cases this
    · exact List.mem_iff_getElem?.mp hm
    · have : RxMsg.timerFired T ∈ W.rx.inbox := hm
      rw [hs.2.2] at this; cases this
  have htimed : s.timed? T = some e := (hok.timed?_iff T e).mpr hT
  obtain ⟨t, b, hE2, ht2, hdue2, _⟩ := rx_timer_taken hr hsh hl idle hT
  have hok2 : (s.step (.timerFired T)).state.Ok := hok.step _
  obtain ⟨hns3, hlen3⟩ := rx_answer_taken hok2 hdue2 t (rxExecutorNext e)
  -- 1: the timer fires
  let rx1 : RefreshWorld := { W.rx with timers := W.rx.timers.eraseIdx j, inbox := W.rx.inbox ++ [.timerFired T] }
  have hn1 : W.rx.next (.fire j) = some rx1 := by simp [RefreshWorld.next, hj, rx1]
  have h1in : rx1.inbox = [.timerFired T] := by simp [rx1, hs.2.2]
  have h1core : rx1.core = some s := hc
  -- 2: the host takes it; the machine sends the entry
  let A : RefreshWorld := { rx1 with inbox := rx1.inbox.eraseIdx 0 }
  have hAcore : A.core = some s := hc
  have hAowe : A.oweTimed T = A.owe e := by
    unfold RefreshWorld.oweTimed; simp only [hAcore, Option.bind_some, htimed]
  let rx2 : RefreshWorld := A.deliverMsg (.timerFired T)
  have hn2 : rx1.next (.deliver 0) = some rx2 := by
    have h0 : rx1.inbox[0]? = some (.timerFired T) := by rw [h1in]; rfl
    have hsome : rx1.core.isSome = true := by rw [h1core]; rfl
    simp only [RefreshWorld.next, hsome, ite_true, h0, Option.map_some]; rfl
  have hrx2 : rx2 = (A.owe e).feed (.timerFired T) := by
    show (A.oweTimed T).feed (.timerFired T) = _
    rw [hAowe]
  have hAowec : (A.owe e).core = some s := hAcore
  have hAE : A.entries.map (·.entry) = Entry.all := hE
  have h2entry : ∀ e', rx2.entry e' = if e' = e then (W.rx.entry e').trigger else W.rx.entry e' := by
    intro e'
    rw [hrx2, rx_feed_entry, rx_owe_entry hAE e e']
    rfl
  have h2core : rx2.core = some (s.step (.timerFired T)).state := by rw [hrx2, rx_feed_core hAowec]
  have h2eff : rx2.effects = [.send t e b, .startTimer t leaseMillis] := by
    rw [hrx2, rx_feed_some hAowec]; simp only; rw [hE2]
    show W.rx.effects ++ _ = _
    rw [hs.1]; rfl
  have h2req : rx2.requests = [] := by
    rw [hrx2, (rx_feed_fields _ _).2.2.1]; exact hs.2.1
  have h2in : rx2.inbox = [] := by
    rw [hrx2, (rx_feed_fields _ _).2.2.2.1]; show rx1.inbox.eraseIdx 0 = []; rw [h1in]; rfl
  have h2held : rx2.held = false := by rw [hrx2, (rx_feed_fields _ _).2.1]; exact hh
  have h2push : rx2.pushes = [] := by rw [hrx2, (rx_feed_fields _ _).2.2.2.2.2]; exact hp
  -- 3: the host performs the send, then its lease
  let rx3a : RefreshWorld := { rx2 with effects := rx2.effects.eraseIdx 0 }.performEffect (.send t e b)
  have hn3a : rx2.next (.perform 0) = some rx3a := by
    have h0 : rx2.effects[0]? = some (.send t e b) := by rw [h2eff]; rfl
    simp only [RefreshWorld.next, h0, Option.map_some]; rfl
  have h3aeff : rx3a.effects = [.startTimer t leaseMillis] := by
    show rx2.effects.eraseIdx 0 = _; rw [h2eff]; rfl
  let rx3 : RefreshWorld := { rx3a with effects := rx3a.effects.eraseIdx 0 }.performEffect (.startTimer t leaseMillis)
  have hn3 : rx3a.next (.perform 0) = some rx3 := by
    have h0 : rx3a.effects[0]? = some (.startTimer t leaseMillis) := by rw [h3aeff]; rfl
    simp only [RefreshWorld.next, h0, Option.map_some]; rfl
  have h3eff : rx3.effects = [] := by
    show rx3a.effects.eraseIdx 0 = []; rw [h3aeff]; rfl
  have h3req : rx3.requests = [(t, e)] := by
    show rx2.requests ++ [(t, e)] = _; rw [h2req]; rfl
  -- 4: the server answers
  let rx4 : RefreshWorld := { rx3 with requests := rx3.requests.eraseIdx 0 }.answerRequest (t, e)
  have hn4 : rx3.next (.answer 0) = some rx4 := by
    have h0 : rx3.requests[0]? = some (t, e) := by rw [h3req]; rfl
    simp only [RefreshWorld.next, h0, Option.map_some]; rfl
  -- the version the answer carries: the server's at the trigger
  have h3entry : ∀ e', rx3.entry e' = rx2.entry e' := fun _ => rfl
  have h4entry : ∀ e', rx4.entry e' = rx2.entry e' := fun _ => rfl
  let sv := (rx3.entry e).serverVersion
  have hsv : sv = (W.rx.entry e).serverVersion := by
    show (rx2.entry e).serverVersion = _; rw [h2entry]; simp [RxEntryWorld.trigger]
  have h4in : rx4.inbox = [.answered t e sv] := by
    show rx3.inbox ++ _ = _; show rx2.inbox ++ _ = _; rw [h2in]; rfl
  have h4core : rx4.core = some (s.step (.timerFired T)).state := h2core
  -- 5: the host stores the answer; the machine hears it and sends nothing
  let B : RefreshWorld := { rx4 with inbox := rx4.inbox.eraseIdx 0 }
  let rx5 : RefreshWorld := B.deliverMsg (.answered t e sv)
  have hn5 : rx4.next (.deliver 0) = some rx5 := by
    have h0 : rx4.inbox[0]? = some (.answered t e sv) := by rw [h4in]; rfl
    have hsome : rx4.core.isSome = true := by rw [h4core]; rfl
    simp only [RefreshWorld.next, hsome, ite_true, h0, Option.map_some]; rfl
  have hBc : (B.update e (·.storeAt sv)).core = some (s.step (.timerFired T)).state := h4core
  have hrx5 : rx5 = (B.update e (·.storeAt sv)).feed (.answered t (rxExecutorNext e)) := rfl
  have hBE : B.entries.map (·.entry) = Entry.all := by
    show rx2.entries.map (·.entry) = Entry.all
    rw [hrx2, (rx_feed_fields _ _).1]; exact rx_owe_entries hAE e
  have h5entry : ∀ e', rx5.entry e' = if e' = e then (rx2.entry e').storeAt sv else rx2.entry e' := by
    intro e'; rw [hrx5, rx_feed_entry, rx_entry_update hBE e (fun x => x.storeAt sv) (fun _ => rfl) e']; rfl
  have h5eff : rx5.effects = ((s.step (.timerFired T)).state.step (.answered t (rxExecutorNext e))).effects.toList := by
    rw [hrx5, rx_feed_some hBc]
    simp only
    show rx3.effects ++ _ = _
    rw [h3eff]; rfl
  have h5req : rx5.requests = [] := by
    rw [hrx5, (rx_feed_fields _ _).2.2.1]; show rx3.requests.eraseIdx 0 = []; rw [h3req]; rfl
  have h5in : rx5.inbox = [] := by
    rw [hrx5, (rx_feed_fields _ _).2.2.2.1]; show rx4.inbox.eraseIdx 0 = []; rw [h4in]; rfl
  have h5held : rx5.held = false := by rw [hrx5, (rx_feed_fields _ _).2.1]; exact h2held
  have h5push : rx5.pushes = [] := by rw [hrx5, (rx_feed_fields _ _).2.2.2.2.2]; exact h2push
  have h5core : rx5.core.isSome = true := by rw [hrx5, rx_feed_core hBc]; rfl
  have h5owed : (rx5.entry e).owed = none := by
    rw [h5entry, if_pos rfl, h2entry, if_pos rfl]
    simp [RxEntryWorld.storeAt, RxEntryWorld.trigger, hsv]
  have h5other : ∀ e', e' ≠ e → (rx5.entry e').owed = (W.rx.entry e').owed := by
    intro e' hne; rw [h5entry, if_neg hne, h2entry, if_neg hne]
  -- the run so far
  have r5 : RXQuiescentRun W { W with rx := rx5 } :=
    .step (rx_qstep (W := W) rfl hn1) <| .step (rx_qstep (W := { W with rx := rx1 }) rfl hn2) <|
    .step (rx_qstep (W := { W with rx := rx2 }) rfl hn3a) <| .step (rx_qstep (W := { W with rx := rx3a }) rfl hn3) <|
    .step (rx_qstep (W := { W with rx := rx3 }) rfl hn4) <|
    .step (rx_qstep (W := { W with rx := rx4 }) rfl hn5) (.refl _)
  -- 6: the timer the answer started, if any, performed
  cases hE3 : ((s.step (.timerFired T)).state.step (.answered t (rxExecutorNext e))).effects.toList with
  | nil =>
    rw [hE3] at h5eff
    exact ⟨{ W with rx := rx5 }, r5, rfl, h5core, h5held, ⟨h5eff, h5req, h5in⟩, h5push, h5owed, h5other⟩
  | cons x rest =>
    have hrest : rest = [] := by
      have := hlen3; rw [hE3] at this; simpa using this
    subst hrest
    rw [hE3] at h5eff
    have hx : x.isSend = false := hns3 x (by rw [hE3]; exact List.mem_singleton_self _)
    let rx6 : RefreshWorld := { rx5 with effects := rx5.effects.eraseIdx 0 }.performEffect x
    have hn6 : rx5.next (.perform 0) = some rx6 := by
      have h0 : rx5.effects[0]? = some x := by rw [h5eff]; rfl
      simp only [RefreshWorld.next, h0, Option.map_some]; rfl
    obtain ⟨T', ms, rfl⟩ : ∃ T' ms, x = .startTimer T' ms := by
      cases x with
      | send _ _ _ => simp [Effect.isSend] at hx
      | startTimer T' ms => exact ⟨T', ms, rfl⟩
    refine ⟨{ W with rx := rx6 }, r5.trans (rx_qrun1 (W := { W with rx := rx5 }) rfl hn6), rfl, h5core, h5held,
      ⟨?_, h5req, h5in⟩, h5push, h5owed, h5other⟩
    show rx5.effects.eraseIdx 0 = []
    rw [h5eff]; rfl

/-- The owed entries. -/
def rxOwedCount (rx : RefreshWorld) : Nat := (Entry.all.filter fun e => (rx.entry e).owed.isSome).length

/-- From a settled world, released, with no push on its way and no reset owed: one cycle per owed entry. -/
theorem rx_cycles : ∀ n (W : RXWorld), RXReachable W → W.rx.core.isSome = true → W.rx.held = false → RxSettled W.rx →
    W.rx.pushes = [] → W.main.owedResets = 0 → rxOwedCount W.rx ≤ n →
    ∃ W', RXQuiescentRun W W' ∧ W'.main = W.main ∧ RxSynced W'.rx := by
  intro n
  induction n with
  | zero =>
    intro W _ _ _ _ _ _ hn
    refine ⟨W, .refl W, rfl, fun e => ?_⟩
    cases ho : (W.rx.entry e).owed with
    | none => rfl
    | some v =>
      have : e ∈ Entry.all.filter fun e => (W.rx.entry e).owed.isSome := List.mem_filter.mpr ⟨Entry.mem_all e, by simp [ho]⟩
      have := List.length_pos_of_mem this
      unfold rxOwedCount at hn; omega
  | succ n ih =>
    intro W h hc hh hs hp ho hn
    cases hf : Entry.all.find? (fun e => (W.rx.entry e).owed.isSome) with
    | none =>
      refine ⟨W, .refl W, rfl, fun e => ?_⟩
      have := List.find?_eq_none.mp hf e (Entry.mem_all e)
      cases ho' : (W.rx.entry e).owed with
      | none => rfl
      | some v => simp [ho'] at this
    | some e =>
      have hsome := List.find?_some hf
      obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp hsome
      obtain ⟨s, hs'⟩ := Option.isSome_iff_exists.mp hc
      obtain ⟨W1, r1, hm1, hc1, hh1, hs1, hp1, he1, hother⟩ := rx_cycle h hs' hh hs hp ho hv
      have hlt : rxOwedCount W1.rx < rxOwedCount W.rx := by
        unfold rxOwedCount
        refine filter_len_lt _ (fun e' h' => ?_) (Entry.mem_all e) (by simp [hv]) (by simp [he1])
        by_cases he' : e' = e
        · subst he'; simp [he1] at h'
        · rw [hother e' he'] at h'; exact h'
      obtain ⟨W2, r2, hm2, hsy⟩ := ih W1 (r1.reachable h) hc1 hh1 hs1 hp1 (by rw [hm1]; exact ho) (by omega)
      exact ⟨W2, r1.trans r2, hm2.trans hm1, hsy⟩

/-! ### The theorems -/

/-- The refresh world's liveness: from every reachable world, quiescent steps reach one where the account and every
channel are synced (M3) and every trigger so far has been followed by a stored answer computed after it, through lost
pushes (their reset delivered), failures (their retries) and the hold (its release). -/
theorem rx_refreshed_reachable {w : RXWorld} (h : RXReachable w) :
    ∃ w', RXQuiescentRun w w' ∧ Synced w'.main ∧ RxSynced w'.rx := by
  obtain ⟨W1, r1, hc1, hm1, ht1⟩ := rx_main_phase h
  have h1 := r1.reachable h
  obtain ⟨_, _, _, _, ho1⟩ := Proofs.terminal_idle hm1 ht1
  obtain ⟨W2, r2, hm2, hc2, hh2⟩ := rx_release h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hc3, hh3, hp3⟩ := rx_push_phase _ W2 h2 hc2 hh2 rfl
  have h3 := r3.reachable h2
  obtain ⟨W4, r4, hm4, hc4, hh4, hp4, hs4⟩ := rx_drain _ _ _ W3 h3 hc3 hh3 rfl rfl rfl
  have h4 := r4.reachable h3
  obtain ⟨W5, r5, hm5, hsy⟩ := rx_cycles _ W4 h4 hc4 hh4 hs4 (hp4.trans hp3) (by rw [hm4, hm3, hm2]; exact ho1)
    (Nat.le_refl _)
  refine ⟨W5, r1.trans (r2.trans (r3.trans (r4.trans r5))), ?_, hsy⟩
  rw [hm5, hm4, hm3, hm2]; exact Proofs.terminal_synced hm1 ht1

/-- The same run leaves every channel synced too. -/
theorem rx_refreshed_reachable_channels {w : RXWorld} (h : RXReachable w) :
    ∃ w', RXQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      RxSynced w'.rx := by
  obtain ⟨W1, r1, hc1, hm1, ht1⟩ := rx_main_phase h
  have h1 := r1.reachable h
  obtain ⟨_, _, _, _, ho1⟩ := Proofs.terminal_idle hm1 ht1
  obtain ⟨W2, r2, hm2, hc2, hh2⟩ := rx_release h1 hc1
  have h2 := r2.reachable h1
  obtain ⟨W3, r3, hm3, hc3, hh3, hp3⟩ := rx_push_phase _ W2 h2 hc2 hh2 rfl
  have h3 := r3.reachable h2
  obtain ⟨W4, r4, hm4, hc4, hh4, hp4, hs4⟩ := rx_drain _ _ _ W3 h3 hc3 hh3 rfl rfl rfl
  have h4 := r4.reachable h3
  obtain ⟨W5, r5, hm5, hsy⟩ := rx_cycles _ W4 h4 hc4 hh4 hs4 (hp4.trans hp3) (by rw [hm4, hm3, hm2]; exact ho1)
    (Nat.le_refl _)
  have hm : W5.main = W1.main := by rw [hm5, hm4, hm3, hm2]
  refine ⟨W5, r1.trans (r2.trans (r3.trans (r4.trans r5))), ?_, ?_, hsy⟩
  · rw [hm]; exact Proofs.terminal_synced hm1 ht1
  · rw [hm]; exact fun c hc => Proofs.channel_terminal_synced hm1 ht1 hc

/-! ### No owed version is starved -/

/-- Version `v` is owed (at least it) or stored. -/
def RxCovered (x : RxEntryWorld) (v : Nat) : Prop := (∃ o, x.owed = some o ∧ v ≤ o) ∨ v ≤ x.stored

/-- How a step moves an entry: as it was, triggered, an answer stored (at least as new as the copy), the server's
change, or the change with its push. -/
def RxEntryMove (x y : RxEntryWorld) : Prop :=
  y = x ∨ y = x.trigger ∨ (∃ v', y = x.storeAt v' ∧ x.stored ≤ v') ∨
    y = { x with serverVersion := x.serverVersion + 1 } ∨
    y = RxEntryWorld.trigger { x with serverVersion := x.serverVersion + 1 }

theorem RxCovered.move {x y : RxEntryWorld} {v : Nat} (hc : RxCovered x v) (hm : RxEntryMove x y)
    (ho : ∀ o, x.owed = some o → o ≤ x.serverVersion) (hs : x.stored ≤ x.serverVersion) : RxCovered y v := by
  have hsv : v ≤ x.serverVersion := by
    rcases hc with ⟨o, h1, h2⟩ | h
    · exact Nat.le_trans h2 (ho o h1)
    · exact Nat.le_trans h hs
  rcases hm with rfl | rfl | ⟨v', rfl, hle⟩ | rfl | rfl
  · exact hc
  · exact .inl ⟨_, rfl, hsv⟩
  · unfold RxEntryWorld.storeAt
    rcases hc with ⟨o, h1, h2⟩ | h
    · by_cases hov : o ≤ v'
      · exact .inr (by simp only; omega)
      · exact .inl ⟨o, by simp only; rw [if_neg (by simp [h1, hov])]; exact h1, h2⟩
    · exact .inr (by simp only; omega)
  · exact hc
  · exact .inl ⟨_, rfl, by simp only; omega⟩

theorem rx_move_same {rx rx' : RefreshWorld} (h : rx'.entries = rx.entries) (e : Entry) :
    RxEntryMove (rx.entry e) (rx'.entry e) := .inl (rx_entry_of_entries h e)

theorem rx_move_owe {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e0 e : Entry) :
    RxEntryMove (rx.entry e) ((rx.owe e0).entry e) := by
  rw [rx_owe_entry hE e0 e]; split
  · exact .inr (.inl rfl)
  · exact .inl rfl


theorem rx_launched_entry {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry) :
    rx.launched.entry e = (rx.entry e).trigger := by
  unfold RefreshWorld.launched; rw [rx_feed_entry]; exact rx_entry_map hE RxEntryWorld.trigger (fun _ => rfl) rfl e

theorem rx_sessionReset_entry {rx : RefreshWorld} (hE : rx.entries.map (·.entry) = Entry.all) (e : Entry) :
    rx.sessionReset.entry e = if e.rule.pushSignalled then (rx.entry e).trigger else rx.entry e := by
  unfold RefreshWorld.sessionReset; rw [rx_feed_entry]
  refine (rx_entry_map hE (fun x => if x.entry.rule.pushSignalled then x.trigger else x)
    (fun x => by (try dsimp only); split <;> rfl) rfl e).trans ?_
  rw [rx_entry_entry hE]

/-- Every step moves each entry as `RxEntryMove` says. -/
theorem rx_entry_move {w w' : RXWorld} (h : RXReachable w) (hs : RXStep w w') (e : Entry) :
    RxEntryMove (w.rx.entry e) (w'.rx.entry e) := by
  have I := rxInv_always h
  have hE : w.rx.entries.map (·.entry) = Entry.all := I.entries
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [RXWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    simp only
    rcases afterMain_cases w.rx w.main c with rfl | rfl | ⟨i, rfl⟩ | ⟨_, h1⟩ | ⟨i, _, h1⟩ | h1
    · exact rx_move_same rfl e
    · simp only [RefreshWorld.afterMain]; split
      · rw [rx_launched_entry hE]; exact .inr (.inl rfl)
      · exact .inl rfl
    · simp only [RefreshWorld.afterMain]; split
      · rw [rx_launched_entry hE]; exact .inr (.inl rfl)
      · exact .inl rfl
    · rw [h1, rx_sessionReset_entry hE]
      split
      · exact .inr (.inl rfl)
      · exact .inl rfl
    · rw [h1]; exact rx_move_same rfl e
    · rw [h1]; exact .inl rfl
  | rx c =>
    simp only [RXWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨rx', h', rfl⟩ := hc
    simp only
    cases c with
    | perform i =>
      simp only [RefreshWorld.next, Option.map_eq_some_iff] at h'
      obtain ⟨eff, _, rfl⟩ := h'
      cases eff <;> exact rx_move_same rfl e
    | answer i | fail i | fire i =>
      simp only [RefreshWorld.next, Option.map_eq_some_iff] at h'
      obtain ⟨_, _, rfl⟩ := h'
      exact rx_move_same rfl e
    | deliver i =>
      simp only [RefreshWorld.next] at h'
      split at h'
      · rename_i hsome
        obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hsome
        simp only [Option.map_eq_some_iff] at h'
        obtain ⟨m, hm, rfl⟩ := h'
        have hEI : ({ w.rx with inbox := w.rx.inbox.eraseIdx i } : RefreshWorld).entries.map (·.entry) = Entry.all := hE
        cases m with
        | answered t e0 v =>
          simp only [RefreshWorld.deliverMsg]
          rw [rx_feed_entry, rx_entry_update hEI e0 (fun x => x.storeAt v) (fun _ => rfl) e]
          split
          · rename_i heq; subst heq
            exact .inr (.inr (.inl ⟨v, rfl, (I.answerLe t e v (List.mem_of_getElem? hm)).1⟩))
          · exact .inl rfl
        | failed t => exact rx_move_same (by simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).1]) e
        | timerFired T =>
          simp only [RefreshWorld.deliverMsg]
          rw [rx_feed_entry]
          rcases rx_oweTimed_entry hEI (s := s) hs T e with h1 | ⟨h1, _⟩
          · rw [h1]; exact .inl rfl
          · rw [h1]; exact .inr (.inl rfl)
      · cases h'
    | serverChange e0 sig =>
      simp only [RefreshWorld.next] at h'
      have hraise := rx_entry_update hE e0 (fun x => { x with serverVersion := x.serverVersion + 1 }) (fun _ => rfl) e
      have hEr : (w.rx.raise e0).entries.map (·.entry) = Entry.all :=
        rx_entries_update hE e0 (fun x => { x with serverVersion := x.serverVersion + 1 }) (fun _ => rfl)
      split at h'
      · simp only [Option.some.injEq] at h'; subst h'
        have hEs : ({ w.rx.raise e0 with pushes := (w.rx.raise e0).pushes ++ [e0] } : RefreshWorld).entries.map
            (·.entry) = Entry.all := hEr
        unfold RefreshWorld.signal RefreshWorld.owe
        rw [rx_entry_update hEs e0 RxEntryWorld.trigger (fun _ => rfl) e]
        have h2 : ({ w.rx.raise e0 with pushes := (w.rx.raise e0).pushes ++ [e0] } : RefreshWorld).entry e =
            (w.rx.raise e0).entry e := rfl
        rw [h2]
        unfold RefreshWorld.raise at hraise ⊢
        rw [hraise]
        by_cases he : e = e0
        · simp only [he, ite_true]; exact .inr (.inr (.inr (.inr rfl)))
        · simp only [he, ite_false]; exact .inl rfl
      · simp only [Option.some.injEq] at h'; subst h'
        unfold RefreshWorld.raise; rw [hraise]
        split
        · exact .inr (.inr (.inr (.inl rfl)))
        · exact .inl rfl
    | deliverPush i =>
      simp only [RefreshWorld.next] at h'
      split at h'
      · simp only [Option.map_eq_some_iff] at h'
        obtain ⟨e0, _, rfl⟩ := h'
        rw [rx_feed_entry]
        exact rx_move_owe (rx := { w.rx with pushes := w.rx.pushes.eraseIdx i }) hE e0 e
      · cases h'
    | hold =>
      simp only [RefreshWorld.next] at h'
      split at h'
      · cases h'
      · simp only [Option.some.injEq] at h'; subst h'; rw [rx_feed_entry]; exact .inl rfl
    | release =>
      simp only [RefreshWorld.next, Option.some.injEq] at h'; subst h'; rw [rx_feed_entry]; exact .inl rfl
    | refreshRequested e0 =>
      simp only [RefreshWorld.next] at h'
      split at h'
      · simp only [Option.some.injEq] at h'; subst h'; rw [rx_feed_entry]; exact rx_move_owe hE e0 e
      · cases h'

theorem RXQuiescentRun.covered {w w' : RXWorld} (h : RXReachable w) (r : RXQuiescentRun w w') {e : Entry} {v : Nat}
    (hc : RxCovered (w.rx.entry e) v) : RxCovered (w'.rx.entry e) v := by
  induction r with
  | refl => exact hc
  | step st _ ih =>
    have I := rxInv_always h
    exact ih (.step h st.rxstep) (hc.move (rx_entry_move h st.rxstep e) (I.owedLe e) (I.storedLe e))

/-- No owed version is starved: an entry owed version `v` stores a version at least `v` on some quiescent run (the
hold's release and the cap on what is in flight hold it back only for a while). -/
theorem rx_not_starved {w : RXWorld} (h : RXReachable w) {e : Entry} {v : Nat} (hv : (w.rx.entry e).owed = some v) :
    ∃ w', RXQuiescentRun w w' ∧ v ≤ (w'.rx.entry e).stored := by
  obtain ⟨w', r, _, hsy⟩ := rx_refreshed_reachable h
  refine ⟨w', r, ?_⟩
  rcases r.covered h (.inl ⟨v, hv, Nat.le_refl _⟩) with ⟨o, ho, _⟩ | hle
  · rw [hsy e] at ho; cases ho
  · exact hle

end Model

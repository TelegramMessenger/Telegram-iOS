import Proofs.World.LivenessMeasure
import Proofs.One.ChatReset

/-!
What the answers in flight owe the finer store's writes (phase C4b.3b): no move lowers the world's floor, the lowest pts
a reset may still write the store down to (`inFlight_next`); at a reset's write every answer in flight is at its own reply
pts (`inFlight_reset`, `inFlight_first`); and every top an answer lists without its message is a cleared one
(`InFlight`'s `TopsCleared`, `inFlight_of_reachable`).
-/

namespace Proofs

open Model SyncCore SyncCore.Account

/-- Every reply pts in flight is at least `a`, and every answer's cleared tops are the server `s`'s. -/
structure InFlight (w : World) (a : Nat) (s : Server) : Prop where
  core : ∀ c, w.core = some c → ∀ P ∈ queueReplies c.queue, a ≤ P
  effects : ∀ e ∈ w.effects, ∀ P, effectReplyPts e = some P → a ≤ P
  inbox : ∀ i ∈ w.inbox, ∀ P, inputReplyPts i = some P → a ≤ P
  resets : ∀ x ∈ w.accountResets, a ≤ x.2
  answers : ∀ x ∈ w.accountResetAnswers, a ≤ x.2.1 ∧ TopsCleared s x.2.2
  firsts : ∀ x ∈ w.firstLaunches, a ≤ x.2.pts
  pages : ∀ x ∈ w.batchPages, TopsCleared s x.2.2.1
  firstAnswers : ∀ x ∈ w.firstLaunchAnswers, a ≤ x.2.1.pts ∧ TopsCleared s x.2.2

theorem InFlight.replies {w : World} {a : Nat} {s : Server} (G : InFlight w a s) : ∀ P ∈ w.replies, a ≤ P := by
  intro P hP
  rcases mem_replies.mp hP with h | h | h | h | h | h | h
  · cases hc : w.core with
    | none => simp [hc] at h
    | some c => simp only [hc, Option.map_some, Option.getD_some] at h; exact G.core c hc P h
  · obtain ⟨e, he, h⟩ := List.mem_filterMap.mp h; exact G.effects e he P h
  · obtain ⟨e, he, h⟩ := List.mem_filterMap.mp h; exact G.inbox e he P h
  · obtain ⟨x, hx, rfl⟩ := List.mem_map.mp h; exact G.resets x hx
  · obtain ⟨x, hx, rfl⟩ := List.mem_map.mp h; exact (G.answers x hx).1
  · obtain ⟨x, hx, rfl⟩ := List.mem_map.mp h; exact G.firsts x hx
  · obtain ⟨x, hx, rfl⟩ := List.mem_map.mp h; exact (G.firstAnswers x hx).1

/-- The invariant at the world's own floor holds of its reply pts by the floor's definition. -/
theorem InFlight.refloor {w : World} {a : Nat} {s : Server} (G : InFlight w a s) : InFlight w w.floor s := by
  have key := fun P (h : P ∈ w.replies) => floor_le_reply h
  refine ⟨fun c hc P hP => key P (mem_replies.mpr (.inl ?_)),
    fun e he P hP => key P (mem_replies.mpr (.inr (.inl (List.mem_filterMap.mpr ⟨e, he, hP⟩)))),
    fun e he P hP => key P (mem_replies.mpr (.inr (.inr (.inl (List.mem_filterMap.mpr ⟨e, he, hP⟩))))),
    fun x hx => key _ (mem_replies.mpr (.inr (.inr (.inr (.inl (List.mem_map_of_mem hx)))))),
    fun x hx => ⟨key _ (mem_replies.mpr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨x, hx, rfl⟩))))))), (G.answers x hx).2⟩,
    fun x hx => key _ (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inl (List.mem_map.mpr ⟨x, hx, rfl⟩)))))))),
    G.pages,
    fun x hx => ⟨key _ (mem_replies.mpr (.inr (.inr (.inr (.inr (.inr (.inr (List.mem_map.mpr ⟨x, hx, rfl⟩)))))))), (G.firstAnswers x hx).2⟩⟩
  simp only [hc, Option.map_some, Option.getD_some]; exact hP

theorem TopsCleared.map {s s' : Server} (m : ClearMap s s') {tops : List ResetTop} (h : TopsCleared s tops) :
    TopsCleared s' tops := fun t ht hn id hid => m.cleared (h t ht hn id hid)

theorem InFlight.map {w : World} {a : Nat} {s s' : Server} (G : InFlight w a s) (m : ClearMap s s') : InFlight w a s' :=
  ⟨G.core, G.effects, G.inbox, G.resets, fun x hx => ⟨(G.answers x hx).1, (G.answers x hx).2.map m⟩, G.firsts,
    fun x hx => (G.pages x hx).map m, fun x hx => ⟨(G.firstAnswers x hx).1, (G.firstAnswers x hx).2.map m⟩⟩

/-- The tops the server lists now: one without its message is a cleared chat's. -/
theorem topsCleared_resetTops {shape : Shape} {w : World} (hnd : shape.chats.Nodup) (h : ServerReachable shape w.server) :
    TopsCleared w.server w.resetTops := by
  have g := good_of_reachable h
  have hnda : (w.server.chats.map (·.peer)).Nodup := by rw [g.peers]; exact Shape.accountChats_nodup hnd
  intro t ht hn id hid
  obtain ⟨st, hst, rfl⟩ := List.mem_map.mp ht
  have hc := chat?_of_mem g.noChannels hnda hst
  simp only [Server.resetTop] at hn hid ⊢
  cases hT : w.server.top? st.peer with
  | none => rw [hT] at hid; cases hid
  | some T =>
    rw [hT] at hn hid
    simp only [Option.bind_some, Option.map_some, Option.some.injEq] at hn hid
    subst hid
    unfold Server.top? Server.messagesOf Server.clearedTop at hT
    rw [hc] at hT
    simp only at hT
    cases hl : st.messages.getLast? with
    | some m => rw [hl] at hT; simp only [Option.some.injEq] at hT; subst hT; simp at hn
    | none =>
      rw [hl] at hT
      simp only [Option.map_eq_some_iff, Option.bind_some] at hT
      obtain ⟨t', ht', rfl⟩ := hT
      exact ⟨st, hst, rfl, clearListed_of_reachable h st hst t' ht'⟩

/-- A frame: the world's answers in flight those of `w` or fewer. -/
theorem InFlight.sub {w v : World} {a : Nat} {s : Server} (G : InFlight w a s) (hc : v.core = w.core)
    (he : ∀ e ∈ v.effects, e ∈ w.effects ∨ effectReplyPts e = none)
    (hi : ∀ i ∈ v.inbox, i ∈ w.inbox ∨ inputReplyPts i = none) (hr : ∀ x ∈ v.accountResets, x ∈ w.accountResets)
    (ha : ∀ x ∈ v.accountResetAnswers, x ∈ w.accountResetAnswers) (hf : ∀ x ∈ v.firstLaunches, x ∈ w.firstLaunches)
    (hp : ∀ x ∈ v.batchPages, x ∈ w.batchPages) (hfa : ∀ x ∈ v.firstLaunchAnswers, x ∈ w.firstLaunchAnswers) :
    InFlight v a s :=
  ⟨fun c h => G.core c (hc ▸ h), fun e h P hP => (he e h).elim (fun h => G.effects e h P hP) fun h => (by rw [h] at hP; cases hP),
    fun e h P hP => (hi e h).elim (fun h => G.inbox e h P hP) fun h => (by rw [h] at hP; cases hP),
    fun x h => G.resets x (hr x h), fun x h => G.answers x (ha x h), fun x h => G.firsts x (hf x h),
    fun x h => G.pages x (hp x h), fun x h => G.firstAnswers x (hfa x h)⟩

theorem InFlight.chan {w : World} {a : Nat} {s : Server} (G : InFlight w a s) (cw : ChannelWorld) :
    InFlight { w with chan := cw } a s :=
  ⟨G.core, G.effects, G.inbox, G.resets, G.answers, G.firsts, G.pages, G.firstAnswers⟩

theorem mem_append_one' {α : Type} {l : List α} {x y : α} {p : Prop} (h : x ∈ l ++ [y]) (hy : x = y → p) : x ∈ l ∨ p :=
  (mem_append_one h).imp id hy

/-- The app's core reads an input. -/
theorem inFlight_fed {w : World} (inv : Inv w) {s : Server} (G : InFlight w w.floor s) {c : State Unit}
    (hcore : w.core = some c) {i : Input Unit} (hin : ∀ t a, i = .answered t a → i ∈ w.inbox)
    (hgen : ∀ gs src, i = .pushed gs src → Genuine w.server gs) {I' : List (Input Unit)} (hsub : ∀ x ∈ I', x ∈ w.inbox)
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat) :
    InFlight ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) w.floor s := by
  have hfeed : ({ w with inbox := I', pushes := P', owedResets := o, nextLegacyId := n }.feed i) =
      fedWorld w I' P' o n (c.step i) := by simp only [World.feed, hcore, fedWorld]
  have R := step_replies_floor inv hcore hin hgen
  rw [hfeed]
  refine ⟨fun c' h P hP => ?_, fun e he P hP => ?_, fun x hx => G.inbox x (hsub x hx), G.resets, G.answers, G.firsts,
    G.pages, G.firstAnswers⟩
  · have h' : some (c.step i).state = some c' := h
    cases h'; exact R P (List.mem_append_left _ hP)
  · rcases List.mem_append.mp he with he | he
    · exact G.effects e he P hP
    · exact R P (List.mem_append_right _ (List.mem_filterMap.mpr ⟨e, he, hP⟩))

theorem clearMap_next {w w' : World} {c : Choice} (h : w.next c = some w') : ClearMap w.server w'.server := by
  rcases next_server h with ⟨m, rfl⟩ | hm
  · simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact clearMap_mutate _ m
  · exact ClearMap.same hm.1.chats

/-- Every move keeps what is in flight at or above the floor, and its cleared tops. -/
theorem inFlight_next {w w' : World} (inv : Inv w) {c : Choice} (h : w.next c = some w') (G₀ : InFlight w w.floor w.server) :
    InFlight w' w.floor w'.server := by
  have hmap := clearMap_next h
  have G := G₀.map hmap
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  have hfs : w.floor ≤ w.server.pts := Nat.le_trans (floor_le_store w) inv.store.ptsLe
  have hnow : TopsCleared w'.server w.resetTops := (topsCleared_resetTops hnd hsr).map hmap
  generalize w'.server = s at G hnow ⊢
  have same : ∀ v : World, v.core = w.core → v.effects = w.effects → v.inbox = w.inbox →
      v.accountResets = w.accountResets → v.accountResetAnswers = w.accountResetAnswers →
      v.firstLaunches = w.firstLaunches → v.batchPages = w.batchPages → v.firstLaunchAnswers = w.firstLaunchAnswers →
      InFlight v w.floor s := fun v h1 h2 h3 h4 h5 h6 h7 h8 =>
    G.sub h1 (fun _ h => .inl (h2 ▸ h)) (fun _ h => .inl (h3 ▸ h)) (fun _ h => h4 ▸ h) (fun _ h => h5 ▸ h)
      (fun _ h => h6 ▸ h) (fun _ h => h7 ▸ h) (fun _ h => h8 ▸ h)
  have inboxAdd : ∀ (v : World) (i : Input Unit), v.core = w.core → v.effects = w.effects → v.inbox = w.inbox ++ [i] →
      inputReplyPts i = none → v.accountResets = w.accountResets →
      (∀ x ∈ v.accountResetAnswers, x ∈ w.accountResetAnswers) →
      v.firstLaunches = w.firstLaunches → v.batchPages = w.batchPages →
      (∀ x ∈ v.firstLaunchAnswers, x ∈ w.firstLaunchAnswers) → InFlight v w.floor s := fun v i h1 h2 h3 hi h4 h5 h6 h7 h8 =>
    G.sub h1 (fun _ h => .inl (h2 ▸ h)) (fun x h => mem_append_one' (h3 ▸ h) fun e => e ▸ hi) (fun _ h => h4 ▸ h) h5
      (fun _ h => h6 ▸ h) (fun _ h => h7 ▸ h) h8
  have feedIt : ∀ (i : Input Unit), w.core.isSome = true → (∀ t a, i ≠ .answered t a) →
      (∀ gs src, i = .pushed gs src → Genuine w.server gs) → ∀ P' o n,
      InFlight ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) w.floor s := by
    intro i hcs hna hgen P' o n
    obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
    exact inFlight_fed inv G hcore (fun t a e => absurd e (hna t a)) hgen (I' := w.inbox) (fun _ h => h) P' o n
  have chKeeps : ∀ {v : World} (cw : ChannelWorld), InFlight v w.floor s → InFlight { v with chan := cw } w.floor s :=
    fun cw h => h.chan cw
  cases c with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact same _ rfl rfl rfl rfl rfl rfl rfl rfl
  | deliverPush i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨p, hp, rfl⟩ := h
      exact feedIt _ hcs (by simp) (fun gs src e => by
        simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; exact inv.pushes _ (List.mem_of_getElem? hp)) _ _ _
    · cases h
  | deliverReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ (by simp at hcs; exact hcs.1) (by simp) (fun gs src e => by
        simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; intro g hg; simp at hg; exact .inl hg) _ _ _
    · cases h
  | deliverCoveredReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨_, c, _, _, _, _, hcore, _, _⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ (by rw [hcore]; rfl) (by simp) (fun gs src e => by
        simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; intro g hg; simp at hg; exact .inr (.inl hg)) _ _ _
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, he, rfl⟩ := h
    have hmem := List.mem_of_getElem? he
    have hsub : ∀ x, x ∈ w.effects.eraseIdx i → x ∈ w.effects ∨ effectReplyPts x = none := fun x hx => .inl (mem_eraseIdx hx)
    have add : ∀ (v : World) (i' : Input Unit), v.core = w.core → v.effects = w.effects.eraseIdx i →
        v.inbox = w.inbox ++ [i'] → inputReplyPts i' = none → v.accountResets = w.accountResets →
        v.accountResetAnswers = w.accountResetAnswers → v.firstLaunches = w.firstLaunches →
        v.batchPages = w.batchPages → v.firstLaunchAnswers = w.firstLaunchAnswers → InFlight v w.floor s :=
      fun v i' h1 h2 h3 hi h4 h5 h6 h7 h8 =>
        G.sub h1 (fun x h => hsub x (h2 ▸ h)) (fun x h => mem_append_one' (h3 ▸ h) fun e => e ▸ hi) (fun _ h => h4 ▸ h)
          (fun _ h => h5 ▸ h) (fun _ h => h6 ▸ h) (fun _ h => h7 ▸ h) (fun _ h => h8 ▸ h)
    have gone : InFlight { w with effects := w.effects.eraseIdx i } w.floor s :=
      G.sub rfl hsub (fun _ h => .inl h) (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h) (fun _ h => h)
    cases e with
    | readPollInputs t => exact add _ _ rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | send t r =>
      exact ⟨gone.core, gone.effects, gone.inbox, gone.resets, gone.answers, gone.firsts, gone.pages, gone.firstAnswers⟩
    | commit t p => exact add _ _ rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | startTimer t d =>
      exact ⟨gone.core, gone.effects, gone.inbox, gone.resets, gone.answers, gone.firsts, gone.pages, gone.firstAnswers⟩
    | waitBeforeReset t d =>
      exact ⟨gone.core, gone.effects, gone.inbox, gone.resets, gone.answers, gone.firsts, gone.pages, gone.firstAnswers⟩
    | resetAccount t P =>
      refine ⟨gone.core, gone.effects, gone.inbox, fun x hx => ?_, gone.answers, gone.firsts, gone.pages, gone.firstAnswers⟩
      rcases mem_append_one hx with hx | rfl
      · exact gone.resets x hx
      · exact G.effects _ hmem P rfl
    | firstLaunchCommit t b st =>
      have hst : w.floor ≤ st.pts := G.effects _ hmem _ rfl
      simp only [World.performEffect]
      split
      · rename_i page hpg
        have hp := List.mem_of_find?_eq_some hpg
        refine ⟨gone.core, gone.effects, gone.inbox, gone.resets, gone.answers, gone.firsts,
          fun x hx => gone.pages x (List.mem_filter.mp hx).1, fun x hx => ?_⟩
        rcases mem_append_one hx with hx | rfl
        · exact gone.firstAnswers x hx
        · exact ⟨hst, gone.pages page hp⟩
      · refine ⟨gone.core, gone.effects, gone.inbox, gone.resets, gone.answers, gone.firsts, gone.pages, fun x hx => ?_⟩
        rcases mem_append_one hx with hx | rfl
        · exact gone.firstAnswers x hx
        · exact ⟨hst, hnow⟩
    | dispatch t ev => exact add _ _ rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | endChain t ev =>
      obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
      rw [heq]; exact add _ (.chainEnded t b) rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | runCustom t x => exact add _ _ rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | probe t => exact add _ _ rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | replayPrebuilt t x => exact add _ _ rfl rfl rfl rfl rfl rfl rfl rfl rfl
    | _ => exact gone
  | answer i =>
    simp only [World.next] at h; split at h
    · rename_i request _
      simp only [Option.map_eq_some_iff] at h; obtain ⟨⟨s', a⟩, hans, h⟩ := h
      split at h
      · rename_i st hq ha
        subst h
        refine ⟨G.core, G.effects, G.inbox, G.resets, G.answers, fun x hx => ?_, G.pages, G.firstAnswers⟩
        rcases mem_append_one hx with hx | rfl
        · exact G.firsts x hx
        · rw [hq] at hans; simp only at ha; subst ha
          show w.floor ≤ st.pts
          rw [answerOf_state_eq hans]; exact hfs
      · subst h
        refine ⟨G.core, G.effects, fun x hx P hP => ?_, G.resets, G.answers, G.firsts, G.pages, G.firstAnswers⟩
        rcases mem_append_one hx with hx | rfl
        · exact G.inbox x hx P hP
        · have hspec := answerOf_spec hans
          cases hq : request.2 with
          | getDifference b l =>
            rcases difference_kinds (hspec.2 b l hq) with ⟨P', hP', _, hps⟩ | hd
            · simp only at hP; rw [hP'] at hP
              simp only [inputReplyPts, Option.some.injEq] at hP; subst hP; rw [hps]; exact hfs
            · simp only at hP
              cases a <;> simp [inputReplyPts, differencePlan] at hP hd
          | firstPage rl al =>
            rw [hq] at hans
            obtain ⟨st, ha⟩ := answerOf_getState hans
            simp only at hP; rw [ha] at hP hans
            simp only [inputReplyPts, Option.some.injEq] at hP; subst hP
            rw [answerOf_state_eq hans]; exact hfs
    · cases h
  | fail i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨r, _, rfl⟩ := h
    exact inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => h)
  | deliver i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨input, hinput, rfl⟩ := h
      have hmem : input ∈ w.inbox := List.mem_of_getElem? hinput
      exact inFlight_fed inv G hcore (fun _ _ _ => hmem) (fun gs src e => by
        subst e; have := inv.app.tokens _ hmem; simp [Input.token?] at this) (fun x hx => mem_eraseIdx hx) w.pushes
        w.owedResets w.nextLegacyId
    · cases h
  | fire i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨r, _, rfl⟩ := h
    exact inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => h)
  | kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      constructor <;> simp [World.killed]
    · cases h
  | launch =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      obtain ⟨cw, hl⟩ := launched_shape w
      obtain ⟨hq, hE⟩ := launched_step w.policy
      rw [hl]
      refine ⟨fun c hc P hP => ?_, fun e he P hP => ?_, G.inbox, G.resets, G.answers, G.firsts, G.pages, G.firstAnswers⟩
      · have hc' : some ((Account.initial w.policy : State Unit).step .launched).state = some c := hc
        cases hc'
        rw [hq] at hP; simp [queueReplies, runningReplyPts] at hP
      · rcases List.mem_append.mp he with he | he
        · exact G.effects e he P hP
        · rw [hE, List.mem_singleton] at he; subst he; cases hP
    · cases h
  | answerAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, hx, rfl⟩ := h
    refine ⟨G.core, G.effects, G.inbox, fun y hy => G.resets y (mem_eraseIdx hy), fun y hy => ?_, G.firsts, G.pages,
      G.firstAnswers⟩
    rcases mem_append_one hy with hy | rfl
    · exact G.answers y hy
    · exact ⟨G.resets x (List.mem_of_getElem? hx), hnow⟩
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => InFlight v w.floor s) (fun _ cw h => chKeeps cw h) _ _ _
        (inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => mem_eraseIdx h) rfl rfl (fun _ h => h))
    · exact inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => mem_eraseIdx h) rfl rfl (fun _ h => h)
  | answerFirstPages i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, hx, rfl⟩ := h
    have hf := G.firsts x (List.mem_of_getElem? hx)
    refine ⟨G.core, G.effects, fun y hy P hP => ?_, G.resets, G.answers, fun y hy => G.firsts y (mem_eraseIdx hy),
      fun y hy => ?_, G.firstAnswers⟩
    · rcases mem_append_one hy with hy | rfl
      · exact G.inbox y hy P hP
      · simp only [inputReplyPts, Option.some.injEq] at hP; subst hP; exact hf
    · rcases mem_append_one hy with hy | rfl
      · exact G.pages y hy
      · exact hnow
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => InFlight v w.floor s) (fun _ cw h => chKeeps cw h) _ _ _ ?_
      split
      · exact inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => mem_eraseIdx h)
      · exact channelsStarted_keeps (fun v : World => InFlight v w.floor s) (fun _ cw h => chKeeps cw h)
          (inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => mem_eraseIdx h))
    · exact inboxAdd _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => mem_eraseIdx h)
  | extLaunch =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      refine same _ ?_ ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> (unfold World.extFeed; split <;> rfl)
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e <;> exact same _ rfl rfl rfl rfl rfl rfl rfl rfl
  | extDeliver i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨input, _, rfl⟩ := h
      refine same _ ?_ ?_ ?_ ?_ ?_ ?_ ?_ ?_ <;> (unfold World.extFeed; split <;> rfl)
    · cases h
  | foreground =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (by simp) (by simp) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addCustom =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (by simp) (by simp) _ _ _
    · cases h
  | addBarrier =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (by simp) (by simp) _ _ _
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ (by simp at hcs; exact hcs.1) (by simp) (by simp) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (by simp) (by simp) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled =>
      show InFlight (World.feed _ (.channelResetsEnded none)) w.floor s
      rw [feed_withChan]
      cases hcore : w.core with
      | none =>
        have : w.feed (.channelResetsEnded none) = w := by simp only [World.feed, hcore]
        rw [this]; exact G.chan _
      | some c =>
        exact (feedIt (.channelResetsEnded none) (by rw [hcore]; rfl) (by simp) (by simp) w.pushes w.owedResets
          w.nextLegacyId).chan _
    | _ => exact same _ rfl rfl rfl rfl rfl rfl rfl rfl
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; rw [chFeed_chan]; exact same _ rfl rfl rfl rfl rfl rfl rfl rfl)
      | (subst h; exact same _ rfl rfl rfl rfl rfl rfl rfl rfl)
      | cases h

theorem inFlight_of_reachable {w : World} (h : Reachable w) : InFlight w w.floor w.server := by
  induction h with
  | initial => constructor <;> simp [World.initial]
  | fresh => constructor <;> simp [World.fresh, World.initial]
  | step hr s ih => obtain ⟨c, h⟩ := s; exact (inFlight_next (inv_of_reachable hr) h ih).refloor

/-! ### A first launch's answer is the running head's -/

/-- A first launch's commit in flight (its effect, its answer) of state `st`. -/
def FirstHeadSrc (w : World) (t : Token) (st : AccountState) : Prop :=
  (∃ b, Effect.firstLaunchCommit t b st ∈ w.effects) ∨ ∃ tops, (t, st, tops) ∈ w.firstLaunchAnswers

/-- As `LRP` for an account reset: a first launch's commit in flight carries the running one's own state. -/
def FRP (w : World) : Prop :=
  ∀ c, w.core = some c → ∀ t st, FirstHeadSrc w t st → ∃ b f, c.running? = some (.firstLaunchCommit t b st f)

theorem firstHeadSrc_item {w : World} {t : Token} {st : AccountState} (h : FirstHeadSrc w t st) : (t, Cls.reset) ∈ w.items := by
  rcases h with ⟨b, h⟩ | ⟨tops, h⟩
  · exact mem_items.mpr (.inl (List.mem_filterMap.mpr ⟨_, h, rfl⟩))
  · exact mem_items.mpr (.inr (.inr (.inr (.inr (.inr (.inr (.inr (List.mem_map.mpr ⟨_, h, rfl⟩))))))))

theorem frp_fed {w : World} (inv : Inv w) {c : State Unit} (hcore : w.core = some c) (i : Input Unit)
    (hi : ∀ gs src, i = .pushed gs src → Genuine w.server gs) (I' : List (Input Unit))
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat)
    (hold : ∀ t st, FirstHeadSrc w t st → ∃ b f, (c.step i).state.running? = some (.firstLaunchCommit t b st f)) :
    FRP (fedWorld w I' P' o n (c.step i)) := by
  have ci := inv.app.inv c hcore
  have em := emits_step ci.queue ci.wf i hi
  intro c' h t st hs
  have h' : some (c.step i).state = some c' := h
  cases h'
  rcases hs with ⟨b, hs⟩ | hs
  · rcases List.mem_append.mp hs with hs | hs
    · exact hold t st (.inl ⟨b, hs⟩)
    · obtain ⟨ρ, hρ, hm⟩ := em.running _ (Array.mem_toList_iff.mp hs) (by simp [Effect.token?])
      rw [hρ]
      cases ρ <;> simp only [Matches] at hm
      obtain ⟨rfl, rfl, rfl⟩ := hm; exact ⟨_, _, rfl⟩
  · exact hold t st (.inr hs)

theorem frp_feedOther {w : World} (L : LInv w) (G : FRP w) {c : State Unit} (hcore : w.core = some c)
    (i : Input Unit) (hna : ∀ ρ, ¬ Addressed ρ i) (hi : ∀ gs src, i = .pushed gs src → Genuine w.server gs)
    (P' : List (Array (UpdateGroup Unit))) (o n : Nat) :
    FRP ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
  have hfeed : ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) =
      fedWorld w w.inbox P' o n (c.step i) := by simp only [World.feed, hcore, fedWorld]
  rw [hfeed]
  refine frp_fed L.inv hcore i hi _ _ _ _ fun t st hs => ?_
  cases hr : c.running? with
  | none =>
    have hnil := items_nil_of_idle (L.core c hcore) hr
    have := firstHeadSrc_item hs; rw [hnil] at this; cases this
  | some ρ =>
    have hk := (step_keeps_running (L.inv.app.inv c hcore).wf hr i (hna ρ)).1
    rw [hk, ← hr]; exact G c hcore t st hs

theorem frp_step {w w' : World} (L : LInv w) (B : LInbox w) (G : FRP w) (s : Step w w') : FRP w' := by
  obtain ⟨ch, h⟩ := s
  have same : ∀ W : World, W.core = w.core → (∀ e ∈ W.effects, e ∈ w.effects) →
      (∀ x ∈ W.firstLaunchAnswers, x ∈ w.firstLaunchAnswers) → FRP W := fun W hc he ha c h t st hs =>
    G c (hc ▸ h) t st (hs.imp (fun ⟨b, h⟩ => ⟨b, he _ h⟩) fun ⟨tops, h⟩ => ⟨tops, ha _ h⟩)
  have id' : ∀ {α : Type} {l : List α}, ∀ x ∈ l, x ∈ l := fun _ h => h
  have na : ∀ (i : Input Unit), (∀ t a, i ≠ .pollInputs t a) → (∀ t a, i ≠ .answered t a) →
      (∀ t a, i ≠ .committed t a) → (∀ t, i ≠ .timerFired t) → (∀ t a, i ≠ .resetDone t a) →
      (∀ t a, i ≠ .dispatched t a) → (∀ t a, i ≠ .chainEnded t a) → (∀ t, i ≠ .customDone t) → (∀ t, i ≠ .probed t) →
      ∀ ρ, ¬ Addressed ρ i := by
    intro i h1 h2 h3 h4 h5 h6 h7 h8 h9 ρ ha
    cases ρ <;> cases i <;> simp [Addressed] at ha <;> simp_all
  have feedIt : ∀ (i : Input Unit), w.core.isSome = true → (∀ ρ, ¬ Addressed ρ i) →
      (∀ gs src, i = .pushed gs src → Genuine w.server gs) → ∀ P' o n,
      FRP ({ w with pushes := P', owedResets := o, nextLegacyId := n }.feed i) := by
    intro i hcs hna hgen P' o n
    obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
    exact frp_feedOther L G hcore i hna hgen P' o n
  cases ch with
  | mutate m =>
    simp only [World.next, Option.some.injEq] at h; subst h
    obtain ⟨cw, heq⟩ := mutated_shape w m
    rw [heq]; exact same _ rfl id' id'
  | deliverPush i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨p, hp, rfl⟩ := h
      exact feedIt _ hcs (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
        (fun gs src e => by
          simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; exact L.inv.pushes _ (List.mem_of_getElem? hp)) _ _ _
    · cases h
  | deliverReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ (by simp at hcs; exact hcs.1)
        (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)) (fun gs src e => by
          simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; intro g hg; simp at hg; exact .inl hg) _ _ _
    · cases h
  | deliverCoveredReset =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨_, c, _, _, _, _, hcore, _, _⟩ := coveredResetReady_spec hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ (by rw [hcore]; rfl)
        (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp)) (fun gs src e => by
          simp only [Input.pushed.injEq] at e; obtain ⟨rfl, -⟩ := e; intro g hg; simp at hg; exact .inr (.inl hg)) _ _ _
    · cases h
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, he, rfl⟩ := h
    have hsub : ∀ x, x ∈ w.effects.eraseIdx i → x ∈ w.effects := fun x hx => mem_eraseIdx hx
    cases e with
    | firstLaunchCommit t b st =>
      have key : ∀ W : World, W.core = w.core → W.effects = w.effects.eraseIdx i →
          (∃ tops, W.firstLaunchAnswers = w.firstLaunchAnswers ++ [(t, st, tops)]) → FRP W := by
        rintro W hc hE ⟨tops, hA⟩ c h t' st' hs
        rcases hs with ⟨b', hs⟩ | ⟨tops', hs⟩
        · exact G c (hc ▸ h) t' st' (.inl ⟨b', hsub _ (hE ▸ hs)⟩)
        · rw [hA] at hs
          rcases mem_append_one hs with hs | hs
          · exact G c (hc ▸ h) t' st' (.inr ⟨tops', hs⟩)
          · simp only [Prod.mk.injEq] at hs; obtain ⟨rfl, rfl, -⟩ := hs
            exact G c (hc ▸ h) t' st' (.inl ⟨b, List.mem_of_getElem? he⟩)
      simp only [World.performEffect]
      split
      · exact key _ rfl rfl ⟨_, rfl⟩
      · exact key _ rfl rfl ⟨_, rfl⟩
    | endChain t ev =>
      obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
      rw [heq]; exact same _ rfl hsub id'
    | _ => exact same _ rfl hsub id'
  | answer i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h
      split at h <;> (subst h; exact same _ rfl id' id')
    · cases h
  | deliver i =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      obtain ⟨c, hcore⟩ := Option.isSome_iff_exists.mp hcs
      simp only [Option.map_eq_some_iff] at h; obtain ⟨input, hinput, rfl⟩ := h
      have hmem : input ∈ w.inbox := List.mem_of_getElem? hinput
      obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens input hmem)
      obtain ⟨cls, hitem⟩ := item_of_token ht
      have hnil : ({ w with inbox := w.inbox.eraseIdx i } : World).items = [] := by
        have := itemsLen_deliver hinput hitem; have := B.one
        exact List.eq_nil_of_length_eq_zero (by omega)
      have hfeed : ({ w with inbox := w.inbox.eraseIdx i }.feed input) =
          fedWorld w (w.inbox.eraseIdx i) w.pushes w.owedResets w.nextLegacyId (c.step input) := by
        simp only [World.feed, hcore, fedWorld]
      rw [hfeed]
      refine frp_fed L.inv hcore input (fun gs src e => ?_) _ _ _ _ fun t st hs => ?_
      · subst e; have := L.inv.app.tokens _ hmem; simp [Input.token?] at this
      · have := firstHeadSrc_item (w := { w with inbox := w.inbox.eraseIdx i }) hs; rw [hnil] at this; cases this
    · cases h
  | kill =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h; exact fun c h => by simp [World.killed] at h
    · cases h
  | launch =>
    simp only [World.next] at h; split at h
    · rename_i hcn
      simp only [Option.some.injEq] at h; subst h
      have hc : w.core = none := by simpa using hcn
      obtain ⟨cw, hl⟩ := launched_shape w
      have pr := L.inv.app; rw [hc] at pr
      obtain ⟨he, -, -, -⟩ := pr.idle rfl
      have ri := L.inv.resets; rw [hc] at ri
      obtain ⟨-, has⟩ := ri.firstIdle rfl
      have ⟨_, hE⟩ := launched_step w.policy
      intro c' _ t st hs
      exfalso
      rw [hl] at hs
      rcases hs with ⟨b, hs⟩ | ⟨_, hs⟩
      · have : Effect.firstLaunchCommit t b st ∈
            w.effects ++ ((Account.initial w.policy : State Unit).step .launched).effects.toList := hs
        rw [he, hE] at this; simp at this
      · have : (t, st, _) ∈ w.firstLaunchAnswers := hs
        rw [has] at this; cases this
    · cases h
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => FRP v) (fun _ _ h => h) _ _ _ (same _ rfl id' id')
    · exact same _ rfl id' id'
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => FRP v) (fun _ _ h => h) _ _ _ ?_
      split
      · exact same _ rfl id' fun _ h => mem_eraseIdx h
      · exact channelsStarted_keeps (fun v : World => FRP v) (fun _ _ h => h) (same _ rfl id' fun _ h => mem_eraseIdx h)
    · exact same _ rfl id' fun _ h => mem_eraseIdx h
  | extLaunch =>
    simp only [World.next] at h; split at h
    · simp only [Option.some.injEq] at h; subst h
      refine same _ ?_ ?_ ?_ <;> (unfold World.extFeed; split <;> first | rfl | exact id')
    · cases h
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e <;> exact same _ rfl id' id'
  | extDeliver i =>
    simp only [World.next] at h; split at h
    · simp only [Option.map_eq_some_iff] at h; obtain ⟨input, _, rfl⟩ := h
      refine same _ ?_ ?_ ?_ <;> (unfold World.extFeed; split <;> first | rfl | exact id')
    · cases h
  | foreground =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
        (by simp) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addCustom =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
        (by simp) _ _ _
    · cases h
  | addBarrier =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
        (by simp) _ _ _
    · cases h
  | removeBarrier sub =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ (by simp at hcs; exact hcs.1)
        (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
        (by simp) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | addPrebuilt =>
    simp only [World.next] at h; split at h
    · rename_i hcs
      simp only [Option.some.injEq] at h; subst h
      exact feedIt _ hcs (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
        (by simp) w.pushes w.owedResets w.nextLegacyId
    · cases h
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨e, _, rfl⟩ := h
    cases e with
    | resetsSettled =>
      show FRP (World.feed _ (.channelResetsEnded none))
      rw [feed_withChan]
      cases hcore : w.core with
      | none =>
        have : w.feed (.channelResetsEnded none) = w := by simp only [World.feed, hcore]
        rw [this]; exact same _ rfl id' id'
      | some c =>
        exact fun c' h t st hs => feedIt (.channelResetsEnded none) (by rw [hcore]; rfl)
          (na _ (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp) (by simp))
          (by simp) w.pushes w.owedResets w.nextLegacyId c' h t st hs
    | _ => exact same _ rfl id' id'
  | _ =>
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; rw [chFeed_chan]; exact same _ rfl id' id')
      | (subst h; exact same _ rfl id' id')
      | cases h

theorem frp_of_reachable {w : World} (h : Reachable w) : FRP w := by
  induction h with
  | initial => exact fun c h => by simp [World.initial] at h
  | fresh => exact fun c h => by simp [World.fresh, World.initial] at h
  | step hr s ih => have L := linv_of_reachable hr; exact frp_step L.1 L.2 ih s

/-! ### At a reset's write every answer left is its own -/

theorem inFlight_head {w : World} (L : LInv w) {c : State Unit} (hcore : w.core = some c) {t : Token}
    (hin : (t, Cls.reset) ∈ w.items) {P : Nat} (hP : ∀ ρ, c.running? = some ρ → runningReplyPts ρ = some P)
    (hE : ∀ e ∈ w.effects, e.token? = none) (hI : w.inbox = []) (hS : w.accountResets = []) (hF : w.firstLaunches = [])
    (hA : ∀ x ∈ w.accountResetAnswers, x.2.1 = P) (hFA : ∀ x ∈ w.firstLaunchAnswers, x.2.1.pts = P) {s : Server}
    (G : InFlight w w.floor s) : InFlight w P s := by
  obtain ⟨ρ, op, rest, hrun, hq, -, -, -, hidle⟩ := head_of_item L hcore hin
  refine ⟨fun c' h Q hQ => ?_, fun e he Q hQ => ?_, by rw [hI]; simp, by rw [hS]; simp,
    fun x hx => ⟨Nat.le_of_eq (hA x hx).symm, (G.answers x hx).2⟩, by rw [hF]; simp, G.pages,
    fun x hx => ⟨Nat.le_of_eq (hFA x hx).symm, (G.firstAnswers x hx).2⟩⟩
  · rw [hcore] at h; cases h
    unfold queueReplies at hQ
    obtain ⟨y, hy, hyQ⟩ := List.mem_filterMap.mp hQ
    rw [hq] at hy
    rcases List.mem_cons.mp hy with rfl | hy
    · have := hP ρ hrun
      simp only [Option.bind_some] at hyQ
      rw [this] at hyQ; cases hyQ; exact Nat.le_refl _
    · rw [hidle y hy] at hyQ; cases hyQ
  · have := hE e he
    cases e <;> simp [effectReplyPts, Effect.token?] at hQ this

theorem inFlight_reset {w : World} (h : Reachable w) {x : Token × Nat × List ResetTop} (hx : x ∈ w.accountResetAnswers) :
    InFlight w x.2.1 w.server := by
  obtain ⟨L, B⟩ := linv_of_reachable h
  obtain ⟨t, P, tops⟩ := x
  have hin : (t, Cls.reset) ∈ w.items := resetSrc_item (P := P) (.inr (.inr ⟨tops, hx⟩))
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  have h1 := B.one; rw [items_len] at h1
  have hA1 := one_le_length hx
  have hA : w.accountResetAnswers = [(t, P, tops)] := len_one hx (by omega)
  have hFA : w.firstLaunchAnswers = [] := List.eq_nil_of_length_eq_zero (by omega)
  refine inFlight_head L hcore hin (fun ρ hρ => ?_) (tokenless_of_len (l := w.effects) (by omega))
    (inbox_nil_of_items L.inv (by omega)) (List.eq_nil_of_length_eq_zero (by omega))
    (List.eq_nil_of_length_eq_zero (by omega)) (by rw [hA]; simp) (by rw [hFA]; simp) (inFlight_of_reachable h)
  rw [lrp_of_reachable h c hcore t P (.inr (.inr ⟨tops, hx⟩))] at hρ; cases hρ; rfl

theorem inFlight_first {w : World} (h : Reachable w) {x : Token × AccountState × List ResetTop}
    (hx : x ∈ w.firstLaunchAnswers) : InFlight w x.2.1.pts w.server := by
  obtain ⟨L, B⟩ := linv_of_reachable h
  obtain ⟨t, st, tops⟩ := x
  have hin : (t, Cls.reset) ∈ w.items := firstHeadSrc_item (st := st) (.inr ⟨tops, hx⟩)
  obtain ⟨c, hcore⟩ := core_of_item L.inv hin
  have h1 := B.one; rw [items_len] at h1
  have hA1 := one_le_length hx
  have hFA : w.firstLaunchAnswers = [(t, st, tops)] := len_one hx (by omega)
  have hA : w.accountResetAnswers = [] := List.eq_nil_of_length_eq_zero (by omega)
  refine inFlight_head L hcore hin (fun ρ hρ => ?_) (tokenless_of_len (l := w.effects) (by omega))
    (inbox_nil_of_items L.inv (by omega)) (List.eq_nil_of_length_eq_zero (by omega))
    (List.eq_nil_of_length_eq_zero (by omega)) (by rw [hA]; simp) (by rw [hFA]; simp) (inFlight_of_reachable h)
  obtain ⟨b, f, hr⟩ := frp_of_reachable h c hcore t st (.inr ⟨tops, hx⟩)
  rw [hr] at hρ; cases hρ; rfl

/-- The two resets' writes keep every answer left at or above `a`. -/
theorem inFlight_commitReset {w w' : World} {a i : Nat} (G : InFlight w a w.server)
    (h : w.next (.commitAccountReset i) = some w' ∨ w.next (.commitFirstLaunch i) = some w') : InFlight w' a w.server := by
  have add : ∀ (v : World) (i : Input Unit), v.core = w.core → v.effects = w.effects → v.inbox = w.inbox ++ [i] →
      inputReplyPts i = none → v.accountResets = w.accountResets →
      (∀ x ∈ v.accountResetAnswers, x ∈ w.accountResetAnswers) →
      v.firstLaunches = w.firstLaunches → v.batchPages = w.batchPages →
      (∀ x ∈ v.firstLaunchAnswers, x ∈ w.firstLaunchAnswers) → InFlight v a w.server := fun v i h1 h2 h3 hi h4 h5 h6 h7 h8 =>
    G.sub h1 (fun _ h => .inl (h2 ▸ h)) (fun x h => mem_append_one' (h3 ▸ h) fun e => e ▸ hi) (fun _ h => h4 ▸ h) h5
      (fun _ h => h6 ▸ h) (fun _ h => h7 ▸ h) h8
  rcases h with h | h
  · simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => InFlight v a w.server) (fun _ cw h => h.chan cw) _ _ _
        (add _ _ rfl rfl rfl rfl rfl (fun _ h => mem_eraseIdx h) rfl rfl (fun _ h => h))
    · exact add _ _ rfl rfl rfl rfl rfl (fun _ h => mem_eraseIdx h) rfl rfl (fun _ h => h)
  · simp only [World.next, Option.map_eq_some_iff] at h; obtain ⟨x, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => InFlight v a w.server) (fun _ cw h => h.chan cw) _ _ _ ?_
      split
      · exact add _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => mem_eraseIdx h)
      · exact channelsStarted_keeps (fun v : World => InFlight v a w.server) (fun _ cw h => h.chan cw)
          (add _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => mem_eraseIdx h))
    · exact add _ _ rfl rfl rfl rfl rfl (fun _ h => h) rfl rfl (fun _ h => mem_eraseIdx h)

end Proofs

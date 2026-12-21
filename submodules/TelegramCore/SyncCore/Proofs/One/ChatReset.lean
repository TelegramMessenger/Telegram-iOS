import Proofs.One.ChatAccount

/-!
G's invariant of every account chat, kept by the account reset's write and a first launch's (phase C4b.3b;
`acctG_resets`): a listed chat at its top, past the answer or not, and a chat the page leaves out under its whole hole.
-/

namespace Proofs

open Model SyncCore SyncCore.Account
open SyncCore.History (topId)

variable {mp : Nat → List Space}

/-! ### What an answer's server says -/

/-- Every chat the log made a message in is one of the shape's. -/
theorem logPeers_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) :
    ∀ e ∈ s.accountLog, ∀ m, e.event = .newMessage m → m.chat ∈ shape.accountChats := by
  induction h with
  | make d => intro e he; simp [Server.make] at he
  | @mutate s₁ mu hr ih =>
    intro e he m hev
    have h' := ServerReachable.mutate mu hr
    have g := good_of_reachable h'
    have hlog := mutate_log (s := s₁) mu
    have he' := he
    rw [hlog] at he'
    rcases List.mem_append.mp he' with he' | he'
    · exact ih e he' m hev
    · have hone : mu.accountEntry s₁ = [e] := by
        unfold Mutation.accountEntry at he' ⊢
        split
        · rename_i hc; rw [hc] at he'; cases he'
        · rename_i hc
          rw [ite_eq_right hc] at he'
          cases hx : (s₁.mutate mu).2 with
          | none => rw [hx] at he'; cases he'
          | some x => rw [hx] at he'; simp at he'; rw [he']; rfl
      have ht : e.touches m.id = true := by simp [LogEntry.touches, LogEntry.ids, hev]
      have hrec := g.record m.id
      rw [hlog, hone, lastMessage_append_touch _ _ _ ht] at hrec
      have hm : LogEntry.message? e = some m := by simp [LogEntry.message?, hev]
      rw [hm, accountMessage?_eq g.noChannels] at hrec
      obtain ⟨st, hst, hf⟩ := List.exists_of_findSome?_eq_some hrec
      unfold findIn at hf
      have := (chatsTrue_of_reachable h' st hst m (List.mem_of_find?_eq_some hf)).1
      rw [this, ← g.peers]; exact List.mem_map_of_mem hst
  | setDelivered c p _ ih => exact ih
  | noteDelivered c p _ ih => exact ih

theorem logFits_of_extends {sa s : Server} (hext : Extends sa s) (fit : LogFits s.accountLog) : LogFits sa.accountLog := by
  obtain ⟨more, hmore⟩ := hext
  rintro i ⟨e, he, hc⟩
  exact fit i ⟨e, by rw [hmore]; exact List.mem_append_left _ he, hc⟩

/-- The server an answer came from, in one chat, against the server now. -/
theorem earlier_account {shape₀ shape : Shape} {sa s : Server} (ha : ServerReachable shape₀ sa)
    (h : ServerReachable shape s) {more : List LogEntry} (hmore : s.accountLog = sa.accountLog ++ more) (p : PeerId) :
    EarlierLog sa.accountLog s.accountLog more (AcctMine sa p) (AcctMine s p) sa.pts := by
  refine ⟨hmore, fun e he => ((log_chain ha).bounds.2 e he).2, more_above ha h hmore, ?_⟩
  rintro i ⟨e, he, hc⟩
  obtain ⟨m, hev, hid⟩ : ∃ m, e.event = .newMessage m ∧ m.id = i := by
    cases hev : e.event with
    | newMessage m => exact ⟨m, rfl, by simpa [LogEntry.creates, hev] using hc⟩
    | edit m => simp [LogEntry.creates, hev] at hc
    | delete c ids => simp [LogEntry.creates, hev] at hc
  subst hid
  have h1 := logChats_of_reachable ha e he m (by simp [LogEntry.message?, hev])
  have h2 := creationChat_append h1 more
  rw [← hmore] at h2
  unfold AcctMine
  rw [h1, h2]

/-- A cleared top: an answer that lists a top without its message took it from a chat whose history is cleared. -/
def TopsCleared (s : Server) (tops : List ResetTop) : Prop :=
  ∀ t ∈ tops, t.message = none → ∀ id, t.top = some id → AcctCleared s t.peer id

/-- One chat's reset, its answer's pts `R`. -/
theorem chatG_accountReset {shape₀ shape : Shape} {sa s : Server} (hnd : shape₀.chats.Nodup) (ha : ServerReachable shape₀ sa)
    (h : ServerReachable shape s) (hext : Extends sa s) (fit : LogFits s.accountLog) {R P : Nat} (hR : R ≤ sa.pts)
    {st : ChatState} (hst : st ∈ sa.chats) {t : ResetTop} {l : Bool} (ht : t = { sa.resetTop st.peer with listed := l })
    (hcl : t.message = none → ∀ id, t.top = some id → AcctCleared s t.peer id) {c : RChat}
    (g : ChatG s.accountLog (AcctCur s t.peer) (AcctMine s t.peer) (AcctCleared s t.peer) P c.history)
    (hR' : ∀ i, AcctCur s t.peer i → MadeBy s.accountLog P i → ¬ MadeBy s.accountLog R i → i ∈ c.history.stored) :
    ChatG s.accountLog (AcctCur s t.peer) (AcctMine s t.peer) (AcctCleared s t.peer) (if R < P then P else R)
      (c.accountReset mp t (decide (R < P))).history := by
  have ga := good_of_reachable ha
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  have hpeer : t.peer = st.peer.toPeerId := by rw [ht]; rfl
  have htop : t.top = (sa.resetTop st.peer).top := by rw [ht]
  have hmsg : t.message = (sa.resetTop st.peer).message := by rw [ht]
  have L := chatLog_account h fit t.peer
  have L₀ := chatLog_account ha (logFits_of_extends hext fit) t.peer
  obtain ⟨more, hmore⟩ := hext
  have E := earlier_account ha h hmore t.peer
  have hkc : ∀ i, (AcctMine s t.peer i ∧ Made s.accountLog i) → Made s.accountLog i := fun _ x => x.2
  have notSelf : ∀ st ∈ sa.chats, st.peer ≠ .selfUser := fun st hst =>
    shape_chat_not_self (by rw [← ga.peers]; exact List.mem_map_of_mem hst)
  -- the answer's ids of this chat are `st`'s
  have hcur₀ : ∀ i, AcctCur sa t.peer i → ∃ m ∈ st.messages, m.id = i := by
    rintro i ⟨st', hst', hp, m, hm, hid⟩
    rw [hpeer] at hp
    have hpe := toPeerId_inj (notSelf _ hst') (notSelf _ hst) hp
    have : st' = st := by
      have h1 := chat?_of_mem ga.noChannels hnda hst'
      rw [hpe, chat?_of_mem ga.noChannels hnda hst] at h1
      exact (Option.some.inj h1).symm
    subst this; exact ⟨m, hm, hid⟩
  have hid' : ∀ m ∈ st.messages, AcctCur sa t.peer m.id := fun m hm => ⟨st, hst, hpeer.symm, m, hm, rfl⟩
  cases hl : t.listed with
  | false =>
    rw [RChat.accountReset_history_other c (fun _ hl' => by rw [hl] at hl'; cases hl') _, hl]
    exact ChatG.raised (chatOk_accountResetNone g.known L.hreal L.curMade mp)
  | true =>
    cases hT : sa.top? st.peer with
    | none =>
      have htn : t.top = none := by rw [htop]; unfold Server.resetTop; simp [hT]
      rw [RChat.accountReset_history_other c (fun _ _ ht' => by rw [htn] at ht'; cases ht') _, hl]
      have hnone : st.messages = [] := by
        unfold Server.top? Server.messagesOf at hT
        rw [chat?_of_mem ga.noChannels hnda hst] at hT
        simp only at hT
        cases hm : st.messages.getLast? with
        | none => exact List.getLast?_eq_none_iff.mp hm
        | some m => rw [hm] at hT; cases hT
      by_cases hP : R < P
      · simp only [hP, decide_true, Bool.and_true, ↓reduceIte]
        refine ChatG.raised (chatOk_accountResetPastNone g.known (fun i hc hm => ?_) L.hreal L.curMade hkc)
        refine hR' i hc hm fun hmR => ?_
        obtain ⟨m, hm', _⟩ := hcur₀ i (E.was L₀ L hc (hmR.mono hR))
        rw [hnone] at hm'; cases hm'
      · simp only [hP, decide_false, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
        exact ChatG.raised (chatOk_accountResetNone g.known L.hreal L.curMade mp)
    | some T =>
      have htn : t.top = some T.id := by rw [htop]; unfold Server.resetTop; simp [hT]
      rw [RChat.accountReset_history_top c hl htn]
      have hcc := resetTop_chat hnd ha hst (id := T.id) (by rw [← htop]; exact htn)
      have hcs : creationChat s.accountLog T.id = some st.peer := by rw [hmore]; exact creationChat_append hcc more
      obtain ⟨e, he, hcr, _⟩ := creation_entry hcs
      have hkt : AcctMine s t.peer T.id ∧ Made s.accountLog T.id := ⟨⟨_, hcs, hpeer.symm⟩, e, he, hcr⟩
      have hcases := top_cases (chat?_of_mem ga.noChannels hnda hst) (sortedChats_of_reachable ha st hst) hT
      have hmax : ∀ i, AcctCur sa t.peer i → i ≤ T.id := by
        intro i hi
        obtain ⟨m, hm, rfl⟩ := hcur₀ i hi
        rcases hcases with ⟨m', _, _, hid, hall⟩ | ⟨hno, _⟩
        · rw [hid]; exact hall m hm
        · rw [hno] at hm; cases hm
      by_cases hP : R < P
      · simp only [hP, decide_true, ↓reduceIte]
        refine ChatG.raised (chatOk_accountResetPast g.known (fun i hc hm hlt => ?_) hkt L.hreal L.curMade hkc mp)
        refine hR' i hc hm fun hmR => ?_
        have := hmax i (E.was L₀ L hc (hmR.mono hR)); omega
      · simp only [hP, decide_false, Bool.false_eq_true, ↓reduceIte]
        refine ChatG.raised (chatOk_accountReset g.known (fun i hc hm => hmax i (E.was L₀ L hc (hm.mono hR))) (fun hs => ?_) hkt
          L.hreal L.curMade hkc mp)
        rcases hcases with ⟨m', hm', _, hid, _⟩ | ⟨_, c', _, hid, hmm⟩
        · left; rw [hid] at hs ⊢; exact E.cur_now L₀ L (hid' m' hm') (hs.mono hR)
        · right
          refine hcl ?_ _ htn
          rw [hmsg]; unfold Server.resetTop; simp [hT, hmm]

/-- Past its answer a reset keeps every stored id. -/
theorem accountReset_past_stored (c : RChat) (t : ResetTop) {i : Nat} (h : i ∈ c.history.stored) :
    i ∈ (c.accountReset mp t true).history.stored := by
  unfold RChat.accountReset RChat.withHistory
  simp only [Bool.not_true, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
  split <;> rw [raised_stored]
  · exact ((accountResetPast_facts _ _ _).1 i).mpr (.inl h)
  · rw [(accountResetPastNoTop_facts _).1]; exact h
  · rw [(accountReset_none mp c.history rfl).1]; exact h

/-! ### Every chat of the answer -/

/-- A chat's account reset keeps the spaces map. -/
theorem spaces_resetChat (r : RStore) (t : ResetTop) (past : Bool) : (r.resetChat t past).spaces = r.spaces := by
  unfold RStore.resetChat; split <;> rfl

theorem spacesOf_resetChat (r : RStore) (t : ResetTop) (past : Bool) : (r.resetChat t past).spacesOf = r.spacesOf := by
  unfold RStore.spacesOf; rw [spaces_resetChat]

theorem resetChat_history (r : RStore) (t : ResetTop) (past : Bool) (p : PeerId) :
    ((r.resetChat t past).chat p).history =
      if p = t.peer then ((r.chat p).accountReset r.spacesOf t past).history else (r.chat p).history := by
  have h : ((r.setChat t.peer ((r.chat t.peer).accountReset r.spacesOf t past)).chat p).history =
      if p = t.peer then ((r.chat p).accountReset r.spacesOf t past).history else (r.chat p).history := by
    rw [chat_setChat]; split
    · rename_i e; subst e; rfl
    · rfl
  unfold RStore.resetChat
  dsimp only
  split
  · rw [putAccount_history]; exact h
  · rw [eraseAccount_history]; exact h
  · exact h

theorem accountReset_history_congr {c c' : RChat} (h : c.history = c'.history) (t : ResetTop) (past : Bool) :
    (c.accountReset mp t past).history = (c'.accountReset mp t past).history := by
  by_cases ht : ∃ top, t.listed = true ∧ t.top = some top
  · obtain ⟨top, h1, h2⟩ := ht
    rw [RChat.accountReset_history_top c h1 h2, RChat.accountReset_history_top c' h1 h2, h]
  · have : ∀ top, t.listed = true → t.top ≠ some top := fun top h1 h2 => ht ⟨top, h1, h2⟩
    rw [RChat.accountReset_history_other c this, RChat.accountReset_history_other c' this, h]

theorem resets_history (past : Bool) (p : PeerId) : ∀ (tops : List ResetTop) (r : RStore), (tops.map (·.peer)).Nodup →
    (∃ t ∈ tops, t.peer = p ∧ ((tops.foldl (fun r t => r.resetChat t past) r).chat p).history =
        ((r.chat p).accountReset r.spacesOf t past).history) ∨
      ((∀ t ∈ tops, t.peer ≠ p) ∧ ((tops.foldl (fun r t => r.resetChat t past) r).chat p).history = (r.chat p).history)
  | [], _, _ => .inr ⟨fun _ h => (by cases h), rfl⟩
  | t :: rest, r, hn => by
    simp only [List.map_cons, List.nodup_cons] at hn
    have hone := resetChat_history r t past p
    have hsp := spacesOf_resetChat r t past
    simp only [List.foldl_cons]
    by_cases hp : p = t.peer
    · rw [ite_eq_left hp] at hone
      rcases resets_history past p rest (r.resetChat t past) hn.2 with ⟨t', ht', hp', _⟩ | ⟨_, h2⟩
      · exact absurd (List.mem_map.mpr ⟨t', ht', hp'.trans hp⟩) hn.1
      · exact .inl ⟨t, List.mem_cons_self .., hp.symm, h2.trans hone⟩
    · rw [ite_eq_right hp] at hone
      rcases resets_history past p rest (r.resetChat t past) hn.2 with ⟨t', ht', hp', h2⟩ | ⟨h1, h2⟩
      · exact .inl ⟨t', List.mem_cons_of_mem _ ht', hp', h2.trans (hsp ▸ accountReset_history_congr hone t' past)⟩
      · refine .inr ⟨fun t' ht' => ?_, h2.trans hone⟩
        rcases List.mem_cons.mp ht' with rfl | ht'
        · exact fun e => hp e.symm
        · exact h1 t' ht'

/-- The reset's write of every chat its answer names, from stored pts `P` to the answer's `R` or, past it, kept;
`F` a floor of the answers in flight, `F'` what is left of them once this one is written. -/
theorem acctG_resets {shape : Shape} {sa s : Server} (hnd : shape.chats.Nodup) (ha : ServerReachable shape sa)
    (h : ServerReachable shape s) (hext : Extends sa s) (fit : LogFits s.accountLog) {R P : Nat} (hR : R ≤ sa.pts)
    (listed : Peer → Bool) (hcl : TopsCleared s (pageTops sa listed)) {r : RStore} {F F' : Nat} (g : AcctG s r F P)
    (hF : F ≤ R) (hF' : R ≤ F') :
    AcctG s ((pageTops sa listed).foldl (fun r t => r.resetChat t (decide (R < P))) r) F' (if R < P then P else R) := by
  intro p
  have owed : ∀ {h' : HStore}, (R < P → ∀ i ∈ (r.chat p).history.stored, i ∈ h'.stored) →
      Owed s.accountLog (AcctCur s p) F' (if R < P then P else R) h' := by
    intro h' hk
    by_cases hP : R < P
    · rw [ite_eq_left hP]; exact fun i hc hm hn => hk hP i ((g p).2.mono (Nat.le_trans hF hF') i hc hm hn)
    · rw [ite_eq_right hP]; exact owed_of_le hF'
  have ga := good_of_reachable ha
  have gs := good_of_reachable h
  have hnda : (sa.chats.map (·.peer)).Nodup := by rw [ga.peers]; exact Shape.accountChats_nodup hnd
  have notSelf : ∀ c ∈ shape.accountChats, c ≠ .selfUser := fun c hc => shape_chat_not_self hc
  have hpeers : ((pageTops sa listed).map (·.peer)).Nodup := by
    have e : (pageTops sa listed).map (·.peer) = (sa.chats.map (·.peer)).map Peer.toPeerId := by
      unfold pageTops; rw [List.map_map, List.map_map]; rfl
    rw [e, List.nodup_iff_pairwise_ne, List.pairwise_map]
    refine (List.nodup_iff_pairwise_ne.mp hnda).imp_of_mem fun {a b} ha' hb' hne he => hne ?_
    rw [ga.peers] at ha' hb'
    exact toPeerId_inj (notSelf _ ha') (notSelf _ hb') he
  rcases resets_history (decide (R < P)) p _ r hpeers with ⟨t, ht, hp, hh⟩ | ⟨hno, hh⟩
  · subst hp
    rw [hh]
    obtain ⟨st, hst, e⟩ := List.mem_map.mp ht
    refine ⟨chatG_accountReset hnd ha h hext fit hR hst e.symm (hcl t ht) (g t.peer).1 ((g t.peer).2.mono hF), owed fun hP i hi => ?_⟩
    rw [decide_eq_true hP]; exact accountReset_past_stored _ t hi
  · rw [hh]
    have hout : ∀ c ∈ shape.accountChats, c.toPeerId ≠ p := by
      intro c hc e
      rw [← ga.peers] at hc
      obtain ⟨st, hst, rfl⟩ := List.mem_map.mp hc
      exact hno _ (List.mem_map_of_mem hst) e
    refine ⟨ChatG.unknown (g p).1 ?_ ?_ _, owed fun _ _ h => h⟩
    · rintro i ⟨st, hst, hp, _⟩
      exact hout _ (by rw [← gs.peers]; exact List.mem_map_of_mem hst) hp
    · rintro i ⟨c, hc, hp⟩ _
      obtain ⟨e, he, _, m, hev, hch⟩ := creation_entry hc
      exact hout c (hch ▸ logPeers_of_reachable h e he m hev) hp

end Proofs

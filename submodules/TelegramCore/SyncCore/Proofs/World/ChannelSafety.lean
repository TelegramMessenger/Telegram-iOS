import Proofs.World.ChannelInvariant
import Proofs.World.Safety

/-! # Safety per channel

The channel half of `Safety`: in every reachable world each of the server's channels agrees with the store outside its
holes (`channel_agrees_always`); no step lowers a channel's stored pts except a write with a hole (a too-long answer, a
channel reset) or the account reset's channel write, which set the answer's pts (`channel_pts_monotone`); and a step
deletes a stored channel message only when the server no longer has it, or when such a write drops it from above the
channel's top (`channel_deletes_only_known`). -/

namespace Proofs

open Model SyncCore

/-! ### Agreement -/

theorem storeOk_agrees {s : Server} {store : Store} (hg : GoodChannels s) (hs : StoreOk s store.channels)
    {c : ChannelState} (hc : c ∈ s.channels) (left : List Nat) : ChannelAgrees store s left c.id := by
  intro _
  rcases hs c hc with hn | ⟨st, hst, _, hcl⟩
  · exact .inl hn
  have hch := channel?_of_mem hg hc
  have hlog : s.channelLog c.id = c.log := by simp [Server.channelLog, hch]
  have hrec : ∀ id, s.channelRecord c.id id = (c.find id).map StoredMessage.ofMessage := by
    intro id; simp [Server.channelRecord, message?_channel hch]
  refine .inr ⟨st, hst, fun id hun => ?_, fun id hs' hcr => ?_⟩
  · rcases hcl id with hh | hcl
    · exact .inr hh
    · left; rw [hrec]; exact hcl.1 (by rw [hlog] at hun; exact hun)
  · rcases hcl id with hh | hcl
    · exact .inr hh
    · left; rw [hrec] at hs'; rw [hlog] at hcr; exact hcl.2 (by simpa using hs') hcr

/-- Every channel of the server agrees with the store outside its holes in every reachable world. -/
theorem channel_agrees_always {w : World} (h : Reachable w) :
    ∀ c ∈ w.server.channels, ChannelAgrees w.store w.server w.chan.left c.id := by
  obtain ⟨inv, cinv⟩ := inv_chInv_of_reachable h
  exact fun c hc => storeOk_agrees (good_of_inv inv) cinv.store hc _

/-! ### What a step does to the channels' part of the store -/

/-- The store's channel states and messages are untouched, a channel commit ran (the server unchanged), or the account
reset (a first launch's too, M8a) wrote one reset's channel dialogs (the server unchanged). Holes and owed resets may
move in the first case. -/
def ChannelChange (w w' : World) : Prop :=
  (w'.store.channels.states = w.store.channels.states ∧ w'.store.channels.messages = w.store.channels.messages) ∨
  (∃ t p, Channels.Effect.commit t p ∈ w.chan.effects ∧ w'.store.channels = (w.store.channels.commit p).1 ∧
    w'.server = w.server) ∨
  (∃ x ∈ w.chan.resetDialogs, w'.store.channels = w.store.channels.resetDialogs w.server x.2 ∧ w'.server = w.server)

theorem channelsStarted_store (w : World) : w.channelsStarted.store = w.store :=
  channelsStarted_keeps (fun v => v.store = w.store) (fun _ _ h => h) rfl

theorem launched_store (w : World) : w.launched.store = w.store := by
  unfold World.launched; dsimp only; split
  · rw [channelsStarted_store, feed_store]
  · rw [feed_store]

theorem step_channels {w w' : World} (s : Step w w') : ChannelChange w w' := by
  obtain ⟨c, h⟩ := s
  have same : ∀ v : World, v.store.channels = w.store.channels → ChannelChange w v :=
    fun v hv => .inl ⟨by rw [hv], by rw [hv]⟩
  cases c with
  | perform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p =>
      obtain ⟨o, cw, hw⟩ := performEffect_commit { w with effects := w.effects.eraseIdx i } t p
      rw [hw]
      exact .inl ⟨by simp only [store_commit_channels], by simp only [store_commit_channels]⟩
    | endChain t ev =>
      obtain ⟨b, o, cw, hw⟩ := performEffect_endChain { w with effects := w.effects.eraseIdx i } t ev
      rw [hw]; exact .inl ⟨rfl, rfl⟩
    | firstLaunchCommit t b st =>
      show ChannelChange w (World.performEffect _ (.firstLaunchCommit t b st))
      simp only [World.performEffect]; split <;> exact same _ rfl
    | _ => exact same _ rfl
  | extPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h
    cases e with
    | commit t p => exact same _ (store_commit_channels _ _)
    | _ => exact same _ rfl
  | commitAccountReset i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (ChannelChange w) (fun _ _ h => h) _ _ _ ?_
      cases hf : w.chan.resetDialogs.find? (·.1 == x.1) with
      | none => exact same _ rfl
      | some y => exact .inr (.inr ⟨y, List.mem_of_find?_eq_some hf, rfl, rfl⟩)
    · exact same _ rfl
  | commitFirstLaunch i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨x, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (ChannelChange w) (fun _ _ h => h) _ _ _ ?_
      split
      · cases hf : w.chan.resetDialogs.find? (·.1 == x.1) with
        | none => exact same _ rfl
        | some y => exact .inr (.inr ⟨y, List.mem_of_find?_eq_some hf, rfl, rfl⟩)
      · refine channelsStarted_keeps (ChannelChange w) (fun _ _ h => h) ?_
        cases hf : w.chan.resetDialogs.find? (·.1 == x.1) with
        | none => exact same _ rfl
        | some y => exact .inr (.inr ⟨y, List.mem_of_find?_eq_some hf, rfl, rfl⟩)
    · exact same _ rfl
  | chPerform i =>
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    cases e with
    | commit t p => exact .inr (.inl ⟨t, p, List.mem_of_getElem? he, rfl, rfl⟩)
    | resetsSettled => exact same _ (by show (World.feed _ _).store.channels = _; rw [feed_store])
    | _ => exact same _ rfl
  | _ =>
    apply same
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; simp [feed_store, extFeed_store, chFeed_store, mutated_store, launched_store, World.killed,
          World.extKilled])
      | cases h

/-! ### Lost values -/

theorem none_of_not_isSome {α : Type} {o : Option α} (h : o.isSome = false) : o = none := by cases o <;> simp_all

theorem putPairs_some (puts : List (Nat × StoredMessage)) (x : Nat) :
    ∀ acc : Option StoredMessage, acc.isSome → (puts.foldl (fun acc q => if q.1 = x then some q.2 else acc) acc).isSome := by
  induction puts with
  | nil => intro acc h; exact h
  | cons q rest ih => intro acc h; simp only [List.foldl_cons]; apply ih; split <;> simp [h]

theorem putFold_some (rs : List (MessageRecord Unit)) (x : Nat) :
    ∀ acc : Option StoredMessage, acc.isSome →
      (rs.foldl (fun acc r => if r.key.id = x then some (StoredMessage.ofRecord r) else acc) acc).isSome := by
  induction rs with
  | nil => intro acc h; exact h
  | cons r rest ih => intro acc h; simp only [List.foldl_cons]; apply ih; split <;> simp [h]

/-- A stored value lost by a run of updates was lost by one of them. -/
theorem lost_step (us : List (UpdateRecord Unit)) (x : Nat) :
    ∀ acc : Option StoredMessage, acc.isSome → us.foldl (stepU x) acc = none →
      ∃ u ∈ us, ∃ a : Option StoredMessage, a.isSome ∧ stepU x a u = none := by
  induction us with
  | nil => intro acc h1 h2; rw [List.foldl_nil] at h2; rw [h2] at h1; cases h1
  | cons u rest ih =>
    intro acc h1 h2
    simp only [List.foldl_cons] at h2
    cases hs : (stepU x acc u).isSome
    · exact ⟨u, List.mem_cons_self .., acc, h1, none_of_not_isSome hs⟩
    · obtain ⟨v, hv, a, ha, hl⟩ := ih _ hs h2
      exact ⟨v, List.mem_cons_of_mem _ hv, a, ha, hl⟩

/-- An entry's update loses a value only when the entry deletes it. -/
theorem entry_lost {e : LogEntry} {x : Nat} {a : Option StoredMessage} (ha : a.isSome)
    (h : stepU x a e.update = none) : e.deletes x = true := by
  unfold stepU LogEntry.update at h
  unfold LogEntry.deletes
  cases he : e.event with
  | newMessage m => rw [he] at h; simp only [LogEvent.kind] at h; split at h <;> simp_all
  | edit m => rw [he] at h; simp only [LogEvent.kind] at h; split at h <;> simp_all
  | delete c ids => rw [he] at h; simp only [LogEvent.kind] at h; split at h <;> simp_all

theorem find_none_of_entry {c : ChannelState} (gc : GoodChan c) {e : LogEntry} (he : e ∈ c.log) {id : Nat}
    (hdel : e.deletes id = true) : c.find id = none := by
  have := record_none_of_deletesL (lawful_asServer gc) he hdel
  rw [asServer_record] at this
  simpa using this

theorem channelRecord_of {s : Server} (hg : GoodChannels s) {c : ChannelState} (hc : c ∈ s.channels) (id : Nat) :
    s.channelRecord c.id id = (c.find id).map StoredMessage.ofMessage := by
  simp [Server.channelRecord, message?_channel (channel?_of_mem hg hc)]

/-! ### A channel commit -/

theorem commit_pts {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) {c : ChannelState} (hc : c ∈ s.channels)
    {st : Channels.ChannelState} (hst : cs.state c.id = some st) :
    ∃ st', (cs.commit p).1.state c.id = some st' ∧
      (st.pts ≤ st'.pts ∨ (p.channel.id = c.id ∧ p.hole.isSome ∧ st' = p.state)) := by
  unfold ChannelStore.commit
  split
  · rename_i hguard
    have hguard : cs.state p.channel.id = p.guard := by simpa using hguard
    by_cases hch : c.id = p.channel.id
    · refine ⟨p.state, by rw [hch]; exact cs_apply_state cs p, ?_⟩
      have hgd : p.guard = some st := by rw [← hguard, ← hch, hst]
      rcases hp c hc hch with ⟨_, _, g, recs, hg', hrecs, _, hpts⟩ | ⟨_, c₀, k, _, hlt, _⟩ |
          ⟨_, c₀, top, _, hh, _⟩
      · have hsg : g = st := by rw [hgd] at hg'; exact (Option.some.inj hg').symm
        subst hsg
        rcases hs c hc with ⟨hn, _⟩ | ⟨st0, hst0, hle, _⟩
        · rw [hst] at hn; cases hn
        rw [hst] at hst0; cases hst0
        left; rw [hpts]
        exact (push_clause (v := (c.find 0).map StoredMessage.ofMessage) (id := 0) (hg.each c hc) hle hrecs
          ⟨fun _ => rfl, fun hs _ => by simpa using hs⟩).1
      · rw [hgd] at hlt
        exact .inl (Nat.le_of_lt hlt)
      · exact .inr ⟨hch.symm, by rw [hh]; rfl, rfl⟩
    · exact ⟨st, by rw [cs_apply_other_state cs p hch]; exact hst, .inl (Nat.le_refl _)⟩
  · exact ⟨st, hst, .inl (Nat.le_refl _)⟩

theorem commit_deletes {s : Server} (hg : GoodChannels s) {cs : ChannelStore} (hs : StoreOk s cs)
    {p : Channels.WritePlan Unit} (hp : ChPlanOk s p) {c : ChannelState} (hc : c ∈ s.channels) {id : Nat}
    (before : (cs.message c.id id).isSome) (after : (cs.commit p).1.message c.id id = none) :
    c.find id = none ∨ (p.channel.id = c.id ∧ ∃ top, p.hole = some top ∧ top.all (· < id) = true) := by
  unfold ChannelStore.commit at after
  split at after
  · rename_i hguard
    have hguard : cs.state p.channel.id = p.guard := by simpa using hguard
    by_cases hch : c.id = p.channel.id
    · rcases hs c hc with ⟨_, hm0⟩ | ⟨st, hst, hle, _⟩
      · rw [hm0 id] at before; cases before
      have hgd : p.guard = some st := by rw [← hguard, ← hch, hst]
      have gc := hg.each c hc
      have hpf := hp c hc hch
      rw [hch] at before after
      rcases hpf with ⟨hh, hm, g, recs, hg', hrecs, hupd, _⟩ | ⟨hh, c₀, k, hE, hlt, hdiff⟩ |
          ⟨hu, c₀, top, _, hh, _⟩
      · have hsg : g = st := by rw [hgd] at hg'; exact (Option.some.inj hg').symm
        subst hsg
        rw [cs_apply_message cs p hh, hm, hupd] at after
        simp only [List.foldl_nil] at after
        obtain ⟨u, hu, a, ha, hlost⟩ := lost_step _ id _ before after
        obtain ⟨e, he, rfl⟩ := (push_clause (v := (c.find 0).map StoredMessage.ofMessage) (id := 0) gc hle hrecs
          ⟨fun _ => rfl, fun hs _ => by simpa using hs⟩).2.2.2 u (Array.mem_toList_iff.mp hu)
        exact .inl (find_none_of_entry gc he (entry_lost ha hlost))
      · rw [cs_apply_message cs p hh] at after
        obtain ⟨u, hu, a, ha, hlost⟩ := lost_step _ id _ (putFold_some _ id _ before) after
        obtain ⟨gc₀, _, more, hmore⟩ := hE
        rcases hdiff with ⟨_, _, _, hupd⟩ | ⟨hle0, hpts0, _, _⟩
        · rw [hupd] at hu
          rcases updates_for_idL (lawful_asServer gc₀) hu id with hn | ⟨v, _, hed, _⟩ | ⟨_, e, heT, hdel⟩
          · rw [hn a] at hlost; rw [hlost] at ha; cases ha
          · rw [hed a, ite_true_of ha] at hlost; cases hlost
          · have he0 : e ∈ c₀.log := by
              unfold takenFrom at heT
              exact (List.mem_filter.mp (List.mem_of_mem_take heT)).1
            exact .inl (find_none_of_entry gc (by rw [hmore]; exact List.mem_append_left _ he0) hdel)
        · rw [hgd] at hlt hle0
          change st.pts < p.state.pts at hlt
          change c₀.pts ≤ st.pts at hle0
          omega
      · rw [cs_apply_message_hole cs p hh hu] at after
        refine .inr ⟨hch.symm, top, hh, ?_⟩
        apply Classical.byContradiction
        intro hn
        have h1 : ((cs.writeHole p.channel.id top).message p.channel.id id).isSome := by
          rw [cs_writeHole_message, ite_false_of hn]; exact before
        have := putPairs_some (p.messages.toList.map fun r => (r.key.id, StoredMessage.ofRecord r)) id _ h1
        rw [after] at this; cases this
    · rw [cs_apply_other_message cs p hch] at after; rw [after] at before; cases before
  · rw [after] at before; cases before

/-! ### The account reset's channel write -/

/-- The past arm (phase C2): a channel past its answer keeps every state, and loses no stored message (the write adds a
hole and at most stores the answer's top). -/
theorem resetChannel_past {cs : ChannelStore} {ch pts : Nat} {top : Option Nat} {msg : Option StoredMessage}
    {touched : Nat → Nat → Nat → Bool} {current : Channels.ChannelState} (hcur : cs.state ch = some current)
    (hpast : pts < current.pts) :
    (∀ c, (cs.resetChannel ch pts top msg touched).state c = cs.state c) ∧
    (∀ c x, (cs.message c x).isSome → ((cs.resetChannel ch pts top msg touched).message c x).isSome) := by
  unfold ChannelStore.resetChannel
  rw [hcur]
  simp only [hpast, ↓reduceIte]
  generalize hH : ({ cs with holes := cs.holes ++ [(ch, some (if cs.maxStoredId ch ≤ top.getD 0 then
    top.getD 0 else cs.maxStoredId ch + 1))] } : ChannelStore) = H
  have hHstate : ∀ c, H.state c = cs.state c := fun c => by rw [← hH]; rfl
  have hHmsg : ∀ c x, H.message c x = cs.message c x := fun c x => by rw [← hH]; rfl
  split
  · exact ⟨hHstate, fun c x h => by rw [hHmsg]; exact h⟩
  · refine ⟨fun c => ?_, fun c x h => ?_⟩
    · rw [← hHstate]; unfold ChannelStore.putTopIn; split <;> rfl
    · rw [cs_putTopIn_message, hHmsg]
      split
      · exact putPairs_some _ x _ h
      · exact h

theorem resetChannel_state_of {cs : ChannelStore} {ch pts : Nat} {top : Option Nat} {msg : Option StoredMessage}
    {touched : Nat → Nat → Nat → Bool}
    {c : Nat} {st : Channels.ChannelState} (hst : cs.state c = some st) :
    ∃ st', (cs.resetChannel ch pts top msg touched).state c = some st' ∧ (st' = st ∨ (ch = c ∧ st'.pts = pts)) := by
  cases hcur : cs.state ch with
  | none =>
    rw [(resetChannel_none cs ch pts top msg touched hcur).1 c]
    by_cases hc : c = ch
    · subst hc; rw [hst] at hcur; cases hcur
    · rw [ite_false_of hc]; exact ⟨st, hst, .inl rfl⟩
  | some current =>
    by_cases hpast : pts < current.pts
    · rw [(resetChannel_past hcur hpast).1 c]; exact ⟨st, hst, .inl rfl⟩
    by_cases heq : current.pts = pts
    · rw [(resetChannel_at cs ch pts top msg touched hcur heq).1 c]
      by_cases hc : c = ch
      · rw [ite_true_of hc]; exact ⟨_, rfl, .inr ⟨hc.symm, rfl⟩⟩
      · rw [ite_false_of hc]; exact ⟨st, hst, .inl rfl⟩
    · rw [(resetChannel_hole cs ch pts top msg touched hcur (by omega)).1 c]
      by_cases hc : c = ch
      · rw [ite_true_of hc]; exact ⟨_, rfl, .inr ⟨hc.symm, rfl⟩⟩
      · rw [ite_false_of hc]; exact ⟨st, hst, .inl rfl⟩

theorem resetDialogs_state (s : Server) (ds : List (Nat × Nat × ResetTop)) {c : Nat} :
    ∀ (cs : ChannelStore) (st : Channels.ChannelState), cs.state c = some st →
      ∃ st', (cs.resetDialogs s ds).state c = some st' ∧ (st' = st ∨ ∃ d ∈ ds, d.1 = c ∧ st'.pts = d.2.1) := by
  unfold ChannelStore.resetDialogs
  induction ds with
  | nil => intro cs st h; exact ⟨st, h, .inl rfl⟩
  | cons d rest ih =>
    intro cs st h
    simp only [List.foldl_cons]
    obtain ⟨st1, h1, hor⟩ : ∃ st1, (if d.2.2.listed = true then cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message
        (s.touchedBetween d.1) else cs.resetUnlisted d.1 d.2.2.top).state c = some st1 ∧
        (st1 = st ∨ (d.1 = c ∧ st1.pts = d.2.1)) := by
      split
      · exact resetChannel_state_of h
      · exact ⟨st, h, .inl rfl⟩
    obtain ⟨st2, h2, hor2⟩ := ih _ st1 h1
    refine ⟨st2, h2, ?_⟩
    rcases hor2 with rfl | ⟨d', hd', h3, h4⟩
    · rcases hor with rfl | ⟨h3, h4⟩
      · exact .inl rfl
      · exact .inr ⟨d, List.mem_cons_self .., h3, h4⟩
    · exact .inr ⟨d', List.mem_cons_of_mem _ hd', h3, h4⟩

theorem resetChannel_lost {cs : ChannelStore} {ch pts : Nat} {top : Option Nat} {msg : Option StoredMessage}
    {touched : Nat → Nat → Nat → Bool}
    {c x : Nat} (before : (cs.message c x).isSome) (after : (cs.resetChannel ch pts top msg touched).message c x = none) :
    ch = c ∧ top.all (· < x) = true := by
  cases hcur : cs.state ch with
  | none =>
    rw [(resetChannel_none cs ch pts top msg touched hcur).2.2 c x] at after
    by_cases hc : c = ch
    · rw [ite_true_of hc] at after
      subst hc
      refine ⟨rfl, Classical.byContradiction fun hn => ?_⟩
      have h1 : ((cs.writeHole c top).message c x).isSome := by rw [cs_writeHole_message, ite_false_of hn]; exact before
      have := putPairs_some (topPuts top msg) x _ h1
      rw [after] at this; cases this
    · rw [ite_false_of hc, cs_writeHole_other_message cs hc] at after; rw [after] at before; cases before
  | some current =>
    by_cases hpast : pts < current.pts
    · have := (resetChannel_past hcur hpast (top := top) (msg := msg) (touched := touched)).2 c x before
      rw [after] at this; cases this
    have hwritten : (cs.resetChannel ch pts top msg touched).message c x =
        if c = ch then (topPuts top msg).foldl (fun acc q => if q.1 = x then some q.2 else acc)
          ((cs.writeHole ch top).message c x)
        else (cs.writeHole ch top).message c x := by
      by_cases heq : current.pts = pts
      · exact (resetChannel_at cs ch pts top msg touched hcur heq).2.2 c x
      · exact (resetChannel_hole cs ch pts top msg touched hcur (by omega)).2.2 c x
    · rw [hwritten] at after
      by_cases hc : c = ch
      · rw [ite_true_of hc] at after
        subst hc
        refine ⟨rfl, Classical.byContradiction fun hn => ?_⟩
        have h1 : ((cs.writeHole c top).message c x).isSome := by rw [cs_writeHole_message, ite_false_of hn]; exact before
        have := putPairs_some (topPuts top msg) x _ h1
        rw [after] at this; cases this
      · rw [ite_false_of hc, cs_writeHole_other_message cs hc] at after; rw [after] at before; cases before

theorem resetDialogs_lost (s : Server) (ds : List (Nat × Nat × ResetTop)) {c x : Nat} :
    ∀ cs : ChannelStore, (cs.message c x).isSome → (cs.resetDialogs s ds).message c x = none →
        ∃ d ∈ ds, d.1 = c ∧ d.2.2.top.all (· < x) = true := by
  unfold ChannelStore.resetDialogs
  induction ds with
  | nil => intro cs h1 h2; rw [List.foldl_nil] at h2; rw [h2] at h1; cases h1
  | cons d rest ih =>
    intro cs h1 h2
    simp only [List.foldl_cons] at h2
    cases hm : ((if d.2.2.listed = true then cs.resetChannel d.1 d.2.1 d.2.2.top d.2.2.message (s.touchedBetween d.1)
        else cs.resetUnlisted d.1 d.2.2.top).message c x).isSome
    · split at hm
      · obtain ⟨h3, h4⟩ := resetChannel_lost h1 (none_of_not_isSome hm)
        exact ⟨d, List.mem_cons_self .., h3, h4⟩
      · change (cs.message c x).isSome = false at hm
        rw [hm] at h1; cases h1
    · obtain ⟨d', hd', h3, h4⟩ := ih _ hm h2
      exact ⟨d', List.mem_cons_of_mem _ hd', h3, h4⟩

/-! ### The theorems -/

/-- No step lowers a channel's stored pts, except a channel write with a hole (a too-long answer or a channel reset),
which sets the answer's state, and the account reset's channel write, which sets the dialog's pts. -/
theorem channel_pts_monotone {w w' : World} (h : Reachable w) (s : Step w w') {c : ChannelState}
    (hc : c ∈ w.server.channels) {st : Channels.ChannelState} (hst : w.store.channels.state c.id = some st) :
    ∃ st', w'.store.channels.state c.id = some st' ∧
      (st.pts ≤ st'.pts ∨
        (∃ t p, Channels.Effect.commit t p ∈ w.chan.effects ∧ p.channel.id = c.id ∧ p.hole.isSome ∧ st' = p.state) ∨
        ∃ x ∈ w.chan.resetDialogs, ∃ d ∈ x.2, d.1 = c.id ∧ st'.pts = d.2.1) := by
  obtain ⟨inv, cinv⟩ := inv_chInv_of_reachable h
  have hg := good_of_inv inv
  rcases step_channels s with ⟨hstates, _⟩ | ⟨t, p, hp, hcs, _⟩ | ⟨x, hx, hcs, _⟩
  · refine ⟨st, ?_, .inl (Nat.le_refl _)⟩
    unfold ChannelStore.state; rw [hstates]; exact hst
  · obtain ⟨st', h1, hor⟩ := commit_pts hg cinv.store (cinv.plans t p hp) hc hst
    refine ⟨st', by rw [hcs]; exact h1, ?_⟩
    rcases hor with hle | ⟨hch, hh, rfl⟩
    · exact .inl hle
    · exact .inr (.inl ⟨t, p, hp, hch, hh, rfl⟩)
  · obtain ⟨st', h1, hor⟩ := resetDialogs_state w.server x.2 _ st hst
    refine ⟨st', by rw [hcs]; exact h1, ?_⟩
    rcases hor with rfl | ⟨d, hd, h3, h4⟩
    · exact .inl (Nat.le_refl _)
    · exact .inr (.inr ⟨x, hx, d, hd, h3, h4⟩)

/-- A step deletes a stored channel message only when the server no longer has it, or when a channel write with a hole
or the account reset's channel write drops it from above the channel's top. -/
theorem channel_deletes_only_known {w w' : World} (h : Reachable w) (s : Step w w') {c : ChannelState}
    (hc : c ∈ w.server.channels) (id : Nat) {m : StoredMessage}
    (before : w.store.channels.message c.id id = some m) (after : w'.store.channels.message c.id id = none) :
    w'.server.channelRecord c.id id = none ∨
      (∃ t p, Channels.Effect.commit t p ∈ w.chan.effects ∧ p.channel.id = c.id ∧
        ∃ top, p.hole = some top ∧ top.all (· < id) = true) ∨
      ∃ x ∈ w.chan.resetDialogs, ∃ d ∈ x.2, d.1 = c.id ∧ d.2.2.top.all (· < id) = true := by
  obtain ⟨inv, cinv⟩ := inv_chInv_of_reachable h
  have hg := good_of_inv inv
  have hb : (w.store.channels.message c.id id).isSome := by rw [before]; rfl
  rcases step_channels s with ⟨_, hmsgs⟩ | ⟨t, p, hp, hcs, hsv⟩ | ⟨x, hx, hcs, _⟩
  · have : w'.store.channels.message c.id id = w.store.channels.message c.id id := by
      unfold ChannelStore.message; rw [hmsgs]
    rw [this, before] at after; cases after
  · rw [hcs] at after
    rcases commit_deletes hg cinv.store (cinv.plans t p hp) hc hb after with hf | ⟨hch, top, hh, hall⟩
    · left; rw [hsv, channelRecord_of hg hc, hf]; rfl
    · exact .inr (.inl ⟨t, p, hp, hch, top, hh, hall⟩)
  · rw [hcs] at after
    obtain ⟨d, hd, h3, h4⟩ := resetDialogs_lost w.server x.2 _ hb after
    exact .inr (.inr ⟨x, hx, d, hd, h3, h4⟩)

end Proofs

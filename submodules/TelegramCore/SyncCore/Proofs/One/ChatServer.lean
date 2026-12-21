import Proofs.One.ChatLog

/-!
The server's side of G's invariant (phase C4b.3b): every reachable server's account chats and channels keep `ChatLog`
over their log (`chatLog_account`, `chatLog_channel`), given that the log's ids lie within the holes' range (`IdsFit`: the
model's holes end at `topId`, an `Int32`'s largest). New here are the creation order (a counter gives every id, so ids
rise with their creation, from 1) and a cleared chat's tops (`historyClearIds` only grows, and holds its cleared top).
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId)

/-- Ids rise with their creation, from 1, below the counter `next`. -/
structure LogOrdered (log : List LogEntry) (next : Nat) : Prop where
  pos : 1 ≤ next
  ids : ∀ e ∈ log, ∀ i, e.creates i = true → 1 ≤ i ∧ i < next
  order : ∀ e ∈ log, ∀ e' ∈ log, ∀ i j, e.creates i = true → e'.creates j = true → e.pts < e'.pts → i < j

theorem LogOrdered.append {log : List LogEntry} {next next' : Nat} (o : LogOrdered log next) {e : LogEntry}
    (hlt : ∀ a ∈ log, a.pts < e.pts) (hn : next ≤ next') (hc : ∀ i, e.creates i = true → i = next ∧ next < next') :
    LogOrdered (log ++ [e]) next' := by
  have mem : ∀ a, a ∈ log ++ [e] ↔ a ∈ log ∨ a = e := fun a => by simp
  refine ⟨Nat.le_trans o.pos hn, fun a ha i hi => ?_, fun a ha b hb i j hi hj hp => ?_⟩
  · rcases (mem a).mp ha with ha | rfl
    · have := o.ids a ha i hi; omega
    · obtain ⟨rfl, h2⟩ := hc i hi; exact ⟨o.pos, h2⟩
  · rcases (mem a).mp ha with ha' | ha' <;> rcases (mem b).mp hb with hb' | hb'
    · exact o.order a ha' b hb' i j hi hj hp
    · subst hb'; have h1 := (hc j hj).1; have h2 := (o.ids a ha' i hi).2; omega
    · subst ha'; have := hlt b hb'; omega
    · subst ha'; subst hb'; omega

theorem LogOrdered.mono {log : List LogEntry} {next next' : Nat} (o : LogOrdered log next) (hn : next ≤ next') :
    LogOrdered log next' :=
  ⟨Nat.le_trans o.pos hn, fun e he i hi => ⟨(o.ids e he i hi).1, Nat.lt_of_lt_of_le (o.ids e he i hi).2 hn⟩, o.order⟩

theorem edit_creates_none {p k : Nat} {m : Message} {i : Nat} :
    (⟨p, k, .edit m⟩ : LogEntry).creates i = true → False := by simp [LogEntry.creates]

theorem delete_creates_none {p k : Nat} {c : Peer} {ids : Array Nat} {i : Nat} :
    (⟨p, k, .delete c ids⟩ : LogEntry).creates i = true → False := by simp [LogEntry.creates]

/-! ### The account's log -/

theorem ordered_mutate {shape : Shape} {s : Server} (g : Good shape s) (o : LogOrdered s.accountLog s.nextAccountId)
    (m : Mutation) : LogOrdered (s.mutate m).1.accountLog (s.mutate m).1.nextAccountId := by
  have hb := g.chain.bounds.2
  cases hmc : m.isChannel
  case true =>
    have a := acctSame_mutate_channel s hmc
    rw [a.log, a.next]; exact o
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  have addCase : ∀ (c : Peer) (hc : c.isChannel = false) (a : Option Nat) (b : Bool),
      LogOrdered (s.addMessage c a b).1.accountLog (s.addMessage c a b).1.nextAccountId := by
    intro c hc a b
    rw [addMessage_eq s c a b hc]
    refine o.append (fun x hx => Nat.lt_succ_of_le (hb x hx).2) (Nat.le_succ _) fun i hi => ?_
    simp only [LogEntry.creates, newMessage, beq_iff_eq] at hi
    exact ⟨hi.symm, Nat.lt_succ_self _⟩
  have delCase : ∀ (c : Peer) (hc : c.isChannel = false) (ids : Array Nat),
      LogOrdered (s.delete c ids).1.accountLog (s.delete c ids).1.nextAccountId := by
    intro c hc ids
    cases hr : deleteRefused s c ids
    · have hne : 0 < ids.size := by
        rw [← Array.length_toList]
        exact List.length_pos_iff.mpr fun h => by unfold deleteRefused at hr; simp [h] at hr
      rw [delete_eq s c ids hr hc]
      exact o.append (fun x hx => by have := (hb x hx).2; show x.pts < s.pts + ids.size; omega) (Nat.le_refl _)
        fun i hi => (delete_creates_none hi).elim
    · rw [delete_refused s c ids hr]; exact o
  cases m with
  | receive c u =>
    show LogOrdered (s.receive c u).1.accountLog (s.receive c u).1.nextAccountId
    unfold Server.receive
    split
    · exact o
    · exact addCase c (hcm c rfl) _ _
  | sendFromOtherDevice c =>
    show LogOrdered (s.sendFromOtherDevice c).1.accountLog (s.sendFromOtherDevice c).1.nextAccountId
    unfold Server.sendFromOtherDevice
    split
    · exact o
    · split
      · unfold Server.receive
        split
        · exact o
        · exact addCase c (hcm c rfl) _ _
      · exact addCase c (hcm c rfl) _ _
  | edit c id =>
    show LogOrdered (s.edit c id).1.accountLog (s.edit c id).1.nextAccountId
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]; exact o
    | some message =>
      rw [edit_eq s c id message hm (hcm c rfl)]
      exact o.append (fun x hx => Nat.lt_succ_of_le (hb x hx).2) (Nat.le_refl _) fun i hi => (edit_creates_none hi).elim
  | delete c ids => exact delCase c (hcm c rfl) ids
  | clearHistory c =>
    show LogOrdered (s.clearHistory c).1.accountLog (s.clearHistory c).1.nextAccountId
    unfold Server.clearHistory
    split
    · exact o
    · split
      · exact o
      · dsimp only
        rw [updateChat_account _ _ (hcm c rfl)]
        exact delCase c (hcm c rfl) _
  | holdClock holds => exact o

theorem ordered_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) :
    LogOrdered s.accountLog s.nextAccountId := by
  induction h with
  | make d => exact ⟨Nat.le_refl _, by simp [Server.make], by simp [Server.make]⟩
  | mutate m hr ih => exact ordered_mutate (good_of_reachable hr) ih m
  | setDelivered c p _ ih => exact ih
  | noteDelivered c p _ ih => exact ih

/-! ### The channels' logs -/

theorem chOrdered_map {s s' : Server} (h : ∀ c ∈ s.channels, LogOrdered c.log c.nextId) (id : Nat)
    (F : ChannelState → ChannelState) (hF : ∀ c ∈ s.channels, c.id = id → LogOrdered (F c).log (F c).nextId)
    (hcs : s'.channels = s.channels.map fun st => if st.id == id then F st else st) :
    ∀ c ∈ s'.channels, LogOrdered c.log c.nextId := by
  intro c' hc'
  rw [hcs] at hc'
  obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
  split
  · rename_i he; exact hF c hc (by simpa using he)
  · exact h c hc

theorem chOrdered_mutate {s : Server} (g : GoodChannels s) (h : ∀ c ∈ s.channels, LogOrdered c.log c.nextId)
    (m : Mutation) : ∀ c ∈ (s.mutate m).1.channels, LogOrdered c.log c.nextId := by
  have hbd : ∀ c ∈ s.channels, ∀ e ∈ c.log, e.pts ≤ c.pts := fun c hc e he => ((g.each c hc).chain.bounds.2 e he).2
  have hpts : ∀ c ∈ s.channels, chanPts s c.id = c.pts := fun c hc => by
    unfold chanPts; rw [channel?_of_mem g hc]; rfl
  have hnext : ∀ c ∈ s.channels, chanNext s c.id = c.nextId := fun c hc => by
    unfold chanNext; rw [channel?_of_mem g hc]; rfl
  cases hmc : m.isChannel
  · rw [mutate_channels_account s hmc]; exact h
  · have addCase : ∀ (cid : Nat) (a : Option Nat) (o : Bool),
        ∀ c ∈ (s.addMessage (.channel cid) a o).1.channels, LogOrdered c.log c.nextId := by
      intro cid a o
      refine chOrdered_map h cid (addF s cid a o) (fun c hc hcid => ?_) (addMessage_channel s cid a o)
      subst hcid
      simp only [addF, hpts c hc, hnext c hc]
      refine (h c hc).append (fun x hx => Nat.lt_succ_of_le (hbd c hc x hx)) (Nat.le_succ _) fun i hi => ?_
      simp only [LogEntry.creates, chanMsg, hnext c hc, beq_iff_eq] at hi
      exact ⟨hi.symm, Nat.lt_succ_self _⟩
    cases m with
    | receive c u =>
      cases c with
      | channel cid =>
        show ∀ c ∈ (s.receive (.channel cid) u).1.channels, _
        unfold Server.receive
        split
        · exact h
        · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | sendFromOtherDevice c =>
      cases c with
      | channel cid =>
        show ∀ c ∈ (s.sendFromOtherDevice (.channel cid)).1.channels, _
        unfold Server.sendFromOtherDevice
        split
        · exact h
        · split
          · unfold Server.receive
            split
            · exact h
            · exact addCase cid _ _
          · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | edit c mid =>
      cases c with
      | channel cid =>
        show ∀ c ∈ (s.edit (.channel cid) mid).1.channels, _
        cases hm : s.message? (.channel cid) mid with
        | none => unfold Server.edit; rw [hm]; exact h
        | some message =>
          refine chOrdered_map h cid (editF s cid mid message) (fun c hc hcid => ?_) (edit_channel s cid mid message hm)
          subst hcid
          simp only [editF, hpts c hc]
          exact (h c hc).append (fun x hx => Nat.lt_succ_of_le (hbd c hc x hx)) (Nat.le_refl _)
            fun i hi => (edit_creates_none hi).elim
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | delete c ids =>
      cases c with
      | channel cid =>
        show ∀ c ∈ (s.delete (.channel cid) ids).1.channels, _
        cases hr : deleteRefused s (.channel cid) ids
        · have hne : 0 < ids.size := by
            rw [← Array.length_toList]
            exact List.length_pos_iff.mpr fun h => by unfold deleteRefused at hr; simp [h] at hr
          refine chOrdered_map h cid (deleteF s cid ids) (fun c hc hcid => ?_) (delete_channel s cid ids hr)
          subst hcid
          simp only [deleteF, hpts c hc]
          exact (h c hc).append (fun x hx => by have := hbd c hc x hx; show x.pts < c.pts + ids.size; omega) (Nat.le_refl _)
            fun i hi => (delete_creates_none hi).elim
        · rw [delete_refused s _ ids hr]; exact h
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | clearHistory c =>
      cases c with
      | channel cid =>
        show ∀ c ∈ (s.clearHistory (.channel cid)).1.channels, _
        unfold Server.clearHistory; exact h
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | holdClock _ => simp [Mutation.isChannel, Mutation.chat?] at hmc

theorem chOrdered_of_reachable {shape : Shape} {s : Server} (hnd : shape.chats.Nodup) (h : ServerReachable shape s) :
    ∀ c ∈ s.channels, LogOrdered c.log c.nextId := by
  induction h with
  | make d =>
    intro c hc
    simp only [Server.make, List.mem_map] at hc
    obtain ⟨id, _, rfl⟩ := hc
    exact ⟨Nat.le_refl _, by simp, by simp⟩
  | mutate m hr ih => exact chOrdered_mutate (goodChannels_of_reachable hnd hr) ih m
  | setDelivered c p _ ih => exact chOrdered_map ih c (fun st => { st with delivered := p }) (fun x hx _ => ih x hx) rfl
  | noteDelivered c p _ ih =>
    exact chOrdered_map ih c (fun st => { st with delivered := max st.delivered p }) (fun x hx _ => ih x hx) rfl

/-! ### One chat's ids and their log -/

/-- A touched id with no last message was deleted. -/
theorem deleted_of_lastMessage_none {i : Nat} : ∀ {log : List LogEntry}, lastMessage log i = none →
    (∃ e ∈ log, e.touches i = true) → ∃ e ∈ log, e.deletes i = true := by
  intro log
  refine snoc_induction (P := fun log => lastMessage log i = none → (∃ e ∈ log, e.touches i = true) →
    ∃ e ∈ log, e.deletes i = true) ?_ ?_ log
  · rintro _ ⟨e, he, _⟩; cases he
  · intro l a ih hl ht
    cases hta : a.touches i
    · rw [lastMessage_append_other l a i hta] at hl
      obtain ⟨e, he, hte⟩ := ht
      rcases List.mem_append.mp he with he | he
      · obtain ⟨d, hd, hdel⟩ := ih hl ⟨e, he, hte⟩
        exact ⟨d, List.mem_append_left _ hd, hdel⟩
      · rw [List.mem_singleton] at he; subst he; rw [hta] at hte; cases hte
    · rw [lastMessage_append_touch l a i hta] at hl
      refine ⟨a, by simp, ?_⟩
      unfold LogEntry.message? at hl
      unfold LogEntry.touches LogEntry.ids at hta
      unfold LogEntry.deletes
      cases he : a.event with
      | newMessage m => rw [he] at hl; cases hl
      | edit m => rw [he] at hl; cases hl
      | delete c ids => rw [he] at hta; simpa using hta

/-- The server's ids of the private chat or basic group `p`. -/
def AcctCur (s : Server) (p : PeerId) (i : Nat) : Prop :=
  ∃ st ∈ s.chats, st.peer.toPeerId = p ∧ ∃ m ∈ st.messages, m.id = i

/-- The log made `i` in the chat `p`. -/
def AcctMine (s : Server) (p : PeerId) (i : Nat) : Prop := ∃ c, creationChat s.accountLog i = some c ∧ c.toPeerId = p

/-- `i` was the chat's history-clear top. -/
def AcctCleared (s : Server) (p : PeerId) (i : Nat) : Prop :=
  ∃ st ∈ s.chats, st.peer.toPeerId = p ∧ i ∈ st.historyClearIds

/-- Every id the log made lies within the holes' range. -/
def LogFits (log : List LogEntry) : Prop := ∀ i, Made log i → i ≤ topId

theorem chatLog_account {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    (p : PeerId) : ChatLog s.accountLog (AcctCur s p) (AcctMine s p) := by
  have g := good_of_reachable h
  have o := ordered_of_reachable h
  have ct := chatsTrue_of_reachable h
  refine ⟨⟨_, g.chain⟩, g.createdFirst, g.deletedLast, o.order, ?_, ?_, ?_, ?_⟩
  · intro i hm
    obtain ⟨e, he, hc⟩ := hm
    exact ⟨(o.ids e he i hc).1, fit i ⟨e, he, hc⟩⟩
  · rintro i ⟨st, hst, hp, m, hm, rfl⟩
    have hcc := (ct st hst m hm).2
    obtain ⟨e, he, hc, _⟩ := creation_entry hcc
    exact ⟨⟨_, hcc, hp⟩, e, he, hc⟩
  · rintro i ⟨c, hcc, hp⟩ ⟨e, he, hc⟩ hn
    refine deleted_of_lastMessage_none ?_ ⟨e, he, creates_touches hc⟩
    rw [← g.record i]
    refine Classical.byContradiction fun hne => hn ?_
    obtain ⟨m, hm⟩ := Option.ne_none_iff_exists'.mp hne
    rw [accountMessage?_eq g.noChannels] at hm
    obtain ⟨st, hst, hf⟩ := List.exists_of_findSome?_eq_some hm
    unfold findIn at hf
    have hmem := List.mem_of_find?_eq_some hf
    have hid : m.id = i := by simpa using List.find?_some hf
    have h2 := (ct st hst m hmem).2
    rw [hid, hcc] at h2; cases h2
    exact ⟨st, hst, hp, m, hmem, hid⟩
  · rintro e he i hd ⟨st, hst, _, m, hm, rfl⟩
    exact accountMessage?_ne_none g hst hm (by rw [g.record]; exact lastMessage_none_of_deleted g.toGoodLog he hd)

/-- The server's ids of a channel. -/
def ChanCur (c : ChannelState) (i : Nat) : Prop := ∃ m ∈ c.messages, m.id = i

theorem chatLog_channel {c : ChannelState} (g : GoodChan c) {n : Nat} (o : LogOrdered c.log n) (fit : LogFits c.log) :
    ChatLog c.log (ChanCur c) (fun _ => True) := by
  have hfind : ∀ i, ChanCur c i ↔ c.find i ≠ none := by
    intro i
    unfold ChannelState.find ChanCur
    rw [Ne, List.find?_eq_none]
    simp
  have hmade : ∀ i, ChanCur c i → Made c.log i := by
    intro i hc
    rw [hfind, g.record] at hc
    obtain ⟨e, he, ht⟩ := exists_touch_of_lastMessage _ _ hc
    obtain ⟨c', hc', hcr, _⟩ := g.created e he i ht
    exact ⟨c', hc', hcr⟩
  refine ⟨⟨_, g.chain⟩, g.createdFirst, g.deletedLast, o.order, ?_, fun i hc => ⟨trivial, hmade i hc⟩, ?_, ?_⟩
  · intro i hm
    obtain ⟨e, he, hc⟩ := hm
    exact ⟨(o.ids e he i hc).1, fit i ⟨e, he, hc⟩⟩
  · rintro i _ ⟨e, he, hc⟩ hn
    refine deleted_of_lastMessage_none ?_ ⟨e, he, creates_touches hc⟩
    rw [hfind, Classical.not_not, g.record] at hn; exact hn
  · intro e he i hd hc
    rw [hfind, g.record] at hc
    exact hc (lastMessage_none_of_deleted g.toGoodLog he hd)

/-! ### Cleared tops -/

/-- How a mutation leaves the account's chats: each in place, its history-clear tops kept, a cleared top it did not have
before listed among them. -/
def ClearMap (s s' : Server) : Prop :=
  ∃ f : ChatState → ChatState, s'.chats = s.chats.map f ∧ ∀ st, (f st).peer = st.peer ∧
    (∀ i ∈ st.historyClearIds, i ∈ (f st).historyClearIds) ∧
    ∀ t, (f st).clearedTop = some t → t.id ∈ (f st).historyClearIds ∨ st.clearedTop = some t

theorem ClearMap.same {s s' : Server} (h : s'.chats = s.chats) : ClearMap s s' :=
  ⟨id, by rw [h, List.map_id], fun _ => ⟨rfl, fun _ h => h, fun _ h => .inr h⟩⟩

theorem clearMap_mutate (s : Server) (m : Mutation) : ClearMap s (s.mutate m).1 := by
  cases hmc : m.isChannel
  case true => exact ClearMap.same (acctSame_mutate_channel s hmc).chats
  have hcm : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hmc h
  have ite : ∀ (c : Peer) (F : ChatState → ChatState), (∀ st, (F st).peer = st.peer ∧
      (∀ i ∈ st.historyClearIds, i ∈ (F st).historyClearIds) ∧
      ∀ t, (F st).clearedTop = some t → t.id ∈ (F st).historyClearIds ∨ st.clearedTop = some t) →
      ∀ st, (if st.peer == c then F st else st).peer = st.peer ∧
        (∀ i ∈ st.historyClearIds, i ∈ (if st.peer == c then F st else st).historyClearIds) ∧
        ∀ t, (if st.peer == c then F st else st).clearedTop = some t →
          t.id ∈ (if st.peer == c then F st else st).historyClearIds ∨ st.clearedTop = some t := by
    intro c F hF st
    split
    · exact hF st
    · exact ⟨rfl, fun _ h => h, fun _ h => .inr h⟩
  have addCase : ∀ (c : Peer) (hc : c.isChannel = false) (a : Option Nat) (b : Bool), ClearMap s (s.addMessage c a b).1 := by
    intro c hc a b
    rw [addMessage_eq s c a b hc]
    exact ⟨_, rfl, ite c _ fun st => ⟨rfl, fun _ h => h, fun _ h => by cases h⟩⟩
  have delCase : ∀ (c : Peer) (hc : c.isChannel = false) (ids : Array Nat), ∃ f : ChatState → ChatState,
      (s.delete c ids).1.chats = s.chats.map f ∧ ∀ st, (f st).peer = st.peer ∧ (f st).historyClearIds = st.historyClearIds ∧
        (f st).clearedTop = st.clearedTop := by
    intro c hc ids
    cases hr : deleteRefused s c ids
    · rw [delete_eq s c ids hr hc]
      exact ⟨_, rfl, fun st => by split <;> exact ⟨rfl, rfl, rfl⟩⟩
    · rw [delete_refused s c ids hr]; exact ⟨id, by rw [List.map_id], fun _ => ⟨rfl, rfl, rfl⟩⟩
  cases m with
  | receive c u =>
    show ClearMap s (s.receive c u).1
    unfold Server.receive
    split
    · exact ClearMap.same rfl
    · exact addCase c (hcm c rfl) _ _
  | sendFromOtherDevice c =>
    show ClearMap s (s.sendFromOtherDevice c).1
    unfold Server.sendFromOtherDevice
    split
    · exact ClearMap.same rfl
    · split
      · unfold Server.receive
        split
        · exact ClearMap.same rfl
        · exact addCase c (hcm c rfl) _ _
      · exact addCase c (hcm c rfl) _ _
  | edit c id =>
    show ClearMap s (s.edit c id).1
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]; exact ClearMap.same rfl
    | some message =>
      rw [edit_eq s c id message hm (hcm c rfl)]
      exact ⟨_, rfl, ite c _ fun st => ⟨rfl, fun _ h => h, fun _ h => .inr h⟩⟩
  | delete c ids =>
    show ClearMap s (s.delete c ids).1
    obtain ⟨f, hf, h⟩ := delCase c (hcm c rfl) ids
    exact ⟨f, hf, fun st => ⟨(h st).1, fun i hi => (h st).2.1 ▸ hi, fun t ht => .inr ((h st).2.2 ▸ ht)⟩⟩
  | clearHistory c =>
    show ClearMap s (s.clearHistory c).1
    unfold Server.clearHistory
    split
    · exact ClearMap.same rfl
    · split
      · exact ClearMap.same rfl
      · rename_i top _
        dsimp only
        rw [updateChat_account _ _ (hcm c rfl)]
        obtain ⟨f, hf, h⟩ := delCase c (hcm c rfl) ((s.existing c).map (·.id))
        refine ⟨fun st => _, by dsimp only; rw [hf, List.map_map], fun st => ?_⟩
        obtain ⟨h1, h2, h3⟩ := h st
        simp only [Function.comp]
        split
        · refine ⟨h1, fun i hi => ?_, fun t ht => .inl ?_⟩
          · dsimp only; split
            · rw [h2]; exact hi
            · exact List.mem_append_left _ (h2 ▸ hi)
          · dsimp only at ht ⊢; cases ht
            split
            · rename_i hx; simpa using hx
            · simp
        · exact ⟨h1, fun i hi => h2 ▸ hi, fun t ht => .inr (h3 ▸ ht)⟩
  | holdClock holds => exact ClearMap.same rfl

/-- A chat's cleared top is one of its history-clear tops. -/
def ClearListed (s : Server) : Prop := ∀ st ∈ s.chats, ∀ t, st.clearedTop = some t → t.id ∈ st.historyClearIds

theorem ClearMap.listed {s s' : Server} (m : ClearMap s s') (h : ClearListed s) : ClearListed s' := by
  obtain ⟨f, hf, hm⟩ := m
  intro st hst t ht
  rw [hf] at hst
  obtain ⟨st₀, hst₀, rfl⟩ := List.mem_map.mp hst
  exact ((hm st₀).2.2 t ht).elim id fun h0 => (hm st₀).2.1 _ (h st₀ hst₀ t h0)

theorem ClearMap.cleared {s s' : Server} (m : ClearMap s s') {p : PeerId} {i : Nat} (h : AcctCleared s p i) :
    AcctCleared s' p i := by
  obtain ⟨f, hf, hm⟩ := m
  obtain ⟨st, hst, hp, hi⟩ := h
  exact ⟨f st, hf ▸ List.mem_map_of_mem hst, (hm st).1 ▸ hp, (hm st).2.1 i hi⟩

theorem clearListed_of_reachable {shape : Shape} {s : Server} (h : ServerReachable shape s) : ClearListed s := by
  induction h with
  | make d => intro st hst; simp [Server.make] at hst; obtain ⟨_, _, rfl⟩ := hst; simp
  | mutate m _ ih => exact (clearMap_mutate _ m).listed ih
  | setDelivered c p _ ih => exact ih
  | noteDelivered c p _ ih => exact ih

end Proofs
